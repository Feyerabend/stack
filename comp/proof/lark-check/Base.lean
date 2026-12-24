import Proof.Measure
import Proof.Equations
import Reader

/-!
# Errors and names

What `Patterns` and `Translate` share: the errors, the context with its names, and
expressions that carry their type.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

deriving instance Repr for Ty

/-! ## Errors -/

inductive Need
  | data (c : String) (as : List Ty)
  | fn (f : String) (as : List Ty)
  deriving DecidableEq, Repr

inductive Fail
  | need (n : Need)
  /-- Cannot be expressed here. -/
  | out (why : String)
  /-- The program is wrong. -/
  | bad (why : String)
  /-- A type is not determined yet. -/
  | unk (what : String)
  deriving Repr, Inhabited

/-- The state is how many more branches may be copied. -/
abbrev M := StateT Nat (Except Fail)

instance : Inhabited (M α) := ⟨throw default⟩

def out (s : String) : M α := throw (.out s)
def bad' (s : String) : M α := throw (.bad s)

def spend : M Unit := do
  match ← get with
  | 0 => out "too many cases"
  | n + 1 => set n

/-- The contents of a string in the program, in UTF-8. -/
def bytes (s : String) : List UInt8 := s.toUTF8.data.toList

/-! ## Names in the context -/

/-- `glob` is a copy of a top-level function, for the types `tys`. -/
structure Entry (g : Ctx) where
  name : String
  glob : Bool := false
  tys  : List Ty := []
  ty   : Ty
  v    : Var g ty

abbrev Scope (g : Ctx) := List (Entry g)
abbrev Ren (g d : Ctx) := ∀ t, Var g t → Var d t

def Scope.ren (sc : Scope g) (ρ : Ren g d) : Scope d :=
  sc.map fun e => { e with v := ρ _ e.v }

def Ren.id : Ren g g := fun _ v => v
def Ren.wk : Ren g (s :: g) := fun _ v => .there v
def Ren.pos (ρ : Ren g d) (p : Pos g) : Pos d := (ρ _ p.var).pos
def Ren.up (ρ : Ren g d) : Ren (s :: g) (s :: d) := fun _ v => match v with
  | .here => .here
  | .there v => .there (ρ _ v)
/-- First `ρ`, then `σ`. -/
def Ren.then (ρ : Ren g d) (σ : Ren d e) : Ren g e := fun t v => σ t (ρ t v)

section
variable [Decls]

abbrev R (g : Ctx) := (t : Ty) × A g t

instance : Inhabited (R g) := ⟨⟨.unit, .unit⟩⟩

/-- `e` with type `t`. `nm` is the names of the types. -/
def castBy (nm : Ty → String) (t : Ty) (e : A g s) : M (A g t) :=
  if h : s = t then pure (h ▸ e) else bad' s!"type {nm s} where {nm t} was expected"

/-- `if c then x else y`, where `y` gets its type from `x`. -/
def mkIte (nm : Ty → String) (c : A g .bool) (x y : M (R g)) : M (R g) := do
  let ⟨t, x⟩ ← x
  let ⟨_, y⟩ ← y
  return ⟨t, .ite c x (← castBy nm t y)⟩

end

end LarkCheck
