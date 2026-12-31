//! Throughput of a scan. `ScanBenchmark.java` runs the same configurations.
//!
//! `set-8-15`: one target of 8 bytes, 15 % of the input match. `each`: every
//! byte is a target of its own. `char`: characters. `range`: the digits.

use criterion::{BenchmarkId, Criterion, Throughput, criterion_group, criterion_main};
use findchars::{Engine, Matches};
use findchars_bench::{CHARACTERS, PUNCTUATION, SIZE, ascii, unicode};
use std::hint::black_box;

const CONFIGS: [(&str, usize, usize); 14] = [
    ("set", 2, 15),
    ("set", 4, 15),
    ("set", 8, 15),
    ("set", 12, 15),
    ("set", 8, 5),
    ("set", 8, 30),
    ("set", 8, 50),
    ("each", 4, 15),
    ("each", 8, 15),
    ("each", 16, 15),
    ("char", 1, 2),
    ("char", 2, 2),
    ("char", 3, 2),
    ("range", 10, 15),
];

fn scan(c: &mut Criterion) {
    let mut group = c.benchmark_group("scan");
    let regex = regex::bytes::Regex::new(r"[,.;:!?@#]").unwrap();
    for (kind, count, percent) in CONFIGS {
        let id = format!("{kind}-{count}-{percent}");
        let targets = &PUNCTUATION[..count];
        let (builder, data) = match kind {
            "set" => (
                Engine::builder().bytes("set", targets),
                ascii(SIZE, targets, percent),
            ),
            "each" => (
                targets.iter().fold(Engine::builder(), |b, t| {
                    b.bytes(&(*t as char).to_string(), [*t])
                }),
                ascii(SIZE, targets, percent),
            ),
            "char" => (
                CHARACTERS[..count]
                    .iter()
                    .fold(Engine::builder(), |b, c| b.char(&c.to_string(), *c)),
                unicode(SIZE, percent),
            ),
            _ => (
                Engine::builder().range("digit", b'0'..=b'9'),
                ascii(SIZE, b"0123456789", percent),
            ),
        };
        let engine = builder.build().unwrap();
        let mut matches = Matches::with_capacity(SIZE);
        group.throughput(Throughput::Bytes(data.len() as u64));
        group.bench_function(BenchmarkId::new("findchars", &id), |b| {
            b.iter(|| black_box(engine.find(black_box(&data), &mut matches).len()))
        });
        if id == "set-8-15" {
            group.bench_function(BenchmarkId::new("regex", &id), |b| {
                b.iter(|| black_box(regex.find_iter(black_box(&data)).count()))
            });
        }
    }
}

criterion_group!(benches, scan);
criterion_main!(benches);
