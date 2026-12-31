//! Finds multi-byte characters and explains where they are.
//! Run with `cargo run --example unicode`.

use findchars::{Engine, Matches};

fn main() -> Result<(), findchars::BuildError> {
    let engine = Engine::builder()
        .char("euro", '€')
        .char("eacute", 'é')
        .char("grin", '😀')
        .range("digit", b'0'..=b'9')
        .build()?;

    let text = "café 5€ 😀";
    let mut matches = Matches::new();
    for m in engine.find(text.as_bytes(), &mut matches) {
        // A position is the character's first byte, so slicing is safe.
        let c = text[m.position..].chars().next().unwrap();
        println!("{:>2}  {:<7} {c}", m.position, engine.name(m.target));
    }
    Ok(())
}
