package org.knownhosts.libfindchars;

import java.util.Arrays;
import java.util.List;
import java.util.function.IntFunction;

import jdk.incubator.vector.ByteVector;
import jdk.incubator.vector.VectorSpecies;

/// Everything [ScanLoop] needs. Arrays hold full vectors, one after the other.
///
/// @param species    vector type
/// @param roundCount number of rounds, 1 to 4
/// @param round0     groups of the first round, each as three vectors: tables for
///                   the low nibble, the high nibble, and from internal to final
///                   values
/// @param round1     groups of the second round; empty if there is none
/// @param round2     groups of the third round; empty if there is none
/// @param round3     groups of the fourth round; empty if there is none
/// @param characters multi-byte characters
/// @param ranges     byte ranges, each as three vectors: first byte, last byte,
///                   stored identity
/// @param quote      stored identity of the quote, or 0 without quote filter
/// @param filter     custom filter, or `null`
record ScanPlan(
        VectorSpecies<Byte> species,
        int roundCount,
        byte[] round0,
        byte[] round1,
        byte[] round2,
        byte[] round3,
        Characters characters,
        byte[] ranges,
        int quote,
        ChunkFilter filter) {

    /// Widest vector, in bytes.
    static final int MAX_WIDTH = 64;
    /// Longest UTF-8 sequence.
    static final int MAX_ROUNDS = 4;

    /// A multi-byte character: the value that each round must yield, `null` past
    /// its length, and its stored identity.
    record Character(ByteVector value0, ByteVector value1, ByteVector value2, ByteVector value3,
            ByteVector stored) {
    }

    /// Up to four characters are in fields, more are all in the array.
    ///
    /// The JIT compiler treats record fields as constants and keeps such vectors
    /// in registers, but the code grows with every character. For many, a loop
    /// over an array is needed.
    ///
    /// @param array per character seven vectors: `value0`, `value1`, `value2` and
    ///              a mask, `value3` and a mask, `stored`. A mask is all ones, or
    ///              zero past the length.
    record Characters(Character a, Character b, Character c, Character d, byte[] array) {

        static final int MAX_FIELDS = 4;
        static final int VECTORS = 7;

        boolean isEmpty() {
            return a == null && array.length == 0;
        }
    }

    static ScanPlan of(VectorSpecies<Byte> species, Needs needs, List<List<GroupTable>> rounds,
            int quote, ChunkFilter filter) {
        int width = species.length();
        IntFunction<byte[]> round = r -> r < rounds.size()
                ? concat(rounds.get(r).stream().map(table -> group(width, table)).toList())
                : new byte[0];
        var ranges = needs.ranges().stream()
                .map(r -> concat(List.of(fill(width, r.from()), fill(width, r.to()),
                        fill(width, r.stored()))))
                .toList();
        return new ScanPlan(species, rounds.size(),
                round.apply(0), round.apply(1), round.apply(2), round.apply(3),
                characters(species, needs.characters()), concat(ranges), quote, filter);
    }

    private static byte[] group(int width, GroupTable table) {
        byte[] vectors = new byte[3 * width];
        for (int i = 0; i < 16; i++) {
            vectors[i] = (byte) table.lo()[i];
            vectors[width + i] = (byte) table.hi()[i];
        }
        for (int k = 0; k < table.internal().length; k++) {
            vectors[2 * width + table.internal()[k]] = (byte) table.classes().get(k).value();
        }
        return vectors;
    }

    private static Characters characters(VectorSpecies<Byte> species,
            List<Needs.CharacterGate> gates) {
        if (gates.size() > Characters.MAX_FIELDS) {
            var vectors = gates.stream().map(gate -> vectors(species.length(), gate)).toList();
            return new Characters(null, null, null, null, concat(vectors));
        }
        IntFunction<Character> item =
                i -> i < gates.size() ? character(species, gates.get(i)) : null;
        return new Characters(item.apply(0), item.apply(1), item.apply(2), item.apply(3),
                new byte[0]);
    }

    private static Character character(VectorSpecies<Byte> species, Needs.CharacterGate gate) {
        int[] values = gate.values();
        IntFunction<ByteVector> value = r -> r < values.length
                ? ByteVector.broadcast(species, (byte) values[r]) : null;
        return new Character(value.apply(0), value.apply(1), value.apply(2), value.apply(3),
                ByteVector.broadcast(species, (byte) gate.stored()));
    }

    private static byte[] vectors(int width, Needs.CharacterGate gate) {
        int length = gate.values().length;
        int[] values = Arrays.copyOf(gate.values(), MAX_ROUNDS);
        return concat(List.of(fill(width, values[0]), fill(width, values[1]),
                fill(width, values[2]), fill(width, length > 2 ? 0xFF : 0),
                fill(width, values[3]), fill(width, length > 3 ? 0xFF : 0),
                fill(width, gate.stored())));
    }

    private static byte[] fill(int width, int value) {
        byte[] lanes = new byte[width];
        Arrays.fill(lanes, (byte) value);
        return lanes;
    }

    private static byte[] concat(List<byte[]> parts) {
        byte[] all = new byte[parts.stream().mapToInt(p -> p.length).sum()];
        int end = 0;
        for (byte[] part : parts) {
            System.arraycopy(part, 0, all, end, part.length);
            end += part.length;
        }
        return all;
    }
}
