import Proof.Measure
import Reader
import Patterns

/-!
# From Lark to the program of the checker

`Reader` gives a tree with names. Here it becomes a program in `A`, and its types become
refinements in `S`, so that `Checker.run` can check them.

* Datatypes and functions with type variables are turned into one copy for each choice of
types that is used. If a copy is needed that does not exist, `need` is thrown, and `Program`
starts over with it.
* The checker knows something only about expressions that are pure arithmetic. Other
integers therefore get a name with `letE` before they are used. That is why `oper` and
`condK` are written with continuations: they put their `letE`s around what the continuation
gives.
* `a / b` becomes a call of a function whose argument must be different from 0.
* A condition may use measures and the program's own functions. A measure is a number that
accompanies the value. A function of the program is replaced by its body, so it may not be
recursive.
* What requires more than the checker can express gives `out`, not `bad`.

The splitting of patterns is proved in `Patterns`; the rest of the translation is not.
`Checker.check_sound` applies to the program it gives.
-/

namespace LarkCheck
open Proof.Lark Proof.Lark.Checker

/-! ## The full refinement without conditions -/

section
variable [Decls]

/-- The type written out, without conditions on the numbers. Unlike against `S.top`, an
expression is checked in full against it, so that no conditions inside go unchecked. -/
def full : (t : Ty) → S g t
  | .int      => .int .tt
  | .bool     => .bool
  | .fn a b   => .fn (full a) (full b)
  | .prod a b => .prod (full a) (full b)
  | .sum a b  => .sum (full a) (full b)
  | .data _   => .data 0 fun _ => .lit 0
  | .str      => .str .tt
  | .float | .unit => .top

theorem full_sem (ρ ρ' : Nat → Int) : ∀ (t : Ty) {g : Ctx}, (full t : S g t).sem ρ = (full t).sem ρ'
  | .int, _ | .bool, _ | .data _, _ | .float, _ | .str, _ | .unit, _ => rfl
  | .fn a b, _ | .prod a b, _ | .sum a b, _ => by
    simp only [full, S.sem, full_sem ρ ρ' a, full_sem ρ ρ' b]

end

/-- The datatypes of a program: the types of their contents, the measures on them, and what
is claimed to hold for the measures of all values. The fields have no conditions. -/
structure Dats where
  bodies : Array Ty
  trees  : Array ((t : Ty) × MD [] t) := #[]
  /-- The number of measures on each type. -/
  sizes  : Array Nat := #[]
  says   : Array (P Nat) := #[]

namespace Dats

def body (D : Dats) (d : Nat) : Ty := D.bodies.getD d .unit

def tree (D : Dats) (d : Nat) : MD [] (D.body d) :=
  match D.trees[d]? with
  | some ⟨t, m⟩ => if h : t = D.body d then h ▸ m else .leaf []
  | none => .leaf []

def said (D : Dats) (d : Nat) : P Nat := D.says.getD d .tt

/-- What is claimed about the measures has been shown by induction. -/
def good (D : Dats) : Bool := (List.range D.says.size).all fun d => (D.tree d).all D.said (D.said d)

/-- What is known about the measures. If anything cannot be shown, nothing is known. -/
def inv (D : Dats) (d : Nat) : P Nat := if D.good then D.said d else .tt

theorem inv_all (D : Dats) (d : Nat) : D.inv d = .tt ∨ (D.tree d).all D.inv (D.inv d) = true := by
  by_cases h : D.good = true
  · have e : D.inv = D.said := by funext d; simp [inv, h]
    rw [e]
    by_cases hd : d < D.says.size
    · exact .inr (List.all_eq_true.1 h d (List.mem_range.2 hd))
    · left; simp [said, Array.getD, hd]
  · left; simp [inv, h]

end Dats

@[instance_reducible] def declsOf (D : Dats) : Decls where
  body := D.body
  pars _ _ := []
  meas d w := (D.tree d).eval .nil w

@[instance_reducible] def rdeclsOf (D : Dats) : @RDecls (declsOf D) :=
  letI := declsOf D
  { body := fun d _ => (full (Decls.body d)).sem fun _ => 0
    inv := fun d o => (D.inv d).ground.holds (fun _ => 0) o }

theorem soundOf (D : Dats) : @RDecls.Sound (declsOf D) (rdeclsOf D) :=
  letI := declsOf D; letI := rdeclsOf D
  { weak_ok := fun h => h.elim
    inv_ok := fun {d _} hx =>
      (MD.all_ok (t := .data d) D.tree (fun _ _ => rfl) D.inv_all (fun _ => 0) (.con hx)).1 }

@[instance_reducible] def sdeclsOf (D : Dats) : @SDecls (declsOf D) (rdeclsOf D) :=
  letI := declsOf D; letI := rdeclsOf D
  { body := fun d _ => full (Decls.body d)
    body_ok := fun ρ d _ => full_sem ρ _ (Decls.body d)
    size := fun d => D.sizes.getD d 0
    tree := fun d => (D.tree d).facts
    tree_ok := fun ρ d w => (D.tree d).facts_ok ρ .nil w
    inv := fun d => (D.inv d).ground
    inv_ok := fun h => Eq.mp (P.holds_ground ..) h }

/-! ## Types -/

/-- The type of a function, with the type variables `tvs`. -/
structure Sig where
  tvs : List String
  ty  : Typ
  deriving Inhabited

/-- A measure, or the number of a value's constructor (the name is then `#` and the type). -/
structure Meas where
  name : String
  /-- The parameter and its type, with the type variables `tvs`. -/
  par  : String
  tvs  : List String
  ty   : Typ
  /-- The answer is true or false, counted as 1 or 0. -/
  bool : Bool := false
  /-- Conditions on the answer, each with the name of it. -/
  says : List (String × Ex) := []
  /-- For each constructor: the names of the fields, and the answer. -/
  arms : List (String × List String × Ex) := []
  /-- Why the measure cannot be used. -/
  err  : Option Fail := none
  deriving Inhabited

/-- A function that may occur in conditions. -/
structure Def where
  ps   : List (String × Typ)
  ret  : Typ
  body : Ex
  deriving Inhabited

/-- The answer is true or false. -/
def Def.bool (d : Def) : Bool := d.ret matches .con "Bool" _ | .refine _ (.con "Bool" _) _

structure Env where
  aliases : List (String × List String × Typ)
  datas   : List (String × List String × List (String × List Typ))
  /-- The copies of the datatypes. The number is the position. -/
  keys    : Array (String × List Ty)
  /-- The copies whose contents cannot be expressed. -/
  broken  : List (Nat × String) := []
  sigs    : List (String × Sig) := []
  /-- Names of things that are not translated. -/
  others  : List (String × String) := []
  /-- The built-in string functions that the program does not replace with its own. -/
  strs    : List String := []
  /-- The program has an `import`, so an unknown name may exist in another file. -/
  imports : Bool := false
  /-- May guess the type of a parameter. -/
  guess   : Bool := false
  /-- Copies of functions that could not be translated. -/
  dead    : List (String × List Ty) := []
  /-- The type variables in the copy that is being translated. -/
  tv      : List (String × Typ) := []
  meas    : List Meas := []
  defs    : List (String × Def) := []
  /-- The values of `let`s at top level, which may occur in conditions. -/
  consts  : List (String × Ex) := []
  /-- Those of `defs` that are used in conditions. Their answers are known exactly. -/
  strong  : List String := []

def missingF (E : Env) (s : String) : Fail :=
  if E.imports then .out s!"{s} (import)" else .bad s!"{s} does not exist"

def missing (E : Env) (s : String) : M α := throw (missingF E s)

/-- Whether `c` is a constructor of a datatype. -/
def Env.owns (E : Env) (c : String) : Bool := E.datas.any fun (_, _, cs) => cs.any (·.1 == c)

def arity (ps : List α) (as : List β) (c : String) : M Unit :=
  unless ps.length == as.length do bad' s!"{c} has {ps.length} type parameters, not {as.length}"

mutual
/-- Replace type variables by types. -/
partial def Typ.sub (tv : List (String × Typ)) : Typ → Typ
  | .var x => (tv.lookup x).getD (.var x)
  | .con c as => .con c (as.map (Typ.sub tv))
  | .tup ts => .tup (ts.map (Typ.sub tv))
  | .fn a b => .fn (a.sub tv) (b.sub tv)
  | .refine v t p => .refine v (t.sub tv) p
  | .unit => .unit
end

def opaque' : List (String × Nat) := [("IO", 0)]
def prims : List (String × Ty) := [("Int", .int), ("Float", .float), ("Bool", .bool), ("String", .str)]

/-- Write out aliases, turn tuples into pairs, and see to it that the types exist. -/
partial def Typ.expand (E : Env) : Typ → M Typ
  | .con c as => do
    let as ← as.mapM (Typ.expand E)
    if (prims.lookup c).isSome then arity ([] : List Unit) as c; return .con c as
    if let some n := opaque'.lookup c then arity (List.replicate n ()) as c; return .con c as
    if let some (ps, t) := E.aliases.lookup c then
      arity ps as c
      return ← (t.sub (ps.zip as)).expand E
    if let some (ps, _) := E.datas.lookup c then
      arity ps as c
      if as.any refined then out s!"a condition inside {c}(..)"
      return .con c as
    if let some w := E.others.lookup c then out w
    if ["Array", "Ref", "Map", "Set"].contains c then out s!"the type {c}"
    missing E s!"the type {c}"
  | .tup ts => do
    let ts ← ts.mapM (Typ.expand E)
    return nest ts
  | .fn a b => return .fn (← a.expand E) (← b.expand E)
  | .refine v t p => return .refine v (← t.expand E) p
  | .var x => return (E.tv.lookup x).getD (.var x)
  | t => pure t
where
  nest : List Typ → Typ
    | [] => .unit
    | [t] => t
    | t :: ts => .tup [t, nest ts]
  refined : Typ → Bool
    | .refine .. => true
    | .con _ as | .tup as => as.any refined
    | .fn a b => refined a || refined b
    | _ => false

/-- Without conditions. -/
partial def Typ.bare : Typ → Typ
  | .refine _ t _ => t.bare
  | .con c as => .con c (as.map bare)
  | .tup ts => .tup (ts.map bare)
  | .fn a b => .fn a.bare b.bare
  | t => t

partial def Typ.hasVar : Typ → Bool
  | .var _ => true
  | .con _ as | .tup as => as.any hasVar
  | .fn a b => a.hasVar || b.hasVar
  | _ => false

def key (E : Env) (c : String) (as : List Ty) : M Ty := do
  match E.keys.findIdx? (· == (c, as)) with
  | some d => match E.broken.lookup d with
    | some w => out w
    | none => return .data d
  | none => throw (.need (.data c as))

/-- `t` must be written out and without conditions. -/
partial def Typ.toTy (E : Env) : Typ → M Ty
  | .con c as => do
    if let some t := prims.lookup c then return t
    key E c (← as.mapM (Typ.toTy E))
  | .var x => throw (.unk (if x == "_" then "a type" else s!"the type variable {x}"))
  | .unit => return .unit
  | .tup [a, b] => return .prod (← a.toTy E) (← b.toTy E)
  | .tup _ => bad' "tuple"
  | .fn a b => return .fn (← a.toTy E) (← b.toTy E)
  | .refine _ t _ => t.toTy E

partial def ofTy (E : Env) : Ty → Typ
  | .int => .con "Int" [] | .float => .con "Float" [] | .bool => .con "Bool" []
  | .str => .con "String" [] | .unit => .unit
  | .fn a b => .fn (ofTy E a) (ofTy E b)
  | .prod a b => .tup [ofTy E a, ofTy E b]
  | .sum a b => .con "Sum" [ofTy E a, ofTy E b]
  | .data d => match E.keys[d]? with
    | some (c, as) => .con c (as.map (ofTy E))
    | none => .con s!"data{d}" []

def tyName (E : Env) (t : Ty) : String := (ofTy E t).dump

/-- Put together two partly known types. -/
partial def Typ.meet : Typ → Typ → Option Typ
  | .var "_", t | t, .var "_" => some t
  | .var x, .var y => if x == y then some (.var x) else none
  | .con c as, .con d bs => if c == d && as.length == bs.length then
      (as.zip bs).mapM (fun (p : Typ × Typ) => p.1.meet p.2) |>.map (.con c) else none
  | .tup as, .tup bs => if as.length == bs.length then
      (as.zip bs).mapM (fun (p : Typ × Typ) => p.1.meet p.2) |>.map .tup else none
  | .fn a b, .fn c d => do return .fn (← a.meet c) (← b.meet d)
  | .unit, .unit => some .unit
  | _, _ => none

/-- Solve for the type variables `tvs` in `p` so that `p` becomes `t`. `t` may have unknown parts. -/
partial def fit (tvs : List String) : Typ → Typ → List (String × Typ) → Option (List (String × Typ))
  | _, .var "_", s => some s
  | .var x, t, s => if tvs.contains x then
      match s.lookup x with
      | some u => do return (x, ← u.meet t) :: s
      | none => some ((x, t) :: s)
    else match t with
      | .var y => if x == y then some s else none
      | _ => none
  | .con c as, .con d bs, s => if c == d && as.length == bs.length then list as bs s else none
  | .tup as, .tup bs, s => if as.length == bs.length then list as bs s else none
  | .fn a b, .fn c d, s => list [a, b] [c, d] s
  | .unit, .unit, s => some s
  | _, _, _ => none
where
  list : List Typ → List Typ → List (String × Typ) → Option (List (String × Typ))
    | a :: as, b :: bs, s => do list as bs (← fit tvs a b s)
    | _, _, s => some s

/-- Remaining `tvs` become unknown. -/
def solve (tvs : List String) (s : List (String × Typ)) (t : Typ) : Typ :=
  t.sub (tvs.map fun x => (x, (s.lookup x).getD (.var "_")))

/-- The measures on copy `d`. The number of the measure is its position. -/
def measOf (E : Env) (d : Nat) : List Meas :=
  match E.keys[d]? with
  | some (c, as) => E.meas.filter fun m =>
      m.err.isNone && (fit m.tvs m.ty (.con c (as.map (ofTy E))) []).isSome
  | none => []

/-! ## Names in the context -/

def bindName (x : String) (t : Ty) (sc : Scope g) : Scope (t :: g) :=
  let sc := sc.ren Ren.wk
  if x == "_" then sc else { name := x, ty := t, v := .here } :: sc

section
variable [Decls]

def A.ren : A g t → Ren g d → A d t
  | .litInt n, _ => .litInt n
  | .litFlt, _ => .litFlt
  | .litBool b, _ => .litBool b
  | .litStr s, _ => .litStr s
  | .unit, _ => .unit
  | .var v, ρ => .var (ρ _ v)
  | .lam b, ρ => .lam (A.ren b ρ.up)
  | .recfn b, ρ => .recfn (A.ren b ρ.up.up)
  | .app f x, ρ => .app (A.ren f ρ) (A.ren x ρ)
  | .letE e b, ρ => .letE (A.ren e ρ) (A.ren b ρ.up)
  | .ite c x y, ρ => .ite (A.ren c ρ) (A.ren x ρ) (A.ren y ρ)
  | .prim p x, ρ => .prim p (A.ren x ρ)
  | .arith o x y, ρ => .arith o (A.ren x ρ) (A.ren y ρ)
  | .cmp o x y, ρ => .cmp o (A.ren x ρ) (A.ren y ρ)
  | .pair x y, ρ => .pair (A.ren x ρ) (A.ren y ρ)
  | .inl x, ρ => .inl (A.ren x ρ)
  | .inr x, ρ => .inr (A.ren x ρ)
  | .con x, ρ => .con (A.ren x ρ)
  | .split e b, ρ => .split (A.ren e ρ) (A.ren b ρ.up.up)
  | .case e x y, ρ => .case (A.ren e ρ) (A.ren x ρ.up) (A.ren y ρ.up)
  | .open e b, ρ => .open (A.ren e ρ) (A.ren b ρ.up)
  | .ann e r, ρ => .ann (A.ren e ρ) (r.bind fun a => .var (ρ.pos a.1, a.2))
  | .at e i, ρ => .at (A.ren e ρ) (i.bind fun a => .var (ρ.pos a.1, a.2))

def asInt : {t : Ty} → A g t → Option (A g .int)
  | .int, x => some x
  | _, _ => none

def asStr : {t : Ty} → A g t → Option (A g .str)
  | .str, x => some x
  | _, _ => none

/-- The built-in string functions: the types of the parameters, written in Lark, and the body. -/
def strFns : List (String × List (String × Typ)) :=
  let S := Typ.con "String" []; let I := Typ.con "Int" []
  let v := Ex.var "v"; let n := Ex.app (.var "string_length") [.var "s"]
  let within (lo hi : Ex) : Typ := .refine "v" I (.bin .and (.bin .le lo v) hi)
  [("string_length", [("s", S)]),
   ("string_index", [("s", S), ("i", within (.int 0) (.bin .lt v n))]),
   ("string_slice", [("s", S), ("a", within (.int 0) (.bin .le v n)), ("b", within (.var "a") (.bin .le v n))]),
   ("char_to_string", [("n", I)])]

/-- The call of a built-in string function. Nothing is said about the answer of
`string_index`, as in Lark. -/
def strCall : String → List ((t : Ty) × A g t) → Option ((t : Ty) × A g t)
  | "string_length", [⟨.str, s⟩] => some ⟨.int, .prim .len s⟩
  | "string_index", [⟨.str, s⟩, ⟨.int, i⟩] => some ⟨.int, .ann (.prim .index (.pair s i)) (.int .tt)⟩
  | "string_slice", [⟨.str, s⟩, ⟨.int, a⟩, ⟨.int, b⟩] =>
    some ⟨.str, .prim .slice (.pair s (.pair a b))⟩
  | "char_to_string", [⟨.int, n⟩] => some ⟨.str, .prim .chr n⟩
  | _, _ => none

def cast (E : Env) (t : Ty) (e : A g s) : M (A g t) := castBy (tyName E) t e

/-! ## Conditions -/

/-- What a name in a condition stands for. -/
inductive CV (g : Ctx)
  | int  (t : ML (Atom g))
  | bool (p : Pr g)
  /-- A string of length `t`. -/
  | str  (t : T g)
  | data (d : Nat) (v : Pos g)
  /-- What cannot be used, and why. -/
  | no   (f : Fail)

instance : Inhabited (CV g) := ⟨.no default⟩

abbrev CS (g : Ctx) := List (String × CV g)

def Scope.cs (sc : Scope g) : CS g := sc.map fun
  | { name, ty := .int, v, .. } => (name, .int (.tm (.var (v.pos, 0))))
  | { name, ty := .str, v, .. } => (name, .str (.var (v.pos, 0)))
  | { name, ty := .data d, v, .. } => (name, .data d v.pos)
  | { name, .. } => (name, .no (.out s!"{name} in a condition is not an integer"))

/-- The names at top level. -/
def globs (sc : Scope g) : Scope g := sc.filter (·.glob)

/-- Compute with two numbers, each of which may depend on conditions. -/
def map2 (f : Tm V → Tm V → Option (Tm V)) : ML V → ML V → Option (ML V)
  | .tm s, .tm t => .tm <$> f s t
  | .tm s, .ite p x y => return .ite p (← map2 f (.tm s) x) (← map2 f (.tm s) y)
  | .ite p x y, z => return .ite p (← map2 f x z) (← map2 f y z)

/-- `f` of two such numbers. -/
def rel (f : Tm V → Tm V → P V) : ML V → ML V → P V
  | .tm s, .tm t => f s t
  | .tm s, .ite p x y => .or (.and p (rel f (.tm s) x)) (.and p.neg (rel f (.tm s) y))
  | .ite p x y, z => .or (.and p (rel f x z)) (.and p.neg (rel f y z))

def leaves : ML V → Nat
  | .tm _ => 1
  | .ite _ x y => leaves x + leaves y

def small (a b : ML V) : M Unit := do
  if leaves a * leaves b > 64 then out "too many cases in a condition"

/-- `f` is the built-in string function, not a name of the program. -/
def isStrFn (E : Env) (sc : Scope g) (f : String) : Bool :=
  E.strs.contains f && !sc.any (·.name == f)

def CV.asInt (what : Ex) : CV g → M (ML (Atom g))
  | .int t => return t
  | .no f => throw f
  | .bool _ => bad' s!"{what.dump} is not a number"
  | _ => out s!"{what.dump} in a condition is not an integer"

def CV.asBool (what : Ex) : CV g → M (Pr g)
  | .bool p => return p
  | .no f => throw f
  | _ => bad' s!"{what.dump} is not a condition"

def CV.ite (c : Pr g) : CV g → CV g → M (CV g)
  | .int x, .int y => return .int (.ite c x y)
  | .bool p, .bool q => return .bool (.or (.and c p) (.and c.neg q))
  | .no f, _ | _, .no f => throw f
  | _, _ => out "if in a condition"

/-- The value of an expression in a condition. `gl` is the names at top level. -/
partial def val (E : Env) (gl cs : CS g) : Ex → M (CV g)
  | .int n => return .int (.tm (.lit n))
  | .bool b => return .bool (if b then .tt else P.neg .tt)
  | .str s => return .str (.lit (bytes s).length)
  | .flt _ => return .no (.out "a float in a condition")
  | .var x => do
    if let some v := cs.lookup x then return v
    -- A constant at top level means its value, if that can be computed with.
    if let some b := E.consts.lookup x then
      spend
      let v ← lazy' (val E gl [] b)
      unless v matches .no _ do return v
    match gl.lookup x with
    | some v => return v
    | none => if (E.sigs.lookup x).isSome then out s!"{x} in a condition" else
      match E.others.lookup x with
      | some w => out w
      | none => missing E s!"{x} in a condition"
  | .neg e => do
    let some t := map2 (fun s t => some (.sub s t)) (.tm (.lit 0)) (← int e) | out "-"
    return .int t
  | .not e => return .bool (← bool e).neg
  | .bin .and a b => return .bool (.and (← bool a) (← bool b))
  | .bin .or a b => return .bool (.or (← bool a) (← bool b))
  | .bin .div _ _ => out "a quotient in a condition"
  | .bin .add a b => arith .add a b
  | .bin .sub a b => arith .sub a b
  | .bin .mul a b => arith .mul a b
  | .bin .eq a b => return .bool (← eq a b)
  | .bin .ne a b => return .bool (← eq a b).neg
  | .bin .lt a b => cmp .lt a b
  | .bin .le a b => cmp .le a b
  | .bin .gt a b => cmp .lt b a
  | .bin .ge a b => cmp .le b a
  | .ite c a b => do CV.ite (← bool c) (← val E gl cs a) (← val E gl cs b)
  | .letE x _ e b => do
    let v ← lazy e
    val E gl (if x == "_" then cs else (x, v) :: cs) b
  | .matchE e arms => do match ← val E gl cs e with
    | .data d v =>
      let some (c, _) := E.keys[d]? | bad' "datatype"
      let some i := (measOf E d).findIdx? (·.name == "#" ++ c) | out "match in a condition"
      let cons := ((E.datas.lookup c).getD ([], [])).2
      fall d v i cons (cons.map (·.1)) arms
    | .no f => throw f
    | _ => out "match in a condition"
  | .app (.var f) as => do
    let as := if as.isEmpty then [.unit] else as
    if (cs.lookup f).isSome then out s!"{f}(..) in a condition"
    if let some m := E.meas.find? (·.name == f) then
      if m.err.isSome then out s!"the measure {f} cannot be used"
      let [a] := as | bad' s!"{f} has one parameter"
      match ← val E gl cs a with
      | .data d v =>
        let some i := (measOf E d).findIdx? (·.name == f)
          | bad' s!"{f} is not a measure on {tyName E (.data d)}"
        let t : T g := .var (v, i)
        return if m.bool then .bool (.eq t (.lit 1)) else .int (.tm t)
      | .no f => throw f
      | _ => out s!"{f} of an expression in a condition"
    else if let some d := E.defs.lookup f then
      unless as.length == d.ps.length do bad' s!"{f} has {d.ps.length} parameters, not {as.length}"
      spend
      let vs ← as.mapM lazy
      val E gl ((d.ps.map (·.1)).zip vs) d.body
    else if f == "string_length" && E.strs.contains f then match as with
      | [a] => match ← val E gl cs a with
        | .str t => return .int (.tm t)
        | .no f => throw f
        | _ => bad' s!"{a.dump} in a condition is not a string"
      | _ => bad' "string_length has one parameter"
    else out ((E.others.lookup f).getD s!"{f}(..) in a condition")
  | .con "True" => if E.owns "True" then out "True in a condition" else return .bool .tt
  | .con "False" => if E.owns "False" then out "False in a condition" else return .bool (P.neg .tt)
  | .app (.con f) _ | .con f => out s!"{f} in a condition"
  | e => out s!"{e.dump} in a condition"
where
  /-- What cannot be computed matters only if it is used. -/
  lazy (e : Ex) : M (CV g) := lazy' (val E gl cs e)
  lazy' (x : M (CV g)) : M (CV g) := tryCatch x fun
    | .out w => return .no (.out w)
    | f => throw f
  int (e : Ex) : M (ML (Atom g)) := do (← val E gl cs e).asInt e
  bool (e : Ex) : M (Pr g) := do (← val E gl cs e).asBool e
  arith (o : Op) (a b : Ex) : M (CV g) := do
    let s ← int a; let t ← int b
    small s t
    let some r := map2 (Op.tm o) s t | out "a product in a condition"
    return .int r
  cmp (f : Tm (Atom g) → Tm (Atom g) → Pr g) (a b : Ex) : M (CV g) := do
    let s ← int a; let t ← int b
    small s t
    return .bool (rel f s t)
  eq (a b : Ex) : M (Pr g) := do match ← val E gl cs a, ← val E gl cs b with
    | .int s, .int t => small s t; return rel .eq s t
    | .bool p, .bool q => return .or (.and p q) (.and p.neg q.neg)
    | .no f, _ | _, .no f => throw f
    | .int _, _ | .bool _, _ => bad' s!"{b.dump} has the wrong type in a condition"
    | _, _ => out "== in a condition on anything but integers and Bool"
  /-- The patterns in order. `left` is the constructors that remain. -/
  fall (d : Nat) (v : Pos g) (i : Nat) (cons : List (String × List Typ)) (left : List String) :
      List (Pat × Ex) → M (CV g)
    | [] => bad' "the match in a condition does not cover all cases"
    | (.wild, b) :: _ => val E gl cs b
    | (.var x, b) :: _ => val E gl ((x, .data d v) :: cs) b
    | (.con c ps, b) :: arms => do
      let some n := cons.findIdx? (·.1 == c) | bad' s!"the pattern {c} in a condition"
      let cs' ← ps.filterMapM fun
        | .var x => return some (x, CV.no (.out "a field in an inner match in a condition"))
        | .wild => return none
        | _ => out "patterns inside patterns in a condition"
      let x ← val E gl (cs' ++ cs) b
      let left := left.filter (· != c)
      if left.isEmpty then return x
      CV.ite (.eq (.var (v, i)) (.lit n)) x (← fall d v i cons left arms)
    | _ => out "patterns in a condition"

def pred (E : Env) (sc : Scope g) (e : Ex) : M (Pr g) := do
  (← val E (globs sc).cs (Scope.cs (sc.filter fun e => !e.glob)) e).asBool e

abbrev RS (g : Ctx) := (t : Ty) × S g t

/-- The refinement for a type that is written out. -/
partial def ref (E : Env) (sc : Scope g) : Typ → M (RS g)
  | .refine v t p => do match ← ref E sc t with
    | ⟨.int, .int q⟩ => return ⟨.int, .int (.and q (← pred E (bindName v .int sc) p))⟩
    | ⟨.str, .str q⟩ => return ⟨.str, .str (.and q (← pred E (bindName v .str sc) p))⟩
    | ⟨.data d, r⟩ => return ⟨.data d, .such (← pred E (bindName v (.data d) sc) p) r⟩
    | ⟨t, _⟩ => out s!"a condition on {tyName E t}"
  | .fn a b => do
    let ⟨a, ra⟩ ← ref E sc a
    let ⟨b, rb⟩ ← ref E (bindName "_" a sc) b
    return ⟨.fn a b, .fn ra rb⟩
  | .tup [a, b] => do
    let ⟨a, ra⟩ ← ref E sc a
    let ⟨b, rb⟩ ← ref E (bindName "_" a sc) b
    return ⟨.prod a b, .prod ra rb⟩
  | t => do let t ← t.toTy E; return ⟨t, full t⟩

/-- The type of a function with named parameters. The result may mention them. -/
def sigRef (E : Env) (sc : Scope g) : List (String × Typ) → Typ → M (RS g)
  | [], r => ref E sc r
  | (x, a) :: ps, r => do
    let ⟨a, ra⟩ ← ref E sc a
    let ⟨b, rb⟩ ← sigRef E (bindName x a sc) ps r
    return ⟨.fn a b, .fn ra rb⟩

/-! ## Expressions -/

/-- Cannot be checked unless a refinement is required. -/
def needs : A g t → Bool
  | .lam _ | .recfn _ | .pair _ _ | .inl _ | .inr _ | .con _ | .ite _ _ _ | .case _ _ _ => true
  | .letE _ b | .split _ b | .open _ b => needs b
  | _ => false

def syn (e : A g t) : A g t := if needs e then .ann e (full t) else e

/-- Is it a datatype with measures? -/
def measured (E : Env) : Ty → Bool
  | .data d => !(measOf E d).isEmpty
  | _ => false

def hasInt (E : Env) : Ty → Bool
  | .int => true
  | .prod a b => hasInt E a || hasInt E b
  | t => measured E t

def ne0 : Pr (.int :: g) := .ne (.var (.here, 0)) (.lit 0)

/-- `a / b`, where `b` must be different from 0. -/
def divide (a b : A g .int) : A g .int :=
  .app (.ann (.lam (.arith .div (A.ren a Ren.wk) (.var .here))) (.fn (.int ne0) (.int .tt))) b

def fields : List Ty → Ty
  | [] => .unit
  | [t] => t
  | t :: ts => .prod t (fields ts)

def bodyOf : List (List Ty) → Ty
  | [] => .unit
  | [c] => fields c
  | c :: cs => .sum (fields c) (bodyOf cs)

/-- The fields of the constructors of copy `d`. -/
def consOf (E : Env) (d : Nat) : M (List (String × List Ty)) := do
  let some (c, as) := E.keys[d]? | bad' "datatype"
  let some (ps, cs) := E.datas.lookup c | bad' s!"{c} has no constructors"
  let tv := ps.zip (as.map (ofTy E))
  cs.mapM fun (k, ts) => return (k, ← ts.mapM fun t => do ((← (t.sub tv).expand E)).toTy E)

/-- The tree for a constructor with the fields `ts`. -/
def fieldTree (k : ∀ {g : Ctx}, Cols g → M (List (ML (Atom g)))) (cs : Cols c) :
    (ts : List Ty) → M (MD c (fields ts))
  | [] => return .leaf (← k (cs.ren Ren.wk))
  | [t] => return .leaf (← k (cs.ren Ren.wk ++ [⟨t, .here⟩]))
  | t :: u :: ts => return .prod (← fieldTree k (cs.ren Ren.wk ++ [⟨t, .here⟩]) (u :: ts))

def consTree (k : String → ∀ {g : Ctx}, Cols g → M (List (ML (Atom g)))) :
    (cons : List (String × List Ty)) → M (MD [] (bodyOf (cons.map (·.2))))
  | [] => return .leaf []
  | [(c, ts)] => fieldTree (k c) [] ts
  | (c, ts) :: c' :: cons => return .sum (← fieldTree (k c) [] ts) (← consTree k (c' :: cons))

/-- What the measure `m` is for the constructor `c`, with the fields `cs`. -/
def armOf (E : Env) (m : Meas) (c : String) (cs : Cols g) : M (ML (Atom g)) := do
  let some (_, xs, b) := m.arms.find? (·.1 == c) | bad' s!"the case {c} is missing"
  unless m.name.startsWith "#" || xs.length == cs.length do
    bad' s!"{c} has {cs.length} fields, not {xs.length}"
  let fs : Scope g := (xs.zip cs).filterMap fun (x, ⟨t, v⟩) =>
    if x == "_" then none else some { name := x, ty := t, v }
  let v ← val E [] (Scope.cs fs.reverse ++ [(m.par, .no (.bad "the recursion is not structural"))]) b
  if m.bool then return .ite (← v.asBool b) (.tm (.lit 1)) (.tm (.lit 0)) else v.asInt b

/-- The measures `ms` on a datatype. -/
def treeOf (E : Env) (cons : List (String × List Ty)) (ms : List Meas) :
    M (MD [] (bodyOf (cons.map (·.2)))) :=
  consTree (fun c {_} cs => ms.mapM fun m => armOf E m c cs) cons

/-- What the measure `m`, which is number `i` on copy `d`, is claimed to satisfy. -/
def saysOf (E : Env) (d i : Nat) (m : Meas) : M (List (P Nat)) := do
  let t : T [.data d] := .var (.here, i)
  let v : CV [.data d] := if m.bool then .bool (.eq t (.lit 1)) else .int (.tm t)
  let own ← m.says.mapM fun (x, p) => do
    let p ← (← val E [] [(x, v), (m.par, .data d .here)] p).asBool p
    return p.bind fun a => .var a.2
  return own ++ if m.bool then [.and (.le (.lit 0) (.var i)) (.le (.var i) (.lit 1))] else []

/-- The `n`-th constructor with the contents `x`. -/
def inject (E : Env) : (cs : List (List Ty)) → Nat → R g → M (A g (bodyOf cs))
  | [], _, _ => bad' "constructor"
  | [c], _, ⟨_, x⟩ => cast E (fields c) x
  | c :: _ :: _, 0, ⟨_, x⟩ => return .inl (← cast E (fields c) x)
  | _ :: c' :: cs, n + 1, x => return .inr (← inject E (c' :: cs) n x)

def unfn : Typ → Typ × Typ
  | .fn a b => (a, b)
  | _ => (.var "_", .var "_")

def isCmp : Bin → Bool
  | .eq | .ne | .lt | .le | .gt | .ge => true
  | _ => false

/-- The continuation gets the expression in a larger context. -/
abbrev K (g : Ctx) := ∀ {d : Ctx}, Ren g d → (t : Ty) → A d t → M (R d)
abbrev KB (g : Ctx) := ∀ {d : Ctx}, Ren g d → M (R d)

def appAll (E : Env) : R g → List (R g) → M (R g)
  | f, [] => return f
  | ⟨.fn a b, f⟩, ⟨_, x⟩ :: xs => do appAll E ⟨b, .app f (← cast E a x)⟩ xs
  | _, _ => bad' "a call of something that is not a function"

mutual
/-- Translate `e`. `w` is what is known about the type. -/
partial def tail (E : Env) (sc : Scope g) (e : Ex) (w : Typ) : M (R g) := do
  let ret : K g := fun {_} _ t a => return ⟨t, a⟩
  match e with
  | .int n => return ⟨.int, .litInt n⟩
  | .flt _ => return ⟨.float, .litFlt⟩
  | .str s => return ⟨.str, .litStr (bytes s)⟩
  | .bool b => return ⟨.bool, .litBool b⟩
  | .unit => return ⟨.unit, .unit⟩
  | .var _ => apply E sc e [] w ret
  | .con _ => apply E sc e [] w ret
  | .app f as => apply E sc f (if as.isEmpty then [.unit] else as) w ret
  | .letE x t e b => lett E sc x t e fun {_} _ sc => tail E sc b w
  | .ite c a b =>
    ites E sc c a b w
  | .matchE e arms => matchK E sc e arms fun {_} _ sc b => tail E sc b w
  | .lam ps b => lamb E sc ps b w
  | .bin o a b =>
    if o == .and || o == .or || isCmp o then boolean E sc e else arithK E sc o a b ret
  | .not _ => boolean E sc e
  | .neg a => match a with
    | .flt _ => return ⟨.float, .litFlt⟩
    | _ => oper E sc a (.var "_") fun {_} ρ t a => match t, a with
      | .int, a => return ⟨.int, .arith .sub (.litInt 0) a⟩
      | t, a => do
        unless t == .float do bad' s!"- before {tyName E t}"
        call1 E (sc.ren ρ) "neg" t a fun {_} _ t a => return ⟨t, a⟩
  | .tup es => tuple E sc es w ret

/-- `if` where both branches get the same type. -/
partial def ites (E : Env) (sc : Scope g) (c a b : Ex) (w : Typ) : M (R g) := do
  let w ← branches E sc [(sc, a), (sc, b)] w
  condK E sc c (fun {_} ρ => tail E (sc.ren ρ) a w) (fun {_} ρ => tail E (sc.ren ρ) b w)

/-- If the type is not fully known: take it from the first branch that gives one. -/
partial def branches (E : Env) (sc : Scope g) (bs : List (Scope g × Ex)) (w : Typ) : M Typ := do
  let _ := sc
  if !w.hasVar then return w
  match bs with
  | [] => return w
  | (sc, b) :: bs =>
    let s ← get
    let r ← tryCatch (some <$> tail E sc b w) fun
      | .unk _ => pure none
      | e => throw e
    set s
    match r with
    | some ⟨t, _⟩ => return ofTy E t
    | none => branches E sc bs w

/-- A truth value as an expression. -/
partial def boolean (E : Env) (sc : Scope g) (e : Ex) : M (R g) :=
  condK E sc e (fun {_} _ => return ⟨.bool, .litBool true⟩) (fun {_} _ => return ⟨.bool, .litBool false⟩)

/-- `let x : t = e in ..` -/
partial def lett (E : Env) (sc : Scope g) (x : String) (t : Option Typ) (e : Ex)
    (k : ∀ {d : Ctx}, Ren g d → Scope d → M (R d)) : M (R g) := do
  let bindTo {d : Ctx} (ρ : Ren g d) (t : Ty) (a : A d t) : M (R d) := do
    match a with
    | .var v =>
      let sc := sc.ren ρ
      k ρ (if x == "_" then sc else { name := x, ty := t, v } :: sc)
    | a =>
      let ⟨u, b⟩ ← k (ρ.then Ren.wk) (bindName x t (sc.ren ρ))
      return ⟨u, .letE (syn a) b⟩
  match t with
  | none => oper E sc e (.var "_") fun {_} ρ t a => bindTo ρ t a
  | some ty =>
    let ty ← ty.expand E
    let ⟨t, r⟩ ← ref E sc ty
    oper E sc e ty.bare fun {_} ρ _ a => do
      let a ← cast E t a
      let r := r.bind fun a => .var (ρ.pos a.1, a.2)
      -- First the condition is checked. Then the name gets its value, which says more than the condition.
      if a.den.isSome then
        let ⟨u, b⟩ ← bindTo (ρ.then Ren.wk) t (A.ren a Ren.wk)
        return ⟨u, .letE (.ann a r) b⟩
      else
        let ⟨u, b⟩ ← k (ρ.then Ren.wk) (bindName x t (sc.ren ρ))
        return ⟨u, .letE (.ann a r) b⟩

/-- Like `tail`, but an integer becomes pure arithmetic, and a string or a value with
measures gets a name. -/
partial def oper (E : Env) (sc : Scope g) (e : Ex) (w : Typ) (k : K g) : M (R g) := do
  let named {d : Ctx} (ρ : Ren g d) (t : Ty) (a : A d t) : M (R d) :=
    match t, a with
    | .int, a => if a.den.isSome then k ρ .int a else do
        let ⟨u, b⟩ ← k (ρ.then Ren.wk) .int (.var .here)
        return ⟨u, .letE (syn a) b⟩
    | .str, a => if a.den.isSome then k ρ .str a else do
        let ⟨u, b⟩ ← k (ρ.then Ren.wk) .str (.var .here)
        return ⟨u, .letE (syn a) b⟩
    | t, a => if !measured E t || a.den.isSome then k ρ t a else do
        let ⟨u, b⟩ ← k (ρ.then Ren.wk) t (.var .here)
        return ⟨u, .letE (syn a) b⟩
  /- The branches each get their own copy of what follows, if the value contains numbers.
  Otherwise the knowledge about them would disappear. -/
  let split (copy : Typ → M (R g)) : M (R g) := do
    let s ← get
    let ⟨t, a⟩ ← tail E sc e w
    if hasInt E t then
      set s; spend; copy (ofTy E t)
    else named Ren.id t a
  match e with
  | .letE x t e b => lett E sc x t e fun {_} ρ sc => oper E sc b w fun {_} σ t a => k (ρ.then σ) t a
  | .ite c a b =>
    split fun w =>
      condK E sc c (fun {_} ρ => oper E (sc.ren ρ) a w fun {_} σ t a => k (ρ.then σ) t a)
        (fun {_} ρ => oper E (sc.ren ρ) b w fun {_} σ t a => k (ρ.then σ) t a)
  | .matchE e arms =>
    split fun w =>
      matchK E sc e arms fun {_} ρ sc b => oper E sc b w fun {_} σ t a => k (ρ.then σ) t a
  | .bin o a b =>
    if o == .and || o == .or || isCmp o then do
      let ⟨t, a⟩ ← tail E sc e w
      named Ren.id t a
    else arithK E sc o a b named
  | .neg (.flt _) => k Ren.id .float .litFlt
  | .neg a => oper E sc a (.var "_") fun {_} ρ t a => match t, a with
      | .int, a => k ρ .int (.arith .sub (.litInt 0) a)
      | t, a => do
        unless t == .float do bad' s!"- before {tyName E t}"
        call1 E (sc.ren ρ) "neg" t a fun {_} σ t a => named (ρ.then σ) t a
  | .app f as => apply E sc f (if as.isEmpty then [.unit] else as) w named
  | .tup es => tuple E sc es w k
  | e => do
    let ⟨t, a⟩ ← tail E sc e w
    named Ren.id t a

partial def tuple (E : Env) (sc : Scope g) (es : List Ex) (w : Typ) (k : K g) : M (R g) :=
  match es with
  | [] => k Ren.id .unit .unit
  | [e] => oper E sc e w k
  | e :: es =>
    let (a, b) := match w with | .tup [a, b] => (a, b) | _ => (.var "_", .var "_")
    oper E sc e a fun {_} ρ t x => tuple E (sc.ren ρ) es b fun {_} σ u y =>
      k (ρ.then σ) (.prod t u) (.pair (A.ren x σ) y)

/-- A built-in function with one argument of type `t`. -/
partial def call1 (E : Env) (sc : Scope g) (f : String) (t : Ty) (a : A g t) (k : K g) :
    M (R g) := do
  let ⟨u, h⟩ ← global E sc f [t]
  match u, h with
  | .fn s u, h => k Ren.id u (.app h (← cast E s a))
  | _, _ => bad' f

partial def global (E : Env) (sc : Scope g) (f : String) (tys : List Ty) : M (R g) := do
  match sc.find? fun e => e.glob && e.name == f && e.tys == tys with
  | some e => return ⟨e.ty, .var e.v⟩
  | none =>
    if E.dead.contains (f, tys) then out s!"{f} is outside"
    throw (.need (.fn f tys))

/-- `a + b`, `a - b`, `a * b`, `a / b` -/
partial def arithK (E : Env) (sc : Scope g) (o : Bin) (a b : Ex) (k : K g) : M (R g) :=
  oper E sc a (.var "_") fun {_} ρ t x => oper E (sc.ren ρ) b (ofTy E t) fun {_} σ u y => do
    let x := A.ren x σ
    match asInt x, asInt y with
    | some x, some y =>
      let r := match o with
        | .add => .arith .add x y
        | .sub => .arith .sub x y
        | .mul => .arith .mul x y
        | _ => divide x y
      k (ρ.then σ) .int r
    | _, _ => match o, asStr x, asStr y with
     | .add, some x, some y => k (ρ.then σ) .str (.prim .cat (.pair x y))
     | _, _, _ =>
      unless t == u && t == .float do bad' s!"{o.str} on {tyName E t} and {tyName E u}"
      let ⟨f, h⟩ ← global E ((sc.ren ρ).ren σ) o.str [t]
      match f, h with
      | .fn p (.fn q r), h => k (ρ.then σ) r (.app (.app h (← cast E p x)) (← cast E q y))
      | _, _ => bad' o.str

/-- `if c then .. else ..` with what `c` says in the branches. -/
partial def condK (E : Env) (sc : Scope g) (c : Ex) (kt kf : KB g) : M (R g) := do
  match c with
  | .bool true => kt Ren.id
  | .bool false => kf Ren.id
  | .not c => condK E sc c kf kt
  | .bin .and a b => do
    spend
    condK E sc a (fun {_} ρ => condK E (sc.ren ρ) b (fun {_} σ => kt (ρ.then σ)) fun {_} σ => kf (ρ.then σ)) kf
  | .bin .or a b => do
    spend
    condK E sc a kt fun {_} ρ => condK E (sc.ren ρ) b (fun {_} σ => kt (ρ.then σ)) fun {_} σ => kf (ρ.then σ)
  | .bin o a b =>
    if !isCmp o then value else
    oper E sc a (.var "_") fun {d} ρ t x => match t, x with
      | .bool, x => match o with
        | .eq | .ne => do
          spend
          let (kt, kf) : KB g × KB g := if o == .eq then (kt, kf) else (kf, kt)
          let side (kt kf : KB g) : M (R d) :=
            condK E (sc.ren ρ) b (fun {_} σ => kt (ρ.then σ)) fun {_} σ => kf (ρ.then σ)
          mkIte (tyName E) x (side kt kf) (side kf kt)
        | _ => bad' s!"{o.str} on Bool"
      | t, x => oper E (sc.ren ρ) b (ofTy E t) fun {_} σ _ y => do
        let x := A.ren x σ
        let τ := ρ.then σ
        match asInt x, asInt y with
        | some x, some y => match o with
          | .lt => mkIte (tyName E) (.cmp .lt x y) (kt τ) (kf τ)
          | .le => mkIte (tyName E) (.cmp .le x y) (kt τ) (kf τ)
          | .gt => mkIte (tyName E) (.cmp .lt y x) (kt τ) (kf τ)
          | .ge => mkIte (tyName E) (.cmp .le y x) (kt τ) (kf τ)
          | .eq => mkIte (tyName E) (.cmp .eq x y) (kt τ) (kf τ)
          | _   => mkIte (tyName E) (.cmp .eq x y) (kf τ) (kt τ)
        | _, _ => match asStr x, asStr y with
         -- Lark's interpreter stops on them. Patterns with strings, on the other hand, work.
         | some _, some _ => out s!"{o.str} on strings"
         | _, _ =>
          let (o, kt, kf) : Bin × KB g × KB g := if o == .ne then (.eq, kf, kt) else (o, kt, kf)
          unless o == .eq || t == .float do bad' s!"{o.str} on {tyName E t}"
          let ⟨f, h⟩ ← global E ((sc.ren ρ).ren σ) o.str [t]
          match f, h with
          | .fn p (.fn q .bool), h =>
            mkIte (tyName E) (.app (.app h (← cast E p x)) (← cast E q y)) (kt τ) (kf τ)
          | _, _ => bad' o.str
  | .app (.var f) as =>
    let as := if as.isEmpty then [.unit] else as
    match E.defs.lookup f with
    | some df =>
      if !E.strong.contains f || !df.bool || as.length != df.ps.length
        || sc.any fun e => e.name == f && !e.glob then value else do
      -- The function is called for its requirements. The branches are chosen by its body,
      -- which says more than the answer.
      spend
      let h ← global E sc f []
      args E sc (as.zip (df.ps.map (·.2.bare))) fun {_} ρ xs =>
        bindArgs E ((globs sc).ren ρ) (df.ps.map (·.1)) xs fun {_} σ sc xs => do
          let τ := ρ.then σ
          let ⟨_, a⟩ ← appAll E ⟨h.1, A.ren h.2 τ⟩ xs
          let sc := sc.ren Ren.wk
          let kt : KB _ := fun {_} υ => kt ((τ.then Ren.wk).then υ)
          let kf : KB _ := fun {_} υ => kf ((τ.then Ren.wk).then υ)
          let ⟨u, b⟩ ← match df.body with
            | .matchE e arms => do
              spend
              matchK E sc e arms fun {_} υ sc b =>
                condK E sc b (fun {_} φ => kt (υ.then φ)) fun {_} φ => kf (υ.then φ)
            | b => condK E sc b kt kf
          return ⟨u, .letE (syn a) b⟩
    | none => value
  | _ => value
where
  value := oper E sc c (.con "Bool" []) fun {_} ρ _ a => do
    let a ← cast E .bool a
    mkIte (tyName E) a (kt ρ) (kf ρ)

/-- Give the arguments `xs` the names `ps`. -/
partial def bindArgs (E : Env) (sc : Scope g) (ps : List String) (xs : List (R g))
    (k : ∀ {d : Ctx}, Ren g d → Scope d → List (R d) → M (R d)) : M (R g) :=
  match ps, xs with
  | p :: ps, ⟨t, .var v⟩ :: xs =>
    bindArgs E (if p == "_" then sc else { name := p, ty := t, v } :: sc) ps xs
      fun {_} ρ sc xs => k ρ sc (⟨t, .var (ρ _ v)⟩ :: xs)
  | p :: ps, ⟨t, a⟩ :: xs => do
    let ⟨u, b⟩ ← bindArgs E (bindName p t sc) ps (xs.map fun ⟨u, x⟩ => ⟨u, A.ren x Ren.wk⟩)
      fun {_} ρ sc xs => k (Ren.wk.then ρ) sc (⟨t, .var (ρ _ .here)⟩ :: xs)
    return ⟨u, .letE (syn a) b⟩
  | _, _ => k Ren.id sc []

partial def lamb (E : Env) (sc : Scope g) (ps : List (String × Option Typ)) (b : Ex) (w : Typ) :
    M (R g) := do
  let ps := if ps.isEmpty then [("_", some .unit)] else ps
  let rec go {g : Ctx} (sc : Scope g) : List (String × Option Typ) → Typ → M (Bool × (t : Ty) × A g t × S g t)
    | [], w => do let ⟨t, a⟩ ← tail E sc b w; return (false, ⟨t, a, full t⟩)
    | (x, t) :: ps, w => do
      let (wa, wb) := unfn w
      let ⟨a, ra, r⟩ : (a : Ty) × S g a × Bool ← match t with
        | some t => do
          let t ← t.expand E
          let ⟨a, ra⟩ ← ref E sc t
          pure ⟨a, ra, Typ.expand.refined t⟩
        | none => do
          let a ← tryCatch (wa.toTy E) fun
            | .unk _ => throw (.unk s!"the type of the parameter {x}")
            | e => throw e
          pure ⟨a, full a, false⟩
      let (r', ⟨u, b, rb⟩) ← go (bindName x a sc) ps wb
      return (r || r', ⟨.fn a u, .lam b, .fn ra rb⟩)
  -- A parameter without a type is tried as the simple types, if nothing else determines it.
  let rec try' (w : Typ) (e : Fail) : List Typ → M (Bool × (t : Ty) × A g t × S g t)
    | [] => throw e
    | u :: us => do
      let s ← get
      tryCatch (go sc ps (.fn u (unfn w).2)) fun
        | .bad _ | .unk _ => do set s; try' w e us
        | e => throw e
  let (r, ⟨t, a, s⟩) ← tryCatch (go sc ps w) fun
    | .unk x => if E.guess && w.hasVar && ps.length == 1 then
        try' w (.unk x) [.con "Int" [], .con "Float" [], .con "Bool" [], .con "String" []]
      else throw (.unk x)
    | e => throw e
  -- Conditions on the parameters must apply even if the context requires less.
  return ⟨t, if r then .ann a s else a⟩

/-- A call. Without arguments: a name or a constructor. -/
partial def apply (E : Env) (sc : Scope g) (f : Ex) (as : List Ex) (w : Typ) (k : K g) :
    M (R g) := do
  match f with
  | .app f bs => apply E sc f ((if bs.isEmpty then [.unit] else bs) ++ as) w k
  | .con c =>
    if (c == "True" || c == "False") && as.isEmpty && !E.owns c && (E.others.lookup c).isNone then
      return ← k Ren.id .bool (.litBool (c == "True"))
    let some (d, ps, cs) := E.datas.find? fun (_, _, cs) => (cs.lookup c).isSome
      | match E.others.lookup c with
        | some w => out w
        | none => missing E s!"the constructor {c}"
    let ts ← ((cs.lookup c).getD []).mapM (Typ.expand { E with tv := [] })
    let as := match ts, as with | [], [.unit] => [] | _, as => as
    if as.isEmpty && !ts.isEmpty then
      let xs := (List.range ts.length).map fun i => s!"arg {i}"
      let ⟨t, a⟩ ← lamb E sc (xs.map fun x => (x, none)) (.app f (xs.map .var)) w
      return ← k Ren.id t a
    unless as.length == ts.length do bad' s!"{c} has {ts.length} fields, not {as.length}"
    let s ← infer E sc ps ts (.con d (ps.map .var)) as w
    let tys ← ps.mapM fun p => (solve ps s (.var p)).toTy E
    let n ← match ← key E d tys with | .data n => pure n | _ => bad' d
    let ts := ts.map (solve ps s)
    let cons ← consOf E n
    let i := (cons.findIdx? (·.1 == c)).getD 0
    let fin : K g := fun {_} ρ _ x => do
      let b ← inject E (cons.map (·.2)) i ⟨_, x⟩
      k ρ (.data n) (.con (← cast E (Decls.body n) b))
    match as with
    | [] => fin Ren.id .unit .unit
    | as => args E sc (as.zip ts) fun {_} ρ xs => match pack xs with
        | ⟨t, x⟩ => fin ρ t x
  | f =>
    let own : Option (String × List (String × Typ)) := match f with
      | .var x => if isStrFn E sc x then (strFns.lookup x).map (x, ·) else none
      | _ => none
    if let some (x, ps) := own then
      if as.length > ps.length then bad' s!"{x} gets too many arguments"
      if as.length < ps.length then
        -- As a value: a function with the same requirements.
        let ⟨t, a⟩ ← lamb E sc (ps.map fun (y, t) => (y, some t)) (.app f (ps.map (.var ·.1))) w
        if as.isEmpty then return ← k Ren.id t a
        return ← args E sc (as.zip (ps.map (·.2.bare))) fun {_} ρ xs => do
          let ⟨t, a⟩ ← appAll E ⟨t, A.ren a ρ⟩ xs
          k ρ t a
      return ← args E sc (as.zip (ps.map (·.2.bare))) fun {_} ρ xs => do
        let some ⟨t, a⟩ := strCall x xs | bad' x
        k ρ t a
    let glob : Option (String × Sig) := match f with
      | .var x => if sc.any fun e => e.name == x && !e.glob then none
          else (E.sigs.lookup x).map (x, ·)
      | _ => none
    match glob with
    | some (x, sig) =>
      let some (ts, r) := peel sig.ty as.length | bad' s!"{x} gets too many arguments"
      let s ← infer E sc sig.tvs ts r as w
      let tys ← sig.tvs.mapM fun p => (solve sig.tvs s (.var p)).toTy E
      let h ← global E sc x tys
      args E sc (as.zip (ts.map (solve sig.tvs s))) fun {_} ρ xs => do
        let ⟨t, a⟩ ← appAll E ⟨h.1, A.ren h.2 ρ⟩ xs
        k ρ t a
    | none =>
      let h : R g ← match f with
        | .var x => match sc.find? fun e => e.name == x && !e.glob with
          | some e => pure ⟨e.ty, .var e.v⟩
          | none => match E.others.lookup x with
            | some w => out w
            | none => missing E x
        | f => tail E sc f (as.foldr (fun _ w => .fn (.var "_") w) w)
      let some (ts, _) := peel (ofTy E h.1) as.length | bad' "too many arguments"
      args E sc (as.zip ts) fun {_} ρ xs => do
        let ⟨t, a⟩ ← appAll E ⟨h.1, syn (A.ren h.2 ρ)⟩ xs
        k ρ t a
where
  peel : Typ → Nat → Option (List Typ × Typ)
    | t, 0 => some ([], t)
    | .fn a b, n + 1 => do let (ts, r) ← peel b n; return (a :: ts, r)
    | _, _ => none
  pack {d : Ctx} : List (R d) → R d
    | [] => ⟨.unit, .unit⟩
    | [x] => x
    | ⟨t, x⟩ :: xs => let ⟨u, y⟩ := pack xs; ⟨.prod t u, .pair x y⟩

/-- The arguments in order. -/
partial def args (E : Env) (sc : Scope g) (as : List (Ex × Typ))
    (k : ∀ {d : Ctx}, Ren g d → List (R d) → M (R d)) : M (R g) :=
  match as with
  | [] => k Ren.id []
  | (e, t) :: as => oper E sc e t fun {_} ρ _ x => do
      let ts ← t.toTy E
      let x ← cast E ts x
      args E (sc.ren ρ) as fun {_} σ xs => k (ρ.then σ) (⟨ts, A.ren x σ⟩ :: xs)

/-- Determine the type variables from the expected result, and otherwise from the arguments. -/
partial def infer (E : Env) (sc : Scope g) (tvs : List String) (ts : List Typ) (r : Typ)
    (as : List Ex) (w : Typ) : M (List (String × Typ)) := do
  let known (s : List (String × Typ)) := tvs.all fun x => !(solve tvs s (.var x)).hasVar
  let some s := fit tvs r w [] | bad' s!"type {(solve tvs [] r).dump} where {w.dump} was expected"
  let rec go (s : List (String × Typ)) (todo : List (Ex × Typ)) : M (List (String × Typ)) := do
    if known s then return s
    let mut s := s
    let mut left := []
    let mut last := Fail.unk "a type"
    for (e, t) in todo do
      if known s then return s
      let st ← get
      let r ← tryCatch (Sum.inl <$> tail E sc e (solve tvs s t)) fun
        | .unk x => pure (.inr (.unk x))
        | e => throw e
      set st
      match r with
      | .inl ⟨u, _⟩ =>
        let some s' := fit tvs t (ofTy E u) s
          | bad' s!"type {tyName E u} where {(solve tvs s t).dump} was expected"
        s := s'
      | .inr f => left := left ++ [(e, t)]; last := f
    if known s then return s
    if left.length == todo.length then throw last
    go s left
  go s (as.zip ts)

/-- `match`. `leaf` gets the branch with the names of the pattern in the context. -/
partial def matchK (E : Env) (sc : Scope g) (e : Ex) (arms : List (Pat × Ex))
    (leaf : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)) : M (R g) := do
  let named {d : Ctx} (t : Ty) (a : A d t) (k : ∀ {e : Ctx}, Ren d e → Var e t → M (R e)) : M (R d) :=
    match a with
    | .var v => k Ren.id v
    | a => do let ⟨u, b⟩ ← k Ren.wk .here; return ⟨u, .letE (syn a) b⟩
  match e with
  | .tup es =>
    if arms.all fun (p, _) => match p with | .tup ps => ps.length == es.length | .wild => true | _ => false then
      let rec cols {d : Ctx} (ρ : Ren g d) (sc : Scope d) (es : List Ex) (cs : Cols d) : M (R d) :=
        match es with
        | [] => gridAt E sc cs (arms.map fun (p, b) => ⟨match p with
            | .tup ps => ps
            | _ => cs.map fun _ => .wild, [], b⟩) fun {_} σ sc b => leaf (ρ.then σ) sc b
        | e :: es => oper E sc e (.var "_") fun {_} σ t a => named t a fun {_} τ v =>
            let στ := σ.then τ
            cols (ρ.then στ) (sc.ren στ) es (Cols.ren cs στ ++ [⟨t, v⟩])
      cols Ren.id sc es []
    else single named
  | _ => single named
where
  single (named : ∀ {d : Ctx} (t : Ty), A d t → (∀ {e : Ctx}, Ren d e → Var e t → M (R e)) → M (R d)) :=
    oper E sc e (.var "_") fun {_} ρ t a => named t a fun {_} σ v =>
      gridAt E ((sc.ren ρ).ren σ) [⟨t, v⟩] (arms.map fun (p, b) => ⟨[p], [], b⟩)
        fun {_} τ sc b => leaf ((ρ.then σ).then τ) sc b

/-- A matrix of patterns, one column per value. -/
partial def gridAt (E : Env) (sc : Scope g) (cs : Cols g) (rows : List (Row g))
    (leaf : ∀ {d : Ctx}, Ren g d → Scope d → Ex → M (R d)) : M (R g) :=
  let I : Info :=
    { owns := E.owns
      cons := fun d => (consOf E d 0).map (·.1)
      name := tyName E
      lost := fun c => missingF E s!"the constructor {c}" }
  matrix I (fun {_} ρ v _ => do
    let ⟨f, h⟩ ← global E (sc.ren ρ) "==" [.float]
    match f, h with
    | .fn p (.fn q .bool), h =>
      return .app (.app h (← cast E p (.var v))) (← cast E q .litFlt)
    | _, _ => bad' "==") sc cs rows leaf

end

end

end LarkCheck
