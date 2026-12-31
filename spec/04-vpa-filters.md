# 04 — VPA Filters

This document specifies the Visibly Pushdown Automaton (VPA) chunk filter framework: the filter interface, prefix XOR and prefix sum primitives, carry propagation, zeroing semantics, and working memory contracts.

Chunk filters transform the detection result vector between SIMD detection and position decode. The canonical use case is CSV quote handling: suppressing structural characters that appear inside quoted regions.

---

## Filter Interface

#### VPA-001: Chunk Filter Interface

**Priority:** MUST

A chunk filter receives the result lanes of one chunk, after detection and before positions are extracted, and may clear lanes. A lane holds a stored identity ([ENGINE-002]) or zero. The filter is an ordinary interface implementation; no naming convention or static method is required.

A filter object is shared by all scans of an engine, so it must not hold mutable state of its own. State belongs to the scan ([VPA-002]).

**Acceptance Criteria:**
1. The filter runs once per chunk, in input order
2. It sees only lanes that belong to the input; padding is cleared before it runs
3. Results are identical in all compilation modes

**Test derivation:** A pass-through filter, and a filter that counts matches across chunks.

---

#### VPA-002: Filter State

**Priority:** MUST

Filters may maintain mutable state across chunks within a single `find()` call. State is represented as a fixed-size long array (at least 8 elements). State is reset to zero at the beginning of each `find()` call.

**Acceptance Criteria:**
1. State persists across chunks within one `find()` call
2. State is zeroed before each new `find()` call
3. State array has at least 8 elements

**Test derivation:** Implement a filter that sets state in chunk 0, verify it reads the same state in chunk 1. Verify state is reset between `find()` calls.

---

## Prefix Primitives

#### VPA-003: Prefix XOR

**Priority:** MUST

`prefixXor(vector)` computes the inclusive parallel prefix XOR across all lanes of a byte vector. This produces toggle semantics: if lane 0 is 1, all subsequent lanes flip between 1 and 0. Used for tracking inside/outside quoted regions.

The algorithm uses the Hillis-Steele pattern in O(log2(vectorByteSize)) steps.

**Acceptance Criteria:**
1. For input `[1, 0, 0, 1, 0, ...]`, output is `[1, 1, 1, 0, 0, ...]`
2. For input `[0, 0, 0, ...]`, output is `[0, 0, 0, ...]`
3. For input `[1, 1, 1, ...]`, output is `[1, 0, 1, ...]` (toggling)
4. Computed in O(log2(V)) vector steps, not O(V) scalar steps

**Test derivation:** Test with known prefix XOR patterns, verify output matches expected toggle sequences.

---

#### VPA-004: Prefix Sum

**Priority:** MUST

`prefixSum(vector)` computes the inclusive parallel prefix sum across all lanes of a byte vector, with wrapping two's-complement 8-bit lanes. Used for tracking nesting depth (e.g., bracket counting).

Lanes wrap rather than saturate: the Java implementation uses `ByteVector.add` and the Rust one `wrapping_add`, neither of which clamps. Callers must keep depth within `[-128, 127]` over any single chunk.

The algorithm uses the Hillis-Steele pattern in O(log2(vectorByteSize)) steps.

**Acceptance Criteria:**
1. For input `[1, 0, 1, 0, ...]`, output is `[1, 1, 2, 2, ...]`
2. For input `[1, -1, 1, -1, ...]` (signed bytes), output is `[1, 0, 1, 0, ...]`
3. 8-bit lanes wrap on overflow (two's complement); values beyond `[-128, 127]` are the caller's responsibility
4. Computed in O(log2(V)) vector steps

**Test derivation:** Test with known prefix sum patterns, including a chunk whose running total crosses 127 — the result must match wrapping two's-complement arithmetic.

---

#### VPA-005: Carry Propagation

**Priority:** MUST

A scan over a whole input equals chunk-wise scans connected by a carry. For prefix XOR the carry is the last output lane, and a set carry inverts the next chunk's output. For prefix sum the carry is the last output lane, added to every lane of the next chunk.

**Acceptance Criteria:**
1. For any input and any division into chunks, chunk-wise scanning with carry equals one unbroken scan

**Test derivation:** Compare both on random inputs for every chunk width. This law is also proved in `lean/`, since tests can only sample it.

---

## Filter Semantics

#### VPA-006: Filter Zeroing

**Priority:** MUST

A filter may zero out literal bytes at specific positions in the detection result vector. Zeroed positions are excluded from the match output. This is the mechanism for suppressing matches inside quoted regions, nested structures, etc.

**Acceptance Criteria:**
1. A zeroed position does not appear in the match output
2. Non-zeroed positions are unaffected
3. Zeroing is performed via vector AND with a computed mask

**Test derivation:** Apply a filter that zeros positions 2-5, verify only positions 0-1 and 6+ appear in output.

---

#### VPA-007: No-Op Default

**Priority:** MUST

When no filter is configured, detection results pass through unmodified. The no-op filter adds zero overhead to the detection pipeline.

**Acceptance Criteria:**
1. An engine without a filter produces the same results as one with a no-op filter
2. The no-op path does not execute prefix computations

**Test derivation:** Compare engine output with and without a no-op filter on the same input.

---

#### VPA-008: Filter Composability

**Priority:** MAY

Multiple filters may be chained sequentially, each transforming the result of the previous. This is a future extension; current implementations need only support a single filter.

**Acceptance Criteria:**
1. If supported: filters execute in configured order, each receiving the previous filter's output
2. If not supported: attempting to configure multiple filters produces a clear error

**Test derivation:** Configure two filters, verify they compose correctly (or that the error is clear).

---

## Working Memory

#### VPA-009: Working Memory

**Priority:** MUST

Each scan provides a filter with eight 64-bit state words, zeroed when the scan starts. Filters do not allocate.

**Acceptance Criteria:**
1. State persists between chunks of a scan and never between scans
2. Concurrent scans do not share state

**Test derivation:** Run a stateful filter twice, and from several threads at once.

---

#### VPA-010: Fast Path Skip

**Priority:** SHOULD

When no relevant literals are present in a chunk and no carry exists from the previous chunk, the filter skips prefix computation entirely. This avoids unnecessary work on chunks with no structural characters.

**Acceptance Criteria:**
1. Chunks with no relevant matches and zero carry-in skip prefix computation
2. The fast path produces the same result as the full path (identity)
3. The fast-path check is a single vector comparison

**Test derivation:** Process sparse input where most chunks have no relevant matches, verify prefix computation is skipped.

---
