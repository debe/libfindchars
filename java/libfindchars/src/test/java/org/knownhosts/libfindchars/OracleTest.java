package org.knownhosts.libfindchars;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HexFormat;
import java.util.List;
import java.util.Random;
import java.util.stream.IntStream;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

/// ENGINE-001: at every vector size, an engine finds what a naive search finds.
class OracleTest {

    private static Target bytes(String s) {
        return new Target.Bytes("t", s.chars().sorted().distinct().toArray());
    }

    private static Target character(int c) {
        return new Target.Character("t", c);
    }

    private static Target range(int from, int to) {
        return new Target.Range("t", from, to);
    }

    private static Engine build(List<Target> targets, int bits) {
        return builder(targets, bits).build();
    }

    private static EngineBuilder builder(List<Target> targets, int bits) {
        var builder = Engine.builder().vectorBits(bits);
        for (int i = 0; i < targets.size(); i++) {
            var name = "t" + i;
            switch (targets.get(i)) {
                case Target.Bytes(_, var values) -> {
                    byte[] raw = new byte[values.length];
                    for (int k = 0; k < raw.length; k++) {
                        raw[k] = (byte) values[k];
                    }
                    builder.bytes(name, raw);
                }
                case Target.Character(_, int c) -> builder.character(name, c);
                case Target.Range(_, int from, int to) -> builder.range(name, from, to);
            }
        }
        return builder;
    }

    /// Cases whose results Lean computed from the definition it proves the scan
    /// loop against. `lake exe corpus` in `lean/` writes the file.
    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void reproducesTheLeanCorpus(int bits) throws IOException {
        var hex = HexFormat.of();
        var text = Files.readString(Path.of("../../spec/corpus/scan.txt"));
        var matches = new Matches();
        for (var part : text.substring(text.indexOf("\ncase ") + 6).split("\ncase ")) {
            var lines = part.lines().toList();
            var targets = new ArrayList<Target>();
            for (var line : lines) {
                var words = line.split(" ");
                switch (words[0]) {
                    case "bytes" -> targets.add(bytes(new String(
                            hex.parseHex(words[1]), StandardCharsets.ISO_8859_1)));
                    case "char" -> targets.add(character(Integer.parseInt(words[1])));
                    case "range" -> targets.add(range(
                            HexFormat.fromHexDigits(words[1]), HexFormat.fromHexDigits(words[2])));
                    default -> { }
                }
            }
            var builder = builder(targets, bits);
            if (!lines.getFirst().equals("-")) {
                builder.suppressQuoted("t" + lines.getFirst());
            }
            Engine engine;
            try {
                engine = builder.build();
            } catch (BuildException e) {
                assertEquals("FC009", e.code(), e.getMessage());
                continue;
            }
            var inputs = lines.stream().filter(line -> line.startsWith("data ")).toList();
            assertTrue(!inputs.isEmpty());
            for (var line : inputs) {
                var sides = line.substring(5).split("=", 2);
                var expected = Arrays.stream(sides[1].trim().split(" "))
                        .filter(m -> !m.isEmpty())
                        .map(m -> m.split(":"))
                        .map(m -> new Match(Long.parseLong(m[0]), Integer.parseInt(m[1])))
                        .toList();
                var data = MemorySegment.ofArray(hex.parseHex(sides[0].trim()));
                assertEquals(expected, list(engine.find(data, matches)), () -> targets + " " + line);
            }
        }
    }

    private static boolean matches(Target target, byte[] data, int at) {
        return switch (target) {
            case Target.Character(_, int c) -> {
                byte[] utf8 = Character.toString(c).getBytes(StandardCharsets.UTF_8);
                yield at + utf8.length <= data.length
                        && Arrays.equals(data, at, at + utf8.length, utf8, 0, utf8.length);
            }
            default -> Arrays.stream(target.singleBytes()).anyMatch(b -> b == (data[at] & 0xFF));
        };
    }

    private static List<Match> naive(List<Target> targets, byte[] data) {
        var found = new ArrayList<Match>();
        for (int at = 0; at < data.length; at++) {
            for (int t = 0; t < targets.size(); t++) {
                if (matches(targets.get(t), data, at)) {
                    found.add(new Match(at, t));
                    break;
                }
            }
        }
        return found;
    }

    private static List<Match> list(Matches matches) {
        var found = new ArrayList<Match>();
        matches.forEach(found::add);
        return found;
    }

    /// Checks random and hostile inputs of every length around the chunk sizes.
    ///
    /// @return whether the configuration could be built, given z3 may be missing
    private static boolean check(List<Target> targets, int bits, Random random) {
        Engine engine;
        try {
            engine = build(targets, bits);
        } catch (BuildException e) {
            assertEquals("FC009", e.code(), e.getMessage());
            return false;
        }
        // Bytes that are likely to match, or to almost match.
        var likely = new ByteArrayOutputStream();
        likely.writeBytes(new byte[] {0, 0x7F, (byte) 0x80, (byte) 0xFF});
        for (var target : targets) {
            switch (target) {
                case Target.Bytes(_, var values) -> Arrays.stream(values).forEach(likely::write);
                case Target.Character c -> Arrays.stream(c.utf8()).forEach(likely::write);
                case Target.Range(_, int from, int to) -> {
                    likely.write(from - 1);
                    likely.write(from);
                    likely.write(to);
                    likely.write(to + 1);
                }
            }
        }
        byte[] pool = likely.toByteArray();
        var matches = new Matches();
        try (var arena = Arena.ofConfined()) {
            for (int len : IntStream.concat(IntStream.range(0, 200), IntStream.of(256, 257, 1000)).toArray()) {
                // `len` bytes of input, followed by bytes that must not matter.
                byte[] buffer = new byte[len + 8];
                for (int i = 0; i < buffer.length; i++) {
                    buffer[i] = random.nextInt(3) == 0
                            ? (byte) random.nextInt(256) : pool[random.nextInt(pool.length)];
                }
                // Complete characters, across chunks and across the end.
                for (int at = 0; at <= len; at += 8) {
                    place(targets, random, buffer, at);
                }
                place(targets, random, buffer, Math.max(len - 1, 0));

                byte[] data = Arrays.copyOf(buffer, len);
                var expected = naive(targets, data);
                var heap = MemorySegment.ofArray(buffer).asSlice(0, len);
                assertEquals(expected, list(engine.find(heap, matches)),
                        () -> bits + " " + targets + " " + Arrays.toString(data));
                var nativeCopy = arena.allocate(buffer.length).copyFrom(MemorySegment.ofArray(buffer));
                assertEquals(expected, list(engine.find(nativeCopy.asSlice(0, len), matches)));
            }
        }
        return true;
    }

    private static void place(List<Target> targets, Random random, byte[] buffer, int at) {
        if (targets.get(random.nextInt(targets.size())) instanceof Target.Character c) {
            int[] utf8 = c.utf8();
            for (int i = 0; i < utf8.length; i++) {
                buffer[at + i] = (byte) utf8[i];
            }
        }
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void chosenConfigurations(int bits) {
        var random = new Random(1);
        var small = List.of(
                List.of(bytes(",")),
                List.of(bytes("\0")),
                List.of(range(0, 255)),
                List.of(range(0, 0)),
                List.of(range(0x70, 0x90)),
                List.of(range(0x80, 0xBF), character('é')),
                // Same length and same last byte.
                List.of(character('é'), character('Ʃ')),
                // Shared lead and shared continuation bytes, all lengths.
                List.of(character('é'), character('ñ'), character('™'), character(0x1F600)),
                List.of(character('€'), bytes("\""), range('0', '9')),
                List.of(bytes(" \t\r\n"), bytes(",")),
                List.of(character(0x10410)));
        for (var targets : small) {
            assertTrue(check(targets, bits, random), () -> "must build without z3: " + targets);
        }
        check(List.of(bytes(" \t\r\n"), bytes(":;{}[]")), bits, random);
        // More characters than the plan keeps in fields.
        for (var text : List.of("éñüßøå", "éñ€™…ß", "éñ€™😀😁,")) {
            check(text.codePoints().mapToObj(OracleTest::character).toList(), bits, random);
        }
        check("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~".chars().mapToObj(OracleTest::character).toList(),
                bits, random);
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void randomConfigurations(int bits) {
        var random = new Random(2);
        for (int turn = 0; turn < 40; turn++) {
            var targets = new ArrayList<Target>();
            for (int n = random.nextInt(1, 7); n > 0; n--) {
                var candidate = switch (random.nextInt(4)) {
                    case 0, 1 -> new Target.Bytes("t" + n,
                            random.ints(random.nextInt(1, 4), 0, 128).sorted().distinct().toArray());
                    case 2 -> new Target.Character("t" + n, random.nextInt(0x80, 0x3000));
                    default -> {
                        int from = random.nextInt(0xC0);
                        yield new Target.Range("t" + n, from, random.nextInt(from, 0xC0));
                    }
                };
                targets.add(candidate);
                try {
                    Target.validate(targets);
                } catch (BuildException _) {
                    targets.removeLast();
                }
            }
            check(targets, bits, random);
        }
    }

    @Test
    void engine010StorageGrowsAndIsReplaced() {
        var engine = Engine.builder().range("all", 0, 255).build();
        var matches = new Matches(0);
        engine.find(new byte[100_000], matches);
        assertEquals(100_000, matches.size());
        for (int i = 0; i < matches.size(); i++) {
            assertEquals(i, matches.position(i));
        }
        assertEquals(2, engine.find(new byte[2], matches).size());
        assertTrue(engine.find(new byte[0], matches).isEmpty());
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void vpaQuotesEqualASequentialScan(int bits) {
        var random = new Random(3);
        var engine = Engine.builder().bytes("comma", ",").bytes("quote", "\"")
                .suppressQuoted("quote").vectorBits(bits).build();
        var matches = new Matches();
        for (int turn = 0; turn < 3_000; turn++) {
            int rarity = new int[] {2, 10, 100}[turn % 3];
            byte[] data = new byte[random.nextInt(300)];
            var expected = new ArrayList<Match>();
            boolean inside = false;
            for (int i = 0; i < data.length; i++) {
                int kind = random.nextInt(rarity);
                data[i] = (byte) (kind == 0 ? '"' : kind == 1 ? ',' : 'x');
                if (kind == 0) {
                    inside = !inside;
                    expected.add(new Match(i, 1));
                } else if (kind == 1 && !inside) {
                    expected.add(new Match(i, 0));
                }
            }
            assertEquals(expected, list(engine.find(data, matches)));
        }
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void vpaFilterStateSpansChunksButNotScans(int bits) {
        // NUL is a target: padding must never reach the filter.
        var engine = Engine.builder().range("low", 0, 'z').vectorBits(bits)
                .filter((lanes, state) -> {
                    byte[] bytes = lanes.toArray();
                    for (int i = 0; i < bytes.length; i++) {
                        if (bytes[i] != 0 && ++state[7] % 2 == 0) {
                            bytes[i] = 0;
                        }
                    }
                    return jdk.incubator.vector.ByteVector.fromArray(lanes.species(), bytes, 0);
                }).build();
        var matches = new Matches();
        for (int len = 0; len < 200; len++) {
            var expected = IntStream.range(0, len).filter(i -> i % 2 == 0)
                    .mapToObj(i -> new Match(i, 0)).toList();
            assertEquals(expected, list(engine.find(new byte[len], matches)));
        }
    }

    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void vpaPrefixScansEqualSequentialTotals(int bits) {
        var random = new Random(4);
        var species = jdk.incubator.vector.VectorSpecies.of(byte.class,
                jdk.incubator.vector.VectorShape.forBitSize(bits));
        for (int turn = 0; turn < 2_000; turn++) {
            byte[] in = new byte[species.length()];
            random.nextBytes(in);
            byte[] xor = in.clone();
            byte[] sum = in.clone();
            for (int i = 1; i < in.length; i++) {
                xor[i] ^= xor[i - 1];
                sum[i] += sum[i - 1];
            }
            var v = jdk.incubator.vector.ByteVector.fromArray(species, in, 0);
            assertEquals(Arrays.toString(xor), Arrays.toString(PrefixScan.xor(v).toArray()));
            assertEquals(Arrays.toString(sum), Arrays.toString(PrefixScan.sum(v).toArray()));
        }
    }
}
