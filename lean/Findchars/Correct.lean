import Findchars.Vpa.Quotes
import Findchars.Vpa.Pushdown
import Findchars.Java.Loop
import Findchars.Rust.Neon
import Findchars.Rust.Avx2
import Findchars.Rust.Avx512
import Findchars.Rust.Portable

/-!
# Every engine is correct

The final theorems, one per backend. They hold for every configuration the
builder accepts, whatever z3 answers, and for every input of any length.
-/

namespace Findchars
open Rust

section
variable {w : Nat} {targets : List Target} (v : Valid targets) (e : Engine w targets)
include v

theorem Engine.fits {S : Isa} (L : S.Lawful) : Fits S e.plan where
  pos := L.pos
  le := L.le
  rounds := by rw [e.rounds]; exact (needs_inv v).rounds_le

end

/-- With or without the quote filter: a scan filters the reference result in one
sequential pass. -/
theorem find_eq_filtered {S : Isa} (L : S.Lawful) {targets : List Target} (v : Valid targets)
    (e : Engine S.W targets) (data : List Byte) :
    find S e.plan (e.fits v L) data = emitLanes 0 (quoteScan e.plan.quote false
      ((List.range data.length).map (storedAt targets data))).1 := by
  rw [find_eq_sequential L (e.checked v)]
  have : e.plan.lanesOf data = (List.range data.length).map (storedAt targets data) :=
    List.map_congr_left fun i hi => eval_eq v e data i (List.mem_range.mp hi)
  rw [this]

/-- `EngineBuilder::build` for vectors of `w` bytes. `quote` is the index of the
quote target, if its filter is on. Custom filters are outside the model. -/
def build (w : Nat) (ask : List ByteClass → Except String (Option Answer))
    (targets : List Target) (quote : Option Nat) : Except String Plan :=
  if valid targets && quote.all (· < targets.length) then do
    let rounds ← (needs targets).rounds.mapM (solveRound w ask)
    return ⟨rounds, (needs targets).chars, (needs targets).ranges, quote.map stored⟩
  else .error "invalid configuration"

/-- What a scan must return. -/
def expected (targets : List Target) (quote : Option Nat) (data : List Byte) : List (Nat × Nat) :=
  match quote with
  | none => spec targets data
  | some q => specQuoted targets q data

theorem mapM_ok {α β : Type} (f : α → Except String β) (l : List α) (r : List β)
    (h : l.mapM f = .ok r) : ∃ e : r.length = l.length,
      ∀ i (hi : i < r.length), f (l[i]'(e ▸ hi)) = .ok r[i] := by
  induction l generalizing r with
  | nil => rw [List.mapM_nil] at h; cases h; exact ⟨rfl, fun i hi => by cases hi⟩
  | cons a l ih =>
    rw [List.mapM_cons] at h
    cases ha : f a with
    | error e => rw [ha] at h; cases h
    | ok b =>
      cases hl : l.mapM f with
      | error e => rw [ha, hl] at h; cases h
      | ok bs =>
        rw [ha, hl] at h; cases h
        obtain ⟨e, hall⟩ := ih bs hl
        refine ⟨by simp [e], fun i hi => ?_⟩
        cases i with
        | zero => exact ha
        | succ i => exact hall i (by simpa using hi)

/-- An engine that builds has solved tables for the classes of its targets. -/
theorem build_engine {w : Nat} (h2 : 2 ≤ w) (hw : w ≤ 256)
    {ask : List ByteClass → Except String (Option Answer)} {targets : List Target}
    {quote : Option Nat} {p : Plan} (h : build w ask targets quote = .ok p) :
    ∃ _ : Valid targets, (∀ q, quote = some q → q < targets.length) ∧
      p.quote = quote.map stored ∧ ∃ e : Engine w targets, e.plan = p := by
  unfold build at h
  split at h
  · next hv =>
    rw [Bool.and_eq_true] at hv
    have v := valid_iff hv.1
    have count := v.count
    have hq : ∀ q, quote = some q → q < targets.length := by
      intro q e; have := hv.2; rw [e] at this; simpa using this
    cases hr : (needs targets).rounds.mapM (solveRound w ask) with
    | error e => rw [hr] at h; cases h
    | ok rounds =>
      rw [hr] at h; cases h
      obtain ⟨len, each⟩ := mapM_ok _ _ _ hr
      refine ⟨v, hq, rfl, ⟨⟨rounds, (needs targets).chars, (needs targets).ranges,
        quote.map stored⟩, rfl, rfl, len, fun r hr => solveRound_solves hw h2 ask _
          ((needs_inv v).separate _ (List.getElem_mem _)).disjoint _ (each r hr), ?_⟩, rfl⟩
      cases quote with
      | none => simp
      | some q =>
        have := hq q rfl
        intro e
        exact stored_ne_zero (i := q) (by omega) (Option.some.inj e)
  · cases h

theorem filtered_eq_expected {targets : List Target} (v : Valid targets) {quote : Option Nat}
    (hq : ∀ q, quote = some q → q < targets.length) (data : List Byte) :
    (emitLanes 0 (quoteScan (quote.map stored) false
      ((List.range data.length).map (storedAt targets data))).1).map decode =
      expected targets quote data := by
  cases quote with
  | some q => exact filtered_correct v q (hq q rfl) data
  | none => exact lanes_decode v data

/-- An engine that builds returns exactly what the reference search returns. -/
def Correct (S : Isa) : Prop :=
  ∀ (ask : List ByteClass → Except String (Option Answer)) (targets : List Target)
    (quote : Option Nat) (p : Plan), build S.W ask targets quote = .ok p →
    ∃ f : Fits S p, ∀ data, (find S p f data).map decode = expected targets quote data

theorem correct_of_lawful {S : Isa} (L : S.Lawful) (h2 : 2 ≤ S.W) : Correct S := by
  intro ask targets quote p h
  have le := L.le
  obtain ⟨v, hq, hp, e, rfl⟩ := build_engine h2 (by omega) h
  exact ⟨e.fits v L, fun data => by
    rw [find_eq_filtered L v e data, hp]; exact filtered_eq_expected v hq data⟩

theorem neon_correct : Correct Neon.isa := correct_of_lawful Neon.lawful (by decide)

theorem avx2_correct : Correct Avx2.isa := correct_of_lawful Avx2.lawful (by decide)

theorem avx512_correct : Correct Avx512.isa := correct_of_lawful Avx512.lawful (by decide)

theorem portable_correct : Correct Portable.isa := correct_of_lawful Portable.lawful (by decide)

/-- Java, for vectors of 16, 32 and 64 bytes. -/
theorem java_correct {w : Nat} (hw : Java.Width w)
    (ask : List ByteClass → Except String (Option Answer)) (targets : List Target)
    (quote : Option Nat) (p : Plan) (h : build w ask targets quote = .ok p) :
    ∃ r : p.rounds.length ≤ 4, ∀ data,
      (Java.find p hw r data).map decode = expected targets quote data := by
  have bd := hw.bounds
  obtain ⟨v, hq, hp, e, rfl⟩ := build_engine (by omega) (by omega) h
  exact ⟨(Java.Engine.ready v e).rounds, fun data => by
    rw [Java.find_eq_filtered hw v e data, hp]; exact filtered_eq_expected v hq data⟩

/-- Every engine that builds returns exactly what the reference search returns:
on NEON, AVX2, AVX-512, the portable backend and the JVM at 128, 256 and 512
bits; for every configuration, whatever z3 answers; for every input of any
length, valid UTF-8 or not; with and without the quote filter. -/
@[req "ENGINE-005"]
theorem every_backend_correct :
    Correct Neon.isa ∧ Correct Avx2.isa ∧ Correct Avx512.isa ∧ Correct Portable.isa ∧
    ∀ w (hw : Java.Width w) ask targets quote p, build w ask targets quote = .ok p →
      ∃ r : p.rounds.length ≤ 4, ∀ data,
        (Java.find p hw r data).map decode = expected targets quote data :=
  ⟨neon_correct, avx2_correct, avx512_correct, portable_correct, fun _ => java_correct⟩

/-! ## With an automaton -/

/-- The target that matches at each offset, according to the reference search. -/
def matchesAt (targets : List Target) (quote : Option Nat) (data : List Byte) : List (Option Nat) :=
  (List.range data.length).map fun i =>
    ((expected targets quote data).find? (·.1 == i)).map (·.2)

theorem emitLanes_offset (base : Nat) (l : List Byte) : ∀ m ∈ emitLanes base l, base ≤ m.1 := by
  induction l generalizing base with
  | nil => simp [emitLanes]
  | cons b l ih =>
    intro m hm
    unfold emitLanes at hm
    split at hm
    · have := ih _ m hm; omega
    · rcases List.mem_cons.mp hm with rfl | hm
      · exact Nat.le_refl _
      · have := ih _ m hm; omega

/-- The lanes can be read back from the matches. -/
theorem lanes_of_matches (base : Nat) (l : List Byte) :
    l.map (fun b => Pushdown.unnumber b.toNat) = (List.range l.length).map fun i =>
      (((emitLanes base l).map decode).find? (·.1 == base + i)).map (·.2) := by
  induction l generalizing base with
  | nil => rfl
  | cons b l ih =>
    have later : ((emitLanes (base + 1) l).map decode).find? (·.1 == base) = none := by
      rw [List.find?_eq_none]
      intro m hm
      obtain ⟨m', hm', rfl⟩ := List.mem_map.mp hm
      have := emitLanes_offset _ _ _ hm'
      have : ¬ m'.1 = base := by omega
      simpa [decode] using this
    rw [List.map_cons, ih (base + 1), List.length_cons, List.range_succ_eq_map, List.map_cons,
      List.map_map]
    have shift : ∀ i, base + 1 + i = base + (i + 1) := by intro i; omega
    by_cases hb : b = 0
    · subst hb
      simp only [emitLanes, if_true, Nat.add_zero, later]
      refine List.cons_eq_cons.mpr ⟨rfl, List.map_congr_left fun i _ => ?_⟩
      simp only [Function.comp_apply, shift]
    · obtain ⟨t, ht⟩ : ∃ t, b.toNat = t + 1 :=
        ⟨b.toNat - 1, by have : b.toNat ≠ 0 := fun h => hb (BitVec.eq_of_toNat_eq h); omega⟩
      simp only [emitLanes, if_neg hb, List.map_cons, Nat.add_zero]
      refine List.cons_eq_cons.mpr ⟨by simp [decode, ht, Pushdown.unnumber],
        List.map_congr_left fun i _ => ?_⟩
      simp [Function.comp_apply, shift, decode]

/-- A scan followed by an automaton does what one step per byte does. -/
theorem run_correct {targets : List Target} (v : Valid targets) {quote : Option Nat}
    (hq : ∀ q, quote = some q → q < targets.length) (data : List Byte)
    {a : Pushdown.Automaton} (ok : a.Valid) (ht : a.targets = targets.length)
    {ms : List (Nat × Byte)} (h : ms = emitLanes 0 (quoteScan (quote.map stored) false
      ((List.range data.length).map (storedAt targets data))).1) :
    ((Pushdown.run a ms data.length).1.map decode, (Pushdown.run a ms data.length).2) =
      Pushdown.walk a a.start [] 0 (matchesAt targets quote data) := by
  have e := filtered_eq_expected v hq data
  have len := quoteScan_length (quote.map stored) false
    ((List.range data.length).map (storedAt targets data))
  have bound : ∀ b ∈ (quoteScan (quote.map stored) false
      ((List.range data.length).map (storedAt targets data))).1, b.toNat ≤ a.targets := by
    have count := v.count
    have raw : ∀ b ∈ (List.range data.length).map (storedAt targets data), b.toNat ≤ a.targets := by
      intro b hb
      obtain ⟨i, _, rfl⟩ := List.mem_map.mp hb
      unfold storedAt
      split
      · next j hj =>
        obtain ⟨hj, _⟩ := List.findIdx?_eq_some_iff_getElem.mp hj
        simp only [stored, BitVec.toNat_ofNat]; omega
      · exact Nat.zero_le _
    have sub : ∀ (q : Option Byte) (inside : Bool) (l : List Byte),
        (∀ b ∈ l, b.toNat ≤ a.targets) → ∀ b ∈ (quoteScan q inside l).1, b.toNat ≤ a.targets := by
      intro q inside l
      induction l generalizing inside with
      | nil => intro _ b hb; cases hb
      | cons c l ih =>
        intro h b hb
        cases q with
        | none => exact h b hb
        | some q =>
          simp only [quoteScan, List.mem_cons] at hb
          rcases hb with rfl | hb
          · split
            · exact h c (by simp)
            · exact Nat.zero_le _
          · exact ih _ (fun b hb => h b (List.mem_cons_of_mem _ hb)) b hb
    exact sub _ _ _ raw
  subst h
  generalize quoteScan (quote.map stored) false
    ((List.range data.length).map (storedAt targets data)) = s at *
  rw [List.length_map, List.length_range] at len
  rw [← len, Pushdown.run_eq_walk ok _ bound, lanes_of_matches 0, e, len]
  simp only [Nat.zero_add, matchesAt]

/-- What a backend with an automaton must return. -/
def CorrectWithAutomaton (S : Isa) : Prop :=
  ∀ (ask : List ByteClass → Except String (Option Answer)) (targets : List Target)
    (quote : Option Nat) (p : Plan), build S.W ask targets quote = .ok p →
    ∀ (a : Pushdown.Automaton), a.Valid → a.targets = targets.length →
    ∃ f : Fits S p, ∀ data,
      let r := Pushdown.run a (find S p f data) data.length
      (r.1.map decode, r.2) = Pushdown.walk a a.start [] 0 (matchesAt targets quote data)

theorem automaton_of_lawful {S : Isa} (L : S.Lawful) (h2 : 2 ≤ S.W) : CorrectWithAutomaton S := by
  intro ask targets quote p h a ok ht
  have le := L.le
  obtain ⟨v, hq, hp, e, rfl⟩ := build_engine h2 (by omega) h
  exact ⟨e.fits v L, fun data => run_correct v hq data ok ht
    (by rw [find_eq_filtered L v e data, hp])⟩

/-- An engine with an automaton returns what the rules say, read one byte at a
time: the same matches, and the same ending at the same offset. On every
backend, for every automaton and every input of any length. -/
@[req "VPA-022"]
theorem every_automaton_correct :
    CorrectWithAutomaton Neon.isa ∧ CorrectWithAutomaton Avx2.isa ∧
    CorrectWithAutomaton Avx512.isa ∧ CorrectWithAutomaton Portable.isa ∧
    ∀ w (hw : Java.Width w) ask targets quote p, build w ask targets quote = .ok p →
      ∀ (a : Pushdown.Automaton), a.Valid → a.targets = targets.length →
      ∃ r : p.rounds.length ≤ 4, ∀ data,
        let r := Pushdown.run a (Java.find p hw r data) data.length
        (r.1.map decode, r.2) = Pushdown.walk a a.start [] 0 (matchesAt targets quote data) := by
  refine ⟨automaton_of_lawful Neon.lawful (by decide), automaton_of_lawful Avx2.lawful (by decide),
    automaton_of_lawful Avx512.lawful (by decide), automaton_of_lawful Portable.lawful (by decide),
    ?_⟩
  intro w hw ask targets quote p h a ok ht
  have bd := hw.bounds
  obtain ⟨v, hq, hp, e, rfl⟩ := build_engine (by omega) (by omega) h
  exact ⟨(Java.Engine.ready v e).rounds, fun data => run_correct v hq data ok ht
    (by rw [Java.find_eq_filtered hw v e data, hp])⟩

end Findchars
