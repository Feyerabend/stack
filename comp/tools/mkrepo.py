#!/usr/bin/env python3
"""
Generate the book's companion repository (`repo/`) from the development tree.

`repo/` is a *reader's* tree.  It is laid out by strand — self / optimize / prove —
and each strand is self-contained: the Lark compiler under `lark/`, the frozen
Python reference under `oracle/`, the differential harnesses under `harness/`, and
the corpus under `tests/` and `samples/`.  Nothing in it points outside itself.

The development tree is laid out by *history* instead: the Lark modules sit in
`self/`, the reference implementation in `07/src/`, the proofs in `formal/proof/`.
Both layouts are right for their readers, and neither can be the other.

So `repo/` is DERIVED.  Every file it holds is either

  * copied verbatim from the dev tree (the Lark modules, the oracle, the corpus,
    the samples, the proof kernel), or
  * copied with a mechanical path rewrite (the harnesses — a docstring that says
    `07/src/lexer.py` in the dev tree has to say `oracle/lexer.py` in `repo/`,
    because that is where the file actually is for the reader), or
  * hand-written and repo-only (README, Makefile, BASELINES.md, AUDIT.md — prose
    addressed to a reader, with no counterpart upstream).

Why this exists: `repo/` began as a hand-made copy, and by 2026-07-12 all thirteen
harnesses had drifted from their dev twins.  Some of the drift was improvement that
never made it back; some was a fix applied to one copy and not the other; and 22
comments still pointed at `07/src`, a directory the reader does not have.  A copy
that must be edited in two places is edited in one.

Usage:
    python3 tools/mkrepo.py            # regenerate repo/ from the dev tree
    python3 tools/mkrepo.py --check    # verify repo/ matches; exit 1 if it drifted
"""

from __future__ import annotations
import argparse, difflib, io, pathlib, re, shutil, sys, tokenize

ROOT = pathlib.Path(__file__).resolve().parent.parent   # stack/lark
REPO = ROOT / "repo"                                     # the generated reader tree
DEV  = ROOT / "dev"                                      # the working tangle we read from
#   07/ 08/ self/ prove/ formal/  all live under DEV; REPO is derived from them.
# NB: the path-*rewrite* rules below (e.g. `ROOT / "07" / "tests"` → `ROOT / "tests"`)
# match text inside the copied harness files and describe the READER tree — they are
# unaffected by where the dev tree sits on disk, so they still say ROOT, not DEV.


# ── What is derived, and from where ───────────────────────────────────────────

SELF_MODULES = ["lex", "parse", "types", "tast", "infer", "cek", "emit_c"]
OPT_MODULES  = ["lex", "parse", "types", "tast", "infer", "tac", "lower", "opt",
                "emit_tac_c"]

# The oracle each strand needs.  `self` runs the AST→C path (emit_c_ast + the CEK
# runtime); `optimize` additionally needs the TAC middle end and its emitter.
SELF_ORACLE = ["cek.py", "infer.py", "lexer.py", "parser.py", "tree.py", "ty.py",
               "typed_tree.py", "emit_c_ast.py", "cek.c", "cek.h", "larkrun.c"]
OPT_ORACLE  = SELF_ORACLE + ["tac.py", "lower.py", "opt.py", "emit_tac_c.py",
                             "cfg.py", "liveness.py", "asm.py", "coloring.py",
                             "igraph.py", "regalloc.py", "riscv_asm.py",
                             "riscv_vm.py", "tac_vm.py"]

# Harnesses, and which strand ships each.  These are the only rewritten files.
SELF_HARNESS = ["lex_difftest.py", "parse_difftest.py", "infer_difftest.py",
                "cek_difftest.py", "emit_c_difftest.py", "typecheck_difftest.py",
                "bootstrap.py", "bootstrap_tc.py",
                # tast.lark's header tells the reader to run this.  It was not
                # shipped, so the pointer dangled: a module that says "run me like
                # this" and names a file that is not there.
                "tast_smoke.py"]
OPT_HARNESS  = ["lower_difftest.py", "opt_difftest.py", "emit_tac_c_difftest.py",
                "optcompiler_difftest.py", "bootstrap_opt.py",
                "tast_smoke.py", "tac_smoke.py",   # same: cited by tast/tac.lark
                # This strand ships the whole front end — the optimizer lowers a
                # *typed* AST, so `lex`, `parse` and `infer` are all on its path —
                # and each of those modules' headers says to run its differential.
                # Without these, they said so into thin air.  It also means a reader
                # here can check the front end they are optimizing, rather than
                # taking it on faith.
                "lex_difftest.py", "parse_difftest.py", "infer_difftest.py"]

# The prove strand is shaped differently from the other two.  There is no Lark port
# of the refinement checker — it is Python only — so the strand has no `lark/`; it
# ships the checker as its `oracle/`, the verification suite as `fixtures/`, and the
# harnesses that judge it.  The oracle is the *refinement fork*: the whole compiler
# (the checker runs the front end and, for the erasure claim, the evaluator) plus the
# three modules that are the refinement layer proper.
PROVE_ORACLE  = OPT_ORACLE + ["refine.py", "solver.py", "pred.py"]

# Only the harnesses a reader can actually run in a self-contained strand.  Left
# behind in the dev tree on purpose: `conservative_difftest.py` and `drift.py` compare
# the fork against the *frozen* oracle and so need two trees, which a single strand is
# not; `invariants.py` and `robust_sweep.py` sweep the general corpus, which this strand
# does not carry.  What ships needs only the fork and the fixtures: the verification
# suite (`prove_difftest`), the witness that a proof means no crash (`adversary`), and
# the soundness fuzz of the solver itself (`solver_fuzz`).
PROVE_HARNESS = ["prove_difftest.py", "adversary.py", "solver_fuzz.py"]

# Hand-written and repo-only — prose addressed to a reader, with no counterpart in
# the dev tree.  Generation must never touch these; the assertion in main() is the
# guard.  (Paths, not names: `prove/lcore/core/Makefile` is the kernel's own build
# file and *is* derived, while `prove/Makefile` is the strand's and is not.)
KEEP = {
    "README.md", "Makefile", ".gitignore",
    "self/README.md", "self/Makefile",
    "optimize/README.md", "optimize/Makefile",
    "prove/README.md", "prove/Makefile",
    "self/harness/BASELINES.md", "self/harness/AUDIT.md",
    "optimize/harness/BASELINES.md",
}


# ── Milestone jargon ──────────────────────────────────────────────────────────
#
# The dev tree talks in milestones — "SELFHOST M7.4", "OPTIMIZE §8b", "F2⁺".  That
# vocabulary indexes SELFHOST.md / OPTIMIZE.md / LOG.md, which are *our* plan
# documents: they are not in the reader's tree and never will be.  A label that
# points at a document you cannot open is worse than no label; it reads like a
# reference and resolves to nothing.  So the dev tree keeps its milestones (LOG.md
# depends on them) and they are stripped on the way out, in favour of saying which
# part of the compiler is meant.
#
# The guard at the bottom of this section fails the build if a milestone survives.

# The plan sections, and the two milestones that became names for whole artifacts.
_JARGON = [
    # Module headers: "(SELFHOST milestone M3, first slice: the port of …)" → "(The port of …)"
    (re.compile(r'\(SELFHOST milestone M[0-9.]+'
                r'(?:,\s*(?:first|second|third)\s+slice|,\s*slice\s*[0-9])?'
                r'\s*[:—-]?\s*'), '('),
    # Harness docstrings.
    (" (SELFHOST M1)", ""),
    (" (SELFHOST M2)", ""),
    (" (SELFHOST M4, slice 1)", ""),
    (" (SELFHOST M5, the F2 half)", ""),
    (" (SELFHOST M5.5 / F2⁺)", ""),
    ("(SELFHOST M3, slice 3 —\n", "(\n"),
    ("(SELFHOST M7, slice 2 —\n", "(\n"),
    ("(SELFHOST M7, slice 3 —\n", "(\n"),
    ("(SELFHOST M7, slice 4 —\n", "(\n"),
    ("(SELFHOST M7.5 /\nOPTIMIZE §9.4, claim 1 — the behavioral pipeline).",
     "(the behavioral pipeline)."),
    ("(SELFHOST M7.5 / OPTIMIZE §9.4, claim 2 — the capstone).", "(the capstone)."),
    # §7 of SELFHOST.md is the running list of language findings — Lark's warts.
    ("(SELFHOST §7 — ", "("),
    ("(Language finding, logged in SELFHOST §7.)", "(A known wart of the language.)"),
    (re.compile(r',\s*SELFHOST §7\)'), ')'),
    (re.compile(r'\(SELFHOST §7[^)]*\)'), '(a known wart of the language)'),
    ("logged in SELFHOST §7", "a known wart of the language"),
    ("see SELFHOST §7 / LOG.md", "a known wart of the language"),
    ("SELFHOST §7 / M1", "a known wart of the language"),
    ("a SELFHOST §7 finding", "a known wart of the language"),
    ("SELFHOST §7 and self/tests/AUDIT.md", "AUDIT.md"),
    ("see SELFHOST §7", "a known wart of the language"),
    ("SELFHOST §7", "a known wart of the language"),
    # OPTIMIZE.md's sections.  Each of these cites a section *as justification*, so
    # dropping the citation is right where the sentence already carries the reason,
    # and the reason has to be restated where it does not.
    ("OPTIMIZE occurs-check note", "the occurs-check note"),
    ("the strongest M7.4 obligation (OPTIMIZE.md §9)", "the strongest obligation"),
    ("This was OPTIMIZE.md §8's motivated first target",
     "This was the optimization work's first target"),
    ("It also checks OPTIMIZE §9.4 claim 1 directly",
     "It also checks the behavioral claim directly"),
    ("own ~7300-line source (OPTIMIZE §8).", "own ~7300-line source."),
    ("ONE monotonic counter,\n   OPTIMIZE §8e)", "ONE monotonic counter)"),
    ("its choice, §9.5. *)", "its choice. *)"),
    ("A byte-match against the oracle is the M7.1 check.",
     "A byte-match against the oracle is the check."),
    ("is O(log n) (OPTIMIZE §8b) —", "is O(log n) —"),
    ("(OPTIMIZE §8b residual)", "(a residual)"),
    ("performance characteristic (OPTIMIZE.md),", "performance characteristic,"),
    ("This was OPTIMIZE.md", "This was the optimization work"),
    # Bare section numbers — same problem, and the sentence always carries the point
    # without them.  (§7 = the language findings; §8a/§8b = the two arena walls;
    # §9.x = the optimizing compiler's obligations.)
    ('the §7 "build the output, print once" idiom',
     'the "build the output, print once" idiom'),
    ("dodge the §7 occurs gap", "dodge the occurs gap"),
    ("(balanced join, §8a, to dodge", "(balanced join, to dodge"),
    ("(* §8b template (types.lark's red-black Subst) adapted",
     "(* The red-black template (types.lark's Subst) adapted"),
    ("see the §8b note above", "see the note above"),
    ("expect the §8a/§8b arena wall", "expect the arena wall"),
    ("(§8a) the emitter's", "(a) the emitter's"),
    ("(§8b) the infer pass's", "(b) the infer pass's"),
    ("The §8b fix", "The second fix"),
    ("# §9.4 claim 1 report:", "# Behavioral report:"),
    ("(* §8b hot path.", "(* Substitution hot path."),

    # The fixpoints, which the dev tree calls F2 / F2⁺ / O5′.
    ("F2 bootstrap fixpoint — the two-stage", "The bootstrap fixpoint — the two-stage"),
    ('description="F2 bootstrap fixpoint"', 'description="bootstrap fixpoint"'),
    ("This packages the F2 milestone (true self-hosting)", "This packages true self-hosting"),
    ("F2⁺ native fixpoint — the", "Native fixpoint — the"),
    ("the stronger F2⁺ fixpoint", "the stronger fixpoint"),
    ('description="F2+ typechecking native fixpoint"',
     'description="typechecking native fixpoint"'),
    ("O5′ fixpoint — the self-hosted OPTIMIZING compiler reproduces itself",
     "The self-optimizing fixpoint — the OPTIMIZING compiler reproduces itself"),
    ("and on the F2\n(C) backend", "and on the\n(C) backend"),
    ("F2 closed the bootstrap with", "The bootstrap fixpoint closed with"),
    ("the emit half of true self-hosting, F2.", "the emit half of true self-hosting."),
    ("first light toward the meta-circular interpreter F1.",
     "first light toward the meta-circular interpreter."),
    ("O5′ / M7 builds a self-hosted OPTIMIZING", "This strand builds a self-hosted OPTIMIZING"),
    # What is left: bare milestone numbers used as names for parts of the compiler.
    ("As with M2/M4/M5/M7.2,", "As with the parser, evaluator, C emitter and lowerer,"),
    ("As with M2/M4,", "As with the parser and evaluator,"),
    ("As with M2/M3,", "As with the parser and type checker,"),
    ("M3's infer.lark is NOT on M4's", "infer.lark is NOT on the evaluator's"),
    ("infer.lark is NOT on M5's critical path", "infer.lark is NOT on the emitter's critical path"),
    ("the M3 pipeline", "the type checker's pipeline"),
    ("M3's pipeline", "the type checker's pipeline"),
    ("other M3 modules", "the other type-checker modules"),
    ("the M3 differential", "the type-checker differential"),
    ("the whole M3 vocabulary", "the whole type vocabulary"),
    ("the M7 pipeline", "the optimizing pipeline"),
    ("the M7 middle end", "the middle end"),
    ("the M7 concatenation", "the concatenation"),
    ("Every earlier M7 differential", "Every earlier differential"),
    ("the M5 float_to_bits idiom", "the float_to_bits idiom"),
    ("matches the M5 float lesson", "matches the C emitter's float lesson"),
    ("(the M5 idiom)", "(the same idiom the C emitter uses)"),
    ("deferred to M7.2", "deferred to the lowerer"),
    ("M7.2 differential", "lowerer differential"),
    ("repr caveat, M7.2", "repr caveat"),
    ("the M7.1 check", "the byte-match check"),
    ("(green since M7.1)", "(already green)"),
    ("(already green at M7.1)", "(already green)"),
    ("the strongest M7.4 obligation", "the strongest obligation"),
    ("opt.lark is M7.4, not yet", "opt.lark is not yet"),
    ("`inferProgram` (M7.5) produces", "`inferProgram` produces"),
    ("(M5.5 wart)", "(an affine wart)"),
    ("the M0 bet", "the bet"),
    ("Same M0 IO idiom", "The same IO idiom"),
    ("the M1 bet", "the bet"),

    # ── The oracle and the corpus ─────────────────────────────────────────────
    # These two file classes are *copies*: the oracle from `07/src`, the corpus
    # from `07/tests`.  Neither was ever run through this table (the oracle only
    # had its paths fixed; the corpus was copied byte-for-byte), so their comments
    # still cite the plans.  They are the last dead references in the tree.
    #
    # Two things here are NOT jargon and must survive: `-O0`..`-O4` are real
    # optimization levels the reader passes on the command line, and `O4` names a
    # real tier in `LEVELS`.  Only the *increments* — a numbering that lives in the
    # plan document — are dead.  So `O4 increment 2` becomes `-O4`, and bare `O4`
    # is left exactly where it is.
    ("(the M7.0 oracle)", "(the oracle)"),
    ('differentially checked (SELFHOST.md M7 / OPTIMIZE.md §9 "O5′").',
     "differentially checked."),
    ("Correctness contract (OPTIMIZE.md §2, §6):", "Correctness contract:"),
    ("divergent (OPTIMIZE.md §8).", "divergent."),
    ("not 0) — see OPTIMIZE.md §8d.", "not 0)."),
    ("Tier-4 instruction selection (OPTIMIZE.md §4).",
     "Tier-4 instruction selection."),
    ("Tier-4 branch layout (OPTIMIZE.md §4).", "Tier-4 branch layout."),
    # Banner comments and docstring underlines are ruled to a column.  Deleting a
    # citation out of one leaves the rule short, so these three re-rule themselves.
    ("# -- CSE eligibility invariant (OPTIMIZE.md §8d item [4]) ---------------------",
     "# -- CSE eligibility invariant ------------------------------------------------"),
    ("Why this exists (OPTIMIZE.md O4 increment 2)\n"
     "--------------------------------------------",
     "Why this exists\n"
     "---------------"),
    ("_rt_string_to_int_raw\n        (§8d [5a]); the float",
     "_rt_string_to_int_raw;\n        the float"),
    ("REPRESENTATION CONTRACT (OPTIMIZE.md §8d item [5], part a) —",
     "REPRESENTATION CONTRACT —"),
    ("CONTRACT (OPTIMIZE §8d [5a]):", "CONTRACT:"),
    ("CONTRACT (OPTIMIZE §8d [5b]):", "CONTRACT:"),
    ("COVERAGE GAP (OPTIMIZE §8d [5c]):", "COVERAGE GAP:"),
    ("flag is enabled\n    (OPTIMIZE.md O4 increment 2). The",
     "flag is enabled.\n    The"),
    # The plan numbered its increments; the reader has only the levels.
    (re.compile(r'(?<![-\w])O([0-4]) increment [0-9]'), r'-O\1'),
    # The corpus.
    ("String decomposition primitives (self-hosting M0 + M4)",
     "String decomposition primitives"),
    ("the self-host lexer\n           (M0) and float literals in the "
     "meta-circular evaluator (M4).",
     "the self-hosted lexer\n           and float literals in the "
     "meta-circular evaluator."),
    ("optimizer (OPTIMIZE.md §8d, item [2]).", "optimizer."),
    ("(self-hosting M0)", "(for self-hosting)"),
    ("(self-host M0)", "(for self-hosting)"),
    # The bootstrap harness cites the work log, which is not in the reader's tree.
    ("; see LOG.md.", "."),
    # The two smoke drivers.
    ("Smoke test for the typed AST (SELFHOST M3, slice 2 — tast.lark).",
     "Smoke test for the typed AST (tast.lark)."),
    ("Smoke test for the TAC IR (SELFHOST M7, slice 1 — tac.lark).",
     "Smoke test for the TAC IR (tac.lark)."),
    ("the M3 pipeline is assembled", "the pipeline is assembled"),
    ("the M7 pipeline is assembled", "the pipeline is assembled"),
    ("oracle it will be diffed against at M7.2.",
     "oracle it is diffed against by `make emittactest`."),
    # opt.py's header still carries the status notes it was built against — and they
    # are not just dead, they are now false: every level is populated.
    ("        copy prop, DCE, CSE.   [populated in milestone O1]\n"
     "  -O2+: Tier-2/3/4.            [later milestones]",
     "        copy prop, DCE, CSE.\n"
     "  -O2+: Tier-2/3/4."),
    ("added to cek.py/.c +\n     infer.py alongside this milestone)",
     "added to cek.py/.c +\n     infer.py alongside this module)"),
    # `O5′` was the plan's name for the fixpoint.  The fixpoint is a thing the reader
    # can watch happen — `make fixpoint` prints it — so it keeps the name it earns.
    ("O5′ fixpoint — the self-hosted OPTIMIZING compiler reproduces itself",
     "The fixpoint — the self-hosted OPTIMIZING compiler reproduces itself"),
    ('description="O5\' optimizing-compiler fixpoint"',
     'description="optimizing-compiler fixpoint"'),
    ('print(f"\\nO5\' FIXPOINT REACHED —', 'print(f"\\nFIXPOINT REACHED —'),

    # ── The prove strand's plan document (PROVE.md) and its version sequence ──────
    # The refinement work was built in tight version steps (V1, V1′, V2.0 … V2.4c, V3)
    # indexed by PROVE.md.  A reader has neither the document nor a use for the sequence
    # — only the fact each step established.  So the provenance is dropped and the fact
    # kept, generically.  Order matters: compound and parenthetical forms are consumed
    # before a bare tag can be left stranded, and every parenthetical rule fires before
    # the bare-tag rules so a dropped label never becomes a dangling "(a later version)".
    #
    # A handful of comments lean on the version *sequence* for their sense — they
    # contrast one stage with another ("what V2.2 needs and V2.1 did not"), or read as
    # a bare gesture once the tag is a generic placeholder ("the V2.2 index").  A
    # generic rule cannot make those read well; each is retimed to the fact it states,
    # by hand, before the generic rules below would strand it.
    ("exactly as before V2.4b.", "exactly as before."),
    ("V2.1 builds and *checks* these; V2.2 is what hands them",
     "these equations are built and *checked* here; a separate step hands them"),
    ("flattened (PROVE.md V2.4c step 3 Part B).", "flattened."),
    ("`bsorts` is what V2.2 needs and V2.1 did not:",
     "`bsorts` is what the measure-into-logic step needs that the bare structural pass did not:"),
    ("binders no types at all, in V1, V2.0 and V2.1.",
     "binders no types at all, in the earlier versions."),
    ("and — the V2.2 index — which measure", "and — the measure index — which measure"),
    ("traits and impls (the V2.2″ hole)", "traits and impls (an open hole)"),
    ("which is why V2.2 could leave the solver untouched and V2.4 cannot.",
     "which is why the earlier Int-measure support could leave the solver untouched "
     "and the Bool-measure support cannot."),
    # A stale block: it is headed "WHAT V1 DOES NOT DO" and lists "No MEASURES", but the
    # checker shipped here HAS measures (the machinery below).  Left as-is it would tell
    # the reader the opposite of what their own copy does.  Retimed to the checker's two
    # real limits, with the dev-note-to-self ("say it plainly — …") dropped.
    (re.compile(r'WHAT V1 DOES NOT DO.*?Only V3 \(soundness in lcore\) upgrades that\.',
                re.DOTALL),
     'WHAT THIS CHECKER DOES NOT DO:\n\n'
     '  - No refinement INFERENCE.  A position with no annotation gets `{v : b | true}`,\n'
     '    which proves nothing and demands nothing.  Unannotated code therefore produces\n'
     '    unproved obligations wherever a builtin has a precondition — that is not the\n'
     '    checker failing, it is the checker declining to guess.\n'
     '  - No proof of the CHECKER ITSELF.  The guarantee is "checked by a trusted tool",\n'
     '    not "checked by a proven tool"; the soundness proof lives separately, in the\n'
     '    lcore metatheory, and is not what runs when this checker runs.'),
    # A malformed cross-reference in the source, "§V<n>", that neither the § rule (which
    # wants a lowercase head) nor the version rule catches cleanly on its own.
    ("PROVE §V2.5", "the refinement notes"),
    ("V2.1 declared the measure; V2.2 shows its equations to the solver.",
     "One stage declares the measure; another shows its equations to the solver."),
    # A progress "thermometer": a fixture whose proved-count climbed 0 → 1 → 3 across
    # three version stages.  Flattened token-by-token, the same placeholder would report
    # both "1 of 3" and "3 of 3" — self-contradictory.  Restated as the final fact and
    # what unlocks it (`size` read as a measure, not a function).
    (re.compile(r'The borrow idiom, and the row that has moved once per rung.*?'
                r'V2\.2: 3 of 3\.', re.DOTALL),
     'The borrow idiom — the row that earns all three of its proofs only once the\n'
     '    # checker can see through the tuple pattern AND read `size` as a fact.  Refined\n'
     '    # tuple components carry the facts to the CONSUMER (`take(b2, 0)`); the PRODUCER\'s\n'
     '    # body needs `size(Buf(n)) == n`, which a plain function cannot supply.'),
    #
    # Header labels: "(* PROVE V2.0 — refined products", "(* PROVE V2.4c step 1 — …".
    (re.compile(r'\(\*\s*(?:PROVE(?:\.md)?\s*)?V[0-9][0-9a-z.′″‴]*'
                r'(?:\s+step\s+[0-9]+[a-z]?(?:\s+Part\s+[A-Z])?)?\s*[—-]\s*'), '(* '),
    # Provenance tacked onto the end of a label with a comma — "… — 34, PROVE V2.4c
    # step 3 Part B." — is dropped comma and all, so the label keeps only its own words.
    (re.compile(r',\s*PROVE(?:\.md)?\s+V[0-9](?:\.[0-9a-z]+)*[\'′″‴]*'
                r'(?:\s+steps?\s+[0-9]+[a-z]?(?:\s+Part\s+[A-Z])?)?'), ''),
    # "PROVE.md V1.4" / "PROVE V1 steps 1–2" / "PROVE V2.4c step 3 Part B" as an inline
    # phrase.  The token consumes a trailing letter ("V2.4c", not "V2.4" + stray "c").
    (re.compile(r'\bPROVE(?:\.md)?\s+V[0-9](?:\.[0-9a-z]+)*[\'′″‴]*'
                r'(?:\s+steps?\s+[0-9]+[a-z]?(?:\s+Part\s+[A-Z])?)?'),
     'the refinement work'),
    # Parenthetical provenance anywhere: "(V2.2)", "(PROVE.md V2.1)", "(PROVE.md §0.1)",
    # "(V2.4c step 3 Part B)", "(V2.4c step 5: `lt(t, b)`)" — one nested paren allowed.
    (re.compile(r'\s*\((?:PROVE(?:\.md)?\s+)?(?:V[0-9]|§[0-9])[0-9a-z.′″‴]*'
                r'(?:[^()]*\([^()]*\))*[^()]*\)'), ''),
    # Temporal clauses that only fix a moment in the sequence: "since V2.0", "before
    # V2.4b", "until V2.3", "as of V2.4".  The version token is `V[0-9](?:\.[0-9a-z]+)*`
    # — each dot must be FOLLOWED by an alphanumeric, so a sentence-ending period ("…
    # before V2.4b.") is left alone rather than swallowed; and the surrounding space is
    # horizontal only ([^\S\n]), so the clause can never reach across a newline and eat
    # the code line beneath it.
    (re.compile(r'[^\S\n]*(?:—[^\S\n]*)?(?:since|before|until|as of|after|by)[^\S\n]+'
                r"V[0-9](?:\.[0-9a-z]+)*['′″‴]*(?:[^\S\n]+step[^\S\n]+[0-9]+[a-z]?)?"
                r'[^\S\n]*(?:—[^\S\n]*)?'), ' '),
    # PROVE.md § still cited without a version.
    (re.compile(r'\s*\(PROVE §[0-9a-z.′″‴]+[^)]*\)'), ''),
    (re.compile(r'PROVE(?:\.md)?\s*§[0-9a-z.′″‴]+'), 'the refinement notes'),
    (re.compile(r'\bPROVE\.md\b'), 'the refinement notes'),
    # A version tag used as an ADJECTIVE — "the V2.3 shape", "the V1 distinction" — has
    # to lose the tag WITHOUT stranding an article ("the a later version shape") or
    # doubling one ("the the first version distinction").  When "the"/"The" runs
    # straight into a tag that is qualifying a following word, the tag simply drops and
    # the article keeps its noun.
    (re.compile(r"\b([Tt]he)\s+V[0-9](?:\.[0-9a-z]+)*['′″‴]*"
                r"(?:\([a-z]\)(?:/\([a-z]\))*)?"
                r"(?:\s+step\s+[0-9]+[a-z]?(?:\s+Part\s+[A-Z])?)?\s+(?=[A-Za-z])"),
     r'\1 '),
    # Bare tags used as the name of a development stage.  V1/V1′ is the first checker,
    # V3 the (separate) soundness proof, and every V2.x a later refinement stage.
    # The trailing "(?!\.[0-9a-z])" lets "V2." end a sentence while still refusing to
    # bite "V2" out of "V2.4"; a bare following period is punctuation, not a tag.
    (re.compile(r"(?<![\w.])V1['′](?![\w])(?!\.[0-9a-z])"), 'the first version'),
    (re.compile(r"(?<![\w.])V1(?![\w])(?!\.[0-9a-z])"), 'the first version'),
    (re.compile(r"(?<![\w.])V3(?![\w])(?!\.[0-9a-z])"),
     'a machine-checked soundness proof'),
    (re.compile(r"(?<![\w.])V2(?:\.[0-9a-z]+)*['′″‴]*"
                r"(?:\([a-z]\)(?:/\([a-z]\))*)?"
                r"(?:\s+step\s+[0-9]+[a-z]?(?:\s+Part\s+[A-Z])?)?(?![\w])(?!\.[0-9a-z])"),
     'a later version'),

    # ── Catch-alls ────────────────────────────────────────────────────────────
    # LAST, and they must stay last: a section citation that no rule above has
    # given a *reason* for degrades to a vague gesture at "the optimization notes".
    # Anything reaching this far is a citation the sentence can survive losing.
    (re.compile(r'\(OPTIMIZE(?:\.md)? §[0-9a-z.]+\)'), '(the optimization notes)'),
    (re.compile(r'\((OPTIMIZE\.md)\)'), '(the optimization notes)'),
    (re.compile(r'OPTIMIZE(?:\.md)? §[0-9a-z.]+'), 'the optimization notes'),
    # A bare section number, with the document left implicit ("…, §8d)").  It is a
    # cross-reference to the same missing plan; the sentence around it always states
    # the fact already, so the citation just goes.
    (re.compile(r'\s*\(§[0-9a-z.]+\s*\[[0-9a-z]+\]\)'), ''),
    (re.compile(r',\s*§[0-9a-z.]+\s*\[[0-9a-z]+\]'), ''),
    (re.compile(r',\s*§[0-9a-z.]+(?=[).])'), ''),
    (re.compile(r'\s*\(§[0-9a-z.]+\)'), ''),
    (re.compile(r'\s*\(see §[0-9a-z.]+\)'), ''),
]

# A milestone that reaches a reader is a dead reference.  Fail rather than ship one.
# `-O0`..`-O4` are deliberately absent: they are flags, not milestones.  `PROVE.md`
# is the prove strand's plan document, and it indexes its history by version tag
# (`V1.4`, `V2.2′`, and the primed variants) — both are dead pointers for a reader.
_MILESTONE = re.compile(r'\bSELFHOST\b|\bOPTIMIZE\b|\bPROVE\.md\b|\bLOG\.md\b|'
                        r'\bmilestones?\b|(?<![-\w])O[0-9] increment|'
                        r'(?<![A-Za-z0-9_])M[0-9](?:\.[0-9]+)*(?![A-Za-z0-9_])|'
                        r"(?<![A-Za-z0-9_])V[0-9](?:\.[0-9]+)*[′″‴]*(?![A-Za-z0-9_])|"
                        r"(?<![A-Za-z0-9_])F[12]⁺?(?![A-Za-z0-9_])|O5['′]|§[0-9]")


# Not every § is jargon.  `coloring.py` and `igraph.py` cite Appel's *Modern
# Compiler Implementation* §11.1/§11.4 for the graph-coloring algorithm they
# implement — a citation of the ordinary kind, to a book the reader can actually
# open.  It is the plan documents that the reader has no copy of, not the
# literature.  So real citations are masked out before the rules run (one of the
# catch-alls below would otherwise eat "§11.4" for lunch) and restored after.
_LITERATURE = re.compile(r'(Appel|Muchnick|Pierce|Implementation\*,)(\s*)§')
_MASK = "\x00"


def dejargon(text: str, what: str) -> str:
    text = _LITERATURE.sub(lambda m: m.group(1) + m.group(2) + _MASK, text)
    if what == "solver.py":
        # solver.py numbers its OWN sections with § — banners ("# -- §3.  The Omega
        # test"), a two-column docstring map, and inline back-references ("(§3.1)").
        # A reader has the file open and can follow every one, so by the same
        # principle that keeps AUDIT.md's self-references, they stay.  Mask them so
        # the plan-doc catch-alls below don't eat them.  The file's one pointer into
        # a document the reader lacks is on line 1 (PROVE.md), and it is caught by
        # the PROVE rule on the word, not the §.
        text = text.replace("from scratch (PROVE.md V1 step 3, §2).", "from scratch.")
        text = text.replace("§", _MASK)
    for pat, rep in _JARGON:
        text = pat.sub(rep, text) if hasattr(pat, "sub") else text.replace(pat, rep)
    m = _MILESTONE.search(text)
    if m:
        line = text[:m.start()].count("\n") + 1
        raise SystemExit(
            f"mkrepo: {what}:{line}: milestone jargon survived — {m.group(0)!r}\n"
            f"  {text.splitlines()[line - 1].strip()}\n"
            f"  Add a rule to _JARGON in tools/mkrepo.py: the reader has no "
            f"SELFHOST.md/OPTIMIZE.md to look it up in.")
    return text.replace(_MASK, "§")


# ── The rewrite ───────────────────────────────────────────────────────────────

# In the dev tree the harnesses walk up to `stack/lark` and reach sideways into
# `07/src`.  In a strand they are already standing in the right place.
HEADER = '''HERE  = pathlib.Path(__file__).resolve().parent   # <strand>/harness
ROOT  = HERE.parent                              # <strand>/
SELF  = ROOT / "lark"                            # the compiler, written in Lark
SRC   = ROOT / "oracle"                          # the Python reference implementation'''

_HEADER_LINE = re.compile(r'^(?:HERE|SELF|ROOT|SRC)\s*=.*$')

SUBS = [
    # Corpus roots: the dev tree reaches into 07/, a strand owns its own copy.
    (re.compile(r'ROOT / "07" / "tests"'),   'ROOT / "tests"'),
    (re.compile(r'ROOT / "07" / "samples"'), 'ROOT / "samples"'),
    # Prose signposts.  These are the ones that were simply *wrong* for a reader:
    # `07/src` does not exist in the companion repo.
    (re.compile(r'\.\./07/src'),      'oracle'),
    (re.compile(r'\b07/src\b'),       'oracle'),
    (re.compile(r'\b07/tests\b'),     'tests'),
    (re.compile(r'\b07/samples\b'),   'samples'),
    # `python3 self/tests/foo.py` is how you invoke a harness in the dev tree;
    # `python3 harness/foo.py` is how you invoke it in a strand.
    (re.compile(r'\bself/tests/'),    'harness/'),
    (re.compile(r'\bself/tests\b'),   'harness'),
    # A Lark module lives in `self/` upstream and in `lark/` here.  Only rewrite
    # the prose form: the code form is `SELF / "lex.lark"` and needs no change.
    (re.compile(r'(?<![\w/"])self/(\w+\.lark)'), r'lark/\1'),
    # `make -C self lextest` is how you run a target from the dev tree's root.  A
    # reader is standing *in* the strand, so it is just `make lextest`.
    (re.compile(r'make -C self (\w+)'), r'make \1'),
    # …and this one cites `optsmoke`, a target that does not exist in either tree.
    # (It never did — the dev Makefile has no such rule.)  Describe, don't cite.
    ("a hand-built TAC so `make -C self\n   optsmoke` runs end-to-end.",
     "a hand-built TAC so the smoke main runs end-to-end."),
]


# A Lark module's header comment ends with how to run its smoke main, which in the
# dev tree reaches up and across:  python3 ../07/src/cek.py lex.lark
# From a strand root both halves move:  python3 oracle/cek.py lark/lex.lark
SMOKE = (re.compile(r'\.\./07/src/cek\.py (\w+\.lark)'), r'oracle/cek.py lark/\1')


def _prose(out: str) -> str:
    for pat, rep in SUBS:
        out = pat.sub(rep, out) if hasattr(pat, "sub") else out.replace(pat, rep)
    if "07/" in out or "self/tests" in out:
        stray = [ln for ln in out.splitlines() if "07/" in ln or "self/tests" in ln]
        raise SystemExit("rewrite left a dev-tree path behind:\n  " + "\n  ".join(stray))
    return out


def rewrite(src: str, what: str = "?") -> str:
    """Dev-tree harness source -> the same harness, addressed to a strand."""
    lines = dejargon(src, what).splitlines(keepends=True)

    # Replace the contiguous HERE/SELF/ROOT/SRC block with the strand-relative one.
    first = next((i for i, ln in enumerate(lines) if _HEADER_LINE.match(ln)), None)
    if first is None:
        raise SystemExit("no HERE/SELF/ROOT/SRC block found — rewrite rules are stale")
    last = first
    while last + 1 < len(lines) and _HEADER_LINE.match(lines[last + 1]):
        last += 1
    lines[first:last + 1] = [HEADER + "\n"]
    return _prose("".join(lines))


def rewrite_lark(src: str, what: str = "?") -> str:
    """A Lark module is copied unchanged except for the signposts in its header
    comment: it cites the Python function it ports, says how to smoke-run itself,
    and labels itself with a milestone.  All three name things — a path, a plan —
    that do not exist in the reader's tree."""
    pat, rep = SMOKE
    return _prose(pat.sub(rep, dejargon(src, what)))


# The prove harnesses do not share the self/optimize header shape.  They compute
# `ROOT = __file__.parent.parent` — which is `08` in the dev tree and the strand root
# in `repo/` (both are two levels up from a harness file), so ROOT needs no rewrite —
# and then reach into `ROOT / "src"` for the checker and `ROOT.parent / "prove"` for the
# fixtures.  In the strand those become `oracle/` and the strand's own `fixtures/`.
PROVE_SUBS = [
    # Code: where the checker and the fixtures live.
    (re.compile(r'ROOT / "src"'),           'ROOT / "oracle"'),
    (re.compile(r'ROOT\.parent / "prove"'), 'ROOT / "fixtures"'),
    # Prose: how you invoke a harness, and where the fixtures are.
    (re.compile(r'\b08/tests/(\w+\.py)'),   r'harness/\1'),
    (re.compile(r'make -C 08 (\w+)'),       r'make \1'),
    (re.compile(r'\blark/prove/'),          'fixtures/'),
    (re.compile(r'(?<![\w/])prove/(\d)'),   r'fixtures/\1'),   # "prove/01_bounds"
    # The `ROOT = …parent.parent` line carries a "# .../lark/08" locator comment; in a
    # strand that directory is the strand root, not the dev fork.
    (re.compile(r'\.\.\./lark/08\b'),       '.../prove'),
    # A note that only means something inside the dev tree: it tells a maintainer this
    # suite never reaches into the frozen 07/ oracle the way the differential harnesses
    # do.  The reader has neither 07/ nor the fork/oracle split, so the whole line goes.
    (re.compile(r'\n⛔ Reads 07/ for nothing at all\.[^\n]*'), ''),
]


def rewrite_prove(src: str, what: str = "?") -> str:
    """A prove-strand harness, addressed to a reader.  Same idea as `rewrite`, but the
    prove harnesses carry their own two-line path preamble (no `lark/`), so there is no
    HERE/SELF/ROOT/SRC block to swap — only the reaches into `src` and `prove` to move,
    and the plan-document jargon to strip."""
    out = dejargon(src, what)
    for pat, rep in PROVE_SUBS:
        out = pat.sub(rep, out)
    if "08/" in out or "07/" in out:
        stray = [ln for ln in out.splitlines() if "08/" in ln or "07/" in ln]
        raise SystemExit("prove rewrite left a dev-tree path behind:\n  "
                         + "\n  ".join(stray))
    return out


# ── Generation ────────────────────────────────────────────────────────────────

# The oracle is copied byte-for-byte — it is the frozen reference, and we do not
# touch `07/src` for anything, least of all a comment.  But its *comments* still
# name dev-tree paths ("the eventual self-hosted `self/emit_tac_c.lark`"), and a
# reader has no `self/` next to their `oracle/`.  So the one dead signpost is
# rewritten on the way out.  Code is untouched: `self/<name>.lark` appears in these
# files only in prose — nothing in the oracle opens a Lark module by that path.
_ORACLE_SIGNPOST = re.compile(r'(?<![\w/"])self/(\w+\.lark)')


def _codeshape(text: str) -> list[tuple[int, str]]:
    """The file with all of its prose blanked out: every token's (kind, text),
    except that comments and docstrings contribute their kind and nothing else.

    This is what lets us edit the oracle's *comments* with a straight face.  The
    oracle is the frozen reference the whole differential method rests on, and the
    one thing that must be true of the copy in `repo/` is that it computes exactly
    what `07/src` computes.  So: rewrite the prose, then check that the code did
    not move.  If a rule ever reaches past a comment and into a string literal that
    the program actually uses — a pass name, a format, an error message — the shape
    changes and generation stops."""
    shape: list[tuple[int, str]] = []
    prev = tokenize.NEWLINE            # a string here would be a docstring
    for tok in tokenize.generate_tokens(io.StringIO(text).readline):
        if tok.type in (tokenize.COMMENT, tokenize.NL):
            continue                           # prose (comments) and blank/comment-line
                                               # breaks: their COUNT is not code, and
                                               # trimming a three-line comment to one
                                               # must not read as the code moving.  Code
                                               # merged INTO a comment is still caught —
                                               # the code tokens simply vanish below.
        elif tok.type == tokenize.STRING and prev in (
                tokenize.NEWLINE, tokenize.NL, tokenize.INDENT, tokenize.DEDENT):
            shape.append((tok.type, ""))       # a docstring: prose, not code
        else:
            shape.append((tok.type, tok.string))
        prev = tok.type
    return shape


def rewrite_oracle(text: str, what: str = "?") -> str:
    """The oracle is copied, not maintained here — but its comments still speak the
    dev tree's language: they name `self/emit_tac_c.lark` (a path the reader does
    not have) and cite the plan documents by milestone (documents the reader does
    not have either).  Both are rewritten on the way out.  `07/src` itself is never
    touched: it is frozen, and un-freezing it to fix a comment would re-open three
    fixpoints."""
    out = _prose(_ORACLE_SIGNPOST.sub(r'lark/\1', dejargon(text, what)))
    if out != text and _codeshape(out) != _codeshape(text):
        raise SystemExit(
            f"mkrepo: {what}: a rewrite rule changed the oracle's CODE, not just "
            f"its comments.\n  The oracle is the frozen reference — only its prose "
            f"may differ from 07/src.\n  Narrow the offending rule in _JARGON.")
    return out


def plan() -> dict[str, str]:
    """The whole of repo/'s derived content, as {repo-relative path: text}."""
    out: dict[str, str] = {}

    def copy(dst: str, src: pathlib.Path) -> None:
        out[dst] = src.read_bytes().decode("utf-8", errors="surrogateescape")

    for strand, modules, oracle, harness in (
        ("self",     SELF_MODULES, SELF_ORACLE, SELF_HARNESS),
        ("optimize", OPT_MODULES,  OPT_ORACLE,  OPT_HARNESS),
    ):
        for m in modules:
            out[f"{strand}/lark/{m}.lark"] = rewrite_lark(
                (DEV / "self" / f"{m}.lark").read_text(), f"{m}.lark")
        for f in oracle:
            src = DEV / "07" / "src" / f
            if f.endswith(".py"):
                out[f"{strand}/oracle/{f}"] = rewrite_oracle(src.read_text(), f)
            else:
                copy(f"{strand}/oracle/{f}", src)
        for f in harness:
            out[f"{strand}/harness/{f}"] = rewrite(
                (DEV / "self" / "tests" / f).read_text(), f)
        # The corpus is the same for both strands: it is what both are tested on.
        # Its *comments* head each file with what the test is for, and two of them
        # said what milestone it unblocked — so the corpus gets the jargon pass too.
        # Only comments carry it; a Lark comment is lexed away, so no test changes.
        for p in sorted((DEV / "07" / "tests").rglob("*.lark")):
            rel = p.relative_to(DEV / "07" / "tests")
            out[f"{strand}/tests/{rel}"] = dejargon(p.read_text(), str(rel))
        for p in sorted((DEV / "07" / "samples").rglob("*.lark")):
            out[f"{strand}/samples/{p.name}"] = dejargon(p.read_text(), p.name)

    # prove: the refinement subsystem (Part III's chapters on the checker), then the
    # metatheory (the lcore kernel and the Lark soundness proof).
    #
    # The refinement fork is a whole compiler; the checker is copied like the other
    # oracles, comments de-jargoned, code guarded unchanged.  The harnesses move their
    # two reaches (into the checker, into the fixtures) and lose their plan-document
    # citations.  The fixtures are Lark source — only their comments carry jargon, and
    # a Lark comment is lexed away, so no claim in the suite changes.
    for f in PROVE_ORACLE:
        src = DEV / "08" / "src" / f
        if f.endswith(".py"):
            out[f"prove/oracle/{f}"] = rewrite_oracle(src.read_text(), f)
        else:
            copy(f"prove/oracle/{f}", src)
    for f in PROVE_HARNESS:
        out[f"prove/harness/{f}"] = rewrite_prove(
            (DEV / "08" / "tests" / f).read_text(), f)
    for p in sorted((DEV / "prove").glob("*.lark")):
        out[f"prove/fixtures/{p.name}"] = dejargon(p.read_text(), p.name)

    # the lcore kernel, the object language, and the Lark formalisation.
    proof = DEV / "formal" / "proof"
    for p in sorted((proof / "code").rglob("*")):
        if p.is_file() and p.suffix not in (".o",) and p.name not in ("lcore", ".DS_Store"):
            copy(f"prove/lcore/{p.relative_to(proof / 'code')}", p)
    for p in sorted((proof / "lark").iterdir()):
        if p.is_file() and p.suffix != ".pdf":
            copy(f"prove/lark-formal/{p.name}", p)
    copy("prove/lcore-README.md", proof / "README.md")
    return out


# ── The one thing two hand-written files may not disagree about ───────────────

# BASELINES.md exists in both trees and is *not* generated: the dev copy and the
# reader's copy address different audiences and carry different prose.  But they
# quote the same numbers, and a pin that says 33 in one file and 34 in the other
# is worse than no pin — both look authoritative.  (This is not hypothetical: on
# 2026-07-12 the dev copy still said `cektest` 33 ok, a day after the harness fix
# that made it 34.)  So the prose may diverge; the pins may not.
# There is one pin file in the dev tree and one per strand in the reader's, because
# a strand that cannot tell you what its own tests should print is not standing on
# its own.  Every strand pin must agree with the dev pin for the same target.
DEV_BASELINES  = DEV / "self" / "tests" / "BASELINES.md"
REPO_BASELINES = [REPO / "self" / "harness" / "BASELINES.md",
                  REPO / "optimize" / "harness" / "BASELINES.md"]

_ROW = re.compile(r'^\|\s*`([\w-]+)`\s*\|\s*(?:\*\*|__)(\d+) ok / (\d+) fail / (\d+) skip(?:\*\*|__)')
_SHA = re.compile(r'`([0-9a-f]{8})`')

# ...except these two.  `lextest` and `parsetest` lex and parse the *compiler's own
# source* as well as the corpus, so their file count is however many modules the
# tree happens to hold: twelve in `self/`, seven in the `self` strand, nine in the
# `optimize` strand.  Their counts are supposed to differ, and are not comparable.
# Every other harness reads only the shared corpus, so its count is.
CORPUS_IS_TREE_SHAPED = {"lextest", "parsetest"}


def _pins(path: pathlib.Path) -> tuple[dict[str, str], set[str]]:
    counts, text = {}, path.read_text()
    for line in text.splitlines():
        m = _ROW.match(line)
        if m:
            counts[m.group(1)] = f"{m.group(2)}/{m.group(3)}/{m.group(4)}"
    return counts, set(_SHA.findall(text))


# The generated files are de-jargoned by construction (dejargon() refuses to emit a
# milestone).  The hand-written ones — the READMEs, the Makefiles, BASELINES, AUDIT —
# are not generated, so nothing stops a milestone creeping back in.  Check them.
# (§-refs are allowed here: AUDIT.md cross-references its OWN sections, which a
# reader can follow.  What is banned is a pointer into a plan they do not have.)
_KEEP_JARGON = re.compile(r'\bSELFHOST\b|\bOPTIMIZE\b|\bLOG\.md\b|\bmilestones?\b|'
                          r'(?<![A-Za-z0-9_])M[0-9](?:\.[0-9]+)*(?![A-Za-z0-9_])|'
                          r"(?<![A-Za-z0-9_])F[12]⁺?(?![A-Za-z0-9_])|O5['′]")


# The generated files get their paths rewritten by _prose(), which *fails* if a
# dev-tree path survives.  The hand-written ones have no such protection, and drifted
# the same way three times: `make -C self bootstrap` (there is no `self/` to -C into
# — the reader is standing in it), `07/src`, `self/tests`.  A reader who types what
# the prose tells them to type gets "No rule to make target".  Same guard, same file.
_KEEP_DEVPATH = re.compile(r'make -C (?:self|07)\b|\b07/(?:src|tests|samples)\b|'
                           r'\bself/tests\b')


def check_jargon() -> list[str]:
    bad = []
    for rel in sorted(KEEP):
        path = REPO / rel
        if not path.exists():
            continue
        for i, ln in enumerate(path.read_text().splitlines(), 1):
            m = _KEEP_JARGON.search(ln)
            if m:
                bad.append(f"{rel}:{i}: milestone jargon {m.group(0)!r} — "
                           f"the reader has no plan document to look it up in")
            m = _KEEP_DEVPATH.search(ln)
            if m:
                bad.append(f"{rel}:{i}: dev-tree path {m.group(0)!r} — "
                           f"it does not exist in the reader's tree")
    return bad


def check_pins() -> list[str]:
    dev_counts, dev_shas = _pins(DEV_BASELINES)
    bad, rep_shas = [], set()
    for path in REPO_BASELINES:
        strand = path.relative_to(REPO).parts[0]
        counts, shas = _pins(path)
        rep_shas |= shas
        for target in sorted((set(dev_counts) & set(counts)) - CORPUS_IS_TREE_SHAPED):
            if dev_counts[target] != counts[target]:
                bad.append(f"{target}: dev says {dev_counts[target]}, "
                           f"{strand} strand says {counts[target]} (ok/fail/skip)")
    for sha in sorted(dev_shas ^ rep_shas):
        where = "dev only" if sha in dev_shas else "repo only"
        bad.append(f"sha {sha}: pinned in {where} — a re-pin reached one copy, not both")
    return bad


# A pin and a test target are two halves of one claim: the target measures, the row
# says what the measurement should be.  Half a claim rots in both directions, and this
# tree has now been bitten by each:
#
#   a target with no row   — nobody is watching it.  `parsetest` sat in the Makefile
#                            with no baseline and reported a FAIL at the default budget
#                            for who knows how long; it took a full-suite run to notice.
#   a row with no target   — nobody is re-measuring it.  The dev tree's `make test` ran
#                            five of its ten pinned targets, so the other five were
#                            pinned numbers that `make test` could never contradict.
#
# So: every target `test` runs must be pinned, and every pinned target must be one that
# `test` runs.  A number nobody re-measures is not a baseline, it is a souvenir.
_TEST_RULE = re.compile(r'^test:[ \t]*(.*)$', re.M)

# The `prove` strand has no BASELINES.md and needs none: its harness is pytest, which
# prints its own counts and fails loudly.  Pins exist for the differentials, whose
# skip counts are a judgement call.  A strand with no pin file is exempt, not delinquent.
WATCHED = [(DEV / "self" / "Makefile", DEV_BASELINES, "self (dev)")] + [
    (p.parent.parent / "Makefile", p, f"{p.relative_to(REPO).parts[0]} strand")
    for p in REPO_BASELINES]


def check_watched() -> list[str]:
    bad = []
    for makefile, baseline, where in WATCHED:
        if not (makefile.exists() and baseline.exists()):
            continue
        # Join line continuations first: a `test:` rule naming ten targets wraps, and a
        # regex that reads only the first physical line sees `\` as a target name and
        # the real ones as missing — wrong, and confidently so.
        m = _TEST_RULE.search(makefile.read_text().replace("\\\n", " "))
        if not m:
            bad.append(f"{where}: no `test:` rule — then what does `make test` run?")
            continue
        run = set(m.group(1).split())
        pinned = set(_pins(baseline)[0])
        for target in sorted(run - pinned):
            bad.append(f"{where}: `{target}` runs but is not pinned in "
                       f"{baseline.name} — an unwatched target is how a silent "
                       f"failure lives; give it a row")
        for target in sorted(pinned - run):
            bad.append(f"{where}: `{target}` is pinned in {baseline.name} but "
                       f"`make test` does not run it — a pin nothing re-measures "
                       f"cannot fail; add it to the `test:` rule")
    return bad


def main() -> int:
    ap = argparse.ArgumentParser(description="generate repo/ from the dev tree")
    ap.add_argument("--check", action="store_true",
                    help="verify repo/ matches the dev tree; do not write")
    args = ap.parse_args()

    want = plan()

    if args.check:
        drifted: list[str] = []
        for rel, text in sorted(want.items()):
            path = REPO / rel
            if not path.exists():
                drifted.append(f"{rel}: missing from repo/")
                continue
            have = path.read_bytes().decode("utf-8", errors="surrogateescape")
            if have != text:
                n = sum(1 for d in difflib.unified_diff(have.splitlines(),
                                                        text.splitlines(), n=0)
                        if d[:1] in "+-" and d[:3] not in ("+++", "---"))
                drifted.append(f"{rel}: {n} lines differ from the dev tree")
        pins = check_pins() + check_jargon() + check_watched()
        if drifted or pins:
            if drifted:
                print("DRIFT — repo/ is generated; edit the dev tree, then `make repo`:\n")
                for d in drifted:
                    print(f"  {d}")
                print()
            if pins:
                print("PINS DISAGREE — BASELINES.md is hand-written in both trees, "
                      "but the numbers must match:\n")
                for p in pins:
                    print(f"  {p}")
                print()
            print(f"{len(drifted)} file(s) drifted, {len(pins)} pin(s) disagree, "
                  f"{len(want)} checked")
            return 1
        print(f"repo/ is in sync with the dev tree ({len(want)} generated files, "
              f"pins agree)")
        return 0

    written = 0
    for rel, text in sorted(want.items()):
        path = REPO / rel
        assert rel not in KEEP, f"generator would clobber hand-written {rel}"
        path.parent.mkdir(parents=True, exist_ok=True)
        old = path.read_bytes() if path.exists() else None
        new = text.encode("utf-8", errors="surrogateescape")
        if old != new:
            path.write_bytes(new)
            written += 1
    print(f"repo/: {len(want)} generated files, {written} updated")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
