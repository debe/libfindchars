import Findchars.Bits

/-!
# NEON

Models `rust/findchars/src/kernel/neon.rs`. The first section defines each
instruction as the Arm manual does; the second composes them as the Rust code
does; the third proves the laws of the scan loop.
-/

namespace Findchars.Neon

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
/-- Bit `j` of 16-bit lane `k`, with `vreinterpretq_u16_u8`. -/
def halfBit (a : Q) (k j : Nat) : Bool := (a.lane (2 * k + j / 8)).getLsbD (j % 8)
/-- `vshrn_n_u16::<4>`, then `vreinterpret_u64_u8`: byte `k` of the result is
bits 4 to 11 of 16-bit lane `k`. -/
def vshrn_n_u16_4 (a : Q) : BitVec 64 := ofBits (fun j => halfBit a (j / 8) (j % 8 + 4)) 64

/-! ## `impl Simd for Neon` -/

def lookup (v : Q) (g : Group) : Q :=
  let lo := vqtbl1q_u8 (Reg.load g.loMem 0 (by simp [Group.loMem])) (vandq_u8 v (vdupq_n_u8 15))
  let hi := vqtbl1q_u8 (Reg.load g.hiMem 0 (by simp [Group.hiMem])) (vshrq_n_u8 4 v)
  vqtbl1q_u8 (Reg.load (g.cleanMem 16) 0 (by simp [Group.cleanMem])) (vandq_u8 lo hi)

def shiftXor (d : Nat) (m : Q) : Q := veorq_u8 m (vextq_u8 (16 - d) (vdupq_n_u8 0) m)

def prefixXor (m : Q) : Q := shiftXor 8 (shiftXor 4 (shiftXor 2 (shiftXor 1 m)))

def bits (v : Q) : BitVec 64 := vshrn_n_u16_4 (vtstq_u8 v v) &&& 0x1111111111111111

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
  emit v base := emitBits 4 v.lane base (bits v)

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

theorem ofBool_ne_zero (b : Bool) : (ofBool b != 0) = b := by cases b <;> decide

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

theorem spread_mask : ∀ j < 64, BitVec.getLsbD (0x1111111111111111 : BitVec 64) j = decide (j % 4 = 0) := by
  decide

theorem getLsbD_ofBool (b : Bool) : ∀ j < 8, (ofBool b).getLsbD j = b := by
  cases b <;> decide

theorem bits_spec (v : Q) (j : Nat) (hj : j < 64) :
    (bits v).getLsbD j = (decide (j % 4 = 0) && v.lane (j / 4) != 0) := by
  unfold bits vshrn_n_u16_4
  rw [BitVec.getLsbD_and, getLsbD_ofBits, spread_mask j hj]
  by_cases h4 : j % 4 = 0
  · unfold halfBit vtstq_u8
    have e : 2 * (j / 8) + (j % 8 + 4) / 8 = j / 4 := by omega
    rw [e, Reg.lane_compare _ _ _ _ (by omega), getLsbD_ofBool _ _ (by omega)]
    simp [h4, hj]
  · simp [h4]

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
  emit v base := by
    refine emitBits_correct 4 isa (by decide) (by decide) v base (bits v) fun j hj => ?_
    rw [bits_spec v j hj, decide_eq_true (show j < isa.W * 4 from hj), Bool.true_and]
    rfl

end Findchars.Neon
