//! Reproductions of the defects listed in the 1.0 overhaul plan.
//!
//! Each test states the behaviour 1.0 must have, so on the 0.x code a failure
//! confirms the defect. They stay as regression tests once fixed.

use findchars::{EngineBuilder, MatchStorage, SimdBackend};

fn backends() -> Vec<SimdBackend> {
    let native = SimdBackend::detect();
    if native == SimdBackend::Scalar {
        vec![native]
    } else {
        vec![native, SimdBackend::Scalar]
    }
}

fn find(result: &findchars::BuildResult, data: &[u8]) -> Vec<(usize, u8)> {
    let mut storage = MatchStorage::new(16);
    let view = result.engine.find(data, &mut storage);
    (0..view.len())
        .map(|i| (view.position(i) as usize, view.literal(i)))
        .collect()
}

/// Defect 1: same length and same last byte must still give distinct IDs.
#[test]
fn d1_characters_sharing_the_last_byte_have_distinct_ids() {
    for backend in backends() {
        let result = EngineBuilder::new()
            .backend(backend)
            .codepoint("eacute", 'é' as u32) // C3 A9
            .codepoint("esh", 'Ʃ' as u32) // C6 A9
            .build()
            .unwrap();
        assert_ne!(
            result.literals["eacute"], result.literals["esh"],
            "{backend:?}: indistinguishable targets"
        );
    }
}

/// Defect 2: a byte claimed by two targets must never report a foreign ID.
/// Either the build is rejected, or the ID belongs to a target that owns it.
#[test]
fn d2_overlapping_targets_never_report_a_foreign_id() {
    for backend in backends() {
        let overlapping = [
            EngineBuilder::new()
                .backend(backend)
                .codepoints("five", b"5")
                .range("digit", b'0', b'9'),
            EngineBuilder::new()
                .backend(backend)
                .codepoints("a", b"5")
                .codepoints("b", b"5"),
        ];
        for (case, builder) in overlapping.into_iter().enumerate() {
            let Ok(result) = builder.build() else {
                continue;
            };
            let owners: Vec<u8> = result.literals.values().copied().collect();
            for (_, id) in find(&result, b"5") {
                assert!(
                    owners.contains(&id),
                    "{backend:?} case {case}: ID {id} belongs to no target {:?}",
                    result.literals
                );
            }
        }
    }
}

/// Defect 3 (Java side of the padding bug): Rust must not report padding.
#[test]
fn d3_nul_is_not_reported_past_the_end() {
    for backend in backends() {
        let result = EngineBuilder::new()
            .backend(backend)
            .codepoints("nul", &[0])
            .build()
            .unwrap();
        let nul = result.literals["nul"];
        assert_eq!(find(&result, b"ab\0"), vec![(2, nul)], "{backend:?}");
    }
}

/// Defect 4: ranges are unsigned, including across 0x7F.
#[test]
fn d4_range_crossing_0x7f() {
    for backend in backends() {
        let result = EngineBuilder::new()
            .backend(backend)
            .range("wide", 0x70, 0x90)
            .build()
            .unwrap();
        let positions: Vec<usize> = find(&result, &[0x6F, 0x70, 0x7F, 0x80, 0x90, 0x91])
            .into_iter()
            .map(|(p, _)| p)
            .collect();
        assert_eq!(positions, vec![1, 2, 3, 4], "{backend:?}");
    }
}

/// Defect 5: asking for an unsupported backend must fail at build time. The
/// engine is built but never run, because running it would be undefined.
#[test]
fn d5_unsupported_backend_is_rejected() {
    let mut unsupported = Vec::new();
    #[cfg(target_arch = "x86_64")]
    {
        unsupported.push(SimdBackend::Neon);
        if !is_x86_feature_detected!("avx512vbmi2") {
            unsupported.push(SimdBackend::Avx512);
        }
    }
    #[cfg(target_arch = "aarch64")]
    unsupported.extend([SimdBackend::Avx2, SimdBackend::Avx512]);

    for backend in unsupported {
        assert!(
            EngineBuilder::new()
                .backend(backend)
                .codepoints("comma", b",")
                .build()
                .is_err(),
            "{backend:?} was accepted on a CPU that lacks it"
        );
    }
}

/// Defect 6: positions above 4 GiB must not wrap. Needs about 4 GiB of
/// address space (the pages stay untouched zeroes), so it is opt-in.
#[test]
#[ignore = "scans more than 4 GiB"]
fn d6_positions_above_4_gib_do_not_wrap() {
    let target = (1usize << 32) + 5;
    let mut data = vec![0u8; target + 1];
    data[target] = b',';
    let result = EngineBuilder::new()
        .codepoints("comma", b",")
        .build()
        .unwrap();
    let positions: Vec<usize> = find(&result, &data).into_iter().map(|(p, _)| p).collect();
    assert_eq!(positions, vec![target]);
}

/// Defect 8: a filter bound to an unknown target must be an error.
#[test]
fn d8_unknown_filter_target_is_rejected() {
    assert!(
        EngineBuilder::new()
            .codepoints("comma", b",")
            .chunk_filter(findchars::vpa::no_op_filter, &["qoute"])
            .build()
            .is_err(),
        "a misspelt filter target was silently dropped"
    );
}
