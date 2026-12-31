//! The SMT-LIB script for one shuffle group, and reading its model.
//!
//! [SOLVE-007]: the Java implementation writes the same bytes. Golden files in
//! `spec/smt/` hold both to it.

use std::fmt::Write;

use super::{Class, GroupTable};

/// States the conditions of [SOLVE-001] for `classes` and vector width `width`.
pub(crate) fn script(width: usize, classes: &[Class]) -> String {
    let mut s = String::with_capacity(32 * 1024);
    let mut line = |args: std::fmt::Arguments<'_>| {
        s.write_fmt(args).expect("writing to a String");
        s.push('\n');
    };
    line(format_args!("(set-option :produce-models true)"));
    line(format_args!("(set-logic QF_BV)"));
    for table in ["lo", "hi"] {
        for i in 0..16 {
            line(format_args!("(declare-const {table}{i} (_ BitVec 8))"));
        }
    }
    let count = classes.len();
    for k in 0..count {
        line(format_args!("(declare-const v{k} (_ BitVec 8))"));
        line(format_args!("(assert (bvult #x00 v{k}))"));
        line(format_args!("(assert (bvult v{k} #x{width:02x}))"));
    }
    for a in 0..count {
        for b in a + 1..count {
            line(format_args!("(assert (not (= v{a} v{b})))"));
        }
    }
    let mut in_class = [false; 256];
    for (k, class) in classes.iter().enumerate() {
        for &b in &class.bytes {
            in_class[b as usize] = true;
            line(format_args!(
                "(assert (= (bvand lo{} hi{}) v{k}))",
                b & 15,
                b >> 4
            ));
        }
    }
    let mask = width - 1;
    for b in (0..=255u8).filter(|&b| !in_class[b as usize]) {
        for k in 0..count {
            line(format_args!(
                "(assert (not (= (bvand lo{} hi{} #x{mask:02x}) v{k})))",
                b & 15,
                b >> 4
            ));
        }
    }
    line(format_args!("(check-sat)"));
    let names: Vec<String> = (0..16)
        .map(|i| format!("lo{i}"))
        .chain((0..16).map(|i| format!("hi{i}")))
        .chain((0..count).map(|k| format!("v{k}")))
        .collect();
    line(format_args!("(get-value ({}))", names.join(" ")));
    s
}

/// Reads the `((lo0 #x00) (lo1 #x3f) …)` reply.
pub(super) fn parse_model(stdout: &str, classes: &[Class]) -> Result<GroupTable, String> {
    let mut values = std::collections::HashMap::new();
    let mut previous = "";
    for token in stdout.split(|c: char| c.is_whitespace() || c == '(' || c == ')') {
        if token.is_empty() {
            continue;
        }
        if let Some(hex) = token.strip_prefix("#x") {
            let value = u8::from_str_radix(hex, 16).map_err(|_| format!("bad value {token}"))?;
            values.insert(previous, value);
        }
        previous = token;
    }
    let get = |name: String| {
        let value = values.get(name.as_str()).copied();
        value.ok_or_else(|| format!("its model has no value for {name}"))
    };
    let mut table = GroupTable {
        lo: [0; 16],
        hi: [0; 16],
        classes: classes.to_vec(),
        internal: Vec::with_capacity(classes.len()),
    };
    for i in 0..16 {
        table.lo[i] = get(format!("lo{i}"))?;
        table.hi[i] = get(format!("hi{i}"))?;
    }
    for k in 0..classes.len() {
        table.internal.push(get(format!("v{k}"))?);
    }
    Ok(table)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Whether this is the published crate. In the repository, missing shared files
    /// must fail the test.
    fn packaged() -> bool {
        std::path::Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/.cargo_vcs_info.json")).exists()
    }

    /// Byte-for-byte what `spec/smt/` holds. `UPDATE_GOLDEN=1` rewrites it.
    #[test]
    fn solve_007_scripts_match_the_shared_files() {
        let class = |value, bytes: &[u8]| Class {
            value,
            bytes: bytes.to_vec(),
        };
        let cases = [
            ("w16-single", 16, vec![class(1, b",")]),
            (
                "w32-sets",
                32,
                vec![class(1, b"\t\n\r "), class(2, b":;{}")],
            ),
            (
                "w64-high",
                64,
                vec![class(1, &[0xC3]), class(2, &[0xE2, 0xFF])],
            ),
        ];
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../spec/smt");
        if packaged() {
            return; // the published crate does not contain the shared files
        }
        for (name, width, classes) in cases {
            let path = dir.join(format!("{name}.smt2"));
            let actual = script(width, &classes);
            if std::env::var_os("UPDATE_GOLDEN").is_some() {
                std::fs::create_dir_all(&dir).unwrap();
                std::fs::write(&path, &actual).unwrap();
            }
            assert_eq!(actual, std::fs::read_to_string(&path).unwrap(), "{name}");
        }
    }
}
