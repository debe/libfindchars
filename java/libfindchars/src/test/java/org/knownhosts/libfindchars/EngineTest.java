package org.knownhosts.libfindchars;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.lang.foreign.Arena;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.nio.file.StandardOpenOption;
import java.util.ArrayList;
import java.util.OptionalInt;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/// Building: identities, rejected configurations, saved tables.
class EngineTest {

    private static String code(EngineBuilder builder) {
        var e = assertThrows(BuildException.class, builder::build);
        assertTrue(e.getMessage().startsWith(e.code()));
        return e.code();
    }

    private static EngineBuilder b() {
        return Engine.builder();
    }

    @Test
    void engine003IdentitiesFollowDeclarationOrder() {
        var engine = b().range("digit", '0', '9').character("eacute", 'é').bytes("comma", ",").build();
        assertEquals(OptionalInt.of(1), engine.target("eacute"));
        assertEquals("comma", engine.name(2));
        assertEquals(OptionalInt.empty(), engine.target("x"));
    }

    @Test
    void engine012InvalidConfigurationsAreRejected() {
        assertEquals("FC001", code(b()));
        var many = b();
        for (int i = 0; i < 256; i++) {
            many.character("c" + i, 0x1000 + i);
        }
        assertEquals("FC002", code(many));
        assertEquals("FC003", code(b().bytes("a", "x").bytes("a", "y")));
        assertEquals("FC004", code(b().bytes("a", "")));
        assertEquals("FC004", code(b().range("a", 9, 1)));
        assertEquals("FC005", code(b().bytes("a", "é")));
        assertEquals("FC007", code(b().bytes("a", "x").suppressQuoted("quot")));
        assertThrows(IllegalArgumentException.class, () -> b().character("a", "ab"));
        assertThrows(IllegalArgumentException.class, () -> b().character("a", 0xD800));
        assertThrows(IllegalArgumentException.class, () -> b().range("a", -1, 5));
    }

    @Test
    void engine016OverlapsAreRejected() {
        var e = assertThrows(BuildException.class,
                () -> b().bytes("five", "5").range("digit", '0', '9').build());
        assertTrue(e.getMessage().contains("'five' and 'digit' both match byte 0x35"), e.getMessage());
        assertEquals("FC006", code(b().character("a", 'x').bytes("b", "xy")));
        assertEquals("FC006", code(b().character("a", 'é').character("b", 'é')));
        assertEquals("FC006", code(b().character("a", 'é').range("b", 0xC0, 0xFF)));
        // é is C3 A9: its second byte is no start of a match, so this is fine.
        b().character("a", 'é').range("b", 0x80, 0xBF).build();
    }

    @Test
    void engine017UnsupportedVectorSizesAreRejected() {
        var e = assertThrows(BuildException.class, () -> b().vectorBits(64));
        assertTrue(e.getMessage().contains("64"), e.getMessage());
    }

    /// Scans a sparse file, which takes no space on disk or heap.
    @Test
    void engine018OffsetsBeyond4GiB(@TempDir Path directory) throws IOException {
        long at = (4L << 30) + 5;
        var engine = b().bytes("comma", ",").build();
        try (var arena = Arena.ofConfined();
                var file = FileChannel.open(directory.resolve("sparse"), StandardOpenOption.CREATE_NEW,
                        StandardOpenOption.READ, StandardOpenOption.WRITE, StandardOpenOption.SPARSE)) {
            file.write(ByteBuffer.wrap(new byte[] {',', 'x'}), at);
            var data = file.map(FileChannel.MapMode.READ_ONLY, 0, at + 2, arena);
            var matches = new Matches();
            engine.find(data, matches);
            assertEquals(1, matches.size());
            assertEquals(at, matches.position(0));
        }
    }

    @Test
    void engine014OneEngineServesManyThreads() throws Exception {
        var engine = b().bytes("comma", ",").bytes("quote", "\"").suppressQuoted("quote").build();
        try (var threads = Executors.newFixedThreadPool(8)) {
            var results = new ArrayList<Future<?>>();
            for (int n = 0; n < 8; n++) {
                int size = n * 100;
                results.add(threads.submit(() -> {
                    byte[] data = ",\",\"".repeat(size).getBytes();
                    var matches = new Matches();
                    for (int i = 0; i < 200; i++) {
                        assertEquals(3 * size, engine.find(data, matches).size());
                    }
                }));
            }
            for (var result : results) {
                result.get();
            }
        }
    }

    @Test
    void solve008TablesRoundTripAndDetectChanges() {
        var text = b().bytes("comma", ",").character("eacute", 'é').character("euro", '€')
                .solveTables().toString();
        var tables = Tables.parse(text);
        assertEquals(text, tables.toString());
        for (int bits : new int[] {128, 256, 512}) {
            var engine = b().bytes("comma", ",").character("eacute", 'é').character("euro", '€')
                    .vectorBits(bits).tables(tables).build();
            assertEquals(3, engine.find("é,€".getBytes(), new Matches()).size());
        }
        assertEquals("FC011", code(b().bytes("comma", ",").tables(tables)));
        assertEquals("FC011", code(b().bytes("comma", ";").character("eacute", 'é')
                .character("euro", '€').tables(tables)));
        assertEquals("FC011", code(b().character("eacute", 'é').bytes("comma", ",")
                .character("euro", '€').tables(tables)));
    }

    /// The files are written by the Rust tests.
    @Test
    void solve008TablesAreSharedWithRust() throws IOException {
        var dir = java.nio.file.Path.of("../../spec/tables");
        assertEquals(java.nio.file.Files.readString(dir.resolve("direct.tables")),
                b().bytes("comma", ",").character("eacute", 'é').character("euro", '€')
                        .solveTables().toString());
        var tables = Tables.parse(java.nio.file.Files.readString(dir.resolve("z3.tables")));
        for (int bits : new int[] {128, 256, 512}) {
            var engine = b().bytes("space", " \t\r\n").bytes("open", "([{").bytes("close", ")]}")
                    .bytes("operator", "+-*/=<>").character("grin", "😀")
                    .vectorBits(bits).tables(tables).build();
            var found = new ArrayList<Long>();
            engine.find("a (b)<😀;".getBytes(), new Matches()).forEach(m -> found.add(m.position()));
            assertEquals(java.util.List.of(1L, 2L, 4L, 5L, 6L), found);
        }
    }

    @Test
    void solve008DamagedTablesNeverGiveWrongMatches() {
        var text = b().bytes("comma", ",").character("eacute", 'é').solveTables().toString();
        var good = Tables.parse(text);
        var needs = Needs.of(java.util.List.of(
                new Target.Bytes("comma", new int[] {','}), new Target.Character("eacute", 'é')));
        int rejected = 0;
        for (int i = 0; i < text.length(); i++) {
            for (var replacement : new String[] {"0", "7", "f", " ", ":", "\n", "é", ""}) {
                var damaged = text.substring(0, i) + replacement + text.substring(i + 1);
                Tables tables;
                try {
                    tables = Tables.parse(damaged);
                    Tables.WIDTHS.forEach(width -> tables.select(width, needs));
                } catch (BuildException e) {
                    assertEquals("FC011", e.code());
                    rejected++;
                    continue;
                }
                // Accepted: then every byte must still yield the same value.
                for (int width : Tables.WIDTHS) {
                    for (int r = 0; r < 2; r++) {
                        for (int b = 0; b < 256; b++) {
                            assertEquals(value(good, width, r, b, needs),
                                    value(tables, width, r, b, needs), damaged);
                        }
                    }
                }
            }
        }
        assertTrue(rejected > text.length());
    }

    private static int value(Tables tables, int width, int round, int b, Needs needs) {
        int value = 0;
        for (var group : tables.select(width, needs).get(round)) {
            for (int k = 0; k < group.internal().length; k++) {
                if ((group.raw(b) & (width - 1)) == group.internal()[k]) {
                    value |= group.classes().get(k).value();
                }
            }
        }
        return value;
    }
}
