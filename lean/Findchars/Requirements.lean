import Findchars.Csv
import Findchars.Prefix

/-!
# The remaining requirements

Most requirements stand next to what they are about. This file holds the main
theorem, those that only tests can check, and the identifiers no longer in use.
-/

namespace Findchars

/-! ## Proved -/

/-- Every engine that builds returns exactly what the reference search returns:
on NEON, AVX2, AVX-512, the portable backend and the JVM at 128, 256 and 512
bits; for every configuration, whatever z3 answers; for every input of any
length, valid UTF-8 or not; with and without the quote filter. -/
@[req "ENGINE-005"]
theorem every_backend_correct :
    Correct Neon.isa ∧ Correct Avx2.isa ∧ Correct Avx512.isa ∧ Correct Portable.isa ∧
    ∀ w (hw : Jvm.Width w) ask targets quote p, build w ask targets quote = .ok p →
      ∃ r : p.rounds.length ≤ 4, ∀ data,
        (Jvm.find p hw r data).map decode = expected targets quote data :=
  ⟨neon_correct, avx2_correct, avx512_correct, portable_correct, fun _ => jvm_correct⟩

/-- A result holds `(i, j)` exactly if target `j` matches at offset `i`: nothing
is missed, and nothing else is reported. -/
@[req "ENGINE-006"]
theorem mem_spec {targets : List Target} (v : Valid targets) (data : List Byte) (i j : Nat) :
    (i, j) ∈ spec targets data ↔
      i < data.length ∧ ∃ h : j < targets.length, targets[j].matchesAt data i = true := by
  simp only [spec, List.mem_filterMap, List.mem_range, Option.map_eq_some_iff]
  constructor
  · rintro ⟨i', hi, j', hj, e⟩
    obtain ⟨rfl, rfl⟩ := Prod.mk.inj e
    obtain ⟨h, m, _⟩ := List.findIdx?_eq_some_iff_getElem.mp hj
    exact ⟨hi, h, m⟩
  · rintro ⟨hi, h, m⟩
    refine ⟨i, hi, j, ?_, rfl⟩
    cases e : targets.findIdx? (·.matchesAt data i) with
    | none =>
      have := List.findIdx?_eq_none_iff.mp e _ (List.getElem_mem h)
      rw [m] at this; cases this
    | some k =>
      obtain ⟨hk, mk, _⟩ := List.findIdx?_eq_some_iff_getElem.mp e
      rw [match_unique v data i k j hk h mk m]

/-! ## Tested: engine -/

/-- A target's identity is its index in declaration order. It does not depend on
the CPU or the solver. Names and identities translate both ways. -/
@[req "ENGINE-002"]
def identity : Tested where
  rust := ["engine_003_identities_follow_declaration_order"]
  java := ["engine003IdentitiesFollowDeclarationOrder"]

/-- Results are reusable: each scan replaces the previous matches, and storage
grows when needed. -/
@[req "ENGINE-008"]
def reuse : Tested where
  rust := ["engine_010_storage_grows_and_is_replaced"]
  java := ["engine010StorageGrowsAndIsReplaced"]

/-- An engine has 1 to 255 targets with distinct names. Invalid configurations
fail to build with a stable code, `FC001` to `FC012`, which never changes
meaning. -/
@[req "ENGINE-012"]
def limits : Tested where
  rust := ["engine_012_invalid_configurations_are_rejected", "engine_016_overlaps_are_rejected"]
  java := ["engine012InvalidConfigurationsAreRejected", "engine016OverlapsAreRejected"]

/-- An engine is immutable, so threads can share it. Everything a scan changes is
in its `Matches`. -/
@[req "ENGINE-014"]
def shareable : Tested where
  rust := ["engine_014_one_engine_serves_many_threads"]
  java := ["engine014OneEngineServesManyThreads"]

/-- The fastest backend that the CPU supports is used. Asking for one that cannot
run fails to build. -/
@[req "ENGINE-017"]
def backendChoice : Tested where
  rust := ["engine_017_unsupported_backends_are_rejected"]
  java := ["engine017UnsupportedVectorSizesAreRejected"]

/-- Offsets are exact beyond 4 GiB. -/
@[req "ENGINE-018"]
def offsets : Tested where
  rust := ["offsets_beyond_4_gib"]
  java := ["engine018OffsetsBeyond4GiB"]

/-! ## Tested: solver -/

/-- Building always ends. Each z3 query has a time limit, enforced even if the
process does not respond. "No solution", "gave up", "z3 is missing" and
"z3 answered nonsense" are told apart. -/
@[req "SOLVE-002"]
def boundedSolving : Tested where
  rust := ["solve_002_an_unresponsive_process_is_stopped", "solve_002_failures_are_distinguished",
    "solve_002_missing_solver_is_reported_only_when_needed"]
  java := ["solve002AnUnresponsiveProcessIsStopped", "solve002FailuresAreDistinguished",
    "solve002MissingSolverIsReportedOnlyWhenNeeded"]

/-- z3 is a separate program that reads an SMT-LIB 2 script. Rust and Java write
the same bytes. `FINDCHARS_Z3` names the program, `FINDCHARS_SMT_DUMP` a
directory for scripts and replies. -/
@[req "SOLVE-007"]
def smtLib : Tested where
  rust := ["solve_007_scripts_match_the_shared_files"]
  java := ["solve007ScriptsMatchTheSharedFiles"]

/-- Solved tables can be saved as text and loaded by either language, so that
machines without z3 can build every configuration. Loaded tables pass the same
check as solved ones. Tables that do not fit are rejected. -/
@[req "SOLVE-008"]
def savedTables : Tested where
  rust := ["solve_008_tables_round_trip", "solve_008_tables_are_shared_with_java",
    "solve_008_damaged_tables_never_give_wrong_matches"]
  java := ["solve008TablesRoundTripAndDetectChanges", "solve008TablesAreSharedWithRust",
    "solve008DamagedTablesNeverGiveWrongMatches"]

/-! ## Tested: filters -/

/-- A custom filter sees every chunk once, in order, without padding, before
positions are extracted. A lane it clears is not reported. -/
@[req "VPA-001"]
def customFilter : Tested where
  rust := ["vpa_custom_filter_state_spans_chunks_but_not_scans"]
  java := ["vpaFilterStateSpansChunksButNotScans"]

/-- A filter has eight 64-bit words of state per scan, zero at the start. -/
@[req "VPA-002"]
def filterState : Tested where
  rust := ["vpa_custom_filter_state_spans_chunks_but_not_scans"]
  java := ["vpaFilterStateSpansChunksButNotScans"]

/-! ## Tested: CSV -/

/-- Delimiter and quote can be any two different ASCII bytes except CR and LF.
Defaults: comma and double quote. -/
@[req "CSV-005"]
def dialects : Tested where
  rust := ["csv_005_006_other_delimiter_and_quote", "csv_005_conflicting_bytes_are_rejected"]
  java := ["csv005And006OtherDelimiterAndQuote", "csv005ConflictingBytesAreRejected"]

/-- The first row can be a header. It is then no data row, and columns can be
found by name. -/
@[req "CSV-007"]
def header : Tested where
  rust := ["csv_007_header"]
  java := ["csv007Header"]

/-- Parsing copies no field. A value is copied only when it has doubled quotes
or is turned into text that needs it. -/
@[req "CSV-008"]
def zeroCopy : Tested where
  rust := ["csv_008_009_values_are_borrowed_unless_unescaping"]
  java := ["csv008And009RawFieldsAreSlicesOfTheInput"]

/-! ## Tested: performance -/

/-- Goal, not guarantee: one core scans ASCII for 4 to 8 characters at 1.5 GB/s,
mixed UTF-8 at 1 GB/s, and doubling the targets does not halve the speed. -/
@[req "PERF-001"]
def scanSpeed : Tested where
  rust := ["sweep_ascii_count", "sweep_density", "sweep_range", "sweep_utf8"]
  java := ["SweepBenchmark"]

/-- Goal, not guarantee: one core parses CSV at 0.5 GB/s, and the quote filter
costs less than 10% of a scan. -/
@[req "PERF-003"]
def csvSpeed : Tested where
  rust := ["csv_sweep_columns", "csv_sweep_quotes", "csv_sweep_field_len"]
  java := ["CsvSweepBenchmark"]

/-- A scan allocates nothing, except to grow storage. -/
@[req "PERF-008"]
def noAllocation : Tested where
  rust := ["perf_008_no_allocation_when_warm"]
  java := ["perf008NoAllocationWhenWarm"]

/-! ## No longer in use -/

/-- Identifiers of the 0.x specification that are not used again, and where
their content went. -/
def retired : List (String × String) := [
  ("ENGINE-009", "ENGINE-008"), ("ENGINE-011", "SOLVE-004"), ("ENGINE-013", "ENGINE-005"),
  ("SOLVE-006", "dropped: SOLVE-001 makes every answer safe"),
  ("UTF8-001", "ENGINE-005"), ("UTF8-002", "ENGINE-010"), ("UTF8-004", "UTF8-003"),
  ("UTF8-005", "UTF8-003"), ("UTF8-006", "UTF8-003"), ("UTF8-007", "ENGINE-016"),
  ("UTF8-008", "ENGINE-005"), ("UTF8-009", "ENGINE-001"), ("UTF8-010", "ENGINE-016"),
  ("UTF8-011", "ENGINE-005"), ("UTF8-012", "PERF-001"), ("UTF8-013", "ENGINE-005"),
  ("VPA-006", "VPA-001"), ("VPA-007", "ENGINE-005"),
  ("VPA-008", "dropped: an engine has one filter"), ("VPA-009", "VPA-002"),
  ("VPA-010", "PERF-003"),
  ("COMP-001", "dropped: no templates"), ("COMP-002", "dropped: no templates"),
  ("COMP-003", "dropped: no templates"), ("COMP-004", "dropped: no templates"),
  ("COMP-005", "ENGINE-005"), ("COMP-006", "dropped: no templates"),
  ("CSV-004", "PERF-003"), ("CSV-006", "CSV-005"), ("CSV-010", "CSV-002"),
  ("CSV-011", "PERF-008"), ("CSV-012", "CSV-002"), ("CSV-013", "CSV-002"),
  ("CSV-014", "CSV-002"), ("PERF-002", "PERF-001"), ("PERF-004", "PERF-001"),
  ("PERF-005", "PERF-001"), ("PERF-006", "PERF-001"), ("PERF-007", "PERF-003")]

end Findchars
