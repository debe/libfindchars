//! x86-64 with AVX-512: 64 lanes. Truth values are the 64 bits of a mask.

use std::arch::x86_64::*;

use super::{MAX_WIDTH, Simd};
use crate::matches::{Matches, Sink};
use crate::plan::{Group, Plan};

pub(crate) struct Avx512;

/// # Safety
/// The CPU must support the features below, and `plan` must be built for
/// 64-byte vectors.
#[target_feature(enable = "avx512f,avx512bw,avx512vbmi,avx512vbmi2,pclmulqdq,popcnt")]
pub(super) unsafe fn find(plan: &Plan, data: &[u8], matches: &mut Matches) {
    // SAFETY: forwarded.
    unsafe { super::scan::<Avx512>(plan, data, matches) }
}

// SAFETY of the bodies below: the trait's contract provides the features, and
// `load`, `store` and `lookup` access 64 bytes that the caller or `Group`
// provides.
impl Simd for Avx512 {
    const WIDTH: usize = 64;
    type V = __m512i;
    type M = u64;

    #[inline(always)]
    unsafe fn load(p: *const u8) -> __m512i {
        unsafe { _mm512_loadu_si512(p.cast()) }
    }
    #[inline(always)]
    unsafe fn store(p: *mut u8, v: __m512i) {
        unsafe { _mm512_storeu_si512(p.cast(), v) }
    }
    #[inline(always)]
    unsafe fn splat(b: u8) -> __m512i {
        unsafe { _mm512_set1_epi8(b as i8) }
    }
    #[inline(always)]
    unsafe fn or(a: __m512i, b: __m512i) -> __m512i {
        unsafe { _mm512_or_si512(a, b) }
    }
    /// `vpermb` uses the low 6 bits of an index, which is why the table check
    /// masks raw values with 63.
    #[inline(always)]
    unsafe fn lookup(v: __m512i, group: &Group) -> __m512i {
        unsafe {
            let low = _mm512_set1_epi8(15);
            let lo = _mm512_shuffle_epi8(Self::load(group.lo.as_ptr()), _mm512_and_si512(v, low));
            let hi = _mm512_shuffle_epi8(
                Self::load(group.hi.as_ptr()),
                _mm512_and_si512(_mm512_srli_epi16::<4>(v), low),
            );
            let raw = _mm512_and_si512(lo, hi);
            _mm512_permutexvar_epi8(raw, Self::load(group.clean.as_ptr()))
        }
    }
    #[inline(always)]
    unsafe fn eq(a: __m512i, b: __m512i) -> u64 {
        unsafe { _mm512_cmpeq_epi8_mask(a, b) }
    }
    #[inline(always)]
    unsafe fn within(v: __m512i, lo: __m512i, hi: __m512i) -> u64 {
        unsafe { _mm512_cmpge_epu8_mask(v, lo) & _mm512_cmple_epu8_mask(v, hi) }
    }
    #[inline(always)]
    unsafe fn ascii(v: __m512i) -> u64 {
        unsafe { !_mm512_movepi8_mask(v) }
    }
    #[inline(always)]
    unsafe fn both(a: u64, b: u64) -> u64 {
        a & b
    }
    #[inline(always)]
    unsafe fn either(a: u64, b: u64) -> u64 {
        a | b
    }
    #[inline(always)]
    unsafe fn not(m: u64) -> u64 {
        !m
    }
    #[inline(always)]
    unsafe fn keep(m: u64, v: __m512i) -> __m512i {
        unsafe { _mm512_maskz_mov_epi8(m, v) }
    }
    #[inline(always)]
    unsafe fn all(m: u64) -> bool {
        m == u64::MAX
    }
    #[inline(always)]
    unsafe fn any(m: u64) -> bool {
        m != 0
    }
    #[inline(always)]
    unsafe fn last(m: u64) -> bool {
        m >> 63 != 0
    }
    /// Carry-less multiplication by all ones XORs every shift of `m`.
    #[inline(always)]
    unsafe fn prefix_xor(m: u64) -> u64 {
        unsafe {
            let product = _mm_clmulepi64_si128::<0>(_mm_set_epi64x(0, m as i64), _mm_set1_epi8(-1));
            _mm_cvtsi128_si64(product) as u64
        }
    }
    #[inline(always)]
    unsafe fn any_lane(v: __m512i) -> bool {
        unsafe { Self::bits(v) != 0 }
    }
    #[inline(always)]
    unsafe fn bits(v: __m512i) -> u64 {
        unsafe { _mm512_test_epi8_mask(v, v) }
    }
    /// `vpcompressb` moves the matches of all 64 lanes together. Their positions
    /// are then written 8 at a time. Only the number of these steps is a branch.
    #[inline(always)]
    unsafe fn emit(v: __m512i, base: usize, out: &mut Sink<'_>) {
        // SAFETY: fewer than 64 matches precede each step, in steps of 8. So it
        // reads 8 of the 64 numbers and writes 8 of the 64 reserved places.
        unsafe {
            let bits = Self::bits(v);
            if bits == 0 {
                return;
            }
            let (positions, targets) = out.reserve(Self::WIDTH);
            Self::store(targets, _mm512_maskz_compress_epi8(bits, v));
            let mut numbers = [0u8; MAX_WIDTH];
            let packed = _mm512_maskz_compress_epi8(bits, Self::load(NUMBERS.as_ptr()));
            Self::store(numbers.as_mut_ptr(), packed);
            let count = bits.count_ones() as usize;
            let base = _mm512_set1_epi64(base as i64);
            let mut n = 0;
            while n < count {
                let eight = _mm_loadl_epi64(numbers.as_ptr().add(n).cast());
                let eight = _mm512_add_epi64(base, _mm512_cvtepu8_epi64(eight));
                _mm512_storeu_si512(positions.add(n).cast(), eight);
                n += 8;
            }
            out.advance(count);
        }
    }
}

/// The number of each lane.
static NUMBERS: [u8; MAX_WIDTH] = {
    let mut numbers = [0; MAX_WIDTH];
    let mut i = 0;
    while i < MAX_WIDTH {
        numbers[i] = i as u8;
        i += 1;
    }
    numbers
};
