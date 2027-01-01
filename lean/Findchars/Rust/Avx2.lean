import Findchars.Rust.X86

/-!
# AVX2

Models `rust/findchars/src/kernel/avx2.rs`.
-/

namespace Findchars.Rust.Avx2

open X86

abbrev Y := Reg 32

def sub_epi8 (a b : Y) : Y := .of fun i => a.lane i - b.lane i
/-- Unsigned addition that stops at 255. -/
def adds_epu8 (a b : Y) : Y := .of fun i =>
  BitVec.ofNat 8 (min 255 ((a.lane i).toNat + (b.lane i).toNat))
def cmpeq_epi8 : Y → Y → Y := .compare fun a b => a == b
/-- Signed comparison. -/
def cmpgt_epi8 : Y → Y → Y := .compare fun a b => decide (b.toInt < a.toInt)
def max_epu8 (a b : Y) : Y := .of fun i => if a.lane i < b.lane i then b.lane i else a.lane i
def min_epu8 (a b : Y) : Y := .of fun i => if a.lane i < b.lane i then a.lane i else b.lane i
/-- `_mm256_permute2x128_si256::<0x08>(a, a)`: the low half moves up, zeroes follow. -/
def permute_08 (a : Y) : Y := .of fun i => if i < 16 then 0 else a.lane (i - 16)
/-- Shifts each 32-byte pair of 16-byte parts, `a` above `b`, down by `k` bytes. -/
def alignr_epi8 (k : Nat) (a b : Y) : Y := .of fun i =>
  if i % 16 + k < 16 then b.lane (i / 16 * 16 + (i % 16 + k))
  else a.lane (i / 16 * 16 + (i % 16 + k - 16))

/-! ## `impl Simd for Avx2` -/

def lookup (v : Y) (g : Group) : Y :=
  let bias := Reg.splat 0x70
  let raw := rawReg g (by decide) v
  let upper := sub_epi8 raw (Reg.splat 16)
  Reg.or
    (shuffle_epi8 (Reg.load (g.cleanMem 32) 0 (by simp [Group.cleanMem])) (adds_epu8 raw bias))
    (shuffle_epi8 (Reg.load (g.cleanMem 32) 32 (by simp [Group.cleanMem])) (adds_epu8 upper bias))

def up (k : Nat) (v : Y) : Y := alignr_epi8 k v (permute_08 v)

def shiftXor (d : Nat) (m : Y) : Y := Reg.xor m (up (16 - d) m)

def prefixXor (m : Y) : Y :=
  let m := shiftXor 8 (shiftXor 4 (shiftXor 2 (shiftXor 1 m)))
  Reg.xor m (permute_08 m)

def bits (v : Y) : BitVec 64 := (~~~movemask (cmpeq_epi8 v (Reg.splat 0))).setWidth 64

/-! ## Lemmas -/

theorem index_low (r : Byte) :
    (BitVec.ofNat 8 (min 255 (r.toNat + 0x70))).getLsbD 7 = decide (16 ≤ r.toNat) ∧
      (r.toNat < 16 → (BitVec.ofNat 8 (min 255 (r.toNat + 0x70))).toNat % 16 = r.toNat) := by
  have := r.isLt
  constructor
  · rw [BitVec.getLsbD, BitVec.toNat_ofNat, Nat.testBit_eq_decide_div_mod_eq]
    exact decide_eq_decide.mpr (by omega)
  · intro h; rw [BitVec.toNat_ofNat]; omega

theorem sub_16 (r : Byte) : (r - 16).toNat = if 16 ≤ r.toNat then r.toNat - 16 else r.toNat + 240 := by
  have := r.isLt
  rw [BitVec.toNat_sub, show (16 : Byte).toNat = 16 from rfl]
  split <;> omega

theorem lookup_lane (v : Y) (g : Group) (h : g.check 32 = true) (i : Nat) (hi : i < 32) :
    (lookup v g).lane i = g.wanted (v.lane i) := by
  rw [← (Group.lookup_correct h (v.lane i)).2]
  unfold lookup Group.lookupZeroing
  simp only
  unfold Reg.or shuffle_epi8 adds_epu8 sub_epi8 Reg.splat
  simp only [Reg.lane_of _ hi, rawReg_lane g (by decide) (by decide) v i hi]
  generalize g.raw (v.lane i) = r
  have h70 : (0x70 : Byte).toNat = 0x70 := rfl
  have a := index_low r
  have b := index_low (r - 16)
  have s := sub_16 r
  have := r.isLt
  rw [h70, a.1, b.1]
  by_cases h1 : r.toNat < 16
  · have h2 : 16 ≤ (r - 16).toNat := by rw [s, if_neg (by omega)]; omega
    have h3 : r.toNat < 32 := by omega
    have h4 : ¬ 16 ≤ r.toNat := by omega
    simp only [h2, h3, h4, decide_true, decide_false, Bool.false_eq_true, if_true, if_false, a.2 h1]
    unfold Reg.load Group.cleanMem
    rw [Reg.lane_of _ (by omega), getD_map_range _ _ _ (by omega)]
    have e : (0 + (i / 16 * 16 + r.toNat)) / 32 * 16 + (0 + (i / 16 * 16 + r.toNat)) % 16 =
        r.toNat := by omega
    simp only [if_true, e, BitVec.ofNat_toNat, BitVec.setWidth_eq]
    simp
  · by_cases h2 : r.toNat < 32
    · have h3 : (r - 16).toNat = r.toNat - 16 := by rw [s, if_pos (by omega)]
      have h4 : (r - 16).toNat < 16 := by omega
      have h5 : ¬ 16 ≤ (r - 16).toNat := by omega
      have h6 : 16 ≤ r.toNat := by omega
      simp only [h2, h5, h6, decide_true, decide_false, Bool.false_eq_true, if_true, if_false, b.2 h4]
      unfold Reg.load Group.cleanMem
      rw [Reg.lane_of _ (by omega), getD_map_range _ _ _ (by omega)]
      have e : (32 + (i / 16 * 16 + (r - 16).toNat)) / 32 * 16 +
          (32 + (i / 16 * 16 + (r - 16).toNat)) % 16 = r.toNat := by omega
      simp only [if_true, e, BitVec.ofNat_toNat, BitVec.setWidth_eq]
      simp
    · have h3 : 16 ≤ r.toNat := by omega
      have h4 : 16 ≤ (r - 16).toNat := by rw [s, if_pos (by omega)]; omega
      simp only [h2, h3, h4, decide_true, if_true, if_false]; simp

/-- `up` moves all lanes up by `16 - k`, across the middle too. -/
theorem up_lane (d : Nat) (h0 : 0 < d) (hd : d ≤ 16) (m : Y) (i : Nat) (hi : i < 32) :
    (up (16 - d) m).lane i = if d ≤ i then m.lane (i - d) else 0 := by
  unfold up alignr_epi8 permute_08
  rw [Reg.lane_of _ hi]
  by_cases h : i % 16 + (16 - d) < 16
  · rw [if_pos h, Reg.lane_of _ (by omega)]
    by_cases h' : i < 16
    · rw [if_pos (by omega), if_neg (by omega)]
    · rw [if_neg (by omega), if_pos (by omega)]
      congr 1; omega
  · rw [if_neg h, if_pos (by omega)]
    congr 1; omega

theorem shiftXor_lane {d : Nat} (h0 : 0 < d) (hd : d ≤ 16) {m : Y} {t : Nat → Bool}
    (h : ∀ i < 32, m.lane i = ofBool (t i)) (i : Nat) (hi : i < 32) :
    (shiftXor d m).lane i = ofBool (t i ^^ (decide (d ≤ i) && t (i - d))) := by
  unfold shiftXor Reg.xor
  rw [Reg.lane_of _ hi, up_lane d h0 hd m i hi, h i hi]
  by_cases hc : d ≤ i
  · rw [if_pos hc, h _ (by omega)]; simp [hc]
  · rw [if_neg hc]; simp [hc]

theorem prefixXor_lane (m : Mask 32) (i : Nat) (hi : i < 32) :
    (prefixXor m.1).lane i = ofBool (parity m.truth i) := by
  have h1 : ∀ i < 32, (shiftXor 1 m.1).lane i = ofBool (window m.truth 2 i) := by
    intro i hi
    rw [shiftXor_lane (by omega) (by omega) (t := window m.truth 1) (by
      intro j _; rw [lane_eq_ofBool]; simp [window]) i hi, window_double]
  have h2 : ∀ i < 32, (shiftXor 2 (shiftXor 1 m.1)).lane i = ofBool (window m.truth 4 i) := by
    intro i hi; rw [shiftXor_lane (by omega) (by omega) h1 i hi, window_double]
  have h3 : ∀ i < 32, (shiftXor 4 (shiftXor 2 (shiftXor 1 m.1))).lane i =
      ofBool (window m.truth 8 i) := by
    intro i hi; rw [shiftXor_lane (by omega) (by omega) h2 i hi, window_double]
  have h4 : ∀ i < 32, (shiftXor 8 (shiftXor 4 (shiftXor 2 (shiftXor 1 m.1)))).lane i =
      ofBool (window m.truth 16 i) := by
    intro i hi; rw [shiftXor_lane (by omega) (by omega) h3 i hi, window_double]
  unfold prefixXor
  simp only
  rw [Reg.xor, Reg.lane_of _ hi, permute_08, Reg.lane_of _ hi, h4 i hi,
    ← window_eq_parity m.truth 32 i hi, ← window_double m.truth 16 i]
  by_cases hc : i < 16
  · have : ¬ 16 ≤ i := by omega
    simp [hc, this]
  · have : 16 ≤ i := by omega
    rw [if_neg hc, h4 _ (by omega)]; simp [this]

theorem within_lane (v lo hi : Y) : ∀ i < 32,
    (Reg.and (cmpeq_epi8 (max_epu8 v lo) v) (cmpeq_epi8 (min_epu8 v hi) v)).lane i =
      ofBool (decide (lo.lane i ≤ v.lane i) && decide (v.lane i ≤ hi.lane i)) := by
  intro i h
  unfold Reg.and cmpeq_epi8 max_epu8 min_epu8
  rw [Reg.lane_of _ h, Reg.lane_compare _ _ _ i h, Reg.lane_compare _ _ _ i h, Reg.lane_of _ h,
    Reg.lane_of _ h, ofBool_and]
  congr 1
  generalize v.lane i = x; generalize lo.lane i = l; generalize hi.lane i = u
  congr 1
  · rw [Bool.eq_iff_iff, beq_iff_eq, decide_eq_true_eq]
    split
    · next h => rw [BitVec.lt_def] at h; rw [BitVec.le_def]
                exact ⟨fun e => by rw [e]; omega, fun e => by omega⟩
    · next h => rw [BitVec.lt_def] at h; rw [BitVec.le_def]
                exact ⟨fun _ => by omega, fun _ => rfl⟩
  · rw [Bool.eq_iff_iff, beq_iff_eq, decide_eq_true_eq]
    split
    · next h => rw [BitVec.lt_def] at h; rw [BitVec.le_def]
                exact ⟨fun _ => by omega, fun _ => rfl⟩
    · next h => rw [BitVec.lt_def] at h; rw [BitVec.le_def]
                exact ⟨fun e => by rw [e]; omega, fun e => BitVec.eq_of_toNat_eq (by omega)⟩

theorem ascii_lane (v : Y) : ∀ i < 32, (cmpgt_epi8 v (Reg.splat 0xFF)).lane i =
    ofBool (decide (v.lane i < 128)) := by
  intro i h
  unfold cmpgt_epi8 Reg.splat
  rw [Reg.lane_compare _ _ _ i h, Reg.lane_of _ h]
  congr 1
  apply decide_eq_decide.mpr
  rw [BitVec.lt_def, show (0xFF : Byte).toInt = -1 from rfl, BitVec.toInt_eq_toNat_cond,
    show (128 : Byte).toNat = 128 from rfl]
  have := (v.lane i).isLt
  split <;> omega

theorem movemask_bit (m : Mask 32) (i : Nat) (hi : i < 32) :
    (movemask m.1).getLsbD i = m.truth i := by
  unfold movemask
  rw [getLsbD_ofBits, lane_eq_ofBool]
  simp only [hi, decide_true, Bool.true_and]
  cases m.truth i <;> decide

theorem not_lane (a : Mask 32) : ∀ i < 32,
    (Reg.xor a.1 (Reg.splat 0xFF)).lane i = ofBool (!a.truth i) := by
  intro i hi
  unfold Reg.xor Reg.splat
  rw [Reg.lane_of _ hi, Reg.lane_of _ hi, lane_eq_ofBool]
  cases a.truth i <;> decide

/-- `_mm256_testz_si256`: whether `a & b` is zero. -/
def testz (a b : Y) : Bool := (List.range 32).all fun i => a.lane i &&& b.lane i == 0

/-- `_mm_loadl_epi64` of `PACK[mask]`: 8 bytes, then zeroes. -/
def loadl_pack (mask : Nat) : Reg 16 := .of fun i => if i < 8 then packTable mask i else 0
/-- `_mm_srli_si128`: moves the lanes down by `k`. -/
def srli_si128 (k : Nat) (a : Reg 16) : Reg 16 := .of fun i => a.lane (i + k)
/-- `_mm256_castsi256_si128` and `_mm256_extracti128_si256::<1>`. -/
def half (v : Y) (h : Nat) : Reg 16 := .of fun i => v.lane (16 * h + i)
/-- `_mm256_cvtepu8_epi64`: the lowest 4 bytes as numbers. -/
def cvtepu8_epi64 (a : Reg 16) : Nat → Nat := fun i => (a.lane i).toNat

def eight (v : Y) (k : Nat) : Reg 16 :=
  let half := if k < 2 then half v 0 else half v 1
  if k % 2 = 0 then half else srli_si128 8 half

/-- Positions are numbers, because no input has 2^64 bytes. -/
def pack (v : Y) (k mask base : Nat) : Room (Nat × Byte) :=
  let index := loadl_pack mask
  let packed := shuffle_epi8 (eight v k) index
  let low := cvtepu8_epi64 index
  let high := cvtepu8_epi64 (srli_si128 4 index)
  fun i => (if i < 4 then base + low i else base + high (i - 4), packed.lane i)

theorem eight_lane (v : Y) (k j : Nat) (hk : k < 4) (hj : j < 8) :
    (eight v k).lane j = v.lane (8 * k + j) := by
  have : k = 0 ∨ k = 1 ∨ k = 2 ∨ k = 3 := by omega
  rcases this with rfl | rfl | rfl | rfl <;>
    simp [eight, half, srli_si128, Reg.lane_of, show j < 16 by omega, show j + 8 < 16 by omega] <;>
    congr 1 <;> omega

theorem pack_spec (v : Y) : Packs 32 v.lane (pack v) := by
  intro k hk mask base i hi
  have lt := picked_lt mask i
  have index : ∀ j < 8, (loadl_pack mask).lane j = packTable mask j := fun j hj => by
    rw [loadl_pack, Reg.lane_of _ (by omega), if_pos hj]
  have n := nibble_index (packTable mask i) (by rw [packTable_toNat]; omega)
  simp only [pack]
  refine Prod.ext ?_ ?_
  · simp only [cvtepu8_epi64]
    split
    · rw [index i hi, packTable_toNat]
    · rw [srli_si128, Reg.lane_of _ (by omega), Nat.sub_add_cancel (by omega), index i hi,
        packTable_toNat]
  · simp only [shuffle_epi8]
    rw [Reg.lane_of _ (by omega), index i hi, n.1, n.2, packTable_toNat]
    rw [if_neg (by decide), show i / 16 * 16 = 0 by omega, Nat.zero_add,
      eight_lane v k _ (by omega) lt]

def isa : Isa where
  W := 32
  V := Y
  M := Mask 32
  lane := Reg.lane
  truth := Mask.truth
  load := Reg.load
  splat := Reg.splat
  or := Reg.or
  lookup := lookup
  eq a b := .of (cmpeq_epi8 a b) _ (Reg.lane_compare _ a b)
  within v lo hi := .of (Reg.and (cmpeq_epi8 (max_epu8 v lo) v) (cmpeq_epi8 (min_epu8 v hi) v)) _
    (within_lane v lo hi)
  ascii v := .of (cmpgt_epi8 v (Reg.splat 0xFF)) _ (ascii_lane v)
  both a b := .of (Reg.and a.1 b.1) _ (Mask.and_lane a b)
  either a b := .of (Reg.or a.1 b.1) _ (Mask.or_lane a b)
  not a := .of (Reg.xor a.1 (Reg.splat 0xFF)) _ (not_lane a)
  keep m v := Reg.and m.1 v
  all m := movemask m.1 == BitVec.allOnes 32
  any m := movemask m.1 != 0
  last m := (movemask m.1).getLsbD 31
  prefixXor m := .of (prefixXor m.1) _ (prefixXor_lane m)
  emit v base := emitPacked 32 (pack v) (!testz v v) (bits v) base

theorem bits_spec (v : Y) (j : Nat) :
    (bits v).getLsbD j = (decide (j < 32) && v.lane j != 0) := by
  unfold bits movemask
  rw [BitVec.getLsbD_setWidth, BitVec.getLsbD_not, getLsbD_ofBits]
  by_cases h : j < 32
  · have h' : j < 64 := by omega
    unfold cmpeq_epi8 Reg.splat
    rw [Reg.lane_compare _ _ _ j h, Reg.lane_of _ h, getLsbD_ofBool _ _ (by decide)]
    simp [h, h', bne]
  · simp [h]

theorem lawful : isa.Lawful where
  pos := by decide
  le := by decide
  load mem off _ _ hi := Reg.lane_of (n := 32) (fun i => mem.getD (off + i) 0) hi
  splat b _ hi := Reg.lane_of (n := 32) (fun _ => b) hi
  or a b _ hi := Reg.lane_of (n := 32) (fun i => a.lane i ||| b.lane i) hi
  lookup v g h i hi := lookup_lane v g h i hi
  eq a b i hi := Mask.truth_of (h := Reg.lane_compare (n := 32) _ a b) i hi
  within v lo hi' i hi := Mask.truth_of (h := within_lane v lo hi') i hi
  ascii v i hi := Mask.truth_of (h := ascii_lane v) i hi
  both a b i hi := Mask.truth_of (h := Mask.and_lane (n := 32) a b) i hi
  either a b i hi := Mask.truth_of (h := Mask.or_lane (n := 32) a b) i hi
  not a i hi := Mask.truth_of (h := not_lane a) i hi
  keep m v i hi := Mask.keep_lane (n := 32) m v i hi
  all m := by
    show (movemask m.1 == BitVec.allOnes 32) = true ↔ ∀ i < 32, m.truth i = true
    rw [beq_iff_eq]
    constructor
    · intro h i hi
      rw [← movemask_bit m i hi, h]; exact ones_bit 32 i hi
    · intro h
      apply BitVec.eq_of_getLsbD_eq
      intro i hi
      rw [movemask_bit m i hi, h i hi]; exact (ones_bit 32 i hi).symm
  any m := by
    show (movemask m.1 != 0) = true ↔ ∃ i < 32, m.truth i = true
    rw [bne_iff_ne]
    constructor
    · intro h
      apply Classical.byContradiction
      intro no
      apply h
      apply BitVec.eq_of_getLsbD_eq
      intro i hi
      rw [movemask_bit m i hi]
      cases ht : m.truth i with
      | false => simp
      | true => exact absurd ⟨i, hi, ht⟩ no
    · rintro ⟨i, hi, ht⟩ h
      rw [← movemask_bit m i hi, h] at ht; simp at ht
  last m := movemask_bit m 31 (by decide)
  prefixXor m i hi := Mask.truth_of (h := prefixXor_lane m) i hi
  emit v base := by
    refine emitPacked_correct (by decide) (pack_spec v) ?_ (fun i hi => ?_) base
    · simp [testz]
    · rw [bits_spec v i]; simp [hi]

end Findchars.Rust.Avx2
