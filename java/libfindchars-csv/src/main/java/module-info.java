/// Zero-copy CSV parser that finds separators and quotes with SIMD.
///
/// Start with [org.knownhosts.libfindchars.csv.CsvParser].
module org.knownhosts.libfindchars.csv {
    requires transitive org.knownhosts.libfindchars;

    exports org.knownhosts.libfindchars.csv;
}
