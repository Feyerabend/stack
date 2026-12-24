import Proof.Measure
import Base

/-!
# Splitting patterns

There is no `match` in the model. It has `open`, `case`, `split` and `if`, which look at one
layer at a time. Here a matrix of patterns, one row per branch and one column per value, is
turned into such a program in two steps:

* `Tree.compile` turns the matrix into a decision tree,
* `Tree.build` turns the tree into a program.

What the patterns mean is stated in `Pat.on` and `first`: the rows are tried from the top,
and the first that fits is chosen. That mentions neither trees nor programs.
`matrix_correct` says that the program from `matrix` computes to exactly that branch, with
the right value for each name, and that there always is such a branch. The theorem is about
the code that `larkcheck` runs.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

section
variable [Decls]

/-! ## What patterns mean -/

/-- A name and its value. -/
structure Bnd where
  name : String
  ty   : Ty
  v    : Expr [] ty

/-- What the patterns need to know about the program. -/
structure Info where
  /-- Is the name a constructor in the program? `True` and `False` may be. -/
  owns : String → Bool
  /-- The constructors of datatype `d`, with the types of their fields. -/
  cons : Nat → Except Fail (List (String × List Ty))
  /-- The name of the type, for error messages. -/
  name : Ty → String
  /-- The error when a constructor does not exist. -/
  lost : String → Fail

/-- The constants in patterns. -/
inductive Lit
  | int (n : Int)
  | str (s : String)
  | flt (s : String)
  deriving DecidableEq

def Lit.ty : Lit → Ty
  | .int _ => .int | .str _ => .str | .flt _ => .float

/-- Is the value equal to the constant? Floats have no values in the model, so `q s` is the
answer to the comparison with `s`. -/
def Lit.holds (q : String → Bool) : Lit → {t : Ty} → Expr [] t → Bool
  | .int n, _, v => decide (v.toInt = n)
  | .str s, _, v => v.bytes == bytes s
  | .flt s, _, _ => q s

/-- Which of the constructors `cons` the contents `w` belong to, and its fields. -/
def pick : List (String × List Ty) → {t : Ty} → Expr [] t → Option (String × (u : Ty) × Expr [] u)
  | [], _, _ => none
  | [(c, _)], _, w => some (c, ⟨_, w⟩)
  | (c, _) :: _ :: _, _, .inl x => some (c, ⟨_, x⟩)
  | _ :: c :: cs, _, .inr y => pick (c :: cs) y
  | _ :: _ :: _, _, _ => none

mutual
/-- Does the pattern fit the value? The answer is the names, the latest first, in front of
those in `b`. -/
def Pat.on (I : Info) (q : String → Bool) : Pat → {t : Ty} → Expr [] t → List Bnd → Option (List Bnd)
  | .wild, _, _, b => some b
  | .var x, t, v, b => some (⟨x, t, v⟩ :: b)
  | .unit, _, _, b => some b
  | .bool c, _, .litBool d, b => if c = d then some b else none
  | .bool _, _, _, _ => none
  | .int n, _, v, b => if (Lit.int n).holds q v then some b else none
  | .str s, _, v, b => if (Lit.str s).holds q v then some b else none
  | .flt s, _, v, b => if (Lit.flt s).holds q v then some b else none
  | .tup ps, _, v, b => onFields I q ps v b
  | .con c ps, .data d, .con w, b => match I.cons d with
    | .ok cs => match pick cs w with
      | some (c', ⟨_, x⟩) => if c = c' then onFields I q ps x b else none
      | none => none
    | .error _ => none
  | .con c _, _, .litBool d, b =>
    if I.owns c = false ∧ c = (if d then "True" else "False") then some b else none
  | .con _ _, _, _, _ => none
/-- The fields are stored as pairs, `(x, (y, z))`. -/
def onFields (I : Info) (q : String → Bool) : List Pat → {t : Ty} → Expr [] t → List Bnd → Option (List Bnd)
  | [], _, _, b => some b
  | [p], _, v, b => p.on I q v b
  | p :: p' :: ps, _, .pair x y, b => (p.on I q x b).bind (onFields I q (p' :: ps) y)
  | _ :: _ :: _, _, _, _ => none
end

/-- The first pattern in the row. A missing one counts as `_`. -/
def front : List Pat → Pat
  | [] => .wild
  | p :: _ => p

/-- A row against a row of values, from the left. -/
def onRow (I : Info) (q : String → Bool) : List Pat → List ((t : Ty) × Expr [] t) → List Bnd → Option (List Bnd)
  | _, [], b => some b
  | ps, ⟨_, v⟩ :: vs, b => ((front ps).on I q v b).bind (onRow I q ps.tail vs)

abbrev Cols (g : Ctx) := List ((t : Ty) × Var g t)
def Cols.ren (cs : Cols g) (ρ : Ren g d) : Cols d := cs.map fun ⟨t, v⟩ => ⟨t, ρ t v⟩

structure Row (g : Ctx) where
  pats  : List Pat
  binds : Scope g
  body  : Ex

/-- The values of the variables. -/
abbrev Vals (g : Ctx) := Subst g []
def Vals.Ok (ρ : Vals g) : Prop := ∀ t v, IsVal (ρ t v)

def Scope.eval (sc : Scope g) (ρ : Vals g) : List Bnd := sc.map fun e => ⟨e.name, e.ty, ρ _ e.v⟩
def Cols.eval (cs : Cols g) (ρ : Vals g) : List ((t : Ty) × Expr [] t) := cs.map fun ⟨t, v⟩ => ⟨t, ρ t v⟩

/-- The first row that fits: its branch, and the names with their values. -/
def first (I : Info) (q : String → Bool) (rows : List (Row g)) (cs : Cols g) (ρ : Vals g) :
    Option (Ex × List Bnd) :=
  rows.findSome? fun r => (onRow I q r.pats (cs.eval ρ) (r.binds.eval ρ)).map (r.body, ·)

/-! ## The decision tree -/

/-- The branches are computed only when they are needed. A matrix may give more than there
is room for. -/
inductive Tree : Ctx → Type
  | fail (f : Fail) : Tree g
  | leaf (binds : Scope g) (body : Ex) : Tree g
  | bool (v : Var g .bool) (x y : Unit → Tree g) : Tree g
  | lit (v : Var g t) (l : Lit) (x y : Unit → Tree g) : Tree g
  | split (v : Var g (.prod a b)) (x : Unit → Tree (b :: a :: g)) : Tree g
  | case (v : Var g (.sum a b)) (x : Unit → Tree (a :: g)) (y : Unit → Tree (b :: g)) : Tree g
  | «open» (v : Var g (.data d)) (x : Unit → Tree (Decls.body d :: g)) : Tree g

def Pat.lit? : Pat → Option Lit
  | .int n => some (.int n) | .str s => some (.str s) | .flt s => some (.flt s) | _ => none

/-- The name in a pattern that is a name is added to the row. What is left is `_`. -/
def Row.start (I : Info) (v : Var g t) (r : Row g) : Row g :=
  match front r.pats with
  | .var x => { r with pats := .wild :: r.pats.tail, binds := { name := x, ty := t, v } :: r.binds }
  | .con c [] => if I.owns c ∨ t ≠ .bool then r else
    if c = "True" then { r with pats := .bool true :: r.pats.tail }
    else if c = "False" then { r with pats := .bool false :: r.pats.tail } else r
  | _ => r

/-- Replace the first pattern `p` of each row by the patterns `f p`, or delete the row if `f
p` is `none`. -/
def refine (f : Pat → Except Fail (Option (List Pat))) (σ : Ren g d) :
    List (Row g) → Except Fail (List (Row d))
  | [] => .ok []
  | r :: rs => do
    let p ← f (front r.pats)
    let rs ← refine f σ rs
    return match p with
      | none => rs
      | some ps => { pats := ps ++ r.pats.tail, binds := r.binds.ren σ, body := r.body } :: rs

/-- `f p`, or the error `w` if the pattern is not of the right kind. -/
def orElse (w : Fail) : Option α → Except Fail α
  | some x => .ok x
  | none => .error w

def onWild : Pat → Option (Option (List Pat))
  | .wild => some (some [])
  | _ => none

def onUnit : Pat → Option (Option (List Pat))
  | .wild | .unit => some (some [])
  | _ => none

def onBool (b : Bool) : Pat → Option (Option (List Pat))
  | .wild => some (some [])
  | .bool c => some (if c = b then some [] else none)
  | _ => none

def onProd : Pat → Option (Option (List Pat))
  | .wild => some (some [.wild, .wild])
  | .tup [p, q] => some (some [p, q])
  | .tup (p :: q :: r :: ps) => some (some [p, .tup (q :: r :: ps)])
  | _ => none

/-- When the value is `l`. Two floats may be the same number although they are written
differently, so such patterns are left in place. -/
def onYes (l : Lit) (p : Pat) : Option (Option (List Pat)) :=
  match p with
  | .wild => some (some [.wild])
  | p => do
    let m ← p.lit?
    if m.ty ≠ l.ty then none
    else if m = l then some (some [.wild])
    else some (match m with | .flt _ => some [p] | _ => none)

/-- When the value is not `l`. -/
def onNo (l : Lit) (p : Pat) : Option (Option (List Pat)) :=
  match p with
  | .wild => some (some [.wild])
  | p => do
    let m ← p.lit?
    if m.ty ≠ l.ty then none else some (if m = l then none else some [p])

/-- When the constructor is `c`, with `n` fields. -/
def onCon (c : String) (n : Nat) : Pat → Except Fail (Option (List Pat))
  | .wild => .ok (some [.wild])
  | .con c' ps =>
    if c' ≠ c then .ok none
    else if ps.length ≠ n then .error (.bad s!"{c} has {n} fields, not {ps.length}")
    else .ok (some [match ps with | [] => .wild | [p] => p | ps => .tup ps])
  | p => .error (.bad s!"the pattern {p.dump} for a datatype")

/-- The rows after a step, or the error. -/
def Tree.go (rows : Except Fail α) (k : α → Tree g) : Tree g :=
  match rows with
  | .ok rows => k rows
  | .error f => .fail f

/-- The cases for the constructors. `v` is the contents of the value. -/
def Tree.sums (k : ∀ {g : Ctx}, Cols g → List (Row g) → Tree g) :
    List (String × List Ty) → {g : Ctx} → {t : Ty} → Var g t → Cols g → List (Row g) → Tree g
  | [], _, _, _, _, _ => .fail (.bad "a datatype without constructors")
  | [(c, ts)], _, t, v, cs, rows =>
    .go (refine (onCon c ts.length) Ren.id rows) (k (⟨t, v⟩ :: cs))
  | (c, ts) :: c' :: cons, _, .sum a _, v, cs, rows =>
    .case v
      (fun _ => .go (refine (onCon c ts.length) Ren.wk rows) (k (⟨a, .here⟩ :: Cols.ren cs Ren.wk)))
      (fun _ => sums k (c' :: cons) .here (Cols.ren cs Ren.wk)
        (rows.map fun r => { r with binds := r.binds.ren Ren.wk }))
  | _ :: _ :: _, _, _, _, _, _ => .fail (.bad "datatype")

/-- The first constructor in the column that does not exist in the program. -/
def lostCon (I : Info) (rows : List (Row g)) : Option String :=
  rows.findSome? fun r => match front r.pats with
    | .con c _ => if I.owns c then none else some c
    | _ => none

/-- The tree for a matrix. The number is how deep it may become. -/
def Tree.compile (I : Info) : {g : Ctx} → Nat → Cols g → List (Row g) → Tree g
  | _, _, _, [] => .fail (.bad "the match does not cover all cases")
  | _, _, [], r :: _ => .leaf r.binds r.body
  | _, 0, _ :: _, _ :: _ => .fail (.out "patterns nested too deeply")
  | _, n + 1, ⟨t, v⟩ :: cs, r :: rs =>
    let rows := (r :: rs).map (Row.start I v)
    let heads := rows.map (front ·.pats)
    match heads.find? fun p => !(p matches .wild) with
    | none => .go (refine (orElse default ∘ onWild) Ren.id rows) (compile I n cs)
    | some p =>
      let w : Fail := .bad s!"the pattern {p.dump} for {I.name t}"
      match t, v with
      | .unit, _ => .go (refine (orElse w ∘ onUnit) Ren.id rows) (compile I n cs)
      | .bool, v =>
        .bool v
          (fun _ => .go (refine (orElse w ∘ onBool true) Ren.id rows) (compile I n cs))
          (fun _ => .go (refine (orElse w ∘ onBool false) Ren.id rows) (compile I n cs))
      | .prod a b, v =>
        .split v fun _ => .go (refine (orElse w ∘ onProd) (Ren.wk.then Ren.wk) rows)
          (compile I n (⟨a, .there .here⟩ :: ⟨b, .here⟩ :: Cols.ren cs (Ren.wk.then Ren.wk)))
      | .data d, v => .go (I.cons d) fun cons =>
        match lostCon I rows with
        | some c => .fail (I.lost c)
        | none => .open v fun _ =>
          .sums (compile I n) cons .here (Cols.ren cs Ren.wk)
            (rows.map fun r => { r with binds := r.binds.ren Ren.wk })
      | t, v => match p.lit? with
        | none => .fail w
        | some l => if l.ty ≠ t then .fail w else
          .lit v l
            (fun _ => .go (refine (orElse w ∘ onYes l) Ren.id rows) (compile I n (⟨t, v⟩ :: cs)))
            (fun _ => .go (refine (orElse w ∘ onNo l) Ren.id rows) (compile I n (⟨t, v⟩ :: cs)))

/-! ## The program -/

/-- The question whether `v` is equal to the constant. `eq` gives the comparison of floats. -/
def Lit.test (eq : Var g .float → String → M (A g .bool)) : Lit → {t : Ty} → Var g t → M (A g .bool)
  | .int n, .int, v => pure (.cmp .eq (.var v) (.litInt n))
  | .str s, .str, v => pure (.prim (.scmp (· == ·)) (.pair (.var v) (.litStr (bytes s))))
  | .flt s, .float, v => eq v s
  | _, _, _ => bad' "constant"

/-- The program for a tree. `k` gives the branches, in a larger context. -/
def Tree.build (nm : Ty → String) : Tree g →
    (eq : ∀ {d : Ctx}, Ren g d → Var d .float → String → M (A d .bool)) →
    (k : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)) → M (R g)
  | .fail f, _, _ => throw f
  | .leaf b e, _, k => k Ren.id b e
  | .bool v x y, eq, k => mkIte nm (.var v) ((x ()).build nm eq k) ((y ()).build nm eq k)
  | .lit v l x y, eq, k => do
    mkIte nm (← l.test (eq Ren.id) v) ((x ()).build nm eq k) ((y ()).build nm eq k)
  | .split v x, eq, k => do
    let ⟨u, a⟩ ← (x ()).build nm (fun σ => eq ((Ren.wk.then Ren.wk).then σ))
      (fun σ => k ((Ren.wk.then Ren.wk).then σ))
    return ⟨u, .split (.var v) a⟩
  | .case v x y, eq, k => do
    let ⟨u, a⟩ ← (x ()).build nm (fun σ => eq (Ren.wk.then σ)) (fun σ => k (Ren.wk.then σ))
    let ⟨_, b⟩ ← (y ()).build nm (fun σ => eq (Ren.wk.then σ)) (fun σ => k (Ren.wk.then σ))
    return ⟨u, .case (.var v) a (← castBy nm u b)⟩
  | .open v x, eq, k => do
    let ⟨u, a⟩ ← (x ()).build nm (fun σ => eq (Ren.wk.then σ)) (fun σ => k (Ren.wk.then σ))
    return ⟨u, .open (.var v) a⟩

/-- A matrix of patterns, one column per value. `leaf` gets the branch with the names of the
pattern in the context. -/
def matrix (I : Info) (eq : ∀ {d : Ctx}, Ren g d → Var d .float → String → M (A d .bool))
    (sc : Scope g) (cs : Cols g) (rows : List (Row g))
    (leaf : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)) : M (R g) :=
  (Tree.compile I 10000 cs rows).build I.name eq fun ρ b e => do spend; leaf ρ (b ++ sc.ren ρ) e

/-! ## The tree chooses the right row -/

/-- Where a tree leads: the branch, in a context that is larger than `g`. -/
structure Out (g : Ctx) where
  {e : Ctx}
  ren   : Ren g e
  env   : Vals e
  binds : Scope e
  body  : Ex

def Out.after (σ : Ren g d) (o : Out d) : Out g := { o with ren := σ.then o.ren }

/-- Follow the tree with the values `ρ`. -/
def Tree.run (q : String → Bool) : Tree g → Vals g → Option (Out g)
  | .fail _, _ => none
  | .leaf b e, ρ => some ⟨Ren.id, ρ, b, e⟩
  | .bool v x y, ρ => match ρ _ v with
    | .litBool true => (x ()).run q ρ
    | .litBool false => (y ()).run q ρ
    | _ => none
  | .lit v l x y, ρ => if l.holds q (ρ _ v) then (x ()).run q ρ else (y ()).run q ρ
  | .split v x, ρ => match ρ _ v with
    | .pair a b => ((x ()).run q ((Subst.cons a ρ).cons b)).map (.after (Ren.wk.then Ren.wk))
    | _ => none
  | .case v x y, ρ => match ρ _ v with
    | .inl a => ((x ()).run q (Subst.cons a ρ)).map (.after Ren.wk)
    | .inr b => ((y ()).run q (Subst.cons b ρ)).map (.after Ren.wk)
    | _ => none
  | .open v x, ρ => match ρ _ v with
    | .con a => ((x ()).run q (Subst.cons a ρ)).map (.after Ren.wk)
    | _ => none

theorem Vals.Ok.cons {ρ : Vals g} (h : ρ.Ok) {w : Expr [] t} (hw : IsVal w) :
    Vals.Ok (Subst.cons w ρ) := by
  intro _ v; cases v with
  | here => exact hw
  | there v => exact h _ v

theorem Scope.eval_ren (sc : Scope g) (σ : Ren g d) (ρ : Vals d) :
    (sc.ren σ).eval ρ = sc.eval fun t v => ρ t (σ t v) := by
  simp [Scope.eval, Scope.ren]

theorem Cols.eval_ren (cs : Cols g) (σ : Ren g d) (ρ : Vals d) :
    Cols.eval (Cols.ren cs σ) ρ = Cols.eval cs fun t v => ρ t (σ t v) := by
  simp [Cols.eval, Cols.ren]

/-- `first`, where `hd` says what the first pattern means. -/
def firstBy (I : Info) (q : String → Bool) (hd : Pat → List Bnd → Option (List Bnd))
    (rows : List (Row g)) (vs : List ((t : Ty) × Expr [] t)) (ρ : Vals g) : Option (Ex × List Bnd) :=
  rows.findSome? fun r =>
    ((hd (front r.pats) (r.binds.eval ρ)).bind (onRow I q r.pats.tail vs)).map (r.body, ·)

theorem first_eq {I : Info} {q : String → Bool} (rows : List (Row g)) (v : Var g t) (cs : Cols g)
    (ρ : Vals g) : first I q rows (⟨t, v⟩ :: cs) ρ =
      firstBy I q (fun p b => p.on I q (ρ t v) b) rows (Cols.eval cs ρ) ρ := by
  simp [first, firstBy, Cols.eval, onRow]

theorem onRow_append {I : Info} {q : String → Bool} : (ps : List Pat) → (vs : List ((t : Ty) × Expr [] t)) →
    ps.length = vs.length → (ps' : List Pat) → (vs' : List ((t : Ty) × Expr [] t)) → (b : List Bnd) →
    onRow I q (ps ++ ps') (vs ++ vs') b = (onRow I q ps vs b).bind (onRow I q ps' vs')
  | [], [], _, _, _, _ => by simp [onRow]
  | p :: ps, ⟨_, v⟩ :: vs, h, ps', vs', b => by
    have ih := onRow_append (I := I) (q := q) ps vs (by simpa using h) ps' vs'
    simp only [List.cons_append, onRow, front, List.tail_cons]
    cases p.on I q v b <;> simp [ih]

/-- A step that does not change what any pattern means does not change which row is chosen.
`vs` is the values that the first value becomes. -/
theorem refine_first {I : Info} {q : String → Bool} {hd : Pat → List Bnd → Option (List Bnd)}
    {f : Pat → Except Fail (Option (List Pat))} {σ : Ren g d} {ρ : Vals g} {ρ' : Vals d}
    (hρ : ∀ t v, ρ' t (σ t v) = ρ t v) (vs : List ((t : Ty) × Expr [] t))
    (hf : ∀ p r, f p = .ok r → ∀ b, match r with
      | none => hd p b = none
      | some ps => ps.length = vs.length ∧ hd p b = onRow I q ps vs b) :
    ∀ {rows : List (Row g)} {rows'} , refine f σ rows = .ok rows' → ∀ ws,
      rows'.findSome? (fun r => (onRow I q r.pats (vs ++ ws) (r.binds.eval ρ')).map (r.body, ·))
        = firstBy I q hd rows ws ρ
  | [], _, h, ws => by cases h; rfl
  | r :: rs, _, h, ws => by
    have hb : (r.binds.ren σ).eval ρ' = r.binds.eval ρ := by
      rw [Scope.eval_ren]; congr 1; funext t v; exact hρ t v
    simp only [refine, bind, Except.bind] at h
    split at h
    · cases h
    · next p hp =>
      split at h
      · cases h
      · next rs' hrs =>
        have ih := refine_first hρ vs hf hrs ws
        have hh := hf _ _ hp (r.binds.eval ρ)
        cases p with
        | none =>
          cases h
          simp only at hh
          rw [ih]; simp only [firstBy, List.findSome?_cons, hh, Option.bind_none, Option.map_none]
        | some ps =>
          cases h
          simp only at hh
          simp only [List.findSome?_cons, ih, firstBy, hh.2, hb, onRow_append _ _ hh.1]

theorem start_first {I : Info} {q : String → Bool} {ρ : Vals g} (hρ : ρ.Ok) (v : Var g t) (rows : List (Row g)) (cs : Cols g) :
    first I q (rows.map (Row.start I v)) (⟨t, v⟩ :: cs) ρ = first I q rows (⟨t, v⟩ :: cs) ρ := by
  simp only [first, List.findSome?_map]
  congr 1
  funext r
  have hv := hρ t v
  simp only [Function.comp, Row.start, Cols.eval, List.map_cons, onRow]
  split
  · next x hx => rw [hx]; rfl
  · next c hc =>
    split
    · rw [hc]
    · next ho =>
      simp only [not_or, Bool.not_eq_true, Decidable.not_not] at ho
      obtain ⟨ho, rfl⟩ := ho
      have key : ∀ b, c = (if b then "True" else "False") → ∀ bs,
          (Pat.bool b).on I q (ρ _ v) bs = (Pat.con c []).on I q (ρ _ v) bs := by
        intro b hb bs
        generalize ρ _ v = w at hv
        cases hv
        next d => cases b <;> cases d <;> simp_all [Pat.on]
      split
      · next h => rw [hc]; simp only [front, List.tail_cons, key true (by simpa using h)]
      · split
        · next h => rw [hc]; simp only [front, List.tail_cons, key false (by simpa using h)]
        · rw [hc]
  · rfl

/-! Each of the steps preserves what the patterns mean. -/

section
variable {I : Info} {q : String → Bool}

omit [Decls] in
theorem orElse_ok {w : Fail} {o : Option α} {x : α} (h : orElse w o = .ok x) : o = some x := by
  cases o <;> cases h; rfl

theorem onWild_ok (v : Expr [] t) : ∀ p r, onWild p = some r → ∀ b, match r with
    | none => p.on I q v b = none
    | some ps => ps.length = ([] : List ((t : Ty) × Expr [] t)).length ∧ p.on I q v b = onRow I q ps [] b := by
  intro p r h b
  cases p <;> cases h
  simp [Pat.on, onRow]

theorem onUnit_ok (v : Expr [] t) : ∀ p r, onUnit p = some r → ∀ b, match r with
    | none => p.on I q v b = none
    | some ps => ps.length = ([] : List ((t : Ty) × Expr [] t)).length ∧ p.on I q v b = onRow I q ps [] b := by
  intro p r h b
  cases p <;> cases h <;> simp [Pat.on, onRow]

theorem onBool_ok (d : Bool) : ∀ p r, onBool d p = some r → ∀ b, match r with
    | none => p.on I q (Expr.litBool (g := []) d) b = none
    | some ps => ps.length = ([] : List ((t : Ty) × Expr [] t)).length ∧
        p.on I q (Expr.litBool (g := []) d) b = onRow I q ps [] b := by
  intro p r h b
  cases p <;> cases h
  · simp [Pat.on, onRow]
  · next c => by_cases hc : c = d <;> simp [Pat.on, onRow, hc]

theorem onProd_ok (x : Expr [] a) (y : Expr [] b') : ∀ p r, onProd p = some r → ∀ b, match r with
    | none => p.on I q (Expr.pair x y) b = none
    | some ps => ps.length = [(⟨a, x⟩ : (t : Ty) × Expr [] t), ⟨b', y⟩].length ∧
        p.on I q (Expr.pair x y) b = onRow I q ps [⟨a, x⟩, ⟨b', y⟩] b := by
  intro p r h b
  unfold onProd at h
  split at h <;> cases h <;> simp [Pat.on, onFields, onRow, front] <;> rfl

theorem lit_on {p : Pat} {l : Lit} (h : p.lit? = some l) (v : Expr [] t) (b : List Bnd) :
    p.on I q v b = if l.holds q v then some b else none := by
  cases p <;> cases h <;> simp [Pat.on]

/-- Two different integers, or two different strings, are not both equal to the value. -/
theorem holds_unique {l m : Lit} (ht : m.ty = l.ty) (hf : ∀ s, m ≠ .flt s) (hne : m ≠ l)
    (v : Expr [] t) (hl : l.holds q v = true) : m.holds q v = false := by
  cases l <;> cases m <;> simp [Lit.ty, Lit.holds] at ht hf hl ⊢
  · intro h; exact hne (by rw [← h, ← hl])
  · intro h
    refine hne ?_
    rw [hl] at h
    simp only [bytes] at h
    exact congrArg _ (String.toByteArray_inj.mp (ByteArray.ext (Array.toList_inj.mp h.symm)))

theorem onYes_ok {l : Lit} (v : Expr [] t) (hl : l.holds q v = true) :
    ∀ p r, onYes l p = some r → ∀ b, match r with
    | none => p.on I q v b = none
    | some ps => ps.length = [(⟨t, v⟩ : (t : Ty) × Expr [] t)].length ∧
        p.on I q v b = onRow I q ps [⟨t, v⟩] b := by
  intro p r h b
  unfold onYes at h
  split at h
  · cases h; simp [onRow, front, Pat.on]
  · cases hm : p.lit? with
    | none => simp [hm] at h
    | some m =>
      simp only [hm, Option.bind_eq_bind, Option.bind_some] at h
      split at h
      · cases h
      · next ht =>
        have ht : m.ty = l.ty := by simpa using ht
        split at h
        · next e => cases h; subst e; simp [lit_on hm, hl, onRow, front, Pat.on]
        · next hne =>
          split at h <;> cases h
          · simp [onRow, front]
          · next hf => simp [lit_on hm, holds_unique ht (fun s e => hf s e) hne v hl]

theorem onNo_ok {l : Lit} (v : Expr [] t) (hl : l.holds q v = false) :
    ∀ p r, onNo l p = some r → ∀ b, match r with
    | none => p.on I q v b = none
    | some ps => ps.length = [(⟨t, v⟩ : (t : Ty) × Expr [] t)].length ∧
        p.on I q v b = onRow I q ps [⟨t, v⟩] b := by
  intro p r h b
  unfold onNo at h
  split at h
  · cases h; simp [onRow, front, Pat.on]
  · cases hm : p.lit? with
    | none => simp [hm] at h
    | some m =>
      simp only [hm, Option.bind_eq_bind, Option.bind_some] at h
      split at h
      · cases h
      · split at h
        · next e => cases h; subst e; simp [lit_on hm, hl]
        · cases h; simp [onRow, front]

/-- `Pat.on` for the value `e`, when the contents are `w` and the constructors `cons`. -/
def onSum (I : Info) (q : String → Bool) (e : Expr [] s) (cons : List (String × List Ty)) (w : Expr [] t) :
    Pat → List Bnd → Option (List Bnd)
  | .con c ps, b => match pick cons w with
    | some (c', ⟨_, x⟩) => if c = c' then onFields I q ps x b else none
    | none => none
  | p, b => p.on I q e b

theorem onSum_eq (w : Expr [] (Decls.body d)) (hc : I.cons d = .ok cons) (p : Pat) (b : List Bnd) :
    onSum I q (.con w) cons w p b = p.on I q (Expr.con w) b := by
  cases p <;> simp [onSum, Pat.on, hc]

theorem onCon_ok {e : Expr [] s} {cons : List (String × List Ty)} (w : Expr [] t) {x : Expr [] u}
    (hp : pick cons w = some (c, ⟨u, x⟩)) :
    ∀ p r, onCon c n p = .ok r → ∀ b, match r with
    | none => onSum I q e cons w p b = none
    | some ps => ps.length = [(⟨u, x⟩ : (t : Ty) × Expr [] t)].length ∧
        onSum I q e cons w p b = onRow I q ps [⟨u, x⟩] b := by
  intro p r h b
  unfold onCon at h
  split at h
  · cases h; simp [onSum, onRow, front, Pat.on]
  · next c' ps =>
    split at h
    · next hc => cases h; simp [onSum, hp, hc]
    · next hc =>
      have hc : c' = c := by simpa using hc
      split at h
      · cases h
      · cases h
        simp only [onSum, hp, hc, onRow, front, List.length_cons, List.length_nil, ite_true, true_and]
        split <;> simp [onFields, Pat.on]
  · cases h

theorem go_run {x : Except Fail α} {k : α → Tree g} {ρ : Vals g} (h : (Tree.go x k).run q ρ = some o) :
    ∃ y, x = .ok y ∧ (k y).run q ρ = some o := by
  cases x with
  | error f => simp [Tree.go, Tree.run] at h
  | ok y => exact ⟨y, rfl, h⟩

theorem firstBy_ren (hd : Pat → List Bnd → Option (List Bnd)) (rows : List (Row g)) (σ : Ren g d)
    (vs : List ((t : Ty) × Expr [] t)) {ρ : Vals g} {ρ' : Vals d} (hρ : ∀ t v, ρ' t (σ t v) = ρ t v) :
    firstBy I q hd (rows.map fun r => { r with binds := r.binds.ren σ }) vs ρ' = firstBy I q hd rows vs ρ := by
  have : (fun t v => ρ' t (σ t v)) = ρ := by funext t v; exact hρ t v
  simp only [firstBy, List.findSome?_map]
  congr 1
  funext r
  simp only [Function.comp, Scope.eval_ren, this]

/-- One step in the matrix, when `compile` is right for what remains. -/
theorem step_run {hd : Pat → List Bnd → Option (List Bnd)}
    {f : Pat → Except Fail (Option (List Pat))} {σ : Ren g d} {ρ : Vals g} {ρ' : Vals d}
    {rows : List (Row g)} {new : Cols d} {cs : Cols g} {k : Cols d → List (Row d) → Tree d} {o : Out d}
    (hρ : ∀ t v, ρ' t (σ t v) = ρ t v)
    (hf : ∀ p r, f p = .ok r → ∀ b, match r with
      | none => hd p b = none
      | some ps => ps.length = (Cols.eval new ρ').length ∧ hd p b = onRow I q ps (Cols.eval new ρ') b)
    (hk : ∀ rows, (k (new ++ Cols.ren cs σ) rows).run q ρ' = some o →
      first I q rows (new ++ Cols.ren cs σ) ρ' = some (o.body, o.binds.eval o.env))
    (h : (Tree.go (refine f σ rows) (k (new ++ Cols.ren cs σ))).run q ρ' = some o) :
    firstBy I q hd rows (Cols.eval cs ρ) ρ = some (o.body, o.binds.eval o.env) := by
  obtain ⟨rows', hr, h⟩ := go_run h
  have e : Cols.eval (new ++ Cols.ren cs σ) ρ' = Cols.eval new ρ' ++ Cols.eval cs ρ := by
    have : (fun t v => ρ' t (σ t v)) = ρ := by funext t v; exact hρ t v
    rw [show Cols.eval (new ++ Cols.ren cs σ) ρ' = Cols.eval new ρ' ++ Cols.eval (Cols.ren cs σ) ρ' by
      simp [Cols.eval], Cols.eval_ren, this]
  rw [← refine_first hρ _ hf hr, ← hk _ h, first, e]

omit [Decls] in
theorem Cols.ren_id (cs : Cols g) : Cols.ren cs Ren.id = cs := by
  simp [Cols.ren, Ren.id]

theorem sums_run {k : ∀ {g : Ctx}, Cols g → List (Row g) → Tree g} (e : Expr [] s)
    (hk : ∀ {g : Ctx} (cs : Cols g) rows (ρ : Vals g) o, ρ.Ok → (k cs rows).run q ρ = some o →
      first I q rows cs ρ = some (o.body, o.binds.eval o.env)) :
    ∀ (cons : List (String × List Ty)) {g : Ctx} {t : Ty} (v : Var g t) (cs : Cols g)
      (rows : List (Row g)) (ρ : Vals g) (o : Out g), ρ.Ok → (Tree.sums k cons v cs rows).run q ρ = some o →
      firstBy I q (onSum I q e cons (ρ t v)) rows (Cols.eval cs ρ) ρ = some (o.body, o.binds.eval o.env)
  | [], _, _, _, _, _, _, _, _, h => by simp [Tree.sums, Tree.run] at h
  | [(c, ts)], g, t, v, cs, rows, ρ, o, hρ, h => by
    simp only [Tree.sums] at h
    refine step_run (σ := Ren.id) (ρ' := ρ) (new := [⟨t, v⟩]) (k := k) (fun _ _ => rfl) ?_
      (fun rows h => hk _ rows ρ o hρ h) (by rw [Cols.ren_id]; exact h)
    exact onCon_ok _ (by simp [pick])
  | (c, ts) :: c' :: cons, _, .sum a b, v, cs, rows, ρ, o, hρ, h => by
    simp only [Tree.sums, Tree.run] at h
    have hv := hρ _ v
    generalize hw : ρ _ v = w at h hv
    cases hv with
    | @inl _ _ x hx =>
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨o, h, rfl⟩ := h
      refine step_run (o := o) (σ := Ren.wk) (ρ' := Subst.cons x ρ) (new := [⟨a, .here⟩]) (k := k)
        (fun _ _ => rfl) ?_ (fun rows h => hk _ rows _ o (hρ.cons hx) h) h
      exact onCon_ok _ (by simp [pick]; rfl)
    | @inr _ _ y hy =>
      simp only [Option.map_eq_some_iff] at h
      obtain ⟨o, h, rfl⟩ := h
      have ih := sums_run e hk (c' :: cons) .here _ _ _ o (hρ.cons hy) h
      rw [firstBy_ren _ _ Ren.wk _ (ρ := ρ) (fun _ _ => rfl), Cols.eval_ren] at ih
      exact ih
  | _ :: _ :: _, _, .int, _, _, _, _, _, _, h | _ :: _ :: _, _, .float, _, _, _, _, _, _, h
  | _ :: _ :: _, _, .bool, _, _, _, _, _, _, h | _ :: _ :: _, _, .str, _, _, _, _, _, _, h
  | _ :: _ :: _, _, .unit, _, _, _, _, _, _, h | _ :: _ :: _, _, .fn _ _, _, _, _, _, _, _, h
  | _ :: _ :: _, _, .prod _ _, _, _, _, _, _, _, h | _ :: _ :: _, _, .data _, _, _, _, _, _, _, h => by
    simp [Tree.sums, Tree.run] at h

/-- Where the tree ends up is the first row that fits. -/
theorem compile_run : ∀ (n : Nat) {g : Ctx} (cs : Cols g) (rows : List (Row g)) (ρ : Vals g) (o : Out g),
    ρ.Ok → (Tree.compile I n cs rows).run q ρ = some o →
    first I q rows cs ρ = some (o.body, o.binds.eval o.env)
  | _, _, cs, [], _, _, _, h => by unfold Tree.compile at h; simp [Tree.run] at h
  | _, _, [], r :: rs, ρ, o, _, h => by
    unfold Tree.compile at h
    simp only [Tree.run, Option.some.injEq] at h
    subst h
    simp [first, Cols.eval, onRow]
  | 0, _, _ :: _, _ :: _, _, _, _, h => by unfold Tree.compile at h; simp [Tree.run] at h
  | n + 1, g, ⟨t, v⟩ :: cs, r :: rs, ρ, o, hρ, h => by
    have ih {g : Ctx} (cs : Cols g) rows ρ o := compile_run n cs rows ρ o
    rw [← start_first hρ, first_eq]
    unfold Tree.compile at h
    generalize (r :: rs).map (Row.start I v) = rows at h ⊢
    have here {f : Pat → Option (Option (List Pat))} {w : Fail} (new : Cols g)
        (hf : ∀ p r, f p = some r → ∀ b, match r with
          | none => p.on I q (ρ t v) b = none
          | some ps => ps.length = (Cols.eval new ρ).length ∧ p.on I q (ρ t v) b = onRow I q ps (Cols.eval new ρ) b)
        (h : (Tree.go (refine (orElse w ∘ f) Ren.id rows) (Tree.compile I n (new ++ cs))).run q ρ = some o) :
        firstBy I q (fun p b => p.on I q (ρ t v) b) rows (Cols.eval cs ρ) ρ
          = some (o.body, o.binds.eval o.env) :=
      step_run (σ := Ren.id) (ρ' := ρ) (new := new) (k := Tree.compile I n) (fun _ _ => rfl)
        (fun p r h => hf p r (orElse_ok h)) (fun rows h => ih _ rows ρ o hρ h)
        (by rw [Cols.ren_id]; exact h)
    simp only at h
    split at h
    · exact here [] (onWild_ok _) h
    · next p _ =>
      have rest : ∀ {w : Fail}, (match p.lit? with
          | none => Tree.fail w
          | some l => if l.ty ≠ t then .fail w else
            .lit v l
              (fun _ => .go (refine (orElse w ∘ onYes l) Ren.id rows) (Tree.compile I n (⟨t, v⟩ :: cs)))
              (fun _ => .go (refine (orElse w ∘ onNo l) Ren.id rows) (Tree.compile I n (⟨t, v⟩ :: cs)))).run q ρ = some o →
          firstBy I q (fun p b => p.on I q (ρ t v) b) rows (Cols.eval cs ρ) ρ
            = some (o.body, o.binds.eval o.env) := by
        intro w h
        split at h
        · simp [Tree.run] at h
        · split at h
          · simp [Tree.run] at h
          · simp only [Tree.run] at h
            split at h
            · next hl => exact here [⟨_, _⟩] (onYes_ok _ hl) h
            · next hl => exact here [⟨_, _⟩] (onNo_ok _ (by simpa using hl)) h
      cases t with
      | unit => exact here [] (onUnit_ok _) h
      | bool =>
        simp only [Tree.run] at h
        have hv := hρ _ v
        generalize hw : ρ _ v = w at h hv
        cases hv
        next d =>
        have hb := onBool_ok (I := I) (q := q) d
        rw [← hw] at hb
        rw [← hw]
        cases d <;> exact here [] hb h
      | prod a b =>
        simp only [Tree.run] at h
        have hv := hρ _ v
        generalize hw : ρ _ v = w at h hv ⊢
        cases hv with
        | pair hx hy =>
          simp only [Option.map_eq_some_iff] at h
          obtain ⟨o, h, rfl⟩ := h
          exact step_run (o := o) (σ := Ren.wk.then Ren.wk) (ρ' := (Subst.cons _ ρ).cons _)
            (new := [⟨a, .there .here⟩, ⟨b, .here⟩]) (k := Tree.compile I n) (fun _ _ => rfl)
            (fun p r h => onProd_ok _ _ p r (orElse_ok h))
            (fun rows h => ih _ rows _ o ((hρ.cons hx).cons hy) h) h
      | data d =>
        have h' := go_run h
        clear h
        obtain ⟨cons, hc, h⟩ := h'
        split at h
        · simp [Tree.run] at h
        · simp only [Tree.run] at h
          have hv := hρ _ v
          generalize hw : ρ _ v = w at h hv ⊢
          cases hv with
          | @con _ x hx =>
            simp only [Option.map_eq_some_iff] at h
            obtain ⟨o, h, rfl⟩ := h
            have := sums_run (I := I) (.con x) (fun cs rows ρ o => ih cs rows ρ o) cons .here _ _ _ o (hρ.cons hx) h
            rw [firstBy_ren _ _ Ren.wk _ (ρ := ρ) (fun _ _ => rfl), Cols.eval_ren] at this
            simp only [← onSum_eq (I := I) (q := q) x hc]
            exact this
      | _ => exact rest h

/-! ## The floats in the patterns

Only floats that are written in a pattern are compared. `S` is a set that contains them. -/

mutual
def Pat.flts : Pat → List String
  | .flt s => [s]
  | .con _ ps | .tup ps => fltss ps
  | _ => []
def fltss : List Pat → List String
  | [] => []
  | p :: ps => p.flts ++ fltss ps
end

def Within (S : String → Prop) (ps : List Pat) : Prop := ∀ s ∈ fltss ps, S s

def Tree.Within (S : String → Prop) : Tree g → Prop
  | .fail _ | .leaf .. => True
  | .bool _ x y | .case _ x y => (x ()).Within S ∧ (y ()).Within S
  | .lit _ l x y => (∀ s, l = .flt s → S s) ∧ (x ()).Within S ∧ (y ()).Within S
  | .split _ x | .open _ x => (x ()).Within S

section
variable {S : String → Prop}

omit [Decls] in
theorem within_append : Within S (ps ++ qs) ↔ Within S ps ∧ Within S qs := by
  have : ∀ ps, fltss (ps ++ qs) = fltss ps ++ fltss qs := by
    intro ps; induction ps with
    | nil => rfl
    | cons p ps ih => simp [fltss, ih]
  simp [Within, this, or_imp, forall_and]

omit [Decls] in
theorem within_cons : Within S (p :: ps) ↔ (∀ s ∈ p.flts, S s) ∧ Within S ps := by
  simp [Within, fltss, or_imp, forall_and]

omit [Decls] in
theorem within_front (h : Within S ps) : Within S [front ps] ∧ Within S ps.tail := by
  cases ps with
  | nil => simp [Within, front, fltss, Pat.flts]
  | cons p ps => rw [within_cons] at h; exact ⟨within_cons.2 ⟨h.1, by simp [Within, fltss]⟩, h.2⟩

omit [Decls] in
theorem within_wild : Within S [.wild] := by simp [Within, fltss, Pat.flts]

/-- `f` adds no floats. -/
def Less (f : Pat → Except Fail (Option (List Pat))) : Prop :=
  ∀ S p ps, f p = .ok (some ps) → Within S [p] → Within S ps

omit [Decls] in
theorem refine_within {f : Pat → Except Fail (Option (List Pat))} (hf : Less f) {σ : Ren g d} :
    ∀ {rows : List (Row g)} {rows'}, refine f σ rows = .ok rows' →
      (∀ r ∈ rows, Within S r.pats) → ∀ r ∈ rows', Within S r.pats
  | [], _, h, _ => by cases h; simp
  | r :: rs, _, h, hr => by
    simp only [refine, bind, Except.bind] at h
    split at h
    · cases h
    · next p hp =>
      split at h
      · cases h
      · next rs' hrs =>
        have ih := refine_within hf hrs fun r h => hr r (.tail _ h)
        cases p with
        | none => cases h; exact ih
        | some ps =>
          cases h
          have h := within_front (hr r (.head _))
          intro r' hr'
          cases hr' with
          | head => exact within_append.2 ⟨hf _ _ _ hp h.1, h.2⟩
          | tail _ h => exact ih _ h

omit [Decls] in
theorem less {w : Fail} {f : Pat → Option (Option (List Pat))}
    (h : ∀ S p ps, f p = some (some ps) → Within S [p] → Within S ps) : Less (orElse w ∘ f) :=
  fun S p ps hp => h S p ps (orElse_ok hp)

omit [Decls] in
theorem less_wild : ∀ S p ps, onWild p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h; cases p <;> cases h; simp [Within, fltss]

omit [Decls] in
theorem less_unit : ∀ S p ps, onUnit p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h; cases p <;> cases h <;> simp [Within, fltss]

omit [Decls] in
theorem less_bool (b : Bool) : ∀ S p ps, onBool b p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h
  cases p <;> simp [onBool] at h
  · subst h; simp [Within, fltss]
  · obtain ⟨_, rfl⟩ := h; simp [Within, fltss]

omit [Decls] in
theorem less_prod : ∀ S p ps, onProd p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h
  unfold onProd at h
  split at h <;> cases h <;> simp [Within, fltss, Pat.flts]

omit [Decls] in
theorem less_yes (l : Lit) : ∀ S p ps, onYes l p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h hp
  unfold onYes at h
  split at h
  · cases h; exact hp
  · cases hm : p.lit? with
    | none => simp [hm] at h
    | some m =>
      simp only [hm, Option.bind_eq_bind, Option.bind_some] at h
      split at h
      · cases h
      · split at h
        · cases h; exact within_wild
        · split at h <;> cases h; exact hp

omit [Decls] in
theorem less_no (l : Lit) : ∀ S p ps, onNo l p = some (some ps) → Within S [p] → Within S ps := by
  intro S p ps h hp
  unfold onNo at h
  split at h
  · cases h; exact hp
  · cases hm : p.lit? with
    | none => simp [hm] at h
    | some m =>
      simp only [hm, Option.bind_eq_bind, Option.bind_some] at h
      split at h
      · cases h
      · split at h <;> cases h; exact hp

omit [Decls] in
theorem less_con (c : String) (n : Nat) : Less (onCon c n) := by
  intro S p ps h hp
  unfold onCon at h
  split at h
  · cases h; exact hp
  · split at h
    · cases h
    · split at h
      · cases h
      · cases h
        split
        · exact within_wild
        all_goals simpa [Within, fltss, Pat.flts] using hp
  · cases h

theorem go_within {x : Except Fail α} {k : α → Tree g} (h : ∀ y, x = .ok y → (k y).Within S) :
    (Tree.go x k).Within S := by
  cases x with
  | error _ => trivial
  | ok y => exact h y rfl

theorem sums_within {k : ∀ {g : Ctx}, Cols g → List (Row g) → Tree g}
    (hk : ∀ {g : Ctx} (cs : Cols g) rows, (∀ r ∈ rows, Within S r.pats) → (k cs rows).Within S) :
    ∀ (cons : List (String × List Ty)) {g : Ctx} {t : Ty} (v : Var g t) (cs : Cols g)
      (rows : List (Row g)), (∀ r ∈ rows, Within S r.pats) → (Tree.sums k cons v cs rows).Within S
  | [], _, _, _, _, _, _ => trivial
  | [(c, ts)], _, _, _, _, _, hr => go_within fun _ h => hk _ _ (refine_within (less_con _ _) h hr)
  | (c, ts) :: c' :: cons, _, .sum a b, v, cs, rows, hr =>
    ⟨go_within fun _ h => hk _ _ (refine_within (less_con _ _) h hr),
      sums_within hk (c' :: cons) _ _ _ (by simpa using hr)⟩
  | _ :: _ :: _, _, .int, _, _, _, _ | _ :: _ :: _, _, .float, _, _, _, _
  | _ :: _ :: _, _, .bool, _, _, _, _ | _ :: _ :: _, _, .str, _, _, _, _
  | _ :: _ :: _, _, .unit, _, _, _, _ | _ :: _ :: _, _, .fn _ _, _, _, _, _
  | _ :: _ :: _, _, .prod _ _, _, _, _, _ | _ :: _ :: _, _, .data _, _, _, _, _ => trivial

omit [Decls] in
theorem start_within (v : Var g t) (r : Row g) (h : Within S r.pats) : Within S (Row.start I v r).pats := by
  have h' := (within_front h).2
  have hw : ∀ p, p.flts = [] → Within S (p :: r.pats.tail) := fun p hp =>
    within_cons.2 ⟨by simp [hp], h'⟩
  unfold Row.start
  split
  · exact hw _ rfl
  · split
    · exact h
    · split
      · exact hw _ rfl
      · split
        · exact hw _ rfl
        · exact h
  · exact h

theorem compile_within : ∀ (n : Nat) {g : Ctx} (cs : Cols g) (rows : List (Row g)),
    (∀ r ∈ rows, Within S r.pats) → (Tree.compile I n cs rows).Within S
  | _, _, cs, [], _ => by unfold Tree.compile; trivial
  | _, _, [], r :: rs, _ => by unfold Tree.compile; trivial
  | 0, _, _ :: _, _ :: _, _ => by unfold Tree.compile; trivial
  | n + 1, g, ⟨t, v⟩ :: cs, r :: rs, hr => by
    have hr : ∀ r' ∈ (r :: rs).map (Row.start I v), Within S r'.pats := by
      intro r' h'
      obtain ⟨r, h, rfl⟩ := List.mem_map.1 h'
      exact start_within v r (hr r h)
    unfold Tree.compile
    generalize (r :: rs).map (Row.start I v) = rows at hr ⊢
    have step {d : Ctx} {f} (hf : Less f) (σ : Ren g d) (cs : Cols d) :
        (Tree.go (refine f σ rows) (Tree.compile I n cs)).Within S :=
      go_within fun _ h => compile_within n _ _ (refine_within hf h hr)
    simp only
    split
    · exact step (less less_wild) _ _
    · next p hp =>
      have hp : Within S [p] := by
        obtain ⟨r, h, rfl⟩ := List.mem_map.1 (List.mem_of_find?_eq_some hp)
        exact (within_front (hr r h)).1
      split
      · exact step (less less_unit) _ _
      · exact ⟨step (less (less_bool _)) _ _, step (less (less_bool _)) _ _⟩
      · exact step (less less_prod) _ _
      · refine go_within fun cons _ => ?_
        split
        · trivial
        · exact sums_within (fun cs rows h => compile_within n cs rows h) cons _ _ _ (by simpa using hr)
      · split
        · trivial
        · next l hl =>
          split
          · trivial
          · refine ⟨?_, step (less (less_yes _)) _ _, step (less (less_no _)) _ _⟩
            rintro s rfl
            cases p <;> cases hl
            exact hp _ (by simp [fltss, Pat.flts])

end

/-! ## The program follows the tree -/

omit [Decls] in
theorem bind_ok {x : M α} {f : α → M β} : (x >>= f) s = .ok r ↔ ∃ a s1, x s = .ok (a, s1) ∧ f a s1 = .ok r := by
  simp only [bind, StateT.bind, Except.bind]
  cases x s with
  | error e => simp
  | ok y =>
    obtain ⟨a, s1⟩ := y
    exact ⟨fun h => ⟨a, s1, rfl, h⟩, fun ⟨_, _, e, h⟩ => by cases e; exact h⟩

omit [Decls] in
theorem pure_ok {x : α} : (pure x : M α) s = .ok r ↔ r = (x, s) := by
  simp [pure, StateT.pure, Except.pure, eq_comm]

theorem castBy_ok {e : A g t'} (h : castBy nm t e s = .ok (e', s')) : ∃ h : t' = t, e' = h ▸ e := by
  unfold castBy at h
  split at h
  · next ht => simp only [pure_ok, Prod.mk.injEq] at h; exact ⟨ht, h.1⟩
  · cases h

theorem mkIte_ok {x y : M (R g)} (h : mkIte nm c x y s = .ok (⟨u, a⟩, s')) :
    ∃ x' y' s1 s2, x s = .ok (⟨u, x'⟩, s1) ∧ y s1 = .ok (⟨u, y'⟩, s2) ∧ a = .ite c x' y' := by
  simp only [mkIte, bind_ok, pure_ok] at h
  obtain ⟨⟨_, x'⟩, s1, hx, ⟨_, y'⟩, s2, hy, z, s3, hz, h⟩ := h
  obtain ⟨e, rfl⟩ := castBy_ok hz
  cases e
  cases h
  exact ⟨_, _, _, _, hx, hy, rfl⟩

/-- The comparison `eq` of a float with a constant `s` in `S` answers `q s`. -/
def EqOk (eq : ∀ {d : Ctx}, Ren g d → Var d .float → String → M (A d .bool)) (ρ : Vals g)
    (S : String → Prop) (q : String → Bool) : Prop :=
  ∀ {d : Ctx} (σ : Ren g d) (η : Vals d), η.Ok → (∀ t v, η t (σ t v) = ρ t v) →
    ∀ v s c st st', S s → eq σ v s st = .ok (c, st') → Reach (c.erase.subst η) (.litBool (q s))

theorem test_ok {eq : Var g .float → String → M (A g .bool)} {ρ : Vals g} (hρ : ρ.Ok)
    (l : Lit) (he : ∀ v s c st st', l = .flt s → eq v s st = .ok (c, st') → Reach (c.erase.subst ρ) (.litBool (q s)))
    (v : Var g t) (h : l.test eq v s = .ok (c, s')) :
    Reach (c.erase.subst ρ) (.litBool (l.holds q (ρ t v))) := by
  unfold Lit.test at h
  split at h
  · next n v =>
    cases h
    have hv := hρ _ v
    simp only [A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv
    exact .step .cmpV .refl
  · next s v =>
    cases h
    have hv := hρ _ v
    simp only [A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv
    exact .step (.primV (.pair .str .str)) .refl
  · next s v => exact he _ _ _ _ _ rfl h
  · cases h

/-- If the tree became a program, then the tree leads to a branch, and the program reduces
to what `k` gave for it. -/
theorem build_reach {nm : Ty → String} {S : String → Prop} : ∀ {g : Ctx} (T : Tree g)
    (eq : ∀ {d : Ctx}, Ren g d → Var d .float → String → M (A d .bool))
    (k : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)) {s s' u} {a : A g u},
    T.build nm eq k s = .ok (⟨u, a⟩, s') → T.Within S → ∀ {ρ : Vals g}, ρ.Ok → EqOk eq ρ S q →
    ∃ o, T.run q ρ = some o ∧ (∀ t v, o.env t (o.ren t v) = ρ t v) ∧ o.env.Ok ∧
      ∃ b s1 s2, k o.ren o.binds o.body s1 = .ok (⟨u, b⟩, s2) ∧
        Reach (a.erase.subst ρ) (b.erase.subst o.env) := by
  intro g T
  induction T with
  | fail f => intro _ _ _ _ _ _ h; cases h
  | leaf b e =>
    intro eq k s s' u a h _ ρ hρ _
    exact ⟨_, rfl, fun _ _ => rfl, hρ, _, _, _, h, .refl⟩
  | bool v x y ihx ihy =>
    intro eq k s s' u a h hS ρ hρ he
    obtain ⟨x', y', s1, s2, hx, hy, rfl⟩ := mkIte_ok h
    have hv := hρ _ v
    simp only [Tree.run, A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv
    next c =>
    cases c
    · obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihy () eq k hy hS.2 hρ he
      exact ⟨o, h1, h2, h3, b, t1, t2, h4, .step .iteF h5⟩
    · obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihx () eq k hx hS.1 hρ he
      exact ⟨o, h1, h2, h3, b, t1, t2, h4, .step .iteT h5⟩
  | lit v l x y ihx ihy =>
    intro eq k s s' u a h hS ρ hρ he
    simp only [Tree.build, bind_ok] at h
    obtain ⟨c, s0, hc, h⟩ := h
    obtain ⟨x', y', s1, s2, hx, hy, rfl⟩ := mkIte_ok h
    have ht := test_ok hρ l (fun v s c st st' e => he Ren.id ρ hρ (fun _ _ => rfl) v s c st st' (hS.1 s e)) v hc
    have ht := Reach.within (C := fun c => .ite c (x'.erase.subst ρ) (y'.erase.subst ρ)) .ite ht
    simp only [Tree.run, A.erase, Expr.subst]
    cases hl : l.holds q (ρ _ v) <;> rw [hl] at ht
    · obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihy () eq k hy hS.2.2 hρ he
      exact ⟨o, h1, h2, h3, b, t1, t2, h4, ht.trans (.step .iteF h5)⟩
    · obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihx () eq k hx hS.2.1 hρ he
      exact ⟨o, h1, h2, h3, b, t1, t2, h4, ht.trans (.step .iteT h5)⟩
  | split v x ih =>
    intro eq k s s' u a h hS ρ hρ he
    simp only [Tree.build, bind_ok, pure_ok] at h
    obtain ⟨⟨_, x'⟩, s1, hx, h⟩ := h
    cases h
    have hv := hρ _ v
    simp only [Tree.run, A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv with
    | pair hy hz =>
      obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ih () _ _ hx hS ((hρ.cons hy).cons hz)
        (fun σ η hη hσ => he _ η hη fun t v => hσ t (.there (.there v)))
      refine ⟨_, by simp only [h1]; rfl, fun t v => h2 t (.there (.there v)), h3, b, t1, t2, h4, .step (.splitV hy hz) ?_⟩
      rw [subst_inst₂]; exact h5
  | case v x y ihx ihy =>
    intro eq k s s' u a h hS ρ hρ he
    simp only [Tree.build, bind_ok, pure_ok] at h
    obtain ⟨⟨_, x'⟩, s1, hx, ⟨_, y'⟩, s2, hy, z, s3, hz, h⟩ := h
    obtain ⟨e, rfl⟩ := castBy_ok hz
    cases e
    cases h
    have hv := hρ _ v
    simp only [Tree.run, A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv with
    | inl hw =>
      obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihx () _ _ hx hS.1 (hρ.cons hw)
        (fun σ η hη hσ => he _ η hη fun t v => hσ t (.there v))
      refine ⟨_, by simp only [h1]; rfl, fun t v => h2 t (.there v), h3, b, t1, t2, h4, .step (.caseL hw) ?_⟩
      rw [subst_inst]; exact h5
    | inr hw =>
      obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ihy () _ _ hy hS.2 (hρ.cons hw)
        (fun σ η hη hσ => he _ η hη fun t v => hσ t (.there v))
      refine ⟨_, by simp only [h1]; rfl, fun t v => h2 t (.there v), h3, b, t1, t2, h4, .step (.caseR hw) ?_⟩
      rw [subst_inst]; exact h5
  | «open» v x ih =>
    intro eq k s s' u a h hS ρ hρ he
    simp only [Tree.build, bind_ok, pure_ok] at h
    obtain ⟨⟨_, x'⟩, s1, hx, h⟩ := h
    cases h
    have hv := hρ _ v
    simp only [Tree.run, A.erase, Expr.subst]
    generalize ρ _ v = w at hv
    cases hv with
    | con hw =>
      obtain ⟨o, h1, h2, h3, b, t1, t2, h4, h5⟩ := ih () _ _ hx hS (hρ.cons hw)
        (fun σ η hη hσ => he _ η hη fun t v => hσ t (.there v))
      refine ⟨_, by simp only [h1]; rfl, fun t v => h2 t (.there v), h3, b, t1, t2, h4, .step (.openV hw) ?_⟩
      rw [subst_inst]; exact h5

/-- If `matrix` gave the program `a`, then for all values `ρ` there is a row that fits, and
`a` reduces to what `leaf` gave for the branch in the *first* such row. The branch was
translated with the names of the pattern first in the context, and they have the values that
`Pat.on` gives.

Floats have no values in the model. `q s` is the answer to whether the number is equal to
`s`, and `he` says that the program gets the same answer, for those `s` that are written in
some pattern. -/
theorem matrix_correct {eq : ∀ {d : Ctx}, Ren g d → Var d .float → String → M (A d .bool)}
    {sc : Scope g} {cs : Cols g} {rows : List (Row g)}
    {leaf : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)} {a : A g u}
    (h : matrix I eq sc cs rows leaf s = .ok (⟨u, a⟩, s'))
    {ρ : Vals g} (hρ : ρ.Ok)
    (he : EqOk eq ρ (fun s => ∃ r ∈ rows, s ∈ fltss r.pats) q) :
    ∃ e bs, first I q rows cs ρ = some (e, bs) ∧
      ∃ (d : Ctx) (σ : Ren g d) (η : Vals d) (sc' : Scope d) (b : A d u) (s1 s2 : Nat),
        leaf σ sc' e s1 = .ok (⟨u, b⟩, s2) ∧
        sc'.eval η = bs ++ sc.eval ρ ∧ (∀ t v, η t (σ t v) = ρ t v) ∧ η.Ok ∧
        Reach (a.erase.subst ρ) (b.erase.subst η) := by
  obtain ⟨o, h1, h2, h3, b, s1, s2, h4, h5⟩ := build_reach _ _ _ h
    (compile_within _ _ _ fun r hr s hs => ⟨r, hr, hs⟩) hρ he
  simp only [bind_ok] at h4
  obtain ⟨_, s0, _, h4⟩ := h4
  refine ⟨_, _, compile_run _ _ _ _ _ hρ h1, _, o.ren, o.env, _, b, s0, s2, h4, ?_, h2, h3, h5⟩
  have : (fun t v => o.env t (o.ren t v)) = ρ := by funext t v; exact h2 t v
  rw [show Scope.eval (o.binds ++ sc.ren o.ren) o.env = o.binds.eval o.env ++ (sc.ren o.ren).eval o.env by
    simp [Scope.eval], Scope.eval_ren, this]

/-- info: 'LarkCheck.matrix_correct' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms matrix_correct

end

end

end LarkCheck
