"""
Drift check — 08/src is a *fork* of the frozen oracle 07/src, not an edit of it.

Every file in 08/src must be byte-identical to its 07/src twin unless this axis
has a declared reason to have changed it. The two tables below are that
declaration, and they are the honest statement of how large the refinement
extension has grown:

    EXTENDED — modules copied from 07/src that PROVE.md has since changed.
    ADDED    — modules that exist only in 08/src (refine.py, solver.py, ...).

Anything drifting that is not named here is a bug: either an accidental edit, or
an extension nobody wrote down. A file that vanishes from 08/src is a bug too.

    python3 08/tests/drift.py          # or: make -C 08 drift

⛔ This check never touches 07/src. If a run of *anything* modifies 07/src, three
fixpoints (49a4921c, 829410dc, f1dedfa9) and both BASELINES.md re-open. See
PROVE.md §0.1.
"""

from __future__ import annotations
import hashlib, pathlib, sys

ROOT   = pathlib.Path(__file__).resolve().parent.parent   # .../lark/08
ORACLE = ROOT.parent / "07" / "src"                       # frozen — read only
FORK   = ROOT / "src"

# Modules this axis has deliberately extended: name -> why.
# One line each; the tests and the comments in the module say the rest.
EXTENDED: dict[str, str] = {
    "tree.py":        "TRefine and MeasureDecl: refined types and measures",
    "parser.py":      "refined types, and `measure`",
    "infer.py":       "erases refinements; stricter rules for impls, Copy, `let` order, imports and names",
    "typed_tree.py":  "which type variable each parameter of a type is, and the type of a constructor",
    "cek.py":         "`min` and `max`; `==` and `<` on strings and data; Floats of 32 bits; imports once",
    "asm.py":         "a Float too big for 32 bits written as inf",
    "emit_c_ast.py":  "imports once, and the type of each constructor, for cek.c",
    "cek.h":          "the type of a constructor",
    "repl.py":        "initial_env takes no machine",
    "cek.c":          "the same as cek.py",
    "lower.py":       "calls, names, comparison and show by type, so that compiled programs do as cek.py",
    "opt.py":         "keeps a closure in a top-level `let`; constants as wide as the target's",
    "emit_tac_c.py":  "`__lark_div_zero`, and Floats as in cek.py",
    "tac_vm.py":      "`__lark_div_zero`, Floats as in cek.py, and `let` order",
    "riscv_vm.py":    "`__lark_div_zero`, and Floats as in cek.py",
    "riscv_asm.py":   "a label for `__lark_div_zero`",
}

# Modules that exist only in the fork: name -> why.
ADDED: dict[str, str] = {
    "pred.py":   "the predicate language: QF-UFLIA terms and formulas",
    "solver.py": "the decision procedure: congruence closure + Omega, DPLL(T) "
                 "on top — from scratch, no Z3",
    "refine.py": "the VC generator: bidirectional check/synth, subtyping as "
                 "entailment; the only module that asks solver.valid()",
}


def sha(p: pathlib.Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()[:8]


def files(d: pathlib.Path) -> set[str]:
    return {
        p.name for p in d.iterdir()
        if p.is_file() and not p.name.startswith(".")
    }


def main() -> int:
    oracle, fork = files(ORACLE), files(FORK)
    problems: list[str] = []

    missing = sorted(oracle - fork)
    for name in missing:
        problems.append(f"MISSING   {name}  — in 07/src, absent from 08/src")

    added = sorted(fork - oracle)
    for name in added:
        if name in ADDED:
            print(f"  added     {name:<16} {sha(FORK / name)}  — {ADDED[name]}")
        else:
            problems.append(f"UNDECLARED {name} — new in 08/src, not in ADDED")

    same = extended = 0
    for name in sorted(oracle & fork):
        a, b = sha(ORACLE / name), sha(FORK / name)
        if a == b:
            if name in EXTENDED:
                problems.append(
                    f"STALE     {name} — listed EXTENDED but identical to 07/src"
                )
            same += 1
        elif name in EXTENDED:
            print(f"  extended  {name:<16} {a} -> {b}  — {EXTENDED[name]}")
            extended += 1
        else:
            problems.append(
                f"DRIFT     {name} — differs from 07/src ({a} -> {b}) "
                f"and is not in EXTENDED"
            )

    print(
        f"\n  {same} identical, {extended} extended, "
        f"{len(added)} added, {len(missing)} missing"
    )
    if problems:
        print("\n  drift check FAILED:")
        for p in problems:
            print(f"    {p}")
        return 1
    print("  drift check clean — the fork is where it says it is.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
