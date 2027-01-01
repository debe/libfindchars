import Findchars.Bits

/-!
# Writing matches

Models the writing of matches that Rust and Java share: always 8 at a time, the
next ones after the last real match. So later writes replace what earlier ones
wrote without meaning.
-/

namespace Findchars

/-- The places reserved in an array, from the next free one. -/
abbrev Room (α : Type) := Nat → α

/-- Writes 8 elements from place `n` of `w` reserved ones. A write beyond them
destroys everything; the proof shows that there is none. -/
def write8 {α : Type} [Inhabited α] (w : Nat) (room : Room α) (n : Nat) (eight : Room α) : Room α :=
  fun i => if w < n + 8 then default else if n ≤ i ∧ i < n + 8 then eight (i - n) else room i

/-- The bits set in `mask`, ascending. -/
def picked (mask : Nat) : List Nat := (List.range 8).filter mask.testBit

/-- `PACK[mask][i]`. -/
def packTable (mask i : Nat) : Byte := BitVec.ofNat 8 ((picked mask).getD i 0)

/-- `COUNT[mask]`. -/
def count (mask : Nat) : Nat := (picked mask).length

theorem count_le (mask : Nat) : count mask ≤ 8 := by
  have := List.length_filter_le mask.testBit (List.range 8)
  simpa [count, picked] using this

theorem picked_lt (mask i : Nat) : (picked mask).getD i 0 < 8 := by
  rw [List.getD_eq_getElem?_getD]
  cases h : (picked mask)[i]? with
  | none => simp
  | some j =>
    have := List.mem_of_getElem? h
    simpa [picked] using (List.mem_filter.mp this).1

theorem packTable_toNat (mask i : Nat) : (packTable mask i).toNat = (picked mask).getD i 0 := by
  have := picked_lt mask i
  rw [packTable, BitVec.toNat_ofNat, Nat.mod_eq_of_lt (by omega)]

/-- The matches that `pack` has to write for lanes `8 * k` and up. -/
def Packs (w : Nat) (lane : Nat → Byte) (pack : Nat → Nat → Nat → Room (Nat × Byte)) : Prop :=
  ∀ k < w / 8, ∀ mask base, ∀ i < 8, pack k mask base i =
    (base + (picked mask).getD i 0, lane (8 * k + (picked mask).getD i 0))

/-- `emit_packed`. `pack k` handles the 8 lanes from `8 * k`. -/
def emitPacked (w : Nat) (pack : Nat → Nat → Nat → Room (Nat × Byte)) (any : Bool)
    (bits : BitVec 64) (base : Nat) : List (Nat × Byte) :=
  if any then
    let r := (List.range (w / 8)).foldl (fun (r : Room (Nat × Byte) × Nat) k =>
      let mask := (bits.toNat >>> (8 * k)) % 256
      (write8 w r.1 r.2 (pack k mask (base + 8 * k)), r.2 + count mask)) (fun _ => default, 0)
    (List.range r.2).map r.1
  else []

theorem map_range_getD {α : Type} (l : List Nat) (g : Nat → α) :
    (List.range l.length).map (fun i => g (l.getD i 0)) = l.map g := by
  apply List.ext_getElem
  · simp
  · intro i h1 h2
    have : i < l.length := by simpa using h1
    simp [List.getD_eq_getElem?_getD, this]

theorem map_write8 {α : Type} [Inhabited α] {w n c : Nat} (room eight : Room α) (hw : n + 8 ≤ w)
    (hc : c ≤ 8) : (List.range (n + c)).map (write8 w room n eight) =
      (List.range n).map room ++ (List.range c).map eight := by
  rw [List.range_add, List.map_append, List.map_map]
  congr 1
  · apply List.map_congr_left
    intro i hi
    have := List.mem_range.mp hi
    simp only [write8]; rw [if_neg (by omega), if_neg (by omega)]
  · apply List.map_congr_left
    intro i hi
    have := List.mem_range.mp hi
    simp only [write8, Function.comp]
    rw [if_neg (by omega), if_pos (by omega), Nat.add_sub_cancel_left]

theorem emitPacked_correct {w : Nat} (h8 : w % 8 = 0) {lane : Nat → Byte}
    {pack : Nat → Nat → Nat → Room (Nat × Byte)} (hp : Packs w lane pack) {any : Bool}
    (ha : any = true ↔ ∃ i < w, lane i ≠ 0) {bits : BitVec 64}
    (hb : ∀ i < w, bits.getLsbD i = (lane i != 0)) (base : Nat) :
    emitPacked w pack any bits base = emitLanes base ((List.range w).map lane) := by
  unfold emitPacked
  split
  · have inv : ∀ k ≤ w / 8,
        let r := (List.range k).foldl (fun (r : Room (Nat × Byte) × Nat) k =>
          let mask := (bits.toNat >>> (8 * k)) % 256
          (write8 w r.1 r.2 (pack k mask (base + 8 * k)), r.2 + count mask)) (fun _ => default, 0)
        r.2 ≤ 8 * k ∧
          (List.range r.2).map r.1 = emitLanes base ((List.range (8 * k)).map lane) := by
      intro k hk
      induction k with
      | zero => exact ⟨Nat.le_refl _, rfl⟩
      | succ k ih =>
        obtain ⟨ih1, ih2⟩ := ih (by omega)
        simp only [List.range_succ, List.foldl_append, List.foldl_cons, List.foldl_nil] at ih1 ih2 ⊢
        generalize (List.range k).foldl _ _ = r at ih1 ih2 ⊢
        have c8 := count_le ((bits.toNat >>> (8 * k)) % 256)
        refine ⟨by omega, ?_⟩
        rw [map_write8 _ _ (by omega) c8, ih2, Nat.mul_succ, List.range_add, List.map_append,
          emitLanes_append]
        congr 1
        rw [List.length_map, List.length_range, emitLanes_eq]
        have same : (List.range 8).filter (fun i =>
            (((List.range 8).map (8 * k + ·)).map lane).getD i 0 != 0) =
            picked ((bits.toNat >>> (8 * k)) % 256) := by
          apply List.filter_congr
          intro i hi
          have hi := List.mem_range.mp hi
          have e := hb (8 * k + i) (by omega)
          rw [show (256 : Nat) = 2 ^ 8 from rfl, Nat.testBit_mod_two_pow, Nat.testBit_shiftRight]
          rw [BitVec.getLsbD] at e
          simp [hi, e]
        simp only [List.length_map, List.length_range, same]
        refine Eq.trans ?_ (map_range_getD _ _)
        apply List.map_congr_left
        intro i hi
        have hi : i < 8 := Nat.lt_of_lt_of_le (List.mem_range.mp hi) c8
        have lt := picked_lt ((bits.toNat >>> (8 * k)) % 256) i
        rw [hp k (by omega) _ _ i hi]
        generalize (picked _).getD i 0 = j at lt ⊢
        simp [lt]
    have := (inv (w / 8) (Nat.le_refl _)).2
    rwa [show 8 * (w / 8) = w by omega] at this
  · next h =>
    have : (List.range w).map lane = List.replicate w 0 := by
      rw [List.eq_replicate_iff]
      refine ⟨by simp, fun b hb => ?_⟩
      obtain ⟨i, hi, rfl⟩ := List.mem_map.mp hb
      apply Classical.byContradiction
      intro ne
      exact h (ha.mpr ⟨i, List.mem_range.mp hi, ne⟩)
    rw [this, emitLanes_zeroes]

/-! ## 64 lanes: `compress` moves all matches together -/

/-- The loop that writes `count` positions, 8 at a time. -/
def writeAll {α : Type} [Inhabited α] (w count : Nat) (eight : Nat → Room α) (n : Nat)
    (room : Room α) : Room α :=
  if n < count then writeAll w count eight (n + 8) (write8 w room n (eight n)) else room
termination_by count - n

theorem writeAll_eq {α : Type} [Inhabited α] {w count : Nat} (h8 : w % 8 = 0) (hc : count ≤ w)
    (f : Nat → α) {eight : Nat → Room α} (he : ∀ n, n + 8 ≤ w → ∀ i < 8, eight n i = f (n + i))
    (n : Nat) (hn : n % 8 = 0) (room : Room α) (hr : ∀ i < n, room i = f i) :
    ∀ i < count, writeAll w count eight n room i = f i := by
  induction n, room using writeAll.induct (w := w) (count := count) (eight := eight) with
  | case1 n room h ih =>
    rw [writeAll, if_pos h]
    refine ih (by omega) fun i hi => ?_
    simp only [write8]
    rw [if_neg (by omega)]
    split
    · rw [he n (by omega) _ (by omega)]; congr 1; omega
    · exact hr i (by omega)
  | case2 n room h =>
    rw [writeAll, if_neg h]
    intro i hi; exact hr i (by omega)

/-- `compress`: the lanes chosen by `mask`, moved together, then zeroes. -/
def compress {w : Nat} (mask : Nat → Bool) (v : Reg w) : Reg w :=
  .of fun i => (((List.range w).filter mask).map v.lane).getD i 0

/-- `emit` for 64 lanes. `wide` turns the number of a lane from a byte into an
offset. -/
def emitCompressed {w : Nat} (v : Reg w) (any : Bool) (mask : Nat → Bool) (wide : Byte → Nat)
    (base : Nat) : List (Nat × Byte) :=
  if any then
    let targets := compress mask v
    let numbers := compress mask (.of (BitVec.ofNat 8) : Reg w)
    let added := ((List.range w).filter mask).length
    let positions := writeAll w added (fun n i => base + wide (numbers.lane (n + i))) 0 fun _ => 0
    (List.range added).map fun i => (positions i, targets.lane i)
  else []

theorem emitCompressed_correct {w : Nat} (h8 : w % 8 = 0) (hw : w ≤ 64) (v : Reg w) {any : Bool}
    (ha : any = true ↔ ∃ i < w, v.lane i ≠ 0) {mask : Nat → Bool}
    (hm : ∀ i < w, mask i = (v.lane i != 0)) {wide : Byte → Nat}
    (hwide : ∀ i < 64, wide (BitVec.ofNat 8 i) = i) (base : Nat) :
    emitCompressed v any mask wide base = emitLanes base ((List.range w).map v.lane) := by
  unfold emitCompressed
  have same : (List.range w).filter mask =
      (List.range w).filter fun i => ((List.range w).map v.lane).getD i 0 != 0 := by
    apply List.filter_congr
    intro i hi
    have hi := List.mem_range.mp hi
    simp [hm i hi, hi]
  split
  · rw [emitLanes_eq, List.length_map, List.length_range, ← same]
    have le : ((List.range w).filter mask).length ≤ w := by
      simpa using List.length_filter_le mask (List.range w)
    have mem : ∀ i < ((List.range w).filter mask).length,
        ((List.range w).filter mask).getD i 0 < w := by
      intro i hi
      have := List.getElem_mem hi
      rw [List.getD_eq_getElem?_getD, List.getElem?_eq_getElem hi]
      simpa using (List.mem_filter.mp this).1
    refine Eq.trans ?_ (map_range_getD _ _)
    apply List.map_congr_left
    intro i hi
    have hi := List.mem_range.mp hi
    have lt := mem i hi
    have pos := writeAll_eq h8 le
      (fun i => base + wide ((compress mask (.of (BitVec.ofNat 8) : Reg w)).lane i))
      (eight := fun n i => base + wide ((compress mask (.of (BitVec.ofNat 8) : Reg w)).lane (n + i)))
      (fun _ _ _ _ => rfl) 0 rfl (fun _ => 0) (by intro i hi; omega) i hi
    rw [pos]
    have get : ∀ (r : Reg w), (compress mask r).lane i =
        r.lane (((List.range w).filter mask).getD i 0) := by
      intro r
      unfold compress
      rw [Reg.lane_of _ (by omega)]
      simp [List.getD_eq_getElem?_getD, hi]
    rw [get, get, Reg.lane_of _ lt, hwide _ (by omega)]
    generalize ((List.range w).filter mask).getD i 0 = j at lt ⊢
    simp [lt]
  · next h =>
    have : (List.range w).map v.lane = List.replicate w 0 := by
      rw [List.eq_replicate_iff]
      refine ⟨by simp, fun b hb => ?_⟩
      obtain ⟨i, hi, rfl⟩ := List.mem_map.mp hb
      apply Classical.byContradiction
      intro ne
      exact h (ha.mpr ⟨i, List.mem_range.mp hi, ne⟩)
    rw [this, emitLanes_zeroes]

end Findchars
