package org.knownhosts.libfindchars;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.regex.Pattern;

/// The z3 process ([SOLVE-002], [SOLVE-007]).
///
/// One query is one process. The script goes to its standard input, both output
/// streams are drained concurrently, and the child is killed and reaped on every
/// path, so an unresponsive solver cannot outlive its query.
final class Z3 {

    /// Names the z3 executable.
    static final String ENV = "FINDCHARS_Z3";
    /// Names a directory that receives every script and reply.
    private static final String DUMP_ENV = "FINDCHARS_SMT_DUMP";
    /// Slack between the soft timeout and the hard ones.
    private static final long GRACE_MS = 1_000;
    private static final long PROBE_MS = 5_000;
    private static final Pattern VERSION = Pattern.compile("Z3 version (\\d+)\\.(\\d+)");
    private static final AtomicInteger DUMPS = new AtomicInteger();

    private final String program;

    /// @param killed the watchdog had to stop it
    record Reply(String stdout, String stderr, boolean killed) {
    }

    private Z3(String program) {
        this.program = program;
    }

    static Z3 resolve() {
        var named = System.getenv(ENV);
        return at(named == null || named.isEmpty() ? "z3" : named);
    }

    static Z3 at(String program) {
        Reply reply;
        try {
            reply = run(List.of(program, "--version"), "", PROBE_MS);
        } catch (IOException _) {
            throw BuildException.solverUnavailable("'" + program + "' was not found"
                    + (program.contains(File.separator) ? "" : " on the PATH"));
        }
        var shown = "'" + program + " --version'";
        if (reply.killed) {
            throw BuildException.solverUnavailable(shown + " did not answer");
        }
        var version = VERSION.matcher(reply.stdout);
        if (!version.find()) {
            throw BuildException.solverUnavailable(shown + " did not report a version");
        }
        int major = Integer.parseInt(version.group(1));
        int minor = Integer.parseInt(version.group(2));
        if (major < 4 || major == 4 && minor < 8) {
            throw BuildException.solverUnavailable(
                    "'" + program + "' is version " + major + "." + minor);
        }
        return new Z3(program);
    }

    Reply run(String script, long timeoutMs) {
        var dump = dump(script);
        long hardSeconds = Math.ceilDiv(timeoutMs + GRACE_MS, 1000L);
        var command = List.of(program, "-smt2", "-in", "-t:" + timeoutMs, "-T:" + hardSeconds);
        Reply reply;
        try {
            reply = run(command, script, timeoutMs + 2 * GRACE_MS);
        } catch (IOException e) {
            throw BuildException.solverFailed("it could not be started: " + e.getMessage());
        }
        if (dump != null) {
            write(dump + ".out", reply.stdout);
            if (!reply.stderr.isEmpty()) {
                write(dump + ".err", reply.stderr);
            }
        }
        return reply;
    }

    /// Whether z3 found a solution. `false` means there is none, or that it gave
    /// up: `unknown`, its own hard timeout, or the watchdog.
    static boolean isSat(Reply reply) {
        for (var line : reply.stdout.lines().map(String::strip).toList()) {
            switch (line) {
                case "sat" -> {
                    return true;
                }
                case "unsat", "unknown", "timeout" -> {
                    return false;
                }
                default -> { }
            }
        }
        if (reply.killed) {
            return false;
        }
        throw BuildException.solverFailed((reply.stdout + "\n" + reply.stderr).lines()
                .map(String::strip)
                .filter(l -> !l.isEmpty())
                .findFirst()
                .map(l -> "it printed: " + l)
                .orElse("it printed nothing"));
    }

    static Reply run(List<String> command, String input, long budgetMs) throws IOException {
        var process = new ProcessBuilder(new ArrayList<>(command)).start();
        try {
            var stdout = drain(process.getInputStream());
            var stderr = drain(process.getErrorStream());
            // Written from its own thread: a solver that never reads must not
            // block us. An early exit closes the pipe; the reply then says why.
            Thread.ofVirtual().start(() -> {
                try (var stdin = process.getOutputStream()) {
                    stdin.write(input.getBytes(StandardCharsets.UTF_8));
                } catch (IOException _) {
                    // see above
                }
            });
            if (!process.waitFor(budgetMs, TimeUnit.MILLISECONDS)) {
                // A surviving process may keep the pipes open, so do not read them.
                return new Reply("", "", true);
            }
            return new Reply(stdout.get(), stderr.get(), false);
        } catch (InterruptedException _) {
            Thread.currentThread().interrupt();
            throw BuildException.solverFailed("the thread was interrupted");
        } catch (ExecutionException e) {
            throw BuildException.solverFailed("reading its output failed: " + e.getMessage());
        } finally {
            // If the command is a script, z3 is its child. Not
            // `process.destroyForcibly()`: it also closes the streams, which
            // blocks while a surviving process keeps them open.
            process.descendants().forEach(ProcessHandle::destroyForcibly);
            process.toHandle().destroyForcibly();
        }
    }

    private static FutureTask<String> drain(InputStream stream) {
        var task = new FutureTask<>(
                () -> new String(stream.readAllBytes(), StandardCharsets.UTF_8));
        Thread.ofVirtual().start(task);
        return task;
    }

    private static String dump(String script) {
        var dir = System.getenv(DUMP_ENV);
        if (dir == null || dir.isEmpty()) {
            return null;
        }
        var base = Path.of(dir, "%d-%03d".formatted(
                ProcessHandle.current().pid(), DUMPS.incrementAndGet())).toString();
        write(base + ".smt2", script);
        return base;
    }

    private static void write(String file, String text) {
        try {
            var path = Path.of(file);
            Files.createDirectories(path.toAbsolutePath().getParent());
            Files.writeString(path, text);
        } catch (IOException _) {
            // A failed recording must not fail the build.
        }
    }
}
