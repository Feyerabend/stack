import Proof.TypeTheory

/-!
# A model of the type theory of lcore

A type is interpreted as a relation between untyped terms: `a` and `b` are the same element.
The relation is read off from what the terms evaluate to (a PER model after Allen and
Nuprl). Reduction is deterministic, so the model needs no Church–Rosser theorem.
-/

namespace Proof.Lcore
open Tm

/-! ## Evaluation -/

/-- One computation step at the root of `app f a`. Here `squash` and `funext` evaluate to
`refl`; in lcore they are stuck. -/
def red : Tm → Tm → Option Tm
  | lam b, a => some (b.inst a)
  | con .fst, app (app (con .pair) a) _ => some a
  | con .snd, app (app (con .pair) _) b => some b
  | app (app (app (con .natrec) _) z) _, con .zero => some z
  | app (app (app (con .natrec) P) z) s, app (con .succ) n => some (app (app s n) (natrec P z s n))
  | app (app (app (con .boolrec) _) t) _, con .tt => some t
  | app (app (app (con .boolrec) _) _) f, con .ff => some f
  | app (app (con .unitrec) _) p, con .star => some p
  | app (app (app (con .case) _) l) _, app (con .inl) a => some (app l a)
  | app (app (app (con .case) _) _) r, app (con .inr) b => some (app r b)
  | app (app (con .wrec) P) s, app (app (con .sup) a) f =>
      some (app (app (app s a) f) (lam (wrec P.wk s.wk (app f.wk (var 0)))))
  | app (app (app (app (app (con .J) _) _) _) d) _, app (con .refl) _ => some d
  | app (con .squash) _, _ => some (refl star)
  | con .funext, _ => some (refl star)
  | app (app (app (app (con .truncrec) _) _) _) f, app (app (con .tr) _) a => some (app f a)
  | _, _ => none

/-- Eliminators that wait for the next argument to be evaluated. -/
def waits : Tm → Bool
  | con .fst | con .snd => true
  | app (app (app (con .natrec) _) _) _ => true
  | app (app (app (con .boolrec) _) _) _ => true
  | app (app (con .unitrec) _) _ => true
  | app (app (app (con .case) _) _) _ => true
  | app (app (con .wrec) _) _ => true
  | app (app (app (app (app (con .J) _) _) _) _) _ => true
  | app (app (app (app (con .truncrec) _) _) _) _ => true
  | _ => false

def step : Tm → Option Tm
  | app f a =>
    match red f a with
    | some t => some t
    | none =>
      match step f with
      | some f' => some (app f' a)
      | none => if waits f then (step a).map (app f) else none
  | _ => none

theorem step_red (h : red f a = some t) : step (app f a) = some t := by simp [step, h]

theorem red_stuck (h : red f a = some t) : step f = none := by
  unfold red at h
  split at h <;> first | rfl | simp at h

theorem step_app (h : step f = some f') : step (app f a) = some (app f' a) := by
  have : red f a = none := by
    cases e : red f a with
    | none => rfl
    | some t => rw [red_stuck e] at h; simp at h
  simp [step, this, h]

theorem waits_stuck (h : waits f = true) : step f = none := by
  unfold waits at h
  split at h <;> first | rfl | simp at h

theorem waits_red (h : waits f = true) (ha : step a = some a') : red f a = none := by
  unfold red
  split <;> first | rfl | (simp [waits] at h; done) | (simp [step, red, waits] at ha; done)

theorem step_arg (h : waits f = true) (ha : step a = some a') :
    step (app f a) = some (app f a') := by
  simp [step, waits_red h ha, waits_stuck h, h, ha]

inductive Red : Tm → Tm → Prop
  | refl : Red a a
  | head : step a = some b → Red b c → Red a c

theorem Red.trans (h : Red a b) (h' : Red b c) : Red a c := by
  induction h with
  | refl => exact h'
  | head s _ ih => exact .head s (ih h')

theorem Red.arg (hf : waits f = true) (h : Red a b) : Red (app f a) (app f b) := by
  induction h with
  | refl => exact .refl
  | head s _ ih => exact .head (step_arg hf s) ih

theorem Red.det (h : Red a v) (h' : Red a w) (hv : step v = none) (hw : step w = none) :
    v = w := by
  induction h with
  | refl =>
    cases h' with
    | refl => rfl
    | head s _ => rw [hv] at s; cases s
  | head s _ ih =>
    cases h' with
    | refl => rw [hw] at s; cases s
    | head s' r => rw [s] at s'; cases s'; exact ih r hv

/-! ## The relations of each type -/

abbrev Rel := Tm → Tm → Prop

inductive NatR : Rel
  | zero : Red a zero → Red b zero → NatR a b
  | succ : Red a (succ n) → Red b (succ m) → NatR n m → NatR a b

def baseR : Base → Rel
  | .nat   => NatR
  | .bool  => fun a b => (Red a tt ∧ Red b tt) ∨ (Red a ff ∧ Red b ff)
  | .unit  => fun a b => Red a star ∧ Red b star
  | .empty => fun _ _ => False

inductive WR (RA : Rel) (RB : Tm → Tm → Rel) : Rel
  | sup : Red p (sup a f) → Red q (sup a' f') → RA a a' →
      (∀ b b', RB a a' b b' → WR RA RB (app f b) (app f' b')) → WR RA RB p q

def bindR (RA : Rel) (RB : Tm → Tm → Rel) : Fam → Rel
  | .pi  => fun f g => ∀ a a', RA a a' → RB a a' (app f a) (app g a')
  | .sig => fun p q => RA (fst p) (fst q) ∧ RB (fst p) (fst q) (snd p) (snd q)
  | .w   => WR RA RB

def sumR (RA RB : Rel) : Rel := fun p q =>
  (∃ a a', Red p (inl a) ∧ Red q (inl a') ∧ RA a a') ∨
  (∃ b b', Red p (inr b) ∧ Red q (inr b') ∧ RB b b')

/-- `Id A a b` has an element when `a` and `b` are the same element, otherwise none. -/
def idR (e : Prop) : Rel := fun p q => e ∧ (∃ x, Red p (refl x)) ∧ ∃ y, Red q (refl y)

/-- All elements of `trunc A` count as the same. -/
def truncR (RA : Rel) : Rel := fun p q =>
  (∃ B a, Red p (tr B a) ∧ RA a a) ∧ ∃ B a, Red q (tr B a) ∧ RA a a

/-- `A` and `B` are the same type and have the relation `R`. `uni i r` says that `Type_i` is
included and has the relation `r`. -/
inductive TyEq (uni : Nat → Rel → Prop) : Tm → Tm → Rel → Prop
  | base : Red A (base b) → Red B (base b) → TyEq uni A B (baseR b)
  | univ : Red A (U i) → Red B (U i) → uni i r → TyEq uni A B r
  | bind : Red A (bind k D E) → Red B (bind k D' E') → TyEq uni D D' RA →
      (∀ a a', RA a a' → TyEq uni (E.inst a) (E'.inst a') (RB a a')) →
      TyEq uni A B (bindR RA RB k)
  | sum : Red A (sum D E) → Red B (sum D' E') → TyEq uni D D' RA → TyEq uni E E' RB →
      TyEq uni A B (sumR RA RB)
  | id : Red A (Id D a b) → Red B (Id D' a' b') → TyEq uni D D' RA → RA a a' → RA b b' →
      (RA a b ↔ RA a' b') → TyEq uni A B (idR (RA a b))
  | trunc : Red A (trunc D) → Red B (trunc D') → TyEq uni D D' RA → TyEq uni A B (truncR RA)

/-! ## Which form a type has -/

macro "wrong_head" o:ident h:ident h':ident : tactic => `(tactic|
  (exfalso; rcases $o:ident with o | o
   · have := Red.det o $h rfl rfl; simp at this
   · have := Red.det o $h' rfl rfl; simp at this))

theorem TyEq.inv_base (h : TyEq uni A B R) (o : Red A (.base b) ∨ Red B (.base b)) :
    Red A (.base b) ∧ Red B (.base b) ∧ R = baseR b := by
  cases h with
  | base h h' =>
    rcases o with o | o
    · cases Red.det o h rfl rfl; exact ⟨h, h', rfl⟩
    · cases Red.det o h' rfl rfl; exact ⟨h, h', rfl⟩
  | univ h h' => wrong_head o h h'
  | bind h h' => wrong_head o h h'
  | sum h h' => wrong_head o h h'
  | id h h' => wrong_head o h h'
  | trunc h h' => wrong_head o h h'

theorem TyEq.inv_univ (h : TyEq uni A B R) (o : Red A (U i) ∨ Red B (U i)) :
    Red A (U i) ∧ Red B (U i) ∧ uni i R := by
  cases h with
  | univ h h' u =>
    rcases o with o | o
    · cases Red.det o h rfl rfl; exact ⟨h, h', u⟩
    · cases Red.det o h' rfl rfl; exact ⟨h, h', u⟩
  | base h h' => wrong_head o h h'
  | bind h h' => wrong_head o h h'
  | sum h h' => wrong_head o h h'
  | id h h' => wrong_head o h h'
  | trunc h h' => wrong_head o h h'

theorem TyEq.inv_bind (h : TyEq uni A B R) (o : Red A (.bind k X Y) ∨ Red B (.bind k X Y)) :
    ∃ D E D' E' RA RB, Red A (.bind k D E) ∧ Red B (.bind k D' E') ∧ TyEq uni D D' RA ∧
      (∀ a a', RA a a' → TyEq uni (E.inst a) (E'.inst a') (RB a a')) ∧ R = bindR RA RB k := by
  cases h with
  | bind h h' d e =>
    rcases o with o | o
    · cases Red.det o h rfl rfl; exact ⟨_, _, _, _, _, _, h, h', d, e, rfl⟩
    · cases Red.det o h' rfl rfl; exact ⟨_, _, _, _, _, _, h, h', d, e, rfl⟩
  | base h h' => wrong_head o h h'
  | univ h h' => wrong_head o h h'
  | sum h h' => wrong_head o h h'
  | id h h' => wrong_head o h h'
  | trunc h h' => wrong_head o h h'

theorem TyEq.inv_sum (h : TyEq uni A B R) (o : Red A (.sum X Y) ∨ Red B (.sum X Y)) :
    ∃ D E D' E' RA RB, Red A (.sum D E) ∧ Red B (.sum D' E') ∧ TyEq uni D D' RA ∧
      TyEq uni E E' RB ∧ R = sumR RA RB := by
  cases h with
  | sum h h' d e => exact ⟨_, _, _, _, _, _, h, h', d, e, rfl⟩
  | base h h' => wrong_head o h h'
  | univ h h' => wrong_head o h h'
  | bind h h' => wrong_head o h h'
  | id h h' => wrong_head o h h'
  | trunc h h' => wrong_head o h h'

theorem TyEq.inv_id (h : TyEq uni A B R) (o : Red A (.Id X x y) ∨ Red B (.Id X x y)) :
    ∃ D a b D' a' b' RA, Red A (.Id D a b) ∧ Red B (.Id D' a' b') ∧ TyEq uni D D' RA ∧
      RA a a' ∧ RA b b' ∧ (RA a b ↔ RA a' b') ∧ R = idR (RA a b) := by
  cases h with
  | id h h' d a b e => exact ⟨_, _, _, _, _, _, _, h, h', d, a, b, e, rfl⟩
  | base h h' => wrong_head o h h'
  | univ h h' => wrong_head o h h'
  | bind h h' => wrong_head o h h'
  | sum h h' => wrong_head o h h'
  | trunc h h' => wrong_head o h h'

theorem TyEq.inv_trunc (h : TyEq uni A B R) (o : Red A (.trunc X) ∨ Red B (.trunc X)) :
    ∃ D D' RA, Red A (.trunc D) ∧ Red B (.trunc D') ∧ TyEq uni D D' RA ∧ R = truncR RA := by
  cases h with
  | trunc h h' d => exact ⟨_, _, _, h, h', d, rfl⟩
  | base h h' => wrong_head o h h'
  | univ h h' => wrong_head o h h'
  | bind h h' => wrong_head o h h'
  | sum h h' => wrong_head o h h'
  | id h h' => wrong_head o h h'

/-! ## A type has only one relation -/

theorem WR.mono (e : ∀ a a', RA a a' → RB' a a' = RB a a') (h : WR RA RB p q) :
    WR RA RB' p q := by
  induction h with
  | sup hp hq ha _ ih => exact .sup hp hq ha fun b b' hb => ih b b' (e _ _ ha ▸ hb)

theorem bindR_congr (e : ∀ a a', RA a a' → RB a a' = RB' a a') :
    bindR RA RB k = bindR RA RB' k := by
  funext p q
  cases k with
  | pi => exact propext ⟨fun h a a' ha => e a a' ha ▸ h a a' ha,
      fun h a a' ha => (e a a' ha).symm ▸ h a a' ha⟩
  | sig => exact propext ⟨fun h => ⟨h.1, e _ _ h.1 ▸ h.2⟩, fun h => ⟨h.1, (e _ _ h.1).symm ▸ h.2⟩⟩
  | w => exact propext ⟨.mono fun a a' h => (e a a' h).symm, .mono e⟩

/-- What the model requires of a relation. `exp` says that a term is the same element as
what it evaluates to. -/
structure Per (R : Rel) : Prop where
  symm : R a b → R b a
  trans : R a b → R b c → R a c
  exp : step a' = some a → R a b → R a' b

theorem Per.left (P : Per R) (h : R a b) : R a a := P.trans h (P.symm h)
theorem Per.right (P : Per R) (h : R a b) : R b b := P.trans (P.symm h) h

theorem Per.red (P : Per R) (h : Red a' a) (r : R a b) : R a' b := by
  induction h with
  | refl => exact r
  | head s _ ih => exact P.exp s (ih r)

structure Good (uni : Nat → Rel → Prop) : Prop where
  per : uni i r → Per r
  uniq : uni i r → uni i r' → r = r'

theorem TyEq.uniq (G : Good uni) (h : TyEq uni A B R) :
    (∀ C S, TyEq uni A C S → R = S) ∧ (∀ C S, TyEq uni C B S → R = S) := by
  induction h with
  | base h h' =>
    exact ⟨fun C S k => (k.inv_base (.inl h)).2.2.symm, fun C S k => (k.inv_base (.inr h')).2.2.symm⟩
  | univ h h' u =>
    exact ⟨fun C S k => G.uniq u (k.inv_univ (.inl h)).2.2,
      fun C S k => G.uniq u (k.inv_univ (.inr h')).2.2⟩
  | bind h h' d e ihd ihe =>
    constructor
    · intro C S k
      obtain ⟨_, _, _, _, _, _, k1, k2, kd, ke, rfl⟩ := k.inv_bind (.inl h)
      cases Red.det h k1 rfl rfl
      cases ihd.1 _ _ kd
      exact bindR_congr fun a a' ha => (ihe a a' ha).1 _ _ (ke a a' ha)
    · intro C S k
      obtain ⟨_, _, _, _, _, _, k1, k2, kd, ke, rfl⟩ := k.inv_bind (.inr h')
      cases Red.det h' k2 rfl rfl
      cases ihd.2 _ _ kd
      exact bindR_congr fun a a' ha => (ihe a a' ha).2 _ _ (ke a a' ha)
  | sum h h' d e ihd ihe =>
    constructor
    · intro C S k
      obtain ⟨_, _, _, _, _, _, k1, k2, kd, ke, rfl⟩ := k.inv_sum (.inl h)
      cases Red.det h k1 rfl rfl
      rw [ihd.1 _ _ kd, ihe.1 _ _ ke]
    · intro C S k
      obtain ⟨_, _, _, _, _, _, k1, k2, kd, ke, rfl⟩ := k.inv_sum (.inr h')
      cases Red.det h' k2 rfl rfl
      rw [ihd.2 _ _ kd, ihe.2 _ _ ke]
  | id h h' d a b e ihd =>
    constructor
    · intro C S k
      obtain ⟨_, _, _, _, _, _, _, k1, k2, kd, _, _, e', rfl⟩ := k.inv_id (.inl h)
      cases Red.det h k1 rfl rfl
      rw [ihd.1 _ _ kd]
    · intro C S k
      obtain ⟨_, _, _, _, _, _, _, k1, k2, kd, _, _, e', rfl⟩ := k.inv_id (.inr h')
      cases Red.det h' k2 rfl rfl
      cases ihd.2 _ _ kd
      rw [propext e, propext e']
  | trunc h h' d ihd =>
    constructor
    · intro C S k
      obtain ⟨_, _, _, k1, k2, kd, rfl⟩ := k.inv_trunc (.inl h)
      cases Red.det h k1 rfl rfl
      rw [ihd.1 _ _ kd]
    · intro C S k
      obtain ⟨_, _, _, k1, k2, kd, rfl⟩ := k.inv_trunc (.inr h')
      cases Red.det h' k2 rfl rfl
      rw [ihd.2 _ _ kd]

/-! ## The relations are partial equivalence relations -/

theorem baseR_per : ∀ b, Per (baseR b)
  | .nat => {
      symm := fun h => by
        induction h with
        | zero h h' => exact .zero h' h
        | succ h h' _ ih => exact .succ h' h ih
      trans := fun {a b c} h => by
        induction h generalizing c with
        | zero h h' =>
          intro k
          cases k with
          | zero k k' => exact .zero h k'
          | succ k k' => cases Red.det h' k rfl rfl
        | succ h h' _ ih =>
          intro k
          cases k with
          | zero k k' => cases Red.det h' k rfl rfl
          | succ k k' r => cases Red.det h' k rfl rfl; exact .succ h k' (ih r)
      exp := fun s h => by
        cases h with
        | zero h h' => exact .zero (.head s h) h'
        | succ h h' r => exact .succ (.head s h) h' r }
  | .bool => {
      symm := fun h => h.imp And.symm And.symm
      trans := fun h k => by
        rcases h with h | h <;> rcases k with k | k
        · exact .inl ⟨h.1, k.2⟩
        · cases Red.det h.2 k.1 rfl rfl
        · cases Red.det h.2 k.1 rfl rfl
        · exact .inr ⟨h.1, k.2⟩
      exp := fun s h => h.imp (fun h => ⟨.head s h.1, h.2⟩) (fun h => ⟨.head s h.1, h.2⟩) }
  | .unit => ⟨And.symm, fun h k => ⟨h.1, k.2⟩, fun s h => ⟨.head s h.1, h.2⟩⟩
  | .empty => ⟨False.elim, fun h _ => h, fun _ h => h⟩

theorem sumR_per (PA : Per RA) (PB : Per RB) : Per (sumR RA RB) where
  symm := by
    rintro p q (⟨a, a', h, h', r⟩ | ⟨a, a', h, h', r⟩)
    · exact .inl ⟨_, _, h', h, PA.symm r⟩
    · exact .inr ⟨_, _, h', h, PB.symm r⟩
  trans := by
    rintro p q s (⟨a, a', h, h', r⟩ | ⟨a, a', h, h', r⟩) (⟨b, b', k, k', t⟩ | ⟨b, b', k, k', t⟩)
    · cases Red.det h' k rfl rfl; exact .inl ⟨_, _, h, k', PA.trans r t⟩
    · cases Red.det h' k rfl rfl
    · cases Red.det h' k rfl rfl
    · cases Red.det h' k rfl rfl; exact .inr ⟨_, _, h, k', PB.trans r t⟩
  exp := by
    rintro a' a b s (⟨a, a', h, h', r⟩ | ⟨a, a', h, h', r⟩)
    · exact .inl ⟨_, _, .head s h, h', r⟩
    · exact .inr ⟨_, _, .head s h, h', r⟩

theorem idR_per : Per (idR e) where
  symm h := ⟨h.1, h.2.2, h.2.1⟩
  trans h k := ⟨h.1, h.2.1, k.2.2⟩
  exp s h := ⟨h.1, h.2.1.imp fun _ => .head s, h.2.2⟩

theorem truncR_per : Per (truncR RA) where
  symm := And.symm
  trans h k := ⟨h.1, k.2⟩
  exp := fun s ⟨⟨B, a, h, r⟩, k⟩ => ⟨⟨B, a, .head s h, r⟩, k⟩

section
variable {RA : Rel} {RB : Tm → Tm → Rel} (PA : Per RA)
  (PB : ∀ a a', RA a a' → Per (RB a a'))
  (L : ∀ a b c, RA a b → RA a c → RB a b = RB a c)
  (R : ∀ a b c, RA a c → RA b c → RB a c = RB b c)

include PA L R in
theorem flip_fam (h : RA a b) : RB b a = RB a b :=
  (R b a a (PA.symm h) (PA.left h)).trans (L a a b (PA.left h) h)

include PA PB L R in
theorem bindR_per : ∀ k, Per (bindR RA RB k)
  | .pi => {
      symm := fun h a a' ha => by
        rw [← flip_fam PA L R ha]
        have ha' := PA.symm ha
        rw [flip_fam PA L R ha, ← flip_fam PA L R ha]
        exact (PB _ _ ha').symm (h a' a ha')
      trans := fun h k a a' ha => by
        have h1 := h a a' ha
        have h2 := k a' a' (PA.right ha)
        rw [← R a a' a' ha (PA.right ha)] at h2
        exact (PB _ _ ha).trans h1 h2
      exp := fun s h a a' ha => (PB _ _ ha).exp (step_app s) (h a a' ha) }
  | .sig => {
      symm := fun h => by
        have h1 := PA.symm h.1
        refine ⟨h1, ?_⟩
        rw [flip_fam PA L R h.1]
        exact (PB _ _ h.1).symm h.2
      trans := fun h k => by
        have h1 := PA.trans h.1 k.1
        refine ⟨h1, (PB _ _ h1).trans (L _ _ _ h1 h.1 ▸ h.2) (R _ _ _ h1 k.1 ▸ k.2)⟩
      exp := fun s h => by
        have h1 := PA.exp (step_arg rfl s) h.1
        refine ⟨h1, (PB _ _ h1).exp (step_arg rfl s) ?_⟩
        rw [R _ _ _ h1 h.1]; exact h.2 }
  | .w => {
      symm := fun h => by
        induction h with
        | sup hp hq ha _ ih =>
          refine .sup hq hp (PA.symm ha) fun b b' hb => ih b' b ?_
          rw [flip_fam PA L R ha] at hb
          exact (PB _ _ ha).symm hb
      trans := fun {a b c} h => by
        induction h generalizing c with
        | sup hp hq ha _ ih =>
          intro k
          cases k with
          | sup kp kq ka kr =>
            cases Red.det hq kp rfl rfl
            have hc := PA.trans ha ka
            refine .sup hp kq hc fun b b' hb => ih b b' ?_ (kr b' b' ?_)
            · rw [L _ _ _ ha hc]; exact hb
            · rw [← R _ _ _ hc ka]; exact (PB _ _ hc).right hb
      exp := fun s h => by
        cases h with
        | sup hp hq ha hr => exact .sup (.head s hp) hq ha hr }

end

/-- Everything about a type at once: symmetry, transitivity, and that the relation is a PER. -/
theorem TyEq.per (G : Good uni) (h : TyEq uni A B R) :
    TyEq uni B A R ∧ Per R ∧ ∀ C S, TyEq uni B C S → TyEq uni A C R := by
  induction h with
  | base h h' =>
    exact ⟨.base h' h, baseR_per _, fun C S k => .base h (k.inv_base (.inl h')).2.1⟩
  | univ h h' u =>
    exact ⟨.univ h' h u, G.per u, fun C S k => .univ h (k.inv_univ (.inl h')).2.1 u⟩
  | @bind A k D E B D' E' RA RB h h' d e ihd ihe =>
    have PA := ihd.2.1
    have PB := fun a a' ha => (ihe a a' ha).2.1
    have L : ∀ a b c, RA a b → RA a c → RB a b = RB a c := fun a b c h k =>
      ((e a b h).uniq G).1 _ _ (e a c k)
    have R : ∀ a b c, RA a c → RA b c → RB a c = RB b c := fun a b c h k =>
      ((e a c h).uniq G).2 _ _ (e b c k)
    refine ⟨.bind h' h ihd.1 fun a a' ha => ?_, bindR_per PA PB L R k, fun C S t => ?_⟩
    · rw [← flip_fam PA L R ha]; exact (ihe a' a (PA.symm ha)).1
    · obtain ⟨_, _, _, _, RA', RB', k1, k2, kd, ke, rfl⟩ := t.inv_bind (.inl h')
      cases Red.det h' k1 rfl rfl
      refine .bind h k2 (ihd.2.2 _ _ kd) fun a a' ha => (ihe a a' ha).2.2 _ _ (ke a' a' ?_)
      rw [← (ihd.1.uniq G).1 _ _ kd]; exact PA.right ha
  | sum h h' d e ihd ihe =>
    refine ⟨.sum h' h ihd.1 ihe.1, sumR_per ihd.2.1 ihe.2.1, fun C S t => ?_⟩
    obtain ⟨_, _, _, _, _, _, k1, k2, kd, ke, rfl⟩ := t.inv_sum (.inl h')
    cases Red.det h' k1 rfl rfl
    exact .sum h k2 (ihd.2.2 _ _ kd) (ihe.2.2 _ _ ke)
  | @id A D a b B D' a' b' RA h h' d ha hb e ihd =>
    have PA := ihd.2.1
    refine ⟨?_, idR_per, fun C S t => ?_⟩
    · rw [propext e]; exact .id h' h ihd.1 (PA.symm ha) (PA.symm hb) e.symm
    · obtain ⟨_, _, _, _, _, _, _, k1, k2, kd, ka, kb, e', rfl⟩ := t.inv_id (.inl h')
      cases Red.det h' k1 rfl rfl
      cases (ihd.1.uniq G).1 _ _ kd
      exact .id h k2 (ihd.2.2 _ _ kd) (PA.trans ha ka) (PA.trans hb kb) (e.trans e')
  | trunc h h' d ihd =>
    refine ⟨.trunc h' h ihd.1, truncR_per, fun C S t => ?_⟩
    obtain ⟨_, _, _, k1, k2, kd, rfl⟩ := t.inv_trunc (.inl h')
    cases Red.det h' k1 rfl rfl
    exact .trunc h k2 (ihd.2.2 _ _ kd)

theorem TyEq.exp (s : step A' = some A) (h : TyEq uni A B R) : TyEq uni A' B R := by
  cases h with
  | base h h' => exact .base (.head s h) h'
  | univ h h' u => exact .univ (.head s h) h' u
  | bind h h' d e => exact .bind (.head s h) h' d e
  | sum h h' d e => exact .sum (.head s h) h' d e
  | id h h' d a b e => exact .id (.head s h) h' d a b e
  | trunc h h' d => exact .trunc (.head s h) h' d

theorem TyEq.mono (m : ∀ i r, uni i r → uni' i r) (h : TyEq uni A B R) : TyEq uni' A B R := by
  induction h with
  | base h h' => exact .base h h'
  | univ h h' u => exact .univ h h' (m _ _ u)
  | bind h h' _ _ d e => exact .bind h h' d e
  | sum h h' _ _ d e => exact .sum h h' d e
  | id h h' _ a b e d => exact .id h h' d a b e
  | trunc h h' _ d => exact .trunc h h' d

/-! ## The universes -/

/-- The universes below level `n`. -/
def Lev : Nat → Nat → Rel → Prop
  | 0     => fun _ _ => False
  | n + 1 => fun i r => Lev n i r ∨ (i = n ∧ r = fun A B => ∃ R, TyEq (Lev n) A B R)

/-- The relation of `Type_n`: the same type at level `n`. -/
def UR (n : Nat) : Rel := fun A B => ∃ R, TyEq (Lev n) A B R

/-- All universes at once. -/
def All (i : Nat) (r : Rel) : Prop := r = UR i

theorem lev_iff : ∀ {n i r}, Lev n i r ↔ i < n ∧ r = UR i
  | 0, i, r => by simp [Lev]
  | n + 1, i, r => by
    show (Lev n i r ∨ _) ↔ _
    rw [lev_iff (n := n)]
    constructor
    · rintro (⟨h, e⟩ | ⟨rfl, e⟩)
      · exact ⟨by omega, e⟩
      · exact ⟨by omega, e⟩
    · rintro ⟨h, e⟩
      by_cases hi : i = n
      · subst hi; exact .inr ⟨rfl, e⟩
      · exact .inl ⟨by omega, e⟩

theorem lev_mono (h : n ≤ m) : ∀ i r, Lev n i r → Lev m i r := fun _ _ k =>
  have := lev_iff.mp k
  lev_iff.mpr ⟨by omega, this.2⟩

theorem lev_all : ∀ i r, Lev n i r → All i r := fun _ _ k => (lev_iff.mp k).2

theorem ur_per (G : Good (Lev n)) : Per (UR n) where
  symm := fun ⟨R, h⟩ => ⟨R, (h.per G).1⟩
  trans := fun ⟨R, h⟩ ⟨_, k⟩ => ⟨R, (h.per G).2.2 _ _ k⟩
  exp := fun s ⟨R, h⟩ => ⟨R, h.exp s⟩

theorem lev_good : ∀ n, Good (Lev n)
  | 0 => ⟨fun h => h.elim, fun h => h.elim⟩
  | n + 1 => by
    refine ⟨fun h => ?_, fun h k => (lev_iff.mp h).2.trans (lev_iff.mp k).2.symm⟩
    rcases h with h | ⟨_, rfl⟩
    · exact (lev_good n).per h
    · exact ur_per (lev_good n)

theorem all_good : Good All :=
  ⟨fun h => h ▸ ur_per (lev_good _), fun h k => h.trans k.symm⟩

/-! ## Types and elements in the model -/

/-- `A` and `B` are the same type. -/
def T (A B : Tm) : Prop := ∃ R, TyEq All A B R

/-- `a` and `b` are the same element of the type `A`, which is the same type as `B`. -/
def El (A B : Tm) : Rel := fun a b => ∃ R, TyEq All A B R ∧ R a b

theorem El_eq (h : TyEq All A B R) : El A B = R := by
  funext a b
  exact propext ⟨fun ⟨S, k, r⟩ => (h.uniq all_good).1 _ _ k ▸ r, fun r => ⟨R, h, r⟩⟩

theorem T.symm : T A B → T B A := fun ⟨R, h⟩ => ⟨R, (h.per all_good).1⟩
theorem T.trans : T A B → T B C → T A C := fun ⟨R, h⟩ ⟨_, k⟩ => ⟨R, (h.per all_good).2.2 _ _ k⟩
theorem T.per : T A B → Per (El A B) := fun ⟨_, h⟩ => El_eq h ▸ (h.per all_good).2.1

theorem El.ty : El A B a b → T A B := fun ⟨R, h, _⟩ => ⟨R, h⟩

theorem El.castr (h : El A B a b) : T A C → El A C a b := fun ⟨S, k⟩ => by
  obtain ⟨R, h, r⟩ := h
  cases (h.uniq all_good).1 _ _ k
  exact ⟨_, k, r⟩

theorem El.castl (h : El A B a b) : T C B → El C B a b := fun ⟨S, k⟩ => by
  obtain ⟨R, h, r⟩ := h
  cases (h.uniq all_good).2 _ _ k
  exact ⟨_, k, r⟩

theorem El.cast (h : El A B a b) (k : T A B') (k' : T A' B') : El A' B' a b :=
  (h.castr k).castl k'

/-- Turn everything around. -/
theorem El.flip (h : El A B a b) : El B A b a := by
  obtain ⟨R, h, r⟩ := h
  exact ⟨R, (h.per all_good).1, (h.per all_good).2.1.symm r⟩

theorem El.trans (h : El A B a b) (k : El B C b c) : El A C a c := by
  have h' := h.castr (h.ty.trans k.ty)
  have k' := k.castl (h.ty.trans k.ty)
  exact h'.ty.per.trans h' k'

theorem El.then (h : El A B a b) (k : El A B b c) : El A B a c := h.ty.per.trans h k
theorem El.left (h : El A B a b) : El A B a a := h.ty.per.left h
theorem El.right (h : El A B a b) : El A B b b := h.ty.per.right h
theorem El.back (h : El A B a b) : El A B b a := h.ty.per.symm h

theorem El.redl (h : El A B a b) (r : Red a' a) : El A B a' b := h.ty.per.red r h
theorem El.redr (h : El A B a b) (r : Red b' b) : El A B a b' := (h.back.redl r).back
theorem El.red (h : El A B a b) (r : Red a' a) (r' : Red b' b) : El A B a' b' :=
  (h.redl r).redr r'

/-! ### Type formation, at each level -/

section
variable {uni : Nat → Rel → Prop} (m : ∀ i r, uni i r → All i r)
include m

theorem mk_bind (h : ∃ R, TyEq uni D D' R)
    (k : ∀ a a', El D D' a a' → ∃ R, TyEq uni (E.inst a) (E'.inst a') R) :
    ∃ R, TyEq uni (.bind k' D E) (.bind k' D' E') R := by
  obtain ⟨RA, h⟩ := h
  refine ⟨_, .bind (RB := fun a a' => El (E.inst a) (E'.inst a')) .refl .refl h fun a a' ha => ?_⟩
  obtain ⟨R, k⟩ := k a a' (El_eq (h.mono m) ▸ ha)
  exact El_eq (k.mono m) ▸ k

theorem mk_id (h : ∃ R, TyEq uni D D' R) (ha : El D D' a a') (hb : El D D' b b') :
    ∃ R, TyEq uni (.Id D a b) (.Id D' a' b') R := by
  obtain ⟨RA, h⟩ := h
  have e := El_eq (h.mono m)
  exact ⟨_, .id .refl .refl h (e ▸ ha) (e ▸ hb)
    (e ▸ ⟨fun k => (ha.back.then k).then hb, fun k => (ha.then k).then hb.back⟩)⟩

omit m in
theorem mk_sum : (∃ R, TyEq uni D D' R) → (∃ R, TyEq uni E E' R) →
    ∃ R, TyEq uni (.sum D E) (.sum D' E') R :=
  fun ⟨_, h⟩ ⟨_, k⟩ => ⟨_, .sum .refl .refl h k⟩

omit m in
theorem mk_trunc : (∃ R, TyEq uni D D' R) → ∃ R, TyEq uni (.trunc D) (.trunc D') R :=
  fun ⟨_, h⟩ => ⟨_, .trunc .refl .refl h⟩

end

theorem UR.mono (h : i ≤ j) : UR i A B → UR j A B := fun ⟨R, k⟩ => ⟨R, k.mono (lev_mono h)⟩
theorem UR.ty : UR i A B → T A B := fun ⟨R, k⟩ => ⟨R, k.mono lev_all⟩

/-! ### What the elements of each type are -/

theorem El_base : El (.base b) (.base b) = baseR b := El_eq (.base .refl .refl)
theorem El_U : El (.U i) (.U i) = UR i := El_eq (.univ .refl .refl rfl)

theorem bind_inv (h : T (.bind k D E) (.bind k D' E')) :
    T D D' ∧ (∀ a a', El D D' a a' → T (E.inst a) (E'.inst a')) ∧
      El (.bind k D E) (.bind k D' E') = bindR (El D D') (fun a a' => El (E.inst a) (E'.inst a')) k := by
  obtain ⟨R, h⟩ := h
  have e := El_eq h
  obtain ⟨_, _, _, _, RA, RB, h1, h2, d, f, rfl⟩ := h.inv_bind (.inl .refl)
  cases Red.det h1 .refl rfl rfl
  cases Red.det h2 .refl rfl rfl
  rw [e, El_eq d]
  exact ⟨⟨_, d⟩, fun a a' ha => ⟨_, f a a' ha⟩, bindR_congr fun a a' ha => (El_eq (f a a' ha)).symm⟩

theorem El_sum (h : T D D') (k : T E E') :
    El (.sum D E) (.sum D' E') = sumR (El D D') (El E E') := by
  obtain ⟨_, h⟩ := h
  obtain ⟨_, k⟩ := k
  rw [El_eq h, El_eq k]
  exact El_eq (.sum .refl .refl h k)

theorem sum_inv (h : T (.sum D E) (.sum D' E')) : T D D' ∧ T E E' := by
  obtain ⟨R, h⟩ := h
  obtain ⟨_, _, _, _, RA, RB, h1, h2, d, e, rfl⟩ := h.inv_sum (.inl .refl)
  cases Red.det h1 .refl rfl rfl
  cases Red.det h2 .refl rfl rfl
  exact ⟨⟨_, d⟩, ⟨_, e⟩⟩

theorem El_id (ha : El D D' a a') (hb : El D D' b b') :
    El (.Id D a b) (.Id D' a' b') = idR (El D D' a b) := by
  obtain ⟨RA, h⟩ := ha.ty
  have e := El_eq h
  rw [e] at ha hb ⊢
  have P := (h.per all_good).2.1
  exact El_eq (.id .refl .refl h ha hb
    ⟨fun k => P.trans (P.trans (P.symm ha) k) hb, fun k => P.trans (P.trans ha k) (P.symm hb)⟩)

theorem id_inv (h : T (.Id D a b) (.Id D' a' b')) : El D D' a a' ∧ El D D' b b' := by
  obtain ⟨R, h⟩ := h
  obtain ⟨_, _, _, _, _, _, RA, h1, h2, d, ha, hb, _, rfl⟩ := h.inv_id (.inl .refl)
  cases Red.det h1 .refl rfl rfl
  cases Red.det h2 .refl rfl rfl
  exact ⟨⟨_, d, ha⟩, ⟨_, d, hb⟩⟩

theorem El.id_inv (h : El (.Id D a b) (.Id D' a' b') p q) :
    El D D' a b ∧ (∃ x, Red p (.refl x)) ∧ ∃ y, Red q (.refl y) := by
  have ⟨ha, hb⟩ := Lcore.id_inv h.ty
  rw [El_id ha hb] at h
  exact h

theorem El_trunc (h : T D D') : El (.trunc D) (.trunc D') = truncR (El D D') := by
  obtain ⟨_, h⟩ := h
  rw [El_eq h]
  exact El_eq (.trunc .refl .refl h)

theorem trunc_inv (h : T (.trunc D) (.trunc D')) : T D D' := by
  obtain ⟨R, h⟩ := h
  obtain ⟨_, _, RA, h1, h2, d, rfl⟩ := h.inv_trunc (.inl .refl)
  cases Red.det h1 .refl rfl rfl
  cases Red.det h2 .refl rfl rfl
  exact ⟨_, d⟩

end Proof.Lcore
