# 01 — Core Engine

This document specifies the core detection engine: its interface, SIMD chunk processing model, shuffle-based detection, literal encoding, match output semantics, and storage management.

---

## Engine Interface

#### ENGINE-001: Engine Interface

**Priority:** MUST

An engine is built from a list of named **targets** and then scans byte buffers. A target is one of:

- a **byte set**: one or more ASCII bytes (0x00-0x7F) that share one identity,
- a **character**: one Unicode scalar value, matched as its UTF-8 bytes,
- a **range**: all bytes `from..=to`, compared unsigned, anywhere in 0x00-0xFF.

`find(data, matches)` writes every match into a reusable `matches` object. A match is a pair of byte offset and target identity.

The result is defined by a naive search, the **reference semantics** every implementation is measured against: for each offset `i` in ascending order, report `(i, t)` when target `t` matches at `i`. A byte set or range matches when `data[i]` is in it. A character with UTF-8 bytes `c[0..n]` matches when `i + n <= len` and `data[i..i+n] == c`. [ENGINE-016] guarantees at most one such `t`.

**Acceptance Criteria:**
1. For every valid configuration and every input, `find` equals the reference semantics
2. Matches expose their count, offsets and targets, by index and by iteration

**Test derivation:** Compare every backend with a naive search over random configurations and inputs of every length from 0 to several chunks.

---

#### ENGINE-002: Target Identity

**Priority:** MUST

A target's identity is its position in the configuration: the first declared target is 0, the next is 1, and so on. Identities therefore do not depend on the CPU, the vector width or the solver. An engine translates in both directions between identity and name.

Inside a result vector, target `t` is stored as the byte `t + 1`; zero means "no match".

**Acceptance Criteria:**
1. The k-th declared target has identity k on every backend
2. Name-to-identity and identity-to-name lookups are inverse to each other
3. Two targets with the same name are rejected at build time

**Test derivation:** Build the same configuration for every vector width and compare identities.

---

#### ENGINE-003: SIMD Chunk Processing

**Priority:** MUST

Input is processed in chunks of the vector width. The final partial chunk, and any chunk whose look-ahead would leave the buffer, is processed from a zero-padded copy. Padding is never input: no match may be reported at or beyond the input length, even when a target contains the byte 0x00.

**Acceptance Criteria:**
1. Every input length gives correct matches, including lengths next to a multiple of the vector width
2. No read outside the buffer occurs for any length
3. With 0x00 as a target, an input of length n reports no offset >= n
4. Lanes beyond the input are cleared before a chunk filter runs

**Test derivation:** Scan every length from 0 to four vectors with a target set and a range that both contain 0x00.

---

## Detection

#### ENGINE-004: Shuffle-Based Detection

**Priority:** MUST

Each input byte is split into a low nibble (`b & 0x0F`) and a high nibble (`b >> 4`), which index two 16-entry tables `LO` and `HI`. The AND of both lookups, `raw(b) = LO[b & 0x0F] & HI[b >> 4]`, selects an entry of a **clean table** holding the final value: a stored identity, or zero.

One `(LO, HI, CLEAN)` triple is a **shuffle group**. A group's internal values are private to it, because its clean table translates them.

**Acceptance Criteria:**
1. For every byte `b` a group is responsible for, the clean lookup yields the intended value
2. For all other bytes it yields zero
3. Both are checked for all 256 byte values whenever an engine is built ([SOLVE-001])

**Test derivation:** Exhaustively evaluate every group of every built engine.

---

#### ENGINE-005: Detection Correctness

**Priority:** MUST

For every occurrence of a target byte in the input, the corresponding byte offset appears in the match output with the correct literal identifier. No target occurrence is missed.

**Acceptance Criteria:**
1. Every target byte position in the input appears in the match output
2. The literal at each match position equals the expected literal for that target byte
3. Validated against a reference implementation (e.g., regex or linear scan)

**Test derivation:** Generate input with known target positions, compare engine output against reference. Use fuzz testing with random inputs.

---

#### ENGINE-006: No False Positives

**Priority:** MUST

Bytes that are not configured as targets must never produce a non-zero literal in the match output.

**Acceptance Criteria:**
1. The match output contains no positions corresponding to non-target bytes
2. Verified for all 256 possible byte values

**Test derivation:** Generate input containing all 256 byte values, verify only target positions appear in output.

---

#### ENGINE-007: Match Ordering

**Priority:** MUST

Positions in the match view are in strictly ascending order by byte offset.

**Acceptance Criteria:**
1. For all `i` in `[0, size-1)`: `position(i) < position(i+1)`

**Test derivation:** Verify monotonically increasing positions across multiple test inputs.

---

## Storage

#### ENGINE-008: Storage Reuse

**Priority:** MUST

Storage objects are reusable across `find()` calls. Each call overwrites previous results. The caller may pre-allocate storage sized to expected match count.

**Acceptance Criteria:**
1. A single storage object used in two consecutive `find()` calls returns correct, independent results
2. Results from the first call are not visible after the second call

**Test derivation:** Call `find()` twice with different inputs on the same storage, verify each result is correct.

---

#### ENGINE-009: Auto-Growing Storage

**Priority:** MUST

When the number of matches exceeds the current storage capacity, the storage grows automatically. No matches are lost due to capacity limits.

**Acceptance Criteria:**
1. An engine with many matches (exceeding initial capacity) returns all matches
2. Storage capacity increases to accommodate the result

**Test derivation:** Create input with more matches than the default storage size, verify all matches are returned.

---

## Multi-Round and Splitting

#### ENGINE-010: Multi-Round Detection

**Priority:** MUST

When the number of target characters exceeds the capacity of a single shuffle group, multiple detection rounds are used. Each round uses its own LUT pair. Results from all rounds are combined.

**Acceptance Criteria:**
1. An engine with more targets than a single group supports still detects all targets
2. No targets are missed due to round boundaries
3. Positions from different rounds are merged in ascending order

**Test derivation:** Configure an engine with 20+ ASCII targets, verify all are detected correctly.

---

#### ENGINE-011: Auto-Split

**Priority:** MUST

When the constraint solver cannot find a valid LUT pair for a given set of targets, the set is automatically partitioned and each half is solved independently. This is transparent to the caller.

**Acceptance Criteria:**
1. An engine with more targets than a single solve handles (>12 ASCII) still builds successfully
2. Detection correctness is maintained after splitting

**Test derivation:** Build engines with progressively larger target sets, verify successful construction and correctness.

---

## Limits and Platform

#### ENGINE-012: Target Limits

**Priority:** MUST

An engine accepts 1 to 255 targets, because a stored identity is one non-zero byte. The limit is the same on every vector width.

**Acceptance Criteria:**
1. 255 targets are accepted on every width, given a solver
2. 256 targets and an empty configuration are rejected at build time

**Test derivation:** Build at and beyond the limit.

---

#### ENGINE-013: Platform Vector Sizes

**Priority:** MUST

The engine must support at least 128-bit (16-byte) and 256-bit (32-byte) vector widths. 512-bit (64-byte) support is required on platforms that provide it.

**Acceptance Criteria:**
1. Engine builds and runs correctly on 128-bit (ARM NEON)
2. Engine builds and runs correctly on 256-bit (x86 AVX2)
3. Engine builds and runs correctly on 512-bit (x86 AVX-512) where available

**Test derivation:** Run the test suite with different vector species configurations.

---

#### ENGINE-014: Engines Are Shareable

**Priority:** MUST

A built engine is immutable. Any number of threads may call `find` on one engine at the same time, each with its own `matches` object. All mutable working memory belongs to the call or to `matches`.

**Acceptance Criteria:**
1. Concurrent scans of different inputs through one engine give the same results as sequential scans
2. This includes engines with a chunk filter

**Test derivation:** Scan distinct inputs from several threads through one engine and compare with sequential results.

---

#### ENGINE-015: Empty Input

**Priority:** MUST

An empty byte buffer (length 0) produces zero matches. The engine does not crash or allocate unnecessarily.

**Acceptance Criteria:**
1. `find(empty_buffer, storage).size() == 0`
2. No exception or panic

**Test derivation:** Call `find()` with a zero-length buffer, verify size is 0.

---

#### ENGINE-016: Targets Do Not Overlap

**Priority:** MUST

No two targets may match at the same offset. The builder rejects such a configuration and names both targets and the shared byte or character. Without this rule an offset would need two identities, and combining results would report a wrong one.

Two targets overlap when they share a byte (byte sets, ranges, and characters below U+0080), when they are the same character, or when a range contains the first byte of a multi-byte character.

**Acceptance Criteria:**
1. Each case above is rejected with an error naming both targets
2. Characters that merely share some of their bytes are accepted and stay distinguishable, including those with the same length and last byte (U+00E9 and U+01A9)

**Test derivation:** One test per overlap case, plus random configurations compared with a pairwise check.

---

#### ENGINE-017: Backend Selection

**Priority:** MUST

The fastest backend the CPU supports is selected when the engine is built. A caller may request a specific one. A backend the CPU cannot run is rejected at build time and never executed.

**Acceptance Criteria:**
1. Every instruction set extension a backend uses is checked
2. Requesting an unsupported backend returns an error

**Test derivation:** Request every backend and compare acceptance with the CPU's feature flags.

---

#### ENGINE-018: Offsets

**Priority:** MUST

Offsets are exact for every input the platform can address, including inputs larger than 4 GiB.

**Acceptance Criteria:**
1. A match beyond offset 2^32 is reported at its true offset

**Test derivation:** Scan a zero-filled buffer slightly larger than 4 GiB with one target near its end.

---
