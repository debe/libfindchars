package org.knownhosts.libfindchars;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTimeout;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.PosixFilePermissions;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.TreeMap;
import java.util.stream.IntStream;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.condition.DisabledOnOs;
import org.junit.jupiter.api.condition.OS;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;

@DisabledOnOs(OS.WINDOWS)
class SolverTest {

    @TempDir
    Path dir;

    private static List<ByteClass> singles(IntStream bytes) {
        var classes = new ArrayList<ByteClass>();
        bytes.forEach(b -> classes.add(new ByteClass(classes.size() + 1, b)));
        return classes;
    }

    private Solver stub(String script) throws IOException {
        var file = dir.resolve("z3");
        Files.writeString(file, "#!/bin/sh\nif [ \"$1\" = --version ]; then "
                + "echo 'Z3 version 4.16.0'; exit; fi\ncat >/dev/null\n" + script + "\n");
        Files.setPosixFilePermissions(file, PosixFilePermissions.fromString("rwxr-xr-x"));
        return new Solver(() -> Z3.at(file.toString()));
    }

    private static void assertCovers(int width, List<ByteClass> classes, List<GroupTable> groups) {
        var covered = new TreeMap<Integer, Integer>();
        for (var group : groups) {
            assertNull(group.check(width));
            for (var c : group.classes()) {
                for (int b : c.bytes()) {
                    assertNull(covered.put(b, c.value()), "twice: " + b);
                }
            }
        }
        var wanted = new TreeMap<Integer, Integer>();
        classes.forEach(c -> IntStream.of(c.bytes()).forEach(b -> wanted.put(b, c.value())));
        assertEquals(wanted, covered);
    }

    @Test
    void solve001CheckRejectsEveryHarmfulCorruption() {
        var classes = singles(",\"\n\r".chars());
        for (int entry = 0; entry < 32; entry++) {
            for (int bit = 0; bit < 8; bit++) {
                var good = DirectSolver.construct(16, classes);
                var bad = DirectSolver.construct(16, classes);
                (entry < 16 ? bad.lo() : bad.hi())[entry % 16] ^= 1 << bit;
                boolean harmless = IntStream.range(0, 256).allMatch(b -> value(good, b) == value(bad, b));
                if (!harmless) {
                    assertNotNull(bad.check(16));
                }
            }
        }
    }

    private static int value(GroupTable table, int b) {
        for (int k = 0; k < table.internal().length; k++) {
            if ((table.raw(b) & 15) == table.internal()[k]) {
                return table.classes().get(k).value();
            }
        }
        return 0;
    }

    @Test
    void solve002MissingSolverIsReportedOnlyWhenNeeded() {
        var solver = new Solver(() -> Z3.at("/nonexistent/z3"));
        solver.solveRound(16, singles("abcd".chars()));
        var e = assertThrows(BuildException.class,
                () -> solver.solveRound(16, singles("abcde".chars())));
        assertEquals("FC009", e.code());
    }

    @ParameterizedTest
    @CsvSource(delimiter = '|', textBlock = """
            exit 3                        | printed nothing
            echo hello                    | it printed: hello
            echo '(error "line 1: bad")'  | line 1: bad
            echo sat                      | no value for lo0
            """)
    void solve002FailuresAreDistinguished(String script, String message) throws IOException {
        var solver = stub(script.replace("''", "'"));
        var e = assertThrows(BuildException.class,
                () -> solver.solveRound(16, singles("abcdefg".chars())));
        assertEquals("FC010", e.code());
        assertTrue(e.getMessage().contains(message), e.getMessage());
    }

    @Test
    void solve001WrongAnswersAreCaught() throws IOException {
        var solver = stub("echo sat; for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do "
                + "echo \"(lo$i #x01) (hi$i #x01)\"; done; "
                + "for i in 0 1 2 3 4 5 6; do echo \"(v$i #x0$((i+1)))\"; done");
        var e = assertThrows(BuildException.class,
                () -> solver.solveRound(16, singles("abcdefg".chars())));
        assertTrue(e.getMessage().contains("table is wrong"), e.getMessage());
    }

    @Test
    void solve002AnUnresponsiveProcessIsStopped() {
        assertTimeout(Duration.ofSeconds(10), () -> {
            var reply = Z3.run(List.of("/bin/sh", "-c", "sleep 30"), "x".repeat(1 << 20), 200);
            assertTrue(reply.killed());
            assertEquals(false, Z3.isSat(reply));
        });
    }

    @Test
    void solve003DirectHandlesSmallConfigurations() {
        var random = new Random(5);
        for (int width : Tables.WIDTHS) {
            int limit = Integer.numberOfTrailingZeros(width);
            for (int turn = 0; turn < 500; turn++) {
                var classes = singles(random.ints(0, 256).distinct().limit(limit));
                assertCovers(width, classes, List.of(DirectSolver.construct(width, classes)));
            }
            assertNull(DirectSolver.construct(width, singles(IntStream.rangeClosed(0, limit))));
            for (var set : List.of(",;", "\t\n\r ", "\"'", "()[]{}", "0123456789ABCDEFabcdef")) {
                var c = new ByteClass(7, set.chars().sorted().toArray());
                assertCovers(width, List.of(c), List.of(DirectSolver.construct(width, List.of(c))));
                assertCovers(width, List.of(c), DirectSolver.spread(width, c));
            }
        }
    }

    @Test
    void solve005SplittingTerminatesWithoutAnyAnswer() throws IOException {
        var solver = stub("echo unknown");
        var classes = singles(IntStream.range(0, 20).map(i -> i * 2));
        classes.add(new ByteClass(99, IntStream.range(0, 60).map(i -> i * 2 + 1).toArray()));
        for (int width : Tables.WIDTHS) {
            assertCovers(width, classes, solver.solveRound(width, classes));
        }
    }

    /// Byte-for-byte what the Rust implementation writes.
    @Test
    void solve007ScriptsMatchTheSharedFiles() throws IOException {
        var golden = Path.of("../../spec/smt");
        assertEquals(Files.readString(golden.resolve("w16-single.smt2")),
                SmtScript.write(16, List.of(new ByteClass(1, ','))));
        assertEquals(Files.readString(golden.resolve("w32-sets.smt2")),
                SmtScript.write(32, List.of(new ByteClass(1, '\t', '\n', '\r', ' '),
                        new ByteClass(2, ':', ';', '{', '}'))));
        assertEquals(Files.readString(golden.resolve("w64-high.smt2")),
                SmtScript.write(64, List.of(new ByteClass(1, 0xC3), new ByteClass(2, 0xE2, 0xFF))));
    }
}
