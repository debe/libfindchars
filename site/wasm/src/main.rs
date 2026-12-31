//! Solves the figures' presets with z3 and prints them as JavaScript.

const PRESETS: [(&str, &[&str], &str); 4] = [
    (
        "CSV",
        &["\"", ",", "\n", "\r"],
        "Ada,\"Hello, world\"\nBob,42\n",
    ),
    (
        "JSON",
        &["{[", "}]", ":", ",", "\"", "\\"],
        "{\"id\": [1, 2],\n \"note\": \"a\\\\b\"}",
    ),
    ("Whitespace", &[" \t\r\n"], "one two\tthree\r\nfour"),
    ("Accents", &["é", "ñ", "€"], "Señor José paid 5 €, not 5 £"),
];

fn main() {
    println!("// Written by `cargo run --release` in site/wasm. Do not edit.");
    println!("const PRESETS = [");
    for (name, targets, text) in PRESETS {
        let request: String = targets
            .iter()
            .map(|t| match t.chars().next().unwrap() {
                c if c.is_ascii() => {
                    let hex: String = t.bytes().map(|b| format!("{b:02x}")).collect();
                    format!("bytes {hex}\n")
                }
                c => format!("char {}\n", c as u32),
            })
            .collect();
        let reply = findchars_site::solve(&request);
        let tables = reply
            .strip_prefix("ok\n")
            .unwrap_or_else(|| panic!("{name}: {reply}"));
        println!(
            "  {{ name: {name:?}, targets: {targets:?}, text: {text:?}, tables: `{tables}` }},"
        );
    }
    println!("];");
}
