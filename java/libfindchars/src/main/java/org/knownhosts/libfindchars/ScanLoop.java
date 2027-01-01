package org.knownhosts.libfindchars;

import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.lang.constant.ConstantDescs;
import java.lang.invoke.MethodHandles;
import java.nio.ByteOrder;
import java.util.Arrays;

import jdk.incubator.vector.ByteVector;
import jdk.incubator.vector.LongVector;
import jdk.incubator.vector.VectorOperators;
import jdk.incubator.vector.VectorShuffle;
import jdk.incubator.vector.VectorSpecies;

/// The scan loop. It has the same structure as `kernel/mod.rs` in Rust.
///
/// `lean/` proves it correct for its definition of each vector operation.
/// Changing a method here therefore requires rechecking its proof.
///
/// Loaded as a hidden class, one per engine, with the engine's [ScanPlan] as class
/// data. The JIT compiler treats `static final` fields as constants, so it
/// compiles each engine to code specialized for its targets. Instance fields
/// would not do: a method compiled on its own does not know its object.
///
/// Vectors stay in registers only if C2 inlines every method that takes or
/// returns one. Otherwise it allocates them, and a scan becomes several times
/// slower. `AllocationTest` detects this. Three rules prevent it:
///
/// - [Scanner] links the calls in a way that exempts them from C2's size limit.
/// - Methods stay below 325 bytes of bytecode, the limit for a single method.
/// - The later stages exchange lanes through the array `work`.
final class ScanLoop implements Scanner {

    private static final ScanPlan PLAN = plan();
    private static final VectorSpecies<Byte> SPECIES = PLAN.species();
    private static final int WIDTH = SPECIES.length();
    private static final int ROUNDS = PLAN.roundCount();
    /// Round `r` reads `r` bytes ahead.
    private static final int LOOKAHEAD = ROUNDS - 1;
    private static final byte QUOTE = (byte) PLAN.quote();
    private static final ChunkFilter FILTER = PLAN.filter();
    private static final ScanPlan.Characters CHARACTERS = PLAN.characters();
    private static final byte[] RANGES = PLAN.ranges();
    private static final ByteVector ZERO = ByteVector.zero(SPECIES);
    private static final VectorSpecies<Long> LONGS = SPECIES.withLanes(long.class);
    private static final int LONG_LANES = LONGS.length();
    private static final VectorSpecies<Byte> EIGHT = ByteVector.SPECIES_64;
    /// The number of each lane.
    private static final ByteVector NUMBERS = ZERO.addIndex(1);
    /// Rotations by 1, 2 and 4 long lanes, and masks that clear the lanes which
    /// wrapped around.
    private static final VectorShuffle<Long> ROTATE_1 = VectorShuffle.iota(LONGS, -1, 1, true);
    private static final VectorShuffle<Long> ROTATE_2 = VectorShuffle.iota(LONGS, -2, 1, true);
    private static final VectorShuffle<Long> ROTATE_4 = VectorShuffle.iota(LONGS, -4, 1, true);
    private static final LongVector FROM_1 = fromLane(1);
    private static final LongVector FROM_2 = fromLane(2);
    private static final LongVector FROM_4 = fromLane(4);

    private static ScanPlan plan() {
        try {
            return MethodHandles.classData(
                    MethodHandles.lookup(), ConstantDescs.DEFAULT_NAME, ScanPlan.class);
        } catch (IllegalAccessException e) {
            throw new IllegalStateException(e);
        }
    }

    /// All ones from lane `n`, zero before.
    private static LongVector fromLane(int n) {
        long[] lanes = new long[LONG_LANES];
        Arrays.fill(lanes, Math.min(n, LONG_LANES), LONG_LANES, -1);
        return LongVector.fromArray(LONGS, lanes, 0);
    }

    /// Finds all matches ([ENGINE-001]).
    @Override
    public void find(MemorySegment data, Matches matches) {
        if (QUOTE != 0 || FILTER != null) {
            Arrays.fill(matches.filterState, 0);
        }
        long length = data.byteSize();
        int count = 0;
        long at = 0;
        while (length - at >= WIDTH + LOOKAHEAD) {
            if (matches.lanes.length - count < WIDTH) {
                matches.grow(count, WIDTH);
            }
            count = chunk(data, null, at, at, WIDTH, matches, count);
            at += WIDTH;
        }

        // The rest runs from a zero-padded copy.
        byte[] padded = matches.padded;
        while (at < length) {
            int copied = (int) Math.min(length - at, WIDTH + LOOKAHEAD);
            int valid = Math.min(copied, WIDTH);
            MemorySegment.copy(data, ValueLayout.JAVA_BYTE, at, padded, 0, copied);
            Arrays.fill(padded, copied, padded.length, (byte) 0);
            if (matches.lanes.length - count < WIDTH) {
                matches.grow(count, WIDTH);
            }
            count = chunk(null, padded, 0, at, valid, matches, count);
            at += valid;
        }
        matches.size = count;
    }

    /// Finds the matches of one chunk and appends them after the first `count`.
    ///
    /// @param from  where the chunk starts in `data`, or in `padded` if that is
    ///              not `null`
    /// @param base  offset of the chunk in the input
    /// @param valid number of lanes inside the input. The others are cleared,
    ///              because zero may itself be a target.
    /// @return the new number of matches
    private static int chunk(MemorySegment data, byte[] padded, long from, long base, int valid,
            Matches matches, int count) {
        byte[] work = matches.work;
        detect(data, padded, from, work);
        if (RANGES.length > 0) {
            ranges(data, padded, from, work);
        }
        if (valid < WIDTH) {
            Arrays.fill(work, valid, WIDTH, (byte) 0);
        }
        if (QUOTE != 0) {
            suppressQuoted(work, matches.filterState);
        } else if (FILTER != null) {
            FILTER.apply(ByteVector.fromArray(SPECIES, work, 0), matches.filterState)
                    .intoArray(work, 0);
        }
        return emit(work, base, matches, count);
    }

    /// Reads from `data`, or from `padded` if that is not `null`.
    private static ByteVector load(MemorySegment data, byte[] padded, long at) {
        return padded == null
                ? ByteVector.fromMemorySegment(SPECIES, data, at, ByteOrder.nativeOrder())
                : ByteVector.fromArray(SPECIES, padded, (int) at);
    }

    /// The start value of a loop. Unlike with `ZERO`, an existing object, C2 then
    /// keeps the loop's variable in a register.
    private static ByteVector zero() {
        return ByteVector.broadcast(SPECIES, 0);
    }

    /// Stores the identities of all targets except ranges.
    private static void detect(MemorySegment data, byte[] padded, long from, byte[] work) {
        var input = load(data, padded, from);
        var first = round(PLAN.round0(), input);
        var found = first;
        if (!CHARACTERS.isEmpty()) {
            var ascii = input.compare(VectorOperators.GE, 0);
            if (!ascii.allTrue()) {
                // Values at bytes >= 0x80 only serve the comparisons.
                found = characters(zero().lanewise(VectorOperators.OR, first, ascii), first,
                        round(PLAN.round1(), load(data, padded, from + 1)),
                        ROUNDS > 2 ? round(PLAN.round2(), load(data, padded, from + 2)) : ZERO,
                        ROUNDS > 3 ? round(PLAN.round3(), load(data, padded, from + 3)) : ZERO);
            }
        }
        found.intoArray(work, 0);
    }

    /// Vector number `index` of the item at `at`.
    private static ByteVector vector(byte[] vectors, int at, int index) {
        return ByteVector.fromArray(SPECIES, vectors, at + index * WIDTH);
    }

    /// The value of each lane in one round.
    ///
    /// `selectFrom` uses the low bits of an index, which is why the table check
    /// masks raw values.
    private static ByteVector round(byte[] groups, ByteVector input) {
        var low = input.and((byte) 15);
        var high = input.lanewise(VectorOperators.LSHR, 4);
        var found = zero();
        for (int i = 0; i < groups.length; i += 3 * WIDTH) {
            var raw = low.selectFrom(vector(groups, i, 0)).and(high.selectFrom(vector(groups, i, 1)));
            found = found.or(raw.selectFrom(vector(groups, i, 2)));
        }
        return found;
    }

    private static ByteVector characters(ByteVector found, ByteVector first, ByteVector second,
            ByteVector third, ByteVector fourth) {
        found = character(CHARACTERS.a(), found, first, second, third, fourth);
        found = character(CHARACTERS.b(), found, first, second, third, fourth);
        found = character(CHARACTERS.c(), found, first, second, third, fourth);
        found = character(CHARACTERS.d(), found, first, second, third, fourth);
        byte[] array = CHARACTERS.array();
        for (int i = 0; i < array.length; i += ScanPlan.Characters.VECTORS * WIDTH) {
            var different = first.lanewise(VectorOperators.XOR, vector(array, i, 0))
                    .or(second.lanewise(VectorOperators.XOR, vector(array, i, 1)));
            if (ROUNDS > 2) {
                different = different.or(third.lanewise(VectorOperators.XOR, vector(array, i, 2))
                        .and(vector(array, i, 3)));
            }
            if (ROUNDS > 3) {
                different = different.or(fourth.lanewise(VectorOperators.XOR, vector(array, i, 4))
                        .and(vector(array, i, 5)));
            }
            found = found.lanewise(VectorOperators.OR, vector(array, i, 6),
                    different.compare(VectorOperators.EQ, 0));
        }
        return found;
    }

    private static ByteVector character(ScanPlan.Character c, ByteVector found, ByteVector first,
            ByteVector second, ByteVector third, ByteVector fourth) {
        if (c == null) {
            return found;
        }
        var all = first.compare(VectorOperators.EQ, c.value0())
                .and(second.compare(VectorOperators.EQ, c.value1()));
        if (c.value2() != null) {
            all = all.and(third.compare(VectorOperators.EQ, c.value2()));
        }
        if (c.value3() != null) {
            all = all.and(fourth.compare(VectorOperators.EQ, c.value3()));
        }
        return found.lanewise(VectorOperators.OR, c.stored(), all);
    }

    private static void ranges(MemorySegment data, byte[] padded, long from, byte[] work) {
        var input = load(data, padded, from);
        var found = ByteVector.fromArray(SPECIES, work, 0);
        for (int i = 0; i < RANGES.length; i += 3 * WIDTH) {
            var inside = input.compare(VectorOperators.UGE, vector(RANGES, i, 0))
                    .and(input.compare(VectorOperators.ULE, vector(RANGES, i, 1)));
            found = found.lanewise(VectorOperators.OR, vector(RANGES, i, 2), inside);
        }
        found.intoArray(work, 0);
    }

    /// Clears matches inside quotes. `state[0]` is -1 if the previous chunk ended
    /// inside quotes, else 0.
    ///
    /// First, byte lane `i` of `v` becomes the XOR of the lanes 0 to `i`, which is
    /// 0xFF from an opening quote up to its closing one. Shifts combine the bytes
    /// within each long. The last byte of a long, spread over a whole lane, then
    /// has to be applied to all later ones.
    ///
    /// The next chunk only needs to know whether this one has an odd number of
    /// quotes. That does not depend on earlier chunks, so the CPU can work on
    /// several chunks at once.
    private static void suppressQuoted(byte[] work, long[] state) {
        var found = ByteVector.fromArray(SPECIES, work, 0);
        var quotes = found.compare(VectorOperators.EQ, QUOTE);
        var v = quotes.toVector().reinterpretAsLongs();
        v = v.lanewise(VectorOperators.XOR, v.lanewise(VectorOperators.LSHL, 8));
        v = v.lanewise(VectorOperators.XOR, v.lanewise(VectorOperators.LSHL, 16));
        v = v.lanewise(VectorOperators.XOR, v.lanewise(VectorOperators.LSHL, 32));
        var carry = v.lanewise(VectorOperators.ASHR, 63).rearrange(ROTATE_1).and(FROM_1);
        if (LONG_LANES > 2) {
            carry = carry.lanewise(VectorOperators.XOR, carry.rearrange(ROTATE_1).and(FROM_1));
            carry = carry.lanewise(VectorOperators.XOR, carry.rearrange(ROTATE_2).and(FROM_2));
        }
        if (LONG_LANES > 4) {
            carry = carry.lanewise(VectorOperators.XOR, carry.rearrange(ROTATE_4).and(FROM_4));
        }
        v = v.lanewise(VectorOperators.XOR, carry);

        var inside = v.lanewise(VectorOperators.XOR, state[0]);
        state[0] ^= v.lane(LONG_LANES - 1) >> 63;
        // Not `reinterpretAsBytes()`, which allocates its result on JDK 27.
        var outside = inside.reinterpretShape(SPECIES, 0).compare(VectorOperators.EQ, 0);
        ZERO.lanewise(VectorOperators.OR, found, outside.or(quotes)).intoArray(work, 0);
    }

    /// Appends the non-zero lanes, of which lane 0 is at offset `base`.
    ///
    /// How many there are is hard to predict, so writing does not branch on it. It
    /// writes 8 matches at a time, and the next write starts after the last real
    /// one. The first `n` lanes have at most `n` matches, so this stays within the
    /// `WIDTH` places that [#find] made room for.
    private static int emit(byte[] work, long base, Matches matches, int count) {
        var found = ByteVector.fromArray(SPECIES, work, 0);
        var mask = found.compare(VectorOperators.NE, 0);
        if (!mask.anyTrue()) {
            return count;
        }
        long[] positions = matches.positions;
        byte[] lanes = matches.lanes;
        long bits = mask.toLong();
        if (WIDTH == 64) {
            // One instruction each with AVX-512. Emulated elsewhere.
            found.compress(mask).intoArray(lanes, count);
            NUMBERS.compress(mask).intoArray(work, WIDTH);
            int added = Long.bitCount(bits);
            for (int n = 0; n < added; n += 8) {
                ByteVector.fromArray(EIGHT, work, WIDTH + n)
                        .convertShape(VectorOperators.B2L, LONGS, 0)
                        .reinterpretAsLongs()
                        .add(base)
                        .intoArray(positions, count + n);
            }
            return count + added;
        }
        for (int first = 0; first < WIDTH; first += 8) {
            int eight = (int) (bits >>> first) & 0xFF;
            pack(work, first, eight, base + first, positions, lanes, count);
            count += Integer.bitCount(eight);
        }
        return count;
    }

    /// Writes a match for each bit `i` of `mask`, at position `base + i` with the
    /// identity from `work[first + i]`. Always writes 8; those after the last
    /// match have no meaning.
    private static void pack(byte[] work, int first, int mask, long base, long[] positions,
            byte[] lanes, int count) {
        for (int i = 0; i < 8; i += LONG_LANES) {
            LongVector.fromArray(LONGS, PackTable.LONGS, 8 * mask + i)
                    .add(base)
                    .intoArray(positions, count + i);
        }
        ByteVector.fromArray(EIGHT, PackTable.BYTES, 8 * mask)
                .selectFrom(ByteVector.fromArray(EIGHT, work, first))
                .intoArray(lanes, count);
    }
}
