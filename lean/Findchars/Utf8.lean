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

/-- Only the bytes after the first of a character look like `10xxxxxx`. -/
def isContinuation (b : Byte) : Bool := b &&& 0xC0 == 0x80

theorem continuation_low : ∀ x : Byte, isContinuation (x &&& 0x3f ||| 0x80) = true := by decide
theorem lead_2 : ∀ x : Byte, isContinuation (x &&& 0x1f ||| 0xc0) = false := by decide
theorem lead_3 : ∀ x : Byte, isContinuation (x &&& 0x0f ||| 0xe0) = false := by decide
theorem lead_4 : ∀ x : Byte, isContinuation (x &&& 0x07 ||| 0xf0) = false := by decide
theorem lead_1 : ∀ x : Byte, x < 128 → isContinuation x = false := by decide

theorem utf8_shape (c : Char) :
    ∃ b l, utf8 c = b :: l ∧ isContinuation b = false ∧ ∀ x ∈ l, isContinuation x = true := by
  have pos := c.utf8Size_pos
  have le := c.utf8Size_le_four
  have cases : c.utf8Size = 1 ∨ c.utf8Size = 2 ∨ c.utf8Size = 3 ∨ c.utf8Size = 4 := by omega
  rcases cases with s | s | s | s
  · obtain ⟨b, e, lt⟩ := utf8_ascii c (by simp [isAscii, s])
    exact ⟨b, [], e, lead_1 b lt, by simp⟩
  · refine ⟨_, _, by rw [utf8, String.utf8EncodeChar_eq_cons_cons s]; rfl, lead_2 _, ?_⟩
    intro x hx
    rw [List.mem_singleton.mp hx]; exact continuation_low _
  · refine ⟨_, _, by rw [utf8, String.utf8EncodeChar_eq_cons_cons_cons s]; rfl, lead_3 _, ?_⟩
    simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false]
    rintro x (rfl | rfl) <;> exact continuation_low _
  · refine ⟨_, _, by rw [utf8, String.utf8EncodeChar_eq_cons_cons_cons_cons s]; rfl, lead_4 _, ?_⟩
    simp only [List.map_cons, List.map_nil, List.mem_cons, List.not_mem_nil, or_false]
    rintro x (rfl | rfl | rfl) <;> exact continuation_low _

/-- In valid UTF-8, a character matches exactly where it occurs in the text, and
never inside another character. -/
@[req "UTF8-003"]
theorem match_iff_occurs (c : Char) (text : List Char) (i : Nat) :
    (Target.char c).matchesAt (text.flatMap utf8) i = true ↔
      ∃ before after, text = before ++ c :: after ∧ i = (before.flatMap utf8).length := by
  simp only [Target.matchesAt, List.isPrefixOf_iff_prefix]
  obtain ⟨b, l, hc, hb, _⟩ := utf8_shape c
  constructor
  · induction text generalizing i with
    | nil => intro h; simp [hc] at h
    | cons d text ih =>
      intro h
      rw [List.flatMap_cons] at h
      by_cases h0 : i = 0
      · subst h0
        have := utf8_unique c d _ h (List.prefix_append _ _)
        exact ⟨[], text, by simp [this], rfl⟩
      · by_cases hi : i < (utf8 d).length
        · exfalso
          obtain ⟨b', l', hd, _, tail⟩ := utf8_shape d
          obtain ⟨r, hr⟩ := h
          have first : (utf8 d ++ text.flatMap utf8)[i]? = some b := by
            rw [← List.head?_drop, ← hr, hc]; rfl
          rw [List.getElem?_append_left hi, List.getElem?_eq_getElem hi] at first
          have mem : b ∈ l' := by
            obtain ⟨k, rfl⟩ : ∃ k, i = k + 1 := ⟨i - 1, by omega⟩
            simp only [hd, List.getElem_cons_succ, Option.some.injEq] at first
            exact first ▸ List.getElem_mem _
          rw [tail b mem] at hb; cases hb
        · have e : i = (utf8 d).length + (i - (utf8 d).length) := by omega
          rw [e, ← List.drop_drop, List.drop_left] at h
          obtain ⟨before, after, rfl, hlen⟩ := ih _ h
          exact ⟨d :: before, after, rfl, by rw [List.flatMap_cons, List.length_append]; omega⟩
  · rintro ⟨before, after, rfl, rfl⟩
    rw [List.flatMap_append, List.drop_left, List.flatMap_cons]
    exact List.prefix_append _ _

end Findchars
