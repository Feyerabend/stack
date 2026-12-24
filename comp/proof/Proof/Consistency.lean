import Proof.Model

/-!
# The type theory of lcore is consistent

Every rule in `Proof/TypeTheory.lean` holds in the model (`sound`). In the model `Empty` is
empty, so no closed term has type `Empty` (`consistent`).
-/

namespace Proof.Lcore
open Tm

/-! The substitutions are computed to the form `cons … (cons … (comp … shift))`. -/

@[local simp] theorem cons_shift : cons (var 0) shift = var := by funext i; cases i <;> rfl
@[local simp] theorem cons_eta (σ : Sub) : cons (σ 0) (comp shift σ) = σ := by
  funext i; cases i <;> rfl
attribute [local simp] up_eq natStep wStep isProp

/-! ## The rules in the model, without a context -/

theorem El.app (h : El (pi A B) (pi A' B') f g) (k : El A A' a a') :
    El (B.inst a) (B'.inst a') (.app f a) (.app g a') := by
  rw [(bind_inv h.ty).2.2] at h
  exact h a a' k

theorem El.lam (h : T A A')
    (k : ∀ a a', El A A' a a' → El (B.inst a) (B'.inst a') (.app f a) (.app g a')) :
    El (pi A B) (pi A' B') f g := by
  have t : T (pi A B) (pi A' B') := mk_bind (fun _ _ => id) h fun a a' ha => (k a a' ha).ty
  rw [(bind_inv t).2.2]
  exact k

/-- A family of types gives the same type for the same element. -/
theorem El.fam (h : El (pi A (U i)) (pi A' (U i)) P Q) (k : El A A' a a') :
    T (.app P a) (.app Q a') := by
  have := h.app k
  simp only [inst, sub, El_U] at this
  exact this.ty

theorem El.pair (t : T (sig A B) (sig A' B')) (h : El A A' (fst p) (fst q))
    (k : El (B.inst (fst p)) (B'.inst (fst q)) (snd p) (snd q)) : El (sig A B) (sig A' B') p q := by
  rw [(bind_inv t).2.2]
  exact ⟨h, k⟩

theorem El.sig_inv (h : El (sig A B) (sig A' B') p q) :
    El A A' (fst p) (fst q) ∧ El (B.inst (fst p)) (B'.inst (fst q)) (snd p) (snd q) := by
  rw [(bind_inv h.ty).2.2] at h
  exact h

theorem Red.one (h : step a = some b) : Red a b := .head h .refl

theorem El.natrec (hP : El (pi nat (U i)) (pi nat (U i)) P Q)
    (hz : El (.app P .zero) (.app Q .zero) z z') (hs : El (natStep P) (natStep Q) s s')
    (hn : El nat nat n n') :
    El (.app P n) (.app Q n') (.natrec X z s n) (.natrec X' z' s' n') := by
  rw [El_base] at hn
  have N : ∀ {a b}, NatR a b → El nat nat a b := fun h => by rw [El_base]; exact h
  induction hn with
  | zero h h' =>
    refine (hz.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam (N (.zero .refl h'))) (hP.fam (N (.zero h h')))
  | succ h h' r ih =>
    have := (hs.app (N r)).app (by simpa using ih)
    simp at this
    exact (this.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam (N (.succ .refl h' r))) (hP.fam (N (.succ h h' r)))

theorem El.boolrec (hP : El (pi bool (U i)) (pi bool (U i)) P Q)
    (ht : El (.app P .tt) (.app Q .tt) t t') (hf : El (.app P .ff) (.app Q .ff) f f')
    (hb : El bool bool b b') :
    El (.app P b) (.app Q b') (.boolrec X t f b) (.boolrec X' t' f' b') := by
  rw [El_base] at hb
  have N : ∀ {a b}, baseR .bool a b → El bool bool a b := fun h => by rw [El_base]; exact h
  rcases hb with ⟨h, h'⟩ | ⟨h, h'⟩
  · exact (ht.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam (N (.inl ⟨.refl, h'⟩))) (hP.fam (N (.inl ⟨h, h'⟩)))
  · exact (hf.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam (N (.inr ⟨.refl, h'⟩))) (hP.fam (N (.inr ⟨h, h'⟩)))

theorem El.unitrec (hP : El (pi unit (U i)) (pi unit (U i)) P Q)
    (hp : El (.app P .star) (.app Q .star) p p') (hs : El unit unit s s') :
    El (.app P s) (.app Q s') (.unitrec X p s) (.unitrec X' p' s') := by
  rw [El_base] at hs
  have N : ∀ {a b}, baseR .unit a b → El unit unit a b := fun h => by rw [El_base]; exact h
  obtain ⟨h, h'⟩ := hs
  exact (hp.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
    (hP.fam (N ⟨.refl, h'⟩)) (hP.fam (N ⟨h, h'⟩))

theorem El.inl (h : El A A' a a') (k : T B B') : El (.sum A B) (.sum A' B') (.inl a) (.inl a') := by
  rw [El_sum h.ty k]; exact .inl ⟨_, _, .refl, .refl, h⟩

theorem El.inr (k : T A A') (h : El B B' b b') : El (.sum A B) (.sum A' B') (.inr b) (.inr b') := by
  rw [El_sum k h.ty]; exact .inr ⟨_, _, .refl, .refl, h⟩

theorem El.case (hP : El (pi (.sum A B) (U i)) (pi (.sum A' B') (U i)) P Q)
    (hl : El (pi A (.app P.wk (.inl (var 0)))) (pi A' (.app Q.wk (.inl (var 0)))) l l')
    (hr : El (pi B (.app P.wk (.inr (var 0)))) (pi B' (.app Q.wk (.inr (var 0)))) r r')
    (hs : El (.sum A B) (.sum A' B') s s') :
    El (.app P s) (.app Q s') (.case X l r s) (.case X' l' r' s') := by
  have ⟨tA, tB⟩ := sum_inv hs.ty
  have hs' := hs
  rw [El_sum tA tB] at hs
  rcases hs with ⟨a, a', h, h', k⟩ | ⟨a, a', h, h', k⟩
  · have := hl.app k
    simp at this
    exact (this.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam ((k.inl tB).redr h')) (hP.fam hs')
  · have := hr.app k
    simp at this
    exact (this.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam ((El.inr tA k).redr h')) (hP.fam hs')

/-- Recursion one step down in a tree. -/
theorem El.wstep (hs : El (wStep A B P) (wStep A' B' Q) s s') (ha : El A A' a a')
    (hf : El (pi (B.inst a) (W A B).wk) (pi (B'.inst a') (W A' B').wk) f f')
    (ih : ∀ b b', El (B.inst a) (B'.inst a') b b' →
      El (.app P (.app f b)) (.app Q (.app f' b')) (.wrec X s (.app f b)) (.wrec X' s' (.app f' b'))) :
    El (.app P (.sup a f)) (.app Q (.sup a' f'))
      (.app (.app (.app s a) f) (.lam (.wrec X.wk s.wk (.app f.wk (var 0)))))
      (.app (.app (.app s' a') f') (.lam (.wrec X'.wk s'.wk (.app f'.wk (var 0))))) := by
  have h1 := hs.app ha
  simp only [sub, sub_sub] at h1
  have h2 := h1.app (a := f) (a' := f') (by simpa using hf)
  have h3 := h2.app (a := .lam (.wrec X.wk s.wk (.app f.wk (var 0))))
    (a' := .lam (.wrec X'.wk s'.wk (.app f'.wk (var 0)))) (by
      simp
      refine .lam (bind_inv hf.ty).1 fun b b' hb => ?_
      have := (ih b b' hb).red (a' := .app (.lam (.wrec X.wk s.wk (.app f.wk (var 0)))) b)
        (b' := .app (.lam (.wrec X'.wk s'.wk (.app f'.wk (var 0)))) b')
        (.head rfl (by simp; exact .refl)) (.head rfl (by simp; exact .refl))
      simpa using this)
  simpa using h3

theorem El.sup (t : T (W A B) (W A' B')) (ha : El A A' a a')
    (hf : El (pi (B.inst a) (W A B).wk) (pi (B'.inst a') (W A' B').wk) f f') :
    El (W A B) (W A' B') (.sup a f) (.sup a' f') := by
  have e := (bind_inv t).2.2
  rw [e]
  refine .sup .refl .refl ha fun b b' hb => ?_
  have := hf.app hb
  simp only [inst, wk, sub_sub, shift_cons, sub_var] at this
  rw [e] at this
  exact this

theorem El.wrec (hP : El (pi (W A B) (U i)) (pi (W A' B') (U i)) P Q)
    (hs : El (wStep A B P) (wStep A' B' Q) s s') (hw : El (W A B) (W A' B') w w') :
    El (.app P w) (.app Q w') (.wrec X s w) (.wrec X' s' w') := by
  have t := hw.ty
  have e := (bind_inv t).2.2
  rw [e] at hw
  induction hw with
  | @sup p a f q a' f' h h' ha r ih =>
    have hf : El (pi (B.inst a) (W A B).wk) (pi (B'.inst a') (W A' B').wk) f f' := by
      refine .lam ((bind_inv t).2.1 _ _ ha) fun b b' hb => ?_
      simp only [inst, wk, sub_sub, shift_cons, sub_var]
      rw [e]; exact r b b' hb
    have k := El.sup t ha hf
    exact ((hs.wstep ha hf ih).red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
      (hP.fam (k.redr h')) (hP.fam ((k.redr h').redl h))

theorem El.refl (h : El A A' a a') : El (.Id A a a) (.Id A' a' a') (.refl a) (.refl a') := by
  rw [El_id h h]; exact ⟨h.left, ⟨_, .refl⟩, ⟨_, .refl⟩⟩

theorem El.J (ha : El A A' a a')
    (hP : El (pi A (pi (.Id A.wk a.wk (var 0)) (U k))) (pi A' (pi (.Id A'.wk a'.wk (var 0)) (U k))) P Q)
    (hd : El (.app (.app P a) (.refl a)) (.app (.app Q a') (.refl a')) d d')
    (hp : El (.Id A a b) (.Id A' a' b') p p') :
    El (.app (.app P b) p) (.app (.app Q b') p') (.J X1 X2 X3 d X4 p) (.J Y1 Y2 Y3 d' Y4 p') := by
  have F : ∀ {u u' r r'}, El A A' u u' → El (.Id A a u) (.Id A' a' u') r r' →
      T (.app (.app P u) r) (.app (.app Q u') r') := fun hu hr => by
    have := hP.app hu
    simp at this
    exact this.fam hr
  have hb := (Lcore.id_inv hp.ty).2
  obtain ⟨hab, ⟨x, h⟩, ⟨y, h'⟩⟩ := hp.id_inv
  have hab' := hab.then hb
  refine (hd.red ((h.arg rfl).trans (.one rfl)) ((h'.arg rfl).trans (.one rfl))).cast
    (F hab' ?_) (F hb hp)
  rw [El_id ha hab']
  exact ⟨ha.left, ⟨_, .refl⟩, ⟨_, h'⟩⟩

theorem El.funext (hf : El (pi A B) (pi A' B') f f') (hg : El (pi A B) (pi A' B') g g')
    (hh : El (pi A (.Id B (.app f.wk (var 0)) (.app g.wk (var 0))))
      (pi A' (.Id B' (.app f'.wk (var 0)) (.app g'.wk (var 0)))) h h') :
    El (.Id (pi A B) f g) (.Id (pi A' B') f' g') (.funext h) (.funext h') := by
  rw [El_id hf hg]
  refine ⟨.lam (bind_inv hf.ty).1 fun a a' ha => ?_, ⟨_, .one rfl⟩, ⟨_, .one rfl⟩⟩
  have := hh.app ha
  simp at this
  exact this.id_inv.1.then (hg.left.app ha)

theorem El.tr (h : El A A' a a') : El (.trunc A) (.trunc A') (.tr X a) (.tr X' a') := by
  rw [El_trunc h.ty]; exact ⟨⟨_, _, .refl, h.left⟩, ⟨_, _, .refl, h.right⟩⟩

theorem El.squash (hx : El (.trunc A) (.trunc A') x x') (hy : El (.trunc A) (.trunc A') y y') :
    El (.Id (.trunc A) x y) (.Id (.trunc A') x' y') (.squash x y) (.squash x' y') := by
  have t := trunc_inv hx.ty
  rw [El_id hx hy]
  refine ⟨?_, ⟨_, .one rfl⟩, ⟨_, .one rfl⟩⟩
  rw [El_trunc t] at hx hy ⊢
  exact ⟨hx.1, hy.1⟩

theorem El.truncrec (hh : El (isProp B) (isProp B') h h') (hf : El (pi A B.wk) (pi A' B'.wk) f f')
    (ht : El (.trunc A) (.trunc A') t t') :
    El B B' (.truncrec X1 X2 X3 f t) (.truncrec Y1 Y2 Y3 f' t') := by
  rw [El_trunc (trunc_inv ht.ty)] at ht
  obtain ⟨⟨_, u, r, hu⟩, ⟨_, v, r', hv⟩⟩ := ht
  have fu := hf.app hu
  have fv := hf.app hv
  simp at fu fv
  have hy := hh.app fu
  simp at hy
  have hy := hy.app fv
  simp at hy
  exact (hy.id_inv.1.then fv).red ((r.arg rfl).trans (.one rfl)) ((r'.arg rfl).trans (.one rfl))

/-! ## Contexts -/

/-- `σ` and `σ'` substitute the same element for each variable in `Γ`. -/
def Env : Ctx → Sub → Sub → Prop
  | [], _, _ => True
  | A :: Γ, σ, σ' => Env Γ (comp shift σ) (comp shift σ') ∧
      El (A.sub (comp shift σ)) (A.sub (comp shift σ')) (σ 0) (σ' 0)

theorem Env.symm : ∀ {Γ σ σ'}, Env Γ σ σ' → Env Γ σ' σ
  | [], _, _, _ => trivial
  | _ :: _, _, _, h => ⟨h.1.symm, h.2.flip⟩

theorem Env.trans : ∀ {Γ σ σ' σ''}, Env Γ σ σ' → Env Γ σ' σ'' → Env Γ σ σ''
  | [], _, _, _, _, _ => trivial
  | _ :: _, _, _, _, h, k => ⟨h.1.trans k.1, h.2.trans k.2⟩

theorem Env.look (h : Env Γ σ σ') (l : Look Γ i A) : El (A.sub σ) (A.sub σ') (σ i) (σ' i) := by
  induction l generalizing σ σ' with
  | zero => simpa using h.2
  | succ _ ih => simpa using ih h.1

/-- `Γ ⊢ a ≡ b ∶ A` read in the model. -/
def Sem (Γ : Ctx) (a b A : Tm) : Prop :=
  ∀ σ σ', Env Γ σ σ' → El (A.sub σ) (A.sub σ') (a.sub σ) (b.sub σ')

theorem Sem.symm (h : Sem Γ a b A) : Sem Γ b a A := fun σ σ' e => (h σ' σ e.symm).flip

theorem Sem.trans (h : Sem Γ a b A) (k : Sem Γ b c A) : Sem Γ a c A := fun σ σ' e =>
  (h σ σ' e).trans (k σ' σ' (e.symm.trans e))

theorem Sem.left (h : Sem Γ a b A) : Sem Γ a a A := h.trans h.symm

theorem Sem.ur (h : Sem Γ A B (U i)) (e : Env Γ σ σ') : UR i (A.sub σ) (B.sub σ') := by
  have := h σ σ' e
  simpa only [sub, El_U] using this

theorem Sem.ty (h : Sem Γ A B (U i)) (e : Env Γ σ σ') : T (A.sub σ) (B.sub σ') := (h.ur e).ty

/-- The binder opened with two equal elements. -/
theorem Sem.open (h : Sem (A :: Γ) b b' B) (e : Env Γ σ σ')
    (k : El (A.sub σ) (A.sub σ') a a') :
    El ((B.sub (up σ)).inst a) ((B.sub (up σ')).inst a')
      ((b.sub (up σ)).inst a) ((b'.sub (up σ')).inst a') := by
  have := h (cons a σ) (cons a' σ') ⟨e, k⟩
  simpa using this

theorem Sem.bind_ty (h : T (A.sub σ) (A.sub σ')) (k : Sem (A :: Γ) B B (U j)) (e : Env Γ σ σ') :
    T ((Tm.bind f A B).sub σ) ((Tm.bind f A B).sub σ') :=
  mk_bind (fun _ _ => id) h fun a a' ha => by
    have := k.open e ha
    simp only [sub, El_U] at this
    exact this.ty

/-- Correct the type on the right-hand side. -/
theorem El.as (h : El A B a b) (k : El A C c d) : El A C a b := h.castr k.ty

/-! ## Every rule holds -/

theorem sound (h : Γ ⊢ a ≡ b ∶ A) : Sem Γ a b A := by
  induction h with
  | var l => exact fun σ σ' e => e.look l
  | symm _ ih => exact ih.symm
  | trans _ _ ih ih' => exact ih.trans ih'
  | conv _ _ ih ihA =>
    exact fun σ σ' e => (ih σ σ' e).cast (ihA.ty e) (ihA.symm.left.ty e)
  | univ =>
    intro σ σ' e
    simp only [sub, El_U]
    exact ⟨_, .univ .refl .refl (lev_iff.mpr ⟨Nat.lt_succ_self _, rfl⟩)⟩
  | base =>
    intro σ σ' e
    simp only [sub, El_U]
    exact ⟨_, .base .refl .refl⟩
  | bind _ _ ihA ihB =>
    intro σ σ' e
    simp only [sub, El_U]
    refine mk_bind lev_all ((ihA.ur e).mono (Nat.le_max_left _ _)) fun a a' ha => ?_
    have := ihB.open e (ha.castr (ihA.left.ty e))
    simp only [sub, El_U] at this
    exact this.mono (Nat.le_max_right _ _)
  | lam _ _ ihA ihb =>
    exact fun σ σ' e => .lam (ihA.ty e) fun a a' ha =>
      (ihb.open e ha).red (.one rfl) (.one rfl)
  | app _ _ ihf iha =>
    intro σ σ' e
    simpa using ((ihf σ σ' e).app (iha σ σ' e)).as ((ihf.left σ σ' e).app (iha.left σ σ' e))
  | beta _ _ _ ihA ihb iha =>
    intro σ σ' e
    have := (ihb.open e (iha σ σ' e)).redl (.one (a := .app (.lam _) _) rfl)
    simpa using this
  | eta _ ih =>
    intro σ σ' e
    refine .lam (bind_inv (ih σ σ' e).ty).1 fun a a' ha => ?_
    refine ((ih σ σ' e).app ha).redr (.head rfl ?_)
    simp; exact .refl
  | funext _ _ _ ihf ihg ihh =>
    intro σ σ' e
    exact .funext (ihf.left σ σ' e) (ihg.left σ σ' e) (by simpa using ihh σ σ' e)
  | @pair A Γ B j a a' b b' _ _ _ ihB iha ihb =>
    intro σ σ' e
    have ha := iha σ σ' e
    have hb := ihb σ σ' e
    have t := ihB.bind_ty (f := .sig) ha.ty e
    have ha' := ha.red (.one (a := .fst (.pair _ (b.sub σ))) rfl)
      (.one (a := .fst (.pair _ (b'.sub σ'))) rfl)
    refine .pair t ha' ?_
    have c := (bind_inv t).2.1
    refine (El.cast (A := _) (B := _) (by simpa using hb) (c _ _ (ha.redr (.one rfl))) (c _ _ ha')).red
      (.one rfl) (.one rfl)
  | fst _ ih => exact fun σ σ' e => (ih σ σ' e).sig_inv.1
  | snd _ ih =>
    intro σ σ' e
    simpa using (ih σ σ' e).sig_inv.2.as (ih.left σ σ' e).sig_inv.2
  | fst_pair _ _ _ _ iha _ => exact fun σ σ' e => (iha σ σ' e).redl (.one rfl)
  | snd_pair _ _ _ _ _ ihb => exact fun σ σ' e => (ihb σ σ' e).redl (.one rfl)
  | @eta_pair Γ p A B _ ih =>
    intro σ σ' e
    have h := ih σ σ' e
    have ⟨h1, h2⟩ := h.sig_inv
    have h1' := h1.redr (.one (a := .fst (.pair _ (.snd (p.sub σ')))) rfl)
    have c := (bind_inv h.ty).2.1
    exact .pair h.ty h1' ((h2.castr (c _ _ h1')).redr (.one rfl))
  | zero => intro σ σ' e; simp only [sub, El_base]; exact .zero .refl .refl
  | succ _ ih =>
    intro σ σ' e
    have := ih σ σ' e
    simp only [sub, El_base] at this ⊢
    exact .succ .refl .refl this
  | natrec _ _ _ _ ihP ihz ihs ihn =>
    exact fun σ σ' e => (El.natrec (ihP.left σ σ' e) (ihz σ σ' e) (by simpa using ihs σ σ' e) (ihn σ σ' e)).castr
      ((ihP.left σ σ' e).fam (ihn.left σ σ' e))
  | natrec_zero _ _ _ _ ihz _ => exact fun σ σ' e => (ihz σ σ' e).redl (.one rfl)
  | @natrec_succ Γ P i z s n _ _ _ _ ihP ihz ihs ihn =>
    intro σ σ' e
    have hs : El (natStep (P.sub σ)) (natStep (P.sub σ')) (s.sub σ) (s.sub σ') := by simpa using ihs σ σ' e
    have r := El.natrec (X := P.sub σ) (X' := P.sub σ') (ihP σ σ' e) (ihz σ σ' e) hs (ihn σ σ' e)
    have := ((ihs σ σ' e).app (ihn σ σ' e)).app (by simpa using r)
    simp at this
    exact this.redl (.one rfl)
  | tt => intro σ σ' e; simp only [sub, El_base]; exact .inl ⟨.refl, .refl⟩
  | ff => intro σ σ' e; simp only [sub, El_base]; exact .inr ⟨.refl, .refl⟩
  | boolrec _ _ _ _ ihP iht ihf ihb =>
    exact fun σ σ' e => (El.boolrec (ihP.left σ σ' e) (iht σ σ' e) (ihf σ σ' e) (ihb σ σ' e)).castr
      ((ihP.left σ σ' e).fam (ihb.left σ σ' e))
  | boolrec_tt _ _ _ _ iht _ => exact fun σ σ' e => (iht σ σ' e).redl (.one rfl)
  | boolrec_ff _ _ _ _ _ ihf => exact fun σ σ' e => (ihf σ σ' e).redl (.one rfl)
  | star => intro σ σ' e; simp only [sub, El_base]; exact ⟨.refl, .refl⟩
  | unitrec _ _ _ ihP ihp ihs =>
    exact fun σ σ' e => (El.unitrec (ihP.left σ σ' e) (ihp σ σ' e) (ihs σ σ' e)).castr
      ((ihP.left σ σ' e).fam (ihs.left σ σ' e))
  | unitrec_star _ _ _ ihp => exact fun σ σ' e => (ihp σ σ' e).redl (.one rfl)
  | abort _ _ _ ihe =>
    intro σ σ' e
    have := ihe σ σ' e
    simp only [sub, El_base] at this
    exact this.elim
  | sum _ _ ihA ihB =>
    intro σ σ' e
    simp only [sub, El_U]
    exact mk_sum ((ihA.ur e).mono (Nat.le_max_left _ _)) ((ihB.ur e).mono (Nat.le_max_right _ _))
  | inl _ _ iha ihB => exact fun σ σ' e => (iha σ σ' e).inl (ihB.ty e)
  | inr _ _ ihA ihb => exact fun σ σ' e => .inr (ihA.ty e) (ihb σ σ' e)
  | case _ _ _ _ ihP ihl ihr ihs =>
    exact fun σ σ' e => (El.case (ihP.left σ σ' e) (by simpa using ihl σ σ' e)
      (by simpa using ihr σ σ' e) (ihs σ σ' e)).castr ((ihP.left σ σ' e).fam (ihs.left σ σ' e))
  | case_inl _ _ _ _ _ _ ihl _ _ iha =>
    intro σ σ' e
    have := (ihl σ σ' e).app (iha σ σ' e)
    simp at this
    exact this.redl (.one rfl)
  | case_inr _ _ _ _ _ _ _ ihr _ ihb =>
    intro σ σ' e
    have := (ihr σ σ' e).app (ihb σ σ' e)
    simp at this
    exact this.redl (.one rfl)
  | @sup A Γ B j a a' f f' _ _ _ ihB iha ihf =>
    intro σ σ' e
    have ha := iha σ σ' e
    have t := ihB.bind_ty (f := .w) ha.ty e
    refine .sup t ha ?_
    have hf := ihf σ σ' e
    have q := mk_bind (k' := .pi) (fun _ _ => id) ((bind_inv t).2.1 _ _ ha)
      (E := (W (A.sub σ) (B.sub (up σ))).wk) (E' := (W (A.sub σ') (B.sub (up σ'))).wk)
      fun b b' _ => by simpa [T] using t
    exact El.castr (by simpa using hf) q
  | wrec _ _ _ ihP ihs ihw =>
    exact fun σ σ' e => (El.wrec (ihP.left σ σ' e) (by simpa using ihs σ σ' e) (ihw σ σ' e)).castr
      ((ihP.left σ σ' e).fam (ihw.left σ σ' e))
  | @wrec_sup Γ P A B i s j a f _ _ _ _ _ ihP ihs ihB iha ihf =>
    intro σ σ' e
    have hs : El (wStep (A.sub σ) (B.sub (up σ)) (P.sub σ)) (wStep (A.sub σ') (B.sub (up σ')) (P.sub σ'))
      (s.sub σ) (s.sub σ') := by simpa using ihs σ σ' e
    have hf : El (pi ((B.sub (up σ)).inst (a.sub σ)) (W (A.sub σ) (B.sub (up σ))).wk)
      (pi ((B.sub (up σ')).inst (a.sub σ')) (W (A.sub σ') (B.sub (up σ'))).wk) (f.sub σ) (f.sub σ') := by
      simpa using ihf σ σ' e
    have t := ihB.bind_ty (f := .w) (iha σ σ' e).ty e
    have := hs.wstep (X := P.sub σ) (X' := P.sub σ') (iha σ σ' e) hf fun b b' hb =>
      .wrec (ihP σ σ' e) hs (by simpa using hf.app hb)
    simpa using this.redl (.one (a := .wrec (P.sub σ) (s.sub σ) (.sup (a.sub σ) (f.sub σ))) rfl)
  | id _ _ _ ihA iha ihb =>
    intro σ σ' e
    have t := ihA.ty e
    simp only [sub, El_U]
    exact mk_id lev_all (ihA.ur e) ((iha σ σ' e).castr t) ((ihb σ σ' e).castr t)
  | refl _ ih => exact fun σ σ' e => (ih σ σ' e).refl.castr (ih.left σ σ' e).refl.ty
  | J _ _ _ _ _ _ ihA iha ihP ihd ihb ihp =>
    intro σ σ' e
    have ha := iha.left σ σ' e
    have hP := ihP.left σ σ' e
    have hb := ihb.left σ σ' e
    refine El.castr (B := .app (.app _ _) _) (.J ha (by simpa using hP) (ihd σ σ' e) (ihp σ σ' e)) ?_
    have := hP.app hb
    simp at this
    exact this.fam (ihp.left σ σ' e)
  | J_refl _ _ _ _ _ _ _ ihd => exact fun σ σ' e => (ihd σ σ' e).redl (.one rfl)
  | trunc _ ih =>
    intro σ σ' e
    simp only [sub, El_U]
    exact mk_trunc (ih.ur e)
  | tr _ _ _ iha => exact fun σ σ' e => (iha σ σ' e).tr
  | squash _ _ ihx ihy =>
    exact fun σ σ' e => (El.squash (ihx σ σ' e) (ihy σ σ' e)).castr
      (El.squash (ihx.left σ σ' e) (ihy.left σ σ' e)).ty
  | truncrec _ _ _ _ _ _ _ ihh ihf iht =>
    exact fun σ σ' e => .truncrec (by simpa using ihh σ σ' e) (by simpa using ihf σ σ' e) (iht σ σ' e)
  | truncrec_tr _ _ _ _ _ _ _ _ ihf iha =>
    intro σ σ' e
    have := (ihf σ σ' e).app (iha σ σ' e)
    simp at this
    exact this.redl (.one rfl)

/-- A closed derivation, read in the model. -/
theorem closed (h : [] ⊢ a ≡ b ∶ A) : El A A a b := by
  have := sound h var var trivial
  simpa using this

/-! ## Consequences -/

/-- `Empty` has no closed proof. -/
theorem consistent : ¬ ([] ⊢ t ∶ empty) := fun h => by
  have := closed h
  rwa [El_base] at this

/-- `n` evaluates to the number `k`. -/
inductive Computes : Tm → Nat → Prop
  | zero : Red n .zero → Computes n 0
  | succ : Red n (.succ m) → Computes m k → Computes n (k + 1)

/-- Equal closed terms of type `Nat` evaluate to the same number. -/
theorem nat_canonical (h : [] ⊢ a ≡ b ∶ nat) : ∃ k, Computes a k ∧ Computes b k := by
  have := closed h
  rw [El_base] at this
  change NatR a b at this
  clear h
  induction this with
  | zero h h' => exact ⟨0, .zero h, .zero h'⟩
  | succ h h' _ ih => obtain ⟨k, i, j⟩ := ih; exact ⟨k + 1, .succ h i, .succ h' j⟩

/-- A closed proof of a sum decides which side holds. -/
theorem sum_canonical (h : [] ⊢ t ∶ .sum A B) : (∃ a, Red t (.inl a)) ∨ ∃ b, Red t (.inr b) := by
  have := closed h
  have ⟨tA, tB⟩ := sum_inv this.ty
  rw [El_sum tA tB] at this
  rcases this with ⟨a, _, h, _⟩ | ⟨a, _, h, _⟩
  · exact .inl ⟨a, h⟩
  · exact .inr ⟨a, h⟩

/-- Anyone who proves `Id A a b` without assumptions has two terms that the model counts as equal. -/
theorem id_closed (h : [] ⊢ p ∶ .Id A a b) : El A A a b := (closed h).id_inv.1

theorem tt_ne_ff : ¬ ([] ⊢ p ∶ .Id bool .tt .ff) := fun h => by
  have := id_closed h
  rw [El_base] at this
  rcases this with ⟨_, h⟩ | ⟨h, _⟩ <;> cases Red.det h .refl rfl rfl

/-- `Type_i` does not have itself as its type. -/
theorem no_type_in_type : ¬ ([] ⊢ U i ∶ U i) := fun h => by
  have := closed h
  rw [El_U] at this
  obtain ⟨_, h⟩ := this
  exact Nat.lt_irrefl _ (lev_iff.mp (h.inv_univ (.inl .refl)).2.2).1

/-- `Nat` and `Sum Unit Nat` are equivalent types, but they cannot be proved equal. So
univalence does not follow from the rules, and this model cannot interpret `ua`. -/
theorem no_univalence : ¬ ([] ⊢ p ∶ .Id (U 0) nat (.sum unit nat)) := fun h => by
  have := id_closed h
  rw [El_U] at this
  obtain ⟨_, h⟩ := this
  cases Red.det (h.inv_base (.inl .refl)).2.1 .refl rfl rfl

/-! ## Derivations that go through, so that the rules are not vacuous -/

/-- The identity on `Nat`. -/
example : [] ⊢ lam (var 0) ∶ pi nat nat := .lam .base (.var .zero)
private theorem Pty : Γ ⊢ lam nat ∶ pi nat (U 0) := .lam (i := 0) .base .base
private theorem cst (h : Γ ⊢ a ∶ nat) : Γ ⊢ app (lam nat) a ≡ nat ∶ U 0 :=
  .beta (B := U 0) (i := 0) .base .base h
private def st : Tm := lam (lam (succ (var 0)))
private theorem st_ty : [] ⊢ st ∶ natStep (lam nat) :=
  .lam .base (.lam (i := 0) (.trans (cst (.var .zero)) (.symm (cst (.var .zero))))
    (.conv (.succ (.conv (.var .zero) (cst (.var (.succ .zero))))) (.symm (cst (.succ (.var (.succ .zero)))))))
private def n1 := succ zero
/-- `1 + 1` written with `natrec` has type `Nat`, so the theorem gives a number. -/
example : ∃ k, Computes (natrec (lam nat) n1 st n1) k ∧ Computes (natrec (lam nat) n1 st n1) k :=
  nat_canonical (.conv (.natrec Pty (.conv (.succ .zero) (.symm (cst .zero))) st_ty (.succ .zero)) (cst (.succ .zero)))

end Proof.Lcore
