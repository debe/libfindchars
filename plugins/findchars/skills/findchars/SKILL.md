---
name: findchars
description: Use libfindchars (Rust crates findchars and findchars-csv, Java artifacts org.knownhosts:libfindchars and libfindchars-csv) to find every occurrence of many bytes, characters or ranges in large inputs with SIMD, or to parse CSV fast. Use when writing a tokenizer, lexer, parser or CSV reader with it, when a build error starts with FC0, or when code uses the old 0.x names Utf8EngineBuilder or MatchStorage.
---

# libfindchars

```rust
use findchars::{Engine, Matches};
let engine = Engine::builder()
    .bytes("separator", b",;")     // any of these ASCII bytes: target 0
    .char("euro", '€')             // one character: target 1
    .range("digit", b'0'..=b'9')   // a range of bytes: target 2
    .build()?;
let mut matches = Matches::new();
for m in engine.find(data, &mut matches) { /* m.position: byte offset, m.target */ }
```

```java
// Run java with --add-modules jdk.incubator.vector
import org.knownhosts.libfindchars.*;
Engine engine = Engine.builder()
        .bytes("separator", ",;").character("euro", "€").range("digit", '0', '9').build();
Matches matches = new Matches();
for (Match m : engine.find(data, matches)) { /* m.position(), m.target() */ }
```

## Decide first

| Need | Use |
|---|---|
| The next occurrence of 1 to 3 bytes | `memchr`, `String.indexOf`. Not this library |
| Words, patterns | `aho-corasick`, regex |
| CSV | `CsvParser` from the CSV package, not an engine of your own |
| Everything else, many occurrences at once | An engine |

## Rules

1. **Build once.** Keep the engine in a static or a field. It is immutable and thread-safe. Give every thread its own `Matches` and reuse it.
2. **Positions are byte offsets**, never indices into a Java `String`. Search the bytes you slice later.
3. **One target per meaning.** Whitespace is one `bytes("space", " \t\r\n")`, not four targets.
4. **Targets must not overlap.** `5` next to `0`–`9` is error FC006; split the range.
5. **`suppress_quoted` / `suppressQuoted` knows doubled quotes only.** For backslash escapes, nesting or comments, as in JSON and TOML, give the engine an `Automaton` of `Rule`s (1024 levels), and check `matches.ending()`. See the guide *Nesting and strings*.
6. **Check the need for z3.** More than 4 single-byte targets need the z3 program while building on Arm, 5 on AVX2, 6 on AVX-512. A set counts once per rectangle in the 16×16 byte grid; `" \t\r\n"` counts twice. For production, commit solved tables: `solve_tables()` / `solveTables()`, then `tables(…)`.
7. **Read the error.** Every message starts with a code and states the remedy.

1.0.0-rc.1 is not on crates.io or Maven Central yet: `cargo add findchars --git https://github.com/debe/libfindchars`, or build `java/` with `./mvnw install -DskipTests`.

## More

Fetch the page you need as Markdown: https://debe.github.io/libfindchars/llms.txt lists them all.
