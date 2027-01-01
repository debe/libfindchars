//! 64-bit Arm: 16 lanes. Truth values are lanes of 0xFF or 0x00.

use std::arch::aarch64::*;

use super::{PACK, Pack, Simd, emit_packed};
use crate::matches::{Matches, Sink};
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
    #[inline(always)]
    unsafe fn any_lane(v: uint8x16_t) -> bool {
        unsafe { vmaxvq_u8(v) != 0 }
    }
    /// Gives each lane its own bit within 8, then adds neighbours three times.
    #[inline(always)]
    unsafe fn bits(v: uint8x16_t) -> u64 {
        unsafe {
            let weights = vreinterpretq_u8_u64(vdupq_n_u64(0x8040_2010_0804_0201));
            let sum = vandq_u8(vtstq_u8(v, v), weights);
            let sum = vpaddq_u8(sum, sum);
            let sum = vpaddq_u8(sum, sum);
            let sum = vpaddq_u8(sum, sum);
            vgetq_lane_u16::<0>(vreinterpretq_u16_u8(sum)) as u64
        }
    }
    #[inline(always)]
    unsafe fn emit(v: uint8x16_t, base: usize, out: &mut Sink<'_>) {
        // SAFETY: forwarded.
        unsafe { emit_packed::<Self>(v, base, out) }
    }
}

// SAFETY of the body below: as above, with the 8 elements from the contract.
impl Pack for Neon {
    type Eight = uint8x8_t;

    #[inline(always)]
    unsafe fn eight(v: uint8x16_t, k: usize) -> uint8x8_t {
        unsafe {
            if k == 0 {
                vget_low_u8(v)
            } else {
                vget_high_u8(v)
            }
        }
    }
    #[inline(always)]
    unsafe fn pack(
        lanes: uint8x8_t,
        mask: usize,
        base: usize,
        positions: *mut usize,
        targets: *mut u8,
    ) {
        unsafe {
            let index = vld1_u8(PACK[mask].as_ptr());
            vst1_u8(targets, vtbl1_u8(lanes, index));
            let base = vdupq_n_u64(base as u64);
            let index = vmovl_u8(index);
            let low = vmovl_u16(vget_low_u16(index));
            let high = vmovl_u16(vget_high_u16(index));
            let positions = positions.cast::<u64>();
            vst1q_u64(positions, vaddw_u32(base, vget_low_u32(low)));
            vst1q_u64(positions.add(2), vaddw_u32(base, vget_high_u32(low)));
            vst1q_u64(positions.add(4), vaddw_u32(base, vget_low_u32(high)));
            vst1q_u64(positions.add(6), vaddw_u32(base, vget_high_u32(high)));
        }
    }
}
