import Proof.Descend
import Translate

/-!
# Whole programs

The functions are translated one at a time, after the ones they use. Each is checked against
its own signature, with the signatures of the earlier functions as the only thing known
about them. An integer function that is mentioned in a condition also gets `v == the body`
in its signature. Finally everything is put together into one program, which is checked once
more with `check`, so that `program_safe` applies to it.

The built-in functions have no body. They are parameters of the whole program, and their
signatures in `builtins` are assumptions. The exception is the string functions in `strFns`,
which are part of the model.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

/-! ## The theorem -/

/-- A program with the datatypes `D`. -/
abbrev AOf (D : Dats) (t : Ty) := @A (declsOf D) [] t
abbrev SOf (D : Dats) (t : Ty) := @S (declsOf D) [] t

def checkOf (D : Dats) (e : AOf D t) (r : SOf D t) : Bool :=
  letI := declsOf D; letI := rdeclsOf D; letI := sdeclsOf D
  check e r

/-- An accepted program never gets stuck, however many steps it has taken. This also holds
when it is called with arguments that satisfy the conditions, for they are part of `r`. -/
theorem program_safe (D : Dats) (e : AOf D t) (r : SOf D t)
    (h : checkOf D e r = true) :
    letI := declsOf D; letI := rdeclsOf D
    Checks e.erase (r.sem fun _ => 0) ∧
      ∀ j e', Steps j e.erase e' →
        (IsVal e' ∧ ∀ k, SemV (r.sem fun _ => 0) .nil k e') ∨ ∃ e'', Step e' e'' :=
  letI := declsOf D; letI := rdeclsOf D; letI := sdeclsOf D
  letI := soundOf D
  have d := check_sound (e := e) (r := r) h fun _ => 0
  ⟨d, fun _ _ hs => safety d hs⟩

/-- info: 'LarkCheck.program_safe' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms program_safe

/-! ## Built-in functions -/

/-- The signatures, written in Lark. The bodies are not used. -/
def builtins : String := "
fn print(io : IO, s : String) : IO = ()
fn read(io : IO) : (IO, String) = ()
fn read_all(io : IO) : (IO, String) = ()
fn show(x : a) : String = ()
fn int_to_float(n : Int) : Float = ()
fn float_to_int(x : Float) : Int = ()
fn float_to_bits(x : Float) : Int = ()
fn int_to_string(n : Int) : String = ()
fn float_to_string(x : Float) : String = ()
fn int_abs(n : Int) : Int = ()
fn min(a : Int, b : Int) : {v : Int | v <= a and v <= b and (v == a or v == b)} = ()
fn max(a : Int, b : Int) : {v : Int | v >= a and v >= b and (v == a or v == b)} = ()
fn float_abs(x : Float) : Float = ()
fn float_sqrt(x : Float) : Float = ()
fn float_floor(x : Float) : Float = ()
fn float_ceil(x : Float) : Float = ()
"

/-- The operators on anything but integers and strings. They have no requirements and
promise nothing. -/
def opSigs : List (String × Sig) :=
  let a := Typ.var "a"
  let b := Typ.con "Bool" []
  (["+", "-", "*", "/"].map fun o => (o, ⟨["a"], .fn a (.fn a a)⟩)) ++
  (["==", "<", "<=", ">", ">="].map fun o => (o, ⟨["a"], .fn a (.fn a b)⟩)) ++
  [("neg", ⟨["a"], .fn a a⟩)]

/-- Lark's built-in datatypes. A type in the program with the same name or constructors
replaces them. -/
def builtinData : String := "
module B
type List a = | Nil | Cons of a, List(a)
type Result a b = | Ok of a | Err of b
"

/-- Functions that return a built-in `Result`. -/
def resultBuiltins : String := "
module B
fn string_to_int(s : String) : Result(Int, String) = ()
fn string_to_float(s : String) : Result(Float, String) = ()
"

def otherBuiltins : List (String × String) :=
  ["string_to_int", "string_to_float"].map fun f => (f, s!"{f}")

/-! ## Names -/

mutual
partial def Ex.free (bs : List String) : Ex → List String
  | .var x => if bs.contains x then [] else [x]
  | .int _ | .flt _ | .str _ | .bool _ | .unit | .con _ => []
  | .app f as => f.free bs ++ as.flatMap (Ex.free bs)
  | .letE x _ e b => e.free bs ++ b.free (x :: bs)
  | .ite c a b => c.free bs ++ a.free bs ++ b.free bs
  | .matchE e arms => e.free bs ++ arms.flatMap fun (p, b) => b.free (names p ++ bs)
  | .lam ps b => b.free (ps.map (·.1) ++ bs)
  | .bin _ a b => a.free bs ++ b.free bs
  | .neg a | .not a => a.free bs
  | .tup es => es.flatMap (Ex.free bs)
partial def names : Pat → List String
  | .var x => [x]
  | .con _ ps | .tup ps => ps.flatMap names
  | _ => []
end

partial def Typ.vars : Typ → List String
  | .var x => [x]
  | .con _ as | .tup as => as.flatMap vars
  | .fn a b => a.vars ++ b.vars
  | .refine _ t _ => t.vars
  | .unit => []

/-! What is written in the conditions. -/

mutual
/-- The conditions in a type. -/
partial def Typ.conds : Typ → List Ex
  | .refine _ t p => p :: t.conds
  | .con _ as | .tup as => as.flatMap Typ.conds
  | .fn a b => a.conds ++ b.conds
  | _ => []
/-- The conditions in types inside an expression. -/
partial def Ex.conds : Ex → List Ex
  | .app f as => f.conds ++ as.flatMap Ex.conds
  | .letE _ t e b => (t.map Typ.conds).getD [] ++ e.conds ++ b.conds
  | .ite c a b => c.conds ++ a.conds ++ b.conds
  | .matchE e arms => e.conds ++ arms.flatMap (·.2.conds)
  | .lam ps b => ps.flatMap (fun p => (p.2.map Typ.conds).getD []) ++ b.conds
  | .bin _ a b => a.conds ++ b.conds
  | .neg a | .not a => a.conds
  | .tup es => es.flatMap Ex.conds
  | _ => []
end

/-- The constructors in the patterns in `e`. -/
partial def Ex.cases : Ex → List String
  | .app f as => f.cases ++ as.flatMap cases
  | .letE _ _ e b => e.cases ++ b.cases
  | .ite c a b => c.cases ++ a.cases ++ b.cases
  | .matchE e arms => e.cases ++ arms.flatMap fun (p, b) =>
      (match p with | .con c _ => [c] | _ => []) ++ b.cases
  | .lam _ b => b.cases
  | .bin _ a b => a.cases ++ b.cases
  | .neg a | .not a => a.cases
  | .tup es => es.flatMap cases
  | _ => []

structure Fn where
  name : String
  /-- `none` for `let`. -/
  ps   : Option (List (String × Option Typ))
  ret  : Option Typ
  body : Option Ex
  tvs  : List String
  /-- Why the body is not translated. -/
  skip : Option String := none
  /-- The result is also equal to the body. -/
  exact : Bool := false
  deriving Inhabited

def Fn.uses (f : Fn) : List String :=
  match f.body with
  | some b => b.free ((f.ps.getD []).map (·.1))
  | none => []

/-- The names in the conditions of the function. -/
def Fn.names (f : Fn) : List String :=
  let ts := (f.ps.getD []).filterMap (·.2) ++ f.ret.toList
  (ts.flatMap Typ.conds ++ (f.body.map Ex.conds).getD []).flatMap (Ex.free [])

/-- `f` with the result `{v | v == the body}`. -/
def Fn.exactly (f : Fn) : Fn := { f with
  exact := false
  ret := match f.ret, f.body with
    | some t, some b => some (.refine "the answer " t (.bin .eq (.var "the answer ") b))
    | t, _ => t }

def mkFn (f : String) (bounds : Bool) (ps : List (String × Option Typ)) (r : Option Typ)
    (b : Option Ex) : Fn where
  name := f
  ps := some (if ps.isEmpty then [("_", some .unit)] else ps)
  ret := r
  body := b
  tvs := (ps.flatMap (fun p => (p.2.map Typ.vars).getD []) ++ (r.map Typ.vars).getD []).eraseDups
  skip := if bounds then some "type classes (trait)" else none

/-- By dependency. Those that depend on each other in a ring get `skip`. -/
partial def order (named : Fn → List String) (fs : List Fn) : List Fn := Id.run do
  let find (x : String) := fs.find? (·.name == x)
  let next (x : String) := match find x with
    | some f => (f.uses.filter fun y => (find y).isSome).eraseDups
    | none => []
  -- The conditions must also have their names, but they call nothing.
  let before (f : Fn) := (next f.name ++ (named f).filter fun y => y != f.name && (find y).isSome).eraseDups
  let rec reach (seen : List String) : List String → List String
    | [] => seen
    | x :: xs => if seen.contains x then reach seen xs else reach (x :: seen) (next x ++ xs)
  let mut done : List Fn := []
  let rec visit (path : List String) (done : List Fn) (f : Fn) : List Fn :=
    if path.contains f.name || done.any (·.name == f.name) then done else
    let done := (before f).foldl (fun done y => match find y with
      | some g => visit (f.name :: path) done g
      | none => done) done
    let ring := (next f.name).any fun y => y != f.name && (reach [] [y]).contains f.name
    done ++ [if ring then { f with skip := some "mutual recursion" } else f]
  for f in fs do done := visit [] done f
  return done

/-! ## Translation and checking -/

inductive Verdict
  | ok | no (why : String) | out (why : String)
  deriving Repr, DecidableEq

structure Report where
  name : String
  tys  : List Ty
  v    : Verdict

section
variable [Decls] [RDecls] [SDecls]

/-- The body with `lam` for the parameters `ps`. -/
def fnBody (E : Env) (sc : Scope g) (b : Ex) (w : Typ) : List (String × Typ) → M (R g)
  | [] => tail E sc b w
  | (x, a) :: ps => do
    let a ← a.toTy E
    let ⟨t, b⟩ ← fnBody E (bindName x a sc) b w ps
    return ⟨.fn a t, .lam b⟩

def sigParams (E : Env) (f : Fn) : M (List (String × Typ)) :=
  (f.ps.getD []).mapM fun (x, t) => do
    let some t := t | out s!"the parameter {x} has no type"
    return (x, ← t.expand E)

/-- The signature, if it is written out. -/
def Fn.sig (E : Env) (sc : Scope g) (f : Fn) : M (Option (RS g)) := do
  let ps ← sigParams E f
  match f.ret with
  | some r => some <$> sigRef E sc ps (← r.expand E)
  | none => return none

/-- Translate `f`. -/
def Fn.elab (E : Env) (sc : Scope g) (f : Fn) (tys : List Ty) (b : Ex) : M (R g × Option (RS g)) := do
  let ps ← sigParams E f
  let s ← f.sig E sc
  let w : Typ ← match f.ret with
    | some r => Typ.bare <$> r.expand E
    | none => pure (.var "_")
  let self := f.uses.contains f.name
  if self && f.ret.isNone then out "recursion without a result type"
  match self, ps, s with
  | true, (x, a) :: ps, some ⟨t, r⟩ =>
    let a ← a.toTy E
    let u := match t with | .fn _ u => u | t => t
    let sc' : Scope (.fn a u :: g) :=
      { name := f.name, glob := true, tys, ty := .fn a u, v := .here } :: sc.ren Ren.wk
    let ⟨_, b⟩ ← fnBody E (bindName x a sc') b w ps
    let b ← cast E u b
    let e ← cast E t (.recfn b : A g (.fn a u))
    return (⟨t, e⟩, some ⟨t, r⟩)
  | true, _, _ => bad' s!"{f.name} uses itself"
  | false, _, some ⟨t, r⟩ =>
    let ⟨_, e⟩ ← fnBody E sc b w ps
    return (⟨t, ← cast E t e⟩, some ⟨t, r⟩)
  | false, _, none =>
    -- The conditions on the parameters apply even if the result has no type.
    let ⟨t, e⟩ ← fnBody E sc b w ps
    if f.ps.isNone then return (⟨t, syn e⟩, none)
    let ⟨t', r⟩ ← sigRef E sc ps (ofTy E t |> result ps.length)
    return (⟨t', ← cast E t' e⟩, some ⟨t', r⟩)
where
  result : Nat → Typ → Typ
    | n + 1, .fn _ b => result n b
    | _, t => t

structure Acc (g : Ctx) where
  ty : Ty
  v  : Var g ty
  r  : S g ty

/-- Everything that is declared, as a pair. -/
def gather : List (Acc g) → (t : Ty) × A g t × S g t
  | [] => ⟨.unit, .unit, .top⟩
  | a :: as => let ⟨t, e, r⟩ := gather as; ⟨.prod a.ty t, .pair (.var a.v) e, .prod a.r r.wk⟩

structure Item where
  fn   : Fn
  tys  : List Ty

/-- The result of a round. `whole` is missing if any part is missing. -/
structure Result (g : Ctx) where
  reports : List Report
  whole   : Option ((t : Ty) × A g t × S g t)

instance : Inhabited (Except Need (Result g)) := ⟨.ok ⟨[], none⟩⟩

def budget : Nat := 400

/-- Go through `items` in order. `F` is what is known about the earlier ones. Throws only `need`. -/
partial def go (E : Env) (sc : Scope g) (Γ : SCtx g) (F : Pr g) (acc : List (Acc g)) :
    List Item → Except Need (Result g)
  | [] => .ok ⟨[], some (gather acc.reverse)⟩
  | ⟨f, tys⟩ :: rest => do
    let E' := { E with tv := f.tvs.zip (tys.map (ofTy E)) }
    -- If `v == the body` cannot be shown, only the written signature applies.
    let f ← if !f.exact then pure f else
      match f.body.map fun b => (f.exactly.elab E' sc tys b).run' budget with
      | some (.error (.need n)) => throw n
      | some (.ok (⟨t, e⟩, some ⟨u, r⟩)) =>
        pure (if h : u = t then (if (run e Γ F (some (h ▸ r))).isSome then f.exactly else f) else f)
      | _ => pure f
    let dead (v : Verdict) : Except Need (Result g) := do
      let r ← go { E with dead := (f.name, tys) :: E.dead } sc Γ F acc rest
      return ⟨⟨f.name, tys, v⟩ :: r.reports, none⟩
    let entry (t : Ty) (r : S g t) : Scope (t :: g) × SCtx (t :: g) × Pr (t :: g) × List (Acc (t :: g)) :=
      ({ name := f.name, glob := true, tys, ty := t, v := .here } :: sc.ren Ren.wk, Γ.cons r, factCons r F,
        ⟨t, .here, r.wk⟩ :: acc.map fun a => ⟨a.ty, .there a.v, a.r.wk⟩)
    /- Trust the signature although the body was not accepted, so that the rest can be checked. -/
    let assume (v : Verdict) : Except Need (Result g) := do
      match (f.sig E' sc).run' budget with
      | .ok (some ⟨t, r⟩) =>
        let (sc, Γ, F, acc) := entry t r
        let r ← go E sc Γ F acc rest
        return ⟨⟨f.name, tys, v⟩ :: r.reports, none⟩
      | .error (.need n) => throw n
      | _ => dead v
    match f.skip, f.body with
    | some w, _ => assume (.out w)
    | none, none =>
      match (f.sig E' sc).run' budget with
      | .ok (some ⟨t, r⟩) =>
        let (sc, Γ, F, _) := entry t r
        let res ← go E sc Γ F (acc.map fun a => ⟨a.ty, .there a.v, a.r.wk⟩) rest
        return ⟨res.reports, res.whole.map fun ⟨u, e, s⟩ => ⟨.fn t u, .lam e, .fn r s⟩⟩
      | .error (.need n) => throw n
      | _ => dead (.out "built-in function")
    | none, some b =>
      let first := (f.elab E' sc tys b).run' budget
      let second : Except Fail (R g × Option (RS g)) := match first with
        | .error (.unk w) => match (f.elab { E' with guess := true } sc tys b).run' budget with
          | .error (.bad _) => .error (.unk w)
          | r => r
        | r => r
      match second with
      | .error (.need n) => throw n
      | .error (.out w) => assume (.out w)
      | .error (.unk w) => assume (.out s!"{w} cannot be determined")
      | .error (.bad w) => assume (.no w)
      | .ok (⟨t, e⟩, s) =>
        let goal : Option (S g t) := match s with
          | some ⟨u, r⟩ => if h : u = t then some (h ▸ r) else none
          | none => none
        match run e Γ F goal with
        | none => assume (.no "a condition cannot be shown")
        | some r =>
          let r := goal.getD r
          let (sc, Γ, F, acc) := entry t r
          -- Now the type of a `let` is known.
          let E := if f.ps.isNone && f.ret.isNone && f.tvs.isEmpty
            then { E with sigs := (f.name, ⟨[], ofTy E t⟩) :: E.sigs } else E
          let res ← go E sc Γ F acc rest
          let e := if goal.isSome then .ann e r else e
          let whole := do
            let ⟨u, b, s⟩ ← res.whole
            let s ← s.low
            some ⟨u, .letE e b, s⟩
          return ⟨⟨f.name, tys, .ok⟩ :: res.reports, whole⟩

end

/-- The contents of copy `d`. -/
def bodyAt (E : Env) (d : Nat) : Except Need (Ty ⊕ String) :=
  if (E.keys[d]?.bind fun (c, _) => E.datas.lookup c).all (·.2.isEmpty) then .ok (.inl .unit) else
  match (consOf E d).run' budget with
  | .ok cs => .ok (.inl (bodyOf (cs.map (·.2))))
  | .error (.need n) => .error n
  | .error (.out w) | .error (.bad w) | .error (.unk w) => .ok (.inr w)

/-- Compute the measures. A measure that cannot be used gets `err`, and then everything is redone. -/
def dats (bodies : Array Ty) : Nat → Env → Except Need (Env × Dats)
  | 0, E => .ok (E, { bodies })
  | n + 1, E => do
    let ds := (List.range bodies.size).filter fun d => !(measOf E d).isEmpty && (E.broken.lookup d).isNone
    let redo (bad : List (String × Fail)) := dats bodies n { E with
      meas := E.meas.map fun m => match bad.lookup m.name with
        | some w => { m with err := some w }
        | none => m }
    let ask {α : Type} (x : M α) : Except Need (Except Fail α) := match x.run' budget with
      | .error (.need n) => .error n
      | r => .ok r
    let consAt (d : Nat) : Except Need (List (String × List Ty)) :=
      return match ← ask (consOf E d) with | .ok cs => cs | .error _ => []
    -- One measure at a time, so that the error ends up in the right place.
    let mut bad := []
    let mut says : Array (P Nat) := .replicate bodies.size .tt
    let mut parts : List (Nat × String × P Nat) := []
    let mut trees : Array ((t : Ty) × MD [] t) := .replicate bodies.size ⟨.unit, .leaf []⟩
    let mut sizes : Array Nat := .replicate bodies.size 0
    for d in ds do
      let cs ← consAt d
      let ms := measOf E d
      for (m, i) in ms.zipIdx do
        if let .error w ← ask (treeOf E cs [m]) then bad := (m.name, w) :: bad
        match ← ask (saysOf E d i m) with
        | .error w => bad := (m.name, w) :: bad
        | .ok ps => parts := parts ++ ps.map fun p => (d, m.name, p)
      match ← ask (treeOf E cs ms) with
      | .ok t => trees := trees.setIfInBounds d ⟨_, t⟩; sizes := sizes.setIfInBounds d ms.length
      | .error w => if bad.isEmpty then bad := ms.map fun m => (m.name, w)
    if !bad.isEmpty then return ← redo bad.reverse
    for (d, _, p) in parts do
      says := says.modify d fun q => match q with | .tt => p | q => .and q p
    let D : Dats := { bodies, trees, sizes, says }
    let broken := parts.filter fun (d, _, p) => !(D.tree d).all D.said p
    if broken.isEmpty then return (E, D)
    redo (broken.map fun (_, m, _) => (m, .bad "what is promised about the answer cannot be shown"))

structure Verdicts where
  reports : List Report
  /-- The verdicts on the measures. -/
  meas    : List Report := []
  /-- Declarations that are read but not translated. -/
  skipped : List String := []
  env     : Env
  /-- The verdict on the whole program, if all parts are there. -/
  whole   : Option Bool
  /-- The accepted program, and the built-in functions it takes as arguments. -/
  prog    : Option ((D : Dats) × (t : Ty) × AOf D t) := none
  given   : List String := []

def mono (E : Env) (tvs : List String) : Except Need (List Ty) :=
  tvs.mapM fun x => match (key E ("'" ++ x) []).run' budget with
    | .ok t => .ok t
    | .error (.need n) => .error n
    | _ => .ok .unit

/-- Check everything with the datatypes `D`. The last verdict is the one that `program_safe`
is about. -/
def goAll (D : Dats) (E : Env) (items : List Item) :
    Except Need (List Report × Option (Bool × (t : Ty) × AOf D t)) :=
  letI := declsOf D; letI := rdeclsOf D; letI := sdeclsOf D
  (go E ([] : Scope []) SCtx.nil .tt [] items).map fun r =>
    (r.reports, r.whole.map fun ⟨t, e, s⟩ => (checkOf D e s, ⟨t, e⟩))

def round (E : Env) (fs : List Fn) (insts : List (String × List Ty)) : Except Need Verdicts := do
  let bs ← (List.range E.keys.size).mapM (bodyAt E)
  let broken := bs.zipIdx.filterMap fun (b, d) => match b with
    | .inr w => some (d, w)
    | .inl _ => none
  -- A type that contains a broken one is also broken.
  let E := { E with broken }
  -- Each measure is checked on its own datatype, even if nothing uses it.
  let meas ← E.meas.mapM fun m => do
    if m.err.isSome || m.name.startsWith "#" then return m
    let ts ← mono E m.tvs
    match (({ E with tv := m.tvs.zip (ts.map (ofTy E)) } |> fun E => do
        (← (m.ty.sub E.tv).expand E).toTy E) : M Ty).run' budget with
    | .ok (.data d) => return { m with err := (E.broken.lookup d).map .out }
    | .ok _ => return { m with err := some (.bad "the parameter is not a datatype") }
    | .error (.need n) => throw n
    | .error w => return { m with err := some w }
  let E := { E with meas }
  let bodies := (bs.map fun b => match b with | .inl t => t | .inr _ => .unit).toArray
  let (E, D) ← dats bodies (E.meas.length + 1) E
  let items ← fs.mapM fun f => do
    let own ← if f.body.isSome then (fun x => [x]) <$> mono E f.tvs else .ok []
    return (own ++ (insts.filter (·.1 == f.name)).map (·.2)).eraseDups.map fun ts => Item.mk f ts
  let (rs, w) ← goAll D E items.flatten
  return {
    reports := rs, env := E
    meas := (E.meas.filter fun m => !m.name.startsWith "#").map fun m => ⟨m.name, [], match m.err with
      | none => .ok
      | some (.bad w) => .no w
      | some (.out w) | some (.unk w) => .out w
      | some (.need _) => .out "a type"⟩
    whole := if E.meas.all (·.err.isNone) then w.map (·.1) else none
    prog := w.bind fun (ok, p) => if ok && E.meas.all (·.err.isNone) then some ⟨D, p⟩ else none
    given := (items.flatten.filter (·.fn.body.isNone)).map (·.fn.name) }

/-- Add what is missing until nothing is missing. -/
def rounds (fs : List Fn) : Nat → Env → List (String × List Ty) → Except String Verdicts
  | 0, _, _ => .error "too many copies"
  | n + 1, E, insts => match round E fs insts with
    | .ok v => .ok v
    | .error (.data c as) => rounds fs n { E with keys := E.keys.push (c, as) } insts
    | .error (.fn f as) =>
      if insts.contains (f, as) then .error s!"{f} is missing" else rounds fs n E (insts ++ [(f, as)])

def dups (xs : List String) : List String := (xs.filter fun x => xs.count x > 1).eraseDups

/-- A measure by Lark's rules: a `match` on the first parameter with exactly one branch per
constructor. The recursion is checked when the branches are computed. -/
def mkMeas (E : Env) (taken : List String) (m : String) (ps : List (String × Option Typ)) (r : Typ)
    (e : Ex) : Meas :=
  match (go.run' budget) with
  | .ok m => m
  | .error w => { name := m, par := "", tvs := [], ty := .unit, err := some w }
where
  answer : Typ → Option (Bool × List (String × Ex))
    | .con "Int" [] => some (false, [])
    | .con "Bool" [] => some (true, [])
    | .refine v t p => (answer t).map fun (b, ps) => (b, ps ++ [(v, p)])
    | _ => none
  go : M Meas := do
    if taken.contains m then bad' s!"{m} already exists"
    let (x, some t) :: more := ps | bad' "the parameter must have a type"
    let .con c as ← t.expand E | bad' s!"{t.dump} is not a datatype of the program"
    let some (_, cs) := if m.startsWith "#" then none else E.datas.lookup c
      | bad' s!"{t.dump} is not a datatype of the program"
    if !more.isEmpty then out "several parameters"
    let some (bool, says) := answer (← r.expand E) | bad' "the answer must be Int or Bool"
    let .matchE (.var y) arms := e | bad' "the body must be a match on the parameter"
    unless y == x do bad' "the body must be a match on the parameter"
    let arms ← arms.mapM fun
      | (.con k ps, b) => do
        let some ts := cs.lookup k | bad' s!"{k} is not a constructor of {c}"
        unless ps.length == ts.length do bad' s!"{k} has {ts.length} fields, not {ps.length}"
        let xs ← ps.mapM fun
          | .var x => return x
          | .wild => return "_"
          | _ => bad' "a field must be just a name"
        return (k, xs, b)
      | _ => bad' "each branch must have a constructor"
    let ks := arms.map (·.1)
    if let some (k, _) := cs.find? fun (k, _) => ks.count k != 1 then
      bad' s!"{k} must have exactly one branch"
    let ty := Typ.con c (as.map Typ.bare)
    return { name := m, par := x, tvs := ty.vars.eraseDups, ty, bool, says, arms }

/-- Add what is reached from `xs`. -/
def close (next : String → List String) : Nat → List String → List String
  | 0, xs => xs
  | n + 1, xs =>
    let ys := (xs ++ xs.flatMap next).eraseDups
    if ys.length == xs.length then xs else close next n ys

def judge (ds : List Decl) : Except String Verdicts := do
  let own := ds.filterMap fun
    | .fn f b ps r e => some (mkFn f b ps r (some e))
    | .letD x t e => some { name := x, ps := none, ret := t, body := some e, tvs := (t.map Typ.vars).getD [] }
    | _ => none
  if let x :: _ := dups (own.map (·.name)) then throw s!"{x} is declared twice"
  let datas := ds.filterMap fun | .data c ps cs => some (c, ps, cs) | _ => none
  let types := datas.map (·.1) ++ ds.flatMap fun
    | .alias c _ _ => [c]
    | .other _ ns => ns
    | _ => []
  let imports := ds.any fun | .other w _ => w.startsWith "import" | _ => false
  let std := (← parse builtinData).filterMap fun
    | .data c ps cs => if types.contains c || (cs.any fun (k, _) => datas.any fun (_, _, ks) => ks.any (·.1 == k))
        then none else some (c, ps, cs)
    | _ => none
  let hasResult := std.any (·.1 == "Result")
  let sigDecls : List Decl := (← parse builtins) ++ (← if hasResult then parse resultBuiltins else pure [])
  let builtin ← sigDecls.mapM fun
    | .fn f _ ps r _ => return mkFn f false ps r none
    | _ => throw "builtins"
  let ops : List Fn := opSigs.map fun (o, s) => { mkFn o false (args s.ty) (some (res s.ty)) none with tvs := s.tvs }
  let others := ds.flatMap fun
    | .other w ns => ns.map fun n => (n, s!"{n} ({w})")
    | _ => []
  let defined := own.map (·.name) ++ others.map (·.1)
  let builtin := builtin.filter fun f => !defined.contains f.name
  -- The conditions in the measures and the aliases may be behind any condition.
  let common := ds.flatMap fun
    | .alias _ _ t => t.conds
    | .measure _ _ r _ => r.conds
    | _ => []
  let body (x : String) := (own.find? (·.name == x)).bind (·.body)
  let reach := close (fun x => match own.find? (·.name == x) with | some f => f.uses | none => []) own.length
  let shared := (common ++ ds.filterMap fun | .measure _ _ _ b => some b | _ => none).flatMap (Ex.free [])
  -- A function in a condition may not be recursive.
  let flat := own.filter fun f => f.body.isSome && f.skip.isNone && !(reach f.uses).contains f.name
  let inside := reach (shared ++ own.flatMap Fn.names).eraseDups
  let strong := (flat.filter fun f => inside.contains f.name).map (·.name)
  let own := (order (fun f => reach (shared ++ f.names).eraseDups) own).map fun f =>
    { f with exact := strong.contains f.name }
  let fs := builtin ++ ops ++ own
  let vars := (own.flatMap (·.tvs) ++ ds.flatMap fun
    | .measure _ ps r _ => ps.flatMap (fun p => (p.2.map Typ.vars).getD []) ++ r.vars
    | _ => []).eraseDups
  let E : Env := {
    aliases := ds.filterMap fun | .alias c ps t => some (c, ps, t) | _ => none
    datas := datas ++ std ++
      vars.map fun x => ("'" ++ x, [], [])
    keys := #[]
    imports
    strs := (strFns.map (·.1)).filter (!defined.contains ·)
    others := others ++ (if hasResult then [] else otherBuiltins).filter fun (f, _) => !defined.contains f }
  -- The type of a function without a result type is unknown to its caller, as is that of a `let`.
  let sigs := fs.filterMap fun f => do
    let ps ← (f.ps.getD []).mapM fun (_, t) => t
    let r := f.ret.getD (.var "_")
    let t := ps.foldr (fun a b => .fn a b) r
    match (t.expand E).run' budget with
    | .ok t => some (f.name, ⟨f.tvs, t.bare⟩)
    | .error _ => some (f.name, ⟨f.tvs, t.bare⟩)
  let E := { E with sigs, strong }
  let consts := flat.filterMap fun f => if f.ps.isNone then f.body.map (f.name, ·) else none
  let defs := flat.filterMap fun f => do
    let ps ← (← f.ps).mapM fun (x, t) => t.map (x, ·)
    let b ← f.body
    let bare (t : Typ) := match (t.expand E).run' budget with | .ok t => t.bare | .error _ => t.bare
    return (f.name, { ps := ps.map fun (x, t) => (x, bare t), ret := bare (← f.ret), body := b : Def })
  let meas := ds.filterMap fun
    | .measure m ps r b => some (mkMeas E (fs.map (·.name) ++ E.strs ++ (strFns.map (·.1)) ++
        (ds.filterMap fun | .measure k .. => some k | _ => none).erase m) m ps r b)
    | _ => none
  -- A `match` in a condition needs to know which constructor a value has.
  let conds := common ++ own.flatMap (fun f => (((f.ps.getD []).filterMap (·.2) ++ f.ret.toList).flatMap Typ.conds) ++
    (f.body.map Ex.conds).getD []) ++ strong.filterMap body
  let ks := (conds ++ meas.flatMap fun m => m.arms.map (·.2.2)).flatMap Ex.cases
  let tags := E.datas.filterMap fun (c, ps, cs) =>
    if cs.any fun (k, _) => ks.contains k then
      some { name := "#" ++ c, par := "", tvs := ps, ty := .con c (ps.map .var)
             arms := cs.zipIdx.map fun ((k, _), i) => (k, [], .int i) : Meas }
    else none
  let E := { E with defs, consts, meas := meas ++ tags }
  -- `impl Copy for T = {}` has no code to check.
  let skipped := ds.filterMap fun
    | .other w ns => if w.startsWith "impl" && ns.isEmpty then none else some w
    | _ => none
  let v ← rounds fs 400 E []
  return { v with skipped, whole := if skipped.isEmpty then v.whole else none,
                    prog := if skipped.isEmpty then v.prog else none }
where
  args : Typ → List (String × Option Typ)
    | .fn a b => ("_", some a) :: args b
    | _ => []
  res : Typ → Typ
    | .fn _ b => res b
    | t => t

end LarkCheck
