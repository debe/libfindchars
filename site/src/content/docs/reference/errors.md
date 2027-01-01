---
title: Errors
description: Every error code of libfindchars, its cause and its remedy.
---

Only building an engine can fail. Searching cannot. Every message starts with a code that never changes its meaning: `BuildError::code()` in Rust, `BuildException.code()` in Java.

<h2 id="fc001">FC001: No targets</h2>

The builder has no targets.

**Remedy:** Declare at least one.

<h2 id="fc002">FC002: Too many targets</h2>

More than 255 targets.

**Remedy:** Put bytes that you do not need to tell apart into one byte set.

<h2 id="fc003">FC003: Duplicate name</h2>

Two targets have the same name.

**Remedy:** Give each its own name.

<h2 id="fc004">FC004: Empty target</h2>

A byte set without bytes, or a range that ends before it starts.

**Remedy:** Add a byte, or swap the ends of the range.

<h2 id="fc005">FC005: Not ASCII</h2>

A byte set contains a byte of 0x80 or above.

**Remedy:** Use a character target for a character, or a range of one value for a raw byte.

<h2 id="fc006">FC006: Overlap</h2>

Two targets match the same byte or character. The message names both and what they share.

**Remedy:** Remove it from one of them, or split the range around it: `0` to `4` and `6` to `9` next to `5`.

<h2 id="fc007">FC007: Unknown target</h2>

The filter for quotes or an automaton names a target that was not declared.

**Remedy:** Check the spelling.

<h2 id="fc008">FC008: Unsupported backend</h2>

A backend or vector size was forced that this CPU or the library does not support.

**Remedy:** Leave it out. The fastest supported one is chosen.

<h2 id="fc009">FC009: z3 is missing</h2>

The configuration needs z3, and none was found.

**Remedy:** Install it, set `FINDCHARS_Z3`, or build from saved tables. See [Without z3](../../guides/without-z3/).

<h2 id="fc010">FC010: z3 failed</h2>

z3 ran, but its answer could not be used.

**Remedy:** Set `FINDCHARS_SMT_DUMP` to a directory. It receives every script and answer, which are what a bug report needs.

<h2 id="fc011">FC011: Tables do not fit</h2>

Saved tables are damaged, or belong to another configuration.

**Remedy:** Save them again with `solve_tables` (Java: `solveTables`), from the configuration that uses them.

<h2 id="fc012">FC012: Vector API not enabled</h2>

Java only: the JDK's Vector API is an incubator module, which is off by default.

**Remedy:** Start java with `--add-modules jdk.incubator.vector`. In Maven, also add it to the `argLine` of Surefire.

<h2 id="fc013">FC013: Invalid automaton</h2>

The rules of an [automaton](../../guides/automata/) contradict each other, lead to a state without rules, or are too many. The message names the rule.

**Remedy:** Fix that rule. A state needs at least one rule; `otherwise` is enough.
