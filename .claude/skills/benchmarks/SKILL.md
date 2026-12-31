---
name: benchmarks
description: Measure the throughput of libfindchars in Rust (Criterion) and Java (JMH), compare a change with main, or update the numbers in the README and on the website. Use when benchmarking or when a change could cost speed.
---

# Benchmarks

```bash
scripts/bench.py --quick                              # does everything run? about a minute, no result
scripts/bench.py --java JDK25 JDK27 --save new.json   # one table in GB/s, about 20 minutes
```

Rust and Java run the same configurations on the same bytes: `scan` and `csv` in
`rust/findchars-bench/benches/`, `ScanBenchmark` and `CsvBenchmark` in
`java/libfindchars-bench/`. Change both together; a test compares the inputs.

One configuration only:

```bash
cd rust && cargo bench -p findchars-bench --bench scan -- findchars/set-8-15
java -jar java/libfindchars-bench/target/libfindchars-bench-*.jar ScanBenchmark.findchars -p config=set-8-15
```

## For a result that counts

- One benchmark at a time, nothing else busy. On Linux, set the CPU governor to
  `performance` and restore it afterwards.
- z3 on the PATH; `each-16-15` needs it.
- Compare two versions on the same machine, one after the other. Repeat a difference
  below 5 % before you believe it. Rows marked `~` are too noisy.

The numbers are written in `README.md` and `site/src/content/docs/reference/speed.md`,
with the machine they come from.
