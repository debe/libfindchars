package org.knownhosts.libfindchars;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/// What must be solved, independent of the vector width ([ENGINE-010]).
///
/// @param rounds     the byte classes of each round. Round 0 always exists and
///                   may be empty; there are as many rounds as the longest
///                   character has bytes.
/// @param characters the multi-byte characters
/// @param ranges     the byte ranges
record Needs(List<List<ByteClass>> rounds, List<CharacterGate> characters, List<RangeGate> ranges) {

    /// A character matches where round `r` yields `values[r]` for every `r`.
    record CharacterGate(int[] values, int stored) {
    }

    record RangeGate(int from, int to, int stored) {
    }

    /// `targets` must be valid.
    ///
    /// A character's byte in round `r` gets the stored identity of the first
    /// character that has this byte there. Those are distinct for distinct
    /// bytes, and never the identity of a byte set.
    static Needs of(List<Target> targets) {
        var needs = new Needs(new ArrayList<>(), new ArrayList<>(), new ArrayList<>());
        needs.rounds.add(new ArrayList<>());
        int stored = 0;
        for (var target : targets) {
            stored++;
            switch (target) {
                case Target.Bytes(_, var values) ->
                    needs.rounds.getFirst().add(new ByteClass(stored, values));
                case Target.Character c when c.codePoint() < 0x80 ->
                    needs.rounds.getFirst().add(new ByteClass(stored, c.codePoint()));
                case Target.Character c -> needs.addCharacter(c.utf8(), stored);
                case Target.Range(_, int from, int to) ->
                    needs.ranges.add(new RangeGate(from, to, stored));
            }
        }
        return needs;
    }

    private void addCharacter(int[] utf8, int stored) {
        int[] values = new int[utf8.length];
        for (int r = 0; r < utf8.length; r++) {
            if (rounds.size() <= r) {
                rounds.add(new ArrayList<>());
            }
            int[] single = {utf8[r]};
            var known = rounds.get(r).stream()
                    .filter(c -> Arrays.equals(c.bytes(), single))
                    .findFirst();
            values[r] = known.map(ByteClass::value).orElse(stored);
            if (known.isEmpty()) {
                rounds.get(r).add(new ByteClass(stored, single));
            }
        }
        characters.add(new CharacterGate(values, stored));
    }

    List<List<GroupTable>> solve(int width, Solver solver) {
        return rounds.stream().map(classes -> solver.solveRound(width, classes)).toList();
    }
}
