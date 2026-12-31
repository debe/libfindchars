import Findchars

/-!
# `lake exe audit`

Run it in `lean/`. Fails when

- a declaration rests on anything but Lean's three standard axioms, which also
  catches `sorry` and `native_decide`;
- a requirement is stated twice, or also listed as retired;
- a `Tested` requirement names a test that does not exist;
- code or tests cite a requirement that is not stated.

Prints the requirements, each as proved, defined or tested. With a file name, also
writes them there as JSON, for the website.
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

/-- The constants that `name` mentions, in its type and its value or proof. -/
def mentions (env : Environment) (name : Name) : Array Name :=
  match env.find? name with
  | some info => info.type.getUsedConstants ++ ((info.value? (allowOpaque := true)).map (·.getUsedConstants)).getD #[]
  | none => #[]

/-- The nearest members of `goals` that `name` rests on. -/
partial def reach (env : Environment) (ours : NameSet) (goals : NameSet) (name : Name) :
    StateM (NameSet × Array Name) Unit := do
  for next in mentions env name do
    unless (← get).1.contains next || !ours.contains next do
      modify fun (seen, found) => (seen.insert next, found)
      if goals.contains next then modify fun (seen, found) => (seen, found.push next)
      else reach env ours goals next

/-- The specification as data: the requirements, and the modules they are in. -/
def spec (env : Environment) (ours : Array Name) (reqs : Array (String × Name × String × Tested)) :
    CoreM Json := do
  let module (name : Name) : Name := ((env.getModuleIdxFor? name).bind (env.header.moduleNames[·]?)).getD .anonymous
  let short (m : Name) : String := (m.replacePrefix `Findchars .anonymous).toString
  let ourSet : NameSet := ours.foldl (·.insert ·) {}
  let goals : NameSet := reqs.foldl (fun s (_, n, _) => s.insert n) {}
  let mut items := #[]
  for (id, name, kind, tested) in reqs do
    let uses := ((reach env ourSet goals name).run ({}, #[])).2.2
    let uses := reqs.filterMap fun (i, n, _) => if uses.contains n && n != name then some i else none
    let lines ← findDeclarationRanges? name
    items := items.push <| Json.mkObj [("id", id), ("name", (name.replacePrefix `Findchars .anonymous).toString),
      ("kind", kind), ("module", short (module name)), ("text", ((← findDocString? env name).getD "").trimAscii.toString),
      ("line", (lines.map (·.range.pos.line)).getD 0), ("endLine", (lines.map (·.range.endPos.line)).getD 0),
      ("uses", toJson uses), ("rust", toJson tested.rust), ("java", toJson tested.java)]
  let mut modules := #[]
  for (m, i) in env.header.moduleNames.zipIdx do
    if (`Findchars).isPrefixOf m && m != `Findchars then
      let imports := env.header.moduleData[i]!.imports.filterMap fun i =>
        if (`Findchars).isPrefixOf i.module then some (short i.module) else none
      let doc := ((getModuleDoc? env m).getD #[])[0]?.map (·.doc)
      let count := ours.countP fun n => module n == m
      modules := modules.push <| Json.mkObj [("name", short m), ("imports", toJson imports),
        ("doc", (doc.getD "").trimAscii.toString), ("declarations", count)]
  return Json.mkObj [("requirements", Json.arr items), ("modules", Json.arr modules),
    ("retired", toJson retired), ("declarations", ours.size)]

unsafe def audit (out : Option String) : CoreM UInt32 := do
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
  let mut stated := #[]
  for (id, name) in reqs do
    let some info := env.find? name | continue
    let mut tests : Tested := {}
    let mut kind := "defined"
    if info matches .thmInfo _ then
        proved := proved + 1
        kind := "proved"
      else if info.type.isConstOf ``Tested then
        kind := "tested"
        let tested ← ofExcept (env.evalConst Tested {} name)
        tests := tested
        for test in tested.rust do
          unless contains rust s!"fn {test}(" do problems := problems.push s!"{id}: no Rust test {test}"
        for test in tested.java do
          unless contains java s!"void {test}(" || contains java s!"class {test} " do
            problems := problems.push s!"{id}: no Java test {test}"
    stated := stated.push (id, name, kind, tests)
    IO.println s!"{id}  {kind}  {name}"
  let ids := reqs.toList.map (·.1)
  for id in ids do
    if ids.count id > 1 || retired.any (·.1 == id) then
      problems := problems.push s!"{id} is stated twice or retired"
  for id in cited rust ++ cited java do
    unless ids.contains id do problems := problems.push s!"code cites {id}, which is not stated"
  if let some file := out then IO.FS.writeFile file (← spec env ours stated).pretty
  problems.forM fun p => IO.eprintln p
  IO.println s!"{ours.size} declarations, {reqs.size} requirements ({proved} proved)"
  return if problems.isEmpty then 0 else 1

unsafe def main (args : List String) : IO UInt32 := do
  enableInitializersExecution
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Findchars }] {} (loadExts := true)
  let (code, _) ← (audit args.head?).toIO { fileName := "audit", fileMap := default } { env }
  return code
