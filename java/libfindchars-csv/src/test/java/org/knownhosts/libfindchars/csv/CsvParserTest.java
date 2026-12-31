package org.knownhosts.libfindchars.csv;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.OptionalInt;
import java.util.Random;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.knownhosts.libfindchars.BuildException;
import org.knownhosts.libfindchars.Matches;

/// Requirements CSV-001 to CSV-014.
class CsvParserTest {

    private static MemorySegment segment(String data) {
        return MemorySegment.ofArray(data.getBytes(StandardCharsets.UTF_8));
    }

    private static List<List<String>> text(Csv csv) {
        return csv.rows().stream().map(Csv.Row::values).toList();
    }

    private static List<List<String>> parse(String data) {
        return text(CsvParser.builder().build().parse(segment(data)));
    }

    @Test
    void csv001Rfc4180() {
        assertEquals(List.of(List.of("a", "b"), List.of("1", "2")), parse("a,b\r\n1,2\r\n"));
        assertEquals(List.of(List.of("a,b", "c\nd")), parse("\"a,b\",\"c\nd\"\n"));
        assertEquals(List.of(List.of("say \"hi\"", "x")), parse("\"say \"\"hi\"\"\",x"));
    }

    @Test
    void csv005And006OtherDelimiterAndQuote() {
        var parser = CsvParser.builder().delimiter('\t').quote('\'').build();
        assertEquals(List.of(List.of("it's\t", "\"x\"")),
                text(parser.parse(segment("'it''s\t'\t\"x\""))));
    }

    @Test
    void csv005ConflictingBytesAreRejected() {
        for (char delimiter : new char[] {'"', '\n', '\r'}) {
            var builder = CsvParser.builder().delimiter(delimiter);
            assertEquals("FC006", assertThrows(BuildException.class, builder::build).code());
        }
        assertThrows(IllegalArgumentException.class, () -> CsvParser.builder().quote('«'));
    }

    @Test
    void csv007Header() {
        var parser = CsvParser.builder().header(true).build();
        var csv = parser.parse(segment("name,\"a,ge\"\nAda,36\n"));
        assertEquals(OptionalInt.of(1), csv.column("a,ge"));
        assertEquals(OptionalInt.empty(), csv.column("x"));
        assertEquals(List.of(List.of("Ada", "36")), text(csv));
        var empty = parser.parse(segment(""));
        assertTrue(empty.header().isEmpty() && empty.isEmpty());
        var onlyHeader = parser.parse(segment("name"));
        assertTrue(onlyHeader.header().isPresent() && onlyHeader.isEmpty());
    }

    @Test
    void csv008And009RawFieldsAreSlicesOfTheInput() {
        var data = MemorySegment.ofArray(new byte[] {'"', 'd', '"', '"', '"', ',', (byte) 0xFF});
        var row = CsvParser.builder().build().parse(data).row(0);
        assertEquals("d\"", row.get(0));
        assertEquals(-1, row.raw(0).mismatch(data.asSlice(0, 5)));
        assertEquals(data.asSlice(0, 5).address(), row.raw(0).address());
        assertEquals("\uFFFD", row.get(1));
        assertThrows(IndexOutOfBoundsException.class, () -> row.get(2));
        assertThrows(IndexOutOfBoundsException.class, () -> row.raw(-1));
    }

    @Test
    void csv010To013Edges() {
        assertEquals(List.of(), parse(""));
        assertEquals(List.of(List.of("")), parse("\n"));
        assertEquals(List.of(List.of("", "")), parse(","));
        assertEquals(List.of(List.of("a", "", "c")), parse("a,,c"));
        assertEquals(List.of(List.of("a", "b", "")), parse("a,b,\n"));
        assertEquals(List.of(List.of("a"), List.of(""), List.of("b")), parse("a\n\nb"));
        assertEquals(List.of(List.of("a"), List.of("b"), List.of("c")), parse("a\rb\r\nc\n"));
        assertEquals(List.of(List.of("a"), List.of(""), List.of("b")), parse("a\r\r\nb"));
        assertEquals(List.of(List.of("\"open,\nx")), parse("\"open,\nx"));
        assertEquals(List.of(List.of("\"")), parse("\""));
        assertEquals(List.of(List.of("")), parse("\"\""));
    }

    @Test
    void csv012FieldAcrossManyChunks() {
        var field = "x,\n".repeat(5_000);
        assertEquals(List.of(List.of(field, "y")), parse("\"" + field + "\",y"));
    }

    @Test
    void parsesAMappedFile(@TempDir Path dir) throws IOException {
        var file = Files.writeString(dir.resolve("a.csv"), "a,é\n1,2\n");
        try (var arena = Arena.ofConfined()) {
            assertEquals(List.of(List.of("a", "é"), List.of("1", "2")),
                    text(CsvParser.builder().build().parse(file, arena)));
        }
    }

    /// A byte-at-a-time parser as the reference.
    private static List<List<String>> reference(String data) {
        var rows = new ArrayList<List<String>>();
        var row = new ArrayList<String>();
        int start = 0;
        boolean inside = false;
        for (int i = 0; i < data.length(); i++) {
            char c = data.charAt(i);
            if (c == '"') {
                inside = !inside;
            } else if (!inside && (c == ',' || c == '\n' || c == '\r')) {
                row.add(data.substring(start, i));
                if (c != ',') {
                    rows.add(List.copyOf(row));
                    row.clear();
                    if (c == '\r' && data.startsWith("\n", i + 1)) {
                        i++;
                    }
                }
                start = i + 1;
            }
        }
        if (start < data.length() || !row.isEmpty()) {
            row.add(data.substring(start));
            rows.add(List.copyOf(row));
        }
        return rows;
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void csv002And003RandomInputEqualsTheReference(int bits) {
        var random = new Random(7);
        var matches = new Matches();
        var parser = CsvParser.builder().vectorBits(bits).build();
        var alphabets = List.of("\",\n\r", "a\",\n\rbcdefg",
                "abcdefghijklmnopqrstuvwxyz,\n\"\r0123456789");
        for (int turn = 0; turn < 20_000; turn++) {
            var alphabet = alphabets.get(turn % 3);
            var text = new StringBuilder();
            for (int n = random.nextInt(300); n > 0; n--) {
                text.append(alphabet.charAt(random.nextInt(alphabet.length())));
            }
            var data = text.toString();
            var actual = new ArrayList<List<String>>();
            for (var row : parser.parse(segment(data), matches)) {
                var fields = new ArrayList<String>();
                for (int c = 0; c < row.size(); c++) {
                    fields.add(new String(row.raw(c).toArray(java.lang.foreign.ValueLayout.JAVA_BYTE),
                            StandardCharsets.UTF_8));
                }
                actual.add(fields);
            }
            assertEquals(reference(data), actual, data);
        }
    }
}
