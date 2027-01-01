# Specification and proofs

This is the specification of libfindchars, in Lean 4. `@[req "ENGINE-001"]` marks
the declaration that states a requirement; its doc comment is the text.

```bash
lake build                                    # check all proofs, seconds
lake exe audit                                # list requirements, check axioms and tests
lake exe corpus ../spec/corpus/{scan,automaton}.txt  # rewrite the shared test cases
python3 ../scripts/lean-sources.py            # has modelled code changed?
```

There are no dependencies.

## What is proved

| Theorem | Statement |
|---|---|
| `every_backend_correct` | An engine that builds returns exactly what a naive search returns: on NEON, AVX2, AVX-512, the portable backend and the JVM at 128, 256 and 512 bits, for every configuration and every input |
| `every_automaton_correct` | With an `Automaton`, it returns what the rules say when read one byte at a time, and ends at the same offset |
| `vpa_correct` | The rules can express every deterministic visibly pushdown automaton, up to 1024 levels |
| `match_iff_occurs` | In valid UTF-8, a character matches exactly where it occurs in the text |
| `lookup_correct` | Tables that pass the 256-byte check classify every byte correctly, wherever they came from |
| `solveRound_solves` | Solving always ends, and its tables pass the check, whatever z3 answers |
| `parse_correct` | The CSV walk returns the rows and fields of a byte-by-byte grammar |
| `parse_write` | Reading what an RFC 4180 writer wrote returns the original rows |

## What is trusted

- Lean's kernel and its three standard axioms. `sorry` and `native_decide` are rejected.
- The definition of each instruction in `Rust/` and `Java/`.
  Rust tests the same laws on the real CPU (`kernel/laws.rs`).
- That the Lean model matches the Rust and Java code. It was written by hand.
  `scripts/lean-sources.py` fails when modelled code changes, and both languages
  reproduce results computed by Lean (`spec/corpus/`).
- rustc, LLVM, HotSpot and the CPU. For Java also the class loading that turns the
  tables into constants.

Not modelled: custom filters, the names of targets and states, error messages, saved-table parsing and the text of the
SMT script. Tests cover these.

## Where to look

| Module | Content |
|---|---|
| `Spec`, `Config`, `Utf8` | What a scan must return, and which configurations are valid |
| `Tables`, `Needs`, `Derive`, `Solve` | From targets to checked tables |
| `Plan`, `Bits`, `Engine` | What an engine executes, lane by lane, and that it finds the targets |
| `Pack` | Writing matches 8 at a time: none is lost, and none is written out of bounds |
| `Vpa/` | The quote filter as an automaton (`Automaton`), as a rule about matches (`Quotes`), `PrefixScan`, and any automaton given as rules (`Pushdown`) |
| `Rust/` | The scan loop for any instruction set that obeys a list of laws (`Loop`), and the instruction sets |
| `Java/` | The scan loop on the Vector API |
| `Correct` | The main theorem: Rust and Java return what the naive search returns |
| `Csv` | The CSV parser |
| `Tested` | Requirements that only tests check |
