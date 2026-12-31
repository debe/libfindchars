import Findchars.Spec

/-!
# Shuffle tables

Models `GroupTable` and `Group` in Rust, `GroupTable` in Java.
-/

namespace Findchars

/-- Bytes that must yield `value` in one round. `internal` is the raw value that
stands for them inside their group. -/
structure Entry where
  bytes : List Byte
  value : Byte
  internal : Byte

/-- A shuffle group. -/
structure Group where
  lo : Vector Byte 16
  hi : Vector Byte 16
  entries : List Entry

namespace Group

/-- The AND of both table lookups. -/
def raw (g : Group) (b : Byte) : Byte :=
  g.lo[(b &&& 15).toNat % 16]'(Nat.mod_lt _ (by decide)) &&&
  g.hi[(b >>> 4).toNat % 16]'(Nat.mod_lt _ (by decide))

/-- The clean table: from internal to final values, zero elsewhere. -/
def clean (g : Group) (v : Byte) : Byte :=
  ((g.entries.find? (·.internal == v)).map (·.value)).getD 0

/-- The table check, for vectors of `w` bytes. -/
def check (g : Group) (w : Nat) : Bool :=
  g.entries.all (fun e => 0 < e.internal.toNat && e.internal.toNat < w) &&
  decide (g.entries.Pairwise (·.internal ≠ ·.internal)) &&
  g.entries.all (fun e => e.bytes.all fun b => g.raw b == e.internal) &&
  (List.range 256).all fun n =>
    let b := BitVec.ofNat 8 n
    g.entries.any (·.bytes.contains b) ||
      !g.entries.any fun e => e.internal.toNat == (g.raw b).toNat % w

/-- A lookup whose last shuffle uses the low bits of the index only (AVX-512,
AVX2 for 32 lanes, `selectFrom` in Java). -/
def lookupTruncating (g : Group) (w : Nat) (b : Byte) : Byte :=
  g.clean (BitVec.ofNat 8 ((g.raw b).toNat % w))

/-- A lookup whose last shuffle yields zero for an index of `w` or more (NEON). -/
def lookupZeroing (g : Group) (w : Nat) (b : Byte) : Byte :=
  if (g.raw b).toNat < w then g.clean (g.raw b) else 0

/-- What a group must yield: the value of the entry that lists the byte, or zero. -/
def wanted (g : Group) (b : Byte) : Byte :=
  ((g.entries.find? (·.bytes.contains b)).map (·.value)).getD 0

theorem clean_of_mem {g : Group} (distinct : g.entries.Pairwise (·.internal ≠ ·.internal))
    {e : Entry} (he : e ∈ g.entries) : g.clean e.internal = e.value := by
  unfold clean
  generalize g.entries = l at distinct he
  induction l with
  | nil => cases he
  | cons a l ih =>
    rw [List.pairwise_cons] at distinct
    rcases List.mem_cons.mp he with rfl | he'
    · simp
    · have : (a.internal == e.internal) = false := by simpa using distinct.1 e he'
      simpa [List.find?_cons, this] using ih distinct.2 he'

theorem clean_eq_zero {g : Group} {v : Byte} (h : ∀ e ∈ g.entries, e.internal ≠ v) :
    g.clean v = 0 := by
  have : g.entries.find? (·.internal == v) = none := by simpa using h
  simp [clean, this]

/-- The facts that `check` establishes. -/
structure Valid (g : Group) (w : Nat) : Prop where
  bounds : ∀ e ∈ g.entries, 0 < e.internal.toNat ∧ e.internal.toNat < w
  distinct : g.entries.Pairwise (·.internal ≠ ·.internal)
  hit : ∀ e ∈ g.entries, ∀ b ∈ e.bytes, g.raw b = e.internal
  miss : ∀ b, (∀ e ∈ g.entries, b ∉ e.bytes) →
    ∀ e ∈ g.entries, e.internal.toNat ≠ (g.raw b).toNat % w

theorem valid_of_check {g : Group} {w : Nat} (h : g.check w = true) : g.Valid w := by
  simp only [check, Bool.and_eq_true, List.all_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  obtain ⟨⟨⟨bounds, distinct⟩, hit⟩, miss⟩ := h
  refine ⟨bounds, distinct, hit, ?_⟩
  intro b hb e he heq
  have := miss b.toNat (List.mem_range.mpr b.isLt)
  simp only [BitVec.ofNat_toNat, BitVec.setWidth_eq, Bool.or_eq_true, List.any_eq_true,
    Bool.not_eq_true', List.any_eq_false, List.contains_iff_mem, beq_iff_eq] at this
  rcases this with ⟨e', he', hb'⟩ | none
  · exact hb e' he' hb'
  · exact none e he heq

/-- A table that passes the check classifies all 256 bytes correctly. Where the
table came from does not matter: direct construction, z3 or a file. -/
@[req "SOLVE-001"]
theorem lookup_correct {g : Group} {w : Nat} (h : g.check w = true) (b : Byte) :
    g.lookupTruncating w b = g.wanted b ∧ g.lookupZeroing w b = g.wanted b := by
  have v := valid_of_check h
  unfold wanted
  cases found : g.entries.find? (·.bytes.contains b) with
  | some e =>
    have he := List.mem_of_find?_eq_some found
    have hb : b ∈ e.bytes := by simpa using List.find?_some found
    have raw := v.hit e he b hb
    have lt := (v.bounds e he).2
    simp [lookupTruncating, lookupZeroing, raw, lt, Nat.mod_eq_of_lt lt,
      clean_of_mem v.distinct he]
  | none =>
    have hb : ∀ e ∈ g.entries, b ∉ e.bytes := by simpa using found
    have miss := v.miss b hb
    constructor
    · refine clean_eq_zero fun e he eq => miss e he ?_
      have small : (g.raw b).toNat % w < 256 :=
        Nat.lt_of_le_of_lt (Nat.mod_le _ _) (g.raw b).isLt
      rw [eq, BitVec.toNat_ofNat]
      exact Nat.mod_eq_of_lt small
    · simp only [lookupZeroing, Option.map_none, Option.getD_none]
      split
      · next lt =>
        refine clean_eq_zero fun e he eq => miss e he ?_
        rw [eq, Nat.mod_eq_of_lt lt]
      · rfl

end Group

end Findchars
