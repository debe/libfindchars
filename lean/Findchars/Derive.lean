import Findchars.Needs

/-! # Deriving classes keeps the invariant -/

namespace Findchars

variable {ts : List Target} {t : Target}

theorem get_old {j : Nat} (h : j < ts.length) :
    (ts ++ [t])[j]'(by simp; omega) = ts[j] := List.getElem_append_left h

theorem get_new : (ts ++ [t])[ts.length]'(by simp) = t := by simp

theorem old_or_new {j : Nat} (h : j < (ts ++ [t]).length) : j < ts.length ∨ j = ts.length := by
  simp at h; omega

theorem Origin0.lift {c : ByteClass} (h : Origin0 ts c) : Origin0 (ts ++ [t]) c := by
  obtain ⟨j, hj, hv, ho⟩ := h
  exact ⟨j, by simp; omega, hv, by rw [get_old hj]; exact ho⟩

theorem OriginN.lift {c : ByteClass} (h : OriginN ts c) : OriginN (ts ++ [t]) c := by
  obtain ⟨hb, j, hj, hv⟩ := h
  exact ⟨hb, j, by simp; omega, hv⟩

/-- What is known about the next target. -/
structure Next (ts : List Target) (t : Target) : Prop where
  room : ts.length < 255
  separate : ∀ j (h : j < ts.length), ts[j].overlaps t = false

theorem old_value_ne (x : Next ts t) {j : Nat} (h : j < ts.length) : stored j ≠ stored ts.length :=
  fun e => by have := stored_inj (by have := x.room; omega) x.room e; omega

theorem Origin0.value_ne (x : Next ts t) {c : ByteClass} (h : Origin0 ts c) :
    c.value ≠ stored ts.length := by
  obtain ⟨j, hj, hv, _⟩ := h
  rw [hv]; exact old_value_ne x hj

theorem OriginN.value_ne (x : Next ts t) {c : ByteClass} (h : OriginN ts c) :
    c.value ≠ stored ts.length := by
  obtain ⟨_, j, hj, hv⟩ := h
  rw [hv]; exact old_value_ne x hj

theorem inv_start : Inv [] ⟨[[]], [], []⟩ where
  nonempty := by simp
  rounds_le := by simp
  separate := by
    intro cs h
    obtain rfl : cs = [] := by simpa using h
    exact ⟨List.Pairwise.nil, List.Pairwise.nil⟩
  origin0 := by simp
  originN := by simp
  sets := by intro j h; cases h
  gateFor := by intro j h; cases h
  gates := by simp
  rangeFor := by intro j h; cases h
  ranges := by simp

/-- Adding a target that is a set of ASCII bytes. -/
theorem inv_addSet {n : Needs} (inv : Inv ts n) (x : Next ts t) (set : List Byte)
    (multi : t.multi = none) (notRange : ∀ lo hi, t ≠ .range lo hi)
    (is : ∀ b, b ∈ set ↔ t.single b = true) (ascii : ∀ b ∈ set, b < 128) :
    Inv (ts ++ [t]) { n with rounds := addSet (stored ts.length) set n.rounds } := by
  obtain ⟨rounds, chars, ranges⟩ := n
  cases rounds with
  | nil => exact absurd inv.nonempty (by simp)
  | cons a l =>
    have grows : Grows (a :: l) (addSet (stored ts.length) set (a :: l)) := by
      intro r h
      refine ⟨by simpa [addSet] using h, fun c hc => ?_⟩
      cases r with
      | zero => exact List.mem_append_left _ hc
      | succ r => exact hc
    have o0 : ∀ c ∈ a, Origin0 ts c := inv.origin0
    constructor
    · simp [addSet]
    · exact inv.rounds_le
    · intro cs h
      rcases List.mem_cons.mp h with rfl | h
      · refine separate_snoc (inv.separate a List.mem_cons_self)
          (fun d hd => (o0 d hd).value_ne x) fun d hd b hb hb' => ?_
        obtain ⟨j, hj, _, ho⟩ := o0 d hd
        have small := ascii b hb'
        rcases ho with ⟨h1, h2, _⟩ | ⟨b', h1, h2, _⟩
        · have := Target.overlaps_false (x.separate j hj) b
          rw [h2, multi] at this
          exact this ⟨by simp [Target.claims, (h1 b).mp hb], by simp [Target.claims, (is b).mp hb']⟩
        · rw [h1] at hb
          obtain rfl : b = b' := by simpa using hb
          rw [BitVec.lt_def] at small; rw [BitVec.le_def] at h2; omega
      · exact inv.separate cs (List.mem_cons_of_mem _ h)
    · intro c hc
      rcases List.mem_append.mp hc with h | h
      · exact (o0 c h).lift
      · obtain rfl : c = ⟨stored ts.length, set⟩ := by simpa using h
        refine ⟨ts.length, by simp, rfl, Or.inl ⟨?_, ?_, ascii⟩⟩
        · rw [get_new]; exact is
        · rw [get_new]; exact multi
    · intro cs h c hc; exact (inv.originN cs h c hc).lift
    · intro j h hm hr
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at hm hr ⊢
        obtain ⟨c, hc, h1⟩ := inv.sets j hj hm hr
        exact ⟨c, List.mem_append_left _ hc, h1⟩
      · rw [get_new]
        exact ⟨⟨stored ts.length, set⟩, by simp [addSet], rfl, is⟩
    · intro j h ch hm
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at hm
        obtain ⟨g, hg, h1⟩ := inv.gateFor j hj ch hm
        exact ⟨g, hg, h1.grow grows⟩
      · rw [get_new, multi] at hm; cases hm
    · intro g hg
      obtain ⟨j, hj, ch, hm, h1⟩ := inv.gates g hg
      exact ⟨j, by simp; omega, ch, by rw [get_old hj]; exact hm, h1.grow grows⟩
    · intro j h lo hi e
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at e; exact inv.rangeFor j hj lo hi e
      · rw [get_new] at e; exact absurd e (notRange lo hi)
    · intro r hr
      obtain ⟨j, hj, e, v⟩ := inv.ranges r hr
      exact ⟨j, by simp; omega, by rw [get_old hj]; exact e, v⟩

theorem inv_addRange {n : Needs} (inv : Inv ts n) (lo hi : Byte) :
    Inv (ts ++ [.range lo hi])
      { n with ranges := n.ranges ++ [⟨lo, hi, stored ts.length⟩] } := by
  constructor
  · exact inv.nonempty
  · exact inv.rounds_le
  · exact inv.separate
  · intro c hc; exact (inv.origin0 c hc).lift
  · intro cs h c hc; exact (inv.originN cs h c hc).lift
  · intro j h hm hr
    rcases old_or_new h with hj | rfl
    · rw [get_old hj] at hm hr ⊢; exact inv.sets j hj hm hr
    · rw [get_new] at hr; exact absurd rfl (hr lo hi)
  · intro j h ch hm
    rcases old_or_new h with hj | rfl
    · rw [get_old hj] at hm; exact inv.gateFor j hj ch hm
    · rw [get_new] at hm; cases hm
  · intro g hg
    obtain ⟨j, hj, ch, hm, h1⟩ := inv.gates g hg
    exact ⟨j, by simp; omega, ch, by rw [get_old hj]; exact hm, h1⟩
  · intro j h lo' hi' e
    rcases old_or_new h with hj | rfl
    · rw [get_old hj] at e; exact List.mem_append_left _ (inv.rangeFor j hj lo' hi' e)
    · rw [get_new] at e; cases e; simp
  · intro r hr
    rcases List.mem_append.mp hr with h | h
    · obtain ⟨j, hj, e, v⟩ := inv.ranges r h
      exact ⟨j, by simp; omega, by rw [get_old hj]; exact e, v⟩
    · obtain rfl : r = ⟨lo, hi, stored ts.length⟩ := by simpa using h
      exact ⟨ts.length, by simp, get_new, rfl⟩

theorem inv_addChar {n : Needs} (inv : Inv ts n) (c : Char) (hc : isAscii c = false)
    (x : Next ts (.char c)) :
    Inv (ts ++ [.char c]) (n.add (stored ts.length) (.char c)) := by
  have multi : (Target.char c).multi = some c := by simp [Target.multi, hc]
  obtain ⟨rounds, chars, ranges⟩ := n
  cases rounds with
  | nil => exact absurd inv.nonempty (by simp)
  | cons a l =>
    have o0 : ∀ d ∈ a, Origin0 ts d := inv.origin0
    have oN : ∀ cs ∈ l, ∀ d ∈ cs, OriginN ts d := inv.originN
    have pos := utf8_length_pos c
    have le := utf8_length_le c
    have high := utf8_high c hc
    obtain ⟨s1, s2, s3, s4, s5, s6⟩ := addChar_spec (v := stored ts.length) (utf8 c) (a :: l)
      inv.separate
      (fun cs h d hd => by
        rcases List.mem_cons.mp h with rfl | h
        · exact (o0 d hd).value_ne x
        · exact (oN cs h d hd).value_ne x)
      (fun r h h' d hd hb => by
        cases r with
        | zero =>
          obtain ⟨j, hj, _, ho⟩ := o0 d hd
          rcases ho with ⟨_, _, h3⟩ | ⟨b', h1, _⟩
          · have h1 := h3 _ hb
            have h2 := high _ (List.getElem_mem h)
            rw [BitVec.lt_def] at h1; rw [BitVec.le_def] at h2; omega
          · rw [h1] at hb ⊢; rw [List.mem_singleton.mp hb]
        | succ r =>
          obtain ⟨⟨b', h1⟩, _⟩ := oN _ (List.getElem_mem _) d hd
          rw [h1] at hb ⊢; rw [List.mem_singleton.mp hb])
    simp only [Needs.add, hc, Bool.false_eq_true, if_false]
    generalize hR : (addChar (stored ts.length) (utf8 c) (a :: l)).1 = R at s1 s3 s4 s5 s6
    generalize hV : (addChar (stored ts.length) (utf8 c) (a :: l)).2 = V at s2 s5
    have hVne : V.headD 0 :: V.tail = V := by
      cases V with
      | nil => simp at s2; omega
      | cons => rfl
    have hRlen : 0 < R.length := by rw [s3]; omega
    have gate : GateOf R ⟨V.headD 0, V.tail, stored ts.length⟩ ts.length c := by
      refine ⟨rfl, by simp only [hVne, s2], fun r h h' => ?_⟩
      simp only [hVne] at h' ⊢
      exact s5 r h h'
    have hhead : R.headD [] = R[0] := by cases R with
      | nil => simp at hRlen
      | cons => rfl
    have ghead : ∀ d ∈ a, d ∈ R.headD [] := by
      intro d hd; rw [hhead]; exact (s4 0 (by simp)).2 d hd
    constructor
    · exact hRlen
    · show R.length ≤ 4
      rw [s3]; have := inv.rounds_le; simp only at this; omega
    · exact s1
    · intro d hd
      simp only [hhead] at hd
      rcases s6 0 hRlen d hd with ⟨_, h1⟩ | ⟨h1, h2⟩
      · exact (o0 d h1).lift
      · refine ⟨ts.length, by simp, by rw [h2], Or.inr ⟨(utf8 c)[0], by rw [h2], ?_, c, ?_, ?_⟩⟩
        · exact high _ (List.getElem_mem h1)
        · rw [get_new]; exact multi
        · rw [List.head?_eq_getElem?, List.getElem?_eq_getElem h1]
    · intro cs h d hd
      obtain ⟨r, hr, rfl⟩ := List.getElem_of_mem h
      have hr' : r + 1 < R.length := by simp at hr; omega
      have hd : d ∈ R[r + 1] := by simpa using hd
      rcases s6 (r + 1) hr' d hd with ⟨h1, h2⟩ | ⟨h1, h2⟩
      · exact (oN _ (List.getElem_mem (by simpa using h1)) d h2).lift
      · exact ⟨⟨_, by rw [h2]⟩, ts.length, by simp, by rw [h2]⟩
    · intro j h hm hr
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at hm hr ⊢
        obtain ⟨d, hd, h1⟩ := inv.sets j hj hm hr
        exact ⟨d, ghead d hd, h1⟩
      · rw [get_new, multi] at hm; cases hm
    · intro j h ch hm
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at hm
        obtain ⟨g, hg, h1⟩ := inv.gateFor j hj ch hm
        exact ⟨g, List.mem_append_left _ hg, h1.grow s4⟩
      · rw [get_new, multi] at hm
        cases hm
        exact ⟨_, List.mem_append_right _ (by simp), gate⟩
    · intro g hg
      rcases List.mem_append.mp hg with h | h
      · obtain ⟨j, hj, ch, hm, h1⟩ := inv.gates g h
        exact ⟨j, by simp; omega, ch, by rw [get_old hj]; exact hm, h1.grow s4⟩
      · obtain rfl := List.mem_singleton.mp h
        exact ⟨ts.length, by simp, c, by rw [get_new]; exact multi, gate⟩
    · intro j h lo hi e
      rcases old_or_new h with hj | rfl
      · rw [get_old hj] at e; exact inv.rangeFor j hj lo hi e
      · rw [get_new] at e; cases e
    · intro r hr
      obtain ⟨j, hj, e, v⟩ := inv.ranges r hr
      exact ⟨j, by simp; omega, by rw [get_old hj]; exact e, v⟩

theorem inv_add {n : Needs} (inv : Inv ts n) (x : Next ts t) (wf : t.wellFormed = true) :
    Inv (ts ++ [t]) (n.add (stored ts.length) t) := by
  cases t with
  | range lo hi => exact inv_addRange inv lo hi
  | bytes set =>
    refine inv_addSet inv x set rfl (fun _ _ => by simp) (fun b => by simp [Target.single]) ?_
    have := (Bool.and_eq_true _ _).mp wf
    simpa using this.2
  | char c =>
    cases hc : isAscii c with
    | false => exact inv_addChar inv c hc x
    | true =>
      obtain ⟨b, hb, small⟩ := utf8_ascii c hc
      have e : n.add (stored ts.length) (.char c) =
          { n with rounds := addSet (stored ts.length) (utf8 c) n.rounds } := by
        simp [Needs.add, hc]
      rw [e]
      refine inv_addSet inv x (utf8 c) (by simp [Target.multi, hc]) (fun _ _ => by simp)
        (fun b' => ?_) ?_
      · simp only [Target.single, hc, hb, Bool.true_and, List.mem_singleton, beq_iff_eq,
          List.cons.injEq, and_true]
        exact eq_comm
      · intro b' h; rw [hb] at h
        obtain rfl : b' = b := by simpa using h
        exact small

theorem inv_addAll (us : List Target) {n : Needs} (inv : Inv ts n) (v : Valid (ts ++ us)) :
    Inv (ts ++ us) (n.addAll ts.length us) := by
  induction us generalizing ts n with
  | nil => simpa [Needs.addAll] using inv
  | cons u us ih =>
    have next : Next ts u := by
      constructor
      · have := v.count; simp at this; omega
      · intro j h
        have := List.pairwise_iff_getElem.mp v.separate j ts.length (by simp; omega) (by simp) h
        simpa [List.getElem_append_left h] using this
    have wf := v.wellFormed u (by simp)
    have step := inv_add inv next wf
    have := ih step (by simpa using v)
    simpa [Needs.addAll] using this

/-- The derived classes describe the targets. -/
@[req "ENGINE-010"]
theorem needs_inv {targets : List Target} (v : Valid targets) : Inv targets (needs targets) := by
  have := inv_addAll (ts := []) targets inv_start (by simpa using v)
  simpa [needs] using this

end Findchars
