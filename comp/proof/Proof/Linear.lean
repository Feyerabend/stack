/-!
# Linear arithmetic: a decision procedure with a proof

`refute rows = true` means that the inequalities in `rows` cannot all hold at once. The
method is Fourier–Motzkin: eliminate one variable at a time by adding every lower bound to
every upper bound. Only one direction is proved (`refute_sound`), and it is the one that is
needed. The answer `false` means "don't know": the procedure computes as if the numbers were
rational, so `2x = 1` is not refuted.
-/

namespace Proof.Linear

/-- `(as, c)` stands for the inequality `0 ≤ as · x + c`. -/
abbrev Row := List Int × Int

def dot : List Int → (Nat → Int) → Int
  | [],      _ => 0
  | a :: as, x => a * x 0 + dot as fun k => x (k + 1)

def Row.Sat (r : Row) (x : Nat → Int) : Prop := 0 ≤ dot r.1 x + r.2

def scale (m : Int) (as : List Int) : List Int := as.map (m * ·)

def vadd : List Int → List Int → List Int
  | [],      bs      => bs
  | as,      []      => as
  | a :: as, b :: bs => (a + b) :: vadd as bs

/-- The vector with a one in position `n`. -/
def unit : Nat → List Int
  | 0     => [1]
  | n + 1 => 0 :: unit n

theorem dot_scale (m : Int) : ∀ as x, dot (scale m as) x = m * dot as x
  | [],      _ => by simp [scale, dot]
  | a :: as, x => by
    have := dot_scale m as fun k => x (k + 1)
    simp only [scale, List.map_cons, dot] at this ⊢
    rw [this, Int.mul_add, Int.mul_assoc]

theorem dot_vadd : ∀ as bs x, dot (vadd as bs) x = dot as x + dot bs x
  | [],      bs,      x => by simp [vadd, dot]
  | a :: as, [],      x => by simp [vadd, dot]
  | a :: as, b :: bs, x => by
    simp only [vadd, dot, dot_vadd as bs, Int.add_mul]; omega

theorem dot_unit : ∀ n x, dot (unit n) x = x n
  | 0,     x => by simp [unit, dot]
  | n + 1, x => by simp [unit, dot, dot_unit n]

def Row.head (r : Row) : Int := r.1.headD 0
def Row.tail (r : Row) : Row := (r.1.tail, r.2)

theorem Row.sat_split (r : Row) (x : Nat → Int) :
    dot r.1 x + r.2 = r.head * x 0 + (dot r.tail.1 (fun k => x (k + 1)) + r.tail.2) := by
  obtain ⟨as, c⟩ := r
  cases as <;> simp [Row.head, Row.tail, dot, Int.add_assoc]

/-- Add a lower bound `p` and an upper bound `n` so that variable 0 disappears. -/
def combine (p n : Row) : Row :=
  (vadd (scale (-n.head) p.tail.1) (scale p.head n.tail.1), -n.head * p.tail.2 + p.head * n.tail.2)

theorem combine_sat {p n : Row} (hp : 0 < p.head) (hn : n.head < 0)
    (h₁ : p.Sat x) (h₂ : n.Sat x) : (combine p n).Sat fun k => x (k + 1) := by
  unfold Row.Sat at *
  rw [Row.sat_split] at h₁ h₂
  simp only [combine, dot_vadd, dot_scale]
  generalize dot p.tail.1 _ = P at *
  generalize dot n.tail.1 _ = N at *
  generalize p.tail.2 = c at *
  generalize n.tail.2 = d at *
  generalize p.head = a at *
  generalize n.head = b at *
  generalize x 0 = y at *
  have e₁ := Int.mul_nonneg (show 0 ≤ -b by omega) h₁
  have e₂ := Int.mul_nonneg (Int.le_of_lt hp) h₂
  have : -b * (a * y + (P + c)) + a * (b * y + (N + d)) = -b * P + a * N + (-b * c + a * d) := by
    have : -b * (a * y) = -(a * (b * y)) := by
      rw [Int.neg_mul, ← Int.mul_assoc, ← Int.mul_assoc, Int.mul_comm b a]
    simp only [Int.mul_add, this]; omega
  omega

/-- Eliminate variable 0. -/
def elim (rows : List Row) : List Row :=
  (rows.filter fun r => r.head = 0).map Row.tail ++
    (rows.filter fun r => 0 < r.head).flatMap fun p =>
      (rows.filter fun r => r.head < 0).map (combine p)

theorem elim_sat {rows : List Row} (h : ∀ r ∈ rows, r.Sat x) :
    ∀ r ∈ elim rows, r.Sat fun k => x (k + 1) := by
  intro r hr
  simp only [elim, List.mem_append, List.mem_map, List.mem_filter, List.mem_flatMap,
    decide_eq_true_eq] at hr
  rcases hr with ⟨s, ⟨hs, h0⟩, rfl⟩ | ⟨p, ⟨hp, hp0⟩, n, ⟨hn, hn0⟩, rfl⟩
  · have := h s hs
    unfold Row.Sat at *
    rw [Row.sat_split, h0] at this
    simpa using this
  · exact combine_sat hp0 hn0 (h p hp) (h n hn)

def width (rows : List Row) : Nat := rows.foldl (fun n r => Nat.max n r.1.length) 0

/-- A row without variables and with a negative constant. -/
def Row.absurd (r : Row) : Bool := r.1.all (· = 0) && r.2 < 0

theorem dot_zero : ∀ as x, (as.all fun a => decide (a = 0)) = true → dot as x = 0
  | [],      _, _ => rfl
  | a :: as, x, h => by
    simp only [List.all_cons, Bool.and_eq_true, decide_eq_true_eq] at h
    simp [dot, h.1, dot_zero as _ h.2]

def refuteN : Nat → List Row → Bool
  | 0,     rows => rows.any Row.absurd
  | n + 1, rows => rows.any Row.absurd || refuteN n (elim rows)

def refute (rows : List Row) : Bool := refuteN (width rows) rows

theorem absurd_sound {rows : List Row} (h : rows.any Row.absurd = true) :
    ¬ ∀ r ∈ rows, r.Sat x := by
  intro hs
  obtain ⟨r, hr, ha⟩ := List.any_eq_true.1 h
  simp only [Row.absurd, Bool.and_eq_true, decide_eq_true_eq] at ha
  have := hs r hr
  rw [Row.Sat, dot_zero _ _ ha.1] at this
  omega

theorem refuteN_sound : ∀ n rows x, refuteN n rows = true → ¬ ∀ r ∈ rows, Row.Sat r x
  | 0,     _,    _, h => absurd_sound h
  | n + 1, rows, x, h => by
    simp only [refuteN, Bool.or_eq_true] at h
    rcases h with h | h
    · exact absurd_sound h
    · exact fun hs => refuteN_sound n _ _ h (elim_sat hs)

theorem refute_sound {rows : List Row} (h : refute rows = true) : ¬ ∀ r ∈ rows, r.Sat x :=
  refuteN_sound _ _ _ h

end Proof.Linear
