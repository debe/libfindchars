//! Chunk filters: dropping matches that depend on context, such as a comma
//! inside quotes.

/// Per-scan memory of a [`ChunkFilter`]: zero when a scan starts, kept from
/// chunk to chunk, never shared between scans.
pub type FilterState = [u64; 8];

/// Removes matches between detection and position extraction.
///
/// A filter sees the input as a sequence of chunks. The chunk size depends on
/// the CPU (16, 32 or 64 lanes, fewer at the end), so anything that spans
/// chunks belongs in `state`. The filter itself is shared by all scans of an
/// engine, possibly at the same time, and is therefore immutable.
///
/// For quoted regions use the much faster built-in
/// [`EngineBuilder::suppress_quoted`](crate::EngineBuilder::suppress_quoted).
///
/// # Example: keep only matches at bracket depth zero
///
/// ```
/// use findchars::{ChunkFilter, Engine, FilterState, Matches, TargetId};
///
/// struct TopLevel { open: TargetId, close: TargetId }
///
/// impl ChunkFilter for TopLevel {
///     fn apply(&self, lanes: &mut [u8], state: &mut FilterState) {
///         let depth = &mut state[0];
///         for lane in lanes {
///             if *lane == self.open.lane() {
///                 *depth += 1;
///             } else if *lane == self.close.lane() {
///                 *depth = depth.saturating_sub(1);
///             } else if *depth > 0 {
///                 *lane = 0; // drop this match
///             }
///         }
///     }
/// }
///
/// # fn main() -> Result<(), findchars::BuildError> {
/// let engine = Engine::builder()
///     .bytes("open", b"(")
///     .bytes("close", b")")
///     .bytes("comma", b",")
///     .filter(TopLevel { open: TargetId::new(0), close: TargetId::new(1) })
///     .build()?;
///
/// let comma = engine.target("comma").unwrap();
/// let mut matches = Matches::new();
/// let commas = engine
///     .find(b"f(a,b),g(c,d)", &mut matches)
///     .iter()
///     .filter(|m| m.target == comma)
///     .count();
/// assert_eq!(commas, 1);
/// # Ok(())
/// # }
/// ```
pub trait ChunkFilter: Send + Sync {
    /// Sets the lanes of unwanted matches to zero.
    ///
    /// A non-zero lane is a match; compare it with
    /// [`TargetId::lane`](crate::TargetId::lane). Writing any other value than
    /// zero or the original one is a logic error.
    fn apply(&self, lanes: &mut [u8], state: &mut FilterState);
}

pub(crate) enum Filter {
    None,
    /// Clears lanes between occurrences of this stored identity.
    Quotes(u8),
    Custom(Box<dyn ChunkFilter>),
}
