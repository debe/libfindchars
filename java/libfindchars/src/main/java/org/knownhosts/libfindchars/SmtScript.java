package org.knownhosts.libfindchars;

import java.util.HashMap;
import java.util.List;
import java.util.StringTokenizer;
import java.util.StringJoiner;

/// The SMT-LIB script for one shuffle group, and reading its model.
///
/// [SOLVE-007]: the Rust implementation writes the same bytes. Golden files in
/// `spec/smt/` hold both to it.
final class SmtScript {

    private SmtScript() {
    }

    /// States the conditions of [SOLVE-001] for `classes` and `width`.
    static String write(int width, List<ByteClass> classes) {
        var s = new StringBuilder(32 * 1024);
        s.append("(set-option :produce-models true)\n(set-logic QF_BV)\n");
        for (var table : List.of("lo", "hi")) {
            for (int i = 0; i < 16; i++) {
                s.append("(declare-const ").append(table).append(i).append(" (_ BitVec 8))\n");
            }
        }
        int count = classes.size();
        for (int k = 0; k < count; k++) {
            s.append("(declare-const v").append(k).append(" (_ BitVec 8))\n");
            s.append("(assert (bvult #x00 v").append(k).append("))\n");
            s.append("(assert (bvult v").append(k).append(' ').append(hex(width)).append("))\n");
        }
        for (int a = 0; a < count; a++) {
            for (int b = a + 1; b < count; b++) {
                s.append("(assert (not (= v").append(a).append(" v").append(b).append(")))\n");
            }
        }
        var inClass = new boolean[256];
        for (int k = 0; k < count; k++) {
            for (int b : classes.get(k).bytes()) {
                inClass[b] = true;
                s.append("(assert (= (bvand lo").append(b & 15).append(" hi").append(b >> 4)
                        .append(") v").append(k).append("))\n");
            }
        }
        for (int b = 0; b < 256; b++) {
            for (int k = 0; k < count && !inClass[b]; k++) {
                s.append("(assert (not (= (bvand lo").append(b & 15).append(" hi").append(b >> 4)
                        .append(' ').append(hex(width - 1)).append(") v").append(k).append(")))\n");
            }
        }
        var names = new StringJoiner(" ");
        for (int i = 0; i < 16; i++) {
            names.add("lo" + i);
        }
        for (int i = 0; i < 16; i++) {
            names.add("hi" + i);
        }
        for (int k = 0; k < count; k++) {
            names.add("v" + k);
        }
        return s.append("(check-sat)\n(get-value (").append(names).append("))\n").toString();
    }

    private static String hex(int value) {
        return "#x%02x".formatted(value);
    }

    /// Reads the `((lo0 #x00) (lo1 #x3f) …)` reply.
    static GroupTable parseModel(String stdout, List<ByteClass> classes) {
        var values = new HashMap<String, Integer>();
        var tokens = new StringTokenizer(stdout, "() \t\r\n");
        var previous = "";
        while (tokens.hasMoreTokens()) {
            var token = tokens.nextToken();
            if (token.matches("#x[0-9a-fA-F]{2}")) {
                values.put(previous, Integer.parseInt(token.substring(2), 16));
            }
            previous = token;
        }
        return new GroupTable(get(values, "lo", 16), get(values, "hi", 16), classes,
                get(values, "v", classes.size()));
    }

    private static int[] get(HashMap<String, Integer> values, String name, int count) {
        int[] result = new int[count];
        for (int i = 0; i < count; i++) {
            var value = values.get(name + i);
            if (value == null) {
                throw BuildException.solverFailed("its model has no value for " + name + i);
            }
            result[i] = value;
        }
        return result;
    }
}
