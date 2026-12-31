package org.knownhosts.libfindchars.csv;

import java.io.IOException;
import java.lang.foreign.Arena;
import java.lang.foreign.MemorySegment;
import java.nio.channels.FileChannel;
import java.nio.file.Path;
import java.util.Arrays;

import org.knownhosts.libfindchars.Engine;
import org.knownhosts.libfindchars.Matches;

/// A configured CSV parser. Build it once; share it between threads.
///
/// ```java
/// CsvParser parser = CsvParser.builder().header(true).build();
/// Csv csv = parser.parse(bytes);
///
/// int price = csv.column("price").orElseThrow();
/// for (Csv.Row row : csv) {
///     System.out.println(row.get(price));
/// }
/// ```
///
/// Rules:
///
/// - Follows RFC 4180. Rows end with LF, CRLF or CR; the last one may lack it.
/// - Rows may have different lengths. An empty line is a row with one empty
///   field.
/// - A quote anywhere toggles quoting, so put quotes only around whole fields
///   and double them inside. There is no backslash escape.
/// - Parsing never fails. A quote that is never closed makes the rest of the
///   input one field.
/// - Never needs z3. Start java with `--add-modules jdk.incubator.vector`.
public final class CsvParser {

    // Targets, in the order in which `build` declares them.
    private static final int QUOTE = 0;
    private static final int DELIMITER = 1;
    private static final int LF = 2;
    private static final int CR = 3;

    private final Engine engine;
    private final byte quote;
    private final boolean header;

    private CsvParser(Engine engine, byte quote, boolean header) {
        this.engine = engine;
        this.quote = quote;
        this.header = header;
    }

    /// Starts a configuration: comma, double quote, no header.
    ///
    /// @return a builder
    public static Builder builder() {
        return new Builder();
    }

    /// Splits `data` into rows and fields.
    ///
    /// @param data the whole input; the result refers to it, so do not change it
    /// @return the parsed input
    public Csv parse(byte[] data) {
        return parse(MemorySegment.ofArray(data));
    }

    /// Splits `data` into rows and fields.
    ///
    /// @param data the whole input; it must stay valid while the result is used
    /// @return the parsed input
    public Csv parse(MemorySegment data) {
        return parse(data, new Matches((int) Math.min(data.byteSize() / 8 + 64, 1 << 28)));
    }

    /// Memory-maps a file and splits it into rows and fields.
    ///
    /// @param file  the file
    /// @param arena the result can be used until this arena is closed
    /// @return the parsed file
    /// @throws IOException if the file cannot be mapped
    public Csv parse(Path file, Arena arena) throws IOException {
        try (var channel = FileChannel.open(file)) {
            return parse(channel.map(FileChannel.MapMode.READ_ONLY, 0, channel.size(), arena));
        }
    }

    /// Splits `data` into rows and fields, with reusable working memory. Use
    /// this to parse many inputs.
    ///
    /// @param data    the whole input; it must stay valid while the result is used
    /// @param matches working memory; can be reused as soon as this returns
    /// @return the parsed input
    public Csv parse(MemorySegment data, Matches matches) {
        engine.find(data, matches);
        int count = matches.size();
        long[] starts = new long[count + 2];
        int[] rows = new int[16];
        int fields = 0;
        int rowCount = 0;
        long start = 0;
        for (int i = 0; i < count; i++) {
            int target = matches.target(i);
            if (target == QUOTE) {
                continue;
            }
            long position = matches.position(i);
            // The LF of a CRLF ends the row.
            if (target == CR && i + 1 < count && matches.target(i + 1) == LF
                    && matches.position(i + 1) == position + 1) {
                continue;
            }
            starts[fields++] = start;
            start = position + 1;
            if (target != DELIMITER) {
                if (rowCount + 2 >= rows.length) {
                    rows = Arrays.copyOf(rows, 2 * rows.length);
                }
                rows[++rowCount] = fields;
            }
        }
        // A last row without line ending. It exists if it has any byte, or if a
        // delimiter announced another field.
        if (start < data.byteSize() || fields > rows[rowCount]) {
            starts[fields++] = start;
            rows[++rowCount] = fields;
            start = data.byteSize() + 1;
        }
        starts[fields] = start;
        return new Csv(data, starts, rows, rowCount, header && rowCount > 0 ? 1 : 0, quote);
    }

    /// Configures a [CsvParser].
    public static final class Builder {

        private byte delimiter = ',';
        private byte quote = '"';
        private boolean header;
        private int vectorBits;

        private Builder() {
        }

        /// Sets the ASCII character between fields. Default: `,`.
        ///
        /// @param delimiter the character
        /// @return this builder
        public Builder delimiter(char delimiter) {
            this.delimiter = ascii(delimiter);
            return this;
        }

        /// Sets the ASCII character around quoted fields. Default: `"`.
        ///
        /// @param quote the character
        /// @return this builder
        public Builder quote(char quote) {
            this.quote = ascii(quote);
            return this;
        }

        /// Sets whether the first row holds column names. Default: `false`.
        ///
        /// @param header whether it does
        /// @return this builder
        public Builder header(boolean header) {
            this.header = header;
            return this;
        }

        /// Forces a vector size, for tests. The default is the best for this CPU.
        ///
        /// @param bits 128, 256 or 512
        /// @return this builder
        public Builder vectorBits(int bits) {
            this.vectorBits = bits;
            return this;
        }

        private static byte ascii(char c) {
            if (c >= 0x80) {
                throw new IllegalArgumentException("not an ASCII character: '" + c + "'");
            }
            return (byte) c;
        }

        /// Builds the parser.
        ///
        /// @return the parser
        /// @throws org.knownhosts.libfindchars.BuildException
        ///         if delimiter, quote, CR and LF are not all different, or if
        ///         the Vector API is not enabled
        public CsvParser build() {
            var engine = Engine.builder()
                    .bytes("quote", quote)
                    .bytes("delimiter", delimiter)
                    .bytes("lf", "\n")
                    .bytes("cr", "\r")
                    .suppressQuoted("quote");
            if (vectorBits != 0) {
                engine.vectorBits(vectorBits);
            }
            return new CsvParser(engine.build(), quote, header);
        }
    }
}
