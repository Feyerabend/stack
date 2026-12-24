import Cubical.Check

/-!
    cubical file.cub               check the file and print the expressions in it
    cubical a.cub b.cub            check the files in order; b may use what is in a
    cubical file.cub false.txt     also test that every line of false.txt gives a type error

With `--sides` first, the result of every `transp` and `hcomp` is compared with what must hold
on the sides, and every evaluated expression is read in and checked again against its type. That
costs time but reveals errors in the computation rules.
-/

open Cubical

def rows (f : System.FilePath) : IO (List String) := do
  let ls := (← IO.FS.lines f).toList.map fun l => l.trimAscii.toString
  return ls.filter fun l => l != "" && !l.startsWith "--"

def step (s : St) (l : String) : Except String (Option (String × String) × St) := do
  (run (← parse l)).run s

def main (args : List String) : IO UInt32 := do
  let (test, args) := match args with
    | "--sides" :: args => (true, args)
    | _ => (false, args)
  let (files, rest) := args.partition (·.endsWith ".cub")
  if files.isEmpty || rest.length > 1 then
    IO.eprintln "usage: cubical [--sides] file.cub … [false.txt]"; return 2
  let mut s : St := { test }
  for file in files do
    let before := s.globs.size
    let mut n := 0
    for l in ← rows file do
      match step s l with
      | .ok (none, s') => s := s'
      | .ok (some (v, t), s') =>
        IO.println s!"{v} : {t}"
        s := s'
        n := n + 1
        if test then match step s s!"({v} : {t})" with
          | .ok (some (v', t'), _) =>
            unless v == v' && t == t' do IO.eprintln s!"FAIL: a new answer on rereading\n  {v'}"; return 1
          | .ok _ => pure ()
          | .error e => IO.eprintln s!"FAIL on rereading: {e}\n  {v} : {t}"; return 1
      | .error e => IO.eprintln s!"{l.take 60}\n  {e}"; return 1
    IO.println s!"{file}: {s.globs.size - before} definitions and {n} expressions accepted"
  if let [f] := rest then
    let ls ← rows f
    for l in ls do
      match step s l with
      | .ok _ => IO.eprintln s!"FAIL: the kernel accepted  {l}"; return 1
      -- the theorem must fail with a type error, not with a typo
      | .error e =>
        unless e.startsWith "type error" do IO.eprintln s!"FAIL: {e}\n  {l}"; return 1
    IO.println s!"{f}: {ls.length} false theorems rejected"
  return 0
