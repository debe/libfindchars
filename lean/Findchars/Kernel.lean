import Findchars.Tables

/-!
# The scan loop

Models `rust/findchars/src/kernel/mod.rs`, function by function, over any
instruction set that satisfies `Isa.Lawful`. A load takes a proof that it stays
inside its buffer, so the loop could not be stated if it read out of bounds.
-/

namespace Findchars

/-- The vector operations of the `Simd` trait. `V` holds `W` bytes, `M` one
truth value per lane. -/
structure Isa where
  W : Nat
  V : Type
  M : Type
  lane : V → Nat → Byte
  truth : M → Nat → Bool
  load : (mem : List Byte) → (off : Nat) → off + W ≤ mem.length → V
  splat : Byte → V
  or : V → V → V
  lookup : V → Group → V
  eq : V → V → M
  within : V → V → V → M
  ascii : V → M
  both : M → M → M
  either : M → M → M
  not : M → M
  keep : M → V → V
  all : M → Bool
  any : M → Bool
  last : M → Bool
  prefixXor : M → M
  emit : V → Nat → List (Nat × Byte)

/-- The non-zero lanes with their offsets; lane 0 is at `base`. -/
def emitLanes (base : Nat) : List Byte → List (Nat × Byte)
  | [] => []
  | b :: l => if b = 0 then emitLanes (base + 1) l else (base, b) :: emitLanes (base + 1) l

/-- `t 0 ^ … ^ t i`. -/
def parity (t : Nat → Bool) : Nat → Bool
  | 0 => t 0
  | i + 1 => parity t i ^^ t (i + 1)

def Isa.lanes (S : Isa) (v : S.V) : List Byte := (List.range S.W).map (S.lane v)

/-- What the loop needs to know about an instruction set. -/
structure Isa.Lawful (S : Isa) : Prop where
  pos : 0 < S.W
  le : S.W ≤ 64
  load : ∀ mem off h, ∀ i < S.W, S.lane (S.load mem off h) i = mem.getD (off + i) 0
  splat : ∀ b, ∀ i < S.W, S.lane (S.splat b) i = b
  or : ∀ a b, ∀ i < S.W, S.lane (S.or a b) i = S.lane a i ||| S.lane b i
  lookup : ∀ v g, g.check S.W = true → ∀ i < S.W, S.lane (S.lookup v g) i = g.wanted (S.lane v i)
  eq : ∀ a b, ∀ i < S.W, S.truth (S.eq a b) i = (S.lane a i == S.lane b i)
  within : ∀ v lo hi, ∀ i < S.W, S.truth (S.within v lo hi) i =
    (decide (S.lane lo i ≤ S.lane v i) && decide (S.lane v i ≤ S.lane hi i))
  ascii : ∀ v, ∀ i < S.W, S.truth (S.ascii v) i = decide (S.lane v i < 128)
  both : ∀ a b, ∀ i < S.W, S.truth (S.both a b) i = (S.truth a i && S.truth b i)
  either : ∀ a b, ∀ i < S.W, S.truth (S.either a b) i = (S.truth a i || S.truth b i)
  not : ∀ a, ∀ i < S.W, S.truth (S.not a) i = !S.truth a i
  keep : ∀ m v, ∀ i < S.W, S.lane (S.keep m v) i = if S.truth m i then S.lane v i else 0
  all : ∀ m, S.all m = true ↔ ∀ i < S.W, S.truth m i = true
  any : ∀ m, S.any m = true ↔ ∃ i < S.W, S.truth m i = true
  last : ∀ m, S.last m = S.truth m (S.W - 1)
  prefixXor : ∀ m, ∀ i < S.W, S.truth (S.prefixXor m) i = parity (S.truth m) i
  emit : ∀ v base, S.emit v base = emitLanes base (S.lanes v)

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

section Loop
variable (S : Isa)

def round (groups : List Group) (input : S.V) : S.V :=
  match groups with
  | [] => S.splat 0
  | g :: gs => gs.foldl (fun found g => S.or found (S.lookup input g)) (S.lookup input g)

def gate (rounds : Nat → S.V) (c : CharGate) : S.M :=
  (c.rest.zipIdx 1).foldl (fun m (v, r) => S.both m (S.eq (rounds r) (S.splat v)))
    (S.eq (rounds 0) (S.splat c.lead))

def chunk (p : Plan) (mem : List Byte) (off : Nat) (h : off + (S.W + p.look) ≤ mem.length) : S.V :=
  let input := S.load mem off (by omega)
  let first := round S (p.rounds.headD []) input
  let found :=
    if p.chars.isEmpty then first
    else
      let ascii := S.ascii input
      if S.all ascii then first
      else
        let rounds := fun r =>
          if hr : 0 < r ∧ r < p.rounds.length then
            round S (p.rounds[r]'hr.2) (S.load mem (off + r) (by unfold Plan.look at h; omega))
          else first
        p.chars.foldl (fun found c => S.or found (S.keep (gate S rounds c) (S.splat c.stored)))
          (S.keep ascii first)
  p.ranges.foldl (fun found r =>
    S.or found (S.keep (S.within input (S.splat r.lo) (S.splat r.hi)) (S.splat r.stored))) found

def filter (quote : Option Byte) (found : S.V) (inside : Bool) : S.V × Bool :=
  match quote with
  | none => (found, inside)
  | some q =>
    let quotes := S.eq found (S.splat q)
    if !inside && !S.any quotes then (found, inside)
    else
      let region := S.prefixXor quotes
      let region := if inside then S.not region else region
      (S.keep (S.either quotes (S.not region)) found, S.last region)

/-- `VALID[64 - n..]` starts with `n` bytes of 0xFF, then zeroes. -/
def validMask : List Byte := List.replicate 64 0xFF ++ List.replicate 64 0

/-- The zero-padded copy of the last bytes. -/
def padded (p : Plan) (rest : List Byte) : List Byte :=
  let copied := rest.take (S.W + p.look)
  copied ++ List.replicate (68 - copied.length) 0

/-- What an instruction set and a plan must satisfy for the buffers to be large enough. -/
structure Fits (p : Plan) : Prop where
  pos : 0 < S.W
  le : S.W ≤ 64
  rounds : p.rounds.length ≤ 4

theorem padded_length {S : Isa} {p : Plan} (f : Fits S p) (rest : List Byte) :
    (padded S p rest).length = 68 := by
  have := f.le; have := f.rounds
  simp [padded, Plan.look]; omega

/-- The second loop: chunks that would read past the end. -/
def tail (p : Plan) (f : Fits S p) (data : List Byte) (off : Nat) (inside : Bool) :
    List (Nat × Byte) :=
  if h : off < data.length then
    let rest := data.drop off
    let valid := min rest.length S.W
    let found := chunk S p (padded S p rest) 0 (by
      have := padded_length f rest; have := f.le; have := f.rounds
      unfold Plan.look; omega)
    let mask := S.load validMask (64 - valid) (by
      have := f.le; simp [validMask]; omega)
    let found := S.keep (S.eq mask (S.splat 0xFF)) found
    let (found, inside) := filter S p.quote found inside
    S.emit found off ++ tail p f data (off + valid) inside
  else []
termination_by data.length - off
decreasing_by
  have := f.pos
  simp only [List.length_drop]; omega

/-- The first loop: whole chunks, read in place. -/
def scan (p : Plan) (f : Fits S p) (data : List Byte) (off : Nat) (inside : Bool) :
    List (Nat × Byte) :=
  if h : off + (S.W + p.look) ≤ data.length then
    let (found, inside) := filter S p.quote (chunk S p data off h) inside
    S.emit found off ++ scan p f data (off + S.W) inside
  else tail S p f data off inside
termination_by data.length - off
decreasing_by have := f.pos; omega

/-- `Engine::find`: offsets with stored identities. -/
def find (p : Plan) (f : Fits S p) (data : List Byte) : List (Nat × Byte) :=
  scan S p f data 0 false

end Loop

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

/-- The quote filter as a sequential scan: `inside` flips at each quote; quotes
stay, other matches inside a region are dropped. -/
def quoteScan (quote : Option Byte) (inside : Bool) : List Byte → List Byte × Bool
  | [] => ([], inside)
  | b :: l =>
    match quote with
    | none => (b :: l, inside)
    | some q =>
      let inside' := inside ^^ (b == q)
      let r := quoteScan quote inside' l
      ((if b == q || !inside' then b else 0) :: r.1, r.2)

/-- A plan whose tables passed the check, and whose characters never match at an
ASCII byte. -/
structure Plan.Checked (p : Plan) (w : Nat) : Prop where
  groups : ∀ gs ∈ p.rounds, ∀ g ∈ gs, g.check w = true
  chars : ∀ c ∈ p.chars, ∀ b : Byte, b < 128 → roundValue (p.rounds.headD []) b ≠ c.lead
  lengths : ∀ c ∈ p.chars, c.rest.length < p.rounds.length
  quote : p.quote ≠ some 0

section Proofs
variable {S : Isa} (L : S.Lawful)
include L

theorem lane_foldl_or {α : Type} (l : List α) (f : α → S.V) (g : α → Byte) (i : Nat)
    (hi : i < S.W) (h : ∀ a ∈ l, S.lane (f a) i = g a) (v : S.V) :
    S.lane (l.foldl (fun acc a => S.or acc (f a)) v) i =
      l.foldl (fun acc a => acc ||| g a) (S.lane v i) := by
  induction l generalizing v with
  | nil => rfl
  | cons a l ih =>
    simp only [List.foldl_cons]
    rw [ih (fun a ha => h a (List.mem_cons_of_mem _ ha)), L.or _ _ i hi, h a List.mem_cons_self]

theorem lane_round (groups : List Group) (hg : ∀ g ∈ groups, g.check S.W = true) (v : S.V)
    (i : Nat) (hi : i < S.W) : S.lane (round S groups v) i = roundValue groups (S.lane v i) := by
  cases groups with
  | nil => exact L.splat 0 i hi
  | cons g gs =>
    simp only [round, roundValue, List.foldl_cons]
    rw [lane_foldl_or L gs _ (fun g => g.wanted (S.lane v i)) i hi
      (fun g h => L.lookup v g (hg g (List.mem_cons_of_mem _ h)) i hi),
      L.lookup v g (hg g List.mem_cons_self) i hi]
    simp

theorem truth_foldl_both (l : List (Byte × Nat)) (rounds : Nat → S.V) (i : Nat) (hi : i < S.W)
    (m : S.M) :
    S.truth (l.foldl (fun m (v, r) => S.both m (S.eq (rounds r) (S.splat v))) m) i =
      (S.truth m i && l.all fun (v, r) => S.lane (rounds r) i == v) := by
  induction l generalizing m with
  | nil => simp
  | cons a l ih =>
    simp only [List.foldl_cons, List.all_cons]
    rw [ih, L.both _ _ i hi, L.eq _ _ i hi, L.splat _ i hi, Bool.and_assoc]

theorem lane_keep_splat (m : S.M) (b : Byte) (i : Nat) (hi : i < S.W) :
    S.lane (S.keep m (S.splat b)) i = if S.truth m i then b else 0 := by
  rw [L.keep _ _ i hi, L.splat _ i hi]

theorem truth_gate (rounds : Nat → S.V) (c : CharGate) (i : Nat) (hi : i < S.W) :
    S.truth (gate S rounds c) i = ((S.lane (rounds 0) i == c.lead) &&
      (c.rest.zipIdx 1).all fun x => S.lane (rounds x.2) i == x.1) := by
  unfold gate
  rw [truth_foldl_both L _ _ i hi, L.eq _ _ i hi, L.splat _ i hi]

/-- Each lane of a chunk depends on its own bytes only. -/
theorem lane_chunk {p : Plan} (c : p.Checked S.W) (mem : List Byte) (off : Nat)
    (h : off + (S.W + p.look) ≤ mem.length) (i : Nat) (hi : i < S.W) :
    S.lane (chunk S p mem off h) i = p.eval (fun r => mem.getD (off + i + r) 0) := by
  have hhead : ∀ g ∈ p.rounds.headD [], g.check S.W = true := by
    intro g hg
    cases hr : p.rounds with
    | nil => simp [hr] at hg
    | cons a l => exact c.groups a (by simp [hr]) g (by simpa [hr] using hg)
  unfold chunk Plan.eval
  simp only
  rw [lane_foldl_or L _ _ (fun r => if decide (r.lo ≤ mem.getD (off + i) 0) &&
      decide (mem.getD (off + i) 0 ≤ r.hi) then r.stored else 0) i hi]
  · congr 1
    split
    · rw [lane_round L _ hhead _ i hi, L.load _ _ _ i hi]; rfl
    · split
      · next hall =>
        have hascii := (L.all _).mp hall i hi
        rw [L.ascii _ i hi, L.load _ _ _ i hi, decide_eq_true_eq] at hascii
        rw [lane_round L _ hhead _ i hi, L.load _ _ _ i hi]
        simp only [Nat.add_zero, hascii, if_true]
        have : ∀ (l : List CharGate) (v : Byte), (∀ c ∈ l, c ∈ p.chars) →
            l.foldl (fun found c => found |||
              if gateHolds p (fun r => mem.getD (off + i + r) 0) c then c.stored else 0) v = v := by
          intro l
          induction l with
          | nil => intros; rfl
          | cons a l ih =>
            intro v hl
            have hno : gateHolds p (fun r => mem.getD (off + i + r) 0) a = false := by
              have := c.chars a (hl a List.mem_cons_self) _ hascii
              simp only [gateHolds, Nat.add_zero, Bool.and_eq_false_iff]
              left; simpa using this
            simp only [List.foldl_cons, hno]
            simpa using ih v fun c hc => hl c (List.mem_cons_of_mem _ hc)
        exact (this _ _ fun _ h => h).symm
      · rw [lane_foldl_or L _ _ (fun c =>
            if gateHolds p (fun r => mem.getD (off + i + r) 0) c then c.stored else 0) i hi]
        · congr 1
          rw [L.keep _ _ i hi, L.ascii _ i hi, L.load _ _ _ i hi, lane_round L _ hhead _ i hi,
            L.load _ _ _ i hi]
          simp
        · intro g hg
          rw [lane_keep_splat L _ _ i hi, truth_gate L _ _ i hi]
          congr 1
          unfold gateHolds
          simp only [Nat.lt_irrefl, false_and, dite_false]
          rw [lane_round L _ hhead _ i hi, L.load _ _ _ i hi]
          simp only [Nat.add_zero]
          congr 2
          rw [Bool.eq_iff_iff, List.all_eq_true, List.all_eq_true]
          have key : ∀ x ∈ g.rest.zipIdx 1, 0 < x.2 ∧ x.2 < p.rounds.length := by
            intro x hx
            have := List.mem_zipIdx hx
            have := c.lengths g hg
            omega
          have each : ∀ x ∈ g.rest.zipIdx 1, ∀ hr : 0 < x.2 ∧ x.2 < p.rounds.length,
              S.lane (round S (p.rounds[x.2]'hr.2) (S.load mem (off + x.2)
                (by unfold Plan.look at h; omega))) i =
              roundValue (p.rounds.getD x.2 []) (mem.getD (off + i + x.2) 0) := by
            intro x hx hr
            rw [lane_round L _ (c.groups _ (List.getElem_mem _)) _ i hi, L.load _ _ _ i hi]
            have e : p.rounds.getD x.2 [] = p.rounds[x.2]'hr.2 := by simp [List.getD, hr.2]
            rw [e]
            congr 2; omega
          constructor
          · intro H x hx
            have := H x hx
            simp only [key x hx, and_self, dite_true] at this
            rwa [each x hx (key x hx)] at this
          · intro H x hx
            simp only [key x hx, and_self, dite_true]
            rw [each x hx (key x hx)]
            exact H x hx
  · intro r _
    rw [lane_keep_splat L _ _ i hi, L.within _ _ _ i hi, L.splat _ i hi, L.splat _ i hi,
      L.load _ _ _ i hi]

end Proofs

end Findchars
