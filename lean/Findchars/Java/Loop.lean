import Findchars.Engine
import Findchars.Pack

/-!
# The Java scan loop

Models `ScanLoop.java` for vectors of 16, 32 and 64 bytes. The first section
defines the Vector API operations as their Javadoc does; the second follows the
methods of `ScanLoop`; the third proves the loop.

`VectorMask` has no visible representation, so a mask is a function from lanes
to truth values.
-/

namespace Findchars.Java

variable {w : Nat}

/-! ## Vector API -/

/-- `idx.selectFrom(t)`: indexes wrap at the vector length. -/
def selectFrom (idx t : Reg w) : Reg w := .of fun i => t.lane ((idx.lane i).toNat % w)
/-- `a.lanewise(OR, b, mask)`: lanes outside the mask keep `a`. -/
def orMasked (a b : Reg w) (mask : Nat → Bool) : Reg w :=
  .of fun i => if mask i then a.lane i ||| b.lane i else a.lane i
/-- `v.lanewise(LSHR, 4)`. -/
def lshr4 (v : Reg w) : Reg w := .of fun i => v.lane i >>> 4

/-- Bit `p` of 64-bit lane `k` after `reinterpretAsLongs()`. -/
def longBit (v : Reg w) (k p : Nat) : Bool := (v.lane (k * 8 + p / 8)).getLsbD (p % 8)
/-- The register whose 64-bit lane `k` has bit `p` equal to `f k p`. -/
def ofLongs (f : Nat → Nat → Bool) : Reg w := .of fun i => ofBits (fun b => f (i / 8) (i % 8 * 8 + b)) 8
/-- `lanewise(LSHL, s)` on longs. -/
def lshl (s : Nat) (v : Reg w) : Reg w :=
  ofLongs fun k p => decide (s ≤ p) && longBit v k (p - s)
/-- `lanewise(ASHR, 63)` on longs: every bit becomes the top bit. -/
def ashr63 (v : Reg w) : Reg w := ofLongs fun k _ => longBit v k 63
/-- `rearrange(ROTATE_s).and(FROM_s)` on longs: lane `k` takes lane `k - s`, and
lanes that wrapped around are cleared. -/
def rotateFrom (s : Nat) (v : Reg w) : Reg w :=
  ofLongs fun k p => longBit v ((k + (w / 8 - s)) % (w / 8)) p && decide (s ≤ k)

/-! ## `ScanLoop` -/

/-- The three vectors of a group, as `ScanPlan.group` lays them out. -/
def loVec (g : Group) : Reg w := .of fun i => if h : i < 16 then g.lo[i] else 0
def hiVec (g : Group) : Reg w := .of fun i => if h : i < 16 then g.hi[i] else 0
def cleanVec (g : Group) : Reg w := .of fun i => g.clean (BitVec.ofNat 8 i)

def round (groups : List Group) (input : Reg w) : Reg w :=
  let low := Reg.and input (Reg.splat 15)
  let high := lshr4 input
  groups.foldl (fun found g =>
    let raw := Reg.and (selectFrom low (loVec g)) (selectFrom high (hiVec g))
    Reg.or found (selectFrom raw (cleanVec g))) (Reg.splat 0)

/-- One character held in record fields; `null` values are absent. -/
def character (found first second third fourth : Reg w) (c : CharGate) : Reg w :=
  orMasked found (Reg.splat c.stored) fun i =>
    first.lane i == c.lead && second.lane i == c.rest.getD 0 0 &&
      (match c.rest[1]? with | some v => third.lane i == v | none => true) &&
      (match c.rest[2]? with | some v => fourth.lane i == v | none => true)

/-- One character held in the array: differences are ORed, masked past the end. -/
def characterFromArray (rounds : Nat) (found first second third fourth : Reg w) (c : CharGate) :
    Reg w :=
  let fill (b : Byte) : Reg w := Reg.splat b
  let mask (r : Nat) : Reg w := fill (if r < c.rest.length + 1 then 0xFF else 0)
  let different := Reg.or (Reg.xor first (fill c.lead)) (Reg.xor second (fill (c.rest.getD 0 0)))
  let different := if 2 < rounds then
      Reg.or different (Reg.and (Reg.xor third (fill (c.rest.getD 1 0))) (mask 2)) else different
  let different := if 3 < rounds then
      Reg.or different (Reg.and (Reg.xor fourth (fill (c.rest.getD 2 0))) (mask 3)) else different
  orMasked found (fill c.stored) fun i => different.lane i == 0

def detect (p : Plan) (mem : List Byte) (off : Nat) (h : off + (w + p.look) ≤ mem.length) : Reg w :=
  let input : Reg w := Reg.load mem off (by omega)
  let first := round (p.rounds.headD []) input
  if p.chars.isEmpty then first
  else
    let ascii := fun i => decide (0 ≤ (input.lane i).toInt)
    if (List.range w).all ascii then first
    else
      let later := fun r =>
        if hr : 0 < r ∧ r < p.rounds.length then
          round (p.rounds[r]'hr.2) (Reg.load mem (off + r) (by unfold Plan.look at h; omega) : Reg w)
        else Reg.splat 0
      let found := orMasked (Reg.splat 0) first ascii
      if p.chars.length ≤ 4 then
        p.chars.foldl (fun found c => character found first (later 1) (later 2) (later 3) c) found
      else
        p.chars.foldl (fun found c =>
          characterFromArray p.rounds.length found first (later 1) (later 2) (later 3) c) found

def ranges (p : Plan) (input work : Reg w) : Reg w :=
  p.ranges.foldl (fun found r => orMasked found (Reg.splat r.stored) fun i =>
    decide (r.lo ≤ input.lane i) && decide (input.lane i ≤ r.hi)) work

/-- `Arrays.fill(work, valid, WIDTH, 0)`. -/
def clearFrom (valid : Nat) (work : Reg w) : Reg w := .of fun i => if i < valid then work.lane i else 0

/-- `inside` is `state[0]`: all ones or zero. -/
def suppressQuoted (quote : Byte) (work : Reg w) (inside : Bool) : Reg w × Bool :=
  let quotes := fun i => work.lane i == quote
  let v : Reg w := .of fun i => ofBool (quotes i)
  let v := Reg.xor v (lshl 8 v)
  let v := Reg.xor v (lshl 16 v)
  let v := Reg.xor v (lshl 32 v)
  let carry := rotateFrom 1 (ashr63 v)
  let carry := if 2 < w / 8 then
      let carry := Reg.xor carry (rotateFrom 1 carry)
      Reg.xor carry (rotateFrom 2 carry)
    else carry
  let carry := if 4 < w / 8 then Reg.xor carry (rotateFrom 4 carry) else carry
  let v := Reg.xor v carry
  let region := Reg.xor v (Reg.splat (ofBool inside))
  (orMasked (Reg.splat 0) work fun i => region.lane i == 0 || quotes i,
    inside ^^ longBit v (w / 8 - 1) 63)

/-- `pack` for lanes `8 * k` and up. It writes `w / 8` positions at a time.
Positions are numbers, because no input has 2^63 bytes. -/
def pack (work : Reg w) (k mask base : Nat) : Room (Nat × Byte) :=
  let longs := w / 8
  let index : Reg 8 := .of (packTable mask)
  let targets := selectFrom index (.of fun i => work.lane (8 * k + i))
  fun i => (base + (packTable mask (i / longs * longs + i % longs)).toNat, targets.lane i)

/-- `convertShape(B2L)` extends the sign. -/
def b2l (b : Byte) : Nat := (b.signExtend 64).toNat

def emit (work : Reg w) (base : Nat) : List (Nat × Byte) :=
  let mask := fun i => work.lane i != 0
  let any := (List.range w).any mask
  if w = 64 then emitCompressed work any mask b2l base
  else emitPacked w (pack work) any (ofBits (fun i => decide (i < w) && mask i) 64) base

def chunk (p : Plan) (mem : List Byte) (off base valid : Nat) (inside : Bool)
    (h : off + (w + p.look) ≤ mem.length) : List (Nat × Byte) × Bool :=
  let work : Reg w := detect p mem off h
  let work := ranges p (Reg.load mem off (by omega)) work
  let work := if valid < w then clearFrom valid work else work
  let (work, inside) := match p.quote with
    | some q => suppressQuoted q work inside
    | none => (work, inside)
  (emit work base, inside)

/-- The array `padded`: the last bytes, then zeroes. -/
def padded (w : Nat) (p : Plan) (rest : List Byte) : List Byte :=
  let copied := rest.take (w + p.look)
  copied ++ List.replicate (68 - copied.length) 0

/-- The supported vector sizes. -/
def Width (w : Nat) : Prop := w = 16 ∨ w = 32 ∨ w = 64

theorem Width.bounds (h : Width w) : 16 ≤ w ∧ w ≤ 64 := by rcases h with h | h | h <;> omega

theorem padded_length {p : Plan} (hw : Width w) (hr : p.rounds.length ≤ 4) (rest : List Byte) :
    (padded w p rest).length = 68 := by
  have := hw.bounds
  simp [padded, Plan.look]; omega

def tail (p : Plan) (hw : Width w) (hr : p.rounds.length ≤ 4) (data : List Byte) (off : Nat)
    (inside : Bool) : List (Nat × Byte) :=
  if h : off < data.length then
    let valid := min (data.length - off) w
    let (found, inside) := chunk (w := w) p (padded w p (data.drop off)) 0 off valid inside (by
      have := padded_length hw hr (data.drop off); have := hw.bounds
      unfold Plan.look; omega)
    found ++ tail p hw hr data (off + valid) inside
  else []
termination_by data.length - off
decreasing_by have := hw.bounds; omega

def scan (p : Plan) (hw : Width w) (hr : p.rounds.length ≤ 4) (data : List Byte) (off : Nat)
    (inside : Bool) : List (Nat × Byte) :=
  if h : off + (w + p.look) ≤ data.length then
    let (found, inside) := chunk (w := w) p data off off w inside h
    found ++ scan p hw hr data (off + w) inside
  else tail p hw hr data off inside
termination_by data.length - off
decreasing_by have := hw.bounds; omega

def find (p : Plan) (hw : Width w) (hr : p.rounds.length ≤ 4) (data : List Byte) :
    List (Nat × Byte) := scan p hw hr data 0 false

/-! ## Detection -/

theorem lane_orMasked (a b : Reg w) (m : Nat → Bool) (i : Nat) (hi : i < w) :
    (orMasked a b m).lane i = if m i then a.lane i ||| b.lane i else a.lane i := Reg.lane_of _ hi

theorem lane_splat (b : Byte) (i : Nat) (hi : i < w) : (Reg.splat b : Reg w).lane i = b :=
  Reg.lane_of _ hi

theorem lane_round (hw : Width w) (groups : List Group) (hg : ∀ g ∈ groups, g.check w = true)
    (v : Reg w) (i : Nat) (hi : i < w) : (round groups v).lane i = roundValue groups (v.lane i) := by
  have bd := hw.bounds
  have lo := low_lt (v.lane i)
  have hh := high_lt (v.lane i)
  unfold round roundValue
  simp only
  generalize hz : (Reg.splat 0 : Reg w) = z
  have z0 : z.lane i = 0 := by rw [← hz]; exact lane_splat 0 i hi
  rw [← z0]
  clear hz z0
  induction groups generalizing z with
  | nil => rfl
  | cons g gs ih =>
    simp only [List.foldl_cons]
    rw [ih (fun g h => hg g (List.mem_cons_of_mem _ h))]
    congr 1
    rw [Reg.or, Reg.lane_of _ hi]
    congr 1
    rw [← (Group.lookup_correct (hg g List.mem_cons_self) (v.lane i)).1]
    unfold selectFrom lshr4 Reg.and Reg.splat loVec hiVec cleanVec Group.lookupTruncating
    simp only [Reg.lane_of _ hi]
    have m1 : (v.lane i &&& 15).toNat % w = (v.lane i &&& 15).toNat := Nat.mod_eq_of_lt (by omega)
    have m2 : (v.lane i >>> 4).toNat % w = (v.lane i >>> 4).toNat := Nat.mod_eq_of_lt (by omega)
    simp only [m1, m2, Reg.lane_of _ (show (v.lane i &&& 15).toNat < w by omega),
      Reg.lane_of _ (show (v.lane i >>> 4).toNat < w by omega), lo, hh, dite_true]
    rw [Reg.lane_of _ (Nat.mod_lt _ (by omega))]
    unfold Group.raw
    simp only [Nat.mod_eq_of_lt lo, Nat.mod_eq_of_lt hh]

/-- What a gate asks for, spelled out for its two, three or four bytes. -/
theorem gate_cases (p : Plan) (at' : Nat → Byte) (c : CharGate) (h1 : 0 < c.rest.length)
    (h3 : c.rest.length ≤ 3) : gateHolds p at' c =
      (roundValue (p.rounds.headD []) (at' 0) == c.lead &&
        roundValue (p.rounds.getD 1 []) (at' 1) == c.rest.getD 0 0 &&
        (match c.rest[1]? with | some v => roundValue (p.rounds.getD 2 []) (at' 2) == v | none => true) &&
        (match c.rest[2]? with | some v => roundValue (p.rounds.getD 3 []) (at' 3) == v | none => true)) := by
  obtain ⟨lead, rest, stored⟩ := c
  unfold gateHolds
  match rest, h1, h3 with
  | [a], _, _ => simp
  | [a, b], _, _ => simp [Bool.and_assoc]
  | [a, b, c], _, _ => simp [Bool.and_assoc]

theorem beq_zero_or (a b : Byte) : (a ||| b == 0) = (a == 0 && b == 0) := by
  rw [Bool.eq_iff_iff]
  simp only [beq_iff_eq, Bool.and_eq_true]
  exact BitVec.or_eq_zero_iff

theorem beq_zero_xor (a b : Byte) : (a ^^^ b == 0) = (a == b) := by
  rw [Bool.eq_iff_iff]
  simp only [beq_iff_eq]
  exact BitVec.xor_eq_zero_iff

theorem and_ones (a : Byte) : a &&& 255#8 = a := by
  have : 255#8 = BitVec.allOnes 8 := rfl
  rw [this, BitVec.and_allOnes]

/-- The conditions of both character paths agree with `gateHolds`. -/
theorem character_lane {p : Plan} (at' : Nat → Byte) (c : CharGate) (h1 : 0 < c.rest.length)
    (hr : p.rounds.length ≤ 4) (hc : c.rest.length < p.rounds.length)
    (found first second third fourth : Reg w) (i : Nat) (hi : i < w)
    (e0 : first.lane i = roundValue (p.rounds.headD []) (at' 0))
    (e1 : second.lane i = roundValue (p.rounds.getD 1 []) (at' 1))
    (e2 : 2 < p.rounds.length → third.lane i = roundValue (p.rounds.getD 2 []) (at' 2))
    (e3 : 3 < p.rounds.length → fourth.lane i = roundValue (p.rounds.getD 3 []) (at' 3)) :
    (character found first second third fourth c).lane i =
      (found.lane i ||| if gateHolds p at' c then c.stored else 0) ∧
    (characterFromArray p.rounds.length found first second third fourth c).lane i =
      (found.lane i ||| if gateHolds p at' c then c.stored else 0) := by
  have join : ∀ (m : Bool), (if m then found.lane i ||| c.stored else found.lane i) =
      (found.lane i ||| if m then c.stored else 0) := by intro m; cases m <;> simp
  rw [gate_cases p at' c h1 (by omega)]
  constructor
  · unfold character
    rw [lane_orMasked _ _ _ i hi, lane_splat _ i hi, join, e0, e1]
    congr 2
    obtain ⟨lead, rest, stored⟩ := c
    match rest, h1, hc with
    | [a], _, _ => rfl
    | [a, b], _, hc => simp only [List.length_cons, List.length_nil] at hc; simp [e2 (by omega)]
    | [a, b, c], _, hc =>
      simp only [List.length_cons, List.length_nil] at hc
      simp [e2 (by omega), e3 (by omega)]
    | _ :: _ :: _ :: _ :: _, _, hc => simp only [List.length_cons] at hc; omega
  · unfold characterFromArray
    simp only
    rw [lane_orMasked _ _ _ i hi, lane_splat _ i hi, join]
    congr 2
    obtain ⟨lead, rest, stored⟩ := c
    match rest, h1, hc with
    | [a], _, _ =>
      split <;> split <;>
        simp only [Reg.or, Reg.xor, Reg.and, Reg.lane_of _ hi, lane_splat _ i hi, beq_zero_or,
          beq_zero_xor, e0, e1] <;> simp
    | [a, b], _, hc =>
      simp only [List.length_cons, List.length_nil] at hc
      have h2 : 2 < p.rounds.length := by omega
      rw [if_pos h2]
      split <;>
        simp only [Reg.or, Reg.xor, Reg.and, Reg.lane_of _ hi, lane_splat _ i hi, beq_zero_or,
          e0, e1, e2 h2, beq_zero_xor] <;>
        simp [and_ones, BitVec.xor_eq_zero_iff, and_assoc]
    | [a, b, c], _, hc =>
      simp only [List.length_cons, List.length_nil] at hc
      have h2 : 2 < p.rounds.length := by omega
      have h3 : 3 < p.rounds.length := by omega
      rw [if_pos h2, if_pos h3]
      simp only [Reg.or, Reg.xor, Reg.and, Reg.lane_of _ hi, lane_splat _ i hi, beq_zero_or,
        e0, e1, e2 h2, e3 h3, beq_zero_xor]
      simp [and_ones, BitVec.xor_eq_zero_iff, and_assoc]
    | _ :: _ :: _ :: _ :: _, _, hc => simp only [List.length_cons] at hc; omega

theorem ascii_iff (b : Byte) : decide (0 ≤ b.toInt) = decide (b < 128) := by
  apply decide_eq_decide.mpr
  rw [BitVec.lt_def, BitVec.toInt_eq_toNat_cond, show (128 : Byte).toNat = 128 from rfl]
  have := b.isLt
  split <;> omega

/-- A gate that has at least one later byte. -/
structure Ready (p : Plan) (w : Nat) : Prop extends p.Checked w where
  rounds : p.rounds.length ≤ 4
  later : ∀ c ∈ p.chars, 0 < c.rest.length

theorem lane_chars {p : Plan} (hw : Width w) (c : Ready p w) (mem : List Byte) (off : Nat)
    (h : off + (w + p.look) ≤ mem.length) (i : Nat) (hi : i < w) :
    (ranges p (Reg.load mem off (by omega)) (detect p mem off h) : Reg w).lane i =
      p.eval fun r => mem.getD (off + i + r) 0 := by
  have hhead : ∀ g ∈ p.rounds.headD [], g.check w = true := by
    intro g hg
    cases hr : p.rounds with
    | nil => simp [hr] at hg
    | cons a l => exact c.groups a (by simp [hr]) g (by simpa [hr] using hg)
  have hin : (Reg.load mem off (by omega) : Reg w).lane i = mem.getD (off + i) 0 := Reg.lane_of _ hi
  unfold ranges Plan.eval
  simp only [Nat.add_zero]
  have rng : ∀ (l : List RangeGate) (v : Reg w), (l.foldl (fun found r =>
      orMasked found (Reg.splat r.stored) fun i =>
        decide (r.lo ≤ (Reg.load mem off (by omega) : Reg w).lane i) &&
          decide ((Reg.load mem off (by omega) : Reg w).lane i ≤ r.hi)) v).lane i =
      l.foldl (fun found r => found ||| if decide (r.lo ≤ mem.getD (off + i) 0) &&
        decide (mem.getD (off + i) 0 ≤ r.hi) then r.stored else 0) (v.lane i) := by
    intro l
    induction l with
    | nil => intro v; rfl
    | cons r l ih =>
      intro v
      simp only [List.foldl_cons]
      rw [ih, lane_orMasked _ _ _ i hi, lane_splat _ i hi, hin]
      congr 1
      split <;> simp
  rw [rng]
  congr 1
  unfold detect
  simp only
  split
  · rw [lane_round hw _ hhead _ i hi, hin]
  · next hne =>
    split
    · next hall =>
      have small : mem.getD (off + i) 0 < 128 := by
        have := List.all_eq_true.mp hall i (List.mem_range.mpr hi)
        rw [ascii_iff, hin] at this
        exact of_decide_eq_true this
      rw [lane_round hw _ hhead _ i hi, hin, if_pos small]
      have : ∀ (l : List CharGate) (v : Byte), (∀ c ∈ l, c ∈ p.chars) →
          l.foldl (fun found c => found |||
            if gateHolds p (fun r => mem.getD (off + i + r) 0) c then c.stored else 0) v = v := by
        intro l
        induction l with
        | nil => intros; rfl
        | cons a l ih =>
          intro v hl
          have hno : gateHolds p (fun r => mem.getD (off + i + r) 0) a = false := by
            have := c.chars a (hl a List.mem_cons_self) _ small
            simp only [gateHolds, Nat.add_zero, Bool.and_eq_false_iff]
            left; simpa using this
          simp only [List.foldl_cons, hno]
          simpa using ih v fun c hc => hl c (List.mem_cons_of_mem _ hc)
      exact (this _ _ fun _ h => h).symm
    · have start : (orMasked (Reg.splat 0) (round (p.rounds.headD [])
          (Reg.load mem off (by omega) : Reg w)) fun i =>
            decide (0 ≤ ((Reg.load mem off (by omega) : Reg w).lane i).toInt)).lane i =
          if mem.getD (off + i) 0 < 128 then
            roundValue (p.rounds.headD []) (mem.getD (off + i) 0) else 0 := by
        rw [lane_orMasked _ _ _ i hi, lane_splat _ i hi, ascii_iff, lane_round hw _ hhead _ i hi, hin]
        simp
      have later : ∀ r, 0 < r → r < p.rounds.length →
          (if hr : 0 < r ∧ r < p.rounds.length then
            round (p.rounds[r]'hr.2) (Reg.load mem (off + r)
              (by unfold Plan.look at h; omega) : Reg w)
          else Reg.splat 0).lane i =
            roundValue (p.rounds.getD r []) (mem.getD (off + i + r) 0) := by
        intro r h0 h1
        rw [dif_pos ⟨h0, h1⟩, lane_round hw _ (c.groups _ (List.getElem_mem _)) _ i hi]
        have e : p.rounds.getD r [] = p.rounds[r] := by simp [List.getD, h1]
        rw [e, Reg.load, Reg.lane_of _ hi]
        congr 2; omega
      rw [← start]
      have go : ∀ (step : Reg w → CharGate → Reg w) (l : List CharGate), (∀ c ∈ l, ∀ v,
          (step v c).lane i = (v.lane i ||| if gateHolds p
            (fun r => mem.getD (off + i + r) 0) c then c.stored else 0)) → ∀ v,
          (l.foldl step v).lane i = l.foldl (fun found c => found ||| if gateHolds p
            (fun r => mem.getD (off + i + r) 0) c then c.stored else 0) (v.lane i) := by
        intro step l
        induction l with
        | nil => intro _ v; rfl
        | cons a l ih =>
          intro hs v
          simp only [List.foldl_cons]
          rw [ih (fun c hc => hs c (List.mem_cons_of_mem _ hc)), hs a List.mem_cons_self]
      have each := fun (g : CharGate) (hg : g ∈ p.chars) (v : Reg w) =>
        character_lane (p := p) (fun r => mem.getD (off + i + r) 0) g (c.later g hg) c.rounds
          (c.lengths g hg) v (round (p.rounds.headD []) (Reg.load mem off (by omega) : Reg w))
          _ _ _ i hi
          (by rw [lane_round hw _ hhead _ i hi, hin]; rfl)
          (later 1 (by omega) (by have := c.lengths g hg; have := c.later g hg; omega))
          (later 2 (by omega)) (later 3 (by omega))
      split
      · exact go _ _ (fun g hg v => (each g hg v).1) _
      · exact go _ _ (fun g hg v => (each g hg v).2) _

/-! ## Quotes -/

theorem lane_ofLongs (f : Nat → Nat → Bool) (i : Nat) (hi : i < w) (g : Nat → Bool)
    (h : ∀ b < 8, f (i / 8) (i % 8 * 8 + b) = g i) :
    (ofLongs f : Reg w).lane i = ofBool (g i) := by
  rw [ofLongs, Reg.lane_of _ hi]
  apply BitVec.eq_of_getLsbD_eq
  intro b hb
  rw [getLsbD_ofBits, h b hb, getLsbD_ofBool _ _ hb]; simp [hb]

/-- A register whose bytes are described by `t`. -/
def Shows (v : Reg w) (t : Nat → Bool) : Prop := ∀ i < w, v.lane i = ofBool (t i)

theorem Shows.bit {v : Reg w} {t : Nat → Bool} (h : Shows v t) {k p : Nat} (hp : k * 8 + p / 8 < w) :
    longBit v k p = t (k * 8 + p / 8) := by
  rw [longBit, h _ hp, getLsbD_ofBool _ _ (Nat.mod_lt _ (by decide))]

theorem Shows.xor {a b : Reg w} {t u : Nat → Bool} (ha : Shows a t) (hb : Shows b u) :
    Shows (Reg.xor a b) fun i => t i ^^ u i := by
  intro i hi
  rw [Reg.xor, Reg.lane_of _ hi, ha i hi, hb i hi, ofBool_xor]

theorem Shows.congr {a : Reg w} {t u : Nat → Bool} (h : Shows a t) (e : ∀ i < w, t i = u i) :
    Shows a u := fun i hi => by rw [h i hi, e i hi]

/-- Shifting longs by whole bytes moves bytes up within each long. -/
theorem shows_lshl {v : Reg w} {t : Nat → Bool} (h : Shows v t) (d : Nat) :
    Shows (lshl (8 * d) v) fun i => decide (d ≤ i % 8) && t (i - d) := by
  intro i hi
  refine lane_ofLongs _ i hi (fun i => decide (d ≤ i % 8) && t (i - d)) fun b hb => ?_
  by_cases hd : d ≤ i % 8
  · have h1 : 8 * d ≤ i % 8 * 8 + b := by omega
    have e : i / 8 * 8 + (i % 8 * 8 + b - 8 * d) / 8 = i - d := by omega
    rw [h.bit (by omega), e]; simp [h1, hd]
  · have h1 : ¬ 8 * d ≤ i % 8 * 8 + b := by omega
    simp [h1, hd]

/-- The bits of long `k`, as a sequence of its own. -/
def part (t : Nat → Bool) (k : Nat) : Nat → Bool := fun j => t (k * 8 + j)

theorem shows_double {v : Reg w} {t : Nat → Bool} {d : Nat}
    (h : Shows v fun i => window (part t (i / 8)) d (i % 8)) :
    Shows (Reg.xor v (lshl (8 * d) v)) fun i => window (part t (i / 8)) (d + d) (i % 8) := by
  refine (h.xor (shows_lshl h d)).congr fun i _ => ?_
  rw [← window_double]
  by_cases hd : d ≤ i % 8
  · have e1 : (i - d) / 8 = i / 8 := by omega
    have e2 : (i - d) % 8 = i % 8 - d := by omega
    simp only [e1, e2]
  · simp [hd]

theorem parity_part (t : Nat → Bool) (k r : Nat) : parity t (k * 8 + r) =
    ((decide (0 < k) && parity t (k * 8 - 1)) ^^ parity (part t k) r) := by
  induction r with
  | zero =>
    cases k with
    | zero => simp [parity, part]
    | succ k =>
      have e : (k + 1) * 8 = ((k + 1) * 8 - 1) + 1 := by omega
      have step : parity t ((k + 1) * 8) =
          (parity t ((k + 1) * 8 - 1) ^^ t ((k + 1) * 8)) := by
        rw [e, parity]; rfl
      simp [parity, part, step]
  | succ r ih => rw [← Nat.add_assoc, parity, ih, parity, Bool.xor_assoc]; rfl

/-- The parity up to a byte: that of all earlier longs, then within its own. -/
theorem parity_split (t : Nat → Bool) (k r : Nat) :
    parity t (k * 8 + r) = ((decide (0 < k) &&
      parity (fun k => parity (part t k) 7) (k - 1)) ^^ parity (part t k) r) := by
  rw [parity_part]
  congr 1
  clear r
  induction k with
  | zero => simp
  | succ k ih =>
    have e : (k + 1) * 8 - 1 = k * 8 + 7 := by omega
    simp only [Nat.zero_lt_succ, decide_true, Bool.true_and, Nat.add_sub_cancel]
    rw [e, parity_part, ih]
    cases k with
    | zero => simp [parity]
    | succ k => simp [parity]

/-- A register whose longs are each all ones or zero. -/
def ShowsLongs (v : Reg w) (t : Nat → Bool) : Prop := Shows v fun i => t (i / 8)

theorem shows_rotate (h8 : w % 8 = 0) {v : Reg w} {t : Nat → Bool} (h : ShowsLongs v t) (s : Nat)
    (hs : s ≤ w / 8) :
    ShowsLongs (rotateFrom s v) fun k => decide (s ≤ k) && t (k - s) := by
  intro i hi
  refine lane_ofLongs _ i hi (fun i => decide (s ≤ i / 8) && t (i / 8 - s)) fun b hb => ?_
  by_cases hk : s ≤ i / 8
  · have e : (i / 8 + (w / 8 - s)) % (w / 8) = i / 8 - s := by
      have : i / 8 + (w / 8 - s) = (i / 8 - s) + w / 8 := by omega
      rw [this, Nat.add_mod_right, Nat.mod_eq_of_lt (by omega)]
    have b1 : (i % 8 * 8 + b) / 8 = i % 8 := by omega
    rw [e, h.bit (by omega), b1]
    have : ((i / 8 - s) * 8 + i % 8) / 8 = i / 8 - s := by omega
    simp only [this, hk]; simp
  · simp [hk]

theorem shows_carry (h8 : w % 8 = 0) {v : Reg w} {t : Nat → Bool} {s : Nat}
    (hs : s ≤ w / 8) (h : ShowsLongs v fun k => decide (0 < k) && window t s (k - 1)) :
    ShowsLongs (Reg.xor v (rotateFrom s v))
      fun k => decide (0 < k) && window t (s + s) (k - 1) := by
  refine (Shows.xor h (shows_rotate h8 h s hs)).congr fun i _ => ?_
  simp only
  generalize i / 8 = k
  rw [← window_double]
  by_cases h1 : 0 < k
  · by_cases h2 : s ≤ k - 1
    · have a : s ≤ k := by omega
      have b : 0 < k - s := by omega
      have c : k - s - 1 = k - 1 - s := by omega
      simp [h1, h2, a, b, c]
    · by_cases a : s ≤ k
      · have b : ¬ 0 < k - s := by omega
        simp [h1, h2, b]
      · simp [h1, h2, a]
  · have : k = 0 := by omega
    subst this; simp

/-- The vector `v` of `suppressQuoted`, after the carry is applied. -/
theorem shows_prefix (hw : Width w) (t : Nat → Bool) (v : Reg w) (h : Shows v t) :
    let v := Reg.xor v (lshl 8 v)
    let v := Reg.xor v (lshl 16 v)
    let v := Reg.xor v (lshl 32 v)
    let carry := rotateFrom 1 (ashr63 v)
    let carry := if 2 < w / 8 then
        let carry := Reg.xor carry (rotateFrom 1 carry)
        Reg.xor carry (rotateFrom 2 carry)
      else carry
    let carry := if 4 < w / 8 then Reg.xor carry (rotateFrom 4 carry) else carry
    Shows (Reg.xor v carry) (parity t) := by
  intro v1 v2 v3 c0 c2 c4
  have h8 : w % 8 = 0 := by rcases hw with h | h | h <;> omega
  have h0 : 0 < w := by have := hw.bounds; omega
  have s0 : Shows v fun i => window (part t (i / 8)) 1 (i % 8) := by
    refine h.congr fun i _ => ?_
    have : i / 8 * 8 + i % 8 = i := by omega
    simp [window, part, this]
  have s3 : Shows v3 fun i => parity (part t (i / 8)) (i % 8) :=
    (shows_double (d := 4) (shows_double (d := 2) (shows_double (d := 1) s0))).congr fun i _ =>
      window_eq_parity _ _ _ (by omega)
  generalize hT : (fun k => parity (part t k) 7) = T
  have a : ShowsLongs (ashr63 v3) T := by
    intro i hi
    refine lane_ofLongs _ i hi (fun i => T (i / 8)) fun b _ => ?_
    rw [s3.bit (by omega), ← hT]
    have e1 : (i / 8 * 8 + 63 / 8) / 8 = i / 8 := by omega
    have e2 : (i / 8 * 8 + 63 / 8) % 8 = 7 := by omega
    simp only [e1, e2]
  have b0 : ShowsLongs c0 fun k => decide (0 < k) && window T 1 (k - 1) :=
    Shows.congr (shows_rotate h8 a 1 (by omega)) fun i _ => by
      simp only [window]
      by_cases h : 1 ≤ i / 8
      · have : 0 < i / 8 := h
        simp [h, this]
      · have : ¬ 0 < i / 8 := h
        simp [h, this]
  have final : ShowsLongs c4 fun k => decide (0 < k) && parity T (k - 1) := by
    rcases hw with rfl | rfl | rfl
    · refine Shows.congr b0 fun i hi => ?_
      simp only
      by_cases h : 0 < i / 8
      · rw [window_eq_parity T 1 _ (by omega)]
      · simp [h]
    · have := shows_carry h8 (s := 2) (by omega) (shows_carry h8 (s := 1) (by omega) b0)
      refine Shows.congr this fun i hi => ?_
      simp only
      by_cases h : 0 < i / 8
      · rw [window_eq_parity T _ _ (by omega)]
      · simp [h]
    · have := shows_carry h8 (s := 4) (by omega)
        (shows_carry h8 (s := 2) (by omega) (shows_carry h8 (s := 1) (by omega) b0))
      refine Shows.congr this fun i hi => ?_
      simp only
      by_cases h : 0 < i / 8
      · rw [window_eq_parity T _ _ (by omega)]
      · simp [h]
  refine (Shows.xor s3 final).congr fun i _ => ?_
  have e : i = i / 8 * 8 + i % 8 := by omega
  conv => rhs; rw [e]
  rw [parity_split, hT, Bool.xor_comm]

def lanes (v : Reg w) : List Byte := (List.range w).map v.lane

theorem lanes_getD (v : Reg w) (i : Nat) (h : i < w) : (lanes v).getD i 0 = v.lane i := by
  simp [lanes, List.getD, h]

theorem suppressQuoted_spec (hw : Width w) (q : Byte) (work : Reg w) (inside : Bool) :
    (lanes (suppressQuoted q work inside).1, (suppressQuoted q work inside).2) =
      quoteScan (some q) inside (lanes work) := by
  have h0 := hw.bounds
  have v0 : Shows (Reg.of fun i => ofBool (work.lane i == q) : Reg w) fun i => work.lane i == q :=
    fun i hi => Reg.lane_of _ hi
  have pre := shows_prefix hw _ _ v0
  have par : ∀ i < w, parity (fun i => work.lane i == q) i =
      parity (fun j => (lanes work).getD j 0 == q) i := fun i hi =>
    parity_congr i fun j hj => by rw [lanes_getD _ _ (by omega)]
  have len : (lanes work).length = w := by simp [lanes]
  refine Prod.ext ?_ ?_
  · apply List.ext_getElem
    · rw [quoteScan_length]; simp [lanes]
    · intro i h1 h2
      have hi : i < w := by simpa [lanes] using h1
      rw [quoteScan_getElem q inside _ i (by rw [len]; exact hi)]
      simp only [lanes, List.getElem_map, List.getElem_range]
      unfold suppressQuoted
      simp only
      rw [lane_orMasked _ _ _ i hi, lane_splat _ i hi, Reg.xor, Reg.lane_of _ hi,
        lane_splat _ i hi, pre i hi, ofBool_xor, par i hi]
      simp only [lanes]
      have z : ∀ b : Bool, (ofBool b == 0) = !b := by intro b; cases b <;> decide
      simp only [z, Bool.or_comm, Bool.xor_comm inside]
      split <;> simp
  · rw [quoteScan_state q inside _ (by rw [len]; omega), len]
    unfold suppressQuoted
    simp only
    have h8 : w % 8 = 0 := by rcases hw with h | h | h <;> omega
    rw [pre.bit (by omega)]
    have e : (w / 8 - 1) * 8 + 63 / 8 = w - 1 := by omega
    rw [e, par _ (by omega)]

/-! ## The loop -/

theorem pack_spec (v : Reg w) : Packs w v.lane (pack v) := by
  intro k _ mask base i hi
  have lt := picked_lt mask i
  have all : i / (w / 8) * (w / 8) + i % (w / 8) = i := by
    rw [Nat.mul_comm]; exact Nat.div_add_mod i _
  simp only [pack, selectFrom, all]
  rw [Reg.lane_of _ hi, Reg.lane_of _ hi, packTable_toNat, Nat.mod_eq_of_lt lt, Reg.lane_of _ lt]

theorem emit_correct (hw : Width w) (v : Reg w) (base : Nat) :
    emit v base = emitLanes base (lanes v) := by
  have bd := hw.bounds
  have h8 : w % 8 = 0 := by rcases hw with h | h | h <;> omega
  have any : (List.range w).any (fun i => v.lane i != 0) = true ↔ ∃ i < w, v.lane i ≠ 0 := by simp
  unfold emit lanes
  simp only
  split
  · exact emitCompressed_correct h8 (by omega) v any (fun _ _ => rfl) (by decide) base
  · refine emitPacked_correct h8 (pack_spec v) any (fun i hi => ?_) base
    rw [getLsbD_ofBits]
    simp [hi, show i < 64 by omega]

/-- What a chunk returns: its lanes, filtered and emitted. -/
theorem chunk_eq {p : Plan} (hw : Width w) (c : Ready p w) (mem : List Byte)
    (off base valid : Nat) (inside : Bool) (h : off + (w + p.look) ≤ mem.length) :
    let l := (List.range w).map fun i =>
      if i < valid then p.eval (fun r => mem.getD (off + i + r) 0) else 0
    chunk (w := w) p mem off base valid inside h =
      (emitLanes base (quoteScan p.quote inside l).1, (quoteScan p.quote inside l).2) := by
  intro l
  unfold chunk
  simp only
  generalize hwork : (if valid < w then clearFrom valid
    (ranges p (Reg.load mem off (by omega)) (detect p mem off h)) else
    ranges p (Reg.load mem off (by omega)) (detect p mem off h) : Reg w) = work
  have hl : lanes work = l := by
    apply List.map_congr_left
    intro i hi
    have hi := List.mem_range.mp hi
    rw [← hwork]
    split
    · rw [clearFrom, Reg.lane_of _ hi, lane_chars hw c mem off h i hi]
    · rw [if_pos (by omega), lane_chars hw c mem off h i hi]
  cases hq : p.quote with
  | none =>
    simp only
    rw [quoteScan_none, emit_correct hw, hl]
  | some q =>
    simp only
    have s := suppressQuoted_spec hw q work inside
    rw [hl] at s
    rw [← s, emit_correct hw]

theorem getD_padded (p : Plan) (rest : List Byte) (j : Nat) (hj : j < w + p.look) :
    (padded w p rest).getD j 0 = rest.getD j 0 := by
  unfold padded List.getD
  simp only
  by_cases h : j < (rest.take (w + p.look)).length
  · rw [List.getElem?_append_left h, List.getElem?_take_of_lt hj]
  · rw [List.getElem?_append_right (by omega), List.getElem?_replicate]
    have : rest.length ≤ j := by simp at h; omega
    rw [List.getElem?_eq_none this]
    split <;> rfl

theorem tail_correct {p : Plan} (hw : Width w) (c : Ready p w) (data : List Byte) (off : Nat)
    (inside : Bool) : tail p hw c.rounds data off inside =
      emitLanes off (quoteScan p.quote inside ((p.lanesOf data).drop off)).1 := by
  have bd := hw.bounds
  induction hn : data.length - off using Nat.strongRecOn generalizing off inside with
  | ind n ih =>
    rw [tail]
    split
    · next h =>
      simp only
      rw [chunk_eq hw c]
      simp only
      generalize hv : min (data.length - off) w = valid
      have key : ((List.range w).map fun i => if i < valid then p.eval (fun r =>
          (padded w p (data.drop off)).getD (0 + i + r) 0) else 0) =
          ((p.lanesOf data).drop off).take valid ++ List.replicate (w - valid) 0 := by
        apply List.ext_getElem
        · simp [Plan.lanesOf]; omega
        · intro i h1 h2
          have hi : i < w := by simpa using h1
          simp only [List.getElem_map, List.getElem_range]
          by_cases hc : i < valid
          · rw [if_pos hc, List.getElem_append_left (by simp [Plan.lanesOf]; omega)]
            simp only [List.getElem_take, List.getElem_drop, Plan.lanesOf, List.getElem_map,
              List.getElem_range]
            refine Plan.eval_congr c.toChecked fun r hr => ?_
            rw [getD_padded _ _ _ (by omega)]
            simp [List.getD, Nat.add_assoc]
          · rw [if_neg hc, List.getElem_append_right (by simp [Plan.lanesOf]; omega)]
            simp
      rw [key, quoteScan_append, quoteScan_zeroes _ c.quote]
      simp only
      rw [ih _ (by omega) (off + valid) _ rfl, emitLanes_append, emitLanes_zeroes, List.append_nil]
      conv => rhs; rw [← List.take_append_drop valid ((p.lanesOf data).drop off)]
      rw [quoteScan_append, emitLanes_append, quoteScan_length, List.drop_drop]
      congr 2
      simp [Plan.lanesOf]; omega
    · next h =>
      rw [List.drop_eq_nil_of_le (by simp [Plan.lanesOf]; omega)]; rfl

theorem scan_correct {p : Plan} (hw : Width w) (c : Ready p w) (data : List Byte) (off : Nat)
    (inside : Bool) : scan p hw c.rounds data off inside =
      emitLanes off (quoteScan p.quote inside ((p.lanesOf data).drop off)).1 := by
  have bd := hw.bounds
  induction hn : data.length - off using Nat.strongRecOn generalizing off inside with
  | ind n ih =>
    rw [scan]
    split
    · next h =>
      simp only
      rw [chunk_eq hw c]
      simp only
      have key : ((List.range w).map fun i => if i < w then p.eval (fun r =>
          data.getD (off + i + r) 0) else 0) = ((p.lanesOf data).drop off).take w := by
        apply List.ext_getElem
        · simp [Plan.lanesOf]; omega
        · intro i h1 h2
          have hi : i < w := by simpa using h1
          simp [Plan.lanesOf, hi]
      rw [key, ih _ (by omega) (off + w) _ rfl]
      conv => rhs; rw [← List.take_append_drop w ((p.lanesOf data).drop off)]
      rw [quoteScan_append, emitLanes_append, quoteScan_length, List.drop_drop]
      congr 2
      simp [Plan.lanesOf]; omega
    · exact tail_correct hw c data off inside

theorem Engine.ready {targets : List Target} (v : Valid targets) (e : Engine w targets) :
    Ready e.plan w where
  toChecked := e.checked v
  rounds := by rw [e.rounds]; exact (needs_inv v).rounds_le
  later := by
    intro g hg
    obtain ⟨j, hj, ch, hm, hgate⟩ := (needs_inv v).gates g (e.chars ▸ hg)
    have hl := hgate.2.1
    have ne : ch.utf8Size ≠ 1 := by simpa [isAscii] using (Target.single_multi hm).2
    have pos := ch.utf8Size_pos
    rw [utf8_length] at hl
    simp at hl; omega

/-- With or without the quote filter, the JVM scan filters the reference result
in one sequential pass. -/
theorem find_eq_filtered (hw : Width w) {targets : List Target} (v : Valid targets)
    (e : Engine w targets) (data : List Byte) :
    find e.plan hw (Engine.ready v e).rounds data = emitLanes 0 (quoteScan e.plan.quote false
      ((List.range data.length).map (storedAt targets data))).1 := by
  have := scan_correct hw (Engine.ready v e) data 0 false
  rw [find, this, List.drop_zero]
  have : e.plan.lanesOf data = (List.range data.length).map (storedAt targets data) :=
    List.map_congr_left fun i hi => eval_eq v e data i (List.mem_range.mp hi)
  rw [this]

end Findchars.Java
