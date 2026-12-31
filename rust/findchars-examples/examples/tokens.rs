//! Splits a small language into tokens, using only the positions of
//! structural characters. Run with `cargo run --example tokens`.

use findchars::{Engine, Matches};

fn main() -> Result<(), findchars::BuildError> {
    let engine = Engine::builder()
        .bytes("space", b" ")
        .bytes("newline", b"\n")
        .bytes("equals", b"=")
        .bytes("semicolon", b";")
        .build()?;

    let source = "let x = 42;\nlet é = x;\n";
    let mut matches = Matches::new();
    let mut start = 0;
    for m in engine.find(source.as_bytes(), &mut matches) {
        if start < m.position {
            println!("word       {}", &source[start..m.position]);
        }
        match engine.name(m.target) {
            "space" | "newline" => {}
            name => println!("{name}"),
        }
        start = m.position + 1; // every target here is one byte long
    }
    Ok(())
}
