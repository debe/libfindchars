import Findchars

/-!
# `lake exe audit`

Fails when a theorem rests on anything but Lean's three standard axioms, which
also catches `sorry` and `native_decide`, or when a requirement is stated twice.
Prints the requirements and the final theorems.
-/

open Lean Findchars

def standard : List Name := [``propext, ``Classical.choice, ``Quot.sound]

def final : List Name :=
  [``neon_correct, ``avx2_correct, ``avx512_correct, ``portable_correct, ``jvm_correct]

def audit : CoreM UInt32 := do
  let env ← getEnv
  let ours := env.constants.fold (init := #[]) fun names name _ =>
    match env.getModuleIdxFor? name with
    | some i => if (`Findchars).isPrefixOf env.header.moduleNames[i]! then names.push name else names
    | none => names
  let mut bad := 0
  for name in ours do
    for ax in (← collectAxioms name).filter (!standard.contains ·) do
      IO.eprintln s!"{name} depends on {ax}"
      bad := bad + 1
  let reqs := (reqExt.getState env).qsort fun a b => a.1 < b.1
  for (id, name) in reqs do
    IO.println s!"{id}  {name}"
  for i in [1:reqs.size] do
    if reqs[i]!.1 == reqs[i - 1]!.1 then
      IO.eprintln s!"{reqs[i]!.1} is stated twice"
      bad := bad + 1
  IO.println s!"{ours.size} declarations, {reqs.size} requirements, final theorems: {final}"
  return if bad == 0 then 0 else 1

unsafe def main : IO UInt32 := do
  enableInitializersExecution
  initSearchPath (← findSysroot)
  let env ← importModules #[{ module := `Findchars }] {} (loadExts := true)
  let (code, _) ← audit.toIO { fileName := "audit", fileMap := default } { env }
  return code
