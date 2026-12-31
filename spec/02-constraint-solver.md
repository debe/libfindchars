# 02 — Constraint Solver

This document specifies the constraint-solving subsystem: the nibble matrix problem formulation, solution existence, group capacity, auto-split recursion, and literal assignment.

The solver's job is to find two 16-entry shuffle LUT vectors whose AND operation uniquely identifies each target character. The spec describes the problem and its constraints — implementations may use any solver (SAT, SMT, brute-force, heuristic) that satisfies these requirements.

---

## Nibble Matrix

#### SOLVE-001: The Table Check

**Priority:** MUST

A group is given **classes**: disjoint, non-empty byte sets, each with the value its bytes must produce. A solution assigns each class an internal value `v` and provides `LO` and `HI`. With `raw(b) = LO[b & 0x0F] & HI[b >> 4]` and vector width `W`, a solution is **valid** when:

1. internal values are distinct and in `[1, W - 1]`
2. `raw(b) == v` for every byte `b` of the class with value `v`
3. `raw(b) & (W - 1)` equals no internal value for any byte `b` outside every class

Condition 3 is masked because `vpermb` and `selectFrom` use only the low `log2(W)` bits of an index. Values outside every class need not be zero: the clean table removes them.

Every solution is checked against these conditions for all 256 bytes before it is used, whatever produced it. Solvers and saved tables are therefore untrusted.

**Acceptance Criteria:**
1. A valid solution makes the group satisfy [ENGINE-004]
2. A corrupted table is rejected

**Test derivation:** Corrupt each table entry in turn; the check must accept only results that still classify all 256 bytes correctly.

---

#### SOLVE-002: Bounded, Distinguishable Failure

**Priority:** MUST

Solving always terminates. Each solver query has a time budget, enforced even when the solver does not respond. The outcomes *no solution exists*, *gave up in time*, *solver unavailable* and *solver answered nonsense* remain distinguishable.

**Acceptance Criteria:**
1. An unresponsive solver is stopped, and building ends with an error or a split
2. Each outcome is reported as itself

**Test derivation:** Replace the solver with stubs that hang, crash, print garbage or return a wrong table.

---

#### SOLVE-003: Direct Construction

**Priority:** MUST

Picture all 256 bytes as a grid of low by high nibbles. Give a bit of the raw value to some low nibbles in `LO` and some high nibbles in `HI`, and the bytes whose raw value has that bit form a **rectangle** of the grid: exactly those columns crossed with those rows.

Each class is divided into disjoint rectangles: high nibbles that occur with the same low nibbles form one. Every rectangle gets its own bit below `W`, and the clean table maps all rectangles of a class to the same value. The result always passes [SOLVE-001].

It handles at most `log2(W)` rectangles in total: 4, 5 or 6 for 16-, 32- and 64-byte vectors. It is tried first and never needs a solver.

**Acceptance Criteria:**
1. Up to `log2(W)` single-byte classes always succeed
2. The set space, tab, CR, LF succeeds at every width (two rectangles)
3. A configuration the construction handles builds without a solver installed

**Test derivation:** Random single-byte sets at the limit for each width, and everyday sets, with no solver available.

---

## Auto-Split

#### SOLVE-004: Solving Order

**Priority:** MUST

For each group: direct construction ([SOLVE-003]), then the solver, then a split into two halves that are each solved by the same steps. A split happens only when the solver found no solution or gave up in time.

When direct construction fails and no solver is available, the build fails. The error states that this configuration needs z3 and how to provide it or avoid it.

**Acceptance Criteria:**
1. Configurations beyond the capacity of one group build when a solver is available
2. Every target byte is covered by exactly one group
3. Without a solver, a configuration that needs one fails with that error rather than silently using more groups

**Test derivation:** Build sets of 1 to 60 targets for each width with a solver; repeat without one.

---

#### SOLVE-005: Split Termination

**Priority:** MUST

Splitting halves the number of classes, so it ends at groups with a single class. A single class that direct construction and the solver both failed to handle has too many rectangles for one group. Its rectangles are spread over several groups, `log2(W)` in each.

**Acceptance Criteria:**
1. Any class, up to all 128 ASCII bytes, is covered by at most two groups
2. Every valid configuration of up to 255 targets builds when a solver is available, even if every query times out

**Test derivation:** Use a solver stub that always answers `unknown` and build large configurations.

---

## Literal Assignment

#### SOLVE-006: Deterministic Output

**Priority:** MAY

Given the same input targets in the same order, the solver may produce the same LUT pair across invocations. Determinism is not required but is desirable for reproducible testing.

**Acceptance Criteria:**
1. If deterministic: two solves with identical input produce identical LUTs
2. If non-deterministic: both solutions are valid per [SOLVE-001]

**Test derivation:** Solve the same target set twice, compare LUT outputs.

---

#### SOLVE-007: SMT-LIB Exchange

**Priority:** MUST

The solver is an external `z3` process that receives an SMT-LIB 2 script on standard input. All implementations produce byte-identical scripts for the same group. `FINDCHARS_Z3` names the executable; otherwise `z3` on `PATH` is used. `FINDCHARS_SMT_DUMP` names a directory that receives every script and reply.

The script states exactly the conditions of [SOLVE-001].

**Acceptance Criteria:**
1. Scripts are identical across implementations
2. No solver library is linked or bundled

**Test derivation:** Compare scripts with files stored in the repository.

---

#### SOLVE-008: Saved Tables

**Priority:** SHOULD

Solutions can be exported for all vector widths as text and supplied when building later, so that a machine without a solver can build any configuration. Supplied tables are checked like any other solution; tables that do not fit the configuration are rejected as stale. The format is shared by all implementations.

**Acceptance Criteria:**
1. An engine built from saved tables behaves identically and starts no solver
2. Tables from one implementation load in the others
3. Stale or corrupted tables are rejected with an error that says how to regenerate them

**Test derivation:** Export in one language and load in the other; change one digit; change the configuration.

---
