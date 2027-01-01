import { pages, reply, SITE, slug } from "../markdown.js";
export const GET = async () => reply(`# libfindchars

> Finds every occurrence of ASCII bytes, byte ranges and UTF-8 characters in large inputs with SIMD, and tells which target each one is. For Rust (crates findchars, findchars-csv) and Java 25+ (org.knownhosts:libfindchars, libfindchars-csv).

Rust:

\`\`\`rust
use findchars::{Engine, Matches};
let engine = Engine::builder()
    .bytes("separator", b",;")          // any of these ASCII bytes
    .char("euro", '€')                  // one character
    .range("digit", b'0'..=b'9')        // a range of bytes
    .build()?;                          // findchars::BuildError
let mut matches = Matches::new();       // reuse for the next input
for m in engine.find(data, &mut matches) { /* m.position: usize, m.target: TargetId */ }
\`\`\`

Java, started with \`--add-modules jdk.incubator.vector\`:

\`\`\`java
import org.knownhosts.libfindchars.*;
Engine engine = Engine.builder()
        .bytes("separator", ",;")
        .character("euro", "€")
        .range("digit", '0', '9')
        .build();                       // unchecked BuildException
Matches matches = new Matches();        // reuse for the next input
for (Match m : engine.find(data, matches)) { /* m.position(): long, m.target(): int */ }
\`\`\`

Rules:

- 1.0 is a new API. Do not use names from 0.x such as Utf8EngineBuilder, MatchStorage or codepoints.
- 1.0.0-rc.1 is not on crates.io or Maven Central yet. See Get started.
- Build an engine once and share it between threads. Use one Matches per thread.
- A target's number is its position in the builder, starting at 0. Positions are byte offsets.
- Targets must not overlap. bytes() accepts only ASCII.
- More than 4 single-byte targets may need the z3 program while building, depending on the CPU. A set such as " \\t\\r\\n" counts as 2. In production, save the tables instead.
- suppress_quoted (Java: suppressQuoted) knows doubled quotes, not backslash escapes.
- For backslash escapes, nesting, strings and comments use .automaton(Automaton::new("start", [Rule::on("state", "target").to("state").push("symbol"), ...])). A target without a rule in the current state stops the scan; matches.ending() says where. See the page Nesting and strings.
- To find only the next occurrence of 1 to 3 bytes, use memchr or String.indexOf instead.
- For CSV use the CSV package. It never needs z3.

## Pages

${(await pages()).map(p => `- [${p.data.title}](${SITE}${slug(p)}/index.md): ${p.data.description}`).join("\n")}

Everything in one file: ${SITE}llms-full.txt
`);
