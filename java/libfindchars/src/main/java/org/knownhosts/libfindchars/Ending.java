package org.knownhosts.libfindchars;

/// How an [Automaton] ended a scan. See [Matches#ending].
public sealed interface Ending {

    /// It read the whole input.
    ///
    /// @param state the last state, as returned by [Engine#state]
    /// @param depth how many symbols were still on the stack
    record Finished(int state, int depth) implements Ending {
    }

    /// No rule applied to the match at this offset.
    ///
    /// @param position byte offset of the match
    record Unexpected(long position) implements Ending {
    }

    /// A rule pushed more than [Automaton#MAX_DEPTH] symbols at this offset.
    ///
    /// @param position byte offset of the match
    record TooDeep(long position) implements Ending {
    }
}
