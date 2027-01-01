package org.knownhosts.libfindchars;

/// Says why an engine could not be built. Scanning never throws it.
///
/// Every message states the cause and the remedy. [#code()] is a stable
/// identifier, described at
/// <https://debe.github.io/libfindchars/reference/errors/>.
public final class BuildException extends RuntimeException {

    private static final long serialVersionUID = 1L;

    /// The stable identifier.
    private final String code;

    private BuildException(String code, String message) {
        super(code + ": " + message);
        this.code = code;
    }

    /// A stable identifier for this kind of error, such as `FC006`.
    ///
    /// @return the identifier; the same as in the Rust version of this library
    public String code() {
        return code;
    }

    static BuildException noTargets() {
        return new BuildException("FC001",
                "no targets; declare at least one with bytes(), character() or range()");
    }

    static BuildException tooManyTargets(int count) {
        return new BuildException("FC002", count + " targets, but an engine accepts at most 255; "
                + "put bytes you do not need to tell apart into one bytes() target");
    }

    static BuildException duplicateName(String name) {
        return new BuildException("FC003",
                "two targets are named '" + name + "'; give each its own name");
    }

    static BuildException emptyTarget(String name) {
        return new BuildException("FC004", "target '" + name + "' matches nothing; a byte set needs "
                + "at least one byte, and a range must not end before it starts");
    }

    static BuildException nonAsciiByte(String name, int value) {
        return new BuildException("FC005", ("target '%s' contains 0x%02X, but bytes() accepts only "
                + "ASCII; use character() for a character, or range() for raw bytes")
                .formatted(name, value));
    }

    static BuildException overlap(String first, String second, String shared) {
        return new BuildException("FC006", ("targets '%s' and '%s' both match %s; every offset has "
                + "one target, so remove it from one of them or split the range around it")
                .formatted(first, second, shared));
    }

    static BuildException unknownTarget(String name) {
        return new BuildException("FC007", "the filter or automaton refers to target '" + name
                + "', which is not declared; check the spelling");
    }

    static BuildException unsupportedVectorSize(int bits) {
        return new BuildException("FC008", "a vector size of " + bits + " bits is not supported; "
                + "use 128, 256 or 512, or leave out vectorBits() to select the fastest");
    }

    static BuildException solverUnavailable(String reason) {
        return new BuildException("FC009", "this configuration needs the z3 solver: " + reason
                + ". Either install z3 4.8 or newer (macOS: brew install z3; Debian/Ubuntu: apt "
                + "install z3; any system: pip install z3-solver), or set FINDCHARS_Z3 to its path, "
                + "or build from tables saved on a machine that has z3 (EngineBuilder.solveTables, "
                + "then EngineBuilder.tables)");
    }

    static BuildException solverFailed(String reason) {
        return new BuildException("FC010", "z3 gave no usable answer: " + reason
                + ". Set FINDCHARS_SMT_DUMP to a directory to record its input and output");
    }

    static BuildException invalidTables(String reason) {
        return new BuildException("FC011", "the saved tables do not fit this configuration: "
                + reason + ". Regenerate them with EngineBuilder.solveTables after every change to "
                + "the targets");
    }

    static BuildException vectorModuleMissing() {
        return new BuildException("FC012", "the JDK's Vector API is not enabled; start java with "
                + "--add-modules jdk.incubator.vector (Maven: <argLine> of the surefire plugin for "
                + "tests; Gradle: jvmArgs)");
    }

    static BuildException invalidAutomaton(String reason) {
        return new BuildException("FC013", "invalid automaton: " + reason);
    }
}
