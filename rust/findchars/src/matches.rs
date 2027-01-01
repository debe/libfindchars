//! Match storage and iteration.

use crate::{Ending, TargetId};

/// One match: where, and which target.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct Match {
    /// Byte offset of the match. For a multi-byte character, its first byte.
    pub position: usize,
    /// The target that matched.
    pub target: TargetId,
}

/// Reusable storage for the matches of one scan.
///
/// [`Engine::find`](crate::Engine::find) replaces the contents and keeps the
/// allocation, so reuse one `Matches` for many scans. It grows as needed.
///
/// Iterate over it for convenience, or read [`positions`](Self::positions) and
/// [`lanes`](Self::lanes) directly in the hottest loops.
#[derive(Debug, Clone, Default)]
pub struct Matches {
    positions: Vec<usize>,
    lanes: Vec<u8>,
    ending: Option<Ending>,
}

impl Matches {
    /// Empty storage. Allocates on first use.
    pub fn new() -> Self {
        Self::default()
    }

    /// Storage with room for `capacity` matches before it has to grow.
    pub fn with_capacity(capacity: usize) -> Self {
        Self {
            positions: Vec::with_capacity(capacity),
            lanes: Vec::with_capacity(capacity),
            ending: None,
        }
    }

    /// Number of matches.
    #[inline]
    pub fn len(&self) -> usize {
        self.positions.len()
    }

    /// Whether there are no matches.
    #[inline]
    pub fn is_empty(&self) -> bool {
        self.positions.is_empty()
    }

    /// The match at `index`, or `None` past the end.
    #[inline]
    pub fn get(&self, index: usize) -> Option<Match> {
        Some(to_match((
            self.positions.get(index)?,
            self.lanes.get(index)?,
        )))
    }

    /// Byte offsets of all matches, strictly ascending.
    #[inline]
    pub fn positions(&self) -> &[usize] {
        &self.positions
    }

    /// The targets of all matches as raw bytes, parallel to
    /// [`positions`](Self::positions). Each is a [`TargetId::lane`] value.
    #[inline]
    pub fn lanes(&self) -> &[u8] {
        &self.lanes
    }

    /// Iterates over the matches in input order.
    #[inline]
    pub fn iter(&self) -> Iter<'_> {
        self.into_iter()
    }

    /// How the engine's [`Automaton`](crate::Automaton) ended the last scan, or
    /// `None` if it has none.
    #[inline]
    pub fn ending(&self) -> Option<Ending> {
        self.ending
    }

    pub(crate) fn parts(&mut self) -> (&mut [usize], &mut [u8]) {
        (&mut self.positions, &mut self.lanes)
    }

    pub(crate) fn finish_automaton(&mut self, kept: usize, ending: Ending) {
        self.positions.truncate(kept);
        self.lanes.truncate(kept);
        self.ending = Some(ending);
    }

    /// Starts writing from the beginning.
    #[inline]
    pub(crate) fn sink(&mut self) -> Sink<'_> {
        self.positions.clear();
        self.lanes.clear();
        self.ending = None;
        let capacity = self.positions.capacity().min(self.lanes.capacity());
        Sink {
            matches: self,
            len: 0,
            capacity,
        }
    }
}

/// Unchecked appending for the kernels. The vectors' lengths are only updated
/// by [`finish`](Self::finish), so a panic in a filter leaves them empty.
pub(crate) struct Sink<'m> {
    matches: &'m mut Matches,
    len: usize,
    capacity: usize,
}

impl Sink<'_> {
    /// Guarantees room for `lanes` more matches and returns where they go.
    #[inline(always)]
    pub(crate) fn reserve(&mut self, lanes: usize) -> (*mut usize, *mut u8) {
        if self.capacity - self.len < lanes {
            self.grow(lanes);
        }
        // SAFETY: `len <= capacity`, so both pointers stay in their allocations.
        unsafe {
            (
                self.matches.positions.as_mut_ptr().add(self.len),
                self.matches.lanes.as_mut_ptr().add(self.len),
            )
        }
    }

    #[cold]
    #[inline(never)]
    fn grow(&mut self, lanes: usize) {
        // SAFETY: the first `len` elements of both vectors were written.
        unsafe { self.set_len() };
        let additional = lanes.max(self.len).max(256);
        self.matches.positions.reserve(additional);
        self.matches.lanes.reserve(additional);
        self.capacity = (self.matches.positions.capacity()).min(self.matches.lanes.capacity());
        // Keep the "empty until finished" promise.
        self.matches.positions.clear();
        self.matches.lanes.clear();
    }

    /// Records that `count` matches were written after the last `reserve`.
    ///
    /// # Safety
    /// They must have been written, within the reserved room.
    #[inline(always)]
    pub(crate) unsafe fn advance(&mut self, count: usize) {
        self.len += count;
        debug_assert!(self.len <= self.capacity);
    }

    /// # Safety
    /// The first `len` elements of both vectors must have been written.
    unsafe fn set_len(&mut self) {
        // SAFETY: forwarded to the caller; `len <= capacity` always holds.
        unsafe {
            self.matches.positions.set_len(self.len);
            self.matches.lanes.set_len(self.len);
        }
    }

    pub(crate) fn finish(mut self) {
        // SAFETY: `advance` is only called for elements that were written.
        unsafe { self.set_len() }
    }
}

#[inline]
fn to_match((&position, &lane): (&usize, &u8)) -> Match {
    let target = TargetId::from_lane(lane).expect("kernels store no empty lanes");
    Match { position, target }
}

/// Iterator over [`Matches`].
#[derive(Debug, Clone)]
pub struct Iter<'m>(std::iter::Zip<std::slice::Iter<'m, usize>, std::slice::Iter<'m, u8>>);

impl Iterator for Iter<'_> {
    type Item = Match;

    #[inline]
    fn next(&mut self) -> Option<Match> {
        self.0.next().map(to_match)
    }

    #[inline]
    fn size_hint(&self) -> (usize, Option<usize>) {
        self.0.size_hint()
    }
}

impl DoubleEndedIterator for Iter<'_> {
    #[inline]
    fn next_back(&mut self) -> Option<Match> {
        self.0.next_back().map(to_match)
    }
}

impl ExactSizeIterator for Iter<'_> {}
impl std::iter::FusedIterator for Iter<'_> {}

impl<'m> IntoIterator for &'m Matches {
    type Item = Match;
    type IntoIter = Iter<'m>;

    #[inline]
    fn into_iter(self) -> Iter<'m> {
        Iter(self.positions.iter().zip(&self.lanes))
    }
}
