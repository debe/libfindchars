package org.knownhosts.libfindchars.examples;

import java.io.IOException;
import java.lang.foreign.Arena;
import java.nio.file.Files;
import java.nio.file.Path;

import org.knownhosts.libfindchars.csv.CsvParser;

/// Sums a column of a CSV file. Arguments: file and column name.
public final class CsvSum {

    public static void main(String[] args) throws IOException {
        Path file;
        String name;
        if (args.length == 2) {
            file = Path.of(args[0]);
            name = args[1];
        } else {
            file = Files.createTempFile("example", ".csv");
            file.toFile().deleteOnExit();
            Files.writeString(file, "item,price\n\"Tea, green\",3.50\nCake,4\n");
            name = "price";
        }

        var parser = CsvParser.builder().header(true).build();
        try (var arena = Arena.ofConfined()) {
            var csv = parser.parse(file, arena);
            int column = csv.column(name).orElseThrow();
            double sum = 0;
            for (var row : csv) {
                sum += Double.parseDouble(row.get(column));
            }
            System.out.println(csv.size() + " rows, " + name + " = " + sum);
        }
    }
}
