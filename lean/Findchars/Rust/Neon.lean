import Findchars.Rust.Loop

/-!
# NEON

Models `rust/findchars/src/kernel/neon.rs`. The first section defines each
instruction as the Arm manual does; the second composes them as the Rust code
does; the third proves the laws of the scan loop.
-/

namespace Findchars.Rust.Neon

abbrev Q := Reg 16

def vandq_u8 : Q → Q → Q := .and
def vorrq_u8 : Q → Q → Q := .or
def veorq_u8 : Q → Q → Q := .xor
def vmvnq_u8 : Q → Q := .not
def vdupq_n_u8 : Byte → Q := .splat
def vshrq_n_u8 (n : Nat) (a : Q) : Q := .of fun i => a.lane i >>> n
def vceqq_u8 : Q → Q → Q := .compare fun a b => a == b
def vcgeq_u8 : Q → Q → Q := .compare fun a b => decide (b ≤ a)
def vcleq_u8 : Q → Q → Q := .compare fun a b => decide (a ≤ b)
def vcltq_u8 : Q → Q → Q := .compare fun a b => decide (a < b)
def vtstq_u8 : Q → Q → Q := .compare fun a b => a &&& b != 0
/-- Table lookup; an index above 15 yields zero. -/
def vqtbl1q_u8 (t idx : Q) : Q := .of fun i =>
  if (idx.lane i).toNat < 16 then t.lane (idx.lane i).toNat else 0
/-- Bytes `n` to `n + 15` of `a` followed by `b`. -/
def vextq_u8 (n : Nat) (a b : Q) : Q := .of fun i =>
  if n + i < 16 then a.lane (n + i) else b.lane (n + i - 16)
def vminvq_u8 (a : Q) : Byte := (List.range 16).foldl (fun m i => if m < a.lane i then m else a.lane i) 0xFF
def vmaxvq_u8 (a : Q) : Byte := (List.range 16).foldl (fun m i => if m < a.lane i then a.lane i else m) 0
/-- Sums of neighbours: those of `a`, then those of `b`. -/
def vpaddq_u8 (a b : Q) : Q := .of fun i =>
  if i < 8 then a.lane (2 * i) + a.lane (2 * i + 1)
  else b.lane (2 * (i - 8)) + b.lane (2 * (i - 8) + 1)
/-- `vdupq_n_u64`, then `vreinterpretq_u8_u64`. -/
def vdupq_n_u64 (x : BitVec 64) : Q := .of fun i => x.extractLsb' (i % 8 * 8) 8
/-- `vgetq_lane_u16::<0>` after `vreinterpretq_u16_u8`. -/
def vgetq_lane_u16_0 (a : Q) : BitVec 16 := a.lane 1 ++ a.lane 0

/-! For `pack`. Lanes wider than a byte are numbers: widening never changes them,
and no input has 2^64 bytes. -/

def vget_low_u8 (a : Q) : Reg 8 := .of a.lane
def vget_high_u8 (a : Q) : Reg 8 := .of fun i => a.lane (8 + i)
def vtbl1_u8 (t idx : Reg 8) : Reg 8 := .of fun i =>
  if (idx.lane i).toNat < 8 then t.lane (idx.lane i).toNat else 0
def vmovl_u8 (a : Reg 8) : Nat → Nat := fun i => (a.lane i).toNat
def vmovl_u16 (a : Nat → Nat) : Nat → Nat := a
def vget_low_u16 (a : Nat → Nat) : Nat → Nat := a
def vget_high_u16 (a : Nat → Nat) : Nat → Nat := fun i => a (4 + i)
def vget_low_u32 (a : Nat → Nat) : Nat → Nat := a
def vget_high_u32 (a : Nat → Nat) : Nat → Nat := fun i => a (2 + i)
/-- `vaddw_u32`, with `base` in both lanes of the first operand. -/
def vaddw_u32 (base : Nat) (a : Nat → Nat) : Nat → Nat := fun i => base + a i

/-! ## `impl Simd for Neon` -/

def lookup (v : Q) (g : Group) : Q :=
  let lo := vqtbl1q_u8 (Reg.load g.loMem 0 (by simp [Group.loMem])) (vandq_u8 v (vdupq_n_u8 15))
  let hi := vqtbl1q_u8 (Reg.load g.hiMem 0 (by simp [Group.hiMem])) (vshrq_n_u8 4 v)
  vqtbl1q_u8 (Reg.load (g.cleanMem 16) 0 (by simp [Group.cleanMem])) (vandq_u8 lo hi)

def shiftXor (d : Nat) (m : Q) : Q := veorq_u8 m (vextq_u8 (16 - d) (vdupq_n_u8 0) m)

def prefixXor (m : Q) : Q := shiftXor 8 (shiftXor 4 (shiftXor 2 (shiftXor 1 m)))

def bits (v : Q) : BitVec 64 :=
  let sum := vandq_u8 (vtstq_u8 v v) (vdupq_n_u64 0x8040201008040201)
  let sum := vpaddq_u8 sum sum
  let sum := vpaddq_u8 sum sum
  let sum := vpaddq_u8 sum sum
  (vgetq_lane_u16_0 sum).setWidth 64

/-- `eight`, then `pack`, with its four stores of two positions. -/
def pack (v : Q) (k mask base : Nat) : Room (Nat × Byte) :=
  let lanes := if k = 0 then vget_low_u8 v else vget_high_u8 v
  let index : Reg 8 := .of (packTable mask)
  let targets := vtbl1_u8 lanes index
  let index := vmovl_u8 index
  let low := vmovl_u16 (vget_low_u16 index)
  let high := vmovl_u16 (vget_high_u16 index)
  fun i => (
    if i < 2 then vaddw_u32 base (vget_low_u32 low) i
    else if i < 4 then vaddw_u32 base (vget_high_u32 low) (i - 2)
    else if i < 6 then vaddw_u32 base (vget_low_u32 high) (i - 4)
    else vaddw_u32 base (vget_high_u32 high) (i - 6), targets.lane i)

/-! ## Truth values stay 0x00 or 0xFF -/

theorem shiftXor_lane {d : Nat} (hd : 0 < d) (hd' : d ≤ 16) {m : Q} {t : Nat → Bool}
    (h : ∀ i < 16, m.lane i = ofBool (t i)) (i : Nat) (hi : i < 16) :
    (shiftXor d m).lane i = ofBool (t i ^^ (decide (d ≤ i) && t (i - d))) := by
  unfold shiftXor veorq_u8 Reg.xor vextq_u8 vdupq_n_u8 Reg.splat
  rw [Reg.lane_of _ hi, Reg.lane_of _ hi, h i hi]
  by_cases hc : d ≤ i
  · have e : 16 - d + i - 16 = i - d := by omega
    rw [if_neg (by omega), e, h _ (by omega)]
    simp [hc]
  · rw [if_pos (by omega), Reg.lane_of _ (by omega)]
    simp [hc]

theorem prefixXor_lane (m : Mask 16) (i : Nat) (hi : i < 16) :
    (prefixXor m.1).lane i = ofBool (parity m.truth i) := by
  have h1 : ∀ i < 16, (shiftXor 1 m.1).lane i = ofBool (window m.truth 2 i) := by
    intro i hi
    rw [shiftXor_lane (by omega) (by omega) (t := window m.truth 1) (by
      intro j _; rw [lane_eq_ofBool]; simp [window]) i hi, window_double]
  have h2 : ∀ i < 16, (shiftXor 2 (shiftXor 1 m.1)).lane i = ofBool (window m.truth 4 i) := by
    intro i hi; rw [shiftXor_lane (by omega) (by omega) h1 i hi, window_double]
  have h3 : ∀ i < 16, (shiftXor 4 (shiftXor 2 (shiftXor 1 m.1))).lane i =
      ofBool (window m.truth 8 i) := by
    intro i hi; rw [shiftXor_lane (by omega) (by omega) h2 i hi, window_double]
  unfold prefixXor
  rw [shiftXor_lane (by omega) (by omega) h3 i hi, window_double, window_eq_parity _ _ _ hi]

theorem within_lane (v lo hi : Q) : ∀ i < 16, (vandq_u8 (vcgeq_u8 v lo) (vcleq_u8 v hi)).lane i =
    ofBool (decide (lo.lane i ≤ v.lane i) && decide (v.lane i ≤ hi.lane i)) := by
  intro i h
  unfold vandq_u8 Reg.and vcgeq_u8 vcleq_u8
  rw [Reg.lane_of _ h, Reg.lane_compare _ _ _ i h, Reg.lane_compare _ _ _ i h, ofBool_and]

theorem ascii_lane (v : Q) : ∀ i < 16, (vcltq_u8 v (vdupq_n_u8 0x80)).lane i =
    ofBool (decide (v.lane i < 128)) := by
  intro i h
  unfold vcltq_u8 vdupq_n_u8 Reg.splat
  rw [Reg.lane_compare _ _ _ i h, Reg.lane_of _ h]

def isa : Isa where
  W := 16
  V := Q
  M := Mask 16
  lane := Reg.lane
  truth := Mask.truth
  load := Reg.load
  splat := vdupq_n_u8
  or := vorrq_u8
  lookup := lookup
  eq a b := .of (vceqq_u8 a b) _ (Reg.lane_compare _ a b)
  within v lo hi := .of (vandq_u8 (vcgeq_u8 v lo) (vcleq_u8 v hi)) _ (within_lane v lo hi)
  ascii v := .of (vcltq_u8 v (vdupq_n_u8 0x80)) _ (ascii_lane v)
  both a b := .of (vandq_u8 a.1 b.1) _ (Mask.and_lane a b)
  either a b := .of (vorrq_u8 a.1 b.1) _ (Mask.or_lane a b)
  not a := .of (vmvnq_u8 a.1) _ (Mask.not_lane a)
  keep m v := vandq_u8 m.1 v
  all m := vminvq_u8 m.1 != 0
  any m := vmaxvq_u8 m.1 != 0
  last m := m.1.lane 15 != 0
  prefixXor m := .of (prefixXor m.1) _ (prefixXor_lane m)
  emit v base := emitPacked 16 (pack v) (vmaxvq_u8 v != 0) (bits v) base

theorem min_fold (l : List Nat) (t : Nat → Bool) (f : Nat → Byte) (h : ∀ i, f i = ofBool (t i))
    (a : Bool) : l.foldl (fun m i => if m < f i then m else f i) (ofBool a) =
      ofBool (a && l.all t) := by
  induction l generalizing a with
  | nil => simp
  | cons x l ih =>
    have : (if ofBool a < ofBool (t x) then ofBool a else ofBool (t x)) = ofBool (a && t x) := by
      cases a <;> cases t x <;> decide
    rw [List.foldl_cons, h, this, ih, List.all_cons, Bool.and_assoc]

theorem max_fold (l : List Nat) (t : Nat → Bool) (f : Nat → Byte) (h : ∀ i, f i = ofBool (t i))
    (a : Bool) : l.foldl (fun m i => if m < f i then f i else m) (ofBool a) =
      ofBool (a || l.any t) := by
  induction l generalizing a with
  | nil => simp
  | cons x l ih =>
    have : (if ofBool a < ofBool (t x) then ofBool (t x) else ofBool a) = ofBool (a || t x) := by
      cases a <;> cases t x <;> decide
    rw [List.foldl_cons, h, this, ih, List.any_cons, Bool.or_assoc]

theorem all_spec (m : Mask 16) : (vminvq_u8 m.1 != 0) = true ↔ ∀ i < 16, m.truth i = true := by
  have := min_fold (List.range 16) m.truth m.1.lane (lane_eq_ofBool m) true
  unfold vminvq_u8
  rw [show (0xFF : Byte) = ofBool true from rfl, this, ofBool_ne_zero]
  simp

theorem any_spec (m : Mask 16) : (vmaxvq_u8 m.1 != 0) = true ↔ ∃ i < 16, m.truth i = true := by
  have := max_fold (List.range 16) m.truth m.1.lane (lane_eq_ofBool m) false
  unfold vmaxvq_u8
  rw [show List.foldl _ (0 : Byte) _ = List.foldl _ (ofBool false) _ from rfl, this,
    ofBool_ne_zero]
  simp

theorem lookup_lane (v : Q) (g : Group) (h : g.check 16 = true) (i : Nat) (hi : i < 16) :
    (lookup v g).lane i = g.wanted (v.lane i) := by
  rw [← (Group.lookup_correct h (v.lane i)).2]
  have lo := low_lt (v.lane i)
  have hh := high_lt (v.lane i)
  unfold lookup vqtbl1q_u8 vandq_u8 vshrq_n_u8 vdupq_n_u8 Reg.load Reg.and Reg.splat
  simp only [Reg.lane_of _ hi, lo, hh, if_true, Reg.lane_of _ lo, Reg.lane_of _ hh, Nat.zero_add]
  have raw : g.loMem.getD (v.lane i &&& 15).toNat 0 &&& g.hiMem.getD (v.lane i >>> 4).toNat 0 =
      g.raw (v.lane i) := by
    unfold Group.loMem Group.hiMem
    rw [getD_map_range _ _ _ (by omega), getD_map_range _ _ _ (by omega)]
    rfl
  rw [raw]
  unfold Group.lookupZeroing
  split
  · next hr =>
    rw [Reg.lane_of _ hr]
    unfold Group.cleanMem
    rw [getD_map_range _ _ _ (by omega)]
    simp
  · rfl

theorem max_ne_zero (v : Q) : (vmaxvq_u8 v != 0) = true ↔ ∃ i < 16, v.lane i ≠ 0 := by
  have fold : ∀ (l : List Nat) (a : Byte),
      l.foldl (fun m i => if m < v.lane i then v.lane i else m) a ≠ 0 ↔
        a ≠ 0 ∨ ∃ i ∈ l, v.lane i ≠ 0 := by
    intro l
    induction l with
    | nil => simp
    | cons x l ih =>
      intro a
      rw [List.foldl_cons, ih]
      have zero : ∀ b : Byte, b ≠ 0 ↔ 0 < b.toNat := fun b => by
        rw [Nat.pos_iff_ne_zero, ne_eq, ne_eq, ← BitVec.toNat_inj]; rfl
      have : (if a < v.lane x then v.lane x else a) ≠ 0 ↔ a ≠ 0 ∨ v.lane x ≠ 0 := by
        rw [zero, zero, zero]
        split
        · next h => rw [BitVec.lt_def] at h; omega
        · next h => rw [BitVec.lt_def] at h; omega
      rw [this]
      simp [or_assoc]
  rw [bne_iff_ne, vmaxvq_u8, fold]
  simp

/-- Eight lanes with a bit of their own each add up to a byte of truth values. -/
theorem sum_bits : ∀ a b c d e f g h : Bool, ∀ j < 8,
    (((ofBool a &&& 1) + (ofBool b &&& 2) + ((ofBool c &&& 4) + (ofBool d &&& 8)) +
      ((ofBool e &&& 16) + (ofBool f &&& 32) + ((ofBool g &&& 64) + (ofBool h &&& 128)))) : Byte).getLsbD j =
      [a, b, c, d, e, f, g, h].getD j false := by decide

theorem bits_spec (v : Q) (j : Nat) (hj : j < 16) : (bits v).getLsbD j = (v.lane j != 0) := by
  have one : ∀ i < 16, (vandq_u8 (vtstq_u8 v v) (vdupq_n_u64 0x8040201008040201)).lane i =
      ofBool (v.lane i != 0) &&& (0x8040201008040201 : BitVec 64).extractLsb' (i % 8 * 8) 8 := by
    intro i hi
    unfold vandq_u8 Reg.and vtstq_u8 vdupq_n_u64
    rw [Reg.lane_of _ hi, Reg.lane_compare _ _ _ i hi, Reg.lane_of _ hi, BitVec.and_self]
  have add : ∀ (a : Q), ∀ i < 8, (vpaddq_u8 a a).lane i = a.lane (2 * i) + a.lane (2 * i + 1) := by
    intro a i hi
    rw [vpaddq_u8, Reg.lane_of _ (by omega), if_pos hi]
  unfold bits vgetq_lane_u16_0
  simp only
  rw [BitVec.getLsbD_setWidth, BitVec.getLsbD_append]
  by_cases h : j < 8
  · have := sum_bits (v.lane 0 != 0) (v.lane 1 != 0) (v.lane 2 != 0) (v.lane 3 != 0)
      (v.lane 4 != 0) (v.lane 5 != 0) (v.lane 6 != 0) (v.lane 7 != 0) j h
    simp only [h, if_true, show j < 64 by omega, decide_true, Bool.true_and]
    rw [add _ 0 (by omega), add _ 0 (by omega), add _ 1 (by omega), add _ 0 (by omega),
      add _ 1 (by omega), add _ 2 (by omega), add _ 3 (by omega)]
    simp only [Nat.mul_zero, Nat.zero_add, Nat.reduceMul, Nat.reduceAdd]
    rw [one 0 (by omega), one 1 (by omega), one 2 (by omega), one 3 (by omega), one 4 (by omega),
      one 5 (by omega), one 6 (by omega), one 7 (by omega)]
    refine Eq.trans this ?_
    have : j = 0 ∨ j = 1 ∨ j = 2 ∨ j = 3 ∨ j = 4 ∨ j = 5 ∨ j = 6 ∨ j = 7 := by omega
    rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> rfl
  · have := sum_bits (v.lane 8 != 0) (v.lane 9 != 0) (v.lane 10 != 0) (v.lane 11 != 0)
      (v.lane 12 != 0) (v.lane 13 != 0) (v.lane 14 != 0) (v.lane 15 != 0) (j - 8) (by omega)
    simp only [h, if_false, show j < 64 by omega, decide_true, Bool.true_and]
    rw [add _ 1 (by omega), add _ 2 (by omega), add _ 3 (by omega), add _ 4 (by omega),
      add _ 5 (by omega), add _ 6 (by omega), add _ 7 (by omega)]
    simp only [Nat.reduceMul, Nat.reduceAdd]
    rw [one 8 (by omega), one 9 (by omega), one 10 (by omega), one 11 (by omega),
      one 12 (by omega), one 13 (by omega), one 14 (by omega), one 15 (by omega)]
    refine Eq.trans this ?_
    have : j = 8 ∨ j = 9 ∨ j = 10 ∨ j = 11 ∨ j = 12 ∨ j = 13 ∨ j = 14 ∨ j = 15 := by omega
    rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;> rfl

theorem pack_spec (v : Q) : Packs 16 v.lane (pack v) := by
  intro k hk mask base i hi
  have lt := picked_lt mask i
  have index : ∀ j < 8, ((.of (packTable mask) : Reg 8).lane j).toNat = (picked mask).getD j 0 :=
    fun j hj => by rw [Reg.lane_of _ hj, packTable_toNat]
  refine Prod.ext ?_ ?_
  · simp only [pack, vaddw_u32, vget_low_u32, vget_high_u32, vget_low_u16, vget_high_u16,
      vmovl_u16, vmovl_u8]
    have : i = 0 ∨ i = 1 ∨ i = 2 ∨ i = 3 ∨ i = 4 ∨ i = 5 ∨ i = 6 ∨ i = 7 := by omega
    rcases this with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl <;>
      simp only [Nat.reduceLT, if_true, if_false, Nat.reduceSub, Nat.reduceAdd] <;>
      rw [index _ (by omega)]
  · simp only [pack, vtbl1_u8]
    rw [Reg.lane_of _ hi, index i hi, if_pos lt]
    have : k = 0 ∨ k = 1 := by omega
    rcases this with rfl | rfl
    · rw [if_pos rfl, vget_low_u8, Reg.lane_of _ lt]; simp
    · rw [if_neg (by decide), vget_high_u8, Reg.lane_of _ lt]

theorem lawful : isa.Lawful where
  pos := by decide
  le := by decide
  load mem off _ _ hi := Reg.lane_of (n := 16) (fun i => mem.getD (off + i) 0) hi
  splat b _ hi := Reg.lane_of (n := 16) (fun _ => b) hi
  or a b _ hi := Reg.lane_of (n := 16) (fun i => a.lane i ||| b.lane i) hi
  lookup v g h i hi := lookup_lane v g h i hi
  eq a b i hi := Mask.truth_of (h := Reg.lane_compare (n := 16) _ a b) i hi
  within v lo hi' i hi := Mask.truth_of (h := within_lane v lo hi') i hi
  ascii v i hi := Mask.truth_of (h := ascii_lane v) i hi
  both a b i hi := Mask.truth_of (h := Mask.and_lane (n := 16) a b) i hi
  either a b i hi := Mask.truth_of (h := Mask.or_lane (n := 16) a b) i hi
  not a i hi := Mask.truth_of (h := Mask.not_lane (n := 16) a) i hi
  keep m v i hi := Mask.keep_lane (n := 16) m v i hi
  all m := all_spec m
  any m := any_spec m
  last m := by
    show (m.1.lane 15 != 0) = m.truth 15
    rw [lane_eq_ofBool, ofBool_ne_zero]
  prefixXor m i hi := Mask.truth_of (h := prefixXor_lane m) i hi
  emit v base := emitPacked_correct (by decide) (pack_spec v) (max_ne_zero v) (bits_spec v) base

end Findchars.Rust.Neon
