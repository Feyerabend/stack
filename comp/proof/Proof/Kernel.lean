/-!
# Three rules that a proof kernel must not have

Each theorem says: a theory with exactly these rules is inconsistent. The corresponding
closed terms of type `Empty` are in `lcore-probes/`, and lcore must reject them.
-/

namespace Proof.Kernel

/-- General recursion. `fix : (A → A) → A` for every type inhabits the empty type. -/
theorem fix_inconsistent (fix : (A : Type) → (A → A) → A) : False :=
  (fix Empty id).elim

/-- Rules for truncation where `elim` lacks the requirement that `B` is a proposition. -/
structure TruncRules where
  T      : Type → Type
  tr     : {A : Type} → A → T A
  squash : {A : Type} → (x y : T A) → x = y
  elim   : {A B : Type} → (A → B) → T A → B
  beta   : {A B : Type} → (f : A → B) → (a : A) → elim f (tr a) = f a

/-- Truncation. Without the proposition requirement, `true = false` follows. -/
theorem trunc_inconsistent (R : TruncRules) : False := by
  have h := congrArg (R.elim (B := Bool) id) (R.squash (R.tr true) (R.tr false))
  rw [R.beta, R.beta] at h
  exact Bool.noConfusion h

/-- With the requirement in place there is a model: Lean's own `Squash`. -/
example {A B : Type} (hB : ∀ x y : B, x = y) (f : A → B) : Squash A → B :=
  Quot.lift f (fun _ _ _ => hB _ _)

/-- `data V where mkV : (A : Type) → (A → V) → V`, with `V : Type`. A kernel accepts
the declaration if it never checks the universe of the constructor. -/
structure SmallV where
  V      : Type
  sup    : (A : Type) → (A → V) → V
  out    : V → (A : Type) × (A → V)
  out_sup : ∀ A f, out (sup A f) = ⟨A, f⟩

namespace SmallV
variable (S : SmallV)

def Mem (x y : S.V) : Prop := ∃ a : (S.out y).1, (S.out y).2 a = x

/-- Russell's set: all `x` that are not members of themselves. -/
def R : S.V := S.sup { x // ¬ S.Mem x x } Subtype.val

theorem mem_R (x : S.V) : S.Mem x S.R ↔ ¬ S.Mem x x := by
  unfold Mem R
  rw [S.out_sup]
  exact ⟨fun ⟨a, h⟩ => h ▸ a.2, fun h => ⟨⟨x, h⟩, rfl⟩⟩

end SmallV

/-- Russell's paradox. -/
theorem smallV_inconsistent (S : SmallV) : False :=
  have h := S.mem_R S.R
  have n : ¬ S.Mem S.R S.R := fun m => h.mp m m
  n (h.mpr n)

end Proof.Kernel
