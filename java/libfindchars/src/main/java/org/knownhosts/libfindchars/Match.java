package org.knownhosts.libfindchars;

/// One match: where, and which target.
///
/// @param position byte offset; for a multi-byte character, of its first byte
/// @param target   the target's index in declaration order, starting at 0
public record Match(long position, int target) {
}
