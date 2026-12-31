import Findchars.Tables
import Findchars.Vpa.Automaton

/-!
# What an engine executes

The plan that Rust and Java share, and what it yields for one lane at a time.
-/

namespace Findchars

/-- The non-zero lanes with their offsets; lane 0 is at `base`. -/
def emitLanes (base : Nat) : List Byte → List (Nat × Byte)
  | [] => []
  | b :: l => if b = 0 then emitLanes (base + 1) l else (base, b) :: emitLanes (base + 1) l

/-- A multi-byte character: it matches where round 0 yields `lead` and round
`r` yields `rest[r - 1]`. -/
structure CharGate where
  lead : Byte
  rest : List Byte
  stored : Byte

structure RangeGate where
  lo : Byte
  hi : Byte
  stored : Byte

/-- What an engine executes. `quote` is the built-in quote filter. -/
structure Plan where
  rounds : List (List Group)
  chars : List CharGate
  ranges : List RangeGate
  quote : Option Byte

/-- How many bytes past its chunk a scan reads. -/
def Plan.look (p : Plan) : Nat := p.rounds.length - 1

/-! ## The same, one lane at a time -/

/-- What one round yields for a byte. -/
def roundValue (groups : List Group) (b : Byte) : Byte :=
  groups.foldl (fun found g => found ||| g.wanted b) 0

def gateHolds (p : Plan) (at' : Nat → Byte) (c : CharGate) : Bool :=
  (roundValue (p.rounds.headD []) (at' 0) == c.lead) &&
  (c.rest.zipIdx 1).all fun x => roundValue (p.rounds.getD x.2 []) (at' x.2) == x.1

/-- What a lane holds, given the bytes from there on. -/
def Plan.eval (p : Plan) (at' : Nat → Byte) : Byte :=
  let first := roundValue (p.rounds.headD []) (at' 0)
  let found :=
    if p.chars.isEmpty then first
    else p.chars.foldl (fun found c => found ||| if gateHolds p at' c then c.stored else 0)
      (if at' 0 < 128 then first else 0)
  p.ranges.foldl (fun found r =>
    found ||| if decide (r.lo ≤ at' 0) && decide (at' 0 ≤ r.hi) then r.stored else 0) found

/-- A plan whose tables passed the check, and whose characters never match at an
ASCII byte. -/
structure Plan.Checked (p : Plan) (w : Nat) : Prop where
  groups : ∀ gs ∈ p.rounds, ∀ g ∈ gs, g.check w = true
  chars : ∀ c ∈ p.chars, ∀ b : Byte, b < 128 → roundValue (p.rounds.headD []) b ≠ c.lead
  lengths : ∀ c ∈ p.chars, c.rest.length < p.rounds.length
  quote : p.quote ≠ some 0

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

end Findchars
