import Findchars.Correct

/-!
# CSV

The parser scans for quotes, delimiters and line ends, then walks once over the
matches. Rust and Java use the same walk. `grammar` says what it must return,
reading one byte at a time.
-/

namespace Findchars.Csv

structure Dialect where
  quote : Byte := 0x22
  delimiter : Byte := 0x2C

/-- The targets of the parser's engine, whose filter is on for target 0. -/
def Dialect.targets (d : Dialect) : List Target :=
  [.bytes [d.quote], .bytes [d.delimiter], .bytes [10], .bytes [13]]

/-- A field as offsets into the input: first byte, and one past the last. -/
abbrev Span := Nat × Nat

/-- A CR before a row's LF belongs to the line end. -/
def trim (data : List Byte) (start stop : Nat) : Span :=
  if start < stop ∧ data[stop]? = some 10 ∧ data[stop - 1]? = some 13 then (start, stop - 1)
  else (start, stop)

/-- The rows of `data`, read from byte `i` on. A quote toggles `inside`; within
quotes nothing else counts. LF, CRLF and CR end a row. The last row may lack its
line end: it exists if it has a byte, or a delimiter announced another field. -/
def grammar (d : Dialect) (data : List Byte) (i : Nat) (inside : Bool) (start : Nat)
    (row : List Span) : List Byte → List (List Span)
  | [] => if start < i ∨ row ≠ [] then [row ++ [(start, i)]] else []
  | b :: rest =>
    if b = d.quote then grammar d data (i + 1) (!inside) start row rest
    else if inside then grammar d data (i + 1) inside start row rest
    else if b = d.delimiter then grammar d data (i + 1) false (i + 1) (row ++ [(start, i)]) rest
    else if b = 13 ∧ rest.head? = some 10 then grammar d data (i + 1) false start row rest
    else if b = 10 ∨ b = 13 then
      (row ++ [trim data start i]) :: grammar d data (i + 1) false (i + 1) [] rest
    else grammar d data (i + 1) false start row rest

/-! ## The walk -/

structure Walk where
  starts : List Nat
  rows : List Nat
  start : Nat

/-- The loop of `parse` over the matches. -/
def walk (s : Walk) : List (Nat × Nat) → Walk
  | [] => s
  | (position, target) :: rest =>
    if target = 0 then walk s rest
    else if target = 3 ∧ rest.head? = some (position + 1, 2) then walk s rest
    else walk ⟨s.starts ++ [s.start],
      if target = 1 then s.rows else s.rows ++ [s.starts.length + 1], position + 1⟩ rest

/-- What `parse` does after the loop: `starts` and `rows`, each with one more
entry than there are fields and rows. -/
def finish (len : Nat) (s : Walk) : List Nat × List Nat :=
  if s.start < len ∨ s.starts.length > s.rows.getLastD 0 then
    (s.starts ++ [s.start, len + 1], s.rows ++ [s.starts.length + 1])
  else (s.starts ++ [s.start], s.rows)

/-- `Csv::raw`. -/
def raw (data : List Byte) (starts : List Nat) (field : Nat) (last : Bool) : Span :=
  let start := starts.getD field 0
  let stop := starts.getD (field + 1) 0 - 1
  if last then trim data start stop else (start, stop)

/-- All rows, as the accessors of `Csv` and `Row` return them. -/
def view (data : List Byte) (starts : List Nat) : List Nat → List (List Span)
  | a :: b :: rest =>
    ((List.range' a (b - a)).map fun f => raw data starts f (f + 1 == b)) ::
      view data starts (b :: rest)
  | _ => []

def parse (data : List Byte) (found : List (Nat × Nat)) : List (List Span) :=
  let r := finish data.length (walk ⟨[], [0], 0⟩ found)
  view data r.1 r.2

/-! ## Correctness -/

/-- The filtered matches, one byte at a time. -/
def events (d : Dialect) (i : Nat) (inside : Bool) : List Byte → List (Nat × Nat)
  | [] => []
  | b :: rest =>
    if b = d.quote then (i, 0) :: events d (i + 1) (!inside) rest
    else if inside then events d (i + 1) inside rest
    else if b = d.delimiter then (i, 1) :: events d (i + 1) false rest
    else if b = 10 then (i, 2) :: events d (i + 1) false rest
    else if b = 13 then (i, 3) :: events d (i + 1) false rest
    else events d (i + 1) false rest

def lane (d : Dialect) (b : Byte) : Byte :=
  if b = d.quote then 1 else if b = d.delimiter then 2 else if b = 10 then 3
  else if b = 13 then 4 else 0

theorem lanes_eq (d : Dialect) (data : List Byte) :
    (List.range data.length).map (storedAt d.targets data) = data.map (lane d) := by
  apply List.ext_getElem
  · simp
  · intro i h1 h2
    have hi : i < data.length := by simpa using h1
    simp only [List.getElem_map, List.getElem_range, storedAt, Dialect.targets, List.findIdx?_cons,
      List.findIdx?_nil, Target.matchesAt, List.getElem?_eq_getElem hi, Option.any_some, lane,
      List.contains_cons, List.contains_nil, Bool.or_false, beq_iff_eq]
    generalize data[i] = b
    by_cases h1 : b = d.quote
    · simp only [if_pos h1]; rfl
    · by_cases h2 : b = d.delimiter
      · simp only [if_neg h1, if_pos h2]; rfl
      · by_cases h3 : b = 10
        · simp only [if_neg h1, if_neg h2, if_pos h3]; rfl
        · by_cases h4 : b = 13
          · simp only [if_neg h1, if_neg h2, if_neg h3, if_pos h4]; rfl
          · simp only [if_neg h1, if_neg h2, if_neg h3, if_neg h4]; rfl

theorem events_eq (d : Dialect) (l : List Byte) (i : Nat) (inside : Bool) :
    (emitLanes i (quoteScan (some 1) inside (l.map (lane d))).1).map decode =
      events d i inside l := by
  induction l generalizing i inside with
  | nil => rfl
  | cons b l ih =>
    have keep : ∀ (v : Byte) (t : Nat) (r : List Byte), v ≠ 0 → v.toNat - 1 = t →
        (emitLanes i (v :: r)).map decode = (i, t) :: (emitLanes (i + 1) r).map decode := by
      intro v t r h0 ht
      rw [emitLanes, if_neg h0, List.map_cons, decode, ht]
    have skip : ∀ (r : List Byte), (emitLanes i (0 :: r)).map decode =
        (emitLanes (i + 1) r).map decode := by intro r; rw [emitLanes, if_pos rfl]
    simp only [List.map_cons, quoteScan, events]
    by_cases h1 : b = d.quote
    · have : lane d b = 1 := by rw [lane, if_pos h1]
      rw [this, if_pos h1, ← ih]
      simp only [BEq.rfl, Bool.true_or, if_true, Bool.xor_true]
      exact keep 1 0 _ (by decide) rfl
    · have ne : (lane d b == 1) = false := by
        unfold lane; rw [if_neg h1]; repeat' split
        all_goals decide
      simp only [ne, if_neg h1, Bool.xor_false, Bool.false_or]
      cases inside with
      | true => simp only [Bool.not_true, Bool.false_eq_true, if_false, if_true]; rw [skip, ih]
      | false =>
        simp only [Bool.not_false, if_true, Bool.false_eq_true, if_false]
        by_cases h2 : b = d.delimiter
        · rw [lane, if_neg h1, if_pos h2, if_pos h2, ← ih]
          exact keep 2 1 _ (by decide) rfl
        · by_cases h3 : b = 10
          · rw [lane, if_neg h1, if_neg h2, if_pos h3, if_neg h2, if_pos h3, ← ih]
            exact keep 3 2 _ (by decide) rfl
          · by_cases h4 : b = 13
            · rw [lane, if_neg h1, if_neg h2, if_neg h3, if_pos h4, if_neg h2, if_neg h3,
                if_pos h4, ← ih]
              exact keep 4 3 _ (by decide) rfl
            · rw [lane, if_neg h1, if_neg h2, if_neg h3, if_neg h4, if_neg h2, if_neg h3,
                if_neg h4, ← ih]
              exact skip _

theorem events_ge (d : Dialect) (l : List Byte) (i : Nat) (inside : Bool) :
    ∀ m ∈ events d i inside l, i ≤ m.1 := by
  induction l generalizing i inside with
  | nil => intro m h; cases h
  | cons b l ih =>
    intro m h
    unfold events at h
    have go : ∀ s, m ∈ events d (i + 1) s l → i ≤ m.1 := fun s h => by have := ih _ _ m h; omega
    split at h
    · rcases List.mem_cons.mp h with rfl | h
      · exact Nat.le_refl _
      · exact go _ h
    · split at h
      · exact go _ h
      · split at h
        · rcases List.mem_cons.mp h with rfl | h
          · exact Nat.le_refl _
          · exact go _ h
        · split at h
          · rcases List.mem_cons.mp h with rfl | h
            · exact Nat.le_refl _
            · exact go _ h
          · split at h
            · rcases List.mem_cons.mp h with rfl | h
              · exact Nat.le_refl _
              · exact go _ h
            · exact go _ h

/-- Delimiter, quote, LF and CR all differ. -/
structure Dialect.Distinct (d : Dialect) : Prop where
  qd : d.quote ≠ d.delimiter
  q10 : d.quote ≠ 10
  q13 : d.quote ≠ 13
  d10 : d.delimiter ≠ 10
  d13 : d.delimiter ≠ 13

theorem head_lf {d : Dialect} (h : d.Distinct) (l : List Byte) (i : Nat) :
    (events d i false l).head? = some (i, 2) ↔ l.head? = some 10 := by
  cases l with
  | nil => simp [events]
  | cons b l =>
    have later : ∀ s, (events d (i + 1) s l).head? ≠ some (i, 2) := by
      intro s e
      have := events_ge d l (i + 1) s _ (List.mem_of_head? e)
      simp only at this; omega
    unfold events
    simp only [List.head?_cons, Option.some.injEq]
    by_cases h1 : b = d.quote
    · rw [if_pos h1]
      exact ⟨fun e => by simp at e, fun e => absurd (h1 ▸ e) h.q10⟩
    · by_cases h2 : b = d.delimiter
      · rw [if_neg h1, if_neg (by decide), if_pos h2]
        exact ⟨fun e => by simp at e, fun e => absurd (h2 ▸ e) h.d10⟩
      · by_cases h3 : b = 10
        · rw [if_neg h1, if_neg (by decide), if_neg h2, if_pos h3]
          exact ⟨fun _ => h3, fun _ => rfl⟩
        · by_cases h4 : b = 13
          · rw [if_neg h1, if_neg (by decide), if_neg h2, if_neg h3, if_pos h4]
            exact ⟨fun e => by simp at e, fun e => absurd e h3⟩
          · rw [if_neg h1, if_neg (by decide), if_neg h2, if_neg h3, if_neg h4]
            exact ⟨fun e => absurd e (later _), fun e => absurd e h3⟩

theorem getD_at (s : List Nat) (a : Nat) (t : List Nat) : (s ++ a :: t).getD s.length 0 = a := by
  simp [List.getD]

theorem getD_after (s : List Nat) (a b : Nat) (t : List Nat) :
    (s ++ a :: b :: t).getD (s.length + 1) 0 = b := by
  simp [List.getD]

theorem fields_cons (data : List Byte) (S : List Nat) (m n : Nat) (h : m ≤ n) (rest : List Nat) :
    view data S (m :: (n + 1) :: rest) =
      ((List.range' m (n - m)).map (raw data S · false) ++ [raw data S n true]) ::
        view data S ((n + 1) :: rest) := by
  rw [view]
  congr 1
  have e : n + 1 - m = (n - m) + 1 := by omega
  rw [e, List.range'_concat, List.map_append]
  congr 1
  · apply List.map_congr_left
    intro f hf
    have := (List.mem_range'_1.mp hf).2
    have : (f + 1 == n + 1) = false := by simp; omega
    rw [this]
  · have : m + (n - m) = n := by omega
    simp [this]

theorem walk_correct {d : Dialect} (h : d.Distinct) (data : List Byte) (rest : List Byte) :
    ∀ (i : Nat) (inside : Bool) (s : Walk) (r : List Nat) (m : Nat),
      i + rest.length = data.length → data.drop i = rest → s.rows = r ++ [m] →
      m ≤ s.starts.length → ∃ S' R', finish data.length (walk s (events d i inside rest)) =
        (s.starts ++ s.start :: S', s.rows ++ R') ∧
        view data (s.starts ++ s.start :: S') (m :: R') = grammar d data i inside s.start
          ((List.range' m (s.starts.length - m)).map
            (raw data (s.starts ++ s.start :: S') · false)) rest := by
  induction rest with
  | nil =>
    intro i inside s r m hi _ hr hm
    simp only [List.length_nil, Nat.add_zero] at hi
    have last : s.rows.getLastD 0 = m := by rw [hr]; simp
    simp only [events, walk, finish, last, grammar, ← hi]
    by_cases c : s.start < i ∨ s.starts.length > m
    · rw [if_pos c]
      refine ⟨[i + 1], [s.starts.length + 1], rfl, ?_⟩
      rw [fields_cons _ _ _ _ hm, if_pos]
      · simp only [view]
        congr 2
        have none : data[i]? = none := by simp [hi]
        simp only [raw, getD_at, getD_after, trim, if_true, Nat.add_sub_cancel, none]
        simp
      · rcases c with c | c
        · exact Or.inl c
        · right
          intro e
          have := congrArg List.length e
          simp at this; omega
    · rw [if_neg c]
      refine ⟨[], [], by simp, ?_⟩
      have : s.starts.length - m = 0 := by omega
      simp only [this, view]
      rw [if_neg]
      intro o
      rcases o with o | o
      · exact c (Or.inl o)
      · exact o rfl
  | cons b rest ih =>
    intro i inside s r m hi hd hr hm
    have hi' : i + 1 + rest.length = data.length := by simp at hi; omega
    have hd' : data.drop (i + 1) = rest := by
      rw [← List.drop_drop, hd]; rfl
    have hb : data[i]? = some b := by
      have := congrArg List.head? hd
      simpa [List.head?_drop] using this
    -- A separator at `i` closes the field that began at `s.start`.
    have close : ∀ (rows : List Nat), ∀ S'', (s.starts ++ [s.start]) ++ (i + 1) :: S'' =
        s.starts ++ s.start :: (i + 1) :: S'' := by intros; simp
    unfold events grammar
    by_cases h1 : b = d.quote
    · simp only [h1, if_true, walk]
      exact ih _ _ s r m hi' hd' hr hm
    · simp only [h1, if_false]
      cases inside with
      | true => simp only [if_true]; exact ih _ _ s r m hi' hd' hr hm
      | false =>
        simp only [Bool.false_eq_true, if_false]
        have row_end : ∀ t, t ≠ 0 → t ≠ 1 →
            ¬(t = 3 ∧ (events d (i + 1) false rest).head? = some (i + 1, 2)) →
            ∃ S' R', finish data.length (walk s ((i, t) :: events d (i + 1) false rest)) =
              (s.starts ++ s.start :: S', s.rows ++ R') ∧
              view data (s.starts ++ s.start :: S') (m :: R') =
                ((List.range' m (s.starts.length - m)).map
                  (raw data (s.starts ++ s.start :: S') · false) ++ [trim data s.start i]) ::
                grammar d data (i + 1) false (i + 1) [] rest := by
          intro t t0 t1 t3
          rw [walk, if_neg t0, if_neg t3, if_neg t1]
          obtain ⟨S', R', e, v⟩ := ih (i + 1) false ⟨s.starts ++ [s.start],
            s.rows ++ [s.starts.length + 1], i + 1⟩ s.rows (s.starts.length + 1) hi' hd' rfl
            (by simp)
          simp only [close (s.rows)] at e v
          refine ⟨(i + 1) :: S', (s.starts.length + 1) :: R', by rw [e]; simp, ?_⟩
          rw [fields_cons _ _ _ _ hm, v]
          have z : (s.starts ++ [s.start]).length - (s.starts.length + 1) = 0 := by simp
          rw [z]
          simp only [raw, getD_at, getD_after, if_true, Nat.add_sub_cancel]
          rfl
        by_cases h2 : b = d.delimiter
        · simp only [h2, if_true]
          rw [walk, if_neg (by decide), if_neg (by simp), if_pos rfl]
          obtain ⟨S', R', e, v⟩ := ih (i + 1) false ⟨s.starts ++ [s.start], s.rows, i + 1⟩ r m
            hi' hd' hr (by simp; omega)
          simp only [close (s.rows)] at e v
          refine ⟨(i + 1) :: S', R', e, ?_⟩
          rw [v]
          congr 1
          have : (s.starts ++ [s.start]).length - m = (s.starts.length - m) + 1 := by simp; omega
          rw [this, List.range'_concat, List.map_append]
          congr 1
          have : m + (s.starts.length - m) = s.starts.length := by omega
          simp [this, raw, List.getD]
        · simp only [h2, if_false]
          by_cases h3 : b = 10
          · have n13 : ¬(b = 13 ∧ rest.head? = some 10) := fun o => by
              have := h3 ▸ o.1; exact absurd this (by decide)
            simp only [if_neg n13, if_pos h3, if_pos (Or.inl h3 : b = 10 ∨ b = 13)]
            exact row_end 2 (by decide) (by decide) (by simp)
          · simp only [if_neg h3]
            by_cases h4 : b = 13
            · simp only [if_pos h4]
              by_cases c : rest.head? = some 10
              · simp only [if_pos (And.intro h4 c)]
                rw [walk, if_neg (by decide), if_pos ⟨rfl, (head_lf h rest _).mpr c⟩]
                exact ih _ _ s r m hi' hd' hr hm
              · simp only [if_neg (fun o => c o.2 : ¬(b = 13 ∧ rest.head? = some 10)),
                  if_pos (Or.inr h4 : b = 10 ∨ b = 13)]
                exact row_end 3 (by decide) (by decide) fun o => c ((head_lf h rest _).mp o.2)
            · simp only [if_neg h4, if_neg (fun o => h4 o.1 : ¬(b = 13 ∧ rest.head? = some 10)),
                if_neg (fun o => o.elim h3 h4 : ¬(b = 10 ∨ b = 13))]
              exact ih _ _ s r m hi' hd' hr hm

/-- What the engine of the parser returns. -/
theorem expected_eq (d : Dialect) (v : Valid d.targets) (data : List Byte) :
    expected d.targets (some 0) data = events d 0 false data := by
  rw [← filtered_eq_expected v (quote := some 0) (by intro q e; cases e; simp [Dialect.targets]),
    lanes_eq, ← events_eq]
  rfl

theorem distinct_of_valid {d : Dialect} (v : Valid d.targets) : d.Distinct := by
  have s := v.separate
  simp only [Dialect.targets, List.pairwise_cons, List.mem_cons, List.not_mem_nil, or_false,
    forall_eq_or_imp, forall_eq] at s
  have ne : ∀ a b : Byte, (Target.bytes [a]).overlaps (.bytes [b]) = false → a ≠ b := by
    intro a b o e
    exact (Target.overlaps_false o a) ⟨by simp [Target.claims, Target.single], by simp [Target.claims, Target.single, e]⟩
  exact ⟨ne _ _ s.1.1, ne _ _ s.1.2.1, ne _ _ s.1.2.2, ne _ _ s.2.1.1, ne _ _ s.2.1.2⟩

/-- Walking once over the filtered matches yields the rows and fields of the
grammar, for every input. -/
@[req "CSV-002"]
theorem parse_correct (d : Dialect) (v : Valid d.targets) (data : List Byte) :
    parse data (expected d.targets (some 0) data) = grammar d data 0 false 0 [] data := by
  rw [expected_eq d v]
  obtain ⟨S', R', e, w⟩ := walk_correct (distinct_of_valid v) data data 0 false ⟨[], [0], 0⟩ [] 0
    (by simp) (by simp) rfl (by simp)
  unfold parse
  rw [e]
  simpa using w

/-! ## Values, and reading back what was written -/

/-- Doubled quotes become one. -/
def unescape (q : Byte) : List Byte → List Byte
  | b :: c :: rest => if b = q ∧ c = q then q :: unescape q rest else b :: unescape q (c :: rest)
  | l => l

/-- `Row::bytes`: a field in quotes loses them; any other is returned as it is. -/
def value (d : Dialect) (data : List Byte) (s : Span) : List Byte :=
  let field := (data.drop s.1).take (s.2 - s.1)
  if 2 ≤ field.length ∧ field.head? = some d.quote ∧ field.getLast? = some d.quote then
    unescape d.quote field.tail.dropLast
  else field

def escape (q : Byte) : List Byte → List Byte
  | [] => []
  | b :: rest => if b = q then q :: q :: escape q rest else b :: escape q rest

def quoted (q : Byte) (field : List Byte) : List Byte := q :: (escape q field ++ [q])

/-- One row as a writer that quotes every field produces it. -/
def writeRow (d : Dialect) : List (List Byte) → List Byte
  | [] => [13, 10]
  | [f] => quoted d.quote f ++ [13, 10]
  | f :: g :: rest => quoted d.quote f ++ d.delimiter :: writeRow d (g :: rest)

def write (d : Dialect) (rows : List (List (List Byte))) : List Byte := rows.flatMap (writeRow d)

theorem unescape_cons {q b : Byte} (h : b ≠ q) (l : List Byte) :
    unescape q (b :: l) = b :: unescape q l := by
  cases l with
  | nil => rfl
  | cons c l => rw [unescape, if_neg fun o => h o.1]

theorem unescape_escape (q : Byte) (l : List Byte) : unescape q (escape q l) = l := by
  induction l with
  | nil => rfl
  | cons b l ih =>
    rw [escape]
    split
    · next h => rw [unescape, if_pos ⟨rfl, rfl⟩, ih, h]
    · next h => rw [unescape_cons h, ih]

/-- The value of a quoted field is its text, with doubled quotes reduced to one. -/
@[req "CSV-009"]
theorem value_quoted (d : Dialect) (data : List Byte) (i : Nat) (f rest : List Byte)
    (h : data.drop i = quoted d.quote f ++ rest) :
    value d data (i, i + (quoted d.quote f).length) = f := by
  unfold value
  have e : (data.drop i).take (i + (quoted d.quote f).length - i) = quoted d.quote f := by
    rw [h, Nat.add_sub_cancel_left, List.take_left]
  simp only [e]
  have last : (quoted d.quote f).getLast? = some d.quote := by
    rw [quoted, ← List.cons_append, List.getLast?_append]; rfl
  rw [if_pos ⟨by simp [quoted], rfl, last⟩]
  simp [quoted, unescape_escape]

/-- Within quotes, an escaped text leaves the reader where it was. -/
theorem grammar_escaped (d : Dialect) (data f rest : List Byte) (start : Nat) (row : List Span) :
    ∀ i, grammar d data i true start row (escape d.quote f ++ rest) =
      grammar d data (i + (escape d.quote f).length) true start row rest := by
  induction f with
  | nil => intro i; rfl
  | cons b f ih =>
    intro i
    rw [escape]
    split
    · simp only [List.cons_append, List.length_cons]
      rw [grammar, if_pos rfl, grammar, if_pos rfl]
      simp only [Bool.not_true, Bool.not_false]
      rw [ih]; congr 1; omega
    · next h =>
      simp only [List.cons_append, List.length_cons]
      rw [grammar, if_neg h, if_pos rfl, ih]; congr 1; omega

theorem grammar_quoted (d : Dialect) (data f rest : List Byte) (start i : Nat) (row : List Span) :
    grammar d data i false start row (quoted d.quote f ++ rest) =
      grammar d data (i + (quoted d.quote f).length) false start row rest := by
  simp only [quoted, List.cons_append, List.append_assoc, List.nil_append]
  rw [grammar, if_pos rfl, Bool.not_false, grammar_escaped, grammar, if_pos rfl, Bool.not_true]
  congr 1; simp; omega

theorem drop_past {data a b : List Byte} {i : Nat} (h : data.drop i = a ++ b) :
    data.drop (i + a.length) = b := by
  rw [← List.drop_drop, h, List.drop_left]

theorem getElem_of_drop {data l : List Byte} {i : Nat} {b : Byte} (h : data.drop i = b :: l) :
    data[i]? = some b := by
  have := congrArg List.head? h
  simpa [List.head?_drop] using this

theorem grammar_row {d : Dialect} (h : d.Distinct) (data rest : List Byte) (f : List Byte)
    (fs : List (List Byte)) : ∀ (i : Nat) (row : List Span),
    data.drop i = writeRow d (f :: fs) ++ rest → ∃ spans,
      grammar d data i false i row (writeRow d (f :: fs) ++ rest) = (row ++ spans) ::
        grammar d data (i + (writeRow d (f :: fs)).length) false
          (i + (writeRow d (f :: fs)).length) [] rest ∧
      spans.map (value d data) = f :: fs := by
  have pos : ∀ f, 0 < (quoted d.quote f).length := by intro f; simp [quoted]
  induction fs generalizing f with
  | nil =>
    intro i row hd
    simp only [writeRow, List.append_assoc] at hd ⊢
    refine ⟨[(i, i + (quoted d.quote f).length)], ?_, by simp [value_quoted d data i f _ hd]⟩
    rw [grammar_quoted]
    have after := drop_past hd
    have p := pos f
    generalize hn : i + (quoted d.quote f).length = n at after ⊢
    have cr := getElem_of_drop after
    have lf : data[n + 1]? = some 10 := getElem_of_drop (drop_past (a := [13]) after)
    simp only [List.cons_append, List.nil_append]
    rw [grammar, if_neg (Ne.symm h.q13), if_neg (by decide), if_neg (Ne.symm h.d13),
      if_pos ⟨rfl, rfl⟩, grammar, if_neg (Ne.symm h.q10), if_neg (by decide),
      if_neg (Ne.symm h.d10), if_neg (fun o => absurd o.1 (by decide)), if_pos (Or.inl rfl)]
    have t : trim data i (n + 1) = (i, n) := by
      rw [trim, if_pos ⟨by omega, lf, by simpa using cr⟩]; rfl
    rw [t]
    simp only [List.length_append, List.length_cons, List.length_nil]
    have : i + ((quoted d.quote f).length + (0 + 1 + 1)) = n + 1 + 1 := by omega
    rw [this]
  | cons g fs ih =>
    intro i row hd
    simp only [writeRow, List.append_assoc, List.cons_append] at hd ⊢
    have after := drop_past hd
    obtain ⟨spans, e, v⟩ := ih g (i + (quoted d.quote f).length + 1)
      (row ++ [(i, i + (quoted d.quote f).length)]) (drop_past (a := [d.delimiter]) after)
    refine ⟨(i, i + (quoted d.quote f).length) :: spans, ?_, by
      rw [List.map_cons, v, value_quoted d data i f _ hd]⟩
    rw [grammar_quoted, grammar, if_neg (Ne.symm h.qd), if_neg (by decide), if_pos rfl, e]
    simp only [List.append_assoc, List.cons_append, List.nil_append, List.length_append,
      List.length_cons]
    have : ∀ k, i + (quoted d.quote f).length + 1 + k = i + ((quoted d.quote f).length + (k + 1)) := by
      intro k; omega
    rw [this]

theorem grammar_write {d : Dialect} (h : d.Distinct) (data : List Byte)
    (rows : List (List (List Byte))) (ne : ∀ r ∈ rows, r ≠ []) : ∀ i,
    data.drop i = write d rows →
      (grammar d data i false i [] (write d rows)).map (·.map (value d data)) = rows := by
  induction rows with
  | nil => intro i _; simp [write, grammar]
  | cons r rows ih =>
    intro i hd
    obtain ⟨f, fs, rfl⟩ := List.exists_cons_of_ne_nil (ne r List.mem_cons_self)
    have split : write d ((f :: fs) :: rows) = writeRow d (f :: fs) ++ write d rows := rfl
    rw [split] at hd ⊢
    obtain ⟨spans, e, v⟩ := grammar_row h data _ f fs i [] hd
    rw [e, List.map_cons, ih (fun r hr => ne r (List.mem_cons_of_mem _ hr)) _ (drop_past hd)]
    simp [v]

/-- Reading what an RFC 4180 writer wrote returns the original rows, whatever
bytes the fields hold: quotes, delimiters and line ends included. -/
@[req "CSV-001"]
theorem parse_write (d : Dialect) (v : Valid d.targets) (rows : List (List (List Byte)))
    (ne : ∀ r ∈ rows, r ≠ []) :
    (parse (write d rows) (expected d.targets (some 0) (write d rows))).map
      (·.map (value d (write d rows))) = rows := by
  rw [parse_correct d v]
  exact grammar_write (distinct_of_valid v) _ rows ne 0 rfl

end Findchars.Csv
