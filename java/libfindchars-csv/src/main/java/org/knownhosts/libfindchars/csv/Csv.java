package org.knownhosts.libfindchars.csv;

import java.io.ByteArrayOutputStream;
import java.lang.foreign.MemorySegment;
import java.lang.foreign.ValueLayout;
import java.nio.charset.StandardCharsets;
import java.util.AbstractList;
import java.util.Iterator;
import java.util.List;
import java.util.Objects;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.RandomAccess;

/// A parsed input. Holds offsets into the data, not copies.
///
/// Iterates over the data rows. Can be read by many threads.
public final class Csv implements Iterable<Csv.Row> {

    private final MemorySegment data;
    /// Start of every field, then one more entry. A field ends one byte before
    /// the next start, where its separator is.
    private final long[] starts;
    /// Index into `starts` of every row's first field, then one more entry.
    private final int[] rows;
    private final int rowCount;
    /// 1 if row 0 is the header.
    private final int firstRow;
    private final byte quote;

    Csv(MemorySegment data, long[] starts, int[] rows, int rowCount, int firstRow, byte quote) {
        this.data = data;
        this.starts = starts;
        this.rows = rows;
        this.rowCount = rowCount;
        this.firstRow = firstRow;
        this.quote = quote;
    }

    /// {@return the number of data rows; the header does not count}
    public int size() {
        return rowCount - firstRow;
    }

    /// {@return whether there are no data rows}
    public boolean isEmpty() {
        return size() == 0;
    }

    /// Returns a data row.
    ///
    /// @param index number of the row, starting at 0
    /// @return the row
    public Row row(int index) {
        return new Row(Objects.checkIndex(index, size()) + firstRow);
    }

    /// {@return the data rows as a list, for streams and indexed access}
    public List<Row> rows() {
        final class Rows extends AbstractList<Row> implements RandomAccess {
            @Override
            public Row get(int index) {
                return row(index);
            }

            @Override
            public int size() {
                return Csv.this.size();
            }
        }
        return new Rows();
    }

    @Override
    public Iterator<Row> iterator() {
        return rows().iterator();
    }

    /// {@return the header row, if configured and present}
    public Optional<Row> header() {
        return firstRow == 1 ? Optional.of(new Row(0)) : Optional.empty();
    }

    /// Finds a column by its name in the header.
    ///
    /// @param name the name
    /// @return the index of the first column with this name, or empty
    public OptionalInt column(String name) {
        int index = header().map(row -> row.values().indexOf(name)).orElse(-1);
        return index < 0 ? OptionalInt.empty() : OptionalInt.of(index);
    }

    @Override
    public String toString() {
        return "Csv[rows=" + size() + "]";
    }

    /// One row of a [Csv].
    public final class Row {

        private final int first;
        private final int size;

        private Row(int row) {
            this.first = rows[row];
            this.size = rows[row + 1] - first;
        }

        /// {@return the number of fields; at least one}
        public int size() {
            return size;
        }

        /// Returns the value of a field: without its quotes, and with doubled
        /// quotes reduced to one. Bytes that are not UTF-8 become U+FFFD.
        ///
        /// A field that starts with a quote but does not end with one is
        /// malformed and returned as it is.
        ///
        /// @param column number of the field, starting at 0
        /// @return its value
        /// @throws IndexOutOfBoundsException if this row has fewer fields
        public String get(int column) {
            byte[] raw = raw(column).toArray(ValueLayout.JAVA_BYTE);
            int end = raw.length - 1;
            if (raw.length < 2 || raw[0] != quote || raw[end] != quote) {
                return new String(raw, StandardCharsets.UTF_8);
            }
            var value = new ByteArrayOutputStream(raw.length);
            int from = 1;
            for (int i = 1; i < end; i++) {
                if (raw[i] == quote && i + 1 < end && raw[i + 1] == quote) {
                    i++;
                    value.write(raw, from, i - from);
                    from = i + 1;
                }
            }
            if (value.size() == 0) {
                return new String(raw, 1, end - 1, StandardCharsets.UTF_8);
            }
            value.write(raw, from, end - from);
            return value.toString(StandardCharsets.UTF_8);
        }

        /// Returns a field exactly as in the input, including quotes, without
        /// copying.
        ///
        /// @param column number of the field, starting at 0
        /// @return a slice of the input
        /// @throws IndexOutOfBoundsException if this row has fewer fields
        public MemorySegment raw(int column) {
            int field = first + Objects.checkIndex(column, size);
            long start = starts[field];
            long end = starts[field + 1] - 1;
            // CR before LF belongs to the line ending.
            if (column == size - 1 && end > start && end < data.byteSize()
                    && data.get(ValueLayout.JAVA_BYTE, end) == '\n'
                    && data.get(ValueLayout.JAVA_BYTE, end - 1) == '\r') {
                end--;
            }
            return data.asSlice(start, end - start);
        }

        /// {@return the values of all fields, like [#get]}
        public List<String> values() {
            var values = new String[size];
            for (int column = 0; column < size; column++) {
                values[column] = get(column);
            }
            return List.of(values);
        }

        @Override
        public String toString() {
            return values().toString();
        }
    }
}
