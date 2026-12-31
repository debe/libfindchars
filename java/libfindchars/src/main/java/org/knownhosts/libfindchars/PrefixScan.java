package org.knownhosts.libfindchars;

import jdk.incubator.vector.ByteVector;
import jdk.incubator.vector.VectorOperators;
import jdk.incubator.vector.VectorShuffle;
import jdk.incubator.vector.VectorSpecies;

/// Running totals within one vector, for use in a [ChunkFilter].
///
/// Each takes `log2(lanes)` steps: after shifts by 1, 2, 4, … lanes, every lane
/// has combined all lanes before it. To continue from the previous chunk,
/// combine the result with a carry kept in the filter's state.
public final class PrefixScan {

    private PrefixScan() {
    }

    /// Lane `i` becomes `v[0] ^ v[1] ^ … ^ v[i]`.
    ///
    /// With 0xFF at every quote and zero elsewhere, the result is 0xFF from an
    /// opening quote up to, but not including, its closing one.
    ///
    /// @param v the lanes to combine
    /// @return the running XOR
    public static ByteVector xor(ByteVector v) {
        var species = v.species();
        var zero = v.broadcast(0);
        v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 1), zero));
        v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 2), zero));
        v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 4), zero));
        v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 8), zero));
        if (species.length() > 16) {
            v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 16), zero));
        }
        if (species.length() > 32) {
            v = v.lanewise(VectorOperators.XOR, v.rearrange(up(species, 32), zero));
        }
        return v;
    }

    /// Lane `i` becomes `v[0] + v[1] + … + v[i]`, modulo 256.
    ///
    /// With 1 at every opening and -1 at every closing bracket, the result is
    /// the nesting depth.
    ///
    /// @param v the lanes to combine
    /// @return the running sum
    public static ByteVector sum(ByteVector v) {
        var species = v.species();
        var zero = v.broadcast(0);
        v = v.add(v.rearrange(up(species, 1), zero));
        v = v.add(v.rearrange(up(species, 2), zero));
        v = v.add(v.rearrange(up(species, 4), zero));
        v = v.add(v.rearrange(up(species, 8), zero));
        if (species.length() > 16) {
            v = v.add(v.rearrange(up(species, 16), zero));
        }
        if (species.length() > 32) {
            v = v.add(v.rearrange(up(species, 32), zero));
        }
        return v;
    }

    /// Lane `i` reads lane `i - n`; the first `n` lanes read the other vector.
    private static VectorShuffle<Byte> up(VectorSpecies<Byte> species, int n) {
        return VectorShuffle.iota(species, -n, 1, false);
    }
}
