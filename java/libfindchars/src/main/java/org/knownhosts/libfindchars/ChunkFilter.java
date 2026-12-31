package org.knownhosts.libfindchars;

import jdk.incubator.vector.ByteVector;

/// Removes matches that depend on context, such as a comma inside brackets.
///
/// A filter runs between detection and position extraction. It sees the input
/// as a sequence of chunks. The chunk size depends on the CPU (16, 32 or 64
/// lanes), so anything that spans chunks belongs in `state`. The filter itself
/// is shared by all scans of an engine, possibly at the same time, and must
/// therefore be stateless.
///
/// For quoted regions use the much faster built-in
/// [EngineBuilder#suppressQuoted].
///
/// Example: keep only matches at bracket depth zero.
///
/// ```java
/// record TopLevel(byte open, byte close) implements ChunkFilter {
///     public ByteVector apply(ByteVector lanes, long[] state) {
///         byte[] bytes = lanes.toArray();
///         for (int i = 0; i < bytes.length; i++) {
///             if (bytes[i] == open) {
///                 state[0]++;
///             } else if (bytes[i] == close) {
///                 state[0]--;
///             } else if (state[0] > 0) {
///                 bytes[i] = 0; // drop this match
///             }
///         }
///         return ByteVector.fromArray(lanes.species(), bytes, 0);
///     }
/// }
///
/// Engine.builder()
///     .bytes("open", "(")
///     .bytes("close", ")")
///     .bytes("comma", ",")
///     .filter(new TopLevel(ChunkFilter.lane(0), ChunkFilter.lane(1)))
/// ```
///
/// Vector operations are faster than such a loop; see [PrefixScan].
@FunctionalInterface
public interface ChunkFilter {

    /// Number of entries of the state array.
    int STATE_SIZE = 8;

    /// Returns `lanes` with the lanes of unwanted matches set to zero.
    ///
    /// @param lanes one lane per input byte: [#lane] of the target that
    ///              matches there, or zero. Lanes past the end of the input are
    ///              zero.
    /// @param state memory of this scan: zero when it starts, kept from chunk to
    ///              chunk, never shared between scans
    /// @return the lanes to report. Values other than zero or the original one
    ///         are a logic error.
    ByteVector apply(ByteVector lanes, long[] state);

    /// Returns the lane value that represents a target.
    ///
    /// @param target the target's index in declaration order, starting at 0
    /// @return `target + 1`, as an unsigned byte
    static byte lane(int target) {
        if (target < 0 || target >= Target.MAX) {
            throw new IndexOutOfBoundsException("target " + target);
        }
        return (byte) (target + 1);
    }
}
