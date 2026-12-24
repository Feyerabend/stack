#!/usr/bin/env python3
"""Every path the *prose* cites must exist in the tree the *reader* has.

The chapters are written from two vantage points at once, and the paths mean
different things in each:

  prose   — read by someone holding the companion repo, whose root contains
            `self/`, `optimize/` and `prove/`.  They have no `07/`, no
            `self/tests/`, no SELFHOST.md.  A path they cannot `cd` into is a
            dead pointer, and it reads like a reference, which is worse than
            saying nothing.

Every \texttt{...} that looks like a path must resolve inside repo/, or inside
proof/, the Lean project that stands beside it, and every
`make X` must be a real target of the strand it belongs to.  `make -C book paths`.

Stubs used to be exempt: while a chapter was being written, its `\begin{stub}`
notes cited our tree freely (`07/`, `SELFHOST.md`) and were stripped before the
scan, because they were author notes that disappear when the chapter is done.
The book is now 0-stub, so the exemption is dropped and the *entire* file is
scanned — the guarantee "no private path or phase-number survives to the public
book" is machine-checked, and a dev path smuggled back in inside a new stub
fails the build like any other.

This exists because the old plan was a sentence in PATHS.md telling us to grep
before a release.  We did not grep before a release.
"""
import pathlib
import re
import sys

BOOK = pathlib.Path(__file__).resolve().parent.parent
REPO = BOOK.parent / "repo"          # the tree the reader actually gets
PROOF = "proof/"                     # the Lean project, beside repo/ in our tree

# \texttt{...} and \verb|...| — the two ways the prose sets a literal.
CITE = re.compile(r'\\texttt\{([^{}]*)\}|\\verb\|([^|]*)\|')

# Paths the reader does not have.  These are the dev tree and the plan documents:
# real things, in our checkout, that never ship.  Naming one in prose sends the
# reader looking for a document they were never given.
FORBIDDEN = re.compile(r'\b07/|\b08/|\bdev/|\bself/tests\b|\bself/vendor\b|make -C\b|'
                       r'\b(SELFHOST|OPTIMIZE|PROVE|LOG|AUDIT)\.md\b|\brepo/')

# `make lextest`, `make fixpoint` — cited in prose, must be a target somewhere.
MAKECMD = re.compile(r'^make ([a-z]+)$')


def _unescape(s: str) -> str:
    r"""LaTeX \_ is an underscore; \allowbreak is a zero-width break hint that
    lets a long path wrap at its slashes without changing the path, so strip it
    (with any whitespace the control word swallowed) before resolving."""
    s = re.sub(r'\\allowbreak\s*', '', s)
    return s.replace(r'\_', '_').replace(r'\%', '%')


def _targets() -> set[str]:
    out: set[str] = set()
    for mk in REPO.glob("*/Makefile"):
        out |= set(re.findall(r'^([a-z][\w-]*):', mk.read_text(), re.M))
    return out


def main() -> int:
    targets, bad = _targets(), []

    for tex in sorted((BOOK / "chapters").glob("*.tex")):
        # The whole file is scanned — stubs included (the book is 0-stub, and a
        # dev path re-introduced inside a stub must fail the build, not hide).
        prose = tex.read_text()
        for i, line in enumerate(prose.splitlines(), 1):
            for m in CITE.finditer(line):
                cite = _unescape(m.group(1) or m.group(2) or "").strip()
                if not cite:
                    continue
                where = f"chapters/{tex.name}:{i}"

                if FORBIDDEN.search(cite):
                    bad.append(f"{where}: prose cites {cite!r} — that is our tree, "
                               f"not the reader's.  They have self/, optimize/, "
                               f"prove/ and nothing above them.")
                    continue

                mk = MAKECMD.match(cite)
                if mk:
                    if mk.group(1) not in targets:
                        bad.append(f"{where}: prose says {cite!r}, but no strand "
                                   f"Makefile has that target — the reader types it "
                                   f"and gets 'No rule to make target'.")
                    continue

                # A path, as against a bare identifier: it has a separator, or it
                # names a file we can look for.  Anything else is just a word.
                if "/" not in cite:
                    continue
                root = REPO.parent if cite.startswith(PROOF) else REPO
                if not (root / cite.rstrip("/")).exists():
                    bad.append(f"{where}: prose cites {cite!r}, which does not exist "
                               f"in repo/ — the reader will go looking for it.")

    if bad:
        print("PROSE CITES PATHS THE READER DOES NOT HAVE:\n")
        for b in bad:
            print(f"  {b}")
        print(f"\n{len(bad)} dead citation(s).  The whole file is scanned now, "
              f"stubs included — no private path may reach the public book.")
        return 1

    print("prose paths: every citation in the book resolves in repo/")
    return 0


if __name__ == "__main__":
    sys.exit(main())
