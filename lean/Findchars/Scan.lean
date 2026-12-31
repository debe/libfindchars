import Findchars.Kernel

/-!
# Chunks do not matter

The scan loop returns what one unbroken, sequential pass over all lanes returns,
for every input length and with the quote filter's state carried across chunks.
-/

namespace Findchars

theorem parity_succ (t : Nat → Bool) (i : Nat) :
    parity t (i + 1) = (t 0 ^^ parity (fun j => t (j + 1)) i) := by
  induction i with
  | zero => rfl
  | succ i ih => rw [parity, ih, parity, Bool.xor_assoc]

theorem quoteScan_length (quote : Option Byte) (inside : Bool) (l : List Byte) :
    (quoteScan quote inside l).1.length = l.length := by
  induction l generalizing inside with
  | nil => rfl
  | cons b l ih => cases quote <;> simp [quoteScan, ih]

theorem quoteScan_none (inside : Bool) (l : List Byte) :
    quoteScan none inside l = (l, inside) := by cases l <;> rfl

theorem quoteScan_getElem (q : Byte) (inside : Bool) (l : List Byte) (i : Nat)
    (h : i < l.length) :
    (quoteScan (some q) inside l).1[i]'(by rw [quoteScan_length]; exact h) =
      if l[i] == q || !(inside ^^ parity (fun j => l.getD j 0 == q) i) then l[i] else 0 := by
  induction l generalizing inside i with
  | nil => cases h
  | cons b l ih =>
    cases i with
    | zero => simp [quoteScan, parity]
    | succ i =>
      have := ih (inside ^^ (b == q)) i (by simpa using h)
      simp only [quoteScan, List.getElem_cons_succ, this, parity_succ]
      simp

theorem quoteScan_state (q : Byte) (inside : Bool) (l : List Byte) (h : 0 < l.length) :
    (quoteScan (some q) inside l).2 =
      (inside ^^ parity (fun j => l.getD j 0 == q) (l.length - 1)) := by
  induction l generalizing inside with
  | nil => cases h
  | cons b l ih =>
    cases l with
    | nil => simp [quoteScan, parity]
    | cons c l =>
      have := ih (inside ^^ (b == q)) (by simp)
      rw [quoteScan]
      simp only [this, List.length_cons, Nat.add_sub_cancel, parity_succ]
      simp

theorem quoteScan_no_quote (q : Byte) (l : List Byte) (h : ∀ b ∈ l, b ≠ q) :
    quoteScan (some q) false l = (l, false) := by
  induction l with
  | nil => rfl
  | cons b l ih =>
    have hb : (b == q) = false := by simpa using h b List.mem_cons_self
    simp [quoteScan, hb, ih fun b hb => h b (List.mem_cons_of_mem _ hb)]

theorem quoteScan_append (quote : Option Byte) (inside : Bool) (a b : List Byte) :
    quoteScan quote inside (a ++ b) =
      ((quoteScan quote inside a).1 ++ (quoteScan quote (quoteScan quote inside a).2 b).1,
        (quoteScan quote (quoteScan quote inside a).2 b).2) := by
  cases quote with
  | none => simp [quoteScan_none]
  | some q =>
    induction a generalizing inside with
    | nil => rfl
    | cons x a ih => simp [quoteScan, ih]

theorem quoteScan_zeroes (quote : Option Byte) (hq : quote ≠ some 0) (inside : Bool) (n : Nat) :
    quoteScan quote inside (List.replicate n 0) = (List.replicate n 0, inside) := by
  cases quote with
  | none => exact quoteScan_none _ _
  | some q =>
    have h : ((0 : Byte) == q) = false := by
      rw [beq_eq_false_iff_ne]; intro e; exact hq (by rw [e])
    induction n with
    | zero => rfl
    | succ n ih =>
      rw [List.replicate_succ]
      simp only [quoteScan, h, Bool.xor_false, ih, ite_self]

theorem emitLanes_append (base : Nat) (a b : List Byte) :
    emitLanes base (a ++ b) = emitLanes base a ++ emitLanes (base + a.length) b := by
  induction a generalizing base with
  | nil => rfl
  | cons x a ih =>
    simp only [List.cons_append, emitLanes, ih, List.length_cons]
    have : base + 1 + a.length = base + (a.length + 1) := by omega
    split <;> simp [this]

theorem emitLanes_zeroes (base n : Nat) : emitLanes base (List.replicate n 0) = [] := by
  induction n generalizing base with
  | zero => rfl
  | succ n ih =>
    rw [List.replicate_succ]
    simp only [emitLanes, if_true, ih]

theorem gateHolds_congr {p : Plan} {a b : Nat → Byte} (h : ∀ r ≤ p.look, a r = b r)
    (c : CharGate) (hc : c.rest.length < p.rounds.length) : gateHolds p a c = gateHolds p b c := by
  unfold gateHolds
  rw [h 0 (Nat.zero_le _)]
  congr 1
  rw [Bool.eq_iff_iff, List.all_eq_true, List.all_eq_true]
  have : ∀ x ∈ c.rest.zipIdx 1, a x.2 = b x.2 := by
    intro x hx
    have := List.mem_zipIdx hx
    exact h _ (by unfold Plan.look; omega)
  constructor <;> intro H x hx
  · have := H x hx; rwa [‹∀ x ∈ _, a x.2 = b x.2› x hx] at this
  · have := H x hx; rwa [← ‹∀ x ∈ _, a x.2 = b x.2› x hx] at this

theorem foldl_congr {α β : Type} (l : List α) (f g : β → α → β) (h : ∀ a ∈ l, ∀ b, f b a = g b a)
    (v : β) : l.foldl f v = l.foldl g v := by
  induction l generalizing v with
  | nil => rfl
  | cons a l ih =>
    simp only [List.foldl_cons, h a List.mem_cons_self]
    exact ih (fun a ha => h a (List.mem_cons_of_mem _ ha)) _

theorem Plan.eval_congr {p : Plan} {w : Nat} (c : p.Checked w) {a b : Nat → Byte}
    (h : ∀ r ≤ p.look, a r = b r) : p.eval a = p.eval b := by
  unfold Plan.eval
  simp only [h 0 (Nat.zero_le _)]
  congr 1
  split
  · rfl
  · refine foldl_congr _ _ _ (fun g hg v => ?_) _
    rw [gateHolds_congr h g (c.lengths g hg)]

/-- What every lane of the input holds, before the filter. -/
def Plan.lanesOf (p : Plan) (data : List Byte) : List Byte :=
  (List.range data.length).map fun i => p.eval fun r => data.getD (i + r) 0

section
variable {S : Isa} (L : S.Lawful)

theorem lanes_length (v : S.V) : (S.lanes v).length = S.W := by simp [Isa.lanes]

theorem lanes_getElem (v : S.V) (i : Nat) (h : i < (S.lanes v).length) :
    (S.lanes v)[i] = S.lane v i := by simp [Isa.lanes]

theorem lanes_getD (v : S.V) (i : Nat) (h : i < S.W) : (S.lanes v).getD i 0 = S.lane v i := by
  simp [Isa.lanes, List.getD, h]

theorem parity_congr {t u : Nat → Bool} (i : Nat) (h : ∀ j ≤ i, t j = u j) :
    parity t i = parity u i := by
  induction i with
  | zero => exact h 0 (Nat.le_refl _)
  | succ i ih => rw [parity, parity, ih fun j hj => h j (by omega), h (i + 1) (Nat.le_refl _)]

include L

/-- One chunk of the filter equals the sequential scan of its lanes. -/
theorem lanes_filter (quote : Option Byte) (v : S.V) (inside : Bool) :
    (S.lanes (filter S quote v inside).1, (filter S quote v inside).2) =
      quoteScan quote inside (S.lanes v) := by
  cases quote with
  | none => rw [quoteScan_none]; rfl
  | some q =>
    have hq : ∀ i < S.W, S.truth (S.eq v (S.splat q)) i = (S.lane v i == q) := by
      intro i hi; rw [L.eq _ _ i hi, L.splat _ i hi]
    have hp : ∀ i < S.W, S.truth (S.prefixXor (S.eq v (S.splat q))) i =
        parity (fun j => (S.lanes v).getD j 0 == q) i := by
      intro i hi
      rw [L.prefixXor _ i hi]
      refine parity_congr i fun j hj => ?_
      rw [hq j (by omega), lanes_getD _ _ (by omega)]
    have hr : ∀ i < S.W, S.truth (if inside then S.not (S.prefixXor (S.eq v (S.splat q)))
        else S.prefixXor (S.eq v (S.splat q))) i =
        (inside ^^ parity (fun j => (S.lanes v).getD j 0 == q) i) := by
      intro i hi
      cases inside
      · simp [hp i hi]
      · simp [L.not _ i hi, hp i hi]
    unfold filter
    simp only
    split
    · next h =>
      simp only [Bool.and_eq_true, Bool.not_eq_true'] at h
      obtain ⟨rfl, hany⟩ := h
      rw [quoteScan_no_quote]
      intro b hb e
      simp only [Isa.lanes, List.mem_map, List.mem_range] at hb
      obtain ⟨i, hi, rfl⟩ := hb
      have := (L.any (S.eq v (S.splat q))).mpr ⟨i, hi, by rw [hq i hi]; simpa using e⟩
      rw [this] at hany; cases hany
    · refine Prod.ext ?_ ?_
      · apply List.ext_getElem
        · rw [quoteScan_length, lanes_length, lanes_length]
        · intro i h1 h2
          have hi : i < S.W := by simpa [lanes_length] using h1
          rw [quoteScan_getElem q inside _ i (by rw [lanes_length]; exact hi)]
          rw [lanes_getElem, lanes_getElem, L.keep _ _ i hi, L.either _ _ i hi, L.not _ i hi,
            hq i hi, hr i hi]
      · have hpos := L.pos
        rw [quoteScan_state q inside _ (by rw [lanes_length]; exact hpos), lanes_length, L.last]
        exact hr _ (by omega)

theorem tail_correct {p : Plan} (c : p.Checked S.W) (f : Fits S p) (data : List Byte) (off : Nat)
    (inside : Bool) : tail S p f data off inside =
      emitLanes off (quoteScan p.quote inside ((p.lanesOf data).drop off)).1 := by
  induction off, inside using tail.induct S p f data with
  | case2 off inside h =>
    rw [tail, dif_neg h, List.drop_eq_nil_of_le (by simp [Plan.lanesOf]; omega)]
    rfl
  | case1 off inside h rest valid found mask found' found'' inside' heq ih =>
    rw [tail, dif_pos h]
    simp only
    have hv : valid = min (data.length - off) S.W := by simp [valid, rest]
    have key : S.lanes found' = ((p.lanesOf data).drop off).take valid ++
        List.replicate (S.W - valid) 0 := by
      apply List.ext_getElem
      · simp [lanes_length, Plan.lanesOf]; omega
      · intro i h1 h2
        have hi : i < S.W := by simpa [lanes_length] using h1
        have hle := f.le
        rw [lanes_getElem]
        have hm : S.truth (S.eq mask (S.splat 0xFF)) i = decide (i < valid) := by
          rw [L.eq _ _ i hi, L.splat _ i hi, L.load _ _ _ i hi]
          by_cases hc : i < valid
          · have : validMask.getD (64 - valid + i) 0 = 0xFF := by
              simp only [validMask, List.getD]
              rw [List.getElem?_append_left (by simp; omega)]
              rw [List.getElem?_replicate, if_pos (by omega)]; rfl
            rw [this]; simp [hc]
          · have : validMask.getD (64 - valid + i) 0 = 0 := by
              simp only [validMask, List.getD]
              rw [List.getElem?_append_right (by simp; omega)]
              rw [List.getElem?_replicate]; split <;> rfl
            rw [this]; simp [hc]
        rw [L.keep _ _ i hi, hm]
        by_cases hc : i < valid
        · rw [List.getElem_append_left (by simp [Plan.lanesOf]; omega)]
          simp only [hc, decide_true, if_true, List.getElem_take, List.getElem_drop]
          simp only [Plan.lanesOf, List.getElem_map, List.getElem_range]
          rw [lane_chunk L c _ _ _ i hi]
          refine Plan.eval_congr c fun r hr => ?_
          simp only [padded, List.getD, Nat.zero_add]
          by_cases hin : i + r < (rest.take (S.W + p.look)).length
          · rw [List.getElem?_append_left hin, List.getElem?_take_of_lt (by omega)]
            simp [rest, Nat.add_assoc]
          · rw [List.getElem?_append_right (by omega), List.getElem?_replicate]
            have : data.length ≤ off + i + r := by
              simp [rest] at hin; omega
            rw [List.getElem?_eq_none this]
            split <;> rfl
        · rw [List.getElem_append_right (by simp [Plan.lanesOf]; omega)]
          simp [hc]
    have hf := lanes_filter L p.quote found' inside
    rw [key, quoteScan_append, quoteScan_zeroes _ c.quote, heq] at hf
    have h1 := congrArg Prod.fst hf
    have h2 := congrArg Prod.snd hf
    simp only at h1 h2
    have e : filter S p.quote (S.keep (S.eq mask (S.splat 0xFF)) found) inside =
        (found'', inside') := heq
    show (match filter S p.quote (S.keep (S.eq mask (S.splat 0xFF)) found) inside with
      | (a, b) => S.emit a off ++ tail S p f data (off + valid) b) = _
    rw [e]
    simp only
    rw [ih, L.emit, h1, h2, emitLanes_append, emitLanes_zeroes, List.append_nil]
    conv => rhs; rw [← List.take_append_drop valid ((p.lanesOf data).drop off)]
    rw [quoteScan_append, emitLanes_append, quoteScan_length, List.drop_drop]
    congr 2
    simp [Plan.lanesOf]; omega

theorem scan_correct {p : Plan} (c : p.Checked S.W) (f : Fits S p) (data : List Byte) (off : Nat)
    (inside : Bool) : scan S p f data off inside =
      emitLanes off (quoteScan p.quote inside ((p.lanesOf data).drop off)).1 := by
  induction off, inside using scan.induct S p f data with
  | case2 off inside h => rw [scan, dif_neg h]; exact tail_correct L c f data off inside
  | case1 off inside h found inside' heq ih =>
    rw [scan, dif_pos h, heq]
    simp only
    have key : S.lanes (chunk S p data off h) = ((p.lanesOf data).drop off).take S.W := by
      apply List.ext_getElem
      · simp [lanes_length, Plan.lanesOf]; omega
      · intro i h1 h2
        have hi : i < S.W := by simpa [lanes_length] using h1
        rw [lanes_getElem, lane_chunk L c _ _ _ i hi]
        simp [Plan.lanesOf]
    have hf := lanes_filter L p.quote (chunk S p data off h) inside
    rw [heq, key] at hf
    have h1 := congrArg Prod.fst hf
    have h2 := congrArg Prod.snd hf
    simp only at h1 h2
    rw [ih, L.emit, h1, h2]
    conv => rhs; rw [← List.take_append_drop S.W ((p.lanesOf data).drop off)]
    rw [quoteScan_append, emitLanes_append, quoteScan_length, List.drop_drop]
    congr 2
    simp [Plan.lanesOf]; omega

/-- A scan equals one unbroken pass over all lanes, whatever the vector width. -/
@[req "VPA-005"]
theorem find_eq_sequential {p : Plan} (c : p.Checked S.W) (f : Fits S p) (data : List Byte) :
    find S p f data = emitLanes 0 (quoteScan p.quote false (p.lanesOf data)).1 := by
  simpa [find] using scan_correct L c f data 0 false

end

end Findchars
