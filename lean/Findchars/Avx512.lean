import Findchars.X86
import Findchars.Neon

/-!
# AVX-512

Models `rust/findchars/src/kernel/avx512.rs`. Truth values are the 64 bits of a
mask register.
-/

namespace Findchars.Avx512

open X86

abbrev Z := Reg 64

/-- A comparison into a mask register. -/
def cmp_mask (f : Byte → Byte → Bool) (a b : Z) : BitVec 64 :=
  ofBits (fun i => f (a.lane i) (b.lane i)) 64
/-- `vpermb`: the low six bits of each index select one of 64 bytes. -/
def permutexvar_epi8 (idx t : Z) : Z := .of fun i => t.lane ((idx.lane i).toNat % 64)
def maskz_mov_epi8 (m : BitVec 64) (v : Z) : Z := .of fun i => if m.getLsbD i then v.lane i else 0
/-- The selected bytes, moved together. The zeroes that follow are left out,
because they are never read. -/
def maskz_compress_epi8 (m : BitVec 64) (v : Z) : List Byte :=
  ((List.range 64).filter m.getLsbD).map v.lane
/-- The low half of a carry-less product. -/
def clmul_low (a b : BitVec 64) : BitVec 64 :=
  ofBits (fun i => (List.range (i + 1)).foldl (fun x j => x ^^ (a.getLsbD j && b.getLsbD (i - j))) false) 64

/-! ## `impl Simd for Avx512` -/

def lookup (v : Z) (g : Group) : Z :=
  permutexvar_epi8 (rawReg g (by decide) v) (Reg.load (g.cleanMem 64) 0 (by simp [Group.cleanMem]))

def bits (v : Z) : BitVec 64 := cmp_mask (fun a b => a &&& b != 0) v v

/-- Offsets come from the bits, targets from the compressed lanes. -/
def emit (v : Z) (base : Nat) : List (Nat × Byte) :=
  ((emitBits 1 v.lane base (bits v)).map (·.1)).zip (maskz_compress_epi8 (bits v) v)

def isa : Isa where
  W := 64
  V := Z
  M := BitVec 64
  lane := Reg.lane
  truth m i := m.getLsbD i
  load := Reg.load
  splat := Reg.splat
  or := Reg.or
  lookup := lookup
  eq := cmp_mask fun a b => a == b
  within v lo hi := cmp_mask (fun a b => decide (b ≤ a)) v lo &&& cmp_mask (fun a b => decide (a ≤ b)) v hi
  ascii v := ~~~movemask v
  both a b := a &&& b
  either a b := a ||| b
  not a := ~~~a
  keep := maskz_mov_epi8
  all m := m == BitVec.allOnes 64
  any m := m != 0
  last m := m >>> 63 != 0
  prefixXor m := clmul_low m (BitVec.allOnes 64)
  emit := emit

/-! ## Laws -/

theorem cmp_bit (f : Byte → Byte → Bool) (a b : Z) (i : Nat) (hi : i < 64) :
    (cmp_mask f a b).getLsbD i = f (a.lane i) (b.lane i) := by
  rw [cmp_mask, getLsbD_ofBits]; simp [hi]

theorem lookup_lane (v : Z) (g : Group) (h : g.check 64 = true) (i : Nat) (hi : i < 64) :
    (lookup v g).lane i = g.wanted (v.lane i) := by
  rw [← (Group.lookup_correct h (v.lane i)).1]
  unfold lookup permutexvar_epi8 Group.lookupTruncating
  rw [Reg.lane_of _ hi, rawReg_lane g (by decide) (by decide) v i hi]
  have : (g.raw (v.lane i)).toNat % 64 < 64 := Nat.mod_lt _ (by decide)
  unfold Reg.load Group.cleanMem
  rw [Reg.lane_of _ this, getD_map_range _ _ _ (by omega)]
  simp

theorem parity_foldl (t : Nat → Bool) (i : Nat) :
    (List.range (i + 1)).foldl (fun x j => x ^^ t j) false = parity t i := by
  induction i with
  | zero => simp [parity, List.range_succ]
  | succ i ih => rw [List.range_succ, List.foldl_append, ih]; rfl

theorem prefixXor_bit (m : BitVec 64) (i : Nat) (hi : i < 64) :
    (clmul_low m (BitVec.allOnes 64)).getLsbD i = parity m.getLsbD i := by
  rw [clmul_low, getLsbD_ofBits, ← parity_foldl]
  simp only [hi, decide_true, Bool.true_and]
  refine foldl_congr _ _ _ (fun j hj x => ?_) _
  have := List.mem_range.mp hj
  rw [ones_bit 64 (i - j) (by omega), Bool.and_true]

theorem emit_correct (v : Z) (base : Nat) : emit v base = emitLanes base (isa.lanes v) := by
  have e := emitBits_correct 1 isa (by decide) (by decide) v base (bits v) (fun j hj => by
    rw [bits, cmp_bit _ _ _ j hj, BitVec.and_self]
    have : j < isa.W * 1 := hj
    simp only [this, Nat.mod_one, Nat.div_one, decide_true, Bool.true_and]
    rfl)
  rw [← e]
  show ((emitBits 1 v.lane base (bits v)).map (·.1)).zip (maskz_compress_epi8 (bits v) v) =
    emitBits 1 v.lane base (bits v)
  rw [emitBits_eq, maskz_compress_epi8, List.map_map, List.zip_map']
  simp

theorem all_spec (m : BitVec 64) : (m == BitVec.allOnes 64) = true ↔ ∀ i < 64, m.getLsbD i = true := by
  rw [beq_iff_eq]
  constructor
  · intro h i hi; rw [h]; exact ones_bit 64 i hi
  · intro h
    apply BitVec.eq_of_getLsbD_eq
    intro i hi; rw [h i hi]; exact (ones_bit 64 i hi).symm

theorem any_spec (m : BitVec 64) : (m != 0) = true ↔ ∃ i < 64, m.getLsbD i = true := by
  rw [bne_iff_ne]
  constructor
  · intro h
    exact ⟨m.ctz.toNat, by
      have := BitVec.ctz_lt_iff_ne_zero.mpr h; simpa [BitVec.lt_def] using this,
      BitVec.getLsbD_true_ctz_of_ne_zero h⟩
  · rintro ⟨i, _, ht⟩ h; rw [h] at ht; simp at ht

theorem last_spec (m : BitVec 64) : (m >>> 63 != 0) = m.getLsbD 63 := by
  have h := m.isLt
  have e : (m >>> 63).toNat = m.toNat / 2 ^ 63 := by
    rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]
  rw [BitVec.getLsbD, Nat.testBit_eq_decide_div_mod_eq, Bool.eq_iff_iff, bne_iff_ne,
    decide_eq_true_eq]
  constructor
  · intro ne
    have : m.toNat / 2 ^ 63 ≠ 0 := fun z => ne (BitVec.eq_of_toNat_eq (by rw [e, z]; rfl))
    omega
  · intro o z
    have := congrArg BitVec.toNat z
    rw [e] at this
    simp at this; omega

theorem not_bit (a : BitVec 64) (i : Nat) (hi : i < 64) : (~~~a).getLsbD i = !a.getLsbD i := by
  rw [BitVec.getLsbD_not]; simp [hi]

theorem lawful : isa.Lawful where
  pos := by decide
  le := by decide
  load mem off _ _ hi := Reg.lane_of (n := 64) (fun i => mem.getD (off + i) 0) hi
  splat b _ hi := Reg.lane_of (n := 64) (fun _ => b) hi
  or a b _ hi := Reg.lane_of (n := 64) (fun i => a.lane i ||| b.lane i) hi
  lookup v g h i hi := lookup_lane v g h i hi
  eq a b i hi := cmp_bit (fun a b => a == b) a b i hi
  within v lo hi' i hi := by
    show (cmp_mask _ v lo &&& cmp_mask _ v hi').getLsbD i = _
    rw [BitVec.getLsbD_and, cmp_bit _ _ _ i hi, cmp_bit _ _ _ i hi]; rfl
  ascii v i hi := by
    have hi : i < 64 := hi
    show (~~~movemask v).getLsbD i = decide (v.lane i < 128)
    rw [BitVec.getLsbD_not, movemask, getLsbD_ofBits]
    simp only [hi, decide_true, Bool.true_and]
    rw [BitVec.getLsbD, Nat.testBit_eq_decide_div_mod_eq, ← decide_not]
    apply decide_eq_decide.mpr
    rw [BitVec.lt_def, show (128 : Byte).toNat = 128 from rfl]
    have := (v.lane i).isLt
    omega
  both a b i _ := BitVec.getLsbD_and
  either a b i _ := BitVec.getLsbD_or
  not := not_bit
  keep m v i hi := Reg.lane_of (n := 64) (fun i => if m.getLsbD i then v.lane i else 0) hi
  all := all_spec
  any := any_spec
  last := last_spec
  prefixXor m i hi := prefixXor_bit m i hi
  emit := emit_correct

end Findchars.Avx512
