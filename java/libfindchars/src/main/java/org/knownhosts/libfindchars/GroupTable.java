package org.knownhosts.libfindchars;

import java.util.List;

/// A solved shuffle group: `raw(b) = lo[b & 15] & hi[b >> 4]`, where the raw
/// value `internal[k]` stands for class `k`. Classes may share a final value.
record GroupTable(int[] lo, int[] hi, List<ByteClass> classes, int[] internal) {

    int raw(int b) {
        return lo[b & 0x0F] & hi[b >> 4];
    }

    /// The table check of [SOLVE-001] for vectors of `width` bytes.
    ///
    /// Whatever produced a table, an engine only uses it after this check.
    ///
    /// @return what is wrong, or `null` if the table is correct
    String check(int width) {
        if (internal.length != classes.size()) {
            return "a class has no internal value";
        }
        var isInternal = new boolean[256];
        for (int v : internal) {
            if (v <= 0 || v >= width) {
                return "internal value " + v + " is outside 1.." + width;
            }
            if (isInternal[v]) {
                return "internal value " + v + " is used twice";
            }
            isInternal[v] = true;
        }
        var inClass = new boolean[256];
        for (int k = 0; k < internal.length; k++) {
            for (int b : classes.get(k).bytes()) {
                inClass[b] = true;
                if (raw(b) != internal[k]) {
                    return "byte 0x%02X yields %d instead of %d".formatted(b, raw(b), internal[k]);
                }
            }
        }
        for (int b = 0; b < 256; b++) {
            int raw = raw(b) & (width - 1);
            if (!inClass[b] && isInternal[raw]) {
                return "byte 0x%02X is mistaken for value %d".formatted(b, raw);
            }
        }
        return null;
    }
}
