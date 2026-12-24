import Proof.Lists

/-!
# Quicksort

    fn part(p, xs) = match xs with
        Nil => (Nil, Nil)
      | Cons(h, t) => let (a, b) = part(p, t) in
                      if h <= p then (Cons(h, a), b) else (a, Cons(h, b))

    fn quick(xs) = match xs with
        Nil => Nil
      | Cons(p, t) => let (a, b) = part(p, t) in join(p, quick(a), quick(b))

`quick` calls itself on `a` and `b`, which are not parts of `xs` but new lists. That the
program halts therefore does not follow from how the list is built, but from the fact that
`part` never makes it longer.

The order is proved with types (`quick_ok`), the rest by following the run (`quick_run`).
`quick_correct` is the result.
-/

namespace Proof.Lark.Quicksort
open Lists

attribute [local instance] Lists.decls Lists.rdecls Lists.rdecls_sound

/-! ## Programs -/

def part : Expr g (.fn .int (.fn List (.prod List List))) :=
  .recfn (.lam (matchL (.var v₀) (.pair nil nil)
    (.split (.app (.app (.var v₆) (.var v₅)) (.var v₀))
      (.ite (.cmp Examples.le (.var v₃) (.var v₇))
        (.pair (cons (.var v₃) (.var v₁)) (.var v₀))
        (.pair (.var v₁) (cons (.var v₃) (.var v₀)))))))

def quick : Expr g (.fn List List) :=
  .recfn (matchL (.var v₀) nil
    (.split (.app (.app part (.var v₁)) (.var v₀))
      (.app (.app (.app join (.var v₃)) (.app (.var v₇) (.var v₁))) (.app (.var v₇) (.var v₀)))))

/-! ## Types: the answer is sorted -/

abbrev partAt : RTy (.int :: .int :: g) (.fn .int (.fn List (.prod List List))) :=
  .fn (.int fun η v => η p₁ 0 ≤ v ∧ v ≤ η p₀ 0)
    (.fn (between (fun η => η p₂ 0) (fun η => η p₁ 0))
      (.prod (between (fun η => η p₃ 0) (fun η => η p₁ 0))
        (between (fun η => η p₂ 0) (fun η => η p₃ 0))))

/-- `∀ lo hi. (p : {lo ≤ p ≤ hi}) → between lo hi → between lo p × between p hi` -/
abbrev partTy : RTy g (.fn .int (.fn List (.prod List List))) := .all (.all partAt)

theorem instPart {e : Expr g _} (h : HasR Φ rg e partTy) (lo hi : IEnv g → Int) :
    HasR Φ rg e (partAt.ren fun η => IEnv.cons (.const (hi η)) (IEnv.cons (.const (lo η)) η)) :=
  .inst (r := partAt.ren (IEnv.lift fun η => η.cons (.const (lo η)))) (.inst (r := .all partAt) h lo) hi

/-- The call `part(p, xs)` when `p` is a variable. -/
theorem app_part {f : Expr g _} {p : Var g .int} {lo hi : Int} (hf : HasR Φ rg f partTy)
    (hp : ∀ η, Φ η → lo ≤ η p.pos 0 ∧ η p.pos 0 ≤ hi)
    (hxs : HasR Φ rg xs (between (fun _ => lo) fun _ => hi)) :
    HasR Φ rg (.app (.app f (.var p)) xs)
      (.prod (between (fun _ => lo) fun η => η p.pos 0) (between (fun η => η (.there p.pos) 0) fun _ => hi)) := by
  refine .app (ra := between (fun _ => lo) fun _ => hi)
    (.appDen (ra := .int fun _ v => lo ≤ v ∧ v ≤ hi)
      (rb := .fn (between (fun _ => lo) fun _ => hi)
        (.prod (between (fun _ => lo) fun η => η p₁ 0) (between (fun η => η p₂ 0) fun _ => hi)))
      (instPart hf (fun _ => lo) fun _ => hi) (.sub (.den .var) (.base ?_)) .var) hxs
  rintro η h _ rfl; exact hp η h

theorem part_ok : HasR Φ rg part partTy := by
  refine .recGen₂ fun lo hi => .lam (.open (q := 3) (i := fun _ => two lo hi) .var (.case .var
    (.pair (rb := between (fun η => η p₃ 0) fun _ => hi) (.con (.inl .top)) (.con (.inl .top)))
    (.split .var (.split (app_part (lo := lo) (hi := hi) .var ?_ .var)
      (.iteCmp .var .var
        (.pair (rb := between (fun η => η p₇ 0) fun _ => hi)
          (cons_between (.sub (.den .var) (.base ?_)) .var) .var)
        (.pair (rb := between (fun η => η p₇ 0) fun _ => hi)
          .var (cons_between (.sub (.den .var) (.base ?_)) .var)))))))
  · intro η h; exact h.1.1.1.1.1.2
  · rintro η h _ rfl
    have hh : lo ≤ η p₃ 0 ∧ η p₃ 0 ≤ hi := h.1.1.1.1.2
    have := h.2
    simp only [Examples.le, decide_eq_true_eq] at this
    exact ⟨hh.1, this⟩
  · rintro η h _ rfl
    have hh : lo ≤ η p₃ 0 ∧ η p₃ 0 ≤ hi := h.1.1.1.1.2
    have := h.2
    simp only [Examples.le, decide_eq_false_iff_not] at this
    have : ¬ η v₃.pos 0 ≤ η p₇ 0 := this
    exact ⟨by omega, hh.2⟩

abbrev quickAt : RTy (.int :: .int :: g) (.fn List List) :=
  .fn (between (fun η => η p₁ 0) (fun η => η p₀ 0)) (within (fun η => η p₂ 0) (fun η => η p₁ 0))

/-- `∀ lo hi. between lo hi → within lo hi` -/
abbrev quickTy : RTy g (.fn List List) := .all (.all quickAt)

theorem app_quick {f : Expr g _} (hf : HasR Φ rg f quickTy) {lo hi : IEnv g → Int}
    (hxs : HasR Φ rg xs (between lo hi)) : HasR Φ rg (.app f xs) (within lo hi) :=
  .app (ra := between lo hi) (rb := within lo hi)
    (.inst (r := quickAt.ren (IEnv.lift fun η => η.cons (.const (lo η)))) (.inst (r := .all quickAt) hf lo) hi) hxs

/-- The recursive calls choose `lo, p` and `p, hi` as bounds. -/
theorem quick_ok : HasR Φ rg quick quickTy := by
  refine .recGen₂ fun lo hi => .open (q := 3) (i := fun _ => two lo hi) .var (.case .var
    (.con (.inl .top))
    (.split .var (.split (app_part (lo := lo) (hi := hi) part_ok ?_ .var) ?_)))
  · intro η h; exact h.1.2
  · refine .app (ra := within (fun η => η p₃ 0) fun _ => hi) (rb := within (fun _ => lo) fun _ => hi)
      (.app (ra := within (fun _ => lo) fun η => η p₃ 0)
        (rb := .fn (within (fun η => η p₃ 0) fun _ => hi) (within (fun _ => lo) fun _ => hi))
        (.appDen (ra := .int fun _ v => lo ≤ v ∧ v ≤ hi)
          (rb := .fn (within (fun _ => lo) fun η => η p₀ 0)
            (.fn (within (fun η => η p₁ 0) fun _ => hi) (within (fun _ => lo) fun _ => hi)))
          (HasR.instJoin join_ok (fun _ => lo) fun _ => hi)
          (.sub (.den .var) (.base ?_)) .var)
        (app_quick .var .var))
      (app_quick .var .var)
    rintro η h _ rfl; exact h.1.1.1.2

theorem ofList_between : (xs : _root_.List Int) → (∀ x ∈ xs, lo ≤ x ∧ x ≤ hi) →
    Checks (ofList xs) (between (fun _ => lo) fun _ => hi)
  | [], _ => .con (.inl .top)
  | x :: xs, h => by
    refine cons_between (.sub (.den .lit) (.base ?_)) (ofList_between xs fun y hy => h y (.tail _ hy))
    intro _ _ v hv
    rw [show v = x from hv]; exact h x (.head _)

theorem exists_bounds : (xs : _root_.List Int) → ∃ lo hi, ∀ x ∈ xs, lo ≤ x ∧ x ≤ hi
  | []      => ⟨0, 0, by simp⟩
  | x :: xs => by
    obtain ⟨lo, hi, h⟩ := exists_bounds xs
    refine ⟨min lo x, max hi x, fun y hy => ?_⟩
    cases hy with
    | head => omega
    | tail _ hy => have := h y hy; omega

/-- The answer is sorted, for every list. -/
theorem quick_sound {xs : _root_.List Int} (h : Halts (.app quick (ofList xs)) v) :
    (elems v.toExpr).Pairwise (· ≤ ·) := by
  obtain ⟨lo, hi, hxs⟩ := exists_bounds xs
  exact (within_sound (app_quick (lo := fun _ => lo) (hi := fun _ => hi) quick_ok
    (ofList_between xs hxs)) h).1.pairwise

/-! ## The run: the same numbers, and always an answer -/

/-- What `part` computes. -/
def low (p : Int) (xs : _root_.List Int) := xs.filter fun x => Examples.le x p
def high (p : Int) (xs : _root_.List Int) := xs.filter fun x => !Examples.le x p

theorem split_run {σ : Subst g []} {e : Expr g (.prod a b)} {u w} (hu : IsVal u) (hw : IsVal w)
    (he : Reach (e.subst σ) (.pair u w)) :
    Reach ((Expr.split e y).subst σ) (y.subst ((σ.cons u).cons w)) := by
  refine (Reach.within (C := fun e => .split e (y.subst σ.lift.lift)) .split he).trans ?_
  refine .step (.splitV hu hw) ?_
  rw [subst_inst₂]
  exact .refl

theorem part_run (p : Int) : ∃ f, IsVal f ∧ Reach (.app part (.litInt p)) f ∧
    ∀ xs, Reach (.app f (ofList xs)) (.pair (ofList (low p xs)) (ofList (high p xs))) := by
  refine ⟨_, .lam, .step (.betaRec .int) .refl, fun xs => ?_⟩
  induction xs with
  | nil =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst]
    exact matchL_nil rfl
  | cons h t ih =>
    refine .step (.beta (ofList_val _)) ?_
    rw [subst_inst]
    refine (matchL_cons (h := h) (t := t) rfl).trans ?_
    refine (split_run (ofList_val (low p t)) (ofList_val (high p t)) ?_).trans
      (.step (.ite .cmpV) ?_)
    · exact .step (.app₁ (.betaRec .int)) ih
    simp only [low, high, List.filter_cons]
    cases Examples.le h p
    · exact .step .iteF .refl
    · exact .step .iteT .refl

/-- What `quick` computes. The lists get shorter, because the head is gone. -/
def qs : _root_.List Int → _root_.List Int
  | []     => []
  | p :: t => qs (low p t) ++ p :: qs (high p t)
termination_by xs => xs.length
decreasing_by all_goals exact Nat.lt_succ_of_le (List.length_filter_le ..)

theorem quick_run : (xs : _root_.List Int) → Reach (.app quick (ofList xs)) (ofList (qs xs))
  | [] => by
    rw [qs]
    exact .step (.betaRec (ofList_val _)) (matchL_nil rfl)
  | p :: t => by
    rw [qs]
    obtain ⟨f, _, hf, hpart⟩ := part_run p
    obtain ⟨j, hj, hjoin, hj'⟩ := join_run p
    obtain ⟨j', hv, h₁, h₂⟩ := hj' (qs (low p t))
    refine .step (.betaRec (ofList_val _)) ((matchL_cons (h := p) (t := t) rfl).trans ?_)
    refine (split_run (ofList_val (low p t)) (ofList_val (high p t)) ?_).trans ?_
    · exact (Reach.within (C := fun e => .app e (ofList t)) .app₁ hf).trans (hpart t)
    refine (Reach.within (C := fun e => .app (.app e (.app quick (ofList (low p t))))
      (.app quick (ofList (high p t)))) (fun s => .app₁ (.app₁ s)) hjoin).trans ?_
    refine (Reach.within (C := fun e => .app (.app j e)
      (.app quick (ofList (high p t)))) (fun s => .app₁ (.app₂ hj s)) (quick_run (low p t))).trans ?_
    refine (Reach.within (C := fun e => .app e
      (.app quick (ofList (high p t)))) .app₁ h₁).trans ?_
    exact (Reach.within (C := fun e => .app j' e) (.app₂ hv) (quick_run (high p t))).trans (h₂ _)
termination_by xs => xs.length
decreasing_by all_goals exact Nat.lt_succ_of_le (List.length_filter_le ..)

theorem qs_perm : (xs : _root_.List Int) → (qs xs).Perm xs
  | []     => by rw [qs]
  | p :: t => by
    rw [qs]
    exact (List.perm_middle.trans (((qs_perm (low p t)).append (qs_perm (high p t))).cons p)).trans
      ((List.filter_append_perm _ t).cons p)
termination_by xs => xs.length
decreasing_by all_goals exact Nat.lt_succ_of_le (List.length_filter_le ..)

/-- The machine halts on `quick(xs)`, for every list. -/
theorem quick_halts (xs : _root_.List Int) : ∃ v, Halts (.app quick (ofList xs)) v :=
  let ⟨v, h, _⟩ := cek_iff_step.2 ⟨quick_run xs, ofList_val _⟩
  ⟨v, h⟩

/-- The answer has the same numbers as the input, equally many times. -/
theorem quick_perm {xs : _root_.List Int} (h : Halts (.app quick (ofList xs)) v) :
    (elems v.toExpr).Perm xs := by
  obtain ⟨hs, hv⟩ := cek_iff_step.1 ⟨v, h, rfl⟩
  rw [Reach.unique hs hv (quick_run xs) (ofList_val _), elems_ofList]
  exact qs_perm xs

/-- `quick` always gives an answer, and it is the input in ascending order. -/
theorem quick_correct (xs : _root_.List Int) : ∃ v, Halts (.app quick (ofList xs)) v ∧
    (elems v.toExpr).Pairwise (· ≤ ·) ∧ (elems v.toExpr).Perm xs :=
  let ⟨v, h⟩ := quick_halts xs
  ⟨v, h, quick_sound h, quick_perm h⟩

/-- The two sorts give the same answer. -/
theorem quick_eq_sort {xs : _root_.List Int} (h : Halts (.app quick (ofList xs)) v)
    (h' : Halts (.app sort (ofList xs)) w) : elems v.toExpr = elems w.toExpr :=
  ((quick_perm h).trans (sort_perm h').symm).eq_of_pairwise
    (fun _ _ _ _ => Int.le_antisymm) (quick_sound h) (sort_sound h').1

/-! ## Test runs -/

set_option maxRecDepth 8000 in
set_option maxRecDepth 8000 in
example : ((State.init (.app quick (ofList [3, 1, 4, 1, 5]))).run 1000).map (fun v => elems v.toExpr) =
    some [1, 1, 3, 4, 5] := rfl

end Proof.Lark.Quicksort
