//! Requirements CSV-001 to CSV-014.

use std::borrow::Cow;

use findchars_csv::{Backend, BuildError, Csv, CsvParser, Matches};
use rand::{RngExt, SeedableRng, rngs::StdRng};

fn text(csv: &Csv<'_>) -> Vec<Vec<String>> {
    csv.rows()
        .map(|row| row.iter().map(Cow::into_owned).collect())
        .collect()
}

fn parse(data: &str) -> Vec<Vec<String>> {
    text(&CsvParser::builder().build().unwrap().parse(data.as_bytes()))
}

#[test]
fn csv_001_rfc_4180() {
    assert_eq!(parse("a,b\r\n1,2\r\n"), [["a", "b"], ["1", "2"]]);
    assert_eq!(parse("\"a,b\",\"c\nd\"\n"), [["a,b", "c\nd"]]);
    assert_eq!(parse("\"say \"\"hi\"\"\",x"), [["say \"hi\"", "x"]]);
}

#[test]
fn csv_005_006_other_delimiter_and_quote() {
    let parser = CsvParser::builder().delimiter(b'\t').quote(b'\'').build();
    let csv = parser.unwrap();
    assert_eq!(text(&csv.parse(b"'it''s\t'\t\"x\"")), [["it's\t", "\"x\""]]);
}

#[test]
fn csv_005_conflicting_bytes_are_rejected() {
    let same = CsvParser::builder().delimiter(b'"').build();
    assert!(matches!(same, Err(BuildError::Overlap { .. })));
    let newline = CsvParser::builder().delimiter(b'\n').build();
    assert!(matches!(newline, Err(BuildError::Overlap { .. })));
    let high = CsvParser::builder().quote(0xAB).build();
    assert!(matches!(high, Err(BuildError::NonAsciiByte { .. })));
}

#[test]
fn csv_007_header() {
    let parser = CsvParser::builder().header(true).build().unwrap();
    let csv = parser.parse(b"name,\"a,ge\"\nAda,36\n");
    assert_eq!((csv.column("a,ge"), csv.column("x")), (Some(1), None));
    assert_eq!(text(&csv), [["Ada", "36"]]);
    let empty = parser.parse(b"");
    assert!(empty.header().is_none() && empty.is_empty());
    let only_header = parser.parse(b"name");
    assert!(only_header.header().is_some() && only_header.is_empty());
}

#[test]
fn csv_008_009_values_are_borrowed_unless_unescaping() {
    let data = b"plain,\"quoted\",\"dou\"\"ble\",\xFF";
    let csv = CsvParser::builder().build().unwrap().parse(data);
    let row = csv.row(0).unwrap();
    assert!(matches!(row.get(0), Some(Cow::Borrowed("plain"))));
    assert!(matches!(row.get(1), Some(Cow::Borrowed("quoted"))));
    assert!(matches!(row.get(2), Some(Cow::Owned(s)) if s == "dou\"ble"));
    assert_eq!(row.raw(2), Some(&b"\"dou\"\"ble\""[..]));
    assert_eq!(row.get(3).unwrap(), "\u{FFFD}");
    assert_eq!(row.bytes(3).unwrap(), &b"\xFF"[..]);
    assert_eq!(row.get(4), None);
}

#[test]
fn csv_010_013_edges() {
    let none: [[&str; 0]; 0] = [];
    assert_eq!(parse(""), none);
    assert_eq!(parse("\n"), [[""]]);
    assert_eq!(parse(","), [["", ""]]);
    assert_eq!(parse("a,,c"), [["a", "", "c"]]);
    assert_eq!(parse("a,b,\n"), [["a", "b", ""]]);
    assert_eq!(parse("a\n\nb"), [["a"], [""], ["b"]]);
    assert_eq!(parse("a\rb\r\nc\n"), [["a"], ["b"], ["c"]]);
    assert_eq!(parse("a\r\r\nb"), [["a"], [""], ["b"]]);
    assert_eq!(parse("\"open,\nx"), [["\"open,\nx"]]);
    assert_eq!(parse("\""), [["\""]]);
    assert_eq!(parse("\"\""), [[""]]);
}

#[test]
fn csv_012_field_across_many_chunks() {
    let long = "x,\n".repeat(5_000);
    assert_eq!(parse(&format!("\"{long}\",y")), [[long.as_str(), "y"]]);
}

/// A byte-at-a-time parser as the reference.
fn reference(data: &[u8]) -> Vec<Vec<&[u8]>> {
    let (mut rows, mut row, mut start, mut inside) = (vec![], vec![], 0, false);
    let mut i = 0;
    while i < data.len() {
        match data[i] {
            b'"' => inside = !inside,
            b',' if !inside => {
                row.push(&data[start..i]);
                start = i + 1;
            }
            b'\n' | b'\r' if !inside => {
                row.push(&data[start..i]);
                rows.push(std::mem::take(&mut row));
                if data[i] == b'\r' && data.get(i + 1) == Some(&b'\n') {
                    i += 1;
                }
                start = i + 1;
            }
            _ => {}
        }
        i += 1;
    }
    if start < data.len() || !row.is_empty() {
        row.push(&data[start..]);
        rows.push(row);
    }
    rows
}

#[test]
fn csv_002_003_random_input_equals_the_reference_on_every_backend() {
    let mut rng = StdRng::seed_from_u64(7);
    let mut matches = Matches::new();
    for backend in Backend::ALL.into_iter().filter(|b| b.is_supported()) {
        let parser = CsvParser::builder().backend(backend).build().unwrap();
        for turn in 0..20_000 {
            let alphabet: &[u8] = match turn % 3 {
                0 => b"\",\n\r",
                1 => b"a\",\n\rbcdefg",
                _ => b"abcdefghijklmnopqrstuvwxyz,\n\"\r0123456789",
            };
            let data: Vec<u8> = (0..rng.random_range(0..300))
                .map(|_| alphabet[rng.random_range(0..alphabet.len())])
                .collect();
            let csv = parser.parse_with(&data, &mut matches);
            let actual: Vec<Vec<&[u8]>> = csv
                .rows()
                .map(|row| (0..row.len()).map(|c| row.raw(c).unwrap()).collect())
                .collect();
            let shown = String::from_utf8_lossy(&data);
            assert_eq!(actual, reference(&data), "{backend:?} {shown:?}");
        }
    }
}
