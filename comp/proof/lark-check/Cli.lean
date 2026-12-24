import Run
import Theorems
import Lcore

/-! `larkcheck FILE..` checks Lark files and the theorems in them. `larkcheck --run FILE..` also runs them and prints
the answers of the functions without parameters. `larkcheck --lcore FILE` writes the theorems as
definitions for lcore, whether they are proved or not. -/

open LarkCheck

def verdict : Verdict → String
  | .ok => "accepted"
  | .no w => s!"rejected: {w}"
  | .out w => s!"outside: {w}"

def one (kor : Bool) (f : String) : IO Unit := do
  IO.println s!"{f}"
  match parseThms (← IO.FS.readFile f) with
  | .error e => IO.println s!"  = cannot be read: {e}"
  | .ok (ds, ts) => match judge ds with
    | .error e => IO.println s!"  = outside: {e}"
    | .ok v =>
      for w in v.skipped do IO.println s!"  {w}: outside"
      for r in v.meas do IO.println s!"  measure {r.name}: {verdict r.v}"
      for r in v.reports do
        let ts := r.tys.map (tyName v.env)
        let own := ts.all (·.startsWith "'")
        if own || r.v != .ok then
          let ts := if own then "" else s!" for {", ".intercalate ts}"
          IO.println s!"  {r.name}{ts}: {verdict r.v}"
      IO.println <| "  = " ++ match v.whole with
        | some true => "accepted as a whole"
        | some false => "rejected as a whole"
        | none => if (v.meas ++ v.reports).any fun r => r.v matches .no _ then "rejected" else "partly outside"
      for (t, why) in checkTheorems ds ts v do
        IO.println s!"  theorem {t}: {why.elim "proved" ("not proved: " ++ ·)}"
      if kor then for (f, x) in runWhole 100000 v do IO.println s!"  {f}() = {x}"

def lcore (f : String) : IO UInt32 := do
  let src ← IO.FS.readFile f
  let lines : Except String (List String) := do
    let (ds, ts) ← parseThms src
    return Lcore.file (← judge ds).env ds ts
  match lines with
  | .ok ls => ls.forM IO.println; return 0
  | .error e => IO.eprintln s!"{f}: {e}"; return 1

def main : List String → IO UInt32
  | ["--lcore", f] => lcore f
  | "--run" :: fs => do fs.forM (one true); return 0
  | fs => do fs.forM (one false); return 0
