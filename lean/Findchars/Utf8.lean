import Findchars.Spec

/-! # UTF-8 facts the engine relies on -/

namespace Findchars

theorem utf8_length (c : Char) : (utf8 c).length = c.utf8Size := by simp [utf8]

theorem utf8_length_le (c : Char) : (utf8 c).length ≤ 4 := by
  rw [utf8_length]; exact c.utf8Size_le_four

theorem utf8_length_pos (c : Char) : 0 < (utf8 c).length := by
  rw [utf8_length]; exact c.utf8Size_pos

/-- A character with a one-byte encoding. -/
def isAscii (c : Char) : Bool := c.utf8Size == 1

theorem or_high (a b : Byte) (h : b.getLsbD 7 = true) : 128 ≤ a ||| b := by
  have : (a ||| b).getLsbD 7 = true := by simp [h]
  rw [BitVec.le_def]
  have h2 : (a ||| b).toNat.testBit 7 = true := this
  exact Nat.ge_two_pow_of_testBit h2

/-- Every byte of a multi-byte character is at least 0x80. -/
theorem utf8_high (c : Char) (h : isAscii c = false) : ∀ b ∈ utf8 c, (128 : Byte) ≤ b := by
  have pos := c.utf8Size_pos
  have le := c.utf8Size_le_four
  have ne : c.utf8Size ≠ 1 := by simpa [isAscii] using h
  intro b hb
  have cases : c.utf8Size = 2 ∨ c.utf8Size = 3 ∨ c.utf8Size = 4 := by omega
  rcases cases with s | s | s
  · rw [utf8, String.utf8EncodeChar_eq_cons_cons s] at hb
    simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false,
      UInt8.toBitVec_or] at hb
    rcases hb with rfl | rfl <;> exact or_high _ _ (by decide)
  · rw [utf8, String.utf8EncodeChar_eq_cons_cons_cons s] at hb
    simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false,
      UInt8.toBitVec_or] at hb
    rcases hb with rfl | rfl | rfl <;> exact or_high _ _ (by decide)
  · rw [utf8, String.utf8EncodeChar_eq_cons_cons_cons_cons s] at hb
    simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false,
      UInt8.toBitVec_or] at hb
    rcases hb with rfl | rfl | rfl | rfl <;> exact or_high _ _ (by decide)

/-- The encoding of an ASCII character is one byte below 0x80. -/
theorem utf8_ascii (c : Char) (h : isAscii c = true) : ∃ b, utf8 c = [b] ∧ b < 128 := by
  have s : c.utf8Size = 1 := by simpa [isAscii] using h
  refine ⟨c.val.toUInt8.toBitVec, by rw [utf8, String.utf8EncodeChar_eq_singleton s]; rfl, ?_⟩
  have : c.val.toNat ≤ 127 := by
    unfold Char.utf8Size at s
    simp only at s
    split at s
    · next hle => exact hle
    · split at s
      · cases s
      · split at s <;> cases s
  rw [BitVec.lt_def]
  show c.val.toUInt8.toNat < 128
  rw [UInt32.toNat_toUInt8]
  omega

/-- No encoding is a prefix of another, so at most one character starts at an offset. -/
theorem utf8_unique (a b : Char) (l : List Byte) (ha : utf8 a <+: l) (hb : utf8 b <+: l) :
    a = b := by
  have dec : ∀ c : Char, utf8 c <+: l →
      ByteArray.utf8DecodeChar? (l.map UInt8.ofBitVec).toByteArray 0 = some c := by
    rintro c ⟨r, rfl⟩
    rw [List.map_append, utf8, List.map_map]
    have : (UInt8.ofBitVec ∘ UInt8.toBitVec) = id := rfl
    rw [this, List.map_id, List.toByteArray_append]
    exact ByteArray.utf8DecodeChar?_utf8EncodeChar_append
  exact Option.some.inj ((dec a ha).symm.trans (dec b hb))

end Findchars
