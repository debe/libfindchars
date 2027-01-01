package org.knownhosts.libfindchars;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.HexFormat;
import java.util.List;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.Random;
import java.util.stream.IntStream;
import java.util.stream.StreamSupport;

import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;

/// Automata: what Lean computed for random ones, TOML, limits and errors. The
/// same tests as `tests/automaton.rs` in Rust.
class AutomatonTest {

    private static Rule rule(String line) {
        var words = line.split(" ");
        var rule = switch (words[1]) {
            case "otherwise" -> Rule.otherwise(words[0]);
            case "plain" -> Rule.plain(words[0]);
            default -> Rule.on(words[0], "t" + words[1]);
        };
        rule = rule.to(words[2]);
        rule = switch (words[3]) {
            case "-" -> rule;
            case "empty" -> rule.ifEmpty();
            default -> rule.pop(words[3]);
        };
        if (!words[4].equals("-")) {
            rule = rule.push(words[4]);
        }
        return words[5].equals("discard") ? rule.discard() : rule;
    }

    private static List<String> lines(String part, String key) {
        return part.lines().filter(line -> line.startsWith(key))
                .map(line -> line.substring(key.length())).toList();
    }

    private static String show(Ending ending) {
        return switch (ending) {
            case Ending.Finished(int state, int depth) -> "finished " + state + " " + depth;
            case Ending.Unexpected(long position) -> "unexpected " + position;
            case Ending.TooDeep(long position) -> "too-deep " + position;
        };
    }

    /// Random automata and inputs with the results of `walk`, the definition that
    /// `every_automaton_correct` is about.
    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void vpa022ReproducesTheLeanCorpus(int bits) throws IOException {
        var hex = HexFormat.of();
        var text = Files.readString(Path.of("../../spec/corpus/automaton.txt"));
        var matches = new Matches();
        int checked = 0;
        for (var part : text.substring(text.indexOf("\ncase ") + 6).split("\ncase ")) {
            var builder = Engine.builder().vectorBits(bits);
            int index = 0;
            for (var bytes : lines(part, "bytes ")) {
                builder.bytes("t" + index++, hex.parseHex(bytes));
            }
            var quote = part.lines().findFirst().orElseThrow();
            if (!quote.equals("-")) {
                builder.suppressQuoted("t" + quote);
            }
            var engine = builder.automaton(new Automaton("0",
                    lines(part, "rule ").stream().map(AutomatonTest::rule).toArray(Rule[]::new)))
                    .build();
            for (var line : lines(part, "data ")) {
                var sides = line.split("[=;]");
                engine.find(hex.parseHex(sides[0].trim()), matches);
                var found = StreamSupport.stream(matches.spliterator(), false)
                        .map(m -> m.position() + ":" + m.target()).toList();
                assertEquals(sides[1].trim(), String.join(" ", found), () -> line + "\n" + part);
                assertEquals(sides[2].trim(), show(matches.ending().orElseThrow()),
                        () -> line + "\n" + part);
                checked++;
            }
        }
        assertTrue(checked > 1000);
    }

    private static EngineBuilder toml() {
        return Engine.builder()
                .bytes("open", "[").bytes("close", "]").bytes("left", "{").bytes("right", "}")
                .bytes("quote", "\"").bytes("literal", "'").bytes("backslash", "\\")
                .bytes("hash", "#").bytes("newline", "\n")
                .automaton(new Automaton("value",
                        Rule.on("value", "open").push("list"),
                        Rule.on("value", "close").pop("list"),
                        Rule.on("value", "left").push("table"),
                        Rule.on("value", "right").pop("table"),
                        Rule.on("value", "newline"),
                        Rule.on("value", "quote").to("string"),
                        Rule.on("string", "quote").to("value"),
                        Rule.on("string", "backslash").to("escape").discard(),
                        Rule.otherwise("string").discard(),
                        Rule.otherwise("escape").to("string").discard(),
                        Rule.on("value", "literal").to("literal"),
                        Rule.on("literal", "literal").to("value"),
                        Rule.otherwise("literal").discard(),
                        Rule.on("value", "hash").to("comment"),
                        Rule.on("comment", "newline").to("value"),
                        Rule.otherwise("comment").discard()));
    }

    /// A reader for the same language that shares no idea with the automaton: it
    /// jumps over strings and comments. Returns the first error, or -1.
    private static int readToml(String text, List<Long> found) {
        var open = new StringBuilder();
        for (int i = 0; i < text.length(); i++) {
            char c = text.charAt(i);
            if (c == '"' || c == '\'' || c == '#') {
                found.add((long) i);
                char end = c == '#' ? '\n' : c;
                for (i++; i < text.length() && text.charAt(i) != end; i++) {
                    if (c == '"' && text.charAt(i) == '\\') {
                        i++;
                    }
                }
                if (i < text.length()) {
                    found.add((long) i);
                }
                continue;
            }
            if (c == '[' || c == '{') {
                open.append((char) (c + 2));
            } else if (c == ']' || c == '}') {
                int last = open.length() - 1;
                if (last < 0 || open.charAt(last) != c) {
                    return i;
                }
                open.setLength(last);
            } else if (c == '\\') {
                return i;
            } else if (c != '\n') {
                continue;
            }
            found.add((long) i);
        }
        return -1;
    }

    /// Brackets, strings, escaped quotes and comments.
    @ParameterizedTest
    @ValueSource(ints = {128, 256, 512})
    void vpaTomlStringsEscapesAndComments(int bits) {
        Engine engine;
        try {
            engine = toml().vectorBits(bits).build();
        } catch (BuildException e) {
            assertEquals("FC009", e.code(), e.getMessage());
            return;
        }
        var pieces = List.of("[", "]", "{", "}", "[]", "{x}", "\"", "\"a\"", "'", "'\\'", "\\",
                "\\\"", "#", "\n", "x", "text", "0123456789abcdef");
        var random = new Random(7);
        var matches = new Matches();
        for (int n = 0; n < 20_000; n++) {
            var text = new StringBuilder();
            for (int i = random.nextInt(40); i > 0; i--) {
                text.append(pieces.get(random.nextInt(pieces.size())));
            }
            var input = n == 0 ? "a = [\"say \\\"[hi]\\\"\", '\\', {b = 1}] # not [" : text.toString();
            var expected = new ArrayList<Long>();
            int error = readToml(input, expected);
            engine.find(input.getBytes(StandardCharsets.UTF_8), matches);
            assertEquals(expected, IntStream.range(0, matches.size())
                    .mapToObj(matches::position).toList(), input);
            switch (matches.ending().orElseThrow()) {
                case Ending.Finished _ -> assertEquals(-1, error, input);
                case Ending.Unexpected(long position) -> assertEquals(error, position, input);
                case Ending.TooDeep deep -> throw new AssertionError(deep);
            }
        }
    }

    @Test
    void vpa023DepthLimitIsReported() {
        int max = Automaton.MAX_DEPTH;
        var engine = Engine.builder().bytes("open", "[").bytes("close", "]")
                .automaton(new Automaton("value",
                        Rule.on("value", "open").push("list"),
                        Rule.on("value", "close").pop("list")))
                .build();
        var matches = new Matches();
        var text = "[".repeat(max) + "]".repeat(max);
        assertEquals(2 * max, engine.find(text.getBytes(), matches).size());
        var finished = Optional.of(new Ending.Finished(0, 0));
        assertEquals(finished, matches.ending());

        assertEquals(max, engine.find(("[" + text).getBytes(), matches).size());
        assertEquals(Optional.of(new Ending.TooDeep(max)), matches.ending());

        // The next scan starts afresh, and an engine without an automaton has no ending.
        assertEquals(finished, engine.find("[]".getBytes(), matches).ending());
        assertEquals(OptionalInt.of(0), engine.state("value"));
        var plain = Engine.builder().bytes("a", "a").build();
        assertEquals(Optional.empty(), plain.find("a".getBytes(), matches).ending());
        assertEquals(OptionalInt.empty(), plain.state("value"));
    }

    private static BuildException error(String start, Rule... rules) {
        var builder = Engine.builder().bytes("a", "a").bytes("b", "b")
                .automaton(new Automaton(start, rules));
        return assertThrows(BuildException.class, builder::build);
    }

    private static void invalid(String part, String start, Rule... rules) {
        var e = error(start, rules);
        assertEquals("FC013", e.code());
        assertTrue(e.getMessage().contains(part), e.getMessage());
    }

    @Test
    void vpa024InvalidAutomataAreRejected() {
        assertEquals("FC007", error("s", Rule.on("s", "c")).code());
        invalid("'s' has no rules", "s");
        invalid("'s' has no rules", "s", Rule.on("t", "a"));
        invalid("'typo', which has no rules", "s", Rule.on("s", "a").to("typo"));
        invalid("twice", "s", Rule.on("s", "a"), Rule.on("s", "a").discard());
        var both = "more than one of";
        invalid(both, "s", Rule.on("s", "a").push("x").pop("x"));
        invalid(both, "s", Rule.on("s", "a").pop("x").push("x"));
        invalid(both, "s", Rule.on("s", "a").ifEmpty().pop("x"));
        invalid(both, "s", Rule.on("s", "a").pop("x").ifEmpty());
        invalid(both, "s", Rule.on("s", "a").push("x").push("y"));
        invalid("uses the stack", "s", Rule.otherwise("s").push("x"));
        invalid("uses the stack", "s", Rule.plain("s").ifEmpty());
        invalid("65 states", "0", IntStream.range(0, 65)
                .mapToObj(i -> Rule.otherwise("" + i)).toArray(Rule[]::new));
        invalid("17 stack symbols", "s", IntStream.range(0, 17)
                .mapToObj(i -> Rule.on("s", "a").pop("" + i)).toArray(Rule[]::new));
    }
}
