import Findchars.Config
import Findchars.Plan

/-!
# From targets to classes

Models `Needs::new`: which value each round must yield for which bytes.
-/

namespace Findchars

/-- Bytes that must yield the same value in one round. -/
structure ByteClass where
  value : Byte
  bytes : List Byte

structure Needs where
  rounds : List (List ByteClass)
  chars : List CharGate
  ranges : List RangeGate

/-- The lane value of the target at `index`. -/
def stored (index : Nat) : Byte := BitVec.ofNat 8 (index + 1)

/-- The value for byte `b` in one round: an existing class of just this byte, or
a new one. -/
def addByte (value b : Byte) (classes : List ByteClass) : List ByteClass × Byte :=
  match classes.find? (·.bytes == [b]) with
  | some c => (classes, c.value)
  | none => (classes ++ [⟨value, [b]⟩], value)

/-- Adds one byte per round, opening rounds as needed. -/
def addChar (value : Byte) : List Byte → List (List ByteClass) → List (List ByteClass) × List Byte
  | [], rounds => (rounds, [])
  | b :: bs, rounds =>
    let (round, v) := addByte value b (rounds.headD [])
    let (rest, vs) := addChar value bs rounds.tail
    (round :: rest, v :: vs)

def addSet (value : Byte) (set : List Byte) (rounds : List (List ByteClass)) :
    List (List ByteClass) := (rounds.headD [] ++ [⟨value, set⟩]) :: rounds.tail

def Needs.add (n : Needs) (value : Byte) (t : Target) : Needs :=
  match t with
  | .bytes set => { n with rounds := addSet value set n.rounds }
  | .char c =>
    if isAscii c then { n with rounds := addSet value (utf8 c) n.rounds }
    else
      let (rounds, values) := addChar value (utf8 c) n.rounds
      { n with rounds, chars := n.chars ++ [⟨values.headD 0, values.tail, value⟩] }
  | .range lo hi => { n with ranges := n.ranges ++ [⟨lo, hi, value⟩] }

def Needs.addAll (n : Needs) (index : Nat) : List Target → Needs
  | [] => n
  | t :: ts => (n.add (stored index) t).addAll (index + 1) ts

def needs (targets : List Target) : Needs :=
  Needs.addAll ⟨[[]], [], []⟩ 0 targets

/-- What a round must yield for `b`. -/
def classValue (classes : List ByteClass) (b : Byte) : Byte :=
  ((classes.find? (·.bytes.contains b)).map (·.value)).getD 0

/-- A round whose classes can be told apart. -/
structure Separate (classes : List ByteClass) : Prop where
  distinct : classes.Pairwise (·.value ≠ ·.value)
  disjoint : classes.Pairwise fun c d => ∀ b ∈ c.bytes, b ∉ d.bytes

theorem classValue_of_mem {classes : List ByteClass} (s : Separate classes) {c : ByteClass}
    (hc : c ∈ classes) {b : Byte} (hb : b ∈ c.bytes) : classValue classes b = c.value := by
  have dis := s.disjoint
  clear s
  unfold classValue
  induction classes with
  | nil => cases hc
  | cons a l ih =>
    rw [List.pairwise_cons] at dis
    rcases List.mem_cons.mp hc with rfl | hc
    · simp [hb]
    · have : a.bytes.contains b = false := by
        rw [Bool.eq_false_iff]; intro h
        exact dis.1 c hc b (by simpa using h) hb
      rw [List.find?_cons, this]
      exact ih hc dis.2

theorem classValue_eq_zero {classes : List ByteClass} {b : Byte}
    (h : ∀ c ∈ classes, b ∉ c.bytes) : classValue classes b = 0 := by
  have : classes.find? (·.bytes.contains b) = none := by simpa using h
  rw [classValue, this]; rfl

theorem classValue_cases (classes : List ByteClass) (b : Byte) :
    classValue classes b = 0 ∨ ∃ c ∈ classes, b ∈ c.bytes ∧ classValue classes b = c.value := by
  unfold classValue
  cases h : classes.find? (·.bytes.contains b) with
  | none => exact Or.inl rfl
  | some c =>
    exact Or.inr ⟨c, List.mem_of_find?_eq_some h, by simpa using List.find?_some h, rfl⟩

/-- A class of one byte: its value identifies that byte. -/
theorem classValue_single {classes : List ByteClass} (s : Separate classes)
    (nz : ∀ c ∈ classes, c.value ≠ 0) {v b : Byte} (h : ⟨v, [b]⟩ ∈ classes) (x : Byte) :
    classValue classes x = v ↔ x = b := by
  constructor
  · intro e
    rcases classValue_cases classes x with z | ⟨c, hc, hx, hv⟩
    · exact absurd (e.symm.trans z) (nz _ h)
    · have same : c = ⟨v, [b]⟩ := by
        have pw := s.distinct
        obtain ⟨i, hi, ei⟩ := List.getElem_of_mem hc
        obtain ⟨j, hj, ej⟩ := List.getElem_of_mem h
        have hv' : c.value = v := hv.symm.trans e
        have key : ∀ i j (hi : i < classes.length) (hj : j < classes.length), i < j →
            classes[i].value ≠ classes[j].value :=
          fun i j hi hj hij => List.pairwise_iff_getElem.mp pw i j hi hj hij
        have : i = j := by
          rcases Nat.lt_trichotomy i j with lt | eq | gt
          · exact absurd (by rw [ei, ej]; exact hv') (key i j hi hj lt)
          · exact eq
          · exact absurd (by rw [ei, ej]; exact hv'.symm) (key j i hj hi gt)
        subst this; exact ei.symm.trans ej
      rw [same] at hx; simpa using hx
  · rintro rfl
    exact classValue_of_mem s h (by simp)

/-! ## The invariant while targets are added -/

/-- Where a class of round 0 comes from: a single-byte target, or the first byte
of a character. -/
def Origin0 (ts : List Target) (c : ByteClass) : Prop :=
  ∃ j, ∃ h : j < ts.length, c.value = stored j ∧
    ((∀ b, b ∈ c.bytes ↔ ts[j].single b = true) ∧ ts[j].multi = none ∧ (∀ b ∈ c.bytes, b < 128) ∨
      ∃ b, c.bytes = [b] ∧ 128 ≤ b ∧ ∃ ch, ts[j].multi = some ch ∧ (utf8 ch).head? = some b)

/-- What holds of each later round. -/
def OriginN (ts : List Target) (c : ByteClass) : Prop :=
  (∃ b, c.bytes = [b]) ∧ ∃ j, j < ts.length ∧ c.value = stored j

/-- A gate that describes the character at index `j`. -/
def GateOf (rounds : List (List ByteClass)) (g : CharGate) (j : Nat) (ch : Char) : Prop :=
  g.stored = stored j ∧ (g.lead :: g.rest).length = (utf8 ch).length ∧
    ∀ r (h : r < (utf8 ch).length) (h' : r < (g.lead :: g.rest).length),
      ∃ hr : r < rounds.length, ⟨(g.lead :: g.rest)[r], [(utf8 ch)[r]]⟩ ∈ rounds[r]

structure Inv (ts : List Target) (n : Needs) : Prop where
  nonempty : 0 < n.rounds.length
  rounds_le : n.rounds.length ≤ 4
  separate : ∀ cs ∈ n.rounds, Separate cs
  origin0 : ∀ c ∈ n.rounds.headD [], Origin0 ts c
  originN : ∀ cs ∈ n.rounds.tail, ∀ c ∈ cs, OriginN ts c
  /-- Every set is a class of round 0. -/
  sets : ∀ j (h : j < ts.length), ts[j].multi = none → (∀ lo hi, ts[j] ≠ .range lo hi) →
    ∃ c ∈ n.rounds.headD [], c.value = stored j ∧ ∀ b, b ∈ c.bytes ↔ ts[j].single b = true
  gateFor : ∀ j (h : j < ts.length) ch, ts[j].multi = some ch →
    ∃ g ∈ n.chars, GateOf n.rounds g j ch
  gates : ∀ g ∈ n.chars, ∃ j, ∃ h : j < ts.length, ∃ ch, ts[j].multi = some ch ∧
    GateOf n.rounds g j ch
  rangeFor : ∀ j (h : j < ts.length) lo hi, ts[j] = .range lo hi → ⟨lo, hi, stored j⟩ ∈ n.ranges
  ranges : ∀ r ∈ n.ranges, ∃ j, ∃ h : j < ts.length, ts[j] = .range r.lo r.hi ∧ r.stored = stored j

/-- Rounds only grow. -/
def Grows (a b : List (List ByteClass)) : Prop :=
  ∀ r (h : r < a.length), ∃ h' : r < b.length, ∀ c ∈ a[r], c ∈ b[r]

theorem GateOf.grow {a b : List (List ByteClass)} (g : Grows a b) {c : CharGate} {j : Nat}
    {ch : Char} (h : GateOf a c j ch) : GateOf b c j ch := by
  obtain ⟨h1, h2, h3⟩ := h
  refine ⟨h1, h2, fun r hr hr' => ?_⟩
  obtain ⟨hlt, hm⟩ := h3 r hr hr'
  obtain ⟨hlt', hall⟩ := g r hlt
  exact ⟨hlt', hall _ hm⟩

theorem stored_inj {i j : Nat} (hi : i < 255) (hj : j < 255) (h : stored i = stored j) : i = j := by
  have := congrArg BitVec.toNat h
  simp only [stored, BitVec.toNat_ofNat] at this
  omega

theorem stored_ne_zero {i : Nat} (hi : i < 255) : stored i ≠ 0 := by
  intro h
  have := congrArg BitVec.toNat h
  simp only [stored, BitVec.toNat_ofNat] at this
  have : (0 : Byte).toNat = 0 := rfl
  omega

theorem separate_snoc {cs : List ByteClass} {c : ByteClass} (s : Separate cs)
    (hv : ∀ d ∈ cs, d.value ≠ c.value) (hb : ∀ d ∈ cs, ∀ b ∈ d.bytes, b ∉ c.bytes) :
    Separate (cs ++ [c]) := by
  constructor
  · rw [List.pairwise_append]
    exact ⟨s.distinct, by simp, by simpa using hv⟩
  · rw [List.pairwise_append]
    exact ⟨s.disjoint, by simp, by simpa using hb⟩

/-- Adding a byte to a round of single bytes, or whose other classes do not hold it. -/
theorem addByte_spec {cs : List ByteClass} {v b : Byte} (s : Separate cs)
    (hv : ∀ d ∈ cs, d.value ≠ v) (hb : ∀ d ∈ cs, b ∈ d.bytes → d.bytes = [b]) :
    Separate (addByte v b cs).1 ∧ ⟨(addByte v b cs).2, [b]⟩ ∈ (addByte v b cs).1 ∧
      (∀ c ∈ cs, c ∈ (addByte v b cs).1) ∧
      (∀ c ∈ (addByte v b cs).1, c ∈ cs ∨ c = ⟨v, [b]⟩) := by
  unfold addByte
  split
  · next c h =>
    have hm := List.mem_of_find?_eq_some h
    have he : c.bytes = [b] := by simpa using List.find?_some h
    refine ⟨s, ?_, fun _ h => h, fun _ h => Or.inl h⟩
    show (⟨c.value, [b]⟩ : ByteClass) ∈ cs
    rw [← he]; exact hm
  · next h =>
    have none : ∀ d ∈ cs, d.bytes ≠ [b] := by simpa using h
    refine ⟨separate_snoc s hv fun d hd x hx hx' => ?_, by simp, fun c hc => by simp [hc], ?_⟩
    · obtain rfl : x = b := by simpa using hx'
      exact none d hd (hb d hd hx)
    · intro c hc; simpa using hc

/-- Adding a character to rounds whose classes all satisfy `P`. -/
theorem addChar_spec {v : Byte} (bs : List Byte) (rounds : List (List ByteClass))
    (s : ∀ cs ∈ rounds, Separate cs) (hv : ∀ cs ∈ rounds, ∀ d ∈ cs, d.value ≠ v)
    (hb : ∀ r (h : r < bs.length) (h' : r < rounds.length), ∀ d ∈ rounds[r],
      bs[r] ∈ d.bytes → d.bytes = [bs[r]]) :
    (∀ cs ∈ (addChar v bs rounds).1, Separate cs) ∧
    (addChar v bs rounds).2.length = bs.length ∧
    (addChar v bs rounds).1.length = max bs.length rounds.length ∧
    Grows rounds (addChar v bs rounds).1 ∧
    (∀ r (h : r < bs.length) (h' : r < (addChar v bs rounds).2.length),
      ∃ hr : r < (addChar v bs rounds).1.length,
        ⟨(addChar v bs rounds).2[r], [bs[r]]⟩ ∈ (addChar v bs rounds).1[r]) ∧
    (∀ r (h : r < (addChar v bs rounds).1.length), ∀ c ∈ (addChar v bs rounds).1[r],
      (∃ h' : r < rounds.length, c ∈ rounds[r]) ∨ ∃ h' : r < bs.length, c = ⟨v, [bs[r]]⟩) := by
  induction bs generalizing rounds with
  | nil =>
    refine ⟨s, rfl, by simp [addChar], fun r h => ⟨h, fun _ h => h⟩, ?_, ?_⟩
    · intro r h; cases h
    · intro r h c hc; exact Or.inl ⟨h, hc⟩
  | cons b bs ih =>
    have head : ∀ d ∈ rounds.headD [], ∃ cs ∈ rounds, d ∈ cs := by
      intro d hd
      cases rounds with
      | nil => cases hd
      | cons a l => exact ⟨a, List.mem_cons_self, hd⟩
    have sh : Separate (rounds.headD []) := by
      cases rounds with
      | nil => exact ⟨List.Pairwise.nil, List.Pairwise.nil⟩
      | cons a l => exact s a List.mem_cons_self
    obtain ⟨b1, b2, b3, b4⟩ := addByte_spec (v := v) (b := b) sh
      (fun d hd => by obtain ⟨cs, h1, h2⟩ := head d hd; exact hv cs h1 d h2)
      (fun d hd => by
        cases rounds with
        | nil => cases hd
        | cons a l => exact hb 0 (by simp) (by simp) d hd)
    obtain ⟨i1, i2, i3, i4, i5, i6⟩ := ih rounds.tail
      (fun cs h => s cs (List.mem_of_mem_tail h)) (fun cs h => hv cs (List.mem_of_mem_tail h))
      (fun r h h' d hd => by
        have := hb (r + 1) (by simpa using h) (by simp at h'; omega) d (by simpa using hd)
        simpa using this)
    refine ⟨?_, ?_, ?_, ?_, ?_, ?_⟩
    · intro cs h
      rcases List.mem_cons.mp h with rfl | h
      · exact b1
      · exact i1 cs h
    · simp [addChar, i2]
    · simp only [addChar, List.length_cons, i3, List.length_tail]; omega
    · intro r h
      cases r with
      | zero =>
        refine ⟨by simp [addChar], fun c hc => b3 c ?_⟩
        cases rounds with
        | nil => cases h
        | cons a l => exact hc
      | succ r =>
        obtain ⟨h', hall⟩ := i4 r (by simp; omega)
        exact ⟨by simpa [addChar] using h', fun c hc => hall c (by simpa using hc)⟩
    · intro r h h'
      cases r with
      | zero => exact ⟨by simp [addChar], b2⟩
      | succ r =>
        obtain ⟨hr, hm⟩ := i5 r (by simpa using h) (by simpa [addChar] using h')
        exact ⟨by simpa [addChar] using hr, by simpa [addChar] using hm⟩
    · intro r h c hc
      cases r with
      | zero =>
        rcases b4 c hc with h1 | h1
        · left
          cases rounds with
          | nil => cases h1
          | cons a l => exact ⟨by simp, h1⟩
        · exact Or.inr ⟨by simp, h1⟩
      | succ r =>
        rcases i6 r (by simpa [addChar] using h) c hc with ⟨h1, h2⟩ | ⟨h1, h2⟩
        · exact Or.inl ⟨by simp at h1; omega, by simpa using h2⟩
        · exact Or.inr ⟨by simpa using h1, by simpa using h2⟩

end Findchars
