import Findchars

/-!
# `lake exe audit`

Run it in `lean/`. Fails when

- a declaration rests on anything but Lean's three standard axioms, which also
  catches `sorry` and `native_decide`;
- a requirement is stated twice, or also listed as retired;
- a `Tested` requirement names a test that does not exist;
- code or tests cite a requirement that is not stated.

Prints the requirements, each as proved, defined or tested.
-/

open Lean Findchars

def standard : List Name := [``propext, ``Classical.choice, ``Quot.sound]

/-- The Rust and Java sources, including tests and benchmarks. -/
def sources (roots : List String) (extension : String) : IO String := do
  let mut text := ""
  for root in roots do
    for file in ← System.FilePath.walkDir root do
      if file.extension == some extension then
        text := text ++ (← IO.FS.readFile file)
  return text

def rustDirs : List String :=
  ["findchars/src", "findchars/tests", "findchars-csv/src", "findchars-csv/tests",
    "findchars-bench/benches"].map ("../rust/" ++ ·)

def javaDirs : List String :=
  ["libfindchars", "libfindchars-csv", "libfindchars-bench"].map fun m => s!"../java/{m}/src"

def contains (text part : String) : Bool := (text.splitOn part).length > 1

/-- The identifiers that `text` cites, such as `[SOLVE-001]`. -/
def cited (text : String) : List String :=
  let start (s : String) := (s.splitOn "]").headD ""
  ((text.splitOn "[").drop 1).map start |>.filter fun s =>
    match s.splitOn "-" with
    | [area, number] => ["ENGINE", "SOLVE", "UTF8", "VPA", "COMP", "CSV", "PERF"].contains area
        && number.length == 3 && number.all Char.isDigit
    | _ => false

unsafe def audit : CoreM UInt32 := do
  let env ← getEnv
  let ours := env.constants.fold (init := #[]) fun names name _ =>
    match env.getModuleIdxFor? name with
    | some i => if (`Findchars).isPrefixOf env.header.moduleNames[i]! then names.push name else names
    | none => names
  let mut problems : Array String := #[]
  for name in ours do
    for ax in (← collectAxioms name).filter (!standard.contains ·) do
      problems := problems.push s!"{name} depends on {ax}"
  let rust ← sources rustDirs "rs"
  let java ← sources javaDirs "java"
  let reqs := (reqExt.getState env).qsort fun a b => a.1 < b.1
  let mut proved := 0
  for (id, name) in reqs do
    let some info := env.find? name | continue
    let kind ← if info matches .thmInfo _ then
        proved := proved + 1
        pure "proved"
      else if info.type.isConstOf ``Tested then
        let tested ← ofExcept (env.evalConst Tested {} name)
        for test in tested.rust do
          unless contains rust s!"fn {test}(" do problems := problems.push s!"{id}: no Rust test {test}"
        for test in tested.java do
          unless contains java s!"void {test}(" || contains java s!"class {test} " do
            problems := problems.push s!"{id}: no Java test {test}"
        pure "tested"
      else pure "defined"
    IO.println s!"{id}  {kind}  {name}"
  let ids := reqs.toList.map (·.1)
  for id in ids do
    if ids.count id > 1 || retired.any (·.1 == id) then
      problems := problems.push s!"{id} is stated twice or retired"
  for id in cited rust ++ cited java do
    unless ids.contains id do problems := problems.push s!"code cites {id}, which is not stated"
  problems.forM fun p => IO.eprintln p
  IO.println s!"{ours.size} declarations, {reqs.size} requirements ({proved} proved)"
  return if problems.isEmpty then 0 else 1

unsafe def main : IO UInt32 := do
  enableInitializersExecution
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Findchars }] {} (loadExts := true)
  let (code, _) ← audit.toIO { fileName := "audit", fileMap := default } { env }
  return code
