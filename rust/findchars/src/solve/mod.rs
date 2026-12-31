//! Finding shuffle tables ([SOLVE-004]): direct construction, then z3, then split.
//!
//! Nothing here is trusted. Whatever produced a table, [`GroupTable::check`]
//! verifies it for all 256 bytes before an engine uses it.

mod direct;
pub(crate) mod smt;
mod z3;

use crate::error::BuildError;

/// Bytes that must produce the same value within one round.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct Class {
    /// What the clean table yields for these bytes. Never zero.
    pub value: u8,
    /// Sorted, distinct, never empty.
    pub bytes: Vec<u8>,
}

/// A solved shuffle group: `raw(b) = lo[b & 15] & hi[b >> 4]`, where the raw
/// value `internal[k]` stands for class `k`. Classes may share a final value.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) struct GroupTable {
    pub lo: [u8; 16],
    pub hi: [u8; 16],
    pub classes: Vec<Class>,
    pub internal: Vec<u8>,
}

impl GroupTable {
    pub(crate) fn raw(&self, byte: u8) -> u8 {
        self.lo[(byte & 0x0F) as usize] & self.hi[(byte >> 4) as usize]
    }

    /// The table check of [SOLVE-001] for vectors of `width` bytes.
    pub(crate) fn check(&self, width: usize) -> Result<(), String> {
        if self.internal.len() != self.classes.len() {
            return Err("a class has no internal value".into());
        }
        let mut is_internal = [false; 256];
        for &v in &self.internal {
            if v == 0 || v as usize >= width {
                return Err(format!("internal value {v} is outside 1..{width}"));
            }
            if std::mem::replace(&mut is_internal[v as usize], true) {
                return Err(format!("internal value {v} is used twice"));
            }
        }
        let mut in_class = [false; 256];
        for (class, &v) in self.classes.iter().zip(&self.internal) {
            for &b in &class.bytes {
                in_class[b as usize] = true;
                let raw = self.raw(b);
                if raw != v {
                    return Err(format!("byte 0x{b:02X} yields {raw} instead of {v}"));
                }
            }
        }
        let mask = (width - 1) as u8;
        for b in 0..=255u8 {
            let raw = self.raw(b) & mask;
            if !in_class[b as usize] && is_internal[raw as usize] {
                return Err(format!("byte 0x{b:02X} is mistaken for value {raw}"));
            }
        }
        Ok(())
    }
}

/// Solves one round. Together the groups yield `class.value` for the bytes of
/// each class, and zero for all others. Every byte is in one group only.
pub(crate) fn solve_round(
    width: usize,
    classes: &[Class],
    solver: &mut Solver,
) -> Result<Vec<GroupTable>, BuildError> {
    if classes.is_empty() {
        return Ok(Vec::new());
    }
    if let Some(table) = direct::construct(width, classes) {
        return Ok(vec![table]);
    }
    if let Some(table) = solver.query(width, classes)? {
        return Ok(vec![table]);
    }
    if let [class] = classes {
        return Ok(direct::spread(width, class));
    }
    let (left, right) = classes.split_at(classes.len() / 2);
    let mut groups = solve_round(width, left, solver)?;
    groups.extend(solve_round(width, right, solver)?);
    Ok(groups)
}

/// The z3 connection of one build. z3 is looked up on the first query, so
/// configurations that need no solver never notice whether it exists.
#[derive(Default)]
pub(crate) struct Solver {
    z3: Option<z3::Z3>,
    #[cfg(test)]
    pub(crate) program: Option<std::ffi::OsString>,
}

/// Soft time budget of one query.
const TIMEOUT_MS: u64 = 5_000;

impl Solver {
    /// `None` means z3 proved there is no table, or gave up in time.
    fn query(&mut self, width: usize, classes: &[Class]) -> Result<Option<GroupTable>, BuildError> {
        // Each class needs its own internal value in 1..width.
        if classes.len() >= width {
            return Ok(None);
        }
        let z3 = match &self.z3 {
            Some(z3) => z3,
            None => {
                #[cfg(test)]
                let found = match self.program.take() {
                    Some(program) => z3::Z3::at(program),
                    None => z3::Z3::resolve(),
                };
                #[cfg(not(test))]
                let found = z3::Z3::resolve();
                let z3 = found.map_err(|reason| BuildError::SolverUnavailable { reason })?;
                self.z3.insert(z3)
            }
        };
        let failed = |reason| BuildError::SolverFailed { reason };
        let reply = z3
            .run(&smt::script(width, classes), TIMEOUT_MS)
            .map_err(failed)?;
        match z3::verdict(&reply) {
            z3::Verdict::Sat => {}
            z3::Verdict::Unsat | z3::Verdict::GaveUp => return Ok(None),
            z3::Verdict::Failed(reason) => return Err(failed(reason)),
        }
        let table = smt::parse_model(&reply.stdout, classes).map_err(failed)?;
        table
            .check(width)
            .map_err(|why| failed(format!("its table is wrong: {why}")))?;
        Ok(Some(table))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn singles(bytes: impl IntoIterator<Item = u8>) -> Vec<Class> {
        bytes
            .into_iter()
            .enumerate()
            .map(|(i, b)| Class {
                value: i as u8 + 1,
                bytes: vec![b],
            })
            .collect()
    }

    fn with_program(program: &str) -> Solver {
        Solver {
            z3: None,
            program: Some(program.into()),
        }
    }

    #[cfg(unix)]
    fn stub(name: &str, script: &str) -> (std::path::PathBuf, Solver) {
        let dir = std::env::temp_dir().join(format!("findchars-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("z3");
        // A child process writes the file. If this one did, a test starting a
        // process at the same moment would inherit the open file, and Linux
        // refuses to execute a file that is open for writing.
        let written = std::process::Command::new("/bin/sh")
            .args(["-c", "printf %s \"$2\" > \"$1\" && chmod 755 \"$1\"", "sh"])
            .arg(&path)
            .arg(format!(
                "#!/bin/sh\nif [ \"$1\" = --version ]; then echo 'Z3 version 4.16.0'; exit; fi\n\
                 cat >/dev/null\n{script}\n"
            ))
            .status();
        assert!(written.unwrap().success());
        let solver = with_program(path.to_str().unwrap());
        (dir, solver)
    }

    fn assert_covers(width: usize, classes: &[Class], groups: &[GroupTable]) {
        let mut covered = std::collections::BTreeMap::new();
        for group in groups {
            group.check(width).unwrap();
            for class in &group.classes {
                for &b in &class.bytes {
                    assert_eq!(covered.insert(b, class.value), None, "0x{b:02X} twice");
                }
            }
        }
        let wanted: std::collections::BTreeMap<u8, u8> = classes
            .iter()
            .flat_map(|c| c.bytes.iter().map(|&b| (b, c.value)))
            .collect();
        assert_eq!(covered, wanted);
    }

    #[test]
    fn solve_001_check_rejects_every_harmful_corruption() {
        let classes = singles(*b",\"\n\r");
        let good = direct::construct(16, &classes).unwrap();
        let value = |t: &GroupTable, b: u8| {
            let raw = t.raw(b) & 15;
            let k = t.internal.iter().position(|&v| v == raw);
            k.map(|k| t.classes[k].value)
        };
        for table in 0..2 {
            for entry in 0..16 {
                for bit in 0..8 {
                    let mut bad = good.clone();
                    let t = if table == 0 { &mut bad.lo } else { &mut bad.hi };
                    t[entry] ^= 1 << bit;
                    let harmless = (0..=255).all(|b| value(&bad, b) == value(&good, b));
                    if !harmless {
                        assert!(
                            bad.check(16).is_err(),
                            "table {table} entry {entry} bit {bit}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn solve_002_missing_solver_is_reported_only_when_needed() {
        let mut solver = with_program("/nonexistent/z3");
        assert!(solve_round(16, &singles(*b"abcd"), &mut solver).is_ok());
        let err = solve_round(16, &singles(*b"abcde"), &mut solver).unwrap_err();
        assert_eq!(err.code(), "FC009");
    }

    #[cfg(unix)]
    #[test]
    fn solve_002_failures_are_distinguished() {
        let classes = singles(*b"abcdefg");
        for (name, script, code) in [
            ("crash", "exit 3", "FC010"),
            ("garbage", "echo hello", "FC010"),
            ("error", "echo '(error \"line 1: bad\")'", "FC010"),
            ("no-model", "echo sat", "FC010"),
        ] {
            let (dir, mut solver) = stub(name, script);
            let err = solve_round(16, &classes, &mut solver).unwrap_err();
            assert_eq!(err.code(), code, "{name}: {err}");
            std::fs::remove_dir_all(dir).unwrap();
        }
    }

    #[cfg(unix)]
    #[test]
    fn solve_001_wrong_answers_are_caught() {
        let (dir, mut solver) = stub(
            "wrong",
            "echo sat; echo '('; for i in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do \
             echo \"(lo$i #x01) (hi$i #x01)\"; done; \
             for i in 0 1 2 3 4 5 6; do echo \"(v$i #x0$((i+1)))\"; done; echo ')'",
        );
        let err = solve_round(16, &singles(*b"abcdefg"), &mut solver).unwrap_err();
        assert!(err.to_string().contains("table is wrong"), "{err}");
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn solve_005_splitting_terminates_without_any_answer() {
        let (dir, mut solver) = stub("unknown", "echo unknown");
        let mut classes = singles((0..60).map(|i| i * 2));
        classes.push(Class {
            value: 99,
            bytes: (0..60).map(|i| i * 2 + 1).collect(),
        });
        for width in [16, 32, 64] {
            let groups = solve_round(width, &classes, &mut solver).unwrap();
            assert_covers(width, &classes, &groups);
        }
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn solve_003_direct_handles_any_single_bytes_up_to_its_limit() {
        let mut seed = 0x2545_F491_4F6C_DD1Du64;
        let mut next = || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed as u8
        };
        for width in [16usize, 32, 64] {
            let limit = width.trailing_zeros() as usize;
            for _ in 0..2_000 {
                let mut bytes = std::collections::BTreeSet::new();
                while bytes.len() < limit {
                    bytes.insert(next());
                }
                let classes = singles(bytes);
                let table = direct::construct(width, &classes).expect("within the limit");
                assert_covers(width, &classes, &[table]);
            }
            assert!(direct::construct(width, &singles(0..=limit as u8)).is_none());
        }
    }

    #[test]
    fn solve_003_direct_handles_everyday_sets() {
        for set in [
            &b",;"[..],
            b"\t\n\r ",
            b"\"'",
            b"()[]{}",
            b"0123456789abcdefABCDEF",
        ] {
            let class = Class {
                value: 7,
                bytes: std::collections::BTreeSet::from_iter(set.iter().copied())
                    .into_iter()
                    .collect(),
            };
            for width in [16, 32, 64] {
                let classes = std::slice::from_ref(&class);
                let table = direct::construct(width, classes).expect("few rectangles");
                assert_covers(width, classes, &[table]);
                assert_covers(width, classes, &direct::spread(width, &class));
            }
        }
    }

    /// With the real z3, when there is one.
    #[test]
    fn solve_004_large_sets_build_with_z3() {
        if z3::Z3::resolve().is_err() {
            eprintln!("skipped: no z3");
            return;
        }
        let mut solver = Solver::default();
        for width in [16, 32, 64] {
            for count in [5, 12, 24] {
                let classes = singles(b'!'..b'!' + count);
                let groups = solve_round(width, &classes, &mut solver).unwrap();
                assert_covers(width, &classes, &groups);
            }
            let sets = [
                Class {
                    value: 1,
                    bytes: b"\t\n\r ".to_vec(),
                },
                Class {
                    value: 2,
                    bytes: b":;{}".to_vec(),
                },
            ];
            let groups = solve_round(width, &sets, &mut solver).unwrap();
            assert_covers(width, &sets, &groups);
        }
    }
}
