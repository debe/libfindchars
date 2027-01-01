package org.knownhosts.libfindchars;

import java.util.Objects;

/// What an [Automaton] does in one state at one target.
///
/// Without further calls, a rule keeps the match and changes nothing. Rules are
/// immutable: every call returns a new one.
public final class Rule {

    /// Which bytes a rule is for.
    enum Kind { TARGET, OTHERWISE, PLAIN }

    /// Condition on the stack. `TOP` also pops.
    enum When { ALWAYS, EMPTY, TOP }

    final String state;
    final Kind kind;
    /// Only for `Kind.TARGET`.
    final String target;
    final String to;
    final When when;
    final String pop;
    final String push;
    final boolean keep;
    /// Two calls that exclude each other.
    final boolean conflict;

    private Rule(String state, Kind kind, String target, String to, When when, String pop,
            String push, boolean keep, boolean conflict) {
        this.state = state;
        this.kind = kind;
        this.target = target;
        this.to = to;
        this.when = when;
        this.pop = pop;
        this.push = push;
        this.keep = keep;
        this.conflict = conflict;
    }

    private static Rule of(String state, Kind kind, String target) {
        Objects.requireNonNull(state, "state");
        return new Rule(state, kind, target, state, When.ALWAYS, null, null, true, false);
    }

    /// A rule for one target.
    ///
    /// @param state  the state it applies in
    /// @param target name of the target
    /// @return the rule
    public static Rule on(String state, String target) {
        return of(state, Kind.TARGET, Objects.requireNonNull(target, "target"));
    }

    /// A rule for everything that has no rule of its own: the other targets, and
    /// all bytes that are no target.
    ///
    /// @param state the state it applies in
    /// @return the rule
    public static Rule otherwise(String state) {
        return of(state, Kind.OTHERWISE, null);
    }

    /// A rule for bytes that are no target. Takes precedence over [#otherwise].
    ///
    /// @param state the state it applies in
    /// @return the rule
    public static Rule plain(String state) {
        return of(state, Kind.PLAIN, null);
    }

    /// Continues in another state.
    ///
    /// @param state the next state
    /// @return the new rule
    public Rule to(String state) {
        Objects.requireNonNull(state, "state");
        return new Rule(this.state, kind, target, state, when, pop, push, keep, conflict);
    }

    /// Pushes a symbol.
    ///
    /// @param symbol any name
    /// @return the new rule
    public Rule push(String symbol) {
        Objects.requireNonNull(symbol, "symbol");
        return new Rule(state, kind, target, to, when, pop, symbol, keep,
                conflict || push != null || when == When.TOP);
    }

    /// Pops a symbol. The rule only applies while that symbol is on top, so a
    /// target may have one such rule for each symbol.
    ///
    /// @param symbol the symbol on top
    /// @return the new rule
    public Rule pop(String symbol) {
        Objects.requireNonNull(symbol, "symbol");
        return new Rule(state, kind, target, to, When.TOP, symbol, push, keep,
                conflict || push != null || when != When.ALWAYS);
    }

    /// Applies the rule only while the stack is empty.
    ///
    /// @return the new rule
    public Rule ifEmpty() {
        return new Rule(state, kind, target, to, When.EMPTY, pop, push, keep,
                conflict || when != When.ALWAYS);
    }

    /// Does not report the match.
    ///
    /// @return the new rule
    public Rule discard() {
        return new Rule(state, kind, target, to, when, pop, push, false, conflict);
    }

    boolean sameCase(Rule other) {
        return state.equals(other.state) && kind == other.kind
                && Objects.equals(target, other.target) && when == other.when
                && Objects.equals(pop, other.pop);
    }

    /// For error messages.
    String place() {
        return switch (kind) {
            case TARGET -> "the rule for '" + target + "' in state '" + state + "'";
            case OTHERWISE -> "the rule for everything else in state '" + state + "'";
            case PLAIN -> "the rule for plain bytes in state '" + state + "'";
        };
    }
}
