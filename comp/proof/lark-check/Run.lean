import Program

/-! # Running translated programs

`next` is `progress` as a function: it returns the step and the proof that the model allows
it. Running is used only to test the translator against Lark's own interpreter. Floats have
no values in the model, so what can be compared is integers, `Bool` and strings.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

section
variable [Decls]

inductive Next (e : Expr [] t)
  | val (h : IsVal e)
  | step (e' : Expr [] t) (h : Step e e')

def next : (e : Expr [] t) → Next e
  | .litInt _  => .val .int
  | .litFlt    => .val .flt
  | .litBool _ => .val .bool
  | .litStr _  => .val .str
  | .unit      => .val .unit
  | .lam _     => .val .lam
  | .recfn _   => .val .recfn
  | .app f x   => match next f with
    | .step _ s => .step _ (.app₁ s)
    | .val hf => match next x with
      | .step _ s => .step _ (.app₂ hf s)
      | .val hx => match f, hf with
        | .lam _, _ => .step _ (.beta hx)
        | .recfn _, _ => .step _ (.betaRec hx)
  | .letE e _  => match next e with
    | .step _ s => .step _ (.letE s)
    | .val h => .step _ (.letV h)
  | .ite c _ _ => match next c with
    | .step _ s => .step _ (.ite s)
    | .val h => match c, h with
      | .litBool true, _ => .step _ .iteT
      | .litBool false, _ => .step _ .iteF
  | .prim _ x  => match next x with
    | .step _ s => .step _ (.prim s)
    | .val h => .step _ (.primV h)
  | .arith _ x y => match next x with
    | .step _ s => .step _ (.arith₁ s)
    | .val hx => match next y with
      | .step _ s => .step _ (.arith₂ hx s)
      | .val hy => match x, y, hx, hy with
        | .litInt _, .litInt _, _, _ => .step _ .arithV
  | .cmp _ x y => match next x with
    | .step _ s => .step _ (.cmp₁ s)
    | .val hx => match next y with
      | .step _ s => .step _ (.cmp₂ hx s)
      | .val hy => match x, y, hx, hy with
        | .litInt _, .litInt _, _, _ => .step _ .cmpV
  | .pair x y  => match next x with
    | .step _ s => .step _ (.pair₁ s)
    | .val hx => match next y with
      | .step _ s => .step _ (.pair₂ hx s)
      | .val hy => .val (.pair hx hy)
  | .inl x     => match next x with
    | .step _ s => .step _ (.inl s)
    | .val h => .val (.inl h)
  | .inr x     => match next x with
    | .step _ s => .step _ (.inr s)
    | .val h => .val (.inr h)
  | .con x     => match next x with
    | .step _ s => .step _ (.con s)
    | .val h => .val (.con h)
  | .split e _ => match next e with
    | .step _ s => .step _ (.split s)
    | .val h => match e, h with
      | .pair _ _, h => .step _ (.splitV (by cases h; assumption) (by cases h; assumption))
  | .case e _ _ => match next e with
    | .step _ s => .step _ (.case s)
    | .val h => match e, h with
      | .inl _, h => .step _ (.caseL (by cases h; assumption))
      | .inr _, h => .step _ (.caseR (by cases h; assumption))
  | .open e _  => match next e with
    | .step _ s => .step _ (.open s)
    | .val h => match e, h with
      | .con _, h => .step _ (.openV (by cases h; assumption))

/-- The value of `e`, if it is reached in `n` steps. -/
def value : Nat → (e : Expr [] t) → Option { v : Expr [] t // IsVal v ∧ ∃ k, Steps k e v }
  | 0, _ => none
  | n + 1, e => match next e with
    | .val h => some ⟨e, h, 0, .refl⟩
    | .step e' s => do
      let ⟨v, h, r⟩ ← value n e'
      return ⟨v, h, r.elim fun k r => ⟨k + 1, .cons s r⟩⟩

/-- A function that never answers. -/
def loop : Expr [] (.fn a b) := .recfn (.app (.var (.there .here)) (.var .here))

/-- The built-in functions that compute with integers. The others never answer. -/
def stand : String → (t : Ty) → Option (Expr [] t)
  | "min", .fn .int (.fn .int .int) => some (pick false)
  | "max", .fn .int (.fn .int .int) => some (pick true)
  | _, .fn _ _ => some loop
  | _, _ => none
where
  pick (big : Bool) : Expr [] (.fn .int (.fn .int .int)) :=
    let x := .var (.there .here); let y := .var .here
    .lam (.lam (.ite (.cmp (fun a b => (a ≤ b) != big) x y) x y))

/-- Give the program its built-in functions. -/
def supply : List String → (t : Ty) → Expr [] t → Option ((u : Ty) × Expr [] u)
  | [], t, e => some ⟨t, e⟩
  | f :: fs, .fn a _, e => do supply fs _ (.app e (← stand f a))
  | _ :: _, _, _ => none

/-- The bytes as text. What is not UTF-8 is printed as numbers. -/
def text (s : List UInt8) : String :=
  (String.fromUTF8? ⟨s.toArray⟩).getD (toString s)

/-- The answers of the functions without parameters, in order. -/
def answers (fuel : Nat) : {t : Ty} → Expr [] t → List String → List (String × String)
  | .prod a _, .pair x y, f :: fs =>
    (match a, x with
      | .fn .unit .int, x => match value fuel (.app x .unit) with
        | some ⟨.litInt n, _⟩ => [(f, toString n)]
        | _ => [(f, "no answer")]
      | .fn .unit .bool, x => match value fuel (.app x .unit) with
        | some ⟨.litBool b, _⟩ => [(f, toString b)]
        | _ => [(f, "no answer")]
      | .fn .unit .str, x => match value fuel (.app x .unit) with
        | some ⟨.litStr s, _⟩ => [(f, text s)]
        | _ => [(f, "no answer")]
      | _, _ => []) ++ answers fuel y fs
  | _, _, _ => []

end

/-- Run an accepted program. -/
def runWhole (fuel : Nat) (v : Verdicts) : List (String × String) :=
  match v.prog with
  | none => []
  | some ⟨D, t, e⟩ =>
    letI := declsOf D
    match supply v.given t e.erase with
    | none => []
    | some ⟨_, e⟩ => match value fuel e with
      | none => []
      | some ⟨e, _⟩ => answers fuel e (v.reports.map (·.name))

end LarkCheck
