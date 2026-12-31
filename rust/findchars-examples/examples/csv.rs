//! Sums a column of a CSV file. Run with `cargo run --example csv [FILE COLUMN]`.

use findchars_csv::CsvParser;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let (data, name) = match (args.next(), args.next()) {
        (Some(file), Some(column)) => (std::fs::read(file)?, column),
        _ => (
            b"item,price\n\"Tea, green\",3.50\nCake,4\n".to_vec(),
            "price".into(),
        ),
    };

    let parser = CsvParser::builder().header(true).build()?;
    let csv = parser.parse(&data);
    let column = csv.column(&name).ok_or("no such column")?;
    let mut sum = 0.0;
    for row in csv.rows() {
        sum += row.get(column).ok_or("short row")?.trim().parse::<f64>()?;
    }
    println!("{} rows, {name} = {sum}", csv.len());
    Ok(())
}
