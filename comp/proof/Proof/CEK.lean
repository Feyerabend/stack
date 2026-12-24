import Proof.Descend

/-!
# The CEK machine, and why it follows `Step`

Follows `Eval`, `Return` and the frames in `comp/dev/07/src/cek.py`, for the same fragment
as `Lark.lean`. `VTuple` is a pair here and `VCon` is `con` around `inl`/`inr`; `MatchF`
corresponds to the frames `openK`, `caseK` and `splitK`. The types are part of the machine
state, so the cases `unbound`, `not a function` and `if condition not bool` cannot be
expressed.

The proof goes via `unload`, which reads a machine state back to the expression it stands
for. Each machine step is either a `Step` on that expression or pure bookkeeping, and the
bookkeeping always comes to an end.
-/

namespace Proof.Lark

variable [Decls]

/-! ## The machine -/

mutual
/-- Values: `VInt`, `VFloat`, `VBool`, `VStr`, `VUnit`, `VClosure`. -/
inductive Val : Ty → Type
  | int  (n : Int)  : Val .int
  | flt             : Val .float
  | bool (b : Bool) : Val .bool
  | str  (s : List UInt8) : Val .str
  | unit            : Val .unit
  | clo    : Env g → Expr (a :: g) b → Val (.fn a b)
  /-- `VClosure` with `rec_name` set. -/
  | recclo : Env g → Expr (a :: .fn a b :: g) b → Val (.fn a b)
  | pair : Val a → Val b → Val (.prod a b)
  | inl  : Val a → Val (.sum a b)
  | inr  : Val b → Val (.sum a b)
  | con  : Val (Decls.body d) → Val (.data d)

inductive Env : Ctx → Type
  | nil  : Env []
  | cons : Val t → Env g → Env (t :: g)
end

def Env.lookup : Env g → Var g t → Val t
  | .cons v _, .here    => v
  | .cons _ ρ, .there x => ρ.lookup x

/-- Continuations: `Kont t r` waits for a `t` and finally gives an `r`. -/
inductive Kont : Ty → Ty → Type
  | nil   : Kont r r
  /-- `ApplyFnF` -/
  | appFn  : Expr g a → Env g → Kont b r → Kont (.fn a b) r
  /-- `ApplyArgF` -/
  | appArg : Val (.fn a b) → Kont b r → Kont a r
  /-- `LetF` -/
  | letK   : Expr (a :: g) b → Env g → Kont b r → Kont a r
  /-- `IfF` -/
  | iteK   : Expr g t → Expr g t → Env g → Kont t r → Kont .bool r
  /-- `BinOpLF` and `BinOpRF` -/
  | arithL : (Int → Int → Int) → Expr g .int → Env g → Kont .int r → Kont .int r
  | arithR : (Int → Int → Int) → Val .int → Kont .int r → Kont .int r
  | cmpL   : (Int → Int → Bool) → Expr g .int → Env g → Kont .bool r → Kont .int r
  | cmpR   : (Int → Int → Bool) → Val .int → Kont .bool r → Kont .int r
  /-- The argument of a built-in string function. -/
  | primK  : Prim a b → Kont b r → Kont a r
  /-- `TupleF`, before and after the first component -/
  | pairL  : Expr g b → Env g → Kont (.prod a b) r → Kont a r
  | pairR  : Val a → Kont (.prod a b) r → Kont b r
  | inlK   : Kont (.sum a b) r → Kont a r
  | inrK   : Kont (.sum a b) r → Kont b r
  | conK   : Kont (.data d) r → Kont (Decls.body d) r
  | splitK : Expr (b :: a :: g) t → Env g → Kont t r → Kont (.prod a b) r
  | caseK  : Expr (a :: g) t → Expr (b :: g) t → Env g → Kont t r → Kont (.sum a b) r
  | openK  : Expr (Decls.body d :: g) t → Env g → Kont t r → Kont (.data d) r

/-- What a built-in function answers. -/
def Prim.val : Prim a b → Val a → Val b
  | .len, .str s => .int s.length
  | .index, .pair (.str s) (.int i) => .int (byteAt s i)
  | .slice, .pair (.str s) (.pair (.int a) (.int b)) => .str (Lark.slice s a b)
  | .cat, .pair (.str s) (.str t) => .str (s ++ t)
  | .chr, .int n => .str [UInt8.ofNat (n % 256).toNat]
  | .scmp f, .pair (.str s) (.str t) => .bool (f s t)

inductive State (r : Ty) : Type
  | eval : Expr g t → Env g → Kont t r → State r
  | ret  : Val t → Kont t r → State r

/-- One step. `none` means that the machine is done. -/
def State.step : State r → Option (State r)
  | .eval (.litInt n) _ k  => some (.ret (.int n) k)
  | .eval .litFlt _ k      => some (.ret .flt k)
  | .eval (.litBool b) _ k => some (.ret (.bool b) k)
  | .eval (.litStr s) _ k  => some (.ret (.str s) k)
  | .eval .unit _ k        => some (.ret .unit k)
  | .eval (.var x) ρ k     => some (.ret (ρ.lookup x) k)
  | .eval (.lam b) ρ k     => some (.ret (.clo ρ b) k)
  | .eval (.recfn b) ρ k   => some (.ret (.recclo ρ b) k)
  | .eval (.app f x) ρ k   => some (.eval f ρ (.appFn x ρ k))
  | .eval (.letE e b) ρ k  => some (.eval e ρ (.letK b ρ k))
  | .eval (.ite c x y) ρ k => some (.eval c ρ (.iteK x y ρ k))
  | .eval (.arith f x y) ρ k => some (.eval x ρ (.arithL f y ρ k))
  | .eval (.cmp f x y) ρ k => some (.eval x ρ (.cmpL f y ρ k))
  | .eval (.prim p x) ρ k   => some (.eval x ρ (.primK p k))
  | .eval (.pair x y) ρ k   => some (.eval x ρ (.pairL y ρ k))
  | .eval (.inl x) ρ k      => some (.eval x ρ (.inlK k))
  | .eval (.inr x) ρ k      => some (.eval x ρ (.inrK k))
  | .eval (.con x) ρ k      => some (.eval x ρ (.conK k))
  | .eval (.split e b) ρ k  => some (.eval e ρ (.splitK b ρ k))
  | .eval (.case e x y) ρ k => some (.eval e ρ (.caseK x y ρ k))
  | .eval (.open e b) ρ k   => some (.eval e ρ (.openK b ρ k))
  | .ret _ .nil                 => none
  | .ret v (.arithL f y ρ k) => some (.eval y ρ (.arithR f v k))
  | .ret v (.cmpL f y ρ k) => some (.eval y ρ (.cmpR f v k))
  | .ret (.int n) (.arithR f (.int m) k) => some (.ret (.int (f m n)) k)
  | .ret (.int n) (.cmpR f (.int m) k)   => some (.ret (.bool (f m n)) k)
  | .ret v (.primK p k)         => some (.ret (p.val v) k)
  | .ret v (.pairL y ρ k)       => some (.eval y ρ (.pairR v k))
  | .ret v (.pairR u k)         => some (.ret (.pair u v) k)
  | .ret v (.inlK k)            => some (.ret (.inl v) k)
  | .ret v (.inrK k)            => some (.ret (.inr v) k)
  | .ret v (.conK k)            => some (.ret (.con v) k)
  | .ret (.pair u v) (.splitK b ρ k) => some (.eval b (.cons v (.cons u ρ)) k)
  | .ret (.inl v) (.caseK x _ ρ k)   => some (.eval x (.cons v ρ) k)
  | .ret (.inr v) (.caseK _ y ρ k)   => some (.eval y (.cons v ρ) k)
  | .ret (.con v) (.openK b ρ k)     => some (.eval b (.cons v ρ) k)
  | .ret f (.appFn x ρ k)       => some (.eval x ρ (.appArg f k))
  | .ret v (.appArg (.clo ρ b) k)    => some (.eval b (.cons v ρ) k)
  | .ret v (.appArg (.recclo ρ b) k) =>
      some (.eval b (.cons v (.cons (.recclo ρ b) ρ)) k)
  | .ret v (.letK b ρ k)        => some (.eval b (.cons v ρ) k)
  | .ret (.bool true) (.iteK x _ ρ k)  => some (.eval x ρ k)
  | .ret (.bool false) (.iteK _ y ρ k) => some (.eval y ρ k)

/-- Zero or more machine steps. -/
inductive Run : State r → State r → Prop
  | refl : Run s s
  | cons : s.step = some s' → Run s' s'' → Run s s''

def State.init (e : Expr [] r) : State r := .eval e .nil .nil

/-- The machine started on `e` halts with the value `v`. -/
def Halts (e : Expr [] r) (v : Val r) : Prop := Run (.init e) (.ret v .nil)

/-! ## Readback -/

mutual
def Val.toExpr : Val t → Expr [] t
  | .int n      => .litInt n
  | .flt        => .litFlt
  | .bool b     => .litBool b
  | .str s      => .litStr s
  | .unit       => .unit
  | .clo ρ b    => .lam (b.subst ρ.toSubst.lift)
  | .recclo ρ b => .recfn (b.subst ρ.toSubst.lift.lift)
  | .pair u v   => .pair u.toExpr v.toExpr
  | .inl v      => .inl v.toExpr
  | .inr v      => .inr v.toExpr
  | .con v      => .con v.toExpr

def Env.toSubst : Env g → Subst g []
  | .nil      => Subst.id
  | .cons v ρ => ρ.toSubst.cons v.toExpr
end

def Kont.plug : Kont t r → Expr [] t → Expr [] r
  | .nil, e          => e
  | .appFn x ρ k, e  => k.plug (.app e (x.subst ρ.toSubst))
  | .appArg f k, e   => k.plug (.app f.toExpr e)
  | .letK b ρ k, e   => k.plug (.letE e (b.subst ρ.toSubst.lift))
  | .iteK x y ρ k, e => k.plug (.ite e (x.subst ρ.toSubst) (y.subst ρ.toSubst))
  | .arithL f y ρ k, e => k.plug (.arith f e (y.subst ρ.toSubst))
  | .arithR f u k, e => k.plug (.arith f u.toExpr e)
  | .cmpL f y ρ k, e => k.plug (.cmp f e (y.subst ρ.toSubst))
  | .cmpR f u k, e => k.plug (.cmp f u.toExpr e)
  | .primK p k, e    => k.plug (.prim p e)
  | .pairL y ρ k, e  => k.plug (.pair e (y.subst ρ.toSubst))
  | .pairR u k, e    => k.plug (.pair u.toExpr e)
  | .inlK k, e       => k.plug (.inl e)
  | .inrK k, e       => k.plug (.inr e)
  | .conK k, e       => k.plug (.con e)
  | .splitK b ρ k, e => k.plug (.split e (b.subst ρ.toSubst.lift.lift))
  | .caseK x y ρ k, e =>
      k.plug (.case e (x.subst ρ.toSubst.lift) (y.subst ρ.toSubst.lift))
  | .openK b ρ k, e  => k.plug (.open e (b.subst ρ.toSubst.lift))

def State.unload : State r → Expr [] r
  | .eval e ρ k => k.plug (e.subst ρ.toSubst)
  | .ret v k    => k.plug v.toExpr

theorem Val.isVal : (v : Val t) → IsVal v.toExpr
  | .int _ => .int
  | .flt => .flt
  | .bool _ => .bool
  | .str _ => .str
  | .unit => .unit
  | .clo _ _ => by rw [Val.toExpr]; exact .lam
  | .recclo _ _ => by rw [Val.toExpr]; exact .recfn
  | .pair u v => by rw [Val.toExpr]; exact .pair u.isVal v.isVal
  | .inl v => by rw [Val.toExpr]; exact .inl v.isVal
  | .inr v => by rw [Val.toExpr]; exact .inr v.isVal
  | .con v => by rw [Val.toExpr]; exact .con v.isVal

theorem Prim.val_toExpr : (p : Prim a b) → (v : Val a) → (p.val v).toExpr = p.eval v.toExpr
  | .len, .str _ | .chr, .int _ => by simp only [Prim.val, Val.toExpr]; rfl
  | .index, .pair (.str _) (.int _) | .cat, .pair (.str _) (.str _)
  | .scmp _, .pair (.str _) (.str _) => by simp only [Prim.val, Val.toExpr]; rfl
  | .slice, .pair (.str _) (.pair (.int _) (.int _)) => by
      simp only [Prim.val, Val.toExpr]; rfl

theorem Env.toSubst_lookup : (ρ : Env g) → (x : Var g t) →
    ρ.toSubst t x = (ρ.lookup x).toExpr
  | .cons _ _, .here    => by simp only [Env.toSubst, Env.lookup, Subst.cons]
  | .cons _ ρ, .there x => by
      simp only [Env.toSubst, Env.lookup, Subst.cons]; exact ρ.toSubst_lookup x

theorem Kont.plug_step (k : Kont t r) {e e' : Expr [] t} (s : Step e e') :
    Step (k.plug e) (k.plug e') := by
  induction k with
  | nil => exact s
  | appFn _ _ _ ih => exact ih (.app₁ s)
  | appArg f _ ih => exact ih (.app₂ f.isVal s)
  | letK _ _ _ ih => exact ih (.letE s)
  | iteK _ _ _ _ ih => exact ih (.ite s)
  | arithL _ _ _ _ ih => exact ih (.arith₁ s)
  | arithR _ u _ ih => exact ih (.arith₂ u.isVal s)
  | cmpL _ _ _ _ ih => exact ih (.cmp₁ s)
  | cmpR _ u _ ih => exact ih (.cmp₂ u.isVal s)
  | primK _ _ ih => exact ih (.prim s)
  | pairL _ _ _ ih => exact ih (.pair₁ s)
  | pairR u _ ih => exact ih (.pair₂ u.isVal s)
  | inlK _ ih => exact ih (.inl s)
  | inrK _ ih => exact ih (.inr s)
  | conK _ ih => exact ih (.con s)
  | splitK _ _ _ ih => exact ih (.split s)
  | caseK _ _ _ _ ih => exact ih (.case s)
  | openK _ _ _ ih => exact ih (.open s)

/-! ## The bookkeeping comes to an end -/

def Expr.size : Expr g t → Nat
  | .litInt _ | .litFlt | .litBool _ | .litStr _ | .unit | .var _ => 1
  | .lam _ | .recfn _ => 1
  | .app f x   => f.size + x.size + 1
  | .letE e _  => e.size + 1
  | .ite c _ _ => c.size + 1
  | .pair x y | .arith _ x y | .cmp _ x y => x.size + y.size + 1
  | .inl x | .inr x | .con x | .prim _ x => x.size + 1
  | .split e _ | .case e _ _ | .open e _ => e.size + 1

def Kont.work : Kont t r → Nat
  | .nil          => 0
  | .appFn x _ k  => 2 * x.size + 1 + k.work
  | .appArg _ k | .primK _ k => k.work
  | .letK _ _ k   => k.work
  | .iteK _ _ _ k => k.work
  | .arithL _ y _ k | .cmpL _ y _ k => 2 * y.size + 1 + k.work
  | .arithR _ _ k | .cmpR _ _ k => k.work
  | .pairL y _ k  => 2 * y.size + 1 + k.work
  | .pairR _ k    => k.work + 1
  | .inlK k | .inrK k | .conK k => k.work + 1
  | .splitK _ _ k | .caseK _ _ _ k | .openK _ _ k => k.work

/-- An upper bound on the number of bookkeeping steps before the next real `Step`. -/
def State.work : State r → Nat
  | .eval e _ k => 2 * e.size + k.work
  | .ret _ k    => k.work + 1

/-! ## Simulation -/

/-- Each machine step is bookkeeping, which decreases `work`, or exactly one `Step`. -/
theorem simulation {s s' : State r} (h : s.step = some s') :
    (s'.unload = s.unload ∧ s'.work < s.work) ∨ Step s.unload s'.unload := by
  cases s with
  | eval e ρ k =>
    cases e <;> simp only [State.step, Option.some.injEq] at h <;> subst h <;> left <;>
      simp only [State.unload, Kont.plug, Expr.subst, Val.toExpr, State.work,
        Kont.work, Expr.size, Env.toSubst_lookup, true_and] <;> omega
  | ret v k =>
    cases k with
    | nil => cases h
    | appFn x ρ k =>
      cases h; left
      simp only [State.unload, Kont.plug, State.work, Kont.work, true_and]; omega
    | appArg f k =>
      right
      cases f <;> simp only [State.step, Option.some.injEq] at h <;> subst h <;>
        refine k.plug_step ?_
      · rw [Env.toSubst, ← subst_inst]; exact .beta v.isVal
      · rw [Env.toSubst, Env.toSubst, ← subst_inst₂]; exact .betaRec v.isVal
    | letK b ρ k =>
      cases h; right; refine k.plug_step ?_
      rw [Env.toSubst, ← subst_inst]; exact .letV v.isVal
    | iteK x y ρ k =>
      right
      cases v with
      | bool b => cases b <;> simp only [State.step, Option.some.injEq] at h <;>
                    subst h <;> refine k.plug_step ?_
                  · exact .iteF
                  · exact .iteT
    | arithL f y ρ k =>
      cases h; left
      simp only [State.unload, Kont.plug, State.work, Kont.work, true_and]; omega
    | arithR f u k =>
      right
      cases u with | int m => cases v with | int n =>
        cases h; refine k.plug_step ?_
        simp only [Val.toExpr]; exact .arithV
    | cmpL f y ρ k =>
      cases h; left
      simp only [State.unload, Kont.plug, State.work, Kont.work, true_and]; omega
    | cmpR f u k =>
      right
      cases u with | int m => cases v with | int n =>
        cases h; refine k.plug_step ?_
        simp only [Val.toExpr]; exact .cmpV
    | primK p k =>
      cases h; right; refine k.plug_step ?_
      rw [Prim.val_toExpr]; exact .primV v.isVal
    | pairL y ρ k =>
      cases h; left
      simp only [State.unload, Kont.plug, State.work, Kont.work, true_and]; omega
    | splitK b ρ k =>
      right
      cases v with
      | pair u v =>
        cases h; refine k.plug_step ?_
        rw [Val.toExpr, Env.toSubst, Env.toSubst, ← subst_inst₂]
        exact .splitV u.isVal v.isVal
    | caseK x y ρ k =>
      right
      cases v with
      | inl v =>
        cases h; refine k.plug_step ?_
        rw [Val.toExpr, Env.toSubst, ← subst_inst]; exact .caseL v.isVal
      | inr v =>
        cases h; refine k.plug_step ?_
        rw [Val.toExpr, Env.toSubst, ← subst_inst]; exact .caseR v.isVal
    | openK b ρ k =>
      right
      cases v with
      | con v =>
        cases h; refine k.plug_step ?_
        rw [Val.toExpr, Env.toSubst, ← subst_inst]; exact .openV v.isVal
    | _ =>
      cases h; left
      simp only [State.unload, Kont.plug, Val.toExpr, State.work, Kont.work, true_and]; omega

/-- The machine never gets stuck: if there is no next step, it is done. -/
theorem State.stuck_iff_done {s : State r} : s.step = none ↔ ∃ v, s = .ret v .nil := by
  constructor
  · intro h
    cases s with
    | eval e => cases e <;> simp [State.step] at h
    | ret v k =>
      cases k with
      | nil => exact ⟨v, rfl⟩
      | appArg f => cases f <;> simp [State.step] at h
      | iteK => cases v with | bool b => cases b <;> simp [State.step] at h
      | arithR _ u => cases u; cases v; simp [State.step] at h
      | cmpR _ u => cases u; cases v; simp [State.step] at h
      | splitK => cases v; simp [State.step] at h
      | caseK => cases v <;> simp [State.step] at h
      | openK => cases v; simp [State.step] at h
      | _ => simp [State.step] at h
  · rintro ⟨v, rfl⟩; rfl

theorem State.unload_init (e : Expr [] r) : (State.init e).unload = e :=
  Expr.subst_id e

/-! ## The machine and `Step` say the same thing -/

theorem Run.sound {s s' : State r} (h : Run s s') : ∃ j, Steps j s.unload s'.unload := by
  induction h with
  | refl => exact ⟨0, .refl⟩
  | cons hs _ ih =>
    obtain ⟨j, ih⟩ := ih
    rcases simulation hs with ⟨h, _⟩ | h
    · exact ⟨j, h ▸ ih⟩
    · exact ⟨j + 1, .cons h ih⟩

theorem Run.complete (j : Nat) (s : State r) {w : Expr [] r}
    (hs : Steps j s.unload w) (hw : IsVal w) :
    ∃ v, Run s (.ret v .nil) ∧ v.toExpr = w := by
  cases h : s.step with
  | none =>
    obtain ⟨v, rfl⟩ := State.stuck_iff_done.mp h
    cases hs with
    | refl => exact ⟨v, .refl, rfl⟩
    | cons s _ => exact (v.isVal.no_step s).elim
  | some s' =>
    rcases simulation h with ⟨hu, _⟩ | hst
    · obtain ⟨v, hr, hv⟩ := Run.complete j s' (hu ▸ hs) hw
      exact ⟨v, .cons h hr, hv⟩
    · cases hs with
      | refl => exact (hw.no_step hst).elim
      | @cons _ _ i _ s₁ hs =>
        cases hst.det s₁
        obtain ⟨v, hr, hv⟩ := Run.complete i s' hs hw
        exact ⟨v, .cons h hr, hv⟩
termination_by (j, s.work)

/-- The main theorem: the machine halts with a value that reads back to `w` exactly when
`Step` reduces the program to the value `w`. -/
theorem cek_iff_step {e w : Expr [] r} :
    (∃ v, Halts e v ∧ v.toExpr = w) ↔ (∃ j, Steps j e w) ∧ IsVal w := by
  constructor
  · rintro ⟨v, h, rfl⟩
    obtain ⟨j, h⟩ := Run.sound h
    rw [State.unload_init] at h
    exact ⟨⟨j, h⟩, v.isVal⟩
  · rintro ⟨⟨j, h⟩, hw⟩
    exact Run.complete j (.init e) (by rwa [State.unload_init]) hw

/-! ## Corollaries -/

/-- The refinements hold for the machine's answer, not only for that of the calculus. -/
theorem cek_int_sound [RDecls] [RDecls.Sound] {e : Expr [] .int} (d : Checks e (.int p))
    (h : Halts e (.int n)) : p .nil n := by
  obtain ⟨j, hs⟩ := Run.sound h
  rw [State.unload_init] at hs
  exact int_sound d hs

/-- `fn f(x) = f(x)` makes the machine run for ever. -/
theorem loop_never_halts (v : Val .int) : ¬ Halts loop v := by
  intro h
  obtain ⟨j, hs⟩ := Run.sound h
  rw [State.unload_init] at hs
  have hv := v.isVal
  have stay : ∀ j w, Steps j loop w → w = loop := by
    intro j
    induction j with
    | zero => intro _ h; cases h; rfl
    | succ j ih =>
      intro w h
      cases h with
      | cons s h => cases s.det loop_step; exact ih w h
  exact hv.no_step (stay j _ hs ▸ loop_step)

/-! ## Test runs

`run` actually runs the machine, with a limit on the number of steps. -/

def State.run : Nat → State r → Option (Val r)
  | _, .ret v .nil => some v
  | 0, _           => none
  | n + 1, s       => s.step.bind (State.run n)

theorem State.run_sound (n : Nat) : ∀ {s : State r}, s.run n = some v → Run s (.ret v .nil) := by
  induction n with
  | zero => intro s h; unfold State.run at h; split at h <;> simp_all; exact .refl
  | succ n ih =>
    intro s h
    unfold State.run at h
    split at h
    · cases h; exact .refl
    · contradiction
    · rename_i s _ _ _ hn _
      obtain rfl := Nat.succ.inj hn
      cases hs : s.step with
      | none => simp [hs] at h
      | some s' => rw [hs] at h; exact .cons hs (ih h)

/-- `let x = 2 in if true then (fn y => x)(5) else 0` gives 2: the closure remembers `x`. -/
example : (State.init (.letE (.litInt 2) (.ite (.litBool true)
    (.app (.lam (a := .int) (.var (.there .here))) (.litInt 5)) (.litInt 0)))).run 20
    = some (.int 2) := rfl

/-- `fn f(f) = f`: the parameter shadows the function. -/
example : (State.init (.app (.recfn (a := .int) (.var .here)) (.litInt 7))).run 10
    = some (.int 7) := rfl

example : (State.init loop).run 100 = none := rfl

end Proof.Lark
