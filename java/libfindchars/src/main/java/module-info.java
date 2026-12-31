/// Finds bytes and characters in large inputs with SIMD instructions.
///
/// Start with [org.knownhosts.libfindchars.Engine].
module org.knownhosts.libfindchars {
    requires transitive jdk.incubator.vector;

    exports org.knownhosts.libfindchars;
}
