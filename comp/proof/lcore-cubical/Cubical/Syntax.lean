import Cubical.Interval

/-!
# Terms and reader

`Raw` is what the user writes, with names. `Tm` is what the kernel computes with, where a
variable is a number saying how many binders out it lies.
-/

namespace Cubical

/-- Interval expressions with names. -/
inductive IRaw where
  | zero | one
  | name (x : String)
  | neg (r : IRaw)
  | and (r s : IRaw)
  | or (r s : IRaw)

inductive Raw where
  | name (x : String)
  | univ (k : Nat)
  | lam (x : String) (b : Raw)
  | pi (x : String) (a b : Raw)
  | sigma (x : String) (a b : Raw)
  | app (f x : Raw)
  | pair (a b : Raw)
  | ann (e t : Raw)
  | plam (i : String) (b : Raw)
  | at (p : Raw) (r : IRaw)
  | prim (c : String) (args : List Raw)
  /-- `transp (<i> a) r u` -/
  | transp (i : String) (a : Raw) (r : IRaw) (u : Raw)
  /-- `hcomp a [r → <j> u, …] u₀` -/
  | hcomp (a : Raw) (s : List (IRaw × String × Raw)) (u : Raw)
  /-- `comp (<i> a) [r → <i> u, …] u₀` -/
  | comp (i : String) (a : Raw) (s : List (IRaw × String × Raw)) (u : Raw)
  /-- `Glue a [r → (T, f), …]` -/
  | glueTy (a : Raw) (s : List (IRaw × Raw))
  /-- `glue [r → t, …] a` -/
  | glue (s : List (IRaw × Raw)) (a : Raw)
  | loop (r : IRaw)
  /-- `idp r p` -/
  | idp (r : IRaw) (p : Raw)
  deriving Inhabited

inductive Tm where
  | var (i : Nat)
  /-- An earlier definition. -/
  | glob (n : Nat)
  | univ (k : Nat)
  | pi (a b : Tm) | lam (b : Tm) | app (f x : Tm)
  | sigma (a b : Tm) | pair (a b : Tm) | fst (p : Tm) | snd (p : Tm)
  | nat | zero | succ (n : Tm) | natrec (p z s n : Tm)
  | bool | tt | ff | boolrec (p t f b : Tm)
  | unit | star
  | empty | abort (a e : Tm)
  | sum (a b : Tm) | inl (a : Tm) | inr (b : Tm) | case (p f g z : Tm)
  /-- The circle: a point, and a path from the point to itself. -/
  | s1 | base | loop (r : IExp) | s1ind (p b l x : Tm)
  /-- `a` binds an interval variable. -/
  | path (a l r : Tm)
  | plam (b : Tm)
  /-- `p @ r`, where `x` and `y` are the ends of the path. -/
  | papp (p : Tm) (r : IExp) (x y : Tm)
  /-- The identity type. `idp r p` is the path `p` together with a side `r` where it is constant,
    `refl a` is the constant path with the whole space as its side, and `unidp` gives the
    path back. -/
  | id (a x y : Tm) | refl (x : Tm) | idp (r : IExp) (p : Tm) | unidp (q : Tm)
  | j (a x p d y q : Tm)
  /-- `a` binds an interval variable and is constant where `r = 1`. -/
  | transp (a : Tm) (r : IExp) (u : Tm)
  /-- Each branch binds an interval variable and applies where its `r = 1`. -/
  | hcomp (a : Tm) (s : List (IExp × Tm)) (u : Tm)
  | comp (a : Tm) (s : List (IExp × Tm)) (u : Tm)
  /-- The type `a`, replaced by `T` where `r = 1`. `f` is an equivalence from `T` to `a`. -/
  | glueTy (a : Tm) (s : List (IExp × Tm × Tm))
  /-- The element `a`, replaced by `t` where `r = 1`. The branches are `(t, f)`, with `f t = a`. -/
  | glue (s : List (IExp × Tm × Tm)) (a : Tm)
  /-- The branches are the equivalences in the type of `g`. -/
  | unglue (s : List (IExp × Tm)) (g : Tm)

instance : Inhabited Tm := ⟨.star⟩

/-! ## The reader -/

/-- Built-in words and how many arguments they take. -/
def prims : List (String × Nat) :=
  [("Nat", 0), ("zero", 0), ("succ", 1), ("natrec", 4),
   ("Bool", 0), ("true", 0), ("false", 0), ("boolrec", 4),
   ("Unit", 0), ("star", 0), ("Empty", 0), ("abort", 2),
   ("Sum", 2), ("inl", 1), ("inr", 1), ("case", 4),
   ("fst", 1), ("snd", 1), ("Path", 3), ("PathP", 3), ("unglue", 1),
   ("S1", 0), ("base", 0), ("S1ind", 4),
   ("Id", 3), ("refl", 1), ("unidp", 1), ("J", 6)]

/-- The operations on sides, `loop` and `idp`, which have a notation of their own. -/
def kans : List String := ["transp", "hcomp", "comp", "Glue", "glue", "loop", "idp"]

abbrev P := StateT (List String) (Except String)

def fail (m : String) : P α := throw s!"syntax error: {m}"

def isWord (c : Char) : Bool := c.isAlphanum || c == '_' || c == '\''

/-- Letters outside ASCII count as a symbol of their own, so names are written in ASCII. -/
partial def lex : List Char → Except String (List String)
  | [] => pure []
  | '-' :: '>' :: cs => return "→" :: (← lex cs)
  | '\\' :: '/' :: cs => return "∨" :: (← lex cs)
  | '/' :: '\\' :: cs => return "∧" :: (← lex cs)
  | c :: cs =>
    if c.isWhitespace then lex cs
    else if isWord c then do
      let w := (c :: cs).takeWhile isWord
      return String.ofList w :: (← lex ((c :: cs).dropWhile isWord))
    else if "\\λ.:(),<>[]@~¬∧∨→ΠΣ".toList.contains c then
      return (if c == 'λ' then "\\" else if c == '¬' then "~" else c.toString) :: (← lex cs)
    else throw s!"syntax error: unknown character {c}"

def peek : P String := do return (← get).headD ""
def next : P String := do
  match ← get with
  | [] => fail "the line ended"
  | t :: ts => set ts; return t
def expect (t : String) : P Unit := do
  let t' ← next
  if t != t' then fail s!"expected {t} but got {t'}"

def isName (t : String) : Bool :=
  t.toList.all isWord && !(t.toList.headD '0').isDigit &&
    !(prims.any (·.1 == t)) && !kans.contains t && !t.startsWith "Type"

def ident : P String := do
  let t ← next
  if isName t then return t else fail s!"{t} is not a name"

partial def idents (stop : String) : P (List String) := do
  let x ← ident
  if (← peek) == stop then discard next; return [x]
  return x :: (← idents stop)

mutual
partial def iatom : P IRaw := do
  match ← next with
  | "0" => return .zero
  | "1" => return .one
  | "~" => return .neg (← iatom)
  | "(" => let r ← ior; expect ")"; return r
  | t => if isName t then return .name t else fail s!"{t} is not an interval expression"
partial def iand : P IRaw := do
  let r ← iatom
  if (← peek) == "∧" then discard next; return .and r (← iand)
  return r
partial def ior : P IRaw := do
  let r ← iand
  if (← peek) == "∨" then discard next; return .or r (← ior)
  return r
end

/-- Can an argument begin with `t`? -/
def startsAtom (t : String) : Bool := t == "(" || (t != "" && t.toList.all isWord)

mutual
partial def expr : P Raw := do
  match ← peek with
  | "\\" => discard next; let xs ← idents "."; return xs.foldr .lam (← expr)
  | "<" => discard next; let xs ← idents ">"; return xs.foldr .plam (← expr)
  | "Π" => binder .pi
  | "Σ" => binder .sigma
  | _ =>
    let a ← ats (← spine)
    if (← peek) == "→" then discard next; return .pi "_" a (← expr)
    return a
partial def binder (k : String → Raw → Raw → Raw) : P Raw := do
  discard next; expect "("; let x ← ident; expect ":"
  let a ← expr
  expect ")"; expect "."
  return k x a (← expr)
partial def ats (p : Raw) : P Raw := do
  if (← peek) == "@" then discard next; ats (.at p (← iatom)) else return p
partial def spine : P Raw := do
  if kans.contains (← peek) then return ← args (← kan (← next))
  let head ← match prims.lookup (← peek) with
    | some n => let c ← next; return ← args (.prim c (← (List.replicate n ()).mapM fun _ => atom))
    | none => atom
  args head
partial def kan (c : String) : P Raw := do
  if c == "loop" then return .loop (← iatom)
  if c == "idp" then return .idp (← iatom) (← atom)
  if c == "glue" then return .glue (← system) (← atom)
  let a ← atom
  if c == "Glue" then return .glueTy a (← system)
  if c == "hcomp" then return .hcomp a (← lines) (← atom)
  let .plam i a := a | fail s!"{c} takes a line of types, written (<i> A)"
  if c == "transp" then return .transp i a (← iatom) (← atom)
  return .comp i a (← lines) (← atom)
/-- A system where each branch is a line. -/
partial def lines : P (List (IRaw × String × Raw)) := do
  (← system).mapM fun
    | (r, .plam j u) => return (r, j, u)
    | _ => fail "a branch is written r → <j> u"
partial def system : P (List (IRaw × Raw)) := do
  expect "["
  if (← peek) == "]" then discard next; return []
  branches
partial def branches : P (List (IRaw × Raw)) := do
  let r ← ior
  expect "→"
  let u ← expr
  match ← next with
  | "]" => return [(r, u)]
  | "," => return (r, u) :: (← branches)
  | t => fail s!"unexpected {t}"
partial def args (f : Raw) : P Raw := do
  if startsAtom (← peek) then args (.app f (← atom)) else return f
partial def atom : P Raw := do
  let t ← next
  if t == "(" then
    let e ← expr
    match ← next with
    | ")" => return e
    | ":" => let a ← expr; expect ")"; return .ann e a
    | "," => let r ← tuple; return .pair e r
    | t => fail s!"unexpected {t}"
  else if t == "Type" then return .univ 0
  else if t.startsWith "Type_" then
    match (t.drop 5).toNat? with
    | some k => return .univ k
    | none => fail s!"{t} is not a level"
  else match prims.lookup t with
    | some 0 => return .prim t []
    | some n => fail s!"{t} takes {n} arguments and must be in parentheses"
    | none => if isName t then return .name t else fail s!"unexpected {t}"
partial def tuple : P Raw := do
  let e ← expr
  match ← next with
  | ")" => return e
  | "," => return .pair e (← tuple)
  | t => fail s!"unexpected {t}"
end

/-- A command: a definition, or an expression to evaluate. -/
inductive Cmd where
  | define (x : String) (e : Raw)
  | eval (e : Raw)

def parse (line : String) : Except String Cmd := do
  let done (p : P Raw) (ts : List String) : Except String Raw := do
    match ← p.run ts with
    | (e, []) => return e
    | (_, t :: _) => throw s!"syntax error: {t} was left over"
  if line.startsWith ":let " then
    let (x, rest) := ((line.drop 5).toString.splitOn "=" |> fun
      | [] => ("", "")
      | x :: r => (x.trimAscii.toString, "=".intercalate r))
    if !isName x then throw s!"syntax error: {x} is not a name"
    return .define x (← done expr (← lex rest.toList))
  else return .eval (← done expr (← lex line.toList))

end Cubical
