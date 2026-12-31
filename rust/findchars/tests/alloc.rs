//! PERF-008: scanning into warm storage does not allocate.
//!
//! A separate test binary, because it replaces the global allocator.

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;

use findchars::{Engine, Matches};

thread_local!(static COUNT: Cell<usize> = const { Cell::new(0) });

struct Counting;

// SAFETY: forwards to the system allocator.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        COUNT.set(COUNT.get() + 1);
        unsafe { System.alloc(layout) }
    }
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { System.dealloc(ptr, layout) }
    }
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        COUNT.set(COUNT.get() + 1);
        unsafe { System.realloc(ptr, layout, size) }
    }
}

#[global_allocator]
static ALLOCATOR: Counting = Counting;

#[test]
fn perf_008_no_allocation_when_warm() {
    let engine = Engine::builder()
        .bytes("comma", b",")
        .char("eacute", 'é')
        .bytes("quote", b"\"")
        .suppress_quoted("quote")
        .build()
        .unwrap();
    let data = "a,é\"x,\",".repeat(10_000);
    let mut matches = Matches::new();
    engine.find(data.as_bytes(), &mut matches);
    let before = COUNT.get();
    engine.find(data.as_bytes(), &mut matches);
    engine.find(&data.as_bytes()[..777], &mut matches);
    assert_eq!(COUNT.get(), before);
}
