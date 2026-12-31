import Findchars.Req

/-! # What a scan must return -/

namespace Findchars

abbrev Byte := BitVec 8

/-- The UTF-8 encoding of a character. -/
def utf8 (c : Char) : List Byte :=
  (String.utf8EncodeChar c).map UInt8.toBitVec

/-- What an engine looks for. -/
inductive Target where
  /-- One or more ASCII bytes that share an identity. -/
  | bytes (set : List Byte)
  /-- One character, matched as its UTF-8 bytes. -/
  | char (c : Char)
  /-- All bytes from `lo` to `hi`, inclusive and unsigned. -/
  | range (lo hi : Byte)

/-- Whether `t` matches at offset `i` of `data`. -/
def Target.matchesAt (t : Target) (data : List Byte) (i : Nat) : Bool :=
  match t with
  | .bytes set => data[i]?.any set.contains
  | .char c => (utf8 c).isPrefixOf (data.drop i)
  | .range lo hi => data[i]?.any fun b => lo ≤ b && b ≤ hi

/-- `find` returns what a naive search returns: for each offset in ascending
order, the offset and the index of the target that matches there. -/
@[req "ENGINE-001"]
def spec (targets : List Target) (data : List Byte) : List (Nat × Nat) :=
  (List.range data.length).filterMap fun i =>
    (targets.findIdx? (·.matchesAt data i)).map (i, ·)

/-- Offsets ascend strictly. -/
@[req "ENGINE-007"]
theorem spec_ascending (targets : List Target) (data : List Byte) :
    (spec targets data).Pairwise (·.1 < ·.1) := by
  unfold spec
  rw [List.pairwise_filterMap]
  refine List.pairwise_lt_range.imp ?_
  intro i j hij a ha b hb
  simp only [Option.map_eq_some_iff] at ha hb
  obtain ⟨_, _, rfl⟩ := ha
  obtain ⟨_, _, rfl⟩ := hb
  exact hij

/-- No match lies at or beyond the end of the input. -/
@[req "ENGINE-003"]
theorem spec_in_bounds (targets : List Target) (data : List Byte) :
    ∀ m ∈ spec targets data, m.1 < data.length := by
  intro m hm
  simp only [spec, List.mem_filterMap, List.mem_range, Option.map_eq_some_iff] at hm
  obtain ⟨i, hi, _, _, rfl⟩ := hm
  exact hi

/-- An empty input has no matches. -/
@[req "ENGINE-015"]
theorem spec_empty (targets : List Target) : spec targets [] = [] := rfl

end Findchars
