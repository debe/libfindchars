//! The engine and its builder.

use std::ops::RangeInclusive;
use std::sync::Arc;

use crate::Matches;
use crate::automaton::{Automaton, Table};
use crate::error::BuildError;
use crate::filter::{ChunkFilter, Filter};
use crate::kernel::{self, Backend};
use crate::plan::{Group, Needs, Plan};
use crate::solve::Solver;
use crate::tables::Tables;
use crate::target::{Kind, Target, TargetId, validate};

/// Finds all configured targets in byte slices.
///
/// Create one with [`Engine::builder`]. Building may take milliseconds to
/// seconds, so build once and reuse it. An engine is immutable: share it
/// between threads, and clone it cheaply (clones share their tables).
#[derive(Clone)]
pub struct Engine {
    inner: Arc<Inner>,
}

struct Inner {
    plan: Plan,
    backend: Backend,
    names: Vec<String>,
    automaton: Option<Table>,
}

impl Engine {
    /// Starts a configuration.
    pub fn builder() -> EngineBuilder {
        EngineBuilder::default()
    }

    /// Finds every match in `data`, in ascending order of position.
    ///
    /// Replaces the contents of `matches` and returns it for convenience.
    /// `data` may be any bytes. Text is expected to be UTF-8 but is not
    /// validated: a character matches exactly where its UTF-8 bytes occur.
    #[doc(alias = "scan")]
    pub fn find<'m>(&self, data: &[u8], matches: &'m mut Matches) -> &'m Matches {
        let Inner { plan, backend, .. } = &*self.inner;
        // SAFETY: `build` checked that the CPU supports `backend`, and built
        // `plan` for its width.
        unsafe { kernel::find(*backend, plan, data, matches) };
        if let Some(automaton) = &self.inner.automaton {
            automaton.run(matches, data.len());
        }
        matches
    }

    /// The target with this name.
    #[doc(alias = "literals")]
    pub fn target(&self, name: &str) -> Option<TargetId> {
        let index = self.inner.names.iter().position(|n| n == name)?;
        Some(TargetId::new(index))
    }

    /// The name of a target of this engine.
    ///
    /// # Panics
    /// Panics if `target` belongs to an engine with more targets.
    pub fn name(&self, target: TargetId) -> &str {
        &self.inner.names[target.index()]
    }

    /// The number that [`Ending::Finished`](crate::Ending::Finished) reports for
    /// this state of the automaton.
    pub fn state(&self, name: &str) -> Option<usize> {
        let automaton = self.inner.automaton.as_ref()?;
        automaton.states.iter().position(|n| n == name)
    }

    /// Number of targets.
    pub fn target_count(&self) -> usize {
        self.inner.names.len()
    }

    /// The backend this engine runs on.
    pub fn backend(&self) -> Backend {
        self.inner.backend
    }

    /// Number of shuffle groups, over all rounds. Fewer is faster.
    pub fn group_count(&self) -> usize {
        self.inner.plan.rounds.iter().map(Vec::len).sum()
    }
}

impl std::fmt::Debug for Engine {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Engine")
            .field("targets", &self.inner.names)
            .field("backend", &self.inner.backend)
            .field("groups", &self.group_count())
            .finish()
    }
}

/// Configures an [`Engine`].
///
/// Declare each target with a name. Its [`TargetId`] is its position: 0 for the
/// first, 1 for the next. Targets must not overlap, so every match has exactly
/// one target. Mistakes are reported by [`build`](Self::build).
#[doc(alias = "Utf8EngineBuilder")]
#[derive(Default)]
#[must_use = "call build() to get an engine"]
pub struct EngineBuilder {
    targets: Vec<Target>,
    backend: Option<Backend>,
    filter: Option<FilterSpec>,
    automaton: Option<Automaton>,
    tables: Option<Tables>,
}

enum FilterSpec {
    Quotes(String),
    Custom(Box<dyn ChunkFilter>),
}

impl EngineBuilder {
    fn target(mut self, name: &str, kind: Kind) -> Self {
        self.targets.push(Target {
            name: name.to_owned(),
            kind,
        });
        self
    }

    /// Any of these ASCII bytes, all reported as the same target.
    ///
    /// Accepts byte strings: `.bytes("space", b" \t\r\n")`.
    #[doc(alias = "codepoints")]
    pub fn bytes(self, name: &str, bytes: impl AsRef<[u8]>) -> Self {
        let mut bytes = bytes.as_ref().to_vec();
        bytes.sort_unstable();
        bytes.dedup();
        self.target(name, Kind::Bytes(bytes))
    }

    /// One character, ASCII or not, reported at its first UTF-8 byte.
    #[doc(alias = "codepoint")]
    pub fn char(self, name: &str, c: char) -> Self {
        self.target(name, Kind::Char(c))
    }

    /// Every byte in an inclusive range, such as `b'0'..=b'9'`.
    ///
    /// Compared as unsigned bytes, so it may include values from 0x80. This is
    /// a range of *bytes*, not of characters.
    pub fn range(self, name: &str, range: RangeInclusive<u8>) -> Self {
        self.target(name, Kind::Range(*range.start(), *range.end()))
    }

    /// Drops all matches between pairs of the target `quote`.
    ///
    /// The quotes themselves are kept. A doubled quote closes and reopens, so
    /// CSV's `""` works. Backslash escapes are not recognised; an
    /// [`automaton`](Self::automaton) can do that.
    ///
    /// ```
    /// # fn main() -> Result<(), findchars::BuildError> {
    /// let engine = findchars::Engine::builder()
    ///     .bytes("quote", b"\"")
    ///     .bytes("comma", b",")
    ///     .suppress_quoted("quote")
    ///     .build()?;
    /// let mut matches = findchars::Matches::new();
    /// engine.find(br#"a,"b,c",d"#, &mut matches);
    /// assert_eq!(matches.positions(), [1, 2, 6, 7]);
    /// # Ok(())
    /// # }
    /// ```
    pub fn suppress_quoted(mut self, quote: &str) -> Self {
        self.filter = Some(FilterSpec::Quotes(quote.to_owned()));
        self
    }

    /// Installs a custom [`ChunkFilter`]. Replaces an earlier filter.
    #[doc(alias = "chunk_filter")]
    pub fn filter(mut self, filter: impl ChunkFilter + 'static) -> Self {
        self.filter = Some(FilterSpec::Custom(Box::new(filter)));
        self
    }

    /// Runs an [`Automaton`] over the matches that remain after the filter.
    /// Replaces an earlier automaton.
    pub fn automaton(mut self, automaton: Automaton) -> Self {
        self.automaton = Some(automaton);
        self
    }

    /// Forces a backend, mainly for tests. The default is the fastest one.
    pub fn backend(mut self, backend: Backend) -> Self {
        self.backend = Some(backend);
        self
    }

    /// Uses saved [`Tables`] instead of solving, so that z3 is not needed.
    pub fn tables(mut self, tables: Tables) -> Self {
        self.tables = Some(tables);
        self
    }

    /// Solves this configuration for every vector width, for saving.
    ///
    /// # Errors
    /// Like [`build`](Self::build).
    pub fn solve_tables(&self) -> Result<Tables, BuildError> {
        validate(&self.targets)?;
        Tables::solve(&Needs::new(&self.targets))
    }

    /// Builds the engine.
    ///
    /// Small configurations are constructed directly: up to 4 single bytes on
    /// Arm, 5 with AVX2 and 6 with AVX-512. A byte set counts once for every
    /// rectangle it forms in the [ASCII table], so `b" \t\r\n"` counts twice.
    /// Larger configurations run the `z3` executable, unless
    /// [`tables`](Self::tables) are given. If your program must build on every
    /// CPU without z3, stay within the limit for Arm or save tables.
    ///
    /// [ASCII table]: https://debe.github.io/libfindchars/how-it-works/
    ///
    /// # Errors
    /// Returns a [`BuildError`] when the configuration is invalid, when it needs
    /// z3 and none is installed, or when saved tables do not fit.
    pub fn build(self) -> Result<Engine, BuildError> {
        validate(&self.targets)?;
        let backend = self.backend.unwrap_or_else(Backend::detect);
        if !backend.is_supported() {
            return Err(BuildError::UnsupportedBackend { backend });
        }
        let filter = match self.filter {
            None => Filter::None,
            Some(FilterSpec::Custom(filter)) => Filter::Custom(filter),
            Some(FilterSpec::Quotes(name)) => {
                match self.targets.iter().position(|t| t.name == name) {
                    Some(index) => Filter::Quotes(TargetId::new(index).lane()),
                    None => return Err(BuildError::UnknownTarget { name }),
                }
            }
        };

        let automaton = match &self.automaton {
            None => None,
            Some(automaton) => {
                let names: Vec<&str> = self.targets.iter().map(|t| t.name.as_str()).collect();
                Some(automaton.compile(&names)?)
            }
        };

        let width = backend.width();
        let needs = Needs::new(&self.targets);
        let solved;
        let rounds = match &self.tables {
            Some(tables) => tables.select(width, &needs)?,
            None => {
                solved = needs.solve(width, &mut Solver::default())?;
                &solved
            }
        };
        let plan = Plan {
            width,
            rounds: rounds
                .iter()
                .map(|groups| groups.iter().map(|g| Group::new(width, g)).collect())
                .collect(),
            chars: needs.chars,
            ranges: needs.ranges,
            filter,
        };
        Ok(Engine {
            inner: Arc::new(Inner {
                plan,
                backend,
                names: self.targets.into_iter().map(|t| t.name).collect(),
                automaton,
            }),
        })
    }
}
