package org.knownhosts.libfindchars;

import java.util.Arrays;

/// Bytes that must produce the same value within one round.
///
/// @param value what the clean table yields for these bytes, 1 to 255
/// @param bytes sorted, distinct, never empty
record ByteClass(int value, int... bytes) {

    @Override
    public boolean equals(Object other) {
        return other instanceof ByteClass c && value == c.value && Arrays.equals(bytes, c.bytes);
    }

    @Override
    public int hashCode() {
        return 31 * value + Arrays.hashCode(bytes);
    }
}
