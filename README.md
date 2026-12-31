# libfindchars

[![Build](https://github.com/debe/libfindchars/actions/workflows/build.yml/badge.svg)](https://github.com/debe/libfindchars/actions/workflows/build.yml)
[![License](https://img.shields.io/badge/License-Apache_2.0-blue.svg)](https://www.apache.org/licenses/LICENSE-2.0)

Finds every comma, quote, newline, `é` or digit of a large input in one pass, and
tells you which one it was. For tokenizers and parsers, in **Java** and **Rust**,
with AVX-512, AVX2 and NEON.

> The `main` branch is preparing 1.0. For the published 0.5 Java preview, see the
> [releases](https://github.com/debe/libfindchars/releases).

## Java

JDK 25 or newer. Start java with `--add-modules jdk.incubator.vector`.

```java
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

| Artifact (`org.knownhosts`) | Purpose |
|---|---|
| `libfindchars` | The engine. No dependencies |
| `libfindchars-csv` | Zero-copy CSV parser |

## Rust

Rust 1.94 or newer.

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

| Crate | Purpose |
|---|---|
| [`findchars`](rust/findchars/) | The engine. No dependencies |
| [`findchars-csv`](rust/findchars-csv/) | Zero-copy CSV parser |

## z3

Small configurations build on their own. Larger ones need the
[z3](https://github.com/Z3Prover/z3) program **while building the engine**, not
while scanning. If it is missing, the error says so.

| Option | How |
|---|---|
| Install it | `brew install z3`, `apt install z3` or `pip install z3-solver` |
| Name its path | `FINDCHARS_Z3=/path/to/z3` |
| Avoid it in production | Solve once, commit the tables, build from them. Both languages read the same file |

## How it works

A byte has two halves of four bits. Each half selects an entry of a 16-entry table,
which SIMD instructions do for 16 to 64 bytes at once. The AND of both entries
identifies the byte:

```
',' = 0x2C      low[0xC] & high[0x2]  =  1    comma
'x' = 0x78      low[0x8] & high[0x7]  =  0    nothing
```

- **Finding the tables** is a puzzle: one pair must give every target its value and
  must not mistake any other byte for a target. Small sets have a direct solution,
  z3 finds the others, and large sets are split over several pairs. Every table is
  checked for all 256 bytes before use.
- **Characters** of several bytes use one pair per byte, on shifted copies of the input.
- **Ranges** are two comparisons.
- **Quotes** are handled without a loop over bytes: a running XOR over the quote
  positions marks everything inside them.

## Speed

One core of an i7-11850H (AVX-512), 10 MB inputs, 15 % of the bytes match:

| | Rust | Java 25 |
|---|---:|---:|
| 8 ASCII characters | 3.3 GiB/s | 2.8 GiB/s |
| CSV, 10 columns, 5 % quoted | 2.3 GiB/s | |

Measure it yourself: `cargo bench -p findchars-bench`, or the JMH benchmarks in
`java/libfindchars-bench`.

## Contributing

Build instructions: [Java](java/CLAUDE.md), [Rust](rust/CLAUDE.md).
Specification and proofs: [lean](lean/README.md).

Apache-2.0
