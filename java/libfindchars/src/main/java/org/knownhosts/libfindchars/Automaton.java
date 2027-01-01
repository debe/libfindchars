package org.knownhosts.libfindchars;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Objects;
import java.util.function.Predicate;

/// A pushdown automaton that reads the matches of a scan in order: for nesting,
/// strings, escapes and comments.
///
/// It knows where it is (a *state*, such as "in a string") and what is open (a
/// *stack* of symbols, up to [#MAX_DEPTH]). Each [Rule] says what happens at a
/// target in a state: change the state, push or pop a symbol, discard the match.
/// Every visibly pushdown automaton over the targets can be written this way,
/// with at most 64 states and 16 symbols.
///
/// - At a target without a rule the automaton stops, and [Matches#ending] says
///   where. Matches before that offset remain.
/// - A byte that is no target changes nothing, unless [Rule#otherwise] or
///   [Rule#plain] says so.
/// - States, symbols and targets are names. States and symbols need no
///   declaration.
///
/// Example: brackets and strings.
///
/// ```java
/// Engine engine = Engine.builder()
///         .bytes("open", "[")
///         .bytes("close", "]")
///         .bytes("comma", ",")
///         .bytes("quote", "\"")
///         .automaton(new Automaton("value",
///                 Rule.on("value", "open").push("list"),
///                 Rule.on("value", "close").pop("list"),
///                 Rule.on("value", "comma"),
///                 Rule.on("value", "quote").to("string"),
///                 Rule.on("string", "quote").to("value"),
///                 Rule.otherwise("string").discard()))
///         .build();
///
/// Matches matches = engine.find("[1]]".getBytes(), new Matches());
/// matches.ending(); // Unexpected[position=3]: one bracket too many
/// ```
public final class Automaton {

    /// Deepest nesting an automaton can follow.
    public static final int MAX_DEPTH = 1024;
    private static final int MAX_STATES = 64;
    private static final int MAX_SYMBOLS = 16;

    private final String start;
    private final List<Rule> rules;

    /// Creates an automaton.
    ///
    /// @param start the state in which every scan begins, with an empty stack
    /// @param rules the rules, in any order
    public Automaton(String start, Rule... rules) {
        this.start = Objects.requireNonNull(start, "start");
        this.rules = List.of(rules);
    }

    AutomatonTable compile(List<String> targets) {
        if (rules.stream().noneMatch(r -> r.state.equals(start))) {
            throw BuildException.invalidAutomaton(
                    "the start state '" + start + "' has no rules; check the spelling");
        }
        var names = new LinkedHashSet<>(List.of(start));
        var symbolNames = new LinkedHashSet<String>();
        for (int i = 0; i < rules.size(); i++) {
            var rule = rules.get(i);
            names.add(rule.state);
            if (rule.pop != null) {
                symbolNames.add(rule.pop);
            }
            if (rule.push != null) {
                symbolNames.add(rule.push);
            }
            check(i, rule, targets);
        }
        if (names.size() > MAX_STATES || symbolNames.size() > MAX_SYMBOLS) {
            throw BuildException.invalidAutomaton(("%d states and %d stack symbols, but at most %d "
                    + "and %d are possible").formatted(names.size(), symbolNames.size(),
                            MAX_STATES, MAX_SYMBOLS));
        }
        var states = List.copyOf(new ArrayList<>(names));
        var symbols = List.copyOf(new ArrayList<>(symbolNames));
        int width = targets.size() + 1;
        int tops = symbols.size() + 1;
        // The state after a byte that is no target.
        int[] plain = new int[states.size()];
        boolean chained = false;
        for (int state = 0; state < plain.length; state++) {
            var rule = select(states.get(state), null, null);
            plain[state] = rule == null ? state : states.indexOf(rule.to);
        }
        for (int next : plain) {
            chained |= plain[next] != next;
        }
        int half = states.size() * tops * width;
        long[] entries = new long[2 * half];
        for (int i = 0; i < entries.length; i++) {
            int lane = i % half % width;
            int top = i % half / width % tops;
            int state = i % half / width / tops;
            if (i >= half) {
                state = plain[state];
            }
            var rule = select(states.get(state), top == 0 ? null : symbols.get(top - 1),
                    lane == 0 ? null : targets.get(lane - 1));
            int to = state;
            int next = top;
            int depth = 0;
            int verdict = lane == 0 ? AutomatonTable.KEEP : AutomatonTable.REJECT;
            if (rule != null) {
                to = states.indexOf(rule.to);
                verdict = rule.keep ? AutomatonTable.KEEP : AutomatonTable.DISCARD;
                if (rule.push != null) {
                    next = symbols.indexOf(rule.push) + 1;
                    depth = 1;
                } else if (rule.pop != null) {
                    next = 0;
                    depth = -1;
                }
            }
            entries[i] = AutomatonTable.entry(
                    (to * tops + next) * width, top * width, depth, verdict);
        }
        return new AutomatonTable(entries, width, tops, chained, states);
    }

    /// The rule that applies, or `null`.
    ///
    /// @param top the symbol on top of the stack, or `null` if it is empty
    /// @param on  the target, or `null` at a byte that is none
    private Rule select(String state, String top, String on) {
        var otherwise = find(state, r -> r.kind == Rule.Kind.OTHERWISE);
        if (on == null) {
            var plain = find(state, r -> r.kind == Rule.Kind.PLAIN);
            return plain != null ? plain : otherwise;
        }
        var exact = find(state, r -> on.equals(r.target) && switch (r.when) {
            case ALWAYS -> false;
            case EMPTY -> top == null;
            case TOP -> r.pop.equals(top);
        });
        if (exact != null) {
            return exact;
        }
        var always = find(state, r -> on.equals(r.target) && r.when == Rule.When.ALWAYS);
        return always != null ? always : otherwise;
    }

    private Rule find(String state, Predicate<Rule> wanted) {
        for (var rule : rules) {
            if (rule.state.equals(state) && wanted.test(rule)) {
                return rule;
            }
        }
        return null;
    }

    private void check(int index, Rule rule, List<String> targets) {
        if (rule.kind == Rule.Kind.TARGET && !targets.contains(rule.target)) {
            throw BuildException.unknownTarget(rule.target);
        }
        if (rule.conflict) {
            throw BuildException.invalidAutomaton(rule.place() + " uses more than one of push(), "
                    + "pop() and ifEmpty(); write one rule for each case");
        }
        if (rule.kind != Rule.Kind.TARGET
                && (rule.push != null || rule.when != Rule.When.ALWAYS)) {
            throw BuildException.invalidAutomaton(
                    rule.place() + " uses the stack; only rules for a target can");
        }
        if (rules.subList(0, index).stream().anyMatch(rule::sameCase)) {
            throw BuildException.invalidAutomaton(
                    rule.place() + " exists twice for the same case; remove one");
        }
        if (rules.stream().noneMatch(r -> r.state.equals(rule.to))) {
            throw BuildException.invalidAutomaton(rule.place() + " leads to state '" + rule.to
                    + "', which has no rules; check the spelling, or add one such as otherwise(\""
                    + rule.to + "\")");
        }
    }
}
