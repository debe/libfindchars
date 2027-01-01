package org.knownhosts.libfindchars;

import java.lang.foreign.MemorySegment;
import java.util.List;
import java.util.OptionalInt;

/// Finds all configured targets in bytes.
///
/// ```java
/// Engine engine = Engine.builder()
///         .bytes("separator", ",;")
///         .character("euro", "€")
///         .range("digit", '0', '9')
///         .build();
///
/// Matches matches = new Matches(); // reuse it for the next input
/// for (Match m : engine.find(data, matches)) {
///     System.out.println(engine.name(m.target()) + " at " + m.position());
/// }
/// ```
///
/// Building may take milliseconds to seconds, so build once and reuse the
/// engine. It is immutable and can be shared between threads.
///
/// Start java with `--add-modules jdk.incubator.vector`.
public final class Engine {

    private final Scanner scanner;
    private final List<String> names;
    private final int vectorBits;
    private final int groupCount;
    private final AutomatonTable automaton;

    Engine(Scanner scanner, List<String> names, int vectorBits, int groupCount,
            AutomatonTable automaton) {
        this.scanner = scanner;
        this.names = names;
        this.vectorBits = vectorBits;
        this.groupCount = groupCount;
        this.automaton = automaton;
    }

    /// Starts a configuration.
    ///
    /// @return an empty builder
    public static EngineBuilder builder() {
        return new EngineBuilder();
    }

    /// Finds every match in `data`, in ascending order of position.
    ///
    /// `data` may be any bytes. Text is expected to be UTF-8 but is not
    /// validated: a character matches exactly where its UTF-8 bytes occur.
    ///
    /// @param data    the bytes to search
    /// @param matches receives the matches; earlier contents are replaced
    /// @return `matches`, for convenience
    public Matches find(byte[] data, Matches matches) {
        return find(MemorySegment.ofArray(data), matches);
    }

    /// Finds every match in `data`, in ascending order of position.
    ///
    /// Use this for memory-mapped files, direct buffers
    /// ([MemorySegment#ofBuffer]) and parts of arrays ([MemorySegment#asSlice]).
    ///
    /// @param data    the bytes to search; may be larger than 2 GiB
    /// @param matches receives the matches; earlier contents are replaced
    /// @return `matches`, for convenience
    public Matches find(MemorySegment data, Matches matches) {
        matches.ending = null;
        scanner.find(data, matches);
        if (automaton != null) {
            automaton.run(matches, data.byteSize());
        }
        return matches;
    }

    /// Looks up a target by name.
    ///
    /// @param name the name given on the builder
    /// @return the target's index in declaration order, starting at 0, or empty
    public OptionalInt target(String name) {
        int index = names.indexOf(name);
        return index < 0 ? OptionalInt.empty() : OptionalInt.of(index);
    }

    /// Returns the name of a target.
    ///
    /// @param target the target's index in declaration order, starting at 0
    /// @return the name given on the builder
    public String name(int target) {
        return names.get(target);
    }

    /// Returns the number that [Ending.Finished] reports for a state of the
    /// automaton.
    ///
    /// @param name the state's name in the rules
    /// @return its number, or empty if there is no such state
    public OptionalInt state(String name) {
        int index = automaton == null ? -1 : automaton.states().indexOf(name);
        return index < 0 ? OptionalInt.empty() : OptionalInt.of(index);
    }

    /// {@return the number of targets}
    public int targetCount() {
        return names.size();
    }

    /// {@return the size of the vectors this engine uses: 128, 256 or 512 bits}
    public int vectorBits() {
        return vectorBits;
    }

    /// {@return the number of shuffle groups over all rounds; fewer is faster}
    public int groupCount() {
        return groupCount;
    }

    @Override
    public String toString() {
        return "Engine[targets=%s, vectorBits=%d, groups=%d]"
                .formatted(names, vectorBits, groupCount);
    }
}
