package org.knownhosts.libfindchars.bench;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.stream.Collectors;
import java.util.stream.IntStream;

/// Inputs for the benchmarks. `findchars-bench/src/lib.rs` generates the same bytes.
final class BenchData {

    static final int SIZE = 10 * 1024 * 1024;
    /// Punctuation that serves as ASCII targets.
    static final String PUNCTUATION = ",.;:!?@#$%^&*()-+=[]{}|~";
    static final String[] CHARACTERS = {"é", "™", "€"};

    /// SplitMix64.
    private long state = 42;

    private int below(int n) {
        state += 0x9E3779B97F4A7C15L;
        long z = (state ^ (state >>> 30)) * 0xBF58476D1CE4E5B9L;
        z = (z ^ (z >>> 27)) * 0x94D049BB133111EBL;
        return (int) (((z ^ (z >>> 31)) >>> 33) % n);
    }

    private BenchData() {}

    /// Printable ASCII, of which `percent` are one of `targets`.
    static byte[] ascii(int size, String targets, int percent) {
        String filler = IntStream.range(0x20, 0x7F).filter(b -> targets.indexOf(b) < 0)
                .mapToObj(Character::toString).collect(Collectors.joining());
        var random = new BenchData();
        var data = new byte[size];
        for (int i = 0; i < size; i++) {
            String from = random.below(100) < percent ? targets : filler;
            data[i] = (byte) from.charAt(random.below(from.length()));
        }
        return data;
    }

    /// Letters, with one of `CHARACTERS` in `percent` of the places.
    static byte[] unicode(int size, int percent) {
        var random = new BenchData();
        var data = new ByteArrayOutputStream(size + 4);
        while (data.size() < size) {
            if (random.below(100) < percent) {
                data.writeBytes(CHARACTERS[random.below(3)].getBytes(StandardCharsets.UTF_8));
            } else {
                data.write('a' + random.below(26));
            }
        }
        return data.toByteArray();
    }

    /// CSV with a header. `quoted` percent of the fields are in quotes and hold
    /// commas and doubled quotes. Fields have `length` bytes on average.
    static byte[] csv(int size, int columns, int quoted, int length) {
        var random = new BenchData();
        var data = new ByteArrayOutputStream(size + 4096);
        data.writeBytes(IntStream.range(0, columns).mapToObj(c -> "c" + c)
                .collect(Collectors.joining(",", "", "\n")).getBytes(StandardCharsets.UTF_8));
        while (data.size() < size) {
            for (int column = 0; column < columns; column++) {
                if (column > 0) data.write(',');
                boolean quotes = random.below(100) < quoted;
                if (quotes) data.write('"');
                int bytes = length / 2 + random.below(length + 1);
                for (int i = 0; i < bytes; i++) {
                    switch (quotes ? random.below(40) : 40) {
                        case 0 -> { data.write('"'); data.write('"'); }
                        case 1, 2 -> data.write(',');
                        default -> data.write('a' + random.below(26));
                    }
                }
                if (quotes) data.write('"');
            }
            data.write('\n');
        }
        return data.toByteArray();
    }
}
