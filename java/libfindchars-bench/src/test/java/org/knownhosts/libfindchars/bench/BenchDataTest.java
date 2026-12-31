package org.knownhosts.libfindchars.bench;

import static org.junit.jupiter.api.Assertions.assertArrayEquals;

import org.junit.jupiter.api.Test;

class BenchDataTest {

    /// `findchars-bench/src/lib.rs` expects the same sums.
    @Test
    void inputsAreTheSameAsInRust() {
        assertArrayEquals(new long[] {3_568_997_106L, 3_186_113_010L, 3_777_615_011L}, new long[] {
                sum(BenchData.ascii(10_000, ",.;:", 15)),
                sum(BenchData.unicode(10_000, 2)),
                sum(BenchData.csv(10_000, 10, 50, 16))});
    }

    private static long sum(byte[] data) {
        int sum = 0;
        for (byte b : data) sum = sum * 31 + (b & 0xFF);
        return Integer.toUnsignedLong(sum);
    }
}
