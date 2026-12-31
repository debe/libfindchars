package org.knownhosts.libfindchars.bench;

import java.nio.charset.StandardCharsets;
import java.util.concurrent.TimeUnit;
import java.util.regex.Pattern;

import org.knownhosts.libfindchars.Engine;
import org.knownhosts.libfindchars.Matches;
import org.openjdk.jmh.annotations.*;

/// Time of a scan. `benches/scan.rs` runs the same configurations.
///
/// `set-8-15`: one target of 8 bytes, 15 % of the input match. `each`: every
/// byte is a target of its own. `char`: characters. `range`: the digits.
@BenchmarkMode(Mode.AverageTime)
@OutputTimeUnit(TimeUnit.NANOSECONDS)
@Fork(value = 3, jvmArgs = "--add-modules=jdk.incubator.vector")
@Warmup(iterations = 3, time = 1)
@Measurement(iterations = 3, time = 1)
@State(Scope.Benchmark)
public class ScanBenchmark {

    @Param({"set-2-15", "set-4-15", "set-8-15", "set-12-15", "set-8-5", "set-8-30", "set-8-50",
            "each-4-15", "each-8-15", "each-16-15", "char-1-2", "char-2-2", "char-3-2", "range-10-15"})
    private String config;

    private final Pattern pattern = Pattern.compile("[,.;:!?@#]");
    private final Matches matches = new Matches(BenchData.SIZE);
    private byte[] data;
    private String text;
    private Engine engine;

    @Setup
    public void setup() {
        String[] parts = config.split("-");
        int count = Integer.parseInt(parts[1]), percent = Integer.parseInt(parts[2]);
        String targets = parts[0].equals("range") ? "0123456789" : BenchData.PUNCTUATION.substring(0, count);
        data = parts[0].equals("char") ? BenchData.unicode(BenchData.SIZE, percent)
                : BenchData.ascii(BenchData.SIZE, targets, percent);
        text = new String(data, StandardCharsets.UTF_8);
        var builder = Engine.builder();
        switch (parts[0]) {
            case "set" -> builder.bytes("set", targets);
            case "each" -> targets.chars().mapToObj(Character::toString).forEach(t -> builder.bytes(t, t));
            case "char" -> {
                for (int i = 0; i < count; i++) builder.character(BenchData.CHARACTERS[i], BenchData.CHARACTERS[i]);
            }
            default -> builder.range("digit", '0', '9');
        }
        engine = builder.build();
    }

    @Benchmark
    public int findchars() {
        engine.find(data, matches);
        return matches.size();
    }

    /// On a string that already exists. Only for `set-8-15`.
    @Benchmark
    public int regex() {
        var matcher = pattern.matcher(text);
        int count = 0;
        while (matcher.find()) count++;
        return count;
    }
}
