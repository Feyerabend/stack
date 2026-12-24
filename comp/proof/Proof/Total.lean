import Proof.CEK
import Proof.Checker

/-!
# Functions that always terminate

`total e` accepts a function if every call it makes is to a function already accepted, or to
itself with a part of one of its own arguments. `total_ok` says that such a function gives a
value for every argument.

`Tot t v` is what is proved, by recursion on the type: a function is total if it gives a total
value for every total argument. For data there is nothing to say, because a value is already
computed. So a function hidden inside a datatype may be anything, and `Info` keeps track of
which variables are known to be total.
-/

namespace Proof.Lark.Checker

variable [Decls]

/-- `e` computes to the value `v`. -/
def Ev (e v : Expr [] t) : Prop := IsVal v ∧ Reach e v

theorem Ev.val {v : Expr [] t} (h : IsVal v) : Ev v v := ⟨h, .refl⟩

theorem Ev.step {e e' v : Expr [] t} (s : Step e e') (h : Ev e' v) : Ev e v := ⟨h.1, .step s h.2⟩

theorem Ev.unique {e v w : Expr [] t} (h : Ev e v) (h' : Ev e w) : v = w :=
  h.2.unique h.1 h'.2 h'.1

/-- What `e` computes to, the next step also computes to. -/
theorem Ev.after {e e' v : Expr [] t} (s : Step e e') : Ev e v → Ev e' v := by
  rintro ⟨hv, _, h⟩
  cases h with
  | refl => exact (hv.no_step s).elim
  | cons s' h => cases s.det s'; exact ⟨hv, _, h⟩

namespace Ev

theorem app {f v : Expr [] (.fn a b)} {x y : Expr [] a} {w : Expr [] b}
    (hf : Ev f v) (hx : Ev x y) (h : Ev (.app v y) w) : Ev (.app f x) w :=
  ⟨h.1, (hf.2.within (C := (.app · x)) .app₁).trans <|
    (hx.2.within (C := .app v) (.app₂ hf.1)).trans h.2⟩

theorem letE {e v : Expr [] a} {b : Expr [a] t} (he : Ev e v) (h : Ev (b.inst v) w) :
    Ev (.letE e b) w :=
  ⟨h.1, (he.2.within (C := (.letE · b)) .letE).trans (.step (.letV he.1) h.2)⟩

theorem ite {c : Expr [] .bool} {x y : Expr [] t} {b : Bool} (hc : Ev c (.litBool b))
    (h : Ev (if b then x else y) w) : Ev (.ite c x y) w := by
  refine ⟨h.1, (hc.2.within (C := (.ite · x y)) .ite).trans ?_⟩
  cases b
  · exact .step .iteF h.2
  · exact .step .iteT h.2

theorem prim {p : Prim a b} {x v : Expr [] a} (h : Ev x v) : Ev (.prim p x) (p.eval v) :=
  ⟨p.eval_isVal v, (h.2.within (C := .prim p) .prim).trans (.step (.primV h.1) .refl)⟩

theorem arith {f : Int → Int → Int} {x y : Expr [] .int} (hx : Ev x (.litInt m))
    (hy : Ev y (.litInt n)) : Ev (.arith f x y) (.litInt (f m n)) :=
  ⟨.int, (hx.2.within (C := (.arith f · y)) .arith₁).trans <|
    (hy.2.within (C := .arith f _) (.arith₂ .int)).trans (.step .arithV .refl)⟩

theorem cmp {f : Int → Int → Bool} {x y : Expr [] .int} (hx : Ev x (.litInt m))
    (hy : Ev y (.litInt n)) : Ev (.cmp f x y) (.litBool (f m n)) :=
  ⟨.bool, (hx.2.within (C := (.cmp f · y)) .cmp₁).trans <|
    (hy.2.within (C := .cmp f _) (.cmp₂ .int)).trans (.step .cmpV .refl)⟩

theorem pair {x v : Expr [] a} {y w : Expr [] b} (hx : Ev x v) (hy : Ev y w) :
    Ev (.pair x y) (.pair v w) :=
  ⟨.pair hx.1 hy.1, (hx.2.within (C := (.pair · y)) .pair₁).trans
    (hy.2.within (C := .pair v) (.pair₂ hx.1))⟩

theorem inl {x v : Expr [] a} (h : Ev x v) : Ev (.inl (b := b) x) (.inl v) :=
  ⟨.inl h.1, h.2.within .inl⟩

theorem inr {x v : Expr [] b} (h : Ev x v) : Ev (.inr (a := a) x) (.inr v) :=
  ⟨.inr h.1, h.2.within .inr⟩

theorem con {x v : Expr [] (Decls.body d)} (h : Ev x v) : Ev (.con x) (.con v) :=
  ⟨.con h.1, h.2.within .con⟩

theorem split {e : Expr [] (.prod a b)} {k : Expr [b, a] t} (he : Ev e (.pair x y))
    (h : Ev (k.inst₂ y x) w) : Ev (.split e k) w := by
  obtain ⟨⟨hx, hy⟩, hr⟩ := he
  exact ⟨h.1, (hr.within (C := (.split · k)) .split).trans (.step (.splitV ‹_› ‹_›) h.2)⟩

theorem caseL {e : Expr [] (.sum a b)} {l : Expr [a] t} {r : Expr [b] t} (he : Ev e (.inl x))
    (h : Ev (l.inst x) w) : Ev (.case e l r) w := by
  obtain ⟨⟨hx⟩, hr⟩ := he
  exact ⟨h.1, (hr.within (C := (.case · l r)) .case).trans (.step (.caseL ‹_›) h.2)⟩

theorem caseR {e : Expr [] (.sum a b)} {l : Expr [a] t} {r : Expr [b] t} (he : Ev e (.inr x))
    (h : Ev (r.inst x) w) : Ev (.case e l r) w := by
  obtain ⟨⟨hx⟩, hr⟩ := he
  exact ⟨h.1, (hr.within (C := (.case · l r)) .case).trans (.step (.caseR ‹_›) h.2)⟩

theorem «open» {e : Expr [] (.data d)} {b : Expr [Decls.body d] t} (he : Ev e (.con x))
    (h : Ev (b.inst x) w) : Ev (.open e b) w := by
  obtain ⟨⟨hx⟩, hr⟩ := he
  exact ⟨h.1, (hr.within (C := (.open · b)) .open).trans (.step (.openV ‹_›) h.2)⟩

end Ev

/-! ## Total values -/

/-- `v` gives a total value for every total argument. -/
def Tot : (t : Ty) → Expr [] t → Prop
  | .fn a b, v => ∀ x, IsVal x → Tot a x → ∃ w, Ev (.app v x) w ∧ Tot b w
  | _,       _ => True

/-- After `k` more arguments comes one that has to be smaller than `N`. -/
def Rec : Nat → Nat → (t : Ty) → Expr [] t → Prop
  | 0,     N, .fn a b, v =>
      ∀ x, IsVal x → Tot a x → x.size < N → ∃ w, Ev (.app v x) w ∧ Tot b w
  | k + 1, N, .fn a b, v =>
      ∀ x, IsVal x → Tot a x → ∃ w, Ev (.app v x) w ∧ Rec k N b w
  | _,     _, _,       _ => True

/-- A value of this type is not itself a function. -/
def _root_.Proof.Lark.Ty.plain : Ty → Bool
  | .fn _ _ => false
  | _       => true

theorem Tot.plain (h : t.plain = true) (v : Expr [] t) : Tot t v := by
  cases t <;> first | trivial | cases h

/-- What is known about the value of a variable. -/
inductive Info
  | any
  | total
  /-- At most as large as the argument the recursion is on. -/
  | le
  /-- Smaller than that argument. -/
  | lt
  /-- The function being defined, after which `k` arguments remain before the smaller one. -/
  | self (k : Nat)
  deriving DecidableEq

def Info.Ok (N : Nat) (v : Expr [] t) : Info → Prop
  | .any    => True
  | .total  => Tot t v
  | .le     => v.size ≤ N
  | .lt     => v.size < N
  | .self k => Rec k N t v

/-- The information says that the value is total. -/
def Info.tot (t : Ty) (i : Info) : Bool := t.plain || i == .total

theorem Info.tot_ok {i : Info} {v : Expr [] t} (h : i.tot t = true) (hi : i.Ok N v) : Tot t v := by
  simp only [Info.tot, Bool.or_eq_true, beq_iff_eq] at h
  rcases h with h | rfl
  · exact .plain h v
  · exact hi

/-- What is known about a part. -/
def Info.part : Info → Info
  | .le | .lt => .lt
  | _         => .any

theorem Info.part_ok {i : Info} {v : Expr [] t} {w : Expr [] s} (hi : i.Ok N v)
    (h : w.size < v.size) : i.part.Ok N w := by
  cases i <;> simp only [Info.part, Info.Ok] at * <;> omega

abbrev Infos (g : Ctx) := ∀ t, Var g t → Info

def Infos.cons (i : Info) (I : Infos g) : Infos (s :: g)
  | _, .here    => i
  | _, .there v => I _ v

/-- What is known about the value of `e`, if it is certain that there is one. -/
def tot : {g : Ctx} → {t : Ty} → Infos g → A g t → Option Info
  | _, _, _, .litInt _ | _, _, _, .litFlt | _, _, _, .litBool _ | _, _, _, .litStr _
  | _, _, _, .unit => some .any
  | _, _, I, .var v => some (I _ v)
  | _, _, I, .lam (b := b) e => match tot (I.cons .total) e with
    | some i => if i.tot b then some .total else none
    | none   => none
  | _, _, _, .recfn _ => none
  | _, _, I, .app (a := a) f x => match tot I f, tot I x with
    | some .total,          some i => if i.tot a then some .total else none
    | some (.self 0),       some i => if i.tot a && i == .lt then some .total else none
    | some (.self (k + 1)), some i => if i.tot a then some (.self k) else none
    | _,                    _      => none
  | _, _, I, .letE e b => match tot I e with
    | some i => tot (I.cons i) b
    | none   => none
  | _, _, I, .ite c x y => match tot I c, tot I x, tot I y with
    | some _, some i, some j => some (if i = j then i else .any)
    | _,      _,      _      => none
  | _, _, I, .prim _ x => (tot I x).map fun _ => .any
  | _, _, I, .arith _ x y | _, _, I, .cmp _ x y | _, _, I, .pair x y =>
    match tot I x, tot I y with
    | some _, some _ => some .any
    | _,      _      => none
  | _, _, I, .inl x | _, _, I, .inr x | _, _, I, .con x => (tot I x).map fun _ => .any
  | _, _, I, .split e b => match tot I e with
    | some i => tot ((I.cons i.part).cons i.part) b
    | none   => none
  | _, _, I, .case e x y => match tot I e with
    | some i => match tot (I.cons i.part) x, tot (I.cons i.part) y with
      | some i, some j => some (if i = j then i else .any)
      | _,      _      => none
    | none   => none
  | _, _, I, .open e b => match tot I e with
    | some i => tot (I.cons i.part) b
    | none   => none
  | _, _, I, .ann e _ | _, _, I, .at e _ => tot I e

/-- The variables have values, about which `I` is right. -/
def Infos.Ok (N : Nat) (I : Infos g) (γ : Subst g []) : Prop :=
  ∀ t v, IsVal (γ t v) ∧ (I t v).Ok N (γ t v)

theorem Infos.Ok.cons {I : Infos g} {γ : Subst g []} (h : I.Ok N γ) {v : Expr [] s} {i : Info}
    (hv : IsVal v) (hi : i.Ok N v) : (I.cons i).Ok N (γ.cons v) := by
  intro t x
  cases x with
  | here => exact ⟨hv, hi⟩
  | there x => exact h _ x

theorem Info.join_ok {i j : Info} {v : Expr [] t} (h : i.Ok N v ∨ j.Ok N v) :
    (if i = j then i else Info.any).Ok N v := by
  split
  · next e => subst e; exact h.elim id id
  · trivial

theorem tot_ok : ∀ {g : Ctx} {t : Ty} (e : A g t) {I : Infos g} {γ : Subst g []} {i : Info},
    I.Ok N γ → tot I e = some i → ∃ v, Ev (e.erase.subst γ) v ∧ i.Ok N v := by
  intro g t e
  induction e with
  | litInt n => intro _ _ _ _ h; cases h; exact ⟨_, .val .int, trivial⟩
  | litFlt => intro _ _ _ _ h; cases h; exact ⟨_, .val .flt, trivial⟩
  | litBool n => intro _ _ _ _ h; cases h; exact ⟨_, .val .bool, trivial⟩
  | litStr n => intro _ _ _ _ h; cases h; exact ⟨_, .val .str, trivial⟩
  | unit => intro _ _ _ _ h; cases h; exact ⟨_, .val .unit, trivial⟩
  | var v => intro I γ i hγ h; cases h; exact ⟨_, .val (hγ _ v).1, (hγ _ v).2⟩
  | lam e ih =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next j hj =>
      split at h
      · next ht =>
        cases h
        refine ⟨_, .val .lam, fun x hx tx => ?_⟩
        obtain ⟨w, hw, hi⟩ := ih (hγ.cons (i := .total) hx tx) hj
        exact ⟨w, .step (.beta hx) (by rw [subst_inst]; exact hw), Info.tot_ok ht hi⟩
      · cases h
    · cases h
  | recfn e => intro _ _ _ _ h; cases h
  | app f x ihf ihx =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next hf hx =>
      split at h
      · next ht =>
        cases h
        obtain ⟨v, hv, tv⟩ := ihf hγ hf
        obtain ⟨y, hy, iy⟩ := ihx hγ hx
        obtain ⟨w, hw, tw⟩ := tv y hy.1 (Info.tot_ok ht iy)
        exact ⟨w, .app hv hy hw, tw⟩
      · cases h
    · next hf hx =>
      split at h
      · next ht =>
        cases h
        simp only [Bool.and_eq_true, beq_iff_eq] at ht
        obtain ⟨ht, rfl⟩ := ht
        obtain ⟨v, hv, tv⟩ := ihf hγ hf
        obtain ⟨y, hy, iy⟩ := ihx hγ hx
        obtain ⟨w, hw, tw⟩ := tv y hy.1 (Info.tot_ok ht iy) iy
        exact ⟨w, .app hv hy hw, tw⟩
      · cases h
    · next hf hx =>
      split at h
      · next ht =>
        cases h
        obtain ⟨v, hv, tv⟩ := ihf hγ hf
        obtain ⟨y, hy, iy⟩ := ihx hγ hx
        obtain ⟨w, hw, tw⟩ := tv y hy.1 (Info.tot_ok ht iy)
        exact ⟨w, .app hv hy hw, tw⟩
      · cases h
    · cases h
  | letE e b ihe ihb =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next he =>
      obtain ⟨v, hv, iv⟩ := ihe hγ he
      obtain ⟨w, hw, iw⟩ := ihb (hγ.cons hv.1 iv) h
      exact ⟨w, .letE hv (by rw [subst_inst]; exact hw), iw⟩
    · cases h
  | ite c x y ihc ihx ihy =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next hc hx hy =>
      cases h
      obtain ⟨v, hv, -⟩ := ihc hγ hc
      obtain ⟨b, rfl⟩ : ∃ b, v = .litBool b := by cases hv.1; exact ⟨_, rfl⟩
      cases b
      · obtain ⟨w, hw, iw⟩ := ihy hγ hy
        exact ⟨w, .ite hv hw, Info.join_ok (.inr iw)⟩
      · obtain ⟨w, hw, iw⟩ := ihx hγ hx
        exact ⟨w, .ite hv hw, Info.join_ok (.inl iw)⟩
    · cases h
  | prim p x ih =>
    intro I γ i hγ h
    simp only [tot, Option.map_eq_some_iff] at h
    obtain ⟨_, hx, rfl⟩ := h
    obtain ⟨v, hv, -⟩ := ih hγ hx
    exact ⟨_, .prim hv, trivial⟩
  | arith o x y ihx ihy =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next hx hy =>
      cases h
      obtain ⟨v, hv, -⟩ := ihx hγ hx
      obtain ⟨w, hw, -⟩ := ihy hγ hy
      obtain ⟨m, rfl⟩ : ∃ m, v = .litInt m := by cases hv.1; exact ⟨_, rfl⟩
      obtain ⟨n, rfl⟩ : ∃ n, w = .litInt n := by cases hw.1; exact ⟨_, rfl⟩
      exact ⟨_, .arith hv hw, trivial⟩
    · cases h
  | cmp o x y ihx ihy =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next hx hy =>
      cases h
      obtain ⟨v, hv, -⟩ := ihx hγ hx
      obtain ⟨w, hw, -⟩ := ihy hγ hy
      obtain ⟨m, rfl⟩ : ∃ m, v = .litInt m := by cases hv.1; exact ⟨_, rfl⟩
      obtain ⟨n, rfl⟩ : ∃ n, w = .litInt n := by cases hw.1; exact ⟨_, rfl⟩
      exact ⟨_, .cmp hv hw, trivial⟩
    · cases h
  | pair x y ihx ihy =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next hx hy =>
      cases h
      obtain ⟨v, hv, -⟩ := ihx hγ hx
      obtain ⟨w, hw, -⟩ := ihy hγ hy
      exact ⟨_, .pair hv hw, trivial⟩
    · cases h
  | inl x ih =>
    intro I γ i hγ h
    simp only [tot, Option.map_eq_some_iff] at h
    obtain ⟨_, hx, rfl⟩ := h
    obtain ⟨v, hv, -⟩ := ih hγ hx
    exact ⟨_, .inl hv, trivial⟩
  | inr x ih =>
    intro I γ i hγ h
    simp only [tot, Option.map_eq_some_iff] at h
    obtain ⟨_, hx, rfl⟩ := h
    obtain ⟨v, hv, -⟩ := ih hγ hx
    exact ⟨_, .inr hv, trivial⟩
  | con x ih =>
    intro I γ i hγ h
    simp only [tot, Option.map_eq_some_iff] at h
    obtain ⟨_, hx, rfl⟩ := h
    obtain ⟨v, hv, -⟩ := ih hγ hx
    exact ⟨_, .con hv, trivial⟩
  | split e b ihe ihb =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next j he =>
      obtain ⟨v, hv, iv⟩ := ihe hγ he
      obtain ⟨x, y, hx, hy, rfl⟩ : ∃ x y, IsVal x ∧ IsVal y ∧ v = .pair x y := by
        cases hv.1; exact ⟨_, _, ‹_›, ‹_›, rfl⟩
      have ix : j.part.Ok N x := Info.part_ok iv (by simp only [Expr.size]; omega)
      have iy : j.part.Ok N y := Info.part_ok iv (by simp only [Expr.size]; omega)
      obtain ⟨w, hw, iw⟩ := ihb ((hγ.cons hx ix).cons hy iy) h
      exact ⟨w, .split hv (by rw [subst_inst₂]; exact hw), iw⟩
    · cases h
  | case e l r ihe ihl ihr =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next j he =>
      split at h
      · next hl hr =>
        cases h
        obtain ⟨v, hv, iv⟩ := ihe hγ he
        obtain ⟨x, hx, rfl⟩ | ⟨x, hx, rfl⟩ :
            (∃ x, IsVal x ∧ v = .inl x) ∨ ∃ x, IsVal x ∧ v = .inr x := by
          cases hv.1
          · exact .inl ⟨_, ‹_›, rfl⟩
          · exact .inr ⟨_, ‹_›, rfl⟩
        · have ix : j.part.Ok N x := Info.part_ok iv (by simp only [Expr.size]; omega)
          obtain ⟨w, hw, iw⟩ := ihl (hγ.cons hx ix) hl
          exact ⟨w, .caseL hv (by rw [subst_inst]; exact hw), Info.join_ok (.inl iw)⟩
        · have ix : j.part.Ok N x := Info.part_ok iv (by simp only [Expr.size]; omega)
          obtain ⟨w, hw, iw⟩ := ihr (hγ.cons hx ix) hr
          exact ⟨w, .caseR hv (by rw [subst_inst]; exact hw), Info.join_ok (.inr iw)⟩
      · cases h
    · cases h
  | «open» e b ihe ihb =>
    intro I γ i hγ h
    simp only [tot] at h
    split at h
    · next j he =>
      obtain ⟨v, hv, iv⟩ := ihe hγ he
      obtain ⟨x, hx, rfl⟩ : ∃ x, IsVal x ∧ v = .con x := by cases hv.1; exact ⟨_, ‹_›, rfl⟩
      have ix : j.part.Ok N x := Info.part_ok iv (by simp only [Expr.size]; omega)
      obtain ⟨w, hw, iw⟩ := ihb (hγ.cons hx ix) h
      exact ⟨w, .open hv (by rw [subst_inst]; exact hw), iw⟩
    · cases h
  | ann e _ ih => intro I γ i hγ h; exact ih hγ h
  | «at» e _ ih => intro I γ i hγ h; exact ih hγ h

/-! ## Recursive functions -/

/-- The expression without its outermost annotations. -/
def bare : A g t → A g t
  | .ann e _ | .at e _ => bare e
  | e                  => e

theorem bare_ok : (e : A g t) → (bare e).erase = e.erase
  | .ann e _ | .at e _ => bare_ok e
  | .litInt _ | .litFlt | .litBool _ | .litStr _ | .unit | .var _ | .lam _ | .recfn _ | .app _ _
  | .letE _ _ | .ite _ _ _ | .prim _ _ | .arith _ _ _ | .cmp _ _ _ | .pair _ _ | .inl _ | .inr _
  | .con _ | .split _ _ | .case _ _ _ | .open _ _ => rfl

/-- `e` is a function where argument number `k` is the one that gets smaller. -/
def peel : Nat → {g : Ctx} → {t : Ty} → Infos g → A g t → Bool
  | 0,     _, _, I, .lam (b := b) e => match tot (I.cons .le) e with
    | some i => i.tot b
    | none   => false
  | k + 1, _, _, I, .lam e => peel k (I.cons .total) (bare e)
  | _,     _, _, _, _ => false

theorem peel_ok : ∀ (k : Nat) {g : Ctx} {t : Ty} {e : A g t} {I : Infos g} {γ : Subst g []},
    (∀ M < N, I.Ok M γ) → peel k I e = true → ∃ v, Ev (e.erase.subst γ) v ∧ Rec k N t v := by
  intro k
  induction k with
  | zero =>
    intro g t e I γ hγ h
    cases e with
    | lam e =>
      simp only [peel] at h
      split at h
      · next i hi =>
        refine ⟨_, .val .lam, fun x hx tx hN => ?_⟩
        obtain ⟨w, hw, iw⟩ := tot_ok e ((hγ _ hN).cons (i := .le) hx (Nat.le_refl _)) hi
        exact ⟨w, .step (.beta hx) (by rw [subst_inst]; exact hw), Info.tot_ok h iw⟩
      · cases h
    | _ => simp [peel] at h
  | succ k ih =>
    intro g t e I γ hγ h
    cases e with
    | lam e =>
      refine ⟨_, .val .lam, fun x hx tx => ?_⟩
      obtain ⟨w, hw, rw'⟩ := ih (fun M hM => (hγ M hM).cons (i := .total) hx tx) h
      rw [bare_ok] at hw
      exact ⟨w, .step (.beta hx) (by rw [subst_inst]; exact hw), rw'⟩
    | _ => simp [peel] at h

/-- `fn f(x₀)…(xₙ) = e` where every call of `f` in `e` has a smaller argument number `k`. -/
def dec : Nat → Infos g → A (a :: .fn a b :: g) b → Bool
  | 0,     I, e => match tot ((I.cons (.self 0)).cons .le) e with
    | some i => i.tot b
    | none   => false
  | k + 1, I, e => peel k ((I.cons (.self (k + 1))).cons .total) (bare e)

/-- If the function works for every size of argument number `k`, it is total. -/
theorem Rec.tot : ∀ {k : Nat} {t : Ty} {v : Expr [] t}, (∀ N, Rec k N t v) → Tot t v
  | 0,     .fn _ _, _, h => fun x hx tx => h (x.size + 1) x hx tx (Nat.lt_succ_self _)
  | k + 1, .fn _ _, _, h => fun x hx tx => by
    obtain ⟨w, hw, -⟩ := h 0 x hx tx
    refine ⟨w, hw, Rec.tot (k := k) fun N => ?_⟩
    obtain ⟨w', hw', r⟩ := h N x hx tx
    exact hw.unique hw' ▸ r
  | _, .int, _, _ | _, .float, _, _ | _, .bool, _, _ | _, .str, _, _ | _, .unit, _, _
  | _, .prod _ _, _, _ | _, .sum _ _, _, _ | _, .data _, _, _ => trivial

theorem dec_ok {k : Nat} {I : Infos g} {γ : Subst g []} {e : A (a :: .fn a b :: g) b}
    (hγ : ∀ N, I.Ok N γ) (h : dec k I e = true) :
    Tot (.fn a b) ((Expr.recfn e.erase).subst γ) := by
  refine Rec.tot (k := k) fun N => ?_
  induction N using Nat.strongRecOn with
  | ind N ih =>
    cases k with
    | zero =>
      simp only [dec] at h
      split at h
      · next i hi =>
        intro x hx tx hN
        obtain ⟨w, hw, iw⟩ := tot_ok e
          (((hγ _).cons (i := .self 0) .recfn (ih _ hN)).cons (i := .le) hx (Nat.le_refl _)) hi
        exact ⟨w, .step (.betaRec hx) (by rw [subst_inst₂]; exact hw), Info.tot_ok h iw⟩
      · cases h
    | succ k =>
      intro x hx tx
      obtain ⟨w, hw, r⟩ := peel_ok (N := N) k
        (fun M hM => ((hγ M).cons (i := .self (k + 1)) .recfn (ih M hM)).cons (i := .total) hx tx) h
      rw [bare_ok] at hw
      exact ⟨w, .step (.betaRec hx) (by rw [subst_inst₂]; exact hw), r⟩

/-- The number of arguments. -/
def _root_.Proof.Lark.Ty.arity : Ty → Nat
  | .fn _ b => b.arity + 1
  | _       => 0

/-- The function always terminates. `some (some k)` says that it is recursive and that
argument number `k` gets smaller. -/
def total (I : Infos g) (e : A g t) : Option (Option Nat) :=
  match bare e with
  | .recfn (b := b) e => ((List.range (b.arity + 1)).find? (dec · I e)).map some
  | e                 => match tot I e with
    | some i => if i.tot t then some none else none
    | none   => none

/-- An accepted function has a value, and that value is total. -/
theorem total_ok {I : Infos g} {γ : Subst g []} {e : A g t} (hγ : ∀ N, I.Ok N γ)
    (h : total I e = some k) : ∃ v, Ev (e.erase.subst γ) v ∧ Tot t v := by
  rw [← bare_ok]
  unfold total at h
  split at h
  · next e' he =>
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨k, hk, -⟩ := h
    rw [he]
    exact ⟨_, .val .recfn, dec_ok hγ (k := k) (by have := List.find?_some hk; exact this)⟩
  · split at h
    · next i hi =>
      split at h
      · next ht =>
        obtain ⟨v, hv, iv⟩ := tot_ok (bare e) (hγ 0) hi
        exact ⟨v, hv, Info.tot_ok ht iv⟩
      · cases h
    · cases h

end Proof.Lark.Checker
