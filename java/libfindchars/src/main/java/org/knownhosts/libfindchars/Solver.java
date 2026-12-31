package org.knownhosts.libfindchars;

import java.util.ArrayList;
import java.util.List;
import java.util.function.Supplier;

/// Finds shuffle tables ([SOLVE-004]): direct construction, then z3, then split.
///
/// One instance serves one build. z3 is looked up on the first query, so
/// configurations that need no solver never notice whether it exists.
final class Solver {

    /// Soft time budget of one query.
    private static final long TIMEOUT_MS = 5_000;

    private final Supplier<Z3> find;
    private Z3 z3;

    Solver() {
        this(Z3::resolve);
    }

    Solver(Supplier<Z3> find) {
        this.find = find;
    }

    /// Solves one round. Together the groups yield `value` for the bytes of each
    /// class, and zero for all others. Every byte is in one group only.
    List<GroupTable> solveRound(int width, List<ByteClass> classes) {
        if (classes.isEmpty()) {
            return List.of();
        }
        var table = DirectSolver.construct(width, classes);
        if (table == null) {
            table = query(width, classes);
        }
        if (table != null) {
            return List.of(table);
        }
        if (classes.size() == 1) {
            return DirectSolver.spread(width, classes.getFirst());
        }
        int half = classes.size() / 2;
        var groups = new ArrayList<>(solveRound(width, classes.subList(0, half)));
        groups.addAll(solveRound(width, classes.subList(half, classes.size())));
        return groups;
    }

    /// @return `null` if z3 proved there is no table, or gave up in time
    private GroupTable query(int width, List<ByteClass> classes) {
        // Each class needs its own internal value in 1..width.
        if (classes.size() >= width) {
            return null;
        }
        if (z3 == null) {
            z3 = find.get();
        }
        var reply = z3.run(SmtScript.write(width, classes), TIMEOUT_MS);
        if (!Z3.isSat(reply)) {
            return null;
        }
        var table = SmtScript.parseModel(reply.stdout(), classes);
        var wrong = table.check(width);
        if (wrong != null) {
            throw BuildException.solverFailed("its table is wrong: " + wrong);
        }
        return table;
    }
}
