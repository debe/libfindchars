/// Finds bytes and characters in large inputs with SIMD instructions.
///
/// You name the bytes, characters and byte ranges you care about; an
/// [Engine][org.knownhosts.libfindchars.Engine] reports where each one occurs.
/// It is meant for tokenizers and parsers that need every structural character
/// of an input: all commas, quotes and newlines, in one pass.
///
/// Things to know:
///
/// - **Run with `--add-modules jdk.incubator.vector`.** The JDK's Vector API is
///   still incubating. Without the option, building an engine fails with a
///   message that says so.
/// - **Build once.** Building solves for lookup tables and is slow; scanning is
///   fast. An engine can be shared between threads.
/// - **Large target sets need z3 when building.** Without the `z3` program you
///   get an error that explains the options. To avoid z3 in production, save the
///   solved [Tables][org.knownhosts.libfindchars.Tables].
/// - **Targets must not overlap.** `5` and `0` to `9` in one engine is an error.
/// - **Identities are positions.** The first declared target is 0, on every CPU.
/// - **No validation.** Input that is not UTF-8 is searched for the same bytes.
package org.knownhosts.libfindchars;
