//! x86-64 with AVX2: 32 lanes. Truth values are lanes of 0xFF or 0x00.

use std::arch::x86_64::*;

use super::Simd;
use crate::matches::Matches;
use crate::plan::{Group, Plan};

pub(crate) struct Avx2;

/// # Safety
/// The CPU must support AVX2, and `plan` must be built for 32-byte vectors.
#[target_feature(enable = "avx2")]
pub(super) unsafe fn find(plan: &Plan, data: &[u8], matches: &mut Matches) {
    // SAFETY: forwarded.
    unsafe { super::scan::<Avx2>(plan, data, matches) }
}

/// Moves lanes up by `16 - N` across the whole vector, filling with zero.
///
/// # Safety
/// The CPU must support AVX2.
#[inline(always)]
unsafe fn up<const N: i32>(v: __m256i) -> __m256i {
    // SAFETY: forwarded.
    unsafe { _mm256_alignr_epi8::<N>(v, _mm256_permute2x128_si256::<0x08>(v, v)) }
}

// SAFETY of the bodies below: the trait's contract provides AVX2, and `load`,
// `store` and `lookup` access 32 bytes that the caller or `Group` provides.
impl Simd for Avx2 {
    const WIDTH: usize = 32;
    const BITS_PER_LANE: u32 = 1;
    type V = __m256i;
    type M = __m256i;

    #[inline(always)]
    unsafe fn load(p: *const u8) -> __m256i {
        unsafe { _mm256_loadu_si256(p.cast()) }
    }
    #[inline(always)]
    unsafe fn store(p: *mut u8, v: __m256i) {
        unsafe { _mm256_storeu_si256(p.cast(), v) }
    }
    #[inline(always)]
    unsafe fn splat(b: u8) -> __m256i {
        unsafe { _mm256_set1_epi8(b as i8) }
    }
    #[inline(always)]
    unsafe fn or(a: __m256i, b: __m256i) -> __m256i {
        unsafe { _mm256_or_si256(a, b) }
    }
    /// The clean table has 32 entries, but `vpshufb` indexes 16. It is looked
    /// up in two halves; adding 0x70 with saturation sets bit 7, which makes
    /// `vpshufb` yield zero, for every index outside the half.
    #[inline(always)]
    unsafe fn lookup(v: __m256i, group: &Group) -> __m256i {
        unsafe {
            let low = _mm256_set1_epi8(15);
            let bias = _mm256_set1_epi8(0x70);
            let lo = _mm256_shuffle_epi8(Self::load(group.lo.as_ptr()), _mm256_and_si256(v, low));
            let hi = _mm256_shuffle_epi8(
                Self::load(group.hi.as_ptr()),
                _mm256_and_si256(_mm256_srli_epi16::<4>(v), low),
            );
            let raw = _mm256_and_si256(lo, hi);
            let upper = _mm256_sub_epi8(raw, _mm256_set1_epi8(16));
            _mm256_or_si256(
                _mm256_shuffle_epi8(
                    Self::load(group.clean.as_ptr()),
                    _mm256_adds_epu8(raw, bias),
                ),
                _mm256_shuffle_epi8(
                    Self::load(group.clean.as_ptr().add(32)),
                    _mm256_adds_epu8(upper, bias),
                ),
            )
        }
    }
    #[inline(always)]
    unsafe fn eq(a: __m256i, b: __m256i) -> __m256i {
        unsafe { _mm256_cmpeq_epi8(a, b) }
    }
    #[inline(always)]
    unsafe fn within(v: __m256i, lo: __m256i, hi: __m256i) -> __m256i {
        unsafe {
            _mm256_and_si256(
                _mm256_cmpeq_epi8(_mm256_max_epu8(v, lo), v),
                _mm256_cmpeq_epi8(_mm256_min_epu8(v, hi), v),
            )
        }
    }
    /// Signed comparison: bytes from 0x80 are negative.
    #[inline(always)]
    unsafe fn ascii(v: __m256i) -> __m256i {
        unsafe { _mm256_cmpgt_epi8(v, _mm256_set1_epi8(-1)) }
    }
    #[inline(always)]
    unsafe fn both(a: __m256i, b: __m256i) -> __m256i {
        unsafe { _mm256_and_si256(a, b) }
    }
    #[inline(always)]
    unsafe fn either(a: __m256i, b: __m256i) -> __m256i {
        unsafe { _mm256_or_si256(a, b) }
    }
    #[inline(always)]
    unsafe fn not(m: __m256i) -> __m256i {
        unsafe { _mm256_xor_si256(m, _mm256_set1_epi8(-1)) }
    }
    #[inline(always)]
    unsafe fn keep(m: __m256i, v: __m256i) -> __m256i {
        unsafe { _mm256_and_si256(m, v) }
    }
    #[inline(always)]
    unsafe fn all(m: __m256i) -> bool {
        unsafe { _mm256_movemask_epi8(m) == -1 }
    }
    #[inline(always)]
    unsafe fn any(m: __m256i) -> bool {
        unsafe { _mm256_movemask_epi8(m) != 0 }
    }
    #[inline(always)]
    unsafe fn last(m: __m256i) -> bool {
        unsafe { _mm256_movemask_epi8(m) < 0 }
    }
    /// Hillis-Steele over 32 lanes.
    #[inline(always)]
    unsafe fn prefix_xor(m: __m256i) -> __m256i {
        unsafe {
            let m = _mm256_xor_si256(m, up::<15>(m));
            let m = _mm256_xor_si256(m, up::<14>(m));
            let m = _mm256_xor_si256(m, up::<12>(m));
            let m = _mm256_xor_si256(m, up::<8>(m));
            _mm256_xor_si256(m, _mm256_permute2x128_si256::<0x08>(m, m))
        }
    }
    #[inline(always)]
    unsafe fn bits(v: __m256i) -> u64 {
        unsafe {
            let zero = _mm256_cmpeq_epi8(v, _mm256_setzero_si256());
            !_mm256_movemask_epi8(zero) as u32 as u64
        }
    }
}
