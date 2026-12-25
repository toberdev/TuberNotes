//! The pens' C functions (behavior.md, section 9).
//!
//! A panic in one of these ends the program, which is what a misuse must do.
//!
//! # Safety
//!
//! The same for all of them: a stroke is one that `ink_stroke_begin` or
//! `ink_stroke_begin_brush` returned and that is not freed yet, used by one
//! thread at a time; a list is as long as the count beside it, and may be null
//! when that is 0; a place for a count can be written to.
#![allow(clippy::missing_safety_doc, reason = "said once, above")]

use crate::curve::{stroke_curve, stroke_mesh};
use crate::geometry::{InkKnot, InkVertex};
use crate::pen::{InkPenKind, InkPenSettings, POINTS_PER_MM};
use crate::record::{InkBrush, InkPoint};
use crate::stroke::{InkSample, InkStroke};

/// A list that came from C.
unsafe fn list<'a, T>(items: *const T, count: usize) -> &'a [T] {
    if count == 0 {
        return &[];
    }
    assert!(!items.is_null(), "a null list of {count}");
    unsafe { std::slice::from_raw_parts(items, count) }
}

/// The stroke behind a pointer that came from C.
unsafe fn open<'a>(stroke: *mut InkStroke) -> &'a mut InkStroke {
    unsafe { stroke.as_mut() }.expect("a null stroke")
}

/// Hands a list the stroke keeps to C.
unsafe fn lend<T>(items: &[T], count: *mut usize) -> *const T {
    assert!(!count.is_null(), "nowhere to put the count");
    unsafe { *count = items.len() };
    items.as_ptr()
}

/// Gives a list away to C, to be freed by the function made for it.
unsafe fn give<T>(items: Vec<T>, count: *mut usize) -> *mut T {
    let items = Box::leak(items.into_boxed_slice());
    unsafe { lend(items, count) };
    items.as_mut_ptr()
}

/// Takes back a list `give` gave away.
unsafe fn take_back<T>(items: *mut T, count: usize) {
    assert!(!items.is_null(), "freeing a null list");
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(items, count)) });
}

#[unsafe(no_mangle)]
pub extern "C" fn ink_points_per_mm() -> f32 {
    POINTS_PER_MM
}

#[unsafe(no_mangle)]
pub extern "C" fn ink_pen_defaults(kind: u32) -> InkPenSettings {
    InkPenSettings::defaults(InkPenKind::from_raw(kind))
}

#[unsafe(no_mangle)]
pub extern "C" fn ink_pen_width_preset(kind: u32, index: usize) -> f32 {
    InkPenKind::from_raw(kind).width_presets()[index]
}

#[unsafe(no_mangle)]
pub extern "C" fn ink_pen_settings(kind: u32) -> u32 {
    InkPenKind::from_raw(kind).settings()
}

/// Begins a stroke with a page's brush, in the version the brush says.
#[unsafe(no_mangle)]
pub extern "C" fn ink_stroke_begin_brush(brush: InkBrush) -> *mut InkStroke {
    Box::into_raw(Box::new(InkStroke::new(brush.style())))
}

/// Begins a stroke with a pen's settings, in the newest version.
#[unsafe(no_mangle)]
pub extern "C" fn ink_stroke_begin(settings: InkPenSettings) -> *mut InkStroke {
    Box::into_raw(Box::new(InkStroke::new(settings.style())))
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_add(
    stroke: *mut InkStroke,
    samples: *const InkSample,
    count: usize,
) {
    unsafe { open(stroke).add(list(samples, count)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_add_expecting(
    stroke: *mut InkStroke,
    samples: *const InkSample,
    estimated: *const bool,
    count: usize,
) {
    unsafe { open(stroke).add_expecting(list(samples, count), list(estimated, count)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_update_force(stroke: *mut InkStroke, index: usize, force: f32) {
    unsafe { open(stroke) }.update_force(index, force)
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_predict(
    stroke: *mut InkStroke,
    samples: *const InkSample,
    count: usize,
) {
    unsafe { open(stroke).predict(list(samples, count)) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_finish(stroke: *mut InkStroke) {
    unsafe { open(stroke) }.finish()
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_stable(
    stroke: *mut InkStroke,
    count: *mut usize,
) -> *const InkVertex {
    unsafe { lend(open(stroke).stable(), count) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_tail(
    stroke: *mut InkStroke,
    count: *mut usize,
) -> *const InkVertex {
    unsafe { lend(open(stroke).tail(), count) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_points(
    stroke: *mut InkStroke,
    count: *mut usize,
) -> *const InkPoint {
    unsafe { lend(open(stroke).points(), count) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_knots(
    stroke: *mut InkStroke,
    count: *mut usize,
) -> *const InkKnot {
    unsafe { lend(open(stroke).kept(), count) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_stroke_free(stroke: *mut InkStroke) {
    assert!(!stroke.is_null(), "a null stroke");
    drop(unsafe { Box::from_raw(stroke) });
}

/// The triangles of a finished line, from its guide points. Free them with
/// `ink_vertices_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_mesh(
    kind: u32,
    version: u32,
    knots: *const InkKnot,
    count: usize,
    out: *mut usize,
) -> *mut InkVertex {
    let mut mesh = Vec::new();
    unsafe {
        stroke_mesh(
            InkPenKind::from_raw(kind),
            version,
            list(knots, count),
            &mut mesh,
        );
        give(mesh, out)
    }
}

/// The points of a finished line, from its guide points. Free them with
/// `ink_knots_free`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve(
    kind: u32,
    version: u32,
    knots: *const InkKnot,
    count: usize,
    out: *mut usize,
) -> *mut InkKnot {
    let mut curve = Vec::new();
    unsafe {
        stroke_curve(
            InkPenKind::from_raw(kind),
            version,
            list(knots, count),
            &mut curve,
        );
        give(curve, out)
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_vertices_free(vertices: *mut InkVertex, count: usize) {
    unsafe { take_back(vertices, count) }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_knots_free(knots: *mut InkKnot, count: usize) {
    unsafe { take_back(knots, count) }
}
