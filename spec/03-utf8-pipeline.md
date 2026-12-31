# 03 — UTF-8 Pipeline

This document specifies the UTF-8 detection pipeline: ASCII fast path, lead byte classification, multi-byte gating for 2/3/4-byte sequences, boundary handling, range operations, and platform-adaptive decode.

---

## ASCII Fast Path

#### UTF8-001: ASCII Fast Path

**Priority:** MUST

A chunk whose bytes are all below 0x80 cannot contain the first byte of a multi-byte character, so the multi-byte rounds are skipped for it.

**Acceptance Criteria:**
1. Skipping gives the same result as the full pipeline

**Test derivation:** Place multi-byte characters next to pure-ASCII chunks, including characters that begin in a chunk's last lanes.

---

## Classification

#### UTF8-002: Rounds

**Priority:** MUST

A character of n bytes is matched in n rounds. Round r looks up the input shifted by r bytes, using tables whose classes are the distinct bytes that configured characters have at position r. Each such byte gets a distinct non-zero **round value**. Round 0 also holds the byte sets, whose values are their stored identities.

Rounds have separate tables, so their values are independent of each other. This replaces the separate lead-byte classification of earlier versions, which was redundant: equality with the round-0 value already identifies the first byte exactly.

**Acceptance Criteria:**
1. Within a round, distinct bytes have distinct values
2. In round 0, no character's round value equals the stored identity of a byte set

**Test derivation:** Inspect the rounds of random configurations.

---

## Multi-Byte Gating

#### UTF8-003: Multi-Byte Gating

**Priority:** MUST

A character matches at a lane exactly when all n round lookups equal its round values. The lane then receives the character's stored identity. Round-0 values at bytes of 0x80 and above are intermediate results and are removed.

**Acceptance Criteria:**
1. A match requires the complete byte sequence
2. A first byte without its continuation reports nothing
3. A byte sequence cut off by the end of input reports nothing

**Test derivation:** Every proper prefix and every single-byte corruption of configured characters.

---

#### UTF8-004: 2-Byte Codepoint Detection

**Priority:** MUST

Codepoints in the range U+0080 through U+07FF are encoded as 2-byte UTF-8 sequences (lead byte 0xC0–0xDF + 1 continuation byte). The engine detects these by matching the lead byte through the shuffle matrix, then gating with the 2-byte lead classification.

**Acceptance Criteria:**
1. Codepoints like U+00E9 (e with acute, `0xC3 0xA9`) are detected
2. The match position is the byte offset of the lead byte
3. The literal matches the assigned value for the codepoint

**Test derivation:** Encode several 2-byte codepoints in a buffer, verify detection at correct positions.

---

#### UTF8-005: 3-Byte Codepoint Detection

**Priority:** MUST

Codepoints in the range U+0800 through U+FFFF are encoded as 3-byte UTF-8 sequences. Detection and gating follow the same pattern as 2-byte, using the 3-byte lead classification.

**Acceptance Criteria:**
1. Codepoints like U+2122 (trademark, `0xE2 0x84 0xA2`) are detected
2. Match position is the lead byte offset

**Test derivation:** Encode several 3-byte codepoints, verify detection.

---

#### UTF8-006: 4-Byte Codepoint Detection

**Priority:** MUST

Codepoints in the range U+10000 through U+10FFFF are encoded as 4-byte UTF-8 sequences. Detection uses 4-byte lead classification gating.

**Acceptance Criteria:**
1. Codepoints like U+1F600 (grinning face, `0xF0 0x9F 0x98 0x80`) are detected
2. Match position is the lead byte offset

**Test derivation:** Encode several 4-byte codepoints (emoji), verify detection.

---

#### UTF8-007: Shared Lead Bytes

**Priority:** MUST

Multiple codepoints sharing the same lead byte value are distinguished correctly. The shuffle matrix solves for each unique lead byte; gating and continuation byte analysis differentiate the codepoints.

**Acceptance Criteria:**
1. Two codepoints with the same lead byte (e.g., U+00E9 and U+00F1, both with lead `0xC3`) are each detected with their own literal
2. No cross-contamination between codepoints sharing a lead byte

**Test derivation:** Configure an engine with two codepoints sharing a lead byte, verify independent detection.

---

#### UTF8-008: Boundary Spanning

**Priority:** MUST

Multi-byte codepoints whose bytes span a chunk boundary are handled correctly. The engine must not miss or duplicate matches at boundaries.

**Acceptance Criteria:**
1. A 2-byte codepoint split across chunks (lead in chunk N, continuation in chunk N+1) is detected exactly once
2. Same for 3-byte and 4-byte codepoints
3. No false matches at the boundary

**Test derivation:** Position multi-byte codepoints at `vectorByteSize - 1`, `vectorByteSize - 2`, and `vectorByteSize - 3` offsets, verify correct detection.

---

## Range Operations

#### UTF8-009: Range Operations

**Priority:** MUST

A byte range `[from, to]` is matched via compare-and-mask, not through the nibble matrix. All bytes `b` where `from <= b <= to` match with the range's literal. Bytes outside the range produce zero.

**Acceptance Criteria:**
1. All bytes in `[from, to]` match with the correct literal
2. Bytes at `from - 1` and `to + 1` do not match
3. Range detection works alongside nibble-matrix detection in the same engine

**Test derivation:** Configure an engine with both a range and shuffle targets, verify both work correctly.

---

## Combining Results

#### UTF8-010: Combined Results

**Priority:** MUST

Results of groups, characters and ranges are combined with bitwise OR. Because targets do not overlap ([ENGINE-016]), at most one of them is non-zero in any lane, so OR never mixes identities.

**Acceptance Criteria:**
1. Every reported identity belongs to the target that matches at that offset

**Test derivation:** Random configurations mixing all three target kinds.

---

## Decode

#### UTF8-011: Platform-Adaptive Decode

**Priority:** MUST

Match positions are extracted from the result vector into the storage buffers. The extraction method is platform-dependent: compress instructions (AVX-512 `VPCOMPRESSB`) where available, scalar fallback elsewhere. The choice of decode strategy does not affect correctness.

**Acceptance Criteria:**
1. On AVX-512: compress-based decode produces correct results
2. On AVX2/NEON: fallback decode produces correct results
3. Both decode paths produce identical match output for the same input

**Test derivation:** Run the same test suite on platforms with different decode capabilities, compare results.

---

#### UTF8-012: Fast Rejection

**Priority:** SHOULD

Chunks with no matches (all zeros in the result vector) are skipped with zero decode cost. A single-instruction check (e.g., `anyTrue()`) gates the decode path.

**Acceptance Criteria:**
1. Empty chunks do not invoke the decode loop
2. This check maps to a single vector comparison instruction where possible

**Test derivation:** Profile engine on sparse input (few matches), verify decode is not invoked for empty chunks.

---

## Input Contract

#### UTF8-013: Well-Formedness Contract

**Priority:** MUST

libfindchars **detects** configured characters in a byte stream that is *assumed* to be well-formed UTF-8. It does **not** validate, and must not be relied upon to reject malformed input. This is a deliberate design choice: validation would cost work on every byte of the fast path, and callers that need it generally already have it upstream.

Concretely, and by construction of the high-nibble classification in [UTF8-002]:

- `0xC0` and `0xC1` classify as 2-byte leads, so overlong forms are not rejected
- `0xF5`–`0xF7` classify as 4-byte leads, so codepoints above U+10FFFF are not rejected
- `0xF8`–`0xFF` also classify as 4-byte leads, though they can never begin a sequence
- `0xED` is an ordinary 3-byte lead, so UTF-16 surrogates are indistinguishable
- Continuation bytes are never range-checked

What is guaranteed on malformed input is *predictability*, not rejection: detection is byte-pattern matching gated on lead class, so a match is reported exactly where a configured character's byte sequence occurs, and nowhere else.

The **builder** boundary is stricter than the scan path. A configured codepoint must be a Unicode scalar value — at most U+10FFFF and not a surrogate — and implementations must reject anything else rather than silently encoding it as a different character.

**Acceptance Criteria:**
1. Scanning malformed input (truncated sequences, stray continuations, overlong forms, surrogate encodings, `0xF5`–`0xFF`) produces no match unless a configured character's exact byte sequence occurs
2. All SIMD backends agree with the scalar reference on such input
3. Configuring a surrogate or a codepoint above U+10FFFF is rejected at build time in every implementation
4. The classification contract above is pinned by test, so making the engine a validator becomes a deliberate change rather than a silent one

**Test derivation:** Fuzz with deliberately malformed byte patterns interleaved with genuine codepoints, comparing every backend against an exact occurrence-scan oracle. Separately, assert that the builder rejects surrogates and out-of-range codepoints.

---
