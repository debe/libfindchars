---
title: Speed
description: Measured throughput, what it depends on, and how to measure it.
---

One core of an i7-11850H with AVX-512, inputs of 10 MB, 15 % of the bytes match:

| | Rust | Java 25 |
|---|---:|---:|
| 8 ASCII characters | 3.3 GiB/s | 2.8 GiB/s |
| CSV, 10 columns, 5 % of the fields quoted | 2.3 GiB/s | not measured |

## What it depends on

- **How many bytes match.** Every position has to be stored.
- **The number of [shuffle groups](../../how-it-works/groups/).** Merge targets that mean the same.
- **Characters that are not ASCII**, if they occur in most vectors.
- **The CPU.** AVX-512 handles 64 bytes per step and has an instruction to extract positions. NEON handles 16.

## In your code

- Build the engine once, not per input.
- Use one `Matches` per thread, again and again.
- In Java, avoid the `Match` objects in hot loops: use `matches.position(i)` and `matches.target(i)`.
- In Java, the first searches run in the interpreter and are slow. Measure after a warm-up.

## Measure it

```bash
cd rust && cargo bench -p findchars-bench --bench sweep --bench csv_sweep -- simd
```

```bash
cd java && ./mvnw package -DskipTests
java -jar libfindchars-bench/target/libfindchars-bench-*.jar SweepBenchmark.simd
```
