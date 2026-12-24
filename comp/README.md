
## Companion to The Language Stack: From Silicon to Semantics

*Code Crafting no. 4, by Set Lonnert (2026)*


### Lark - Lambda Affine Resource Kernel

Lark is a small, serious, purely functional language: Hindley-Milner type
inference, affine ownership as a resource discipline (no GC, no mutation), traits
for structured polymorphism, and a CEK machine as its interpreter target. It was
built once from the silicon up in the previous book, *The Language Stack* (Code
Crafting no. 4). __This repository is the next book__ - the one where the finished
language goes on to build itself, optimize itself, and prove things about the
programs written in it.

Nearest existing language: OCaml without the imperative surface, with affine
ownership and traits added. Research precedent: Alms (Tov & Pucella, 2011).

### This is a working repository

It holds two trees, the machinery between them, and a Lean project beside them. **You
edit the development tree under `dev/`; a generator derives the reader's tree under
`repo/`.** They are never edited in the same place: `repo/` is regenerated from `dev/`, and the whole
book-and-code story is two commands - regenerate, then check that nothing drifted.

- [book/](./book/) - the book "Lark Builds Itself", LaTeX source and PDF - cites repo/ paths only
- [repo/](./repo/) - the reader's companion tree - GENERATED from dev/, never hand-edited
- [dev/](./dev/) - the working tangle - this is where code is actually written
- [proof/](./proof/) - proofs in Lean about Lark and lcore, and `larkcheck`, which checks theorems about Lark programs
- [tools/](./tools/) - mkrepo.py (the generator) and larkview.py (the offline source viewer)

Two documents beside them hold for the whole: [AIMS.md](./AIMS.md) (the north star) and
[ORACLE.md](./ORACLE.md) (what has been done to the reference compiler, and which of its
faults are known). The working notes are in [dev/notes/](./dev/notes/), and are not part of
the reader's tree.

### The map

There are two books and a workshop. The first book, *The Language Stack*, builds a language
from the silicon up and has its code in `ch01`-`ch12` and `lark/`, one level above this
folder. The second, *Lark Builds Itself*, is this folder. The workshop is `dev/`.

Three programs here check proofs, and they are easy to mix up:

| Program | What it checks | Why believe it |
|---|---|---|
| `refine.py` (`dev/08/`) | that a Lark program keeps the conditions written in its types | it is __tested__, hard |
| `lcore` (`dev/formal/`) | proofs written by hand, such as Lark's type soundness | it is small, and is read |
| `larkcheck` (`proof/`) | the same as `refine.py`, for a part of Lark, and theorems about programs | it is __proved__, in Lean |

### `dev/` - where the code lives

The development tree is laid out by *history*, not by strand. Six folders:

* [dev/07/](./dev/07/) --
              the frozen Python reference compiler - the ORACLE.  Borrowed from
              the earlier book. A sealed, complete Lark (lexer -> parser ->
              type checker -> CEK interpreter -> TAC IR -> RV32 backend ->
              C runtime -> REPL -> nine samples), plus a Raspberry Pi Pico 2 / 2W
              (RP2350, RISC-V) firmware build.  Every claim in Parts I and II is
              "the port agrees with 07", so it is changed only when it is wrong,
              and every change is written down.  See dev/07/README.md and ORACLE.md.

* [dev/08/](./dev/08/) --
             the refinement-checker fork of the oracle - 07's type checker grown
              until it discharges refinement obligations ({v:Int | v > 0} and the
              like).  The subject of Part III.  See dev/08/README.md.

* [dev/self/](./dev/self/) --
              the self-hosted compiler: the oracle rewritten in Lark itself, file
              for file (lex.lark, parse.lark, infer.lark, cek.lark, ...), plus the
              optimizer modules and the differential harnesses that hold it against
              07.  The subject of Part I and Part II.

* [dev/prove/](./dev/prove/) --
              the verification corpus: 177 refinement fixtures, most of them pairs of
              a safe program and a mutant carrying one real bug.  See dev/prove/README.md.

* [dev/formal/](./dev/formal/) --
              the machine-checked metatheory: formal/proof/ holds the lcore proof
              kernel and the type-soundness proof of Lark, checked by lcore itself.

* [dev/notes/](./dev/notes/) --
              the running log and the plans of the three strands: LOG.md,
              SELFHOST.md, OPTIMIZE.md, PROVE.md.


### `repo/` - the reader's tree (generated)

`repo/` is what the book cites and what will go public. It is laid out by *strand*,
one self-contained tree per part of the book, and it is __derived from `dev/`__ by
`tools/mkrepo.py` - every file is either copied verbatim, copied with a mechanical
path rewrite (a harness docstring that says `dev/07/src/lexer.py` upstream must say
`oracle/lexer.py` for the reader), or a hand-written repo-only file (the READMEs,
Makefiles, and baselines). Do not edit it by hand; run `make repo`.

```
repo/self/       Can a language build itself?                         (Part I)
repo/optimize/   Can it be made fast without changing what it means?  (Part II)
repo/prove/      What can it actually promise?                        (Part III)
```

Each strand has the same shape - `oracle/` (the Python reference), `lark/` (the
Lark subject), `samples/`, `harness/` (the differentials), a `Makefile`, and a
`README.md` - and each is meant to be read and run entirely on its own.

### Quick start

From the top level, `make help` lists every target:

```sh
make repo      # regenerate repo/ from dev/            (tools/mkrepo.py)
make check     # fail if repo/ drifted, then run the book's path & ref lints
make book      # build the book PDF (runs the lints, then tectonic)
make prove     # run the refinement checker over all 177 fixtures
make formal    # check the Lark soundness proof
make test      # check + prove + formal
make lean      # check the proofs in proof/ and run its probes (needs Lean)
```

`make lean` is not a part of `make test`, since it is the only target that needs Lean.

Each strand under `repo/` and each folder under `dev/` also has its own `Makefile`
(`make help` lists its targets) and its own `README.md` describing what is in it
and what the code does.

### Further reading

- [AIMS.md](./AIMS.md) - the teaching aim the whole book is measured against
- [dev/formal/proof/README.md](./dev/formal/proof/README.md) - the lcore MLTT kernel and the soundness proof
- [proof/README.md](./proof/README.md) - what has been proved in Lean, and what has not
- [ORACLE.md](./ORACLE.md) - the frozen reference and every change made to it since the freeze

### License

To the extent possible under law, Set Lonnert has waived all copyright and
related or neighboring rights to Lark. The work is dedicated to the public
domain under the Creative Commons CC0 1.0 Universal dedication; see the
`LICENSE` file or <https://creativecommons.org/publicdomain/zero/1.0/>.
