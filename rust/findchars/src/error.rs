//! Errors from building an engine. Scanning never fails.

use crate::Backend;

/// Why an engine could not be built.
///
/// Every message states the cause and the remedy. [`code`](Self::code) is a
/// stable identifier, described at
/// <https://debe.github.io/libfindchars/reference/errors/>.
#[derive(Debug, Clone, PartialEq, Eq)]
#[non_exhaustive]
pub enum BuildError {
    /// The configuration has no targets.
    NoTargets,
    /// More than 255 targets.
    TooManyTargets {
        /// How many were declared.
        count: usize,
    },
    /// Two targets have the same name.
    DuplicateName {
        /// The repeated name.
        name: String,
    },
    /// A byte set without bytes, or a range that ends before it starts.
    EmptyTarget {
        /// The target's name.
        name: String,
    },
    /// A byte set contains a byte of 0x80 or above.
    NonAsciiByte {
        /// The target's name.
        name: String,
        /// The offending byte.
        byte: u8,
    },
    /// Two targets would match at the same offset.
    Overlap {
        /// The target declared first.
        first: String,
        /// The target declared second.
        second: String,
        /// What they share.
        shared: String,
    },
    /// A filter refers to a target that was not declared.
    UnknownTarget {
        /// The name that was not found.
        name: String,
    },
    /// This CPU cannot run the requested backend.
    UnsupportedBackend {
        /// The requested backend.
        backend: Backend,
    },
    /// The configuration needs z3, and no usable z3 was found.
    SolverUnavailable {
        /// What went wrong when looking for it.
        reason: String,
    },
    /// z3 ran, but its answer could not be used.
    SolverFailed {
        /// What was wrong with the answer.
        reason: String,
    },
    /// The rules of an automaton contradict each other or are incomplete.
    InvalidAutomaton {
        /// Which rule, and what is wrong with it.
        reason: String,
    },
    /// Saved tables are damaged or belong to another configuration.
    InvalidTables {
        /// What does not fit.
        reason: String,
    },
}

impl BuildError {
    /// A stable identifier for this kind of error, such as `FC006`.
    pub fn code(&self) -> &'static str {
        match self {
            Self::NoTargets => "FC001",
            Self::TooManyTargets { .. } => "FC002",
            Self::DuplicateName { .. } => "FC003",
            Self::EmptyTarget { .. } => "FC004",
            Self::NonAsciiByte { .. } => "FC005",
            Self::Overlap { .. } => "FC006",
            Self::UnknownTarget { .. } => "FC007",
            Self::UnsupportedBackend { .. } => "FC008",
            Self::SolverUnavailable { .. } => "FC009",
            Self::SolverFailed { .. } => "FC010",
            Self::InvalidTables { .. } => "FC011",
            // FC012 exists only in Java: the Vector API is not enabled.
            Self::InvalidAutomaton { .. } => "FC013",
        }
    }
}

impl std::fmt::Display for BuildError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}: ", self.code())?;
        match self {
            Self::NoTargets => {
                write!(
                    f,
                    "no targets; declare at least one with bytes(), char() or range()"
                )
            }
            Self::TooManyTargets { count } => write!(
                f,
                "{count} targets, but an engine accepts at most 255; put bytes you do not need \
                 to tell apart into one bytes() target"
            ),
            Self::DuplicateName { name } => {
                write!(f, "two targets are named '{name}'; give each its own name")
            }
            Self::EmptyTarget { name } => write!(
                f,
                "target '{name}' matches nothing; a byte set needs at least one byte, and a \
                 range must not end before it starts"
            ),
            Self::NonAsciiByte { name, byte } => write!(
                f,
                "target '{name}' contains byte 0x{byte:02X}, but bytes() accepts only ASCII; use \
                 char() for a character, or range(name, 0x{byte:02X}..=0x{byte:02X}) for the raw \
                 byte"
            ),
            Self::Overlap {
                first,
                second,
                shared,
            } => write!(
                f,
                "targets '{first}' and '{second}' both match {shared}; every offset has one \
                 target, so remove it from one of them or split the range around it"
            ),
            Self::UnknownTarget { name } => write!(
                f,
                "the filter or automaton refers to target '{name}', which is not declared; check the \
                 spelling"
            ),
            Self::UnsupportedBackend { backend } => write!(
                f,
                "this CPU cannot run the {backend:?} backend; leave out backend() to select the \
                 fastest supported one"
            ),
            Self::SolverUnavailable { reason } => write!(
                f,
                "this configuration needs the z3 solver: {reason}. Either install z3 4.8 or newer \
                 (macOS: brew install z3; Debian/Ubuntu: apt install z3; any system: pip install \
                 z3-solver), or set FINDCHARS_Z3 to its path, or build from tables saved on a \
                 machine that has z3 (EngineBuilder::solve_tables, then EngineBuilder::tables)"
            ),
            Self::SolverFailed { reason } => write!(
                f,
                "z3 gave no usable answer: {reason}. Set FINDCHARS_SMT_DUMP to a directory to \
                 record its input and output"
            ),
            Self::InvalidAutomaton { reason } => write!(f, "invalid automaton: {reason}"),
            Self::InvalidTables { reason } => write!(
                f,
                "the saved tables do not fit this configuration: {reason}. Regenerate them with \
                 EngineBuilder::solve_tables after every change to the targets"
            ),
        }
    }
}

impl std::error::Error for BuildError {}
