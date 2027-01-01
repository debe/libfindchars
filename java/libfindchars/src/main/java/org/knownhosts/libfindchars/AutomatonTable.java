package org.knownhosts.libfindchars;

import java.util.List;

/// An [Automaton] as tables. The same as `Table` in Rust's `automaton.rs`.
///
/// `lean/Findchars/Vpa/Pushdown.lean` proves [#run] correct for every automaton.
/// Changing it therefore requires rechecking the proof.
///
/// A row is a state and a top of the stack (0 if empty, else symbol + 1). It has
/// one entry per lane value, where value 0 is a byte that is no target. Rows are
/// identified by the index of their first entry. The rows come twice: first for a
/// match right after the previous one, then for a match with other bytes in
/// between. The second half includes what the first such byte does.
///
/// Each step needs the row that the one before found, so the loop is as fast as
/// this chain. What happens at a match and whether there is a gap are hard to
/// predict, so the loop does not branch on them.
final class AutomatonTable {

    static final int DISCARD = 0;
    static final int KEEP = 1;
    static final int REJECT = 2;

    private final long[] entries;
    /// Entries per row.
    private final int width;
    /// Rows per state.
    private final int tops;
    /// Whether a second byte that is no target can change the state again.
    private final boolean chained;
    private final List<String> states;

    AutomatonTable(long[] entries, int width, int tops, boolean chained, List<String> states) {
        this.entries = entries;
        this.width = width;
        this.tops = tops;
        this.chained = chained;
        this.states = states;
    }

    List<String> states() {
        return states;
    }

    /// An entry, as bit fields.
    ///
    /// @param row     the next row, below 2^19. After a pop, the popped value is
    ///                still to be added.
    /// @param below   the top of the entry's own row, as the distance from the
    ///                first row of its state. A push saves it.
    /// @param depth   change of the stack's height
    /// @param verdict one of the constants
    static long entry(int row, int below, int depth, int verdict) {
        return (long) depth << 56 | (long) verdict << 48 | (long) below << 32 | row;
    }

    /// Runs over all matches of an input of `length` bytes, removes the discarded
    /// ones in place and records the ending.
    void run(Matches matches, long length) {
        if (matches.stack == null) {
            matches.stack = new short[Automaton.MAX_DEPTH + 2];
        }
        // stack[d] is what was below the symbol at height d. Every step writes
        // above the top, but only a push moves the top there.
        short[] stack = matches.stack;
        long[] positions = matches.positions;
        byte[] lanes = matches.lanes;
        long[] entries = this.entries;
        int half = entries.length / 2;
        int count = matches.size;
        int depth = 0;
        int row = 0;
        long next = 0; // the first byte not read yet
        int kept = 0;
        for (int i = 0; i < count; i++) {
            long position = positions[i];
            byte lane = lanes[i];
            long plain = position - next;
            if (chained && plain > 1) {
                row = skip(row, plain - 1);
            }
            next = position + 1;
            // All ones if there is a gap.
            int gap = (int) (-plain >> 63);
            long entry = entries[row + ((gap & half) + (lane & 0xFF))];
            row = (int) entry;
            int change = (int) (entry >> 56);
            // Pops are rare enough to predict. A load at every step would have to
            // wait for the store of the one before.
            if (change < 0) {
                row += stack[depth];
            }
            stack[depth + 1] = (short) (entry >> 32);
            depth += change;
            int verdict = (int) (entry >> 48) & 3;
            if (verdict == REJECT || depth > Automaton.MAX_DEPTH) {
                finish(matches, kept, verdict == REJECT
                        ? new Ending.Unexpected(position) : new Ending.TooDeep(position));
                return;
            }
            positions[kept] = position;
            lanes[kept] = lane;
            kept += verdict;
        }
        int state = skip(row, length - next) / width / tops;
        finish(matches, kept, new Ending.Finished(state, depth));
    }

    /// The row after `count` bytes that are no target.
    private int skip(int row, long count) {
        for (; count > 0; count--) {
            int to = (int) entries[row];
            if (to == row) {
                break;
            }
            row = to;
        }
        return row;
    }

    private static void finish(Matches matches, int kept, Ending ending) {
        matches.size = kept;
        matches.ending = ending;
    }
}
