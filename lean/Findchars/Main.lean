import Findchars.Derive
import Findchars.Solve
import Findchars.Neon
import Findchars.Avx2
import Findchars.Avx512

/-!
# The engine finds what the reference search finds
-/

namespace Findchars

theorem headD_eq {α : Type} (l : List (List α)) (h : 0 < l.length) : l.headD [] = l[0] := by
  cases l with
  | nil => cases h
  | cons => rfl

theorem filterMap_congr {α β : Type} (l : List α) (f g : α → Option β) (h : ∀ a ∈ l, f a = g a) :
    l.filterMap f = l.filterMap g := by
  induction l with
  | nil => rfl
  | cons a l ih =>
    rw [List.filterMap_cons, List.filterMap_cons, h a List.mem_cons_self,
      ih fun b hb => h b (List.mem_cons_of_mem _ hb)]

/-- The lane value that the reference search assigns to offset `i`. -/
def storedAt (targets : List Target) (data : List Byte) (i : Nat) : Byte :=
  match targets.findIdx? (·.matchesAt data i) with
  | some j => stored j
  | none => 0

theorem storedAt_of_match {targets : List Target} (v : Valid targets) {data : List Byte} {i j : Nat}
    (h : j < targets.length) (m : targets[j].matchesAt data i = true) :
    storedAt targets data i = stored j := by
  unfold storedAt
  cases e : targets.findIdx? (·.matchesAt data i) with
  | none =>
    have := List.findIdx?_eq_none_iff.mp e _ (List.getElem_mem h)
    rw [m] at this; cases this
  | some k =>
    obtain ⟨hk, mk, _⟩ := List.findIdx?_eq_some_iff_getElem.mp e
    rw [match_unique v data i k j hk h mk m]

theorem storedAt_cases (targets : List Target) (data : List Byte) (i : Nat) :
    storedAt targets data i = 0 ∨ ∃ j, ∃ h : j < targets.length,
      targets[j].matchesAt data i = true ∧ storedAt targets data i = stored j := by
  unfold storedAt
  cases e : targets.findIdx? (·.matchesAt data i) with
  | none => exact Or.inl rfl
  | some k =>
    obtain ⟨hk, mk, _⟩ := List.findIdx?_eq_some_iff_getElem.mp e
    exact Or.inr ⟨k, hk, mk, rfl⟩

/-- An engine without its filter. -/
structure Engine (w : Nat) (targets : List Target) where
  plan : Plan
  chars : plan.chars = (needs targets).chars
  ranges : plan.ranges = (needs targets).ranges
  rounds : plan.rounds.length = (needs targets).rounds.length
  solves : ∀ r (h : r < plan.rounds.length),
    Solves w plan.rounds[r] ((needs targets).rounds[r]'(rounds ▸ h))
  quote : plan.quote ≠ some 0

section
variable {w : Nat} {targets : List Target} (v : Valid targets) (e : Engine w targets)
include v

theorem Engine.round_value (r : Nat) (h : r < (needs targets).rounds.length) (b : Byte) :
    roundValue (e.plan.rounds.getD r []) b = classValue (needs targets).rounds[r] b := by
  have h' : r < e.plan.rounds.length := by rw [e.rounds]; exact h
  have : e.plan.rounds.getD r [] = e.plan.rounds[r] := by simp [List.getD, h']
  rw [this]
  exact roundValue_eq (e.solves r h') ((needs_inv v).separate _ (List.getElem_mem h)) b

theorem Engine.round_zero (b : Byte) :
    roundValue (e.plan.rounds.headD []) b = classValue ((needs targets).rounds.headD []) b := by
  have h := (needs_inv v).nonempty
  have := e.round_value v 0 h b
  have h1 : e.plan.rounds.headD [] = e.plan.rounds.getD 0 [] := by
    cases e.plan.rounds <;> rfl
  have h2 := headD_eq _ h
  rw [h1, h2]; exact this

theorem value_ne_zero {cs : List ByteClass} (h : cs ∈ (needs targets).rounds) :
    ∀ c ∈ cs, c.value ≠ 0 := by
  intro c hc
  have inv := needs_inv v
  have count := v.count
  have : ∃ j, j < targets.length ∧ c.value = stored j := by
    cases hr : (needs targets).rounds with
    | nil => rw [hr] at h; cases h
    | cons a l =>
      rw [hr] at h
      rcases List.mem_cons.mp h with rfl | h
      · obtain ⟨j, hj, hv, _⟩ := inv.origin0 c (by rw [hr]; exact hc)
        exact ⟨j, hj, hv⟩
      · obtain ⟨_, j, hj, hv⟩ := inv.originN cs (by rw [hr]; exact h) c hc
        exact ⟨j, hj, hv⟩
  obtain ⟨j, hj, hv⟩ := this
  rw [hv]; exact stored_ne_zero (by omega)

/-- A gate holds exactly where its character starts. -/
theorem gate_iff {g : CharGate} {j : Nat} {ch : Char}
    (hg : GateOf (needs targets).rounds g j ch) (hc : isAscii ch = false) (data : List Byte)
    (i : Nat) : gateHolds e.plan (fun r => data.getD (i + r) 0) g = true ↔
      utf8 ch <+: data.drop i := by
  obtain ⟨_, hlen, hval⟩ := hg
  have pos := utf8_length_pos ch
  have each : ∀ r (h : r < (utf8 ch).length) (h' : r < (g.lead :: g.rest).length),
      roundValue (e.plan.rounds.getD r []) (data.getD (i + r) 0) = (g.lead :: g.rest)[r] ↔
        data[i + r]? = some (utf8 ch)[r] := by
    intro r h h'
    obtain ⟨hr, hm⟩ := hval r h h'
    have hmem := List.getElem_mem hr
    rw [e.round_value v r hr, classValue_single ((needs_inv v).separate _ hmem)
      (value_ne_zero v hmem) hm]
    have nz : (utf8 ch)[r] ≠ 0 := by
      have := utf8_high ch hc _ (List.getElem_mem h)
      intro z; rw [z, BitVec.le_def] at this; exact absurd this (by decide)
    cases hd : data[i + r]? with
    | none => simp [List.getD, hd]; exact fun z => nz z.symm
    | some x => simp [List.getD, hd]
  have hzero : e.plan.rounds.headD [] = e.plan.rounds.getD 0 [] := by
    cases e.plan.rounds <;> rfl
  have all : gateHolds e.plan (fun r => data.getD (i + r) 0) g = true ↔
      ∀ r (_ : r < (utf8 ch).length) (h' : r < (g.lead :: g.rest).length),
        roundValue (e.plan.rounds.getD r []) (data.getD (i + r) 0) = (g.lead :: g.rest)[r] := by
    unfold gateHolds
    simp only [Bool.and_eq_true, beq_iff_eq, List.all_eq_true, hzero]
    constructor
    · rintro ⟨h0, h1⟩ r _ h'
      cases r with
      | zero => exact h0
      | succ r =>
        have hr : r < g.rest.length := by simpa using h'
        have := h1 (g.rest[r], r + 1) (by
          rw [List.mk_mem_zipIdx_iff_le_and_getElem?_sub]
          exact ⟨by omega, by simp [hr]⟩)
        simpa using this
    · intro H
      refine ⟨H 0 pos (by simp), ?_⟩
      rintro ⟨x, r⟩ hx
      rw [List.mk_mem_zipIdx_iff_le_and_getElem?_sub] at hx
      obtain ⟨h1, h2⟩ := hx
      obtain ⟨r, rfl⟩ : ∃ r', r = r' + 1 := ⟨r - 1, by omega⟩
      simp only [Nat.add_sub_cancel] at h2
      obtain ⟨hr, rfl⟩ := List.getElem?_eq_some_iff.mp h2
      have hl : r + 1 < (g.lead :: g.rest).length := by simpa using hr
      exact H (r + 1) (hlen ▸ hl) hl
  rw [all, List.prefix_iff_getElem?]
  constructor
  · intro H r hr
    have := (each r hr (hlen ▸ hr)).mp (H r hr _)
    rw [List.getElem?_drop]; exact this
  · intro H r hr h'
    refine (each r hr h').mpr ?_
    have := H r hr
    rwa [List.getElem?_drop] at this

/-- Each lane holds the identity of the target that matches there. -/
theorem eval_eq (data : List Byte) (i : Nat) (hi : i < data.length) :
    e.plan.eval (fun r => data.getD (i + r) 0) = storedAt targets data i := by
  have inv := needs_inv v
  generalize hb : data[i] = b
  have hget : data[i]? = some b := by rw [List.getElem?_eq_getElem hi, hb]
  have hD : data.getD (i + 0) 0 = b := by simp [List.getD, hget]
  have single : ∀ {j} (h : j < targets.length), targets[j].single b = true →
      storedAt targets data i = stored j := fun h hs =>
    storedAt_of_match v h ((Target.matchesAt_iff _ data i).mpr (Or.inl ⟨b, hget, hs⟩))
  -- what round 0 contributes
  have first : (e.plan.chars.isEmpty = true ∨ b < 128) →
      classValue ((needs targets).rounds.headD []) b = 0 ∨
      classValue ((needs targets).rounds.headD []) b = storedAt targets data i := by
    intro hcase
    rcases classValue_cases ((needs targets).rounds.headD []) b with h | ⟨c, hc, hm, hv⟩
    · exact Or.inl h
    · right
      obtain ⟨j, hj, hs, ho⟩ := inv.origin0 c hc
      rcases ho with ⟨h1, _, _⟩ | ⟨b', h1, h2, ch, h3, _⟩
      · rw [hv, hs, single hj ((h1 b).mp hm)]
      · exfalso
        rcases hcase with he | he
        · obtain ⟨g, hg, _⟩ := inv.gateFor j hj ch h3
          rw [e.chars] at he
          rw [List.isEmpty_iff.mp he] at hg
          cases hg
        · rw [h1] at hm
          obtain rfl : b = b' := by simpa using hm
          rw [BitVec.lt_def] at he; rw [BitVec.le_def] at h2; omega
  have gate : ∀ g ∈ e.plan.chars, gateHolds e.plan (fun r => data.getD (i + r) 0) g = true →
      g.stored = storedAt targets data i := by
    intro g hg h
    obtain ⟨j, hj, ch, hm, hgate⟩ := inv.gates g (e.chars ▸ hg)
    have hc := (Target.single_multi hm).2
    rw [hgate.1, storedAt_of_match v hj ((Target.matchesAt_iff _ data i).mpr
      (Or.inr ⟨ch, hm, (gate_iff v e hgate hc data i).mp h⟩))]
  have range : ∀ r ∈ e.plan.ranges, (decide (r.lo ≤ b) && decide (b ≤ r.hi)) = true →
      r.stored = storedAt targets data i := by
    intro r hr h
    obtain ⟨j, hj, ht, hs⟩ := inv.ranges r (e.ranges ▸ hr)
    rw [hs, single hj (by rw [ht]; exact h)]
  -- the value before ranges
  unfold Plan.eval
  simp only [hD, e.round_zero v]
  generalize hfound : (if e.plan.chars.isEmpty = true then
      classValue ((needs targets).rounds.headD []) b
    else e.plan.chars.foldl (fun found c => found |||
        if gateHolds e.plan (fun r => data.getD (i + r) 0) c = true then c.stored else 0)
      (if b < 128 then classValue ((needs targets).rounds.headD []) b else 0)) = found
  have chars := foldl_or_eq e.plan.chars
    (fun c => if gateHolds e.plan (fun r => data.getD (i + r) 0) c = true then c.stored else 0)
    (storedAt targets data i) (if b < 128 then classValue ((needs targets).rounds.headD []) b else 0)
    (by split
        · next h => exact first (Or.inr h)
        · exact Or.inl rfl)
    (fun g hg => by
      split
      · next h => exact Or.inr (gate g hg h)
      · exact Or.inl rfl)
  have found01 : found = 0 ∨ found = storedAt targets data i := by
    rw [← hfound]
    split
    · next h => exact first (Or.inl h)
    · exact chars.1
  have ranges := foldl_or_eq e.plan.ranges
    (fun r => if (decide (r.lo ≤ b) && decide (b ≤ r.hi)) = true then r.stored else 0)
    (storedAt targets data i) found found01
    (fun r hr => by
      split
      · next h => exact Or.inr (range r hr h)
      · exact Or.inl rfl)
  rcases storedAt_cases targets data i with hz | ⟨j, hj, hm, hs⟩
  · rcases ranges.1 with h | h
    · rw [hz]; exact h
    · exact h
  · refine ranges.2 ?_
    rcases (Target.matchesAt_iff _ data i).mp hm with ⟨x, hx, hsx⟩ | ⟨ch, hch, hp⟩
    · obtain rfl : b = x := Option.some.inj (hget.symm.trans hx)
      by_cases hr : ∃ lo hi, targets[j] = .range lo hi
      · obtain ⟨lo, hi, ht⟩ := hr
        right
        refine ⟨⟨lo, hi, stored j⟩, e.ranges ▸ inv.rangeFor j hj lo hi ht, ?_⟩
        have : (decide (lo ≤ b) && decide (b ≤ hi)) = true := by
          rw [ht] at hsx; exact hsx
        simp only [this, if_true, hs]
      · left
        have nm : targets[j].multi = none := by
          cases hmu : targets[j].multi with
          | none => rfl
          | some ch =>
            obtain ⟨h1, h2⟩ := Target.single_multi hmu
            rw [h1] at hsx; simp [Target.single, h2] at hsx
        obtain ⟨c, hc, hcv, hcb⟩ := inv.sets j hj nm fun lo hi h => hr ⟨lo, hi, h⟩
        have hbc := (hcb b).mpr hsx
        have hval : classValue ((needs targets).rounds.headD []) b = storedAt targets data i := by
          rw [classValue_of_mem _ hc hbc, hcv, hs]
          cases hrr : (needs targets).rounds with
          | nil => exact ⟨List.Pairwise.nil, List.Pairwise.nil⟩
          | cons a l => exact inv.separate a (by rw [hrr]; exact List.mem_cons_self)
        have small : b < 128 := by
          obtain ⟨_, _, _, ho⟩ := inv.origin0 c hc
          rcases ho with ⟨_, _, h3⟩ | ⟨b', h1, h2, ch, h3, h4⟩
          · exact h3 b hbc
          · cases ht : targets[j] with
            | bytes set =>
              have wf := v.wellFormed _ (List.getElem_mem hj)
              rw [ht] at wf hsx
              have := ((Bool.and_eq_true _ _).mp wf).2
              simp only [List.all_eq_true, decide_eq_true_eq] at this
              exact this b (by simpa [Target.single] using hsx)
            | range lo hi => exact absurd ⟨lo, hi, ht⟩ hr
            | char d =>
              rw [ht] at hsx
              simp only [Target.single, Bool.and_eq_true, beq_iff_eq] at hsx
              obtain ⟨x, hx, small⟩ := utf8_ascii d hsx.1
              rw [hx] at hsx
              obtain rfl : x = b := by simpa using hsx.2
              exact small
        rw [← hfound]
        split
        · exact hval
        · have := chars.2 (Or.inl (by rw [if_pos small]; exact hval))
          rw [if_pos small] at this; exact this
    · left
      obtain ⟨g, hg, hgate⟩ := inv.gateFor j hj ch hch
      have hg : g ∈ e.plan.chars := e.chars ▸ hg
      have holds := (gate_iff v e hgate (Target.single_multi hch).2 data i).mpr hp
      rw [← hfound, if_neg (by
        intro h; rw [List.isEmpty_iff.mp h] at hg; cases hg)]
      refine chars.2 (Or.inr ⟨g, hg, ?_⟩)
      simp only [holds, if_true, hgate.1, hs]

theorem Engine.checked : e.plan.Checked w := by
  have inv := needs_inv v
  constructor
  · intro gs hgs g hg
    obtain ⟨r, hr, rfl⟩ := List.getElem_of_mem hgs
    exact (e.solves r hr).check g hg
  · intro g hg b hb heq
    obtain ⟨j, hj, ch, hm, hgate⟩ := inv.gates g (e.chars ▸ hg)
    have pos := utf8_length_pos ch
    obtain ⟨hr, hmem⟩ := hgate.2.2 0 pos (by simp)
    have h0 := headD_eq _ hr
    rw [e.round_zero v, h0] at heq
    have hb' := (classValue_single (inv.separate _ (List.getElem_mem hr))
      (value_ne_zero v (List.getElem_mem hr)) hmem b).mp heq
    have := utf8_high ch (Target.single_multi hm).2 _ (List.getElem_mem pos)
    rw [← hb', BitVec.le_def] at this
    rw [BitVec.lt_def] at hb; omega
  · intro g hg
    obtain ⟨j, hj, ch, hm, hgate⟩ := inv.gates g (e.chars ▸ hg)
    have hl := hgate.2.1
    have pos := utf8_length_pos ch
    obtain ⟨hr, _⟩ := hgate.2.2 ((utf8 ch).length - 1) (by omega) (by omega)
    rw [e.rounds]; simp at hl; omega
  · exact e.quote

theorem Engine.fits {S : Isa} (L : S.Lawful) : Fits S e.plan where
  pos := L.pos
  le := L.le
  rounds := by rw [e.rounds]; exact (needs_inv v).rounds_le

end

/-- `TargetId::from_lane`: the target a lane holds. -/
def decode (m : Nat × Byte) : Nat × Nat := (m.1, m.2.toNat - 1)

theorem decode_stored {j : Nat} (h : j < 255) (i : Nat) : decode (i, stored j) = (i, j) := by
  simp only [decode, stored, BitVec.toNat_ofNat]
  congr 1; omega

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

/-- The engine returns exactly the matches of the reference search, for every
valid configuration, every input of any length, and every table that passed the
check, on any instruction set that satisfies the laws. -/
@[req "ENGINE-005"]
theorem find_correct {S : Isa} (L : S.Lawful) {targets : List Target} (v : Valid targets)
    (e : Engine S.W targets) (noFilter : e.plan.quote = none) (data : List Byte) :
    (find S e.plan (e.fits v L) data).map decode = spec targets data := by
  rw [find_eq_filtered L v, noFilter, quoteScan_none, emitLanes_eq]
  simp only [List.length_map, List.length_range, List.map_map, Nat.zero_add]
  unfold spec
  have count := v.count
  rw [← List.filterMap_eq_map, List.filterMap_filter]
  apply filterMap_congr
  intro i hi
  have hi := List.mem_range.mp hi
  have get : ((List.range data.length).map (storedAt targets data)).getD i 0 =
      storedAt targets data i := getD_map_range _ _ _ hi
  cases h : targets.findIdx? (·.matchesAt data i) with
  | none =>
    have : storedAt targets data i = 0 := by unfold storedAt; rw [h]
    rw [get, this]; simp
  | some j =>
    obtain ⟨hj, _⟩ := List.findIdx?_eq_some_iff_getElem.mp h
    have hj : j < 255 := by omega
    have : storedAt targets data i = stored j := by unfold storedAt; rw [h]
    simp only [Function.comp_apply, get, this, bne_iff_ne, ne_eq, stored_ne_zero hj,
      not_false_eq_true, if_true, decode_stored hj, Option.map_some]

/-- `EngineBuilder::build`, without a filter. -/
def build (w : Nat) (ask : List ByteClass → Except String (Option Answer))
    (targets : List Target) : Except String Plan :=
  if valid targets then do
    let rounds ← (needs targets).rounds.mapM (solveRound w ask)
    return ⟨rounds, (needs targets).chars, (needs targets).ranges, none⟩
  else .error "invalid configuration"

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

/-- Whatever z3 answers, an engine that builds is a correct engine. -/
theorem build_correct {S : Isa} (L : S.Lawful) (h2 : 2 ≤ S.W)
    (ask : List ByteClass → Except String (Option Answer)) (targets : List Target) (p : Plan)
    (h : build S.W ask targets = .ok p) :
    ∃ f : Fits S p, ∀ data, (find S p f data).map decode = spec targets data := by
  unfold build at h
  split at h
  · next hv =>
    have v := valid_iff hv
    cases hr : (needs targets).rounds.mapM (solveRound S.W ask) with
    | error e => rw [hr] at h; cases h
    | ok rounds =>
      rw [hr] at h; cases h
      obtain ⟨len, each⟩ := mapM_ok _ _ _ hr
      have le := L.le
      let e : Engine S.W targets :=
        { plan := ⟨rounds, (needs targets).chars, (needs targets).ranges, none⟩
          chars := rfl, ranges := rfl, rounds := len
          solves := fun r hr => solveRound_solves (by omega) h2 ask _
            ((needs_inv v).separate _ (List.getElem_mem _)).disjoint _ (each r hr)
          quote := by simp }
      exact ⟨e.fits v L, fun data => find_correct L v e rfl data⟩
  · cases h

/-- An engine that builds returns exactly what the reference search returns. -/
def Correct (S : Isa) : Prop :=
  ∀ (ask : List ByteClass → Except String (Option Answer)) (targets : List Target) (p : Plan),
    build S.W ask targets = .ok p →
    ∃ f : Fits S p, ∀ data, (find S p f data).map decode = spec targets data

theorem neon_correct : Correct Neon.isa := build_correct Neon.lawful (by decide)

theorem avx2_correct : Correct Avx2.isa := build_correct Avx2.lawful (by decide)

theorem avx512_correct : Correct Avx512.isa := build_correct Avx512.lawful (by decide)

end Findchars
