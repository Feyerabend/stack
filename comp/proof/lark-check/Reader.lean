/-!
# A reader for Lark

Text → tokens → trees. The grammar is the one in `comp/dev/08/src/parser.py`. Nothing here
is proved. What is read wrongly gives another program than the one in the file, and it is
that other program that the checker then speaks about.
-/

namespace LarkCheck

/-! ## Trees -/

inductive Bin
  | add | sub | mul | div | eq | ne | lt | le | gt | ge | and | or
  deriving BEq, Repr, Inhabited

def Bin.str : Bin → String
  | add => "+" | sub => "-" | mul => "*" | div => "/" | eq => "==" | ne => "!="
  | lt => "<" | le => "<=" | gt => ">" | ge => ">=" | and => "and" | or => "or"

inductive Pat
  | wild
  | var (x : String)
  | int (n : Int)
  | bool (b : Bool)
  | flt (s : String)
  | str (s : String)
  | unit
  | con (c : String) (ps : List Pat)
  | tup (ps : List Pat)
  deriving Repr, Inhabited, BEq

mutual
inductive Ex
  | int (n : Int)
  | flt (s : String)
  | str (s : String)
  | bool (b : Bool)
  | unit
  | var (x : String)
  | con (c : String)
  | app (f : Ex) (as : List Ex)
  | letE (x : String) (t : Option Typ) (e b : Ex)
  | ite (c a b : Ex)
  | matchE (e : Ex) (arms : List (Pat × Ex))
  | lam (ps : List (String × Option Typ)) (b : Ex)
  | bin (o : Bin) (a b : Ex)
  | neg (e : Ex)
  | not (e : Ex)
  | tup (es : List Ex)
/-- `var` is a type variable, or `_` for an unknown type. -/
inductive Typ
  | con (c : String) (as : List Typ)
  | var (x : String)
  | unit
  | tup (ts : List Typ)
  | fn (a b : Typ)
  | refine (v : String) (t : Typ) (p : Ex)
end

instance : Inhabited Ex := ⟨.unit⟩
instance : Inhabited Typ := ⟨.unit⟩

inductive Decl
  | fn (name : String) (bounds : Bool) (ps : List (String × Option Typ)) (ret : Option Typ)
      (body : Ex)
  | letD (name : String) (t : Option Typ) (e : Ex)
  | alias (name : String) (ps : List String) (t : Typ)
  | data (name : String) (ps : List String) (cs : List (String × List Typ))
  | measure (name : String) (ps : List (String × Option Typ)) (ret : Typ) (body : Ex)
  /-- Something that is read but not translated: `import`, `trait`, `impl`. The list is the
  names it introduces. -/
  | other (what : String) (names : List String)
  deriving Inhabited

/-! ## Tokens -/

inductive Tok
  | int (n : Nat)
  | flt (s : String)
  | str (s : String)
  | name (s : String)
  | upper (s : String)
  /-- Keywords and punctuation. -/
  | sym (s : String)
  | eof
  deriving BEq, Repr, Inhabited

def Tok.show : Tok → String
  | int n => toString n
  | flt s | name s | upper s | sym s => s
  | str s => s!"\"{s}\""
  | eof => "the end of the file"

def keywords : List String :=
  ["and", "else", "end", "export", "exposing", "false", "fn", "for", "if", "impl", "import",
   "in", "let", "match", "module", "not", "of", "or", "then", "trait", "true", "type", "with"]

abbrev Err := Except String

def digit (c : Char) : Bool := '0' ≤ c && c ≤ '9'
def lower (c : Char) : Bool := 'a' ≤ c && c ≤ 'z'
def upperC (c : Char) : Bool := 'A' ≤ c && c ≤ 'Z'
def wordC (c : Char) : Bool := digit c || lower c || upperC c || c == '_'

/-- Skip a comment. `d` is how many are open. -/
def comment : Nat → Nat → List Char → Err (Nat × List Char)
  | l, 0,     cs => .ok (l, cs)
  | l, d + 1, '*' :: ')' :: cs => comment l d cs
  | l, d + 1, '(' :: '*' :: cs => comment l (d + 2) cs
  | l, d + 1, '\n' :: cs => comment (l + 1) (d + 1) cs
  | l, d + 1, _ :: cs => comment l (d + 1) cs
  | l, _ + 1, [] => .error s!"line {l}: the comment is not closed"

/-- The rest of a string. Also gives the number of the line where it ends. -/
def string (l : Nat) : List Char → List Char → Err (String × Nat × List Char)
  | acc, '"' :: cs => .ok (String.ofList acc.reverse, l, cs)
  | acc, '\\' :: c :: cs =>
    let c := match c with | 'n' => '\n' | 't' => '\t' | 'r' => '\r' | c => c
    string l (c :: acc) cs
  | _, [] => .error s!"line {l}: the string is not closed"
  | acc, c :: cs => string (if c == '\n' then l + 1 else l) (c :: acc) cs

/-- With `thms`, `(*|` and `|*)` are tokens. Otherwise they begin and end a comment. -/
partial def lex (thms : Bool) (l : Nat) (cs : List Char) (acc : Array (Tok × Nat)) : Err (Array (Tok × Nat)) := do
  let two := ["==", "!=", "<=", ">=", "->", "=>"]
  match cs with
  | [] => return acc.push (.eof, l)
  | '\n' :: cs => lex thms (l + 1) cs acc
  | ' ' :: cs | '\t' :: cs | '\r' :: cs => lex thms l cs acc
  | '(' :: '*' :: '|' :: cs =>
    if thms then lex thms l cs (acc.push (.sym "(*|", l))
    else let (l, cs) ← comment l 1 cs; lex thms l cs acc
  | '(' :: '*' :: cs => let (l, cs) ← comment l 1 cs; lex thms l cs acc
  | '(' :: ')' :: cs => lex thms l cs (acc.push (.sym "()", l))
  | '"' :: cs => let (s, l, cs) ← string l [] cs; lex thms l cs (acc.push (.str s, l))
  | c :: rest =>
    if digit c then
      let (n, cs') := cs.span digit
      match cs' with
      | '.' :: d :: cs'' =>
        if digit d then
          let (m, cs'') := (d :: cs'').span digit
          let (e, cs'') ← expo cs''
          lex thms l cs'' (acc.push (.flt (String.ofList (n ++ '.' :: m ++ e)), l))
        else lex thms l cs' (acc.push (.int (String.ofList n).toNat!, l))
      | _ =>
        let (e, cs'') ← expo cs'
        if e.isEmpty then lex thms l cs' (acc.push (.int (String.ofList n).toNat!, l))
        else lex thms l cs'' (acc.push (.flt (String.ofList (n ++ e)), l))
    else if lower c || upperC c then
      let (w, cs) := cs.span wordC
      let w := String.ofList w
      let t := if keywords.contains w then Tok.sym w else if lower c then .name w else .upper w
      lex thms l cs (acc.push (t, l))
    else if c == '_' then
      if rest.head?.any wordC then throw s!"line {l}: a name may not begin with _"
      else lex thms l rest (acc.push (.sym "_", l))
    else if thms && cs.take 3 == ['|', '*', ')'] then
      lex thms l (cs.drop 3) (acc.push (.sym "|*)", l))
    else
      let w := String.ofList (cs.take 2)
      if two.contains w then lex thms l (cs.drop 2) (acc.push (.sym w, l))
      else if "+-*/<>=|:,()[]{}".contains c then lex thms l rest (acc.push (.sym c.toString, l))
      else throw s!"line {l}: unexpected character {c}"
where
  expo : List Char → Err (List Char × List Char)
    | e :: cs => if e == 'e' || e == 'E' then
        let (s, cs') := match cs with
          | '+' :: cs => (['+'], cs)
          | '-' :: cs => (['-'], cs)
          | cs => ([], cs)
        let (d, cs') := cs'.span digit
        if d.isEmpty then .ok ([], e :: cs) else .ok (e :: s ++ d, cs')
      else .ok ([], e :: cs)
    | [] => .ok ([], [])

/-! ## Grammar -/

structure PS where
  toks : Array (Tok × Nat)
  pos  : Nat := 0

abbrev Ps := StateT PS Err

def peek : Ps Tok := do let s ← get; return (s.toks.getD s.pos (.eof, 0)).1
def line : Ps Nat := do let s ← get; return (s.toks.getD s.pos (.eof, 0)).2
def skip : Ps Unit := modify fun s => { s with pos := s.pos + 1 }
def bad (what : String) : Ps α := do
  throw s!"line {← line}: expected {what}, found {(← peek).show}"

def tryS (s : String) : Ps Bool := do
  if (← peek) == .sym s then skip; return true else return false
def want (s : String) : Ps Unit := do unless ← tryS s do bad s
def name : Ps String := do match ← peek with
  | .name s => skip; return s
  | _ => bad "a name"
def upper : Ps String := do match ← peek with
  | .upper s => skip; return s
  | _ => bad "a capitalised name"

partial def sep (p : Ps α) : Ps (List α) := do
  let x ← p
  if ← tryS "," then return x :: (← sep p) else return [x]

partial def left (sub : Ps Ex) (ops : List (String × Bin)) : Ps Ex := do
  let rec go (e : Ex) : Ps Ex := do
    match ← peek with
    | .sym s => match ops.lookup s with
      | some o => skip; go (.bin o e (← sub))
      | none => return e
    | _ => return e
  go (← sub)

partial def pattern : Ps Pat := do
  let t ← peek
  let neg ← tryS "-"
  if neg then
    match ← peek with
    | .int n => skip; return .int (-n)
    | .flt s => skip; return .flt ("-" ++ s)
    | _ => bad "a number"
  match t with
  | .sym "_" => skip; return .wild
  | .name x => skip; return .var x
  | .int n => skip; return .int n
  | .flt s => skip; return .flt s
  | .str s => skip; return .str s
  | .sym "true" => skip; return .bool true
  | .sym "false" => skip; return .bool false
  | .sym "()" => skip; return .unit
  | .upper c =>
    skip
    if ← tryS "(" then
      let ps ← sep pattern
      want ")"
      return .con c ps
    else return .con c []
  | .sym "(" =>
    skip
    let ps ← sep pattern
    want ")"
    return match ps with | [p] => p | ps => .tup ps
  | _ => bad "a pattern"

mutual
partial def expr : Ps Ex := do
  match ← peek with
  | .sym "let" =>
    skip
    let x ← name
    let t ← if ← tryS ":" then some <$> typ else pure none
    want "="
    let e ← expr
    want "in"
    return .letE x t e (← expr)
  | .sym "if" =>
    skip
    let c ← expr
    want "then"
    let a ← expr
    want "else"
    return .ite c a (← expr)
  | .sym "match" =>
    skip
    let e ← expr
    want "with"
    let mut arms := []
    while ← tryS "|" do
      let p ← pattern
      want "=>"
      arms := (p, ← expr) :: arms
    want "end"
    return .matchE e arms.reverse
  | .sym "fn" =>
    skip
    let ps ← params
    want "=>"
    return .lam ps (← expr)
  | _ => orE

partial def orE : Ps Ex := left andE [("or", .or)]
partial def andE : Ps Ex := left cmpE [("and", .and)]
partial def cmpE : Ps Ex :=
  left addE [("==", .eq), ("!=", .ne), ("<", .lt), ("<=", .le), (">", .gt), (">=", .ge)]
partial def addE : Ps Ex := left mulE [("+", .add), ("-", .sub)]
partial def mulE : Ps Ex := left unary [("*", .mul), ("/", .div)]

partial def unary : Ps Ex := do
  if ← tryS "-" then return .neg (← unary)
  if ← tryS "not" then return .not (← unary)
  let mut e ← atom
  repeat
    if ← tryS "()" then e := .app e []
    else if ← tryS "(" then
      if ← tryS ")" then e := .app e []
      else
        let as ← sep expr
        want ")"
        e := .app e as
    else break
  return e

partial def atom : Ps Ex := do
  match ← peek with
  | .int n => skip; return .int n
  | .flt s => skip; return .flt s
  | .str s => skip; return .str s
  | .sym "true" => skip; return .bool true
  | .sym "false" => skip; return .bool false
  | .sym "()" => skip; return .unit
  | .name x => skip; return .var x
  | .upper c => skip; return .con c
  | .sym "(" =>
    skip
    let es ← sep expr
    want ")"
    return match es with | [e] => e | es => .tup es
  | _ => bad "an expression"

partial def params : Ps (List (String × Option Typ)) := do
  if ← tryS "()" then return []
  want "("
  if ← tryS ")" then return []
  let ps ← sep do
    if ← tryS "_" then return ("_", none)
    let x ← name
    return (x, ← if ← tryS ":" then some <$> typ else pure none)
  want ")"
  return ps

partial def typ : Ps Typ := do
  let a ← atomT
  if ← tryS "->" then return .fn a (← typ) else return a

partial def atomT : Ps Typ := do
  match ← peek with
  | .sym "{" =>
    skip
    let v ← name
    want ":"
    let t ← typ
    want "|"
    let p ← expr
    want "}"
    return .refine v t p
  | .sym "()" => skip; return .unit
  | .name x => skip; return .var x
  | .upper c =>
    skip
    if ← tryS "(" then
      let ts ← sep typ
      want ")"
      return .con c ts
    else return .con c []
  | .sym "(" =>
    skip
    let ts ← sep typ
    want ")"
    return match ts with | [t] => t | ts => .tup ts
  | _ => bad "a type"
end

partial def decl : Ps Decl := do
  let _ ← tryS "export"
  match ← peek with
  | .sym "fn" =>
    skip
    let f ← name
    let bounds ← tryS "["
    if bounds then
      let _ ← sep do let _ ← upper; name
      want "]"
    let ps ← params
    let r ← if ← tryS ":" then some <$> typ else pure none
    want "="
    return .fn f bounds ps r (← expr)
  | .sym "let" =>
    skip
    let x ← name
    let t ← if ← tryS ":" then some <$> typ else pure none
    want "="
    return .letD x t (← expr)
  | .sym "type" =>
    skip
    let c ← upper
    let mut ps := []
    repeat match ← peek with
      | .name x => skip; ps := x :: ps
      | _ => break
    want "="
    let mut cs := []
    if (← peek) == .sym "|" then
      while ← tryS "|" do
        let k ← upper
        let ts ← if ← tryS "of" then sep typ else pure []
        cs := (k, ts) :: cs
      return .data c ps.reverse cs.reverse
    return .alias c ps.reverse (← typ)
  | .sym "import" =>
    skip
    let c ← upper
    let mut ns := []
    if ← tryS "exposing" then
      want "("
      ns ← sep do match ← peek with
        | .upper c => skip; return c
        | _ => name
      want ")"
    return .other s!"import {c}" ns
  | .sym "trait" =>
    skip
    let c ← upper
    repeat match ← peek with
      | .name _ => skip
      | _ => break
    want "="
    want "{"
    let mut ns := []
    while ← tryS "fn" do
      ns := (← name) :: ns
      want ":"
      let _ ← typ
    want "}"
    return .other s!"trait {c}" ns
  | .sym "impl" =>
    skip
    let c ← upper
    while !(← tryS "for") do
      let _ ← atomT
    let _ ← atomT
    want "="
    want "{"
    let mut ns := []
    while ← tryS "fn" do
      ns := (← name) :: ns
      let _ ← params
      want "="
      let _ ← expr
    want "}"
    return .other s!"impl {c}" ns
  | .name "measure" =>
    skip
    let m ← name
    let ps ← params
    want ":"
    let t ← typ
    want "="
    return .measure m ps t (← expr)
  | _ => bad "a declaration"

partial def decls : Ps (List Decl) := do
  if (← peek) == .eof then return [] else return (← decl) :: (← decls)

def program : Ps (List Decl) := do
  if ← tryS "module" then let _ ← upper
  decls

def parse (s : String) : Err (List Decl) := do
  let toks ← lex false 1 s.toList #[]
  program.run' { toks }

/-! ## Theorems

They are written between `(*|` and `|*)`, which is a comment to Lark itself. -/

/-- The steps of a proof, each with its line. -/
inductive Pf
  | compute (l : Nat)
  | arith (l : Nat)
  | rewrite (l : Nat) (back : Bool) (thm : String) (as : List Ex) (p : Pf)
  | cases (l : Nat) (e : Ex) (arms : List (Pat × Pf))
  | induction (l : Nat) (x : String) (arms : List (Pat × Pf))
  deriving Inhabited

structure ThmD where
  name : String
  line : Nat
  ps   : List (String × Option Typ)
  /-- The condition in front. -/
  cond : Option Ex
  l    : Ex
  r    : Ex
  pf   : Pf
  deriving Inhabited

def tryN (s : String) : Ps Bool := do
  if (← peek) == .name s then skip; return true else return false
def wantN (s : String) : Ps Unit := do unless ← tryN s do bad s

mutual
partial def proof : Ps Pf := do
  let l ← line
  if ← tryN "compute" then
    if ← tryS "," then proof else return .compute l
  else if ← tryN "arith" then return .arith l
  else if ← tryN "rewrite" then
    let back ← tryS "<"
    if back then want "-"
    let t ← name
    let as ← if ← tryS "(" then do let as ← sep expr; want ")"; pure as else do
      let _ ← tryS "()"; pure []
    let last ← line
    return .rewrite l back t as (← if ← tryS "," then proof else pure (.compute last))
  else if ← tryN "cases" then
    let e ← expr
    return .cases l e (← arms)
  else if ← tryN "induction" then
    let x ← name
    return .induction l x (← arms)
  else bad "compute, arith, rewrite, cases or induction"

partial def arms : Ps (List (Pat × Pf)) := do
  want "with"
  let mut as := []
  while ← tryS "|" do
    let p ← pattern
    want "=>"
    as := (p, ← proof) :: as
  want "end"
  return as.reverse
end

def thm : Ps ThmD := do
  let line ← line
  wantN "theorem"
  let name ← name
  let ps ← params
  want ":"
  let (cond, l) ← if ← tryS "if" then do
      let c ← expr
      want "then"
      let a ← expr
      if ← tryS "else" then pure (none, .ite c a (← expr)) else pure (some c, a)
    else do pure (none, ← expr)
  want "="
  let r ← expr
  wantN "by"
  return { name, line, ps, cond, l, r, pf := ← proof }

partial def withThms : Ps (List Decl × List ThmD) := do
  if (← peek) == .eof then return ([], [])
  if ← tryS "(*|" then
    let mut ts := []
    while !(← tryS "|*)") do ts := (← thm) :: ts
    let (ds, us) ← withThms
    return (ds, ts.reverse ++ us)
  let d ← decl
  let (ds, ts) ← withThms
  return (d :: ds, ts)

/-- The declarations and the theorems. -/
def parseThms (s : String) : Err (List Decl × List ThmD) := do
  let toks ← lex true 1 s.toList #[]
  (do if ← tryS "module" then let _ ← upper
      withThms : Ps _).run' { toks }

/-! ## Printing, for comparison with Lark's own reader -/

def paren (h : String) (xs : List String) : String := "(" ++ " ".intercalate (h :: xs) ++ ")"

partial def Pat.dump : Pat → String
  | .wild => "_"
  | .var x => x
  | .int n => toString n
  | .bool b => if b then "True" else "False"
  | .flt _ => "flt"
  | .str s => paren "str" [s]
  | .unit => "()"
  | .con c ps => paren c (ps.map dump)
  | .tup ps => paren "tup" (ps.map dump)

mutual
partial def Ex.dump : Ex → String
  | .int n => toString n
  | .flt _ => "flt"
  | .str s => paren "str" [s]
  | .bool b => if b then "True" else "False"
  | .unit => "()"
  | .var x => x
  | .con c => c
  | .app f as => paren "app" (f.dump :: as.map Ex.dump)
  | .letE x t e b => paren "let" [x, optT t, e.dump, b.dump]
  | .ite c a b => paren "if" [c.dump, a.dump, b.dump]
  | .matchE e arms => paren "match" (e.dump :: arms.flatMap fun (p, b) => [p.dump, b.dump])
  | .lam ps b => paren "fn" (ps.map dumpP ++ [b.dump])
  | .bin o a b => paren o.str [a.dump, b.dump]
  | .neg e => paren "neg" [e.dump]
  | .not e => paren "not" [e.dump]
  | .tup es => paren "tup" (es.map Ex.dump)
partial def optT : Option Typ → String
  | none => "?"
  | some t => t.dump
partial def dumpP : String × Option Typ → String
  | (x, t) => x ++ ":" ++ optT t
partial def Typ.dump : Typ → String
  | .con c as => if as.isEmpty then c else paren c (as.map Typ.dump)
  | .var x => x
  | .unit => "()"
  | .tup ts => paren "tup" (ts.map Typ.dump)
  | .fn a b => paren "->" [a.dump, b.dump]
  | .refine v t p => paren "refine" [v, t.dump, p.dump]
end

def Decl.dump : Decl → String
  | .fn f _ ps r b => paren "fn" (f :: ps.map dumpP ++ [optT r, b.dump])
  | .letD x t e => paren "let" [x, optT t, e.dump]
  | .alias c ps t => paren "alias" (c :: ps ++ [t.dump])
  | .data c ps cs => paren "data" (c :: ps ++ cs.map fun (k, ts) => paren k (ts.map Typ.dump))
  | .measure .. | .other .. => ""

end LarkCheck
