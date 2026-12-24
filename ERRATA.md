## Errata: *The Language Stack*

Corrections to the printed book. Page numbers are the ones printed on the page.

| Edition | ISBN              |
|---------|-------------------|
| First   | 978-91-8134-444-8 |
| Second  | 978-91-8134-438-7 |

| # | Where                            | Edition       | What                                          |
|---|----------------------------------|---------------|-----------------------------------------------|
| 1 | §11.7; §13.5                     | both; second  | The affine check does not cover every program |
| 2 | §7.2, p. 127; §13.1, p. 206      | both; second  | The back ends do not agree on every program   |
| 3 | §6.2, p. 109                     | both          | Listing 6.5 binds two names in the wrong order|
| 4 | §13.1; §6, p. 116                | second        | The run-time match trap can be reached        |
| 5 | §13.6, p. 214; Chapter 12        | second; both  | The proof kernel had five holes, not three    |

The examples are complete programs. To run one, save it as `x.lark` and, in
[`lark/09`](./lark/09/):

```bash
python3 src/cek.py x.lark
```

`src/tac_vm.py` and `src/riscv_vm.py` take the same argument, and
`make cekbuild FILE=x.lark` runs the C machine.



### 1. The affine check does not cover every program

*§11.7 (p. 185 in the first edition, p. 189 in the second), and §13.5, p. 213.*

The book says of "used at most once" that the checker proves it for every
program, and Chapter 13 repairs the one exception it found, capture by a lambda.
Three other ways to use an `IO` value twice are still accepted.

*A generic function.* A type variable counts as copyable, and nothing stops it
from standing for `IO`:

```
module Generic
fn dup(x : a) : (a, a) = (x, x)
fn main(io : IO) : IO =
  match dup(io) with
  | (a, b) => let c = print(a, "one") in print(b, "two")
  end
```

*A partial application.* `k(io)` is a function that holds `io`, and functions
are copyable:

```
module Partial
fn k(io : IO, n : Int) : IO = print(io, show(n))
fn main(io : IO) : IO =
  let g = k(io) in
  let a = g(1) in g(2)
```

*A field bound by a pattern.* The uses of a name bound by a pattern are not
counted:

```
module Field
type Box = | Box of IO
fn open(b : Box) : (IO, IO) = match b with | Box(x) => (x, x) end
fn main(io : IO) : IO =
  match open(Box(io)) with
  | (a, b) => let c = print(a, "one") in print(b, "two")
  end
```

Read the claim as: the checker counts the uses of names bound by `fn` and `let`
whose type is known not to be copyable, and refuses capture by a lambda. The
entry `is_copy(TVar)` in Appendix B.3 (p. 215 and p. 235) describes the choice
behind the first example without naming this cost.

The graded model of §13.5 is a model of the discipline, not of `infer.py`. Its
theorems stand, but they say nothing about these programs. All three programs
are accepted by the numbered phases in [`lark`](./lark/) from phase 4 on, which
follow the printed book. [`comp/dev/08`](./comp/dev/08/) works out which types a
definition needs to be copyable, asks that of every use, and refuses all three.



### 2. The back ends do not agree on every program

*§7.2, p. 127 (both editions), and §13.1, p. 206 (second edition).*

§7.2 calls the curried path "the fallback that always works", and §13.1 says that
all four machines implement the same arithmetic. The first sentence is wrong, and
the second should be read as being about integers. Programs on which the machines
differ:

| Expression                                              | Python CEK | C CEK | TAC   | RV32   |
|---------------------------------------------------------|------------|-------|-------|--------|
| `-x`, where `x` is a `Float` parameter equal to `1.5`   | -1.5       | -1.5  | -1.5  | **-3.0** |
| `g(5)`, where a local `g` hides a top-level `g`         | 50         | 50    | **6** | **6**  |
| `"ab" == "a" + "b"`                                     | **error**  | **error** | true | **false** |
| `(1, 2) == (1, 2)`                                      | **error**  | **error** | true | **false** |
| `let f = add(1) in f(2)`, with `add` a top-level function of two parameters | 3 | 3 | **error** | **error** |

In the second row the top-level `g` adds one and the local `g` multiplies by ten.

The Lark in [`comp/dev/08`](./comp/dev/08/) gives the right answer in every row, on
the Python CEK, TAC and RV32 machines. The numbered phases in [`lark`](./lark/)
follow the printed book.



### 3. Listing 6.5 binds two names in the wrong order

*§6.2, p. 109 (both editions).*

The listing binds the parameter first and the function's own name last, so in
`fn f(f : Int) : Int = f` the body sees the function and not the argument. The
parameter is the inner binding and must come last:

```python
case VClosure(param=p, body=body, env=cenv, rec_name=rn):
    new_env = dict(cenv)
    if rn:
        new_env[rn] = fn      # self-reference for recursion
    new_env[p] = arg          # last: may shadow rn
    return Eval(body, new_env, kont)
```

The files in this repository have the corrected order.



### 4. The run-time match trap can be reached

*§13.1, and the end of the discussion of `match` in Chapter 6, p. 116 (second
edition).*

The book says that the exhaustiveness check makes the trap unreachable. The
checker does not compare the number of fields in a pattern with the number in the
constructor, so this program is accepted and then fails:

```
module Fields
type Box = | Box of Int
fn f(b : Box) : Int = match b with | Box(x, y) => x end
fn main(io : IO) : IO = print(io, show(f(Box(3))))
```

Two other ill-formed declarations are accepted and lead to failure at run time: a
constructor field whose type variable the type does not declare
(`type Any = | Any of b`), and an `impl` method whose type is not the one the
trait gives it.

The soundness proof of Chapter 11 is about the functional core, which has none of
these declarations, and is not affected. `comp/dev/08` refuses all three.



### 5. The proof kernel had five holes, not three

*§13.6, p. 214, and Exercise 5 of Chapter 13 (second edition); Chapter 12 (both
editions).*

§13.6 reports three failures in `lcore`. There were two more, and each of them
made it possible to prove something false:

- `truncrec` did not require its target to be a proposition. With `squash`, that
  makes `true` equal to `false`.
- A constructor argument could be as large as `Type` itself, as in
  `data V where mk : Π(A : Type). (A → V) → V`. This leads to Russell's paradox.

The first edition does not have §13.6, and so mentions none of the five. The
kernels in this repository, in [`ch12/kernel`](./ch12/kernel/) and
[`lark/formal/proof`](./lark/formal/proof/), refuse all of these. See "What the
kernel refuses" in [`ch12/kernel/README.md`](./ch12/kernel/README.md).

The book's proofs about Lark use neither truncation nor such a constructor. The
corrected kernel accepts them, and the results of Chapters 11 and 12 stand.
