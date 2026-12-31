//! 64-bit Arm: 16 lanes. Truth values are lanes of 0xFF or 0x00.

use std::arch::aarch64::*;

use super::Simd;
use crate::matches::Matches;
use crate::plan::{Group, Plan};

pub(crate) struct Neon;

/// # Safety
/// The CPU must support NEON, and `plan` must be built for 16-byte vectors.
#[target_feature(enable = "neon")]
pub(super) unsafe fn find(plan: &Plan, data: &[u8], matches: &mut Matches) {
    // SAFETY: forwarded.
    unsafe { super::scan::<Neon>(plan, data, matches) }
}

// SAFETY of the bodies below: the trait's contract provides NEON, and `load`,
// `store` and `lookup` access 16 bytes that the caller or `Group` provides.
impl Simd for Neon {
    const WIDTH: usize = 16;
    const BITS_PER_LANE: u32 = 4;
    type V = uint8x16_t;
    type M = uint8x16_t;

    #[inline(always)]
    unsafe fn load(p: *const u8) -> uint8x16_t {
        unsafe { vld1q_u8(p) }
    }
    #[inline(always)]
    unsafe fn store(p: *mut u8, v: uint8x16_t) {
        unsafe { vst1q_u8(p, v) }
    }
    #[inline(always)]
    unsafe fn splat(b: u8) -> uint8x16_t {
        unsafe { vdupq_n_u8(b) }
    }
    #[inline(always)]
    unsafe fn or(a: uint8x16_t, b: uint8x16_t) -> uint8x16_t {
        unsafe { vorrq_u8(a, b) }
    }
    /// `vqtbl1q_u8` yields zero for indices above 15, so raw values beyond the
    /// clean table are removed by the lookup itself.
    #[inline(always)]
    unsafe fn lookup(v: uint8x16_t, group: &Group) -> uint8x16_t {
        unsafe {
            let lo = vqtbl1q_u8(vld1q_u8(group.lo.as_ptr()), vandq_u8(v, vdupq_n_u8(15)));
            let hi = vqtbl1q_u8(vld1q_u8(group.hi.as_ptr()), vshrq_n_u8::<4>(v));
            vqtbl1q_u8(vld1q_u8(group.clean.as_ptr()), vandq_u8(lo, hi))
        }
    }
    #[inline(always)]
    unsafe fn eq(a: uint8x16_t, b: uint8x16_t) -> uint8x16_t {
        unsafe { vceqq_u8(a, b) }
    }
    #[inline(always)]
    unsafe fn within(v: uint8x16_t, lo: uint8x16_t, hi: uint8x16_t) -> uint8x16_t {
        unsafe { vandq_u8(vcgeq_u8(v, lo), vcleq_u8(v, hi)) }
    }
    #[inline(always)]
    unsafe fn ascii(v: uint8x16_t) -> uint8x16_t {
        unsafe { vcltq_u8(v, vdupq_n_u8(0x80)) }
    }
    #[inline(always)]
    unsafe fn both(a: uint8x16_t, b: uint8x16_t) -> uint8x16_t {
        unsafe { vandq_u8(a, b) }
    }
    #[inline(always)]
    unsafe fn either(a: uint8x16_t, b: uint8x16_t) -> uint8x16_t {
        unsafe { vorrq_u8(a, b) }
    }
    #[inline(always)]
    unsafe fn not(m: uint8x16_t) -> uint8x16_t {
        unsafe { vmvnq_u8(m) }
    }
    #[inline(always)]
    unsafe fn keep(m: uint8x16_t, v: uint8x16_t) -> uint8x16_t {
        unsafe { vandq_u8(m, v) }
    }
    #[inline(always)]
    unsafe fn all(m: uint8x16_t) -> bool {
        unsafe { vminvq_u8(m) != 0 }
    }
    #[inline(always)]
    unsafe fn any(m: uint8x16_t) -> bool {
        unsafe { vmaxvq_u8(m) != 0 }
    }
    #[inline(always)]
    unsafe fn last(m: uint8x16_t) -> bool {
        unsafe { vgetq_lane_u8::<15>(m) != 0 }
    }
    /// Hillis-Steele: after shifts by 1, 2, 4 and 8 lanes every lane has
    /// combined all lanes before it.
    #[inline(always)]
    unsafe fn prefix_xor(m: uint8x16_t) -> uint8x16_t {
        unsafe {
            let zero = vdupq_n_u8(0);
            let m = veorq_u8(m, vextq_u8::<15>(zero, m));
            let m = veorq_u8(m, vextq_u8::<14>(zero, m));
            let m = veorq_u8(m, vextq_u8::<12>(zero, m));
            veorq_u8(m, vextq_u8::<8>(zero, m))
        }
    }
    /// Narrowing 16-bit pairs by 4 leaves one nibble per lane.
    #[inline(always)]
    unsafe fn bits(v: uint8x16_t) -> u64 {
        unsafe {
            let nonzero = vreinterpretq_u16_u8(vtstq_u8(v, v));
            let nibbles = vreinterpret_u64_u8(vshrn_n_u16::<4>(nonzero));
            vget_lane_u64::<0>(nibbles) & 0x1111_1111_1111_1111
        }
    }
}
