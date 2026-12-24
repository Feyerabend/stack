/-!
# The core of Lark, with recursion and datatypes

Follows `lark-typing.lcore` and `lark-step.lcore`, with two deliberate differences:

* `recfn` is new: `fn f(x) = …` where `f` may call itself.
* `beta` requires the argument to be a value. The lcore file lacks that requirement.

There are no datatypes in the lcore files. A declaration

    type List = Nil | Cons(Int, List)

becomes a name `d` with the body `Decls.body d = unit + (int × data d)`. Constructors are
built from `inl`, `inr`, `pair` and `con`, and `match` from `open`, `case` and `split`. The
body may mention `d` itself, also inside function types.

A string is a sequence of bytes, as in `comp/dev/08/src/cek.py`. The built-in string
functions are `Prim`, with a single argument: several arguments become a pair.
-/

namespace Proof.Lark

inductive Ty
  | int | float | bool | str | unit
  | fn (a b : Ty)
  | prod (a b : Ty)
  | sum (a b : Ty)
  /-- A declared datatype, referred to by its number. -/
  | data (d : Nat)

/-- The numbers that refinements see of a value. For `Int` they are all the number itself,
for `String` all the length, and for a datatype number `m` is measure number `m` of the
value. -/
abbrev Obs := Nat → Int

/-- The shape of a value, as far as a measure may look: the constructors and the numbers.
What lies in an inner datatype is visible only through its measures, so a measure is
structural. -/
inductive View
  | num  (o : Obs)
  | pair (a b : View)
  | inl  (a : View)
  | inr  (a : View)

/-- Only numbers and datatypes have numbers of their own. -/
def View.obs : View → Obs
  | .num o => o
  | _      => fun _ => 0

/-- The type declarations of the program. All theorems hold for any declarations. -/
class Decls where
  body : Nat → Ty
  /-- `meas d w`: the measures of a value of the datatype `d` whose contents have the shape `w`. -/
  meas : Nat → View → Obs := fun _ _ _ => 0
  /-- The parameters of refinement number `q` of the datatype `d`. Only the refinements in
  `Proof.Descend` use them. -/
  pars : (d q : Nat) → List Ty := fun _ _ => [.int]

variable [Decls]

abbrev Ctx := List Ty

inductive Var : Ctx → Ty → Type
  | here  : Var (t :: g) t
  | there : Var g t → Var (s :: g) t

/-- The built-in string functions. -/
inductive Prim : Ty → Ty → Type
  /-- `string_length` -/
  | len : Prim .str .int
  /-- `string_index`: a byte, or `-1` outside the string. -/
  | index : Prim (.prod .str .int) .int
  /-- `string_slice`: the bounds are moved into the string. -/
  | slice : Prim (.prod .str (.prod .int .int)) .str
  /-- `+` on strings -/
  | cat : Prim (.prod .str .str) .str
  /-- `char_to_string` -/
  | chr : Prim .int .str
  /-- `==`, `<` and other comparisons of strings -/
  | scmp (f : List UInt8 → List UInt8 → Bool) : Prim (.prod .str .str) .bool

inductive Expr : Ctx → Ty → Type
  | litInt  (n : Int)  : Expr g .int
  | litFlt             : Expr g .float
  | litBool (b : Bool) : Expr g .bool
  | litStr (s : List UInt8) : Expr g .str
  | unit               : Expr g .unit
  | var   : Var g t → Expr g t
  | lam   : Expr (a :: g) b → Expr g (.fn a b)
  /-- Index 0 is the argument, index 1 is the function itself. -/
  | recfn : Expr (a :: .fn a b :: g) b → Expr g (.fn a b)
  | app   : Expr g (.fn a b) → Expr g a → Expr g b
  | letE  : Expr g a → Expr (a :: g) b → Expr g b
  | ite   : Expr g .bool → Expr g t → Expr g t → Expr g t
  /-- `+`, `-`, `*` and other arithmetic on integers. -/
  | arith (f : Int → Int → Int)  : Expr g .int → Expr g .int → Expr g .int
  /-- `<`, `<=`, `==` and other comparisons of integers. -/
  | cmp   (f : Int → Int → Bool) : Expr g .int → Expr g .int → Expr g .bool
  | prim  (p : Prim a b) : Expr g a → Expr g b
  | pair  : Expr g a → Expr g b → Expr g (.prod a b)
  | inl   : Expr g a → Expr g (.sum a b)
  | inr   : Expr g b → Expr g (.sum a b)
  | con   : Expr g (Decls.body d) → Expr g (.data d)
  /-- Index 0 is the second component, index 1 is the first. -/
  | split : Expr g (.prod a b) → Expr (b :: a :: g) t → Expr g t
  | case  : Expr g (.sum a b) → Expr (a :: g) t → Expr (b :: g) t → Expr g t
  | «open»  : Expr g (.data d) → Expr (Decls.body d :: g) t → Expr g t

/-! ## Renaming and substitution -/

abbrev Ren (g d : Ctx) := ∀ t, Var g t → Var d t
abbrev Subst (g d : Ctx) := ∀ t, Var g t → Expr d t

def Ren.lift (r : Ren g d) : Ren (s :: g) (s :: d)
  | _, .here    => .here
  | _, .there v => .there (r _ v)

def Expr.rename (r : Ren g d) : Expr g t → Expr d t
  | .litInt n  => .litInt n
  | .litFlt    => .litFlt
  | .litBool b => .litBool b
  | .litStr s  => .litStr s
  | .unit      => .unit
  | .var v     => .var (r _ v)
  | .lam b     => .lam (b.rename r.lift)
  | .recfn b   => .recfn (b.rename r.lift.lift)
  | .app f x   => .app (f.rename r) (x.rename r)
  | .letE e b  => .letE (e.rename r) (b.rename r.lift)
  | .ite c x y => .ite (c.rename r) (x.rename r) (y.rename r)
  | .arith f x y => .arith f (x.rename r) (y.rename r)
  | .cmp f x y => .cmp f (x.rename r) (y.rename r)
  | .prim p x  => .prim p (x.rename r)
  | .pair x y  => .pair (x.rename r) (y.rename r)
  | .inl x     => .inl (x.rename r)
  | .inr x     => .inr (x.rename r)
  | .con x     => .con (x.rename r)
  | .split e b => .split (e.rename r) (b.rename r.lift.lift)
  | .case e x y => .case (e.rename r) (x.rename r.lift) (y.rename r.lift)
  | .open e b  => .open (e.rename r) (b.rename r.lift)

def Ren.wk : Ren g (s :: g) := fun _ v => .there v

def Subst.lift (σ : Subst g d) : Subst (s :: g) (s :: d)
  | _, .here    => .var .here
  | _, .there v => (σ _ v).rename Ren.wk

def Expr.subst (σ : Subst g d) : Expr g t → Expr d t
  | .litInt n  => .litInt n
  | .litFlt    => .litFlt
  | .litBool b => .litBool b
  | .litStr s  => .litStr s
  | .unit      => .unit
  | .var v     => σ _ v
  | .lam b     => .lam (b.subst σ.lift)
  | .recfn b   => .recfn (b.subst σ.lift.lift)
  | .app f x   => .app (f.subst σ) (x.subst σ)
  | .letE e b  => .letE (e.subst σ) (b.subst σ.lift)
  | .ite c x y => .ite (c.subst σ) (x.subst σ) (y.subst σ)
  | .arith f x y => .arith f (x.subst σ) (y.subst σ)
  | .cmp f x y => .cmp f (x.subst σ) (y.subst σ)
  | .prim p x  => .prim p (x.subst σ)
  | .pair x y  => .pair (x.subst σ) (y.subst σ)
  | .inl x     => .inl (x.subst σ)
  | .inr x     => .inr (x.subst σ)
  | .con x     => .con (x.subst σ)
  | .split e b => .split (e.subst σ) (b.subst σ.lift.lift)
  | .case e x y => .case (e.subst σ) (x.subst σ.lift) (y.subst σ.lift)
  | .open e b  => .open (e.subst σ) (b.subst σ.lift)

def Subst.id : Subst g g := fun _ v => .var v

def Subst.cons (e : Expr d s) (σ : Subst g d) : Subst (s :: g) d
  | _, .here    => e
  | _, .there v => σ _ v

/-! ## Fusion: corresponds to the σ-pile in `lark-subst.lcore` -/

theorem Subst.lift_id : (Subst.id (g := g)).lift (s := s) = Subst.id := by
  funext _ v; cases v <;> rfl

theorem Expr.subst_id (e : Expr g t) : e.subst Subst.id = e := by
  induction e <;> simp_all [Expr.subst, Subst.lift_id] <;> rfl

theorem rename_rename (r : Ren g d) (q : Ren d k) (e : Expr g t) :
    (e.rename r).rename q = e.rename (fun _ v => q _ (r _ v)) := by
  have lift {g d k s} (r : Ren g d) (q : Ren d k) :
      (fun t v => q.lift (s := s) t (r.lift t v)) = Ren.lift (fun _ v => q _ (r _ v)) := by
    funext _ v; cases v <;> rfl
  induction e generalizing d k <;> simp_all [Expr.rename]

theorem subst_rename (r : Ren g d) (σ : Subst d k) (e : Expr g t) :
    (e.rename r).subst σ = e.subst (fun _ v => σ _ (r _ v)) := by
  have lift {g d k s} (r : Ren g d) (σ : Subst d k) :
      (fun t v => σ.lift (s := s) t (r.lift t v)) = Subst.lift (fun _ v => σ _ (r _ v)) := by
    funext _ v; cases v <;> rfl
  induction e generalizing d k <;> simp_all [Expr.rename, Expr.subst]

theorem rename_subst (σ : Subst g d) (q : Ren d k) (e : Expr g t) :
    (e.subst σ).rename q = e.subst (fun _ v => (σ _ v).rename q) := by
  have lift {g d k s} (σ : Subst g d) (q : Ren d k) :
      (fun t v => (σ.lift (s := s) t v).rename q.lift)
        = Subst.lift (fun _ v => (σ _ v).rename q) := by
    funext _ v
    cases v
    · rfl
    · simp only [Subst.lift, rename_rename]; rfl
  induction e generalizing d k <;> simp_all [Expr.rename, Expr.subst]

theorem subst_subst (σ : Subst g d) (τ : Subst d k) (e : Expr g t) :
    (e.subst σ).subst τ = e.subst (fun _ v => (σ _ v).subst τ) := by
  have lift {g d k s} (σ : Subst g d) (τ : Subst d k) :
      (fun t v => (σ.lift (s := s) t v).subst τ.lift)
        = Subst.lift (fun _ v => (σ _ v).subst τ) := by
    funext _ v
    cases v
    · rfl
    · simp only [Subst.lift, subst_rename, rename_subst]; rfl
  induction e generalizing d k <;> simp_all [Expr.subst]

theorem subst_wk_cons (e : Expr g t) (w : Expr d s) (σ : Subst g d) :
    (e.rename Ren.wk).subst (σ.cons w) = e.subst σ := by
  rw [subst_rename]; rfl

/-- Replace the innermost variable. -/
def Expr.inst (b : Expr (a :: g) t) (w : Expr g a) : Expr g t :=
  b.subst (Subst.id.cons w)

/-- Replace the argument and the function itself. -/
def Expr.inst₂ (b : Expr (a :: s :: g) t) (w : Expr g a) (f : Expr g s) : Expr g t :=
  b.subst ((Subst.id.cons f).cons w)

theorem subst_inst (σ : Subst g d) (b : Expr (a :: g) t) (w : Expr d a) :
    (b.subst σ.lift).inst w = b.subst (σ.cons w) := by
  unfold Expr.inst
  rw [subst_subst]
  congr 1
  funext _ v
  cases v
  · rfl
  · simp only [Subst.lift, subst_wk_cons, Expr.subst_id]; rfl

theorem subst_inst₂ (σ : Subst g d) (b : Expr (a :: s :: g) t)
    (w : Expr d a) (f : Expr d s) :
    (b.subst σ.lift.lift).inst₂ w f = b.subst ((σ.cons f).cons w) := by
  unfold Expr.inst₂
  rw [subst_subst]
  congr 1
  funext _ v
  cases v with
  | here => rfl
  | there v =>
    cases v
    · rfl
    · simp only [Subst.lift, subst_wk_cons, Expr.subst_id]; rfl

/-! ## Reduction -/

inductive IsVal : Expr [] t → Prop
  | int   : IsVal (.litInt n)
  | flt   : IsVal .litFlt
  | bool  : IsVal (.litBool b)
  | str   : IsVal (.litStr s)
  | unit  : IsVal .unit
  | lam   : IsVal (.lam b)
  | recfn : IsVal (.recfn b)
  | pair  : IsVal x → IsVal y → IsVal (.pair x y)
  | inl   : IsVal x → IsVal (.inl x)
  | inr   : IsVal x → IsVal (.inr x)
  | con   : IsVal x → IsVal (.con x)

/-- `s[i]`, or `-1`. -/
def byteAt (s : List UInt8) (i : Int) : Int :=
  if 0 ≤ i then (s[i.toNat]?).elim (-1) (·.toNat) else -1

/-- `s[a:b]` with the bounds moved into the string. -/
def slice (s : List UInt8) (a b : Int) : List UInt8 :=
  (s.take b.toNat).drop a.toNat

/-- The number in an integer value. -/
def Expr.toInt : Expr [] t → Int
  | .litInt n => n
  | _         => 0

def Expr.view : Expr g t → View
  | .litInt n       => .num fun _ => n
  | .litStr s       => .num fun _ => s.length
  | .pair x y       => .pair x.view y.view
  | .inl x          => .inl x.view
  | .inr x          => .inr x.view
  | .con (d := d) x => .num (Decls.meas d x.view)
  | _               => .num fun _ => 0

/-- The numbers that refinements see of a value. -/
def Expr.obs (e : Expr g t) : Obs := e.view.obs

def Expr.bytes : Expr [] t → List UInt8
  | .litStr s => s
  | _         => []

def Expr.fst : Expr [] t → (a : Ty) × Expr [] a
  | .pair x _ => ⟨_, x⟩
  | _         => ⟨_, .unit⟩

def Expr.snd : Expr [] t → (a : Ty) × Expr [] a
  | .pair _ y => ⟨_, y⟩
  | _         => ⟨_, .unit⟩

/-- What a built-in function answers for a value. -/
def Prim.eval : Prim a b → Expr [] a → Expr [] b
  | .len, x    => .litInt x.bytes.length
  | .index, x  => .litInt (byteAt x.fst.2.bytes x.snd.2.toInt)
  | .slice, x  => .litStr (Lark.slice x.fst.2.bytes x.snd.2.fst.2.toInt x.snd.2.snd.2.toInt)
  | .cat, x    => .litStr (x.fst.2.bytes ++ x.snd.2.bytes)
  | .chr, x    => .litStr [UInt8.ofNat (x.toInt % 256).toNat]
  | .scmp f, x => .litBool (f x.fst.2.bytes x.snd.2.bytes)

theorem Prim.eval_isVal (p : Prim a b) (x : Expr [] a) : IsVal (p.eval x) := by
  cases p <;> constructor

inductive Step : Expr [] t → Expr [] t → Prop
  | beta    : IsVal x → Step (.app (.lam b) x) (b.inst x)
  | betaRec : IsVal x → Step (.app (.recfn b) x) (b.inst₂ x (.recfn b))
  | iteT    : Step (.ite (.litBool true) x y) x
  | iteF    : Step (.ite (.litBool false) x y) y
  | letV    : IsVal e → Step (.letE e b) (b.inst e)
  | app₁    : Step f f' → Step (.app f x) (.app f' x)
  | app₂    : IsVal f → Step x x' → Step (.app f x) (.app f x')
  | ite     : Step c c' → Step (.ite c x y) (.ite c' x y)
  | letE    : Step e e' → Step (.letE e b) (.letE e' b)
  | arithV  : Step (.arith f (.litInt m) (.litInt n)) (.litInt (f m n))
  | cmpV    : Step (.cmp f (.litInt m) (.litInt n)) (.litBool (f m n))
  | arith₁  : Step x x' → Step (.arith f x y) (.arith f x' y)
  | arith₂  : IsVal x → Step y y' → Step (.arith f x y) (.arith f x y')
  | cmp₁  : Step x x' → Step (.cmp f x y) (.cmp f x' y)
  | cmp₂  : IsVal x → Step y y' → Step (.cmp f x y) (.cmp f x y')
  | primV   : IsVal x → Step (.prim p x) (p.eval x)
  | prim    : Step x x' → Step (.prim p x) (.prim p x')
  | splitV  : IsVal x → IsVal y → Step (.split (.pair x y) b) (b.inst₂ y x)
  | caseL   : IsVal x → Step (.case (.inl x) l r) (l.inst x)
  | caseR   : IsVal x → Step (.case (.inr x) l r) (r.inst x)
  | openV   : IsVal x → Step (.open (.con x) b) (b.inst x)
  | pair₁   : Step x x' → Step (.pair x y) (.pair x' y)
  | pair₂   : IsVal x → Step y y' → Step (.pair x y) (.pair x y')
  | inl     : Step x x' → Step (.inl x) (.inl x')
  | inr     : Step x x' → Step (.inr x) (.inr x')
  | con     : Step x x' → Step (.con x) (.con x')
  | split   : Step e e' → Step (.split e b) (.split e' b)
  | case    : Step e e' → Step (.case e l r) (.case e' l r)
  | «open»  : Step e e' → Step (.open e b) (.open e' b)

theorem IsVal.no_step {e e' : Expr [] t} (h : IsVal e) : ¬ Step e e' := by
  induction h with
  | pair _ _ ihx ihy => intro s; cases s with
    | pair₁ s => exact ihx s
    | pair₂ _ s => exact ihy s
  | inl _ ih => intro s; cases s with | inl s => exact ih s
  | inr _ ih => intro s; cases s with | inr s => exact ih s
  | con _ ih => intro s; cases s with | con s => exact ih s
  | _ => intro s; cases s

/-- General progress. `lark-step.lcore` does not attempt to prove it, because lcore cannot
refine the index `g` to `empty` in an elimination. -/
theorem progress : (e : Expr [] t) → IsVal e ∨ ∃ e', Step e e'
  | .litInt _  => .inl .int
  | .litFlt    => .inl .flt
  | .litBool _ => .inl .bool
  | .litStr _  => .inl .str
  | .unit      => .inl .unit
  | .lam _     => .inl .lam
  | .recfn _   => .inl .recfn
  | .app f x   => .inr <| by
      rcases progress f with hf | ⟨_, s⟩
      · rcases progress x with hx | ⟨_, s⟩
        · cases hf
          · exact ⟨_, .beta hx⟩
          · exact ⟨_, .betaRec hx⟩
        · exact ⟨_, .app₂ hf s⟩
      · exact ⟨_, .app₁ s⟩
  | .letE e _  => .inr <| by
      rcases progress e with h | ⟨_, s⟩
      · exact ⟨_, .letV h⟩
      · exact ⟨_, .letE s⟩
  | .ite c _ _ => .inr <| by
      rcases progress c with h | ⟨_, s⟩
      · cases h with | @bool b => cases b
                                  · exact ⟨_, .iteF⟩
                                  · exact ⟨_, .iteT⟩
      · exact ⟨_, .ite s⟩
  | .arith _ x y => .inr <| by
      rcases progress x with hx | ⟨_, s⟩
      · rcases progress y with hy | ⟨_, s⟩
        · cases hx; cases hy; exact ⟨_, .arithV⟩
        · exact ⟨_, .arith₂ hx s⟩
      · exact ⟨_, .arith₁ s⟩
  | .cmp _ x y => .inr <| by
      rcases progress x with hx | ⟨_, s⟩
      · rcases progress y with hy | ⟨_, s⟩
        · cases hx; cases hy; exact ⟨_, .cmpV⟩
        · exact ⟨_, .cmp₂ hx s⟩
      · exact ⟨_, .cmp₁ s⟩
  | .prim _ x  => .inr <| by
      rcases progress x with hx | ⟨_, s⟩
      · exact ⟨_, .primV hx⟩
      · exact ⟨_, .prim s⟩
  | .pair x y  => by
      rcases progress x with hx | ⟨_, s⟩
      · rcases progress y with hy | ⟨_, s⟩
        · exact .inl (.pair hx hy)
        · exact .inr ⟨_, .pair₂ hx s⟩
      · exact .inr ⟨_, .pair₁ s⟩
  | .inl x     => (progress x).imp .inl fun ⟨_, s⟩ => ⟨_, .inl s⟩
  | .inr x     => (progress x).imp .inr fun ⟨_, s⟩ => ⟨_, .inr s⟩
  | .con x     => (progress x).imp .con fun ⟨_, s⟩ => ⟨_, .con s⟩
  | .split e _ => .inr <| by
      rcases progress e with h | ⟨_, s⟩
      · cases h with | pair hx hy => exact ⟨_, .splitV hx hy⟩
      · exact ⟨_, .split s⟩
  | .case e _ _ => .inr <| by
      rcases progress e with h | ⟨_, s⟩
      · cases h with
        | inl h => exact ⟨_, .caseL h⟩
        | inr h => exact ⟨_, .caseR h⟩
      · exact ⟨_, .case s⟩
  | .open e _  => .inr <| by
      rcases progress e with h | ⟨_, s⟩
      · cases h with | con h => exact ⟨_, .openV h⟩
      · exact ⟨_, .open s⟩

theorem Step.det {e e₁ e₂ : Expr [] t} (h₁ : Step e e₁) (h₂ : Step e e₂) : e₁ = e₂ := by
  induction h₁ with
  | beta hx =>
    cases h₂ with
    | beta => rfl
    | app₁ s => cases s
    | app₂ _ s => exact (hx.no_step s).elim
  | betaRec hx =>
    cases h₂ with
    | betaRec => rfl
    | app₁ s => cases s
    | app₂ _ s => exact (hx.no_step s).elim
  | iteT => cases h₂ with
    | iteT => rfl
    | ite s => cases s
  | iteF => cases h₂ with
    | iteF => rfl
    | ite s => cases s
  | letV hv => cases h₂ with
    | letV => rfl
    | letE s => exact (hv.no_step s).elim
  | app₁ s ih => cases h₂ with
    | beta => cases s
    | betaRec => cases s
    | app₁ s' => rw [ih s']
    | app₂ hf _ => exact (hf.no_step s).elim
  | app₂ hf s ih => cases h₂ with
    | beta hx => exact (hx.no_step s).elim
    | betaRec hx => exact (hx.no_step s).elim
    | app₁ s' => exact (hf.no_step s').elim
    | app₂ _ s' => rw [ih s']
  | ite s ih => cases h₂ with
    | iteT => cases s
    | iteF => cases s
    | ite s' => rw [ih s']
  | letE s ih => cases h₂ with
    | letV hv => exact (hv.no_step s).elim
    | letE s' => rw [ih s']
  | arithV => cases h₂ with
    | arithV => rfl
    | arith₁ s => cases s
    | arith₂ _ s => cases s
  | arith₁ s ih => cases h₂ with
    | arithV => cases s
    | arith₁ s' => rw [ih s']
    | arith₂ hx _ => exact (hx.no_step s).elim
  | arith₂ hx s ih => cases h₂ with
    | arithV => cases s
    | arith₁ s' => exact (hx.no_step s').elim
    | arith₂ _ s' => rw [ih s']
  | cmpV => cases h₂ with
    | cmpV => rfl
    | cmp₁ s => cases s
    | cmp₂ _ s => cases s
  | cmp₁ s ih => cases h₂ with
    | cmpV => cases s
    | cmp₁ s' => rw [ih s']
    | cmp₂ hx _ => exact (hx.no_step s).elim
  | cmp₂ hx s ih => cases h₂ with
    | cmpV => cases s
    | cmp₁ s' => exact (hx.no_step s').elim
    | cmp₂ _ s' => rw [ih s']
  | primV hx => cases h₂ with
    | primV => rfl
    | prim s => exact (hx.no_step s).elim
  | prim s ih => cases h₂ with
    | primV hx => exact (hx.no_step s).elim
    | prim s' => rw [ih s']
  | splitV hx hy => cases h₂ with
    | splitV => rfl
    | split s => exact ((IsVal.pair hx hy).no_step s).elim
  | caseL hx => cases h₂ with
    | caseL => rfl
    | case s => exact (hx.inl.no_step s).elim
  | caseR hx => cases h₂ with
    | caseR => rfl
    | case s => exact (hx.inr.no_step s).elim
  | openV hx => cases h₂ with
    | openV => rfl
    | «open» s => exact (hx.con.no_step s).elim
  | pair₁ s ih => cases h₂ with
    | pair₁ s' => rw [ih s']
    | pair₂ hx _ => exact (hx.no_step s).elim
  | pair₂ hx s ih => cases h₂ with
    | pair₁ s' => exact (hx.no_step s').elim
    | pair₂ _ s' => rw [ih s']
  | inl _ ih => cases h₂ with | inl s' => rw [ih s']
  | inr _ ih => cases h₂ with | inr s' => rw [ih s']
  | con _ ih => cases h₂ with | con s' => rw [ih s']
  | split s ih => cases h₂ with
    | splitV hx hy => exact ((IsVal.pair hx hy).no_step s).elim
    | split s' => rw [ih s']
  | case s ih => cases h₂ with
    | caseL hx => exact (hx.inl.no_step s).elim
    | caseR hx => exact (hx.inr.no_step s).elim
    | case s' => rw [ih s']
  | «open» s ih => cases h₂ with
    | openV hx => exact (hx.con.no_step s).elim
    | «open» s' => rw [ih s']

/-- `Steps k e e'`: exactly `k` steps. Corresponds to `StepsN`. -/
inductive Steps : Nat → Expr [] t → Expr [] t → Prop
  | refl : Steps 0 e e
  | cons : Step e e' → Steps k e' e'' → Steps (k + 1) e e''

/-- `e` computes to `e'`. -/
def Reach (e e' : Expr [] t) : Prop := ∃ j, Steps j e e'

theorem Reach.refl {e : Expr [] t} : Reach e e := ⟨0, .refl⟩

theorem Reach.step {e e' e'' : Expr [] t} (s : Step e e') : Reach e' e'' → Reach e e''
  | ⟨_, h⟩ => ⟨_, .cons s h⟩

theorem Reach.trans {e e' e'' : Expr [] t} : Reach e e' → Reach e' e'' → Reach e e'' := by
  rintro ⟨_, h⟩ h'
  induction h with
  | refl => exact h'
  | cons s _ ih => exact .step s (ih h')

/-- What can be reduced on its own can be reduced inside `C`. -/
theorem Reach.within {C : Expr [] s → Expr [] t} (hC : ∀ {e e'}, Step e e' → Step (C e) (C e')) :
    Reach e e' → Reach (C e) (C e') := by
  rintro ⟨_, h⟩
  induction h with
  | refl => exact .refl
  | cons s _ ih => exact .step (hC s) ih

/-- Reduction has at most one answer. -/
theorem Reach.unique {e v w : Expr [] t} : Reach e v → IsVal v → Reach e w → IsVal w → v = w := by
  rintro ⟨_, h⟩ hv h' hw
  induction h with
  | refl => obtain ⟨_, h'⟩ := h'; cases h' with
    | refl => rfl
    | cons s _ => exact (hv.no_step s).elim
  | cons s _ ih => obtain ⟨_, h'⟩ := h'; cases h' with
    | refl => exact (hw.no_step s).elim
    | cons s' h' => cases s.det s'; exact ih hv ⟨_, h'⟩

end Proof.Lark
