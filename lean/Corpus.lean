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

def main (args : List String) : IO UInt32 := do
  let [path] := args | IO.eprintln "usage: lake exe corpus <file>"; return 2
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
  return 0
