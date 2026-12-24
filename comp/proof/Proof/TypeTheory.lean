/-!
# The type theory of lcore as an object in Lean

Terms, reduction and rules for the part of lcore that does not concern univalence and the
circle: `Π`, `Σ`, `W`, `Id` with `J`, `Nat`, `Bool`, `Unit`, `Empty`, `Sum`, truncation,
`funext` and the universes `Type_0`, `Type_1`, …

Only equality has rules: `Γ ⊢ a ≡ b ∶ A`. That `a` has type `A` means `Γ ⊢ a ≡ a ∶ A`. Each
congruence rule is then also a typing rule, which halves the number of rules.

The rules are written by hand after `check.c` and `eval.c`.
-/

namespace Proof.Lcore

/-! ## Terms -/

/-- The three types with a binder. lcore gives them the same formation rule. -/
inductive Fam | pi | sig | w

inductive Base | nat | bool | unit | empty

/-- The other constants. They occur only with all their arguments; see the abbreviations below. -/
inductive Con
  | pair | fst | snd | zero | succ | natrec | tt | ff | boolrec | star | unitrec | abort
  | sum | inl | inr | case | sup | wrec | id | refl | J | trunc | tr | squash | truncrec
  | funext

/-- Variables are de Bruijn indices. -/
inductive Tm
  | var (i : Nat)
  | U (i : Nat)
  | base (b : Base)
  | con (c : Con)
  | lam (b : Tm)
  | app (f a : Tm)
  | bind (k : Fam) (A B : Tm)

namespace Tm

abbrev pi (A B : Tm) := bind .pi A B
abbrev sig (A B : Tm) := bind .sig A B
abbrev W (A B : Tm) := bind .w A B
abbrev nat := base .nat
abbrev bool := base .bool
abbrev unit := base .unit
abbrev empty := base .empty
abbrev pair (a b : Tm) := app (app (con .pair) a) b
abbrev fst (p : Tm) := app (con .fst) p
abbrev snd (p : Tm) := app (con .snd) p
abbrev zero := con .zero
abbrev succ (n : Tm) := app (con .succ) n
abbrev natrec (P z s n : Tm) := app (app (app (app (con .natrec) P) z) s) n
abbrev tt := con .tt
abbrev ff := con .ff
abbrev boolrec (P t f b : Tm) := app (app (app (app (con .boolrec) P) t) f) b
abbrev star := con .star
abbrev unitrec (P p s : Tm) := app (app (app (con .unitrec) P) p) s
abbrev abort (A e : Tm) := app (app (con .abort) A) e
abbrev sum (A B : Tm) := app (app (con .sum) A) B
abbrev inl (a : Tm) := app (con .inl) a
abbrev inr (b : Tm) := app (con .inr) b
abbrev case (P l r s : Tm) := app (app (app (app (con .case) P) l) r) s
abbrev sup (a f : Tm) := app (app (con .sup) a) f
abbrev wrec (P s w : Tm) := app (app (app (con .wrec) P) s) w
abbrev Id (A a b : Tm) := app (app (app (con .id) A) a) b
abbrev refl (a : Tm) := app (con .refl) a
abbrev J (A a P d b p : Tm) := app (app (app (app (app (app (con .J) A) a) P) d) b) p
abbrev trunc (A : Tm) := app (con .trunc) A
abbrev tr (A a : Tm) := app (app (con .tr) A) a
abbrev squash (x y : Tm) := app (app (con .squash) x) y
abbrev truncrec (A B h f t : Tm) := app (app (app (app (app (con .truncrec) A) B) h) f) t
abbrev funext (h : Tm) := app (con .funext) h

/-! ## Substitution -/

def upr (ρ : Nat → Nat) : Nat → Nat
  | 0     => 0
  | i + 1 => ρ i + 1

def ren (ρ : Nat → Nat) : Tm → Tm
  | var i      => var (ρ i)
  | U i        => U i
  | base b     => base b
  | con c      => con c
  | lam b      => lam (b.ren (upr ρ))
  | app f a    => app (f.ren ρ) (a.ren ρ)
  | bind k A B => bind k (A.ren ρ) (B.ren (upr ρ))

abbrev Sub := Nat → Tm

def cons (a : Tm) (σ : Sub) : Sub
  | 0     => a
  | i + 1 => σ i

def up (σ : Sub) : Sub := cons (var 0) fun i => (σ i).ren (· + 1)

@[simp] def sub (σ : Sub) : Tm → Tm
  | var i      => σ i
  | U i        => U i
  | base b     => base b
  | con c      => con c
  | lam b      => lam (b.sub (up σ))
  | app f a    => app (f.sub σ) (a.sub σ)
  | bind k A B => bind k (A.sub σ) (B.sub (up σ))

def shift : Sub := fun i => var (i + 1)

/-- `B[a]`: substitute `a` for the outermost variable. -/
abbrev inst (B a : Tm) : Tm := B.sub (cons a var)

/-- The same term in a context with one more variable. -/
abbrev wk (t : Tm) : Tm := t.sub shift

def comp (σ τ : Sub) : Sub := fun i => (σ i).sub τ

theorem upr_upr (ρ ρ' : Nat → Nat) : (fun i => upr ρ' (upr ρ i)) = upr fun i => ρ' (ρ i) := by
  funext i; cases i <;> rfl

theorem ren_ren (t : Tm) : ∀ ρ ρ', (t.ren ρ).ren ρ' = t.ren fun i => ρ' (ρ i) := by
  induction t <;> intro ρ ρ' <;> simp_all [ren, upr_upr]

theorem up_upr (ρ : Nat → Nat) (σ : Sub) : (fun i => up σ (upr ρ i)) = up fun i => σ (ρ i) := by
  funext i; cases i <;> rfl

theorem ren_sub (t : Tm) : ∀ ρ σ, (t.ren ρ).sub σ = t.sub fun i => σ (ρ i) := by
  induction t <;> intro ρ σ <;> simp_all [ren, up_upr]

theorem upr_up (σ : Sub) (ρ : Nat → Nat) :
    (fun i => (up σ i).ren (upr ρ)) = up fun i => (σ i).ren ρ := by
  funext i
  cases i with
  | zero => rfl
  | succ i => simp only [up, cons, ren_ren]; rfl

theorem sub_ren (t : Tm) : ∀ σ ρ, (t.sub σ).ren ρ = t.sub fun i => (σ i).ren ρ := by
  induction t <;> intro σ ρ <;> simp_all [ren, upr_up]

theorem up_up (σ τ : Sub) : comp (up σ) (up τ) = up (comp σ τ) := by
  funext i
  cases i with
  | zero => rfl
  | succ i => simp only [up, cons, comp, ren_sub, sub_ren]

@[simp] theorem sub_sub (t : Tm) : ∀ σ τ, (t.sub σ).sub τ = t.sub (comp σ τ) := by
  induction t <;> intro σ τ <;> simp_all [up_up]
  rfl

@[simp] theorem up_var : up var = var := by funext i; cases i <;> rfl

@[simp] theorem sub_var (t : Tm) : t.sub var = t := by induction t <;> simp_all

theorem ren_shift (t : Tm) : t.ren (· + 1) = t.sub shift := by
  have := ren_sub t (· + 1) var
  rwa [sub_var] at this

theorem up_eq (σ : Sub) : up σ = cons (var 0) (comp σ shift) := by
  funext i
  cases i with
  | zero => rfl
  | succ i => exact ren_shift _

@[simp] theorem comp_assoc (σ τ ρ : Sub) : comp (comp σ τ) ρ = comp σ (comp τ ρ) := by
  funext i; exact sub_sub _ _ _
@[simp] theorem comp_var (σ : Sub) : comp σ var = σ := by funext i; exact sub_var _
@[simp] theorem var_comp (σ : Sub) : comp var σ = σ := rfl
@[simp] theorem cons_comp (a : Tm) (σ τ : Sub) : comp (cons a σ) τ = cons (a.sub τ) (comp σ τ) := by
  funext i; cases i <;> rfl
@[simp] theorem shift_cons (a : Tm) (σ : Sub) : comp shift (cons a σ) = σ := rfl
@[simp] theorem up_cons (σ : Sub) (a : Tm) (τ : Sub) :
    comp (up σ) (cons a τ) = cons a (comp σ τ) := by
  simp [up_eq]; rfl
@[simp] theorem shift_up (σ : Sub) : comp shift (up σ) = comp σ shift := by rw [up_eq]; simp
@[simp] theorem comp_at (σ τ : Sub) (i : Nat) : comp σ τ i = (σ i).sub τ := rfl
@[simp] theorem cons_0 (a : Tm) (σ : Sub) : cons a σ 0 = a := rfl
@[simp] theorem cons_1 (a : Tm) (σ : Sub) : cons a σ 1 = σ 0 := rfl
@[simp] theorem cons_2 (a : Tm) (σ : Sub) : cons a σ 2 = σ 1 := rfl
@[simp] theorem up_0 (σ : Sub) : up σ 0 = var 0 := rfl
@[simp] theorem up_1 (σ : Sub) : up σ 1 = (σ 0).sub shift := ren_shift _
@[simp] theorem up_2 (σ : Sub) : up σ 2 = (σ 1).sub shift := ren_shift _
@[simp] theorem shift_at (i : Nat) : shift i = var (i + 1) := rfl

/-! ## The types of the steps in the eliminators -/

/-- `Π(m : Nat). P m → P (succ m)` -/
abbrev natStep (P : Tm) : Tm :=
  pi nat (pi (app P.wk (var 0)) (app P.wk.wk (succ (var 1))))

/-- `Π(a : A). Π(f : B a → W). Π(ih : Π(b : B a). P (f b)). P (sup a f)` -/
abbrev wStep (A B P : Tm) : Tm :=
  pi A (pi (pi B (W A B).wk.wk)
    (pi (pi B.wk (app P.wk.wk.wk (app (var 1) (var 0)))) (app P.wk.wk.wk (sup (var 2) (var 1)))))

/-- `Π(x : B). Π(y : B). Id B x y` -/
abbrev isProp (B : Tm) : Tm := pi B (pi B.wk (Id B.wk.wk (var 1) (var 0)))

end Tm

open Tm

/-! ## Rules -/

abbrev Ctx := List Tm

inductive Look : Ctx → Nat → Tm → Prop
  | zero : Look (A :: Γ) 0 A.wk
  | succ : Look Γ i A → Look (B :: Γ) (i + 1) A.wk

set_option hygiene false in
notation:40 Γ " ⊢ " a " ≡ " b " ∶ " A => Der Γ a b A

inductive Der : Ctx → Tm → Tm → Tm → Prop
  | var : Look Γ i A → (Γ ⊢ var i ≡ var i ∶ A)
  | symm : (Γ ⊢ a ≡ b ∶ A) → (Γ ⊢ b ≡ a ∶ A)
  | trans : (Γ ⊢ a ≡ b ∶ A) → (Γ ⊢ b ≡ c ∶ A) → (Γ ⊢ a ≡ c ∶ A)
  | conv : (Γ ⊢ a ≡ b ∶ A) → (Γ ⊢ A ≡ B ∶ U i) → (Γ ⊢ a ≡ b ∶ B)
  | univ : Γ ⊢ U i ≡ U i ∶ U (i + 1)
  | base : Γ ⊢ base b ≡ base b ∶ U 0
  | bind : (Γ ⊢ A ≡ A' ∶ U i) → (A :: Γ ⊢ B ≡ B' ∶ U j) →
      (Γ ⊢ bind k A B ≡ bind k A' B' ∶ U (max i j))
  -- Π
  | lam : (Γ ⊢ A ≡ A ∶ U i) → (A :: Γ ⊢ b ≡ b' ∶ B) → (Γ ⊢ lam b ≡ lam b' ∶ pi A B)
  | app : (Γ ⊢ f ≡ f' ∶ pi A B) → (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ app f a ≡ app f' a' ∶ B.inst a)
  | beta : (Γ ⊢ A ≡ A ∶ U i) → (A :: Γ ⊢ b ≡ b ∶ B) → (Γ ⊢ a ≡ a ∶ A) →
      (Γ ⊢ app (lam b) a ≡ b.inst a ∶ B.inst a)
  | eta : (Γ ⊢ f ≡ f ∶ pi A B) → (Γ ⊢ f ≡ lam (app f.wk (var 0)) ∶ pi A B)
  | funext : (Γ ⊢ f ≡ f' ∶ pi A B) → (Γ ⊢ g ≡ g' ∶ pi A B) →
      (Γ ⊢ h ≡ h' ∶ pi A (Id B (app f.wk (var 0)) (app g.wk (var 0)))) →
      (Γ ⊢ funext h ≡ funext h' ∶ Id (pi A B) f g)
  -- Σ
  | pair : (A :: Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ b ≡ b' ∶ B.inst a) →
      (Γ ⊢ pair a b ≡ pair a' b' ∶ sig A B)
  | fst : (Γ ⊢ p ≡ p' ∶ sig A B) → (Γ ⊢ fst p ≡ fst p' ∶ A)
  | snd : (Γ ⊢ p ≡ p' ∶ sig A B) → (Γ ⊢ snd p ≡ snd p' ∶ B.inst (fst p))
  | fst_pair : (A :: Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a ∶ A) → (Γ ⊢ b ≡ b ∶ B.inst a) →
      (Γ ⊢ fst (pair a b) ≡ a ∶ A)
  | snd_pair : (A :: Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a ∶ A) → (Γ ⊢ b ≡ b ∶ B.inst a) →
      (Γ ⊢ snd (pair a b) ≡ b ∶ B.inst a)
  | eta_pair : (Γ ⊢ p ≡ p ∶ sig A B) → (Γ ⊢ p ≡ pair (fst p) (snd p) ∶ sig A B)
  -- Nat
  | zero : Γ ⊢ zero ≡ zero ∶ nat
  | succ : (Γ ⊢ n ≡ n' ∶ nat) → (Γ ⊢ succ n ≡ succ n' ∶ nat)
  | natrec : (Γ ⊢ P ≡ P' ∶ pi nat (U i)) → (Γ ⊢ z ≡ z' ∶ app P zero) →
      (Γ ⊢ s ≡ s' ∶ natStep P) → (Γ ⊢ n ≡ n' ∶ nat) →
      (Γ ⊢ natrec P z s n ≡ natrec P' z' s' n' ∶ app P n)
  | natrec_zero : (Γ ⊢ P ≡ P ∶ pi nat (U i)) → (Γ ⊢ z ≡ z ∶ app P zero) →
      (Γ ⊢ s ≡ s ∶ natStep P) → (Γ ⊢ natrec P z s zero ≡ z ∶ app P zero)
  | natrec_succ : (Γ ⊢ P ≡ P ∶ pi nat (U i)) → (Γ ⊢ z ≡ z ∶ app P zero) →
      (Γ ⊢ s ≡ s ∶ natStep P) → (Γ ⊢ n ≡ n ∶ nat) →
      (Γ ⊢ natrec P z s (succ n) ≡ app (app s n) (natrec P z s n) ∶ app P (succ n))
  -- Bool, Unit, Empty
  | tt : Γ ⊢ tt ≡ tt ∶ bool
  | ff : Γ ⊢ ff ≡ ff ∶ bool
  | boolrec : (Γ ⊢ P ≡ P' ∶ pi bool (U i)) → (Γ ⊢ t ≡ t' ∶ app P tt) →
      (Γ ⊢ f ≡ f' ∶ app P ff) → (Γ ⊢ b ≡ b' ∶ bool) →
      (Γ ⊢ boolrec P t f b ≡ boolrec P' t' f' b' ∶ app P b)
  | boolrec_tt : (Γ ⊢ P ≡ P ∶ pi bool (U i)) → (Γ ⊢ t ≡ t ∶ app P tt) →
      (Γ ⊢ f ≡ f ∶ app P ff) → (Γ ⊢ boolrec P t f tt ≡ t ∶ app P tt)
  | boolrec_ff : (Γ ⊢ P ≡ P ∶ pi bool (U i)) → (Γ ⊢ t ≡ t ∶ app P tt) →
      (Γ ⊢ f ≡ f ∶ app P ff) → (Γ ⊢ boolrec P t f ff ≡ f ∶ app P ff)
  | star : Γ ⊢ star ≡ star ∶ unit
  | unitrec : (Γ ⊢ P ≡ P' ∶ pi unit (U i)) → (Γ ⊢ p ≡ p' ∶ app P star) →
      (Γ ⊢ s ≡ s' ∶ unit) → (Γ ⊢ unitrec P p s ≡ unitrec P' p' s' ∶ app P s)
  | unitrec_star : (Γ ⊢ P ≡ P ∶ pi unit (U i)) → (Γ ⊢ p ≡ p ∶ app P star) →
      (Γ ⊢ unitrec P p star ≡ p ∶ app P star)
  | abort : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ e ≡ e' ∶ empty) → (Γ ⊢ abort A e ≡ abort A' e' ∶ A)
  -- Sum
  | sum : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ B ≡ B' ∶ U j) → (Γ ⊢ sum A B ≡ sum A' B' ∶ U (max i j))
  | inl : (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ inl a ≡ inl a' ∶ sum A B)
  | inr : (Γ ⊢ A ≡ A ∶ U i) → (Γ ⊢ b ≡ b' ∶ B) → (Γ ⊢ inr b ≡ inr b' ∶ sum A B)
  | case : (Γ ⊢ P ≡ P' ∶ pi (sum A B) (U i)) → (Γ ⊢ l ≡ l' ∶ pi A (app P.wk (inl (var 0)))) →
      (Γ ⊢ r ≡ r' ∶ pi B (app P.wk (inr (var 0)))) → (Γ ⊢ s ≡ s' ∶ sum A B) →
      (Γ ⊢ case P l r s ≡ case P' l' r' s' ∶ app P s)
  | case_inl : (Γ ⊢ P ≡ P ∶ pi (sum A B) (U i)) → (Γ ⊢ l ≡ l ∶ pi A (app P.wk (inl (var 0)))) →
      (Γ ⊢ r ≡ r ∶ pi B (app P.wk (inr (var 0)))) → (Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a ∶ A) →
      (Γ ⊢ case P l r (inl a) ≡ app l a ∶ app P (inl a))
  | case_inr : (Γ ⊢ P ≡ P ∶ pi (sum A B) (U i)) → (Γ ⊢ l ≡ l ∶ pi A (app P.wk (inl (var 0)))) →
      (Γ ⊢ r ≡ r ∶ pi B (app P.wk (inr (var 0)))) → (Γ ⊢ A ≡ A ∶ U j) → (Γ ⊢ b ≡ b ∶ B) →
      (Γ ⊢ case P l r (inr b) ≡ app r b ∶ app P (inr b))
  -- W
  | sup : (A :: Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ f ≡ f' ∶ pi (B.inst a) (W A B).wk) →
      (Γ ⊢ sup a f ≡ sup a' f' ∶ W A B)
  | wrec : (Γ ⊢ P ≡ P' ∶ pi (W A B) (U i)) → (Γ ⊢ s ≡ s' ∶ wStep A B P) → (Γ ⊢ w ≡ w' ∶ W A B) →
      (Γ ⊢ wrec P s w ≡ wrec P' s' w' ∶ app P w)
  | wrec_sup : (Γ ⊢ P ≡ P ∶ pi (W A B) (U i)) → (Γ ⊢ s ≡ s ∶ wStep A B P) →
      (A :: Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ a ≡ a ∶ A) → (Γ ⊢ f ≡ f ∶ pi (B.inst a) (W A B).wk) →
      (Γ ⊢ wrec P s (sup a f) ≡
        app (app (app s a) f) (lam (wrec P.wk s.wk (app f.wk (var 0)))) ∶ app P (sup a f))
  -- Id
  | id : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ b ≡ b' ∶ A) →
      (Γ ⊢ Id A a b ≡ Id A' a' b' ∶ U i)
  | refl : (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ refl a ≡ refl a' ∶ Id A a a)
  | J : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ a ≡ a' ∶ A) →
      (Γ ⊢ P ≡ P' ∶ pi A (pi (Id A.wk a.wk (var 0)) (U k))) →
      (Γ ⊢ d ≡ d' ∶ app (app P a) (refl a)) → (Γ ⊢ b ≡ b' ∶ A) → (Γ ⊢ p ≡ p' ∶ Id A a b) →
      (Γ ⊢ J A a P d b p ≡ J A' a' P' d' b' p' ∶ app (app P b) p)
  | J_refl : (Γ ⊢ A ≡ A ∶ U i) → (Γ ⊢ a ≡ a ∶ A) →
      (Γ ⊢ P ≡ P ∶ pi A (pi (Id A.wk a.wk (var 0)) (U k))) →
      (Γ ⊢ d ≡ d ∶ app (app P a) (refl a)) →
      (Γ ⊢ J A a P d a (refl a) ≡ d ∶ app (app P a) (refl a))
  -- Truncation
  | trunc : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ trunc A ≡ trunc A' ∶ U i)
  | tr : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ a ≡ a' ∶ A) → (Γ ⊢ tr A a ≡ tr A' a' ∶ trunc A)
  | squash : (Γ ⊢ x ≡ x' ∶ trunc A) → (Γ ⊢ y ≡ y' ∶ trunc A) →
      (Γ ⊢ squash x y ≡ squash x' y' ∶ Id (trunc A) x y)
  | truncrec : (Γ ⊢ A ≡ A' ∶ U i) → (Γ ⊢ B ≡ B' ∶ U j) → (Γ ⊢ h ≡ h' ∶ isProp B) →
      (Γ ⊢ f ≡ f' ∶ pi A B.wk) → (Γ ⊢ t ≡ t' ∶ trunc A) →
      (Γ ⊢ truncrec A B h f t ≡ truncrec A' B' h' f' t' ∶ B)
  | truncrec_tr : (Γ ⊢ A ≡ A ∶ U i) → (Γ ⊢ B ≡ B ∶ U j) → (Γ ⊢ h ≡ h ∶ isProp B) →
      (Γ ⊢ f ≡ f ∶ pi A B.wk) → (Γ ⊢ a ≡ a ∶ A) →
      (Γ ⊢ truncrec A B h f (tr A a) ≡ app f a ∶ B)

/-- `a` has type `A`. -/
notation:40 Γ " ⊢ " a " ∶ " A => Der Γ a a A

end Proof.Lcore
