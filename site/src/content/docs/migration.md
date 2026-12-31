---
title: From 0.5 to 1.0
description: What changed for users of the Java preview.
---

1.0 is a new API. Nothing of 0.x compiles unchanged, but every concept has a counterpart. Rust was not published before.

| 0.5 | 1.0 |
|---|---|
| `libfindchars-api` and `libfindchars-compiler` | `libfindchars` |
| `Utf8EngineBuilder` | `Engine.builder()` |
| `codepoints("comma", ',')` | `bytes("comma", ",")` |
| `codepoint("euro", 0x20AC)` | `character("euro", "€")` or `character("euro", 0x20AC)` |
| `MatchStorage` | `Matches`, which grows on its own |
| `getLiteralAt(storage, i)`, `getPositionAt(storage, i)` | `matches.target(i)`, `matches.position(i)` |
| Literal bytes from a map | The target's number, in declaration order |
| `VpaKernel` | `PrefixScan`, `suppressQuoted` |
| Z3 through java-smt | The `z3` program, only for larger configurations |

## Check these

- **Numbers.** Matches used to carry a byte chosen by the solver. Two characters could get the same one. Now it is the index of the target, starting at 0.
- **Overlaps.** A byte in two targets, or in a target and a range, is now an [error](../reference/errors/#fc006). It gave wrong results before.
- **NUL.** With NUL as a target, 0.5 reported matches past the end of the input. That is fixed.
- **Flags.** `--enable-preview` is no longer needed. `--add-modules jdk.incubator.vector` still is.
- **GraalVM native images are not supported.** An engine is a class created at run time.
