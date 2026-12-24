import Proof.Checker

/-!
# Measures

A measure in Lark is a function on a datatype, written with one case per constructor. Here
it is a tree of the same shape as the datatype, `MD`, and each leaf says what the measures
are, in terms of the numbers of the constructor's fields. The tree is used in two ways:
`MD.eval` computes the measures of a value, and `MD.facts` is the same thing as a predicate,
for the checker.

A consequence of the definition of a measure may hold for all values, for example that a
length is not negative. `MD.all` checks such a consequence by structural induction.
-/

namespace Proof.Lark.Checker

/-! ## Predicates without bound numbers -/

/-- `t` with all bound numbers set to 0. -/
def Tm.ground : Tm V → Tm V
  | .lit n   => .lit n
  | .gh _    => .lit 0
  | .var v   => .var v
  | .add s t => .add s.ground t.ground
  | .sub s t => .sub s.ground t.ground
  | .mul n t => .mul n t.ground

def P.ground : P V → P V
  | .tt      => .tt
  | .le s t  => .le s.ground t.ground
  | .eq s t  => .eq s.ground t.ground
  | .ne s t  => .ne s.ground t.ground
  | .and p q => .and p.ground q.ground
  | .or p q  => .or p.ground q.ground

theorem Tm.eval_ground (ρ ρ' : Nat → Int) (η : V → Int) :
    ∀ t : Tm V, t.ground.eval ρ η = t.ground.eval ρ' η
  | .lit _ | .gh _ | .var _ => rfl
  | .add s t | .sub s t => by simp only [ground, eval, s.eval_ground ρ ρ', t.eval_ground ρ ρ']
  | .mul _ t => by simp only [ground, eval, t.eval_ground ρ ρ']

theorem P.holds_ground (ρ ρ' : Nat → Int) (η : V → Int) :
    ∀ p : P V, p.ground.holds ρ η = p.ground.holds ρ' η
  | .tt => rfl
  | .le s t | .eq s t | .ne s t => by
    simp only [ground, holds, Tm.eval_ground ρ ρ']
  | .and p q | .or p q => by simp only [ground, holds, p.holds_ground ρ ρ', q.holds_ground ρ ρ']

/-- Compute whether `p` holds. -/
def P.test (ρ : Nat → Int) (η : V → Int) : P V → Bool
  | .tt      => true
  | .le s t  => decide (s.eval ρ η ≤ t.eval ρ η)
  | .eq s t  => decide (s.eval ρ η = t.eval ρ η)
  | .ne s t  => decide (s.eval ρ η ≠ t.eval ρ η)
  | .and p q => p.test ρ η && q.test ρ η
  | .or p q  => p.test ρ η || q.test ρ η

theorem P.test_ok (ρ : Nat → Int) (η : V → Int) :
    ∀ p : P V, p.test ρ η = true ↔ p.holds ρ η
  | .tt => by simp [test, holds]
  | .le s t | .eq s t | .ne s t => by simp [test, holds]
  | .and p q | .or p q => by simp [test, holds, p.test_ok, q.test_ok]

/-! ## The trees -/

/-- The value of a measure in a leaf. -/
inductive ML (V : Type)
  | tm  (t : Tm V)
  | ite (p : P V) (x y : ML V)

namespace ML

def eval (η : V → Int) : ML V → Int
  | tm t      => t.ground.eval (fun _ => 0) η
  | ite p x y => if p.ground.test (fun _ => 0) η then x.eval η else y.eval η

/-- `o = e`, as a predicate. -/
def facts (o : Tm (V ⊕ W)) : ML V → P (V ⊕ W)
  | tm t      => .eq o (t.ground.bind fun v => .var (.inl v))
  | ite p x y =>
    let q := p.ground.bind fun v => .var (.inl v)
    .or (.and q (x.facts o)) (.and q.neg (y.facts o))

theorem facts_ok (ρ : Nat → Int) (η : V → Int) (θ : W → Int) (o : Tm (V ⊕ W)) :
    ∀ e : ML V, o.eval ρ (Sum.elim η θ) = e.eval η → (e.facts o).holds ρ (Sum.elim η θ)
  | tm t, h => by
    simp only [facts, P.holds, Tm.eval_bind, h, eval]
    exact Tm.eval_ground ..
  | ite p x y, h => by
    have hp : (p.ground.bind fun v => (.var (.inl v) : Tm (V ⊕ W))).holds ρ (Sum.elim η θ) ↔
        p.ground.test (fun _ => 0) η = true := by
      rw [P.test_ok, P.holds_bind, P.holds_ground (fun _ => 0) ρ]; exact Iff.rfl
    simp only [eval] at h
    split at h
    · next ht => exact .inl ⟨hp.2 ht, x.facts_ok ρ η θ o h⟩
    · next ht => exact .inr ⟨P.neg_ok fun h => ht (hp.1 h), y.facts_ok ρ η θ o h⟩

end ML

/-- The measures of a datatype, or of a part of one. Measure `m` is the `m`-th in the list
of the leaf. -/
inductive MD : Ctx → Ty → Type
  | leaf (es : List (ML (Atom (t :: c)))) : MD c t
  | prod : MD (a :: c) b → MD c (.prod a b)
  | sum  : MD c a → MD c b → MD c (.sum a b)

namespace MD

/-- The measures of a value of shape `w`, after parts with the numbers `η`. -/
def eval : MD c t → IEnv c → View → Obs
  | leaf es,  η, w => fun m => match es[m]? with
    | some e => e.eval (η.cons w.obs).num
    | none   => 0
  | prod n,   η, w => match w with
    | .pair a b => n.eval (η.cons a.obs) b
    | _         => fun _ => 0
  | sum n k,  η, w => match w with
    | .inl a => n.eval η a
    | .inr b => k.eval η b
    | _      => fun _ => 0

/-- All the equations in a leaf, from measure number `m`. -/
def eqs (m : Nat) : List (ML (Atom g)) → P (Atom g ⊕ Nat)
  | []      => .tt
  | e :: es => .and (e.facts (.var (.inr m))) (eqs (m + 1) es)

theorem eqs_ok (ρ : Nat → Int) (η : IEnv g) (o : Obs) : ∀ (es : List (ML (Atom g))) (m : Nat),
    (∀ k e, es[k]? = some e → o (m + k) = e.eval η.num) → (eqs m es).holds ρ (Sum.elim η.num o)
  | [], _, _ => trivial
  | e :: es, m, h => ⟨e.facts_ok ρ _ o _ (h 0 e rfl), eqs_ok ρ η o es (m + 1) fun k e' he => by
      rw [Nat.add_assoc, Nat.add_comm 1 k]; exact h (k + 1) e' he⟩

/-- The same tree as a predicate. -/
def facts : MD c t → MT c t
  | leaf es => .leaf (eqs 0 es)
  | prod n  => .prod n.facts
  | sum n k => .sum n.facts k.facts

theorem facts_ok (ρ : Nat → Int) : ∀ (n : MD c t) (η : IEnv c) (w : View),
    n.facts.Ok ρ η w (n.eval η w)
  | leaf es, η, w => by
    refine eqs_ok ρ _ _ es 0 fun k e he => ?_
    simp only [eval, Nat.zero_add, he]
  | prod n, η, w => by rintro a b rfl; exact n.facts_ok ρ _ b
  | sum n k, η, w => ⟨by rintro a rfl; exact n.facts_ok ρ η a, by rintro b rfl; exact k.facts_ok ρ η b⟩

/-! ## What holds for all values -/

/-- What holds for the numbers of every value of type `t`, if `inv` holds for the datatypes. -/
def known (inv : Nat → P Nat) : Ty → P Nat
  | .data d => (inv d).ground
  | .str    => .le (.lit 0) (.var 0)
  | _       => .tt

/-- The same for all the parts. -/
def parts (inv : Nat → P Nat) : (c : Ctx) → Pr c
  | []     => .tt
  | t :: c => .and (Pr.wk (parts inv c)) ((known inv t).bind fun m => .var (.here, m))

/-- `q` holds for the measures in every leaf, if `inv` holds for the parts. -/
def all (inv : Nat → P Nat) (q : P Nat) : MD c t → Bool
  | leaf (t := t) (c := c) es => entail
      (.and (Pr.wk (parts inv (t :: c))) ((eqs 0 es).bind fun
        | .inl (v, m) => .var (.there v, m)
        | .inr m      => .var (.here, m)))
      ((q.ground.bind fun m => .var (.here, m)) : Pr (.unit :: t :: c))
  | prod n  => n.all inv q
  | sum n k => n.all inv q && k.all inv q

theorem leaf_ok {inv : Nat → P Nat} {q : P Nat} {es : List (ML (Atom (t :: c)))}
    (h : (leaf es).all inv q = true) (ρ : Nat → Int) {η : IEnv c} {w : View}
    (hc : (parts inv c).holds ρ η.num) (hw : (known inv t).holds ρ w.obs) :
    q.ground.holds ρ ((leaf es).eval η w) := by
  have hf := facts_ok ρ (leaf es) η w
  generalize (leaf es).eval η w = o at hf ⊢
  have := entail_sound h (ρ := ρ) (η := IEnv.cons o (η.cons w.obs)) (by
    refine ⟨?_, ?_⟩
    · rw [holds_wk]
      refine ⟨by rw [holds_wk]; exact hc, ?_⟩
      rw [P.holds_bind]; exact hw
    · rw [P.holds_bind]
      refine Eq.mp (congrArg (P.holds ρ · (eqs 0 es)) (funext fun a => ?_)) hf
      rcases a with ⟨v, m⟩ | m <;> rfl)
  rw [P.holds_bind] at this
  exact this

variable [Decls]

/-- Structural induction: what has been checked in every leaf holds for every value. -/
theorem all_ok {inv : Nat → P Nat} (tree : (d : Nat) → MD [] (Decls.body d))
    (hm : ∀ d w, Decls.meas d w = (tree d).eval .nil w)
    (h : ∀ d, inv d = .tt ∨ (tree d).all inv (inv d) = true) (ρ : Nat → Int) :
    ∀ {t} {x : Expr [] t}, IsVal x → (known inv t).holds ρ x.view.obs ∧
      ∀ {c} (n : MD c t) (q : P Nat) (η : IEnv c), n.all inv q = true →
        (parts inv c).holds ρ η.num → q.ground.holds ρ (n.eval η x.view) := by
  have atom : ∀ {t} {x : Expr [] t}, (known inv t).holds ρ x.view.obs →
      (∀ {c} (n : MD c t), ∃ es, n = leaf es) →
      (known inv t).holds ρ x.view.obs ∧
      ∀ {c} (n : MD c t) (q : P Nat) (η : IEnv c), n.all inv q = true →
        (parts inv c).holds ρ η.num → q.ground.holds ρ (n.eval η x.view) := by
    intro t x hx hn
    refine ⟨hx, fun n q η hq hc => ?_⟩
    obtain ⟨es, rfl⟩ := hn n
    exact leaf_ok hq ρ hc hx
  intro t x hx
  induction hx with
  | pair ha hb iha ihb =>
    refine ⟨trivial, fun n q η hq hc => ?_⟩
    cases n with
    | leaf es => exact leaf_ok hq ρ hc trivial
    | prod n =>
      refine ihb.2 n q _ hq ⟨by rw [holds_wk]; exact hc, ?_⟩
      rw [P.holds_bind]; exact iha.1
  | inl ha iha =>
    refine ⟨trivial, fun n q η hq hc => ?_⟩
    cases n with
    | leaf es => exact leaf_ok hq ρ hc trivial
    | sum n k => exact iha.2 n q η (Bool.and_eq_true .. ▸ hq).1 hc
  | inr ha iha =>
    refine ⟨trivial, fun n q η hq hc => ?_⟩
    cases n with
    | leaf es => exact leaf_ok hq ρ hc trivial
    | sum n k => exact iha.2 k q η (Bool.and_eq_true .. ▸ hq).2 hc
  | @con d x hx ih =>
    refine atom ?_ fun n => by cases n; exact ⟨_, rfl⟩
    rcases h d with h | h
    · simp only [known, h]; trivial
    · have := ih.2 (tree d) _ .nil h trivial
      rw [← hm] at this
      exact this
  | _ =>
    refine atom ?_ fun n => by cases n; exact ⟨_, rfl⟩
    simp [known, P.holds, Tm.eval, Expr.view, View.obs]

end MD
end Proof.Lark.Checker
