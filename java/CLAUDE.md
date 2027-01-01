# Java implementation

Run everything from `java/`. Needs JDK 25; CI also tests 27. On macOS, set
`JAVA_HOME=$(/usr/libexec/java_home -v 25)`.

```bash
./mvnw verify                                            # with z3 on PATH
FINDCHARS_Z3=/nonexistent ./mvnw verify -pl libfindchars,libfindchars-csv
./mvnw -Prelease -Dgpg.skip=true -DskipTests package -pl libfindchars,libfindchars-csv -am
./mvnw install -DskipTests && ./mvnw -pl libfindchars-examples exec:exec \
    -Dexample=org.knownhosts.libfindchars.examples.Tokens   # or Unicode, CsvSum
java -jar libfindchars-bench/target/libfindchars-bench-*.jar ScanBenchmark.findchars
```

The library has no dependencies. z3 is an external program, started only when an
engine is built and direct construction does not suffice.

| Class in `libfindchars` | Role |
|---|---|
| `Engine`, `EngineBuilder`, `Matches`, `Match`, `ChunkFilter`, `PrefixScan`, `Automaton`, `Rule`, `Ending`, `Tables`, `BuildException` | Public API |
| `Target`, `Needs` | Validation; targets to rounds, classes and gates |
| `DirectSolver`, `SmtScript`, `Z3`, `Solver` | Direct construction, SMT-LIB script, z3 process, split |
| `GroupTable` | A solved table and **its check for all 256 bytes** |
| `ScanPlan`, `ScanLoop` | The tables as vectors; the only scan loop |
| `PackTable` | Moves the matches of 8 lanes together |
| `AutomatonTable` | The compiled `Automaton` and its loop over the matches |
| `Scanner` | Loads one `ScanLoop` class per engine |

- Stored lane byte = target index + 1; 0 means no match.
- Changing `ScanLoop` requires rechecking its Lean proof.
- `spec/smt/` and `spec/tables/` hold files shared with Rust, written by the Rust tests.

## Performance of `ScanLoop`

A vector that C2 cannot keep in a register is allocated, which makes a scan 2 to 7
times slower without any test of the results failing. `AllocationTest` detects it.
The class comment lists the rules. Also known:

- A loop variable must not start from a constant such as `ZERO`; use `zero()`.
- Some Vector API calls allocate: `indexInRange` (512 bits, JDK 25),
  `LongVector.reinterpretAsBytes` (JDK 27), `convertShape` in most places. `emit` uses it
  without allocating.
- After changing the library, delete `libfindchars-bench/target` before packaging. The
  shade plugin otherwise reuses the old classes.
