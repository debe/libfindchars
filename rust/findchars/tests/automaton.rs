//! Automata: what Lean computed for random ones, TOML, limits and errors.

use findchars::{
    Automaton, Backend, BuildError, Ending, Engine, EngineBuilder, MAX_DEPTH, Matches, Rule,
};
use rand::{RngExt, SeedableRng, rngs::StdRng};

fn backends() -> impl Iterator<Item = Backend> {
    Backend::ALL.into_iter().filter(|b| b.is_supported())
}

fn unhex(text: &str) -> Vec<u8> {
    let digits = text.as_bytes().chunks(2);
    digits
        .map(|d| u8::from_str_radix(std::str::from_utf8(d).unwrap(), 16).unwrap())
        .collect()
}

fn parse_rule(text: &str) -> Rule {
    let words: Vec<&str> = text.split(' ').collect();
    let [state, on, to, when, push, keep] = words[..] else {
        panic!("{text}")
    };
    let mut rule = match on {
        "otherwise" => Rule::otherwise(state),
        "plain" => Rule::plain(state),
        target => Rule::on(state, &format!("t{target}")),
    }
    .to(to);
    rule = match when {
        "-" => rule,
        "empty" => rule.if_empty(),
        symbol => rule.pop(symbol),
    };
    if push != "-" {
        rule = rule.push(push);
    }
    if keep == "discard" {
        rule = rule.discard();
    }
    rule
}

/// Random automata and inputs with the results of `walk`, the definition that
/// `every_automaton_correct` is about.
#[test]
fn vpa_022_reproduces_the_lean_corpus() {
    let root = env!("CARGO_MANIFEST_DIR");
    if std::path::Path::new(root)
        .join(".cargo_vcs_info.json")
        .exists()
    {
        return; // the published crate does not contain the shared files
    }
    let text = std::fs::read_to_string(format!("{root}/../../spec/corpus/automaton.txt")).unwrap();
    let mut matches = Matches::new();
    let mut checked = 0;
    for case in text.split("\ncase ").skip(1) {
        let quote = case.lines().next().unwrap();
        let lines = |key: &'static str| case.lines().filter_map(move |l| l.strip_prefix(key));
        for backend in backends() {
            let mut builder = Engine::builder().backend(backend);
            for (i, bytes) in lines("bytes ").enumerate() {
                builder = builder.bytes(&format!("t{i}"), unhex(bytes));
            }
            if quote != "-" {
                builder = builder.suppress_quoted(&format!("t{quote}"));
            }
            let engine = builder
                .automaton(Automaton::new("0", lines("rule ").map(parse_rule)))
                .build()
                .unwrap();
            for line in lines("data ") {
                let (data, rest) = line.split_once('=').unwrap();
                let (expected, ending) = rest.split_once(';').unwrap();
                let found = engine.find(&unhex(data.trim()), &mut matches);
                let shown: Vec<String> = found
                    .iter()
                    .map(|m| format!("{}:{}", m.position, m.target.index()))
                    .collect();
                assert_eq!(shown.join(" "), expected.trim(), "{backend:?} {case}");
                let shown = match found.ending().unwrap() {
                    Ending::Finished { state, depth } => format!("finished {state} {depth}"),
                    Ending::Unexpected { position } => format!("unexpected {position}"),
                    Ending::TooDeep { position } => format!("too-deep {position}"),
                };
                assert_eq!(shown, ending.trim(), "{backend:?} {line} {case}");
                checked += 1;
            }
        }
    }
    assert!(checked > 1000);
}

const TOML: [(&str, &[u8]); 9] = [
    ("open", b"["),
    ("close", b"]"),
    ("left", b"{"),
    ("right", b"}"),
    ("quote", b"\""),
    ("literal", b"'"),
    ("backslash", b"\\"),
    ("hash", b"#"),
    ("newline", b"\n"),
];

fn toml() -> EngineBuilder {
    let targets = TOML
        .iter()
        .fold(Engine::builder(), |b, (name, bytes)| b.bytes(name, bytes));
    targets.automaton(Automaton::new(
        "value",
        [
            Rule::on("value", "open").push("list"),
            Rule::on("value", "close").pop("list"),
            Rule::on("value", "left").push("table"),
            Rule::on("value", "right").pop("table"),
            Rule::on("value", "newline"),
            Rule::on("value", "quote").to("string"),
            Rule::on("string", "quote").to("value"),
            Rule::on("string", "backslash").to("escape").discard(),
            Rule::otherwise("string").discard(),
            Rule::otherwise("escape").to("string").discard(),
            Rule::on("value", "literal").to("literal"),
            Rule::on("literal", "literal").to("value"),
            Rule::otherwise("literal").discard(),
            Rule::on("value", "hash").to("comment"),
            Rule::on("comment", "newline").to("value"),
            Rule::otherwise("comment").discard(),
        ],
    ))
}

/// A reader for the same language that shares no idea with the automaton: it
/// jumps over strings and comments. Returns the first error.
fn read_toml(data: &[u8]) -> (Vec<usize>, Option<usize>) {
    let (mut found, mut open, mut i) = (Vec::new(), Vec::new(), 0);
    while i < data.len() {
        let start = i;
        match data[i] {
            quote @ (b'"' | b'\'') => {
                i += 1;
                while i < data.len() && data[i] != quote {
                    i += if quote == b'"' && data[i] == b'\\' {
                        2
                    } else {
                        1
                    };
                }
                found.extend([start, i]);
            }
            b'#' => {
                i += data[i..]
                    .iter()
                    .position(|b| *b == b'\n')
                    .unwrap_or(data.len() - i);
                found.extend([start, i]);
            }
            b'[' | b'{' => {
                open.push(data[i] + 2);
                found.push(i);
            }
            close @ (b']' | b'}') => {
                if open.pop() != Some(close) {
                    return (found, Some(i));
                }
                found.push(i);
            }
            b'\\' => return (found, Some(i)),
            b'\n' => found.push(i),
            _ => {}
        }
        i += 1;
    }
    found.retain(|at| *at < data.len());
    (found, None)
}

/// Brackets, strings, escaped quotes and comments.
#[test]
fn vpa_toml_strings_escapes_and_comments() {
    let mut rng = StdRng::seed_from_u64(7);
    let mut matches = Matches::new();
    for backend in backends() {
        let engine = match toml().backend(backend).build() {
            Ok(engine) => engine,
            Err(BuildError::SolverUnavailable { .. }) => continue,
            Err(e) => panic!("{e}"),
        };
        let text = br#"a = ["say \"[hi]\"", '\', {b = 1}] # not [ here"#;
        engine.find(text, &mut matches);
        assert_eq!(matches.positions(), read_toml(text).0);
        let comment = engine.state("comment").unwrap();
        assert_eq!(
            matches.ending(),
            Some(Ending::Finished {
                state: comment,
                depth: 0
            })
        );
        let pieces = [
            "[",
            "]",
            "{",
            "}",
            "[]",
            "{x}",
            "\"",
            "\"a\"",
            "'",
            "'\\'",
            "\\",
            "\\\"",
            "#",
            "\n",
            "x",
            "text",
            "0123456789abcdef",
        ];
        for _ in 0..20_000 {
            let text: String = (0..rng.random_range(0..40))
                .map(|_| pieces[rng.random_range(0..pieces.len())])
                .collect();
            let (expected, error) = read_toml(text.as_bytes());
            engine.find(text.as_bytes(), &mut matches);
            assert_eq!(matches.positions(), expected, "{text:?}");
            match matches.ending().unwrap() {
                Ending::Finished { .. } => assert_eq!(error, None, "{text:?}"),
                Ending::Unexpected { position } => assert_eq!(error, Some(position), "{text:?}"),
                ending => panic!("{ending:?}"),
            }
        }
    }
}

fn nesting() -> Engine {
    Engine::builder()
        .bytes("open", b"[")
        .bytes("close", b"]")
        .automaton(Automaton::new(
            "value",
            [
                Rule::on("value", "open").push("list"),
                Rule::on("value", "close").pop("list"),
            ],
        ))
        .build()
        .unwrap()
}

#[test]
fn vpa_023_depth_limit_is_reported() {
    let engine = nesting();
    let mut matches = Matches::new();
    let mut text = [vec![b'['; MAX_DEPTH], vec![b']'; MAX_DEPTH]].concat();
    engine.find(&text, &mut matches);
    assert_eq!(matches.len(), 2 * MAX_DEPTH);
    let finished = Some(Ending::Finished { state: 0, depth: 0 });
    assert_eq!(matches.ending(), finished);

    text.insert(0, b'[');
    engine.find(&text, &mut matches);
    assert_eq!(matches.len(), MAX_DEPTH);
    let position = MAX_DEPTH;
    assert_eq!(matches.ending(), Some(Ending::TooDeep { position }));

    // The next scan starts afresh, and an engine without an automaton has no ending.
    engine.find(b"[]", &mut matches);
    assert_eq!(matches.ending(), finished);
    let plain = Engine::builder().bytes("a", b"a").build().unwrap();
    assert_eq!(plain.find(b"a", &mut matches).ending(), None);
    assert_eq!(plain.state("value"), None);
}

#[test]
fn vpa_024_invalid_automata_are_rejected() {
    let error = |start: &str, rules: Vec<Rule>| {
        let builder = Engine::builder().bytes("a", b"a").bytes("b", b"b");
        builder
            .automaton(Automaton::new(start, rules))
            .build()
            .unwrap_err()
    };
    let invalid = |start: &str, rules: Vec<Rule>, part: &str| {
        let error = error(start, rules);
        assert_eq!(error.code(), "FC013");
        assert!(error.to_string().contains(part), "{error}");
    };
    assert_eq!(error("s", vec![Rule::on("s", "c")]).code(), "FC007");
    invalid("s", vec![], "'s' has no rules");
    invalid("s", vec![Rule::on("t", "a")], "'s' has no rules");
    invalid(
        "s",
        vec![Rule::on("s", "a").to("typo")],
        "'typo', which has no rules",
    );
    invalid(
        "s",
        vec![Rule::on("s", "a"), Rule::on("s", "a").discard()],
        "twice",
    );
    for both in [
        Rule::on("s", "a").push("x").pop("x"),
        Rule::on("s", "a").pop("x").push("x"),
        Rule::on("s", "a").if_empty().pop("x"),
        Rule::on("s", "a").pop("x").if_empty(),
        Rule::on("s", "a").push("x").push("y"),
    ] {
        invalid("s", vec![both], "more than one of");
    }
    invalid("s", vec![Rule::otherwise("s").push("x")], "uses the stack");
    invalid("s", vec![Rule::plain("s").if_empty()], "uses the stack");
    let states = (0..65).map(|i| Rule::otherwise(&i.to_string())).collect();
    invalid("0", states, "65 states");
    let symbols = (0..17)
        .map(|i| Rule::on("s", "a").pop(&i.to_string()))
        .collect();
    invalid("s", symbols, "17 stack symbols");
}
