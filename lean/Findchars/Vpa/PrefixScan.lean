import Findchars.Java.Loop

/-!
# `PrefixScan`

Models `PrefixScan.java`: running totals within a vector, for custom filters. `op` is XOR or addition
modulo 256.
-/

namespace Findchars.Prefix

variable {w : Nat} (op : Byte → Byte → Byte)

/-- `t 0 op … op t i`. -/
def total (t : Nat → Byte) : Nat → Byte
  | 0 => t 0
  | i + 1 => op (total t i) (t (i + 1))

/-- The last `n` lanes up to `i`, combined. -/
def window (t : Nat → Byte) : Nat → Nat → Byte
  | 0, _ => 0#8
  | n + 1, i => op (window t n i) (if n ≤ i then t (i - n) else 0#8)

/-- `v.rearrange(iota(-n), zero)`: lane `i` reads lane `i - n`. -/
def up (n : Nat) (v : Reg w) : Reg w := .of fun i => if n ≤ i then v.lane (i - n) else 0#8

def step (n : Nat) (v : Reg w) : Reg w := .of fun i => op (v.lane i) ((up n v).lane i)

/-- `PrefixScan.xor` and `PrefixScan.sum`. -/
def scan (v : Reg w) : Reg w :=
  let v := step op 1 v
  let v := step op 2 v
  let v := step op 4 v
  let v := step op 8 v
  let v := if 16 < w then step op 16 v else v
  if 32 < w then step op 32 v else v

section
variable [A : Std.Associative op] [C : Std.Commutative op] (unit : ∀ a, op a 0#8 = a)
include unit

omit A in
theorem unit' (a : Byte) : op 0#8 a = a := by rw [C.comm, unit]

omit C in
theorem window_add (t : Nat → Byte) (a b i : Nat) :
    window op t (a + b) i = op (window op t a i) (if a ≤ i then window op t b (i - a) else 0#8) := by
  induction b with
  | zero => simp [window, unit]
  | succ b ih =>
    rw [← Nat.add_assoc, window, ih, window, A.assoc]
    congr 1
    by_cases h1 : a ≤ i
    · by_cases h2 : a + b ≤ i
      · have h3 : b ≤ i - a := by omega
        have h4 : i - (a + b) = i - a - b := by omega
        simp [h1, h2, h3, h4]
      · have h3 : ¬ b ≤ i - a := by omega
        simp [h1, h2, h3]
    · have h2 : ¬ a + b ≤ i := by omega
      simp [h1, h2, unit]

theorem window_total (t : Nat → Byte) (n i : Nat) (h : i < n) : window op t n i = total op t i := by
  induction i generalizing n with
  | zero =>
    obtain ⟨n, rfl⟩ : ∃ k, n = 1 + k := ⟨n - 1, by omega⟩
    rw [window_add op unit]
    simp [window, total, unit, unit' op unit]
  | succ i ih =>
    obtain ⟨n, rfl⟩ : ∃ k, n = 1 + k := ⟨n - 1, by omega⟩
    rw [window_add op unit, total, ← ih n (by omega), C.comm]
    simp [window, unit' op unit]

omit C in
theorem lane_step (t : Nat → Byte) (n : Nat) (v : Reg w)
    (h : ∀ i < w, v.lane i = window op t n i) :
    ∀ i < w, (step op n v).lane i = window op t (n + n) i := by
  intro i hi
  rw [step, Reg.lane_of _ hi, up, Reg.lane_of _ hi, window_add op unit, h i hi]
  by_cases hn : n ≤ i
  · simp only [hn, if_true]; rw [h _ (by omega)]
  · simp [hn]

theorem scan_total (hw : Java.Width w) (v : Reg w) :
    ∀ i < w, (scan op v).lane i = total op v.lane i := by
  have s0 : ∀ i < w, v.lane i = window op v.lane 1 i := by
    intro i _; simp [window, unit' op unit]
  have s4 := lane_step op unit _ 8 _ (lane_step op unit _ 4 _ (lane_step op unit _ 2 _
    (lane_step op unit _ 1 _ s0)))
  intro i hi
  unfold scan
  simp only
  rcases hw with rfl | rfl | rfl
  · rw [if_neg (by omega), if_neg (by omega), s4 i hi, window_total op unit _ _ _ (by omega)]
  · rw [if_neg (by omega), if_pos (by omega), lane_step op unit _ 16 _ s4 i hi,
      window_total op unit _ _ _ (by omega)]
  · rw [if_pos (by omega), if_pos (by omega),
      lane_step op unit _ 32 _ (lane_step op unit _ 16 _ s4) i hi,
      window_total op unit _ _ _ (by omega)]

end

/-- A total that continues in the next chunk: combine that chunk's own total
with the last one of the previous chunk. -/
theorem total_carry [A : Std.Associative op] (t : Nat → Byte) (k i : Nat) :
    total op t (k + 1 + i) = op (total op t k) (total op (fun j => t (k + 1 + j)) i) := by
  induction i with
  | zero => rfl
  | succ i ih => rw [← Nat.add_assoc, total, ih, total, A.assoc]; rfl

instance : Std.Associative (fun a b : Byte => a ^^^ b) := ⟨BitVec.xor_assoc⟩
instance : Std.Commutative (fun a b : Byte => a ^^^ b) := ⟨BitVec.xor_comm⟩
instance : Std.Associative (fun a b : Byte => a + b) := ⟨BitVec.add_assoc⟩
instance : Std.Commutative (fun a b : Byte => a + b) := ⟨BitVec.add_comm⟩

/-- `PrefixScan.xor`: lane `i` becomes the XOR of lanes `0` to `i`. -/
@[req "VPA-003"]
theorem xor_total (hw : Java.Width w) (v : Reg w) :
    ∀ i < w, (scan (· ^^^ ·) v).lane i = total (· ^^^ ·) v.lane i :=
  scan_total _ (fun _ => BitVec.xor_zero) hw v

/-- `PrefixScan.sum`: lane `i` becomes the sum of lanes `0` to `i`, modulo 256. -/
@[req "VPA-004"]
theorem sum_total (hw : Java.Width w) (v : Reg w) :
    ∀ i < w, (scan (· + ·) v).lane i = total (· + ·) v.lane i :=
  scan_total _ (fun _ => BitVec.add_zero _) hw v

end Findchars.Prefix
