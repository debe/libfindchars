//! Building: identities, rejected configurations, saved tables.

use findchars::{Backend, BuildError, Engine, EngineBuilder, Matches, Tables, TargetId};

fn code(builder: EngineBuilder) -> &'static str {
    let error = builder.build().unwrap_err();
    assert!(error.to_string().starts_with(error.code()));
    error.code()
}

#[test]
fn engine_003_identities_follow_declaration_order() {
    let engine = Engine::builder()
        .range("digit", b'0'..=b'9')
        .char("eacute", 'é')
        .bytes("comma", b",")
        .build()
        .unwrap();
    for (i, name) in ["digit", "eacute", "comma"].into_iter().enumerate() {
        assert_eq!(engine.target(name), Some(TargetId::new(i)));
        assert_eq!(engine.name(TargetId::new(i)), name);
    }
    assert_eq!(engine.target("x"), None);
}

#[test]
fn engine_012_invalid_configurations_are_rejected() {
    let b = Engine::builder;
    assert_eq!(code(b()), "FC001");
    let many = (0..256).fold(b(), |b, i| {
        b.char(&i.to_string(), char::from_u32(0x1000 + i).unwrap())
    });
    assert_eq!(code(many), "FC002");
    assert_eq!(code(b().bytes("a", b"x").bytes("a", b"y")), "FC003");
    assert_eq!(code(b().bytes("a", b"")), "FC004");
    #[allow(clippy::reversed_empty_ranges)]
    let reversed = b().range("a", 9..=1);
    assert_eq!(code(reversed), "FC004");
    assert_eq!(code(b().bytes("a", "é")), "FC005");
    assert_eq!(code(b().bytes("a", b"x").suppress_quoted("quot")), "FC007");
}

#[test]
fn engine_016_overlaps_are_rejected() {
    let b = Engine::builder;
    let error = b()
        .bytes("five", b"5")
        .range("digit", b'0'..=b'9')
        .build()
        .unwrap_err();
    let expected = BuildError::Overlap {
        first: "five".into(),
        second: "digit".into(),
        shared: "byte 0x35".into(),
    };
    assert_eq!(error, expected);
    assert_eq!(code(b().char("a", 'x').bytes("b", b"xy")), "FC006");
    assert_eq!(code(b().char("a", 'é').char("b", 'é')), "FC006");
    assert_eq!(code(b().char("a", 'é').range("b", 0xC0..=0xFF)), "FC006");
    // é is C3 A9: its second byte is no start of a match, so this is fine.
    assert!(b().char("a", 'é').range("b", 0x80..=0xBF).build().is_ok());
}

#[test]
fn engine_017_unsupported_backends_are_rejected() {
    for backend in Backend::ALL {
        let result = Engine::builder().bytes("a", b",").backend(backend).build();
        match result {
            Ok(engine) => assert!(backend.is_supported() && engine.backend() == backend),
            Err(e) => assert!(!backend.is_supported() && e.code() == "FC008"),
        }
    }
}

#[test]
fn engine_014_one_engine_serves_many_threads() {
    let engine = Engine::builder().bytes("comma", b",").build().unwrap();
    std::thread::scope(|scope| {
        for n in 0..8 {
            let engine = &engine;
            scope.spawn(move || {
                let data = ",x".repeat(n * 100);
                let mut matches = Matches::new();
                for _ in 0..100 {
                    assert_eq!(engine.find(data.as_bytes(), &mut matches).len(), n * 100);
                }
            });
        }
    });
}

#[test]
fn solve_008_tables_round_trip() {
    let config = || {
        Engine::builder()
            .bytes("comma", b",")
            .char("eacute", 'é')
            .char("euro", '€')
    };
    let text = config().solve_tables().unwrap().to_string();
    let tables: Tables = text.parse().unwrap();
    assert_eq!(tables.to_string(), text);
    for backend in Backend::ALL.into_iter().filter(|b| b.is_supported()) {
        let engine = config()
            .backend(backend)
            .tables(tables.clone())
            .build()
            .unwrap();
        let mut matches = Matches::new();
        assert_eq!(
            engine.find("é,€".as_bytes(), &mut matches).positions(),
            [0, 2, 3]
        );
    }

    // Any change of targets that matters makes them stale.
    let b = Engine::builder;
    for stale in [
        b().bytes("comma", b","),
        b().bytes("comma", b";")
            .char("eacute", 'é')
            .char("euro", '€'),
        b().char("eacute", 'é')
            .bytes("comma", b",")
            .char("euro", '€'),
        b().bytes("comma", b",")
            .char("eacute", 'è')
            .char("euro", '€'),
    ] {
        assert_eq!(code(stale.tables(tables.clone())), "FC011");
    }
}

/// Whether this is the published crate. In the repository, missing shared files
/// must fail the test.
fn packaged() -> bool {
    std::path::Path::new(concat!(env!("CARGO_MANIFEST_DIR"), "/.cargo_vcs_info.json")).exists()
}

/// Tables written by Rust; the Java tests read the same files.
/// `UPDATE_GOLDEN=1` rewrites them, which needs z3.
#[test]
fn solve_008_tables_are_shared_with_java() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../spec/tables");
    let update = std::env::var_os("UPDATE_GOLDEN").is_some();
    if packaged() {
        return; // the published crate does not contain the shared files
    }
    let direct = || {
        Engine::builder()
            .bytes("comma", b",")
            .char("eacute", 'é')
            .char("euro", '€')
    };
    let z3 = || {
        Engine::builder()
            .bytes("space", b" \t\r\n")
            .bytes("open", b"([{")
            .bytes("close", b")]}")
            .bytes("operator", b"+-*/=<>")
            .char("grin", '😀')
    };
    if update {
        std::fs::create_dir_all(&dir).unwrap();
        let write = |name, builder: findchars::EngineBuilder| {
            let text = builder.solve_tables().unwrap().to_string();
            std::fs::write(dir.join(name), text).unwrap();
        };
        write("direct.tables", direct());
        write("z3.tables", z3());
    }
    let read = |name| std::fs::read_to_string(dir.join(name)).unwrap();
    // Direct construction gives the same tables everywhere, z3 may not.
    let text = read("direct.tables");
    assert_eq!(direct().solve_tables().unwrap().to_string(), text);
    let tables: Tables = read("z3.tables").parse().unwrap();
    let engine = z3().tables(tables).build().unwrap();
    let mut matches = Matches::new();
    let found = engine.find("a (b)<😀;".as_bytes(), &mut matches);
    assert_eq!(found.positions(), [1, 2, 4, 5, 6]);
}

#[test]
fn solve_008_damaged_tables_never_give_wrong_matches() {
    let config = || Engine::builder().bytes("comma", b",").char("eacute", 'é');
    let text = config().solve_tables().unwrap().to_string();
    let data: Vec<u8> = (0..=255).chain("é,é".bytes()).collect();
    let mut matches = Matches::new();
    let good = config().build().unwrap().find(&data, &mut matches).clone();
    let mut rejected = 0;
    for i in 0..text.len() {
        for new in ["0", "7", "f", " ", ":", "\n", "é", ""] {
            let damaged = format!("{}{new}{}", &text[..i], &text[i + 1..]);
            let Ok(engine) = damaged
                .parse()
                .and_then(|tables: Tables| config().tables(tables).build())
            else {
                rejected += 1;
                continue;
            };
            let found = engine.find(&data, &mut matches);
            assert_eq!(found.positions(), good.positions(), "{damaged}");
            assert_eq!(found.lanes(), good.lanes(), "{damaged}");
        }
    }
    assert!(rejected > text.len());
}
