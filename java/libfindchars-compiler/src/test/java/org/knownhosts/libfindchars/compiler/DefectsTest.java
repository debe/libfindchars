package org.knownhosts.libfindchars.compiler;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.MethodSource;
import org.knownhosts.libfindchars.api.MatchStorage;
import org.knownhosts.libfindchars.generator.CompilationMode;
import org.knownhosts.libfindchars.generator.Utf8EngineBuilder;

import jdk.incubator.vector.ByteVector;
import jdk.incubator.vector.VectorSpecies;

/**
 * Reproductions of the defects listed in the 1.0 overhaul plan. Each test states
 * the behaviour 1.0 must have, so on the 0.x code a failure confirms the defect.
 *
 * <p>Every species runs on every machine: widths the CPU lacks fall back to
 * plain Java, which is slow but has the same semantics.
 */
class DefectsTest {

    record Setup(VectorSpecies<Byte> species, CompilationMode mode) {
        Utf8EngineBuilder.Builder builder() {
            return Utf8EngineBuilder.builder().species(species).compilationMode(mode);
        }
    }

    record Hit(long position, int id) {}

    static List<Setup> setups() {
        var out = new ArrayList<Setup>();
        for (var species : List.of(ByteVector.SPECIES_128, ByteVector.SPECIES_256, ByteVector.SPECIES_512)) {
            out.add(new Setup(species, CompilationMode.BYTECODE_INLINE));
            out.add(new Setup(species, CompilationMode.JIT));
        }
        return out;
    }

    static List<Hit> find(Utf8EngineBuilder.Utf8BuildResult result, byte[] data) {
        var storage = new MatchStorage(16, 64);
        var view = result.engine().find(data, storage);
        var hits = new ArrayList<Hit>();
        for (int i = 0; i < view.size(); i++) {
            hits.add(new Hit(view.getPositionAt(storage, i), view.getLiteralAt(storage, i) & 0xFF));
        }
        return hits;
    }

    static long[] positions(List<Hit> hits) {
        return hits.stream().mapToLong(Hit::position).toArray();
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d1CharactersSharingTheLastByteHaveDistinctIds(Setup setup) {
        var result = setup.builder()
                .codepoint("eacute", 0xE9)   // C3 A9
                .codepoint("esh", 0x1A9)     // C6 A9
                .build();
        assertNotEquals(result.literals().get("eacute"), result.literals().get("esh"));
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d2OverlappingTargetsNeverReportAForeignId(Setup setup) {
        Utf8EngineBuilder.Utf8BuildResult result;
        try {
            result = setup.builder().codepoints("five", '5')
                    .range("digit", (byte) '0', (byte) '9').build();
        } catch (IllegalArgumentException rejected) {
            return; // rejecting the overlap is the 1.0 behaviour
        }
        Map<String, Byte> literals = result.literals();
        for (var hit : find(result, new byte[] {'5'})) {
            assertTrue(literals.containsValue((byte) hit.id()),
                    "ID " + hit.id() + " belongs to no target " + literals);
        }
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d3NulIsNotReportedPastTheEnd(Setup setup) {
        var result = setup.builder().codepoints("nul", 0).build();
        assertArrayEquals(new long[] {2}, positions(find(result, new byte[] {'a', 'b', 0})));
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d3RangeFromZeroIsNotReportedPastTheEnd(Setup setup) {
        var result = setup.builder().codepoints("comma", ',')
                .range("control", (byte) 0, (byte) 0x1F).build();
        assertArrayEquals(new long[] {1}, positions(find(result, new byte[] {'a', 9, 'b'})));
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d4RangeCrossing0x7f(Setup setup) {
        var result = setup.builder().codepoints("comma", ',')
                .range("wide", (byte) 0x70, (byte) 0x90).build();
        byte[] data = {0x6F, 0x70, 0x7F, (byte) 0x80, (byte) 0x90, (byte) 0x91};
        assertArrayEquals(new long[] {1, 2, 3, 4}, positions(find(result, data)));
    }

    @ParameterizedTest
    @MethodSource("setups")
    void d8RangeIdsStayInsideTheNamespace(Setup setup) {
        int width = setup.species().vectorByteSize();
        var builder = setup.builder().codepoints("comma", ',');
        for (int i = 0; i < width; i++) {
            builder.range("r" + i, (byte) (0x40 + i % 32), (byte) (0x40 + i % 32));
        }
        try {
            var ids = builder.build().literals().values();
            assertTrue(ids.stream().allMatch(id -> (id & 0xFF) < width), "IDs beyond " + (width - 1) + ": " + ids);
        } catch (IllegalArgumentException rejected) {
            // too many targets for this width: rejecting is the 1.0 behaviour
        }
    }

    /** Defect 9: lanes 32 and up must survive decoding on 64-byte vectors. */
    @ParameterizedTest
    @MethodSource("setups")
    void d9EveryLaneDecodes(Setup setup) {
        var result = setup.builder().codepoints("comma", ',').build();
        byte[] data = new byte[200];
        java.util.Arrays.fill(data, (byte) ',');
        var hits = find(result, data);
        assertEquals(200, hits.size());
        for (int i = 0; i < 200; i++) {
            assertEquals(i, hits.get(i).position());
        }
    }
}
