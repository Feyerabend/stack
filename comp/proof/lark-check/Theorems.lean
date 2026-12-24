import Proof.Theorems
import Program

/-!
# Theorems about a program

A theorem in a Lark file is turned into a function of its own, which takes a truth value first:
`true` gives the left side and `false` the right side. A condition in front becomes an `if`
on the left side, with the right side as the other answer. Expressions in the proof
become functions of the names they use. All of them are translated and checked together with the
program, and the steps are then checked by `checkThms`, which is proved.

What is here is not proved. If a theorem is read wrongly, it is another theorem that is shown.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

/-- An accepted theorem is true when the program runs: for all arguments the two sides
compute to the same value. The built-in functions may be any values. -/
theorem theorems_true (D : Dats) (e : AOf D t) (names : List String) (Ts : List Thm)
    (h : letI := declsOf D; checkThms e names Ts = .ok ()) :
    letI := declsOf D; Runs (fun vs => ∀ T ∈ Ts, T.True vs) e .id [] :=
  letI := declsOf D; checkThms_ok h

/-- info: 'LarkCheck.theorems_true' depends on axioms: [propext, Classical.choice, Quot.sound] -/
#guard_msgs in #print axioms theorems_true

/-! ## Printing the sides -/

section
variable [Decls]

def index : Var g t → Nat
  | .here => 0
  | .there v => index v + 1

/-- `e` in Lark's notation. `ns` is the names of the variables. -/
partial def showK (E : Env) (ns : List String) : {g : Ctx} → {t : Ty} → Checker.K g t → String
  | _, _, .int n => toString n
  | _, _, .bool b => toString b
  | _, _, .unit => "()"
  | _, _, .var v => ns.getD (index v) "_"
  | _, _, .app f x => call f [showK E ns x]
  | _, _, .letE e b => s!"(let x = {showK E ns e} in {showK E ("x" :: ns) b})"
  | _, _, .ite c a b => s!"(if {showK E ns c} then {showK E ns a} else {showK E ns b})"
  | _, _, .arith o a b =>
    let o := match o with | .add => "+" | .sub => "-" | .mul => "*" | .div => "/"
    s!"({showK E ns a} {o} {showK E ns b})"
  | _, _, .cmp o a b =>
    let o := match o with | .lt => "<" | .le => "<=" | .eq => "=="
    s!"({showK E ns a} {o} {showK E ns b})"
  | _, _, .pair a b => s!"({showK E ns a}, {showK E ns b})"
  | _, _, .inl a => s!"inl({showK E ns a})"
  | _, _, .inr a => s!"inr({showK E ns a})"
  | _, _, .con (d := d) e => match (consOf E d).run' budget with
    | .ok cs => sum cs e
    | .error _ => s!"con({showK E ns e})"
  | _, _, .split _ _ e _ | _, _, .case _ _ e _ _ | _, _, .open _ e _ =>
    s!"(match {inner e} with .. end)"
where
  /-- What is examined, without the inner steps of the translation. -/
  inner : {g : Ctx} → {t : Ty} → Checker.K g t → String
    | _, _, .split _ _ e _ | _, _, .case _ _ e _ _ | _, _, .open _ e _ => inner e
    | _, _, e => showK E ns e
  call : {g : Ctx} → {t : Ty} → Checker.K g t → List String → String
    | _, _, .app f x, as => call f (showK E ns x :: as)
    | _, _, f, as => s!"{showK E ns f}({", ".intercalate as})"
  sum : List (String × List Ty) → {g : Ctx} → {t : Ty} → Checker.K g t → String
    | [(c, ts)], _, _, e => con c ts e
    | (c, ts) :: _, _, _, .inl e => con c ts e
    | _ :: cs, _, _, .inr e => sum cs e
    | _, _, _, e => s!"con({showK E ns e})"
  con (c : String) (ts : List Ty) {g : Ctx} {t : Ty} (e : Checker.K g t) : String :=
    if ts.isEmpty then c else s!"{c}({", ".intercalate (parts ts e)})"
  parts : List Ty → {g : Ctx} → {t : Ty} → Checker.K g t → List String
    | _ :: t :: ts, _, _, .pair a b => showK E ns a :: parts (t :: ts) b
    | _, _, _, e => [showK E ns e]

end

/-! ## Types -/

def runM (x : M α) : Except String α := match x.run' budget with
  | .ok a => .ok a
  | .error (.out w) | .error (.bad w) => .error w
  | .error (.unk w) => .error s!"{w} cannot be determined"
  | .error (.need _) => .error "a type is missing"

/-- The type without conditions and abbreviations. -/
def plainT (E : Env) (t : Typ) : Except String Typ := return (← runM (t.expand E)).bare

/-- The type of `e`, as far as it can be seen from the names in it. -/
partial def typeOf (E : Env) (ls : List (String × Typ)) : Ex → Option Typ
  | .int _ => some (.con "Int" [])
  | .flt _ => some (.con "Float" [])
  | .str _ => some (.con "String" [])
  | .bool _ | .not _ => some (.con "Bool" [])
  | .unit => some .unit
  | .var x => match ls.lookup x with
    | some t => some t
    | none => (E.sigs.lookup x).map fun s => solve s.tvs [] s.ty
  | .con c => con c []
  | .app (.con c) as => con c as
  | .app (.var f) as => do
    if let some t := ls.lookup f then return ← apply [] t as []
    let s ← E.sigs.lookup f
    apply s.tvs s.ty as []
  | .app .. | .lam .. => none
  | .letE x _ e b => do typeOf E ((x, ← typeOf E ls e) :: ls) b
  | .ite _ a b => match typeOf E ls a, typeOf E ls b with
    | some a, some b => a.meet b
    | a, b => a <|> b
  | .matchE .. => none
  | .bin o a b => if isCmp o || o matches .and | .or then some (.con "Bool" [])
    else typeOf E ls a <|> typeOf E ls b
  | .neg a => typeOf E ls a
  | .tup es => return .tup (← es.mapM (typeOf E ls))
where
  fitArg (tvs : List String) (t : Typ) (a : Ex) (s : List (String × Typ)) :=
    match typeOf E ls a with
    | some u => fit tvs t u s
    | none => some s
  apply (tvs : List String) : Typ → List Ex → List (String × Typ) → Option Typ
    | t, [], s => some (solve tvs s t)
    | .fn a t, x :: xs, s => do apply tvs t xs (← fitArg tvs a x s)
    | _, _, _ => none
  con (c : String) (as : List Ex) : Option Typ := do
    let (d, ps, cs) ← E.datas.find? fun (_, _, cs) => cs.any (·.1 == c)
    let ts ← cs.lookup c
    let s ← (ts.zip as).foldlM (fun s (t, a) => fitArg ps t a s) []
    return solve ps s (.con d (ps.map .var))

/-! ## From steps to `Prf` -/

def Raw.nums (f : Nat → Nat) : Raw → Raw
  | .loc i => .loc i
  | .glob n => .glob (f n)
  | .unit => .unit
  | .app g x => .app (nums f g) (nums f x)

def Prf.nums (f : Nat → Nat) : Prf → Prf
  | .compute p => .compute p
  | .arith p => .arith p
  | .use pos n xs back p => .use pos (f n) (xs.map (Raw.nums f)) back (nums f p)
  | .one pos e ns p => .one pos (Raw.nums f e) ns (nums f p)
  | .two pos e n n' p q => .two pos (Raw.nums f e) n n' (nums f p) (nums f q)

/-- A name in a proof. `at` is how many variables there were before it. -/
structure Local where
  name : String
  ty   : Typ
  «at» : Nat

/-- A step: its line, what it says, and its theorem. -/
structure Step' where
  line : Nat
  what : String
  thm  : Nat
  deriving Inhabited

/-- What the theorems need. Functions are referred to by their position in `fns`. -/
structure Gen where
  /-- The declaration, and the line and theorem it comes from. -/
  fns   : Array (Decl × Nat × Nat) := #[]
  steps : Array Step' := #[]
  /-- The theorems so far: name, function, types of the parameters. -/
  thms  : List (String × Nat × List Typ) := []

abbrev G := StateT Gen (Except String)

/-- Where in the file. -/
structure Place where
  env    : Env
  /-- The number of the theorem. -/
  thm    : Nat
  name   : String
  ps     : List String
  locals : List Local
  depth  : Nat

def Place.stop (_ : Place) (l : Nat) (what : String) : G α := throw s!"line {l}: {what}"

def Place.step (P : Place) (line : Nat) (what : String) : G Nat :=
  modifyGet fun s => (s.steps.size, { s with steps := s.steps.push ⟨line, what, P.thm⟩ })

def Place.types (P : Place) : List (String × Typ) := P.locals.map fun x => (x.name, x.ty)

def Place.push (P : Place) (n : Nat) : Place := { P with depth := P.depth + n }
def Place.bind (P : Place) (x : String) (t : Typ) (i : Nat) : Place :=
  if x == "_" then P else { P with locals := ⟨x, t, i⟩ :: P.locals }

def Place.loc (P : Place) (i : Nat) : Raw := .loc (P.depth - 1 - i)

/-- The expression as a `Raw`. If it is not a name it becomes a function. -/
def Place.raw (P : Place) (l : Nat) (e : Ex) (t : Option Typ) : G Raw := do
  if let .var x := e then
    if let some v := P.locals.find? (·.name == x) then return P.loc v.at
  let xs := (e.free []).eraseDups.filterMap fun x => P.locals.find? (·.name == x)
  let n := (← get).fns.size
  let f := s!"part {n}"
  let t := t <|> typeOf P.env P.types e
  let t := t.bind fun t => if t.hasVar then none else some t
  let d := .fn f false (xs.map fun x => (x.name, some x.ty)) t e
  modify fun s => { s with fns := s.fns.push (d, l, P.thm) }
  return if xs.isEmpty then .app (.glob n) .unit
    else xs.foldl (fun f x => .app f (P.loc x.at)) (.glob n)

/-- The arms by constructor, each with the names of its fields. -/
def armsFor (P : Place) (l : Nat) (cs : List (String × List Typ)) (as : List (Pat × Pf)) :
    G (List (List (String × Typ) × Pf)) := do
  for (p, _) in as do
    match p with
    | .con c ps => match cs.lookup c with
      | some ts => unless ts.length == ps.length do
          P.stop l s!"{c} has {ts.length} fields, not {ps.length}"
      | none => P.stop l s!"{c} does not belong here"
    | .wild => pure ()
    | _ => P.stop l "a case must begin with a constructor"
    unless (as.filter fun q => tag q.1 == tag p).length == 1 do P.stop l "a case occurs twice"
  cs.mapM fun (c, ts) => do
    match as.find? (tag ·.1 == some c) <|> as.find? (tag ·.1 == none) with
    | some (.con _ ps, pf) =>
      let xs ← ps.mapM fun
        | .var x => return x
        | .wild => return "_"
        | _ => P.stop l "a field must be just a name"
      return (xs.zip ts, pf)
    | some (_, pf) => return (ts.map (("_", ·)), pf)
    | none => P.stop l s!"the case {c} is missing"
where
  tag : Pat → Option String
    | .con c _ => some c
    | _ => none

/-- What a variable that holds these fields is called. -/
def fieldName : List (String × Typ) → String
  | [(x, _)] => x
  | _ => "_"

mutual
partial def Place.prf (P : Place) : Pf → G Prf
  | .compute l => return .compute (← P.step l "compute")
  | .arith l => return .arith (← P.step l "arith")
  | .rewrite l back t as p => do
    let some (_, n, ts) := (← get).thms.find? (·.1 == t)
      | P.stop l s!"rewrite {t}: there is no proved theorem {t} above"
    unless ts.length == as.length do
      P.stop l s!"rewrite {t}: {t} has {ts.length} parameters, not {as.length}"
    let pos ← P.step l s!"rewrite {if back then "<- " else ""}{t}"
    let xs ← (as.zip ts).mapM fun (a, t) => P.raw l a (some t)
    return .use pos n xs back (← P.prf p)
  | .induction l _ _ => P.stop l "induction must be the first step"
  | .cases l e as => P.split l "cases" e as

partial def Place.split (P : Place) (l : Nat) (what : String) (e : Ex) (as : List (Pat × Pf)) :
    G Prf := do
  let some t := typeOf P.env P.types e | P.stop l "the type of the expression cannot be determined"
  if t.hasVar then P.stop l "the type of the expression cannot be determined"
  let r ← P.raw l e (some t)
  let pos ← P.step l what
  match t with
  | .con "Bool" [] =>
    let arm (b : Bool) : G Prf := match as.find? (·.1 == .bool b) with
      | some (_, p) => P.prf p
      | none => P.stop l s!"the case {b} is missing"
    unless as.length == 2 do P.stop l "the cases must be true and false"
    return .two pos r "_" "_" (← arm true) (← arm false)
  | .tup [a, b] => match as with
    | [(.tup [x, y], p)] =>
      let name : Pat → G String
        | .var x => return x
        | .wild => return "_"
        | _ => P.stop l "a part must be just a name"
      let (x, y) := (← name x, ← name y)
      return .one pos r [x, y]
        (← (((P.push 2).bind x a P.depth).bind y b (P.depth + 1)).prf p)
    | _ => P.stop l "there must be one case, with a name for each part"
  | .con c ts =>
    let some (ps, cs) := P.env.datas.lookup c | P.stop l s!"there are no cases for {t.dump}"
    if cs.isEmpty || c.startsWith "'" then P.stop l s!"there are no cases for {t.dump}"
    let cs ← cs.mapM fun (k, us) => return (k, ← us.mapM fun u =>
      liftM (plainT P.env (u.sub (ps.zip ts))))
    let as ← armsFor P l cs as
    let n := match as with | [(xs, _)] => fieldName xs | _ => "_"
    return .one pos r [n] (← (P.push 1).sum pos P.depth as)
  | t => P.stop l s!"there are no cases for {t.dump}"

/-- The variable `i` holds one of the constructors. -/
partial def Place.sum (P : Place) (pos i : Nat) : List (List (String × Typ) × Pf) → G Prf
  | [] => throw "no constructors"
  | [(xs, p)] => P.fields pos i xs p
  | (xs, p) :: as => do
    let n := match as with | [(ys, _)] => fieldName ys | _ => "_"
    let Q := P.push 1
    return .two pos (P.loc i) (fieldName xs) n (← Q.fields pos P.depth xs p)
      (← Q.sum pos P.depth as)

/-- The variable `i` holds the fields `xs`. -/
partial def Place.fields (P : Place) (pos i : Nat) : List (String × Typ) → Pf → G Prf
  | [], p => return .one pos (P.loc i) [] (← P.prf p)
  | [(x, t)], p => (P.bind x t i).prf p
  | (x, t) :: xs, p => do
    return .one pos (P.loc i) [x, fieldName xs]
      (← ((P.push 2).bind x t P.depth).fields pos (P.depth + 1) xs p)
end

/-- Theorem number `i`. -/
def elabThm (E : Env) (i : Nat) (T : ThmD) : G Thm := do
  let P : Place := { env := E, thm := i, name := T.name, ps := T.ps.map (·.1), locals := [], depth := 0 }
  if ((← get).thms.any (·.1 == T.name)) then P.stop T.line "there is already a theorem with that name"
  if let x :: _ := dups P.ps then P.stop T.line s!"the parameter {x} occurs twice"
  let ps ← T.ps.mapM fun (x, t) => do
    let some t := t | P.stop T.line s!"the parameter {x} has no type"
    if t.hasVar then P.stop T.line s!"the type of {x} must be written out without type variables"
    return (x, t, ← plainT E t)
  let locals := ps.zipIdx.map fun ((x, _, t), i) => Local.mk x t i
  let P := { P with locals := locals.reverse, depth := ps.length }
  let t := match typeOf E P.types T.l, typeOf E P.types T.r with
    | some a, some b => a.meet b
    | a, b => a <|> b
  if t matches some (.fn ..) then P.stop T.line "the sides are functions"
  let t := t.bind fun t => if t.hasVar then none else some t
  let side := "the left side"
  let l := match T.cond with | some c => .ite c T.l T.r | none => T.l
  let n := (← get).fns.size
  modify fun s => { s with
    fns := s.fns.push (.fn s!"theorem {T.name}" false
      ((side, some (.con "Bool" [])) :: ps.map fun (x, t, _) => (x, some t)) t
      (.ite (.var side) l T.r), T.line, i) }
  let start ← P.step T.line "theorem"
  let me := (T.name, n, ps.map (·.2.2))
  let (ind, body) ← match T.pf with
    | .induction l x as => do
      let some k := P.ps.findIdx? (· == x) | P.stop l s!"induction: {x} is not a parameter"
      modify fun s => { s with thms := me :: s.thms }
      pure (some k, P.split l s!"induction {x}" (.var x) as)
    | p => pure (none, P.prf p)
  let prf ← match T.cond with
    | none => body
    | some c => do
      let r ← P.raw T.line c (some (.con "Bool" []))
      pure (.two start r "_" "_" (← body) (.compute start))
  if ind.isNone then modify fun s => { s with thms := me :: s.thms }
  return { num := n, pos := start, names := P.ps, ind, prf }

/-! ## Checking -/

/-- The result for a theorem: why it is not proved, or `none`. -/
abbrev Said := List (String × Option String)

section
variable [Decls]

/-- What is wrong, on several lines if there are two sides to show. -/
def message (E : Env) (steps : Array Step') (f : Checker.Fail) : String :=
  let s := steps.getD f.pos default
  let sides := match f.sides with
    | some ⟨_, _, l, r⟩ => s!"\n      {showK E f.names l}\n      {showK E f.names r}"
    | none => ""
  s!"line {s.line}: {s.what}: {f.what}{sides}"

end

/-- Check the theorems `ts` about the program `ds`, whose verdict is `v`. -/
partial def checkTheorems (ds : List Decl) (ts : List ThmD) (v : Verdicts) : Said :=
  if v.whole != some true then
    ts.map fun T => (T.name, some "the program is not accepted as a whole")
  else
    let bad := go []
    ts.zipIdx.map fun (T, i) => (T.name, bad.lookup i)
where
  /-- `bad` is the theorems that are not proved, with the reasons. The last round checks all the
  others together. -/
  go (bad : List (Nat × String)) : List (Nat × String) := Id.run do
    let mut bad := bad
    let mut gen : Gen := {}
    let mut Ts : List (Nat × Thm) := []
    for (T, i) in ts.zipIdx do
      if (bad.lookup i).isNone then
        match (elabThm v.env i T).run gen with
        | .ok (T, g) => gen := g; Ts := (i, T) :: Ts
        | .error e => bad := (i, e) :: bad
    if Ts.isEmpty then return bad
    let all (why : String) := bad ++ Ts.map fun (i, _) => (i, why)
    match judge (ds ++ gen.fns.toList.map (·.1)) with
    | .error e => return all e
    | .ok w =>
      let mut worse := bad
      for (d, l, i) in gen.fns do
        if (worse.lookup i).isNone then
          let why := w.reports.findSome? fun r =>
            if r.name == declName d then match r.v with
              | .ok => none
              | .no e | .out e => some e
            else none
          if let some e := why then worse := (i, s!"line {l}: {e}") :: worse
      if worse.length > bad.length then return go worse
      let names := w.reports.map (·.name)
      let nums := gen.fns.map fun (d, _) => (names.findIdx? (· == declName d)).getD names.length
      let num (n : Nat) := nums.getD n names.length
      let Ts' := Ts.reverse.map fun (_, T) => { T with num := num T.num, prf := Prf.nums num T.prf }
      match w.prog with
      | none => return all "the program is not accepted together with the theorems"
      | some ⟨D, _, e⟩ =>
        letI := declsOf D
        match checkThms e names Ts' with
        | .ok _ => return bad
        | .error f => match f.whole, gen.steps[f.pos]? with
          | false, some s => return go ((s.thm, message w.env gen.steps f) :: bad)
          | _, _ => return all f.what
  declName : Decl → String
    | .fn f .. => f
    | _ => ""

end LarkCheck
