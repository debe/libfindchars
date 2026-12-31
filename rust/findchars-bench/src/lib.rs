//! Inputs for the benchmarks. `BenchData.java` generates the same bytes.

pub const SIZE: usize = 10 * 1024 * 1024;
/// Punctuation that serves as ASCII targets.
pub const PUNCTUATION: &[u8] = b",.;:!?@#$%^&*()-+=[]{}|~";
pub const CHARACTERS: [char; 3] = ['é', '™', '€'];

/// SplitMix64.
struct Random(u64);

impl Random {
    fn below(&mut self, n: usize) -> usize {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let z = (self.0 ^ (self.0 >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        let z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        ((z ^ (z >> 31)) >> 33) as usize % n
    }
}

/// Printable ASCII, of which `percent` are one of `targets`.
pub fn ascii(size: usize, targets: &[u8], percent: usize) -> Vec<u8> {
    let filler: Vec<u8> = (0x20..0x7F).filter(|b| !targets.contains(b)).collect();
    let mut random = Random(42);
    (0..size)
        .map(|_| {
            let from = if random.below(100) < percent {
                targets
            } else {
                &filler
            };
            from[random.below(from.len())]
        })
        .collect()
}

/// Letters, with one of `CHARACTERS` in `percent` of the places.
pub fn unicode(size: usize, percent: usize) -> Vec<u8> {
    let mut random = Random(42);
    let mut text = String::with_capacity(size + 4);
    while text.len() < size {
        if random.below(100) < percent {
            text.push(CHARACTERS[random.below(3)]);
        } else {
            text.push((b'a' + random.below(26) as u8) as char);
        }
    }
    text.into_bytes()
}

/// CSV with a header. `quoted` percent of the fields are in quotes and hold
/// commas and doubled quotes. Fields have `length` bytes on average.
pub fn csv(size: usize, columns: usize, quoted: usize, length: usize) -> Vec<u8> {
    let mut random = Random(42);
    let header: Vec<String> = (0..columns).map(|c| format!("c{c}")).collect();
    let mut data = header.join(",").into_bytes();
    data.push(b'\n');
    while data.len() < size {
        for column in 0..columns {
            if column > 0 {
                data.push(b',');
            }
            let quotes = random.below(100) < quoted;
            if quotes {
                data.push(b'"');
            }
            for _ in 0..length / 2 + random.below(length + 1) {
                match if quotes { random.below(40) } else { 40 } {
                    0 => data.extend(b"\"\""),
                    1 | 2 => data.push(b','),
                    _ => data.push(b'a' + random.below(26) as u8),
                }
            }
            if quotes {
                data.push(b'"');
            }
        }
        data.push(b'\n');
    }
    data
}

#[cfg(test)]
mod tests {
    /// `BenchDataTest.java` expects the same sums.
    #[test]
    fn inputs_are_the_same_as_in_java() {
        let sum = |data: Vec<u8>| {
            data.iter()
                .fold(0u32, |sum, b| sum.wrapping_mul(31).wrapping_add(*b as u32))
        };
        assert_eq!(
            [
                sum(super::ascii(10_000, b",.;:", 15)),
                sum(super::unicode(10_000, 2)),
                sum(super::csv(10_000, 10, 50, 16)),
            ],
            [3_568_997_106, 3_186_113_010, 3_777_615_011]
        );
    }
}
