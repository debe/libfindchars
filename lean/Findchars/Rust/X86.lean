import Findchars.Rust.Loop

/-!
# Instructions that AVX2 and AVX-512 share

For registers of `n` bytes, as the Intel manual defines them.
-/

namespace Findchars.Rust.X86

variable {n : Nat}

/-- `pshufb`: looks up within each 16-byte part; an index with its top bit set
yields zero. -/
def shuffle_epi8 (t idx : Reg n) : Reg n := .of fun i =>
  if (idx.lane i).getLsbD 7 then 0 else t.lane (i / 16 * 16 + (idx.lane i).toNat % 16)

/-- Shifts 16-bit lanes, so bits move between the two bytes of a pair. -/
def srli_epi16 (k : Nat) (a : Reg n) : Reg n := .of fun i =>
  let pair : BitVec 16 := a.lane (i / 2 * 2 + 1) ++ a.lane (i / 2 * 2)
  (pair >>> k).extractLsb' (i % 2 * 8) 8

/-- `movmskb`, or `vpmovb2m`: the top bit of each lane. -/
def movemask (a : Reg n) : BitVec n := ofBits (fun i => (a.lane i).getLsbD 7) n

theorem ones_bit (n i : Nat) (h : i < n) : (BitVec.allOnes n).getLsbD i = true := by
  rw [BitVec.getLsbD_allOnes]; exact decide_eq_true h

theorem nibble_index (b : Byte) (h : b.toNat < 16) : b.getLsbD 7 = false ∧ b.toNat % 16 = b.toNat := by
  refine ⟨?_, Nat.mod_eq_of_lt h⟩
  rw [BitVec.getLsbD, Nat.testBit_eq_decide_div_mod_eq]
  have : b.toNat / 2 ^ 7 = 0 := by omega
  simp [this]

theorem shift_pair (a b : Byte) (r : Nat) (hr : r < 2) :
    (((a ++ b : BitVec 16) >>> 4).extractLsb' (r * 8) 8 : Byte) &&& (15 : Byte) =
      (if r = 0 then b else a) >>> 4 := by
  apply BitVec.eq_of_getLsbD_eq
  intro j hj
  have h15 : (15 : Byte).getLsbD j = decide (j < 4) := by
    have : ∀ j < 8, (15 : Byte).getLsbD j = decide (j < 4) := by decide
    exact this j hj
  rw [BitVec.getLsbD_and, h15, BitVec.getLsbD_extractLsb', BitVec.getLsbD_ushiftRight,
    BitVec.getLsbD_append, BitVec.getLsbD_ushiftRight]
  have : r = 0 ∨ r = 1 := by omega
  by_cases h : j < 4
  · rcases this with rfl | rfl
    · have : 4 + j < 8 := by omega
      simp [hj, h, this]
    · have e : ¬ 4 + (1 * 8 + j) < 8 := by omega
      have e2 : 4 + (1 * 8 + j) - 8 = 4 + j := by omega
      simp only [e, e2, hj, h]; simp
  · have : (if r = 0 then b else a).getLsbD (4 + j) = false := BitVec.getLsbD_of_ge _ _ (by omega)
    simp [h, this]

/-- `srli_epi16::<4>`, then `and 15`: the high nibble of each lane. -/
theorem high_nibble (a : Reg n) (i : Nat) (hi : i < n) :
    (Reg.and (srli_epi16 4 a) (Reg.splat 15)).lane i = a.lane i >>> 4 := by
  unfold Reg.and Reg.splat srli_epi16
  rw [Reg.lane_of _ hi, Reg.lane_of _ hi, Reg.lane_of _ hi]
  simp only
  rw [shift_pair _ _ _ (Nat.mod_lt _ (by decide))]
  have : i % 2 = 0 ∨ i % 2 = 1 := by omega
  rcases this with h | h
  · have : i / 2 * 2 = i := by omega
    simp [h, this]
  · have : i / 2 * 2 + 1 = i := by omega
    simp [h, this]

/-- The first two lookups and their AND, for 16-entry tables repeated in memory. -/
def rawReg (g : Group) (h : n ≤ 64) (v : Reg n) : Reg n :=
  let low := Reg.splat 15
  let lo := shuffle_epi8 (Reg.load g.loMem 0 (by simp [Group.loMem, h])) (Reg.and v low)
  let hi := shuffle_epi8 (Reg.load g.hiMem 0 (by simp [Group.hiMem, h])) (Reg.and (srli_epi16 4 v) low)
  Reg.and lo hi

theorem rawReg_lane (g : Group) (h : n ≤ 64) (h16 : n % 16 = 0) (v : Reg n) (i : Nat) (hi : i < n) :
    (rawReg g h v).lane i = g.raw (v.lane i) := by
  have lo := low_lt (v.lane i)
  have hh := high_lt (v.lane i)
  unfold rawReg shuffle_epi8
  simp only
  rw [Reg.and, Reg.lane_of _ hi, Reg.lane_of _ hi, Reg.lane_of _ hi,
    high_nibble v i hi]
  have e : (Reg.and v (Reg.splat 15)).lane i = v.lane i &&& 15 := by
    unfold Reg.and Reg.splat; rw [Reg.lane_of _ hi, Reg.lane_of _ hi]
  rw [e, (nibble_index _ lo).1, (nibble_index _ hh).1, (nibble_index _ lo).2,
    (nibble_index _ hh).2]
  simp only [Bool.false_eq_true, if_false]
  unfold Reg.load Group.loMem Group.hiMem Group.raw
  rw [Reg.lane_of _ (by omega), Reg.lane_of _ (by omega), getD_map_range _ _ _ (by omega),
    getD_map_range _ _ _ (by omega)]
  have m : ∀ x, x < 16 → (0 + (i / 16 * 16 + x)) % 16 = x % 16 := by intro x hx; omega
  simp only [m _ lo, m _ hh]

end Findchars.Rust.X86
