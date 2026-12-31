import Findchars.Bits

/-!
# The Rust scan loop

Models `rust/findchars/src/kernel/mod.rs`, function by function, over any
instruction set that satisfies `Isa.Lawful`. A load takes a proof that it stays
inside its buffer, so the loop could not be stated if it read out of bounds.
The result does not depend on where chunks begin: it equals one sequential pass.
-/

namespace Findchars.Rust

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

section
variable {S : Isa} (L : S.Lawful)

theorem lanes_length (v : S.V) : (S.lanes v).length = S.W := by simp [Isa.lanes]

theorem lanes_getElem (v : S.V) (i : Nat) (h : i < (S.lanes v).length) :
    (S.lanes v)[i] = S.lane v i := by simp [Isa.lanes]

theorem lanes_getD (v : S.V) (i : Nat) (h : i < S.W) : (S.lanes v).getD i 0 = S.lane v i := by
  simp [Isa.lanes, List.getD, h]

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

theorem emitBits_correct (per : Nat) (S : Isa) (hp : S.W * per ≤ 64) (h0 : 0 < per) (v : S.V)
    (base : Nat) (bits : BitVec 64)
    (h : ∀ j < 64, bits.getLsbD j =
      (decide (j < S.W * per) && (decide (j % per = 0) && S.lane v (j / per) != 0))) :
    emitBits per (S.lane v) base bits = emitLanes base (S.lanes v) :=
  emitBits_lanes per S.W hp h0 (S.lane v) base bits h

end Findchars.Rust
