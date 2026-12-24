import Proof.CEK

/-!
# Lists: a recursive datatype with refinements

    type List = Nil | Cons(Int, List)

The list has four refinements:

* `atLeast n`: all numbers are at least `n`. `atLeast 1` is the lists of positive numbers.
* `sorted n`: in addition the numbers are in ascending order. The tail is `sorted` with the
head as parameter, so the refinement of the second field mentions the first.
* `within lo hi`: sorted, and all numbers lie between `lo` and `hi`.
* `between lo hi`: all numbers lie between `lo` and `hi`, in any order.

The bounds exist only in the types. `insert` has the type `∀ n. {x | n ≤ x} → sorted n →
sorted n`, and the program never gets to know `n`. The result is `sort_correct`: insertion
sort always gives an answer, and it is the input in ascending order.
-/

namespace Proof.Lark.Lists

local instance decls : Decls where
  body _ := .sum .unit (.prod .int (.data 0))
  pars
    | _, 0 | _, 1 => [.int]
    | _, _ + 2    => [.int, .int]

abbrev List : Ty := .data 0

/-! ## Programs -/

def nil : Expr g List := .con (.inl .unit)
def cons (x : Expr g .int) (xs : Expr g List) : Expr g List := .con (.inr (.pair x xs))

abbrev v₀ : Var (a :: g) a := .here
abbrev v₁ : Var (b :: a :: g) a := .there v₀
abbrev v₂ : Var (c :: b :: a :: g) a := .there v₁
abbrev v₃ : Var (d :: c :: b :: a :: g) a := .there v₂
abbrev v₄ : Var (e :: d :: c :: b :: a :: g) a := .there v₃
abbrev v₅ : Var (f :: e :: d :: c :: b :: a :: g) a := .there v₄
abbrev v₆ : Var (h :: f :: e :: d :: c :: b :: a :: g) a := .there v₅
abbrev v₇ : Var (i :: h :: f :: e :: d :: c :: b :: a :: g) a := .there v₆

/-! The same variables as positions in the environment of numbers. -/

abbrev p₀ {a : Ty} : Pos (a :: g) := .here
abbrev p₁ {a b : Ty} : Pos (b :: a :: g) := .there p₀
abbrev p₂ {a b c : Ty} : Pos (c :: b :: a :: g) := .there p₁
abbrev p₃ {a b c d : Ty} : Pos (d :: c :: b :: a :: g) := .there p₂
abbrev p₄ {a b c d e : Ty} : Pos (e :: d :: c :: b :: a :: g) := .there p₃
abbrev p₅ {a b c d e f : Ty} : Pos (f :: e :: d :: c :: b :: a :: g) := .there p₄
abbrev p₆ {a b c d e f h : Ty} : Pos (h :: f :: e :: d :: c :: b :: a :: g) := .there p₅
abbrev p₇ {a b c d e f h i : Ty} : Pos (i :: h :: f :: e :: d :: c :: b :: a :: g) := .there p₆

/-- `match e with Nil => x | Cons(h, t) => y`. In `y`, `t` is index 0 and `h` index 1; what
was there before `match` starts at index 4. In `x` it starts at index 2. -/
def matchL (e : Expr g List) (x : Expr (.unit :: Decls.body 0 :: g) t)
    (y : Expr (List :: .int :: .prod .int List :: Decls.body 0 :: g) t) : Expr g t :=
  .open e (.case (.var .here) x (.split (.var .here) y))

/-- `fn last(xs) = match xs with Nil => 0 | Cons(x, Nil) => x | Cons(_, r) => last(r)` -/
def last : Expr [] (.fn List .int) :=
  .recfn (matchL (.var v₀) (.litInt 0) (matchL (.var v₀) (.var v₃)
    (.app (.var (.there (.there v₇))) (.var v₄))))

/-- `fn sum(xs) = match xs with Nil => 0 | Cons(x, r) => x + sum(r)` -/
def sum : Expr g (.fn List .int) :=
  .recfn (matchL (.var v₀) (.litInt 0)
    (.arith (· + ·) (.var v₁) (.app (.var v₅) (.var v₀))))

/-- `fn insert(x, xs) = match xs with
      Nil => Cons(x, Nil)
    | Cons(h, t) => if x <= h then Cons(x, xs) else Cons(h, insert(x, t))` -/
def insert : Expr g (.fn .int (.fn List List)) :=
  .recfn (.lam (matchL (.var v₀) (cons (.var v₃) nil)
    (.ite (.cmp Examples.le (.var v₅) (.var v₁))
      (cons (.var v₅) (cons (.var v₁) (.var v₀)))
      (cons (.var v₁) (.app (.app (.var v₆) (.var v₅)) (.var v₀))))))

/-- `fn sort(xs) = match xs with Nil => Nil | Cons(h, t) => insert(h, sort(t))` -/
def sort : Expr g (.fn List List) :=
  .recfn (matchL (.var v₀) nil
    (.app (.app insert (.var v₁)) (.app (.var v₅) (.var v₀))))

/-- `fn join(p, xs, ys) = match xs with Nil => Cons(p, ys) | Cons(h, t) => Cons(h, join(p,
t, ys))`

The last step of quicksort: `xs` is the numbers up to and including `p`, `ys` the numbers
from `p`. -/
def join : Expr g (.fn .int (.fn List (.fn List List))) :=
  .recfn (.lam (.lam (matchL (.var v₁) (cons (.var v₄) (.var v₂))
    (cons (.var v₁) (.app (.app (.app (.var v₇) (.var v₆)) (.var v₀)) (.var v₄))))))

/-! ## Refinements -/

abbrev one (n : Int) : IEnv [.int] := IEnv.nil.cons (.const n)
/-- The lower bound is index 0, the upper index 1. -/
abbrev two (lo hi : Int) : IEnv [.int, .int] := IEnv.cons (.const lo) (IEnv.nil.cons (.const hi))

abbrev atLeast (i : IEnv g → Int) : RTy g List := .data 0 fun η => one (i η)
abbrev sorted (i : IEnv g → Int) : RTy g List := .data 1 fun η => one (i η)
abbrev within (lo hi : IEnv g → Int) : RTy g List := .data 2 fun η => two (lo η) (hi η)
abbrev between (lo hi : IEnv g → Int) : RTy g List := .data 3 fun η => two (lo η) (hi η)

local instance rdecls : RDecls where
  body
    | _, 0 => .sum .top (.prod (.int fun η v => η p₀ 0 ≤ v) (atLeast fun η => η p₁ 0))
    | _, 1 => .sum .top (.prod (.int fun η v => η p₀ 0 ≤ v) (sorted fun η => η p₀ 0))
    | _, 2 => .sum .top (.prod (.int fun η v => η p₀ 0 ≤ v ∧ v ≤ η p₁ 0)
        (within (fun η => η p₀ 0) (fun η => η p₂ 0)))
    | _, _ + 3 => .sum .top (.prod (.int fun η v => η p₀ 0 ≤ v ∧ v ≤ η p₁ 0)
        (between (fun η => η p₁ 0) (fun η => η p₂ 0)))
  weak
    | _, 0, m, 0, n         => n p₀ 0 ≤ m p₀ 0
    | _, 1, m, 0, n         => n p₀ 0 ≤ m p₀ 0
    | _, 1, m, 1, n         => n p₀ 0 ≤ m p₀ 0
    | _, 2, m, 0, n         => n p₀ 0 ≤ m p₀ 0
    | _, 2, m, 1, n         => n p₀ 0 ≤ m p₀ 0
    | _, 2, m, 2, n         => n p₀ 0 ≤ m p₀ 0 ∧ m p₁ 0 ≤ n p₁ 0
    | _, _, _, _, _         => False

/-- A lower bound that is smaller is a weaker promise, and a sorted list is a list. In the
tail the weakening is used again. For `sorted` to `atLeast` this needs the head to be at
least `n`. -/
local instance rdecls_sound : RDecls.Sound where
  inv_ok _ := trivial
  weak_ok := by
    intro d q m q' n h
    match q, q', m, n, h with
    | 0, 0, m, n, h =>
      exact .sum .top (.prod (.base fun _ _ _ hv => Int.le_trans h hv) (.weak fun _ _ => h))
    | 1, 0, m, n, h =>
      exact .sum .top (.prod (.base fun _ _ _ hv => Int.le_trans h hv)
        (.weak fun _ hη => Int.le_trans h hη.2))
    | 1, 1, m, n, h =>
      exact .sum .top (.prod (.base fun _ _ _ hv => Int.le_trans h hv)
        (.weak fun _ _ => Int.le_refl _))
    | 2, 0, m, n, h =>
      exact .sum .top (.prod (.base fun _ _ _ hv => Int.le_trans h hv.1)
        (.weak fun _ hη => Int.le_trans h hη.2.1))
    | 2, 1, m, n, h =>
      exact .sum .top (.prod (.base fun _ _ _ hv => Int.le_trans h hv.1)
        (.weak fun _ _ => Int.le_refl _))
    | 2, 2, m, n, h =>
      exact .sum .top (.prod
        (.base fun _ _ _ hv => ⟨Int.le_trans h.1 hv.1, Int.le_trans hv.2 h.2⟩)
        (.weak fun _ _ => ⟨Int.le_refl _, h.2⟩))

theorem atLeast_weaken {i j : IEnv g → Int} (h : ∀ η, Φ η → j η ≤ i η) :
    Sub Φ (atLeast i) (atLeast j) := .weak h

theorem sorted_weaken {i j : IEnv g → Int} (h : ∀ η, Φ η → j η ≤ i η) :
    Sub Φ (sorted i) (sorted j) := .weak h

theorem sorted_atLeast {i j : IEnv g → Int} (h : ∀ η, Φ η → j η ≤ i η) :
    Sub Φ (sorted i) (atLeast j) := .weak h

theorem within_sorted {i lo hi : IEnv g → Int} (h : ∀ η, Φ η → i η ≤ lo η) :
    Sub Φ (within lo hi) (sorted i) := .weak h

theorem nil_atLeast {i : IEnv g → Int} : HasR Φ rg nil (atLeast i) := .con (.inl .top)
theorem nil_sorted {i : IEnv g → Int} : HasR Φ rg nil (sorted i) := .con (.inl .top)

theorem cons_atLeast {i : IEnv g → Int} (hx : HasR Φ rg x (.int fun η v => i η ≤ v))
    (hxs : HasR Φ rg xs (atLeast i)) : HasR Φ rg (cons x xs) (atLeast i) :=
  .con (.inr (.pair (rb := atLeast i) hx hxs))

theorem cons_sorted {i : IEnv g → Int} {j : IEnv g → Obs} (hx : HasR Φ rg x (.int fun η v => i η ≤ v))
    (d : Den x j) (hxs : HasR Φ rg xs (sorted fun η => j η 0)) : HasR Φ rg (cons x xs) (sorted i) :=
  .con (.inr (.pairDen hx hxs d))

theorem cons_within {lo hi : IEnv g → Int} {j : IEnv g → Obs}
    (hx : HasR Φ rg x (.int fun η v => lo η ≤ v ∧ v ≤ hi η)) (d : Den x j)
    (hxs : HasR Φ rg xs (within (fun η => j η 0) hi)) : HasR Φ rg (cons x xs) (within lo hi) :=
  .con (.inr (.pairDen hx hxs d))

theorem cons_between {lo hi : IEnv g → Int}
    (hx : HasR Φ rg x (.int fun η v => lo η ≤ v ∧ v ≤ hi η))
    (hxs : HasR Φ rg xs (between lo hi)) : HasR Φ rg (cons x xs) (between lo hi) :=
  .con (.inr (.pair (rb := between lo hi) hx hxs))

/-- `{xs | all ≥ 0} → {v : Int | 0 ≤ v}` -/
theorem sum_ok : HasR Φ rg sum (.fn (atLeast fun _ => 0) (.int fun _ v => 0 ≤ v)) := by
  refine .recfn (.open (q := 0) (i := fun _ => one 0) .var (.case .var
    (.sub (.den .lit) (.base ?_)) (.split .var
      (.arith (p := fun _ v => 0 ≤ v) (q := fun _ v => 0 ≤ v) .var
        (.app (ra := atLeast fun _ => 0) (rb := .int fun _ v => 0 ≤ v) .var .var) ?_))))
  · intro _ _ _ h; simp only [Obs.const] at h; omega
  · intro _ _ _ _ h₁ h₂; exact Int.add_nonneg h₁ h₂

/-- What comes after `∀ n`. -/
abbrev insertAt : RTy (.int :: g) (.fn .int (.fn List List)) :=
  .fn (.int fun η v => η p₀ 0 ≤ v) (.fn (sorted fun η => η p₁ 0) (sorted fun η => η p₂ 0))

/-- `∀ n. {x : Int | n ≤ x} → sorted n → sorted n` -/
abbrev insertTy : RTy g (.fn .int (.fn List List)) := .all insertAt

/-- The recursive call chooses the head `h` as the bound, not `n`. -/
theorem insert_ok : HasR Φ rg insert insertTy := by
  refine .recGen fun n => .lam (.open (q := 1) (i := fun _ => one n) .var (.case .var
    (cons_sorted .var .var nil_sorted)
    (.split .var (.iteCmp .var .var
      (cons_sorted .var .var (cons_sorted (.sub (.den .var) (.base ?_)) .var .var))
      (cons_sorted .var .var ?_)))))
  · intro η h m hm
    have := h.2
    simp only [Examples.le, decide_eq_true_eq] at this
    simp only [Var.pos] at this hm ⊢
    omega
  · refine .app (ra := sorted fun η => η p₁ 0) (rb := sorted fun η => η p₁ 0)
      (.app (ra := .int fun η v => η p₁ 0 ≤ v)
        (rb := .fn (sorted fun η => η p₁ 0) (sorted fun η => η p₂ 0))
        (HasR.inst (r := insertAt) .var fun η => η p₁ 0)
        (.sub (.den .var) (.base ?_))) .var
    intro η h m hm
    have := h.2
    simp only [Examples.le, decide_eq_false_iff_not] at this
    simp only [Var.pos, p₁, p₀] at this hm ⊢
    omega

abbrev sortAt : RTy (.int :: g) (.fn List List) :=
  .fn (atLeast fun η => η p₀ 0) (sorted fun η => η p₁ 0)

/-- `∀ n. atLeast n → sorted n` -/
abbrev sortTy : RTy g (.fn List List) := .all sortAt

theorem sort_ok : HasR Φ rg sort sortTy := by
  refine .recGen fun n => .open (q := 0) (i := fun _ => one n) .var (.case .var nil_sorted
    (.split .var ?_))
  exact .app (ra := sorted fun _ => n) (rb := sorted fun _ => n)
    (.app (ra := .int fun _ v => n ≤ v) (rb := .fn (sorted fun _ => n) (sorted fun _ => n))
      (insert_ok.inst fun _ => n) .var)
    (.app (ra := atLeast fun _ => n) (rb := sorted fun _ => n) (HasR.inst (r := sortAt) .var fun _ => n) .var)

abbrev joinAt : RTy (.int :: .int :: g) (.fn .int (.fn List (.fn List List))) :=
  .fn (.int fun η v => η p₁ 0 ≤ v ∧ v ≤ η p₀ 0)
    (.fn (within (fun η => η p₂ 0) (fun η => η p₀ 0))
      (.fn (within (fun η => η p₁ 0) (fun η => η p₂ 0))
        (within (fun η => η p₄ 0) (fun η => η p₃ 0))))

/-- `∀ lo hi. (p : {lo ≤ p ≤ hi}) → within lo p → within p hi → within lo hi` -/
abbrev joinTy : RTy g (.fn .int (.fn List (.fn List List))) := .all (.all joinAt)

/-- `join` with the bounds `lo` and `hi`. -/
theorem HasR.instJoin {e : Expr g _} (h : HasR Φ rg e joinTy) (lo hi : IEnv g → Int) :
    HasR Φ rg e (joinAt.ren fun η => IEnv.cons (.const (hi η)) (IEnv.cons (.const (lo η)) η)) :=
  .inst (r := joinAt.ren (IEnv.lift fun η => η.cons (.const (lo η)))) (.inst (r := .all joinAt) h lo) hi

/-- That `h ≤ hi` follows from `h ≤ p`, which is the upper bound of `xs`, and `p ≤ hi`. -/
theorem join_ok : HasR Φ rg join joinTy := by
  refine .recGen₂ fun lo hi => .lam (.lam (.open (q := 2) (i := fun η => two lo (η p₂ 0)) .var
    (.case .var (cons_within .var .var .var)
      (.split .var (cons_within (.sub .var (.base ?_)) .var ?_)))))
  · intro η h v hv
    have hp : lo ≤ η p₆ 0 ∧ η p₆ 0 ≤ hi := h.1.1.1.1.1.1.2
    exact ⟨hv.1, Int.le_trans hv.2 hp.2⟩
  · refine .app (ra := within (fun η => η p₆ 0) fun _ => hi) (rb := within (fun η => η p₁ 0) fun _ => hi)
      (.app (ra := within (fun η => η p₁ 0) (fun η => η p₆ 0))
        (rb := .fn (within (fun η => η p₆ 0) fun _ => hi) (within (fun η => η p₂ 0) fun _ => hi))
        (.appDen (ra := .int fun η v => η p₁ 0 ≤ v ∧ v ≤ hi)
          (rb := .fn (within (fun η => η p₂ 0) (fun η => η p₀ 0))
            (.fn (within (fun η => η p₁ 0) fun _ => hi) (within (fun η => η p₄ 0) fun _ => hi)))
          (HasR.instJoin .var (fun η => η p₁ 0) fun _ => hi)
          (.sub (.den .var) (.base ?_)) .var) .var) .var
    rintro η h v rfl
    have hp : lo ≤ η p₆ 0 ∧ η p₆ 0 ≤ hi := h.1.1.1.1.1.1.2
    have hh : lo ≤ η p₁ 0 ∧ η p₁ 0 ≤ η p₆ 0 := h.1.2
    exact ⟨hh.2, hp.2⟩

/-- `fn total(xs) = sum(sort(xs))`: a list of positive numbers has a non-negative sum.
`sort` returns `sorted 1`, `sum` requires `atLeast 0`. -/
def total : Expr [] (.fn List .int) := .lam (.app sum (.app sort (.var v₀)))

theorem total_ok : Checks total (.fn (atLeast fun _ => 1) (.int fun _ v => 0 ≤ v)) :=
  .lam (.app (ra := atLeast fun _ => 0) (rb := .int fun _ v => 0 ≤ v) sum_ok
    (.sub (.app (ra := atLeast fun _ => 1) (rb := sorted fun _ => 1)
      (sort_ok.inst fun _ => 1) .var)
      (sorted_atLeast fun _ _ => by decide)))

/-! ## What this means for the answer -/

def ofList : _root_.List Int → Expr [] List
  | []      => nil
  | x :: xs => cons (.litInt x) (ofList xs)

/-- The numbers in a list. -/
def elems : Expr g t → _root_.List Int
  | .con x             => elems x
  | .inr x             => elems x
  | .pair (.litInt n) y => n :: elems y
  | _                  => []

def Sorted (n : Int) : _root_.List Int → Prop
  | []      => True
  | x :: xs => n ≤ x ∧ Sorted x xs

theorem ofList_ok : (xs : _root_.List Int) → (∀ x ∈ xs, n ≤ x) →
    Checks (ofList xs) (atLeast fun _ => n)
  | [], _ => nil_atLeast
  | x :: xs, h => by
    refine cons_atLeast (.sub (.den .lit) (.base ?_))
      (ofList_ok xs fun y hy => h y (.tail _ hy))
    intro _ _ m hm
    simp only [Obs.const] at hm
    have := h x (.head _)
    omega

/-- The level only needs to reach the size of the list. -/
theorem sorted_of_sem (k : Nat) : ∀ {g} {v : Expr [] List} {η : IEnv g} {i : IEnv g → Int},
    v.size ≤ k → SemV (sorted i) η k v → Sorted (i η) (elems v) := by
  induction k with
  | zero =>
    intro _ v _ _ hs h
    obtain ⟨x, rfl, _⟩ := Dom.fix_eq.1 h
    simp only [Expr.size] at hs; omega
  | succ k ih =>
    intro _ v η i hs h
    obtain ⟨x, rfl, _, h⟩ := Dom.fix_eq.1 h
    rcases h k (Nat.lt_succ_self k) with ⟨u, rfl, hu⟩ | ⟨p, rfl, y, t, rfl, ⟨m, rfl, hm⟩, ht⟩
    · cases hu; trivial
    · refine ⟨hm, ih (i := fun η => η p₀ 0) ?_ ht⟩
      simp only [Expr.size] at hs; omega

theorem sorted_sound {e : Expr [] List} {i : IEnv [] → Int} (d : Checks e (sorted i))
    (h : Halts e v) : Sorted (i .nil) (elems v.toExpr) := by
  obtain ⟨⟨_, hs⟩, hv⟩ := cek_iff_step.1 ⟨v, h, rfl⟩
  rcases safety d hs with ⟨_, h⟩ | ⟨_, s⟩
  · exact sorted_of_sem _ (Nat.le_refl _) (h _)
  · exact (hv.no_step s).elim

theorem Sorted.all : ∀ {n xs}, Sorted n xs → ∀ x ∈ xs, n ≤ x
  | _, _ :: _, h, _, .head _   => h.1
  | _, _ :: _, h, x, .tail _ m => Int.le_trans h.1 (h.2.all x m)

theorem atLeast_of_sem (k : Nat) : ∀ {g} {v : Expr [] List} {η : IEnv g} {i : IEnv g → Int},
    v.size ≤ k → SemV (atLeast i) η k v → ∀ x ∈ elems v, i η ≤ x := by
  induction k with
  | zero =>
    intro _ v _ _ hs h
    obtain ⟨x, rfl, _⟩ := Dom.fix_eq.1 h
    simp only [Expr.size] at hs; omega
  | succ k ih =>
    intro _ v η i hs h
    obtain ⟨x, rfl, _, h⟩ := Dom.fix_eq.1 h
    rcases h k (Nat.lt_succ_self k) with ⟨u, rfl, hu⟩ | ⟨p, rfl, y, t, rfl, ⟨m, rfl, hm⟩, ht⟩
    · cases hu; exact fun _ h => nomatch h
    · intro x hx
      cases hx with
      | head => exact hm
      | tail _ hx =>
        refine ih (i := fun η => η p₁ 0) ?_ ht x hx
        simp only [Expr.size] at hs; omega

theorem atLeast_sound {e : Expr [] List} {i : IEnv [] → Int} (d : Checks e (atLeast i))
    (h : Halts e v) : ∀ x ∈ elems v.toExpr, i .nil ≤ x := by
  obtain ⟨⟨_, hs⟩, hv⟩ := cek_iff_step.1 ⟨v, h, rfl⟩
  rcases safety d hs with ⟨_, h⟩ | ⟨_, s⟩
  · exact atLeast_of_sem _ (Nat.le_refl _) (h _)
  · exact (hv.no_step s).elim

theorem Sorted.pairwise : ∀ {n xs}, Sorted n xs → xs.Pairwise (· ≤ ·)
  | _, [], _     => .nil
  | _, _ :: _, h => .cons h.2.all h.2.pairwise

theorem exists_lower : (xs : _root_.List Int) → ∃ n, ∀ x ∈ xs, n ≤ x
  | []      => ⟨0, by simp⟩
  | x :: xs => by
    obtain ⟨n, h⟩ := exists_lower xs
    refine ⟨min n x, fun y hy => ?_⟩
    cases hy with
    | head => omega
    | tail _ hy => have := h y hy; omega

/-- The sort gives a sorted list, for every input and on the real machine. Every lower bound
of the input also holds for the answer. -/
theorem sort_sound {xs : _root_.List Int} (h : Halts (.app sort (ofList xs)) v) :
    (elems v.toExpr).Pairwise (· ≤ ·) ∧
      ∀ n, (∀ x ∈ xs, n ≤ x) → ∀ x ∈ elems v.toExpr, n ≤ x := by
  have key {n} (hxs : ∀ x ∈ xs, n ≤ x) : Sorted n (elems v.toExpr) :=
    sorted_sound (i := fun _ => n)
      (.app (ra := atLeast fun _ => n) (rb := sorted fun _ => n)
        (sort_ok.inst fun _ => n) (ofList_ok xs hxs)) h
  obtain ⟨_, hn⟩ := exists_lower xs
  exact ⟨(key hn).pairwise, fun _ hxs => (key hxs).all⟩

theorem ofList_within : {lo : Int} → (xs : _root_.List Int) → Sorted lo xs → (∀ x ∈ xs, x ≤ hi) →
    Checks (ofList xs) (within (fun _ => lo) fun _ => hi)
  | _, [], _, _ => .con (.inl .top)
  | _, x :: xs, h, hh => by
    refine cons_within (.sub (.den .lit) (.base ?_)) .lit
      (ofList_within xs h.2 fun y hy => hh y (.tail _ hy))
    intro _ _ m hm
    simp only [Obs.const] at hm
    have := h.1
    have := hh x (.head _)
    constructor <;> omega

theorem within_of_sem (k : Nat) : ∀ {g} {v : Expr [] List} {η : IEnv g} {lo hi : IEnv g → Int},
    v.size ≤ k → SemV (within lo hi) η k v → ∀ x ∈ elems v, x ≤ hi η := by
  induction k with
  | zero =>
    intro _ v _ _ _ hs h
    obtain ⟨x, rfl, _⟩ := Dom.fix_eq.1 h
    simp only [Expr.size] at hs; omega
  | succ k ih =>
    intro _ v η lo hi hs h
    obtain ⟨x, rfl, _, h⟩ := Dom.fix_eq.1 h
    rcases h k (Nat.lt_succ_self k) with ⟨u, rfl, hu⟩ | ⟨p, rfl, y, t, rfl, ⟨m, rfl, hm⟩, ht⟩
    · cases hu; exact fun _ h => nomatch h
    · intro x hx
      cases hx with
      | head => exact hm.2
      | tail _ hx =>
        refine ih (lo := fun η => η p₀ 0) (hi := fun η => η p₂ 0) ?_ ht x hx
        simp only [Expr.size] at hs; omega

theorem within_sound {e : Expr [] List} {lo hi : Int}
    (d : Checks e (within (fun _ => lo) fun _ => hi)) (h : Halts e v) :
    Sorted lo (elems v.toExpr) ∧ ∀ x ∈ elems v.toExpr, x ≤ hi := by
  refine ⟨sorted_sound (i := fun _ => lo) (.sub d (within_sorted fun _ _ => Int.le_refl _)) h, ?_⟩
  obtain ⟨⟨_, hs⟩, hv⟩ := cek_iff_step.1 ⟨v, h, rfl⟩
  rcases safety d hs with ⟨_, h⟩ | ⟨_, s⟩
  · exact within_of_sem _ (Nat.le_refl _) (h _)
  · exact (hv.no_step s).elim

/-- Two sorted lists on either side of `p` become one sorted list. -/
theorem join_sound {xs ys : _root_.List Int} (hp : lo ≤ p ∧ p ≤ hi)
    (hxs : Sorted lo xs) (hx : ∀ x ∈ xs, x ≤ p) (hys : Sorted p ys) (hy : ∀ y ∈ ys, y ≤ hi)
    (h : Halts (.app (.app (.app join (.litInt p)) (ofList xs)) (ofList ys)) v) :
    Sorted lo (elems v.toExpr) ∧ ∀ x ∈ elems v.toExpr, x ≤ hi := by
  refine within_sound (.app (ra := within (fun _ => p) fun _ => hi)
    (rb := within (fun _ => lo) fun _ => hi)
    (.app (ra := within (fun _ => lo) fun _ => p)
      (rb := .fn (within (fun _ => p) fun _ => hi) (within (fun _ => lo) fun _ => hi))
      (.appDen (ra := .int fun _ v => lo ≤ v ∧ v ≤ hi)
        (rb := .fn (within (fun _ => lo) (fun η => η p₀ 0))
          (.fn (within (fun η => η p₁ 0) fun _ => hi) (within (fun _ => lo) fun _ => hi)))
        (HasR.instJoin join_ok (fun _ => lo) fun _ => hi)
        (.sub (.den .lit) (.base ?_)) .lit)
      (ofList_within xs hxs hx))
    (ofList_within ys hys hy)) h
  rintro _ _ _ rfl; exact hp

theorem sum_sound {xs : _root_.List Int} (hxs : ∀ x ∈ xs, 0 ≤ x)
    (h : Halts (.app sum (ofList xs)) (.int n)) : 0 ≤ n :=
  cek_int_sound (.app (rb := .int fun _ v => 0 ≤ v) sum_ok (ofList_ok xs hxs)) h

/-! ## The same numbers, and an answer for every list

The types say nothing about which numbers the answer contains, or whether there is an answer
at all. Here the programs are instead followed step by step. `ins` and `isort` are what they
compute. -/

theorem ofList_val : (xs : _root_.List Int) → IsVal (ofList xs)
  | []      => .con (.inl .unit)
  | _ :: xs => .con (.inr (.pair .int (ofList_val xs)))

theorem elems_ofList : (xs : _root_.List Int) → elems (ofList xs) = xs
  | []      => rfl
  | x :: xs => congrArg (x :: ·) (elems_ofList xs)

theorem matchL_nil {σ : Subst g []} {e : Expr g List} (he : e.subst σ = ofList []) :
    Reach ((matchL e x y).subst σ) (x.subst ((σ.cons (.inl .unit)).cons .unit)) := by
  show Reach (.open (e.subst σ) _) _
  rw [he]
  refine .step (.openV (.inl .unit)) ?_
  rw [subst_inst]
  refine .step (.caseL .unit) ?_
  rw [subst_inst]
  exact .refl

theorem matchL_cons {σ : Subst g []} {e : Expr g List} (he : e.subst σ = ofList (h :: t)) :
    Reach ((matchL e x y).subst σ)
      (y.subst ((((σ.cons (.inr (.pair (.litInt h) (ofList t)))).cons
        (.pair (.litInt h) (ofList t))).cons (.litInt h)).cons (ofList t))) := by
  have hp : IsVal (.pair (.litInt h) (ofList t)) := .pair .int (ofList_val t)
  show Reach (.open (e.subst σ) _) _
  rw [he]
  refine .step (.openV (.inr hp)) ?_
  rw [subst_inst]
  refine .step (.caseR hp) ?_
  rw [subst_inst]
  refine .step (.splitV .int (ofList_val t)) ?_
  rw [subst_inst₂]
  exact .refl

/-- What `insert` computes. -/
def ins (x : Int) : _root_.List Int → _root_.List Int
  | []     => [x]
  | h :: t => if x ≤ h then x :: h :: t else h :: ins x t

/-- What `sort` computes. -/
def isort : _root_.List Int → _root_.List Int
  | []     => []
  | h :: t => ins h (isort t)

/-- `insert(x)`, waiting for the list. -/
theorem insert_run (x : Int) : ∃ f, IsVal f ∧ Reach (.app insert (.litInt x)) f ∧
    ∀ xs, Reach (.app f (ofList xs)) (ofList (ins x xs)) := by
  refine ⟨_, .lam, .step (.betaRec .int) .refl, fun xs => ?_⟩
  induction xs with
  | nil =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst]
    exact matchL_nil rfl
  | cons h t ih =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst]
    refine (matchL_cons (h := h) (t := t) rfl).trans (.step (.ite .cmpV) ?_)
    by_cases hx : x ≤ h
    · simp only [Examples.le, ins, hx, decide_true, ite_true]
      exact .step .iteT .refl
    · simp only [Examples.le, ins, hx, decide_false, ite_false]
      refine .step .iteF (.within (C := fun e => cons (.litInt h) e)
        (fun s => .con (.inr (.pair₂ .int s))) ?_)
      exact .step (.app₁ (.betaRec .int)) ih

theorem sort_run (xs : _root_.List Int) : Reach (.app sort (ofList xs)) (ofList (isort xs)) := by
  induction xs with
  | nil =>
    refine .step (.betaRec (ofList_val _)) ?_
    exact matchL_nil rfl
  | cons h t ih =>
    obtain ⟨f, hf, h₁, h₂⟩ := insert_run h
    refine .step (.betaRec (ofList_val _)) ((matchL_cons (h := h) (t := t) rfl).trans ?_)
    exact (Reach.within (C := fun e => .app e (.app sort (ofList t))) .app₁ h₁).trans
      ((Reach.within (C := fun e => .app f e) (.app₂ hf) ih).trans (h₂ _))

/-- The sum is the true sum, and the machine halts. -/
theorem sum_run (xs : _root_.List Int) : Reach (.app sum (ofList xs)) (.litInt xs.sum) := by
  induction xs with
  | nil => exact .step (.betaRec (ofList_val _)) (matchL_nil rfl)
  | cons h t ih =>
    refine .step (.betaRec (ofList_val _)) ((matchL_cons (h := h) (t := t) rfl).trans ?_)
    refine (Reach.within (C := fun e => .arith (· + ·) (.litInt h) e) (.arith₂ .int) ih).trans ?_
    rw [List.sum_cons]
    exact .step .arithV .refl

theorem sum_correct (xs : _root_.List Int) : Halts (.app sum (ofList xs)) (.int xs.sum) := by
  obtain ⟨v, h, hv⟩ := cek_iff_step.2 ⟨sum_run xs, .int⟩
  cases v with
  | int n => cases hv; exact h

/-- Two arguments substituted one after the other in `fn x => fn y => b`. -/
theorem subst_inst_lift (σ : Subst g []) (b : Expr (a :: s :: g) t) (w : Expr [] a) (f : Expr [] s) :
    ((b.subst σ.lift.lift).subst (Subst.id.cons f).lift).inst w = b.subst ((σ.cons f).cons w) :=
  (subst_inst _ _ _).trans (subst_inst₂ σ b w f)

/-- `join(p)` and `join(p, xs)` wait for the next argument. With all three the answer is
`xs`, then `p`, then `ys`. -/
theorem join_run (p : Int) : ∃ f, IsVal f ∧ Reach (.app join (.litInt p)) f ∧
    ∀ xs, ∃ f', IsVal f' ∧ Reach (.app f (ofList xs)) f' ∧
      ∀ ys, Reach (.app f' (ofList ys)) (ofList (xs ++ p :: ys)) := by
  refine ⟨_, .lam, .step (.betaRec .int) .refl, fun xs => ?_⟩
  refine ⟨_, .lam, .step (.beta (ofList_val _)) .refl, fun ys => ?_⟩
  induction xs with
  | nil =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst_lift]
    exact matchL_nil rfl
  | cons h t ih =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst_lift]
    refine (matchL_cons (h := h) (t := t) rfl).trans ?_
    refine .within (C := fun e => cons (.litInt h) e) (fun s => .con (.inr (.pair₂ .int s))) ?_
    exact .step (.app₁ (.app₁ (.betaRec .int))) (.step (.app₁ (.beta (ofList_val _))) ih)

theorem ins_perm (x : Int) : (xs : _root_.List Int) → (ins x xs).Perm (x :: xs)
  | []     => .refl _
  | h :: t => by
    unfold ins
    split
    · exact .refl _
    · exact ((ins_perm x t).cons h).trans (.swap x h t)

theorem isort_perm : (xs : _root_.List Int) → (isort xs).Perm xs
  | []     => .refl _
  | h :: t => (ins_perm h _).trans ((isort_perm t).cons h)

/-- The machine halts on `sort(xs)`, for every list. -/
theorem sort_halts (xs : _root_.List Int) : ∃ v, Halts (.app sort (ofList xs)) v :=
  let ⟨v, h, _⟩ := cek_iff_step.2 ⟨sort_run xs, ofList_val _⟩
  ⟨v, h⟩

/-- The answer has the same numbers as the input, equally many times. -/
theorem sort_perm {xs : _root_.List Int} (h : Halts (.app sort (ofList xs)) v) :
    (elems v.toExpr).Perm xs := by
  obtain ⟨hs, hv⟩ := cek_iff_step.1 ⟨v, h, rfl⟩
  rw [Reach.unique hs hv (sort_run xs) (ofList_val _), elems_ofList]
  exact isort_perm xs

/-- The whole statement: `sort` always gives an answer, and it is the input in ascending
order. The order comes from the type (`sort_sound`), the rest from following the run. -/
theorem sort_correct (xs : _root_.List Int) : ∃ v, Halts (.app sort (ofList xs)) v ∧
    (elems v.toExpr).Pairwise (· ≤ ·) ∧ (elems v.toExpr).Perm xs :=
  let ⟨v, h⟩ := sort_halts xs
  ⟨v, h, (sort_sound h).1, sort_perm h⟩

/-- The type is not enough: a program that always answers `Nil` has the same type as `sort`. -/
theorem type_not_enough : Checks (.lam nil) sortTy := .gen fun _ => .lam nil_sorted

/-! ## The calculus rejects wrong programs -/

/-- An `insert` that always puts the number first. -/
def badInsert : Expr g (.fn .int (.fn List List)) := .lam (.lam (cons (.var v₁) (.var v₀)))

/-- There is no derivation: it would make `[5, 3]` a sorted list. -/
theorem badInsert_refused : ¬ Checks badInsert insertTy := by
  intro d
  have hl : Checks (ofList [3]) (sorted fun _ => 0) := by
    refine cons_sorted (.sub (.den .lit) (.base ?_)) .lit nil_sorted
    intro _ _ m hm; simp only [Obs.const] at hm; omega
  have d' : Checks (.app (.app badInsert (.litInt 5)) (ofList [3])) (sorted fun _ => 0) := by
    refine .app (ra := sorted fun _ => 0) (rb := sorted fun _ => 0)
      (.app (ra := .int fun _ v => 0 ≤ v)
        (rb := .fn (sorted fun _ => 0) (sorted fun _ => 0))
        (d.inst fun _ => 0) (.sub (.den .lit) (.base ?_))) hl
    intro _ _ m hm; simp only [Obs.const] at hm; omega
  have run : (State.init (.app (.app badInsert (.litInt 5)) (ofList [3]))).run 60
      = some (.con (.inr (.pair (.int 5) (.con (.inr (.pair (.int 3) (.con (.inl .unit)))))))) := rfl
  have h : Sorted 0 [5, 3] := sorted_sound d' (State.run_sound 60 run)
  exact absurd h.2.1 (by decide)

/-- `∀ n` really does mean every `n`: a list with all lower bounds is empty. -/
theorem forall_empty {e : Expr [] List} (d : Checks e (.all (atLeast fun η => η p₀ 0)))
    (h : Halts e v) : elems v.toExpr = [] := by
  match hx : elems v.toExpr with
  | [] => rfl
  | x :: _ =>
    have := atLeast_sound (i := fun _ => x + 1) (d.inst fun _ => x + 1) h x (by simp [hx])
    exact absurd this (by show ¬ x + 1 ≤ x; omega)

/-- Without the upper bound for `xs`, `join` cannot be typed: `p` may end up in the wrong place. -/
theorem join_needs_upper : ¬ Checks join (.all (.fn (.int fun η v => η p₀ 0 ≤ v)
    (.fn (sorted fun η => η p₁ 0) (.fn (sorted fun η => η p₁ 0) (sorted fun η => η p₃ 0))))) := by
  intro d
  have hl : Checks (ofList [5]) (sorted fun _ => 0) := by
    refine cons_sorted (.sub (.den .lit) (.base ?_)) .lit nil_sorted
    intro _ _ m hm; simp only [Obs.const] at hm; omega
  have d' : Checks (.app (.app (.app join (.litInt 1)) (ofList [5])) (ofList []))
      (sorted fun _ => 0) := by
    refine .app (ra := sorted fun _ => 1) (rb := sorted fun _ => 0)
      (.app (ra := sorted fun _ => 0) (rb := .fn (sorted fun _ => 1) (sorted fun _ => 0))
        (.appDen (ra := .int fun _ v => 0 ≤ v)
          (rb := .fn (sorted fun _ => 0) (.fn (sorted fun η => η p₁ 0) (sorted fun _ => 0)))
          (d.inst fun _ => 0) (.sub (.den .lit) (.base ?_)) .lit) hl) nil_sorted
    intro _ _ m hm; simp only [Obs.const] at hm; omega
  have h : Sorted 0 [5, 1] := sorted_sound d' (State.run_sound (v := .con (.inr (.pair (.int 5)
    (.con (.inr (.pair (.int 1) (.con (.inl .unit)))))))) 80 rfl)
  exact absurd h.2.1 (by decide)

/-- A list with a negative number is not a list of positive numbers. -/
theorem negative_refused : ¬ Checks (ofList [4, -1]) (atLeast fun _ => 1) := by
  intro d
  have := atLeast_sound d (State.run_sound (v := .con (.inr (.pair (.int 4)
    (.con (.inr (.pair (.int (-1)) (.con (.inl .unit)))))))) 60 rfl)
  exact absurd (this (-1) (.tail _ (.head _))) (by decide)

/-- It does not work the other way round: "at least 0" is not enough where "at least 1" is
required. -/
theorem strengthen_refused :
    ¬ Sub (g := []) (fun _ => True) (atLeast fun _ => 0) (atLeast fun _ => 1) := by
  intro s
  have d : Checks (ofList [0]) (atLeast fun _ => 1) :=
    .sub (ofList_ok (n := 0) [0] (by simp)) s
  have := atLeast_sound d (State.run_sound (v := .con (.inr (.pair (.int 0) (.con (.inl .unit))))) 60 rfl)
  exact absurd (this 0 (.head _)) (by decide)

/-- "All at least `n`" is not enough where "sorted" is required. -/
theorem unsorted_refused :
    ¬ Sub (g := []) (fun _ => True) (atLeast fun _ => 0) (sorted fun _ => 0) := by
  intro s
  have d : Checks (ofList [5, 3]) (sorted fun _ => 0) :=
    .sub (ofList_ok (n := 0) [5, 3] (by simp)) s
  have := sorted_sound d (State.run_sound (v := .con (.inr (.pair (.int 5)
    (.con (.inr (.pair (.int 3) (.con (.inl .unit)))))))) 60 rfl)
  exact absurd this.2.1 (by decide)

/-! ## Test runs -/

def runList (e : Expr [] List) : Option (_root_.List Int) :=
  ((State.init e).run 500).map fun v => elems v.toExpr

example : (State.init (.app last (ofList [3, 8]))).run 200 = some (.int 8) := rfl
example : (State.init (.app last nil)).run 200 = some (.int 0) := rfl
example : (State.init (.app sum (ofList [3, 8]))).run 200 = some (.int 11) := rfl
set_option maxRecDepth 4000 in
example : runList (.app sort (ofList [3, 1, 4, 1, 5])) =
    some [1, 1, 3, 4, 5] := rfl
example : runList (.app (.app (.app join (.litInt 4)) (ofList [1, 3])) (ofList [6, 9])) =
    some [1, 3, 4, 6, 9] := rfl
set_option maxRecDepth 4000 in
example : (State.init (.app total (ofList [3, 1, 2]))).run 400 = some (.int 6) := rfl

end Proof.Lark.Lists
