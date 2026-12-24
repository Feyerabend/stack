/-!
# What Lean cannot be: a HoTT kernel

Even an identity type that lives in `Type` gets unique proofs in Lean, because pattern
matching rests on K. Univalence with its computation rule is therefore inconsistent here.
Lean can be the metalanguage for HoTT, but not its host language.
-/

namespace Proof.Identity

inductive Id {A : Type u} : A → A → Type
  | refl (a : A) : Id a a

theorem uip {A : Type u} {a b : A} (p q : Id a b) : p = q := by
  cases p; cases q; rfl

def transport {A B : Type} : Id A B → A → B
  | .refl _ => id

structure Iso (A B : Type) where
  to     : A → B
  inv    : B → A
  to_inv : ∀ b, to (inv b) = b
  inv_to : ∀ a, inv (to a) = a

def notIso : Iso Bool Bool := ⟨not, not, Bool.not_not, Bool.not_not⟩

/-- Univalence with the β-rule is false in Lean. -/
theorem no_univalence
    (ua   : {A B : Type} → Iso A B → Id A B)
    (beta : ∀ {A B : Type} (e : Iso A B) (a : A), transport (ua e) a = e.to a) :
    False := by
  have h := beta notIso true
  rw [uip (ua notIso) (.refl Bool)] at h
  exact Bool.noConfusion h

end Proof.Identity
