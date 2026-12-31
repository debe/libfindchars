import Findchars.Bits
import Findchars.Needs

/-!
# Solving a round

Models `solve/mod.rs`, `solve/direct.rs`, `Solver.java` and `DirectSolver.java`.
z3 is an arbitrary function: whatever it answers, only a table that passes the
check is used.
-/

namespace Findchars

theorem Group.check_of_valid {g : Group} {w : Nat} (v : g.Valid w) : g.check w = true := by
  simp only [Group.check, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq, beq_iff_eq]
  refine ⟨⟨⟨v.bounds, v.distinct⟩, v.hit⟩, fun n _ => ?_⟩
  simp only [Bool.or_eq_true, List.any_eq_true, Bool.not_eq_true', List.any_eq_false, beq_iff_eq,
    List.contains_iff_mem]
  by_cases h : ∃ e ∈ g.entries, BitVec.ofNat 8 n ∈ e.bytes
  · exact Or.inl h
  · exact Or.inr (v.miss _ fun e he hb => h ⟨e, he, hb⟩)

/-! ## Direct construction -/

def low (b : Byte) : Nat := (b &&& 15).toNat
def high (b : Byte) : Nat := (b >>> 4).toNat

theorem byte_ext {a b : Byte} (hl : low a = low b) (hh : high a = high b) : a = b := by
  apply BitVec.eq_of_toNat_eq
  have h15 : (15 : Byte).toNat = 2 ^ 4 - 1 := rfl
  simp only [low, high, BitVec.toNat_and, h15, Nat.and_two_pow_sub_one_eq_mod,
    BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow] at hl hh
  omega

/-- Adds a row of bytes to the part that has the same columns, or starts a part. -/
def mergeRow (row : List Byte) : List (List Nat × List Byte) → List (List Nat × List Byte)
  | [] => [(row.map low, row)]
  | p :: ps => if p.1 = row.map low then (p.1, p.2 ++ row) :: ps else p :: mergeRow row ps

/-- The parts of the first `n` rows. -/
def partsUpTo (bytes : List Byte) : Nat → List (List Nat × List Byte)
  | 0 => []
  | n + 1 =>
    let row := bytes.filter (high · == n)
    if row.isEmpty then partsUpTo bytes n else mergeRow row (partsUpTo bytes n)

/-- Divides a class into disjoint rectangles of the nibble grid. -/
def rectangles (c : ByteClass) : List ByteClass :=
  (partsUpTo c.bytes 16).map fun p => ⟨c.value, p.2⟩

/-- Every row of the part has exactly the columns `cols`. -/
def Rows (p : List Nat × List Byte) : Prop :=
  ∀ y ∈ p.2, ∀ b, high b = high y → (b ∈ p.2 ↔ low b ∈ p.1)

theorem mergeRow_spec (row : List Byte) (n : Nat) (hr : ∀ b ∈ row, high b = n)
    (hrow : Rows (row.map low, row)) (ps : List (List Nat × List Byte))
    (rows : ∀ p ∈ ps, Rows p) (lt : ∀ p ∈ ps, ∀ b ∈ p.2, high b < n)
    (dis : ps.Pairwise fun p q => ∀ b ∈ p.2, b ∉ q.2) :
    (∀ p ∈ mergeRow row ps, Rows p) ∧ (∀ p ∈ mergeRow row ps, ∀ b ∈ p.2, high b < n + 1) ∧
      ((mergeRow row ps).Pairwise fun p q => ∀ b ∈ p.2, b ∉ q.2) ∧
      (∀ b, (∃ p ∈ mergeRow row ps, b ∈ p.2) ↔ b ∈ row ∨ ∃ p ∈ ps, b ∈ p.2) := by
  induction ps with
  | nil =>
    refine ⟨by simpa [mergeRow] using hrow, ?_, by simp [mergeRow], by simp [mergeRow]⟩
    intro p hp b hb
    obtain rfl : p = (row.map low, row) := by simpa [mergeRow] using hp
    have := hr b hb; omega
  | cons p ps ih =>
    have rp := rows p List.mem_cons_self
    have lp := lt p List.mem_cons_self
    rw [List.pairwise_cons] at dis
    unfold mergeRow
    split
    · next he =>
      refine ⟨?_, ?_, ?_, ?_⟩
      · intro q hq
        rcases List.mem_cons.mp hq with rfl | hq
        · intro y hy b hb
          simp only [List.mem_append] at hy ⊢
          rcases hy with hy | hy
          · have := rp y hy b hb
            constructor
            · rintro (h | h)
              · exact this.mp h
              · rw [he]; exact List.mem_map_of_mem h
            · intro h; exact Or.inl (this.mpr h)
          · have := hrow y hy b hb
            simp only [← he] at this
            constructor
            · rintro (h | h)
              · exact (rp b h b rfl).mp h
              · exact this.mp h
            · intro h; exact Or.inr (this.mpr h)
        · exact rows q (List.mem_cons_of_mem _ hq)
      · intro q hq b hb
        rcases List.mem_cons.mp hq with rfl | hq
        · rcases List.mem_append.mp hb with h | h
          · have := lp b h; omega
          · have := hr b h; omega
        · have := lt q (List.mem_cons_of_mem _ hq) b hb; omega
      · rw [List.pairwise_cons]
        refine ⟨fun q hq b hb hb' => ?_, dis.2⟩
        rcases List.mem_append.mp hb with h | h
        · exact dis.1 q hq b h hb'
        · have := lt q (List.mem_cons_of_mem _ hq) b hb'
          have := hr b h; omega
      · intro b
        simp only [List.mem_cons, exists_eq_or_imp, List.mem_append]
        constructor
        · rintro ((h | h) | h)
          · exact Or.inr (Or.inl h)
          · exact Or.inl h
          · exact Or.inr (Or.inr h)
        · rintro (h | h | h)
          · exact Or.inl (Or.inr h)
          · exact Or.inl (Or.inl h)
          · exact Or.inr h
    · obtain ⟨i1, i2, i3, i4⟩ := ih (fun q h => rows q (List.mem_cons_of_mem _ h))
        (fun q h => lt q (List.mem_cons_of_mem _ h)) dis.2
      refine ⟨?_, ?_, ?_, ?_⟩
      · intro q hq
        rcases List.mem_cons.mp hq with rfl | hq
        · exact rp
        · exact i1 q hq
      · intro q hq b hb
        rcases List.mem_cons.mp hq with rfl | hq
        · have := lp b hb; omega
        · exact i2 q hq b hb
      · rw [List.pairwise_cons]
        refine ⟨fun q hq b hb hb' => ?_, i3⟩
        rcases (i4 b).mp ⟨q, hq, hb'⟩ with h | ⟨q', hq', h⟩
        · have := hr b h; have := lp b hb; omega
        · exact dis.1 q' hq' b hb h
      · intro b
        simp only [List.mem_cons, exists_eq_or_imp]
        rw [i4 b]
        constructor
        · rintro (h | h | h)
          · exact Or.inr (Or.inl h)
          · exact Or.inl h
          · exact Or.inr (Or.inr h)
        · rintro (h | h | h)
          · exact Or.inr (Or.inl h)
          · exact Or.inl h
          · exact Or.inr (Or.inr h)

theorem partsUpTo_spec (bytes : List Byte) (n : Nat) :
    (∀ p ∈ partsUpTo bytes n, Rows p) ∧ (∀ p ∈ partsUpTo bytes n, ∀ b ∈ p.2, high b < n) ∧
      ((partsUpTo bytes n).Pairwise fun p q => ∀ b ∈ p.2, b ∉ q.2) ∧
      (∀ b, (∃ p ∈ partsUpTo bytes n, b ∈ p.2) ↔ b ∈ bytes ∧ high b < n) := by
  induction n with
  | zero => simp [partsUpTo]
  | succ n ih =>
    obtain ⟨i1, i2, i3, i4⟩ := ih
    have hr : ∀ b, b ∈ bytes.filter (high · == n) ↔ b ∈ bytes ∧ high b = n := by simp
    unfold partsUpTo
    simp only
    split
    · next he =>
      refine ⟨i1, fun p hp b hb => by have := i2 p hp b hb; omega, i3, fun b => ?_⟩
      rw [i4 b]
      constructor
      · rintro ⟨h1, h2⟩; exact ⟨h1, by omega⟩
      · rintro ⟨h1, h2⟩
        refine ⟨h1, ?_⟩
        rcases Nat.lt_or_ge (high b) n with h | h
        · exact h
        · have := (hr b).mpr ⟨h1, by omega⟩
          rw [List.isEmpty_iff.mp he] at this; cases this
    · obtain ⟨m1, m2, m3, m4⟩ := mergeRow_spec (bytes.filter (high · == n)) n
        (fun b hb => ((hr b).mp hb).2) (by
          intro y hy b hb
          have hy := ((hr y).mp hy).2
          constructor
          · intro h; exact List.mem_map_of_mem h
          · intro h
            obtain ⟨x, hx, hl⟩ := List.mem_map.mp h
            have : b = x := byte_ext hl.symm (by rw [hb, hy, ((hr x).mp hx).2])
            rw [this]; exact hx) _ i1 i2 i3
      refine ⟨m1, m2, m3, fun b => ?_⟩
      rw [m4 b, i4 b, hr b]
      constructor
      · rintro (⟨h1, h2⟩ | ⟨h1, h2⟩) <;> exact ⟨h1, by omega⟩
      · rintro ⟨h1, h2⟩
        rcases Nat.lt_or_ge (high b) n with h | h
        · exact Or.inr ⟨h1, h⟩
        · exact Or.inl ⟨h1, by omega⟩

/-- A set of bytes that is a full rectangle of the nibble grid. -/
def Rectangle (bytes : List Byte) : Prop :=
  ∀ b, (∃ x ∈ bytes, low x = low b) → (∃ y ∈ bytes, high y = high b) → b ∈ bytes

theorem high_lt_16 (b : Byte) : high b < 16 := by
  unfold high
  rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow]; have := b.isLt; omega

theorem rectangles_spec (c : ByteClass) :
    (∀ p ∈ rectangles c, Rectangle p.bytes ∧ p.value = c.value ∧ ∀ b ∈ p.bytes, b ∈ c.bytes) ∧
      ((rectangles c).Pairwise fun p q => ∀ b ∈ p.bytes, b ∉ q.bytes) ∧
      (∀ b ∈ c.bytes, ∃ p ∈ rectangles c, b ∈ p.bytes) := by
  obtain ⟨h1, _, h3, h4⟩ := partsUpTo_spec c.bytes 16
  refine ⟨?_, ?_, ?_⟩
  · intro p hp
    obtain ⟨q, hq, rfl⟩ := List.mem_map.mp hp
    refine ⟨?_, rfl, fun b hb => ((h4 b).mp ⟨q, hq, hb⟩).1⟩
    rintro b ⟨x, hx, ex⟩ ⟨y, hy, ey⟩
    refine (h1 q hq y hy b ey.symm).mpr ?_
    rw [← ex]; exact (h1 q hq x hx x rfl).mp hx
  · unfold rectangles; rw [List.pairwise_map]; exact h3
  · intro b hb
    obtain ⟨q, hq, h⟩ := (h4 b).mpr ⟨hb, high_lt_16 b⟩
    exact ⟨⟨c.value, q.2⟩, List.mem_map_of_mem hq, h⟩

/-- One bit per part: bit `k` of `lo[i]` is set when part `k` has a byte in
column `i`, bit `k` of `hi[i]` when it has one in row `i`. -/
def table (parts : List ByteClass) : Group where
  lo := .ofFn fun i => ofBits (fun k => parts[k]?.any fun p => p.bytes.any (low · == i.val)) 8
  hi := .ofFn fun i => ofBits (fun k => parts[k]?.any fun p => p.bytes.any (high · == i.val)) 8
  entries := parts.zipIdx.map fun (p, k) => ⟨p.bytes, p.value, BitVec.twoPow 8 k⟩

theorem low_lt_16 (b : Byte) : low b < 16 := low_lt b

theorem raw_table (parts : List ByteClass) (rect : ∀ p ∈ parts, Rectangle p.bytes) (b : Byte)
    (k : Nat) (hk : k < 8) :
    ((table parts).raw b).getLsbD k = parts[k]?.any fun p => p.bytes.contains b := by
  have hl : (b &&& 15).toNat % 16 = low b := Nat.mod_eq_of_lt (low_lt_16 b)
  have hh : (b >>> 4).toNat % 16 = high b := Nat.mod_eq_of_lt (high_lt_16 b)
  unfold Group.raw table
  rw [BitVec.getLsbD_and]
  simp only [Vector.getElem_ofFn, getLsbD_ofBits, hk, decide_true, Bool.true_and, hl, hh]
  cases hp : parts[k]? with
  | none => rfl
  | some p =>
    have := rect p (List.mem_of_getElem? hp) b
    simp only [Option.any_some]
    rw [Bool.eq_iff_iff]
    simp only [Bool.and_eq_true, List.any_eq_true, beq_iff_eq, List.contains_iff_mem]
    exact ⟨fun ⟨h1, h2⟩ => this h1 h2, fun h => ⟨⟨b, h, rfl⟩, ⟨b, h, rfl⟩⟩⟩

theorem entries_table (parts : List ByteClass) (e : Entry) : e ∈ (table parts).entries ↔
    ∃ k, ∃ p, parts[k]? = some p ∧ e = ⟨p.bytes, p.value, BitVec.twoPow 8 k⟩ := by
  simp only [table, List.mem_map, Prod.exists, List.mk_mem_zipIdx_iff_getElem?]
  constructor
  · rintro ⟨p, k, h, rfl⟩; exact ⟨k, p, h, rfl⟩
  · rintro ⟨k, p, h, rfl⟩; exact ⟨p, k, h, rfl⟩

theorem toNat_twoPow {k : Nat} (h : k < 8) : (BitVec.twoPow 8 k).toNat = 2 ^ k := by
  rw [BitVec.toNat_twoPow]
  exact Nat.mod_eq_of_lt (Nat.pow_lt_pow_right (by decide) h)

/-- Direct construction always passes the check: at most log2(w) disjoint
rectangles, one bit each. -/
@[req "SOLVE-003"]
theorem table_check {w : Nat} (hw : w ≤ 256) (h0 : 0 < w) (parts : List ByteClass)
    (count : parts.length ≤ w.log2) (rect : ∀ p ∈ parts, Rectangle p.bytes)
    (dis : parts.Pairwise fun p q => ∀ b ∈ p.bytes, b ∉ q.bytes) :
    (table parts).check w = true := by
  have hpow : 2 ^ w.log2 ≤ w := Nat.log2_self_le (by omega)
  have h8 : w.log2 ≤ 8 := by
    rcases Nat.lt_or_ge 8 w.log2 with h | h
    · have : 2 ^ 9 ≤ 2 ^ w.log2 := Nat.pow_le_pow_right (by decide) h
      omega
    · exact h
  have idx : ∀ {k p}, parts[k]? = some p → k < w.log2 := by
    intro k p h
    have := (List.getElem?_eq_some_iff.mp h).1; omega
  have unique : ∀ {j k : Nat} {p q : ByteClass} {b : Byte}, parts[j]? = some p → parts[k]? = some q → b ∈ p.bytes →
      b ∈ q.bytes → j = k := by
    intro j k p q b hj hk hp hq
    obtain ⟨lj, rfl⟩ := List.getElem?_eq_some_iff.mp hj
    obtain ⟨lk, rfl⟩ := List.getElem?_eq_some_iff.mp hk
    rcases Nat.lt_trichotomy j k with h | h | h
    · exact absurd hq (List.pairwise_iff_getElem.mp dis j k lj lk h b hp)
    · exact h
    · exact absurd hp (List.pairwise_iff_getElem.mp dis k j lk lj h b hq)
  apply Group.check_of_valid
  constructor
  · intro e he
    obtain ⟨k, p, hk, rfl⟩ := (entries_table parts e).mp he
    have lt := idx hk
    simp only [toNat_twoPow (show k < 8 by omega)]
    have : 2 ^ k < 2 ^ w.log2 := Nat.pow_lt_pow_right (by decide) lt
    exact ⟨Nat.two_pow_pos k, by omega⟩
  · unfold table
    rw [List.pairwise_map, List.pairwise_iff_getElem]
    intro i j hi hj lt e
    simp only [List.getElem_zipIdx, Nat.zero_add] at e
    simp only [List.length_zipIdx] at hi hj
    have := congrArg BitVec.toNat e
    rw [toNat_twoPow (by omega), toNat_twoPow (by omega)] at this
    have : 2 ^ i < 2 ^ j := Nat.pow_lt_pow_right (by decide) lt
    omega
  · intro e he b hb
    obtain ⟨k, p, hk, rfl⟩ := (entries_table parts e).mp he
    have lt := idx hk
    apply BitVec.eq_of_getLsbD_eq
    intro j hj
    rw [raw_table parts rect b j hj, BitVec.getLsbD_twoPow]
    by_cases h : j = k
    · subst h
      have : p.bytes.contains b = true := by simpa using hb
      simp only [hk, Option.any_some, this]; simp [hj]
    · have : (parts[j]?.any fun p => p.bytes.contains b) = false := by
        cases hq : parts[j]? with
        | none => rfl
        | some q =>
          simp only [Option.any_some, Bool.eq_false_iff]
          intro hb'
          exact h (unique hq hk (by simpa using hb') hb)
      rw [this]; simp [Ne.symm h]
  · intro b hb e he
    obtain ⟨k, p, hk, rfl⟩ := (entries_table parts e).mp he
    have lt := idx hk
    have zero : (table parts).raw b = 0 := by
      apply BitVec.eq_of_getLsbD_eq
      intro j hj
      rw [raw_table parts rect b j hj]
      cases hq : parts[j]? with
      | none => simp
      | some q =>
        have := hb ⟨q.bytes, q.value, BitVec.twoPow 8 j⟩ ((entries_table parts _).mpr ⟨j, q, hq, rfl⟩)
        simpa using this
    simp only [zero, toNat_twoPow (show k < 8 by omega)]
    have := Nat.two_pow_pos k
    simp

/-! ## A round -/

/-- What z3 answers: both tables, and an internal value per class. -/
structure Answer where
  lo : Vector Byte 16
  hi : Vector Byte 16
  internal : List Byte

def Answer.group (a : Answer) (classes : List ByteClass) : Group :=
  ⟨a.lo, a.hi, (classes.zip a.internal).map fun (c, v) => ⟨c.bytes, c.value, v⟩⟩

/-- Splits a list into pieces of at most `n`. -/
def pieces {α : Type} (n : Nat) (l : List α) : List (List α) :=
  if _ : l = [] ∨ n = 0 then [] else l.take n :: pieces n (l.drop n)
termination_by l.length
decreasing_by
  have := List.length_pos_iff.mpr (fun e => ‹¬(l = [] ∨ n = 0)› (Or.inl e))
  simp; omega

/-- The rectangles of all classes. -/
def allParts (classes : List ByteClass) : List ByteClass := classes.flatMap rectangles

/-- The tables of one round: direct construction, else z3, else both halves on
their own. z3 is only asked when needed, and its failure to run is an error.
`ask` is z3: an error, "no table exists", or an answer. -/
@[req "SOLVE-004"]
def solveRound (w : Nat) (ask : List ByteClass → Except String (Option Answer))
    (classes : List ByteClass) : Except String (List Group) :=
  if classes = [] then .ok []
  else
    let parts := allParts classes
    if parts.length ≤ w.log2 then .ok [table parts]
    else
      match ask classes with
      | .error e => .error e
      | .ok (some a) =>
        if a.internal.length = classes.length ∧ (a.group classes).check w = true then
          .ok [a.group classes]
        else .error "its table is wrong"
      | .ok none =>
        if _ : classes.length < 2 then .ok ((pieces w.log2 parts).map table)
        else do
          let left ← solveRound w ask (classes.take (classes.length / 2))
          let right ← solveRound w ask (classes.drop (classes.length / 2))
          return left ++ right
termination_by classes.length
decreasing_by all_goals simp; omega

/-- The groups pass the check and yield the class values. -/
structure Solves (w : Nat) (groups : List Group) (classes : List ByteClass) : Prop where
  check : ∀ g ∈ groups, g.check w = true
  sound : ∀ g ∈ groups, ∀ e ∈ g.entries, ∃ c ∈ classes, e.value = c.value ∧ ∀ b ∈ e.bytes, b ∈ c.bytes
  complete : ∀ c ∈ classes, ∀ b ∈ c.bytes, ∃ g ∈ groups, ∃ e ∈ g.entries, b ∈ e.bytes

theorem pieces_spec {α : Type} (n : Nat) (hn : 0 < n) (l : List α) :
    (∀ p ∈ pieces n l, p.length ≤ n ∧ p.Sublist l) ∧ ∀ a ∈ l, ∃ p ∈ pieces n l, a ∈ p := by
  induction l using pieces.induct n with
  | case1 l h =>
    rw [pieces, dif_pos h]
    rcases h with rfl | h
    · simp
    · omega
  | case2 l h ih =>
    rw [pieces, dif_neg h]
    refine ⟨?_, ?_⟩
    · intro p hp
      rcases List.mem_cons.mp hp with rfl | hp
      · exact ⟨by simp; omega, List.take_sublist _ _⟩
      · exact ⟨(ih.1 p hp).1, (ih.1 p hp).2.trans (List.drop_sublist _ _)⟩
    · intro a ha
      rw [← List.take_append_drop n l] at ha
      rcases List.mem_append.mp ha with h | h
      · exact ⟨_, List.mem_cons_self, h⟩
      · obtain ⟨p, hp, h⟩ := ih.2 a h
        exact ⟨p, List.mem_cons_of_mem _ hp, h⟩

theorem table_solves {w : Nat} (hw : w ≤ 256) (h0 : 0 < w) (ps : List (List ByteClass))
    (classes : List ByteClass) (count : ∀ p ∈ ps, p.length ≤ w.log2)
    (rect : ∀ p ∈ ps, ∀ q ∈ p, Rectangle q.bytes)
    (dis : ∀ p ∈ ps, p.Pairwise fun p q => ∀ b ∈ p.bytes, b ∉ q.bytes)
    (sound : ∀ p ∈ ps, ∀ q ∈ p, ∃ c ∈ classes, q.value = c.value ∧ ∀ b ∈ q.bytes, b ∈ c.bytes)
    (complete : ∀ c ∈ classes, ∀ b ∈ c.bytes, ∃ p ∈ ps, ∃ q ∈ p, b ∈ q.bytes) :
    Solves w (ps.map table) classes where
  check := by
    intro g hg
    obtain ⟨p, hp, rfl⟩ := List.mem_map.mp hg
    exact table_check hw h0 p (count p hp) (rect p hp) (dis p hp)
  sound := by
    intro g hg e he
    obtain ⟨p, hp, rfl⟩ := List.mem_map.mp hg
    obtain ⟨k, q, hk, rfl⟩ := (entries_table p e).mp he
    exact sound p hp q (List.mem_of_getElem? hk)
  complete := by
    intro c hc b hb
    obtain ⟨p, hp, q, hq, h⟩ := complete c hc b hb
    obtain ⟨k, hk, rfl⟩ := List.getElem_of_mem hq
    exact ⟨table p, List.mem_map_of_mem hp, ⟨_, _, BitVec.twoPow 8 k⟩,
      (entries_table p _).mpr ⟨k, _, List.getElem?_eq_getElem hk, rfl⟩, h⟩

theorem allParts_spec (classes : List ByteClass)
    (dis : classes.Pairwise fun c d => ∀ b ∈ c.bytes, b ∉ d.bytes) :
    (∀ q ∈ allParts classes, Rectangle q.bytes) ∧
    ((allParts classes).Pairwise fun p q => ∀ b ∈ p.bytes, b ∉ q.bytes) ∧
    (∀ q ∈ allParts classes, ∃ c ∈ classes, q.value = c.value ∧
      ∀ b ∈ q.bytes, b ∈ c.bytes) ∧
    (∀ c ∈ classes, ∀ b ∈ c.bytes, ∃ q ∈ allParts classes, b ∈ q.bytes) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro q hq
    obtain ⟨c, _, h⟩ := List.mem_flatMap.mp hq
    exact ((rectangles_spec c).1 q h).1
  · rw [allParts, List.flatMap_def, List.pairwise_flatten]
    refine ⟨?_, ?_⟩
    · intro l hl
      obtain ⟨c, _, rfl⟩ := List.mem_map.mp hl
      exact (rectangles_spec c).2.1
    · rw [List.pairwise_map]
      refine dis.imp fun {c d} h p hp q hq b hb hb' => ?_
      exact h b (((rectangles_spec c).1 p hp).2.2 b hb) (((rectangles_spec d).1 q hq).2.2 b hb')
  · intro q hq
    obtain ⟨c, hc, h⟩ := List.mem_flatMap.mp hq
    exact ⟨c, hc, ((rectangles_spec c).1 q h).2⟩
  · intro c hc b hb
    obtain ⟨p, hp, h⟩ := (rectangles_spec c).2.2 b hb
    exact ⟨p, List.mem_flatMap.mpr ⟨c, hc, hp⟩, h⟩

/-- Every table a round ends up with is right, whatever z3 answers. Splitting
ends, because `solveRound` is a total function. -/
@[req "SOLVE-005"]
theorem solveRound_solves {w : Nat} (hw : w ≤ 256) (h2 : 2 ≤ w)
    (ask : List ByteClass → Except String (Option Answer)) (classes : List ByteClass)
    (dis : classes.Pairwise fun c d => ∀ b ∈ c.bytes, b ∉ d.bytes) (groups : List Group)
    (h : solveRound w ask classes = .ok groups) : Solves w groups classes := by
  have hlog : 0 < w.log2 := by
    have := (Nat.le_log2 (n := w) (k := 1) (by omega)).mpr (by omega); omega
  induction classes using solveRound.induct w ask generalizing groups with
  | case1 =>
    rw [solveRound, if_pos rfl] at h; cases h
    exact ⟨by simp, by simp, by simp⟩
  | case2 classes ne parts le =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_pos le] at h; cases h
    obtain ⟨f1, f2, f3, f4⟩ := allParts_spec classes dis
    exact table_solves hw (by omega) [parts] classes (by simpa using le) (by simpa using f1)
      (by simpa using f2) (by simpa using f3) (by simpa using f4)
  | case3 classes ne parts gt e he =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_neg gt, he] at h; cases h
  | case4 classes ne parts gt a ha good =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_neg gt, ha] at h
    simp only at h
    rw [if_pos good] at h; cases h
    refine ⟨by simpa using good.2, ?_, ?_⟩
    · intro g hg e he
      obtain rfl := List.mem_singleton.mp hg
      obtain ⟨⟨c, v⟩, hc, rfl⟩ := List.mem_map.mp he
      exact ⟨c, (List.of_mem_zip hc).1, rfl, fun _ h => h⟩
    · intro c hc b hb
      obtain ⟨i, hi, rfl⟩ := List.getElem_of_mem hc
      refine ⟨_, List.mem_singleton_self _, ⟨classes[i].bytes, classes[i].value,
        a.internal[i]'(by rw [good.1]; exact hi)⟩, List.mem_map.mpr
        ⟨(classes[i], a.internal[i]'(by rw [good.1]; exact hi)), ?_, rfl⟩, hb⟩
      rw [List.mem_iff_getElem]
      exact ⟨i, by simp [good.1, hi], by simp⟩
  | case5 classes ne parts gt a ha bad =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_neg gt, ha] at h
    simp only at h
    rw [if_neg bad] at h; cases h
  | case6 classes ne parts gt ha lt =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_neg gt, ha] at h
    simp only at h
    rw [dif_pos lt] at h; cases h
    obtain ⟨f1, f2, f3, f4⟩ := allParts_spec classes dis
    obtain ⟨p1, p2⟩ := pieces_spec w.log2 hlog parts
    refine table_solves hw (by omega) _ classes (fun p hp => (p1 p hp).1)
      (fun p hp q hq => f1 q ((p1 p hp).2.subset hq)) (fun p hp => f2.sublist (p1 p hp).2)
      (fun p hp q hq => f3 q ((p1 p hp).2.subset hq)) ?_
    intro c hc b hb
    obtain ⟨q, hq, h⟩ := f4 c hc b hb
    obtain ⟨p, hp, h'⟩ := p2 q hq
    exact ⟨p, hp, q, h', h⟩
  | case7 classes ne parts gt ha ge ihl ihr =>
    rw [solveRound, if_neg ne] at h
    simp only at h
    rw [if_neg gt, ha] at h
    simp only at h
    rw [dif_neg ge] at h
    cases hl : solveRound w ask (classes.take (classes.length / 2)) with
    | error e => rw [hl] at h; cases h
    | ok left =>
      cases hr : solveRound w ask (classes.drop (classes.length / 2)) with
      | error e => rw [hl, hr] at h; cases h
      | ok right =>
        rw [hl, hr] at h; cases h
        have sl := ihl (dis.sublist (List.take_sublist _ _)) left hl
        have sr := ihr (dis.sublist (List.drop_sublist _ _)) right hr
        refine ⟨?_, ?_, ?_⟩
        · intro g hg
          rcases List.mem_append.mp hg with h | h
          · exact sl.check g h
          · exact sr.check g h
        · intro g hg e he
          rcases List.mem_append.mp hg with h | h
          · obtain ⟨c, hc, h⟩ := sl.sound g h e he
            exact ⟨c, List.mem_of_mem_take hc, h⟩
          · obtain ⟨c, hc, h⟩ := sr.sound g h e he
            exact ⟨c, List.mem_of_mem_drop hc, h⟩
        · intro c hc b hb
          rw [← List.take_append_drop (classes.length / 2) classes] at hc
          rcases List.mem_append.mp hc with h | h
          · obtain ⟨g, hg, h⟩ := sl.complete c h b hb
            exact ⟨g, List.mem_append_left _ hg, h⟩
          · obtain ⟨g, hg, h⟩ := sr.complete c h b hb
            exact ⟨g, List.mem_append_right _ hg, h⟩

/-! ## ORing contributions -/

theorem foldl_or_eq {α : Type} (l : List α) (f : α → Byte) (v init : Byte)
    (hi : init = 0 ∨ init = v) (hf : ∀ a ∈ l, f a = 0 ∨ f a = v) :
    (l.foldl (fun acc a => acc ||| f a) init = 0 ∨ l.foldl (fun acc a => acc ||| f a) init = v) ∧
      (init = v ∨ (∃ a ∈ l, f a = v) → l.foldl (fun acc a => acc ||| f a) init = v) := by
  induction l generalizing init with
  | nil => exact ⟨hi, by simp⟩
  | cons a l ih =>
    have ha := hf a List.mem_cons_self
    have step : (init ||| f a = 0 ∨ init ||| f a = v) ∧
        (init = v ∨ f a = v → init ||| f a = v) := by
      rcases hi with h | h <;> rcases ha with h' | h' <;> rw [h, h'] <;> simp
    obtain ⟨i1, i2⟩ := ih (init ||| f a) step.1 fun b hb => hf b (List.mem_cons_of_mem _ hb)
    refine ⟨i1, fun h => i2 ?_⟩
    rcases h with h | ⟨b, hb, h⟩
    · exact Or.inl (step.2 (Or.inl h))
    · rcases List.mem_cons.mp hb with rfl | hb
      · exact Or.inl (step.2 (Or.inr h))
      · exact Or.inr ⟨b, hb, h⟩

/-- Together the groups of a round yield what the round needs, for all 256 bytes. -/
@[req "ENGINE-004"]
theorem roundValue_eq {w : Nat} {groups : List Group} {classes : List ByteClass}
    (s : Solves w groups classes) (sep : Separate classes) (b : Byte) :
    roundValue groups b = classValue classes b := by
  have each : ∀ g ∈ groups, g.wanted b = 0 ∧ (∀ e ∈ g.entries, b ∉ e.bytes) ∨
      g.wanted b = classValue classes b := by
    intro g hg
    unfold Group.wanted
    cases h : g.entries.find? (·.bytes.contains b) with
    | none => exact Or.inl ⟨rfl, by simpa using h⟩
    | some e =>
      right
      have hb : b ∈ e.bytes := by simpa using List.find?_some h
      obtain ⟨c, hc, hv, sub⟩ := s.sound g hg e (List.mem_of_find?_eq_some h)
      rw [classValue_of_mem sep hc (sub b hb)]; exact hv
  have key := foldl_or_eq groups (·.wanted b) (classValue classes b) 0 (Or.inl rfl)
    (fun g hg => (each g hg).imp And.left id)
  unfold roundValue
  rcases classValue_cases classes b with h | ⟨c, hc, hb, _⟩
  · rcases key.1 with h' | h'
    · rw [h', h]
    · exact h'
  · refine key.2 (Or.inr ?_)
    obtain ⟨g, hg, e, he, hb'⟩ := s.complete c hc b hb
    refine ⟨g, hg, ?_⟩
    rcases each g hg with ⟨_, h⟩ | h
    · exact absurd hb' (h e he)
    · exact h

end Findchars
