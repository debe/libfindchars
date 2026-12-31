import Findchars.Jvm
import Findchars.Neon
import Findchars.Avx2
import Findchars.Avx512
import Findchars.Portable

/-!
# Every engine is correct

The final theorems, one per backend. They hold for every configuration the
builder accepts, whatever z3 answers, and for every input of any length.
-/

namespace Findchars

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

/-- The JVM, for vectors of 16, 32 and 64 bytes. -/
theorem jvm_correct {w : Nat} (hw : Jvm.Width w)
    (ask : List ByteClass → Except String (Option Answer)) (targets : List Target)
    (quote : Option Nat) (p : Plan) (h : build w ask targets quote = .ok p) :
    ∃ r : p.rounds.length ≤ 4, ∀ data,
      (Jvm.find p hw r data).map decode = expected targets quote data := by
  have bd := hw.bounds
  obtain ⟨v, hq, hp, e, rfl⟩ := build_engine (by omega) (by omega) h
  exact ⟨(Jvm.Engine.ready v e).rounds, fun data => by
    rw [Jvm.find_eq_filtered hw v e data, hp]; exact filtered_eq_expected v hq data⟩

end Findchars
