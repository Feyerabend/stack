import Theorems

/-!
# Theorems as terms for lcore

`larkcheck --lcore FILE` writes the theorems in a Lark file as definitions for lcore, together
with the types and functions they use. lcore then checks them without any help from here:

| Lark | lcore |
|---|---|
| a type | `data`, one for each choice of its parameters |
| recursion on a part of an argument | `indrec` |
| `induction`, `cases` | `indrec` or `boolrec`, with a theorem as the result |
| `compute` | `refl` |
| `rewrite` | `tr`, which is `J` |

There is no counterpart to `arith`, and none to arithmetic and comparisons. Theorems that need
them, or a condition, are left out with a comment that says why.

Nothing here is proved, and nothing has to be: a proof that is written wrongly is turned down by
lcore. What must be read is the types, the functions and what the theorems say.
-/

namespace LarkCheck.Lcore

deriving instance BEq for Typ, Ex

/-- Terms where all types are known. Names of variables are never used twice in a definition. -/
inductive Tm
  | var (x : String)
  | unit
  | bool (b : Bool)
  | int (n : Int)
  /-- Constructor number `c` of a type. -/
  | con (t : Typ) (c : Nat) (as : List Tm)
  /-- The function with this number. -/
  | fn (i : Nat)
  | app (f : Tm) (as : List Tm)
  /-- `r` is the type of the answer. -/
  | ite (r : Typ) (c a b : Tm)
  /-- `t` is the type of `e`, and the arms are in the order of the constructors. -/
  | split (t r : Typ) (e : Tm) (arms : List (List String × Tm))
  deriving Inhabited, BEq

/-- A type with its name in lcore, and its constructors. -/
structure Data where
  ty   : Typ
  name : String
  cons : List (String × List Typ)

structure Fn where
  /-- The name in Lark and the types it is used with. -/
  key  : String × List Typ
  name : String
  ps   : List (String × Typ)
  ret  : Typ
  body : Tm
  /-- The function is still being read. -/
  «open» : Bool
  deriving Inhabited

structure Thm where
  src  : String
  name : String
  ps   : List (String × Typ)
  ty   : Typ
  l    : Tm
  r    : Tm

structure St where
  datas : List Data := []
  fns   : Array Fn := #[]
  thms  : List Thm := []
  out   : Array String := #[]
  globs : List String := []
  /-- The variables in the definition being written, and in all definitions. -/
  vars  : List String := []
  all   : List String := []

abbrev W := StateT St (Except String)

def reserved : List String :=
  ["ua", "uabeta", "funext", "Nat", "zero", "succ", "natrec", "Bool", "true", "false", "boolrec",
   "Id", "refl", "J", "fst", "snd", "Type", "W", "sup", "wrec", "Empty", "abort", "Unit", "star",
   "unitrec", "Sum", "inl", "inr", "case", "trunc", "trint", "squash", "truncrec", "S1", "base",
   "loop", "S1rec", "S1ind", "S1indloop", "S1recloop", "indrec", "data", "where", "Pi", "fn",
   "lzero", "lsuc", "lmax", "Level", "Int", "sym", "tr"]

/-! ## Names -/

partial def pick (used : List String) (x : String) (n : Nat := 0) : String :=
  let y := if n == 0 then x else s!"{x}{n}"
  if used.contains y || y.startsWith "Type_" then pick used x (n + 1) else y

def newVar (x : String) : W String := modifyGet fun s =>
  let y := pick (reserved ++ s.globs ++ s.vars) (if x == "_" then "x" else x)
  (y, { s with vars := y :: s.vars, all := y :: s.all })

def newGlob (x : String) : W String := modifyGet fun s =>
  let y := pick (reserved ++ s.globs ++ s.all) x
  (y, { s with globs := y :: s.globs })

/-- The variables of `m` are its own. -/
def ownVars (m : W α) : W α := do
  let vs := (← get).vars
  modify ({ · with vars := [] })
  let a ← m
  modify ({ · with vars := vs })
  return a

def emit (s : String) : W Unit := modify fun st => { st with out := st.out.push s }

/-! ## Types -/

partial def tag : Typ → String
  | .con c as => "_".intercalate (c :: as.map tag)
  | .tup ts => "_".intercalate ("Tuple" :: ts.map tag)
  | .fn a b => s!"to_{tag a}_{tag b}"
  | .unit => "Unit"
  | _ => "T"

def noArith (what : String) : W α := throw s!"{what} has no counterpart in lcore"

mutual
/-- A type in lcore. Types that are met for the first time are defined. -/
partial def ty (E : Env) (t : Typ) : W String := do
  match t with
  | .unit => return "Unit"
  | .con "Bool" [] => return "Bool"
  | .con "Int" [] => return "Int"
  | .fn a b => return s!"(Π(_ : {← ty E a}). {← ty E b})"
  | .con .. | .tup .. => return (← dataOf E t).name
  | t => throw s!"the type {t.dump}"

partial def dataOf (E : Env) (t : Typ) : W Data := do
  if let some d := (← get).datas.find? (·.ty == t) then
    if d.cons.isEmpty then throw s!"{t.dump} is used inside another type in its own definition"
    return d
  let cs ← match t with
    | .tup ts => pure [("tuple", ts)]
    | .con c as => match E.datas.lookup c with
      | some (ps, cs) =>
        cs.mapM fun (k, us) => return (k, ← us.mapM fun u => liftM (plainT E (u.sub (ps.zip as))))
      | none => throw s!"the type {t.dump}"
    | _ => throw s!"there are no cases for {t.dump}"
  if cs.isEmpty then throw s!"the type {t.dump}"
  let name ← newGlob (tag t)
  modify fun s => { s with datas := ⟨t, name, []⟩ :: s.datas }
  let cs ← cs.mapM fun (k, us) => return (← newGlob k, us)
  let arms ← cs.mapM fun (k, us) => do
    let us ← us.mapM fun u => if u == t then pure name else ty E u
    return s!"{k} : {" → ".intercalate (us ++ [name])}"
  let d : Data := ⟨t, name, cs⟩
  modify fun s => { s with datas := d :: s.datas.filter (·.ty != t) }
  emit s!"data {name} where {" ; ".intercalate arms}"
  return d
end

def pis (ps : List (String × String)) (r : String) : String :=
  ps.foldr (fun (x, t) r => s!"Π({x} : {t}). {r}") r

def lams (xs : List String) (b : String) : String :=
  if xs.isEmpty then b else s!"\\{" ".intercalate xs}. {b}"

/-! ## Printing -/

/-- How calls to the function being defined are written: its number, which argument it takes
apart, and for each part the name of the answer for that part. -/
structure Self where
  num : Nat
  arg : Nat
  ih  : List (String × String)

def paren (xs : List String) : String :=
  match xs with
  | [x] => x
  | xs => s!"({" ".intercalate xs})"

partial def nat : Nat → String
  | 0 => "zero"
  | n + 1 => s!"(succ {nat n})"

partial def show' (E : Env) (self : Option Self) : Tm → W String
  | .var x => return x
  | .unit => return "star"
  | .bool b => return toString b
  | .int n => do
    if n.natAbs > 100 then throw s!"the number {n} is too large"
    return if n < 0 then s!"(inr {nat (n.natAbs - 1)} : Int)" else s!"(inl {nat n.natAbs} : Int)"
  | .con t c as => do
    let d ← dataOf E t
    return paren ((d.cons.getD c default).1 :: (← as.mapM (show' E self)))
  | .fn i => do
    if self.any (·.num == i) then throw "a function that uses itself without calling itself"
    return (← get).fns[i]!.name
  | .app (.fn i) as => do
    if let some s := self then if s.num == i then
      let some (.var x) := as[s.arg]? | throw "a recursive call for something that is not a part"
      let some h := s.ih.lookup x | throw "a recursive call for something that is not a part"
      return paren (h :: (← (as.eraseIdx s.arg).mapM (show' E self)))
    return paren ((← get).fns[i]!.name :: (← as.mapM (show' E self)))
  | .app f as => do return paren ((← show' E self f) :: (← as.mapM (show' E self)))
  | .ite r c a b => do
    return s!"(boolrec (\\_. {← ty E r} : Π(_ : Bool). Type) {← show' E self a} {← show' E self b} {← show' E self c})"
  | .split t r e arms => do
    let d ← dataOf E t
    let r ← ty E r
    let arms ← (d.cons.zip arms).mapM fun ((_, ts), xs, b) => do
      let ps ← (xs.zip ts).mapM fun (x, u) => do
        let u' ← ty E u
        return (x, u') :: if u == t then [("_", r)] else []
      let ps := ps.flatten
      return s!"({lams (ps.map (·.1)) (← show' E self b)} : {pis ps r})"
    return s!"(indrec {d.name} (\\_. {r} : Π(_ : {d.name}). Type) {" ".intercalate arms} {← show' E self e})"

/-! ## From Lark to `Tm` -/

/-- The names that can be used: what they stand for, and their type. -/
abbrev Scope := List (String × Tm × Typ)

def Scope.types (S : Scope) : List (String × Typ) := S.map fun (x, _, t) => (x, t)

def known (t : Option Typ) : W Typ := do
  let some t := t | throw "a type cannot be determined"
  if t.hasVar then throw "a type cannot be determined"
  return t.bare

partial def Tm.any (p : Tm → Bool) (e : Tm) : Bool := p e || match e with
  | .con _ _ as => as.any (any p)
  | .app f as => any p f || as.any (any p)
  | .ite _ c a b => any p c || any p a || any p b
  | .split _ _ e as => any p e || as.any fun a => any p a.2
  | _ => false

mutual
/-- `e` has the type `t`. -/
partial def term (E : Env) (ds : List Decl) (S : Scope) (t : Typ) (e : Ex) : W Tm := do
  match e with
  | .unit => return .unit
  | .bool b => return .bool b
  | .int n => return .int n
  | .neg (.int n) => return .int (-n)
  | .var x => match S.lookup x with
    | some (e, _) => return e
    | none => call x [] t
  | .con c => con c [] t
  | .app (.con c) as => con c as t
  | .app (.var f) as => match S.lookup f with
    | some (g, u) => return .app g (← args u as)
    | none => call f as t
  | .letE x _ e b =>
    let u ← known (typeOf E S.types e)
    term E ds ((x, ← term E ds S u e, u) :: S) t b
  | .ite c a b => return .ite t (← term E ds S (.con "Bool" []) c) (← term E ds S t a) (← term E ds S t b)
  | .not a => return .ite t (← term E ds S t a) (.bool false) (.bool true)
  | .bin .and a b => return .ite t (← term E ds S t a) (← term E ds S t b) (.bool false)
  | .bin .or a b => return .ite t (← term E ds S t a) (.bool true) (← term E ds S t b)
  | .tup es =>
    let .tup ts := t | throw "a type cannot be determined"
    return .con t 0 (← (es.zip ts).mapM fun (e, t) => term E ds S t e)
  | .matchE e as =>
    let u ← known (typeOf E S.types e)
    let e ← term E ds S u e
    if u == .con "Bool" [] then
      let arm (b : Bool) : W Tm := do
        for (p, a) in as do
          match p with
          | .wild => return ← term E ds S t a
          | .var x => return ← term E ds ((x, e, u) :: S) t a
          | .bool c => if b == c then return ← term E ds S t a
          | _ => throw "a pattern inside a pattern"
        throw "a case is missing"
      return .ite t e (← arm true) (← arm false)
    let d ← dataOf E u
    let src : List String := match u with
      | .con c _ => ((E.datas.lookup c).getD ([], [])).2.map (·.1)
      | _ => [""]
    return .split u t e (← (src.zip d.cons).mapM fun (k, _, ts) => do
      for (p, a) in as do
        match p with
        | .wild =>
          return (← ts.mapM fun _ => newVar "_", ← term E ds S t a)
        | .var x =>
          return (← ts.mapM fun _ => newVar "_", ← term E ds ((x, e, u) :: S) t a)
        | .con c ps => if c == k then return ← fields S ps ts a
        | .tup ps => return ← fields S ps ts a
        | _ => throw "a pattern inside a pattern"
      throw "a case is missing")
  | .bin .. | .neg _ => noArith "arithmetic"
  | .flt _ | .str _ => throw "a decimal number or a text"
  | .lam .. => throw "a function without a name"
  | .app .. => throw "a call to something without a name"
where
  fields (S : Scope) (ps : List Pat) (ts : List Typ) (a : Ex) : W (List String × Tm) := do
    let mut S := S
    let mut xs := []
    for (p, u) in ps.zip ts do
      let x ← match p with
        | .var x => pure x
        | .wild => pure "_"
        | _ => throw "a pattern inside a pattern"
      let y ← newVar x
      xs := y :: xs
      if x != "_" then S := (x, .var y, u) :: S
    return (xs.reverse, ← term E ds S t a)
  args : Typ → List Ex → W (List Tm)
    | _, [] => return []
    | .fn a b, x :: xs => return (← term E ds S a x) :: (← args b xs)
    | _, _ => throw "too many arguments"
  con (c : String) (as : List Ex) (t : Typ) : W Tm := do
    let .con k us := t | throw "a type cannot be determined"
    let some (_, cs) := E.datas.lookup k | throw s!"the type {t.dump}"
    let some i := cs.findIdx? (·.1 == c) | throw s!"{c} does not belong to {t.dump}"
    let d ← dataOf E (.con k us)
    let ts := (d.cons.getD i default).2
    unless ts.length == as.length do throw s!"{c} without all its fields"
    return .con t i (← (as.zip ts).mapM fun (a, t) => term E ds S t a)
  call (f : String) (as : List Ex) (t : Typ) : W Tm := do
    let some s := E.sigs.lookup f | throw s!"{f} is not a function in the file"
    let mut u := s.ty
    let mut m : List (String × Typ) := []
    for a in as do
      let .fn p q := u | throw "too many arguments"
      if let some v := typeOf E S.types a then
        let some m' := fit s.tvs p v m | throw "a type cannot be determined"
        m := m'
      u := q
    let some m' := fit s.tvs u t m | throw "a type cannot be determined"
    let ts ← s.tvs.mapM fun x => known (m'.lookup x)
    let whole ← liftM (plainT E (s.ty.sub (s.tvs.zip ts)))
    let i ← function E ds f ts whole
    if as.isEmpty then return .fn i
    return .app (.fn i) (← args whole as)

/-- The number of the function `f`, used with the types `ts`. -/
partial def function (E : Env) (ds : List Decl) (f : String) (ts : List Typ) (whole : Typ) :
    W Nat := do
  if let some i := (← get).fns.findIdx? (·.key == (f, ts)) then return i
  if (← get).fns.any fun g => g.open && g.key.1 == f then
    throw s!"{f} calls itself with other types"
  let some (ps, body) := ds.findSome? fun
      | .fn g _ ps _ b => if g == f then some (ps, b) else none
      | _ => none
    | throw s!"{f} is not a function in the file"
  if ps.isEmpty then throw s!"{f} has no parameters"
  let name ← newGlob (if ts.isEmpty then f else "_".intercalate (f :: ts.map tag))
  let i := (← get).fns.size
  ownVars do
    let mut r := whole
    let mut qs := []
    let mut S : Scope := []
    for (x, _) in ps do
      let .fn a b := r | throw "a type cannot be determined"
      let y ← newVar x
      qs := (y, a) :: qs
      S := (x, .var y, a) :: S
      r := b
    let ps := qs.reverse
    modify fun s => { s with fns := s.fns.push ⟨(f, ts), name, ps, r, .unit, true⟩ }
    let before := (← get).fns.size
    let e ← term E ds S r body
    -- a function that was read on the way must not call this one
    for g in (← get).fns.toList.drop before do
      if g.body.any (· == .fn i) then throw s!"{f} and {g.key.1} call each other"
    define E i ps r e
    modify fun s => { s with fns := s.fns.set! i ⟨(f, ts), name, ps, r, e, false⟩ }
  return i

/-- Write function number `i`. -/
partial def define (E : Env) (i : Nat) (ps : List (String × Typ)) (r : Typ) (e : Tm) :
    W Unit := do
  let name := (← get).fns[i]!.name
  let rs ← ty E r
  let qs ← ps.mapM fun (x, t) => return (x, ← ty E t)
  let xs := ps.map (·.1)
  if !e.any (· == .fn i) then
    emit s!":let {name} = ({lams xs (← show' E none e)} : {pis qs rs})"
    return
  let .split t _ (.var x) arms := e | throw s!"{name} calls itself, but does not begin with a match"
  let some k := xs.findIdx? (· == x) | throw s!"{name} calls itself, but does not begin with a match on a parameter"
  let others := qs.eraseIdx k
  let ans := pis others rs
  let d ← dataOf E t
  let arms ← (d.cons.zip arms).mapM fun ((_, ts), ys, b) => do
    let parts ← (ys.zip ts).mapM fun (y, u) => do
      if u == t then return ([(y, ← ty E u), (← newVar s!"{y}_ans", ans)])
      else return [(y, ← ty E u)]
    let ih := parts.filterMap fun
      | [(y, _), (h, _)] => some (y, h)
      | _ => none
    let b ← show' E (some ⟨i, k, ih⟩) b
    return s!"({lams (parts.flatten.map (·.1) ++ others.map (·.1)) b} : {pis parts.flatten ans})"
  let goal := s!"indrec {d.name} (\\_. {ans} : Π(_ : {d.name}). Type) {" ".intercalate arms}"
  emit s!":let {name} = ({lams xs (" ".intercalate (goal :: x :: others.map (·.1)))} : {pis qs rs})"
end

/-! ## Computing -/

/-- `e` with the values in `env` for its variables. If `run`, functions are also computed as far
as their arguments allow. The answer is `none` if a `match` cannot be decided. -/
partial def eval (fs : Array Fn) (run : Bool) (env : List (String × Tm)) : Tm → Option Tm
  | .var x => some ((env.lookup x).getD (.var x))
  | .con t c as => do return .con t c (← as.mapM (eval fs run env))
  | .app f as => do
    let as ← as.mapM (eval fs run env)
    match ← eval fs run env f with
    | .app g bs => return apply g (bs ++ as)
    | g => return apply g as
  | .ite r c a b => do
    match ← eval fs run env c with
    | .bool true => eval fs run env a
    | .bool false => eval fs run env b
    | c => return .ite r c (← eval fs run env a) (← eval fs run env b)
  | .split _ _ e arms => do
    let .con _ c as ← eval fs run env e | none
    let (xs, b) ← arms[c]?
    eval fs run (xs.zip as ++ env) b
  | e => some e
where
  apply (g : Tm) (as : List Tm) : Tm :=
    let stay := if as.isEmpty then g else .app g as
    match run, g with
    | true, .fn i =>
      let f := fs[i]!
      let n := f.ps.length
      if as.length < n then stay else
        match eval fs run ((f.ps.map (·.1)).zip as) f.body with
        | none => stay
        | some e => if as.length == n then e else match e with
          | .app g bs => apply g (bs ++ as.drop n)
          | g => apply g (as.drop n)
    | _, _ => stay

def put (run : Bool) (env : List (String × Tm)) (e : Tm) : W Tm := do
  let some e := eval (← get).fns run env e | throw "a match in a theorem"
  return e

/-- `e` with `b` in place of every `a`. -/
partial def Tm.swap (e a b : Tm) : Tm := if e == a then b else match e with
  | .con t c as => .con t c (as.map (·.swap a b))
  | .app f as =>
    let all := Tm.app (f.swap a b) (as.map (·.swap a b))
    -- a call with more arguments than `a` has
    match a with
    | .app g bs => if g == f && bs == as.take bs.length
      then .app b ((as.drop bs.length).map (·.swap a b)) else all
    | _ => all
  | .ite r c x y => .ite r (c.swap a b) (x.swap a b) (y.swap a b)
  | e => e

/-! ## Proofs -/

/-- The goal `l = r` in the type `ty`, and what can be used. -/
structure Goal where
  scope : Scope
  ty    : Typ
  l     : Tm
  r     : Tm
  /-- The theorem being proved by induction, which parameter, and for each part the name of the
  theorem for that part. -/
  self  : Option (Thm × Nat × List (Tm × String)) := none

section
variable (E : Env) (ds : List Decl)

def idS (t : Typ) (l r : Tm) : W String := do
  return s!"Id {← ty E t} {← show' E none l} {← show' E none r}"

def Goal.set (G : Goal) (run : Bool) (env : List (String × Tm)) : W Goal := do
  return { G with
    l := ← put run env G.l, r := ← put run env G.r
    scope := ← G.scope.mapM fun (x, e, t) => return (x, ← put false env e, t)
    self := ← G.self.mapM fun (T, k, ih) => return (T, k, ← ih.mapM fun (e, h) => return (← put false env e, h)) }

/-- The theorem `T` with `e` for parameter `k`, for all values of the others. -/
def part (T : Thm) (k : Nat) (e : Tm) : W String := do
  let env := [((T.ps.getD k default).1, e)]
  let others ← (T.ps.eraseIdx k).mapM fun (x, t) => return (x, ← ty E t)
  return pis others (← idS E T.ty (← put false env T.l) (← put false env T.r))

/-- Names for the fields of each constructor of `d`, with the proof for that case. -/
def caseArms (t : Typ) (d : Data) (as : List (Pat × Pf)) :
    W (List (Nat × List (String × String × Typ) × Pf)) := do
  let src : List String := match t with
    | .con c _ => ((E.datas.lookup c).getD ([], [])).2.map (·.1)
    | _ => [""]
  (src.zip d.cons).zipIdx.mapM fun ((k, _, ts), i) => do
    let some (ps, p) := as.findSome? fun
        | (.con c ps, p) => if c == k then some (ps, p) else none
        | (.tup ps, p) => some (ps, p)
        | (.wild, p) => some (ts.map fun _ => .wild, p)
        | _ => none
      | throw s!"the case {k} is missing"
    unless ps.length == ts.length do throw s!"the case {k} has the wrong number of fields"
    let xs ← (ps.zip ts).mapM fun (p, u) => do
      let x ← match p with
        | .var x => pure x
        | .wild => pure "_"
        | _ => throw "a pattern inside a pattern"
      return (x, ← newVar x, u)
    return (i, xs, p)

partial def proof (G : Goal) : Pf → W String
  | .compute _ => return s!"(refl {← show' E none G.l})"
  | .arith _ => noArith "arith"
  | .induction .. => throw "induction must be the first step"
  | .rewrite _ back name as p => do
    -- the theorem, with its two sides for these arguments
    let me := G.self.filter (·.1.src == name)
    let some T := me.map (·.1) <|> (← get).thms.find? (·.src == name)
      | throw s!"it uses {name}, which is not here"
    unless as.length == T.ps.length do throw s!"{name} has {T.ps.length} parameters"
    let as ← (as.zip T.ps).mapM fun (a, _, t) => term E ds G.scope t a
    let env := (T.ps.map (·.1)).zip as
    let strs ← as.mapM (show' E none)
    let use ← match me with
      | none => pure (paren (T.name :: strs))
      | some (_, k, ih) => do
        let some h := as[k]?.bind fun a => ih.lookup a | throw s!"{name} is used for something that is not a part"
        pure (paren (h :: strs.eraseIdx k))
    let (l, r) := (← put false env T.l, ← put false env T.r)
    let z ← newVar "z"
    let has (e : Tm) := (G.l.swap e (.var z), G.r.swap e (.var z)) != (G.l, G.r)
    let pickSide (e : Tm) : W Tm := do
      if has e then return e
      put true [] e
    let us ← ty E T.ty
    let old ← pickSide (if back then r else l)
    let new := if back then l else r
    let motive := s!"(\\{z}. {← idS E G.ty (G.l.swap old (.var z)) (G.r.swap old (.var z))} : Π(_ : {us}). Type)"
    let (o, n) := (← show' E none old, ← show' E none new)
    let eq := if back then use else s!"(sym {us} {o} {n} {use})"
    let rest ← proof { G with l := G.l.swap old new, r := G.r.swap old new } p
    return s!"(tr {us} {motive} {n} {o} {eq} {rest})"
  | .cases _ e as => do
    let t ← known (typeOf E G.scope.types e)
    let e ← term E ds G.scope t e
    if t == .con "Bool" [] then
      let z ← newVar "z"
      let motive := s!"(\\{z}. {← idS E G.ty (G.l.swap e (.var z)) (G.r.swap e (.var z))} : Π(_ : Bool). Type)"
      let arm (b : Bool) : W String := do
        let some (_, p) := as.find? (·.1 == .bool b) | throw s!"the case {b} is missing"
        let H ← match e with
          | .var x => G.set false [(x, .bool b)]
          | _ => pure { G with l := G.l.swap e (.bool b), r := G.r.swap e (.bool b) }
        proof (← H.set true []) p
      return s!"(boolrec {motive} {← arm true} {← arm false} {← show' E none e})"
    let .var x := e | throw "cases on something that is not a name"
    let d ← dataOf E t
    -- what is known about `x` by induction is needed in each case about that case
    let ih := (G.self.bind fun (T, k, ih) => (ih.lookup e).map ((T, k, ·)))
    let goal (e : Tm) (G : Goal) : W String := do
      let g ← idS E G.ty G.l G.r
      match ih with
      | some (T, k, h) => return pis [(h, ← part E T k e)] g
      | none => return g
    let motive := s!"(\\{x}. {← goal e G} : Π(_ : {d.name}). Type)"
    let hs := match ih with | some (_, _, h) => [h] | none => []
    let arms ← (← caseArms E t d as).mapM fun (i, xs, p) => do
      let c := Tm.con t i (xs.map fun (_, y, _) => Tm.var y)
      let H ← G.set false [(x, c)]
      let H := { H with scope := (xs.map fun ((x, y, u) : String × String × Typ) => (x, Tm.var y, u)).reverse ++ H.scope }
      let ps ← xs.mapM fun (_, y, u) => do
        let here := (y, ← ty E u)
        if u == t then return [here, ("_", ← goal (.var y) (← G.set false [(x, .var y)]))]
        else return [here]
      let ps := ps.flatten
      return s!"({lams (ps.map (·.1) ++ hs) (← proof (← H.set true []) p)} : {pis ps (← goal c H)})"
    return s!"(indrec {d.name} {motive} {" ".intercalate (arms ++ x :: hs)})"

def theorem' (T : ThmD) : W Unit := do
  if (← get).thms.any (·.src == T.name) then throw "there is already a theorem with that name"
  if T.cond.isSome then throw "a condition"
  let ps ← T.ps.mapM fun (x, t) => do
    let some t := t | throw s!"the parameter {x} has no type"
    if t.hasVar then throw s!"the type of {x} has a type variable"
    return (x, ← newVar x, ← liftM (plainT E t))
  let scope : Scope := (ps.map fun (x, y, t) => (x, .var y, t)).reverse
  let t ← known (match typeOf E scope.types T.l, typeOf E scope.types T.r with
    | some a, some b => a.meet b
    | a, b => a <|> b)
  let l ← put false [] (← term E ds scope t T.l)
  let r ← put false [] (← term E ds scope t T.r)
  let ps := ps.map (·.2)
  let name ← newGlob T.name
  let me : Thm := ⟨T.name, name, ps, t, l, r⟩
  let qs ← ps.mapM fun (x, t) => return (x, ← ty E t)
  let xs := ps.map (·.1)
  let says ← idS E t l r
  let G : Goal := { scope, ty := t, l, r }
  let body ← match T.pf with
    | .induction _ x as => do
      let some k := T.ps.findIdx? (·.1 == x) | throw s!"{x} is not a parameter"
      let (y, u) := ps.getD k default
      let others := qs.eraseIdx k
      let d ← dataOf E u
      let arms ← (← caseArms E u d as).mapM fun (i, zs, p) => do
        let mut fs := []
        let mut ih := []
        for (_, z, v) in zs do
          fs := (z, ← ty E v) :: fs
          if v == u then
            let h ← newVar s!"{z}_ih"
            fs := (h, ← part E me k (.var z)) :: fs
            ih := (Tm.var z, h) :: ih
        let H ← G.set false [(y, .con u i (zs.map fun (_, z, _) => Tm.var z))]
        let H := { H with
          self := some (me, k, ih)
          scope := (zs.map fun ((x, y, u) : String × String × Typ) => (x, Tm.var y, u)).reverse ++ H.scope }
        let concl := pis others (← idS E t H.l H.r)
        let b ← proof E ds (← H.set true []) p
        return s!"({lams (fs.reverse.map (·.1) ++ others.map (·.1)) b} : {pis fs.reverse concl})"
      pure s!"indrec {d.name} (\\{y}. {pis others says} : Π(_ : {d.name}). Type) {" ".intercalate arms} {" ".intercalate (y :: others.map (·.1))}"
    | p => proof E ds G p
  emit s!":let {name} = ({lams xs body} : {pis qs says})"
  modify fun s => { s with thms := me :: s.thms }

end

def prelude : List String := [
  "-- Int: inl n is n, and inr n is -(n+1)",
  ":let Int = (Sum Nat Nat : Type)",
  "-- rewriting: from x = y and P x follows P y",
  ":let sym = (\\A x y p. J A x (\\w _. Id A w x : Π(w : A). Π(_ : Id A x w). Type) (refl x) y p : Π(A : Type). Π(x : A). Π(y : A). Π(_ : Id A x y). Id A y x)",
  ":let tr = (\\A P x y p u. J A x (\\w _. P w : Π(w : A). Π(_ : Id A x w). Type) u y p : Π(A : Type). Π(P : Π(_ : A). Type). Π(x : A). Π(y : A). Π(_ : Id A x y). Π(_ : P x). P y)"]

/-- The file for lcore, one definition on each line. -/
def file (E : Env) (ds : List Decl) (ts : List ThmD) : List String := Id.run do
  let mut st : St := {}
  let mut out := prelude
  for T in ts do
    match (ownVars (theorem' E ds T)).run { st with out := #[] } with
    | .ok (_, s) =>
      out := out ++ ["", s!"-- theorem {T.name}"] ++ s.out.toList
      st := s
    | .error e => out := out ++ ["", s!"-- theorem {T.name}: left out: {e}"]
  return out

end LarkCheck.Lcore
