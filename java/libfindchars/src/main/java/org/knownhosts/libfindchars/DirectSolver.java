package org.knownhosts.libfindchars;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;

/// Direct construction ([SOLVE-003]): one bit per rectangle, no search.
///
/// Picture all 256 bytes as a grid of low by high nibbles. One bit in both
/// tables selects a rectangle of that grid: the columns whose `lo` entry has the
/// bit, crossed with the rows whose `hi` entry has it. A class that is not a
/// rectangle is divided into several, which share its final value.
final class DirectSolver {

    private DirectSolver() {
    }

    /// Divides a class into disjoint rectangles: high nibbles that occur with
    /// the same low nibbles stay together.
    private static List<ByteClass> rectangles(ByteClass c) {
        var parts = new LinkedHashMap<List<Integer>, int[]>();
        for (int row = 0; row < 16; row++) {
            int r = row;
            int[] bytes = Arrays.stream(c.bytes()).filter(b -> b >> 4 == r).toArray();
            if (bytes.length > 0) {
                var columns = Arrays.stream(bytes).map(b -> b & 0x0F).boxed().toList();
                parts.merge(columns, bytes, DirectSolver::concat);
            }
        }
        return parts.values().stream().map(bytes -> new ByteClass(c.value(), bytes)).toList();
    }

    private static int[] concat(int[] a, int[] b) {
        int[] all = Arrays.copyOf(a, a.length + b.length);
        System.arraycopy(b, 0, all, a.length, b.length);
        return all;
    }

    /// `parts` must be disjoint rectangles, at most log2(width) of them.
    private static GroupTable table(int width, List<ByteClass> parts) {
        int[] lo = new int[16];
        int[] hi = new int[16];
        int[] internal = new int[parts.size()];
        for (int k = 0; k < internal.length; k++) {
            internal[k] = 1 << k;
            for (int b : parts.get(k).bytes()) {
                lo[b & 0x0F] |= 1 << k;
                hi[b >> 4] |= 1 << k;
            }
        }
        var table = new GroupTable(lo, hi, List.copyOf(parts), internal);
        // `lean/` proves that this cannot fail; every table is checked regardless.
        var wrong = table.check(width);
        if (wrong != null) {
            throw new AssertionError("direct construction made a wrong table: " + wrong);
        }
        return table;
    }

    private static int bits(int width) {
        return Integer.numberOfTrailingZeros(width);
    }

    /// @return `null` when the classes have more rectangles than a value has bits
    static GroupTable construct(int width, List<ByteClass> classes) {
        var parts = classes.stream().flatMap(c -> rectangles(c).stream()).toList();
        return parts.size() <= bits(width) ? table(width, parts) : null;
    }

    /// One class in as many groups as it needs. Always works.
    static List<GroupTable> spread(int width, ByteClass c) {
        var parts = rectangles(c);
        var groups = new ArrayList<GroupTable>();
        for (int i = 0; i < parts.size(); i += bits(width)) {
            groups.add(table(width, parts.subList(i, Math.min(i + bits(width), parts.size()))));
        }
        return groups;
    }
}
