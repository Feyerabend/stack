#!/usr/bin/env python3
r"""Cross-references in the prose must be \ref, not typed numerals.

A chapter number is not a fact about a chapter.  It is a fact about where the
chapter currently sits in main.tex, and it changes whenever a chapter is added,
dropped or moved.  Prose that says "Chapter~7" is asserting the position of
another chapter from a place that cannot see it, and it stays green — LaTeX has
no complaint to make about a number — while quietly becoming wrong.

So: every cross-reference in the prose is a \ref to a label, and this script
fails the build on the numeral.  It also checks the other half of the deal, which
is easy to forget: that every label a \ref names actually exists somewhere.

Stub blocks are exempt, like everywhere else — they are notes to the author and
they are deleted as the chapters get written.

    make -C book refs      (and it runs with the build)
"""
import pathlib
import re
import sys

BOOK = pathlib.Path(__file__).resolve().parent.parent

STUB = re.compile(r'\\begin\{stub\}.*?\\end\{stub\}', re.S)

# The numerals we refuse.  "Chapter~7", "Chapters 2 and 6", "Part~II",
# "Section~3.1", "Appendix~A", "Table~2" — all of them positions, all of them
# something \ref knows and the author does not.
NUMERAL = re.compile(
    r'\b(Chapters?|Parts?|Sections?|Appendix|Appendices|Tables?|Figures?)'
    r'[~ ]+(?:\d+(?:\.\d+)*|[IVX]+|[A-C])\b')

LABEL = re.compile(r'\\label\{([^}]+)\}')
REF = re.compile(r'\\(?:ref|pageref|autoref)\{([^}]+)\}')


def main() -> int:
    bad: list[str] = []
    labels: set[str] = set()
    refs: list[tuple[str, str]] = []

    tex = sorted((BOOK / "chapters").glob("*.tex")) + [BOOK / "main.tex"]

    for f in tex:
        raw = f.read_text()
        labels |= set(LABEL.findall(raw))
        # Blank the stubs, keeping line numbers.
        prose = STUB.sub(lambda m: "\n" * m.group(0).count("\n"), raw)
        for i, line in enumerate(prose.splitlines(), 1):
            where = f"{f.relative_to(BOOK)}:{i}"
            for m in NUMERAL.finditer(line):
                bad.append(f"{where}: {m.group(0)!r} is typed, not referenced — "
                           f"use \\ref{{...}}; the number moves when the book does")
            for m in REF.finditer(line):
                refs.append((where, m.group(1)))

    for where, name in refs:
        if name not in labels:
            bad.append(f"{where}: \\ref{{{name}}} names a label that does not exist "
                       f"— it will typeset as '??'")

    if bad:
        print("CROSS-REFERENCES:\n")
        for b in bad:
            print(f"  {b}")
        print(f"\n{len(bad)} problem(s).  Stub blocks are exempt.")
        return 1

    print(f"cross-references: {len(refs)} \\ref, all resolved; no typed numerals "
          f"in prose")
    return 0


if __name__ == "__main__":
    sys.exit(main())
