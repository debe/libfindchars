//! Zero-copy CSV parser that finds separators and quotes with SIMD.
//!
//! ```
//! use findchars_csv::CsvParser;
//!
//! # fn main() -> Result<(), findchars_csv::BuildError> {
//! let parser = CsvParser::builder().header(true).build()?;
//! let csv = parser.parse(b"name,quote\nAda,\"Hello, world\"\n");
//!
//! let quote = csv.column("quote").unwrap();
//! for row in csv.rows() {
//!     assert_eq!(row.get(quote).unwrap(), "Hello, world");
//! }
//! # Ok(())
//! # }
//! ```
//!
//! # Rules
//!
//! - Follows RFC 4180. Rows end with LF, CRLF or CR; the last one may lack it.
//! - Rows may have different lengths. An empty line is a row with one empty
//!   field.
//! - A quote anywhere toggles quoting, so put quotes only around whole fields
//!   and double them inside. There is no backslash escape.
//! - Parsing never fails. A quote that is never closed makes the rest of the
//!   input one field.
//! - The whole input must be in memory; memory-map large files.
//! - Never needs z3.

#![warn(missing_docs)]
#![forbid(unsafe_code)]

use std::borrow::Cow;

use findchars::Engine;
pub use findchars::{Backend, BuildError, Matches};

// Stored identities, in the order in which `build` declares the targets.
const QUOTE: u8 = 1;
const DELIMITER: u8 = 2;
const LF: u8 = 3;
const CR: u8 = 4;

/// A configured parser. Build it once; share it between threads.
#[derive(Debug, Clone)]
pub struct CsvParser {
    engine: Engine,
    quote: u8,
    header: bool,
}

/// Configures a [`CsvParser`].
#[derive(Debug, Clone)]
#[must_use = "call build() to get a parser"]
pub struct CsvParserBuilder {
    delimiter: u8,
    quote: u8,
    header: bool,
    backend: Option<Backend>,
}

impl CsvParserBuilder {
    /// The ASCII byte between fields. Default: `,`.
    pub fn delimiter(mut self, delimiter: u8) -> Self {
        self.delimiter = delimiter;
        self
    }

    /// The ASCII byte around quoted fields. Default: `"`.
    pub fn quote(mut self, quote: u8) -> Self {
        self.quote = quote;
        self
    }

    /// Whether the first row holds column names. Default: `false`.
    #[doc(alias = "has_header")]
    pub fn header(mut self, header: bool) -> Self {
        self.header = header;
        self
    }

    /// Forces a backend, mainly for tests. The default is the fastest one.
    pub fn backend(mut self, backend: Backend) -> Self {
        self.backend = Some(backend);
        self
    }

    /// Builds the parser.
    ///
    /// # Errors
    /// [`BuildError::Overlap`] if delimiter, quote, CR and LF are not all
    /// different; [`BuildError::NonAsciiByte`] if one is not ASCII.
    pub fn build(self) -> Result<CsvParser, BuildError> {
        let mut engine = Engine::builder()
            .bytes("quote", [self.quote])
            .bytes("delimiter", [self.delimiter])
            .bytes("lf", b"\n")
            .bytes("cr", b"\r")
            .suppress_quoted("quote");
        if let Some(backend) = self.backend {
            engine = engine.backend(backend);
        }
        Ok(CsvParser {
            engine: engine.build()?,
            quote: self.quote,
            header: self.header,
        })
    }
}

impl CsvParser {
    /// Starts a configuration: comma, double quote, no header.
    pub fn builder() -> CsvParserBuilder {
        CsvParserBuilder {
            delimiter: b',',
            quote: b'"',
            header: false,
            backend: None,
        }
    }

    /// Splits `data` into rows and fields.
    pub fn parse<'d>(&self, data: &'d [u8]) -> Csv<'d> {
        self.parse_with(data, &mut Matches::with_capacity(data.len() / 8))
    }

    /// Like [`parse`](Self::parse), with reusable working memory. Use this to
    /// parse many inputs.
    pub fn parse_with<'d>(&self, data: &'d [u8], matches: &mut Matches) -> Csv<'d> {
        self.engine.find(data, matches);
        let (positions, lanes) = (matches.positions(), matches.lanes());

        let mut starts = Vec::with_capacity(positions.len() + 2);
        let mut rows = vec![0];
        let mut start = 0;
        for (i, (&position, &lane)) in positions.iter().zip(lanes).enumerate() {
            match lane {
                QUOTE => continue,
                // The LF of a CRLF ends the row.
                CR if lanes.get(i + 1) == Some(&LF) && positions[i + 1] == position + 1 => continue,
                _ => {}
            }
            starts.push(start);
            start = position + 1;
            if lane != DELIMITER {
                debug_assert!(lane == LF || lane == CR);
                rows.push(starts.len());
            }
        }
        // A last row without line ending. It exists if it has any byte, or if a
        // delimiter announced another field.
        if start < data.len() || starts.len() > rows[rows.len() - 1] {
            starts.push(start);
            rows.push(starts.len());
            start = data.len() + 1;
        }
        starts.push(start);

        Csv {
            data,
            starts,
            first_row: (self.header && rows.len() > 1) as usize,
            rows,
            quote: self.quote,
        }
    }
}

/// A parsed input. Holds offsets into the borrowed data, not copies.
#[derive(Clone)]
#[doc(alias = "CsvResult")]
pub struct Csv<'d> {
    data: &'d [u8],
    /// Start of every field, then one more entry. A field ends one byte before
    /// the next start, where its separator is.
    starts: Vec<usize>,
    /// Index into `starts` of every row's first field, then one more entry.
    rows: Vec<usize>,
    /// 1 if row 0 is the header.
    first_row: usize,
    quote: u8,
}

impl<'d> Csv<'d> {
    /// Number of data rows. The header does not count.
    #[doc(alias = "row_count")]
    pub fn len(&self) -> usize {
        self.rows.len() - 1 - self.first_row
    }

    /// Whether there are no data rows.
    pub fn is_empty(&self) -> bool {
        self.len() == 0
    }

    /// The data row at `index`, or `None` past the end.
    pub fn row(&self, index: usize) -> Option<Row<'_, 'd>> {
        (index < self.len()).then(|| self.any_row(index + self.first_row))
    }

    /// Iterates over the data rows.
    pub fn rows(&self) -> impl DoubleEndedIterator<Item = Row<'_, 'd>> + ExactSizeIterator {
        (self.first_row..self.rows.len() - 1).map(|r| self.any_row(r))
    }

    /// The header row, if configured and present.
    #[doc(alias = "headers")]
    pub fn header(&self) -> Option<Row<'_, 'd>> {
        (self.first_row == 1).then(|| self.any_row(0))
    }

    /// The index of the first column with this name in the header.
    pub fn column(&self, name: &str) -> Option<usize> {
        self.header()?.iter().position(|field| field == name)
    }

    fn any_row(&self, r: usize) -> Row<'_, 'd> {
        Row {
            csv: self,
            first: self.rows[r],
            len: self.rows[r + 1] - self.rows[r],
        }
    }

    fn raw(&self, field: usize, last_in_row: bool) -> &'d [u8] {
        let start = self.starts[field];
        let mut end = self.starts[field + 1] - 1;
        // CR before LF belongs to the line ending.
        if last_in_row
            && end > start
            && self.data.get(end) == Some(&b'\n')
            && self.data[end - 1] == b'\r'
        {
            end -= 1;
        }
        &self.data[start..end]
    }
}

impl std::fmt::Debug for Csv<'_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_list().entries(self.rows()).finish()
    }
}

/// One row of a [`Csv`].
#[derive(Clone, Copy)]
#[doc(alias = "CsvRow")]
pub struct Row<'c, 'd> {
    csv: &'c Csv<'d>,
    first: usize,
    len: usize,
}

impl<'c, 'd> Row<'c, 'd> {
    /// Number of fields. At least one.
    #[allow(clippy::len_without_is_empty)]
    #[doc(alias = "field_count")]
    pub fn len(&self) -> usize {
        self.len
    }

    /// The value of a field as text, or `None` past the end of the row.
    ///
    /// Copies only if the field contains doubled quotes, or bytes that are not
    /// UTF-8, which become U+FFFD. Use [`bytes`](Self::bytes) to see them.
    pub fn get(&self, column: usize) -> Option<Cow<'d, str>> {
        Some(match self.bytes(column)? {
            Cow::Borrowed(bytes) => String::from_utf8_lossy(bytes),
            Cow::Owned(bytes) => Cow::Owned(String::from_utf8_lossy(&bytes).into_owned()),
        })
    }

    /// The value of a field: without its quotes, and with doubled quotes
    /// reduced to one.
    ///
    /// A field that starts with a quote but does not end with one is malformed
    /// and returned as it is.
    pub fn bytes(&self, column: usize) -> Option<Cow<'d, [u8]>> {
        let quote = self.csv.quote;
        let raw = self.raw(column)?;
        let inner = match raw {
            [first, inner @ .., last] if *first == quote && *last == quote => inner,
            _ => return Some(Cow::Borrowed(raw)),
        };
        if !inner.contains(&quote) {
            return Some(Cow::Borrowed(inner));
        }
        let mut value = Vec::with_capacity(inner.len());
        let mut rest = inner.iter().peekable();
        while let Some(&b) = rest.next() {
            value.push(b);
            if b == quote {
                rest.next_if_eq(&&quote);
            }
        }
        Some(Cow::Owned(value))
    }

    /// The field exactly as in the input, including quotes.
    #[doc(alias = "raw_field")]
    pub fn raw(&self, column: usize) -> Option<&'d [u8]> {
        (column < self.len).then(|| self.csv.raw(self.first + column, column + 1 == self.len))
    }

    /// Iterates over the values of all fields, like [`get`](Self::get).
    pub fn iter(&self) -> impl Iterator<Item = Cow<'d, str>> + use<'c, 'd> {
        let row = *self;
        (0..self.len).filter_map(move |column| row.get(column))
    }
}

impl std::fmt::Debug for Row<'_, '_> {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_list().entries(self.iter()).finish()
    }
}

#[cfg(doctest)]
#[doc = include_str!("../README.md")]
struct Readme;
