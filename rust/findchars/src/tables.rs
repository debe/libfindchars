//! Saved shuffle tables ([SOLVE-008]).

use std::fmt::Write;
use std::str::FromStr;

use crate::error::BuildError;
use crate::plan::Needs;
use crate::solve::{Class, GroupTable, Solver};

const HEADER: &str = "findchars-tables 1";
pub(crate) const WIDTHS: [usize; 3] = [16, 32, 64];

/// Solved shuffle tables for all vector widths, to build without z3.
///
/// Solve once where z3 is installed and commit the text. Building from it needs
/// no solver, and works on any CPU and in the Java version of this library.
/// The tables belong to one configuration; regenerate them when targets change.
///
/// ```no_run
/// use findchars::{Engine, EngineBuilder, Tables};
///
/// fn config() -> EngineBuilder {
///     Engine::builder()
///         .bytes("space", b" \t\r\n")
///         .bytes("punct", b":;{}[]")
/// }
///
/// // On a machine with z3, for example in an ignored test:
/// let text = config().solve_tables().unwrap().to_string();
/// std::fs::write("src/tokens.tables", text).unwrap();
///
/// // In production:
/// # let saved = "";
/// // let saved = include_str!("tokens.tables");
/// let tables: Tables = saved.parse().unwrap();
/// let engine = config().tables(tables).build().unwrap();
/// ```
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tables {
    /// `solved[w][r]` holds the groups of round `r` for `WIDTHS[w]`.
    solved: Vec<Vec<Vec<GroupTable>>>,
}

impl Tables {
    pub(crate) fn solve(needs: &Needs) -> Result<Self, BuildError> {
        let mut solver = Solver::default();
        let solved = WIDTHS
            .iter()
            .map(|&width| needs.solve(width, &mut solver))
            .collect::<Result<_, _>>()?;
        Ok(Self { solved })
    }

    /// The groups for one width, after checking that they fit `needs`.
    pub(crate) fn select(
        &self,
        width: usize,
        needs: &Needs,
    ) -> Result<&[Vec<GroupTable>], BuildError> {
        let index = WIDTHS
            .iter()
            .position(|&w| w == width)
            .expect("a backend width");
        let rounds = &self.solved[index];
        let stale = |reason: String| Err(BuildError::InvalidTables { reason });
        if rounds.len() != needs.rounds.len() {
            return stale("the longest character has a different length".into());
        }
        for (r, (groups, classes)) in rounds.iter().zip(&needs.rounds).enumerate() {
            // The value each byte must produce in this round, and does produce.
            let mut wanted = [0u8; 256];
            for class in classes {
                for &b in &class.bytes {
                    wanted[b as usize] = class.value;
                }
            }
            let mut actual = [0u8; 256];
            for group in groups {
                if let Err(why) = group.check(width) {
                    return stale(format!("width {width}, round {r}: {why}"));
                }
                for class in &group.classes {
                    for &b in &class.bytes {
                        if std::mem::replace(&mut actual[b as usize], class.value) != 0 {
                            return stale(format!("byte 0x{b:02X} occurs twice in round {r}"));
                        }
                    }
                }
            }
            if let Some(b) = (0..256).find(|&b| wanted[b] != actual[b]) {
                return stale(format!("byte 0x{b:02X} has another target in round {r}"));
            }
        }
        Ok(rounds)
    }
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().fold(String::new(), |mut s, b| {
        write!(s, "{b:02x}").expect("writing to a String");
        s
    })
}

fn unhex(text: &str) -> Option<Vec<u8>> {
    if !text.is_ascii() || text.len() % 2 != 0 {
        return None;
    }
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).ok())
        .collect()
}

/// One `group WIDTH ROUND LO HI VALUE:INTERNAL:BYTES …` line per group.
impl std::fmt::Display for Tables {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        writeln!(f, "{HEADER}")?;
        writeln!(f, "rounds {}", self.solved[0].len())?;
        for (&width, rounds) in WIDTHS.iter().zip(&self.solved) {
            for (r, groups) in rounds.iter().enumerate() {
                for g in groups {
                    write!(f, "group {width} {r} {} {}", hex(&g.lo), hex(&g.hi))?;
                    for (class, v) in g.classes.iter().zip(&g.internal) {
                        write!(f, " {}:{v}:{}", class.value, hex(&class.bytes))?;
                    }
                    writeln!(f)?;
                }
            }
        }
        Ok(())
    }
}

impl FromStr for Tables {
    type Err = BuildError;

    fn from_str(text: &str) -> Result<Self, BuildError> {
        let mut lines = text.lines().map(str::trim).filter(|l| !l.is_empty());
        let bad = |reason: String| BuildError::InvalidTables { reason };
        if lines.next() != Some(HEADER) {
            return Err(bad(format!("the first line is not '{HEADER}'")));
        }
        let rounds = lines
            .next()
            .and_then(|l| l.strip_prefix("rounds "))
            .and_then(|n| n.parse::<usize>().ok())
            .filter(|n| (1..=4).contains(n))
            .ok_or_else(|| bad("the second line is not 'rounds N'".into()))?;
        let mut solved = vec![vec![Vec::new(); rounds]; WIDTHS.len()];
        for line in lines {
            let (w, r, group) =
                parse_group(line).ok_or_else(|| bad(format!("this line is damaged: {line}")))?;
            solved[w]
                .get_mut(r)
                .ok_or_else(|| bad(format!("round {r} does not exist")))?
                .push(group);
        }
        Ok(Self { solved })
    }
}

fn parse_group(line: &str) -> Option<(usize, usize, GroupTable)> {
    let mut fields = line.strip_prefix("group ")?.split(' ');
    let width: usize = fields.next()?.parse().ok()?;
    let w = WIDTHS.iter().position(|&x| x == width)?;
    let r = fields.next()?.parse().ok()?;
    let lo = unhex(fields.next()?)?.try_into().ok()?;
    let hi = unhex(fields.next()?)?.try_into().ok()?;
    let mut classes = Vec::new();
    let mut internal = Vec::new();
    for field in fields {
        let mut parts = field.split(':');
        let value = parts.next()?.parse().ok().filter(|&v| v != 0)?;
        internal.push(parts.next()?.parse().ok()?);
        let bytes = unhex(parts.next()?).filter(|b| !b.is_empty())?;
        classes.push(Class { value, bytes });
        if parts.next().is_some() {
            return None;
        }
    }
    let table = GroupTable {
        lo,
        hi,
        classes,
        internal,
    };
    Some((w, r, table))
}
