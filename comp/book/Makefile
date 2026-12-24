.PHONY: all book cover clean

TECTONIC := tectonic

all: book cover

book: main.pdf

cover: cover.pdf

# Flat front cover, PDF only — same page size as main.pdf.
cover.pdf: cover.tex woodlark.jpeg
	$(TECTONIC) cover.tex

# Three passes: emit main.idx, format it into main.ind (tectonic bundles no
# makeindex), then re-run to typeset the index. tools/mkidx.py is a small,
# dependency-free makeindex substitute (borrowed from no4).
#
# main.pdf depends on cover.pdf: main.tex \includepdf's it as page 1, so the
# cover is built first and the single main.pdf carries the cover with it. No
# external PDF-merge tool — the join happens inside tectonic, which keeps the
# book's own hyperlinks, TOC, and index live.
main.pdf: main.tex chapters/*.tex references.bib tools/mkidx.py cover.pdf
	@python3 tools/checkpaths.py
	@python3 tools/checkrefs.py
	$(TECTONIC) --keep-intermediates main.tex
	@if [ -f main.idx ]; then python3 tools/mkidx.py main.idx main.ind; \
	 else echo "no \\index entries yet — skipping index pass"; fi
	$(TECTONIC) --keep-intermediates main.tex

# What is left to write.
.PHONY: todo
todo:
	@grep -c 'begin{stub}' chapters/*.tex

# Every path the prose cites must exist in the tree the reader is given — which is
# `repo/`, not this one.  Stub blocks are exempt: they are notes to us.  Runs with
# the build, because a dead pointer in prose is a defect like any other, and the
# previous policy ("grep before a release", PATHS.md) was not run before a release.
.PHONY: paths
paths:
	@python3 tools/checkpaths.py

# A chapter number is a fact about main.tex, not about the chapter.  Prose that
# types "Chapter~7" goes wrong silently the day a chapter moves, and LaTeX never
# complains about a numeral.  So the prose says \ref, and this says so too.
.PHONY: refs
refs:
	@python3 tools/checkrefs.py

clean:
	rm -f main.pdf main.aux main.log main.toc main.out main.idx main.ilg main.ind main.bbl main.blg
	rm -f cover.pdf
