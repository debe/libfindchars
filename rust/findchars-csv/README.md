# findchars-csv

Zero-copy CSV parser that finds separators and quotes with SIMD instructions
(AVX-512, AVX2, NEON). Built on [findchars](https://crates.io/crates/findchars).

```rust
use findchars_csv::CsvParser;

let parser = CsvParser::builder().header(true).build().unwrap();
let csv = parser.parse(b"name,quote\nAda,\"Hello, world\"\n");

let quote = csv.column("quote").unwrap();
for row in csv.rows() {
    assert_eq!(row.get(quote).unwrap(), "Hello, world");
}
```

- Follows RFC 4180: quoted separators and line breaks, doubled quotes, LF or CRLF.
- Delimiter and quote are configurable: `.delimiter(b'\t').quote(b'\'')`.
- Values are borrowed from the input; only fields with doubled quotes are copied.
- The input must be in memory. Memory-map large files.
- Needs no solver and has no other dependencies.

[Documentation](https://docs.rs/findchars-csv) ·
[Website](https://debe.github.io/libfindchars/) · Apache-2.0
