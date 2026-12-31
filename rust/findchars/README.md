# findchars

Finds sets of bytes and UTF-8 characters in large inputs with SIMD instructions
(AVX-512, AVX2, NEON). For tokenizers and parsers that need every comma, quote
and newline of an input in one pass.

```rust
use findchars::{Engine, Matches};

let engine = Engine::builder()
    .bytes("separator", b",;")
    .char("euro", '€')
    .range("digit", b'0'..=b'9')
    .build().unwrap();

let mut matches = Matches::new(); // reuse it for the next input
for m in engine.find("a,5€".as_bytes(), &mut matches) {
    println!("{} at {}", engine.name(m.target), m.position);
}
```

- **No dependencies**, no build script. Rust 1.94 or newer.
- **Build once, scan often.** An `Engine` is immutable and can be shared between threads.
- **Same result everywhere**: targets are numbered in declaration order, and every
  backend returns what a byte-by-byte search would.
- **Verified**: every lookup table is checked for all 256 bytes before use, and the
  scan loop is modelled and proved correct in Lean.

## When you need z3

Small configurations build on their own. Larger ones need the
[z3](https://github.com/Z3Prover/z3) program **while building the engine**, not
while scanning. If it is missing, the error says so. Your options:

| Option | How |
|---|---|
| Install it | `brew install z3`, `apt install z3` or `pip install z3-solver` |
| Name its path | `FINDCHARS_Z3=/path/to/z3` |
| Avoid it in production | Save `builder.solve_tables()?.to_string()` once, then `builder.tables(saved.parse()?)` |

## Which crate?

| You need | Use |
|---|---|
| The next occurrence of 1 to 3 bytes | `memchr` |
| Words or patterns | `aho-corasick`, `regex` |
| Every occurrence of many bytes, characters or ranges, told apart | `findchars` |
| CSV | [`findchars-csv`](https://crates.io/crates/findchars-csv) |

[Documentation](https://docs.rs/findchars) ·
[Website](https://debe.github.io/libfindchars/) · Apache-2.0
