import Proof.Checker
import Proof.Quicksort

/-!
# The checker on real programs

The same programs that have handwritten derivations in `Proof.Lists` and `Proof.Quicksort`,
here with annotations. The `erase` theorems say that they are the same programs, and the
`sem` theorems that they are the same types. `check` supplies the derivation.

Last come wrong programs, which are rejected.
-/

namespace Proof.Lark.CheckerTests
open Checker Lists Quicksort

attribute [local instance] Lists.decls Lists.rdecls Lists.rdecls_sound

/-! ## Sets of integers -/

abbrev v (x : Pos g) : T g := .var (x, 0)

/-- `{v | t ≤ v}` -/
def ge (t : T g) : S g .int := .int (.le (shift t) (v .here))
/-- `{v | s ≤ v ≤ t}` -/
def btw (s t : T g) : S g .int := .int (.and (.le (shift s) (v .here)) (.le (v .here) (shift t)))
def anyI : S g .int := .int .tt

/-! ## The refinements of lists as syntax -/

/-- Add a parameter. -/
def arg {a : Ty} (t : T g) (σ : Pos d → T g) (v : Pos (a :: d)) : T g :=
  match a, v with
  | _, .here    => t
  | _, .there v => σ v

def noArg : Pos [] → T g := fun v => nomatch v

def atLeastS (t : T g) : S g List := .data 0 (arg (a := .int) t noArg)
def sortedS (t : T g) : S g List := .data 1 (arg (a := .int) t noArg)
def withinS (s t : T g) : S g List := .data 2 (arg (a := .int) s (arg (a := .int) t noArg))
def betweenS (s t : T g) : S g List := .data 3 (arg (a := .int) s (arg (a := .int) t noArg))

theorem arg_eval {a : Ty} (ρ : Nat → Int) (η : IEnv g) (t : T g) (σ : Pos d → T g) :
    (fun v => Obs.const ((arg (a := a) t σ v).eval ρ η.num)) =
      IEnv.cons (.const (t.eval ρ η.num)) fun v => .const ((σ v).eval ρ η.num) := by
  funext v; cases v <;> rfl

theorem noArg_eval (ρ : Nat → Int) (η : IEnv g) :
    (fun v => Obs.const ((noArg v : T g).eval ρ η.num)) = IEnv.nil := by funext v; nomatch v

theorem sem_atLeast (ρ : Nat → Int) (t : T g) : (atLeastS t).sem ρ = atLeast (fun η => t.eval ρ η.num) := by
  simp only [atLeastS, S.sem]; congr 1; funext η
  exact (arg_eval ..).trans (by rw [noArg_eval])
theorem sem_sorted (ρ : Nat → Int) (t : T g) : (sortedS t).sem ρ = sorted (fun η => t.eval ρ η.num) := by
  simp only [sortedS, S.sem]; congr 1; funext η
  exact (arg_eval ..).trans (by rw [noArg_eval])
theorem sem_within (ρ : Nat → Int) (s t : T g) :
    (withinS s t).sem ρ = within (fun η => s.eval ρ η.num) (fun η => t.eval ρ η.num) := by
  simp only [withinS, S.sem]; congr 1; funext η
  exact (arg_eval ..).trans (by rw [arg_eval, noArg_eval])
theorem sem_between (ρ : Nat → Int) (s t : T g) :
    (betweenS s t).sem ρ = between (fun η => s.eval ρ η.num) (fun η => t.eval ρ η.num) := by
  simp only [betweenS, S.sem]; congr 1; funext η
  exact (arg_eval ..).trans (by rw [arg_eval, noArg_eval])

local instance sdecls : SDecls where
  body
    | _, 0 => .sum .top (.prod (ge (v p₀)) (atLeastS (v p₁)))
    | _, 1 => .sum .top (.prod (ge (v p₀)) (sortedS (v p₀)))
    | _, 2 => .sum .top (.prod (btw (v p₀) (v p₁)) (withinS (v p₀) (v p₂)))
    | _, _ + 3 => .sum .top (.prod (btw (v p₀) (v p₁)) (betweenS (v p₁) (v p₂)))
  body_ok
    | ρ, _, 0 => by
      show RTy.sum _ (RTy.prod _ (S.sem ρ (atLeastS _))) = _; rw [sem_atLeast]; rfl
    | ρ, _, 1 => by
      show RTy.sum _ (RTy.prod _ (S.sem ρ (sortedS _))) = _; rw [sem_sorted]; rfl
    | ρ, _, 2 => by
      show RTy.sum _ (RTy.prod _ (S.sem ρ (withinS _ _))) = _; rw [sem_within]; rfl
    | ρ, _, _ + 3 => by
      show RTy.sum _ (RTy.prod _ (S.sem ρ (betweenS _ _))) = _; rw [sem_between]; rfl
  weak
    | _, 0, 0 | _, 1, 0 | _, 1, 1 | _, 2, 0 | _, 2, 1 => some (.le (.var (.inr p₀)) (.var (.inl p₀)))
    | _, 2, 2 => some (.and (.le (.var (.inr p₀)) (.var (.inl p₀)))
        (.le (.var (.inl p₁)) (.var (.inr p₁))))
    | _, _, _ => none
  weak_ok := by
    intro ρ d q q' p m n h hp
    split at h <;> cases h <;> exact hp

/-! ## Programs with integers -/

def aMax : A [] (.fn .int (.fn .int .int)) :=
  .lam (.lam (.ite (.cmp .lt (.var v₁) (.var v₀)) (.var v₀) (.var v₁)))

/-- `(x : Int) → (y : Int) → {v | x ≤ v ∧ y ≤ v}` -/
def maxS : S [] (.fn .int (.fn .int .int)) :=
  .fn anyI (.fn anyI (.int (.and (.le (v p₂) (v p₀)) (.le (v p₁) (v p₀)))))

example : aMax.erase = Examples.max := rfl
theorem max_check : check aMax maxS = true := by decide +kernel

def aSum : A [] (.fn .int .int) :=
  .recfn (.ite (.cmp .le (.var v₀) (.litInt 0)) (.litInt 0)
    (.arith .add (.var v₀) (.app (.var v₁) (.arith .sub (.var v₀) (.litInt 1)))))

example : aSum.erase = Examples.sum := rfl
theorem sum_check : check aSum (.fn anyI (ge (v p₀))) = true := by decide +kernel

/-- `(x : {v | v ≠ 0}) → {v | v < 0 ∨ 0 < v}` -/
theorem ne_check : check (.lam (.var v₀))
    (.fn (.int (.ne (v p₀) (.lit 0))) (.int (.or (.lt (v p₀) (.lit 0)) (.lt (.lit 0) (v p₀)))))
    = true := by decide +kernel

/-- It does not work without `x ≠ 0`. -/
example : check (.lam (.var v₀))
    (.fn anyI (.int (.or (.lt (v p₀) (.lit 0)) (.lt (.lit 0) (v p₀)))))
    = false := by decide +kernel

/-- `3 * x` and `x + x + x` are the same number. -/
theorem mul_check : check (.lam (.arith .mul (.litInt 3) (.var v₀)))
    (.fn anyI (.int (.eq (v p₀) (.add (v p₁) (.add (v p₁) (v p₁)))))) = true := by decide +kernel

/-! ## Programs with lists -/

def aNil : A g List := .con (.inl .unit)
def aCons (x : A g .int) (xs : A g List) : A g List := .con (.inr (.pair x xs))

def aMatch (e : A g List) (x : A (.unit :: Decls.body 0 :: g) t)
    (y : A (List :: .int :: .prod .int List :: Decls.body 0 :: g) t) : A g t :=
  .open e (.case (.var .here) x (.split (.var .here) y))

/-- Choose two numbers. -/
def at₂ (e : A g t) (s u : T g) : A g t := .at (.at e s) u

def aInsert : A g (.fn .int (.fn List List)) :=
  .recfn (.lam (aMatch (.var v₀) (aCons (.var v₃) aNil)
    (.ite (.cmp .le (.var v₅) (.var v₁))
      (aCons (.var v₅) (aCons (.var v₁) (.var v₀)))
      (aCons (.var v₁) (.app (.app (.at (.var v₆) (v p₁)) (.var v₅)) (.var v₀))))))

/-- `∀ n. {x | n ≤ x} → sorted n → sorted n` -/
def insertS : S g (.fn .int (.fn List List)) :=
  .all (.fn (ge (v p₀)) (.fn (sortedS (v p₁)) (sortedS (v p₂))))

def aSort : A g (.fn List List) :=
  .recfn (aMatch (.var v₀) aNil
    (.app (.app (.at (.ann aInsert insertS) (.gh 0)) (.var v₁))
      (.app (.at (.var v₅) (.gh 0)) (.var v₀))))

/-- `∀ n. atLeast n → sorted n` -/
def sortS : S g (.fn List List) := .all (.fn (atLeastS (v p₀)) (sortedS (v p₁)))

def aJoin : A g (.fn .int (.fn List (.fn List List))) :=
  .recfn (.lam (.lam (aMatch (.var v₁) (aCons (.var v₄) (.var v₂))
    (aCons (.var v₁)
      (.app (.app (.app (at₂ (.var v₇) (v p₁) (.gh 0)) (.var v₆)) (.var v₀)) (.var v₄))))))

/-- `∀ lo hi. (p : {lo ≤ p ≤ hi}) → within lo p → within p hi → within lo hi` -/
def joinS : S g (.fn .int (.fn List (.fn List List))) :=
  .all (.all (.fn (btw (v p₁) (v p₀)) (.fn (withinS (v p₂) (v p₀))
    (.fn (withinS (v p₁) (v p₂)) (withinS (v p₄) (v p₃))))))

def aPart : A g (.fn .int (.fn List (.prod List List))) :=
  .recfn (.lam (aMatch (.var v₀) (.pair aNil aNil)
    (.split (.app (.app (at₂ (.var v₆) (.gh 1) (.gh 0)) (.var v₅)) (.var v₀))
      (.ite (.cmp .le (.var v₃) (.var v₇))
        (.pair (aCons (.var v₃) (.var v₁)) (.var v₀))
        (.pair (.var v₁) (aCons (.var v₃) (.var v₀)))))))

/-- `∀ lo hi. (p : {lo ≤ p ≤ hi}) → between lo hi → between lo p × between p hi` -/
def partS : S g (.fn .int (.fn List (.prod List List))) :=
  .all (.all (.fn (btw (v p₁) (v p₀)) (.fn (betweenS (v p₂) (v p₁))
    (.prod (betweenS (v p₃) (v p₁)) (betweenS (v p₂) (v p₃))))))

def aQuick : A g (.fn List List) :=
  .recfn (aMatch (.var v₀) aNil
    (.split (.app (.app (at₂ (.ann aPart partS) (.gh 1) (.gh 0)) (.var v₁)) (.var v₀))
      (.app (.app (.app (at₂ (.ann aJoin joinS) (.gh 1) (.gh 0)) (.var v₃))
        (.app (at₂ (.var v₇) (.gh 1) (v p₃)) (.var v₁)))
        (.app (at₂ (.var v₇) (v p₃) (.gh 0)) (.var v₀)))))

/-- `∀ lo hi. between lo hi → within lo hi` -/
def quickS : S g (.fn List List) :=
  .all (.all (.fn (betweenS (v p₁) (v p₀)) (withinS (v p₂) (v p₁))))

/-! ### The same programs and the same types -/

example : (aInsert (g := g)).erase = insert := rfl
example : (aSort (g := g)).erase = sort := rfl
example : (aJoin (g := g)).erase = join := rfl
example : (aPart (g := g)).erase = part := rfl
theorem erase_quick : (aQuick (g := g)).erase = quick := rfl

theorem sem_sortS (ρ : Nat → Int) : (sortS (g := g)).sem ρ = sortTy := by
  show RTy.all (RTy.fn (S.sem ρ (atLeastS _)) (S.sem ρ (sortedS _))) = _
  rw [sem_atLeast, sem_sorted]; rfl

theorem sem_quickS (ρ : Nat → Int) : (quickS (g := g)).sem ρ = quickTy := by
  show RTy.all (RTy.all (RTy.fn (S.sem ρ (betweenS _ _)) (S.sem ρ (withinS _ _)))) = _
  rw [sem_between, sem_within]; rfl

/-! ### All are accepted -/

theorem insert_check : check aInsert insertS = true := by decide +kernel
theorem sort_check : check aSort sortS = true := by decide +kernel
theorem join_check : check aJoin joinS = true := by decide +kernel
theorem part_check : check aPart partS = true := by decide +kernel
theorem quick_check : check aQuick quickS = true := by decide +kernel

/-- The same theorem as `Lists.sort_ok`, without a handwritten derivation. -/
theorem sort_ok' : Checks sort sortTy := by
  have := check_sound sort_check fun _ => 0
  rwa [sem_sortS] at this

/-- The same theorem as `Quicksort.quick_ok`, without a handwritten derivation. -/
theorem quick_ok' : Checks quick quickTy := by
  have := check_sound quick_check fun _ => 0
  rwa [sem_quickS, erase_quick] at this

/-! ## Strings

A string variable has its length as its number, so `v p₀` is the length of the string `v₀`. -/

/-- `{v | 0 ≤ v < the length of s}` -/
def inStr (s : Pos g) : S g .int :=
  .int (.and (.le (.lit 0) (v .here)) (.lt (v .here) (v (.there s))))

/-- Character number `i` in `s`. -/
def aCharAt : A g (.fn .str (.fn .int .int)) :=
  .lam (.lam (.prim .index (.pair (.var v₁) (.var v₀))))

theorem charAt_check : check aCharAt (.fn (.str .tt) (.fn (inStr p₀) (ge (.lit 0)))) = true := by
  decide +kernel

/-- So the read never ends up outside the string. -/
theorem charAt_ok : Checks aCharAt.erase (.fn (.str fun _ _ => True)
    (.fn (.int fun η n => 0 ≤ n ∧ n + 1 ≤ η p₀ 0) (.int fun _ n => 0 ≤ n))) :=
  check_sound charAt_check fun _ => 0

/-- With a test of the bounds, any `i` will do. -/
def aGuarded : A g (.fn .str (.fn .int .int)) :=
  .lam (.lam (.ite (.cmp .lt (.var v₀) (.litInt 0)) (.litInt (-1))
    (.ite (.cmp .lt (.var v₀) (.prim .len (.var v₁)))
      (.prim .index (.pair (.var v₁) (.var v₀))) (.litInt (-1)))))

example : check aGuarded (.fn (.str .tt) (.fn anyI (ge (.lit (-1))))) = true := by decide +kernel

/-- The first half of a string. -/
example : check (.lam (.lam (.prim .slice (.pair (.var v₁) (.pair (.litInt 0) (.var v₀))))))
    (.fn (.str .tt) (.fn (inStr p₀) (.str .tt))) = true := by decide +kernel

/-- `string_length("abc") = 3` -/
example : check (.prim .len (.litStr [97, 98, 99])) (.int (.eq (v .here) (.lit 3))) = true := by
  decide +kernel

/-- A length is never negative. -/
example : check (.lam (.prim .len (.var v₀))) (.fn (.str .tt) (ge (.lit 0))) = true := by
  decide +kernel

/-! ## Wrong programs and promises that are too strong are rejected

`false` only means "no derivation found". That `badInsert` really lacks the type is proved
in `Proof.Lists`.
-/

/-- `max` with the branches swapped. -/
example : check (.lam (.lam (.ite (.cmp .lt (.var v₁) (.var v₀)) (.var v₁) (.var v₀)))) maxS
    = false := by decide +kernel

/-- `sum` does not promise `n + 1 ≤ sum n`. -/
example : check aSum (.fn anyI (ge (.add (v p₀) (.lit 1)))) = false := by decide +kernel

/-- Insertion that forgets to compare. -/
def aBad : A g (.fn .int (.fn List List)) := .lam (.lam (aCons (.var v₁) (.var v₀)))
example : check aBad insertS = false := by decide +kernel

/-- A sort that leaves the list as it is. -/
example : check (.lam (.var v₀)) sortS = false := by decide +kernel

/-- `insert` with the wrong choice of number in the recursive call. -/
example : check (.recfn (.lam (aMatch (.var v₀) (aCons (.var v₃) aNil)
    (.ite (.cmp .le (.var v₅) (.var v₁))
      (aCons (.var v₅) (aCons (.var v₁) (.var v₀)))
      (aCons (.var v₁) (.app (.app (.at (.var v₆) (.gh 0)) (.var v₅)) (.var v₀)))))))
    insertS = false := by decide +kernel

/-- `part` with the comparison reversed. -/
example : check (.recfn (.lam (aMatch (.var v₀) (.pair aNil aNil)
    (.split (.app (.app (at₂ (.var v₆) (.gh 1) (.gh 0)) (.var v₅)) (.var v₀))
      (.ite (.cmp .le (.var v₇) (.var v₃))
        (.pair (aCons (.var v₃) (.var v₁)) (.var v₀))
        (.pair (.var v₁) (aCons (.var v₃) (.var v₀))))))))
    partS = false := by decide +kernel

/-- A quicksort that puts the parts together in the wrong order. -/
example : check (.recfn (aMatch (.var v₀) aNil
    (.split (.app (.app (at₂ (.ann aPart partS) (.gh 1) (.gh 0)) (.var v₁)) (.var v₀))
      (.app (.app (.app (at₂ (.ann aJoin joinS) (.gh 1) (.gh 0)) (.var v₃))
        (.app (at₂ (.var v₇) (v p₃) (.gh 0)) (.var v₀)))
        (.app (at₂ (.var v₇) (.gh 1) (v p₃)) (.var v₁))))))
    quickS = false := by decide +kernel

/-- An index equal to the length is one step too far. -/
example : check aCharAt (.fn (.str .tt) (.fn (btw (.lit 0) (v p₀)) anyI)) = false := by
  decide +kernel

/-- The empty string has no first character. -/
example : check (.lam (.prim .index (.pair (.var v₀) (.litInt 0)))) (.fn (.str .tt) anyI)
    = false := by decide +kernel

/-- The bounds in the wrong order. -/
example : check (.lam (.lam (.prim .slice (.pair (.var v₁) (.pair (.var v₀) (.litInt 0))))))
    (.fn (.str .tt) (.fn (inStr p₀) (.str .tt))) = false := by decide +kernel

/-- About the length of a concatenated string the checker knows nothing. -/
example : check (.lam (.letE (.prim .cat (.pair (.var v₀) (.var v₀))) (.prim .len (.var v₀))))
    (.fn (.str .tt) (.int (.eq (v .here) (v (.there p₀))))) = false := by decide +kernel

end Proof.Lark.CheckerTests
