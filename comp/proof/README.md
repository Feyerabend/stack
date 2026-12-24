# proof

Machine-checked proofs about two small languages: **Lark**, a functional language with
refinement types, and **lcore**, a proof kernel for Martin-Löf type theory (MLTT) and
homotopy type theory (HoTT). This is a Lean project of its own: nothing else in the repository
needs it, and it can be left alone by anyone without Lean. The book *Lark Builds Itself* tells the
story in its last part.

## The idea

- **lcore is the object of study.** It is small enough to read, and HoTT can be built into
  the kernel itself.
- **Lean is the metalanguage.** It is used to prove theorems *about* Lark and *about* the
  rules of lcore.

Lean cannot take the place of lcore as a kernel for HoTT. Identity proofs are unique in Lean,
so univalence with its computation rule is contradictory there (`Proof/Identity.lean`). The
cubical kernel is therefore a program written in Lean, not a library of Lean theorems.

## Running it

You need Lean 4.37.1 (without Mathlib), a C compiler and Python 3.

```
lake build                 # checks all the Lean proofs
./lcore-hott/run.sh        # the extended kernel, and the loops on the circle
./lcore-cubical/run.sh     # the cubical kernel, where funext and ua are definitions
./lark-check/run.sh        # checks Lark files with the proved type checker
```

These also use the rest of the repository, and write nothing there.

```
./lcore-probes/run.sh      # tries three proofs of Empty on lcore, which must reject them
./lark-probes/run.sh       # runs a shadowing program in every Lark runtime
./lark-check/run.sh stack  # also compares with Lark's own checker on every Lark file
```

## Contents

| Path | Contents |
|---|---|
| `Proof/Kernel.lean` | Three rules that would each make a kernel like lcore contradictory |
| `Proof/Identity.lean` | Identity proofs are unique in Lean; univalence with β gives `False` |
| `Proof/Lark.lean` | The core of Lark with recursion, datatypes and arithmetic: substitution lemmas, progress, determinism |
| `Proof/Descend.lean` | The refinement relation in its ∀ form, and the safety theorems |
| `Proof/CEK.lean` | The CEK machine, with a proof that it follows the reduction relation `Step` |
| `Proof/Lists.lean` | Lists with refined fields; insertion sort is proved correct |
| `Proof/Quicksort.lean` | Quicksort: it always halts, and the answer is right |
| `Proof/Linear.lean` | A decision procedure for linear inequalities (Fourier–Motzkin), with a soundness proof |
| `Proof/Checker.lean` | The type checker for the Lark model. Whatever it accepts has a derivation |
| `Proof/Measure.lean` | Measures on datatypes, such as the length of a list, and proofs of what is promised about them |
| `Proof/Total.lean` | Functions that recurse on a part of their argument always give an answer |
| `Proof/Equations.lean` | Expressions whose value is certain to exist, and calculation with them |
| `Proof/Simplify.lean` | Simplification by unfolding definitions, choosing cases and using known equations |
| `Proof/Theorems.lean` | A small kernel for theorems about Lark programs. What it accepts is true when the program runs |
| `Proof/CheckerTests.lean` | Programs that the checker accepts, and faulty ones that it rejects |
| `Proof/TypeTheory.lean` | The type theory of lcore as an object: terms, computation steps and rules |
| `Proof/Model.lean` | A model in which types are relations between terms |
| `Proof/Consistency.lean` | Every rule holds in the model, so `Empty` has no closed proof |
| `Proof/Audit.lean` | The build fails if a listed theorem rests on `sorry` or an unexpected axiom |
| `lark-check/` | Reads Lark files, translates them into programs for the checker, checks them and the theorems in them, can run them, and can write the theorems for lcore |
| `lark-probes/` | A program where a parameter shadows its function, run in every copy of the CEK and TAC machines |
| `lcore-probes/` | Three closed terms that would prove `Empty` if a rule were too generous |
| `lcore-hott/` | A copy of lcore where `ua` and `S1` can be used, with a proof that the loops on the circle are the integers |
| `lcore-cubical/` | A cubical kernel written in Lean, where the same theorems are proved without axioms |

## Lark

### The language and its machine

The model covers functions, `let`, `if`, recursion, pairs and recursive datatypes with
`match`. Arithmetic and comparisons are included, and a refinement may mention the integer
variables in the context, as in `max : (x : Int) → (y : Int) → {v : Int | x ≤ v ∧ y ≤ v}`.

- `safety`: a program with a derivation never gets stuck.
- `int_sound`: if it answers with an integer, the integer satisfies its type.
- `exists_form_fails`: with recursion, the ∃ form of the refinement relation is wrong. The
  theorems use the ∀ form.
- `cek_iff_step`: the machine halts with a value that reads back as `w` exactly when `Step`
  reduces the program to the value `w`.
- `stuck_iff_done`: the machine never gets stuck; if it has no next step, it is finished.
- `loop_never_halts`: a program that loops in `Step` loops in the machine too.

### Sorting

The fields of a datatype may have refinements with integer parameters, so `sorted n` can be the
type of a sorted list whose elements are at least `n`.

- `sort_correct`: insertion sort always gives an answer, and it is the input in ascending order.
- `join_sound`: joining two sorted lists on either side of a pivot gives a sorted list.
- `quick_correct`: the same as `sort_correct`, for quicksort.
- `quick_eq_sort`: the two give the same answers.
- `type_not_enough`: the type alone does not say that a sort is right. A program that always
  answers `Nil` has the same type. The rest is proved by following the evaluation.

### The type checker

`check e r` in `Proof/Checker.lean` is an ordinary program that answers yes or no.
`check_sound` says that every yes has a derivation, so `safety` applies. `check_int` states the
consequence for integers directly.

- A no means "no derivation found", not that the program is wrong. Nothing is proved about which
  programs are accepted.
- Only linear arithmetic is handled, and as if the numbers were fractions. Products of two
  variables, and conclusions that need the numbers to be whole, may be missed.

### Checking Lark files

`larkcheck FILE` reads an ordinary Lark file, translates it into a program for the checker, and
gives a verdict for each function and for the file as a whole: accepted, rejected or outside.
`larkcheck --run FILE` runs the program in the model. After `lake build` the program is
`.lake/build/bin/larkcheck`.

**What is proved.** `program_safe` says that an accepted program, once translated, never gets
stuck and that its answer satisfies its type. `matrix_correct` in `lark-check/Patterns.lean`
says that splitting up the patterns of a `match` always leads to the branch of the first row
that fits, with the right value for each name.

**What is tested but not proved.** The rest of the translation is tested against known verdicts
for 130 functions, measures and global values, 7 uses of the minus sign, and 43 runs that give the same
answers as Lark's interpreter. The verdicts are also compared with Lark's own checker
(`dev/08/src/refine.py`) on 302 distinct files:

| | Lark accepts | Lark cannot show everything | Lark refutes or gives a type error |
|---|---|---|---|
| accepted as a whole | 96 | 0 | 11 |
| rejected | 16 | 58 | 34 |
| partly outside | 40 | 14 | 29 |
| cannot be read | 0 | 0 | 4 |

The 11 and the 16 are listed with reasons in `lark-check/compare.py`. The 11 break rules that are
not checked here: affine use, and the requirement of a `Show` instance.

**Strings.** A string is its bytes. A refinement of a string is about its length, so
`string_length(s)` may be used in conditions. `string_index` and `string_slice` require the
bounds to lie within the string.

**Measures and functions in conditions.** A condition may use a `measure` on a variable:

```
fn append(xs : List(a), ys : List(a)) : {v : List(a) | len(v) == len(xs) + len(ys)} = …
```

The measure is computed for each value in the model, and what is promised about its answer is
proved by structural induction. A non-recursive function in a condition is replaced by its body.

**Outside the translation:**

- comparisons of strings, and conditions on floating-point numbers
- `trait`/`impl`, `import` and mutual recursion
- measures with several parameters, or on anything but variables
- recursive functions, function parameters, products and quotients in conditions

**Assumptions and limits:**

- The types of the built-in functions are assumed. The program is proved safe if they hold.
- Division always has an answer in the model. The translation adds the requirement that the
  denominator is not 0.
- `Int` is unbounded in the model, and floating-point numbers have no values there.
- Whether a program halts is checked only for the functions that theorems use. Affine use is not
  checked.
- There is no proved connection between the model and the code of the Lark compiler.

### Theorems in Lark files

A Lark file can hold theorems about its functions, with proofs. They are written between `(*|`
and `|*)`, which is a comment to Lark itself, and `larkcheck` checks them:

```
(*|
theorem append_nil(xs : List(Int)) : append(xs, Nil) = xs
  by induction xs with
  | Nil => compute
  | Cons(h, t) => compute, rewrite append_nil(t)
  end
|*)
```

A theorem holds for all values of its parameters. `=` means that both sides give the same value.
A condition may stand in front: `if sorted(xs) then sorted(insert(x, xs)) = true`.

| Step | Meaning |
|---|---|
| `compute` | Both sides become the same when they are computed as far as possible |
| `arith` | The sides are equal by linear arithmetic and the known facts |
| `rewrite t(a, b)` | Use the theorem `t`, from left to right. `rewrite <- t(a, b)` goes from right to left |
| `cases e with … end` | One proof for each form that the value of `e` can have |
| `induction x with … end` | As `cases x`, but the theorem may be used for the parts of `x`. Only as the first step |

Steps are separated by commas. A proof that ends with `rewrite` ends with a silent `compute`. If a step
fails, the answer gives its line, the reason, and what remains of the two sides.

`lark-check/theorems.lark` has 12 theorems, among them that `append` is associative, that
`reverse(reverse(xs)) = xs`, and that insertion sort gives a sorted list with the same elements.
`lark-check/false.lark` has 18 theorems that must be turned down: false ones, circular proofs,
and three that could be shown only if a function without an answer had one.

**What is proved.** `checkThms_ok` says that when the program runs in the model, by the relation
`Step`, its functions become values for which every accepted theorem is true. That includes that
the functions the theorems use always give an answer.

**What is not proved.** A theorem is turned into a function that gives the left side for
`true` and the right side for `false`, and it is that function the kernel speaks about. The
reading of the file and this translation are only tested.

**Limits:**

- Theorems are about functions at the top level, over `Int`, `Bool`, pairs and datatypes.
  Recursion must be on a part of the argument.
- A type variable cannot be a parameter type: `List(Int)`, but not `List(a)`.
- The type checker must accept both sides, so a division needs a denominator that is known not to
  be 0. The condition in front counts only for the left side.
- A parameter that is a function stands for functions that always give an answer.
- Global values that are not functions are not unfolded, and measures cannot be used.
- There is no search for proofs.

**A second kernel.** `larkcheck --lcore FILE` writes the theorems, with the types and functions they
use, as definitions for lcore. There a theorem is a type and its proof is a term: induction becomes
`indrec`, `rewrite` becomes transport along an equality, and `compute` becomes `refl`. lcore checks
the terms from scratch, so a proof that is written wrongly is turned down. What must be read is that
the types, the functions and the statements in the output say the same as the Lark file.

lcore accepts 7 of the 12 theorems in `lark-check/theorems.lark`, among them that `append` is
associative and that `reverse(reverse(xs)) = xs`, and all 14 in `lark-check/lcore.lark`. The other 5
are left out, with a comment that says why, since `arith`, arithmetic, comparisons and conditions
have no counterpart there. Of the theorems in `false.lark` two can be written, and lcore turns both
down. To check a file by hand:

```bash
cc -std=c11 -O2 -o /tmp/lcore lcore-hott/core/*.c
.lake/build/bin/larkcheck --lcore lark-check/theorems.lark | grep '^:let\|^data' | /tmp/lcore
```

## lcore

### The type theory is consistent

`Proof/TypeTheory.lean` states the rules with a single judgement, `Γ ⊢ a ≡ b ∶ A`, where `a ∶ A`
means `a ≡ a ∶ A`. They cover universes at all levels, Π, Σ, W, `Nat`, `Bool`, `Unit`, `Empty`,
`Sum`, `Id` with `J`, truncation and `funext`, with computation rules, and η for Π and Σ.
A type in the model is a relation that says which terms are equal elements of it, and `sound`
says that every rule holds there. It follows that:

- `consistent`: `Empty` has no closed proof.
- `nat_canonical`, `sum_canonical`: a closed term of type `Nat` computes to a number, and one of
  type `Sum A B` to `inl` or `inr`.
- `tt_ne_ff`: `true = false` cannot be proved.
- `no_type_in_type`: `Type_i` does not have type `Type_i`.
- `no_univalence`: `Nat = Sum Unit Nat` cannot be proved, although the types are equivalent. So
  univalence does not follow from the rules.

This is not a proof about the C code. The rules are written by hand after `check.c` and `eval.c`,
and it is not proved that the code accepts only what they allow. `ua`, `S1`, user-defined `data`
families, level variables, holes and type annotations are not included.

### Univalence and the circle as axioms

In `lcore-hott/`, `ua` works at every level, `uabeta` says that transport along `ua e` is the
function in `e`, and `S1ind` with `S1indloop` gives the circle a dependent eliminator.
`hott.lcore` proves:

- `typenotset`: `Type` is not a set.
- `loopsAreZ`: `Id S1 base base` is equal to the integers.
- `hom`: composing loops is adding integers.
- `loopne`: `loop` is not equal to `refl`.

The rules for `loop` and `ua` are axioms: equalities to transport along, not computation steps.
That they are not contradictory follows from known models of HoTT, not from any proof here.
`checks.txt` has 13 false theorems that the kernel must reject.

### The cubical kernel

In `lcore-cubical/`, an equality `Path A a b` is a function from an interval, written `<i> e`,
and `p @ r` reads the path at the point `r`. With `transp`, `hcomp` and `Glue`, what was an axiom
becomes a definition:

```
funext = \A B f g h. <i> \x. h x @ i
ua     = \A B e. <i> Glue B [~i → (A, e), i → (B, idEquiv B)]
```

The circle has the point `base` and the loop `loop i`. `Id A x y` is the equality of lcore, and
`J` on `refl` computes to its starting value.

| File | Contents |
|---|---|
| `equivalence.cub` | 11 definitions that the others build on, such as `isoToEquiv` |
| `demo.cub` | 73 definitions, among them `funext`, `ua`, `ua_beta`, `true_false`, `add_comm`, and `encode`, which counts the turns of a loop |
| `hott.cub` | 78 definitions: the theorems of `hott.lcore`, without axioms |
| `rules.cub` | The computation rules set against the formulas in the literature, at arbitrary types |
| `false.txt`, `hott-false.txt` | 195 and 13 false theorems, all of which must fail with a type error |

With `--sides`, the kernel also compares every result with its sides and checks its own normal
forms again. For `hott.cub` this takes too long: it has been done for the first 54 definitions,
which do not include the four theorems above.

**Limits:**

- Full univalence, that `ua` is itself an equivalence, is not proved.
- `glue` needs a known type: write `(glue … : T)` where it is not clear from the context.
- `unglue g` is not accepted on a side where the Glue type has already become `T`. Write
  `fst e g` there.
- It is proved that interval expressions (`IExp.eq_iff`) and sides (`Side.le_iff`) are compared
  correctly. The rest of the kernel is an ordinary program: that it accepts only valid proofs is
  tested, not proved. When its rules were changed one at a time, the tests noticed 190 of 205
  changes.

The rules follow Cohen, Coquand, Huber and Mörtberg, *Cubical Type Theory*, and Coquand, Huber
and Mörtberg, *On Higher Inductive Types in Cubical Type Theory*.
