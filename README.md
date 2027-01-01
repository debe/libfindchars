# libfindchars

[![Build](https://github.com/debe/libfindchars/actions/workflows/build.yml/badge.svg)](https://github.com/debe/libfindchars/actions/workflows/build.yml)
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](LICENSE)

**Finds every comma, quote, newline, `é` or digit of a large input in one pass, and tells
you which one it was.** For tokenizers and parsers, in Java and Rust, with AVX-512, AVX2
and NEON.

[**Documentation with interactive figures**](https://debe.github.io/libfindchars/) ·
[Get started](https://debe.github.io/libfindchars/start/) ·
[What is proved](https://debe.github.io/libfindchars/proofs/) ·
[For coding models](https://debe.github.io/libfindchars/llms.txt)

<a href="https://debe.github.io/libfindchars/how-it-works/">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/scan-dark.png">
  <img alt="Sixteen bytes of text pass through two table lookups and an AND. Four colours mark the commas, quotes, newlines and semicolons." src="docs/images/scan-light.png">
</picture>
</a>

*Both halves of every byte look up a table. Only bits present in both entries remain, and
they name the target. A CPU does this for up to 64 bytes at once.*

> **1.0 is a release candidate** and not yet on crates.io or Maven Central.
> [Get started](https://debe.github.io/libfindchars/start/) shows how to use it from GitHub.
> The old Java preview is under [releases](https://github.com/debe/libfindchars/releases).

## Rust

Rust 1.94 or newer. `cargo add findchars --git https://github.com/debe/libfindchars`

```rust
use findchars::{Engine, Matches};

let engine = Engine::builder()
    .bytes("separator", b",;")
    .char("euro", '€')
    .range("digit", b'0'..=b'9')
    .build()?;

let mut matches = Matches::new(); // reuse it for the next input
for m in engine.find(data, &mut matches) {
    println!("{} at {}", engine.name(m.target), m.position);
}
```

## Java

JDK 25 or newer. Start java with `--add-modules jdk.incubator.vector`.

```java
import org.knownhosts.libfindchars.*;

Engine engine = Engine.builder()
        .bytes("separator", ",;")
        .character("euro", "€")
        .range("digit", '0', '9')
        .build();

Matches matches = new Matches(); // reuse it for the next input
for (Match m : engine.find(data, matches)) {
    System.out.println(engine.name(m.target()) + " at " + m.position());
}
```

## Why this one

- **Proved.** On every backend, an engine returns exactly what a naive search returns, for
  every configuration and input. [Lean checks the proof](lean/README.md) of a model of the
  algorithms, down to single instructions. What stays trusted is written down there.
- **Knows the context.** [Rules with states and a stack](https://debe.github.io/libfindchars/guides/automata/)
  handle nesting, strings, `\"` and comments. The proof covers every set of rules.
- **No dependencies.** Larger configurations need the
  [z3](https://github.com/Z3Prover/z3) program while an engine is built. You can
  [save its result](https://debe.github.io/libfindchars/guides/without-z3/) and ship without it.
- **The same in both languages**: names, numbers, error codes and results.
- **Fast.** GB/s on one core of an i7-11850H (AVX-512), 15 % of the bytes match
  ([more](https://debe.github.io/libfindchars/reference/speed/)):

| | Rust | Java 25 |
|---|---:|---:|
| 8 ASCII characters | 6.6 | 3.7 |
| The same with a regex | 0.3 | 0.3 |
| CSV, every field read | 2.2 | 1.6 |
| The same with the `csv` crate, FastCSV | 0.7 | 0.5 |

A [CSV parser](https://debe.github.io/libfindchars/guides/csv/) comes with it
(`findchars-csv`, `libfindchars-csv`). To find only the next occurrence of one to three
bytes, use `memchr` or `String.indexOf` instead.

## More targets than one table holds

<a href="https://debe.github.io/libfindchars/how-it-works/groups/">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/groups-dark.png">
  <img width="560" alt="Three layers, each a grid of all 256 bytes with a few coloured targets, merge into one result." src="docs/images/groups-light.png">
</picture>
</a>

Tables that recognise many targets are a puzzle, which z3 solves. If one pair of tables is
not enough, several share the work. Every table is checked for all 256 bytes before use.
[Take one apart](https://debe.github.io/libfindchars/how-it-works/tables/).

## Coding agents

Claude Code: `/plugin install findchars --marketplace debe/libfindchars`. Others:
[`llms.txt`](https://debe.github.io/libfindchars/llms.txt) or the
[skill](plugins/findchars/skills/findchars/SKILL.md).

## Contributing

[Rust](rust/CLAUDE.md) · [Java](java/CLAUDE.md) · [Specification and proofs](lean/README.md) ·
[Website](site/README.md) · Apache-2.0
