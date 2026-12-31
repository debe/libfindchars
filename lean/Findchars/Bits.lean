import Findchars.Scan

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

/-! ## Walking over set bits -/

theorem clearLowest_lt (x : BitVec 64) (h : x ≠ 0) : (x &&& (x - 1)).toNat < x.toNat := by
  have pos : 0 < x.toNat := Nat.pos_of_ne_zero fun e => h (BitVec.eq_of_toNat_eq (by simpa using e))
  have : (x - 1).toNat = x.toNat - 1 := by
    rw [BitVec.toNat_sub_of_le]; · rfl
    · rw [BitVec.le_def]; exact pos
  rw [BitVec.toNat_and, this]
  exact Nat.lt_of_le_of_lt Nat.and_le_right (by omega)

/-- `bits & (bits - 1)` clears the lowest set bit and nothing else. -/
theorem getLsbD_clearLowest (x : BitVec 64) (h : x ≠ 0) (i : Nat) :
    (x &&& (x - 1)).getLsbD i = (x.getLsbD i && decide (i ≠ x.ctz.toNat)) := by
  have pos : 0 < x.toNat := Nat.pos_of_ne_zero fun e => h (BitVec.eq_of_toNat_eq (by simpa using e))
  have sub : (x - 1).toNat = x.toNat - 1 := by
    rw [BitVec.toNat_sub_of_le]; · rfl
    · rw [BitVec.le_def]; exact pos
  generalize hk : x.ctz.toNat = k
  have low : ∀ j < k, x.toNat.testBit j = false := fun j hj =>
    BitVec.getLsbD_false_of_lt_ctz (hk ▸ hj)
  have set : x.toNat.testBit k = true := hk ▸ BitVec.getLsbD_true_ctz_of_ne_zero h
  have rem : x.toNat % 2 ^ k = 0 := by
    apply Nat.eq_of_testBit_eq
    intro j
    rw [Nat.testBit_mod_two_pow, Nat.zero_testBit]
    by_cases hj : j < k
    · simp [low j hj]
    · simp [hj]
  have odd : x.toNat / 2 ^ k % 2 = 1 := by
    have := set
    rw [Nat.testBit_eq_decide_div_mod_eq] at this
    simpa using this
  generalize hm : x.toNat / 2 ^ k / 2 = m
  have pk := Nat.two_pow_pos k
  have form : x.toNat = 2 ^ k * (2 * m + 1) + 0 := by
    have h1 := Nat.div_add_mod x.toNat (2 ^ k)
    have h2 := Nat.div_add_mod (x.toNat / 2 ^ k) 2
    rw [hm, odd] at h2
    rw [h2, ← rem]; exact h1.symm
  have form' : x.toNat - 1 = 2 ^ k * (2 * m) + (2 ^ k - 1) := by
    rw [form, Nat.mul_add]; omega
  simp only [BitVec.getLsbD, BitVec.toNat_and, Nat.testBit_and, sub]
  rw [form', Nat.testBit_two_pow_mul_add _ (by omega), form, Nat.testBit_two_pow_mul_add _ pk]
  by_cases hi : i < k
  · simp [hi]
  · simp only [hi, if_false]
    by_cases he : i = k
    · subst he; simp [Nat.testBit_zero]
    · obtain ⟨d, hd⟩ : ∃ d, i - k = d + 1 := ⟨i - k - 1, by omega⟩
      have e1 : (2 * m + 1) / 2 = m := by omega
      have e2 : 2 * m / 2 = m := by omega
      simp [hd, Nat.testBit_succ, e1, e2, he]

/-- The loop of `Simd::emit`: `per` is the distance between the bits of
neighbouring lanes. -/
def emitBits (per : Nat) (lane : Nat → Byte) (base : Nat) (bits : BitVec 64) :
    List (Nat × Byte) :=
  if h : bits = 0 then []
  else
    let i := bits.ctz.toNat / per
    (base + i, lane i) :: emitBits per lane base (bits &&& (bits - 1))
termination_by bits.toNat
decreasing_by exact clearLowest_lt bits h

theorem filter_range_first (n : Nat) (t u : Nat → Bool) (k : Nat) (hk : k < n) (ht : t k = true)
    (low : ∀ j < k, t j = false) (hu : ∀ j, u j = (t j && decide (j ≠ k))) :
    (List.range n).filter t = k :: (List.range n).filter u := by
  obtain ⟨d, rfl⟩ : ∃ d, n = k + (1 + d) := ⟨n - k - 1, by omega⟩
  have split : List.range (k + (1 + d)) =
      List.range k ++ (k :: (List.range d).map (k + 1 + ·)) := by
    rw [List.range_add, List.range_add]
    simp [Function.comp_def, Nat.add_assoc]
  rw [split, List.filter_append, List.filter_append]
  have a1 : (List.range k).filter t = [] := by
    simp only [List.filter_eq_nil_iff, List.mem_range]
    intro j hj; simp [low j hj]
  have a2 : (List.range k).filter u = [] := by
    simp only [List.filter_eq_nil_iff, List.mem_range]
    intro j hj; simp [hu, low j hj]
  have a3 : ((List.range d).map (k + 1 + ·)).filter u = ((List.range d).map (k + 1 + ·)).filter t := by
    apply List.filter_congr
    intro x hx
    simp only [List.mem_map] at hx
    obtain ⟨j, _, rfl⟩ := hx
    have : k + 1 + j ≠ k := by omega
    simp [hu, this]
  simp [a1, a2, a3, ht, hu]

theorem emitBits_eq (per : Nat) (lane : Nat → Byte) (base : Nat) (bits : BitVec 64) :
    emitBits per lane base bits = ((List.range 64).filter bits.getLsbD).map
      fun j => (base + j / per, lane (j / per)) := by
  induction bits using emitBits.induct per with
  | case1 => rw [emitBits, dif_pos rfl]; simp
  | case2 bits h ih =>
    rw [emitBits, dif_neg h]
    simp only
    rw [ih, filter_range_first 64 bits.getLsbD (bits &&& (bits - 1)).getLsbD bits.ctz.toNat
      (by have := BitVec.ctz_lt_iff_ne_zero.mpr h; simpa [BitVec.lt_def] using this)
      (BitVec.getLsbD_true_ctz_of_ne_zero h)
      (fun j hj => BitVec.getLsbD_false_of_lt_ctz hj)
      (getLsbD_clearLowest bits h)]
    rfl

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

/-- Filtering bits that lie `per` apart is filtering lanes. -/
theorem filter_spread (per w : Nat) (hp : 0 < per) (t : Nat → Bool) (u : Nat → Bool)
    (h : ∀ j < w * per, t j = (decide (j % per = 0) && u (j / per))) :
    ((List.range (w * per)).filter t).map (· / per) = (List.range w).filter u := by
  induction w with
  | zero => simp
  | succ w ih =>
    have ih := ih fun j hj => h j (by rw [Nat.succ_mul]; omega)
    have r : List.range ((w + 1) * per) =
        List.range (w * per) ++ (w * per) :: (List.range (per - 1)).map (w * per + 1 + ·) := by
      obtain ⟨q, rfl⟩ : ∃ q, per = 1 + q := ⟨per - 1, by omega⟩
      rw [Nat.succ_mul, List.range_add, List.range_add]
      simp [Function.comp_def, Nat.add_assoc]
    have none : ((List.range (per - 1)).map (w * per + 1 + ·)).filter t = [] := by
      simp only [List.filter_eq_nil_iff, List.mem_map, List.mem_range]
      rintro x ⟨j, hj, rfl⟩
      rw [h _ (by rw [Nat.succ_mul]; omega)]
      have : (w * per + 1 + j) % per = 1 + j := by
        rw [Nat.add_assoc, Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt (by omega)]
      simp [this]
    have here : t (w * per) = u w := by
      rw [h _ (by rw [Nat.succ_mul]; omega), Nat.mul_mod_left, Nat.mul_div_cancel _ hp]; simp
    rw [r, List.filter_append, List.map_append, ih, List.filter_cons, none, here,
      List.range_succ, List.filter_append]
    congr 1
    by_cases hw : u w = true <;> simp [hw, Nat.mul_div_cancel _ hp]

/-- The emit loop is correct for every layout of the bits. -/
theorem emitBits_lanes (per w : Nat) (hp : w * per ≤ 64) (h0 : 0 < per) (lane : Nat → Byte)
    (base : Nat) (bits : BitVec 64)
    (h : ∀ j < 64, bits.getLsbD j =
      (decide (j < w * per) && (decide (j % per = 0) && lane (j / per) != 0))) :
    emitBits per lane base bits = emitLanes base ((List.range w).map lane) := by
  rw [emitBits_eq, emitLanes_eq]
  simp only [List.length_map, List.length_range]
  have cut : (List.range 64).filter bits.getLsbD =
      (List.range (w * per)).filter bits.getLsbD := by
    obtain ⟨d, hd⟩ : ∃ d, 64 = w * per + d := ⟨64 - w * per, by omega⟩
    rw [show List.range 64 = List.range (w * per + d) by rw [← hd], List.range_add,
      List.filter_append]
    have : ((List.range d).map (w * per + ·)).filter bits.getLsbD = [] := by
      simp only [List.filter_eq_nil_iff, List.mem_map, List.mem_range]
      rintro x ⟨j, hj, rfl⟩
      rw [h _ (by omega)]
      have : ¬ w * per + j < w * per := by omega
      simp [this]
    rw [this, List.append_nil]
  have sp := filter_spread per w h0 bits.getLsbD (fun i => lane i != 0) (by
    intro j hj; rw [h j (by omega)]; simp [hj])
  have get : ∀ i < w, ((List.range w).map lane).getD i 0 = lane i := by
    intro i hi; simp [List.getD, hi]
  have eq : (List.range w).filter (fun i => ((List.range w).map lane).getD i 0 != 0) =
      (List.range w).filter fun i => lane i != 0 :=
    List.filter_congr fun i hi => by rw [get _ (List.mem_range.mp hi)]
  rw [cut, eq, ← sp, List.map_map]
  apply List.map_congr_left
  intro j hj
  have hj := List.mem_range.mp (List.mem_filter.mp hj).1
  have : j / per < w := (Nat.div_lt_iff_lt_mul h0).mpr hj
  simp only [Function.comp_apply]
  rw [get _ this]

theorem emitBits_correct (per : Nat) (S : Isa) (hp : S.W * per ≤ 64) (h0 : 0 < per) (v : S.V)
    (base : Nat) (bits : BitVec 64)
    (h : ∀ j < 64, bits.getLsbD j =
      (decide (j < S.W * per) && (decide (j % per = 0) && S.lane v (j / per) != 0))) :
    emitBits per (S.lane v) base bits = emitLanes base (S.lanes v) :=
  emitBits_lanes per S.W hp h0 (S.lane v) base bits h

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
