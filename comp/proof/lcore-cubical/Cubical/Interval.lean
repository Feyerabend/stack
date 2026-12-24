/-!
# The interval and the sides

An interval expression is built from `0`, `1`, variables, `∧`, `∨` and `~`. Two expressions are
equal when they are equal in every De Morgan algebra. There `~~r = r` and `~(r ∧ s) = ~r ∨ ~s`
hold, but not `r ∧ ~r = 0`.

The kernel computes with normal forms: lists of clauses, where a clause is a list of
literals. `Nf.eq_iff` says that the comparison is right in both directions.

A side is a condition such as `(i = 0) ∧ (j = 1)`. For sides, `(i = 0) ∧ (i = 1)` is
contradictory. `Side.le_iff` says that the comparison of sides is right.
-/

namespace Cubical

/-- An interval variable, or its negation (`false`). -/
abbrev Lit := Nat × Bool
abbrev Clause := List Lit
/-- A `∨` of clauses. `[]` is 0 and `[[]]` is 1. -/
abbrev Nf := List Clause

/-- Interval expressions. -/
inductive IExp where
  | zero | one
  | var (x : Nat)
  | neg (r : IExp)
  | and (r s : IExp)
  | or (r s : IExp)

/-! ## De Morgan algebras -/

class DeMorgan (A : Type) where
  bot : A
  top : A
  inf : A → A → A
  sup : A → A → A
  neg : A → A
  inf_comm : ∀ a b, inf a b = inf b a
  sup_comm : ∀ a b, sup a b = sup b a
  inf_assoc : ∀ a b c, inf (inf a b) c = inf a (inf b c)
  sup_assoc : ∀ a b c, sup (sup a b) c = sup a (sup b c)
  sup_inf : ∀ a b, sup a (inf a b) = a
  inf_sup : ∀ a b, inf a (sup a b) = a
  distrib : ∀ a b c, inf a (sup b c) = sup (inf a b) (inf a c)
  bot_sup : ∀ a, sup bot a = a
  top_inf : ∀ a, inf top a = a
  neg_neg : ∀ a, neg (neg a) = a
  neg_inf : ∀ a b, neg (inf a b) = sup (neg a) (neg b)

open DeMorgan

/-- The value of an expression. -/
def IExp.val [DeMorgan A] (ρ : Nat → A) : IExp → A
  | .zero => bot
  | .one => top
  | .var x => ρ x
  | .neg r => DeMorgan.neg (r.val ρ)
  | .and r s => inf (r.val ρ) (s.val ρ)
  | .or r s => sup (r.val ρ) (s.val ρ)

section Alg
variable {A : Type} [DeMorgan A]

theorem inf_idem (a : A) : inf a a = a := by
  have := inf_sup a (inf a a); rwa [sup_inf] at this
theorem sup_idem (a : A) : sup a a = a := by
  have := sup_inf a (sup a a); rwa [inf_sup] at this
theorem bot_inf (a : A) : inf bot a = bot := by
  have := inf_sup bot a; rwa [bot_sup] at this
theorem top_sup (a : A) : sup top a = top := by
  have := sup_inf top a; rwa [top_inf] at this
theorem neg_sup (a b : A) : neg (sup a b) = inf (neg a) (neg b) := by
  rw [← neg_neg (inf (neg a) (neg b)), neg_inf, neg_neg, neg_neg]
theorem neg_top : neg (top : A) = bot := by
  have h : inf (neg top) bot = neg (top : A) := by
    rw [← neg_neg (bot : A), ← neg_sup, top_sup]
  rw [← h, inf_comm, bot_inf]
theorem neg_bot : neg (bot : A) = top := by rw [← neg_top, neg_neg]

def Le (a b : A) : Prop := sup a b = b

theorem Le.antisymm {a b : A} (h : Le a b) (h' : Le b a) : a = b := by
  unfold Le at *; rw [← h', sup_comm, h]
theorem Le.refl (a : A) : Le a a := sup_idem a
theorem Le.trans {a b c : A} (h : Le a b) (h' : Le b c) : Le a c := by
  unfold Le at *; rw [← h', ← sup_assoc, h]
theorem Le.bot (a : A) : Le bot a := bot_sup a
theorem Le.top (a : A) : Le a top := by unfold Le; rw [sup_comm, top_sup]
theorem Le.sup_l (a b : A) : Le a (sup a b) := by unfold Le; rw [← sup_assoc, sup_idem]
theorem Le.sup_r (a b : A) : Le b (sup a b) := by rw [sup_comm]; exact .sup_l b a
theorem Le.sup {a b c : A} (h : Le a c) (h' : Le b c) : Le (sup a b) c := by
  unfold Le at *; rw [sup_assoc, h', h]
theorem Le.inf_l (a b : A) : Le (inf a b) a := by unfold Le; rw [sup_comm, sup_inf]
theorem Le.inf_r (a b : A) : Le (inf a b) b := by rw [inf_comm]; exact .inf_l b a
theorem Le.iff_inf {a b : A} : Le a b ↔ inf a b = a :=
  ⟨fun h => by rw [← h, inf_sup], fun h => by unfold Le; rw [← h, sup_comm, inf_comm, sup_inf]⟩
theorem Le.inf {a b c : A} (h : Le c a) (h' : Le c b) : Le c (inf a b) := by
  rw [iff_inf] at *; rw [← inf_assoc, h, h']

/-! ## The value of normal forms -/

def Lit.val (ρ : Nat → A) (l : Lit) : A := if l.2 then ρ l.1 else neg (ρ l.1)
def Clause.val (ρ : Nat → A) (c : Clause) : A := c.foldr (fun l a => inf (Lit.val ρ l) a) top
def Nf.val (ρ : Nat → A) (n : Nf) : A := n.foldr (fun c a => sup (Clause.val ρ c) a) bot

theorem Clause.val_le {ρ : Nat → A} {c : Clause} (h : l ∈ c) : Le (Clause.val ρ c) (Lit.val ρ l) := by
  induction c with
  | nil => cases h
  | cons m c ih =>
    cases h with
    | head => exact .inf_l _ _
    | tail _ h => exact .trans (.inf_r _ _) (ih h)

theorem Clause.le_val {ρ : Nat → A} {a : A} {c : Clause} (h : ∀ l ∈ c, Le a (Lit.val ρ l)) :
    Le a (Clause.val ρ c) := by
  induction c with
  | nil => exact .top _
  | cons m c ih => exact .inf (h _ (.head _)) (ih fun l hl => h l (.tail _ hl))

theorem Nf.le_val {ρ : Nat → A} {n : Nf} (h : c ∈ n) : Le (Clause.val ρ c) (Nf.val ρ n) := by
  induction n with
  | nil => cases h
  | cons d n ih =>
    cases h with
    | head => exact .sup_l _ _
    | tail _ h => exact .trans (ih h) (.sup_r _ _)

theorem Nf.val_le {ρ : Nat → A} {a : A} {n : Nf} (h : ∀ c ∈ n, Le (Clause.val ρ c) a) :
    Le (Nf.val ρ n) a := by
  induction n with
  | nil => exact .bot _
  | cons d n ih => exact .sup (h _ (.head _)) (ih fun c hc => h c (.tail _ hc))

theorem Clause.val_append (ρ : Nat → A) (c d : Clause) :
    Clause.val ρ (c ++ d) = inf (Clause.val ρ c) (Clause.val ρ d) := by
  induction c with
  | nil => exact (top_inf _).symm
  | cons l c ih => exact (congrArg (inf _) ih).trans (inf_assoc ..).symm

theorem Nf.val_append (ρ : Nat → A) (m n : Nf) :
    Nf.val ρ (m ++ n) = sup (Nf.val ρ m) (Nf.val ρ n) := by
  induction m with
  | nil => exact (bot_sup _).symm
  | cons c m ih => exact (congrArg (sup _) ih).trans (sup_assoc ..).symm

end Alg

/-! ## Computing with normal forms -/

/-- Every literal in `d` is in `c`, so `c` is stronger than `d`. -/
def Clause.sub (d c : Clause) : Bool := d.all fun l => c.contains l

/-- `m ≤ n`: every clause in `m` is stronger than some clause in `n`. -/
def Nf.le (m n : Nf) : Bool := m.all fun c => n.any fun d => Clause.sub d c
def Nf.eq (m n : Nf) : Bool := Nf.le m n && Nf.le n m

/-- Add a clause and remove those that become redundant. -/
def Nf.insert (c : Clause) (n : Nf) : Nf :=
  if n.any fun d => Clause.sub d c then n else c :: n.filter fun d => !Clause.sub c d
def Nf.simp (n : Nf) : Nf := n.foldr Nf.insert []

def Nf.zero : Nf := []
def Nf.one : Nf := [[]]
def Nf.var (x : Nat) : Nf := [[(x, true)]]
def Nf.or (m n : Nf) : Nf := Nf.simp (m ++ n)
def Nf.and (m n : Nf) : Nf := Nf.simp (m.flatMap fun c => n.map fun d => (c ++ d).eraseDups)
def Clause.neg (c : Clause) : Nf := c.map fun l => [(l.1, !l.2)]
def Nf.neg (n : Nf) : Nf := n.foldr (fun c a => Nf.and (Clause.neg c) a) Nf.one

/-- Substitute `σ x` for each variable `x`. -/
def Lit.bind (σ : Nat → Nf) (l : Lit) : Nf := if l.2 then σ l.1 else (σ l.1).neg
def Nf.bind (σ : Nat → Nf) (n : Nf) : Nf :=
  n.foldr (fun c a => Nf.or (c.foldr (fun l b => Nf.and (Lit.bind σ l) b) Nf.one) a) Nf.zero

/-- The normal form of an expression, where `σ` gives the values of the variables. -/
def IExp.nf (σ : Nat → Nf) : IExp → Nf
  | .zero => .zero
  | .one => .one
  | .var x => σ x
  | .neg r => (r.nf σ).neg
  | .and r s => .and (r.nf σ) (s.nf σ)
  | .or r s => .or (r.nf σ) (s.nf σ)

theorem Clause.sub_iff {d c : Clause} : Clause.sub d c = true ↔ ∀ l ∈ d, l ∈ c := by
  simp [Clause.sub]
theorem Nf.le_iff_sub {m n : Nf} :
    Nf.le m n = true ↔ ∀ c ∈ m, ∃ d ∈ n, ∀ l ∈ d, l ∈ c := by
  simp only [Nf.le, List.all_eq_true, List.any_eq_true, Clause.sub_iff]

section Alg
variable {A : Type} [DeMorgan A]

theorem Nf.le_sound {m n : Nf} (h : Nf.le m n = true) (ρ : Nat → A) :
    Le (Nf.val ρ m) (Nf.val ρ n) :=
  Nf.val_le fun c hc => by
    obtain ⟨d, hd, hs⟩ := Nf.le_iff_sub.1 h c hc
    exact .trans (Clause.le_val fun l hl => Clause.val_le (hs l hl)) (Nf.le_val hd)

theorem Nf.val_insert (ρ : Nat → A) (c : Clause) (n : Nf) :
    Nf.val ρ (Nf.insert c n) = sup (Clause.val ρ c) (Nf.val ρ n) := by
  have e : sup (Clause.val ρ c) (Nf.val ρ n) = Nf.val ρ (c :: n) := rfl
  rw [e]
  refine Le.antisymm (Nf.le_sound (Nf.le_iff_sub.2 fun d hd => ?_) ρ)
    (Nf.le_sound (Nf.le_iff_sub.2 fun d hd => ?_) ρ)
  · refine ⟨d, ?_, fun _ h => h⟩
    unfold Nf.insert at hd
    split at hd
    · exact .tail _ hd
    · cases hd with
      | head => exact .head _
      | tail _ h => exact .tail _ (List.mem_filter.1 h).1
  · unfold Nf.insert
    split
    · next h =>
      cases hd with
      | head =>
        obtain ⟨d', h₁, h₂⟩ := List.any_eq_true.1 h
        exact ⟨d', h₁, Clause.sub_iff.1 h₂⟩
      | tail _ h => exact ⟨d, h, fun _ h => h⟩
    · cases hd with
      | head => exact ⟨c, .head _, fun _ h => h⟩
      | tail _ h =>
        by_cases hc : Clause.sub c d = true
        · exact ⟨c, .head _, Clause.sub_iff.1 hc⟩
        · exact ⟨d, .tail _ (List.mem_filter.2 ⟨h, by simp [hc]⟩), fun _ h => h⟩

theorem Nf.val_simp (ρ : Nat → A) (n : Nf) : Nf.val ρ n.simp = Nf.val ρ n := by
  induction n with
  | nil => rfl
  | cons c n ih =>
    show Nf.val ρ (Nf.insert c (Nf.simp n)) = _
    rw [Nf.val_insert, ih]; rfl

theorem Nf.val_one (ρ : Nat → A) : Nf.val ρ .one = top := top_sup _
theorem Nf.val_var (ρ : Nat → A) (x) : Nf.val ρ (.var x) = ρ x := by
  show sup (inf (ρ x) top) bot = _
  rw [sup_comm, bot_sup, inf_comm, top_inf]
theorem Nf.val_or (ρ : Nat → A) (m n) : Nf.val ρ (.or m n) = sup (Nf.val ρ m) (Nf.val ρ n) := by
  rw [Nf.or, Nf.val_simp, Nf.val_append]

theorem Clause.val_dups (ρ : Nat → A) (c : Clause) :
    Clause.val ρ c.eraseDups = Clause.val ρ c :=
  Le.antisymm (Clause.le_val fun _ h => Clause.val_le (List.mem_eraseDups.2 h))
    (Clause.le_val fun _ h => Clause.val_le (List.mem_eraseDups.1 h))

theorem Nf.val_clause_and (ρ : Nat → A) (c : Clause) (n : Nf) :
    Nf.val ρ (n.map fun d => (c ++ d).eraseDups) = inf (Clause.val ρ c) (Nf.val ρ n) := by
  induction n with
  | nil => exact ((inf_comm _ _).trans (bot_inf _)).symm
  | cons d n ih =>
    show sup (Clause.val ρ _) (Nf.val ρ (List.map _ n)) = inf _ (sup (Clause.val ρ d) (Nf.val ρ n))
    rw [ih, Clause.val_dups, Clause.val_append, distrib]

theorem Nf.val_and (ρ : Nat → A) (m n) : Nf.val ρ (.and m n) = inf (Nf.val ρ m) (Nf.val ρ n) := by
  rw [Nf.and, Nf.val_simp]
  induction m with
  | nil => exact (bot_inf _).symm
  | cons c m ih =>
    rw [List.flatMap_cons, Nf.val_append, ih, Nf.val_clause_and]
    show _ = inf (sup (Clause.val ρ c) (Nf.val ρ m)) _
    rw [inf_comm (sup _ _), distrib, inf_comm _ (Nf.val ρ m), inf_comm _ (Clause.val ρ c)]

theorem Clause.val_neg (ρ : Nat → A) (c : Clause) :
    Nf.val ρ c.neg = DeMorgan.neg (Clause.val ρ c) := by
  induction c with
  | nil => exact neg_top.symm
  | cons l c ih =>
    show sup (inf (Lit.val ρ (l.1, !l.2)) top) (Nf.val ρ (Clause.neg c)) =
      DeMorgan.neg (inf (Lit.val ρ l) (Clause.val ρ c))
    rw [ih, neg_inf, inf_comm, top_inf]
    congr 1
    obtain ⟨x, b⟩ := l
    cases b
    · exact (neg_neg _).symm
    · rfl

theorem Nf.val_neg (ρ : Nat → A) (n : Nf) : Nf.val ρ n.neg = DeMorgan.neg (Nf.val ρ n) := by
  induction n with
  | nil => exact (Nf.val_one ρ).trans neg_bot.symm
  | cons c n ih =>
    show Nf.val ρ (Nf.and (Clause.neg c) (Nf.neg n)) = DeMorgan.neg (sup (Clause.val ρ c) (Nf.val ρ n))
    rw [Nf.val_and, Clause.val_neg, ih, neg_sup]

theorem Lit.val_bind (ρ : Nat → A) (σ : Nat → Nf) (l : Lit) :
    Nf.val ρ (l.bind σ) = Lit.val (fun x => Nf.val ρ (σ x)) l := by
  obtain ⟨x, b⟩ := l
  cases b
  · exact Nf.val_neg ..
  · rfl

/-- Substitution does what it should. -/
theorem Nf.val_bind (ρ : Nat → A) (σ : Nat → Nf) (n : Nf) :
    Nf.val ρ (n.bind σ) = Nf.val (fun x => Nf.val ρ (σ x)) n := by
  have hc : ∀ c : Clause, Nf.val ρ (c.foldr (fun l b => Nf.and (Lit.bind σ l) b) Nf.one) =
      Clause.val (fun x => Nf.val ρ (σ x)) c := by
    intro c
    induction c with
    | nil => exact Nf.val_one ρ
    | cons l c ih => rw [List.foldr_cons, Nf.val_and, ih, Lit.val_bind]; rfl
  induction n with
  | nil => rfl
  | cons c n ih =>
    show Nf.val ρ (Nf.or _ (Nf.bind σ n)) = _
    rw [Nf.val_or, hc, ih]; rfl

/-- The normal form has the same value as the expression. -/
theorem IExp.val_nf (ρ : Nat → A) (σ : Nat → Nf) (r : IExp) :
    Nf.val ρ (r.nf σ) = r.val fun x => Nf.val ρ (σ x) := by
  induction r with
  | zero => rfl
  | one => exact Nf.val_one ρ
  | var x => rfl
  | neg r ih => exact (Nf.val_neg ..).trans (congrArg _ ih)
  | and r s ihr ihs => rw [IExp.nf, Nf.val_and, ihr, ihs]; rfl
  | or r s ihr ihs => rw [IExp.nf, Nf.val_or, ihr, ihs]; rfl

end Alg

/-! ## The comparison is right -/

/-- The algebra with four elements. It is enough to tell different expressions apart. -/
instance : DeMorgan (Bool × Bool) where
  bot := (false, true)
  top := (true, false)
  inf a b := (a.1 && b.1, a.2 || b.2)
  sup a b := (a.1 || b.1, a.2 && b.2)
  neg a := (a.2, a.1)
  inf_comm := by simp only [Prod.forall]; decide
  sup_comm := by simp only [Prod.forall]; decide
  inf_assoc := by simp only [Prod.forall]; decide
  sup_assoc := by simp only [Prod.forall]; decide
  sup_inf := by simp only [Prod.forall]; decide
  inf_sup := by simp only [Prod.forall]; decide
  distrib := by simp only [Prod.forall]; decide
  bot_sup := by simp only [Prod.forall]; decide
  top_inf := by simp only [Prod.forall]; decide
  neg_neg := by simp only [Prod.forall]; decide
  neg_inf := by simp only [Prod.forall]; decide

theorem Nf.le_complete {m n : Nf}
    (h : ∀ ρ : Nat → Bool × Bool, Le (Nf.val ρ m) (Nf.val ρ n)) : Nf.le m n = true := by
  refine Nf.le_iff_sub.2 fun c hc => ?_
  let ρ : Nat → Bool × Bool := fun x => (c.contains (x, true), c.contains (x, false))
  have hl : ∀ l, (Lit.val ρ l).1 = c.contains l := by rintro ⟨x, b⟩; cases b <;> rfl
  have hv : ∀ d : Clause, (Clause.val ρ d).1 = true ↔ ∀ l ∈ d, l ∈ c := by
    intro d
    induction d with
    | nil => exact ⟨fun _ _ h => (nomatch h), fun _ => rfl⟩
    | cons l d ih =>
      show ((Lit.val ρ l).1 && (Clause.val ρ d).1) = true ↔ _
      rw [Bool.and_eq_true, ih, hl]; simp
  have hn : ∀ n : Nf, (Nf.val ρ n).1 = true → ∃ d ∈ n, ∀ l ∈ d, l ∈ c := by
    intro n
    induction n with
    | nil => intro h; cases h
    | cons d n ih =>
      intro h
      rcases Bool.or_eq_true_iff.1 h with h | h
      · exact ⟨d, .head _, (hv d).1 h⟩
      · obtain ⟨e, he, h⟩ := ih h; exact ⟨e, .tail _ he, h⟩
  apply hn
  have h₁ := Le.trans (Nf.le_val hc) (h ρ)
  have h₂ := (hv c).2 fun _ h => h
  have : ((Clause.val ρ c).1 || (Nf.val ρ n).1) = (Nf.val ρ n).1 := congrArg Prod.fst h₁
  rw [h₂] at this; exact this.symm

/-- The normal forms count as equal exactly when they are equal in every De Morgan algebra. -/
theorem Nf.eq_iff {m n : Nf} : Nf.eq m n = true ↔
    ∀ (A : Type) [DeMorgan A] (ρ : Nat → A), Nf.val ρ m = Nf.val ρ n := by
  rw [Nf.eq, Bool.and_eq_true]
  exact ⟨fun h _ _ ρ => Le.antisymm (Nf.le_sound h.1 ρ) (Nf.le_sound h.2 ρ),
    fun h => ⟨Nf.le_complete fun ρ => by rw [h _ ρ]; exact .refl _,
      Nf.le_complete fun ρ => by rw [h _ ρ]; exact .refl _⟩⟩

/-- The same for the expressions: the kernel's comparison decides equality of interval
expressions. -/
theorem IExp.eq_iff {r s : IExp} : Nf.eq (r.nf .var) (s.nf .var) = true ↔
    ∀ (A : Type) [DeMorgan A] (ρ : Nat → A), r.val ρ = s.val ρ := by
  rw [Nf.eq_iff]
  constructor <;> intro h A _ ρ <;> have := h A ρ <;>
    simp only [IExp.val_nf, Nf.val_var] at * <;> exact this

/-- `r ∧ ~r` is not 0. The interval is not a Boolean algebra. -/
theorem no_excluded : Nf.eq (IExp.nf .var (.and (.var 0) (.neg (.var 0)))) .zero = false := by decide

/-! ## Sides -/

/-- A point in the cube: each variable is 0, 1 or undetermined. -/
abbrev Point := Nat → Option Bool

def Clause.On (p : Point) (c : Clause) : Prop := ∀ l ∈ c, p l.1 = some l.2
/-- The point lies on one of the sides. -/
def Nf.On (p : Point) (n : Nf) : Prop := ∃ c ∈ n, Clause.On p c

/-- The clause does not mention both `i = 0` and `i = 1`. -/
def Clause.ok (c : Clause) : Bool := c.all fun l => !c.contains (l.1, !l.2)
def Side.le (m n : Nf) : Bool := Nf.le (m.filter Clause.ok) n

theorem Clause.ok_of_on {p : Point} {c : Clause} (h : c.On p) : c.ok = true := by
  simp only [Clause.ok, List.all_eq_true, Bool.not_eq_true', List.contains_eq_mem,
    decide_eq_false_iff_not]
  intro l hl hn
  have := (h l hl).symm.trans (h (l.1, !l.2) hn)
  cases hb : l.2 <;> simp [hb] at this

/-- `m` lies within `n` exactly when every point on `m` also lies on `n`. -/
theorem Side.le_iff {m n : Nf} : Side.le m n = true ↔ ∀ p, m.On p → n.On p := by
  rw [Side.le, Nf.le_iff_sub]
  constructor
  · rintro h p ⟨c, hc, hp⟩
    obtain ⟨d, hd, hs⟩ := h c (List.mem_filter.2 ⟨hc, Clause.ok_of_on hp⟩)
    exact ⟨d, hd, fun l hl => hp l (hs l hl)⟩
  · intro h c hc
    obtain ⟨hc, hok⟩ := List.mem_filter.1 hc
    let p : Point := fun x => if (x, true) ∈ c then some true
      else if (x, false) ∈ c then some false else none
    have hp : ∀ l ∈ c, p l.1 = some l.2 := by
      rintro ⟨x, b⟩ hl
      have := List.all_eq_true.1 hok _ hl
      cases b <;> simp_all [p]
    obtain ⟨d, hd, hs⟩ := h p ⟨c, hc, hp⟩
    refine ⟨d, hd, fun ⟨x, b⟩ hl => ?_⟩
    have := hs _ hl
    simp only [p] at this
    split at this
    · cases this; assumption
    · split at this
      · cases this; assumption
      · cases this

end Cubical
