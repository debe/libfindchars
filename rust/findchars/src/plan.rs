//! From targets to what the kernels execute.

use crate::error::BuildError;
use crate::filter::Filter;
use crate::solve::{Class, GroupTable, Solver, solve_round};
use crate::target::{Kind, Target};

/// A shuffle group, laid out for vectors of up to 64 bytes.
#[repr(C, align(64))]
pub(crate) struct Group {
    /// The 16-entry tables, repeated for each 128-bit part of a vector.
    pub lo: [u8; 64],
    pub hi: [u8; 64],
    /// Internal value to final value. For 32-byte vectors each 16-entry half
    /// is repeated for both 128-bit parts: `[0..16, 0..16, 16..32, 16..32]`.
    pub clean: [u8; 64],
}

impl Group {
    pub(crate) fn new(width: usize, table: &GroupTable) -> Self {
        let mut flat = [0u8; 64];
        for (class, &v) in table.classes.iter().zip(&table.internal) {
            flat[v as usize] = class.value;
        }
        Self {
            lo: std::array::from_fn(|i| table.lo[i % 16]),
            hi: std::array::from_fn(|i| table.hi[i % 16]),
            clean: std::array::from_fn(|i| match width {
                32 => flat[i / 32 * 16 + i % 16],
                _ => flat[i],
            }),
        }
    }
}

/// A multi-byte character: it matches where round `r` yields `values[r]` for
/// every `r < len`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct CharGate {
    pub len: usize,
    pub values: [u8; 4],
    pub stored: u8,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) struct RangeGate {
    pub from: u8,
    pub to: u8,
    pub stored: u8,
}

pub(crate) struct Plan {
    pub width: usize,
    /// Groups of each round. Round 0 always exists and may be empty; there are
    /// as many rounds as the longest character has bytes.
    pub rounds: Vec<Vec<Group>>,
    pub chars: Vec<CharGate>,
    pub ranges: Vec<RangeGate>,
    pub filter: Filter,
}

/// What must be solved, independent of the vector width ([ENGINE-010]).
#[derive(Debug)]
pub(crate) struct Needs {
    pub rounds: Vec<Vec<Class>>,
    pub chars: Vec<CharGate>,
    pub ranges: Vec<RangeGate>,
}

impl Needs {
    /// `targets` must be valid.
    ///
    /// A character's byte in round `r` gets the stored identity of the first
    /// character that has this byte there. Those are distinct for distinct
    /// bytes, and never the identity of a byte set.
    pub(crate) fn new(targets: &[Target]) -> Self {
        let mut needs = Self {
            rounds: vec![Vec::new()],
            chars: Vec::new(),
            ranges: Vec::new(),
        };
        for (index, target) in targets.iter().enumerate() {
            let stored = index as u8 + 1;
            match &target.kind {
                Kind::Bytes(bytes) => needs.rounds[0].push(Class {
                    value: stored,
                    bytes: bytes.clone(),
                }),
                Kind::Char(c) if c.is_ascii() => needs.rounds[0].push(Class {
                    value: stored,
                    bytes: vec![*c as u8],
                }),
                Kind::Char(c) => {
                    let mut buffer = [0; 4];
                    let bytes = c.encode_utf8(&mut buffer).as_bytes();
                    let mut values = [0; 4];
                    for (r, &b) in bytes.iter().enumerate() {
                        if needs.rounds.len() <= r {
                            needs.rounds.push(Vec::new());
                        }
                        let round = &mut needs.rounds[r];
                        values[r] = match round.iter().find(|class| class.bytes == [b]) {
                            Some(class) => class.value,
                            None => {
                                round.push(Class {
                                    value: stored,
                                    bytes: vec![b],
                                });
                                stored
                            }
                        };
                    }
                    needs.chars.push(CharGate {
                        len: bytes.len(),
                        values,
                        stored,
                    });
                }
                Kind::Range(from, to) => needs.ranges.push(RangeGate {
                    from: *from,
                    to: *to,
                    stored,
                }),
            }
        }
        needs
    }

    pub(crate) fn solve(
        &self,
        width: usize,
        solver: &mut Solver,
    ) -> Result<Vec<Vec<GroupTable>>, BuildError> {
        self.rounds
            .iter()
            .map(|classes| solve_round(width, classes, solver))
            .collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn target(kind: Kind) -> Target {
        Target {
            name: String::new(),
            kind,
        }
    }

    #[test]
    fn utf8_002_round_values_are_distinct() {
        let needs = Needs::new(&[
            target(Kind::Bytes(b"\t ".to_vec())),
            target(Kind::Char('é')), // C3 A9
            target(Kind::Char('Ʃ')), // C6 A9
            target(Kind::Char('ñ')), // C3 B1
            target(Kind::Char('™')), // E2 84 A2
            target(Kind::Range(b'0', b'9')),
        ]);
        assert_eq!(needs.rounds.len(), 3);
        for round in &needs.rounds {
            let mut values: Vec<u8> = round.iter().map(|c| c.value).collect();
            values.sort_unstable();
            values.dedup();
            assert_eq!(values.len(), round.len());
        }
        let gates: Vec<_> = needs
            .chars
            .iter()
            .map(|c| (c.len, c.values, c.stored))
            .collect();
        assert_eq!(
            gates,
            [
                (2, [2, 2, 0, 0], 2),
                (2, [3, 2, 0, 0], 3),
                (2, [2, 4, 0, 0], 4),
                (3, [5, 5, 5, 0], 5),
            ]
        );
    }
}
