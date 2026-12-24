import Proof.Simplify

/-!
# Theorems

A theorem says that two functions of the same type give the same value for all arguments.
`prove` checks a proof one step at a time, and `prove_ok` says that what is accepted is true.
`checkAll_ok` says it of the functions in a program when it runs.
-/

namespace Proof.Lark.Checker

variable [Decls]

/-! ## Arithmetic -/

/-- The term as a linear expression, where everything that is not addition, subtraction or
multiplication by a number counts as an unknown. -/
def lin : K g .int → Tm (K g .int)
  | .int n       => .lit n
  | .arith o x y => (o.tm (lin x) (lin y)).getD (.var (.arith o x y))
  | e            => .var e

/-- There are no other unknowns. -/
abbrev none0 : Nat → Int := fun _ => 0

noncomputable def nums (ρ : Env g) (e : K g .int) : Int := (den e ρ).toInt

theorem lin_ok (ρ : Env g) (e : K g .int) : (lin e).eval none0 (nums ρ) = (den e ρ).toInt := by
  fun_induction lin e with
  | case1 n => rfl
  | case2 o x y ihx ihy =>
    cases h : o.tm (lin x) (lin y) with
    | none => rfl
    | some v =>
      simp only [Option.getD, Op.tm_ok h, ihx, ihy]; rfl
  | case3 => rfl

/-- What `e = b` says about numbers. -/
def says : K g .bool → Bool → P (K g .int)
  | .bool c,    b => if c = b then .tt else .eq (.lit 0) (.lit 1)
  | .cmp o x y, b => if b then o.yes (lin x) (lin y) else o.no (lin x) (lin y)
  | _,          _ => .tt

theorem says_ok {ρ : Env g} {e : K g .bool} {b : Bool} (h : den e ρ = .bool b) :
    (says e b).holds none0 (nums ρ) := by
  unfold says
  split
  · rw [D.bool_inj h]; simp [P.holds]
  · next o x y =>
    have h := D.bool_inj h
    split
    · next hb => subst hb; exact Cmp.yes_ok (by rw [lin_ok, lin_ok]; exact h)
    · next hb =>
      rw [Bool.eq_false_iff.2 hb] at h
      exact Cmp.no_ok (by rw [lin_ok, lin_ok]; exact h)
  · trivial

def Fact.says : Fact g → P (K g .int)
  | ⟨.int, l, r⟩        => .eq (lin l) (lin r)
  | ⟨.bool, l, .bool b⟩ => Checker.says l b
  | _                   => .tt

theorem Fact.says_ok {f : Fact g} {ρ : Env g} (h : f.Ok ρ) : f.says.holds none0 (nums ρ) := by
  unfold Fact.says
  split
  · simp only [P.holds, lin_ok]; exact congrArg D.toInt h
  · exact Checker.says_ok h
  · trivial

def allSay : List (Fact g) → P (K g .int)
  | []      => .tt
  | f :: fs => .and f.says (allSay fs)

theorem allSay_ok {ρ : Env g} : ∀ {fs : List (Fact g)}, (∀ f ∈ fs, f.Ok ρ) →
    (allSay fs).holds none0 (nums ρ)
  | [],     _ => trivial
  | f :: _, h => ⟨Fact.says_ok (h f (.head _)), allSay_ok fun f m => h f (.tail _ m)⟩

/-- No numbers fulfil `p`. -/
def never (p : P (K g .int)) : Bool :=
  let ks := p.vars.eraseDups
  let q : P Nat := p.bind fun v => .var (ks.idxOf v)
  close q (must q).eraseDups Linear.refute

theorem never_ok {p : P (K g .int)} (h : never p = true) (η : K g .int → Int) :
    ¬ p.holds none0 η := by
  intro hp
  unfold never at h
  generalize hks : p.vars.eraseDups = ks at h
  let f : Nat → Int := fun i => ((ks[i]?).map η).getD 0
  have hm : ∀ a ∈ p.vars, η a = f (ks.idxOf a) := by
    intro a ha
    have hk := List.idxOf_lt_length_of_mem (hks ▸ List.mem_eraseDups.2 ha : a ∈ ks)
    simp only [f, List.getElem?_eq_getElem hk, List.getElem_idxOf hk, Option.map, Option.getD]
  rw [P.holds_congr hm] at hp
  have hq : (p.bind fun v => .var (ks.idxOf v) : P Nat).holds none0 f := by
    rw [P.holds_bind]; exact hp
  exact close_sound (fun _ h => Linear.refute_sound h) h hq fun r hm =>
    must_sat hq r (List.mem_eraseDups.1 hm)

/-- The two are equal under the known equations, by cases on the conditions and by arithmetic
in what the terms are built of. -/
def eqv : {t : Ty} → List (Fact g) → K g t → K g t → Bool
  | _, fs, .ite c x y, r =>
    (never (allSay (truth c true ++ fs)) || eqv (truth c true ++ fs) x r) &&
    (never (allSay (truth c false ++ fs)) || eqv (truth c false ++ fs) y r)
  | _, fs, l, .ite c x y =>
    (never (allSay (truth c true ++ fs)) || eqv (truth c true ++ fs) l x) &&
    (never (allSay (truth c false ++ fs)) || eqv (truth c false ++ fs) l y)
  | _, fs, .con x, .con y => eqv fs x y
  | _, fs, .inl x, .inl y => eqv fs x y
  | _, fs, .inr x, .inr y => eqv fs x y
  | _, fs, .pair x y, .pair x' y' => eqv fs x x' && eqv fs y y'
  | _, fs, .app (a := a) f x, .app (a := a') f' x' =>
    if h : a' = a then eqv fs f (h ▸ f') && eqv fs x (h ▸ x') else false
  | .int, fs, l, r => l = r || never (.and (.ne (lin l) (lin r)) (allSay fs))
  | .bool, fs, l, r => l = r ||
    (never (.and (says l true) (.and (says r false) (allSay fs))) &&
     never (.and (says l false) (.and (says r true) (allSay fs))))
  | _, _, l, r => l = r
termination_by _ _ l r => sizeOf l + sizeOf r
decreasing_by all_goals (subst_eqs; simp_wf; try omega)

theorem truth_true {ρ : Env g} {c : K g .bool} {b : Bool} (h : (den c ρ).toBool = b)
    {fs : List (Fact g)} (hf : ∀ f ∈ fs, f.Ok ρ) : ∀ f ∈ truth c b ++ fs, f.Ok ρ :=
  fun f m => (List.mem_append.1 m).elim
    (truth_ok c rfl b (by rw [← h]; exact (D.bool_eta _).symm) f) (hf f)

theorem eqv_ok {ρ : Env g} {t : Ty} {fs : List (Fact g)} (l r : K g t) (h : eqv fs l r = true)
    (hf : ∀ f ∈ fs, f.Ok ρ) : den l ρ = den r ρ := by
  have or {fs : List (Fact g)} {b : Bool} (h : (never (allSay fs) || b) = true)
      (hf : ∀ f ∈ fs, f.Ok ρ) : b = true := by
    rcases Bool.or_eq_true_iff.1 h with h | h
    · exact (never_ok h _ (allSay_ok hf)).elim
    · exact h
  fun_induction eqv fs l r with
  | case1 _ fs c x y r ihx ihy =>
    simp only [Bool.and_eq_true] at h
    simp only [den]
    split
    · next hc => have := truth_true hc hf; exact ihx (or h.1 this) this
    · next hc => have := truth_true (Bool.eq_false_iff.2 hc) hf; exact ihy (or h.2 this) this
  | case2 _ fs l c x y _ ihx ihy =>
    simp only [Bool.and_eq_true] at h
    simp only [den]
    split
    · next hc => have := truth_true hc hf; exact ihx (or h.1 this) this
    · next hc => have := truth_true (Bool.eq_false_iff.2 hc) hf; exact ihy (or h.2 this) this
  | case3 fs _ x y ih | case4 fs _ _ x y ih | case5 fs _ _ x y ih => simp only [den, ih h hf]
  | case6 fs _ _ x y x' y' ihx ihy =>
    simp only [Bool.and_eq_true] at h; simp only [den, ihx h.1 hf, ihy h.2 hf]
  | case7 _ fs _ f x f' x' ihf ihx =>
    simp only [Bool.and_eq_true] at h; simp only [den, ihf h.1 hf, ihx h.2 hf]
  | case8 => cases h
  | case9 fs l r =>
    simp only [Bool.or_eq_true, decide_eq_true_eq] at h
    rcases h with rfl | h
    · rfl
    · refine Classical.byContradiction fun hn => never_ok h (nums ρ) ⟨?_, allSay_ok hf⟩
      simp only [P.holds, lin_ok]
      intro e
      exact hn (by rw [← D.int_eta (den l ρ), ← D.int_eta (den r ρ), e])
  | case10 fs l r =>
    simp only [Bool.or_eq_true, Bool.and_eq_true, decide_eq_true_eq] at h
    rcases h with rfl | h
    · rfl
    · cases hl : (den l ρ).toBool <;> cases hr : (den r ρ).toBool <;>
        have el := D.bool_eta (den l ρ) <;> have er := D.bool_eta (den r ρ) <;>
        rw [hl] at el <;> rw [hr] at er
      · rw [← el, ← er]
      · exact (never_ok h.2 (nums ρ) ⟨says_ok el.symm, says_ok er.symm, allSay_ok hf⟩).elim
      · exact (never_ok h.1 (nums ρ) ⟨says_ok el.symm, says_ok er.symm, allSay_ok hf⟩).elim
      · rw [← el, ← er]
  | case11 => rw [of_decide_eq_true h]

/-! ## Equations -/

/-- The equations that follow from `l = r`. `none` says that it is impossible. -/
def expand : {t : Ty} → K g t → K g t → Option (List (Fact g))
  | _, .con x, .con y => expand x y
  | _, .inl x, .inl y | _, .inr x, .inr y => expand x y
  | _, .inl _, .inr _ | _, .inr _, .inl _ => none
  | _, .pair x y, .pair x' y' => match expand x x', expand y y' with
    | some a, some b => some (a ++ b)
    | _,      _      => none
  | _, .int m, .int n => if m = n then some [] else none
  | _, .bool b, .bool c => if b = c then some [] else none
  | .bool, l, .bool b => some (truth l b)
  | .bool, .bool b, r => some (truth r b)
  | t, l, r => some (if l = r then [] else if l.built then [⟨t, r, l⟩] else [⟨t, l, r⟩])

theorem expand_ok {ρ : Env g} {t : Ty} (l r : K g t) (h : den l ρ = den r ρ) :
    ∃ fs, expand l r = some fs ∧ ∀ f ∈ fs, f.Ok ρ := by
  fun_induction expand l r with
  | case1 => rename_i ih; exact ih (D.con_inj h)
  | case2 => rename_i ih; exact ih (D.inl_inj h)
  | case3 => rename_i ih; exact ih (D.inr_inj h)
  | case4 => exact (D.inl_inr h).elim
  | case5 => exact (D.inl_inr h.symm).elim
  | case6 =>
    rename_i hb ha iha ihb
    have h := D.pair_inj h
    obtain ⟨_, ea, ha'⟩ := iha h.1
    obtain ⟨_, eb, hb'⟩ := ihb h.2
    rw [ea] at ha; rw [eb] at hb; cases ha; cases hb
    exact ⟨_, rfl, fun f m => (List.mem_append.1 m).elim (ha' f) (hb' f)⟩
  | case7 =>
    rename_i hn iha ihb
    have h := D.pair_inj h
    obtain ⟨_, ea, _⟩ := iha h.1
    obtain ⟨_, eb, _⟩ := ihb h.2
    exact (hn _ _ ea eb).elim
  | case8 => exact ⟨_, rfl, fun _ h => by cases h⟩
  | case9 => rename_i hn; exact (hn (D.int_inj h)).elim
  | case10 => exact ⟨_, rfl, fun _ h => by cases h⟩
  | case11 => rename_i hn; exact (hn (D.bool_inj h)).elim
  | case12 => exact ⟨_, rfl, truth_ok _ rfl _ h⟩
  | case13 => exact ⟨_, rfl, truth_ok _ rfl _ h.symm⟩
  | case14 =>
    refine ⟨_, rfl, ?_⟩
    split
    · intro _ h; cases h
    · split <;> intro f m <;> cases List.mem_singleton.1 m
      · exact h.symm
      · exact h

/-- The number of unfoldings inside each other that are tried. -/
def depth : Nat := 1000

/-- The term under what is known. -/
def Cx.norm (c : Cx g) (e : K g t) : K g t := Checker.norm depth c (fun _ v => .var v) e

theorem Cx.norm_ok {c : Cx g} {ρ : Env g} (h : c.Ok ρ) (e : K g t) :
    den (c.norm e) ρ = den e ρ := Checker.norm_ok depth e h

/-- Adds equations, simplified by those before them. `none` says that they are impossible. -/
def Cx.learn : Cx g → List (Fact g) → Option (Cx g)
  | c, []      => some c
  | c, f :: fs => match expand (c.norm f.l) (c.norm f.r) with
    | some es => learn { c with facts := c.facts ++ es } fs
    | none    => none

theorem Cx.learn_ok {ρ : Env g} : ∀ {fs : List (Fact g)} {c : Cx g}, c.Ok ρ → (∀ f ∈ fs, f.Ok ρ) →
    ∃ c', c.learn fs = some c' ∧ c'.Ok ρ
  | [],      _, h, _ => ⟨_, rfl, h⟩
  | f :: fs, c, h, hf => by
    obtain ⟨es, he, hs⟩ := expand_ok (ρ := ρ) (c.norm f.l) (c.norm f.r)
      (by rw [norm_ok h, norm_ok h]; exact hf f (.head _))
    simp only [learn, he]
    exact learn_ok ⟨h.defs, fun e m => (List.mem_append.1 m).elim (h.facts e) (hs e)⟩
      fun f m => hf f (.tail _ m)

/-- Adds an equation and simplifies the earlier ones by it. -/
def Cx.assume (c : Cx g) (l r : K g t) : Option (Cx g) :=
  { c with facts := [] : Cx g }.learn (⟨t, c.norm l, c.norm r⟩ :: c.facts)

theorem Cx.Ok.assume {c : Cx g} {ρ : Env g} (h : c.Ok ρ) {l r : K g t} (e : den l ρ = den r ρ) :
    ∃ c', c.assume l r = some c' ∧ c'.Ok ρ := by
  refine learn_ok ⟨h.defs, fun _ h => by cases h⟩ fun f m => ?_
  cases m with
  | head => show den _ ρ = den _ ρ; rw [norm_ok h, norm_ok h, e]
  | tail _ m => exact h.facts f m

/-- Chooses the branch that the known equations show. -/
def settle (fs : List (Fact g)) : K g t → K g t
  | .ite c x y =>
    if eqv fs c (.bool true) then settle fs x
    else if eqv fs c (.bool false) then settle fs y else .ite c x y
  | e => e

theorem settle_ok {ρ : Env g} {fs : List (Fact g)} (hf : ∀ f ∈ fs, f.Ok ρ) (e : K g t) :
    den (settle fs e) ρ = den e ρ := by
  fun_induction settle fs e with
  | case1 => rename_i h ih; rw [ih hf]; simp only [den]; rw [eqv_ok _ _ h hf]; rfl
  | case2 => rename_i h ih; rw [ih hf]; simp only [den]; rw [eqv_ok _ _ h hf]; rfl
  | case3 | case4 => rfl

/-! ## What a theorem says -/

/-- `f` and `h` give the same value for all arguments. With `some k` only for those where
argument number `k` is smaller than `N`. -/
def Below : Option Nat → Nat → (t : Ty) → D t → D t → Prop
  | none,         N, .fn _ b, f, h => ∀ x, Below none N b (.ap f x) (.ap h x)
  | some 0,       N, .fn _ b, f, h => ∀ x, x.1.size < N → Below none N b (.ap f x) (.ap h x)
  | some (k + 1), N, .fn _ b, f, h => ∀ x, Below (some k) N b (.ap f x) (.ap h x)
  | none,         _, _,       f, h => f = h
  | some _,       N, _,       f, h => 0 < N → f = h

theorem Below.zero : ∀ {t : Ty} {k : Nat} {f h : D t}, Below (some k) 0 t f h
  | .fn _ _, 0,     _, _ => fun _ h => absurd h (Nat.not_lt_zero _)
  | .fn _ _, _ + 1, _, _ => fun _ => Below.zero
  | .int, k, _, _ | .float, k, _, _ | .bool, k, _, _ | .str, k, _, _ | .unit, k, _, _
  | .prod _ _, k, _, _ | .sum _ _, k, _, _ | .data _, k, _, _ => by
    cases k <;> exact fun h => absurd h (Nat.lt_irrefl _)

theorem Below.any : ∀ {t : Ty} {N M : Nat} {f h : D t}, Below none N t f h → Below none M t f h
  | .fn _ _, _, _, _, _, h => fun x => (h x).any
  | .int, _, _, _, _, h | .float, _, _, _, _, h | .bool, _, _, _, _, h | .str, _, _, _, _, h
  | .unit, _, _, _, _, h | .prod _ _, _, _, _, _, h | .sum _ _, _, _, _, _, h
  | .data _, _, _, _, _, h => h

theorem Below.all : ∀ {t : Ty} {k : Nat} {f h : D t}, (∀ N, Below (some k) N t f h) →
    ∀ M, Below none M t f h
  | .fn _ _, 0,     _, _, h => fun _ x => (h (x.1.size + 1) x (Nat.lt_succ_self _)).any
  | .fn _ _, _ + 1, _, _, h => fun M x => Below.all (fun N => h N x) M
  | .int, k, _, _, h | .float, k, _, _, h | .bool, k, _, _, h | .str, k, _, _, h
  | .unit, k, _, _, h | .prod _ _, k, _, _, h | .sum _ _, k, _, _, h
  | .data _, k, _, _, h => by cases k <;> exact fun _ => h 1 Nat.one_pos

theorem Below.plain : ∀ {t : Ty} {f h : D t}, t.plain = true → Below none N t f h → f = h
  | .fn _ _, _, _, h, _ => by cases h
  | .int, _, _, _, h | .float, _, _, _, h | .bool, _, _, _, h | .str, _, _, _, h
  | .unit, _, _, _, h | .prod _ _, _, _, _, h | .sum _ _, _, _, _, h | .data _, _, _, _, h => h

/-- What `Below none` says of the program: for all arguments the two compute to the same
value. -/
def Same : (t : Ty) → Expr [] t → Expr [] t → Prop
  | .fn a b, f, h => ∀ x, IsVal x → Tot a x → Same b (.app f x) (.app h x)
  | _,       l, r => ∃ v, Ev l v ∧ Ev r v

theorem Below.same : ∀ {t : Ty} {f h : D t} {l r : Expr [] t}, Below none N t f h →
    Ev l f.1 → Ev r h.1 → Same t l r
  | .fn _ _, f, h, _, _, e, el, er => fun x hx tx =>
    (e ⟨x, hx, tx⟩).same (.app el (.val hx) (f.ap_ev ⟨x, hx, tx⟩))
      (.app er (.val hx) (h.ap_ev ⟨x, hx, tx⟩))
  | .int, _, _, _, _, e, el, er | .float, _, _, _, _, e, el, er | .bool, _, _, _, _, e, el, er
  | .str, _, _, _, _, e, el, er | .unit, _, _, _, _, e, el, er | .prod _ _, _, _, _, _, e, el, er
  | .sum _ _, _, _, _, _, e, el, er | .data _, _, _, _, _, e, el, er => ⟨_, el, e ▸ er⟩

/-! ## Proofs -/

/-- A term in a proof. Variables and functions are given by number. -/
inductive Raw
  /-- Number `i` of the arguments and parts, the latest first. -/
  | loc (i : Nat)
  /-- Function number `n` in the program. -/
  | glob (n : Nat)
  | unit
  | app (f x : Raw)

/-- A proof. Every step has a number that is given if the step fails. -/
inductive Prf
  /-- Both sides simplify to the same term. -/
  | compute (pos : Nat)
  /-- Both sides are the same by arithmetic. -/
  | arith (pos : Nat)
  /-- Uses theorem number `n` for the arguments given, from right to left if `back`. -/
  | use (pos n : Nat) (xs : List Raw) (back : Bool) (p : Prf)
  /-- `e` has only one form. The names are for its parts. -/
  | one (pos : Nat) (e : Raw) (names : List String) (p : Prf)
  /-- `e` has two forms. -/
  | two (pos : Nat) (e : Raw) (name name' : String) (p q : Prf)

/-- Two terms that ought to be equal. -/
structure Sides where
  ctx : Ctx
  ty  : Ty
  l   : K ctx ty
  r   : K ctx ty

/-- What is wrong, in which step. -/
structure Fail where
  pos   : Nat
  what  : String
  names : List String := []
  sides : Option Sides := none
  /-- It is the program that is at fault, not a step. -/
  whole : Bool := false

/-- A step that leaves the sides `l` and `r`. -/
def Fail.two (pos : Nat) (what : String) (names : List String) (l r : K g t) : Fail :=
  { pos, what, names, sides := some ⟨g, t, l, r⟩ }

/-- A theorem that may be used. -/
structure Lem (g : Ctx) where
  num : Nat
  ty  : Ty
  l   : K g ty
  r   : K g ty
  ind : Option Nat

/-- What there is at a place in a proof. -/
structure St (g : Ctx) where
  cx    : Cx g
  marks : Infos g
  lems  : List (Lem g)
  globs : List (Option ((t : Ty) × Var g t))
  locs  : List ((t : Ty) × K g t)
  names : List String

def Lem.Ok (L : Lem g) (N : Nat) (ρ : Env g) : Prop := Below L.ind N L.ty (den L.l ρ) (den L.r ρ)

structure St.Ok (s : St g) (N : Nat) (ρ : Env g) : Prop where
  cx    : s.cx.Ok ρ
  marks : ∀ t v, (s.marks t v).Ok N (ρ t v).1
  lems  : ∀ L ∈ s.lems, L.Ok N ρ

/-- With one more variable. -/
def St.wk (s : St g) (a : Ty) (i : Info) (name : String) : St (a :: g) where
  cx    := s.cx.wk
  marks := s.marks.cons i
  lems  := s.lems.map fun L => ⟨L.num, L.ty, L.l.wk, L.r.wk, L.ind⟩
  globs := s.globs.map (·.map fun ⟨t, v⟩ => ⟨t, .there v⟩)
  locs  := ⟨a, .var .here⟩ :: s.locs.map fun ⟨t, e⟩ => ⟨t, e.wk⟩
  names := name :: s.names

theorem St.Ok.wk {s : St g} {ρ : Env g} (h : s.Ok N ρ) {x : D a} (hx : i.Ok N x.1) :
    (s.wk a i name).Ok N (ρ.cons x) where
  cx := h.cx.wk x
  marks t v := by cases v with
    | here => exact hx
    | there v => exact h.marks _ v
  lems L m := by
    simp only [St.wk, List.mem_map] at m
    obtain ⟨L, m, rfl⟩ := m
    simp only [Lem.Ok, den_wk]
    exact h.lems L m

def St.elab (s : St g) : Raw → Option ((t : Ty) × K g t)
  | .loc i  => s.locs[i]?
  | .glob n => (s.globs[n]?).join.map fun ⟨t, v⟩ => ⟨t, .var v⟩
  | .unit => some ⟨.unit, .unit⟩
  | .app f x => match s.elab f, s.elab x with
    | some ⟨.fn a b, f⟩, some ⟨a', x⟩ => if h : a' = a then some ⟨b, .app f (h ▸ x)⟩ else none
    | _, _ => none

/-- The term is certainly smaller than the argument the induction is on. -/
def St.small (s : St g) : K g t → Bool
  | .var v => s.marks _ v == .lt
  | _      => false

theorem St.Ok.small {s : St g} {ρ : Env g} (h : s.Ok N ρ) (e : K g t) (hs : s.small e = true) :
    (den e ρ).1.size < N := by
  cases e with
  | var v =>
    have := h.marks _ v
    rw [beq_iff_eq.1 hs] at this
    exact this
  | _ => cases hs

/-- What is known of a part of `e`. -/
def St.part (s : St g) : K g t → Info
  | .var v => (s.marks _ v).part
  | _      => .any

theorem St.Ok.part {s : St g} {ρ : Env g} (h : s.Ok N ρ) (e : K g t) {w : Expr [] a}
    (hw : w.size < (den e ρ).1.size) : (s.part e).Ok N w := by
  cases e with
  | var v => exact Info.part_ok (h.marks _ v) hw
  | _ => trivial

/-- The theorem for the arguments given. -/
def St.inst (s : St g) : Option Nat → (t : Ty) → K g t → K g t → List ((t : Ty) × K g t) →
    Except String ((t : Ty) × K g t × K g t)
  | o, .fn a b, l, r, ⟨a', x⟩ :: xs =>
    if h : a' = a then
      let x : K g a := h ▸ x
      match o with
      | some 0 => if s.small x then s.inst none b (.app l x) (.app r x) xs
        else .error "the argument of the induction hypothesis is not a part of the variable the \
          induction is on"
      | some (k + 1) => s.inst (some k) b (.app l x) (.app r x) xs
      | none => s.inst none b (.app l x) (.app r x) xs
    else .error "an argument has the wrong type"
  | none, t, l, r, [] => if t.plain then .ok ⟨t, l, r⟩ else .error "arguments are missing"
  | _, _, _, _, [] => .error "arguments are missing"
  | _, _, _, _, _ => .error "too many arguments"

theorem St.Ok.inst {s : St g} {ρ : Env g} (hs : s.Ok N ρ) (o : Option Nat) (t : Ty) (l r : K g t)
    (xs : List ((t : Ty) × K g t)) (h : s.inst o t l r xs = .ok res)
    (hb : Below o N t (den l ρ) (den r ρ)) : den res.2.1 ρ = den res.2.2 ρ := by
  fun_induction St.inst s o t l r xs with
  | case1 => rename_i ih; exact ih h (hb _ (hs.small _ (by assumption)))
  | case2 => cases h
  | case3 _ _ _ _ _ _ _ _ ih => exact ih h (hb _)
  | case4 _ _ _ _ _ _ _ ih => exact ih h (hb _)
  | case5 => cases h
  | case6 => cases h; exact hb.plain (by assumption)
  | case7 => cases h
  | case8 => cases h
  | case9 => cases h

/-- Goes on if the equation is possible. -/
def St.learn (s : St g) (l r : K g t) (go : St g → Except Fail Unit) : Except Fail Unit :=
  match s.cx.assume l r with
  | some c => go { s with cx := c }
  | none   => .ok ()

theorem St.Ok.learn {s : St g} {ρ : Env g} (h : s.Ok N ρ) {l r : K g t}
    (e : den l ρ = den r ρ) {go} (hg : s.learn l r go = .ok ()) :
    ∃ s', s'.Ok N ρ ∧ go s' = .ok () := by
  obtain ⟨c, hc, ok⟩ := h.cx.assume e
  simp only [St.learn, hc] at hg
  exact ⟨{ s with cx := c }, ⟨ok, h.marks, h.lems⟩, hg⟩

/-- Checks that `l` and `r` have the same value. -/
def prove : {g : Ctx} → {t : Ty} → Prf → St g → K g t → K g t → Except Fail Unit
  | _, _, .compute pos, s, l, r =>
    if s.cx.norm l = s.cx.norm r then .ok ()
    else .error (.two pos "the sides are different" s.names (s.cx.norm l) (s.cx.norm r))
  | _, _, .arith pos, s, l, r =>
    if never (allSay s.cx.facts) || eqv s.cx.facts (s.cx.norm l) (s.cx.norm r) then .ok ()
    else .error (.two pos "arithmetic does not show that the sides are equal" s.names
      (s.cx.norm l) (s.cx.norm r))
  | _, _, .use pos n args back p, s, l, r =>
    match s.lems.find? (·.num == n) with
    | none   => .error { pos, what := "the theorem is not known here" }
    | some L => match args.mapM s.elab with
      | none => .error { pos, what := "an argument cannot be used in a theorem" }
      | some xs => match s.inst L.ind L.ty L.l L.r xs with
        | .error e => .error { pos, what := e }
        | .ok ⟨_, a, b⟩ =>
          let a := settle s.cx.facts (s.cx.norm a)
          let b := settle s.cx.facts (s.cx.norm b)
          if a = b then .error (.two pos "the theorem says nothing new here" s.names a b)
          else if back then s.learn b a (prove p · l r) else s.learn a b (prove p · l r)
  | _, _, .one pos e names p, s, l, r => match s.elab e with
    | some ⟨.data d, e⟩ =>
      if (Decls.body d).plain then
        (s.wk (Decls.body d) (s.part e) (names.headD "_")).learn e.wk (.con (.var .here))
          (prove p · l.wk r.wk)
      else .error { pos, what := "the parts cannot be used in a theorem" }
    | some ⟨.prod a b, e⟩ =>
      if a.plain && b.plain then
        ((s.wk a (s.part e) (names.headD "_")).wk b (s.part e) (names.tail.headD "_")).learn
          e.wk.wk (.pair (.var (.there .here)) (.var .here)) (prove p · l.wk.wk r.wk.wk)
      else .error { pos, what := "the parts cannot be used in a theorem" }
    | some ⟨.unit, e⟩ => s.learn e .unit (prove p · l r)
    | _ => .error { pos, what := "there are no cases for this" }
  | _, _, .two pos e n n' p q, s, l, r => match s.elab e with
    | some ⟨.bool, e⟩ => do
      s.learn e (.bool true) (prove p · l r)
      s.learn e (.bool false) (prove q · l r)
    | some ⟨.sum a b, e⟩ =>
      if a.plain && b.plain then do
        (s.wk a (s.part e) n).learn e.wk (.inl (.var .here)) (prove p · l.wk r.wk)
        (s.wk b (s.part e) n').learn e.wk (.inr (.var .here)) (prove q · l.wk r.wk)
      else .error { pos, what := "the parts cannot be used in a theorem" }
    | _ => .error { pos, what := "there are no cases for this" }

theorem bind_ok {a b : Except Fail Unit} (h : (do a; b) = .ok ()) : a = .ok () ∧ b = .ok () := by
  cases a with
  | error => cases h
  | ok => exact ⟨rfl, h⟩

theorem prove_ok : ∀ (p : Prf) {g : Ctx} {t : Ty} {s : St g} {l r : K g t} {ρ : Env g},
    s.Ok N ρ → prove p s l r = .ok () → den l ρ = den r ρ := by
  intro p
  induction p with
  | compute pos =>
    intro g t s l r ρ hs h
    simp only [prove] at h
    split at h
    · next e => rw [← Cx.norm_ok hs.cx l, e, Cx.norm_ok hs.cx]
    · cases h
  | arith pos =>
    intro g t s l r ρ hs h
    simp only [prove] at h
    split at h
    · next e =>
      rcases Bool.or_eq_true_iff.1 e with e | e
      · exact (never_ok e _ (allSay_ok hs.cx.facts)).elim
      · rw [← Cx.norm_ok hs.cx l, eqv_ok _ _ e hs.cx.facts, Cx.norm_ok hs.cx]
    · cases h
  | use pos n args back p ih =>
    intro g t s l r ρ hs h
    simp only [prove] at h
    split at h
    · cases h
    · next L hL =>
      split at h
      · cases h
      · next xs _ =>
        split at h
        · cases h
        · next a b hi =>
          have hab := hs.inst _ _ _ _ _ hi (hs.lems L (List.mem_of_find?_eq_some hL))
          have ea := (settle_ok hs.cx.facts (s.cx.norm a)).trans (Cx.norm_ok hs.cx a)
          have eb := (settle_ok hs.cx.facts (s.cx.norm b)).trans (Cx.norm_ok hs.cx b)
          split at h
          · cases h
          · split at h
            · obtain ⟨s', hs', h⟩ := hs.learn (by rw [ea, eb]; exact hab.symm) h
              exact ih hs' h
            · obtain ⟨s', hs', h⟩ := hs.learn (by rw [ea, eb]; exact hab) h
              exact ih hs' h
  | one pos e names p ih =>
    intro g t s l r ρ hs h
    simp only [prove] at h
    split at h
    · next d e _ =>
      split at h
      · next hp =>
        obtain ⟨x, hx⟩ := D.con_split hp (den e ρ)
        have hw := hs.wk (name := names.headD "_") (x := x) (i := s.part e)
          (hs.part e (by rw [hx]; exact Nat.lt_succ_self _))
        obtain ⟨s', hs', h⟩ := hw.learn (by rw [den_wk, hx]; rfl) h
        have := ih hs' h
        rwa [den_wk, den_wk] at this
      · cases h
    · next a b e _ =>
      split at h
      · next hp =>
        simp only [Bool.and_eq_true] at hp
        obtain ⟨⟨x, y⟩, hx⟩ := D.pair_split hp.1 hp.2 (den e ρ)
        have hw := (hs.wk (name := names.headD "_") (x := x) (i := s.part e)
          (hs.part e (by rw [hx]; simp only [D.pair, Expr.size]; omega))).wk
            (name := names.tail.headD "_") (x := y) (i := s.part e)
          (hs.part e (by rw [hx]; simp only [D.pair, Expr.size]; omega))
        obtain ⟨s', hs', h⟩ := hw.learn (by rw [den_wk, den_wk, hx]; rfl) h
        have := ih hs' h
        rwa [den_wk, den_wk, den_wk, den_wk] at this
      · cases h
    · next e _ =>
      obtain ⟨s', hs', h⟩ := hs.learn (D.unit_eta _) h
      exact ih hs' h
    · cases h
  | two pos e n n' p q ihp ihq =>
    intro g t s l r ρ hs h
    simp only [prove] at h
    split at h
    · next e _ =>
      have h := bind_ok h
      have he := D.bool_eta (den e ρ)
      cases hb : (den e ρ).toBool <;> rw [hb] at he
      · obtain ⟨s', hs', h⟩ := hs.learn he.symm h.2
        exact ihq hs' h
      · obtain ⟨s', hs', h⟩ := hs.learn he.symm h.1
        exact ihp hs' h
    · next a b e _ =>
      split at h
      · next hp =>
        simp only [Bool.and_eq_true] at hp
        have h := bind_ok h
        obtain ⟨x | x, hx⟩ := D.sum_split hp.1 hp.2 (den e ρ)
        · have hw := hs.wk (name := n) (x := x) (i := s.part e)
            (hs.part e (by rw [hx]; exact Nat.lt_succ_self _))
          obtain ⟨s', hs', h⟩ := hw.learn (by rw [den_wk, hx]; rfl) h.1
          have := ihp hs' h
          rwa [den_wk, den_wk] at this
        · have hw := hs.wk (name := n') (x := x) (i := s.part e)
            (hs.part e (by rw [hx]; exact Nat.lt_succ_self _))
          obtain ⟨s', hs', h⟩ := hw.learn (by rw [den_wk, hx]; rfl) h.2
          have := ihq hs' h
          rwa [den_wk, den_wk] at this
      · cases h
    · cases h

/-- What remains of the number after an argument. -/
def rest : Option Nat → Option Nat
  | some (k + 1) => some k
  | _            => none

/-- Checks the proof for arbitrary arguments. With `some k` the argument number `k` is the one
the induction is on. -/
def args : (t : Ty) → Option Nat → {g : Ctx} → St g → K g t → K g t → List String → Prf →
    Except Fail Unit
  | .fn a b, o, _, s, l, r, ns, p =>
    args b (rest o)
      (s.wk a (if o = some 0 then .le else .any) (ns.headD "_"))
      (.app l.wk (.var .here)) (.app r.wk (.var .here)) ns.tail p
  | _, _, _, s, l, r, _, p => prove p s l r

theorem args_ok : ∀ {t : Ty} {o : Option Nat} {g : Ctx} {s : St g} {l r : K g t} {ns p}
    {ρ : Env g}, s.Ok N ρ → args t o s l r ns p = .ok () →
    Below o (N + 1) t (den l ρ) (den r ρ) := by
  intro t
  induction t with
  | fn a b _ ih =>
    intro o g s l r ns p ρ hs h
    have step (x : D a) (hx : o = some 0 → x.1.size < N + 1) :
        Below (rest o) (N + 1) b
          (.ap (den l ρ) x) (.ap (den r ρ) x) := by
      have hw := hs.wk (name := ns.headD "_") (x := x) (i := if o = some 0 then .le else .any)
        (by split
            · next e => exact Nat.le_of_lt_succ (hx e)
            · trivial)
      have := ih hw h
      simp only [den, den_wk] at this
      exact this
    match o with
    | none         => exact fun x => step x (by intro h; cases h)
    | some 0       => exact fun x hx => step x fun _ => hx
    | some (k + 1) => exact fun x => step x (by intro h; cases h)
  | _ =>
    intro o g s l r ns p ρ hs h
    have := prove_ok p hs h
    match o with
    | none => exact this
    | some 0 | some (_ + 1) => exact fun _ => this

/-! ## Theorems in a program -/

/-- A theorem in the program. Function number `num` has the left side for `true` and the right
side for `false`, and the arguments after that. -/
structure Thm where
  num   : Nat
  pos   : Nat
  names : List String
  ind   : Option Nat
  prf   : Prf

/-- Checks the theorem and adds it to those that may be used. -/
def St.thm (s : St g) (T : Thm) : Except Fail (St g) :=
  match (s.globs[T.num]?).join with
  | some ⟨.fn .bool t, v⟩ =>
    let l : K g t := .app (.var v) (.bool true)
    let r : K g t := .app (.var v) (.bool false)
    let s' := match T.ind with
      | some _ => { s with lems := ⟨T.num, t, l, r, T.ind⟩ :: s.lems }
      | none   => s
    match args t T.ind s' l r T.names T.prf with
    | .ok _    => .ok { s with lems := ⟨T.num, t, l, r, none⟩ :: s.lems }
    | .error e => .error e
  | _ => .error { pos := T.pos, what := "it uses a function that is not \
    known to terminate, or something else that a theorem cannot speak of" }

/-- What the theorem says of the functions `vs` in the program. -/
def Thm.True (T : Thm) (vs : List ((t : Ty) × Expr [] t)) : Prop :=
  ∃ t v, vs[T.num]? = some ⟨.fn .bool t, v⟩ ∧
    Same t (.app v (.litBool true)) (.app v (.litBool false))

/-- The variables have the values of the functions. -/
def Agree (gs : List (Option ((t : Ty) × Var g t))) (vs : List ((t : Ty) × Expr [] t))
    (ρ : Env g) : Prop :=
  ∀ (i : Nat) (t : Ty) (v : Var g t), gs[i]? = some (some ⟨t, v⟩) → vs[i]? = some ⟨t, (ρ t v).1⟩

theorem St.thm_ok {T : Thm} {vs} {s s' : St g} {ρ : Env g} (hs : ∀ N, s.Ok N ρ) (ha : Agree s.globs vs ρ)
    (h : s.thm T = .ok s') : (∀ N, s'.Ok N ρ) ∧ s'.globs = s.globs ∧ T.True vs := by
  unfold St.thm at h
  split at h
  · next t v hv =>
    simp only at h
    split at h
    · next hi =>
      cases h
      have all : ∀ M, Below none M t (.ap (ρ _ v) (.bool true)) (.ap (ρ _ v) (.bool false)) := by
        cases hr : T.ind with
        | none =>
          rw [hr] at hi
          exact fun M => (args_ok (hs 0) hi).any
        | some k =>
          rw [hr] at hi
          dsimp only at hi
          refine Below.all (k := k) fun N => ?_
          induction N with
          | zero => exact .zero
          | succ N ih =>
            refine args_ok (s := { s with lems := ⟨T.num, t, _, _, some k⟩ :: s.lems }) ⟨(hs N).cx, (hs N).marks, fun L m => ?_⟩ hi
            cases m with
            | head => exact ih
            | tail _ m => exact (hs N).lems L m
      refine ⟨fun N => ⟨(hs N).cx, (hs N).marks, fun L m => ?_⟩, rfl, t, _, ha _ _ v ?_, ?_⟩
      · cases m with
        | head => exact all N
        | tail _ m => exact (hs N).lems L m
      · revert hv
        cases s.globs[T.num]? with
        | none => intro h; cases h
        | some x => intro h; rw [show x = _ from h]
      · exact (all 0).same (D.ap_ev _ _) (D.ap_ev _ _)
    · cases h
  · cases h

def St.thms (s : St g) : List Thm → Except Fail Unit
  | []      => .ok ()
  | T :: Ts => match s.thm T with
    | .ok s    => s.thms Ts
    | .error e => .error e

theorem St.thms_ok {vs} {ρ : Env g} : ∀ {Ts : List Thm} {s : St g}, (∀ N, s.Ok N ρ) →
    Agree s.globs vs ρ → s.thms Ts = .ok () → ∀ T ∈ Ts, T.True vs
  | [],      _, _, _, _ => fun _ h => by cases h
  | T :: Ts, s, hs, ha, h => by
    simp only [St.thms] at h
    split at h
    · next hT =>
      have := St.thm_ok hs ha hT
      intro T' m
      cases m with
      | head => exact this.2.2
      | tail _ m => exact St.thms_ok this.1 (this.2.1 ▸ ha) h T' m
    · cases h

/-- The definition of `e`, in terms of its own name and those before it. `k` is the argument a
recursion is on. -/
def defOf (m : Emb Γ g) (k : Option Nat) (e : A Γ s) : Option (Def (s :: g) s) :=
  match s, bare e with
  | .fn _ _, .recfn b => (funOf m.keep.keep (k.bind fun k => if k = 0 then none else some (k - 1)) b).map
      fun F => ⟨_, fun _ v => v, .lam (k = some 0) F⟩
  | _, e => (funOf m none e).map fun F => ⟨g, fun _ v => .there v, F⟩

theorem defOf_ok {m : Emb Γ g} {k : Option Nat} {e : A Γ s} {γ : Subst Γ []} {ρ : Env g} {v : D s}
    (hm : m.Ok γ ρ) (hv : Ev (e.erase.subst γ) v.1) (h : defOf m k e = some F) :
    F.body.Ok v (fun t w => ρ.cons v t (F.ren t w)) := by
  unfold defOf at h
  rw [← bare_ok] at hv
  generalize bare e = e at h hv
  split at h
  · next b =>
    simp only [Option.map_eq_some_iff] at h
    obtain ⟨F, hF, rfl⟩ := h
    intro x
    refine funOf_ok _ _ _ ((hm.keep v).keep x) hF ?_
    have hv : v.1 = _ := hv.unique (.val .recfn)
    have := D.ap_ev v x
    rw [hv] at this
    have := this.after (.betaRec x.2.1)
    rw [subst_inst₂] at this
    rw [hv]
    exact this
  · simp only [Option.map_eq_some_iff] at h
    obtain ⟨F, hF, rfl⟩ := h
    exact funOf_ok _ _ _ hm hF hv

def St.def (s : St g) (F : Option (Def (a :: g) a)) (name : String) : St (a :: g) :=
  let s' := s.wk a .any name
  { s' with
    cx := { s'.cx with defs := fun
      | _, .here    => F
      | _, .there v => s'.cx.defs _ (.there v) }
    globs := s'.globs ++ [some ⟨a, .here⟩]
    locs := [] }

theorem St.Ok.def {s : St g} {ρ : Env g} (h : s.Ok N ρ) {v : D a}
    (hF : ∀ D, F = some D → D.body.Ok v (fun t w => ρ.cons v t (D.ren t w))) :
    (s.def F name).Ok N (ρ.cons v) :=
  have hw := h.wk (x := v) (i := .any) (name := name) trivial
  { cx := ⟨fun t w D e => by
      cases w with
      | here => exact hF D e
      | there w => exact hw.cx.defs _ _ D e, hw.cx.facts⟩
    marks := hw.marks
    lems := hw.lems }

/-- `e` is a function, even if it does not always terminate. -/
def isFun (e : A g t) : Bool :=
  match bare e with
  | .lam _ | .recfn _ => true
  | _                 => false

theorem isFun_ok {e : A g t} (h : isFun e = true) (γ : Subst g []) :
    ∃ v, Ev (e.erase.subst γ) v := by
  rw [← bare_ok]
  unfold isFun at h
  split at h
  · next hb => rw [hb]; exact ⟨_, .val .lam⟩
  · next hb => rw [hb]; exact ⟨_, .val .recfn⟩
  · cases h

/-- Checks theorems about the functions in a program. `names` are the names of the functions,
in the same order as in the program. -/
def checkAll : {Γ g : Ctx} → {t : Ty} → Infos Γ → Emb Γ g → St g → List String → List Thm →
    A Γ t → Except Fail Unit
  | _, _, _, I, m, s, ns, Ts, .ann e _ | _, _, _, I, m, s, ns, Ts, .at e _ =>
    checkAll I m s ns Ts e
  | _, _, _, I, m, s, ns, Ts, .lam b => checkAll (I.cons .any) m.drop s ns Ts b
  | _, _, _, I, m, s, ns, Ts, .letE e b => match total I e with
    | some k => checkAll (I.cons .total) m.keep (s.def (defOf m k e) (ns.headD "_")) ns.tail Ts b
    | none   => if isFun e then
        checkAll (I.cons .any) m.drop { s with globs := s.globs ++ [none] } ns.tail Ts b
      else .error { pos := 0, whole := true, what := "the program has a value that is not known to exist" }
  | _, _, _, _, _, s, _, Ts, _ => s.thms Ts

/-- When the program runs, its functions become values that `Q` holds for. -/
def Runs (Q : List ((t : Ty) × Expr [] t) → Prop) : {Γ : Ctx} → {t : Ty} → A Γ t → Subst Γ [] →
    List ((t : Ty) × Expr [] t) → Prop
  | _, _, .ann e _,  γ, vs | _, _, .at e _, γ, vs => Runs Q e γ vs
  | _, _, .lam b,    γ, vs => ∀ x, IsVal x → Runs Q b (γ.cons x) vs
  | _, _, .letE e b, γ, vs => ∃ v, Ev (e.erase.subst γ) v ∧ Runs Q b (γ.cons v) (vs ++ [⟨_, v⟩])
  | _, _, _,         _, vs => Q vs

theorem Agree.def {vs} {F name} {s : St g} {ρ : Env g} (h : Agree s.globs vs ρ) (hl : s.globs.length = vs.length)
    (v : D a) : Agree (s.def F name).globs (vs ++ [⟨a, v.1⟩]) (ρ.cons v) := by
  intro i t w e
  simp only [St.def, St.wk] at e
  rcases Nat.lt_or_ge i s.globs.length with hi | hi
  · rw [List.getElem?_append_left (by simpa using hi), List.getElem?_map] at e
    rw [List.getElem?_append_left (hl ▸ hi)]
    simp only [Option.map_eq_some_iff] at e
    obtain ⟨_, e, ⟨t', w'⟩, rfl, e'⟩ := e
    cases e'
    exact h i _ w' e
  · rw [List.getElem?_append_right (by simpa using hi)] at e
    rw [List.getElem?_append_right (hl ▸ hi), ← hl]
    simp only [List.length_map] at e
    cases hj : i - s.globs.length with
    | zero => rw [hj] at e; cases e; rfl
    | succ => rw [hj] at e; cases e

theorem Agree.skip {vs} {gs : List (Option ((t : Ty) × Var g t))} {ρ : Env g} (h : Agree gs vs ρ)
    (hl : gs.length = vs.length) (v : (t : Ty) × Expr [] t) :
    Agree (gs ++ [none]) (vs ++ [v]) ρ := by
  intro i t w e
  rcases Nat.lt_or_ge i gs.length with hi | hi
  · rw [List.getElem?_append_left hi] at e
    rw [List.getElem?_append_left (hl ▸ hi)]
    exact h i _ w e
  · rw [List.getElem?_append_right hi] at e
    cases hj : i - gs.length <;> rw [hj] at e <;> cases e

theorem checkAll_ok {Γ g : Ctx} {t : Ty} {I : Infos Γ} {m : Emb Γ g} {s : St g} {ns Ts}
    {e : A Γ t} {γ : Subst Γ []} {ρ : Env g} {vs} (h : checkAll I m s ns Ts e = .ok ())
    (hI : ∀ N, I.Ok N γ) (hm : m.Ok γ ρ) (hs : ∀ N, s.Ok N ρ) (ha : Agree s.globs vs ρ)
    (hl : s.globs.length = vs.length) :
    Runs (fun vs => ∀ T ∈ Ts, T.True vs) e γ vs := by
  fun_induction checkAll I m s ns Ts e generalizing vs with
  | case1 | case2 => rename_i ih; exact ih h hI hm hs ha hl
  | case3 =>
    rename_i ih
    exact fun x hx => ih h (fun N => (hI N).cons hx trivial) (hm.drop x) hs ha hl
  | case4 =>
    rename_i ih
    obtain ⟨v, hv, tv⟩ := total_ok hI (by assumption)
    exact ⟨v, hv, ih h (fun N => (hI N).cons hv.1 tv) (hm.keep ⟨v, hv.1, tv⟩)
      (fun N => (hs N).def fun D e => defOf_ok hm hv e) (ha.def hl ⟨v, _⟩)
      (by simp [St.def, St.wk, hl])⟩
  | case5 =>
    rename_i ih
    obtain ⟨v, hv⟩ := isFun_ok (by assumption) _
    exact ⟨v, hv, ih h (fun N => (hI N).cons hv.1 trivial) (hm.drop v)
      (fun N => ⟨(hs N).cx, (hs N).marks, (hs N).lems⟩) (ha.skip hl _) (by simp [hl])⟩
  | case6 => cases h
  | case7 =>
    rename_i hl hn
    unfold Runs
    split <;> first | exact St.thms_ok hs ha h | (exfalso; simp_all; done) |
      (exfalso; rename_i x; first | exact hl _ _ _ rfl HEq.rfl | exact hn _ _ _ rfl | exact hn _ _ _ HEq.rfl)

/-- The state before the first definition. -/
def St.empty : St [] where
  cx := ⟨fun _ v => (nomatch v), []⟩
  marks := fun _ v => nomatch v
  lems := []
  globs := []
  locs := []
  names := []

/-- Checks theorems about a whole program. -/
def checkThms (e : A [] t) (names : List String) (Ts : List Thm) : Except Fail Unit :=
  checkAll (Γ := []) (g := []) (fun _ v => nomatch v) (fun _ v => nomatch v) .empty names Ts e

theorem St.empty_ok (N : Nat) (ρ : Env []) : St.empty.Ok N ρ where
  cx := ⟨fun _ v => (nomatch v), fun _ m => absurd m List.not_mem_nil⟩
  marks := fun _ v => (nomatch v)
  lems := fun _ m => absurd m List.not_mem_nil

/-- What `checkThms` accepts is true when the program runs. -/
theorem checkThms_ok {names Ts} {e : A [] t} (h : checkThms e names Ts = .ok ()) :
    Runs (fun vs => ∀ T ∈ Ts, T.True vs) e .id [] :=
  checkAll_ok (g := []) (ρ := fun _ (v : Var [] _) => (nomatch v)) h (fun _ _ v => (nomatch v)) (fun _ v => (nomatch v))
    (fun _ => St.empty_ok _ _) (fun _ _ _ h => by simp [St.empty] at h) rfl

end Proof.Lark.Checker
