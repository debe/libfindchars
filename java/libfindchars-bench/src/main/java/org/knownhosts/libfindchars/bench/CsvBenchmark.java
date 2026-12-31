package org.knownhosts.libfindchars.bench;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.lang.foreign.MemorySegment;
import java.util.concurrent.TimeUnit;

import de.siegmar.fastcsv.reader.CsvReader;
import org.knownhosts.libfindchars.Matches;
import org.knownhosts.libfindchars.csv.CsvParser;
import org.openjdk.jmh.annotations.*;

/// Time of parsing CSV and looking at every field. `benches/csv.rs` runs the
/// same configurations: columns, percent quoted, average field length.
@BenchmarkMode(Mode.AverageTime)
@OutputTimeUnit(TimeUnit.NANOSECONDS)
@Fork(value = 3, jvmArgs = "--add-modules=jdk.incubator.vector")
@Warmup(iterations = 3, time = 1)
@Measurement(iterations = 3, time = 1)
@State(Scope.Benchmark)
public class CsvBenchmark {

    @Param({"10-5-16", "50-5-16", "10-0-16", "10-50-16", "10-5-4", "10-5-64"})
    private String config;

    private final CsvParser parser = CsvParser.builder().header(true).build();
    private final Matches matches = new Matches(BenchData.SIZE);
    private byte[] data;

    @Setup
    public void setup() {
        String[] parts = config.split("-");
        data = BenchData.csv(BenchData.SIZE, Integer.parseInt(parts[0]), Integer.parseInt(parts[1]),
                Integer.parseInt(parts[2]));
    }

    @Benchmark
    public long findchars() {
        var csv = parser.parse(MemorySegment.ofArray(data), matches);
        long bytes = 0;
        for (int r = 0; r < csv.size(); r++) {
            var row = csv.row(r);
            for (int c = 0; c < row.size(); c++) bytes += row.raw(c).byteSize();
        }
        return bytes;
    }

    /// FastCSV, which turns every field into a string.
    @Benchmark
    public long fastCsv() throws IOException {
        long length = 0;
        try (var reader = CsvReader.builder().ofCsvRecord(new ByteArrayInputStream(data))) {
            for (var row : reader) {
                for (int c = 0; c < row.getFieldCount(); c++) length += row.getField(c).length();
            }
        }
        return length;
    }
}
