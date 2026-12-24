import Proof.Equations

/-!
# Simplification

`norm` unfolds definitions, chooses cases when the value is known, and exchanges what is
equal according to the known equations. `norm_ok` says that the value stays the same.
-/

namespace Proof.Lark.Checker

variable [Decls]

/-! ## Definitions -/

/-- A function by its definition. `rec` says that the argument is the one the recursion is on.
Then the definition is unfolded only when the argument is built by a constructor. That is
only for the sake of `norm` coming to an end. -/
inductive Fun : Ctx → Ty → Type
  | body (e : K g t) : Fun g t
  | lam (rec : Bool) (b : Fun (a :: g) t) : Fun g (.fn a t)

/-- `v` does what the definition says. -/
def Fun.Ok : Fun g t → D t → Env g → Prop
  | .body e,  v, ρ => v = den e ρ
  | .lam _ b, v, ρ => ∀ x, b.Ok (.ap v x) (ρ.cons x)

/-- The definition in a program. Argument number `k` is the one the recursion is on. -/
def funOf : {Γ g : Ctx} → {t : Ty} → Emb Γ g → Option Nat → A Γ t → Option (Fun g t)
  | _, _, _, m, k, .lam b => (funOf m.keep (k.bind fun k => if k = 0 then none else some (k - 1)) b).map
      (.lam (k = some 0))
  | _, _, _, m, k, .ann e _ | _, _, _, m, k, .at e _ => funOf m k e
  | _, _, _, m, _, e => (ofA m e).map .body

theorem funOf_ok {Γ g : Ctx} {t : Ty} (m : Emb Γ g) (k : Option Nat) (e : A Γ t) {F : Fun g t}
    {γ : Subst Γ []} {ρ : Env g} {v : D t} (hm : m.Ok γ ρ) (h : funOf m k e = some F)
    (hv : Ev (e.erase.subst γ) v.1) : F.Ok v ρ := by
  fun_induction funOf m k e
  case case1 k _ b ih =>
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨F, hF, rfl⟩ := h
    intro x
    refine ih (hm.keep x) hF ?_
    have hv : v.1 = _ := hv.unique (.val .lam)
    have := D.ap_ev v x
    rw [hv] at this
    have := this.after (.beta x.2.1)
    rwa [subst_inst] at this
  case case2 ih => exact ih hm h hv
  case case3 ih => exact ih hm h hv
  case case4 =>
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨e', he, rfl⟩ := h
    exact D.ext (hv.unique (ofA_ok _ _ hm he))

/-- A definition together with the variables it was given in. -/
structure Def (d : Ctx) (t : Ty) where
  ctx : Ctx
  ren : Ren ctx d
  body : Fun ctx t

structure Fact (g : Ctx) where
  ty : Ty
  l : K g ty
  r : K g ty

/-- What is known: the definitions and some equations. -/
structure Cx (g : Ctx) where
  defs  : ∀ t, Var g t → Option (Def g t)
  facts : List (Fact g)

def Fact.Ok (f : Fact g) (ρ : Env g) : Prop := den f.l ρ = den f.r ρ

structure Cx.Ok (c : Cx g) (ρ : Env g) : Prop where
  defs  : ∀ t v D, c.defs t v = some D → D.body.Ok (ρ t v) (fun t v => ρ t (D.ren t v))
  facts : ∀ f ∈ c.facts, f.Ok ρ

def Fact.wk (f : Fact g) : Fact (s :: g) := ⟨f.ty, f.l.wk, f.r.wk⟩

theorem Fact.wk_ok {f : Fact g} {ρ : Env g} (x : D s) : f.wk.Ok (ρ.cons x) ↔ f.Ok ρ := by
  simp only [Fact.Ok, Fact.wk, den_wk]

def Cx.wk (c : Cx g) : Cx (s :: g) where
  defs
    | _, .here    => none
    | _, .there v => (c.defs _ v).map fun D => ⟨D.ctx, fun t v => .there (D.ren t v), D.body⟩
  facts := c.facts.map Fact.wk

theorem Cx.Ok.wk {c : Cx g} {ρ : Env g} (h : c.Ok ρ) (x : D s) : c.wk.Ok (ρ.cons x) where
  defs t v D e := by
    cases v with
    | here => cases e
    | there v =>
      simp only [Cx.wk, Option.map_eq_some_iff] at e
      obtain ⟨D, e, rfl⟩ := e
      exact h.defs _ v D e
  facts f hf := by
    simp only [Cx.wk, List.mem_map] at hf
    obtain ⟨f, hf, rfl⟩ := hf
    exact (Fact.wk_ok x).2 (h.facts f hf)

/-- The equations that follow from `e = b`. -/
def truth : {t : Ty} → K g t → Bool → List (Fact g)
  | _, .ite (t := .bool) c x y, b =>
    if y = .bool (!b) then truth c true ++ truth x b
    else if x = .bool (!b) then truth c false ++ truth y b
    else [⟨.bool, .ite c x y, .bool b⟩]
  | .bool, e, b => [⟨.bool, e, .bool b⟩]
  | _, _, _ => []

theorem truth_ok {ρ : Env g} : ∀ {t : Ty} (e : K g t) (h : t = .bool) (b : Bool),
    den (h ▸ e) ρ = .bool b → ∀ f ∈ truth e b, f.Ok ρ := by
  intro t e h b
  fun_induction truth e b
  case case1 c x b ihc ihx =>
    intro hb f hf
    have hb : (if (den c ρ).toBool then den x ρ else .bool (!b)) = .bool b := hb
    split at hb
    · next hc =>
      rcases List.mem_append.1 hf with hf | hf
      · exact ihc rfl (by rw [← hc]; exact (D.bool_eta _).symm) f hf
      · exact ihx rfl hb f hf
    · have := D.bool_inj hb; cases b <;> cases this
  case case2 c y b _ ihc ihy =>
    intro hb f hf
    have hb : (if (den c ρ).toBool then .bool (!b) else den y ρ) = .bool b := hb
    split at hb
    · have := D.bool_inj hb; cases b <;> cases this
    · next hc =>
      rcases List.mem_append.1 hf with hf | hf
      · exact ihc rfl (by rw [← Bool.eq_false_iff.2 hc]; exact (D.bool_eta _).symm) f hf
      · exact ihy rfl hb f hf
  case case3 => intro hb f hf; cases List.mem_singleton.1 hf; exact hb
  case case4 => intro hb f hf; cases List.mem_singleton.1 hf; exact hb
  case case5 => intro _ f hf; cases hf

def Cx.add (c : Cx g) (fs : List (Fact g)) : Cx g := { c with facts := fs ++ c.facts }

theorem Cx.Ok.add {c : Cx g} {ρ : Env g} (h : c.Ok ρ) {fs : List (Fact g)}
    (hf : ∀ f ∈ fs, f.Ok ρ) : (c.add fs).Ok ρ :=
  ⟨h.defs, fun f m => (List.mem_append.1 m).elim (hf f) (h.facts f)⟩

/-! ## Terms for the variables -/

abbrev Sub (g d : Ctx) := ∀ t, Var g t → K d t

def Sub.cons (e : K d s) (σ : Sub g d) : Sub (s :: g) d
  | _, .here    => e
  | _, .there v => σ _ v

def Sub.wk (σ : Sub g d) : Sub g (s :: d) := fun t v => (σ t v).wk

def Sub.lift (σ : Sub g d) : Sub (s :: g) (s :: d) := σ.wk.cons (.var .here)

/-- The values the terms have. -/
noncomputable def Sub.den (σ : Sub g d) (ρ : Env d) : Env g := fun t v => Checker.den (σ t v) ρ

theorem Sub.den_cons (e : K d s) (σ : Sub g d) (ρ : Env d) :
    (σ.cons e).den ρ = (σ.den ρ).cons (Checker.den e ρ) := by
  funext _ v; cases v <;> rfl

theorem Sub.den_lift (σ : Sub g d) (ρ : Env d) (x : D s) :
    σ.lift.den (ρ.cons x) = (σ.den ρ).cons x := by
  funext _ v; cases v
  · rfl
  · exact den_wk ..

/-! ## One step at the outside -/

/-- Exchanges the term if there is an equation for it. -/
def look : List (Fact g) → K g t → K g t
  | [],      e => e
  | f :: fs, e => if h : f.ty = t then
      if h ▸ f.l = e then h ▸ f.r else look fs e
    else look fs e

theorem look_ok {ρ : Env g} : ∀ {fs : List (Fact g)}, (∀ f ∈ fs, f.Ok ρ) → ∀ e : K g t,
    den (look fs e) ρ = den e ρ
  | [],      _, _ => rfl
  | f :: fs, h, e => by
    have hf : f.Ok ρ := h f (.head _)
    have ih := look_ok (fun f m => h f (.tail _ m)) e
    obtain ⟨s, l, r⟩ := f
    simp only [look]
    split
    · next hs =>
      cases hs
      split
      · next he => cases he; exact hf.symm
      · exact ih
    · exact ih

def K.built : K g t → Bool
  | .con _ | .inl _ | .inr _ | .pair _ _ | .bool _ | .int _ | .unit => true
  | _ => false

/-- A call of a function with a definition, as the definition and what its variables are. -/
def call (c : Cx d) : {t : Ty} → K d t → Option ((g : Ctx) × Sub g d × Fun g t)
  | _, .var v => (c.defs _ v).map fun D => ⟨D.ctx, fun t v => .var (D.ren t v), D.body⟩
  | _, .app f x => match call c f with
    | some ⟨_, σ, .lam r b⟩ => if !r || x.built then some ⟨_, σ.cons x, b⟩ else none
    | _ => none
  | _, _ => none

theorem call_ok {c : Cx d} {ρ : Env d} (hc : c.Ok ρ) : ∀ {t : Ty} (e : K d t) {g σ F},
    call c e = some ⟨g, σ, F⟩ → F.Ok (den e ρ) (σ.den ρ) := by
  intro t e
  induction e with
  | var v =>
    intro g σ F h
    simp only [call, Option.map_eq_some_iff] at h
    obtain ⟨D, hD, h⟩ := h
    cases h
    exact hc.defs _ v D hD
  | app f x ihf _ =>
    intro g σ F h
    simp only [call] at h
    split at h
    · next hf =>
      split at h
      · cases h
        have := ihf hc hf (den x ρ)
        rw [← Sub.den_cons] at this
        exact this
      · cases h
    · cases h
  | _ => intro g σ F h; cases h

def mkIte : {t : Ty} → K g .bool → K g t → K g t → K g t
  | .bool, c, x, y => if x = .bool true ∧ y = .bool false then c
      else if x = y then x else .ite c x y
  | _, c, x, y => if x = y then x else .ite c x y

theorem mkIte_ok (c : K g .bool) (x y : K g t) (ρ : Env g) :
    den (mkIte c x y) ρ = den (.ite c x y) ρ := by
  unfold mkIte
  split
  · split
    · next h =>
      obtain ⟨rfl, rfl⟩ := h
      rw [← D.bool_eta (den c ρ)]; simp only [den]; cases (den c ρ).toBool <;> rfl
    · split
      · next h => subst h; simp [den]
      · rfl
  · split
    · next h => subst h; simp [den]
    · rfl

def mkArith (o : Op) : K g .int → K g .int → K g .int
  | .int m, .int n => .int (o.fn m n)
  | x,      y      => .arith o x y

theorem mkArith_ok (o : Op) (x y : K g .int) (ρ : Env g) :
    den (mkArith o x y) ρ = den (.arith o x y) ρ := by
  unfold mkArith; split <;> rfl

def mkCmp (o : Cmp) (x y : K g .int) : K g .bool := match x, y with
  | .int m, .int n => .bool (o.fn m n)
  | x,      y      => if x = y then .bool (o.fn 0 0) else .cmp o x y

theorem mkCmp_ok (o : Cmp) (x y : K g .int) (ρ : Env g) :
    den (mkCmp o x y) ρ = den (.cmp o x y) ρ := by
  unfold mkCmp
  split
  · rfl
  · split
    · next h => subst h; simp only [den]; cases o <;> simp [Cmp.fn]
    · rfl

/-! ## The whole term -/

/-- How a term under known facts is simplified, when `f` simplifies what is unfolded. -/
def simp (f : ∀ {g d t}, Cx d → Sub g d → K g t → Option (K d t)) :
    {g d : Ctx} → {t : Ty} → Cx d → Sub g d → K g t → K d t
  | _, _, _, _, _, .int n => .int n
  | _, _, _, _, _, .bool b => .bool b
  | _, _, _, _, _, .unit => .unit
  | _, _, _, c, σ, .var v => look c.facts (σ _ v)
  | _, _, _, c, σ, .app g x =>
    let e := look c.facts (.app (simp f c σ g) (simp f c σ x))
    match call c e with
    | some ⟨_, τ, .body b⟩ => (f c τ b).getD e
    | _                    => e
  | _, _, _, c, σ, .letE e b => simp f c (σ.cons (simp f c σ e)) b
  | _, _, _, c, σ, .ite q x y => match simp f c σ q with
    | .bool b => if b then simp f c σ x else simp f c σ y
    | q       => look c.facts
        (mkIte q (simp f (c.add (truth q true)) σ x) (simp f (c.add (truth q false)) σ y))
  | _, _, _, c, σ, .arith o x y => look c.facts (mkArith o (simp f c σ x) (simp f c σ y))
  | _, _, _, c, σ, .cmp o x y => look c.facts (mkCmp o (simp f c σ x) (simp f c σ y))
  | _, _, _, c, σ, .pair x y => .pair (simp f c σ x) (simp f c σ y)
  | _, _, _, c, σ, .inl x => .inl (simp f c σ x)
  | _, _, _, c, σ, .inr x => .inr (simp f c σ x)
  | _, _, _, c, σ, .con x => .con (simp f c σ x)
  | _, _, _, c, σ, .split ha hb e b => match simp f c σ e with
    | .pair x y => simp f c ((σ.cons x).cons y) b
    | e         => look c.facts (.split ha hb e (simp f c.wk.wk σ.lift.lift b))
  | _, _, _, c, σ, .case ha hb e x y => match simp f c σ e with
    | .inl v => simp f c (σ.cons v) x
    | .inr v => simp f c (σ.cons v) y
    | e      => look c.facts (.case ha hb e (simp f c.wk σ.lift x) (simp f c.wk σ.lift y))
  | _, _, _, c, σ, .open h e b => match simp f c σ e with
    | .con v => simp f c (σ.cons v) b
    | e      => look c.facts (.open h e (simp f c.wk σ.lift b))

theorem simp_ok {f : ∀ {g d t}, Cx d → Sub g d → K g t → Option (K d t)}
    (hf : ∀ {g d t} {c : Cx d} {σ : Sub g d} {e : K g t} {e' ρ}, c.Ok ρ → f c σ e = some e' →
      den e' ρ = den e (σ.den ρ)) :
    ∀ {g : Ctx} {t : Ty} (e : K g t) {d : Ctx} {c : Cx d} {σ : Sub g d} {ρ : Env d}, c.Ok ρ →
      den (simp f c σ e) ρ = den e (σ.den ρ) := by
  intro g t e
  induction e with
  | int | bool | unit => intros; rfl
  | var v => intro d c σ ρ hc; exact look_ok hc.facts _
  | app h x ihh ihx =>
    intro d c σ ρ hc
    have he : den (look c.facts (.app (simp f c σ h) (simp f c σ x))) ρ
        = den (.app h x) (σ.den ρ) := by
      rw [look_ok hc.facts]; simp only [den, ihh hc, ihx hc]
    simp only [simp]
    split
    · next g' τ b hb =>
      have hb : den _ ρ = _ := call_ok hc _ hb
      cases hr : f c τ b with
      | none => exact he
      | some r => rw [← he, hb]; exact hf hc hr
    · exact he
  | letE e b ihe ihb =>
    intro d c σ ρ hc
    simp only [simp, den]
    rw [ihb hc, Sub.den_cons, ihe hc]
  | ite q x y ihq ihx ihy =>
    intro d c σ ρ hc
    have hq := ihq (σ := σ) hc
    simp only [simp, den, ← hq]
    split
    · next b hb =>
      rw [hb]
      cases b
      · exact ihy hc
      · exact ihx hc
    · rw [look_ok hc.facts, mkIte_ok]
      simp only [den]
      split
      · next h =>
        exact ihx (hc.add (truth_ok _ rfl _ (by rw [← h]; exact (D.bool_eta _).symm)))
      · next h =>
        exact ihy (hc.add (truth_ok _ rfl _
          (by rw [← Bool.eq_false_iff.2 h]; exact (D.bool_eta _).symm)))
  | arith o x y ihx ihy =>
    intro d c σ ρ hc
    simp only [simp]
    rw [look_ok hc.facts, mkArith_ok]; simp only [den, ihx hc, ihy hc]
  | cmp o x y ihx ihy =>
    intro d c σ ρ hc
    simp only [simp]
    rw [look_ok hc.facts, mkCmp_ok]; simp only [den, ihx hc, ihy hc]
  | pair x y ihx ihy => intro d c σ ρ hc; simp only [simp, den, ihx hc, ihy hc]
  | inl x ih => intro d c σ ρ hc; simp only [simp, den, ih hc]
  | inr x ih => intro d c σ ρ hc; simp only [simp, den, ih hc]
  | con x ih => intro d c σ ρ hc; simp only [simp, den, ih hc]
  | split ha hb e b ihe ihb =>
    intro d c σ ρ hc
    have he := ihe (σ := σ) hc
    simp only [simp, den, ← he]
    split
    · next h => rw [h, ihb hc, Sub.den_cons, Sub.den_cons]; simp only [den, D.parts_pair]
    · rw [look_ok hc.facts]
      simp only [den]
      rw [ihb ((hc.wk _).wk _), Sub.den_lift, Sub.den_lift]
  | case ha hb e x y ihe ihx ihy =>
    intro d c σ ρ hc
    have he := ihe (σ := σ) hc
    simp only [simp, den, ← he]
    split
    · next h => rw [h, ihx hc, Sub.den_cons]; simp only [den, D.side_inl]
    · next h => rw [h, ihy hc, Sub.den_cons]; simp only [den, D.side_inr]
    · rw [look_ok hc.facts]
      simp only [den]
      split
      · rw [ihx (hc.wk _), Sub.den_lift]
      · rw [ihy (hc.wk _), Sub.den_lift]
  | «open» h e b ihe ihb =>
    intro d c σ ρ hc
    have he := ihe (σ := σ) hc
    simp only [simp, den, ← he]
    split
    · next h => rw [h, ihb hc, Sub.den_cons]; simp only [den, D.body_con]
    · rw [look_ok hc.facts]
      simp only [den]
      rw [ihb (hc.wk _), Sub.den_lift]

/-- Simplifies with at most `n` unfoldings inside each other. -/
def norm : Nat → {g d : Ctx} → {t : Ty} → Cx d → Sub g d → K g t → K d t
  | 0     => simp fun _ _ _ => none
  | n + 1 => simp fun c σ e => some (norm n c σ e)

theorem norm_ok : ∀ (n : Nat) {g d : Ctx} {t : Ty} {c : Cx d} {σ : Sub g d} (e : K g t) {ρ : Env d},
    c.Ok ρ → den (norm n c σ e) ρ = den e (σ.den ρ)
  | 0,     _, _, _, _, _, e, _, h => simp_ok (fun _ h => by cases h) e h
  | n + 1, _, _, _, _, _, e, _, h => simp_ok (fun hc h => by cases h; exact norm_ok n _ hc) e h

end Proof.Lark.Checker
