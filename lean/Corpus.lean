import Findchars.Correct

/-!
# `lake exe corpus`

Writes test cases whose results come from `expected`, the definition that the
final theorems are about. Rust and Java must reproduce them on every backend.

One case is a `case` line, `target` lines and `data` lines with their matches:

    case <quote index or ->
    bytes <hex> | char <code point> | range <hex> <hex>
    data <hex> = <offset>:<target> …
-/

open Findchars

def hex (b : Byte) : String :=
  let digit (n : Nat) := (Nat.digitChar n).toString
  digit (b.toNat / 16) ++ digit (b.toNat % 16)

def hexes (l : List Byte) : String := String.join (l.map hex)

structure Case where
  targets : List Target
  quote : Option Nat := none

def ascii (s : String) : List Byte := s.toList.map fun c => BitVec.ofNat 8 c.toNat

def cases : List Case := [
  ⟨[.bytes (ascii ",")], none⟩,
  ⟨[.bytes [0]], none⟩,
  ⟨[.range 0 0xFF], none⟩,
  ⟨[.bytes [0], .range 1 0x1F, .range 0x7F 0x9F], none⟩,
  ⟨[.char 'é', .char 'Ʃ'], none⟩,
  ⟨[.char 'é', .char 'è', .bytes (ascii "e")], none⟩,
  ⟨[.char '😀', .char '😁', .char '€', .char 'é'], none⟩,
  ⟨[.char 'à', .char 'á', .char 'â', .char 'ã', .char 'ä', .char '€', .char '😀'], none⟩,
  ⟨[.bytes (ascii "\t\n\r "), .bytes (ascii "()[]{}"), .range 0x30 0x39, .char '€'], none⟩,
  ⟨[.bytes (ascii "\""), .bytes (ascii ","), .bytes (ascii "\n")], some 0⟩,
  ⟨[.bytes (ascii ","), .char '€', .bytes (ascii "'\"")], some 2⟩,
  ⟨[.bytes (ascii ","), .char 'é'], some 1⟩,
  ⟨[.range 0x80 0x8F, .char '√'], none⟩ ]

/-- Bytes that match, almost match, or bound a range. -/
def likely (c : Case) : List Byte :=
  [0, 0x7F, 0x80, 0xFF, 0x61] ++ c.targets.flatMap fun
    | .bytes set => set
    | .char ch => utf8 ch
    | .range lo hi => [lo - 1, lo, hi, hi + 1]

def next (seed : UInt64) : UInt64 :=
  let s := seed ^^^ (seed <<< 13)
  let s := s ^^^ (s >>> 7)
  s ^^^ (s <<< 17)

/-- `n` random bytes, with whole characters mixed in. -/
def randomData (c : Case) (seed : UInt64) (n : Nat) : List Byte × UInt64 := Id.run do
  let pool := (likely c).toArray
  let chars := (c.targets.filterMap Target.multi).toArray
  let mut seed := seed
  let mut out : Array Byte := #[]
  while out.size < n do
    seed := next seed
    let r := (seed >>> 32).toNat
    if r % 4 == 0 ∧ chars.size > 0 then
      out := out ++ (utf8 chars[r / 4 % chars.size]!).toArray
    else if r % 4 == 1 then out := out.push (BitVec.ofNat 8 (r / 4))
    else out := out.push pool[r / 4 % pool.size]!
  return (out.toList.take n, seed)

/-- Lengths around every multiple of a vector and its look-ahead. -/
def lengths : List Nat :=
  [0, 1, 2, 3, 15, 16, 17, 18, 19, 20, 31, 32, 33, 35, 36, 63, 64, 65, 66, 67, 68, 127, 128, 131, 200]

/-! ## Automata -/

open Pushdown in
/-- A random automaton in which every state has a rule. -/
def randomAutomaton (seed : UInt64) (states symbols targets : Nat) : Automaton × UInt64 := Id.run do
  let mut seed := seed
  let mut rules : Array Rule := #[]
  for q in List.range states do
    for t in List.range targets do
      let whens := [When.always, .empty] ++ (List.range symbols).map When.top
      for w in whens do
        seed := next seed
        let r := (seed >>> 20).toNat
        -- About half of the cases have a rule.
        if r % 2 == 0 then
          let push := if r / 2 % 3 == 0 && !(w matches .top _) then some (r / 8 % symbols) else none
          rules := rules.push ⟨q, .target t, r / 64 % states, w, push, r / 1024 % 4 != 0⟩
    seed := next seed
    let r := (seed >>> 20).toNat
    if r % 4 != 0 then rules := rules.push ⟨q, .otherwise, r / 8 % states, .always, none, r / 64 % 2 == 0⟩
    if r % 4 <= 1 then rules := rules.push ⟨q, .plain, r / 128 % states, .always, none, true⟩
  return (⟨states, symbols, targets, 0, rules.toList⟩, seed)

open Pushdown in
def showRule (r : Rule) : String :=
  let on := match r.on with | .target t => toString t | .otherwise => "otherwise" | .plain => "plain"
  let w := match r.when with | .always => "-" | .empty => "empty" | .top g => s!"{g}"
  s!"rule {r.state} {on} {r.to} {w} {(r.push.map toString).getD "-"} {if r.keep then "keep" else "discard"}\n"

open Pushdown in
/-- What `walk` says, for random automata. -/
def automata (path : String) : IO Unit := do
  let mut seed : UInt64 := 0xD1B54A32D192ED03
  let mut out := "# Written by `lake exe corpus`. Do not edit.\n"
  for n in List.range 60 do
    let bytes := ascii "[],\"" |>.take (1 + n % 4)
    let c : Case := ⟨bytes.map fun b => .bytes [b], if n % 5 == 4 then some 0 else none⟩
    let (a, s) := randomAutomaton seed (1 + n % 7) (1 + n / 7 % 3) c.targets.length
    seed := s
    out := out ++ s!"case {(c.quote.map toString).getD "-"}\n"
    for b in bytes do out := out ++ s!"bytes {hex b}\n"
    for r in a.rules do out := out ++ showRule r
    for len in [0, 1, 5, 15, 16, 17, 33, 64, 65, 130] do
      for _ in List.range 3 do
        let (data, s) := randomData c seed len
        seed := s
        let (ms, ending) := walk a 0 [] 0 (matchesAt c.targets c.quote data)
        let ms := ms.map fun m => s!" {m.1}:{m.2}"
        let ending := match ending with
          | .finished q d => s!"finished {q} {d}"
          | .unexpected p => s!"unexpected {p}"
          | .tooDeep p => s!"too-deep {p}"
        out := out ++ s!"data {hexes data} ={String.join ms} ; {ending}\n"
  IO.FS.writeFile path out

def main (args : List String) : IO UInt32 := do
  let [path, automataPath] := args
    | IO.eprintln "usage: lake exe corpus <scan file> <automaton file>"; return 2
  let mut seed : UInt64 := 0x9E3779B97F4A7C15
  let mut out := "# Written by `lake exe corpus`. Do not edit.\n"
  for c in cases do
    unless valid c.targets do throw <| IO.userError "invalid case"
    out := out ++ s!"case {(c.quote.map toString).getD "-"}\n"
    for t in c.targets do
      out := out ++ (match t with
        | .bytes set => s!"bytes {hexes set}\n"
        | .char ch => s!"char {ch.toNat}\n"
        | .range lo hi => s!"range {hex lo} {hex hi}\n")
    for n in lengths do
      let (data, s) := randomData c seed n
      seed := s
      let ms := (expected c.targets c.quote data).map fun m => s!" {m.1}:{m.2}"
      out := out ++ s!"data {hexes data} ={String.join ms}\n"
  IO.FS.writeFile path out
  automata automataPath
  return 0
