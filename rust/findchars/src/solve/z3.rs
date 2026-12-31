//! The z3 process ([SOLVE-002], [SOLVE-007]).
//!
//! One query is one process. The script goes to its standard input, both output
//! streams are drained concurrently, and the child is killed and reaped on every
//! path, so an unresponsive solver cannot outlive its query.

use std::ffi::{OsStr, OsString};
use std::fs;
use std::io::{ErrorKind, Read, Write};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant};

/// Names the z3 executable.
const Z3_ENV: &str = "FINDCHARS_Z3";
/// Names a directory that receives every script and reply.
const DUMP_ENV: &str = "FINDCHARS_SMT_DUMP";
const MIN_VERSION: (u32, u32) = (4, 8);
/// Slack between the soft timeout and the hard ones.
const GRACE_MS: u64 = 1_000;
const PROBE_MS: u64 = 5_000;
const POLL: Duration = Duration::from_millis(2);

static DUMPS: AtomicUsize = AtomicUsize::new(0);

pub(super) struct Z3 {
    program: OsString,
}

pub(super) struct Reply {
    pub stdout: String,
    pub stderr: String,
    /// The watchdog had to stop it.
    pub killed: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub(super) enum Verdict {
    Sat,
    Unsat,
    /// `unknown`, z3's own hard timeout, or the watchdog.
    GaveUp,
    Failed(String),
}

impl Z3 {
    pub(super) fn resolve() -> Result<Self, String> {
        let named = std::env::var_os(Z3_ENV).filter(|v| !v.is_empty());
        Self::at(named.unwrap_or_else(|| "z3".into()))
    }

    pub(super) fn at(program: OsString) -> Result<Self, String> {
        let shown = program.to_string_lossy().into_owned();
        let reply = run(&program, &["--version".into()], "", PROBE_MS)?;
        if reply.killed {
            return Err(format!("'{shown} --version' did not answer"));
        }
        let version = parse_version(&reply.stdout)
            .ok_or_else(|| format!("'{shown} --version' did not report a version"))?;
        if version < MIN_VERSION {
            return Err(format!("'{shown}' is version {}.{}", version.0, version.1));
        }
        Ok(Self { program })
    }

    pub(super) fn run(&self, script: &str, timeout_ms: u64) -> Result<Reply, String> {
        let dump = dump(script);
        let hard_seconds = (timeout_ms + GRACE_MS).div_ceil(1000);
        let args = [
            "-smt2".into(),
            "-in".into(),
            format!("-t:{timeout_ms}"),
            format!("-T:{hard_seconds}"),
        ];
        let reply = run(&self.program, &args, script, timeout_ms + 2 * GRACE_MS)?;
        if let Some(base) = dump {
            let _ = fs::write(base.with_extension("out"), &reply.stdout);
            if !reply.stderr.is_empty() {
                let _ = fs::write(base.with_extension("err"), &reply.stderr);
            }
        }
        Ok(reply)
    }
}

pub(super) fn verdict(reply: &Reply) -> Verdict {
    let lines = || reply.stdout.lines().map(str::trim);
    for line in lines() {
        match line {
            "sat" => return Verdict::Sat,
            "unsat" => return Verdict::Unsat,
            "unknown" | "timeout" => return Verdict::GaveUp,
            _ => {}
        }
    }
    if reply.killed {
        return Verdict::GaveUp;
    }
    let first = lines()
        .chain(reply.stderr.lines().map(str::trim))
        .find(|l| !l.is_empty());
    Verdict::Failed(match first {
        Some(line) => format!("it printed: {line}"),
        None => "it printed nothing".into(),
    })
}

fn parse_version(text: &str) -> Option<(u32, u32)> {
    let mut parts = text.split("Z3 version ").nth(1)?.split(['.', ' ']);
    Some((parts.next()?.parse().ok()?, parts.next()?.parse().ok()?))
}

/// Kills and reaps the child on every exit path.
struct Guard(Child);

impl Drop for Guard {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn run(program: &OsStr, args: &[String], input: &str, budget_ms: u64) -> Result<Reply, String> {
    let shown = program.to_string_lossy();
    let child = Command::new(program)
        .args(args)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| match e.kind() {
            ErrorKind::NotFound => format!("'{shown}' was not found"),
            _ => format!("'{shown}' could not be started: {e}"),
        })?;
    let deadline = Instant::now() + Duration::from_millis(budget_ms);
    let mut guard = Guard(child);
    let stdout = drain(guard.0.stdout.take());
    let stderr = drain(guard.0.stderr.take());
    // Written from its own thread: a solver that never reads must not block us.
    // An early exit closes the pipe; the reply then says what happened.
    let writer = guard.0.stdin.take().map(|mut stdin| {
        let input = input.to_owned();
        thread::spawn(move || {
            let _ = stdin.write_all(input.as_bytes());
        })
    });
    let killed = loop {
        match guard.0.try_wait() {
            Ok(Some(_)) => break false,
            Ok(None) if Instant::now() >= deadline => break true,
            Ok(None) => thread::sleep(POLL),
            Err(e) => return Err(format!("waiting for '{shown}' failed: {e}")),
        }
    };
    drop(guard);
    if killed {
        // Grandchildren may still hold the pipes open, so do not wait for them.
        return Ok(Reply {
            stdout: String::new(),
            stderr: String::new(),
            killed,
        });
    }
    if let Some(writer) = writer {
        let _ = writer.join();
    }
    Ok(Reply {
        stdout: stdout.join().unwrap_or_default(),
        stderr: stderr.join().unwrap_or_default(),
        killed,
    })
}

fn drain(stream: Option<impl Read + Send + 'static>) -> JoinHandle<String> {
    thread::spawn(move || {
        let mut bytes = Vec::new();
        if let Some(mut stream) = stream {
            let _ = stream.read_to_end(&mut bytes);
        }
        String::from_utf8_lossy(&bytes).into_owned()
    })
}

fn dump(script: &str) -> Option<PathBuf> {
    let dir = PathBuf::from(std::env::var_os(DUMP_ENV).filter(|v| !v.is_empty())?);
    let _ = fs::create_dir_all(&dir);
    let n = DUMPS.fetch_add(1, Ordering::Relaxed) + 1;
    let base = dir.join(format!("{}-{n:03}", std::process::id()));
    let _ = fs::write(base.with_extension("smt2"), script);
    Some(base)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions() {
        assert_eq!(parse_version("Z3 version 4.13.0 - 64 bit\n"), Some((4, 13)));
        assert_eq!(parse_version("cvc5 1.0"), None);
    }

    #[test]
    fn verdict_is_a_line_not_a_prefix() {
        let reply = |stdout: &str| Reply {
            stdout: stdout.into(),
            stderr: String::new(),
            killed: false,
        };
        assert_eq!(
            verdict(&reply("warning: x\nsat\n((lo0 #x00))")),
            Verdict::Sat
        );
        assert_eq!(
            verdict(&reply("unsat\n(error \"no model\")")),
            Verdict::Unsat
        );
        assert_eq!(verdict(&reply("timeout\n")), Verdict::GaveUp);
        assert!(matches!(verdict(&reply("saturated")), Verdict::Failed(_)));
    }

    #[cfg(unix)]
    #[test]
    fn solve_002_an_unresponsive_process_is_stopped() {
        let start = Instant::now();
        let args = ["-c".to_string(), "sleep 30".to_string()];
        let big = "x".repeat(1 << 20);
        let reply = run(OsStr::new("/bin/sh"), &args, &big, 200).unwrap();
        assert!(reply.killed);
        assert_eq!(verdict(&reply), Verdict::GaveUp);
        assert!(start.elapsed() < Duration::from_secs(10));
    }
}
