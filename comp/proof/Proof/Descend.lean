import Proof.Lark

/-!
# DESCEND: the ∀-form of the refinement relation

The form needs positive inversion of `Step`, which is a call to `cases` here. It is not empty,
since `recfn` is in the language: programs can diverge, and the step index carries the proof.

Refinements may mention the numbers in the context: integers, the length of strings, and the
measures of values in datatypes. So `(x : Int) → (y : Int) → {v : Int | x ≤ v ∧ y ≤ v}` is a
type.
-/

namespace Proof.Lark

variable [Decls]

/-! ## Programs that are good for `k` steps -/

/-- After at most `k` steps the program is either a good value or can take another step. -/
def SemE (V : Nat → Expr [] t → Prop) (k : Nat) (e : Expr [] t) : Prop :=
  ∀ j e', j ≤ k → Steps j e e' → (IsVal e' ∧ V (k - j) e') ∨ ∃ e'', Step e' e''

section SemE
variable {V : Nat → Expr [] t → Prop}

theorem SemE.now (h : SemE V k e) : (IsVal e ∧ V k e) ∨ ∃ e', Step e e' :=
  h 0 e (Nat.zero_le _) .refl

theorem SemE.step (h : SemE V (k + 1) e) (s : Step e e') : SemE V k e' := by
  intro j e'' hj hs
  have := h (j + 1) e'' (Nat.succ_le_succ hj) (.cons s hs)
  rwa [Nat.add_sub_add_right] at this

theorem SemE.ofVal (hv : IsVal e) (h : V k e) : SemE V k e := by
  intro j e' _ hs
  cases hs with
  | refl => exact .inl ⟨hv, h⟩
  | cons s _ => exact (hv.no_step s).elim

theorem SemE.ofStep (hs : ∃ e', Step e e')
    (h : ∀ i e', k = i + 1 → Step e e' → SemE V i e') : SemE V k e := by
  intro j e' hj hr
  cases hr with
  | refl => exact .inr hs
  | @cons _ _ m _ s hr =>
    obtain ⟨i, rfl⟩ : ∃ i, k = i + 1 := ⟨k - 1, by omega⟩
    have := h i _ rfl s m e' (by omega) hr
    rwa [Nat.add_sub_add_right]

theorem SemE.imp {W : Nat → Expr [] t → Prop}
    (h : SemE V k e) (f : ∀ j v, j ≤ k → V j v → W j v) : SemE W k e := by
  intro j e' hj hs
  rcases h j e' hj hs with ⟨hv, h⟩ | h
  · exact .inl ⟨hv, f _ _ (Nat.sub_le _ _) h⟩
  · exact .inr h

/-- Like `imp`, when the value may be used. -/
theorem SemE.bindVal {W : Nat → Expr [] t → Prop}
    (h : SemE V k e) (f : ∀ j v, j ≤ k → IsVal v → V j v → W j v) : SemE W k e := by
  intro j e' hj hs
  rcases h j e' hj hs with ⟨hv, h⟩ | h
  · exact .inl ⟨hv, f _ _ (Nat.sub_le _ _) hv h⟩
  · exact .inr h

/-- Bind over an evaluation context `C`. The hypothesis `inv` is the positive inversion that
lcore could not express. -/
theorem SemE.bind {W : Nat → Expr [] s → Prop} (C : Expr [] t → Expr [] s)
    (cong : ∀ {e e'}, Step e e' → Step (C e) (C e'))
    (inv : ∀ {e x}, ¬ IsVal e → Step (C e) x → ∃ e', Step e e' ∧ x = C e')
    (h : SemE V k e)
    (hC : ∀ j v, j ≤ k → IsVal v → V j v → SemE W j (C v)) : SemE W k (C e) := by
  induction k generalizing e with
  | zero =>
    rcases h.now with ⟨hv, h⟩ | ⟨e', s⟩
    · exact hC _ _ (Nat.le_refl _) hv h
    · exact .ofStep ⟨_, cong s⟩ (fun _ _ h => nomatch h)
  | succ k ih =>
    rcases h.now with ⟨hv, h⟩ | ⟨e', s⟩
    · exact hC _ _ (Nat.le_refl _) hv h
    · refine .ofStep ⟨_, cong s⟩ ?_
      intro i x hi sx
      cases hi
      obtain ⟨e₁, s₁, rfl⟩ := inv (fun hv => hv.no_step s) sx
      exact ih (h.step s₁) (fun j v hj => hC j v (Nat.le_succ_of_le hj))

theorem SemE.head (s : Step e e₁) (h : ∀ i, k = i + 1 → SemE V i e₁) : SemE V k e :=
  .ofStep ⟨_, s⟩ fun i _ hi s' => s.det s' ▸ h i hi

theorem SemE.and {W : Nat → Expr [] t → Prop} (h : SemE V k e) (h' : SemE W k e) :
    SemE (fun i v => V i v ∧ W i v) k e := by
  intro j e' hj hs
  rcases h j e' hj hs with ⟨hv, h⟩ | h
  · rcases h' j e' hj hs with ⟨_, h'⟩ | ⟨_, s⟩
    · exact .inl ⟨hv, h, h'⟩
    · exact (hv.no_step s).elim
  · exact .inr h

/-- Without promises, progress is enough: a typed program never gets stuck. -/
theorem SemE.all {V : Int → Nat → Expr [] t → Prop} (h : ∀ n, SemE (V n) k e) :
    SemE (fun j v => IsVal v ∧ ∀ n, V n j v) k e := by
  intro j e' hj hs
  rcases h 0 j e' hj hs with ⟨hv, _⟩ | h'
  · refine .inl ⟨hv, hv, fun n => ?_⟩
    rcases h n j e' hj hs with ⟨_, h⟩ | ⟨_, s⟩
    · exact h
    · exact (hv.no_step s).elim
  · exact .inr h'

theorem SemE.ofTyped (e : Expr [] t) : SemE (fun _ => IsVal) k e :=
  fun _ e' _ _ => (progress e').imp (fun h => ⟨h, h⟩) id

end SemE

/-! ## Inversion per context -/

theorem inv_app₁ {f : Expr [] (.fn a b)} (hf : ¬ IsVal f) (s : Step (.app f x) y) :
    ∃ f', Step f f' ∧ y = .app f' x := by
  cases s with
  | beta => exact (hf .lam).elim
  | betaRec => exact (hf .recfn).elim
  | app₁ s => exact ⟨_, s, rfl⟩
  | app₂ h => exact (hf h).elim

theorem inv_app₂ {f : Expr [] (.fn a b)} (hf : IsVal f) (hx : ¬ IsVal x)
    (s : Step (.app f x) y) : ∃ x', Step x x' ∧ y = .app f x' := by
  cases s with
  | beta h => exact (hx h).elim
  | betaRec h => exact (hx h).elim
  | app₁ s => exact (hf.no_step s).elim
  | app₂ _ s => exact ⟨_, s, rfl⟩

theorem inv_ite (hc : ¬ IsVal c) (s : Step (.ite c x y) z) :
    ∃ c', Step c c' ∧ z = .ite c' x y := by
  cases s with
  | iteT => exact (hc .bool).elim
  | iteF => exact (hc .bool).elim
  | ite s => exact ⟨_, s, rfl⟩

theorem inv_let (he : ¬ IsVal e) (s : Step (.letE e b) z) :
    ∃ e', Step e e' ∧ z = .letE e' b := by
  cases s with
  | letV h => exact (he h).elim
  | letE s => exact ⟨_, s, rfl⟩

theorem inv_arith₁ (hx : ¬ IsVal x) (s : Step (.arith f x y) z) :
    ∃ x', Step x x' ∧ z = .arith f x' y := by
  cases s with
  | arithV => exact (hx .int).elim
  | arith₁ s => exact ⟨_, s, rfl⟩
  | arith₂ h => exact (hx h).elim

theorem inv_arith₂ (hx : IsVal x) (hy : ¬ IsVal y) (s : Step (.arith f x y) z) :
    ∃ y', Step y y' ∧ z = .arith f x y' := by
  cases s with
  | arithV => exact (hy .int).elim
  | arith₁ s => exact (hx.no_step s).elim
  | arith₂ _ s => exact ⟨_, s, rfl⟩

theorem inv_cmp₁ (hx : ¬ IsVal x) (s : Step (.cmp f x y) z) :
    ∃ x', Step x x' ∧ z = .cmp f x' y := by
  cases s with
  | cmpV => exact (hx .int).elim
  | cmp₁ s => exact ⟨_, s, rfl⟩
  | cmp₂ h => exact (hx h).elim

theorem inv_cmp₂ (hx : IsVal x) (hy : ¬ IsVal y) (s : Step (.cmp f x y) z) :
    ∃ y', Step y y' ∧ z = .cmp f x y' := by
  cases s with
  | cmpV => exact (hy .int).elim
  | cmp₁ s => exact (hx.no_step s).elim
  | cmp₂ _ s => exact ⟨_, s, rfl⟩

theorem inv_pair₁ (hx : ¬ IsVal x) (s : Step (.pair x y) z) :
    ∃ x', Step x x' ∧ z = .pair x' y := by
  cases s with
  | pair₁ s => exact ⟨_, s, rfl⟩
  | pair₂ h => exact (hx h).elim

theorem inv_pair₂ (hx : IsVal x) (s : Step (.pair x y) z) :
    ∃ y', Step y y' ∧ z = .pair x y' := by
  cases s with
  | pair₁ s => exact (hx.no_step s).elim
  | pair₂ _ s => exact ⟨_, s, rfl⟩

theorem inv_inl (s : Step (.inl (b := b) x) z) : ∃ x', Step x x' ∧ z = .inl x' := by
  cases s with | inl s => exact ⟨_, s, rfl⟩

theorem inv_inr (s : Step (.inr (a := a) x) z) : ∃ x', Step x x' ∧ z = .inr x' := by
  cases s with | inr s => exact ⟨_, s, rfl⟩

theorem inv_con (s : Step (.con (d := d) x) z) : ∃ x', Step x x' ∧ z = .con x' := by
  cases s with | con s => exact ⟨_, s, rfl⟩

theorem inv_split (he : ¬ IsVal e) (s : Step (.split e b) z) :
    ∃ e', Step e e' ∧ z = .split e' b := by
  cases s with
  | splitV hx hy => exact (he (.pair hx hy)).elim
  | split s => exact ⟨_, s, rfl⟩

theorem inv_case (he : ¬ IsVal e) (s : Step (.case e x y) z) :
    ∃ e', Step e e' ∧ z = .case e' x y := by
  cases s with
  | caseL h => exact (he h.inl).elim
  | caseR h => exact (he h.inr).elim
  | case s => exact ⟨_, s, rfl⟩

theorem inv_open (he : ¬ IsVal e) (s : Step (.open e b) z) :
    ∃ e', Step e e' ∧ z = .open e' b := by
  cases s with
  | openV h => exact (he h.con).elim
  | «open» s => exact ⟨_, s, rfl⟩

theorem inv_prim (hx : ¬ IsVal x) (s : Step (.prim p x) z) :
    ∃ x', Step x x' ∧ z = .prim p x' := by
  cases s with
  | primV h => exact (hx h).elim
  | prim s => exact ⟨_, s, rfl⟩

/-! ## Environments of integers

Refinements talk only about numbers, but every variable has some: an integer is its own, a
string has its length, and a value in a datatype has one number for each measure. Other
variables have only zeros, about which nothing is said. -/

/-- The position of a variable, whatever its type. -/
inductive Pos : Ctx → Type
  | here  : Pos (a :: g)
  | there : Pos g → Pos (a :: g)

def Var.pos : Var g t → Pos g
  | .here    => .here
  | .there v => .there v.pos

def Pos.ty : Pos g → Ty
  | .here (a := a) => a
  | .there p       => p.ty

def Pos.var : (p : Pos g) → Var g p.ty
  | .here    => .here
  | .there p => .there p.var

/-- A single number. Integers and strings are always read at position 0. -/
abbrev Obs.const (n : Int) : Obs := fun _ => n

/-- The numbers of each variable. -/
abbrev IEnv (g : Ctx) := Pos g → Obs

def IEnv.nil : IEnv [] := fun v => nomatch v

def IEnv.cons {g : Ctx} {a : Ty} (n : Obs) (η : IEnv g) : IEnv (a :: g)
  | .here    => n
  | .there v => η v

def IEnv.tail (η : IEnv (a :: g)) : IEnv g := fun v => η (.there v)

def IEnv.lift {g d : Ctx} {a : Ty} (f : IEnv d → IEnv g) (η : IEnv (a :: d)) : IEnv (a :: g)
  | .here    => η .here
  | .there v => f (IEnv.tail η) v

/-! ## The calculus

It is based on `lark-refine.lcore`, with rules for `recfn`, datatypes and arithmetic. `top`
promises nothing beyond the type.

A datatype may have several refinements, numbered by `q`. Each of them says what holds for
the contents and may depend on integers, so "a sorted list where all numbers are at least
`n`" is a refinement with the parameter `n`. They are looked up in `RDecls` and may mention
themselves.
-/

inductive RTy : Ctx → Ty → Type
  | int  (p : IEnv g → Int → Prop) : RTy g .int
  | bool : RTy g .bool
  /-- `p` is about the length of the string. -/
  | str  (p : IEnv g → Int → Prop) : RTy g .str
  /-- The refinement of the result may mention the argument, which is index 0. -/
  | fn   : RTy g a → RTy (a :: g) b → RTy g (.fn a b)
  /-- The refinement of the second component may mention the first, which is index 0. -/
  | prod : RTy g a → RTy (a :: g) b → RTy g (.prod a b)
  | sum  : RTy g a → RTy g b → RTy g (.sum a b)
  /-- Refinement number `q` of the datatype, with the parameters `i`. -/
  | data (q : Nat) (i : IEnv g → IEnv (Decls.pars d q)) : RTy g (.data d)
  /-- For every integer, which is index 0. The program does not see it. -/
  | all  : RTy (.int :: g) t → RTy g t
  | top  : RTy g t
  /-- Like `r`, and the value's own numbers satisfy `p`. -/
  | such (p : IEnv g → Obs → Prop) (r : RTy g t) : RTy g t

/-- Move a refinement to another context. -/
def RTy.ren (f : IEnv d → IEnv g) : RTy g t → RTy d t
  | .int p      => .int fun η => p (f η)
  | .bool       => .bool
  | .str p      => .str fun η => p (f η)
  | .fn ra rb   => .fn (ra.ren f) (rb.ren (IEnv.lift f))
  | .prod ra rb => .prod (ra.ren f) (rb.ren (IEnv.lift f))
  | .sum ra rb  => .sum (ra.ren f) (rb.ren f)
  | .data q i   => .data q fun η => i (f η)
  | .all r      => .all (r.ren (IEnv.lift f))
  | .top        => .top
  | .such p r   => .such (fun η => p (f η)) (r.ren f)

def RTy.wk (r : RTy g t) : RTy (s :: g) t := r.ren IEnv.tail

abbrev RCtx (g : Ctx) := ∀ t, Var g t → RTy g t

def RCtx.nil : RCtx [] := fun _ v => nomatch v

def RCtx.cons (r : RTy g s) (rg : RCtx g) : RCtx (s :: g)
  | _, .here    => r.wk
  | _, .there v => (rg _ v).wk

/-- What is known about the numbers: the refinements of the variables and the conditions the
program has already tested. -/
abbrev Facts (g : Ctx) := IEnv g → Prop

/-- The program's refinements of datatypes. -/
class RDecls where
  /-- The refinement of the contents. The context is the parameters. -/
  body : (d q : Nat) → RTy (Decls.pars d q) (Decls.body d)
  /-- `weak d q m q' n`: a value with the refinement `q` and the parameters `m` may be used
  where `q'` with the parameters `n` is required. `RDecls.Sound` requires this to be right. -/
  weak : (d q : Nat) → IEnv (Decls.pars d q) → (q' : Nat) → IEnv (Decls.pars d q') → Prop :=
    fun _ _ _ _ _ => False
  /-- What holds for the measures of every value in the datatype, for example that a length
  is not negative. `RDecls.Sound` requires this to be right. -/
  inv : Nat → Obs → Prop := fun _ _ => True

variable [RDecls]

def RTy.Holds : RTy g a → IEnv (a :: g) → Prop
  | .int p, η           => p η.tail (η .here 0)
  | .str p, η           => p η.tail (η .here 0) ∧ 0 ≤ η .here 0
  | .data (d := d) _ _, η => RDecls.inv d (η .here)
  | .such p r, η        => r.Holds η ∧ p η.tail (η .here)
  | _,      _           => True

def Facts.cons (r : RTy g a) (Φ : Facts g) : Facts (a :: g) :=
  fun η => Φ η.tail ∧ r.Holds η

/-- The refinement of what lies in a datatype with the refinement `.data q i`. -/
def RTy.payload (d q : Nat) (i : IEnv g → IEnv (Decls.pars d q)) : RTy g (Decls.body d) :=
  (RDecls.body d q).ren i

inductive Sub : Facts g → RTy g t → RTy g t → Prop
  | base : (∀ η, Φ η → ∀ n, p η n → q η n) → Sub Φ (.int p) (.int q)
  | bool : Sub Φ .bool .bool
  | str  : (∀ η, Φ η → ∀ n, 0 ≤ n → p η n → q η n) → Sub Φ (.str p) (.str q)
  | fn   : Sub Φ ra' ra → Sub (Facts.cons ra' Φ) rb rb' → Sub Φ (.fn ra rb) (.fn ra' rb')
  | prod : Sub Φ ra ra' → Sub (Facts.cons ra Φ) rb rb' → Sub Φ (.prod ra rb) (.prod ra' rb')
  | sum  : Sub Φ ra ra' → Sub Φ rb rb' → Sub Φ (.sum ra rb) (.sum ra' rb')
  | data {d q : Nat} {i j : IEnv g → IEnv (Decls.pars d q)} : (∀ η, Φ η → i η = j η) →
            Sub Φ (.data (d := d) q i) (.data q j)
  | weak {d q q' : Nat} {i : IEnv g → IEnv (Decls.pars d q)}
            {j : IEnv g → IEnv (Decls.pars d q')} : (∀ η, Φ η → RDecls.weak d q (i η) q' (j η)) →
            Sub Φ (.data (d := d) q i) (.data q' j)
  /-- The bound number may be anything that can be computed from the context. -/
  | inst : (i : IEnv g → Int) → Sub Φ (.all r) (r.ren fun η => η.cons (.const (i η)))
  | all  {g : Ctx} {t : Ty} {Φ : Facts g} {r r' : RTy (.int :: g) t} :
           Sub (fun η => Φ η.tail) r r' → Sub Φ (.all r) (.all r')
  | top  : Sub Φ r .top
  | topInt  : Sub Φ .top (.int fun _ _ => True)
  | topBool : Sub Φ .top .bool
  | topStr  : Sub Φ .top (.str fun _ _ => True)
  | topFn   : Sub Φ .top (.fn .top .top)
  | topProd : Sub Φ .top (.prod .top .top)
  | topSum  : Sub Φ .top (.sum .top .top)
  | drop : Sub Φ r r' → Sub Φ (.such p r) r'
  | such {g : Ctx} {t : Ty} {Φ : Facts g} {r r' : RTy g t} {p : IEnv g → Obs → Prop} :
           Sub Φ r r' → (∀ η, Facts.cons r Φ η → p η.tail (η .here)) → Sub Φ r (.such p r')

/-- `Den e i`: the expression `e` is a variable or pure arithmetic and has the numbers `i η`. -/
inductive Den : Expr g t → (IEnv g → Obs) → Prop
  | lit   : Den (.litInt n) (fun _ => .const n)
  | str   : Den (.litStr s) (fun _ => .const s.length)
  | var {v : Var g t} : Den (.var v) (fun η => η v.pos)
  | len   : Den x i → Den (.prim .len x) i
  | arith : Den x i → Den y j → Den (.arith f x y) (fun η => .const (f (i η 0) (j η 0)))

/-- `Vis x W`: when `x` is a value it has a shape `w` with `W η w`. -/
inductive Vis : Expr g t → (IEnv g → View → Prop) → Prop
  | any  : Vis x fun _ _ => True
  | den  : Den x i → Vis x fun η w => w.obs = i η
  | pair : Vis x W → Vis y W' → Vis (.pair x y) fun η w => ∃ a b, w = .pair a b ∧ W η a ∧ W' η b
  | inl  : Vis x W → Vis (.inl (b := b) x) fun η w => ∃ a, w = .inl a ∧ W η a
  | inr  : Vis x W → Vis (.inr (a := a) x) fun η w => ∃ a, w = .inr a ∧ W η a
  /-- The measures of what is built are the measures of its shape. -/
  | con {x : Expr g (Decls.body d)} :
      Vis x W → Vis (.con (d := d) x) fun η v => ∃ w, W η w ∧ v = .num (Decls.meas d w)

/-- `Learn W r r'`: a value in `r` with the shape `W` is in `r'`. Knowledge about the whole
shape is placed where all the parts have names, that is, on the last component. -/
inductive Learn : {g : Ctx} → {t : Ty} → (IEnv g → View → Prop) → RTy g t → RTy g t → Prop
  | none : Learn W r r
  | leaf : (∀ η w, W η w → p η w.obs) → Learn W r (.such p r)
  | prod {g : Ctx} {a b : Ty} {W : IEnv g → View → Prop} {ra : RTy g a} {rb rb' : RTy (a :: g) b} :
      Learn (fun η w => ∃ v, W η.tail (.pair v w) ∧ v.obs = η .here) rb rb' →
      Learn W (.prod ra rb) (.prod ra rb')
  | sum  : Learn (fun η w => W η (.inl w)) ra ra' → Learn (fun η w => W η (.inr w)) rb rb' →
      Learn W (.sum ra rb) (.sum ra' rb')

/-- Every weakening that the program states must hold for the contents. The proof may use
`Sub.weak`, that is, the same weakening, for what lies further in. -/
class RDecls.Sound : Prop where
  weak_ok : RDecls.weak d q m q' n →
    Sub (g := []) (fun _ => True) (.payload d q fun _ => m) (.payload d q' fun _ => n)
  inv_ok : ∀ {x : Expr [] (Decls.body d)}, IsVal x → RDecls.inv d (Decls.meas d x.view)

/-- `Arrow R f ra rb`: `ra → rb` is one of the cases of `R`, moved by `f`. For `∀ n. ra →
rb` there is one case for each `n`. -/
inductive Arrow : {d : Ctx} → RTy d (.fn a b) → (IEnv g → IEnv d) →
    RTy g a → RTy (a :: g) b → Prop
  | fn  : Arrow (.fn ra rb) f (ra.ren f) (rb.ren (IEnv.lift f))
  | all {g d : Ctx} {r : RTy (.int :: d) (.fn a b)} {f : IEnv g → IEnv d}
        {ra : RTy g a} {rb : RTy (a :: g) b} :
        (n : Int) → Arrow r (fun η => (f η).cons (.const n)) ra rb → Arrow (.all r) f ra rb

/-- No statement about the function's own numbers, which are all 0 anyway. -/
def RTy.Bare : RTy g t → Prop
  | .all r    => r.Bare
  | .such _ _ => False
  | _         => True

inductive HasR : Facts g → RCtx g → Expr g t → RTy g t → Prop
  /-- Pure arithmetic has exactly its own value. -/
  | den   : Den e i → HasR Φ rg e (.int fun η v => v = i η 0)
  | denStr : Den e i → HasR Φ rg e (.str fun η n => n = i η 0)
  | bool  : HasR Φ rg (.litBool b) .bool
  | len   : HasR Φ rg x (.str p) → HasR Φ rg (.prim .len x) (.int fun η n => 0 ≤ n ∧ p η n)
  /-- Inside the string the answer is a byte. -/
  | index : HasR Φ rg x (.prod (.str fun _ _ => True) (.int fun η i => 0 ≤ i ∧ i < η .here 0)) →
            HasR Φ rg (.prim .index x) (.int fun _ n => 0 ≤ n ∧ n < 256)
  | var   : HasR Φ rg (.var v) (rg _ v)
  | app   : HasR Φ rg f (.fn ra rb.wk) → HasR Φ rg x ra → HasR Φ rg (.app f x) rb
  /-- If the argument is pure arithmetic, its value is substituted into the refinement of
  the result. -/
  | appDen : HasR Φ rg f (.fn ra rb) → HasR Φ rg x ra → Den x i →
            HasR Φ rg (.app f x) (rb.ren fun η => η.cons (i η))
  | ite   : HasR Φ rg c .bool → HasR Φ rg x r → HasR Φ rg y r → HasR Φ rg (.ite c x y) r
  /-- The branches get to know how the comparison went. -/
  | iteCmp : Den a i → Den b j →
            HasR (fun η => Φ η ∧ f (i η 0) (j η 0) = true) rg x r →
            HasR (fun η => Φ η ∧ f (i η 0) (j η 0) = false) rg y r →
            HasR Φ rg (.ite (.cmp f a b) x y) r
  | cmp   : HasR Φ rg x .top → HasR Φ rg y .top → HasR Φ rg (.cmp f x y) .bool
  | sub   : HasR Φ rg e r → Sub Φ r r' → HasR Φ rg e r'
  | lam   : HasR (Φ.cons ra) (rg.cons ra) b rb → HasR Φ rg (.lam b) (.fn ra rb)
  /-- The body is checked for each case of `R`, but may call itself with the whole of `R`. A
  recursive call may thus choose another `n` (polymorphic recursion). -/
  | recAll {g : Ctx} {a b : Ty} {Φ : Facts g} {rg : RCtx g} {R : RTy g (.fn a b)}
            {e : Expr (a :: .fn a b :: g) b} :
            (∀ ra rb, Arrow R id ra rb →
              HasR ((Φ.cons R).cons ra.wk) ((rg.cons R).cons ra.wk) e
                (rb.ren (IEnv.lift IEnv.tail))) →
            (bare : R.Bare := by trivial) → HasR Φ rg (.recfn e) R
  /-- Valid for every `n` without the program getting to know `n`. -/
  | gen   {g : Ctx} {t : Ty} {Φ : Facts g} {rg : RCtx g} {e : Expr g t} {r : RTy (.int :: g) t} :
            (∀ n : Int, HasR Φ rg e (r.ren fun η => η.cons (.const n))) → HasR Φ rg e (.all r)
  | letE  : HasR Φ rg e ra → HasR (Φ.cons ra) (rg.cons ra) b r.wk → HasR Φ rg (.letE e b) r
  | top   : HasR Φ rg e .top
  | arith : HasR Φ rg x (.int p) → HasR Φ rg y (.int q) →
            (∀ η, Φ η → ∀ m n, p η m → q η n → r η (f m n)) →
            HasR Φ rg (.arith f x y) (.int r)
  | pair  : HasR Φ rg x ra → HasR Φ rg y rb → HasR Φ rg (.pair x y) (.prod ra rb.wk)
  /-- If the first component is pure arithmetic, its value is substituted into the
  refinement of the second. -/
  | pairDen : HasR Φ rg x ra → HasR Φ rg y (rb.ren fun η => η.cons (i η)) → Den x i →
            HasR Φ rg (.pair x y) (.prod ra rb)
  | inl   : HasR Φ rg x ra → HasR Φ rg (.inl x) (.sum ra rb)
  | inr   : HasR Φ rg x rb → HasR Φ rg (.inr x) (.sum ra rb)
  | split : HasR Φ rg e (.prod ra rb) →
            HasR ((Φ.cons ra).cons rb) ((rg.cons ra).cons rb) b r.wk.wk →
            HasR Φ rg (.split e b) r
  | case  : HasR Φ rg e (.sum ra rb) → HasR (Φ.cons ra) (rg.cons ra) x r.wk →
            HasR (Φ.cons rb) (rg.cons rb) y r.wk → HasR Φ rg (.case e x y) r
  | con {d q : Nat} {i : IEnv g → IEnv (Decls.pars d q)} {x : Expr g (Decls.body d)} : HasR Φ rg x (.payload d q i) →
            HasR Φ rg (.con (d := d) x) (.data q i)
  | «open» {d q : Nat} {i : IEnv g → IEnv (Decls.pars d q)} {e : Expr g (.data d)} {b : Expr (Decls.body d :: g) t} {r : RTy g t} :
            HasR Φ rg e (.data (d := d) q i) →
            HasR (Φ.cons (.payload d q i)) (rg.cons (.payload d q i)) b r.wk →
            HasR Φ rg (.open e b) r
  /-- What is opened has known numbers, so the contents must have a shape that gives them. -/
  | openIs {d q : Nat} {i : IEnv g → IEnv (Decls.pars d q)} {e : Expr g (.data d)}
            {b : Expr (Decls.body d :: g) t} {r : RTy g t} {ra : RTy g (Decls.body d)} :
            HasR Φ rg e (.data (d := d) q i) → Den e o →
            Learn (fun η w => Decls.meas d w = o η) (.payload d q i) ra →
            HasR (Φ.cons ra) (rg.cons ra) b r.wk → HasR Φ rg (.open e b) r
  /-- The shape of an expression says something about its own numbers. -/
  | look  : HasR Φ rg e r → Vis e W → (∀ η w, W η w → p η w.obs) → HasR Φ rg e (.such p r)
  /-- Without a known refinement the contents promise only their type. -/
  | openTop : HasR (Φ.cons .top) (rg.cons .top) b r.wk → HasR Φ rg (.open e b) r

omit [Decls] [RDecls] in
theorem IEnv.lift_id : IEnv.lift (a := a) (id : IEnv g → IEnv g) = id := by
  funext η v; cases v <;> rfl

omit [RDecls] in
theorem RTy.ren_id (r : RTy g t) : r.ren id = r := by
  induction r <;> simp_all [RTy.ren, IEnv.lift_id]

/-- The rule for recursion when `R` is an ordinary function type. -/
theorem HasR.recfn {ra : RTy g a} {rb : RTy (a :: g) b}
    (h : HasR ((Φ.cons (.fn ra rb)).cons ra.wk) ((rg.cons (.fn ra rb)).cons ra.wk) e
      (rb.ren (IEnv.lift IEnv.tail))) : HasR Φ rg (.recfn e) (.fn ra rb) := by
  refine .recAll fun _ _ hA => ?_
  cases hA
  rwa [RTy.ren_id, IEnv.lift_id, RTy.ren_id]

/-- A recursive function with the refinement `∀ n. ra → rb`. -/
theorem HasR.recGen {ra : RTy (.int :: g) a} {rb : RTy (a :: .int :: g) b}
    (h : ∀ n : Int, HasR
      ((Φ.cons (.all (.fn ra rb))).cons (RTy.wk (ra.ren fun η => η.cons (.const n))))
      ((rg.cons (.all (.fn ra rb))).cons (RTy.wk (ra.ren fun η => η.cons (.const n)))) e
      ((rb.ren (IEnv.lift fun η => η.cons (.const n))).ren (IEnv.lift IEnv.tail))) :
    HasR Φ rg (.recfn e) (.all (.fn ra rb)) := by
  refine .recAll fun _ _ hA => ?_
  cases hA with
  | all n hA => cases hA; exact h n

/-- A recursive function with the refinement `∀ m n. ra → rb`. -/
theorem HasR.recGen₂ {ra : RTy (.int :: .int :: g) a} {rb : RTy (a :: .int :: .int :: g) b}
    (h : ∀ m n : Int, HasR
      ((Φ.cons (.all (.all (.fn ra rb)))).cons (RTy.wk (ra.ren fun η => IEnv.cons (.const n) (IEnv.cons (.const m) η))))
      ((rg.cons (.all (.all (.fn ra rb)))).cons (RTy.wk (ra.ren fun η => IEnv.cons (.const n) (IEnv.cons (.const m) η)))) e
      ((rb.ren (IEnv.lift fun η => IEnv.cons (.const n) (IEnv.cons (.const m) η))).ren (IEnv.lift IEnv.tail))) :
    HasR Φ rg (.recfn e) (.all (.all (.fn ra rb))) := by
  refine .recAll fun _ _ hA => ?_
  cases hA with
  | all m hA =>
    cases hA with
    | all n hA => cases hA; exact h m n

/-- Choose a value for the bound number. -/
theorem HasR.inst {r : RTy (.int :: g) t} (h : HasR Φ rg e (.all r)) (i : IEnv g → Int) :
    HasR Φ rg e (r.ren fun η => η.cons (.const (i η))) := .sub h (.inst i)

/-- A closed program has the refinement `r`. -/
abbrev Checks (e : Expr [] t) (r : RTy [] t) : Prop := HasR (fun _ => True) .nil e r

/-! ## The step-indexed relation, in ∀-form -/

/-- An interpretation of the refinements of datatypes: `D d q n k v`. -/
abbrev Dom := (d q : Nat) → IEnv (Decls.pars d q) → Nat → Expr [] (.data d) → Prop

/-- The relation, given an interpretation of the datatypes. -/
def SemR (D : Dom) : RTy g t → IEnv g → Nat → Expr [] t → Prop
  | .int p,    η, _, v => ∃ n, v = .litInt n ∧ p η n
  | .bool,     _, _, v => ∃ b, v = .litBool b
  | .str p,    η, _, v => ∃ s, v = .litStr s ∧ p η s.length
  | .fn ra rb, η, k, f => IsVal f ∧
      ∀ j, j ≤ k → ∀ w, SemR D ra η j w → SemE (SemR D rb (η.cons w.obs)) j (.app f w)
  | .prod ra rb, η, k, v =>
      ∃ x y, v = .pair x y ∧ SemR D ra η k x ∧ SemR D rb (η.cons x.obs) k y
  | .sum ra rb, η, k, v =>
      (∃ x, v = .inl x ∧ SemR D ra η k x) ∨ ∃ y, v = .inr y ∧ SemR D rb η k y
  | .data q i, η, k, v => D _ q (i η) k v
  | .all r,    η, k, v => IsVal v ∧ ∀ n, SemR D r (η.cons (.const n)) k v
  | .top,      _, _, v => IsVal v
  | .such p r, η, k, v => SemR D r η k v ∧ p η v.obs

/-! ### The interpretation of datatypes

A refinement may mention itself, so the interpretation must be a fixed point. It exists
because the contents only need to be good at *lower* levels: opening a constructor costs a
step.
-/

def Dom.next (D : Dom) : Dom := fun d q n k v =>
  ∃ x, v = .con x ∧ IsVal x ∧ ∀ j, j < k → SemR D (RDecls.body d q) n j x

def Dom.iter : Nat → Dom
  | 0     => fun _ _ _ _ _ => False
  | n + 1 => (iter n).next

omit [RDecls] in
/-- The relation at level `j` depends only on the interpretation up to `j`. -/
theorem semR_congr {D D' : Dom} (r : RTy g t) :
    ∀ {η j v}, (∀ i, i ≤ j → ∀ d q n v, D d q n i v ↔ D' d q n i v) →
      (SemR D r η j v ↔ SemR D' r η j v) := by
  induction r with
  | int => exact fun _ => .rfl
  | bool => exact fun _ => .rfl
  | str => exact fun _ => .rfl
  | top => exact fun _ => .rfl
  | data => exact fun h => h _ (Nat.le_refl _) _ _ _ _
  | all _ ih => exact fun h => and_congr_right fun _ => forall_congr' fun _ => ih h
  | such _ _ ih => exact fun h => and_congr_left fun _ => ih h
  | fn _ _ iha ihb =>
    intro η j v h
    have ha {i w} (hi : i ≤ j) := iha (η := η) (v := w) fun m hm => h m (Nat.le_trans hm hi)
    have hb {i η w} (hi : i ≤ j) := ihb (η := η) (v := w) fun m hm => h m (Nat.le_trans hm hi)
    exact and_congr_right fun _ =>
      ⟨fun H i hi w hw => (H i hi w ((ha hi).2 hw)).imp fun _ _ hm => (hb (Nat.le_trans hm hi)).1,
       fun H i hi w hw => (H i hi w ((ha hi).1 hw)).imp fun _ _ hm => (hb (Nat.le_trans hm hi)).2⟩
  | prod _ _ iha ihb =>
    exact fun h => exists_congr fun _ => exists_congr fun _ =>
      and_congr_right fun _ => and_congr (iha h) (ihb h)
  | sum _ _ iha ihb =>
    exact fun h => or_congr
      (exists_congr fun _ => and_congr_right fun _ => iha h)
      (exists_congr fun _ => and_congr_right fun _ => ihb h)

theorem Dom.iter_agree (k : Nat) : ∀ {n m}, k < n → k < m →
    ∀ d q i v, iter n d q i k v ↔ iter m d q i k v := by
  induction k using Nat.strongRecOn with
  | ind k ih =>
    intro n m hn hm d q i v
    obtain ⟨n, rfl⟩ : ∃ n', n = n' + 1 := ⟨n - 1, by omega⟩
    obtain ⟨m, rfl⟩ : ∃ m', m = m' + 1 := ⟨m - 1, by omega⟩
    exact exists_congr fun x => and_congr_right fun _ => and_congr_right fun _ =>
      forall_congr' fun j => forall_congr' fun hj =>
        semR_congr _ fun l hl => ih l (by omega) (by omega) (by omega)

def Dom.fix : Dom := fun d q n k v => iter (k + 1) d q n k v

/-- The fixed-point equation. -/
theorem Dom.fix_eq : Dom.fix d q n k v ↔ Dom.fix.next d q n k v :=
  exists_congr fun _ => and_congr_right fun _ => and_congr_right fun _ =>
    forall_congr' fun _ => forall_congr' fun _ =>
      semR_congr _ fun l _ => iter_agree l (by omega) (by omega)

/-- `SemV r η k v`: the value `v` is good for `k` steps for `r`, when the integers are `η`. -/
notation "SemV" => SemR Dom.fix

theorem SemR.isVal {r : RTy g t} (h : SemV r η k v) : IsVal v := by
  induction r with
  | int => obtain ⟨_, rfl, _⟩ := h; exact .int
  | bool => obtain ⟨_, rfl⟩ := h; exact .bool
  | str => obtain ⟨_, rfl, _⟩ := h; exact .str
  | fn => exact h.1
  | prod _ _ iha ihb => obtain ⟨_, _, rfl, hx, hy⟩ := h; exact .pair (iha hx) (ihb hy)
  | sum _ _ iha ihb =>
    rcases h with ⟨_, rfl, h⟩ | ⟨_, rfl, h⟩
    · exact .inl (iha h)
    · exact .inr (ihb h)
  | data => obtain ⟨_, rfl, hx, _⟩ := Dom.fix_eq.1 h; exact .con hx
  | all => exact h.1
  | top => exact h
  | such _ _ ih => exact ih h.1

theorem SemR.mono {r : RTy g t} (h : SemV r η k v) (hj : j ≤ k) : SemV r η j v := by
  induction r with
  | int => exact h
  | bool => exact h
  | str => exact h
  | fn => exact ⟨h.1, fun i hi => h.2 i (Nat.le_trans hi hj)⟩
  | prod _ _ iha ihb =>
    obtain ⟨x, y, e, hx, hy⟩ := h; exact ⟨x, y, e, iha hx, ihb hy⟩
  | sum _ _ iha ihb =>
    exact h.imp (fun ⟨x, e, h⟩ => ⟨x, e, iha h⟩) (fun ⟨x, e, h⟩ => ⟨x, e, ihb h⟩)
  | data =>
    obtain ⟨x, e, hx, h⟩ := Dom.fix_eq.1 h
    exact Dom.fix_eq.2 ⟨x, e, hx, fun i hi => h i (Nat.lt_of_lt_of_le hi hj)⟩
  | all _ ih => exact ⟨h.1, fun n => ih (h.2 n)⟩
  | top => exact h
  | such _ _ ih => exact ⟨ih h.1, h.2⟩

omit [Decls] [RDecls] in
theorem IEnv.lift_cons (f : IEnv d → IEnv g) (n : Obs) (η : IEnv d) :
    IEnv.lift f (η.cons (a := a) n) = (f η).cons n := by
  funext v; cases v <;> rfl

/-- Moving the refinement is the same as moving the environment. -/
theorem semV_ren (r : RTy g t) (f : IEnv d → IEnv g) (η : IEnv d) :
    SemV (r.ren f) η = SemV r (f η) := by
  induction r generalizing d with
  | int => rfl
  | bool => rfl
  | str => rfl
  | top => rfl
  | data => rfl
  | fn _ _ iha ihb => funext k v; simp only [RTy.ren, SemR, iha, ihb, IEnv.lift_cons]
  | prod _ _ iha ihb => funext k v; simp only [RTy.ren, SemR, iha, ihb, IEnv.lift_cons]
  | sum _ _ iha ihb => funext k v; simp only [RTy.ren, SemR, iha, ihb]
  | all _ ih => funext k v; simp only [RTy.ren, SemR, ih, IEnv.lift_cons]
  | such _ _ ih => funext k v; simp only [RTy.ren, SemR, ih]

/-! ## The fundamental lemma -/

omit [Decls] [RDecls] in
theorem byteAt_range {s : List UInt8} {i : Int} (h : 0 ≤ i) (h' : i < s.length) :
    0 ≤ byteAt s i ∧ byteAt s i < 256 := by
  have hi : i.toNat < s.length := by omega
  have := (s[i.toNat]).toNat_lt
  simp only [byteAt, h, ite_true, List.getElem?_eq_getElem hi, Option.elim]
  omega

/-- The numbers in a closing substitution. -/
def Subst.env (σ : Subst g []) : IEnv g := fun p => (σ _ p.var).obs

omit [RDecls] in
theorem Subst.env_pos (σ : Subst g []) (v : Var g t) : σ.env v.pos = (σ _ v).obs := by
  induction v with
  | here => rfl
  | there v ih => exact ih fun _ v => σ _ (.there v)

omit [RDecls] in
theorem Subst.env_cons (σ : Subst g []) (w : Expr [] a) :
    (σ.cons w).env = σ.env.cons w.obs := by
  funext v; cases v <;> rfl

theorem semV_payload (i : IEnv g → IEnv (Decls.pars d q)) (η : IEnv g) :
    SemV (.payload d q i) η = SemV (RDecls.body d q) (i η) := semV_ren _ _ _

theorem semV_wk (r : RTy g t) (σ : Subst g []) (w : Expr [] a) :
    SemV r.wk (σ.cons w).env = SemV r σ.env := semV_ren _ _ _

theorem holds_of_sem [RDecls.Sound] {r : RTy g a} (h : SemV r η k w) :
    r.Holds (η.cons w.obs) := by
  induction r with
  | int => obtain ⟨_, rfl, h⟩ := h; exact h
  | str => obtain ⟨_, rfl, h⟩ := h; exact ⟨h, Int.natCast_nonneg _⟩
  | data => obtain ⟨_, rfl, hx, _⟩ := Dom.fix_eq.1 h; exact RDecls.Sound.inv_ok hx
  | such _ _ ih => exact ⟨ih h.1, h.2⟩
  | _ => trivial

/-- Knowledge about the shape is moved out to the parts. -/
theorem Learn.sound {r r' : RTy g t} (l : Learn W r r') :
    ∀ {η k v}, SemV r η k v → W η v.view → SemV r' η k v := by
  induction l with
  | none => exact fun h _ => h
  | leaf hp => exact fun h w => ⟨h, hp _ _ w⟩
  | prod _ ih =>
    rintro η k _ ⟨x, y, rfl, hx, hy⟩ w
    exact ⟨x, y, rfl, hx, ih hy ⟨_, w, rfl⟩⟩
  | sum _ _ iha ihb =>
    rintro η k _ (⟨x, rfl, hx⟩ | ⟨x, rfl, hx⟩) w
    · exact .inl ⟨x, rfl, iha hx w⟩
    · exact .inr ⟨x, rfl, ihb hx w⟩

/-- Subrefinement is inclusion at each level. The induction is over the level, and within it
over the derivation: `weak` uses the theorem for the contents, which lie lower. -/
theorem Sub.sound [RDecls.Sound] (k : Nat) : ∀ {g t} {Φ : Facts g} {r r' : RTy g t} {η v},
    Sub Φ r r' → Φ η → SemV r η k v → SemV r' η k v := by
  induction k using Nat.strongRecOn with
  | ind n ihn =>
  intro g t Φ r r' η v s hΦ
  suffices H : ∀ k, k ≤ n → SemV r η k v → SemV r' η k v from H n (Nat.le_refl _)
  intro k hk
  induction s generalizing k with
  | base imp => exact fun ⟨n, e, h⟩ => ⟨n, e, imp _ hΦ n h⟩
  | fn _ _ iha ihb =>
    exact fun ⟨hv, h⟩ => ⟨hv, fun j hj w hw =>
      (h j hj w (iha hΦ _ (Nat.le_trans hj hk) hw)).imp
        (fun _ _ hi => ihb (η := IEnv.cons w.obs _) ⟨hΦ, holds_of_sem hw⟩ _ (Nat.le_trans hi (Nat.le_trans hj hk)))⟩
  | bool => exact id
  | str imp => exact fun ⟨s, e, h⟩ => ⟨s, e, imp _ hΦ _ (Int.natCast_nonneg _) h⟩
  | prod _ _ iha ihb => exact fun ⟨x, y, e, hx, hy⟩ =>
    ⟨x, y, e, iha hΦ _ hk hx, ihb (η := IEnv.cons x.obs _) ⟨hΦ, holds_of_sem hx⟩ _ hk hy⟩
  | sum _ _ iha ihb =>
    exact fun h => h.imp (fun ⟨x, e, h⟩ => ⟨x, e, iha hΦ _ hk h⟩)
      (fun ⟨x, e, h⟩ => ⟨x, e, ihb hΦ _ hk h⟩)
  | data h => intro hv; simpa only [SemR, h _ hΦ] using hv
  | weak h =>
    intro hv
    obtain ⟨x, e, hx, hX⟩ := Dom.fix_eq.1 hv
    refine Dom.fix_eq.2 ⟨x, e, hx, fun j hj => ?_⟩
    have := ihn j (Nat.lt_of_lt_of_le hj hk) (η := .nil)
      (RDecls.Sound.weak_ok (h _ hΦ)) trivial (by rw [semV_payload]; exact hX j hj)
    rwa [semV_payload] at this
  | inst i => intro h; rw [semV_ren]; exact h.2 _
  | all _ ih => exact fun h => ⟨h.1, fun n => ih (η := IEnv.cons (.const n) _) hΦ _ hk (h.2 n)⟩
  | top => exact fun h => h.isVal
  | topInt => intro h; cases (show IsVal _ from h); exact ⟨_, rfl, trivial⟩
  | topBool => intro h; cases (show IsVal _ from h); exact ⟨_, rfl⟩
  | topStr => intro h; cases (show IsVal _ from h); exact ⟨_, rfl, trivial⟩
  | topFn => exact fun h => ⟨h, fun _ _ _ _ => .ofTyped _⟩
  | topProd => intro h; cases (show IsVal _ from h) with | pair hx hy => exact ⟨_, _, rfl, hx, hy⟩
  | topSum =>
    intro h
    cases (show IsVal _ from h) with
    | inl hx => exact .inl ⟨_, rfl, hx⟩
    | inr hx => exact .inr ⟨_, rfl, hx⟩
  | drop _ ih => exact fun h => ih hΦ _ hk h.1
  | such _ hp ih => exact fun h => ⟨ih hΦ _ hk h, hp (IEnv.cons _ _) ⟨hΦ, holds_of_sem h⟩⟩

def Good (Φ : Facts g) (rg : RCtx g) (k : Nat) (σ : Subst g []) : Prop :=
  Φ σ.env ∧ ∀ t v, SemV (rg t v) σ.env k (σ t v)

theorem Good.mono {rg : RCtx g} (h : Good Φ rg k σ) (hj : j ≤ k) : Good Φ rg j σ :=
  ⟨h.1, fun t v => (h.2 t v).mono hj⟩

theorem Good.fact {rg : RCtx g} {Ψ : Facts g} (h : Good Φ rg k σ) (hψ : Ψ σ.env) :
    Good (fun η => Φ η ∧ Ψ η) rg k σ := ⟨⟨h.1, hψ⟩, h.2⟩

theorem Good.cons [RDecls.Sound] {rg : RCtx g} {r : RTy g a} (h : Good Φ rg k σ) (hw : SemV r σ.env k w) :
    Good (Φ.cons r) (rg.cons r) k (σ.cons w) := by
  refine ⟨⟨h.1, ?_⟩, ?_⟩
  · rw [Subst.env_cons]; exact holds_of_sem hw
  · intro _ v
    cases v
    · simp only [RCtx.cons, semV_wk]; exact hw
    · simp only [RCtx.cons, semV_wk]; exact h.2 _ _

omit [RDecls] in
theorem IsVal.int_eq {v : Expr [] .int} (h : IsVal v) : v = .litInt (v.obs 0) := by
  cases h; rfl

omit [RDecls] in
theorem Den.sound {e : Expr g t} (d : Den e i) {σ : Subst g []}
    (hσ : ∀ t v, IsVal (σ t v)) :
    SemE (fun _ v => v.obs = i σ.env) k (e.subst σ) := by
  induction d generalizing k with
  | lit => exact .ofVal .int rfl
  | str => exact .ofVal .str rfl
  | @var _ v => exact .ofVal (hσ _ v) (σ.env_pos v).symm
  | len _ ih =>
    refine ih.bind (.prim .len ·) .prim inv_prim ?_
    intro j v _ hv h
    exact .head (.primV hv) fun _ _ => .ofVal .int (by cases hv; exact h)
  | @arith _ _ _ _ f _ _ ihx ihy =>
    refine ihx.bind (.arith f · _) .arith₁ inv_arith₁ ?_
    intro j _ _ hx h
    cases hx; simp only [← h]
    refine ihy.bind (.arith f (.litInt _) ·) (.arith₂ .int) (inv_arith₂ .int) ?_
    intro i _ _ hy h
    cases hy; simp only [← h]
    exact .head .arithV fun _ _ => .ofVal .int rfl

omit [RDecls] in
theorem Den.sound_cmp {x y : Expr g .int} (dx : Den x i) (dy : Den y j) {σ : Subst g []}
    (hσ : ∀ t v, IsVal (σ t v)) :
    SemE (fun _ v => v = .litBool (f (i σ.env 0) (j σ.env 0))) k (.cmp f (x.subst σ) (y.subst σ)) := by
  refine (dx.sound hσ).bind (.cmp f · _) .cmp₁ inv_cmp₁ ?_
  intro _ _ _ hx h
  cases hx; rw [← h]
  refine (dy.sound hσ).bind (.cmp f (.litInt _) ·) (.cmp₂ .int) (inv_cmp₂ .int) ?_
  intro _ _ _ hy h
  cases hy; rw [← h]
  exact .head .cmpV fun _ _ => .ofVal .bool rfl

omit [RDecls] in
theorem Vis.sound {e : Expr g t} (d : Vis e W) {σ : Subst g []} (hσ : ∀ t v, IsVal (σ t v)) :
    SemE (fun _ v => W σ.env v.view) k (e.subst σ) := by
  induction d generalizing k with
  | any => exact (SemE.ofTyped _).imp fun _ _ _ _ => trivial
  | den d => exact d.sound hσ
  | pair _ _ ihx ihy =>
    refine ihx.bind (.pair · _) .pair₁ inv_pair₁ ?_
    intro j x _ hx h
    refine ihy.bind (.pair x ·) (.pair₂ hx) (fun _ => inv_pair₂ hx) ?_
    exact fun _ _ _ hy h' => .ofVal (.pair hx hy) ⟨_, _, rfl, h, h'⟩
  | inl _ ih =>
    refine ih.bind .inl .inl (fun _ => inv_inl) ?_
    exact fun _ _ _ hx h => .ofVal hx.inl ⟨_, rfl, h⟩
  | inr _ ih =>
    refine ih.bind .inr .inr (fun _ => inv_inr) ?_
    exact fun _ _ _ hx h => .ofVal hx.inr ⟨_, rfl, h⟩
  | con _ ih =>
    refine ih.bind .con .con (fun _ => inv_con) ?_
    exact fun _ _ _ hx h => .ofVal hx.con ⟨_, h, rfl⟩

/-- A function that is good for each case of `R` is good for `R`. -/
theorem sem_of_arrows : {d : Ctx} → (R : RTy d (.fn a b)) → R.Bare → (f : IEnv g → IEnv d) → IsVal v →
    (∀ ra rb, Arrow R f ra rb → SemV (.fn ra rb) η k v) → SemV R (f η) k v
  | _, .fn ra rb, _, f, _, H => by
    have := H _ _ .fn
    rwa [← RTy.ren, semV_ren] at this
  | _, .all r, hr, f, hv, H =>
    ⟨hv, fun n => sem_of_arrows r hr (fun η => (f η).cons (.const n)) hv fun _ _ h => H _ _ (.all n h)⟩
  | _, .top, _, _, hv, _ => hv

/-- The Löb step: a recursive function is good at level `k` if it is so at all lower levels,
because each call costs a step. -/
theorem loeb [RDecls.Sound] {rg : RCtx g} {R : RTy g (.fn a b)} {body : Expr (a :: .fn a b :: g) b}
    (bare : R.Bare)
    (ih : ∀ ra rb, Arrow R id ra rb → ∀ k σ,
      Good ((Φ.cons R).cons ra.wk) ((rg.cons R).cons ra.wk) k σ →
      SemE (SemV (rb.ren (IEnv.lift IEnv.tail)) σ.env) k (body.subst σ)) {σ : Subst g []} :
    ∀ k, Good Φ rg k σ → SemV R σ.env k ((Expr.recfn body).subst σ) := by
  intro k
  induction k using Nat.strongRecOn with
  | ind k IH =>
    intro hg
    refine sem_of_arrows R bare id .recfn fun ra rb hA => ?_
    show SemV (.fn ra rb) σ.env k _
    refine ⟨.recfn, fun j hj w hw => .head (.betaRec hw.isVal) fun i hi => ?_⟩
    rw [subst_inst₂]
    have hw' := hw.mono (j := i) (by omega)
    rw [← semV_wk ra σ ((Expr.recfn body).subst σ)] at hw'
    have := ih ra rb hA i _ (((hg.mono (by omega)).cons
      (IH i (by omega) (hg.mono (by omega)))).cons hw')
    rwa [semV_ren, Subst.env_cons, IEnv.lift_cons] at this

theorem fund [RDecls.Sound] {Φ : Facts g} {rg : RCtx g} {e : Expr g t} {r : RTy g t} (d : HasR Φ rg e r) :
    ∀ k σ, Good Φ rg k σ → SemE (SemV r σ.env) k (e.subst σ) := by
  induction d with
  | den d =>
    intro k σ hg
    refine .bindVal (d.sound fun t v => (hg.2 t v).isVal) ?_
    intro j v _ hv h; cases hv; exact ⟨_, rfl, congrFun h 0⟩
  | denStr d =>
    intro k σ hg
    refine .bindVal (d.sound fun t v => (hg.2 t v).isVal) ?_
    intro j v _ hv h; cases hv; exact ⟨_, rfl, congrFun h 0⟩
  | len _ ih =>
    intro k σ hg
    refine (ih k σ hg).bind (.prim .len ·) .prim inv_prim ?_
    rintro j _ _ hv ⟨s, rfl, h⟩
    exact .head (.primV hv) fun _ _ => .ofVal .int ⟨_, rfl, Int.natCast_nonneg _, h⟩
  | index _ ih =>
    intro k σ hg
    refine (ih k σ hg).bind (.prim .index ·) .prim inv_prim ?_
    rintro j _ _ hv ⟨_, _, rfl, ⟨s, rfl, _⟩, ⟨n, rfl, hn⟩⟩
    exact .head (.primV hv) fun _ _ => .ofVal .int ⟨_, rfl, byteAt_range hn.1 hn.2⟩
  | gen _ ih =>
    intro k σ hg
    refine .all fun n => ?_
    have := ih n k σ hg
    rwa [semV_ren] at this
  | bool => exact fun _ _ _ => .ofVal .bool ⟨_, rfl⟩
  | var => exact fun _ _ hg => .ofVal (hg.2 _ _).isVal (hg.2 _ _)
  | sub _ s ih => exact fun k σ hg => (ih k σ hg).imp (fun _ _ _ => s.sound _ hg.1)
  | app _ _ ihf ihx =>
    intro k σ hg
    refine (ihf k σ hg).bind (.app · _) .app₁ inv_app₁ ?_
    intro j f hj hf hF
    refine (ihx j σ (hg.mono hj)).bind (.app f ·) (.app₂ hf) (inv_app₂ hf) ?_
    intro i w hi _ hw
    have := hF.2 i hi w hw
    rwa [RTy.wk, semV_ren] at this
  | appDen _ _ d ihf ihx =>
    intro k σ hg
    refine (ihf k σ hg).bind (.app · _) .app₁ inv_app₁ ?_
    intro j f hj hf hF
    refine ((ihx j σ (hg.mono hj)).and (d.sound fun t v => (hg.2 t v).isVal)).bind
      (.app f ·) (.app₂ hf) (inv_app₂ hf) ?_
    rintro i w hi _ ⟨hw, h⟩
    rw [semV_ren, ← h]
    exact hF.2 i hi _ hw
  | ite _ _ _ ihc ihx ihy =>
    intro k σ hg
    refine (ihc k σ hg).bind (.ite · _ _) .ite inv_ite ?_
    rintro j _ hj _ ⟨b, rfl⟩
    cases b
    · exact .head .iteF fun i hi => ihy i σ (hg.mono (by omega))
    · exact .head .iteT fun i hi => ihx i σ (hg.mono (by omega))
  | @iteCmp _ _ _ _ _ _ _ f _ _ _ _ dx dy _ _ ihx ihy =>
    intro k σ hg
    refine (dx.sound_cmp (f := f) dy fun t v => (hg.2 t v).isVal).bind
      (.ite · _ _) .ite inv_ite ?_
    rintro j _ hj _ rfl
    have hg := hg.mono hj
    generalize hf : f _ _ = b
    cases b
    · exact .head .iteF fun i hi => ihy i σ ((hg.mono (by omega)).fact hf)
    · exact .head .iteT fun i hi => ihx i σ ((hg.mono (by omega)).fact hf)
  | cmp _ _ ihx ihy =>
    intro k σ hg
    refine (ihx k σ hg).bind (.cmp _ · _) .cmp₁ inv_cmp₁ ?_
    intro j x hj hx _
    refine (ihy j σ (hg.mono hj)).bind (.cmp _ x ·) (.cmp₂ hx) (inv_cmp₂ hx) ?_
    intro i y _ hy _
    cases hx; cases hy
    exact .head .cmpV fun _ _ => .ofVal .bool ⟨_, rfl⟩
  | letE _ _ ihe ihb =>
    intro k σ hg
    refine (ihe k σ hg).bind (.letE · _) .letE inv_let ?_
    intro j v hj hv hV
    refine .head (.letV hv) fun i hi => ?_
    have := ihb i _ ((hg.mono (by omega)).cons (hV.mono (by omega)))
    rwa [semV_wk, ← subst_inst] at this
  | lam _ ih =>
    intro k σ hg
    refine .ofVal .lam ⟨.lam, fun j hj w hw => .head (.beta hw.isVal) fun i hi => ?_⟩
    have := ih i _ ((hg.mono (by omega)).cons (hw.mono (by omega)))
    rwa [Subst.env_cons, ← subst_inst] at this
  | recAll _ hR ih => exact fun k _ hg => .ofVal .recfn (loeb hR ih k hg)
  | top => exact fun _ _ _ => .ofTyped _
  | @arith _ _ _ _ _ _ _ _ f _ _ himp ihx ihy =>
    intro k σ hg
    refine (ihx k σ hg).bind (.arith f · _) .arith₁ inv_arith₁ ?_
    rintro j _ hj hx ⟨m, rfl, hm⟩
    refine (ihy j σ (hg.mono hj)).bind (.arith f (.litInt m) ·) (.arith₂ hx) (inv_arith₂ hx) ?_
    rintro i _ _ _ ⟨n, rfl, hn⟩
    exact .head .arithV fun _ _ => .ofVal .int ⟨_, rfl, himp _ hg.1 m n hm hn⟩
  | pair _ _ ihx ihy =>
    intro k σ hg
    refine (ihx k σ hg).bind (.pair · _) .pair₁ inv_pair₁ ?_
    intro j x hj hx hX
    refine (ihy j σ (hg.mono hj)).bind (.pair x ·) (.pair₂ hx) (fun _ => inv_pair₂ hx) ?_
    refine fun i y hi hy hY => .ofVal (.pair hx hy) ⟨_, _, rfl, hX.mono hi, ?_⟩
    show SemV (RTy.wk _) _ _ _
    rwa [RTy.wk, semV_ren]
  | pairDen _ _ d ihx ihy =>
    intro k σ hg
    refine ((ihx k σ hg).and (d.sound fun t v => (hg.2 t v).isVal)).bind
      (.pair · _) .pair₁ inv_pair₁ ?_
    rintro j _ hj hx ⟨hX, h⟩
    refine (ihy j σ (hg.mono hj)).bind (.pair _ ·) (.pair₂ hx) (fun _ => inv_pair₂ hx) ?_
    intro i y hi hy hY
    rw [semV_ren, ← h] at hY
    exact .ofVal (.pair hx hy) ⟨_, _, rfl, hX.mono hi, hY⟩
  | inl _ ih =>
    intro k σ hg
    refine (ih k σ hg).bind .inl .inl (fun _ => inv_inl) ?_
    exact fun _ _ _ h hX => .ofVal h.inl (.inl ⟨_, rfl, hX⟩)
  | inr _ ih =>
    intro k σ hg
    refine (ih k σ hg).bind .inr .inr (fun _ => inv_inr) ?_
    exact fun _ _ _ h hX => .ofVal h.inr (.inr ⟨_, rfl, hX⟩)
  | split _ _ ihe ihb =>
    intro k σ hg
    refine (ihe k σ hg).bind (.split · _) .split inv_split ?_
    rintro j _ hj _ ⟨x, y, rfl, hx, hy⟩
    refine .head (.splitV hx.isVal hy.isVal) fun i hi => ?_
    have hy' := hy.mono (j := i) (by omega)
    change SemV _ _ _ _ at hy'
    rw [← Subst.env_cons] at hy'
    have := ihb i _ (((hg.mono (by omega)).cons (hx.mono (by omega))).cons hy')
    rwa [semV_wk, semV_wk, ← subst_inst₂] at this
  | case _ _ _ ihe ihx ihy =>
    intro k σ hg
    refine (ihe k σ hg).bind (.case · _ _) .case inv_case ?_
    rintro j _ hj _ (⟨x, rfl, hx⟩ | ⟨x, rfl, hx⟩)
    · refine .head (.caseL hx.isVal) fun i hi => ?_
      have := ihx i _ ((hg.mono (by omega)).cons (hx.mono (by omega)))
      rwa [semV_wk, ← subst_inst] at this
    · refine .head (.caseR hx.isVal) fun i hi => ?_
      have := ihy i _ ((hg.mono (by omega)).cons (hx.mono (by omega)))
      rwa [semV_wk, ← subst_inst] at this
  | con _ ih =>
    intro k σ hg
    refine (ih k σ hg).bind .con .con (fun _ => inv_con) ?_
    intro j x _ hx hX
    rw [semV_payload] at hX
    exact .ofVal hx.con (Dom.fix_eq.2 ⟨x, rfl, hx, fun i hi => SemR.mono hX (Nat.le_of_lt hi)⟩)
  | «open» _ _ ihe ihb =>
    intro k σ hg
    refine (ihe k σ hg).bind (.open · _) .open inv_open ?_
    intro j v hj _ hV
    obtain ⟨x, rfl, hx, hX⟩ := Dom.fix_eq.1 hV
    refine .head (.openV hx) fun i hi => ?_
    have hX : SemV _ _ _ _ := hX i (by omega)
    rw [← semV_payload] at hX
    have := ihb i _ ((hg.mono (by omega)).cons hX)
    rwa [semV_wk, ← subst_inst] at this
  | openIs _ d l _ ihe ihb =>
    intro k σ hg
    refine ((ihe k σ hg).and (d.sound fun t v => (hg.2 t v).isVal)).bind
      (.open · _) .open inv_open ?_
    rintro j v hj _ ⟨hV, ho⟩
    obtain ⟨x, rfl, hx, hX⟩ := Dom.fix_eq.1 hV
    refine .head (.openV hx) fun i hi => ?_
    have hX : SemV _ _ _ _ := hX i (by omega)
    rw [← semV_payload] at hX
    have := ihb i _ ((hg.mono (by omega)).cons (l.sound hX ho))
    rwa [semV_wk, ← subst_inst] at this
  | look _ d hp ih =>
    exact fun k σ hg => (ih k σ hg).and
      ((d.sound fun t v => (hg.2 t v).isVal).imp fun _ _ _ h => hp _ _ h)
  | openTop _ ihb =>
    intro k σ hg
    refine (SemE.ofTyped _).bind (.open · _) .open inv_open ?_
    intro j v hj hv _
    cases hv with
    | con hx =>
      refine .head (.openV hx) fun i hi => ?_
      have := ihb i _ ((hg.mono (by omega)).cons (r := .top) hx)
      rwa [semV_wk, ← subst_inst] at this

/-! ## Corollaries -/

/-- Safety: a well-refined closed program never gets stuck, and every value it reaches
satisfies its refinement at all levels. -/
theorem safety [RDecls.Sound] {e e' : Expr [] t} {r : RTy [] t} (d : Checks e r) (hs : Steps j e e') :
    (IsVal e' ∧ ∀ k, SemV r .nil k e') ∨ ∃ e'', Step e' e'' := by
  have hη : (Subst.id (g := [])).env = IEnv.nil := by funext v; nomatch v
  have key (k) := fund d (j + k) Subst.id ⟨trivial, fun _ v => nomatch v⟩ j e' (by omega)
    (by rwa [Expr.subst_id])
  rw [hη] at key
  rcases progress e' with hv | h
  · refine .inl ⟨hv, fun k => ?_⟩
    rcases key k with ⟨_, h⟩ | ⟨_, s⟩
    · rwa [Nat.add_sub_cancel_left] at h
    · exact (hv.no_step s).elim
  · exact .inr h

/-- What a user cares about: the answer satisfies the predicate. -/
theorem int_sound [RDecls.Sound] {e : Expr [] .int} (d : Checks e (.int p))
    (hs : Steps j e (.litInt n)) : p .nil n := by
  rcases safety d hs with ⟨_, h⟩ | ⟨_, s⟩
  · obtain ⟨m, hm, h⟩ := h 0
    cases hm; exact h
  · cases s

/-! ## Examples -/

namespace Examples

abbrev anyInt : RTy g .int := .int fun _ _ => True
abbrev x₀ : Var (a :: g) a := .here
abbrev x₁ : Var (b :: a :: g) a := .there .here
abbrev p₀ : Pos (a :: g) := .here
abbrev p₁ : Pos (b :: a :: g) := .there .here
def lt (a b : Int) : Bool := decide (a < b)
def le (a b : Int) : Bool := decide (a ≤ b)

/-- `fn max(x, y) = if x < y then y else x` -/
def max : Expr [] (.fn .int (.fn .int .int)) :=
  .lam (.lam (.ite (.cmp lt (.var x₁) (.var x₀)) (.var x₀) (.var x₁)))

/-- `(x : Int) → (y : Int) → {v : Int | x ≤ v ∧ y ≤ v}` -/
theorem max_ok : Checks max
    (.fn anyInt (.fn anyInt (.int fun η v => η p₁ 0 ≤ v ∧ η p₀ 0 ≤ v))) := by
  refine .lam (.lam (.iteCmp .var .var (.sub (.den .var) (.base ?_)) (.sub (.den .var) (.base ?_))))
  all_goals
    intro η h n hn
    have := h.2
    simp only [lt, decide_eq_true_eq, decide_eq_false_iff_not] at this
    simp only [Var.pos, p₀, p₁] at this hn ⊢
    omega

/-- `fn sum(n) = if n <= 0 then 0 else n + sum(n - 1)` -/
def sum : Expr [] (.fn .int .int) :=
  .recfn (.ite (.cmp le (.var x₀) (.litInt 0)) (.litInt 0)
    (.arith (· + ·) (.var x₀) (.app (.var x₁) (.arith (· - ·) (.var x₀) (.litInt 1)))))

/-- `(n : Int) → {v : Int | n ≤ v}`. The else branch needs both the condition `0 < n` and
the promise about the recursive call, `n - 1 ≤ sum(n - 1)`. -/
theorem sum_ok : Checks sum (.fn anyInt (.int fun η v => η p₀ 0 ≤ v)) := by
  refine .recfn (.iteCmp .var .lit (.sub (.den .lit) (.base ?_))
    (.arith (.den .var)
      (.appDen (rb := .int fun η v => η p₀ 0 ≤ v) .var (.sub (.den (.arith .var .lit)) (.base fun _ _ _ _ => trivial))
        (.arith .var .lit)) ?_))
  · intro η h n hn
    have := h.2
    simp only [le, decide_eq_true_eq] at this
    simp only [IEnv.lift, Var.pos, p₀] at this ⊢
    omega
  · intro η h m n hm hn
    have := h.2
    simp only [le, decide_eq_false_iff_not] at this
    simp only [IEnv.lift, IEnv.cons, Obs.const, Var.pos, p₀] at this hm hn ⊢
    omega

end Examples

/-! ## The ∀-form is not empty -/

/-- `fn f(x) = f(x)`, called with 0. -/
def loop : Expr [] .int :=
  .app (.recfn (a := .int) (.app (.var (.there .here)) (.var .here))) (.litInt 0)

/-- It even has the refinement `{v : Int | false}`. -/
theorem loop_typed : Checks loop (.int fun _ _ => False) :=
  .app (ra := .top) (rb := .int fun _ _ => False)
    (.recfn (.app (ra := .top) (rb := .int fun _ _ => False)
      (.var (v := .there .here)) .top)) .top

omit [RDecls] in
theorem loop_step : Step loop loop := .betaRec .int

/-- The ∃-form (total correctness) is therefore false as soon as the language has recursion. -/
theorem exists_form_fails [RDecls.Sound] :
    ¬ ∀ {t} {e : Expr [] t} {r : RTy [] t}, Checks e r →
      ∃ j v, Steps j e v ∧ IsVal v ∧ SemV r .nil 0 v := by
  intro h
  obtain ⟨_, _, _, _, _, _, h⟩ := h loop_typed
  exact h

end Proof.Lark
