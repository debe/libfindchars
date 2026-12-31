package org.knownhosts.libfindchars;

import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.stream.IntStream;

/// What an engine looks for, and the rules a configuration must obey.
sealed interface Target {

    /// Most targets one engine accepts. A stored identity is one non-zero byte.
    int MAX = 255;

    String name();

    /// The single bytes this target matches; empty for a multi-byte character.
    int[] singleBytes();

    /// Byte values sharing one identity, sorted and without duplicates.
    record Bytes(String name, int[] values) implements Target {
        @Override
        public int[] singleBytes() {
            return values;
        }
    }

    record Character(String name, int codePoint) implements Target {
        @Override
        public int[] singleBytes() {
            return codePoint < 0x80 ? new int[] {codePoint} : new int[0];
        }

        int[] utf8() {
            byte[] bytes = java.lang.Character.toString(codePoint).getBytes(StandardCharsets.UTF_8);
            return IntStream.range(0, bytes.length).map(i -> bytes[i] & 0xFF).toArray();
        }
    }

    /// Inclusive, unsigned.
    record Range(String name, int from, int to) implements Target {
        @Override
        public int[] singleBytes() {
            return IntStream.rangeClosed(from, to).toArray();
        }
    }

    /// Checks a whole configuration ([ENGINE-002], [ENGINE-012], [ENGINE-016]).
    static void validate(List<Target> targets) {
        if (targets.isEmpty()) {
            throw BuildException.noTargets();
        }
        if (targets.size() > MAX) {
            throw BuildException.tooManyTargets(targets.size());
        }
        var names = new HashSet<String>();
        var owner = new String[256];
        for (var target : targets) {
            if (!names.add(target.name())) {
                throw BuildException.duplicateName(target.name());
            }
            switch (target) {
                case Bytes(var name, var values) -> {
                    if (values.length == 0) {
                        throw BuildException.emptyTarget(name);
                    }
                    for (int value : values) {
                        if (value >= 0x80) {
                            throw BuildException.nonAsciiByte(name, value);
                        }
                    }
                }
                case Range(var name, int from, int to) when from > to ->
                    throw BuildException.emptyTarget(name);
                default -> { }
            }
            for (int b : target.singleBytes()) {
                if (owner[b] != null) {
                    throw BuildException.overlap(owner[b], target.name(), "byte 0x%02X".formatted(b));
                }
                owner[b] = target.name();
            }
        }

        // Multi-byte characters: distinct from each other, and their first byte
        // not claimed by a range.
        var characters = new HashMap<Integer, String>();
        for (var target : targets) {
            if (target instanceof Character c && c.codePoint >= 0x80) {
                var shown = "'" + java.lang.Character.toString(c.codePoint) + "'";
                var first = characters.put(c.codePoint, c.name);
                if (first != null) {
                    throw BuildException.overlap(first, c.name, "character " + shown);
                }
                int lead = c.utf8()[0];
                if (owner[lead] != null) {
                    throw BuildException.overlap(owner[lead], c.name,
                            "byte 0x%02X, the start of %s".formatted(lead, shown));
                }
            }
        }
    }
}
