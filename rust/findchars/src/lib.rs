//! Finds bytes and characters in large inputs with SIMD instructions.
//!
//! You name the bytes, characters and byte ranges you care about; an
//! [`Engine`] reports where each one occurs. It is meant for tokenizers and
//! parsers that need every structural character of an input: all commas, quotes
//! and newlines, in one pass.
//!
//! ```
//! use findchars::{Engine, Matches};
//!
//! # fn main() -> Result<(), findchars::BuildError> {
//! let engine = Engine::builder()
//!     .bytes("separator", b",;")
//!     .char("euro", '€')
//!     .range("digit", b'0'..=b'9')
//!     .build()?;
//!
//! let mut matches = Matches::new(); // reuse it for the next input
//! let text = "a,5€";
//! let found: Vec<_> = engine
//!     .find(text.as_bytes(), &mut matches)
//!     .iter()
//!     .map(|m| (m.position, engine.name(m.target)))
//!     .collect();
//!
//! assert_eq!(found, [(1, "separator"), (2, "digit"), (3, "euro")]);
//! # Ok(())
//! # }
//! ```
//!
//! # Things to know
//!
//! - **Build once.** Building solves for lookup tables and is slow; scanning is
//!   fast. An [`Engine`] can be shared between threads.
//! - **Large target sets need z3 when building.** Without the `z3` program you
//!   get [`BuildError::SolverUnavailable`], which explains the options. To
//!   avoid z3 in production, save the solved [`Tables`].
//! - **Targets must not overlap.** `5` and `0..=9` in one engine is an error.
//! - **Identities are positions.** The first declared target is
//!   `TargetId::new(0)`, on every CPU.
//! - **No validation.** Input that is not UTF-8 is searched for the same bytes.
//!
//! # When to use something else
//!
//! To find the first occurrence of one to three bytes, use `memchr`. To search
//! for words or patterns, use `aho-corasick` or `regex`.
//!
//! # How it works
//!
//! Both halves of each byte look up a table; the AND of the results identifies
//! the byte. Finding tables without collisions is a constraint problem, solved
//! when the engine is built and checked for all 256 bytes. The scan loop is
//! modelled and proved correct in Lean. See the
//! [website](https://debe.github.io/libfindchars/).

#![warn(missing_docs)]

mod automaton;
mod engine;
mod error;
mod filter;
mod kernel;
mod matches;
mod plan;
mod solve;
mod tables;
mod target;

pub use automaton::{Automaton, Ending, MAX_DEPTH, Rule};
pub use engine::{Engine, EngineBuilder};
pub use error::BuildError;
pub use filter::{ChunkFilter, FilterState};
pub use kernel::Backend;
pub use matches::{Iter, Match, Matches};
pub use tables::Tables;
pub use target::TargetId;

#[cfg(doctest)]
#[doc = include_str!("../README.md")]
struct Readme;
