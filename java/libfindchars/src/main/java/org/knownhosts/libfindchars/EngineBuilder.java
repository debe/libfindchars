package org.knownhosts.libfindchars;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Objects;
import java.util.stream.IntStream;

import jdk.incubator.vector.ByteVector;
import jdk.incubator.vector.VectorShape;
import jdk.incubator.vector.VectorSpecies;

/// Configures an [Engine].
///
/// Declare each target with a name. It is identified by its position: 0 for the
/// first, 1 for the next. Targets must not overlap, so every match has exactly
/// one target. Mistakes are reported by [#build].
public final class EngineBuilder {

    private final List<Target> targets = new ArrayList<>();
    private int vectorBits;
    private String quote;
    private ChunkFilter filter;
    private Automaton automaton;
    private Tables tables;

    EngineBuilder() {
    }

    /// Adds a target that matches any of these ASCII characters, such as
    /// `bytes("space", " \t\r\n")`.
    ///
    /// @param name  name of the target
    /// @param ascii the characters; all are reported as the same target
    /// @return this builder
    public EngineBuilder bytes(String name, String ascii) {
        return bytes(name, ascii.getBytes(StandardCharsets.UTF_8));
    }

    /// Adds a target that matches any of these ASCII bytes.
    ///
    /// @param name  name of the target
    /// @param bytes the bytes; all are reported as the same target
    /// @return this builder
    public EngineBuilder bytes(String name, byte... bytes) {
        Objects.requireNonNull(name, "name");
        int[] values = IntStream.range(0, bytes.length)
                .map(i -> bytes[i] & 0xFF).sorted().distinct().toArray();
        targets.add(new Target.Bytes(name, values));
        return this;
    }

    /// Adds one character, ASCII or not, reported at its first UTF-8 byte.
    ///
    /// @param name      name of the target
    /// @param codePoint a Unicode code point; a `char` literal such as `'é'`
    ///                  works, an emoji needs the other overload
    /// @return this builder
    public EngineBuilder character(String name, int codePoint) {
        Objects.requireNonNull(name, "name");
        if (!Character.isValidCodePoint(codePoint)
                || codePoint >= Character.MIN_SURROGATE && codePoint <= Character.MAX_SURROGATE) {
            throw new IllegalArgumentException("not a Unicode character: 0x%X; use "
                    .formatted(codePoint) + "character(String, String) for characters beyond U+FFFF");
        }
        targets.add(new Target.Character(name, codePoint));
        return this;
    }

    /// Adds one character, such as `character("grin", "😀")`.
    ///
    /// @param name      name of the target
    /// @param character a string of exactly one code point
    /// @return this builder
    public EngineBuilder character(String name, String character) {
        if (character.codePointCount(0, character.length()) != 1) {
            throw new IllegalArgumentException("not exactly one code point: \"" + character + "\"");
        }
        return character(name, character.codePointAt(0));
    }

    /// Adds every byte in an inclusive range, such as `range("digit", '0', '9')`.
    ///
    /// This is a range of *bytes*, compared as unsigned values, not of
    /// characters.
    ///
    /// @param name name of the target
    /// @param from first byte, 0 to 255
    /// @param to   last byte, 0 to 255
    /// @return this builder
    public EngineBuilder range(String name, int from, int to) {
        Objects.requireNonNull(name, "name");
        if (from < 0 || from > 255 || to < 0 || to > 255) {
            throw new IllegalArgumentException(
                    "not a range of bytes from 0 to 255: " + from + " to " + to);
        }
        targets.add(new Target.Range(name, from, to));
        return this;
    }

    /// Drops all matches between pairs of the target `quote`.
    ///
    /// The quotes themselves are kept. A doubled quote closes and reopens, so
    /// CSV's `""` works. Backslash escapes are not recognised; an [#automaton]
    /// can do that. Replaces an earlier filter.
    ///
    /// @param quote name of the target that opens and closes
    /// @return this builder
    public EngineBuilder suppressQuoted(String quote) {
        this.quote = Objects.requireNonNull(quote, "quote");
        this.filter = null;
        return this;
    }

    /// Installs a custom filter. Replaces an earlier filter.
    ///
    /// @param filter the filter
    /// @return this builder
    public EngineBuilder filter(ChunkFilter filter) {
        this.filter = Objects.requireNonNull(filter, "filter");
        this.quote = null;
        return this;
    }

    /// Runs an automaton over the matches that remain after the filter. Replaces
    /// an earlier automaton.
    ///
    /// @param automaton the automaton
    /// @return this builder
    public EngineBuilder automaton(Automaton automaton) {
        this.automaton = Objects.requireNonNull(automaton, "automaton");
        return this;
    }

    /// Forces a vector size, for tests. The default is the best for this CPU.
    /// Larger vectors than the CPU supports work, but very slowly.
    ///
    /// @param bits 128, 256 or 512
    /// @return this builder
    public EngineBuilder vectorBits(int bits) {
        if (bits != 128 && bits != 256 && bits != 512) {
            throw BuildException.unsupportedVectorSize(bits);
        }
        this.vectorBits = bits;
        return this;
    }

    /// Uses saved tables instead of solving, so that z3 is not needed.
    ///
    /// @param tables what [#solveTables] returned for this configuration
    /// @return this builder
    public EngineBuilder tables(Tables tables) {
        this.tables = Objects.requireNonNull(tables, "tables");
        return this;
    }

    /// Solves this configuration for every vector size, for saving.
    ///
    /// @return the tables, for all CPUs
    /// @throws BuildException like [#build]
    public Tables solveTables() {
        Target.validate(targets);
        return Tables.solve(Needs.of(targets));
    }

    /// Builds the engine.
    ///
    /// Small configurations are constructed directly: up to 4 single bytes with
    /// 128-bit vectors, 5 with 256 bits and 6 with 512 bits. A byte set counts
    /// once for every rectangle it forms in the ASCII table, so `" \t\r\n"`
    /// counts twice. Larger configurations run the `z3` executable, unless
    /// [#tables] are given. If your program must build on every CPU without z3,
    /// stay within the limit for 128 bits or save tables.
    ///
    /// @return the engine
    /// @throws BuildException when the configuration is invalid, when it needs z3
    ///                        and none is installed, when saved tables do not
    ///                        fit, or when the Vector API is not enabled
    public Engine build() {
        Target.validate(targets);
        int quoteStored = 0;
        if (quote != null) {
            quoteStored = 1 + targets.stream().map(Target::name).toList().indexOf(quote);
            if (quoteStored == 0) {
                throw BuildException.unknownTarget(quote);
            }
        }
        var table = automaton == null ? null
                : automaton.compile(targets.stream().map(Target::name).toList());
        if (ModuleLayer.boot().findModule("jdk.incubator.vector").isEmpty()) {
            throw BuildException.vectorModuleMissing();
        }
        return Vectors.build(targets, vectorBits, quoteStored, filter, tables, table);
    }

    /// The part that needs the Vector API. A class of its own, so that loading
    /// the builder without the module gives our error instead of the JVM's.
    private static final class Vectors {

        static Engine build(List<Target> targets, int vectorBits, int quote, ChunkFilter filter,
                Tables tables, AutomatonTable automaton) {
            var species = species(vectorBits);
            int width = species.length();
            var needs = Needs.of(targets);
            var rounds = tables != null
                    ? tables.select(width, needs)
                    : needs.solve(width, new Solver());
            return new Engine(
                    Scanner.of(ScanPlan.of(species, needs, rounds, quote, filter)),
                    targets.stream().map(Target::name).toList(),
                    species.vectorBitSize(),
                    rounds.stream().mapToInt(List::size).sum(),
                    automaton);
        }

        private static VectorSpecies<Byte> species(int bits) {
            if (bits == 0) {
                bits = Math.clamp(ByteVector.SPECIES_PREFERRED.vectorBitSize(), 128, 512);
            }
            return VectorSpecies.of(byte.class, VectorShape.forBitSize(bits));
        }
    }
}
