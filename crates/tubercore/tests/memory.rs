//! Once a stroke's memory has grown, a frame asks for no more (behavior.md,
//! section 8, "Speed").

mod common;
use common::*;
use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use tubercore::InkSample;

thread_local!(static ASKED: Cell<usize> = const { Cell::new(0) });

struct Counting;

unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ASKED.set(ASKED.get() + 1);
        unsafe { System.alloc(layout) }
    }
    unsafe fn dealloc(&self, at: *mut u8, layout: Layout) {
        unsafe { System.dealloc(at, layout) }
    }
    unsafe fn realloc(&self, at: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        ASKED.set(ASKED.get() + 1);
        unsafe { System.realloc(at, layout, size) }
    }
}

#[global_allocator]
static COUNTING: Counting = Counting;

#[test]
fn frames_ask_for_no_more_memory_but_for_the_strokes_own_lists() {
    for version in 1..=4 {
        for kind in [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER] {
            let samples = circling(6000);
            let estimated = [version > 1; 2];
            let mut stroke = begin(pen(kind, version));
            let mut asked = Vec::new();
            for (i, pair) in samples.chunks(2).enumerate() {
                let before = ASKED.get();
                if version > 1 && i >= 5 {
                    stroke.update_force(2 * i - 10, 0.35);
                }
                stroke.add_expecting(pair, &estimated);
                stroke.predict(&[InkSample {
                    x: pair[1].x + 0.5,
                    ..pair[1]
                }]);
                stroke.stable();
                stroke.tail();
                if ASKED.get() > before {
                    asked.push(i);
                }
            }
            // The kept samples, their widths and the settled ink have to grow,
            // each by doubling. From 1,500 samples to 6,000 that is twice for
            // each of the stroke's nine lists, and nothing on any other frame.
            let late = asked.iter().filter(|&&i| i >= 750).count();
            assert!(
                late <= 18,
                "version {version}, pen {kind}: {late} frames asked for memory"
            );
        }
    }
}
