import Findchars.Utf8

/-!
# Valid configurations

Models `validate` in `target.rs` and `Target.java`, without names.
-/

namespace Findchars

namespace Target

/-- The bytes that a single-byte target matches; none for a multi-byte character. -/
def single : Target → Byte → Bool
  | .bytes set, b => set.contains b
  | .char c, b => isAscii c && utf8 c == [b]
  | .range lo hi, b => decide (lo ≤ b) && decide (b ≤ hi)

/-- The encoding of a multi-byte character. -/
def multi : Target → Option Char
  | .char c => if isAscii c then none else some c
  | _ => none

def wellFormed : Target → Bool
  | .bytes set => !set.isEmpty && set.all fun b => decide (b < 128)
  | .char _ => true
  | .range lo hi => decide (lo ≤ hi)

/-- Whether `b` belongs to this target: as a match, or as the start of its character. -/
def claims (t : Target) (b : Byte) : Bool :=
  t.single b || t.multi.any fun c => (utf8 c).head? == some b

/-- Whether two targets could both match at one offset. -/
def overlaps (t u : Target) : Bool :=
  (List.range 256).any fun n =>
    let b := BitVec.ofNat 8 n
    match t.multi, u.multi with
    | some c, some d => c == d
    | _, _ => t.claims b && u.claims b

end Target

/-- Targets are few enough, not empty, and at most one matches at any offset. -/
def valid (targets : List Target) : Bool :=
  !targets.isEmpty && decide (targets.length ≤ 255) && targets.all Target.wellFormed &&
    decide (targets.Pairwise fun t u => t.overlaps u = false)

structure Valid (targets : List Target) : Prop where
  count : targets.length ≤ 255
  wellFormed : ∀ t ∈ targets, t.wellFormed = true
  separate : targets.Pairwise fun t u => t.overlaps u = false

theorem valid_iff {targets : List Target} (h : valid targets = true) : Valid targets := by
  simp only [valid, Bool.and_eq_true, decide_eq_true_eq, List.all_eq_true] at h
  exact ⟨h.1.1.2, h.1.2, h.2⟩

namespace Target

theorem overlaps_false {t u : Target} (h : t.overlaps u = false) (b : Byte) :
    match t.multi, u.multi with
    | some c, some d => c ≠ d
    | _, _ => ¬(t.claims b = true ∧ u.claims b = true) := by
  simp only [overlaps, List.any_eq_false, List.mem_range] at h
  have := h b.toNat b.isLt
  simp only [BitVec.ofNat_toNat, BitVec.setWidth_eq] at this
  revert this
  cases t.multi <;> cases u.multi <;> simp

theorem single_multi {t : Target} {c : Char} (h : t.multi = some c) :
    t = .char c ∧ isAscii c = false := by
  cases t with
  | char d =>
    simp only [multi] at h
    split at h
    · cases h
    · next hd => cases h; exact ⟨rfl, by simpa using hd⟩
  | _ => cases h

/-- What a match at `i` means for the bytes there. -/
theorem matchesAt_iff (t : Target) (data : List Byte) (i : Nat) : t.matchesAt data i = true ↔
    (∃ b, data[i]? = some b ∧ t.single b = true) ∨
    (∃ c, t.multi = some c ∧ utf8 c <+: data.drop i) := by
  cases t with
  | bytes set => cases h : data[i]? <;> simp [matchesAt, single, multi, h]
  | range lo hi => cases h : data[i]? <;> simp [matchesAt, single, multi, h]
  | char c =>
    cases h : isAscii c with
    | false => simp [matchesAt, single, multi, h]
    | true =>
      obtain ⟨b, hb, _⟩ := utf8_ascii c h
      simp only [matchesAt, single, multi, h, hb, Bool.true_and, if_true, List.isPrefixOf_iff_prefix,
        beq_iff_eq, List.cons.injEq, and_true, reduceCtorEq, false_and, exists_false, or_false]
      cases hd : data.drop i with
      | nil =>
        have : data[i]? = none := by rw [← List.head?_drop, hd]; rfl
        simp [this]
      | cons x l =>
        have : data[i]? = some x := by rw [← List.head?_drop, hd]; rfl
        simp [this, List.cons_prefix_cons]

theorem claims_of_matches {t : Target} {data : List Byte} {i : Nat}
    (h : t.matchesAt data i = true) : ∃ b, data[i]? = some b ∧ t.claims b = true := by
  rcases (matchesAt_iff t data i).mp h with ⟨b, hb, hs⟩ | ⟨c, hc, l, hl⟩
  · exact ⟨b, hb, by simp [claims, hs]⟩
  · cases hu : utf8 c with
    | nil => have := utf8_length_pos c; simp [hu] at this
    | cons b bs =>
      refine ⟨b, ?_, by simp [claims, hc, hu]⟩
      rw [← List.head?_drop, ← hl, hu]; rfl

end Target

/-- At most one target matches at an offset. -/
@[req "ENGINE-016"]
theorem match_unique {targets : List Target} (v : Valid targets) (data : List Byte) (i j k : Nat)
    (hj : j < targets.length) (hk : k < targets.length)
    (mj : targets[j].matchesAt data i = true) (mk : targets[k].matchesAt data i = true) :
    j = k := by
  have main : ∀ j k (hj : j < targets.length) (hk : k < targets.length), j < k →
      targets[j].matchesAt data i = true → targets[k].matchesAt data i = true → False := by
    intro j k hj hk lt mj mk
    have sep := List.pairwise_iff_getElem.mp v.separate j k hj hk lt
    obtain ⟨b, hb, cj⟩ := Target.claims_of_matches mj
    obtain ⟨b', hb', ck⟩ := Target.claims_of_matches mk
    obtain rfl : b = b' := Option.some.inj (hb.symm.trans hb')
    have := Target.overlaps_false sep b
    split at this
    · next c d hc hd =>
      apply this
      have pc := (Target.matchesAt_iff _ data i).mp mj
      have pd := (Target.matchesAt_iff _ data i).mp mk
      obtain ⟨ec, ac⟩ := Target.single_multi hc
      obtain ⟨ed, ad⟩ := Target.single_multi hd
      have pc : utf8 c <+: data.drop i := by simpa [ec, Target.single, ac, Target.multi] using pc
      have pd : utf8 d <+: data.drop i := by simpa [ed, Target.single, ad, Target.multi] using pd
      exact utf8_unique c d _ pc pd
    · exact this ⟨cj, ck⟩
  rcases Nat.lt_trichotomy j k with h | h | h
  · exact (main j k hj hk h mj mk).elim
  · exact h
  · exact (main k j hk hj h mk mj).elim

/-- A result holds `(i, j)` exactly if target `j` matches at offset `i`: nothing
is missed, and nothing else is reported. -/
@[req "ENGINE-006"]
theorem mem_spec {targets : List Target} (v : Valid targets) (data : List Byte) (i j : Nat) :
    (i, j) ∈ spec targets data ↔
      i < data.length ∧ ∃ h : j < targets.length, targets[j].matchesAt data i = true := by
  simp only [spec, List.mem_filterMap, List.mem_range, Option.map_eq_some_iff]
  constructor
  · rintro ⟨i', hi, j', hj, e⟩
    obtain ⟨rfl, rfl⟩ := Prod.mk.inj e
    obtain ⟨h, m, _⟩ := List.findIdx?_eq_some_iff_getElem.mp hj
    exact ⟨hi, h, m⟩
  · rintro ⟨hi, h, m⟩
    refine ⟨i, hi, j, ?_, rfl⟩
    cases e : targets.findIdx? (·.matchesAt data i) with
    | none =>
      have := List.findIdx?_eq_none_iff.mp e _ (List.getElem_mem h)
      rw [m] at this; cases this
    | some k =>
      obtain ⟨hk, mk, _⟩ := List.findIdx?_eq_some_iff_getElem.mp e
      rw [match_unique v data i k j hk h mk m]

end Findchars
