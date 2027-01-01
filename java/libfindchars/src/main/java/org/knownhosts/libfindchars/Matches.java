package org.knownhosts.libfindchars;

import java.util.Arrays;
import java.util.Iterator;
import java.util.NoSuchElementException;
import java.util.Optional;

/// Reusable storage for the matches of one scan.
///
/// [Engine#find] replaces the contents and keeps the memory, so reuse one
/// instance for many scans. It grows as needed. An instance belongs to one
/// thread at a time.
///
/// Iterate over it for convenience. In the hottest loops, avoid the [Match]
/// objects and call [#position] and [#target] with an index:
///
/// ```java
/// for (int i = 0; i < matches.size(); i++) {
///     switch (matches.target(i)) {
///         case COMMA -> endField(matches.position(i));
///         case NEWLINE -> endRow(matches.position(i));
///     }
/// }
/// ```
public final class Matches implements Iterable<Match> {

    long[] positions;
    /// Stored identities: target index + 1.
    byte[] lanes;
    int size;
    Ending ending;

    // Working memory of a scan. It lives here because engines are shared.
    final byte[] work = new byte[ScanPlan.MAX_WIDTH * ScanPlan.MAX_ROUNDS];
    final byte[] padded = new byte[ScanPlan.MAX_WIDTH + ScanPlan.MAX_ROUNDS];
    final long[] filterState = new long[ChunkFilter.STATE_SIZE];
    /// Allocated by the first scan with an automaton.
    short[] stack;

    /// Creates empty storage.
    public Matches() {
        this(256);
    }

    /// Creates storage with room for a number of matches before it has to grow.
    ///
    /// @param capacity number of matches
    public Matches(int capacity) {
        positions = new long[capacity];
        lanes = new byte[capacity];
    }

    /// {@return the number of matches}
    public int size() {
        return size;
    }

    /// {@return whether there are no matches}
    public boolean isEmpty() {
        return size == 0;
    }

    /// Says how the engine's [Automaton] ended the last scan.
    ///
    /// @return the ending, or empty if the engine has no automaton
    public Optional<Ending> ending() {
        return Optional.ofNullable(ending);
    }

    /// Returns the byte offset of a match. Offsets ascend strictly.
    ///
    /// @param index number of the match, starting at 0
    /// @return its byte offset
    public long position(int index) {
        if (index >= size) {
            throw outOfBounds(index);
        }
        return positions[index];
    }

    /// Returns the target of a match.
    ///
    /// @param index number of the match, starting at 0
    /// @return the target's index in declaration order, starting at 0
    public int target(int index) {
        if (index >= size) {
            throw outOfBounds(index);
        }
        return (lanes[index] & 0xFF) - 1;
    }

    private IndexOutOfBoundsException outOfBounds(int index) {
        return new IndexOutOfBoundsException("match " + index + " of " + size);
    }

    /// Makes room for `lanes` matches after the first `count`.
    void grow(int count, int additional) {
        long wanted = Math.max((long) count + additional, 2L * positions.length);
        int capacity = (int) Math.min(wanted, Integer.MAX_VALUE - 8);
        if (capacity - count < additional) {
            throw new OutOfMemoryError("more than 2^31 matches; scan the input in parts");
        }
        positions = Arrays.copyOf(positions, capacity);
        lanes = Arrays.copyOf(lanes, capacity);
    }

    @Override
    public Iterator<Match> iterator() {
        return new Iterator<>() {
            private int next;

            @Override
            public boolean hasNext() {
                return next < size;
            }

            @Override
            public Match next() {
                if (next >= size) {
                    throw new NoSuchElementException();
                }
                var match = new Match(position(next), target(next));
                next++;
                return match;
            }
        };
    }

    @Override
    public String toString() {
        return "Matches[size=" + size + "]";
    }
}
