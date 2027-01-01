import Findchars.Engine

/-!
# Any pushdown automaton, over the matches

Rules for states, a stack and targets. `walk` says what they mean, one byte at a
time. Rust and Java instead compile the rules into one table and run over the
matches only, with the old tops of the stack in an array; `run_eq_walk` proves
that both give the same. `vpa_correct` proves that the rules can express every
visibly pushdown automaton.
-/

namespace Findchars.Pushdown

/-! ## Rules -/

inductive On where
  | target (t : Nat)
  /-- Everything without a rule of its own. -/
  | otherwise
  /-- Bytes that are no target. -/
  | plain
deriving DecidableEq

/-- Condition on the stack. -/
inductive When where
  | always
  | empty
  /-- This symbol is on top; the rule pops it. -/
  | top (symbol : Nat)
deriving DecidableEq

structure Rule where
  state : Nat
  on : On
  to : Nat
  when : When := .always
  push : Option Nat := none
  keep : Bool := true
deriving DecidableEq

/-- States, symbols and targets are numbers below these bounds. -/
structure Automaton where
  states : Nat
  symbols : Nat
  targets : Nat
  start : Nat := 0
  rules : List Rule

/-- What the builder guarantees: names become numbers in range, and only rules for
a target use the stack. -/
structure Automaton.Valid (a : Automaton) : Prop where
  start : a.start < a.states
  state : ∀ r ∈ a.rules, r.state < a.states
  to : ∀ r ∈ a.rules, r.to < a.states
  push : ∀ r ∈ a.rules, ∀ g, r.push = some g → g < a.symbols
  stack : ∀ r ∈ a.rules, (∀ t, r.on ≠ .target t) → r.when = .always ∧ r.push = none

inductive Action where
  | stay
  | push (symbol : Nat)
  | pop
  | reject
deriving DecidableEq

structure Move where
  to : Nat
  action : Action
  keep : Bool

def Rule.matches (r : Rule) (state : Nat) (on : On) (when : When) : Bool :=
  r.state == state && r.on == on && r.when == when

/-- The rule that applies: one for this target and this top of the stack, else
one for this target, else the one for everything else. `on` is `none` at a byte
that is no target. -/
def Automaton.select (a : Automaton) (state : Nat) (top : Option Nat) (on : Option Nat) :
    Option Rule :=
  match on with
  | none => (a.rules.find? (·.matches state .plain .always)).or
      (a.rules.find? (·.matches state .otherwise .always))
  | some t => ((a.rules.find? (·.matches state (.target t)
      (match top with | none => .empty | some g => .top g))).or
      (a.rules.find? (·.matches state (.target t) .always))).or
      (a.rules.find? (·.matches state .otherwise .always))

/-- Without a rule, a target is rejected and any other byte changes nothing. -/
def Automaton.move (a : Automaton) (state : Nat) (top on : Option Nat) : Move :=
  match a.select state top on with
  | none => ⟨state, if on.isNone then .stay else .reject, true⟩
  | some r => ⟨r.to, match r.push, r.when with
      | some g, _ => .push g
      | none, .top _ => .pop
      | none, _ => .stay, r.keep⟩

/-! ## What they mean -/

inductive Ending where
  /-- The whole input was read: the last state, and the height of the stack. -/
  | finished (state depth : Nat)
  /-- No rule for the match at this offset. -/
  | unexpected (position : Nat)
  /-- A push beyond `maxDepth` at this offset. -/
  | tooDeep (position : Nat)
deriving DecidableEq

def maxDepth : Nat := 1024

/-- One step per byte, from offset `position` on. An element is the target that
matches there, if any. Yields the matches that stay, and how it ended. -/
def walk (a : Automaton) (state : Nat) (stack : List Nat) (position : Nat) :
    List (Option Nat) → List (Nat × Nat) × Ending
  | [] => ([], .finished state stack.length)
  | on :: rest =>
    let m := a.move state stack.head? on
    let go (stack : List Nat) :=
      let r := walk a m.to stack (position + 1) rest
      ((on.filter fun _ => m.keep).toList.map (position, ·) ++ r.1, r.2)
    match m.action with
    | .stay => go stack
    | .push g => if stack.length = maxDepth then ([], .tooDeep position) else go (g :: stack)
    | .pop => go stack.tail
    | .reject => ([], .unexpected position)

/-! ## The table -/

inductive Code where | stay | push | pop

inductive Verdict where | discard | keep | reject
deriving DecidableEq

/-- `row` is the index of the next row's first entry, `below` the top of the
entry's own row, as the distance from the first row of its state. -/
structure Entry where
  row : Nat
  below : Nat
  code : Code
  verdict : Verdict

/-- 0 stands for none. -/
def number : Option Nat → Nat
  | none => 0
  | some i => i + 1

def unnumber : Nat → Option Nat
  | 0 => none
  | i + 1 => some i

theorem unnumber_number (o : Option Nat) : unnumber (number o) = o := by cases o <;> rfl

def Automaton.width (a : Automaton) : Nat := a.targets + 1
def Automaton.tops (a : Automaton) : Nat := a.symbols + 1

/-- The state after a byte that is no target. -/
def Automaton.plain1 (a : Automaton) (state : Nat) : Nat := (a.move state none none).to

/-- The entry at index `i`, as `compile` computes it. With `gap`, it includes what
a byte that is no target does before. -/
def Automaton.entry (a : Automaton) (gap : Bool) (i : Nat) : Entry :=
  let lane := i % a.width
  let top := i / a.width % a.tops
  let state := i / a.width / a.tops
  let state := if gap then a.plain1 state else state
  let below := top * a.width
  match a.select state (unnumber top) (unnumber lane) with
  | none => ⟨(state * a.tops + top) * a.width, below, .stay, if lane = 0 then .keep else .reject⟩
  | some r =>
    let verdict := if r.keep then .keep else .discard
    match r.push, r.when with
    | some g, _ => ⟨(r.to * a.tops + (g + 1)) * a.width, below, .push, verdict⟩
    | none, .top _ => ⟨(r.to * a.tops + 0) * a.width, below, .pop, verdict⟩
    | none, _ => ⟨(r.to * a.tops + top) * a.width, below, .stay, verdict⟩

def Automaton.size (a : Automaton) : Nat := a.states * a.tops * a.width

def Automaton.table (a : Automaton) (gap : Bool) : List Entry :=
  (List.range a.size).map (a.entry gap)

/-- Whether a second byte that is no target can change the state again. -/
def Automaton.chained (a : Automaton) : Bool :=
  (List.range a.states).any fun q => a.plain1 (a.plain1 q) != a.plain1 q

/-- An access out of bounds; the proof shows that there is none. -/
def outOfBounds : Entry := ⟨0, 0, .stay, .reject⟩

/-- The row after `count` bytes that are no target. -/
def skip (entries : List Entry) (row : Nat) : Nat → Nat
  | 0 => row
  | count + 1 =>
    let to := (entries.getD row outOfBounds).row
    if to = row then row else skip entries to count

/-- The loop over the matches. `saved` is the array of what was below the symbol
at each height, `next` the first byte not read yet. -/
def loop (a : Automaton) (table : Bool → List Entry) (len : Nat) (row : Nat) (saved : Nat → Nat)
    (depth next : Nat) : List (Nat × Byte) → List (Nat × Byte) × Ending
  | [] => ([], .finished (skip (table false) row (len - next) / a.width / a.tops) depth)
  | (position, lane) :: rest =>
    let plain := position - next
    let row := if a.chained && decide (1 < plain) then skip (table false) row (plain - 1) else row
    let entry := (table (plain != 0)).getD (row + lane.toNat) outOfBounds
    let row := match entry.code with
      | .pop => entry.row + saved depth
      | _ => entry.row
    let saved := fun i => if i = depth + 1 then entry.below else saved i
    let depth := match entry.code with
      | .stay => depth
      | .push => depth + 1
      | .pop => depth - 1
    if entry.verdict = .reject then ([], .unexpected position)
    else if maxDepth < depth then ([], .tooDeep position)
    else
      let r := loop a table len row saved depth (position + 1) rest
      ((if entry.verdict = .keep then [(position, lane)] else []) ++ r.1, r.2)

/-- `Table::run` and `AutomatonTable.run`. -/
def run (a : Automaton) (ms : List (Nat × Byte)) (len : Nat) : List (Nat × Byte) × Ending :=
  loop a a.table len ((a.start * a.tops + 0) * a.width) (fun _ => 0) 0 0 ms

/-! ## The table does what the rules say -/

/-- The row of a state and a top. -/
def Automaton.rowOf (a : Automaton) (state : Nat) (top : Option Nat) : Nat :=
  (state * a.tops + number top) * a.width

theorem div_mul_add {m r : Nat} (q : Nat) (h : r < m) : (q * m + r) / m = q := by
  rw [Nat.mul_comm, Nat.mul_add_div (by omega), Nat.div_eq_of_lt h, Nat.add_zero]

theorem mod_mul_add {m r : Nat} (q : Nat) (h : r < m) : (q * m + r) % m = r := by
  rw [Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt h]

def Automaton.TopOk (a : Automaton) (top : Option Nat) : Prop := number top < a.tops

section
variable {a : Automaton}

theorem index_lt {state lane : Nat} {top : Option Nat} (hs : state < a.states) (ht : a.TopOk top)
    (hl : lane < a.width) : a.rowOf state top + lane < a.size := by
  unfold Automaton.rowOf Automaton.size
  have h1 : state * a.tops + number top + 1 ≤ a.states * a.tops := by
    have := Nat.mul_le_mul_right a.tops (Nat.succ_le_of_lt hs)
    rw [Nat.succ_mul] at this
    have : number top < a.tops := ht
    omega
  have := Nat.mul_le_mul_right a.width h1
  rw [Nat.add_mul, Nat.one_mul] at this
  omega

theorem getD_table (gap : Bool) {state lane : Nat} {top : Option Nat} (hs : state < a.states)
    (ht : a.TopOk top) (hl : lane < a.width) : (a.table gap).getD (a.rowOf state top + lane)
      outOfBounds = a.entry gap (a.rowOf state top + lane) := by
  have := index_lt hs ht hl
  simp [Automaton.table, List.getD, this]

/-- The entry for a move. After a pop the saved top is still to be added. -/
def Automaton.entryOf (a : Automaton) (m : Move) (top : Option Nat) : Entry :=
  let verdict := if m.keep then .keep else .discard
  match m.action with
  | .stay => ⟨a.rowOf m.to top, number top * a.width, .stay, verdict⟩
  | .push g => ⟨a.rowOf m.to (some g), number top * a.width, .push, verdict⟩
  | .pop => ⟨a.rowOf m.to none, number top * a.width, .pop, verdict⟩
  | .reject => ⟨a.rowOf m.to top, number top * a.width, .stay, .reject⟩

theorem entry_rowOf (gap : Bool) {state lane : Nat} {top : Option Nat} (ht : a.TopOk top)
    (hl : lane < a.width) : a.entry gap (a.rowOf state top + lane) =
      a.entryOf (a.move (if gap then a.plain1 state else state) top (unnumber lane)) top := by
  have h1 : (a.rowOf state top + lane) % a.width = lane := mod_mul_add _ hl
  have h2 : (a.rowOf state top + lane) / a.width = state * a.tops + number top := div_mul_add _ hl
  unfold Automaton.entry Automaton.move
  simp only [h1, h2, div_mul_add _ ht, mod_mul_add _ ht, unnumber_number]
  generalize (if gap = true then a.plain1 state else state) = state
  cases h : a.select state top (unnumber lane) with
  | none => cases lane <;> simp [Automaton.entryOf, unnumber, Automaton.rowOf]
  | some r =>
    obtain ⟨_, _, _, w, p, _⟩ := r
    cases p <;> cases w <;> rfl

theorem find_matches {state : Nat} {on : On} {w : When} {r : Rule}
    (h : a.rules.find? (·.matches state on w) = some r) :
    r ∈ a.rules ∧ r.state = state ∧ r.on = on ∧ r.when = w := by
  have := List.find?_some h
  simp only [Rule.matches, Bool.and_eq_true, beq_iff_eq] at this
  exact ⟨List.mem_of_find?_eq_some h, this.1.1, this.1.2, this.2⟩

theorem select_mem {state : Nat} {top on : Option Nat} {r : Rule}
    (h : a.select state top on = some r) :
    r ∈ a.rules ∧ (∀ g, r.when = .top g → top = some g) ∧
      (on = none → ∀ t, r.on ≠ .target t) := by
  unfold Automaton.select at h
  cases on with
  | none =>
    simp only [Option.or_eq_some_iff] at h
    rcases h with h | ⟨_, h⟩ <;> obtain ⟨hm, _, ho, hw⟩ := find_matches h <;>
      exact ⟨hm, by simp [hw], by simp [ho]⟩
  | some t =>
    simp only [Option.or_eq_some_iff] at h
    rcases h with (h | ⟨_, h⟩) | ⟨_, h⟩ <;> obtain ⟨hm, _, ho, hw⟩ := find_matches h
    · refine ⟨hm, ?_, by simp⟩
      intro g hg
      rw [hw] at hg
      cases top <;> simp_all
    · exact ⟨hm, by simp [hw], by simp⟩
    · exact ⟨hm, by simp [hw], by simp⟩

/-- What the loop needs to know about a move. -/
theorem move_ok (v : a.Valid) {state : Nat} (hs : state < a.states) (top on : Option Nat) :
    (a.move state top on).to < a.states ∧
    (∀ g, (a.move state top on).action = .push g → g < a.symbols) ∧
    ((a.move state top on).action = .pop → ∃ g, top = some g) ∧
    (on = none → (a.move state top on).action = .stay) ∧
    (on = none → ∀ top', (a.move state top' on).to = (a.move state top on).to) := by
  have indep : on = none → ∀ top', a.select state top' on = a.select state top on := by
    rintro rfl _; rfl
  refine ⟨?_, ?_, ?_, ?_, fun h top' => by unfold Automaton.move; rw [indep h top']⟩ <;>
    unfold Automaton.move <;> cases h : a.select state top on with
  | none => cases on <;> simp [hs]
  | some r =>
    obtain ⟨hm, hw, ho⟩ := select_mem h
    first
    | exact v.to r hm
    | (intro g hg
       cases hp : r.push with
       | some g' => simp only [hp, Action.push.injEq] at hg; exact hg ▸ v.push r hm _ hp
       | none => cases hq : r.when <;> simp [hp, hq] at hg)
    | (intro hg
       cases hp : r.push with
       | some g' => simp [hp] at hg
       | none => cases hq : r.when with
         | top g => exact ⟨g, hw g hq⟩
         | always => simp [hp, hq] at hg
         | empty => simp [hp, hq] at hg)
    | (intro hn
       have := v.stack r hm (ho hn)
       simp [this.1, this.2])

/-! ## Runs of bytes that are no target -/

/-- The state after `n` bytes that are no target. -/
def Automaton.plain (a : Automaton) (state : Nat) : Nat → Nat
  | 0 => state
  | n + 1 => a.plain (a.move state none none).to n

theorem plain_succ (state n : Nat) :
    a.plain state (n + 1) = (a.move (a.plain state n) none none).to := by
  induction n generalizing state with
  | zero => rfl
  | succ n ih => rw [Automaton.plain, ih, Automaton.plain]

theorem plain_lt (v : a.Valid) {state : Nat} (hs : state < a.states) (n : Nat) :
    a.plain state n < a.states := by
  induction n generalizing state with
  | zero => exact hs
  | succ n ih => exact ih (move_ok v hs none none).1

theorem plain_fixed {state : Nat} (h : (a.move state none none).to = state) (n : Nat) :
    a.plain state n = state := by
  induction n with
  | zero => rfl
  | succ n ih => rw [Automaton.plain, h, ih]

theorem rowOf_inj {s s' : Nat} {top : Option Nat} (ht : a.TopOk top)
    (h : a.rowOf s top = a.rowOf s' top) : s = s' := by
  have hw : 0 < a.width := Nat.succ_pos _
  have h := Nat.eq_of_mul_eq_mul_right hw h
  have := congrArg (· / a.tops) h
  simpa only [div_mul_add _ ht] using this

theorem skip_eq (v : a.Valid) {state : Nat} (hs : state < a.states) {top : Option Nat}
    (ht : a.TopOk top) (n : Nat) :
    skip (a.table false) (a.rowOf state top) n = a.rowOf (a.plain state n) top := by
  induction n generalizing state with
  | zero => rfl
  | succ n ih =>
    have hw : 0 < a.width := Nat.succ_pos _
    have he := getD_table false hs ht hw
    rw [entry_rowOf false ht hw, Nat.add_zero] at he
    have mo := move_ok v hs top none
    have to := (move_ok v hs none none).2.2.2.2 rfl top
    have row : ((a.table false).getD (a.rowOf state top) outOfBounds).row =
        a.rowOf (a.move state none none).to top := by
      rw [he]; simp only [unnumber, Automaton.entryOf, Bool.false_eq_true, if_false, mo.2.2.2.1 rfl, to]
    simp only [skip, row]
    split
    · next h => rw [plain_fixed (rowOf_inj ht h)]
    · exact ih (move_ok v hs none none).1

/-! ## The loop -/

/-- The array holds, for each symbol on the stack, what was below it. -/
def Holds (a : Automaton) (saved : Nat → Nat) : List Nat → Prop
  | [] => True
  | _ :: rest => saved (rest.length + 1) = number rest.head? * a.width ∧ Holds a saved rest

theorem Holds.congr {saved saved' : Nat → Nat} : ∀ {stack : List Nat}, Holds a saved stack →
    (∀ i ≤ stack.length, saved' i = saved i) → Holds a saved' stack
  | [], _, _ => trivial
  | _ :: rest, h, e => ⟨by rw [e _ (by simp), h.1],
      h.2.congr fun i hi => e i (by rw [List.length_cons]; omega)⟩

/-- Writing above the top changes nothing. -/
theorem Holds.above {saved : Nat → Nat} {stack : List Nat} (h : Holds a saved stack) (x n : Nat)
    (hn : stack.length ≤ n) : Holds a (fun i => if i = n + 1 then x else saved i) stack :=
  h.congr fun i hi => if_neg (by omega)

theorem topOk_head {stack : List Nat} (h : ∀ g ∈ stack, g < a.symbols) : a.TopOk stack.head? := by
  cases stack with
  | nil => exact Nat.succ_pos _
  | cons g _ => exact Nat.succ_lt_succ (h g (by simp))

theorem rowOf_add (state n : Nat) : (state * a.tops + 0) * a.width + n * a.width =
    (state * a.tops + n) * a.width := by rw [← Nat.add_mul, Nat.add_zero]

/-- Skipping all but the last byte of a gap, which the entry includes. Without
chained states, the first such byte already decides. -/
theorem gap_eq (v : a.Valid) {state : Nat} (hs : state < a.states) {top : Option Nat}
    (ht : a.TopOk top) (n : Nat) : ∃ q < a.states,
      (if a.chained && decide (1 < n) then skip (a.table false) (a.rowOf state top) (n - 1)
        else a.rowOf state top) = a.rowOf q top ∧
      (if (n != 0) = true then a.plain1 q else q) = a.plain state n := by
  cases n with
  | zero => exact ⟨state, hs, by simp, by simp [Automaton.plain]⟩
  | succ n =>
    by_cases hc : (a.chained && decide (1 < n + 1)) = true
    · refine ⟨a.plain state n, plain_lt v hs n, ?_, ?_⟩
      · rw [if_pos hc, Nat.add_sub_cancel, skip_eq v hs ht]
      · simp only [plain_succ]; rfl
    · refine ⟨state, hs, if_neg hc, ?_⟩
      have step : ∀ m, (m = 0 ∨ a.chained = false) → a.plain state (m + 1) = a.plain1 state := by
        intro m hm
        rcases hm with rfl | hm
        · rfl
        · have idem : a.plain1 (a.plain1 state) = a.plain1 state := by
            have := List.any_eq_false.mp hm state (List.mem_range.mpr hs)
            simpa using this
          exact plain_fixed idem m
      rw [step n]
      · rfl
      · rcases Nat.eq_zero_or_pos n with h | h
        · exact .inl h
        · right; simpa [h] using hc

theorem loop_eq_walk (v : a.Valid) (lanes : List Byte) (hl : ∀ b ∈ lanes, b.toNat ≤ a.targets)
    (len : Nat) (state : Nat) (hs : state < a.states) (stack : List Nat)
    (hg : ∀ g ∈ stack, g < a.symbols) (hd : stack.length ≤ maxDepth) (saved : Nat → Nat)
    (hh : Holds a saved stack) (next base : Nat) (hb : next ≤ base)
    (hlen : base + lanes.length = len) :
    let r := loop a a.table len (a.rowOf state stack.head?) saved stack.length next
      (emitLanes base lanes)
    (r.1.map decode, r.2) = walk a (a.plain state (base - next)) stack base
      (lanes.map fun b => unnumber b.toNat) := by
  have hw : 0 < a.width := Nat.succ_pos _
  induction lanes generalizing state stack saved next base with
  | nil =>
    have ht := topOk_head hg
    have : len - next = base - next := by rw [← hlen]; rfl
    have hr := div_mul_add (a.plain state (base - next) * a.tops + number stack.head?) hw
    simp only [Nat.add_zero] at hr
    simp only [emitLanes, loop, List.map_nil, walk, skip_eq v hs ht, this]
    rw [Automaton.rowOf, hr, div_mul_add _ ht]
  | cons b rest ih =>
    have ih := ih fun b hb => hl b (List.mem_cons_of_mem _ hb)
    have hlen' : base + 1 + rest.length = len := by rw [← hlen, List.length_cons]; omega
    have ht := topOk_head hg
    have hp := plain_lt v hs (base - next)
    by_cases hz : b = 0
    · subst hz
      have mo := move_ok v hp stack.head? none
      have to := (move_ok v hp none none).2.2.2.2 rfl stack.head?
      have := ih state hs stack hg hd saved hh next (base + 1) (by omega) hlen'
      rw [show base + 1 - next = base - next + 1 by omega, plain_succ] at this
      simp only [emitLanes, if_true, this]
      simp only [List.map_cons, walk, show unnumber (BitVec.toNat (0 : Byte)) = none from rfl,
        mo.2.2.2.1 rfl, to]
      rfl
    · have hlane : b.toNat < a.width := Nat.lt_succ_of_le (hl b (by simp))
      have hn : b.toNat ≠ 0 := fun h => hz (BitVec.eq_of_toNat_eq h)
      obtain ⟨t, hbt⟩ : ∃ t, b.toNat = t + 1 := ⟨b.toNat - 1, by omega⟩
      have dec : decode (base, b) = (base, t) := by simp [decode, hbt]
      have mo := move_ok v hp stack.head? (unnumber b.toNat)
      obtain ⟨q, hq, row, eq⟩ := gap_eq v hs ht (base - next)
      have entry := (getD_table (base - next != 0) hq ht hlane).trans (entry_rowOf _ ht hlane)
      rw [eq] at entry
      have stay := fun (state : Nat) hs (stack : List Nat) hg hd saved hh =>
        ih state hs stack hg hd saved hh (base + 1) (base + 1) (Nat.le_refl _) hlen'
      simp only [Nat.sub_self, Automaton.plain] at stay
      simp only [emitLanes, if_neg hz, loop, row, entry, List.map_cons, walk]
      generalize hm : a.move (a.plain state (base - next)) stack.head? (unnumber b.toNat) = m at *
      have out : ∀ (r : List (Nat × Byte)), ((if (if m.keep = true then Verdict.keep else .discard) =
          .keep then [(base, b)] else []) ++ r).map decode =
            ((unnumber b.toNat).filter fun _ => m.keep).toList.map (base, ·) ++ r.map decode := by
        intro r; rw [hbt]; cases m.keep <;> simp [unnumber, dec, Option.filter]
      have ok : (if m.keep = true then Verdict.keep else .discard) ≠ .reject := by
        cases m.keep <;> simp
      cases ha : m.action with
      | stay =>
        have := stay m.to mo.1 stack hg hd _ (hh.above (number stack.head? * a.width) _ (Nat.le_refl _))
        simp only [Automaton.entryOf, ha, if_neg ok, if_neg (Nat.not_lt.mpr hd), out, ← this]
      | reject => simp only [Automaton.entryOf, ha, if_true, List.map_nil]
      | push g =>
        simp only [Automaton.entryOf, ha, if_neg ok]
        by_cases hmax : stack.length = maxDepth
        · rw [if_pos (by omega), if_pos hmax]; rfl
        · have := stay m.to mo.1 (g :: stack)
            (by intro g' h; rcases List.mem_cons.mp h with rfl | h
                · exact mo.2.1 _ ha
                · exact hg g' h)
            (by rw [List.length_cons]; omega)
            (fun i => if i = stack.length + 1 then number stack.head? * a.width else saved i)
            ⟨if_pos rfl, hh.above (number stack.head? * a.width) _ (Nat.le_refl _)⟩
          simp only [List.head?_cons, List.length_cons] at this
          rw [if_neg (by omega), if_neg hmax]
          simp only [out, ← this]
      | pop =>
        obtain ⟨g, hgt⟩ := mo.2.2.1 ha
        cases stack with
        | nil => cases hgt
        | cons g' below =>
          rw [List.length_cons] at hd
          have := stay m.to mo.1 below (fun g h => hg g (List.mem_cons_of_mem _ h)) (by omega) _
            (hh.2.above (number (some g') * a.width) (below.length + 1) (by omega))
          simp only [Automaton.entryOf, ha, if_neg ok, List.length_cons, Nat.add_sub_cancel,
            hh.1, List.tail_cons, List.head?_cons, Automaton.rowOf, number, rowOf_add] at this ⊢
          rw [if_neg (by omega)]
          simp only [out, ← this]

/-- The loop over the matches does what one step per byte does. -/
theorem run_eq_walk (v : a.Valid) (lanes : List Byte) (hl : ∀ b ∈ lanes, b.toNat ≤ a.targets) :
    ((run a (emitLanes 0 lanes) lanes.length).1.map decode,
      (run a (emitLanes 0 lanes) lanes.length).2) =
      walk a a.start [] 0 (lanes.map fun b => unnumber b.toNat) := by
  have := loop_eq_walk v lanes hl lanes.length a.start v.start [] (by simp) (Nat.zero_le _)
    (fun _ => 0) trivial
    0 0 (Nat.le_refl _) (Nat.zero_add _)
  exact this

/-- All numbers fit the types that Rust and Java store them in. -/
theorem fits (hs : a.states ≤ 64) (hg : a.symbols ≤ 16) (ht : a.targets ≤ 255) :
    a.size < 2 ^ 19 ∧ a.tops * a.width < 2 ^ 15 := by
  have h1 : a.tops * a.width ≤ 17 * 256 := Nat.mul_le_mul (Nat.succ_le_succ hg) (Nat.succ_le_succ ht)
  have h2 : a.states * (a.tops * a.width) ≤ 64 * (17 * 256) := Nat.mul_le_mul hs h1
  unfold Automaton.size
  rw [Nat.mul_assoc]
  omega

end

/-! ## Visibly pushdown automata -/

/-- In such an automaton, the target alone decides what happens to the stack. -/
inductive Kind where | call | ret | internal

/-- A deterministic visibly pushdown automaton as in the literature. A missing
transition rejects. Bytes that are no target only change the state. -/
structure Vpa where
  states : Nat
  symbols : Nat
  targets : Nat
  start : Nat
  kind : Nat → Kind
  /-- The next state and the symbol to push. -/
  call : Nat → Nat → Option (Nat × Nat)
  /-- The next state, given the symbol on top, or `none` for an empty stack. -/
  ret : Nat → Nat → Option Nat → Option Nat
  internal : Nat → Nat → Option Nat
  plain : Nat → Nat

/-- All transitions lead to states and symbols that exist. -/
structure Vpa.Valid (v : Vpa) : Prop where
  start : v.start < v.states
  call : ∀ q t q' g, v.call q t = some (q', g) → q' < v.states ∧ g < v.symbols
  ret : ∀ q t top q', v.ret q t top = some q' → q' < v.states
  internal : ∀ q t q', v.internal q t = some q' → q' < v.states
  plain : ∀ q, q < v.states → v.plain q < v.states

def Vpa.step (v : Vpa) (q : Nat) (stack : List Nat) : Option Nat → Option (Nat × List Nat)
  | none => some (v.plain q, stack)
  | some t => match v.kind t with
    | .call => (v.call q t).map fun (q', g) => (q', g :: stack)
    | .ret => (v.ret q t stack.head?).map (·, stack.tail)
    | .internal => (v.internal q t).map (·, stack)

def Vpa.run (v : Vpa) (q : Nat) (stack : List Nat) (position : Nat) : List (Option Nat) → Ending
  | [] => .finished q stack.length
  | on :: rest => match v.step q stack on with
    | none => .unexpected position
    | some (q', stack') => v.run q' stack' (position + 1) rest

/-- The greatest height of the stack during a run. -/
def Vpa.height (v : Vpa) (q : Nat) (stack : List Nat) : List (Option Nat) → Nat
  | [] => stack.length
  | on :: rest => max stack.length (match v.step q stack on with
    | none => 0
    | some (q', stack') => v.height q' stack' rest)

/-- The rule for one case, if there is a transition. -/
def Vpa.rule (v : Vpa) (q : Nat) (on : On) (w : When) : Option Rule :=
  match on with
  | .otherwise => none
  | .plain => if w = .always then some ⟨q, .plain, v.plain q, .always, none, true⟩ else none
  | .target t => match v.kind t, w with
    | .call, .always => (v.call q t).map fun (q', g) => ⟨q, on, q', w, some g, true⟩
    | .internal, .always => (v.internal q t).map fun q' => ⟨q, on, q', w, none, true⟩
    | .ret, .empty => (v.ret q t none).map fun q' => ⟨q, on, q', w, none, true⟩
    | .ret, .top g => (v.ret q t (some g)).map fun q' => ⟨q, on, q', w, none, true⟩
    | _, _ => none

/-- The automaton in the library's rules: one for each transition. -/
def Vpa.automaton (v : Vpa) : Automaton where
  states := v.states
  symbols := v.symbols
  targets := v.targets
  start := v.start
  rules := (List.range v.states).flatMap fun q =>
    (.plain :: (List.range v.targets).map .target).flatMap fun on =>
      (.always :: .empty :: (List.range v.symbols).map .top).filterMap (v.rule q on)

section
variable {v : Vpa}

theorem rule_fields {q : Nat} {on : On} {w : When} {r : Rule} (h : v.rule q on w = some r) :
    r.state = q ∧ r.on = on ∧ r.when = w := by
  unfold Vpa.rule at h
  split at h
  · cases h
  · split at h
    · next hw => cases h; exact ⟨rfl, rfl, hw.symm⟩
    · cases h
  · split at h <;> first
      | cases h; done
      | (obtain ⟨_, _, rfl⟩ := Option.map_eq_some_iff.mp h; exact ⟨rfl, rfl, rfl⟩)

theorem mem_rules {r : Rule} (h : r ∈ v.automaton.rules) :
    r.state < v.states ∧ v.rule r.state r.on r.when = some r := by
  simp only [Vpa.automaton, List.mem_flatMap, List.mem_range, List.mem_filterMap] at h
  obtain ⟨q, hq, on, _, w, _, h⟩ := h
  obtain ⟨rfl, rfl, rfl⟩ := rule_fields h
  exact ⟨hq, h⟩

theorem find_rule {q : Nat} (hq : q < v.states) {on : On} (ho : ∀ t, on = .target t → t < v.targets)
    {w : When} (hw : ∀ g, w = .top g → g < v.symbols) :
    v.automaton.rules.find? (·.matches q on w) = v.rule q on w := by
  cases h : v.rule q on w with
  | none =>
    rw [List.find?_eq_none]
    intro r hr hm
    simp only [Rule.matches, Bool.and_eq_true, beq_iff_eq] at hm
    have := (mem_rules hr).2
    rw [hm.1.1, hm.1.2, hm.2, h] at this
    cases this
  | some r =>
    have hm : r ∈ v.automaton.rules := by
      simp only [Vpa.automaton, List.mem_flatMap, List.mem_range, List.mem_filterMap]
      refine ⟨q, hq, on, ?_, w, ?_, h⟩
      · cases on with
        | otherwise => cases h
        | plain => simp
        | target t => simp [ho t rfl]
      · cases w with
        | always => simp
        | empty => simp
        | top g => simp [hw g rfl]
    obtain ⟨h1, h2, h3⟩ := rule_fields h
    cases hf : v.automaton.rules.find? (·.matches q on w) with
    | none =>
      have := List.find?_eq_none.mp hf r hm
      simp [Rule.matches, h1, h2, h3] at this
    | some r' =>
      obtain ⟨hm', e1, e2, e3⟩ := find_matches hf
      have := (mem_rules hm').2
      rw [e1, e2, e3, h] at this
      exact this.symm

theorem Vpa.Valid.automaton (ok : v.Valid) : v.automaton.Valid := by
  have key : ∀ r ∈ v.automaton.rules, r.to < v.states ∧ (∀ g, r.push = some g → g < v.symbols) ∧
      ((∀ t, r.on ≠ .target t) → r.when = .always ∧ r.push = none) := by
    intro r hr
    obtain ⟨hs, h⟩ := mem_rules hr
    generalize r.state = q at *
    generalize ho : r.on = on at *
    generalize hw : r.when = w at *
    unfold Vpa.rule at h
    split at h
    · cases h
    · split at h
      · cases h; exact ⟨ok.plain _ hs, by simp, fun _ => ⟨by assumption, rfl⟩⟩
      · cases h
    · split at h <;> first
        | cases h; done
        | (obtain ⟨x, hx, rfl⟩ := Option.map_eq_some_iff.mp h
           first
           | exact ⟨(ok.call _ _ _ _ hx).1, by rintro g ⟨⟩; exact (ok.call _ _ _ _ hx).2,
               fun n => absurd rfl (n _)⟩
           | exact ⟨ok.internal _ _ _ hx, by simp, fun n => absurd rfl (n _)⟩
           | exact ⟨ok.ret _ _ _ _ hx, by simp, fun n => absurd rfl (n _)⟩)
  exact ⟨ok.start, fun r hr => (mem_rules hr).1, fun r hr => (key r hr).1,
    fun r hr => (key r hr).2.1, fun r hr => (key r hr).2.2⟩

/-- What the library's rules do is what the automaton does. -/
theorem move_step {q : Nat} (hq : q < v.states) {stack : List Nat}
    (hg : ∀ g ∈ stack, g < v.symbols) {on : Option Nat} (ho : ∀ t, on = some t → t < v.targets) :
    v.step q stack on =
      let m := v.automaton.move q stack.head? on
      match m.action with
      | .stay => some (m.to, stack)
      | .push g => some (m.to, g :: stack)
      | .pop => some (m.to, stack.tail)
      | .reject => none := by
  have plain := find_rule hq (on := .plain) (by simp) (w := .always) (by simp)
  have other := find_rule hq (on := .otherwise) (by simp) (w := .always) (by simp)
  cases on with
  | none =>
    simp [Vpa.step, Automaton.move, Automaton.select, plain, Vpa.rule]
  | some t =>
    have ht := ho t rfl
    have always := find_rule hq (on := .target t) (by rintro _ ⟨⟩; exact ht) (w := .always) (by simp)
    have empty := find_rule hq (on := .target t) (by rintro _ ⟨⟩; exact ht) (w := .empty) (by simp)
    cases stack with
    | nil =>
      simp only [Vpa.step, Automaton.move, Automaton.select, List.head?_nil, always, empty, other,
        Vpa.rule]
      cases v.kind t with
      | call => cases v.call q t <;> simp
      | internal => cases v.internal q t <;> simp
      | ret => cases v.ret q t none <;> simp
    | cons g below =>
      have top := find_rule hq (on := .target t) (by rintro _ ⟨⟩; exact ht) (w := .top g)
        (by rintro _ ⟨⟩; exact hg g (by simp))
      simp only [Vpa.step, Automaton.move, Automaton.select, List.head?_cons, always, top, other,
        Vpa.rule]
      cases v.kind t with
      | call => cases v.call q t <;> simp
      | internal => cases v.internal q t <;> simp
      | ret => cases h : v.ret q t (some g) <;> simp [h]

theorem step_ok (ok : v.Valid) {q q' : Nat} (hq : q < v.states) {stack stack' : List Nat}
    (hg : ∀ g ∈ stack, g < v.symbols) {on : Option Nat} (h : v.step q stack on = some (q', stack')) :
    q' < v.states ∧ ∀ g ∈ stack', g < v.symbols := by
  unfold Vpa.step at h
  split at h
  · cases h; exact ⟨ok.plain _ hq, hg⟩
  · split at h <;> obtain ⟨x, hx, he⟩ := Option.map_eq_some_iff.mp h <;> cases he
    · have := ok.call _ _ _ _ hx
      exact ⟨this.1, fun g h => by
        rcases List.mem_cons.mp h with rfl | h
        · exact this.2
        · exact hg g h⟩
    · exact ⟨ok.ret _ _ _ _ hx, fun g h => hg g (List.mem_of_mem_tail h)⟩
    · exact ⟨ok.internal _ _ _ hx, hg⟩

theorem walk_eq_run (ok : v.Valid) (word : List (Option Nat))
    (hw : ∀ t, some t ∈ word → t < v.targets) (q : Nat) (hq : q < v.states) (stack : List Nat)
    (hg : ∀ g ∈ stack, g < v.symbols) (position : Nat) (hh : v.height q stack word ≤ maxDepth) :
    (walk v.automaton q stack position word).2 = v.run q stack position word := by
  induction word generalizing q stack position with
  | nil => rfl
  | cons on rest ih =>
    have ih := ih fun t h => hw t (List.mem_cons_of_mem _ h)
    have ms := move_step hq hg (on := on) fun t h => hw t (by simp [h])
    have so := fun q' stack' => step_ok ok hq hg (on := on) (q' := q') (stack' := stack')
    simp only [Vpa.height] at hh
    simp only [walk, Vpa.run]
    generalize hm : v.automaton.move q stack.head? on = m at *
    simp only at ms
    cases ha : m.action with
    | reject => rw [ha] at ms; simp only [ms]
    | stay =>
      rw [ha] at ms; simp only [ms] at hh so ⊢
      have := so _ _ rfl
      exact ih _ this.1 _ this.2 _ (by omega)
    | pop =>
      rw [ha] at ms; simp only [ms] at hh so ⊢
      have := so _ _ rfl
      exact ih _ this.1 _ this.2 _ (by omega)
    | push g =>
      rw [ha] at ms; simp only [ms] at hh so ⊢
      have := so _ _ rfl
      have high : stack.length + 1 ≤ v.height m.to (g :: stack) rest := by
        cases rest with
        | nil => simp [Vpa.height]
        | cons _ _ => simp only [Vpa.height, List.length_cons]; exact Nat.le_max_left _ _
      rw [if_neg (by omega)]
      exact ih _ this.1 _ this.2 _ (by omega)

/-- Every visibly pushdown automaton over the targets can be written as rules:
they end in the same state with the same height, or reject at the same offset,
as long as the stack never holds more than 1024 symbols. -/
@[req "VPA-021"]
theorem vpa_correct (v : Vpa) (ok : v.Valid) (word : List (Option Nat))
    (hw : ∀ t, some t ∈ word → t < v.targets) (hh : v.height v.start [] word ≤ maxDepth) :
    v.automaton.Valid ∧
      (walk v.automaton v.start [] 0 word).2 = v.run v.start [] 0 word :=
  ⟨ok.automaton, walk_eq_run ok word hw _ ok.start [] (by simp) 0 hh⟩

end

end Findchars.Pushdown
