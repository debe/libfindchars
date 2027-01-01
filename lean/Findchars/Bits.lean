import Findchars.Plan

/-!
# Registers and bit tricks shared by the instruction sets
-/

namespace Findchars

/-- A vector register of `n` bytes; byte 0 is the lowest. -/
abbrev Reg (n : Nat) := Fin n → Byte

namespace Reg
variable {n : Nat}

def lane (v : Reg n) (i : Nat) : Byte := if h : i < n then v ⟨i, h⟩ else 0

/-- The register whose lane `i` is `f i`. -/
def of (f : Nat → Byte) : Reg n := fun i => f i

@[simp] theorem lane_of (f : Nat → Byte) {i : Nat} (h : i < n) : (of f : Reg n).lane i = f i := by
  simp [lane, of, h]

theorem lane_out (v : Reg n) {i : Nat} (h : n ≤ i) : v.lane i = 0 := by
  simp [lane, Nat.not_lt.mpr h]

/-- Every lane is 0x00 or 0xFF, which is how NEON and AVX2 store truth values. -/
def IsMask (v : Reg n) : Prop := ∀ i, v.lane i = 0 ∨ v.lane i = 0xFF

end Reg

/-- Registers that hold truth values. -/
abbrev Mask (n : Nat) := { v : Reg n // v.IsMask }

def Mask.truth {n : Nat} (m : Mask n) (i : Nat) : Bool := m.1.lane i == 0xFF

/-- A comparison result. -/
def ofBool (b : Bool) : Byte := if b then 0xFF else 0

theorem ofBool_mask (b : Bool) : ofBool b = 0 ∨ ofBool b = 0xFF := by cases b <;> simp [ofBool]

theorem lane_eq_ofBool {n : Nat} (m : Mask n) (i : Nat) : m.1.lane i = ofBool (m.truth i) := by
  rcases m.2 i with h | h <;> simp [Mask.truth, h, ofBool]

@[simp] theorem ofBool_beq (b : Bool) : (ofBool b == 0xFF) = b := by cases b <;> decide
@[simp] theorem ofBool_and (a b : Bool) : ofBool a &&& ofBool b = ofBool (a && b) := by
  cases a <;> cases b <;> decide
@[simp] theorem ofBool_or (a b : Bool) : ofBool a ||| ofBool b = ofBool (a || b) := by
  cases a <;> cases b <;> decide
@[simp] theorem ofBool_xor (a b : Bool) : ofBool a ^^^ ofBool b = ofBool (a ^^ b) := by
  cases a <;> cases b <;> decide
@[simp] theorem ofBool_not (a : Bool) : ~~~ofBool a = ofBool (!a) := by cases a <;> decide
theorem ofBool_ne_zero (b : Bool) : (ofBool b != 0) = b := by cases b <;> decide

theorem getLsbD_ofBool (b : Bool) : ∀ j < 8, (ofBool b).getLsbD j = b := by
  cases b <;> decide

theorem ofBool_and_byte (a : Bool) (b : Byte) : ofBool a &&& b = if a then b else 0 := by
  cases a
  · simp [ofBool]
  · have : (0xFF : Byte) = BitVec.allOnes 8 := rfl
    simp only [ofBool, if_true, this, BitVec.allOnes_and]

/-! ## Lane-wise instructions -/

namespace Reg
variable {n : Nat}

def and (a b : Reg n) : Reg n := .of fun i => a.lane i &&& b.lane i
def or (a b : Reg n) : Reg n := .of fun i => a.lane i ||| b.lane i
def xor (a b : Reg n) : Reg n := .of fun i => a.lane i ^^^ b.lane i
def not (a : Reg n) : Reg n := .of fun i => ~~~a.lane i
def splat (b : Byte) : Reg n := .of fun _ => b
/-- 0xFF where `f` holds for the lanes of both, 0x00 elsewhere. -/
def compare (f : Byte → Byte → Bool) (a b : Reg n) : Reg n :=
  .of fun i => ofBool (f (a.lane i) (b.lane i))

/-- Reads `n` bytes from `off`. -/
def load (mem : List Byte) (off : Nat) (_ : off + n ≤ mem.length) : Reg n :=
  .of fun i => mem.getD (off + i) 0

/-- A register whose lanes `t` describes is a mask. -/
theorem isMask {v : Reg n} (t : Nat → Bool) (h : ∀ i < n, v.lane i = ofBool (t i)) : v.IsMask := by
  intro i
  by_cases hi : i < n
  · rw [h i hi]; exact ofBool_mask _
  · exact Or.inl (lane_out _ (by omega))

theorem lane_compare (f : Byte → Byte → Bool) (a b : Reg n) (i : Nat) (h : i < n) :
    (compare f a b).lane i = ofBool (f (a.lane i) (b.lane i)) := lane_of _ h

end Reg

namespace Mask
variable {n : Nat}

/-- Wraps a register whose lanes `t` describes. -/
def of (v : Reg n) (t : Nat → Bool) (h : ∀ i < n, v.lane i = ofBool (t i)) : Mask n :=
  ⟨v, Reg.isMask t h⟩

theorem truth_of {v : Reg n} {t : Nat → Bool} {h : ∀ i < n, v.lane i = ofBool (t i)} (i : Nat)
    (hi : i < n) : (Mask.of v t h).truth i = t i := by
  show (v.lane i == 0xFF) = t i
  rw [h i hi, ofBool_beq]

theorem and_lane (a b : Mask n) : ∀ i < n,
    (Reg.and a.1 b.1).lane i = ofBool (a.truth i && b.truth i) := by
  intro i hi
  rw [Reg.and, Reg.lane_of _ hi, lane_eq_ofBool, lane_eq_ofBool, ofBool_and]

theorem or_lane (a b : Mask n) : ∀ i < n,
    (Reg.or a.1 b.1).lane i = ofBool (a.truth i || b.truth i) := by
  intro i hi
  rw [Reg.or, Reg.lane_of _ hi, lane_eq_ofBool, lane_eq_ofBool, ofBool_or]

theorem not_lane (a : Mask n) : ∀ i < n, (Reg.not a.1).lane i = ofBool (!a.truth i) := by
  intro i hi
  rw [Reg.not, Reg.lane_of _ hi, lane_eq_ofBool, ofBool_not]

theorem keep_lane (m : Mask n) (v : Reg n) : ∀ i < n,
    (Reg.and m.1 v).lane i = if m.truth i then v.lane i else 0 := by
  intro i hi
  rw [Reg.and, Reg.lane_of _ hi, lane_eq_ofBool, ofBool_and_byte]

end Mask

/-- The vector whose bit `i` is `f i`. -/
def ofBits (f : Nat → Bool) : (n : Nat) → BitVec n
  | 0 => 0#0
  | n + 1 => BitVec.cons (f n) (ofBits f n)

theorem getLsbD_ofBits (f : Nat → Bool) (n i : Nat) :
    (ofBits f n).getLsbD i = (decide (i < n) && f i) := by
  induction n with
  | zero => simp [ofBits]
  | succ n ih =>
    rw [ofBits, BitVec.getLsbD_cons, ih]
    by_cases h : i = n
    · subst h; simp
    · rw [if_neg h]
      congr 1
      exact decide_eq_decide.mpr (by omega)

/-! ## Prefix XOR by doubling -/

/-- `t i ^ t (i-1) ^ …`, over the last `w` positions up to `i`. -/
def window (t : Nat → Bool) : Nat → Nat → Bool
  | 0, _ => false
  | w + 1, i => window t w i ^^ (decide (w ≤ i) && t (i - w))

theorem window_add (t : Nat → Bool) (a b i : Nat) :
    window t (a + b) i = (window t a i ^^ (decide (a ≤ i) && window t b (i - a))) := by
  induction b with
  | zero => simp [window]
  | succ b ih =>
    rw [← Nat.add_assoc, window, ih, window]
    by_cases h : a ≤ i
    · have h1 : decide (a + b ≤ i) = decide (b ≤ i - a) := decide_eq_decide.mpr (by omega)
      have h2 : i - (a + b) = i - a - b := by omega
      simp [h, h1, h2]
    · have : ¬ a + b ≤ i := by omega
      simp [h, this]

theorem window_succ (t : Nat → Bool) (w i : Nat) :
    window t (w + 1) (i + 1) = (window t w i ^^ t (i + 1)) := by
  rw [Nat.add_comm, window_add]
  simp [window, Bool.xor_comm]

/-- A window that reaches lane 0 is the parity. -/
theorem window_eq_parity (t : Nat → Bool) (w i : Nat) (h : i < w) : window t w i = parity t i := by
  induction i generalizing w with
  | zero =>
    cases w with
    | zero => omega
    | succ w =>
      clear h
      induction w with
      | zero => simp [window, parity]
      | succ w ih => rw [window, ih]; simp
  | succ i ih =>
    cases w with
    | zero => omega
    | succ w => rw [window_succ, ih w (by omega), parity]

/-- One step: combining each lane with the one `a` places before doubles the window. -/
theorem window_double (t : Nat → Bool) (a i : Nat) :
    (window t a i ^^ (decide (a ≤ i) && window t a (i - a))) = window t (a + a) i :=
  (window_add t a a i).symm

theorem emitLanes_eq (base : Nat) (l : List Byte) :
    emitLanes base l = ((List.range l.length).filter fun i => l.getD i 0 != 0).map
      fun i => (base + i, l.getD i 0) := by
  induction l generalizing base with
  | nil => rfl
  | cons b l ih =>
    rw [emitLanes, ih, List.length_cons, List.range_succ_eq_map]
    simp only [List.filter_cons, List.filter_map, List.getD_cons_zero, bne_iff_ne]
    have : ∀ i, base + 1 + i = base + (i + 1) := by intro i; omega
    by_cases hb : b = 0#8 <;> simp [hb, Function.comp_def, this]

/-! ## Groups in memory -/

/-- `Group::new`: the 16-entry tables repeat; for 32 lanes each half of the
clean table is stored twice. -/
def Group.loMem (g : Group) : List Byte := (List.range 64).map fun i => g.lo[i % 16]'(Nat.mod_lt _ (by decide))
def Group.hiMem (g : Group) : List Byte := (List.range 64).map fun i => g.hi[i % 16]'(Nat.mod_lt _ (by decide))
def Group.cleanMem (g : Group) (w : Nat) : List Byte :=
  (List.range 64).map fun i => g.clean (BitVec.ofNat 8 (if w = 32 then i / 32 * 16 + i % 16 else i))

theorem getD_map_range (n : Nat) (f : Nat → Byte) (i : Nat) (h : i < n) :
    ((List.range n).map f).getD i 0 = f i := by simp [List.getD, h]

theorem low_lt (b : Byte) : (b &&& 15).toNat < 16 := by
  rw [BitVec.toNat_and]; exact Nat.lt_of_le_of_lt Nat.and_le_right (by decide)

theorem high_lt (b : Byte) : (b >>> 4).toNat < 16 := by
  rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]; have := b.isLt; omega

end Findchars
