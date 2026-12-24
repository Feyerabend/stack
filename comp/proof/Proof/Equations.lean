import Proof.Total

/-!
# Calculating with total functions

`K g t` is the expressions that theorems are about: everything whose value is certain to
exist. `den` gives the value, so equal terms may be exchanged as in ordinary algebra.
`ofA_ok` says that the value is the one the program computes, step by step, in `Step`.

`norm` simplifies a term by unfolding definitions, choosing cases and using known equations.
`norm_ok` says that the value stays the same.
-/

namespace Proof.Lark.Checker

deriving instance DecidableEq for Ty
deriving instance DecidableEq for Var
deriving instance DecidableEq for Op, Cmp

variable [Decls]

/-! ## Total values -/

/-- The values of type `t` that theorems speak of. -/
@[ext] structure D (t : Ty) where
  val : Expr [] t
  ok  : IsVal val ∧ Tot t val

namespace D

def ofVal (h : t.plain = true) {v : Expr [] t} (hv : IsVal v) : D t := ⟨v, hv, .plain h v⟩

def int (n : Int) : D .int := ⟨.litInt n, .int, trivial⟩
def bool (b : Bool) : D .bool := ⟨.litBool b, .bool, trivial⟩
def unit : D .unit := ⟨.unit, .unit, trivial⟩
def pair (x : D a) (y : D b) : D (.prod a b) := ⟨.pair x.1 y.1, .pair x.2.1 y.2.1, trivial⟩
def inl (x : D a) : D (.sum a b) := ⟨.inl x.1, .inl x.2.1, trivial⟩
def inr (x : D b) : D (.sum a b) := ⟨.inr x.1, .inr x.2.1, trivial⟩
def con (x : D (Decls.body d)) : D (.data d) := ⟨.con x.1, .con x.2.1, trivial⟩

def toInt (v : D .int) : Int := v.1.toInt

def toBool (v : D .bool) : Bool := match v.1 with
  | .litBool b => b
  | _          => false

theorem int_eta (v : D .int) : int v.toInt = v := by
  obtain ⟨v, h, _⟩ := v; cases h; rfl

theorem bool_eta (v : D .bool) : bool v.toBool = v := by
  obtain ⟨v, h, _⟩ := v; cases h; rfl

theorem unit_eta (v : D .unit) : v = unit := by obtain ⟨v, h, _⟩ := v; cases h; rfl

theorem int_inj {m n : Int} (h : int m = int n) : m = n := congrArg toInt h
theorem bool_inj {m n : Bool} (h : bool m = bool n) : m = n := congrArg toBool h

theorem pair_split (ha : a.plain = true) (hb : b.plain = true) (v : D (.prod a b)) :
    ∃ p : D a × D b, v = pair p.1 p.2 := by
  obtain ⟨v, h, _⟩ := v; cases h with | pair hx hy => exact ⟨(ofVal ha hx, ofVal hb hy), rfl⟩

theorem sum_split (ha : a.plain = true) (hb : b.plain = true) (v : D (.sum a b)) :
    ∃ s : D a ⊕ D b, v = s.elim inl inr := by
  obtain ⟨v, h, _⟩ := v
  cases h with
  | inl hx => exact ⟨.inl (ofVal ha hx), rfl⟩
  | inr hx => exact ⟨.inr (ofVal hb hx), rfl⟩

theorem con_split (h : (Decls.body d).plain = true) (v : D (.data d)) : ∃ x, v = con x := by
  obtain ⟨v, hv, _⟩ := v; cases hv with | con hx => exact ⟨ofVal h hx, rfl⟩

theorem pair_inj {x x' : D a} {y y' : D b} (h : pair x y = pair x' y') : x = x' ∧ y = y' := by
  have := congrArg D.val h
  simp only [pair, Expr.pair.injEq] at this
  exact ⟨D.ext this.1, D.ext this.2⟩

theorem inl_inj {x y : D a} (h : inl (b := b) x = inl y) : x = y := by
  have := congrArg D.val h
  simp only [inl, Expr.inl.injEq] at this
  exact D.ext this

theorem inr_inj {x y : D b} (h : inr (a := a) x = inr y) : x = y := by
  have := congrArg D.val h
  simp only [inr, Expr.inr.injEq] at this
  exact D.ext this

theorem inl_inr {x : D a} {y : D b} : inl x ≠ inr y := fun h => by
  have := congrArg D.val h; simp [inl, inr] at this

theorem con_inj {x y : D (Decls.body d)} (h : con x = con y) : x = y := by
  have := congrArg D.val h
  simp only [con, Expr.con.injEq] at this
  exact D.ext this

noncomputable def parts (ha : a.plain = true) (hb : b.plain = true) (v : D (.prod a b)) :
    D a × D b := (pair_split ha hb v).choose

theorem parts_pair (ha : a.plain = true) (hb : b.plain = true) (x : D a) (y : D b) :
    parts ha hb (pair x y) = (x, y) :=
  let h := pair_inj (pair_split ha hb (pair x y)).choose_spec
  Prod.ext h.1.symm h.2.symm

noncomputable def side (ha : a.plain = true) (hb : b.plain = true) (v : D (.sum a b)) :
    D a ⊕ D b := (sum_split ha hb v).choose

theorem side_inl (ha : a.plain = true) (hb : b.plain = true) (x : D a) :
    side ha hb (inl (b := b) x) = .inl x := by
  have h := (sum_split ha hb (inl x)).choose_spec
  unfold side
  generalize (sum_split ha hb (inl x)).choose = s at h ⊢
  cases s with
  | inl y => rw [inl_inj h]
  | inr y => exact (inl_inr h).elim

theorem side_inr (ha : a.plain = true) (hb : b.plain = true) (x : D b) :
    side ha hb (inr (a := a) x) = .inr x := by
  have h := (sum_split ha hb (inr x)).choose_spec
  unfold side
  generalize (sum_split ha hb (inr x)).choose = s at h ⊢
  cases s with
  | inl y => exact (inl_inr h.symm).elim
  | inr y => rw [inr_inj h]

noncomputable def body (h : (Decls.body d).plain = true) (v : D (.data d)) : D (Decls.body d) :=
  (con_split h v).choose

theorem body_con (h : (Decls.body d).plain = true) (x : D (Decls.body d)) : body h (con x) = x :=
  (con_inj (con_split h (con x)).choose_spec).symm

theorem ap_ex (f : D (.fn a b)) (x : D a) : ∃ w : D b, Ev (.app f.1 x.1) w.1 :=
  let ⟨w, hw, tw⟩ := f.2.2 x.1 x.2.1 x.2.2
  ⟨⟨w, hw.1, tw⟩, hw⟩

/-- The value of the function `f` for `x`. -/
noncomputable def ap (f : D (.fn a b)) (x : D a) : D b := (ap_ex f x).choose

theorem ap_ev (f : D (.fn a b)) (x : D a) : Ev (.app f.1 x.1) (ap f x).1 := (ap_ex f x).choose_spec

end D

/-- Values for the variables. -/
abbrev Env (g : Ctx) := ∀ t, Var g t → D t

def Env.cons (x : D s) (ρ : Env g) : Env (s :: g)
  | _, .here    => x
  | _, .there v => ρ _ v

/-! ## Terms -/

inductive K : Ctx → Ty → Type
  | int  (n : Int)  : K g .int
  | bool (b : Bool) : K g .bool
  | unit : K g .unit
  | var  : Var g t → K g t
  | app  : K g (.fn a b) → K g a → K g b
  | letE : K g a → K (a :: g) b → K g b
  | ite  : K g .bool → K g t → K g t → K g t
  | arith (o : Op)  : K g .int → K g .int → K g .int
  | cmp   (o : Cmp) : K g .int → K g .int → K g .bool
  | pair : K g a → K g b → K g (.prod a b)
  | inl  : K g a → K g (.sum a b)
  | inr  : K g b → K g (.sum a b)
  | con  : K g (Decls.body d) → K g (.data d)
  | split (ha : a.plain = true) (hb : b.plain = true) :
      K g (.prod a b) → K (b :: a :: g) t → K g t
  | case (ha : a.plain = true) (hb : b.plain = true) :
      K g (.sum a b) → K (a :: g) t → K (b :: g) t → K g t
  | «open» (h : (Decls.body d).plain = true) : K g (.data d) → K (Decls.body d :: g) t → K g t

deriving instance DecidableEq for K

/-- The value of a term. -/
noncomputable def den : {g : Ctx} → {t : Ty} → K g t → Env g → D t
  | _, _, .int n, _ => .int n
  | _, _, .bool b, _ => .bool b
  | _, _, .unit, _ => .unit
  | _, _, .var v, ρ => ρ _ v
  | _, _, .app f x, ρ => .ap (den f ρ) (den x ρ)
  | _, _, .letE e b, ρ => den b (ρ.cons (den e ρ))
  | _, _, .ite c x y, ρ => if (den c ρ).toBool then den x ρ else den y ρ
  | _, _, .arith o x y, ρ => .int (o.fn (den x ρ).toInt (den y ρ).toInt)
  | _, _, .cmp o x y, ρ => .bool (o.fn (den x ρ).toInt (den y ρ).toInt)
  | _, _, .pair x y, ρ => .pair (den x ρ) (den y ρ)
  | _, _, .inl x, ρ => .inl (den x ρ)
  | _, _, .inr x, ρ => .inr (den x ρ)
  | _, _, .con x, ρ => .con (den x ρ)
  | _, _, .split ha hb e b, ρ =>
    let p := (den e ρ).parts ha hb
    den b ((ρ.cons p.1).cons p.2)
  | _, _, .case ha hb e x y, ρ => match (den e ρ).side ha hb with
    | .inl v => den x (ρ.cons v)
    | .inr v => den y (ρ.cons v)
  | _, _, .open h e b, ρ => den b (ρ.cons ((den e ρ).body h))

def K.rename (r : Ren g d) : K g t → K d t
  | .int n => .int n
  | .bool b => .bool b
  | .unit => .unit
  | .var v => .var (r _ v)
  | .app f x => .app (f.rename r) (x.rename r)
  | .letE e b => .letE (e.rename r) (b.rename r.lift)
  | .ite c x y => .ite (c.rename r) (x.rename r) (y.rename r)
  | .arith o x y => .arith o (x.rename r) (y.rename r)
  | .cmp o x y => .cmp o (x.rename r) (y.rename r)
  | .pair x y => .pair (x.rename r) (y.rename r)
  | .inl x => .inl (x.rename r)
  | .inr x => .inr (x.rename r)
  | .con x => .con (x.rename r)
  | .split ha hb e b => .split ha hb (e.rename r) (b.rename r.lift.lift)
  | .case ha hb e x y => .case ha hb (e.rename r) (x.rename r.lift) (y.rename r.lift)
  | .open h e b => .open h (e.rename r) (b.rename r.lift)

theorem Env.lift (r : Ren g d) (ρ : Env d) (x : D s) :
    (fun t v => ρ.cons x t (r.lift t v)) = Env.cons x (fun t v => ρ t (r t v)) := by
  funext _ v; cases v <;> rfl

theorem den_rename (e : K g t) : ∀ {d} (r : Ren g d) (ρ : Env d),
    den (e.rename r) ρ = den e (fun t v => ρ t (r t v)) := by
  induction e with
  | case ha hb e x y ihe ihx ihy =>
    intro d r ρ; simp only [K.rename, den, ihe, ihx, ihy, Env.lift]
  | _ => intro d r ρ; simp_all [K.rename, den, Env.lift]

def K.wk (e : K g t) : K (s :: g) t := e.rename Ren.wk

theorem den_wk (e : K g t) (ρ : Env g) (x : D s) : den e.wk (ρ.cons x) = den e ρ :=
  den_rename ..

/-! ## From programs to terms -/

/-- For each variable of the program its name in the terms, if it is certain to be total. -/
abbrev Emb (Γ g : Ctx) := ∀ t, Var Γ t → Option (Var g t)

def Emb.keep (m : Emb Γ g) : Emb (s :: Γ) (s :: g)
  | _, .here    => some .here
  | _, .there v => (m _ v).map .there

def Emb.drop (m : Emb Γ g) : Emb (s :: Γ) g
  | _, .here    => none
  | _, .there v => m _ v

/-- The term for an expression, if it only does what a theorem can speak of. -/
def ofA : {Γ g : Ctx} → {t : Ty} → Emb Γ g → A Γ t → Option (K g t)
  | _, _, _, _, .litInt n => some (.int n)
  | _, _, _, _, .litBool b => some (.bool b)
  | _, _, _, _, .unit => some .unit
  | _, _, _, m, .var v => (m _ v).map .var
  | _, _, _, m, .app (.ann (.lam b) _) x => do some (.letE (← ofA m x) (← ofA m.keep b))
  | _, _, _, m, .app f x => do some (.app (← ofA m f) (← ofA m x))
  | _, _, _, m, .letE e b => do some (.letE (← ofA m e) (← ofA m.keep b))
  | _, _, _, m, .ite c x y => do some (.ite (← ofA m c) (← ofA m x) (← ofA m y))
  | _, _, _, m, .arith o x y => do some (.arith o (← ofA m x) (← ofA m y))
  | _, _, _, m, .cmp o x y => do some (.cmp o (← ofA m x) (← ofA m y))
  | _, _, _, m, .pair x y => do some (.pair (← ofA m x) (← ofA m y))
  | _, _, _, m, .inl x => do some (.inl (← ofA m x))
  | _, _, _, m, .inr x => do some (.inr (← ofA m x))
  | _, _, _, m, .con x => do some (.con (← ofA m x))
  | _, _, _, m, .split (a := a) (b := b) e k =>
    if h : a.plain = true ∧ b.plain = true then do
      some (.split h.1 h.2 (← ofA m e) (← ofA m.keep.keep k))
    else none
  | _, _, _, m, .case (a := a) (b := b) e x y =>
    if h : a.plain = true ∧ b.plain = true then do
      some (.case h.1 h.2 (← ofA m e) (← ofA m.keep x) (← ofA m.keep y))
    else none
  | _, _, _, m, .open (d := d) e k =>
    if h : (Decls.body d).plain = true then do
      some (.open h (← ofA m e) (← ofA m.keep k))
    else none
  | _, _, _, m, .ann e _ | _, _, _, m, .at e _ => ofA m e
  | _, _, _, _, _ => none

/-- The two environments agree. -/
def Emb.Ok (m : Emb Γ g) (γ : Subst Γ []) (ρ : Env g) : Prop :=
  ∀ t v w, m t v = some w → γ t v = (ρ t w).1

theorem Emb.Ok.keep {m : Emb Γ g} {γ : Subst Γ []} {ρ : Env g} (h : m.Ok γ ρ) (x : D s) :
    m.keep.Ok (γ.cons x.1) (ρ.cons x) := by
  intro t v w e
  cases v with
  | here => cases e; rfl
  | there v =>
    simp only [Emb.keep, Option.map_eq_some_iff] at e
    obtain ⟨w, e, rfl⟩ := e
    exact h _ v w e

theorem Emb.Ok.drop {m : Emb Γ g} {γ : Subst Γ []} {ρ : Env g} (h : m.Ok γ ρ) (x : Expr [] s) :
    m.drop.Ok (γ.cons x) ρ := by
  intro t v w e
  cases v with
  | here => cases e
  | there v => exact h _ v w e

/-- The program computes the value of the term. -/
theorem ofA_ok : ∀ {Γ g : Ctx} {t : Ty} (m : Emb Γ g) (e : A Γ t) {k : K g t} {γ : Subst Γ []}
    {ρ : Env g}, m.Ok γ ρ → ofA m e = some k → Ev (e.erase.subst γ) (den k ρ).1 := by
  intro Γ g t m e
  fun_induction ofA m e <;> intro k γ ρ hm h
  all_goals try simp only [Option.bind_eq_bind, Option.bind_eq_some_iff, Option.some.injEq,
    Option.map_eq_some_iff, reduceCtorEq] at h
  case case1 => subst h; exact .val .int
  case case2 => subst h; exact .val .bool
  case case3 => subst h; exact .val .unit
  case case4 v =>
    obtain ⟨w, hw, rfl⟩ := h
    simp only [A.erase, Expr.subst, den, hm _ _ _ hw]
    exact .val (ρ _ w).2.1
  case case5 b _ x ihx ihb =>
    obtain ⟨x', hx, b', hb, rfl⟩ := h
    have hv := ihx hm hx
    exact .app (.val .lam) hv <| .step (.beta hv.1) <| by
      rw [subst_inst]; exact ihb (hm.keep _) hb
  case case6 ihf ihx =>
    obtain ⟨f', hf, x', hx, rfl⟩ := h
    exact .app (ihf hm hf) (ihx hm hx) (D.ap_ev ..)
  case case7 ihe ihb =>
    obtain ⟨e', he, b', hb, rfl⟩ := h
    exact .letE (ihe hm he) (by rw [subst_inst]; exact ihb (hm.keep _) hb)
  case case8 ihc ihx ihy =>
    obtain ⟨c', hc, x', hx, y', hy, rfl⟩ := h
    have hc := ihc hm hc
    rw [← D.bool_eta (den c' ρ)] at hc
    refine .ite hc ?_
    simp only [den]
    split
    · exact ihx hm hx
    · exact ihy hm hy
  case case9 ihx ihy =>
    obtain ⟨x', hx, y', hy, rfl⟩ := h
    have hx := ihx hm hx
    have hy := ihy hm hy
    rw [← D.int_eta (den x' ρ)] at hx
    rw [← D.int_eta (den y' ρ)] at hy
    exact .arith hx hy
  case case10 ihx ihy =>
    obtain ⟨x', hx, y', hy, rfl⟩ := h
    have hx := ihx hm hx
    have hy := ihy hm hy
    rw [← D.int_eta (den x' ρ)] at hx
    rw [← D.int_eta (den y' ρ)] at hy
    exact .cmp hx hy
  case case11 ihx ihy =>
    obtain ⟨x', hx, y', hy, rfl⟩ := h
    exact .pair (ihx hm hx) (ihy hm hy)
  case case12 ih => obtain ⟨x', hx, rfl⟩ := h; exact .inl (ih hm hx)
  case case13 ih => obtain ⟨x', hx, rfl⟩ := h; exact .inr (ih hm hx)
  case case14 ih => obtain ⟨x', hx, rfl⟩ := h; exact .con (ih hm hx)
  case case15 ihe ihb =>
    rename_i hp _
    obtain ⟨e', he, b', hb, rfl⟩ := h
    have he := ihe hm he
    obtain ⟨p, hv⟩ := D.pair_split hp.1 hp.2 (den e' ρ)
    simp only [den]
    rw [hv] at he ⊢
    rw [D.parts_pair]
    exact .split he (by rw [subst_inst₂]; exact ihb ((hm.keep _).keep _) hb)
  case case17 ihe ihx ihy =>
    rename_i hp _
    obtain ⟨e', he, x', hx, y', hy, rfl⟩ := h
    have he := ihe hm he
    obtain ⟨p, hv⟩ := D.sum_split hp.1 hp.2 (den e' ρ)
    simp only [den]
    rw [hv] at he ⊢
    cases p with
    | inl p =>
      simp only [Sum.elim_inl, D.side_inl]
      exact .caseL he (by rw [subst_inst]; exact ihx (hm.keep _) hx)
    | inr p =>
      simp only [Sum.elim_inr, D.side_inr]
      exact .caseR he (by rw [subst_inst]; exact ihy (hm.keep _) hy)
  case case19 ihe ihb =>
    rename_i hp _
    obtain ⟨e', he, b', hb, rfl⟩ := h
    have he := ihe hm he
    obtain ⟨p, hv⟩ := D.con_split hp (den e' ρ)
    simp only [den]
    rw [hv] at he ⊢
    rw [D.body_con]
    exact .open he (by rw [subst_inst]; exact ihb (hm.keep _) hb)
  case case21 ih => exact ih hm h
  case case22 ih => exact ih hm h

end Proof.Lark.Checker
