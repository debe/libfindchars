# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project overview

libfindchars finds bytes, ranges and UTF-8 characters in large inputs with SIMD
instructions. Java (`java/`) and Rust (`rust/`) implement the same specification and
follow the same structure. See `README.md` for how it works.

- Java: `java/CLAUDE.md`
- Rust: `rust/CLAUDE.md`
- Website: `site/README.md`

## Specification

`lean/` is the specification: `@[req "ENGINE-001"]` marks the declaration that states a
requirement, and its doc comment is the text. Most are proved; see `lean/README.md`.
`spec/` holds test files that both languages must reproduce.

## Terms

| Term | Meaning |
|---|---|
| Target | What the user asks for: a set of ASCII bytes, a character, or a range |
| Identity | A target's index in declaration order. Stored in a lane as index + 1; 0 is no match |
| Round | Lookup of the byte `r` places ahead. A character of `n` bytes needs rounds 0 to `n - 1` |
| Class | Bytes that must yield the same value in one round |
| Group | A pair of 16-entry tables plus a clean table, covering some classes of a round |
| Automaton | Rules for states and a stack, run over the matches after the scan and the filter |
| Direct construction | Tables without z3, one bit per rectangle of nibbles: up to 4, 5 or 6 rectangles for 16, 32 or 64 lanes |

## How an engine is built

1. Validate the targets. Overlapping targets are rejected.
2. Derive rounds, classes, characters and ranges.
3. For each round: direct construction, else z3, else split the classes and repeat.
4. Check every table for all 256 bytes, whatever its origin.
5. Rust selects the backend for the CPU. Java loads the scan loop as a hidden class with
   the tables as constants.

## Rules

- SIMD code stays in the vector domain. Writing matches uses a bit mask only to count them
  and to choose a shuffle.
- No branch depends on how many lanes match, except one per 8 matches with 64 lanes.
  Measure such changes on varied text: branch prediction memorises text that repeats.
- An engine is immutable. Everything a scan changes is in `Matches`.
- Error codes `FC001` to `FC013` are the same in both languages and never change meaning.
- A new scan feature needs the oracle test, which compares with a naive search, in both languages.
- Code that `lean/` models needs its proof reviewed when it changes;
  `scripts/lean-sources.py` fails until then.
- `.sentrux/rules.toml` limits dependencies between modules and complexity.

Releases: `.claude/skills/release/`. Benchmarks: `.claude/skills/benchmarks/`.
