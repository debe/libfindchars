---
title: Speed
description: Measured throughput, what it depends on, and how to measure it.
---

In GB/s, on one core of an i7-11850H (AVX-512) and of an Apple M1 Pro (NEON). Inputs have
10 MB, and 15 % of the bytes match unless the row says otherwise:

| | Rust | Java 25 | Java 27 | Rust | Java 25 | Java 27 |
|---|---:|---:|---:|---:|---:|---:|
| | **AVX-512** | | | **NEON** | | |
| 8 ASCII characters as one target | 3.8 | 3.0 | 2.8 | 1.2 | 0.9 | 0.9 |
| 16 ASCII characters, each its own target | 4.0 | 3.0 | 2.8 | 1.0 | 0.8 | 0.8 |
| 8 ASCII characters, 5 % match | 5.2 | 3.6 | 3.5 | 1.6 | 1.4 | 1.4 |
| 8 ASCII characters, 50 % match | 2.2 | 1.8 | 1.7 | 0.8 | 0.7 | 0.7 |
| `é`, `™` and `€`, 2 % of the text | 3.5 | 3.4 | 3.2 | 1.9 | 2.2 | 2.3 |
| Digits, as a range | 3.4 | 3.6 | 3.5 | 1.1 | 1.0 | 1.0 |
| *8 ASCII characters with a regex* | 0.3 | 0.3 | 0.3 | 0.3 | 0.3 | 0.3 |
| CSV, 5 % of the fields quoted | 1.8 | 1.3 | 1.3 | 1.4 | 0.8 | 0.9 |
| CSV, 50 % quoted | 1.0 | 0.8 | 0.7 | 0.6 | 0.4 | 0.4 |
| *CSV, 5 % quoted, `csv` crate or FastCSV* | 0.8 | 0.5 | 0.5 | 0.8 | 0.5 | 0.5 |

CSV has 10 columns of about 16 bytes, and the test reads every field. FastCSV also turns each
field into a string. The Java numbers are uncertain by up to 10 %.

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
scripts/bench.py
```

This runs the same configurations on the same bytes in Rust and Java, in about 10 minutes, and
prints them as a table. It needs z3, Cargo and a JDK.
