import Lean

/-!
# Requirements as annotations

`@[req "ENGINE-001"]` marks the declaration that states a requirement. Its doc
comment is the requirement's text. A theorem is a proved requirement, a
definition says what the theorems are about, and a `Tested` names tests.
-/

namespace Findchars

open Lean

/-- A requirement that proofs about the algorithm cannot reach, such as timing,
threads or error texts. `lake exe audit` checks that the named tests exist. -/
structure Tested where
  rust : List String := []
  java : List String := []

/-- Requirement identifiers and the declarations that state them. -/
initialize reqExt : SimplePersistentEnvExtension (String × Name) (Array (String × Name)) ←
  registerSimplePersistentEnvExtension {
    addEntryFn := Array.push
    addImportedFn := fun entries => entries.foldl (· ++ ·) #[]
  }

syntax (name := req) "req" str : attr

initialize registerBuiltinAttribute {
  name := `req
  descr := "states a requirement of the specification"
  applicationTime := .afterCompilation
  add := fun decl stx _ => do
    let `(attr| req $id:str) := stx | throwError "expected a requirement identifier"
    if (← findDocString? (← getEnv) decl).isNone then
      throwError "requirement {id.getString} needs a doc comment on {decl}"
    modifyEnv (reqExt.addEntry · (id.getString, decl))
}

end Findchars
