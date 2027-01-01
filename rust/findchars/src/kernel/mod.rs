//! The scan loop, written once over a small set of vector operations.
//!
//! `lean/` proves the loop correct for any operations that satisfy the laws
//! stated on [`Simd`], and then proves those laws for each instruction set.
//! Changing a function here therefore requires rechecking its proof.

#[cfg(target_arch = "x86_64")]
mod avx2;
#[cfg(target_arch = "x86_64")]
mod avx512;
#[cfg(target_arch = "aarch64")]
mod neon;
mod portable;

use crate::filter::{Filter, FilterState};
use crate::matches::{Matches, Sink};
use crate::plan::{Group, Plan};

/// Widest vector of any backend.
pub(crate) const MAX_WIDTH: usize = 64;
/// Longest UTF-8 sequence.
const MAX_ROUNDS: usize = 4;

/// The instruction set an engine scans with.
///
/// [`EngineBuilder::build`](crate::EngineBuilder::build) picks the fastest one
/// the CPU supports; you only need this type to force another one in tests.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[non_exhaustive]
pub enum Backend {
    /// x86-64 with AVX-512 BW, VBMI and VBMI2: 64 bytes at a time.
    Avx512,
    /// x86-64 with AVX2: 32 bytes at a time.
    Avx2,
    /// 64-bit Arm: 16 bytes at a time.
    Neon,
    /// No SIMD instructions: 16 bytes at a time, on every CPU.
    Portable,
}

impl Backend {
    /// All backends, fastest first.
    pub const ALL: [Self; 4] = [Self::Avx512, Self::Avx2, Self::Neon, Self::Portable];

    /// The fastest backend this CPU supports.
    pub fn detect() -> Self {
        Self::ALL
            .into_iter()
            .find(|b| b.is_supported())
            .unwrap_or(Self::Portable)
    }

    /// Whether this CPU can run the backend. Checks every feature it uses.
    pub fn is_supported(self) -> bool {
        match self {
            #[cfg(target_arch = "x86_64")]
            Self::Avx512 => {
                is_x86_feature_detected!("avx512f")
                    && is_x86_feature_detected!("avx512bw")
                    && is_x86_feature_detected!("avx512vbmi")
                    && is_x86_feature_detected!("avx512vbmi2")
                    && is_x86_feature_detected!("pclmulqdq")
                    && is_x86_feature_detected!("popcnt")
            }
            #[cfg(target_arch = "x86_64")]
            Self::Avx2 => is_x86_feature_detected!("avx2"),
            #[cfg(target_arch = "aarch64")]
            Self::Neon => std::arch::is_aarch64_feature_detected!("neon"),
            Self::Portable => true,
            #[allow(unreachable_patterns)]
            _ => false,
        }
    }

    /// Bytes per vector.
    pub fn width(self) -> usize {
        match self {
            Self::Avx512 => 64,
            Self::Avx2 => 32,
            Self::Neon | Self::Portable => 16,
        }
    }
}

/// Scans `data` with `backend`.
///
/// # Safety
/// `backend.is_supported()` must be true, and `plan` built for its width.
pub(crate) unsafe fn find(backend: Backend, plan: &Plan, data: &[u8], matches: &mut Matches) {
    debug_assert!(backend.is_supported() && plan.width == backend.width());
    // SAFETY: the caller guarantees that the CPU has the backend's features.
    unsafe {
        match backend {
            #[cfg(target_arch = "x86_64")]
            Backend::Avx512 => avx512::find(plan, data, matches),
            #[cfg(target_arch = "x86_64")]
            Backend::Avx2 => avx2::find(plan, data, matches),
            #[cfg(target_arch = "aarch64")]
            Backend::Neon => neon::find(plan, data, matches),
            _ => scan::<portable::Portable>(plan, data, matches),
        }
    }
}

/// Vector operations of one instruction set.
///
/// `V` holds `WIDTH` bytes. `M` holds one truth value per lane. All methods are
/// `inline(always)`, so they compile with the features of the `find` function
/// that instantiates [`scan`].
///
/// # Safety
/// Methods may only run on a CPU with the instruction set's features.
pub(crate) trait Simd {
    const WIDTH: usize;
    type V: Copy;
    type M: Copy;

    /// Reads `WIDTH` bytes; lane `i` is `p[i]`. No alignment needed.
    unsafe fn load(p: *const u8) -> Self::V;
    /// Writes lane `i` to `p[i]`. No alignment needed.
    unsafe fn store(p: *mut u8, v: Self::V);
    unsafe fn splat(b: u8) -> Self::V;
    unsafe fn or(a: Self::V, b: Self::V) -> Self::V;
    /// Lane `b` becomes `clean[(lo[b & 15] & hi[b >> 4])]`, for a group that
    /// passed the table check at this width.
    unsafe fn lookup(v: Self::V, group: &Group) -> Self::V;

    unsafe fn eq(a: Self::V, b: Self::V) -> Self::M;
    /// `lo <= v && v <= hi`, unsigned.
    unsafe fn within(v: Self::V, lo: Self::V, hi: Self::V) -> Self::M;
    /// Lanes below 0x80.
    unsafe fn ascii(v: Self::V) -> Self::M;
    unsafe fn both(a: Self::M, b: Self::M) -> Self::M;
    unsafe fn either(a: Self::M, b: Self::M) -> Self::M;
    unsafe fn not(m: Self::M) -> Self::M;
    /// `v` where `m` holds, zero elsewhere.
    unsafe fn keep(m: Self::M, v: Self::V) -> Self::V;
    unsafe fn all(m: Self::M) -> bool;
    unsafe fn any(m: Self::M) -> bool;
    /// The truth value of the last lane.
    unsafe fn last(m: Self::M) -> bool;
    /// Lane `i` becomes `m[0] ^ m[1] ^ … ^ m[i]`.
    unsafe fn prefix_xor(m: Self::M) -> Self::M;

    /// Whether any lane is not zero. May be cheaper than [`bits`](Self::bits).
    unsafe fn any_lane(v: Self::V) -> bool;
    /// Bit `i` is set exactly when lane `i` is not zero.
    unsafe fn bits(v: Self::V) -> u64;
    /// Appends the non-zero lanes of `v`, whose lane 0 is at offset `base`.
    ///
    /// How many there are is hard to predict, so writing should not branch on it.
    unsafe fn emit(v: Self::V, base: usize, out: &mut Sink<'_>);
}

/// Moving matches together with the table [`PACK`], 8 lanes at a time.
///
/// # Safety
/// As for [`Simd`].
pub(crate) trait Pack: Simd {
    type Eight: Copy;
    /// The 8 lanes of `v` from lane `8 * k`.
    unsafe fn eight(v: Self::V, k: usize) -> Self::Eight;
    /// Writes a match for each bit `i` set in `mask`, in ascending order, at
    /// position `base + i` with the target in lane `i`. Always writes 8 of each;
    /// those after the last match have no meaning.
    ///
    /// `positions` and `targets` must be writable for 8 elements, and `mask`
    /// below 256.
    unsafe fn pack(
        lanes: Self::Eight,
        mask: usize,
        base: usize,
        positions: *mut usize,
        targets: *mut u8,
    );
}

/// [`Simd::emit`] for instruction sets with [`Pack`].
///
/// # Safety
/// The CPU must support `S`.
#[inline(always)]
unsafe fn emit_packed<S: Pack>(v: S::V, base: usize, out: &mut Sink<'_>) {
    // SAFETY: before each `pack`, `n` is at most the number of lanes before it.
    // So the 8 places it writes are among the WIDTH reserved ones.
    unsafe {
        if !S::any_lane(v) {
            return;
        }
        let bits = S::bits(v);
        let (positions, targets) = out.reserve(S::WIDTH);
        let mut n = 0;
        for k in 0..S::WIDTH / 8 {
            let mask = (bits >> (8 * k)) as usize & 0xFF;
            S::pack(
                S::eight(v, k),
                mask,
                base + 8 * k,
                positions.add(n),
                targets.add(n),
            );
            n += COUNT[mask] as usize;
        }
        out.advance(n);
    }
}

/// `PACK[mask]` starts with the numbers of the bits set in `mask`, ascending.
static PACK: [[u8; 8]; 256] = {
    let mut table = [[0; 8]; 256];
    let mut mask = 0;
    while mask < 256 {
        let (mut bit, mut n) = (0, 0);
        while bit < 8 {
            if mask >> bit & 1 != 0 {
                table[mask][n] = bit;
                n += 1;
            }
            bit += 1;
        }
        mask += 1;
    }
    table
};

/// The number of bits set. Arm has no instruction for it on integer registers.
static COUNT: [u8; 256] = {
    let mut table = [0; 256];
    let mut mask = 0;
    while mask < 256 {
        table[mask] = (mask as u8).count_ones() as u8;
        mask += 1;
    }
    table
};

/// `VALID[MAX_WIDTH - n..]` starts with `n` bytes of 0xFF, then zeroes.
static VALID: [u8; 2 * MAX_WIDTH] = {
    let mut mask = [0; 2 * MAX_WIDTH];
    let mut i = 0;
    while i < MAX_WIDTH {
        mask[i] = 0xFF;
        i += 1;
    }
    mask
};

/// Finds all matches ([ENGINE-001]).
///
/// # Safety
/// The CPU must support `S`, and `plan` must be built for `S::WIDTH`.
#[inline(always)]
unsafe fn scan<S: Simd>(plan: &Plan, data: &[u8], matches: &mut Matches) {
    let mut out = matches.sink();
    let mut state: FilterState = [0; 8];
    let len = data.len();
    // Round r reads r bytes ahead, up to `lookahead` for the last round.
    let lookahead = plan.rounds.len().saturating_sub(1);
    let mut at = 0;

    // SAFETY: `at + WIDTH + lookahead <= len`, so all reads of `chunk` are
    // inside `data`.
    unsafe {
        while len - at >= S::WIDTH + lookahead {
            let found = chunk::<S>(plan, data.as_ptr().add(at));
            let found = filter::<S>(plan, found, S::WIDTH, &mut state);
            S::emit(found, at, &mut out);
            at += S::WIDTH;
        }
    }

    // The rest runs from a zero-padded copy. Lanes past the input are cleared,
    // because zero may itself be a target.
    while at < len {
        let rest = &data[at..];
        let mut padded = [0u8; MAX_WIDTH + MAX_ROUNDS];
        let copied = rest.len().min(S::WIDTH + lookahead);
        padded[..copied].copy_from_slice(&rest[..copied]);
        let valid = rest.len().min(S::WIDTH);
        // SAFETY: `padded` holds WIDTH + lookahead bytes, and
        // `VALID[MAX_WIDTH - valid..]` at least MAX_WIDTH.
        unsafe {
            let found = chunk::<S>(plan, padded.as_ptr());
            let mask = S::load(VALID.as_ptr().add(MAX_WIDTH - valid));
            let found = S::keep(S::eq(mask, S::splat(0xFF)), found);
            let found = filter::<S>(plan, found, valid, &mut state);
            S::emit(found, at, &mut out);
        }
        at += valid;
    }
    out.finish();
}

/// The stored identity of the target matching at each lane, or zero.
///
/// # Safety
/// As for [`scan`], and `p` must be readable for `WIDTH + lookahead` bytes.
#[inline(always)]
unsafe fn chunk<S: Simd>(plan: &Plan, p: *const u8) -> S::V {
    // SAFETY: round r reads WIDTH bytes at p + r, and r <= lookahead.
    unsafe {
        let input = S::load(p);
        let first = round::<S>(plan, 0, input);
        let mut found = first;

        if !plan.chars.is_empty() {
            let ascii = S::ascii(input);
            if !S::all(ascii) {
                // Lookups at bytes >= 0x80 only serve the comparisons below.
                found = S::keep(ascii, first);
                let mut rounds = [first; MAX_ROUNDS];
                for (r, slot) in rounds
                    .iter_mut()
                    .enumerate()
                    .take(plan.rounds.len())
                    .skip(1)
                {
                    *slot = round::<S>(plan, r, S::load(p.add(r)));
                }
                for c in &plan.chars {
                    let mut gate = S::eq(rounds[0], S::splat(c.values[0]));
                    for r in 1..c.len {
                        gate = S::both(gate, S::eq(rounds[r], S::splat(c.values[r])));
                    }
                    found = S::or(found, S::keep(gate, S::splat(c.stored)));
                }
            }
        }

        for range in &plan.ranges {
            let inside = S::within(input, S::splat(range.from), S::splat(range.to));
            found = S::or(found, S::keep(inside, S::splat(range.stored)));
        }
        found
    }
}

/// # Safety
/// As for [`scan`].
#[inline(always)]
unsafe fn round<S: Simd>(plan: &Plan, r: usize, input: S::V) -> S::V {
    // SAFETY: forwarded.
    unsafe {
        let mut groups = plan.rounds[r].iter();
        let Some(first) = groups.next() else {
            return S::splat(0);
        };
        let mut found = S::lookup(input, first);
        for group in groups {
            found = S::or(found, S::lookup(input, group));
        }
        found
    }
}

/// # Safety
/// As for [`scan`].
#[inline(always)]
unsafe fn filter<S: Simd>(plan: &Plan, found: S::V, valid: usize, state: &mut FilterState) -> S::V {
    // SAFETY: forwarded; `lanes` holds MAX_WIDTH >= WIDTH bytes.
    unsafe {
        match &plan.filter {
            Filter::None => found,
            Filter::Quotes(quote) => {
                let quotes = S::eq(found, S::splat(*quote));
                if state[0] == 0 && !S::any(quotes) {
                    return found;
                }
                let mut inside = S::prefix_xor(quotes);
                if state[0] != 0 {
                    inside = S::not(inside);
                }
                state[0] = S::last(inside) as u64;
                S::keep(S::either(quotes, S::not(inside)), found)
            }
            Filter::Custom(filter) => {
                let mut lanes = [0u8; MAX_WIDTH];
                S::store(lanes.as_mut_ptr(), found);
                filter.apply(&mut lanes[..valid], state);
                S::load(lanes.as_ptr())
            }
        }
    }
}

#[cfg(test)]
pub(crate) mod laws;
