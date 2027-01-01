//! Tests the laws of [`Simd`](super::Simd) on the real CPU.
//!
//! `lean/` proves the same laws for its definition of each instruction. These
//! tests tie those definitions to hardware: both sides must agree with the
//! plain formulas below.

use super::*;
use crate::solve::{Class, Solver, solve_round};

fn random(seed: &mut u64) -> u8 {
    *seed ^= *seed << 13;
    *seed ^= *seed >> 7;
    *seed ^= *seed << 17;
    (*seed >> 32) as u8
}

#[inline(always)]
unsafe fn read<S: Simd>(v: S::V) -> Vec<u8> {
    let mut out = [0u8; MAX_WIDTH];
    // SAFETY: the callers check CPU support; the buffer holds 64 bytes.
    unsafe { S::store(out.as_mut_ptr(), v) };
    out[..S::WIDTH].to_vec()
}

#[inline(always)]
unsafe fn laws<S: Simd>() {
    // SAFETY: the callers check CPU support.
    unsafe {
        lane_laws::<S>();
        lookup_laws::<S>();
    }
}

#[inline(always)]
unsafe fn lane_laws<S: Simd>() {
    let w = S::WIDTH;
    // SAFETY: the callers check CPU support; every buffer holds 64 bytes.
    unsafe {
        let read = |v: S::V| read::<S>(v);
        let lanes = |m: S::M| read(S::keep(m, S::splat(0xFF)));
        let truth = |f: &dyn Fn(usize) -> bool| -> Vec<u8> {
            (0..w).map(|i| if f(i) { 0xFF } else { 0 }).collect()
        };

        let mut seed = 0x9E37_79B9_7F4A_7C15;
        for turn in 0..20_000u32 {
            let mut a = [0u8; MAX_WIDTH];
            let mut b = [0u8; MAX_WIDTH];
            for i in 0..MAX_WIDTH {
                // Mix random bytes with equal, zero and boundary values.
                a[i] = match turn % 4 {
                    0 => random(&mut seed),
                    1 => random(&mut seed) & 1,
                    2 => [0, 0x7F, 0x80, 0xFF][(random(&mut seed) & 3) as usize],
                    _ => (turn as u8).wrapping_add(i as u8),
                };
                b[i] = if random(&mut seed) & 1 == 0 {
                    a[i]
                } else {
                    random(&mut seed)
                };
            }
            let (va, vb) = (S::load(a.as_ptr()), S::load(b.as_ptr()));
            assert_eq!(read(va), a[..w]);
            assert_eq!(read(S::splat(a[0])), vec![a[0]; w]);
            assert_eq!(
                read(S::or(va, vb)),
                (0..w).map(|i| a[i] | b[i]).collect::<Vec<_>>()
            );

            let (x, y) = (a[1].min(b[1]), a[1].max(b[1]));
            let inside = S::within(va, S::splat(x), S::splat(y));
            assert_eq!(lanes(inside), truth(&|i| (x..=y).contains(&a[i])));
            assert_eq!(lanes(S::ascii(va)), truth(&|i| a[i] < 0x80));

            let p = |i: usize| a[i] == b[i];
            let q = |i: usize| a[i] < 0x80;
            let (mp, mq) = (S::eq(va, vb), S::ascii(va));
            assert_eq!(lanes(mp), truth(&p));
            assert_eq!(lanes(S::both(mp, mq)), truth(&|i| p(i) && q(i)));
            assert_eq!(lanes(S::either(mp, mq)), truth(&|i| p(i) || q(i)));
            assert_eq!(lanes(S::not(mp)), truth(&|i| !p(i)));
            let kept: Vec<u8> = (0..w).map(|i| if p(i) { a[i] } else { 0 }).collect();
            assert_eq!(read(S::keep(mp, va)), kept);
            assert_eq!(S::all(mp), (0..w).all(p));
            assert_eq!(S::any(mp), (0..w).any(p));
            assert_eq!(S::last(mp), p(w - 1));
            let xor = |i: usize| (0..=i).filter(|&j| p(j)).count() % 2 == 1;
            assert_eq!(lanes(S::prefix_xor(mp)), truth(&xor));

            let bits = (0..w)
                .filter(|&i| a[i] != 0)
                .fold(0, |bits, i| bits | 1 << i);
            assert_eq!(S::bits(va), bits);
            assert_eq!(S::any_lane(va), bits != 0);

            let mut matches = Matches::new();
            let mut out = matches.sink();
            S::emit(va, 1000, &mut out);
            out.finish();
            let expected: Vec<usize> = (0..w).filter(|&i| a[i] != 0).collect();
            let positions: Vec<usize> = expected.iter().map(|i| 1000 + i).collect();
            let targets: Vec<u8> = expected.iter().map(|&i| a[i]).collect();
            assert_eq!(
                (matches.positions(), matches.lanes()),
                (&positions[..], &targets[..])
            );
        }
    }
}

#[inline(always)]
unsafe fn lookup_laws<S: Simd>() {
    let w = S::WIDTH;
    // SAFETY: the callers check CPU support; every buffer holds 64 bytes.
    unsafe {
        let read = |v: S::V| read::<S>(v);
        // All 256 bytes in every lane.
        let classes: Vec<Class> = [&b"\t"[..], b",", b"\n", &[0xC3], b"0"]
            .iter()
            .take(w.trailing_zeros() as usize)
            .enumerate()
            .map(|(k, bytes)| Class {
                value: 251 + k as u8,
                bytes: bytes.to_vec(),
            })
            .collect();
        let tables = solve_round(w, &classes, &mut Solver::default()).unwrap();
        let group = Group::new(w, &tables[0]);
        for start in 0..=255u8 {
            let input: [u8; MAX_WIDTH] = std::array::from_fn(|i| start.wrapping_add(i as u8));
            let expected: Vec<u8> = input[..w]
                .iter()
                .map(|b| {
                    let class = classes.iter().find(|c| c.bytes.contains(b));
                    class.map_or(0, |c| c.value)
                })
                .collect();
            assert_eq!(read(S::lookup(S::load(input.as_ptr()), &group)), expected);
        }
        // Arbitrary tables, including raw values beyond the clean table.
        let mut seed = 0x9E37_79B9_7F4A_7C15;
        for _ in 0..2_000 {
            let lo: [u8; 16] = std::array::from_fn(|_| random(&mut seed));
            let hi: [u8; 16] = std::array::from_fn(|_| random(&mut seed));
            let internal: Vec<u8> = (1..w as u8).collect();
            let table = crate::solve::GroupTable {
                lo,
                hi,
                classes: internal
                    .iter()
                    .map(|v| Class {
                        value: v ^ 0x80,
                        bytes: vec![],
                    })
                    .collect(),
                internal,
            };
            let group = Group::new(w, &table);
            let input: [u8; MAX_WIDTH] = std::array::from_fn(|_| random(&mut seed));
            let expected: Vec<u8> = input[..w]
                .iter()
                .map(|&b| {
                    let raw = table.raw(b) as usize;
                    let index = if w == 64 { raw & 63 } else { raw };
                    if index == 0 || index >= w {
                        0
                    } else {
                        index as u8 ^ 0x80
                    }
                })
                .collect();
            assert_eq!(read(S::lookup(S::load(input.as_ptr()), &group)), expected);
        }
    }
}

#[test]
fn portable_laws() {
    // SAFETY: needs no CPU features.
    unsafe { laws::<portable::Portable>() }
}

#[cfg(target_arch = "aarch64")]
#[test]
fn neon_laws() {
    #[target_feature(enable = "neon")]
    unsafe fn run() {
        unsafe { laws::<neon::Neon>() }
    }
    assert!(Backend::Neon.is_supported());
    // SAFETY: checked above.
    unsafe { run() }
}

#[cfg(target_arch = "x86_64")]
#[test]
fn avx2_laws() {
    #[target_feature(enable = "avx2")]
    unsafe fn run() {
        unsafe { laws::<avx2::Avx2>() }
    }
    if Backend::Avx2.is_supported() {
        // SAFETY: checked above.
        unsafe { run() }
    } else {
        eprintln!("skipped: no AVX2");
    }
}

#[cfg(target_arch = "x86_64")]
#[test]
fn avx512_laws() {
    #[target_feature(enable = "avx512f,avx512bw,avx512vbmi,avx512vbmi2,pclmulqdq,popcnt")]
    unsafe fn run() {
        unsafe { laws::<avx512::Avx512>() }
    }
    if Backend::Avx512.is_supported() {
        // SAFETY: checked above.
        unsafe { run() }
    } else {
        eprintln!("skipped: no AVX-512");
    }
}
