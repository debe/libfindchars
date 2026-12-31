import Findchars.Engine

/-!
# The quote filter, as a rule about matches
-/

namespace Findchars

/-- Whether an odd number of quotes lies before offset `i`. -/
def insideAt (quote : Nat) (ms : List (Nat × Nat)) (i : Nat) : Bool :=
  (ms.filter fun m => m.2 == quote && decide (m.1 < i)).length % 2 == 1

/-- The reference search with a quote target: quotes stay, and so does every
match with an even number of quotes before it. -/
@[req "CSV-003"]
def specQuoted (targets : List Target) (quote : Nat) (data : List Byte) : List (Nat × Nat) :=
  let ms := spec targets data
  ms.filter fun m => m.2 == quote || !insideAt quote ms m.1

theorem parity_count (t : Nat → Bool) (i : Nat) :
    parity t i = (((List.range (i + 1)).filter t).length % 2 == 1) := by
  induction i with
  | zero => cases h : t 0 <;> simp [parity, List.range_succ, h]
  | succ i ih =>
    rw [parity, ih, List.range_succ (n := i + 1), List.filter_append, List.length_append]
    generalize ((List.range (i + 1)).filter t).length = n
    cases h : t (i + 1)
    · simp [h]
    · have : n % 2 = 0 ∨ n % 2 = 1 := by omega
      rcases this with e | e <;> simp [h, e, Nat.add_mod]

theorem length_filter_filterMap {α β : Type} (l : List α) (f : α → Option β) (P : β → Bool) :
    ((l.filterMap f).filter P).length = (l.filter fun a => (f a).any P).length := by
  induction l with
  | nil => rfl
  | cons a l ih =>
    rw [List.filterMap_cons, List.filter_cons]
    cases h : f a with
    | none => simpa using ih
    | some b => cases hp : P b <;> simp [hp, ih]

theorem range_filter_lt (n i : Nat) (hi : i ≤ n) (t : Nat → Bool) :
    (List.range n).filter (fun j => t j && decide (j < i)) = (List.range i).filter t := by
  obtain ⟨d, rfl⟩ : ∃ d, n = i + d := ⟨n - i, by omega⟩
  rw [List.range_add, List.filter_append]
  have h1 : (List.range i).filter (fun j => t j && decide (j < i)) = (List.range i).filter t :=
    List.filter_congr fun j hj => by simp [List.mem_range.mp hj]
  have h2 : ((List.range d).map (i + ·)).filter (fun j => t j && decide (j < i)) = [] := by
    simp only [List.filter_eq_nil_iff, List.mem_map]
    rintro x ⟨j, _, rfl⟩
    have : ¬ i + j < i := by omega
    simp [this]
  rw [h1, h2, List.append_nil]

theorem filtered_correct {targets : List Target} (v : Valid targets) (quote : Nat)
    (hq : quote < targets.length) (data : List Byte) :
    (emitLanes 0 (quoteScan (some (stored quote)) false
      ((List.range data.length).map (storedAt targets data))).1).map decode =
      specQuoted targets quote data := by
  have count := v.count
  have value : ∀ i, storedAt targets data i =
      (match targets.findIdx? (·.matchesAt data i) with | some j => stored j | none => 0) :=
    fun _ => rfl
  have small : ∀ {i j}, targets.findIdx? (·.matchesAt data i) = some j → j < 255 := by
    intro i j h
    obtain ⟨hj, _⟩ := List.findIdx?_eq_some_iff_getElem.mp h; omega
  have isQuote : ∀ i, (storedAt targets data i == stored quote) =
      ((targets.findIdx? (·.matchesAt data i)).map (i, ·)).any (fun m => m.2 == quote) := by
    intro i
    rw [value]
    cases h : targets.findIdx? (·.matchesAt data i) with
    | none =>
      have := stored_ne_zero (i := quote) (by omega)
      simpa using fun e => this e.symm
    | some j =>
      simp only [Option.map_some, Option.any_some]
      rw [Bool.eq_iff_iff, beq_iff_eq, beq_iff_eq]
      exact ⟨stored_inj (small h) (by omega), fun e => by rw [e]⟩
  have get : ∀ i < data.length, ((List.range data.length).map (storedAt targets data)).getD i 0 =
      storedAt targets data i := fun i hi => getD_map_range _ _ _ hi
  rw [emitLanes_eq, quoteScan_length]
  simp only [List.length_map, List.length_range, List.map_map, Nat.zero_add]
  unfold specQuoted
  simp only
  generalize hms : spec targets data = ms
  rw [← hms, spec, List.filter_filterMap, ← List.filterMap_eq_map, List.filterMap_filter]
  apply filterMap_congr
  intro i hi
  have hi := List.mem_range.mp hi
  have lane : (quoteScan (some (stored quote)) false
      ((List.range data.length).map (storedAt targets data))).1.getD i 0 =
      if storedAt targets data i == stored quote || !insideAt quote ms i
        then storedAt targets data i else 0 := by
    have hl : i < ((List.range data.length).map (storedAt targets data)).length := by simpa using hi
    have hl' := hl
    rw [← quoteScan_length (some (stored quote)) false] at hl'
    have e : ∀ (l : List Byte) (h : i < l.length), l.getD i 0 = l[i] := by
      intro l h; simp [List.getD, h]
    rw [e _ hl', quoteScan_getElem _ _ _ _ hl]
    simp only [List.getElem_map, List.getElem_range, Bool.false_xor]
    rw [parity_congr i (fun j hj => by rw [get j (by omega)])]
    by_cases hqi : (storedAt targets data i == stored quote) = true
    · simp [hqi]
    · have hqi : (storedAt targets data i == stored quote) = false := by simpa using hqi
      have same : parity (fun j => storedAt targets data j == stored quote) i =
          insideAt quote ms i := by
        rw [parity_count, List.range_succ, List.filter_append, insideAt, ← hms, spec,
          length_filter_filterMap]
        have : (List.range data.length).filter (fun a =>
            ((targets.findIdx? (·.matchesAt data a)).map (a, ·)).any
              fun m => m.2 == quote && decide (m.1 < i)) =
            (List.range data.length).filter fun a =>
              (storedAt targets data a == stored quote) && decide (a < i) := by
          apply List.filter_congr
          intro a _
          rw [isQuote]
          cases targets.findIdx? (·.matchesAt data a) <;> simp
        rw [this, range_filter_lt _ _ (by omega)]
        simp [hqi]
      rw [same]
  rw [lane]
  have q := isQuote i
  cases h : targets.findIdx? (·.matchesAt data i) with
  | none =>
    have z : storedAt targets data i = 0 := by rw [value, h]
    simp [z]
  | some j =>
    have hs : storedAt targets data i = stored j := by rw [value, h]
    have hj := small h
    have nz := stored_ne_zero hj
    rw [h] at q
    simp only [Option.map_some, Option.any_some] at q
    simp only [Function.comp_apply, lane, q, Option.map_some, Option.filter_some]
    have hms' := hms
    unfold spec at hms'
    rw [hms']
    by_cases hk : (j == quote || !insideAt quote ms i) = true
    · rw [if_pos hk, if_pos hk, hs]
      have nz : ¬ stored j = 0#8 := nz
      simp [nz, decode_stored hj]
    · rw [if_neg hk, if_neg hk]
      simp

end Findchars
