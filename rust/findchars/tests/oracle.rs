//! ENGINE-001: every backend finds what a naive search finds.

use findchars::{Backend, BuildError, ChunkFilter, Engine, EngineBuilder, FilterState, Matches};
use rand::{RngExt, SeedableRng, rngs::StdRng};

#[derive(Debug, Clone)]
enum Kind {
    Bytes(Vec<u8>),
    Char(char),
    Range(u8, u8),
}

fn builder(kinds: &[Kind]) -> EngineBuilder {
    kinds
        .iter()
        .enumerate()
        .fold(Engine::builder(), |b, (i, kind)| {
            let name = format!("t{i}");
            match kind {
                Kind::Bytes(bytes) => b.bytes(&name, bytes),
                Kind::Char(c) => b.char(&name, *c),
                Kind::Range(from, to) => b.range(&name, *from..=*to),
            }
        })
}

fn naive(kinds: &[Kind], data: &[u8]) -> Vec<(usize, usize)> {
    let matches = |kind: &Kind, at: usize| match kind {
        Kind::Bytes(bytes) => bytes.contains(&data[at]),
        Kind::Char(c) => data[at..].starts_with(c.to_string().as_bytes()),
        Kind::Range(from, to) => (*from..=*to).contains(&data[at]),
    };
    (0..data.len())
        .filter_map(|at| Some((at, kinds.iter().position(|k| matches(k, at))?)))
        .collect()
}

fn found(engine: &Engine, data: &[u8], matches: &mut Matches) -> Vec<(usize, usize)> {
    let found = engine.find(data, matches);
    assert_eq!(found.len(), found.iter().len());
    found
        .iter()
        .map(|m| (m.position, m.target.index()))
        .collect()
}

fn backends() -> impl Iterator<Item = Backend> {
    Backend::ALL.into_iter().filter(|b| b.is_supported())
}

/// Checks random and hostile inputs of every length around the chunk sizes.
fn check(kinds: &[Kind], rng: &mut StdRng) -> bool {
    // Bytes that are likely to match, or to almost match.
    let mut likely = vec![0x00, 0x7F, 0x80, 0xFF];
    for kind in kinds {
        match kind {
            Kind::Bytes(bytes) => likely.extend(bytes),
            Kind::Char(c) => likely.extend(c.to_string().bytes()),
            Kind::Range(from, to) => {
                likely.extend([from.wrapping_sub(1), *from, *to, to.wrapping_add(1)]);
            }
        }
    }
    let mut matches = Matches::new();
    for backend in backends() {
        let engine = match builder(kinds).backend(backend).build() {
            Ok(engine) => engine,
            Err(BuildError::SolverUnavailable { .. }) => return false,
            Err(e) => panic!("{kinds:?}: {e}"),
        };
        for len in (0..200).chain([255, 256, 257, 1000]) {
            // `len` bytes of input, followed by bytes that must not matter.
            let mut buffer: Vec<u8> = (0..len + 8)
                .map(|_| match rng.random_range(0..3) {
                    0 => rng.random(),
                    _ => likely[rng.random_range(0..likely.len())],
                })
                .collect();
            // Complete characters, at any alignment, across chunks and across
            // the end of the input.
            let mut place = |at: usize| {
                if let Kind::Char(c) = &kinds[rng.random_range(0..kinds.len())] {
                    let c = c.to_string();
                    buffer[at..at + c.len()].copy_from_slice(c.as_bytes());
                }
            };
            (0..len).step_by(8).for_each(&mut place);
            place(len.saturating_sub(1));
            let data = &buffer[..len];
            let actual = found(&engine, data, &mut matches);
            assert_eq!(
                actual,
                naive(kinds, data),
                "{backend:?} {kinds:?} {data:02X?}"
            );
        }
    }
    true
}

/// Cases whose results Lean computed from the definition it proves the scan
/// loop against. `lake exe corpus` in `lean/` writes the file.
#[test]
fn engine_001_reproduces_the_lean_corpus() {
    let root = env!("CARGO_MANIFEST_DIR");
    if std::path::Path::new(root)
        .join(".cargo_vcs_info.json")
        .exists()
    {
        return; // the published crate does not contain the shared files
    }
    let text = std::fs::read_to_string(format!("{root}/../../spec/corpus/scan.txt")).unwrap();
    let unhex = |text: &str| -> Vec<u8> {
        let digits = text.as_bytes().chunks(2);
        digits
            .map(|d| u8::from_str_radix(std::str::from_utf8(d).unwrap(), 16).unwrap())
            .collect()
    };
    let mut matches = Matches::new();
    for case in text.split("\ncase ").skip(1) {
        let mut lines = case.lines();
        let quote = lines.next().unwrap();
        let mut kinds = Vec::new();
        let mut inputs = Vec::new();
        for line in lines {
            let (key, rest) = line.split_once(' ').unwrap();
            match key {
                "bytes" => kinds.push(Kind::Bytes(unhex(rest))),
                "char" => kinds.push(Kind::Char(char::from_u32(rest.parse().unwrap()).unwrap())),
                "range" => {
                    let bounds = unhex(&rest.replace(' ', ""));
                    kinds.push(Kind::Range(bounds[0], bounds[1]));
                }
                _ => {
                    let (data, expected) = rest.split_once('=').unwrap();
                    let expected = expected.split_whitespace().map(|m| {
                        let (at, target) = m.split_once(':').unwrap();
                        (at.parse().unwrap(), target.parse().unwrap())
                    });
                    inputs.push((
                        unhex(data.trim()),
                        expected.collect::<Vec<(usize, usize)>>(),
                    ));
                }
            }
        }
        assert!(!inputs.is_empty());
        for backend in backends() {
            let mut builder = builder(&kinds).backend(backend);
            if quote != "-" {
                builder = builder.suppress_quoted(&format!("t{quote}"));
            }
            let engine = match builder.build() {
                Ok(engine) => engine,
                Err(BuildError::SolverUnavailable { .. }) => continue,
                Err(e) => panic!("{kinds:?}: {e}"),
            };
            for (data, expected) in &inputs {
                let actual = found(&engine, data, &mut matches);
                assert_eq!(&actual, expected, "{backend:?} {kinds:?} {data:02X?}");
            }
        }
    }
}

#[test]
fn chosen_configurations() {
    use Kind::*;
    let mut rng = StdRng::seed_from_u64(1);
    let small: &[&[Kind]] = &[
        &[Bytes(b",".to_vec())],
        &[Bytes(vec![0])],
        &[Range(0, 0xFF)],
        &[Range(0, 0)],
        &[Range(0x70, 0x90)],
        &[Range(0x80, 0xBF), Char('é')],
        // Same length and same last byte.
        &[Char('é'), Char('Ʃ')],
        // Shared lead and shared continuation bytes, all lengths.
        &[Char('é'), Char('ñ'), Char('™'), Char('😀')],
        &[Char('€'), Bytes(b"\"".to_vec()), Range(b'0', b'9')],
        // The byte repeats within the character.
        &[Char('\u{10410}')],
    ];
    for kinds in small {
        assert!(check(kinds, &mut rng), "must build without z3: {kinds:?}");
    }
    check(
        &[Bytes(b" \t\r\n".to_vec()), Bytes(b":;{}[]".to_vec())],
        &mut rng,
    );
    check(
        &"!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
            .chars()
            .map(Char)
            .collect::<Vec<_>>(),
        &mut rng,
    );
}

#[test]
fn random_configurations() {
    let mut rng = StdRng::seed_from_u64(2);
    let mut built = 0;
    for _ in 0..150 {
        let mut free: Vec<u8> = (0..=127).collect();
        let mut kinds = Vec::new();
        for _ in 0..rng.random_range(1..7) {
            match rng.random_range(0..4) {
                0 | 1 if !free.is_empty() => {
                    let n = rng.random_range(1..4usize).min(free.len());
                    let set = (0..n).map(|_| free.swap_remove(rng.random_range(0..free.len())));
                    kinds.push(Kind::Bytes(set.collect()));
                }
                0..=2 => {
                    let c = char::from_u32(rng.random_range(0x80..0x3000)).unwrap();
                    if !kinds.iter().any(|k| matches!(k, Kind::Char(d) if *d == c)) {
                        kinds.push(Kind::Char(c));
                    }
                }
                _ => {
                    let from = rng.random_range(0..0xC0u8);
                    let to = rng.random_range(from..0xC0);
                    let overlaps = (from..=to.min(0x7F)).any(|b| !free.contains(&b))
                        || kinds
                            .iter()
                            .any(|k| matches!(k, Kind::Range(f, t) if from <= *t && *f <= to));
                    if !overlaps {
                        free.retain(|b| !(from..=to).contains(b));
                        kinds.push(Kind::Range(from, to));
                    }
                }
            }
        }
        built += (!kinds.is_empty() && check(&kinds, &mut rng)) as u32;
    }
    assert!(built > 0);
}

#[test]
fn engine_010_storage_grows_and_is_replaced() {
    let engine = Engine::builder().range("all", 0..=255).build().unwrap();
    let mut matches = Matches::new();
    let data = vec![b'x'; 100_000];
    assert!(
        engine
            .find(&data, &mut matches)
            .positions()
            .iter()
            .copied()
            .eq(0..100_000)
    );
    assert_eq!(engine.find(b"ab", &mut matches).positions(), [0, 1]);
    assert!(engine.find(b"", &mut matches).is_empty());
}

#[test]
fn vpa_quotes_equal_a_sequential_scan() {
    let mut rng = StdRng::seed_from_u64(3);
    let mut matches = Matches::new();
    for backend in backends() {
        let engine = Engine::builder()
            .bytes("comma", b",")
            .bytes("quote", b"\"")
            .suppress_quoted("quote")
            .backend(backend)
            .build()
            .unwrap();
        for turn in 0..5_000 {
            let quotes = [2, 10, 100][turn % 3];
            let data: Vec<u8> = (0..rng.random_range(0..300))
                .map(|_| match rng.random_range(0..quotes) {
                    0 => b'"',
                    1 => b',',
                    _ => b'x',
                })
                .collect();
            let mut inside = false;
            let expected: Vec<(usize, usize)> = (0..data.len())
                .filter_map(|i| match data[i] {
                    b'"' => {
                        inside = !inside;
                        Some((i, 1))
                    }
                    b',' if !inside => Some((i, 0)),
                    _ => None,
                })
                .collect();
            assert_eq!(found(&engine, &data, &mut matches), expected, "{backend:?}");
        }
    }
}

/// Keeps every second match, counting across chunks.
struct EverySecond;

impl ChunkFilter for EverySecond {
    fn apply(&self, lanes: &mut [u8], state: &mut FilterState) {
        for lane in lanes.iter_mut().filter(|lane| **lane != 0) {
            state[7] += 1;
            if state[7] % 2 == 0 {
                *lane = 0;
            }
        }
    }
}

#[test]
fn vpa_custom_filter_state_spans_chunks_but_not_scans() {
    let mut matches = Matches::new();
    for backend in backends() {
        // NUL is a target: padding must never reach the filter.
        let engine = Engine::builder()
            .range("low", 0..=b'z')
            .filter(EverySecond)
            .backend(backend)
            .build()
            .unwrap();
        for len in 0..200 {
            let expected: Vec<usize> = (0..len).step_by(2).collect();
            let data = vec![b'a'; len];
            assert_eq!(
                engine.find(&data, &mut matches).positions(),
                expected,
                "{backend:?} {len}"
            );
        }
    }
}

/// ENGINE-018. Maps 5 GiB, so it only runs on request.
#[test]
#[ignore = "needs 5 GiB of memory"]
fn offsets_beyond_4_gib() {
    let at = (4usize << 30) + 5;
    let mut data = vec![b'x'; at + 100];
    data[at] = b',';
    let mut matches = Matches::new();
    for backend in backends() {
        let engine = Engine::builder()
            .bytes("comma", b",")
            .backend(backend)
            .build()
            .unwrap();
        assert_eq!(engine.find(&data, &mut matches).positions(), [at]);
    }
}
