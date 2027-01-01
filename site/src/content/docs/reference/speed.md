---
title: Speed
description: Measured throughput, what it depends on, and how to measure it.
---

In GB/s, on one core of an i7-11850H (AVX-512) and of an Apple M1 Pro (NEON). Inputs have
10 MB, and 15 % of the bytes match unless the row says otherwise:

| | Rust | Java 25 | Java 27 | Rust | Java 25 | Java 27 |
|---|---:|---:|---:|---:|---:|---:|
| | **AVX-512** | | | **NEON** | | |
| 8 ASCII characters as one target | 6.6 | 3.7 | 4.0 | 2.6 | 1.6 | 1.5 |
| 16 ASCII characters, each its own target | 6.6 | 3.5 | 4.1 | 2.3 | 1.4 | 1.4 |
| 8 ASCII characters, 5 % match | 14.5 | 5.5 | 6.4 | 1.8 | 1.3 | 1.2 |
| 8 ASCII characters, 50 % match | 3.5 | 2.6 | 2.9 | 2.7 | 1.6 | 1.6 |
| `é`, `™` and `€`, 2 % of the text | 5.3 | 3.2 | 3.2 | 2.0 | 1.6 | 1.6 |
| Digits, as a range | 7.0 | 4.5 | 5.0 | 2.6 | 1.6 | 1.6 |
| *8 ASCII characters with a regex* | 0.3 | 0.3 | 0.3 | 0.3 | 0.3 | 0.3 |
| CSV, 5 % of the fields quoted | 2.2 | 1.6 | 1.5 | 1.3 | 0.8 | 0.7 |
| CSV, 50 % quoted | 1.2 | 0.8 | 0.8 | 0.7 | 0.5 | 0.6 |
| *CSV, 5 % quoted, `csv` crate or FastCSV* | 0.7 | 0.5 | 0.5 | 0.8 | 0.6 | 0.5 |

CSV has 10 columns of about 16 bytes, and the test reads every field. FastCSV also turns each
field into a string. The Java numbers are uncertain by up to 10 %.

## What it depends on

- **How many bytes match.** Every position has to be stored, always 8 at a time. That way the CPU
  has little to guess, which matters most for irregular text. Without AVX-512, this costs speed if
  matches are rare or come at strictly regular distances: on NEON, Java finds rare characters
  about 25 % slower than with a plain loop.
- **The number of [shuffle groups](../../how-it-works/groups/).** Merge targets that mean the same.
- **Characters that are not ASCII**, if they occur in most vectors.
- **The CPU.** AVX-512 handles 64 bytes per step and moves all matches together with one instruction. NEON handles 16 and uses a table for that.

## In your code

- Build the engine once, not per input.
- Use one `Matches` per thread, again and again.
- In Java, avoid the `Match` objects in hot loops: use `matches.position(i)` and `matches.target(i)`.
- In Java, the first searches run in the interpreter and are slow. Measure after a warm-up.

## Measure it

```bash
scripts/bench.py
```

This runs the same configurations on the same bytes in Rust and Java, in about 20 minutes, and
prints them as a table. It needs z3, Cargo and a JDK.
