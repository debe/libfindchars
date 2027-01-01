//! Plain Rust on 16-byte arrays.

use super::{PACK, Pack, Simd, emit_packed};
use crate::matches::Sink;
use crate::plan::Group;

pub(crate) struct Portable;

const W: usize = 16;

#[inline(always)]
fn map2(a: [u8; W], b: [u8; W], f: impl Fn(u8, u8) -> u8) -> [u8; W] {
    std::array::from_fn(|i| f(a[i], b[i]))
}

#[inline(always)]
fn truth(b: bool) -> u8 {
    if b { 0xFF } else { 0 }
}

/// Truth values are lanes of 0xFF or 0x00.
impl Simd for Portable {
    const WIDTH: usize = W;
    type V = [u8; W];
    type M = [u8; W];

    #[inline(always)]
    unsafe fn load(p: *const u8) -> [u8; W] {
        // SAFETY: the caller guarantees 16 readable bytes.
        unsafe { p.cast::<[u8; W]>().read_unaligned() }
    }
    #[inline(always)]
    unsafe fn store(p: *mut u8, v: [u8; W]) {
        // SAFETY: the caller guarantees 16 writable bytes.
        unsafe { p.cast::<[u8; W]>().write_unaligned(v) }
    }
    #[inline(always)]
    unsafe fn splat(b: u8) -> [u8; W] {
        [b; W]
    }
    #[inline(always)]
    unsafe fn or(a: [u8; W], b: [u8; W]) -> [u8; W] {
        map2(a, b, |a, b| a | b)
    }
    #[inline(always)]
    unsafe fn lookup(v: [u8; W], group: &Group) -> [u8; W] {
        v.map(|b| {
            let raw = group.lo[(b & 15) as usize] & group.hi[(b >> 4) as usize];
            if raw < 16 {
                group.clean[raw as usize]
            } else {
                0
            }
        })
    }
    #[inline(always)]
    unsafe fn eq(a: [u8; W], b: [u8; W]) -> [u8; W] {
        map2(a, b, |a, b| truth(a == b))
    }
    #[inline(always)]
    unsafe fn within(v: [u8; W], lo: [u8; W], hi: [u8; W]) -> [u8; W] {
        std::array::from_fn(|i| truth(lo[i] <= v[i] && v[i] <= hi[i]))
    }
    #[inline(always)]
    unsafe fn ascii(v: [u8; W]) -> [u8; W] {
        v.map(|b| truth(b < 0x80))
    }
    #[inline(always)]
    unsafe fn both(a: [u8; W], b: [u8; W]) -> [u8; W] {
        map2(a, b, |a, b| a & b)
    }
    #[inline(always)]
    unsafe fn either(a: [u8; W], b: [u8; W]) -> [u8; W] {
        map2(a, b, |a, b| a | b)
    }
    #[inline(always)]
    unsafe fn not(m: [u8; W]) -> [u8; W] {
        m.map(|b| !b)
    }
    #[inline(always)]
    unsafe fn keep(m: [u8; W], v: [u8; W]) -> [u8; W] {
        map2(m, v, |m, v| m & v)
    }
    #[inline(always)]
    unsafe fn all(m: [u8; W]) -> bool {
        u128::from_ne_bytes(m) == u128::MAX
    }
    #[inline(always)]
    unsafe fn any(m: [u8; W]) -> bool {
        u128::from_ne_bytes(m) != 0
    }
    #[inline(always)]
    unsafe fn last(m: [u8; W]) -> bool {
        m[W - 1] != 0
    }
    #[inline(always)]
    unsafe fn prefix_xor(m: [u8; W]) -> [u8; W] {
        let mut inside = 0;
        m.map(|b| {
            inside ^= b;
            inside
        })
    }
    #[inline(always)]
    unsafe fn any_lane(v: [u8; W]) -> bool {
        u128::from_ne_bytes(v) != 0
    }
    #[inline(always)]
    unsafe fn bits(v: [u8; W]) -> u64 {
        v.iter()
            .enumerate()
            .fold(0, |bits, (i, &b)| bits | (((b != 0) as u64) << i))
    }
    #[inline(always)]
    unsafe fn emit(v: [u8; W], base: usize, out: &mut Sink<'_>) {
        // SAFETY: forwarded.
        unsafe { emit_packed::<Self>(v, base, out) }
    }
}

impl Pack for Portable {
    type Eight = [u8; 8];

    #[inline(always)]
    unsafe fn eight(v: [u8; W], k: usize) -> [u8; 8] {
        std::array::from_fn(|i| v[8 * k + i])
    }
    #[inline(always)]
    unsafe fn pack(
        lanes: [u8; 8],
        mask: usize,
        base: usize,
        positions: *mut usize,
        targets: *mut u8,
    ) {
        for (i, &lane) in PACK[mask].iter().enumerate() {
            // SAFETY: `i` and `lane` are below 8.
            unsafe {
                *positions.add(i) = base + lane as usize;
                *targets.add(i) = lanes[lane as usize];
            }
        }
    }
}
