import Cubical.Syntax

/-!
# Evaluation and comparison

Terms are evaluated to values. A binder becomes a `Clo`: the body together with the
environment. It is evaluated anew for each argument, so `p @ i` can be stuck for an
unknown `i` and still become the end of the path when the body is evaluated with `i = 0`.

Each new variable gets a number that is never reused. Ordinary variables and
interval variables share number series and environment.

`transp` and `hcomp` compute on lines of values. A line is a value together with the
number of its interval variable, and `act` substitutes an interval value for the variable.
The rules follow section 4.5 of Cohen, Coquand, Huber, Mörtberg (*Cubical Type Theory*),
divided into `transp` and `hcomp` as in section 3.2 of Coquand, Huber, Mörtberg (*On Higher
Inductive Types in Cubical Type Theory*). `Id` and `J` follow section 9.1 of the former.

Every value that is stuck and every `Clo` carries the list `vars` of its interval variables.
`act` leaves a value untouched when the substitution does not concern them, and a substitution
in a `Clo` waits until it gets its argument. The list may contain too much but never too little.
-/

namespace Cubical

mutual
inductive Val where
  | univ (k : Nat)
  | pi (a : Val) (b : Clo) | lam (b : Clo)
  | sigma (a : Val) (b : Clo) | pair (a b : Val)
  | nat | zero | succ (n : Val)
  | bool | tt | ff
  | unit | star
  | empty
  | sum (a b : Val) | inl (a : Val) | inr (b : Val)
  /-- `loop r` where `r` is neither 0 nor 1. A composition in `S1` is also a value, and
    is written `Ne.hcomp .s1`. -/
  | s1 | base | loop (r : Nf)
  | path (a : Clo) (l r : Val) | plam (b : Clo)
  /-- No side is the whole space, for then the value is already replaced by the branch. -/
  | glueTy (a : Val) (s : List (Clause × Val × Val))
  | glue (s : List (Clause × Val × Val)) (a : Val)
  /-- In `idp φ p` the path `p` is constant where `φ` is 1. -/
  | id (a x y : Val) | idp (φ : Nf) (p : Val)
  /-- `vars` is the interval variables that occur, in order. A substitution that does not concern
    them changes nothing. -/
  | ne {vars : List Nat} (n : Ne)
inductive Clo where
  | mk {vars : List Nat} (env : List Ent) (body : Tm)
  /-- `transp` and `hcomp` in a function type and in a path type. They are evaluated only when
    the function gets its argument. -/
  | transpPi {vars : List Nat} (i : Nat) (a : Val) (b : Clo) (φ : Nf) (f : Val)
  | hcompPi {vars : List Nat} (b : Clo) (j : Nat) (s : List (Clause × Val)) (f : Val)
  | transpPath {vars : List Nat} (i : Nat) (a : Clo) (l r : Val) (φ : Nf) (p : Val)
  | hcompPath {vars : List Nat} (a : Clo) (l r : Val) (j : Nat) (s : List (Clause × Val)) (p : Val)
  /-- A substitution that waits until the binder is opened. -/
  | wait {vars : List Nat} (σ : List (Nat × Nf)) (c : Clo)
inductive Ent where
  | val (v : Val)
  | dim (r : Nf)
/-- An expression that is stuck on an unknown variable. -/
inductive Ne where
  | var (x : Nat)
  | app (f : Ne) (x : Val)
  | fst (p : Ne) | snd (p : Ne)
  | natrec (p z s : Val) (n : Ne)
  | boolrec (p t f : Val) (b : Ne)
  | abort (a : Val) (e : Ne)
  | case (p f g : Val) (z : Ne)
  | s1ind (p b l : Val) (x : Ne)
  | unidp (q : Ne) | j (a x p d y : Val) (q : Ne)
  | papp (p : Ne) (r : Nf) (x y : Val)
  | transp (i : Nat) (a : Val) (φ : Nf) (u : Val)
  | hcomp (a : Val) (j : Nat) (s : List (Clause × Val)) (u : Val)
  | unglue (s : List (Clause × Val)) (g : Ne)
end

instance : Inhabited Val := ⟨.star⟩

/-- A system: one branch for each side. The branch is already restricted to its side. -/
abbrev Sys := List (Clause × Val)
/-- A system of pairs: `(T, f)` in a `Glue` type and `(t, f)` in its elements. -/
abbrev Sys₂ := List (Clause × Val × Val)
def fsts (s : Sys₂) : Sys := s.map fun (c, t, _) => (c, t)
def snds (s : Sys₂) : Sys := s.map fun (c, _, f) => (c, f)

structure St where
  globs : Array (String × Val × Val) := #[]
  fresh : Nat := 0
  /-- Self-test: compare the result of every `transp` and `hcomp` with the branches. -/
  test : Bool := false

abbrev M := StateT St (Except String)

/-- An error in the kernel itself. It should never happen for an accepted expression. -/
def bug (m : String) : M α := throw s!"internal error: {m}"

def newVar : M Nat := modifyGet fun s => (s.fresh, { s with fresh := s.fresh + 1 })

/-! ## Which interval variables a value contains -/

/-- The union of two ordered lists. -/
def Vars.or : List Nat → List Nat → List Nat
  | [], ys => ys
  | xs, [] => xs
  | x :: xs, y :: ys =>
    if x < y then x :: Vars.or xs (y :: ys)
    else if y < x then y :: Vars.or (x :: xs) ys
    else x :: Vars.or xs ys
termination_by xs ys => xs.length + ys.length

def Vars.all (xs : List (List Nat)) : List Nat := xs.foldl Vars.or []
def Clause.vars (c : Clause) : List Nat := Vars.all (c.map ([·.1]))
def Nf.vars (r : Nf) : List Nat := Vars.all (r.map Clause.vars)

partial def Val.vars : Val → List Nat
  | .pi a b | .sigma a b => Vars.or a.vars (Clo.vars' b)
  | .lam b | .plam b => Clo.vars' b
  | .pair a b | .sum a b => Vars.or a.vars b.vars
  | .succ a | .inl a | .inr a => a.vars
  | .loop r => Nf.vars r
  | .path a l r => Vars.all [Clo.vars' a, l.vars, r.vars]
  | .glueTy a s | .glue s a =>
    s.foldl (fun xs (c, t, f) => Vars.all [xs, Clause.vars c, t.vars, f.vars]) a.vars
  | .id a x y => Vars.all [a.vars, x.vars, y.vars]
  | .idp φ p => Vars.or (Nf.vars φ) p.vars
  | .ne (vars := xs) _ => xs
  | .univ _ | .nat | .zero | .bool | .tt | .ff | .unit | .star | .empty | .s1 | .base => []
where
  Clo.vars' : Clo → List Nat
  | .mk (vars := xs) .. | .transpPi (vars := xs) .. | .hcompPi (vars := xs) ..
  | .transpPath (vars := xs) .. | .hcompPath (vars := xs) .. | .wait (vars := xs) .. => xs

def Clo.vars : Clo → List Nat := Val.vars.Clo.vars'
def Ent.vars : Ent → List Nat
  | .val v => v.vars
  | .dim r => Nf.vars r
/-- The variables in the branches, except the bound variable `j`. -/
def Sys.vars (s : Sys) : List Nat := Vars.all (s.map fun (c, v) => Vars.or (Clause.vars c) v.vars)
def Vars.but (i : Nat) (xs : List Nat) : List Nat := xs.filter (· != i)

partial def Ne.vars : Ne → List Nat
  | .var _ => []
  | .app f x => Vars.or f.vars x.vars
  | .fst n | .snd n | .unidp n => n.vars
  | .natrec p z s n | .boolrec p z s n | .case p z s n | .s1ind p z s n =>
    Vars.all [p.vars, z.vars, s.vars, n.vars]
  | .abort a n => Vars.or a.vars n.vars
  | .j a x p d y q => Vars.all [a.vars, x.vars, p.vars, d.vars, y.vars, q.vars]
  | .papp p r x y => Vars.all [p.vars, Nf.vars r, x.vars, y.vars]
  | .transp i a φ u => Vars.all [Vars.but i a.vars, Nf.vars φ, u.vars]
  | .hcomp a k s u => Vars.all [a.vars, Vars.but k (Sys.vars s), u.vars]
  | .unglue s n => Vars.or (Sys.vars s) n.vars

/-! These build the values and compute `vars`. -/

def Val.still (n : Ne) : Val := .ne (vars := n.vars) n
def Clo.mkEnv (env : List Ent) (b : Tm) : Clo := .mk (vars := Vars.all (env.map Ent.vars)) env b
def Clo.mkTranspPi (i : Nat) (a : Val) (b : Clo) (φ : Nf) (f : Val) : Clo :=
  .transpPi (vars := Vars.all [Vars.but i (Vars.or a.vars b.vars), Nf.vars φ, f.vars]) i a b φ f
def Clo.mkHcompPi (b : Clo) (j : Nat) (s : Sys) (f : Val) : Clo :=
  .hcompPi (vars := Vars.all [b.vars, Vars.but j (Sys.vars s), f.vars]) b j s f
def Clo.mkTranspPath (i : Nat) (a : Clo) (l r : Val) (φ : Nf) (p : Val) : Clo :=
  .transpPath (vars := Vars.all [Vars.but i (Vars.all [a.vars, l.vars, r.vars]), Nf.vars φ, p.vars])
    i a l r φ p
def Clo.mkHcompPath (a : Clo) (l r : Val) (j : Nat) (s : Sys) (p : Val) : Clo :=
  .hcompPath (vars := Vars.all [a.vars, l.vars, r.vars, Vars.but j (Sys.vars s), p.vars]) a l r j s p

def Val.v (x : Nat) : Val := .still (.var x)

/-- All variables in `r` are interval variables in the environment. -/
def dimsOk (env : List Ent) : IExp → Bool
  | .zero | .one => true
  | .var i => (env[i]? matches some (.dim _))
  | .neg r => dimsOk env r
  | .and r s | .or r s => dimsOk env r && dimsOk env s

/-- Substitution of interval values. The first match applies. -/
abbrev Sub := List (Nat × Nf)
def Sub.get (σ : Sub) (x : Nat) : Nf := (σ.lookup x).getD (.var x)
/-- First `σ`, then `τ`. -/
def Sub.andThen (σ τ : Sub) : Sub := σ.map (fun (x, r) => (x, r.bind τ.get)) ++ τ
/-- What in `σ` changes anything when only the variables `xs` occur. -/
def Sub.limit (σ : Sub) (xs : List Nat) : Sub := xs.filterMap fun x =>
  let r := σ.get x
  if r == Nf.var x then none else some (x, r)
def Clo.mkWait (σ : Sub) (c : Clo) : Clo :=
  match σ.limit c.vars with
  | [] => c
  | σ => .wait (vars := Vars.all (c.vars.map fun x => Nf.vars (σ.get x))) σ c

/-- The side as a substitution: each variable gets its value on the side. -/
def Clause.sub' (c : Clause) : Sub := c.map fun l => (l.1, if l.2 then .one else .zero)
/-- First `σ`, then restriction to `c`. -/
def Sub.on (σ : Sub) (c : Clause) : Sub :=
  σ.map (fun (x, r) => (x, r.bind (Sub.get c.sub'))) ++ c.sub'

/-- The sides where `r = 1`. -/
def Nf.faces (r : Nf) : List Clause := r.filter Clause.ok
def Nf.isOne (r : Nf) : Bool := r.any (·.isEmpty)
def Sys.total (s : Sys) : Option Val := (s.find? (·.1.isEmpty)).map (·.2)

def sameFaces (m n : Nf) : Bool := Side.le m n && Side.le n m

/-- `∀i. φ`: the branches that apply along the whole line. -/
def Sys₂.always (i : Nat) (s : Sys₂) : Sys₂ := s.filter fun (c, _) => c.all (·.1 != i)

/-! Equivalences, as terms. `t a f y` are the positions in the environment. -/

/-- `Σ(x : t). Path a y (f x)`: what `f` sends to `y`. -/
def fiberTm (t a f y : Nat) : Tm :=
  .sigma (.var t) (.path (.var (a + 2)) (.var (y + 1)) (.app (.var (f + 1)) (.var 0)))
/-- `Σ(f : T → A). Π(y : A). isContr (fiber f y)`, in the environment `A, T`. -/
def equivTm : Tm :=
  .sigma (.pi (.var 1) (.var 1)) (.pi (.var 1)
    (.sigma (fiberTm 3 2 1 0) (.pi (fiberTm 4 3 2 1) (.path (fiberTm 6 5 4 3) (.var 1) (.var 0)))))
/-- The identity as an equivalence. -/
def idEquivTm : Tm :=
  .pair (.lam (.var 0)) (.lam (.pair (.pair (.var 0) (.plam (.var 1))) (.lam (.plam (.pair
    (.papp (.snd (.var 1)) (.var 0) (.var 2) (.fst (.var 1)))
    (.plam (.papp (.snd (.var 2)) (.and (.var 1) (.var 0)) (.var 3) (.fst (.var 2)))))))))

def IExp.uses (i : Nat) : IExp → Bool
  | .zero | .one => false
  | .var j => i == j
  | .neg r => r.uses i
  | .and r s | .or r s => r.uses i || s.uses i
/-- Does variable `i` occur in the term? -/
partial def Tm.uses (i : Nat) : Tm → Bool
  | .var k => i == k
  | .glob _ | .univ _ | .nat | .zero | .bool | .tt | .ff | .unit | .star | .empty | .s1 | .base =>
    false
  | .pi a b | .sigma a b => a.uses i || b.uses (i + 1)
  | .lam b | .plam b => b.uses (i + 1)
  | .app a b | .pair a b | .abort a b | .sum a b => a.uses i || b.uses i
  | .fst a | .snd a | .succ a | .inl a | .inr a | .refl a | .unidp a => a.uses i
  | .natrec a b c d | .boolrec a b c d | .case a b c d | .s1ind a b c d =>
    a.uses i || b.uses i || c.uses i || d.uses i
  | .loop r => r.uses i
  | .path a l r => a.uses (i + 1) || l.uses i || r.uses i
  | .papp p r x y => p.uses i || r.uses i || x.uses i || y.uses i
  | .id a x y => a.uses i || x.uses i || y.uses i
  | .idp r p => r.uses i || p.uses i
  | .j a x p d y q => a.uses i || x.uses i || p.uses i || d.uses i || y.uses i || q.uses i
  | .transp a r u => a.uses (i + 1) || r.uses i || u.uses i
  | .hcomp a s u => a.uses i || u.uses i || s.any fun (r, v) => r.uses i || v.uses (i + 1)
  | .comp a s u => a.uses (i + 1) || u.uses i || s.any fun (r, v) => r.uses i || v.uses (i + 1)
  | .glueTy a s | .glue s a => a.uses i || s.any fun (r, t, f) => r.uses i || t.uses i || f.uses i
  | .unglue s a => a.uses i || s.any fun (r, f) => r.uses i || f.uses i

/-- Does the binder ignore its argument? Then the argument need not be evaluated. -/
def Clo.skips : Clo → Bool
  | .mk _ b => !b.uses 0
  | .wait _ c => c.skips
  | _ => false

def envDim (env : List Ent) (i : Nat) : Nf :=
  match env[i]? with
  | some (.dim r) => r
  | _ => .zero

/-- `loop` is `base` at both ends. -/
def vloop (r : Nf) : Val := if Nf.eq r .zero || Nf.eq r .one then .base else .loop r

/-! ## The quick comparison

Two values that are built in the same way are equal, and then nothing needs to be evaluated.
`same` looks only at how the values are written. The answer `true` is certain, `false` says
nothing. -/

unsafe def ptrSameImpl (a b : Val) : Bool := ptrAddrUnsafe a == ptrAddrUnsafe b
/-- Are the values at the same place in memory? -/
@[implemented_by ptrSameImpl] opaque ptrSame (a b : Val) : Bool

deriving instance BEq for IExp
deriving instance BEq for Tm

/-- Bound variables that belong together, innermost first. -/
abbrev Ren := List (Nat × Nat)
/-- The number of the variable, counted so that bound variables that belong together get the same. -/
def Ren.key (f : Nat × Nat → Nat) (ρ : Ren) (x : Nat) : Nat :=
  match ρ.findIdx? (f · == x) with
  | some k => 2 * k
  | none => 2 * x + 1
def Nf.same (ρ : Ren) (m n : Nf) : Bool :=
  let keys (f : Nat × Nat → Nat) (n : Nf) : Nf := n.map (·.map fun l => (ρ.key f l.1, l.2))
  Nf.eq (keys (·.1) m) (keys (·.2) n)

mutual
partial def Val.same (ρ : Ren) (v w : Val) : Bool :=
  (ρ.isEmpty && ptrSame v w) || match v, w with
  | .univ j, .univ k => j == k
  | .pi a b, .pi a' b' | .sigma a b, .sigma a' b' => a.same ρ a' && b.same ρ b'
  | .lam b, .lam b' | .plam b, .plam b' => b.same ρ b'
  | .pair a b, .pair a' b' | .sum a b, .sum a' b' => a.same ρ a' && b.same ρ b'
  | .nat, .nat | .zero, .zero | .bool, .bool | .tt, .tt | .ff, .ff
  | .unit, .unit | .star, .star | .empty, .empty | .s1, .s1 | .base, .base => true
  | .succ a, .succ b | .inl a, .inl b | .inr a, .inr b => a.same ρ b
  | .loop r, .loop s => Nf.same ρ r s
  | .path a l r, .path a' l' r' => a.same ρ a' && l.same ρ l' && r.same ρ r'
  | .glueTy a s, .glueTy b t | .glue s a, .glue t b => a.same ρ b && sameSys₂ ρ s t
  | .id a x y, .id a' x' y' => a.same ρ a' && x.same ρ x' && y.same ρ y'
  | .idp φ p, .idp ψ q => Nf.same ρ φ ψ && p.same ρ q
  | .ne n, .ne m => n.same ρ m
  | _, _ => false
partial def Ent.same (ρ : Ren) : Ent → Ent → Bool
  | .val v, .val w => v.same ρ w
  | .dim r, .dim s => Nf.same ρ r s
  | _, _ => false
partial def Clo.same (ρ : Ren) : Clo → Clo → Bool
  | .mk e b, .mk e' b' =>
    b == b' && e.length == e'.length && (e.zip e').all fun (x, y) => x.same ρ y
  | .transpPi i a b φ f, .transpPi i' a' b' φ' f' =>
    let τ := (i, i') :: ρ
    a.same τ a' && b.same τ b' && Nf.same ρ φ φ' && f.same ρ f'
  | .hcompPi b j s f, .hcompPi b' j' s' f' => b.same ρ b' && sameSys ρ j s j' s' && f.same ρ f'
  | .transpPath i a l r φ p, .transpPath i' a' l' r' φ' p' =>
    let τ := (i, i') :: ρ
    a.same τ a' && l.same τ l' && r.same τ r' && Nf.same ρ φ φ' && p.same ρ p'
  | .hcompPath a l r j s p, .hcompPath a' l' r' j' s' p' =>
    a.same ρ a' && l.same ρ l' && r.same ρ r' && sameSys ρ j s j' s' && p.same ρ p'
  -- the variables being replaced are bound in `c` and `d`
  | .wait σ c, .wait τ d => σ.length == τ.length &&
    (σ.zip τ).all (fun ((_, r), (_, s)) => Nf.same ρ r s) &&
    c.same ((σ.zip τ).map (fun ((x, _), (y, _)) => (x, y)) ++ ρ) d
  | _, _ => false
partial def sameSys (ρ : Ren) (j : Nat) (s : Sys) (j' : Nat) (t : Sys) : Bool :=
  s.length == t.length && (s.zip t).all fun ((c, v), (d, w)) =>
    Nf.same ρ [c] [d] && v.same ((j, j') :: ρ) w
partial def sameSys₂ (ρ : Ren) (s t : Sys₂) : Bool :=
  s.length == t.length && (s.zip t).all fun ((c, v, f), (d, w, g)) =>
    Nf.same ρ [c] [d] && v.same ρ w && f.same ρ g
partial def Ne.same (ρ : Ren) : Ne → Ne → Bool
  | .var x, .var y => ρ.key (·.1) x == ρ.key (·.2) y
  | .app f x, .app g y => f.same ρ g && x.same ρ y
  | .fst p, .fst q | .snd p, .snd q | .unidp p, .unidp q => p.same ρ q
  | .natrec p z s n, .natrec p' z' s' n' | .boolrec p z s n, .boolrec p' z' s' n'
  | .case p z s n, .case p' z' s' n' | .s1ind p z s n, .s1ind p' z' s' n' =>
    n.same ρ n' && p.same ρ p' && z.same ρ z' && s.same ρ s'
  | .abort a n, .abort b m => n.same ρ m && a.same ρ b
  | .papp p r x y, .papp q s x' y' =>
    Nf.same ρ r s && p.same ρ q && x.same ρ x' && y.same ρ y'
  | .j a x p d y q, .j a' x' p' d' y' q' => q.same ρ q' && a.same ρ a' && x.same ρ x' &&
    p.same ρ p' && d.same ρ d' && y.same ρ y'
  | .transp i a φ u, .transp i' a' φ' u' =>
    Nf.same ρ φ φ' && a.same ((i, i') :: ρ) a' && u.same ρ u'
  | .hcomp a j s u, .hcomp a' j' s' u' => a.same ρ a' && sameSys ρ j s j' s' && u.same ρ u'
  | .unglue s g, .unglue t h => g.same ρ h && s.length == t.length &&
    (s.zip t).all fun ((c, v), (d, w)) => Nf.same ρ [c] [d] && v.same ρ w
  | _, _ => false
end

/-- `Path a x y` where `a` does not depend on the interval variable. -/
def vpath (a x y : Val) : Val := .path (.mkEnv [.val a] (.var 1)) x y
def vrefl (x : Val) : Val := .idp .one (.plam (.mkEnv [.val x] (.var 1)))

mutual
partial def eval (env : List Ent) : Tm → M Val
  | .var i => match env[i]? with
    | some (.val v) => return v
    | _ => bug "variable outside the environment"
  | .glob n => do match (← get).globs[n]? with
    | some (_, v, _) => return v
    | none => bug "unknown definition"
  | .univ k => return .univ k
  | .pi a b => return .pi (← eval env a) (.mkEnv env b)
  | .lam b => return .lam (.mkEnv env b)
  | .app f x => do
    let f ← eval env f
    if let .lam b := f then if b.skips then return ← b.at .star
    vapp f (← eval env x)
  | .sigma a b => return .sigma (← eval env a) (.mkEnv env b)
  | .pair a b => return .pair (← eval env a) (← eval env b)
  | .fst p => do vfst (← eval env p)
  | .snd p => do vsnd (← eval env p)
  | .nat => return .nat
  | .zero => return .zero
  | .succ n => return .succ (← eval env n)
  | .natrec p z s n => do
    vnatrec (← eval env p) (← eval env z) (← eval env s) (← eval env n)
  | .bool => return .bool
  | .tt => return .tt
  | .ff => return .ff
  | .boolrec p t f b => do
    vboolrec (← eval env p) (← eval env t) (← eval env f) (← eval env b)
  | .unit => return .unit
  | .star => return .star
  | .empty => return .empty
  | .abort a e => do vabort (← eval env a) (← eval env e)
  | .sum a b => return .sum (← eval env a) (← eval env b)
  | .inl a => return .inl (← eval env a)
  | .inr b => return .inr (← eval env b)
  | .case p f g z => do
    vcase (← eval env p) (← eval env f) (← eval env g) (← eval env z)
  | .s1 => return .s1
  | .base => return .base
  | .loop r => do
    unless dimsOk env r do bug "interval variable outside the environment"
    return vloop (r.nf (envDim env))
  | .s1ind p b l x => do
    vs1ind (← eval env p) (← eval env b) (← eval env l) (← eval env x)
  | .id a x y => return .id (← eval env a) (← eval env x) (← eval env y)
  | .refl x => return vrefl (← eval env x)
  | .idp r p => do
    unless dimsOk env r do bug "interval variable outside the environment"
    return .idp (r.nf (envDim env)).faces (← eval env p)
  | .unidp q => do vunidp (← eval env q)
  | .j a x p d y q => do
    vj (← eval env a) (← eval env x) (← eval env p) (← eval env d) (← eval env y) (← eval env q)
  | .path a l r => return .path (.mkEnv env a) (← eval env l) (← eval env r)
  | .plam b => return .plam (.mkEnv env b)
  | .papp p r x y => do
    unless dimsOk env r do bug "interval variable outside the environment"
    vpapp (← eval env p) (r.nf (envDim env)) (← eval env x) (← eval env y)
  | .transp a r u => do
    unless dimsOk env r do bug "interval variable outside the environment"
    let φ := r.nf (envDim env)
    let u ← eval env u
    let i ← newVar
    vtransp i (← eval (.dim (.var i) :: env) a) φ u
  | .hcomp a s u => do
    let j ← newVar
    let s ← evalSys env j s
    if let some v := s.total then return ← v.act [(j, .one)]
    vhcomp (← eval env a) j s (← eval env u)
  | .comp a s u => do
    let i ← newVar
    let s ← evalSys env i s
    if let some v := s.total then return ← v.act [(i, .one)]
    vcomp i (← eval (.dim (.var i) :: env) a) s (← eval env u)
  | .glueTy a s => do vglueTy (← eval env a) (← evalSys₂ env s)
  | .glue s a => do vglue (← evalSys₂ env s) (← eval env a)
  | .unglue s g => do
    vunglue (← onFaces env s fun env f => eval env f) (← eval env g)

/-- Evaluate each branch on its side. -/
partial def onFaces {α β : Type} (env : List Ent) (s : List (IExp × α)) (f : List Ent → α → M β) :
    M (List (Clause × β)) :=
  s.flatMapM fun (r, u) => do
    unless dimsOk env r do bug "interval variable outside the environment"
    (r.nf (envDim env)).faces.mapM fun c => do
      return (c, ← f (← env.mapM (·.act c.sub')) u)

partial def evalSys (env : List Ent) (j : Nat) (s : List (IExp × Tm)) : M Sys :=
  onFaces env s fun env u => eval (.dim (.var j) :: env) u
partial def evalSys₂ (env : List Ent) (s : List (IExp × Tm × Tm)) : M Sys₂ :=
  onFaces env s fun env (t, f) => return (← eval env t, ← eval env f)

/-- Substitute a value in a binder. The bound variable in `transp` and `hcomp` gets a new
number each time a function or path is opened, since the argument may contain the old one. -/
partial def Clo.at (c : Clo) (x : Val) : M Val :=
  match c with
  | .mk env b => eval (.val x :: env) b
  | .transpPi i₀ a b φ f => do
    let (i, τ) ← rename i₀ []
    let a ← a.act τ
    let b ← b.act τ
    -- x is moved backwards, from the type at i = 1 to the type at r
    let v (r : Nf) : M Val := do
      let j ← newVar
      vtransp j (← a.act [(i, .or r (Nf.neg (.var j)))]) (.or φ r) x
    vtransp i (← b.at (← v (.var i))) φ (← vapp f (← v .zero))
  | .hcompPi b j₀ s f => do
    let (j, s) ← actSys [] j₀ s
    vhcomp (← b.at x) j (← s.mapM fun (c, u) => return (c, ← vapp u (← x.act c.sub'))) (← vapp f x)
  | .wait σ c => do (← c.force σ).at x
  | _ => bug "a path got an ordinary argument"
/-- Substitute an interval value in a binder. -/
partial def Clo.dim (c : Clo) (s : Nf) : M Val :=
  match c with
  | .mk env b => eval (.dim s :: env) b
  | .transpPath i₀ a l r φ p => do
    let (i, τ) ← rename i₀ []
    let a ← a.act τ
    let l ← l.act τ
    let r ← r.act τ
    let v ← vpapp p s (← l.act [(i, .zero)]) (← r.act [(i, .zero)])
    vcomp i (← a.dim s) ((← side φ v) ++ (← side s.neg l) ++ (← side s r)) v
  | .hcompPath a l r j₀ sys p => do
    let (j, sys) ← actSys [] j₀ sys
    let sys ← sys.mapM fun (c, u) => do
      let σ := c.sub'
      return (c, ← vpapp u (s.bind (Sub.get σ)) (← l.act σ) (← r.act σ))
    vhcomp (← a.dim s) j (sys ++ (← side s.neg l) ++ (← side s r)) (← vpapp p s l r)
  | .wait σ c => do (← c.force σ).dim s
  | _ => bug "a function got an interval value"
/-- The value `v` on all sides where `r = 1`. -/
partial def side (r : Nf) (v : Val) : M Sys :=
  r.faces.mapM fun c => return (c, ← v.act c.sub')

-- Substitution of interval values

partial def Val.act (σ : Sub) (v : Val) : M Val :=
  match σ.limit v.vars with
  | [] => return v
  | σ => v.actVal σ
partial def Val.actVal (σ : Sub) : Val → M Val
  | .pi a b => return .pi (← a.act σ) (← b.act σ)
  | .lam b => return .lam (← b.act σ)
  | .sigma a b => return .sigma (← a.act σ) (← b.act σ)
  | .pair a b => return .pair (← a.act σ) (← b.act σ)
  | .succ n => return .succ (← n.act σ)
  | .sum a b => return .sum (← a.act σ) (← b.act σ)
  | .inl a => return .inl (← a.act σ)
  | .inr a => return .inr (← a.act σ)
  | .loop r => return vloop (r.bind σ.get)
  | .path a l r => return .path (← a.act σ) (← l.act σ) (← r.act σ)
  | .plam b => return .plam (← b.act σ)
  | .id a x y => return .id (← a.act σ) (← x.act σ) (← y.act σ)
  | .idp φ p => return .idp (φ.bind σ.get).faces (← p.act σ)
  | .glueTy a s => do vglueTy (← a.act σ) (← Sys₂.act σ s)
  | .glue s a => do vglue (← Sys₂.act σ s) (← a.act σ)
  | .ne n => n.act σ
  | v => return v
partial def Ent.act (σ : Sub) : Ent → M Ent
  | .val v => return .val (← v.act σ)
  | .dim r => return .dim (r.bind σ.get)
partial def Clo.act (σ : Sub) : Clo → M Clo
  | .wait τ c => return .mkWait (Sub.andThen τ σ) c
  | c => return .mkWait σ c
/-- Perform the substitution. -/
partial def Clo.force (σ : Sub) : Clo → M Clo
  | .wait τ c => c.force (Sub.andThen τ σ)
  | .mk env b => return .mkEnv (← env.mapM (·.act σ)) b
  | .transpPi i a b φ f => do
    let (k, τ) ← rename i σ
    return .mkTranspPi k (← a.act τ) (← b.act τ) (φ.bind σ.get) (← f.act σ)
  | .hcompPi b j s f => do
    let (k, s) ← actSys σ j s
    return .mkHcompPi (← b.act σ) k s (← f.act σ)
  | .transpPath i a l r φ p => do
    let (k, τ) ← rename i σ
    return .mkTranspPath k (← a.act τ) (← l.act τ) (← r.act τ) (φ.bind σ.get) (← p.act σ)
  | .hcompPath a l r j s p => do
    let (k, s) ← actSys σ j s
    return .mkHcompPath (← a.act σ) (← l.act σ) (← r.act σ) k s (← p.act σ)
/-- An expression that was stuck may start computing when an interval variable gets a value. -/
partial def Ne.act (σ : Sub) : Ne → M Val
  | .var x => return .v x
  | .app f x => do vapp (← f.act σ) (← x.act σ)
  | .fst p => do vfst (← p.act σ)
  | .snd p => do vsnd (← p.act σ)
  | .natrec p z s n => do vnatrec (← p.act σ) (← z.act σ) (← s.act σ) (← n.act σ)
  | .boolrec p t f b => do vboolrec (← p.act σ) (← t.act σ) (← f.act σ) (← b.act σ)
  | .abort a e => do vabort (← a.act σ) (← e.act σ)
  | .case p f g z => do vcase (← p.act σ) (← f.act σ) (← g.act σ) (← z.act σ)
  | .s1ind p b l x => do vs1ind (← p.act σ) (← b.act σ) (← l.act σ) (← x.act σ)
  | .unidp q => do vunidp (← q.act σ)
  | .j a x p d y q => do
    vj (← a.act σ) (← x.act σ) (← p.act σ) (← d.act σ) (← y.act σ) (← q.act σ)
  | .papp p r x y => do vpapp (← p.act σ) (r.bind σ.get) (← x.act σ) (← y.act σ)
  | .transp i a φ u => do
    let (k, τ) ← rename i σ
    vtransp k (← a.act τ) (φ.bind σ.get) (← u.act σ)
  | .hcomp a j s u => do
    let (k, s) ← actSys σ j s
    vhcomp (← a.act σ) k s (← u.act σ)
  | .unglue s g => do vunglue (← Sys.act σ s) (← g.act σ)
/-- Give a bound variable a new number, so that it does not clash with what is substituted. -/
partial def rename (i : Nat) (σ : Sub) : M (Nat × Sub) := do
  let k ← newVar
  return (k, (i, .var k) :: σ)
partial def actSys (σ : Sub) (j : Nat) (s : Sys) : M (Nat × Sys) := do
  let (k, τ) ← rename j σ
  -- the sides do not mention `j`
  return (k, ← Sys.act τ s)
/-- Each branch is evaluated again on the sides that remain. -/
partial def Sys.act (σ : Sub) (s : Sys) : M Sys :=
  s.flatMapM fun (c, u) =>
    (Nf.bind σ.get [c]).faces.mapM fun d => return (d, ← u.act (σ.on d))
partial def Sys₂.act (σ : Sub) (s : Sys₂) : M Sys₂ :=
  s.flatMapM fun (c, t, f) =>
    (Nf.bind σ.get [c]).faces.mapM fun d => return (d, ← t.act (σ.on d), ← f.act (σ.on d))

-- Transport and composition

/-- `transp^i a φ u`: from the type at `i = 0` to the type at `i = 1`. On `φ` the line is
constant and the answer is `u`. -/
partial def vtransp (i : Nat) (a : Val) (φ : Nf) (u : Val) : M Val := do
  if φ.isOne then return u
  let v ← match a, u with
    | .pi a b, _ => pure (.lam (.mkTranspPi i a b φ u))
    | .sigma a b, _ => do
      let x ← vfst u
      let fill ← do
        let j ← newVar
        vtransp j (← a.act [(i, .and (.var i) (.var j))]) (.or φ (Nf.neg (.var i))) x
      pure (.pair (← vtransp i a φ x) (← vtransp i (← b.at fill) φ (← vsnd u)))
    | .path a l r, _ => pure (.plam (.mkTranspPath i a l r φ u))
    | .sum a _, .inl x => do pure (.inl (← vtransp i a φ x))
    | .sum _ b, .inr x => do pure (.inr (← vtransp i b φ x))
    | .glueTy a s, _ => transpGlue i a s φ u
    | .id a x y, .idp ψ p => do pure (.idp (Nf.and φ ψ).faces (← vtransp i (vpath a x y) φ p))
    | .univ _, _ | .nat, _ | .bool, _ | .unit, _ | .empty, _ | .s1, _ => pure u
    | _, _ => pure (.still (.transp i a φ u))
  agree v (← side φ u)
  return v

/-- `hcomp^j a s u`: the lid of the box with the base `u` and the sides `s`. -/
partial def vhcomp (a : Val) (j : Nat) (s : Sys) (u : Val) : M Val := do
  if let some v := s.total then return ← v.act [(j, .one)]
  let stuck : M Val := pure (.still (.hcomp a j s u))
  let all (f : Val → Option Val) : Option Sys := s.mapM fun (c, v) => return (c, ← f v)
  let v ← match a, u with
    | .pi _ b, _ => pure (.lam (.mkHcompPi b j s u))
    | .sigma a b, _ => do
      let s₁ ← s.mapM fun (c, v) => return (c, ← vfst v)
      let s₂ ← s.mapM fun (c, v) => return (c, ← vsnd v)
      let x ← vfst u
      let fill ← do
        let k ← newVar
        let s ← s₁.mapM fun (c, v) => return (c, ← v.act [(j, .and (.var j) (.var k))])
        vhcomp a k (s ++ (← side (Nf.neg (.var j)) x)) x
      pure (.pair (← vhcomp a j s₁ x) (← vcomp j (← b.at fill) s₂ (← vsnd u)))
    | .path a l r, _ => pure (.plam (.mkHcompPath a l r j s u))
    | .glueTy a t, _ => hcompGlue a t j s u
    -- the path is constant on the sides where the path of the branch is the one at the end of the box
    | .id a x y, .idp _ p =>
      match s.mapM fun | (c, .idp ψ q) => some (c, ψ, q) | _ => none with
      | some s => do
        let ψ : Nf := s.foldr (init := Nf.zero) fun (c, ψ, _) φ =>
          Nf.or (Nf.and [c] (Nf.bind (Sub.get [(j, .one)]) ψ)) φ
        pure (.idp ψ.faces (← vhcomp (vpath a x y) j (s.map fun (c, _, q) => (c, q)) p))
      | none => stuck
    | .univ _, _ => do
      -- the branch `E` goes from `u` to `E 1`, and the equivalence from `E 1` to `u` is the moved
      --       -- identity
      vglueTy u (← s.mapM fun (c, e) => do
        let u ← u.act c.sub'
        let eq ← eval [.val u, .val e] equivTm
        return (c, ← e.act [(j, .one)], ← vtransp j eq .zero (← eval [.val u] idEquivTm)))
    | .nat, .succ n => match all fun | .succ n => some n | _ => none with
      | some s => do pure (.succ (← vhcomp .nat j s n))
      | none => stuck
    | .sum a _, .inl x => match all fun | .inl x => some x | _ => none with
      | some s => do pure (.inl (← vhcomp a j s x))
      | none => stuck
    | .sum _ b, .inr x => match all fun | .inr x => some x | _ => none with
      | some s => do pure (.inr (← vhcomp b j s x))
      | none => stuck
    | .nat, .zero => if s.all (·.2 matches .zero) then pure u else stuck
    | .bool, .tt => if s.all (·.2 matches .tt) then pure u else stuck
    | .bool, .ff => if s.all (·.2 matches .ff) then pure u else stuck
    | .unit, .star => if s.all (·.2 matches .star) then pure u else stuck
    | _, _ => stuck
  agree v (← s.mapM fun (c, w) => return (c, ← w.act [(j, .one)]))
  return v

/-- Composition along a line of types: move everything to `i = 1` and compose there. -/
partial def vcomp (i : Nat) (a : Val) (s : Sys) (u : Val) : M Val := do
  if let some v := s.total then return ← v.act [(i, .one)]
  let s ← s.mapM fun (c, v) => do
    let j ← newVar
    return (c, ← vtransp j (← a.act (Sub.on [(i, .or (.var i) (.var j))] c)) (.var i) v)
  vhcomp (← a.act [(i, .one)]) i s (← vtransp i a .zero u)

-- Glue. The rules follow sections 6.2 and 7.1 of Cohen, Coquand, Huber, Mörtberg, with one
-- -- simplification: `a₁` is built with `f v` as a side, so that the path `ω` in the
-- article is constant.

partial def vglueTy (a : Val) (s : Sys₂) : M Val :=
  return (fsts s).total.getD (.glueTy a s)
partial def vglue (s : Sys₂) (a : Val) : M Val :=
  return (fsts s).total.getD (.glue s a)
partial def vunglue (s : Sys) (g : Val) : M Val := do
  if let some f := s.total then return ← vapp (← vfst f) g
  match g with
  | .glue _ a => return a
  | .ne n => return .still (.unglue s n)
  | _ => bug "unglue"

/-- `transp^i (Glue a [T, f]) ψ u` -/
partial def transpGlue (i : Nat) (a : Val) (s : Sys₂) (ψ : Nf) (u : Val) : M Val := do
  let a₀ ← vunglue (snds (← Sys₂.act [(i, .zero)] s)) u
  let sides ← side ψ a₀
  -- where `Glue` is `T` along the whole line, `u` is moved in `T`
  let δ ← (Sys₂.always i s).mapM fun (c, t, f) => do
    let u ← u.act c.sub'
    let ψ := ψ.bind (Sub.get c.sub')
    let j ← newVar
    let v ← vtransp j (← t.act [(i, .and (.var i) (.var j))]) (.or ψ (Nf.neg (.var i))) u
    return (c, ← vtransp i t ψ u, ← vapp (← vfst f) v)
  let a₁ ← vcomp i a (sides ++ snds δ) a₀
  -- where `Glue` is `T` at the end, take a `t` that `f` sends to `a₁`, and the path `α` there
  let ends ← (← Sys₂.act [(i, .one)] s).mapM fun (d, t, f) => do
    let a₁ ← a₁.act d.sub'
    let a ← (← a.act [(i, .one)]).act d.sub'
    let known ← Sys.act d.sub' ((← side ψ u) ++ fsts δ)
    let e ← vequiv t a f known a₁
    return (d, f, ← vfst e, ← vsnd e)
  let j ← newVar
  let α ← ends.mapM fun (d, f, t, p) => do
    return (d, ← vpapp p (.var j) (← a₁.act d.sub') (← vapp (← vfst f) t))
  let a₁ ← vhcomp (← a.act [(i, .one)]) j (α ++ (← side ψ a₁)) a₁
  vglue (ends.map fun (d, f, t, _) => (d, t, f)) a₁

/-- An element of the fibre of `f` over `y`. On each side in `s` it is `(t, constant path)`. -/
partial def vequiv (t a f : Val) (s : Sys) (y : Val) : M Val := do
  let fib ← eval [.val y, .val (← vfst f), .val a, .val t] (fiberTm 3 2 1 0)
  let q ← vapp (← vsnd f) y
  let mid ← vfst q
  let j ← newVar
  let s ← s.mapM fun (c, x) => do
    let σ := c.sub'
    let e := Val.pair x (.plam (.mkEnv [.val (← y.act σ)] (.var 1)))
    return (c, ← vpapp (← vapp (← (← vsnd q).act σ) e) (.var j) (← mid.act σ) e)
  vhcomp fib j s mid

/-- `hcomp^j (Glue a [T, f]) s u` -/
partial def hcompGlue (a : Val) (g : Sys₂) (j : Nat) (s : Sys) (u : Val) : M Val := do
  let un (σ : Sub) (v : Val) : M Val := do vunglue (← Sys.act σ (snds g)) v
  let ts ← g.mapM fun (c, t, f) => do
    let u ← u.act c.sub'
    let s ← Sys.act c.sub' s
    let k ← newVar
    let v ← vhcomp t k ((← Sys.act [(j, .and (.var j) (.var k))] s) ++ (← side (Nf.neg (.var j)) u)) u
    return (c, ← vhcomp t j s u, f, ← vapp (← vfst f) v)
  let a₁ ← vhcomp a j
    ((← s.mapM fun (c, v) => return (c, ← un c.sub' v)) ++ ts.map fun (c, _, _, v) => (c, v)) (← un [] u)
  vglue (ts.map fun (c, t, f, _) => (c, t, f)) a₁

/-- The self-test: on each side `v` must be equal to the branch. -/
partial def agree (v : Val) (s : Sys) : M Unit := do
  unless (← get).test do return
  modify ({ · with test := false })
  for (c, w) in s do
    unless ← conv (← v.act c.sub') w do bug "a composition does not agree on the sides"
  modify ({ · with test := true })

partial def vapp : Val → Val → M Val
  | .lam b, x => b.at x
  | .ne n, x => return .still (.app n x)
  | _, _ => bug "call of something that is not a function"
partial def vfst : Val → M Val
  | .pair a _ => return a
  | .ne n => return .still (.fst n)
  | _ => bug "fst"
partial def vsnd : Val → M Val
  | .pair _ b => return b
  | .ne n => return .still (.snd n)
  | _ => bug "snd"
partial def vnatrec (p z s : Val) : Val → M Val
  | .zero => return z
  | .succ n => do vapp (← vapp s n) (← vnatrec p z s n)
  | .ne n => return .still (.natrec p z s n)
  | _ => bug "natrec"
partial def vboolrec (p t f : Val) : Val → M Val
  | .tt => return t
  | .ff => return f
  | .ne n => return .still (.boolrec p t f n)
  | _ => bug "boolrec"
partial def vabort (a : Val) : Val → M Val
  | .ne n => return .still (.abort a n)
  | _ => bug "abort"
partial def vcase (p f g : Val) : Val → M Val
  | .inl a => vapp f a
  | .inr b => vapp g b
  | .ne n => return .still (.case p f g n)
  | _ => bug "case"
/-- Under a composition in `S1` each part is evaluated separately, and the parts are composed in
`p` along the filling of the box. -/
partial def vs1ind (p b l : Val) : Val → M Val
  | .base => return b
  | .loop r => vpapp l r b b
  | .ne (.hcomp .s1 j₀ s u) => do
    let (j, s) ← actSys [] j₀ s
    let fill ← do
      let k ← newVar
      let s ← s.mapM fun (c, v) => return (c, ← v.act [(j, .and (.var j) (.var k))])
      vhcomp .s1 k (s ++ (← side (Nf.neg (.var j)) u)) u
    let s ← s.mapM fun (c, v) => do
      let σ := c.sub'
      return (c, ← vs1ind (← p.act σ) (← b.act σ) (← l.act σ) v)
    vcomp j (← vapp p fill) s (← vs1ind p b l u)
  | .ne n => return .still (.s1ind p b l n)
  | _ => bug "S1ind"
partial def vunidp : Val → M Val
  | .idp _ p => return p
  | .ne n => return .still (.unidp n)
  | _ => bug "unidp"
/-- `d` is moved along the path, from `refl x` to `q`. Where the path is constant nothing happens,
so on `refl` the answer is `d`. -/
partial def vj (a x p d y : Val) : Val → M Val
  | .idp φ q => do
    let i ← newVar
    -- the path `q` up to `i`
    let q' := Val.plam (.mkEnv [.dim (.var i), .val q, .val x, .val y]
      (.papp (.var 2) (.and (.var 1) (.var 0)) (.var 3) (.var 4)))
    let ty ← vapp (← vapp p (← vpapp q (.var i) x y)) (.idp (.or φ (Nf.neg (.var i))) q')
    vcomp i ty (← side φ d) d
  | .ne n => return .still (.j a x p d y n)
  | _ => bug "J"
/-- `p @ r`. An unknown path still has known ends. -/
partial def vpapp (p : Val) (r : Nf) (x y : Val) : M Val :=
  match p with
  | .plam b => b.dim r
  | .ne n =>
    if Nf.eq r .zero then return x
    else if Nf.eq r .one then return y
    else return .still (.papp n r x y)
  | _ => bug "@"

-- Comparison

/-- Are two values of the same type equal? Functions, pairs and paths are compared with η. -/
partial def conv (v w : Val) : M Bool := do
  if v.same [] w then return true
  convVal v w
partial def convVal : Val → Val → M Bool
  | .univ j, .univ k => return j == k
  | .pi a b, .pi a' b' | .sigma a b, .sigma a' b' => do
    if ← conv a a' then convClo b b' else return false
  | .lam b, .lam b' => convClo b b'
  | .lam b, .ne n | .ne n, .lam b => do
    let x := Val.v (← newVar)
    conv (← b.at x) (.still (.app n x))
  | .pair a b, .pair a' b' => do if ← conv a a' then conv b b' else return false
  | .pair a b, .ne n | .ne n, .pair a b => do
    if ← conv a (.still (.fst n)) then conv b (.still (.snd n)) else return false
  | .nat, .nat | .zero, .zero | .bool, .bool | .tt, .tt | .ff, .ff
  | .unit, .unit | .star, .star | .empty, .empty | .s1, .s1 | .base, .base => return true
  | .loop r, .loop s => return Nf.eq r s
  | .succ n, .succ m => conv n m
  | .sum a b, .sum a' b' => do if ← conv a a' then conv b b' else return false
  | .inl a, .inl b | .inr a, .inr b => conv a b
  | .path a l r, .path a' l' r' => do
    if ← convLine a a' then if ← conv l l' then return ← conv r r'
    return false
  | .plam b, .plam b' => convLine b b'
  | .plam b, .ne n | .ne n, .plam b => do
    let i := Nf.var (← newVar)
    conv (← b.dim i) (.still (.papp n i (← b.dim .zero) (← b.dim .one)))
  | .id a x y, .id a' x' y' => do
    if ← conv a a' then if ← conv x x' then return ← conv y y'
    return false
  | .idp φ p, .idp ψ q => do if sameFaces φ ψ then conv p q else return false
  | .glueTy a s, .glueTy b t => do
    unless sameFaces (s.map (·.1)) (t.map (·.1)) do return false
    if ← conv a b then if ← convSys (fsts s) (fsts t) then return ← convSys (snds s) (snds t)
    return false
  | .glue s a, .glue t b => do if ← conv a b then convSys (fsts s) (fsts t) else return false
  | .glue s a, .ne n | .ne n, .glue s a => do
    if ← conv a (.still (.unglue (snds s) n)) then
      convSys (fsts s) (← s.mapM fun (c, _) => return (c, ← n.act c.sub'))
    else return false
  | .ne n, .ne m => convNe n m
  | _, _ => return false
partial def convClo (b b' : Clo) : M Bool := do
  let x := Val.v (← newVar)
  conv (← b.at x) (← b'.at x)
partial def convLine (b b' : Clo) : M Bool := do
  let i := Nf.var (← newVar)
  conv (← b.dim i) (← b'.dim i)
/-- Do the branches agree where the sides meet? -/
partial def convSys (s t : Sys) : M Bool := do
  for (c, v) in s do for (d, w) in t do
    for e in (Nf.and [c] [d]).faces do
      unless ← conv (← v.act e.sub') (← w.act e.sub') do return false
  return true
partial def convNe : Ne → Ne → M Bool
  | .var x, .var y => return x == y
  | .app f x, .app g y => do if ← convNe f g then conv x y else return false
  | .fst p, .fst q | .snd p, .snd q => convNe p q
  | .natrec p z s n, .natrec p' z' s' n' | .boolrec p z s n, .boolrec p' z' s' n'
  | .case p z s n, .case p' z' s' n' | .s1ind p z s n, .s1ind p' z' s' n' => do
    if ← convNe n n' then if ← conv p p' then if ← conv z z' then return ← conv s s'
    return false
  | .abort a n, .abort b m => do if ← convNe n m then conv a b else return false
  | .papp p r _ _, .papp q s _ _ => do
    if Nf.eq r s then convNe p q else return false
  | .transp i a φ u, .transp i' a' φ' u' => do
    let k := Nf.var (← newVar)
    if sameFaces φ φ' then if ← conv u u' then
      return ← conv (← a.act [(i, k)]) (← a'.act [(i', k)])
    return false
  | .hcomp a j s u, .hcomp a' j' s' u' => do
    unless sameFaces (s.map (·.1)) (s'.map (·.1)) do return false
    unless ← conv a a' do return false
    unless ← conv u u' do return false
    let k := Nf.var (← newVar)
    convSys (← Sys.act [(j, k)] s) (← Sys.act [(j', k)] s')
  | .unidp q, .unidp q' => convNe q q'
  -- equal elements have equal types, so the type and the ends are equal
  | .j _ _ p d _ q, .j _ _ p' d' _ q' => do
    if ← convNe q q' then if ← conv p p' then return ← conv d d'
    return false
  -- equal elements have equal types, so the equivalences are equal
  | .unglue _ n, .unglue _ m => convNe n m
  | _, _ => return false
end

/-- Will a value of type `a` do where `b` is required? `Type_j` will do as `Type_k` when `j ≤ k`. -/
partial def sub : Val → Val → M Bool
  | .univ j, .univ k => return j ≤ k
  | .pi a b, .pi a' b' => do if ← conv a a' then under b b' else return false
  | .sigma a b, .sigma a' b' => do if ← sub a a' then under b b' else return false
  | a, b => conv a b
where
  under (b b' : Clo) : M Bool := do
    let x := Val.v (← newVar)
    sub (← b.at x) (← b'.at x)

/-! ## Back to terms -/

def quoteDim (names : List Nat) (n : Nf) : M IExp := do
  let lit (l : Lit) : M IExp := do
    let some i := names.idxOf? l.1 | bug "interval variable without a name"
    return if l.2 then .var i else .neg (.var i)
  let big (z : IExp) (f : IExp → IExp → IExp) : List IExp → IExp
    | [] => z
    | e :: es => es.foldl f e
  return big .zero .or (← n.mapM fun c => return big .one .and (← c.mapM lit))

mutual
/-- `names` is the numbers of the variables in the environment, innermost first. -/
partial def quote (names : List Nat) : Val → M Tm
  | .univ k => return .univ k
  | .pi a b => return .pi (← quote names a) (← quoteClo names b)
  | .lam b => return .lam (← quoteClo names b)
  | .sigma a b => return .sigma (← quote names a) (← quoteClo names b)
  | .pair a b => return .pair (← quote names a) (← quote names b)
  | .nat => return .nat
  | .zero => return .zero
  | .succ n => return .succ (← quote names n)
  | .bool => return .bool
  | .tt => return .tt
  | .ff => return .ff
  | .unit => return .unit
  | .star => return .star
  | .empty => return .empty
  | .sum a b => return .sum (← quote names a) (← quote names b)
  | .inl a => return .inl (← quote names a)
  | .inr a => return .inr (← quote names a)
  | .s1 => return .s1
  | .base => return .base
  | .loop r => return .loop (← quoteDim names r)
  | .path a l r => return .path (← quoteLine names a) (← quote names l) (← quote names r)
  | .plam b => return .plam (← quoteLine names b)
  | .id a x y => return .id (← quote names a) (← quote names x) (← quote names y)
  | .idp φ p => do
    if let (true, .plam b) := (φ.isOne, p) then return .refl (← quote names (← b.dim .zero))
    return .idp (← quoteDim names φ) (← quote names p)
  | .glueTy a s => return .glueTy (← quote names a) (← quoteSys₂ names s)
  | .glue s a => return .glue (← quoteSys₂ names s) (← quote names a)
  | .ne n => quoteNe names n
partial def quoteSys₂ (names : List Nat) (s : Sys₂) : M (List (IExp × Tm × Tm)) :=
  s.mapM fun (c, t, f) => return (← quoteDim names [c], ← quote names t, ← quote names f)
partial def quoteClo (names : List Nat) (b : Clo) : M Tm := do
  let x ← newVar
  quote (x :: names) (← b.at (.v x))
partial def quoteLine (names : List Nat) (b : Clo) : M Tm := do
  let i ← newVar
  quote (i :: names) (← b.dim (.var i))
partial def quoteNe (names : List Nat) : Ne → M Tm
  | .var x => match names.idxOf? x with
    | some i => return .var i
    | none => bug "variable without a name"
  | .app f x => return .app (← quoteNe names f) (← quote names x)
  | .fst p => return .fst (← quoteNe names p)
  | .snd p => return .snd (← quoteNe names p)
  | .natrec p z s n =>
    return .natrec (← quote names p) (← quote names z) (← quote names s) (← quoteNe names n)
  | .boolrec p t f b =>
    return .boolrec (← quote names p) (← quote names t) (← quote names f) (← quoteNe names b)
  | .abort a e => return .abort (← quote names a) (← quoteNe names e)
  | .case p f g z =>
    return .case (← quote names p) (← quote names f) (← quote names g) (← quoteNe names z)
  | .s1ind p b l x =>
    return .s1ind (← quote names p) (← quote names b) (← quote names l) (← quoteNe names x)
  | .unidp q => return .unidp (← quoteNe names q)
  | .j a x p d y q =>
    return .j (← quote names a) (← quote names x) (← quote names p) (← quote names d)
      (← quote names y) (← quoteNe names q)
  | .papp p r x y =>
    return .papp (← quoteNe names p) (← quoteDim names r) (← quote names x) (← quote names y)
  | .transp i a φ u => do
    let k ← newVar
    return .transp (← quote (k :: names) (← a.act [(i, .var k)])) (← quoteDim names φ) (← quote names u)
  | .hcomp a j s u => do
    let k ← newVar
    let s ← s.mapM fun (c, v) =>
      return (← quoteDim names [c], ← quote (k :: names) (← v.act [(j, .var k)]))
    return .hcomp (← quote names a) s (← quote names u)
  | .unglue s g => do
    let s ← s.mapM fun (c, f) => return (← quoteDim names [c], ← quote names f)
    return .unglue s (← quoteNe names g)
end

/-! ## Printing -/

def IExp.show (ns : List String) : IExp → String
  | .zero => "0"
  | .one => "1"
  | .var i => ns.getD i "?"
  | .neg r => "~" ++ r.show ns
  | .and r s => s!"({r.show ns} ∧ {s.show ns})"
  | .or r s => s!"({r.show ns} ∨ {s.show ns})"

/-- Write a term so that it can be read in again. `atom`: parenthesise when needed. -/
partial def Tm.show (ns : List String) (atom : Bool) (t : Tm) : String :=
  let new (c : String) := s!"{c}{ns.length}"
  let par (s : String) := if atom then s!"({s})" else s
  let prim (c : String) (as : List Tm) := par (" ".intercalate (c :: as.map (·.show ns true)))
  let bind (c b : String) (a : Tm) (t : Tm) :=
    let x := new "x"; par s!"{c}({x} : {a.show ns false}){b} {t.show (x :: ns) false}"
  let line (a : Tm) := let i := new "i"; s!"(<{i}> {a.show (i :: ns) false})"
  let faces (s : List (IExp × String)) :=
    "[" ++ ", ".intercalate (s.map fun (r, u) => s!"{r.show ns} → {u}") ++ "]"
  let sys (s : List (IExp × Tm)) := faces (s.map fun (r, u) =>
    let i := new "i"; (r, s!"<{i}> {u.show (i :: ns) false}"))
  match t with
  | .var i => ns.getD i "?"
  | .glob n => s!"glob{n}"
  | .univ 0 => "Type"
  | .univ k => s!"Type_{k}"
  | .pi a b => bind "Π" "." a b
  | .sigma a b => bind "Σ" "." a b
  | .lam b => let x := new "x"; par s!"\\{x}. {b.show (x :: ns) false}"
  | .plam b => let i := new "i"; par s!"<{i}> {b.show (i :: ns) false}"
  | .app f x => par s!"{f.show ns (match f with | .app .. => false | _ => true)} {x.show ns true}"
  | .pair a b => s!"({a.show ns false}, {b.show ns false})"
  | .fst p => prim "fst" [p]
  | .snd p => prim "snd" [p]
  | .nat => "Nat" | .zero => "zero" | .succ n => prim "succ" [n]
  | .natrec p z s n => prim "natrec" [p, z, s, n]
  | .bool => "Bool" | .tt => "true" | .ff => "false"
  | .boolrec p t f b => prim "boolrec" [p, t, f, b]
  | .unit => "Unit" | .star => "star" | .empty => "Empty"
  | .abort a e => prim "abort" [a, e]
  | .sum a b => prim "Sum" [a, b]
  | .inl a => prim "inl" [a]
  | .inr a => prim "inr" [a]
  | .case p f g z => prim "case" [p, f, g, z]
  | .s1 => "S1" | .base => "base"
  | .loop r => par s!"loop {r.show ns}"
  | .s1ind p b l x => prim "S1ind" [p, b, l, x]
  | .id a x y => prim "Id" [a, x, y]
  | .refl x => prim "refl" [x]
  | .idp r p => par s!"idp {r.show ns} {p.show ns true}"
  | .unidp q => prim "unidp" [q]
  | .j a x p d y q => prim "J" [a, x, p, d, y, q]
  | .path a l r =>
    let i := new "i"
    par s!"PathP (<{i}> {a.show (i :: ns) false}) {l.show ns true} {r.show ns true}"
  | .papp p r _ _ => par s!"{p.show ns true} @ {r.show ns}"
  | .transp a r u => par s!"transp {line a} {r.show ns} {u.show ns true}"
  | .hcomp a s u => par s!"hcomp {a.show ns true} {sys s} {u.show ns true}"
  | .comp a s u => par s!"comp {line a} {sys s} {u.show ns true}"
  | .glueTy a s =>
    let s := s.map fun (r, t, f) => (r, s!"({t.show ns false}, {f.show ns false})")
    par s!"Glue {a.show ns true} {faces s}"
  | .glue s a => par s!"glue {faces (s.map fun (r, t, _) => (r, t.show ns false))} {a.show ns true}"
  | .unglue _ g => prim "unglue" [g]

end Cubical
