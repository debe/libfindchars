//! Throughput of parsing CSV and looking at every field. `CsvBenchmark.java`
//! runs the same configurations: columns, percent quoted, average field length.

use criterion::{BenchmarkId, Criterion, Throughput, criterion_group, criterion_main};
use findchars::Matches;
use findchars_bench::SIZE;
use findchars_csv::CsvParser;
use std::hint::black_box;

const CONFIGS: [(usize, usize, usize); 6] = [
    (10, 5, 16),
    (50, 5, 16),
    (10, 0, 16),
    (10, 50, 16),
    (10, 5, 4),
    (10, 5, 64),
];

fn csv(c: &mut Criterion) {
    let mut group = c.benchmark_group("csv");
    let parser = CsvParser::builder().header(true).build().unwrap();
    for (columns, quoted, length) in CONFIGS {
        let id = format!("{columns}-{quoted}-{length}");
        let data = findchars_bench::csv(SIZE, columns, quoted, length);
        let mut matches = Matches::with_capacity(SIZE);
        group.throughput(Throughput::Bytes(data.len() as u64));
        group.bench_function(BenchmarkId::new("findchars", &id), |b| {
            b.iter(|| {
                let csv = parser.parse_with(black_box(&data), &mut matches);
                let mut bytes = 0;
                for row in csv.rows() {
                    for column in 0..row.len() {
                        bytes += row.raw(column).unwrap().len();
                    }
                }
                black_box(bytes)
            })
        });
        if id == "10-5-16" {
            group.bench_function(BenchmarkId::new("csv-crate", &id), |b| {
                b.iter(|| {
                    let mut reader = csv::Reader::from_reader(black_box(&data[..]));
                    let mut row = csv::ByteRecord::new();
                    let mut bytes = 0;
                    while reader.read_byte_record(&mut row).unwrap() {
                        bytes += row.iter().map(<[u8]>::len).sum::<usize>();
                    }
                    black_box(bytes)
                })
            });
        }
    }
}

criterion_group!(benches, csv);
criterion_main!(benches);
