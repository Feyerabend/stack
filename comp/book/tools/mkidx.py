#!/usr/bin/env python3
"""mkidx.py - a small, dependency-free makeindex substitute.

Tectonic emits main.idx but does not run an index processor. This script
turns a .idx file into a formatted .ind file (a `theindex` environment) so
the index can be built without a TeX Live `makeindex` installation.

Usage:
    python3 tools/mkidx.py main.idx main.ind

Supported imakeidx/makeindex syntax in entry keys:
    a!b!c        sub-entries (\\item / \\subitem / \\subsubitem)
    sort@display  sort by `sort`, typeset `display`
    key|enc       encapsulate the page as \\enc{page}
                  (covers |textbf, |see{X}, |seealso{X}, ...)

It is intentionally simple: case-insensitive sort, symbols/numbers grouped
before letters, \\indexspace between groups, duplicate pages merged. For the
final print build a full `makeindex` will produce identical-enough output.
"""
import re
import sys

ENTRY = re.compile(r"\\indexentry\{(.*)\}\{([^{}]*)\}\s*$")


def split_top(s, sep):
    """Split on `sep` only at brace-depth 0."""
    out, depth, cur = [], 0, ""
    for ch in s:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        if ch == sep and depth == 0:
            out.append(cur)
            cur = ""
        else:
            cur += ch
    out.append(cur)
    return out


def sort_display(level):
    sort, disp = (level.split("@", 1) + [level])[:2] if "@" in level \
        else (level, level)
    return sort.strip().lower(), disp


def page_order(page):
    try:
        return (0, int(page), "")
    except ValueError:
        return (1, 0, page)        # roman / non-numeric pages sort after


def main(idx_path, ind_path):
    entries = {}
    with open(idx_path, encoding="utf-8") as fh:
        for line in fh:
            m = ENTRY.match(line.strip())
            if not m:
                continue
            key, page = m.group(1), m.group(2)
            encap = None
            if "|" in key:
                key, encap = key.rsplit("|", 1)
            levels = split_top(key, "!")
            skey, disp = zip(*(sort_display(l) for l in levels))
            e = entries.setdefault(skey, {"disp": disp, "pages": {}})
            e["disp"] = disp
            e["pages"][(page, encap)] = page_order(page)

    # Synthesise parent headers for any sub-entry whose parent is not itself
    # indexed (makeindex emits an empty \item for the parent level).
    for skey in list(entries):
        for n in range(1, len(skey)):
            parent = skey[:n]
            if parent not in entries:
                entries[parent] = {"disp": entries[skey]["disp"][:n],
                                   "pages": {}}

    rows = sorted(entries.items(), key=lambda kv: kv[0])
    out = ["\\begin{theindex}", ""]
    prev_group = None
    for skey, e in rows:
        first = skey[0][:1]
        group = first if first.isalpha() else "_"
        if prev_group is not None and group != prev_group:
            out.append("\\indexspace")
        prev_group = group

        pages = sorted(e["pages"].items(), key=lambda kv: kv[1])
        rendered = ", ".join(
            (f"\\{enc}{{{pg}}}" if enc else pg) for (pg, enc), _ in pages
        )
        disp = e["disp"]
        cmd = ("\\item", "\\subitem", "\\subsubitem")[min(len(disp) - 1, 2)]
        # an empty-pages entry is a synthesised parent header
        out.append(f"  {cmd} {disp[-1]}, {rendered}" if rendered
                   else f"  {cmd} {disp[-1]}")

    out += ["", "\\end{theindex}", ""]
    with open(ind_path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(out))
    print(f"mkidx: {len(rows)} entries -> {ind_path}")


if __name__ == "__main__":
    idx = sys.argv[1] if len(sys.argv) > 1 else "main.idx"
    ind = sys.argv[2] if len(sys.argv) > 2 else "main.ind"
    main(idx, ind)
