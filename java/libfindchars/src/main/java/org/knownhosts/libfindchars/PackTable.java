package org.knownhosts.libfindchars;

/// Moves matches together, 8 lanes at a time.
///
/// For a `mask` of 8 bits, the 8 entries from `8 * mask` start with the numbers of
/// the bits set, ascending. The rest are 0. Shared by all engines.
final class PackTable {

    static final byte[] BYTES = new byte[8 * 256];
    /// The same numbers, ready to be added to a position.
    static final long[] LONGS = new long[8 * 256];

    static {
        for (int mask = 0; mask < 256; mask++) {
            int next = 8 * mask;
            for (int bit = 0; bit < 8; bit++) {
                if ((mask >> bit & 1) != 0) {
                    BYTES[next] = (byte) bit;
                    LONGS[next] = bit;
                    next++;
                }
            }
        }
    }

    private PackTable() {
    }
}
