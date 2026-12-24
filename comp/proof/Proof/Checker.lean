import Proof.Descend
import Proof.Linear

/-!
# A type checker for the refinements

`HasR` in `Proof.Descend` is a set of rules. Here is a program, `check`, that decides
whether an annotated program follows them, and `check_sound`: what `check` accepts has a
derivation.

Two things differ from the rules.

* The refinements are syntax (`S`), not Lean functions, so that they can be computed with.
The predicates are linear: `s ≤ t`, `s = t`, `s ≠ t`, `∧` and `∨`. `S.sem` gives the
corresponding `RTy`.
* The programs (`A`) have annotations: a type on each inner function that does not get its
type from outside, and a choice of numbers where a `∀` is to be used. `A.erase` removes
them.

The numbers bound by `∀` are not visible in the program. They are called `gh 0`, `gh 1`, …
with the innermost first.
-/

namespace Proof.Lark.Checker
open Linear

set_option linter.unusedSectionVars false

/-! ## Terms and predicates -/

inductive Tm (V : Type)
  | lit (n : Int)
  | var (v : V)
  /-- A number bound by `∀`. -/
  | gh  (k : Nat)
  | add (s t : Tm V)
  | sub (s t : Tm V)
  /-- A constant times a term. -/
  | mul (n : Int) (t : Tm V)

inductive P (V : Type)
  | tt
  | le  (s t : Tm V)
  | eq  (s t : Tm V)
  | ne  (s t : Tm V)
  | and (p q : P V)
  | or  (p q : P V)

/-- `s < t` -/
abbrev P.lt (s t : Tm V) : P V := .le (.add s (.lit 1)) t

namespace Tm

def eval (ρ : Nat → Int) (η : V → Int) : Tm V → Int
  | lit n   => n
  | var v   => η v
  | gh k    => ρ k
  | add s t => s.eval ρ η + t.eval ρ η
  | sub s t => s.eval ρ η - t.eval ρ η
  | mul n t => n * t.eval ρ η

def bind (σ : V → Tm W) : Tm V → Tm W
  | lit n   => lit n
  | var v   => σ v
  | gh k    => gh k
  | add s t => add (s.bind σ) (t.bind σ)
  | sub s t => sub (s.bind σ) (t.bind σ)
  | mul n t => mul n (t.bind σ)

/-- Like `bind`, but fails if a variable has no counterpart. -/
def part (σ : V → Option (Tm W)) : Tm V → Option (Tm W)
  | lit n   => some (lit n)
  | var v   => σ v
  | gh k    => some (gh k)
  | add s t => match s.part σ, t.part σ with
    | some s, some t => some (add s t)
    | _,      _      => none
  | sub s t => match s.part σ, t.part σ with
    | some s, some t => some (sub s t)
    | _,      _      => none
  | mul n t => (t.part σ).map (mul n)

/-- Make room for a new `gh 0`. -/
def up : Tm V → Tm V
  | lit n   => lit n
  | var v   => var v
  | gh k    => gh (k + 1)
  | add s t => add s.up t.up
  | sub s t => sub s.up t.up
  | mul n t => mul n t.up

theorem eval_bind (ρ : Nat → Int) (η : W → Int) (σ : V → Tm W) (t : Tm V) :
    (t.bind σ).eval ρ η = t.eval ρ fun v => (σ v).eval ρ η := by
  induction t <;> simp_all [bind, eval]

theorem eval_part {ρ : Nat → Int} {η : V → Int} {η' : W → Int} {σ : V → Option (Tm W)}
    (hσ : ∀ v t, σ v = some t → η v = t.eval ρ η') :
    ∀ {t : Tm V} {t'}, t.part σ = some t' → t.eval ρ η = t'.eval ρ η' := by
  intro t
  induction t with
  | lit | gh => intro t' h; cases h; rfl
  | var v =>
    intro t' h
    exact hσ v t' h
  | add s t ihs iht | sub s t ihs iht =>
    intro t' h
    simp only [part] at h
    split at h
    · next hs ht => cases h; simp only [eval, ihs hs, iht ht]
    · cases h
  | mul n t ih =>
    intro t' h
    simp only [part, Option.map_eq_some_iff] at h
    obtain ⟨u, hu, rfl⟩ := h
    simp only [eval, ih hu]

/-- The values of the bound numbers when a new one is added. -/
def ext (n : Int) (ρ : Nat → Int) : Nat → Int
  | 0     => n
  | k + 1 => ρ k

theorem eval_up (n : Int) (ρ : Nat → Int) (η : V → Int) (t : Tm V) :
    t.up.eval (ext n ρ) η = t.eval ρ η := by
  induction t <;> simp_all [up, eval, ext]

end Tm
open Tm (ext)

namespace P

def holds (ρ : Nat → Int) (η : V → Int) : P V → Prop
  | tt      => True
  | le s t  => s.eval ρ η ≤ t.eval ρ η
  | eq s t  => s.eval ρ η = t.eval ρ η
  | ne s t  => s.eval ρ η ≠ t.eval ρ η
  | and p q => p.holds ρ η ∧ q.holds ρ η
  | or p q  => p.holds ρ η ∨ q.holds ρ η

def bind (σ : V → Tm W) : P V → P W
  | tt      => tt
  | le s t  => le (s.bind σ) (t.bind σ)
  | eq s t  => eq (s.bind σ) (t.bind σ)
  | ne s t  => ne (s.bind σ) (t.bind σ)
  | and p q => and (p.bind σ) (q.bind σ)
  | or p q  => or (p.bind σ) (q.bind σ)

def part (σ : V → Option (Tm W)) : P V → Option (P W)
  | tt      => some tt
  | le s t  => match s.part σ, t.part σ with
    | some s, some t => some (le s t)
    | _,      _      => none
  | eq s t  => match s.part σ, t.part σ with
    | some s, some t => some (eq s t)
    | _,      _      => none
  | ne s t  => match s.part σ, t.part σ with
    | some s, some t => some (ne s t)
    | _,      _      => none
  | and p q => match p.part σ, q.part σ with
    | some p, some q => some (and p q)
    | _,      _      => none
  | or p q  => match p.part σ, q.part σ with
    | some p, some q => some (or p q)
    | _,      _      => none

def up : P V → P V
  | tt      => tt
  | le s t  => le s.up t.up
  | eq s t  => eq s.up t.up
  | ne s t  => ne s.up t.up
  | and p q => and p.up q.up
  | or p q  => or p.up q.up

theorem holds_bind (ρ : Nat → Int) (η : W → Int) (σ : V → Tm W) (p : P V) :
    (p.bind σ).holds ρ η = p.holds ρ fun v => (σ v).eval ρ η := by
  induction p <;> simp_all [bind, holds, Tm.eval_bind]

theorem holds_part {ρ : Nat → Int} {η : V → Int} {η' : W → Int} {σ : V → Option (Tm W)}
    (hσ : ∀ v t, σ v = some t → η v = t.eval ρ η') :
    ∀ {p : P V} {p'}, p.part σ = some p' → p.holds ρ η = p'.holds ρ η' := by
  intro p
  induction p with
  | tt => intro p' h; cases h; rfl
  | le s t | eq s t | ne s t =>
    intro p' h
    simp only [part] at h
    split at h
    · next hs ht => cases h; simp only [holds, Tm.eval_part hσ hs, Tm.eval_part hσ ht]
    · cases h
  | and p q ihp ihq | or p q ihp ihq =>
    intro p' h
    simp only [part] at h
    split at h
    · next hp hq => cases h; simp only [holds, ihp hp, ihq hq]
    · cases h

/-- The part of `p` that can be stated in the new context. -/
def weaken (σ : V → Option (Tm W)) : P V → P W
  | and p q => and (p.weaken σ) (q.weaken σ)
  | p       => (p.part σ).getD tt

theorem holds_weaken {ρ : Nat → Int} {η : V → Int} {η' : W → Int} {σ : V → Option (Tm W)}
    (hσ : ∀ v t, σ v = some t → η v = t.eval ρ η') :
    ∀ {p : P V}, p.holds ρ η → (p.weaken σ).holds ρ η' := by
  have hp : ∀ p : P V, p.holds ρ η → ((p.part σ).getD tt).holds ρ η' := by
    intro p h
    cases e : p.part σ with
    | none => trivial
    | some p' => rw [holds_part hσ e] at h; exact h
  intro p
  induction p with
  | and p q ihp ihq => exact fun h => ⟨ihp h.1, ihq h.2⟩
  | _ => exact hp _

theorem holds_up (n : Int) (ρ : Nat → Int) (η : V → Int) (p : P V) :
    p.up.holds (ext n ρ) η = p.holds ρ η := by
  induction p <;> simp_all [up, holds, Tm.eval_up]

/-- The negation. -/
def neg : P V → P V
  | tt      => le (.lit 1) (.lit 0)
  | le s t  => lt t s
  | eq s t  => ne s t
  | ne s t  => eq s t
  | and p q => or p.neg q.neg
  | or p q  => and p.neg q.neg

theorem neg_ok {ρ : Nat → Int} {η : V → Int} : ∀ {p : P V}, ¬ p.holds ρ η → p.neg.holds ρ η
  | tt,      h => absurd trivial h
  | le s t,  h => by simp only [holds, neg, Tm.eval] at *; omega
  | eq s t,  h => h
  | ne s t,  h => Classical.not_not.1 h
  | and p q, h => by
    by_cases hp : p.holds ρ η
    · exact .inr (neg_ok fun hq => h ⟨hp, hq⟩)
    · exact .inl (neg_ok hp)
  | or p q,  h => ⟨neg_ok fun hp => h (.inl hp), neg_ok fun hq => h (.inr hq)⟩

end P

/-! ## Variables

A predicate may mention every number a variable has: `(x, 0)` is the number `x` itself or
the length of the string `x`, and `(x, m)` is measure number `m` of `x` from a datatype. -/

abbrev Atom (g : Ctx) := Pos g × Nat

abbrev T (g : Ctx) := Tm (Atom g)
abbrev Pr (g : Ctx) := P (Atom g)

/-- The numbers in a context. -/
abbrev _root_.Proof.Lark.IEnv.num (η : IEnv g) (a : Atom g) : Int := η a.1 a.2

/-! ## Does `q` follow from `p`? -/

def Tm.vars : Tm V → List V
  | .lit _ | .gh _           => []
  | .var v                   => [v]
  | .add s t | .sub s t      => s.vars ++ t.vars
  | .mul _ t                 => t.vars

def P.vars : P V → List V
  | .tt                      => []
  | .le s t | .eq s t | .ne s t => s.vars ++ t.vars
  | .and p q | .or p q       => p.vars ++ q.vars

theorem Tm.eval_congr {ρ : Nat → Int} {η η' : V → Int} :
    ∀ {t : Tm V}, (∀ v ∈ t.vars, η v = η' v) → t.eval ρ η = t.eval ρ η'
  | .lit _, _ | .gh _, _ => rfl
  | .var v, h => h v (List.mem_singleton.2 rfl)
  | .add s t, h | .sub s t, h => by
    simp only [Tm.eval, s.eval_congr fun v hv => h v (List.mem_append_left _ hv),
      t.eval_congr fun v hv => h v (List.mem_append_right _ hv)]
  | .mul _ t, h => by simp only [Tm.eval, t.eval_congr h]

theorem P.holds_congr {ρ : Nat → Int} {η η' : V → Int} :
    ∀ {p : P V}, (∀ v ∈ p.vars, η v = η' v) → p.holds ρ η = p.holds ρ η'
  | .tt, _ => rfl
  | .le s t, h | .eq s t, h | .ne s t, h => by
    simp only [P.holds, s.eval_congr fun v hv => h v (List.mem_append_left _ hv),
      t.eval_congr fun v hv => h v (List.mem_append_right _ hv)]
  | .and p q, h | .or p q, h => by
    simp only [P.holds, p.holds_congr fun v hv => h v (List.mem_append_left _ hv),
      q.holds_congr fun v hv => h v (List.mem_append_right _ hv)]

def idx : Pos g → Nat
  | .here    => 0
  | .there v => idx v + 1

/-- The environment as a sequence. -/
def flat : (g : Ctx) → IEnv g → Nat → Obs
  | [],     _, _     => fun _ => 0
  | _ :: _, η, 0     => η .here
  | _ :: g, η, k + 1 => flat g (IEnv.tail η) k

theorem flat_idx : ∀ {g : Ctx} (η : IEnv g) (v : Pos g), flat g η (idx v) = η v
  | _ :: _, _, .here    => rfl
  | _ :: _, η, .there v => flat_idx (IEnv.tail η) v

def key (a : Atom g) : Nat × Nat := (idx a.1, a.2)

/-- The variable as its number in the list `ks`. -/
def number (ks : List (Nat × Nat)) (a : Atom g) : Tm Nat := .var (ks.idxOf (key a))

/-- The numbers in the same order as `ks`. -/
def listed (ks : List (Nat × Nat)) (η : IEnv g) (k : Nat) : Int :=
  match ks[k]? with
  | some (i, m) => flat g η i m
  | none        => 0

theorem listed_ok {ks : List (Nat × Nat)} {a : Atom g} (h : key a ∈ ks) (η : IEnv g) :
    listed ks η (ks.idxOf (key a)) = η.num a := by
  have hk := List.idxOf_lt_length_of_mem h
  have hk : ks[ks.idxOf (key a)]? = some (key a) := by
    rw [List.getElem?_eq_getElem hk, List.getElem_idxOf hk]
  rw [listed, hk]; exact congrFun (flat_idx η a.1) a.2

/-- The bound numbers in even positions, the variables in odd ones. -/
def mix (ρ x : Nat → Int) (k : Nat) : Int := if k % 2 = 0 then ρ (k / 2) else x (k / 2)

def row : Tm Nat → Row
  | .lit n   => ([], n)
  | .var v   => (unit (2 * v + 1), 0)
  | .gh k    => (unit (2 * k), 0)
  | .add s t => (vadd (row s).1 (row t).1, (row s).2 + (row t).2)
  | .sub s t => (vadd (row s).1 (scale (-1) (row t).1), (row s).2 - (row t).2)
  | .mul n t => (scale n (row t).1, n * (row t).2)

theorem row_eval (ρ : Nat → Int) (x : Nat → Int) (t : Tm Nat) :
    dot (row t).1 (mix ρ x) + (row t).2 = t.eval ρ x := by
  induction t with
  | lit n => simp [row, dot, Tm.eval]
  | var v =>
    have h₁ : (2 * v + 1) % 2 = 1 := by omega
    have h₂ : (2 * v + 1) / 2 = v := by omega
    simp [row, dot_unit, mix, h₁, h₂, Tm.eval]
  | gh k => simp [row, dot_unit, mix, Tm.eval]
  | add s t hs ht => simp only [row, dot_vadd, Tm.eval, ← hs, ← ht]; omega
  | sub s t hs ht => simp only [row, dot_vadd, dot_scale, Tm.eval, ← hs, ← ht]; omega
  | mul n t ht => simp only [row, dot_scale, Tm.eval, ← ht, Int.mul_add]

/-- `s ≤ t` as a row. -/
def leRow (s t : Tm Nat) : Row := row (.sub t s)

theorem leRow_sat {ρ : Nat → Int} {x : Nat → Int} {s t : Tm Nat} :
    (leRow s t).Sat (mix ρ x) ↔ s.eval ρ x ≤ t.eval ρ x := by
  rw [Row.Sat, leRow, row_eval, Tm.eval]; omega

/-- The rows that must hold: those that are not under any `or`. -/
def must : P Nat → List Row
  | .le s t  => [leRow s t]
  | .eq s t  => [leRow s t, leRow t s]
  | .and p q => must p ++ must q
  | _        => []

theorem must_sat {ρ : Nat → Int} {x : Nat → Int} : ∀ {p : P Nat}, p.holds ρ x →
    ∀ r ∈ must p, r.Sat (mix ρ x)
  | .tt,      _ | .ne _ _, _ | .or _ _, _ => by simp [must]
  | .le s t,  h => by simpa [must] using leRow_sat.2 h
  | .eq s t,  h => by
    have h : s.eval ρ x = t.eval ρ x := h
    simp only [must, List.mem_cons, List.not_mem_nil, or_false, forall_eq_or_imp, forall_eq]
    exact ⟨leRow_sat.2 (by omega), leRow_sat.2 (by omega)⟩
  | .and p q, h => fun r hr =>
    (List.mem_append.1 hr).elim (must_sat h.1 r) (must_sat h.2 r)

/-- Goes through the cases of a predicate. `rs` is the rows so far and `k` checks the rest.
Before a case is split, it is tested whether the rows already contradict each other. -/
def close : P Nat → List Row → (List Row → Bool) → Bool
  | .tt,      rs, k => k rs
  | .le s t,  rs, k => k (rs.insert (leRow s t))
  | .eq s t,  rs, k => k ((rs.insert (leRow s t)).insert (leRow t s))
  | .ne s t,  rs, k => refute rs || (k (rs.insert (leRow (.add s (.lit 1)) t)) &&
      k (rs.insert (leRow (.add t (.lit 1)) s)))
  | .and p q, rs, k => close p rs fun rs => close q rs k
  | .or p q,  rs, k => refute rs || (close p rs k && close q rs k)

theorem insert_sat {y : Nat → Int} {rs : List Row} {r : Row} (h : ∀ r ∈ rs, r.Sat y)
    (hr : r.Sat y) : ∀ r' ∈ rs.insert r, r'.Sat y := fun r' h' =>
  (List.mem_insert_iff.1 h').elim (fun e => e ▸ hr) (h r')

/-- If the predicate is true, and the rows as well, then not all cases are closed. -/
theorem close_sound {ρ : Nat → Int} {x : Nat → Int} : ∀ {p : P Nat} {rs : List Row}
    {k : List Row → Bool}, (∀ rs, k rs = true → ¬ ∀ r ∈ rs, r.Sat (mix ρ x)) →
    close p rs k = true → p.holds ρ x → ¬ ∀ r ∈ rs, r.Sat (mix ρ x)
  | .tt,      _, _, hk, h, _, hs => hk _ h hs
  | .le s t,  _, _, hk, h, hp, hs => hk _ h (insert_sat hs (leRow_sat.2 hp))
  | .eq s t,  _, _, hk, h, hp, hs => by
    have hp : s.eval ρ x = t.eval ρ x := hp
    exact hk _ h (insert_sat (insert_sat hs (leRow_sat.2 (by omega))) (leRow_sat.2 (by omega)))
  | .ne s t,  _, _, hk, h, hp, hs => by
    have hp : s.eval ρ x ≠ t.eval ρ x := hp
    simp only [close, Bool.or_eq_true, Bool.and_eq_true] at h
    rcases h with h | ⟨h₁, h₂⟩
    · exact refute_sound h hs
    · rcases Int.lt_or_gt_of_ne hp with hp | hp
      · exact hk _ h₁ (insert_sat hs (leRow_sat.2 (by simp only [Tm.eval]; omega)))
      · exact hk _ h₂ (insert_sat hs (leRow_sat.2 (by simp only [Tm.eval]; omega)))
  | .and p q, _, _, hk, h, hp, hs =>
    close_sound (p := p) (fun _ h => close_sound (p := q) hk h hp.2) h hp.1 hs
  | .or p q,  _, _, hk, h, hp, hs => by
    simp only [close, Bool.or_eq_true, Bool.and_eq_true] at h
    rcases h with h | ⟨h₁, h₂⟩
    · exact refute_sound h hs
    · exact hp.elim (fun hp => close_sound hk h₁ hp hs) (fun hp => close_sound hk h₂ hp hs)

/-- `entail p q`: every choice of numbers that satisfies `p` satisfies `q`, because all
cases of `p` and the negation of `q` contradict each other. -/
def entail (p q : Pr g) : Bool :=
  match q with
  | .tt => true
  | q   =>
    let r := P.and q.neg p
    let ks := (r.vars.map key).eraseDups
    let r := r.bind (number ks)
    close r (must r).eraseDups refute

theorem entail_sound {p q : Pr g} (h : entail p q = true) {ρ : Nat → Int} {η : IEnv g}
    (hp : p.holds ρ η.num) : q.holds ρ η.num := by
  unfold entail at h
  split at h
  · trivial
  · refine Classical.byContradiction fun hq => ?_
    have hr : (P.and (P.neg _) p).holds ρ η.num := ⟨P.neg_ok hq, hp⟩
    generalize P.and _ p = r at h hr
    have hm : ∀ a ∈ r.vars, η.num a =
        listed (r.vars.map key).eraseDups η ((r.vars.map key).eraseDups.idxOf (key a)) :=
      fun a ha => (listed_ok (List.mem_eraseDups.2 (List.mem_map_of_mem ha)) η).symm
    rw [P.holds_congr hm] at hr
    have hr : (r.bind (number (r.vars.map key).eraseDups)).holds ρ
        (listed (r.vars.map key).eraseDups η) := by rw [P.holds_bind]; exact hr
    exact close_sound (fun _ h => refute_sound h) h hr fun r hm =>
      must_sat hr r (List.mem_eraseDups.1 hm)

/-! ## Refinements as syntax -/

variable [Decls]

/-- Like `RTy`, with predicates and parameters as syntax. In `int p` the value is index 0,
and in `str p` index 0 is the length of the string. -/
inductive S : Ctx → Ty → Type
  | int  (p : Pr (.int :: g)) : S g .int
  | bool : S g .bool
  | str  (p : Pr (.str :: g)) : S g .str
  | fn   : S g a → S (a :: g) b → S g (.fn a b)
  | prod : S g a → S (a :: g) b → S g (.prod a b)
  | sum  : S g a → S g b → S g (.sum a b)
  | data (q : Nat) (i : Pos (Decls.pars d q) → T g) : S g (.data d)
  | all  : S (.int :: g) t → S g t
  | top  : S g t
  /-- Like `r`, and the value's own numbers, at index 0, satisfy `p`. -/
  | such {g : Ctx} {t : Ty} (p : Pr (t :: g)) (r : S g t) : S g t

/-- Substitute the numbers `s` for index 0. -/
def inst {a : Ty} (s : Nat → T g) (v : Atom (a :: g)) : T g :=
  match a, v with
  | _, (.here, m)    => s m
  | _, (.there v, m) => .var (v, m)

def shift (t : T g) : T (a :: g) := t.bind fun v => .var (.there v.1, v.2)

def liftσ {a : Ty} (σ : Atom g → T d) (v : Atom (a :: g)) : T (a :: d) :=
  match a, v with
  | _, (.here, m)    => .var (.here, m)
  | _, (.there v, m) => shift (σ (v, m))

def liftπ {a : Ty} (σ : Pos g → Option (Pos d)) (v : Pos (a :: g)) :
    Option (Pos (a :: d)) :=
  match a, v with
  | _, .here    => some .here
  | _, .there v => (σ v).map .there

/-- The same numbers of the new variable. -/
def atomπ (σ : Pos g → Option (Pos d)) (a : Atom g) : Option (T d) :=
  (σ a.1).map fun v => .var (v, a.2)

/-- Tests `p` for each variable. -/
def allV : (g : Ctx) → (Pos g → Bool) → Bool
  | [],        _ => true
  | _ :: g,    p => p .here && allV g fun v => p (.there v)

omit [Decls] in
theorem allV_sound : ∀ {g : Ctx} {p : Pos g → Bool}, allV g p = true → ∀ v, p v = true
  | _ :: _, _, h, .here    => by
    simp only [allV, Bool.and_eq_true] at h; exact h.1
  | _ :: _, _, h, .there v => by
    simp only [allV, Bool.and_eq_true] at h; exact allV_sound h.2 v

namespace S

def bind : {g d : Ctx} → (Atom g → T d) → S g t → S d t
  | _, _, σ, int p      => int (p.bind (liftσ σ))
  | _, _, σ, str p      => str (p.bind (liftσ σ))
  | _, _, _, bool       => bool
  | _, _, σ, fn ra rb   => fn (ra.bind σ) (rb.bind (liftσ σ))
  | _, _, σ, prod ra rb => prod (ra.bind σ) (rb.bind (liftσ σ))
  | _, _, σ, sum ra rb  => sum (ra.bind σ) (rb.bind σ)
  | _, _, σ, data q i   => data q fun v => (i v).bind σ
  | _, _, σ, all r      => all (r.bind (liftσ σ))
  | _, _, _, top        => top
  | _, _, σ, such p r   => such (p.bind (liftσ σ)) (r.bind σ)

def part : {g d : Ctx} → (Pos g → Option (Pos d)) → S g t → Option (S d t)
  | _, _, σ, int p      => (p.part (atomπ (liftπ σ))).map int
  | _, _, σ, str p      => (p.part (atomπ (liftπ σ))).map str
  | _, _, _, bool       => some bool
  | _, _, σ, fn ra rb   => match ra.part σ, rb.part (liftπ σ) with
    | some ra, some rb => some (fn ra rb)
    | _,       _       => none
  | _, _, σ, prod ra rb => match ra.part σ, rb.part (liftπ σ) with
    | some ra, some rb => some (prod ra rb)
    | _,       _       => none
  | _, _, σ, sum ra rb  => match ra.part σ, rb.part σ with
    | some ra, some rb => some (sum ra rb)
    | _,       _       => none
  | _, _, σ, data (d := d) q i =>
    if allV (Decls.pars d q) fun v => ((i v).part (atomπ σ)).isSome
    then some (data q fun v => ((i v).part (atomπ σ)).getD (.lit 0)) else none
  | _, _, σ, all r      => (r.part (liftπ σ)).map all
  | _, _, _, top        => some top
  | _, _, σ, such p r   => match p.part (atomπ (liftπ σ)), r.part σ with
    | some p, some r => some (such p r)
    | _,      _      => none

def up : S g t → S g t
  | int p      => int p.up
  | str p      => str p.up
  | bool       => bool
  | fn ra rb   => fn ra.up rb.up
  | prod ra rb => prod ra.up rb.up
  | sum ra rb  => sum ra.up rb.up
  | data q i   => data q fun v => (i v).up
  | all r      => all r.up
  | top        => top
  | such p r   => such p.up r.up

def wk (r : S g t) : S (s :: g) t := r.bind fun v => .var (.there v.1, v.2)

def pred {s : Ty} (v : Pos (s :: g)) : Option (Pos g) :=
  match s, v with
  | _, .here    => none
  | _, .there v => some v

/-- The inverse of `wk`. Fails if `r` mentions index 0. -/
def low (r : S (s :: g) t) : Option (S g t) := r.part pred

def depth : S g t → Nat
  | fn ra rb | prod ra rb | sum ra rb => ra.depth + rb.depth + 1
  | all r | such _ r => r.depth + 1
  | _     => 1

/-- The meaning, given the values of the bound numbers. -/
def sem (ρ : Nat → Int) : S g t → RTy g t
  | int p      => .int fun η n => p.holds ρ (η.cons (.const n)).num
  | str p      => .str fun η n => p.holds ρ (η.cons (.const n)).num
  | bool       => .bool
  | fn ra rb   => .fn (ra.sem ρ) (rb.sem ρ)
  | prod ra rb => .prod (ra.sem ρ) (rb.sem ρ)
  | sum ra rb  => .sum (ra.sem ρ) (rb.sem ρ)
  | data q i   => .data q fun η v => .const ((i v).eval ρ η.num)
  | all r      => .all (r.sem ρ)
  | top        => .top
  | such p r   => .such (fun η o => p.holds ρ (η.cons o).num) (r.sem ρ)

end S

/-- The environment that the substitution `σ` gives. -/
def moved (ρ : Nat → Int) (σ : Atom g → T d) (η : IEnv d) : IEnv g :=
  fun v m => (σ (v, m)).eval ρ η.num

omit [Decls] in
theorem eval_shift (ρ : Nat → Int) (η : IEnv (a :: g)) (t : T g) :
    (shift t).eval ρ η.num = t.eval ρ (IEnv.tail η).num := Tm.eval_bind ..

omit [Decls] in
theorem eval_liftσ (ρ : Nat → Int) (σ : Atom g → T d) (η : IEnv (a :: d)) :
    (fun v => (liftσ σ v).eval ρ η.num) = (IEnv.lift (moved ρ σ) η).num := by
  funext ⟨v, m⟩; cases v
  · rfl
  · exact eval_shift ..

omit [Decls] in
theorem moved_liftσ (ρ : Nat → Int) (σ : Atom g → T d) :
    moved ρ (liftσ (a := a) σ) = IEnv.lift (moved ρ σ) := by
  funext η v m; exact congrFun (eval_liftσ ρ σ η) (v, m)

omit [Decls] in
theorem lift_cons (f : IEnv d → IEnv g) (η : IEnv d) (n : Obs) :
    IEnv.lift (a := a) f (IEnv.cons n η) = IEnv.cons n (f η) := by
  funext v; cases v <;> rfl

omit [Decls] in
theorem liftπ_ok {σ : Pos g → Option (Pos d)} {f : IEnv g → IEnv d}
    (hσ : ∀ v w, σ v = some w → ∀ η, η v = f η w) :
    ∀ v w, liftπ (a := a) σ v = some w → ∀ η : IEnv (a :: g), η v = IEnv.lift f η w := by
  intro v w h η
  cases v with
  | here => cases h; rfl
  | there v =>
    simp only [liftπ, Option.map_eq_some_iff] at h
    obtain ⟨w, hw, rfl⟩ := h
    exact hσ v w hw (IEnv.tail η)

omit [Decls] in
theorem atomπ_ok {σ : Pos g → Option (Pos d)} {f : IEnv g → IEnv d}
    (hσ : ∀ v w, σ v = some w → ∀ η, η v = f η w) (ρ : Nat → Int) (η : IEnv g) :
    ∀ a t, atomπ σ a = some t → η.num a = t.eval ρ (f η).num := by
  intro a t h
  simp only [atomπ, Option.map_eq_some_iff] at h
  obtain ⟨w, hw, rfl⟩ := h
  exact congrFun (hσ _ _ hw η) _

theorem S.sem_bind (ρ : Nat → Int) (r : S g t) : ∀ {d} (σ : Atom g → T d),
    (r.bind σ).sem ρ = (r.sem ρ).ren (moved ρ σ) := by
  induction r with
  | int p | str p =>
    intro d σ
    simp only [S.bind, S.sem, RTy.ren, P.holds_bind, eval_liftσ, lift_cons]
  | such p r ih =>
    intro d σ
    simp only [S.bind, S.sem, RTy.ren, P.holds_bind, eval_liftσ, lift_cons, ih]
  | fn ra rb iha ihb | prod ra rb iha ihb =>
    intro d σ
    simp only [S.bind, S.sem, RTy.ren, iha, ihb, moved_liftσ]
  | sum ra rb iha ihb => intro d σ; simp only [S.bind, S.sem, RTy.ren, iha, ihb]
  | data q i => intro d σ; simp only [S.bind, S.sem, RTy.ren, Tm.eval_bind]; rfl
  | all r ih => intro d σ; simp only [S.bind, S.sem, RTy.ren, ih, moved_liftσ]
  | bool | top => intros; rfl

theorem S.sem_part (ρ : Nat → Int) (r : S g t) : ∀ {d} {σ : Pos g → Option (Pos d)}
    {f : IEnv g → IEnv d} {r'}, (∀ v w, σ v = some w → ∀ η, η v = f η w) →
    r.part σ = some r' → r.sem ρ = (r'.sem ρ).ren f := by
  induction r with
  | int p | str p =>
    intro d σ f r' hσ h
    simp only [S.part, Option.map_eq_some_iff] at h
    obtain ⟨p', hp, rfl⟩ := h
    simp only [S.sem, RTy.ren, ← lift_cons]
    congr 1; funext η n
    exact P.holds_part (atomπ_ok (liftπ_ok hσ) ρ _) hp
  | such p r ih =>
    intro d σ f r' hσ h
    simp only [S.part] at h
    split at h
    · next hp hr =>
      cases h
      simp only [S.sem, RTy.ren, ← lift_cons, ih hσ hr]
      congr 1; funext η n
      exact P.holds_part (atomπ_ok (liftπ_ok hσ) ρ _) hp
    · cases h
  | fn ra rb iha ihb | prod ra rb iha ihb =>
    intro d σ f r' hσ h
    simp only [S.part] at h
    split at h
    · next ha hb => cases h; simp only [S.sem, RTy.ren, iha hσ ha, ihb (liftπ_ok hσ) hb]
    · cases h
  | sum ra rb iha ihb =>
    intro d σ f r' hσ h
    simp only [S.part] at h
    split at h
    · next ha hb => cases h; simp only [S.sem, RTy.ren, iha hσ ha, ihb hσ hb]
    · cases h
  | data q i =>
    intro d σ f r' hσ h
    simp only [S.part] at h
    split at h
    · next hv =>
      cases h
      simp only [S.sem, RTy.ren]
      congr 1; funext η v
      obtain ⟨t, ht⟩ := Option.isSome_iff_exists.1 (allV_sound hv v)
      rw [ht, Tm.eval_part (atomπ_ok hσ ρ η) ht]; rfl
    · cases h
  | all r ih =>
    intro d σ f r' hσ h
    simp only [S.part, Option.map_eq_some_iff] at h
    obtain ⟨r', hr, rfl⟩ := h
    simp only [S.sem, RTy.ren, ih (liftπ_ok hσ) hr]
  | bool | top => intro d σ f r' _ h; cases h; rfl

theorem S.sem_up (n : Int) (ρ : Nat → Int) (r : S g t) : r.up.sem (ext n ρ) = r.sem ρ := by
  induction r <;> simp_all [S.up, S.sem, P.holds_up, Tm.eval_up]

theorem S.sem_wk (ρ : Nat → Int) (r : S g t) : (r.wk (s := s)).sem ρ = (r.sem ρ).wk :=
  S.sem_bind ρ r _

theorem S.sem_low {ρ : Nat → Int} {r : S (s :: g) t} {r'} (h : r.low = some r') :
    r.sem ρ = (r'.sem ρ).wk :=
  S.sem_part ρ r (f := IEnv.tail) (fun v w hv η => by cases v <;> cases hv; rfl) h

theorem S.sem_inst (ρ : Nat → Int) (r : S (a :: g) t) (i : Nat → T g) :
    (r.bind (inst i)).sem ρ =
      (r.sem ρ).ren fun η => IEnv.cons (fun m => (i m).eval ρ η.num) η := by
  rw [S.sem_bind]; congr 1; funext η v; cases v <;> rfl

/-- Open a `∀` with a new bound number. -/
def S.openAll (r : S (.int :: g) t) : S g t := r.up.bind (inst fun _ => .gh 0)

theorem S.sem_openAll (n : Int) (ρ : Nat → Int) (r : S (.int :: g) t) :
    r.openAll.sem (ext n ρ) = (r.sem ρ).ren fun η => IEnv.cons (.const n) η := by
  rw [S.openAll, S.sem_inst, S.sem_up]; rfl

/-! ## Contexts and known facts -/

abbrev SCtx (g : Ctx) := ∀ t, Var g t → S g t

def SCtx.nil : SCtx [] := fun _ v => nomatch v

def SCtx.cons (r : S g s) (Γ : SCtx g) : SCtx (s :: g)
  | _, .here    => r.wk
  | _, .there v => (Γ _ v).wk

def SCtx.up (Γ : SCtx g) : SCtx g := fun _ v => (Γ _ v).up

def Pr.wk (p : Pr g) : Pr (s :: g) := p.bind fun v => .var (.there v.1, v.2)

/-- `0 ≤ v` for what is index 0. This is so for the length of a string. -/
abbrev Pr.nonneg : Pr (a :: g) := .le (.lit 0) (.var (.here, 0))

/-- An integer or a string has only one number, the one at position 0. -/
def Pr.only (p : Pr (a :: g)) : Pr (a :: g) := p.bind fun
  | (.here, _)    => .var (.here, 0)
  | (.there v, m) => .var (.there v, m)

omit [Decls] in
theorem holds_wk (ρ : Nat → Int) (η : IEnv (s :: g)) (p : Pr g) :
    (Pr.wk p).holds ρ η.num = p.holds ρ (IEnv.tail η).num := P.holds_bind ..

omit [Decls] in
theorem holds_only (ρ : Nat → Int) (η : IEnv (s :: g)) (p : Pr (s :: g)) :
    p.only.holds ρ η.num = p.holds ρ (IEnv.cons (.const (η .here 0)) (IEnv.tail η)).num := by
  rw [Pr.only, P.holds_bind]; congr 1; funext ⟨v, m⟩; cases v <;> rfl

/-- `F` is known when `Φ` is. -/
def Knows (ρ : Nat → Int) (Φ : Facts g) (F : Pr g) : Prop := ∀ η, Φ η → F.holds ρ η.num

omit [Decls] in
theorem Knows.up {Φ : Facts g} {F : Pr g} (h : Knows ρ Φ F) (n : Int) : Knows (ext n ρ) Φ F.up :=
  fun η hη => by rw [P.holds_up]; exact h η hη

omit [Decls] in
theorem Knows.and {Φ Ψ : Facts g} {F p : Pr g} (h : Knows ρ Φ F) (hp : ∀ η, Ψ η → p.holds ρ η.num) :
    Knows ρ (fun η => Φ η ∧ Ψ η) (.and F p) := fun η hη => ⟨h η hη.1, hp η hη.2⟩

omit [Decls] in
theorem tail_cons_eta (η : IEnv (a :: g)) : IEnv.cons (η .here) (IEnv.tail η) = η := by
  funext v; cases v <;> rfl

def SCtx.sem (ρ : Nat → Int) (Γ : SCtx g) : RCtx g := fun _ v => (Γ _ v).sem ρ

theorem SCtx.sem_nil : SCtx.nil.sem ρ = RCtx.nil := by funext _ v; nomatch v

theorem SCtx.sem_cons (ρ : Nat → Int) (r : S g s) (Γ : SCtx g) :
    (Γ.cons r).sem ρ = (Γ.sem ρ).cons (r.sem ρ) := by
  funext _ v; cases v <;> exact S.sem_wk ..

theorem SCtx.sem_up (n : Int) (ρ : Nat → Int) (Γ : SCtx g) : Γ.up.sem (ext n ρ) = Γ.sem ρ := by
  funext _ v; exact S.sem_up ..

/-! ## Declarations -/

/-- What the measures are, given how a value is built. `leaf p` belongs to a place where all
the parts have names: `inl` is the parts, with the last one at index 0, and `inr m` is
measure `m` of the whole value. -/
inductive MT : Ctx → Ty → Type
  | none : MT c t
  | leaf (p : P (Atom (t :: c) ⊕ Nat)) : MT c t
  | prod : MT (a :: c) b → MT c (.prod a b)
  | sum  : MT c a → MT c b → MT c (.sum a b)

/-- `m.Ok ρ η w o`: a part of shape `w`, after parts with the numbers `η`, in a value with
the measures `o`. -/
def MT.Ok (ρ : Nat → Int) : MT c t → IEnv c → View → Obs → Prop
  | .none,    _, _, _ => True
  | .leaf p,  η, w, o => p.holds ρ (Sum.elim (η.cons w.obs).num o)
  | .prod m,  η, w, o => ∀ a b, w = .pair a b → m.Ok ρ (η.cons a.obs) b o
  | .sum m n, η, w, o => (∀ a, w = .inl a → m.Ok ρ η a o) ∧ ∀ b, w = .inr b → n.Ok ρ η b o

variable [RDecls]

/-- The refinements of the datatypes as syntax, with a proof that they are the same as in
`RDecls`. -/
class SDecls where
  body : (d q : Nat) → S (Decls.pars d q) (Decls.body d)
  body_ok : ∀ ρ d q, (body d q).sem ρ = RDecls.body d q
  /-- The condition for going from refinement `q` to `q'`. `inl` is the parameters of `q`,
  `inr` the parameters of `q'`. -/
  weak : (d q q' : Nat) → Option (P (Pos (Decls.pars d q) ⊕ Pos (Decls.pars d q'))) :=
    fun _ _ _ => none
  weak_ok : ∀ {ρ d q q' p m n}, weak d q q' = some p → p.holds ρ (Sum.elim (m · 0) (n · 0)) →
    RDecls.weak d q m q' n := by intros; contradiction
  /-- How many measures the datatype has. -/
  size : Nat → Nat := fun _ => 0
  tree : (d : Nat) → MT [] (Decls.body d) := fun _ => .none
  tree_ok : ∀ ρ d w, (tree d).Ok ρ .nil w (Decls.meas d w) := by intros; trivial
  /-- What holds for the measures of all values. -/
  inv : Nat → P Nat := fun _ => .tt
  inv_ok : ∀ {ρ d o}, RDecls.inv d o → (inv d).holds ρ o := by intros; trivial

variable [SDecls]

def payload (d q : Nat) (i : Pos (Decls.pars d q) → T g) : S g (Decls.body d) :=
  (SDecls.body d q).bind fun a => i a.1

theorem sem_payload (ρ : Nat → Int) (d q : Nat) (i : Pos (Decls.pars d q) → T g) :
    (payload d q i).sem ρ = RTy.payload d q fun η v => .const ((i v).eval ρ η.num) := by
  rw [payload, S.sem_bind, SDecls.body_ok]; rfl

/-- The facts when a variable with the refinement `r` is added. -/
def factCons : S g a → Pr g → Pr (a :: g)
  | .int p, F           => .and (Pr.wk F) p.only
  | .str p, F           => .and (Pr.wk F) (.and p.only Pr.nonneg)
  | .data (d := d) _ _, F => .and (Pr.wk F) ((SDecls.inv d).bind fun m => .var (.here, m))
  | .such p r, F        => .and (factCons r F) p
  | _,      F           => Pr.wk F

theorem factCons_ok {ρ : Nat → Int} {F : Pr g} {η : IEnv (a :: g)} (hF : (Pr.wk F).holds ρ η.num) :
    ∀ r : S g a, (r.sem ρ).Holds η → (factCons r F).holds ρ η.num
  | .int p, h => ⟨hF, by rw [holds_only]; exact h⟩
  | .str p, h => ⟨hF, by rw [holds_only]; exact h.1, h.2⟩
  | .data _ _, h => ⟨hF, by rw [P.holds_bind]; exact SDecls.inv_ok h⟩
  | .such p r, h => by
    refine ⟨factCons_ok hF r h.1, ?_⟩
    have := h.2
    simp only [tail_cons_eta] at this
    exact this
  | .bool, _ | .fn _ _, _ | .prod _ _, _ | .sum _ _, _ | .all _, _ | .top, _ => hF

theorem Knows.cons {Φ : Facts g} {F : Pr g} (h : Knows ρ Φ F) (r : S g a) :
    Knows ρ (Facts.cons (r.sem ρ) Φ) (factCons r F) :=
  fun η hη => factCons_ok (by rw [holds_wk]; exact h _ hη.1) r hη.2

/-! ## Subrefinement -/

/-- `sub n F r r'`: under `F`, `r` may be used where `r'` is required. `n` limits the depth. -/
def sub : Nat → {g : Ctx} → {t : Ty} → Pr g → S g t → S g t → Bool
  | 0, _, _, _, _, _ => false
  | n + 1, _, _, F, r, r' => match r, r' with
    | _,          .top         => true
    | r,          .such q r'   => sub n F r r' && entail (factCons r F) q
    | .such _ r,  r'           => sub n F r r'
    | .int p,     .int q       => entail (.and (Pr.wk F) p) q
    | .str p,     .str q       => entail (.and (.and (Pr.wk F) Pr.nonneg) p) q
    | .bool,      .bool        => true
    | .fn ra rb,  .fn ra' rb'  => sub n F ra' ra && sub n (factCons ra' F) rb rb'
    | .prod ra rb, .prod ra' rb' => sub n F ra ra' && sub n (factCons ra F) rb rb'
    | .sum ra rb, .sum ra' rb' => sub n F ra ra' && sub n F rb rb'
    | .data (d := d) q i, .data q' j =>
      (if h : q = q' then allV (Decls.pars d q) fun v => entail F (.eq (i v) (j (h ▸ v)))
        else false) ||
      match SDecls.weak d q q' with
      | some p => entail F (p.bind (Sum.elim i j))
      | none   => false
    | .all r,     .all r'      => sub n (Pr.wk F) r r'
    | _,          _            => false

theorem sub_sound : ∀ n {g : Ctx} {t : Ty} {F : Pr g} {r r' : S g t}, sub n F r r' = true →
    ∀ {ρ Φ}, Knows ρ Φ F → Sub Φ (r.sem ρ) (r'.sem ρ) := by
  intro n
  induction n with
  | zero => intro _ _ _ _ _ h; cases h
  | succ n ih =>
    intro g t F r r' h ρ Φ hF
    unfold sub at h
    split at h
    · exact .top
    · simp only [Bool.and_eq_true] at h
      refine .such (ih h.1 hF) fun η hη => ?_
      simp only [tail_cons_eta]
      exact entail_sound h.2 (hF.cons _ η hη)
    · exact .drop (ih h hF)
    · refine .base fun η hη m hm => entail_sound h ⟨?_, hm⟩
      rw [holds_wk]; exact hF η hη
    · refine .str fun η hη m h₀ hm => entail_sound h ⟨⟨?_, h₀⟩, hm⟩
      rw [holds_wk]; exact hF η hη
    · exact .bool
    · simp only [Bool.and_eq_true] at h
      exact .fn (ih h.1 hF) (ih h.2 (hF.cons _))
    · simp only [Bool.and_eq_true] at h
      exact .prod (ih h.1 hF) (ih h.2 (hF.cons _))
    · simp only [Bool.and_eq_true] at h
      exact .sum (ih h.1 hF) (ih h.2 hF)
    · rcases (Bool.or_eq_true_iff.1 h) with h | h
      · split at h
        · next hq =>
          subst hq
          refine .data fun η hη => funext fun v => ?_
          exact congrArg Obs.const (entail_sound (allV_sound h v) (hF η hη))
        · cases h
      · split at h
        · next p hp =>
          refine .weak fun η hη => SDecls.weak_ok (ρ := ρ) hp ?_
          have := entail_sound h (hF η hη)
          rw [P.holds_bind] at this
          have e : ∀ {A B : Type} (i : A → T g) (j : B → T g), (fun v => (Sum.elim i j v).eval ρ η.num) =
              Sum.elim (fun v => (i v).eval ρ η.num) (fun v => (j v).eval ρ η.num) := by
            intros; funext v; cases v <;> rfl
          rwa [e] at this
        · cases h
    · refine .all (ih h fun η hη => ?_)
      rw [holds_wk]; exact hF _ hη
    · cases h

/-! ## Annotated programs -/

inductive Op
  | add | sub | mul
  /-- Integer division, rounding towards zero. `x / 0 = 0`. -/
  | div

def Op.fn : Op → Int → Int → Int
  | .add => (· + ·)
  | .sub => (· - ·)
  | .mul => (· * ·)
  | .div => Int.tdiv

/-- The value of a term without variables. -/
def Tm.const : Tm V → Option Int
  | .lit n   => some n
  | .add s t => match s.const, t.const with
    | some m, some n => some (m + n)
    | _,      _      => none
  | .sub s t => match s.const, t.const with
    | some m, some n => some (m - n)
    | _,      _      => none
  | .mul m t => t.const.map (m * ·)
  | _        => none

/-- A product is linear if one factor is constant. About other products, and about
quotients, the checker knows nothing. -/
def Op.tm : Op → Tm V → Tm V → Option (Tm V)
  | .add, s, t => some (.add s t)
  | .sub, s, t => some (.sub s t)
  | .mul, s, t => match s.const, t.const with
    | some n, _      => some (.mul n t)
    | none,   some n => some (.mul n s)
    | none,   none   => none
  | .div, _, _ => none

inductive Cmp
  | lt | le | eq

def Cmp.fn : Cmp → Int → Int → Bool
  | .lt => fun a b => decide (a < b)
  | .le => fun a b => decide (a ≤ b)
  | .eq => fun a b => decide (a = b)

/-- What is known when the comparison is true. -/
def Cmp.yes : Cmp → Tm V → Tm V → P V
  | .lt, s, t => .lt s t
  | .le, s, t => .le s t
  | .eq, s, t => .eq s t

/-- What is known when it is false. -/
def Cmp.no : Cmp → Tm V → Tm V → P V
  | .lt, s, t => .le t s
  | .le, s, t => .lt t s
  | .eq, s, t => .ne s t

/-- Like `Expr`, with two additions: `ann` gives an expression a type, and `at e t` uses `e
: ∀ n. r` with `n = t`. -/
inductive A : Ctx → Ty → Type
  | litInt  (n : Int)  : A g .int
  | litFlt             : A g .float
  | litBool (b : Bool) : A g .bool
  | litStr (s : List UInt8) : A g .str
  | unit               : A g .unit
  | var   : Var g t → A g t
  | lam   : A (a :: g) b → A g (.fn a b)
  | recfn : A (a :: .fn a b :: g) b → A g (.fn a b)
  | app   : A g (.fn a b) → A g a → A g b
  | letE  : A g a → A (a :: g) b → A g b
  | ite   : A g .bool → A g t → A g t → A g t
  | prim  (p : Prim a b) : A g a → A g b
  | arith (o : Op)  : A g .int → A g .int → A g .int
  | cmp   (o : Cmp) : A g .int → A g .int → A g .bool
  | pair  : A g a → A g b → A g (.prod a b)
  | inl   : A g a → A g (.sum a b)
  | inr   : A g b → A g (.sum a b)
  | con   : A g (Decls.body d) → A g (.data d)
  | split : A g (.prod a b) → A (b :: a :: g) t → A g t
  | case  : A g (.sum a b) → A (a :: g) t → A (b :: g) t → A g t
  | «open»  : A g (.data d) → A (Decls.body d :: g) t → A g t
  | ann   : A g t → S g t → A g t
  | «at»  : A g t → T g → A g t

/-- The program without annotations. -/
def A.erase : A g t → Expr g t
  | litInt n    => .litInt n
  | litFlt      => .litFlt
  | litBool b   => .litBool b
  | litStr s    => .litStr s
  | unit        => .unit
  | var v       => .var v
  | lam b       => .lam b.erase
  | recfn b     => .recfn b.erase
  | app f x     => .app f.erase x.erase
  | letE e b    => .letE e.erase b.erase
  | ite c x y   => .ite c.erase x.erase y.erase
  | prim p x    => .prim p x.erase
  | arith o x y => .arith o.fn x.erase y.erase
  | cmp o x y   => .cmp o.fn x.erase y.erase
  | pair x y    => .pair x.erase y.erase
  | inl x       => .inl x.erase
  | inr x       => .inr x.erase
  | con x       => .con x.erase
  | split e b   => .split e.erase b.erase
  | case e x y  => .case e.erase x.erase y.erase
  | «open» e b  => .open e.erase b.erase
  | ann e _     => e.erase
  | «at» e _    => e.erase

/-! ## Auxiliary functions -/

/-- The numbers as terms, if the expression is a variable or pure linear arithmetic. The
numbers of a string are its length. -/
def A.den : A g t → Option (Nat → T g)
  | .litInt n        => some fun _ => .lit n
  | .litStr s        => some fun _ => .lit s.length
  | .var v           => some fun m => .var (v.pos, m)
  | .prim .len x     => x.den
  | .arith o x y     => match x.den, y.den with
    | some s, some t => (o.tm (s 0) (t 0)).map fun v _ => v
    | _,      _      => none
  | .ann e _         => e.den
  | _ => none

/-- What the branches get to know, if the condition compares pure arithmetic. -/
def A.cond : A g t → Option (Pr g × Pr g)
  | .cmp o x y => match x.den, y.den with
    | some s, some t => some (o.yes (s 0) (t 0), o.no (s 0) (t 0))
    | _,      _      => none
  | _ => none

def CondT (ρ : Nat → Int) : (t : Ty) → Expr g t → Pr g → Pr g → Prop
  | .bool, c, p, q => ∃ f a b i j, c = .cmp f a b ∧ Den a i ∧ Den b j ∧
      (∀ η, f (i η 0) (j η 0) = true → p.holds ρ η.num) ∧
      ∀ η, f (i η 0) (j η 0) = false → q.holds ρ η.num
  | _, _, _, _ => False

/-- `top` written out according to the simple type. Only numbers, strings and data keep `such`. -/
def S.expose : {t : Ty} → S g t → S g t
  | .int,      .top => .int .tt
  | .bool,     .top => .bool
  | .str,      .top => .str .tt
  | .fn _ _,   .top => .fn .top .top
  | .prod _ _, .top => .prod .top .top
  | .sum _ _,  .top => .sum .top .top
  | .fn _ _,   .such _ r => r.expose
  | .prod _ _, .such _ r => r.expose
  | .sum _ _,  .such _ r => r.expose
  | _,         r    => r

def S.asInt : S g .int → Option (Pr (.int :: g))
  | .int p => some p
  | _      => none

def S.asFn : S g (.fn a b) → Option (S g a × S (a :: g) b)
  | .fn ra rb => some (ra, rb)
  | _         => none

def S.asProd : S g (.prod a b) → Option (S g a × S (a :: g) b)
  | .prod ra rb => some (ra, rb)
  | _           => none

def S.asSum : S g (.sum a b) → Option (S g a × S g b)
  | .sum ra rb => some (ra, rb)
  | _          => none

def S.asAll : S g t → Option (S (.int :: g) t)
  | .all r => some r
  | _      => none

/-- The number of a refinement of a datatype, and its parameters. -/
@[reducible] def Core (g : Ctx) : Ty → Type
  | .data d => (q : Nat) × (Pos (Decls.pars d q) → T g)
  | _       => Unit

/-- The refinement of the datatype, without the conditions on the measures. -/
def S.core : S g t → Option (Core g t)
  | .data q i => some ⟨q, i⟩
  | .such _ r => r.core
  | _         => none

/-- No condition on the function itself. -/
def S.bare : S g t → Bool
  | .all r    => r.bare
  | .such _ _ => false
  | _         => true

/-! ### Measures -/

/-- The same numbers under a new variable, which is the next part. -/
def under (σ : Atom c ⊕ Nat → T g) : Atom (a :: c) ⊕ Nat → T (a :: g)
  | .inl (.here, m)    => .var (.here, m)
  | .inl (.there v, m) => shift (σ (.inl (v, m)))
  | .inr m             => shift (σ (.inr m))

/-- The refinement of the contents, when the measures of the whole value are known. -/
def MT.learn : MT c t → (Atom c ⊕ Nat → T g) → S g t → S g t
  | .leaf p,  σ, r           => .such (p.bind (under σ)) r
  | .prod m,  σ, .prod ra rb => .prod ra (m.learn (under σ) rb)
  | .sum m n, σ, .sum ra rb  => .sum (m.learn σ ra) (n.learn σ rb)
  | _,        _, r           => r

/-- The numbers in `σ`. -/
def named (ρ : Nat → Int) (σ : Atom c ⊕ Nat → T g) (η : IEnv g) : IEnv c :=
  fun v m => (σ (.inl (v, m))).eval ρ η.num

theorem MT.learn_ok {ρ : Nat → Int} {t : Ty} (m : MT c t) : ∀ {g} (σ : Atom c ⊕ Nat → T g)
    (r : S g t) {W : IEnv g → View → Prop},
    (∀ η w, W η w → m.Ok ρ (named ρ σ η) w fun k => (σ (.inr k)).eval ρ η.num) →
    Learn W (r.sem ρ) ((m.learn σ r).sem ρ) := by
  induction m with
  | none => intro _ _ _ _ _; exact .none
  | leaf p =>
    intro g σ r W h
    refine .leaf fun η w hw => ?_
    have := h η w hw
    simp only [MT.Ok] at this
    rw [P.holds_bind]
    refine Eq.mp (congrArg (p.holds ρ) (funext fun a => ?_)) this
    rcases a with ⟨v, k⟩ | k
    · cases v
      · rfl
      · simp only [under, eval_shift]; rfl
    · simp only [under, eval_shift]; rfl
  | prod m ih =>
    intro g σ r W h
    cases r with
    | prod ra rb =>
      refine .prod (ih (under σ) rb fun η w hw => ?_)
      obtain ⟨v, hv, e⟩ := hw
      have := h _ _ hv v w rfl
      have h₁ : named ρ (under σ) η = IEnv.cons v.obs (named ρ σ (IEnv.tail η)) := by
        funext x k; cases x
        · exact (congrFun e k).symm
        · exact eval_shift ..
      have h₂ : (fun k => (under (a := _) σ (.inr k)).eval ρ η.num) =
          fun k => (σ (.inr k)).eval ρ (IEnv.tail η).num := funext fun k => eval_shift ..
      rw [h₁, h₂]; exact this
    | _ => exact .none
  | sum m n ihm ihn =>
    intro g σ r W h
    cases r with
    | sum ra rb =>
      exact .sum (ihm σ ra fun η w hw => (h _ _ hw).1 w rfl)
        (ihn σ rb fun η w hw => (h _ _ hw).2 w rfl)
    | _ => exact .none

/-- Like `under`, when the new part is `x`. -/
def beside (x : A g a) (σ : Atom c ⊕ Nat → Option (T (s :: g))) :
    Atom (a :: c) ⊕ Nat → Option (T (s :: g))
  | .inl (.here, m)    => x.den.map fun i => shift (i m)
  | .inl (.there v, m) => σ (.inl (v, m))
  | .inr m             => σ (.inr m)

/-- What is known about the measures of what is built from `x`. Parts that are neither
variables nor pure arithmetic say nothing. -/
def MT.seen : MT c t → (Atom c ⊕ Nat → Option (T (s :: g))) → A g t → Pr (s :: g)
  | .leaf p,  σ, x          => p.weaken (beside x σ)
  | .prod m,  σ, .pair x y  => m.seen (beside x σ) y
  | .sum m _, σ, .inl x     => m.seen σ x
  | .sum _ n, σ, .inr x     => n.seen σ x
  | _,        _, _          => .tt

def whole : Atom [] ⊕ Nat → Nat
  | .inl a => nomatch a.1
  | .inr m => m

/-- `{v | the measures of v are the measures of x}` -/
def same (x : Pos g) : Nat → Pr (a :: g)
  | 0     => .tt
  | m + 1 => .and (same x m) (.eq (.var (.here, m)) (.var (.there x, m)))

/-- What the shape of the expression says about its measures. -/
def A.look : A g t → Pr (t :: g)
  | .var (t := .data d) v => same v.pos (SDecls.size d)
  | .con (d := d) x       => (SDecls.tree d).seen (fun a => some (.var (.here, whole a))) x
  | .ann e _              => e.look
  | _                     => .tt

def S.plus (e : A g t) (r : S g t) : S g t :=
  match e.look with
  | .tt => r
  | p   => .such p r

/-- The refinement of the contents of the value of `e`, which has the refinement `r`. -/
def S.opened (e : A g (.data d)) (r : S g (.data d)) : S g (Decls.body d) :=
  match r.core, e.den with
  | some ⟨q, i⟩, some o => (SDecls.tree d).learn (fun a => o (whole a)) (payload d q i)
  | some ⟨q, i⟩, none   => payload d q i
  | none,        _      => .top

/-- `{v | v = t}` -/
def S.only (t : T g) : S g .int := .int (.eq (.var (.here, 0)) (shift t))

/-- The strings of length `t`. -/
def S.onlyLen (t : T g) : S g .str := .str (.eq (.var (.here, 0)) (shift t))

/-- A length is a number: the same predicate about an integer. -/
def asLen (p : Pr (a :: g)) : Pr (b :: g) := p.bind fun
  | (.here, _)    => .var (.here, 0)
  | (.there v, m) => .var (.there v, m)

/-- Like `S.only`, for the answer from a built-in function. -/
def _root_.Proof.Lark.Prim.only (t : T g) : Prim a b → S g b
  | .len => .only t
  | _    => .top

/-- What a built-in function requires. `string_length` takes any string. -/
def _root_.Proof.Lark.Prim.dom : Prim a b → Option (S g a)
  | .len    => none
  | .index  => some (.prod (.str .tt) (.int (.and Pr.nonneg (.lt (.var (.here, 0)) (.var (.there .here, 0))))))
  | .slice  => some (.prod (.str .tt)
      (.prod (.int (.and Pr.nonneg (.le (.var (.here, 0)) (.var (.there .here, 0)))))
        (.int (.and (.le (.var (.there .here, 0)) (.var (.here, 0)))
          (.le (.var (.here, 0)) (.var (.there (.there .here), 0)))))))
  | .cat    => some (.prod (.str .tt) (.str .tt))
  | .chr    => some (.int .tt)
  | .scmp _ => some (.prod (.str .tt) (.str .tt))

/-- What is known about the answer, when the argument has the refinement `r`. -/
def _root_.Proof.Lark.Prim.cod : Prim a b → S g a → S g b
  | .len, r    => match r with
    | .str p => .int (.and Pr.nonneg (asLen p))
    | _      => .int .tt
  | .index, _  => .int (.and Pr.nonneg (.lt (.var (.here, 0)) (.lit 256)))
  | .scmp _, _ => .bool
  | _, _       => .top

/-- Compare with what is required, if anything is required. -/
def finish (F : Pr g) (r : S g t) : Option (S g t) → Option (S g t)
  | none   => some r.expose
  | some R => if sub (r.expose.depth + R.depth) F r.expose R then some R else none

/-- Check against `R` after opening its outer `∀`s. -/
def gens (chk : SCtx g → Pr g → S g t → Bool) : Nat → SCtx g → Pr g → S g t → Bool
  | 0,     Γ, F, R => chk Γ F R
  | n + 1, Γ, F, R => match R with
    | .all r => gens chk n Γ.up F.up r.openAll
    | .top   => true
    | R      => chk Γ F R

def intro (chk : SCtx g → Pr g → S g t → Bool) (Γ : SCtx g) (F : Pr g) :
    Option (S g t) → Option (S g t)
  | none   => none
  | some R => if gens chk R.depth Γ F R then some R else none

/-- Like `gens` for a recursive function. `R₀` is the whole type, which the body may use. -/
def recs (chk : SCtx (a :: .fn a b :: g) → Pr (a :: .fn a b :: g) → S (a :: .fn a b :: g) b → Bool) :
    Nat → SCtx g → Pr g → S g (.fn a b) → S g (.fn a b) → Bool
  | 0,     _, _, _,  _ => false
  | n + 1, Γ, F, R₀, R => match R with
    | .all r    => recs chk n Γ.up F.up R₀.up r.openAll
    | .fn ra rb => chk ((Γ.cons R₀).cons ra.wk) (factCons ra.wk (factCons R₀ F))
        (rb.bind (liftσ fun v => .var (.there v.1, v.2)))
    | _         => false

/-- The result of a block: the required one, or the block's own if it does not mention the
variable. -/
def leave (goal : Option (S g t)) (r : S (s :: g) t) : Option (S g t) :=
  match goal with
  | some R => some R
  | none   => r.low

/-! ## The checker -/

/-- `run e Γ F goal`: with `goal = some R`, `e` is checked against `R`; with `none` a
refinement is computed. The answer `none` means rejected. -/
def run : A g t → SCtx g → Pr g → Option (S g t) → Option (S g t)
  | .litInt n, _, F, goal  => finish F (.only (.lit n)) goal
  | .litBool _, _, F, goal => finish F .bool goal
  | .litFlt, _, F, goal    => finish F .top goal
  | .litStr s, _, F, goal  => finish F (.onlyLen (.lit s.length)) goal
  | .unit, _, F, goal      => finish F .top goal
  | .var (t := .int) v, _, F, goal => finish F (.only (.var (v.pos, 0))) goal
  | .var (t := .str) v, _, F, goal => finish F (.onlyLen (.var (v.pos, 0))) goal
  | .var v, Γ, F, goal     => finish F ((Γ _ v).plus (.var v)) goal
  | .lam b, Γ, F, goal     => intro (fun Γ F R => match R.asFn with
      | some (ra, rb) => (run b (Γ.cons ra) (factCons ra F) (some rb)).isSome
      | none => false) Γ F goal
  | .recfn b, Γ, F, goal   => match goal with
      | none => none
      | some R => if R.bare && recs (fun Γ F r => (run b Γ F (some r)).isSome) R.depth Γ F R R
          then some R else none
  | .app f x, Γ, F, goal   => match (run f Γ F none).bind S.asFn with
      | none => none
      | some (ra, rb) => if (run x Γ F (some ra)).isSome then
          match x.den with
          | some i => finish F (rb.bind (inst i)) goal
          | none => match rb.low with
            | some r => finish F r goal
            | none   => none
        else none
  | .letE e b, Γ, F, goal  => match run e Γ F none with
      | none => none
      | some r => (run b (Γ.cons r) (factCons r F) (goal.map S.wk)).bind (leave goal)
  | .ite c x y, Γ, F, goal => match goal with
      | none => none
      | some R => match c.cond with
        | some (p, q) =>
          if (run x Γ (.and F p) (some R)).isSome && (run y Γ (.and F q) (some R)).isSome
          then some R else none
        | none =>
          if (run c Γ F (some .bool)).isSome && (run x Γ F (some R)).isSome &&
            (run y Γ F (some R)).isSome then some R else none
  | .prim p x, Γ, F, goal  => match (A.prim p x).den, run x Γ F p.dom with
      | _, none => none
      | some i, some _ => finish F (p.only (i 0)) goal
      | none, some r => finish F (p.cod r) goal
  | .arith o x y, Γ, F, goal => match (A.arith o x y).den with
      | some i => finish F (.only (i 0)) goal
      | none => match goal.bind S.asInt with
        | none => finish F .top goal
        | some r => match (run x Γ F none).bind S.asInt, (run y Γ F none).bind S.asInt,
            o.tm (.gh 1) (.gh 0) with
          | some p, some q, some v =>
            if entail (.and F.up.up (.and (p.up.up.bind (inst fun _ => .gh 1)) (q.up.up.bind (inst fun _ => .gh 0))))
              (r.up.up.bind (inst fun _ => v)) then some (.int r) else none
          | _, _, _ => finish F .top goal
  | .cmp _ x y, Γ, F, goal =>
      if (run x Γ F none).isSome && (run y Γ F none).isSome then finish F .bool goal else none
  | .pair x y, Γ, F, goal  => intro (fun Γ F R => match R.asProd with
      | some (ra, rb) => (run x Γ F (some ra)).isSome &&
          match x.den with
          | some i => (run y Γ F (some (rb.bind (inst i)))).isSome
          | none => match rb.low with
            | some rb => (run y Γ F (some rb)).isSome
            | none    => false
      | none => false) Γ F goal
  | .inl x, Γ, F, goal     => intro (fun Γ F R => match R.asSum with
      | some (ra, _) => (run x Γ F (some ra)).isSome
      | none => false) Γ F goal
  | .inr x, Γ, F, goal     => intro (fun Γ F R => match R.asSum with
      | some (_, rb) => (run x Γ F (some rb)).isSome
      | none => false) Γ F goal
  | .con x, Γ, F, goal     => intro (fun Γ F R => match R with
      | .data q i => (run x Γ F (some (payload _ q i))).isSome
      | R => match R.core with
        | some ⟨q, i⟩ => (run x Γ F (some (payload _ q i))).isSome &&
            (finish F ((S.data q i).plus (.con x)) (some R)).isSome
        | none => false) Γ F goal
  | .split e b, Γ, F, goal => match (run e Γ F none).bind S.asProd with
      | none => none
      | some (ra, rb) =>
        (run b ((Γ.cons ra).cons rb) (factCons rb (factCons ra F)) (goal.map fun R => R.wk.wk)).bind
          fun r => match goal with
            | some R => some R
            | none   => r.low.bind S.low
  | .case e x y, Γ, F, goal => match goal, (run e Γ F none).bind S.asSum with
      | some R, some (ra, rb) =>
        if (run x (Γ.cons ra) (factCons ra F) (some R.wk)).isSome &&
          (run y (Γ.cons rb) (factCons rb F) (some R.wk)).isSome then some R else none
      | _, _ => none
  | .open e b, Γ, F, goal  => match run e Γ F none with
      | none => none
      | some r =>
        (run b (Γ.cons (r.opened e)) (factCons (r.opened e) F) (goal.map S.wk)).bind (leave goal)
  | .ann e r, Γ, F, goal   => if (run e Γ F (some r)).isSome then finish F (r.plus e) goal else none
  | .at e i, Γ, F, goal    => match (run e Γ F none).bind S.asAll with
      | none => none
      | some r => finish F (r.bind (inst fun _ => i)) goal

/-- Does the closed program `e` have the refinement `r`? -/
def check (e : A [] t) (r : S [] t) : Bool := (run e SCtx.nil .tt (some r)).isSome

/-! ## Soundness -/

omit [RDecls] in
theorem Tm.const_ok {ρ : Nat → Int} {η : V → Int} : ∀ {t : Tm V} {n}, t.const = some n →
    t.eval ρ η = n
  | .lit _,   _, h => by cases h; rfl
  | .var _,   _, h | .gh _, _, h => nomatch h
  | .add s t, n, h | .sub s t, n, h => by
    simp only [Tm.const] at h
    split at h
    · next hs ht => cases h; simp only [Tm.eval, Tm.const_ok hs, Tm.const_ok ht]
    · cases h
  | .mul m t, n, h => by
    simp only [Tm.const, Option.map_eq_some_iff] at h
    obtain ⟨k, hk, rfl⟩ := h
    simp only [Tm.eval, Tm.const_ok hk]

omit [RDecls] in
theorem Op.tm_ok {o : Op} {s t v : Tm V} (h : o.tm s t = some v) (ρ : Nat → Int) (η : V → Int) :
    v.eval ρ η = o.fn (s.eval ρ η) (t.eval ρ η) := by
  cases o with
  | add | sub => cases h; rfl
  | div => cases h
  | mul =>
    simp only [Op.tm] at h
    split at h
    · next hs => cases h; simp only [Tm.eval, Op.fn, Tm.const_ok hs]
    · next ht => cases h; simp only [Tm.eval, Op.fn, Tm.const_ok ht, Int.mul_comm]
    · cases h

omit [RDecls] in
theorem Cmp.yes_ok {o : Cmp} {s t : Tm V} {ρ : Nat → Int} {η : V → Int}
    (h : o.fn (s.eval ρ η) (t.eval ρ η) = true) : (o.yes s t).holds ρ η := by
  cases o <;> simp only [Cmp.fn, decide_eq_true_eq] at h <;>
    simp only [Cmp.yes, P.holds, Tm.eval] <;> omega

omit [RDecls] in
theorem Cmp.no_ok {o : Cmp} {s t : Tm V} {ρ : Nat → Int} {η : V → Int}
    (h : o.fn (s.eval ρ η) (t.eval ρ η) = false) : (o.no s t).holds ρ η := by
  cases o <;> simp only [Cmp.fn, decide_eq_false_iff_not] at h <;>
    simp only [Cmp.no, P.holds, Tm.eval] <;> omega

theorem A.den_ok (ρ : Nat → Int) (e : A g t) : ∀ {i}, e.den = some i →
    Den e.erase fun η m => (i m).eval ρ η.num := by
  induction e with
  | litInt n => intro i h; cases h; exact .lit
  | litStr s => intro i h; cases h; exact .str
  | var v => intro i h; cases h; exact .var
  | prim p x ih =>
    intro i h
    cases p <;> first | exact .len (ih h) | cases h
  | arith o x y ihx ihy =>
    intro i h
    simp only [A.den] at h
    split at h
    · next hs ht =>
      obtain ⟨v, hv, rfl⟩ := Option.map_eq_some_iff.1 h
      have := Den.arith (f := o.fn) (ihx hs) (ihy ht)
      simp only [← Op.tm_ok hv] at this
      exact this
    · cases h
  | ann e r ih => intro i h; exact ih h
  | _ => intro i h; cases h

theorem A.cond_ok (ρ : Nat → Int) (e : A g t) {p q} (h : e.cond = some (p, q)) :
    CondT ρ t e.erase p q := by
  cases e with
  | cmp o x y =>
    simp only [A.cond] at h
    split at h
    · next hs ht =>
      cases h
      exact ⟨_, _, _, _, _, rfl, x.den_ok ρ hs, y.den_ok ρ ht,
        fun _ => Cmp.yes_ok, fun _ => Cmp.no_ok⟩
    · cases h
  | _ => cases h

/-- `r` is a valid refinement of `e` in the context `Γ` with the facts `F`. -/
def Ok (Γ : SCtx g) (F : Pr g) (e : Expr g t) (r : S g t) : Prop :=
  ∀ ρ Φ, Knows ρ Φ F → HasR Φ (Γ.sem ρ) e (r.sem ρ)

theorem _root_.Proof.Lark.Sub.refl {Φ : Facts g} (r : RTy g t) : Sub Φ r r := by
  induction r with
  | int => exact .base fun _ _ _ h => h
  | bool => exact .bool
  | str => exact .str fun _ _ _ _ h => h
  | fn _ _ iha ihb => exact .fn iha ihb
  | prod _ _ iha ihb => exact .prod iha ihb
  | sum _ _ iha ihb => exact .sum iha ihb
  | data => exact .data fun _ _ => rfl
  | all _ ih => exact .all ih
  | top => exact .top
  | such p r ih =>
    refine .such (.drop ih) fun η h => ?_
    exact h.2.2

theorem Ok.drop {Γ : SCtx g} {r : S g t} (h : Ok Γ F e (.such p r)) : Ok Γ F e r :=
  fun ρ Φ hF => .sub (h ρ Φ hF) (.drop (.refl _))

theorem S.expose_ok {Γ : SCtx g} {r : S g t} (h : Ok Γ F e r) : Ok Γ F e r.expose := by
  induction r with
  | @top g t =>
    intro ρ Φ hF
    have := h ρ Φ hF
    cases t with
    | int => exact .sub this .topInt
    | bool => exact .sub this .topBool
    | str => exact .sub this .topStr
    | fn => exact .sub this .topFn
    | prod => exact .sub this .topProd
    | sum => exact .sub this .topSum
    | _ => exact this
  | @such g t p r ih => cases t <;> first | exact ih h.drop | exact h
  | @all g t r => cases t <;> exact h
  | _ => exact h

private def CoreOk (Γ : SCtx g) (F : Pr g) : (t : Ty) → Expr g t → Core g t → Prop
  | .data _, e, ⟨q, i⟩ => Ok Γ F e (.data q i)
  | _, _, _ => True

private theorem S.core_ok' {Γ : SCtx g} : ∀ {t : Ty} (r : S g t) (e : Expr g t), Ok Γ F e r →
    ∀ c, r.core = some c → CoreOk Γ F t e c := by
  intro t r
  induction r with
  | data q i => intro e he c h; cases h; exact he
  | such p r ih => exact fun e he c h => ih e he.drop c h
  | _ => intro e he c h; cases h

theorem S.core_ok {Γ : SCtx g} {e : Expr g (.data d)} {q i} (r : S g (.data d))
    (h : r.core = some ⟨q, i⟩) (he : Ok Γ F e r) : Ok Γ F e (.data q i) :=
  S.core_ok' r e he _ h

theorem S.bare_ok (ρ : Nat → Int) : ∀ {t : Ty} {g} {r : S g t}, r.bare = true → (r.sem ρ).Bare
  | _, _, .all r, h => S.bare_ok ρ (r := r) h
  | _, _, .int _, _ | _, _, .bool, _ | _, _, .str _, _ | _, _, .fn _ _, _ | _, _, .prod _ _, _
  | _, _, .sum _ _, _ | _, _, .data _ _, _ | _, _, .top, _ => trivial

theorem same_ok {ρ : Nat → Int} {η : IEnv (a :: g)} {x : Pos g} (h : η .here = η (.there x)) :
    ∀ n, (same x n).holds ρ η.num
  | 0     => trivial
  | n + 1 => ⟨same_ok h n, congrFun h n⟩

/-- The shape of `x` that `x.den` gives. -/
theorem A.shape (ρ : Nat → Int) (x : A g t) : ∃ W, Vis x.erase W ∧
    ∀ i, x.den = some i → ∀ η w, W η w → w.obs = fun m => (i m).eval ρ η.num := by
  cases h : x.den with
  | none => exact ⟨_, .any, fun _ h => nomatch h⟩
  | some i => exact ⟨_, .den (x.den_ok ρ h), fun _ e _ _ hw => by cases e; exact hw⟩

/-- `σ` gives the right numbers, where it gives any. -/
def Names (ρ : Nat → Int) (σ : Atom c ⊕ Nat → Option (T (s :: g))) (η : IEnv g) (n : Obs)
    (θ : IEnv c) (o : Obs) : Prop :=
  ∀ a t, σ a = some t → Sum.elim θ.num o a = t.eval ρ (IEnv.cons n η).num

theorem Names.beside {σ : Atom c ⊕ Nat → Option (T (s :: g))} (h : Names ρ σ η n θ o) {x : A g a}
    {v : Obs} (hv : ∀ i, x.den = some i → v = fun m => (i m).eval ρ η.num) :
    Names ρ (beside x σ) η n (θ.cons v) o := by
  intro a t ha
  rcases a with ⟨w, k⟩ | k
  · cases w with
    | here =>
      simp only [Checker.beside, Option.map_eq_some_iff] at ha
      obtain ⟨i, hi, rfl⟩ := ha
      rw [eval_shift]; exact congrFun (hv i hi) k
    | there w => exact h (.inl (w, k)) t ha
  · exact h (.inr k) t ha

theorem MT.seen_ok {ρ : Nat → Int} {t : Ty} (m : MT c t) : ∀ (x : A g t), ∃ W, Vis x.erase W ∧
    ∀ {s : Ty} (σ : Atom c ⊕ Nat → Option (T (s :: g))) η w n θ o, W η w → Names ρ σ η n θ o →
      m.Ok ρ θ w o → (m.seen σ x).holds ρ (IEnv.cons n η).num := by
  induction m with
  | none => intro x; exact ⟨_, .any, fun _ _ _ _ _ _ _ _ _ => trivial⟩
  | leaf p =>
    intro x
    obtain ⟨W, hv, hW⟩ := x.shape ρ
    refine ⟨W, hv, fun σ η w n θ o hw hσ hp => ?_⟩
    exact P.holds_weaken (hσ.beside fun i hi => hW i hi η w hw) hp
  | prod m ih =>
    intro x
    cases x with
    | pair x y =>
      obtain ⟨W, hv, hW⟩ := x.shape ρ
      obtain ⟨W', hv', hW'⟩ := ih y
      refine ⟨_, .pair hv hv', fun σ η w n θ o hw hσ hm => ?_⟩
      obtain ⟨a, b, rfl, ha, hb⟩ := hw
      exact hW' _ η b n _ o hb (hσ.beside fun i hi => hW i hi η a ha) (hm a b rfl)
    | _ => exact ⟨_, .any, fun _ _ _ _ _ _ _ _ _ => trivial⟩
  | sum m k ihm ihk =>
    intro x
    cases x with
    | inl x =>
      obtain ⟨W, hv, hW⟩ := ihm x
      refine ⟨_, .inl hv, fun σ η w n θ o hw hσ hm => ?_⟩
      obtain ⟨a, rfl, ha⟩ := hw
      exact hW σ η a n θ o ha hσ (hm.1 a rfl)
    | inr x =>
      obtain ⟨W, hv, hW⟩ := ihk x
      refine ⟨_, .inr hv, fun σ η w n θ o hw hσ hm => ?_⟩
      obtain ⟨a, rfl, ha⟩ := hw
      exact hW σ η a n θ o ha hσ (hm.2 a rfl)
    | _ => exact ⟨_, .any, fun _ _ _ _ _ _ _ _ _ => trivial⟩

theorem A.look_ok {Γ : SCtx g} : ∀ (e : A g t) {r : S g t},
    Ok Γ F e.erase r → Ok Γ F e.erase (.such e.look r) := by
  intro e
  induction e with
  | @var g t v =>
    intro r h ρ Φ hF
    cases t
    case data => exact .look (h ρ Φ hF) (.den .var) fun η w hw => same_ok hw _
    all_goals exact .look (h ρ Φ hF) .any fun _ _ _ => trivial
  | @con g d x ih =>
    intro r h ρ Φ hF
    obtain ⟨W, hv, hW⟩ := (SDecls.tree d).seen_ok (ρ := ρ) x
    refine .look (h ρ Φ hF) (.con hv) ?_
    rintro η _ ⟨w, hw, rfl⟩
    refine hW _ η w _ .nil (Decls.meas d w) hw ?_ (SDecls.tree_ok ρ d w)
    intro a t ha
    cases ha
    rcases a with ⟨v, _⟩ | k
    · nomatch v
    · rfl
  | ann e r ih => intro r h; exact ih h
  | _ => intro r h ρ Φ hF; exact .look (h ρ Φ hF) .any fun _ _ _ => trivial

theorem plus_ok {Γ : SCtx g} {e : A g t} {r : S g t} (h : Ok Γ F e.erase r) :
    Ok Γ F e.erase (r.plus e) := by
  unfold S.plus
  split
  · exact h
  · exact e.look_ok h

/-- The answer is what was required, and the expression has it. -/
def Good' (Γ : SCtx g) (F : Pr g) (e : Expr g t) (goal : Option (S g t)) (r : S g t) : Prop :=
  (∀ R, goal = some R → r = R) ∧ Ok Γ F e r

theorem finish_ok {Γ : SCtx g} {r r' : S g t} (h : Ok Γ F e r) (hf : finish F r goal = some r') :
    Good' Γ F e goal r' := by
  cases goal with
  | none => cases hf; exact ⟨fun _ h => (nomatch h), S.expose_ok h⟩
  | some R =>
    simp only [finish] at hf
    split at hf
    · next hs =>
      cases hf
      exact ⟨fun _ h => by cases h; rfl, fun ρ Φ hF =>
        .sub (S.expose_ok h ρ Φ hF) (sub_sound _ hs hF)⟩
    · cases hf

theorem gens_ok {chk : SCtx g → Pr g → S g t → Bool} {e : Expr g t}
    (hc : ∀ Γ F R, chk Γ F R = true → Ok Γ F e R) :
    ∀ n Γ F R, gens chk n Γ F R = true → Ok Γ F e R := by
  intro n
  induction n with
  | zero => exact hc
  | succ n ih =>
    intro Γ F R h
    unfold gens at h
    split at h
    · intro ρ Φ hF
      refine .gen fun m => ?_
      have := ih _ _ _ h (ext m ρ) Φ (hF.up m)
      rwa [SCtx.sem_up, S.sem_openAll] at this
    · exact fun _ _ _ => .top
    · exact hc _ _ _ h

theorem intro_ok {chk : SCtx g → Pr g → S g t → Bool} {e : Expr g t}
    (hc : ∀ Γ F R, chk Γ F R = true → Ok Γ F e R) (h : intro chk Γ F goal = some r) :
    Good' Γ F e goal r := by
  cases goal with
  | none => cases h
  | some R =>
    simp only [intro] at h
    split at h
    · next hg => cases h; exact ⟨fun _ h => by cases h; rfl, gens_ok hc _ _ _ _ hg⟩
    · cases h

theorem ren_ren (r : RTy g t) : ∀ {d e : Ctx} (j : IEnv d → IEnv g) (f : IEnv e → IEnv d),
    (r.ren j).ren f = r.ren fun η => j (f η) := by
  have hl : ∀ {a : Ty} {g d e : Ctx} (j : IEnv d → IEnv g) (f : IEnv e → IEnv d),
      (fun η => IEnv.lift (a := a) j (IEnv.lift f η)) = IEnv.lift fun η => j (f η) := by
    intros; funext η v; cases v <;> rfl
  induction r <;> intros <;> simp_all [RTy.ren]

theorem ren_lift_lift (r : RTy (a :: g) t) (j : IEnv d → IEnv g) (f : IEnv e → IEnv d) :
    (r.ren (IEnv.lift j)).ren (IEnv.lift f) = r.ren (IEnv.lift fun η => j (f η)) := by
  rw [ren_ren]; congr 1

theorem arrow_ren {d : Ctx} {r : RTy d (.fn a b)} {k : IEnv g → IEnv d}
    {ra : RTy g a} {rb : RTy (a :: g) b} (h : Arrow r k ra rb) :
    ∀ {d'} {j : IEnv d' → IEnv d} {f : IEnv g → IEnv d'}, (k = fun η => j (f η)) →
      Arrow (r.ren j) f ra rb := by
  induction h with
  | @fn d ra rb k =>
    intro d' j f hk
    subst hk
    rw [← ren_ren ra j f, ← ren_lift_lift rb j f]
    exact .fn
  | all n _ ih =>
    intro d' j f hk
    subst hk
    exact .all n (ih (by funext η; exact (lift_cons ..).symm))

theorem recs_ok {chk : SCtx (a :: .fn a b :: g) → Pr (a :: .fn a b :: g) →
      S (a :: .fn a b :: g) b → Bool} {e : Expr (a :: .fn a b :: g) b}
    (hc : ∀ Γ F R, chk Γ F R = true → Ok Γ F e R) :
    ∀ n Γ F R₀ R, recs chk n Γ F R₀ R = true → ∀ {ρ Φ}, Knows ρ Φ F →
      ∀ ra rb, Arrow (R.sem ρ) id ra rb →
        HasR ((Φ.cons (R₀.sem ρ)).cons ra.wk) (((Γ.sem ρ).cons (R₀.sem ρ)).cons ra.wk) e
          (rb.ren (IEnv.lift IEnv.tail)) := by
  intro n
  induction n with
  | zero => intro _ _ _ _ h; cases h
  | succ n ih =>
    intro Γ F R₀ R h ρ Φ hF ra rb hA
    unfold recs at h
    split at h
    · next r =>
      cases hA with
      | all m hA =>
        have := ih _ _ _ _ h (hF.up m) ra rb (by
          rw [S.sem_openAll]; exact arrow_ren hA rfl)
        rwa [SCtx.sem_up, S.sem_up] at this
    · next ra rb =>
      cases hA
      have := hc _ _ _ h ρ _ ((hF.cons R₀).cons ra.wk)
      rw [SCtx.sem_cons, SCtx.sem_cons, S.sem_wk, S.sem_bind, moved_liftσ] at this
      rw [RTy.ren_id, IEnv.lift_id, RTy.ren_id]
      exact this
    · cases h

theorem asInt_ok : ∀ {r : S g .int} {p}, r.asInt = some p → r = .int p
  | .int _, _, h => by cases h; rfl
  | .all _, _, h | .top, _, h => nomatch h

theorem asFn_ok : ∀ {r : S g (.fn a b)} {ra rb}, r.asFn = some (ra, rb) → r = .fn ra rb
  | .fn _ _, _, _, h => by cases h; rfl
  | .all _, _, _, h | .top, _, _, h => nomatch h

theorem asProd_ok : ∀ {r : S g (.prod a b)} {ra rb}, r.asProd = some (ra, rb) → r = .prod ra rb
  | .prod _ _, _, _, h => by cases h; rfl
  | .all _, _, _, h | .top, _, _, h => nomatch h

theorem asSum_ok : ∀ {r : S g (.sum a b)} {ra rb}, r.asSum = some (ra, rb) → r = .sum ra rb
  | .sum _ _, _, _, h => by cases h; rfl
  | .all _, _, _, h | .top, _, _, h => nomatch h

theorem asAll_ok {r : S g t} {r'} (h : r.asAll = some r') : r = .all r' := by
  cases r <;> cases h; rfl

/-- What `run` promises about an expression. -/
def RunOk (e : A g t) : Prop := ∀ Γ F goal r, run e Γ F goal = some r → Good' Γ F e.erase goal r

theorem RunOk.check {e : A g t} (h : RunOk e) {Γ F R} (hr : (run e Γ F (some R)).isSome = true) :
    Ok Γ F e.erase R := by
  obtain ⟨r, hr⟩ := Option.isSome_iff_exists.1 hr
  have := h _ _ _ _ hr
  rw [← this.1 R rfl]; exact this.2

/-- The body of a block, checked under a new variable. -/
theorem RunOk.body {b : A (s :: g) t} (h : RunOk b) {Γ : SCtx g} {F : Pr g} {ra : S g s}
    {goal : Option (S g t)} {r}
    (hr : (run b (Γ.cons ra) (factCons ra F) (goal.map S.wk)).bind (leave goal) = some r) :
    (∀ R, goal = some R → r = R) ∧ ∀ ρ Φ, Knows ρ Φ F →
      HasR (Φ.cons (ra.sem ρ)) ((Γ.sem ρ).cons (ra.sem ρ)) b.erase (r.sem ρ).wk := by
  obtain ⟨r', hr', hl⟩ := Option.bind_eq_some_iff.1 hr
  have := h _ _ _ _ hr'
  cases goal with
  | none =>
    refine ⟨fun _ h => (nomatch h), fun ρ Φ hF => ?_⟩
    have := this.2 ρ _ (hF.cons ra)
    rwa [SCtx.sem_cons, S.sem_low hl] at this
  | some R =>
    cases hl
    refine ⟨fun _ h => by cases h; rfl, fun ρ Φ hF => ?_⟩
    have h₂ := this.2 ρ _ (hF.cons ra)
    rwa [this.1 _ rfl, SCtx.sem_cons, S.sem_wk] at h₂

theorem RunOk.branch {b : A (s :: g) t} (h : RunOk b) {Γ : SCtx g} {F : Pr g} {ra : S g s}
    {R : S g t}
    (hr : (run b (Γ.cons ra) (factCons ra F) (some R.wk)).isSome = true) {ρ Φ} (hF : Knows ρ Φ F) :
    HasR (Φ.cons (ra.sem ρ)) ((Γ.sem ρ).cons (ra.sem ρ)) b.erase (R.sem ρ).wk := by
  have := h.check hr ρ _ (hF.cons ra)
  rwa [SCtx.sem_cons, S.sem_wk] at this

theorem only_ok {Γ : SCtx g} {F : Pr g} {e : Expr g .int} {i : Nat → T g}
    (h : ∀ ρ, Den e fun η m => (i m).eval ρ η.num) : Ok Γ F e (.only (i 0)) := by
  intro ρ Φ _
  have := HasR.den (Φ := Φ) (rg := Γ.sem ρ) (h ρ)
  simp only [S.only, S.sem, P.holds, eval_shift]
  exact this

theorem onlyLen_ok {Γ : SCtx g} {F : Pr g} {e : Expr g .str} {i : Nat → T g}
    (h : ∀ ρ, Den e fun η m => (i m).eval ρ η.num) : Ok Γ F e (.onlyLen (i 0)) := by
  intro ρ Φ _
  have := HasR.denStr (Φ := Φ) (rg := Γ.sem ρ) (h ρ)
  simp only [S.onlyLen, S.sem, P.holds, eval_shift]
  exact this

theorem cod_ok {Γ : SCtx g} {F : Pr g} {e : Expr g a} {p : Prim a b} {r : S g a}
    (hd : ∀ R, p.dom = some R → r = R) (h : Ok Γ F e r) : Ok Γ F (.prim p e) (p.cod r) := by
  intro ρ Φ hF
  have h := h ρ Φ hF
  cases p with
  | len =>
    cases r with
    | str p =>
      have e : ∀ (η : IEnv g) n, (asLen (b := .int) p).holds ρ (η.cons (.const n)).num = p.holds ρ (η.cons (.const n)).num := by
        intro η n
        rw [asLen, P.holds_bind]
        congr 1; funext ⟨v, m⟩; cases v <;> rfl
      simp only [Prim.cod, S.sem, P.holds, e]
      exact .len h
    | all | top | such => exact .sub .top .topInt
  | index =>
    cases hd _ rfl
    refine .sub (.index (.sub h (.prod (.str fun _ _ _ _ _ => trivial) (.base ?_)))) (.base ?_)
    · intro η _ n hn
      simp only [P.holds, Tm.eval, IEnv.num, IEnv.cons, Obs.const] at hn
      omega
    · intro η _ n hn
      simp only [P.holds, Tm.eval, IEnv.num, IEnv.cons, Obs.const]
      omega
  | scmp => exact .sub .top .topBool
  | slice | cat | chr => exact .top

theorem some_inj {R : S g t} (h : Ok Γ F e R) : Good' Γ F e (some R) R :=
  ⟨fun _ h => by cases h; rfl, h⟩

theorem opened_ok {Γ : SCtx g} {F : Pr g} {e : A g (.data d)} {b : Expr (Decls.body d :: g) t}
    {r : S g (.data d)} (he : Ok Γ F e.erase r) {ρ Φ} (hF : Knows ρ Φ F) {R : RTy g t}
    (hb : HasR (Φ.cons ((r.opened e).sem ρ)) ((Γ.sem ρ).cons ((r.opened e).sem ρ)) b R.wk) :
    HasR Φ (Γ.sem ρ) (.open e.erase b) R := by
  unfold S.opened at hb
  split at hb
  · next q i o hr ho =>
    refine .openIs (S.core_ok _ hr he ρ Φ hF) (e.den_ok ρ ho) ?_ hb
    rw [← sem_payload]
    refine MT.learn_ok _ _ _ fun η w hw => ?_
    have := SDecls.tree_ok ρ d w
    rw [hw] at this
    refine Eq.mp ?_ this
    congr 1; funext v; nomatch v
  · next q i hr _ =>
    rw [sem_payload] at hb
    exact .open (S.core_ok _ hr he ρ Φ hF) hb
  · exact .openTop hb

theorem run_ok (e : A g t) : RunOk e := by
  induction e with
  | litInt n => intro Γ F goal r h; exact finish_ok (only_ok fun ρ => (A.litInt n).den_ok ρ rfl) h
  | litBool b => intro Γ F goal r h; exact finish_ok (fun _ _ _ => .bool) h
  | litStr s => intro Γ F goal r h; exact finish_ok (onlyLen_ok fun ρ => (A.litStr s).den_ok ρ rfl) h
  | litFlt | unit => intro Γ F goal r h; exact finish_ok (fun _ _ _ => .top) h
  | @var g t v =>
    intro Γ F goal r h
    cases t
    case int => exact finish_ok (only_ok fun ρ => (A.var v).den_ok ρ rfl) h
    case str => exact finish_ok (onlyLen_ok fun ρ => (A.var v).den_ok ρ rfl) h
    all_goals exact finish_ok (plus_ok (e := .var v) (r := Γ _ v) fun _ _ _ => .var) h
  | lam b ih =>
    intro Γ F goal r h
    refine intro_ok (fun Γ F R h => ?_) h
    split at h
    · next ra rb hR =>
      rw [asFn_ok hR]
      intro ρ Φ hF
      have := ih.check h ρ _ (hF.cons ra)
      rw [SCtx.sem_cons] at this
      exact .lam this
    · cases h
  | recfn b ih =>
    intro Γ F goal r h
    cases goal with
    | none => cases h
    | some R =>
      simp only [run] at h
      split at h
      · next hR =>
        cases h
        rw [Bool.and_eq_true] at hR
        exact some_inj fun ρ Φ hF =>
          .recAll (recs_ok (fun _ _ _ h => ih.check h) _ _ _ _ _ hR.2 hF) (S.bare_ok ρ hR.1)
      · cases h
  | @app g a b f x ihf ihx =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next ra rb hf =>
      obtain ⟨rf, hf, hfn⟩ := Option.bind_eq_some_iff.1 hf
      have hf := (ihf _ _ _ _ hf).2
      rw [asFn_ok hfn] at hf
      split at h
      · next hx =>
        have hx := ihx.check hx
        split at h
        · next i hi =>
          refine finish_ok (fun ρ Φ hF => ?_) h
          rw [S.sem_inst]
          have hd := x.den_ok ρ hi
          exact .appDen (hf ρ Φ hF) (hx ρ Φ hF) hd
        · split at h
          · next r' hl =>
            refine finish_ok (fun ρ Φ hF => ?_) h
            have := hf ρ Φ hF
            simp only [S.sem, S.sem_low hl] at this
            exact .app this (hx ρ Φ hF)
          · cases h
      · cases h
  | letE e b ihe ihb =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next ra he =>
      have hb := ihb.body h
      exact ⟨hb.1, fun ρ Φ hF => .letE ((ihe _ _ _ _ he).2 ρ Φ hF) (hb.2 ρ Φ hF)⟩
  | ite c x y ihc ihx ihy =>
    intro Γ F goal r h
    cases goal with
    | none => cases h
    | some R =>
      simp only [run] at h
      split at h
      · next p q hc =>
        split at h
        · next hxy =>
          cases h
          rw [Bool.and_eq_true] at hxy
          refine some_inj fun ρ Φ hF => ?_
          obtain ⟨f, a, b, i, j, e, ha, hb, hp, hq⟩ := c.cond_ok ρ hc
          simp only [A.erase, e]
          exact .iteCmp ha hb (ihx.check hxy.1 ρ _ (hF.and hp)) (ihy.check hxy.2 ρ _ (hF.and hq))
        · cases h
      · split at h
        · next hs =>
          cases h
          simp only [Bool.and_eq_true] at hs
          exact some_inj fun ρ Φ hF => .ite (ihc.check hs.1.1 ρ Φ hF)
            (ihx.check hs.1.2 ρ Φ hF) (ihy.check hs.2 ρ Φ hF)
        · cases h
  | prim p x ih =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next i _ hi _ =>
      cases p with
      | len => exact finish_ok (only_ok fun ρ => (A.prim .len x).den_ok ρ hi) h
      | _ => cases hi
    · next r₀ _ hx =>
      have := ih _ _ _ _ hx
      exact finish_ok (cod_ok this.1 this.2) h
  | arith o x y ihx ihy =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · next i hi => exact finish_ok (only_ok fun ρ => (A.arith o x y).den_ok ρ hi) h
    · split at h
      · exact finish_ok (fun _ _ _ => .top) h
      · next r₀ hr =>
        split at h
        · next p q v hp hq hv =>
          split at h
          · next he =>
            cases h
            obtain ⟨R, rfl, hR⟩ := Option.bind_eq_some_iff.1 hr
            cases asInt_ok hR
            obtain ⟨_, hx, hp⟩ := Option.bind_eq_some_iff.1 hp
            obtain ⟨_, hy, hq⟩ := Option.bind_eq_some_iff.1 hq
            have hx := (ihx _ _ _ _ hx).2
            have hy := (ihy _ _ _ _ hy).2
            rw [asInt_ok hp] at hx
            rw [asInt_ok hq] at hy
            refine some_inj fun ρ Φ hF => .arith (hx ρ Φ hF) (hy ρ Φ hF) fun η hη m n hm hn => ?_
            have hi : ∀ (s : T _),
                (fun w => (inst (a := .int) (fun _ => s) w).eval (ext n (ext m ρ)) η.num) =
                  (IEnv.cons (.const (s.eval (ext n (ext m ρ)) η.num)) η).num := by
              intro s; funext ⟨w, _⟩; cases w <;> rfl
            have := entail_sound he (ρ := ext n (ext m ρ)) (η := η) (by
              refine ⟨?_, ?_, ?_⟩
              · rw [P.holds_up, P.holds_up]; exact hF η hη
              · rw [P.holds_bind, P.holds_up, P.holds_up, hi]; exact hm
              · rw [P.holds_bind, P.holds_up, P.holds_up, hi]; exact hn)
            rw [P.holds_bind, P.holds_up, P.holds_up, hi, Op.tm_ok hv] at this
            exact this
          · cases h
        · exact finish_ok (fun _ _ _ => .top) h
  | cmp o x y ihx ihy =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · exact finish_ok (fun _ _ _ => .cmp .top .top) h
    · cases h
  | @pair g a b x y ihx ihy =>
    intro Γ F goal r h
    refine intro_ok (fun Γ F R h => ?_) h
    split at h
    · next ra rb hR =>
      rw [asProd_ok hR]
      simp only [Bool.and_eq_true] at h
      have hx := ihx.check h.1
      have h := h.2
      split at h
      · next i hi =>
        intro ρ Φ hF
        have hy := ihy.check h ρ Φ hF
        rw [S.sem_inst] at hy
        have hd := x.den_ok ρ hi
        exact .pairDen (hx ρ Φ hF) hy hd
      · split at h
        · next rb' hl =>
          intro ρ Φ hF
          have := HasR.pair (hx ρ Φ hF) (ihy.check h ρ Φ hF)
          rwa [← S.sem_low hl] at this
        · cases h
    · cases h
  | inl x ih =>
    intro Γ F goal r h
    refine intro_ok (fun Γ F R h => ?_) h
    split at h
    · next hR => rw [asSum_ok hR]; exact fun ρ Φ hF => .inl (ih.check h ρ Φ hF)
    · cases h
  | inr x ih =>
    intro Γ F goal r h
    refine intro_ok (fun Γ F R h => ?_) h
    split at h
    · next hR => rw [asSum_ok hR]; exact fun ρ Φ hF => .inr (ih.check h ρ Φ hF)
    · cases h
  | con x ih =>
    intro Γ F goal r h
    refine intro_ok (fun Γ F R h => ?_) h
    split at h
    · intro ρ Φ hF
      have := ih.check h ρ Φ hF
      rw [sem_payload] at this
      exact .con this
    · split at h
      · next q i _ =>
        rw [Bool.and_eq_true] at h
        obtain ⟨R', hR'⟩ := Option.isSome_iff_exists.1 h.2
        have := finish_ok (plus_ok (e := .con x) (r := .data q i) fun ρ Φ hF => by
          have := ih.check h.1 ρ Φ hF
          rw [sem_payload] at this
          exact .con this) hR'
        rw [← this.1 _ rfl]; exact this.2
      · cases h
  | split e b ihe ihb =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next ra rb he =>
      obtain ⟨_, he, hp⟩ := Option.bind_eq_some_iff.1 he
      have he := (ihe _ _ _ _ he).2
      rw [asProd_ok hp] at he
      obtain ⟨r', hr', hl⟩ := Option.bind_eq_some_iff.1 h
      have hb := ihb _ _ _ _ hr'
      cases goal with
      | none =>
        refine ⟨fun _ h => (nomatch h), fun ρ Φ hF => .split (he ρ Φ hF) ?_⟩
        obtain ⟨r₁, h₁, h₂⟩ := Option.bind_eq_some_iff.1 hl
        have := hb.2 ρ _ ((hF.cons ra).cons rb)
        rwa [SCtx.sem_cons, SCtx.sem_cons, S.sem_low h₁, S.sem_low h₂] at this
      | some R =>
        cases hl
        refine some_inj fun ρ Φ hF => .split (he ρ Φ hF) ?_
        have := hb.2 ρ _ ((hF.cons ra).cons rb)
        rwa [hb.1 _ rfl, SCtx.sem_cons, SCtx.sem_cons, S.sem_wk, S.sem_wk] at this
  | case e x y ihe ihx ihy =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · next R ra rb he =>
      obtain ⟨_, he, hp⟩ := Option.bind_eq_some_iff.1 he
      have he := (ihe _ _ _ _ he).2
      rw [asSum_ok hp] at he
      split at h
      · next hxy =>
        cases h
        rw [Bool.and_eq_true] at hxy
        exact some_inj fun ρ Φ hF => .case (he ρ Φ hF) (ihx.branch hxy.1 hF) (ihy.branch hxy.2 hF)
      · cases h
    · cases h
  | «open» e b ihe ihb =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next r₀ he =>
      have hb := ihb.body h
      exact ⟨hb.1, fun ρ Φ hF => opened_ok (ihe _ _ _ _ he).2 hF (hb.2 ρ Φ hF)⟩
  | ann e r₀ ih =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · next he => exact finish_ok (plus_ok (ih.check he)) h
    · cases h
  | «at» e i ih =>
    intro Γ F goal r h
    simp only [run] at h
    split at h
    · cases h
    · next r₀ he =>
      obtain ⟨_, he, hp⟩ := Option.bind_eq_some_iff.1 he
      have he := (ih _ _ _ _ he).2
      rw [asAll_ok hp] at he
      refine finish_ok (fun ρ Φ hF => ?_) h
      rw [S.sem_inst]
      exact (he ρ Φ hF).inst _

/-- What `check` accepts has a derivation, whatever values the bound numbers have. -/
theorem check_sound {e : A [] t} {r : S [] t} (h : check e r = true) (ρ : Nat → Int) :
    Checks e.erase (r.sem ρ) := by
  have := (run_ok e).check h ρ (fun _ => True) fun _ _ => trivial
  rwa [SCtx.sem_nil] at this

/-- An accepted program never gets stuck, and every integer it answers satisfies `p`. -/
theorem check_int [RDecls.Sound] {e : A [] .int} {p : Pr [.int]} (h : check e (.int p) = true)
    (hs : Steps j e.erase (.litInt n)) (ρ : Nat → Int) : p.holds ρ (IEnv.nil.cons (.const n)).num :=
  int_sound (check_sound h ρ) hs
end Proof.Lark.Checker
