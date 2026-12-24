import Cubical.Compute

/-!
# The type checker

`infer` computes a type, `check` tests against a given one. Both return a term that
`eval` can compute with.
-/

namespace Cubical

structure Entry where
  name : String
  id : Nat
  /-- The type, or `none` for an interval variable. -/
  ty : Option Val
  /-- The variable itself, or 0 or 1 when the context is restricted to a side. -/
  ent : Ent

/-- The context, innermost first. -/
abbrev Ctx := List Entry

def Ctx.env (Γ : Ctx) : List Ent := Γ.map (·.ent)
def Ctx.ids (Γ : Ctx) : List Nat := Γ.map (·.id)

def Ctx.eval (Γ : Ctx) (t : Tm) : M Val := Cubical.eval Γ.env t
def Ctx.quote (Γ : Ctx) (v : Val) : M Tm := Cubical.quote Γ.ids v
def Ctx.pp (Γ : Ctx) (v : Val) : M String := return (← Γ.quote v).show (Γ.map (·.name)) false

def typeError (m : String) : M α := throw s!"type error: {m}"

def Ctx.bind (Γ : Ctx) (x : String) (a : Val) : M (Ctx × Val) := do
  let n ← newVar
  return (⟨x, n, some a, .val (.v n)⟩ :: Γ, .v n)
def Ctx.bindDim (Γ : Ctx) (i : String) : M (Ctx × Nf) := do
  let n ← newVar
  return (⟨i, n, none, .dim (.var n)⟩ :: Γ, .var n)

/-- The context on the side `c`. -/
def Ctx.on (Γ : Ctx) (c : Clause) : M Ctx := Γ.mapM fun e =>
  return { e with ty := ← e.ty.mapM (·.act c.sub'), ent := ← e.ent.act c.sub' }

def Ctx.find (Γ : Ctx) (x : String) : Option (Nat × Entry) :=
  (Γ.findIdx? (·.name == x)).bind fun i => Γ[i]?.map (i, ·)

def Ctx.dim (Γ : Ctx) : IRaw → M IExp
  | .zero => return .zero
  | .one => return .one
  | .name i => match Γ.find i with
    | some (n, { ty := none, .. }) => return .var n
    | some _ => typeError s!"{i} is not an interval variable"
    | none => throw s!"name error: {i} is unknown"
  | .neg r => return .neg (← Γ.dim r)
  | .and r s => return .and (← Γ.dim r) (← Γ.dim s)
  | .or r s => return .or (← Γ.dim r) (← Γ.dim s)

/-- Evaluate `t` with `v` for the outermost variable. Used to build types. -/
def fill (vs : List Val) (t : Tm) : M Val := eval (vs.map .val) t

def Ctx.need (Γ : Ctx) (what : String) (a b : Val) : M Unit := do
  unless ← conv a b do typeError s!"{what} is {← Γ.pp a} but should be {← Γ.pp b}"

mutual
partial def infer (Γ : Ctx) : Raw → M (Tm × Val)
  | .name x => do
    match Γ.find x with
    | some (n, { ty := some a, .. }) => return (.var n, a)
    | some _ => typeError s!"{x} is an interval variable"
    | none =>
      let gs := (← get).globs
      match (List.range gs.size).reverse.find? fun n => gs[n]?.any (·.1 == x) with
      | some n => return (.glob n, (gs[n]?.map (·.2.2)).getD .star)
      | none => throw s!"name error: {x} is unknown"
  | .univ k => return (.univ k, .univ (k + 1))
  | .pi x a b => do
    let (a, j) ← inferType Γ a
    let (Γ', _) ← Γ.bind x (← Γ.eval a)
    let (b, k) ← inferType Γ' b
    return (.pi a b, .univ (max j k))
  | .sigma x a b => do
    let (a, j) ← inferType Γ a
    let (Γ', _) ← Γ.bind x (← Γ.eval a)
    let (b, k) ← inferType Γ' b
    return (.sigma a b, .univ (max j k))
  | .app f x => do
    match ← infer Γ f with
    | (f, .pi a b) =>
      let x ← check Γ x a
      return (.app f x, ← b.at (← if b.skips then pure .star else Γ.eval x))
    | (_, t) => typeError s!"{← Γ.pp t} is not a function type"
  | .ann e t => do
    let (t, _) ← inferType Γ t
    let t ← Γ.eval t
    return (← check Γ e t, t)
  | .plam i b => do
    let (Γ', _) ← Γ.bindDim i
    let (b, t) ← infer Γ' b
    let env := Γ.env
    let l ← eval (.dim .zero :: env) b
    let r ← eval (.dim .one :: env) b
    return (.plam b, .path (.mkEnv env (← Γ'.quote t)) l r)
  | .at p r => do
    match ← infer Γ p with
    | (p, .path a x y) =>
      let r ← Γ.dim r
      return (.papp p r (← Γ.quote x) (← Γ.quote y), ← a.dim (r.nf (envDim Γ.env)))
    | (_, t) => typeError s!"{← Γ.pp t} is not a path"
  | .lam .. | .pair .. | .glue .. | .idp .. => typeError "the type cannot be inferred, write (e : T)"
  | .prim c args => inferPrim Γ c args
  | .loop r => return (.loop (← Γ.dim r), .s1)
  | .transp i a r u => do
    let (Γ', _) ← Γ.bindDim i
    let (a, _) ← inferType Γ' a
    let r ← Γ.dim r
    let v ← Γ'.eval a
    let v₀ ← eval (.dim .zero :: Γ.env) a
    for c in (r.nf (envDim Γ.env)).faces do
      unless ← conv (← v.act c.sub') (← v₀.act c.sub') do
        typeError s!"the type {← Γ'.pp v} is not constant where transp requires it"
    return (.transp a r (← check Γ u v₀), ← eval (.dim .one :: Γ.env) a)
  | .hcomp a s u => do
    let (a, _) ← inferType Γ a
    let v ← Γ.eval a
    let u ← check Γ u v
    let j ← newVar
    return (.hcomp a (← checkSys Γ j v s (← Γ.eval u)) u, v)
  | .comp i a s u => do
    let (Γ', _) ← Γ.bindDim i
    let (a, _) ← inferType Γ' a
    let u ← check Γ u (← eval (.dim .zero :: Γ.env) a)
    let j ← newVar
    let s ← checkSys Γ j (← eval (.dim (.var j) :: Γ.env) a) s (← Γ.eval u)
    return (.comp a s u, ← eval (.dim .one :: Γ.env) a)
  | .glueTy a s => do
    let (a, k) ← inferType Γ a
    let v ← Γ.eval a
    let mut k := k
    let mut out : List (IExp × Tm × Tm) := []
    let mut done : Sys₂ := []
    for (r, b) in s do
      let .pair t f := b | typeError "a branch in Glue is written r → (T, f)"
      for c in ((← Γ.dim r).nf (envDim Γ.env)).faces do
        let Δ ← Γ.on c
        let (t, j) ← inferType Δ t
        let tv ← Δ.eval t
        let f ← check Δ f (← fill [← v.act c.sub', tv] equivTm)
        let fv ← Δ.eval f
        for (d, t', f') in done do
          for e in (Nf.and [c] [d]).faces do
            let Θ ← Γ.on e
            Θ.need "the branch" (← tv.act e.sub') (← t'.act e.sub')
            Θ.need "the branch" (← fv.act e.sub') (← f'.act e.sub')
        k := max j k
        done := (c, tv, fv) :: done
        out := out ++ [(← quoteDim Γ.ids [c], t, f)]
    return (.glueTy a out, .univ k)

/-- The branches of a system. `a` is the type and may depend on `j`. Each branch is checked on its
side, must begin in `u` and must agree with the others where the sides meet. -/
partial def checkSys (Γ : Ctx) (j : Nat) (a : Val) (s : List (IRaw × String × Raw)) (u : Val) :
    M (List (IExp × Tm)) := do
  let mut out : List (IExp × Tm) := []
  let mut done : Sys := []
  for (r, x, b) in s do
    for c in ((← Γ.dim r).nf (envDim Γ.env)).faces do
      let Δ ← Γ.on c
      let Δ' : Ctx := ⟨x, j, none, .dim (.var j)⟩ :: Δ
      let b ← check Δ' b (← a.act c.sub')
      let v ← Δ'.eval b
      Δ.need "the start of the branch" (← v.act [(j, .zero)]) (← u.act c.sub')
      for (d, w) in done do
        for e in (Nf.and [c] [d]).faces do
          Ctx.need (← Δ'.on e) "the branch" (← v.act e.sub') (← w.act e.sub')
      done := (c, v) :: done
      out := out ++ [(← quoteDim Γ.ids [c], b)]
  return out

partial def inferPrim (Γ : Ctx) : String → List Raw → M (Tm × Val)
  | "Nat", [] => return (.nat, .univ 0)
  | "Bool", [] => return (.bool, .univ 0)
  | "Unit", [] => return (.unit, .univ 0)
  | "Empty", [] => return (.empty, .univ 0)
  | "S1", [] => return (.s1, .univ 0)
  | "base", [] => return (.base, .s1)
  | "zero", [] => return (.zero, .nat)
  | "true", [] => return (.tt, .bool)
  | "false", [] => return (.ff, .bool)
  | "star", [] => return (.star, .unit)
  | "succ", [n] => return (.succ (← check Γ n .nat), .nat)
  | "Sum", [a, b] => do
    let (a, j) ← inferType Γ a
    let (b, k) ← inferType Γ b
    return (.sum a b, .univ (max j k))
  | "fst", [p] => do match ← infer Γ p with
    | (p, .sigma a _) => return (.fst p, a)
    | (_, t) => typeError s!"{← Γ.pp t} is not a pair type"
  | "snd", [p] => do match ← infer Γ p with
    | (p, .sigma _ b) => return (.snd p, ← b.at (← vfst (← Γ.eval p)))
    | (_, t) => typeError s!"{← Γ.pp t} is not a pair type"
  | "unglue", [g] => do match ← infer Γ g with
    | (g, .glueTy a s) =>
      let s ← s.mapM fun (c, _, f) => return (← quoteDim Γ.ids [c], ← (← Γ.on c).quote f)
      return (.unglue s g, a)
    | (_, t) => typeError s!"{← Γ.pp t} is not a Glue type"
  | "natrec", [p, z, s, n] => do
    let n ← check Γ n .nat
    let p ← motive Γ p .nat
    let pv ← Γ.eval p
    let z ← check Γ z (← vapp pv .zero)
    let s ← check Γ s (← fill [pv] (.pi .nat (.pi (.app (.var 1) (.var 0))
      (.app (.var 2) (.succ (.var 1))))))
    return (.natrec p z s n, ← vapp pv (← Γ.eval n))
  | "boolrec", [p, t, f, b] => do
    let b ← check Γ b .bool
    let p ← motive Γ p .bool
    let pv ← Γ.eval p
    let t ← check Γ t (← vapp pv .tt)
    let f ← check Γ f (← vapp pv .ff)
    return (.boolrec p t f b, ← vapp pv (← Γ.eval b))
  | "abort", [a, e] => do
    let (a, _) ← inferType Γ a
    return (.abort a (← check Γ e .empty), ← Γ.eval a)
  | "case", [p, f, g, z] => do
    match ← infer Γ z with
    | (z, .sum a b) =>
      let p ← motive Γ p (.sum a b)
      let pv ← Γ.eval p
      let f ← check Γ f (← fill [pv, a] (.pi (.var 1) (.app (.var 1) (.inl (.var 0)))))
      let g ← check Γ g (← fill [pv, b] (.pi (.var 1) (.app (.var 1) (.inr (.var 0)))))
      return (.case p f g z, ← vapp pv (← Γ.eval z))
    | (_, t) => typeError s!"{← Γ.pp t} is not a sum"
  | "S1ind", [p, b, l, x] => do
    let x ← check Γ x .s1
    let p ← motive Γ p .s1
    let pv ← Γ.eval p
    let b ← check Γ b (← vapp pv .base)
    let l ← check Γ l (← fill [pv, ← Γ.eval b]
      (.path (.app (.var 1) (.loop (.var 0))) (.var 1) (.var 1)))
    return (.s1ind p b l x, ← vapp pv (← Γ.eval x))
  | "Id", [a, x, y] => do
    let (a, k) ← inferType Γ a
    let v ← Γ.eval a
    return (.id a (← check Γ x v) (← check Γ y v), .univ k)
  | "refl", [x] => do
    let (x, a) ← infer Γ x
    let v ← Γ.eval x
    return (.refl x, .id a v v)
  | "unidp", [q] => do match ← infer Γ q with
    | (q, .id a x y) => return (.unidp q, vpath a x y)
    | (_, t) => typeError s!"{← Γ.pp t} is not an identity type"
  | "J", [a, x, p, d, y, q] => do
    let (a, _) ← inferType Γ a
    let av ← Γ.eval a
    let x ← check Γ x av
    let xv ← Γ.eval x
    let y ← check Γ y av
    let yv ← Γ.eval y
    let q ← check Γ q (.id av xv yv)
    let p ← motiveId Γ p av xv
    let pv ← Γ.eval p
    let d ← check Γ d (← vapp (← vapp pv xv) (vrefl xv))
    return (.j a x p d y q, ← vapp (← vapp pv yv) (← Γ.eval q))
  | "Path", [a, x, y] => do
    let (Γ', _) ← Γ.bindDim "_"
    let (a', k) ← inferType Γ' a
    let v ← Γ'.eval a'
    let x ← check Γ x v
    let y ← check Γ y v
    return (.path a' x y, .univ k)
  | "PathP", [.plam i a, x, y] => do
    let (Γ', _) ← Γ.bindDim i
    let (a, k) ← inferType Γ' a
    let env := Γ.env
    let x ← check Γ x (← eval (.dim .zero :: env) a)
    let y ← check Γ y (← eval (.dim .one :: env) a)
    return (.path a x y, .univ k)
  | "PathP", _ => typeError "PathP takes a line of types, written <i> A"
  | c, _ => typeError s!"the type of {c} cannot be inferred, write (e : T)"

/-- A family of types over `d`. -/
partial def motive (Γ : Ctx) (p : Raw) (d : Val) : M Tm := do
  if let .lam x b := p then
    let (Γ', _) ← Γ.bind x d
    return .lam (← inferType Γ' b).1
  let (p, t) ← infer Γ p
  if let .pi a b := t then
    Γ.need "the argument of the family" a d
    if let .univ _ ← b.at (.v (← newVar)) then return p
  typeError s!"{← Γ.pp t} is not a family of types"

/-- A family of types over `y : a` and `Id a x y`. -/
partial def motiveId (Γ : Ctx) (p : Raw) (a x : Val) : M Tm := do
  if let .lam y b := p then
    let (Γ', v) ← Γ.bind y a
    return .lam (← motive Γ' b (.id a x v))
  let (p, t) ← infer Γ p
  if let .pi a' b := t then
    Γ.need "the argument of the family" a a'
    let (Γ', v) ← Γ.bind "y" a
    if let .pi q c ← b.at v then
      Γ'.need "the argument of the family" (.id a x v) q
      if let .univ _ ← c.at (.v (← newVar)) then return p
  typeError s!"{← Γ.pp t} is not a family of types"

partial def inferType (Γ : Ctx) (a : Raw) : M (Tm × Nat) := do
  match ← infer Γ a with
  | (a, .univ k) => return (a, k)
  | (_, t) => typeError s!"expected a type but got something in {← Γ.pp t}"

partial def check (Γ : Ctx) : Raw → Val → M Tm
  | .lam x b, .pi a c => do
    let (Γ', v) ← Γ.bind x a
    return .lam (← check Γ' b (← c.at v))
  | .pair a b, .sigma s t => do
    let a ← check Γ a s
    return .pair a (← check Γ b (← t.at (← Γ.eval a)))
  | .plam i b, .path a x y => do
    let (Γ', d) ← Γ.bindDim i
    let b ← check Γ' b (← a.dim d)
    let env := Γ.env
    Γ.need "the start of the path" (← eval (.dim .zero :: env) b) x
    Γ.need "the end of the path" (← eval (.dim .one :: env) b) y
    return .plam b
  | .prim "inl" [e], .sum a _ => return .inl (← check Γ e a)
  | .prim "inr" [e], .sum _ b => return .inr (← check Γ e b)
  | .prim "refl" [e], .id a x y => do
    let e ← check Γ e a
    let v ← Γ.eval e
    Γ.need "the start of the identity" v x
    Γ.need "the end of the identity" v y
    return .refl e
  | .idp r p, .id a x y => do
    let p ← check Γ p (vpath a x y)
    let r ← Γ.dim r
    let v ← Γ.eval p
    for c in (r.nf (envDim Γ.env)).faces do
      let x ← x.act c.sub'
      unless ← conv (← v.act c.sub') (.plam (.mkEnv [.val x] (.var 1))) do
        typeError s!"the path {← Γ.pp v} is not constant where idp requires it"
    return .idp r p
  | .glue s a, .glueTy b g => do
    let a ← check Γ a b
    let av ← Γ.eval a
    let mut out : List (IExp × Tm × Tm) := []
    let mut done : Sys := []
    for (r, t) in s do
      for c in ((← Γ.dim r).nf (envDim Γ.env)).faces do
        let Δ ← Γ.on c
        let g ← Sys₂.act c.sub' g
        let (some ty, some f) := ((fsts g).total, (snds g).total)
          | typeError "glue has a side that is not in the type"
        let t ← check Δ t ty
        let tv ← Δ.eval t
        Δ.need "the element" (← vapp (← vfst f) tv) (← av.act c.sub')
        for (d, w) in done do
          for e in (Nf.and [c] [d]).faces do
            Ctx.need (← Γ.on e) "the branch" (← tv.act e.sub') (← w.act e.sub')
        done := (c, tv) :: done
        out := out ++ [(← quoteDim Γ.ids [c], t, ← Δ.quote f)]
    unless Side.le (g.map (·.1)) (done.map (·.1)) do typeError "glue lacks a side that is in the type"
    return .glue out a
  | .lam .., t | .pair .., t | .glue .., t | .idp .., t => do typeError s!"the expression does not fit the type {← Γ.pp t}"
  | e, t => do
    let (e, t') ← infer Γ e
    unless ← sub t' t do typeError s!"the type is {← Γ.pp t'} but should be {← Γ.pp t}"
    return e
end

/-- Run a command. For an expression the answer is its normal form and type. -/
def run : Cmd → M (Option (String × String))
  | .define x e => do
    if (← get).globs.any (·.1 == x) then throw s!"name error: {x} is already defined"
    let (e, t) ← infer [] e
    let v ← eval [] e
    modify fun s => { s with globs := s.globs.push (x, v, t) }
    return none
  | .eval e => do
    let (e, t) ← infer [] e
    return some (← Ctx.pp [] (← eval [] e), ← Ctx.pp [] t)

end Cubical
