package org.knownhosts.libfindchars;

import java.util.ArrayList;
import java.util.List;

/// Solved shuffle tables for all vector widths, to build without z3.
///
/// Solve once where z3 is installed and commit the text. Building from it needs
/// no solver, and works on any CPU and in the Rust version of this library. The
/// tables belong to one configuration; regenerate them when targets change.
///
/// ```java
/// static EngineBuilder config() {
///     return Engine.builder()
///             .bytes("space", " \t\r\n")
///             .bytes("punct", ":;{}[]");
/// }
///
/// // On a machine with z3, for example in a disabled test:
/// Files.writeString(Path.of("tokens.tables"), config().solveTables().toString());
///
/// // In production:
/// var engine = config().tables(Tables.parse(text)).build();
/// ```
public final class Tables {

    private static final String HEADER = "findchars-tables 1";
    static final List<Integer> WIDTHS = List.of(16, 32, 64);

    /// `solved[w][r]` holds the groups of round `r` for `WIDTHS[w]`.
    private final List<List<List<GroupTable>>> solved;

    private Tables(List<List<List<GroupTable>>> solved) {
        this.solved = solved;
    }

    static Tables solve(Needs needs) {
        var solver = new Solver();
        return new Tables(WIDTHS.stream().map(width -> needs.solve(width, solver)).toList());
    }

    /// The groups for one width, after checking that they fit `needs`.
    List<List<GroupTable>> select(int width, Needs needs) {
        var rounds = solved.get(WIDTHS.indexOf(width));
        if (rounds.size() != needs.rounds().size()) {
            throw BuildException.invalidTables("the longest character has a different length");
        }
        for (int r = 0; r < rounds.size(); r++) {
            // The value each byte must produce in this round, and does produce.
            int[] wanted = new int[256];
            for (var c : needs.rounds().get(r)) {
                for (int b : c.bytes()) {
                    wanted[b] = c.value();
                }
            }
            int[] actual = new int[256];
            for (var group : rounds.get(r)) {
                var wrong = group.check(width);
                if (wrong != null) {
                    throw BuildException.invalidTables(
                            "width %d, round %d: %s".formatted(width, r, wrong));
                }
                for (var c : group.classes()) {
                    for (int b : c.bytes()) {
                        if (actual[b] != 0) {
                            throw BuildException.invalidTables(
                                    "byte 0x%02X occurs twice in round %d".formatted(b, r));
                        }
                        actual[b] = c.value();
                    }
                }
            }
            for (int b = 0; b < 256; b++) {
                if (wanted[b] != actual[b]) {
                    throw BuildException.invalidTables(
                            "byte 0x%02X has another target in round %d".formatted(b, r));
                }
            }
        }
        return rounds;
    }

    /// Reads tables from their text form.
    ///
    /// @param text what [#toString] returned, in Java or Rust
    /// @return the tables
    /// @throws BuildException if the text is damaged. Whether the tables fit a
    ///                        configuration is checked when an engine is built.
    public static Tables parse(String text) {
        var lines = text.lines().map(String::strip).filter(l -> !l.isEmpty()).toList();
        if (lines.isEmpty() || !lines.getFirst().equals(HEADER)) {
            throw BuildException.invalidTables("the first line is not '" + HEADER + "'");
        }
        if (lines.size() < 2 || !lines.get(1).matches("rounds [1-4]")) {
            throw BuildException.invalidTables("the second line is not 'rounds N'");
        }
        int rounds = lines.get(1).charAt(7) - '0';
        var solved = new ArrayList<List<List<GroupTable>>>();
        for (var _ : WIDTHS) {
            var perRound = new ArrayList<List<GroupTable>>();
            for (int r = 0; r < rounds; r++) {
                perRound.add(new ArrayList<>());
            }
            solved.add(perRound);
        }
        for (var line : lines.subList(2, lines.size())) {
            try {
                parseGroup(line, solved);
            } catch (IllegalArgumentException | IndexOutOfBoundsException _) {
                throw BuildException.invalidTables("this line is damaged: " + line);
            }
        }
        return new Tables(solved);
    }

    private static void parseGroup(String line, List<List<List<GroupTable>>> solved) {
        var fields = line.split(" ", -1);
        int[] lo = unhex(fields[3]);
        int[] hi = unhex(fields[4]);
        if (!fields[0].equals("group") || lo.length != 16 || hi.length != 16) {
            throw new IllegalArgumentException();
        }
        var classes = new ArrayList<ByteClass>();
        int[] internal = new int[fields.length - 5];
        for (int k = 0; k < internal.length; k++) {
            var parts = fields[k + 5].split(":", -1);
            int value = Integer.parseInt(parts[0]);
            internal[k] = Integer.parseInt(parts[1]);
            int[] bytes = unhex(parts[2]);
            if (parts.length != 3 || value < 1 || value > 255 || bytes.length == 0) {
                throw new IllegalArgumentException();
            }
            classes.add(new ByteClass(value, bytes));
        }
        solved.get(WIDTHS.indexOf(Integer.parseInt(fields[1])))
                .get(Integer.parseInt(fields[2]))
                .add(new GroupTable(lo, hi, classes, internal));
    }

    private static String hex(int[] bytes) {
        var s = new StringBuilder();
        for (int b : bytes) {
            s.append("%02x".formatted(b));
        }
        return s.toString();
    }

    private static int[] unhex(String text) {
        byte[] bytes = java.util.HexFormat.of().parseHex(text);
        int[] result = new int[bytes.length];
        for (int i = 0; i < bytes.length; i++) {
            result[i] = bytes[i] & 0xFF;
        }
        return result;
    }

    /// {@return the text form, which [#parse] reads}
    @Override
    public String toString() {
        // One "group WIDTH ROUND LO HI VALUE:INTERNAL:BYTES …" line per group.
        var s = new StringBuilder(HEADER + "\nrounds " + solved.getFirst().size() + "\n");
        for (int w = 0; w < WIDTHS.size(); w++) {
            for (int r = 0; r < solved.get(w).size(); r++) {
                for (var g : solved.get(w).get(r)) {
                    s.append("group %d %d %s %s".formatted(
                            WIDTHS.get(w), r, hex(g.lo()), hex(g.hi())));
                    for (int k = 0; k < g.internal().length; k++) {
                        var c = g.classes().get(k);
                        s.append(" %d:%d:%s".formatted(c.value(), g.internal()[k], hex(c.bytes())));
                    }
                    s.append('\n');
                }
            }
        }
        return s.toString();
    }
}
