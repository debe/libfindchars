import Findchars.Rust.Loop

/-!
# Plain Rust

Models `rust/findchars/src/kernel/portable.rs`.
-/

namespace Findchars.Rust.Portable

abbrev A := Reg 16

def lookup (v : A) (g : Group) : A := .of fun i =>
  let b := v.lane i
  let raw := g.loMem.getD (b &&& 15).toNat 0 &&& g.hiMem.getD (b >>> 4).toNat 0
  if raw.toNat < 16 then (g.cleanMem 16).getD raw.toNat 0 else 0

/-- `inside ^= b` over the lanes up to `i`. -/
def prefixXor (m : A) : A := .of fun i =>
  (List.range (i + 1)).foldl (fun inside j => inside ^^^ m.lane j) 0

def bits (v : A) : BitVec 64 := ofBits (fun i => decide (i < 16) && v.lane i != 0) 64

/-- `eight`, then `pack`: both loops over the entries of `PACK[mask]`. -/
def pack (v : A) (k mask base : Nat) : Room (Nat × Byte) := fun i =>
  let eight : Reg 8 := .of fun i => v.lane (8 * k + i)
  let lane := (packTable mask i).toNat
  (base + lane, eight.lane lane)

theorem pack_spec (v : A) : Packs 16 v.lane (pack v) := by
  intro k _ mask base i _
  simp only [pack, packTable_toNat]
  rw [Reg.lane_of _ (picked_lt mask i)]

theorem lookup_lane (v : A) (g : Group) (h : g.check 16 = true) (i : Nat) (hi : i < 16) :
    (lookup v g).lane i = g.wanted (v.lane i) := by
  rw [← (Group.lookup_correct h (v.lane i)).2]
  have lo := low_lt (v.lane i)
  have hh := high_lt (v.lane i)
  unfold lookup
  rw [Reg.lane_of _ hi]
  have raw : g.loMem.getD (v.lane i &&& 15).toNat 0 &&& g.hiMem.getD (v.lane i >>> 4).toNat 0 =
      g.raw (v.lane i) := by
    unfold Group.loMem Group.hiMem
    rw [getD_map_range _ _ _ (by omega), getD_map_range _ _ _ (by omega)]
    rfl
  simp only [raw]
  unfold Group.lookupZeroing
  split
  · unfold Group.cleanMem
    rw [getD_map_range _ _ _ (by omega)]
    simp
  · rfl

theorem prefixXor_lane (m : Mask 16) : ∀ i < 16,
    (prefixXor m.1).lane i = ofBool (parity m.truth i) := by
  intro i hi
  rw [prefixXor, Reg.lane_of _ hi]
  clear hi
  induction i with
  | zero => simp [List.range_succ, lane_eq_ofBool, parity]
  | succ i ih =>
    rw [List.range_succ, List.foldl_append, ih, lane_eq_ofBool' m]
    simp [parity]
where
  lane_eq_ofBool' (m : Mask 16) : (fun (inside : Byte) j => inside ^^^ m.1.lane j) =
      fun inside j => inside ^^^ ofBool (m.truth j) := by
    funext x j; rw [lane_eq_ofBool]

theorem within_lane (v lo hi : A) : ∀ i < 16,
    (Reg.of fun i => ofBool (decide (lo.lane i ≤ v.lane i) && decide (v.lane i ≤ hi.lane i)) : A).lane i =
      ofBool (decide (lo.lane i ≤ v.lane i) && decide (v.lane i ≤ hi.lane i)) :=
  fun _ h => Reg.lane_of _ h

theorem ascii_lane (v : A) : ∀ i < 16,
    (Reg.of fun i => ofBool (decide (v.lane i < 128)) : A).lane i =
      ofBool (decide (v.lane i < 128)) := fun _ h => Reg.lane_of _ h

def isa : Isa where
  W := 16
  V := A
  M := Mask 16
  lane := Reg.lane
  truth := Mask.truth
  load := Reg.load
  splat := Reg.splat
  or := Reg.or
  lookup := lookup
  eq a b := .of (Reg.compare (fun a b => a == b) a b) _ (Reg.lane_compare _ a b)
  within v lo hi := .of _ _ (within_lane v lo hi)
  ascii v := .of _ _ (ascii_lane v)
  both a b := .of (Reg.and a.1 b.1) _ (Mask.and_lane a b)
  either a b := .of (Reg.or a.1 b.1) _ (Mask.or_lane a b)
  not a := .of (Reg.not a.1) _ (Mask.not_lane a)
  keep m v := Reg.and m.1 v
  all m := (List.range 16).all fun i => m.1.lane i == 0xFF
  any m := (List.range 16).any fun i => m.1.lane i != 0
  last m := m.1.lane 15 != 0
  prefixXor m := .of (prefixXor m.1) _ (prefixXor_lane m)
  emit v base := emitPacked 16 (pack v) ((List.range 16).any fun i => v.lane i != 0) (bits v) base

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
  all m := by
    show ((List.range 16).all fun i => m.1.lane i == 0xFF) = true ↔ ∀ i < 16, m.truth i = true
    simp only [List.all_eq_true, List.mem_range]; rfl
  any m := by
    show ((List.range 16).any fun i => m.1.lane i != 0) = true ↔ ∃ i < 16, m.truth i = true
    simp only [List.any_eq_true, List.mem_range, lane_eq_ofBool, ofBool_ne_zero]
  last m := by
    show (m.1.lane 15 != 0) = m.truth 15
    rw [lane_eq_ofBool, ofBool_ne_zero]
  prefixXor m i hi := Mask.truth_of (h := prefixXor_lane m) i hi
  emit v base := by
    refine emitPacked_correct (by decide) (pack_spec v) (by simp) (fun i hi => ?_) base
    rw [bits, getLsbD_ofBits]
    simp [hi, show i < 64 by omega]

end Findchars.Rust.Portable
