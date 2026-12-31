//! Direct construction ([SOLVE-003]): one bit per rectangle, no search.
//!
//! Picture all 256 bytes as a grid of low by high nibbles. One bit in both
//! tables selects a rectangle of that grid: the columns whose `lo` entry has
//! the bit, crossed with the rows whose `hi` entry has it. A class that is not
//! a rectangle is divided into several, which share its final value.

use super::{Class, GroupTable};

/// Divides a class into disjoint rectangles: high nibbles that occur with the
/// same low nibbles stay together.
fn rectangles(class: &Class) -> Vec<Class> {
    let mut parts: Vec<(Vec<u8>, Class)> = Vec::new();
    for row in class.bytes.chunk_by(|a, b| a >> 4 == b >> 4) {
        let columns: Vec<u8> = row.iter().map(|b| b & 0x0F).collect();
        match parts.iter_mut().find(|(c, _)| *c == columns) {
            Some((_, part)) => part.bytes.extend(row),
            None => {
                let part = Class {
                    value: class.value,
                    bytes: row.to_vec(),
                };
                parts.push((columns, part));
            }
        }
    }
    parts.into_iter().map(|(_, part)| part).collect()
}

/// `parts` must be disjoint rectangles, at most log2(`width`) of them.
fn table(width: usize, parts: &[Class]) -> GroupTable {
    let mut table = GroupTable {
        lo: [0; 16],
        hi: [0; 16],
        classes: parts.to_vec(),
        internal: (0..parts.len()).map(|k| 1 << k).collect(),
    };
    for (part, &bit) in parts.iter().zip(&table.internal) {
        for &b in &part.bytes {
            table.lo[(b & 0x0F) as usize] |= bit;
            table.hi[(b >> 4) as usize] |= bit;
        }
    }
    // `lean/` proves that this cannot fail; every table is checked regardless.
    if let Err(why) = table.check(width) {
        unreachable!("direct construction made a wrong table: {why}");
    }
    table
}

fn bits(width: usize) -> usize {
    width.trailing_zeros() as usize
}

/// `None` when the classes have more rectangles than a value has bits.
pub(super) fn construct(width: usize, classes: &[Class]) -> Option<GroupTable> {
    let parts: Vec<Class> = classes.iter().flat_map(rectangles).collect();
    (parts.len() <= bits(width)).then(|| table(width, &parts))
}

/// One class in as many groups as it needs. Always works.
pub(super) fn spread(width: usize, class: &Class) -> Vec<GroupTable> {
    rectangles(class)
        .chunks(bits(width))
        .map(|parts| table(width, parts))
        .collect()
}
