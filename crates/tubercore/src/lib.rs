//! TuberNotes' ink: what the Pencil sends goes in, triangles come out; and
//! everything a page does with a stroke after that.
//!
//! Plain arithmetic, with no Apple type and no GPU. The iPad app feeds samples
//! in and draws the triangles out with Metal; another platform would do the
//! same with its own input and GPU, and draw the same pens from the same
//! settings.
//!
//! The pens are written from `Docs/Pens/behavior.md` and
//! `Docs/Pens/numbers.md` alone. "Section 4" in a comment there is a section
//! of the first, a letter such as `D₁` is a number in the second, and [6] is
//! one of the sources the first lists at its end. A sample's way through them:
//!
//! - `record.rs` rounds it to what the page keeps
//! - `pen.rs` says what the pen's settings come to, in each brush version
//! - `stroke.rs` gives it a width and a place on the smoothed line, carries the
//!   line on to the nib, tapers the ends, and says what ink has settled
//! - `average.rs` says which samples a smoothed place is the mean of
//! - `curve.rs` turns the smoothed line's points into discs along a curve
//! - `dash.rs` says which stretches of a dashed or dotted line have ink
//! - `mesh.rs` turns the discs into triangles
//! - `ffi.rs` is the same for callers in C
//!
//! The output is in two lists, so a frame never does settled work again: the
//! stable one only grows, and the app uploads only its new end; the tail is
//! small, and replaced whole. A stroke is the union of its discs and the joins
//! between them. The ink is opaque, so where they overlap nothing shows.
//!
//! A page keeps each stroke's brush version, and every version is drawn by its
//! own pens for good.

use std::f32::consts::TAU;

mod average;
mod curve;
pub use curve::{stroke_curve, stroke_mesh};
mod dash;
pub use dash::InkLine;
mod ffi;
pub use ffi::*;
mod geometry;
pub use geometry::{InkKnot, InkSweep, InkVertex};
use geometry::{distance, distance_to_segment};
mod mesh;
mod pen;
pub use pen::{
    INK_SETTING_PRESSURE_SENSITIVITY, INK_SETTING_STABILIZATION, INK_SETTING_TIP_FLATNESS, INK_SETTING_TIP_SHARPNESS, InkPenKind,
    InkPenSettings, InkPenStyle, ORDINARY_FORCE, POINTS_PER_MM,
};
mod stroke;
pub use stroke::{InkSample, InkStroke};

mod appearance;
pub use appearance::*;
mod fill;
pub use fill::*;
mod mask;
pub use mask::*;
mod photo_colors;
pub use photo_colors::*;
mod record;
pub use record::*;
mod shape;
pub use shape::*;
pub mod log;

#[cfg(test)]
mod as_before;

/// A record's pieces of ink, and what carves them, held for the C
/// boundary.
pub struct InkPieces {
    pub(crate) shape: InkShape,
}

// MARK: C boundary
//
// The app holds a record's pieces as an opaque pointer. Every function asserts
// its pointer is not null, and a failed assert aborts (panic = "abort"), so a
// misuse traps at the call rather than corrupting memory.

/// # Safety
/// `pieces` came from `ink_record_pieces` or `ink_curve_shape` and is not
/// yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_count(pieces: *const InkPieces) -> usize {
    assert!(!pieces.is_null(), "ink_pieces_count: pieces is null");
    unsafe { &*pieces }.shape.pieces.len()
}

/// One piece's knots, valid until the pieces are freed.
///
/// # Safety
/// As for `ink_pieces_count`; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_piece(pieces: *const InkPieces, index: usize, count: *mut usize) -> *const InkKnot {
    assert!(!pieces.is_null(), "ink_piece: pieces is null");
    assert!(!count.is_null(), "ink_piece: count is null");
    let pieces = &unsafe { &*pieces }.shape.pieces;
    assert!(index < pieces.len(), "there is no piece {index} of {}", pieces.len());
    unsafe { *count = pieces[index].len() };
    pieces[index].as_ptr()
}

/// What carves each knot of one piece, one entry a knot, valid until the
/// pieces are freed; null, with a count of 0, when no precise erase
/// reaches the stroke.
///
/// # Safety
/// As for `ink_piece`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_piece_cuts(pieces: *const InkPieces, index: usize, count: *mut usize) -> *const InkKnotCut {
    assert!(!pieces.is_null(), "ink_piece_cuts: pieces is null");
    assert!(!count.is_null(), "ink_piece_cuts: count is null");
    let shape = &unsafe { &*pieces }.shape;
    assert!(index < shape.pieces.len(), "there is no piece {index} of {}", shape.pieces.len());
    if shape.cuts.is_empty() {
        unsafe { *count = 0 };
        return std::ptr::null();
    }
    unsafe { *count = shape.cuts[index].len() };
    shape.cuts[index].as_ptr()
}

/// The capsules the knots' cuts index, or for a fill every one that cuts it,
/// valid until the pieces are freed;
/// null, with a count of 0, when there are none.
///
/// # Safety
/// As for `ink_pieces_count`; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_capsules(pieces: *const InkPieces, count: *mut usize) -> *const InkCapsule {
    assert!(!pieces.is_null(), "ink_pieces_capsules: pieces is null");
    assert!(!count.is_null(), "ink_pieces_capsules: count is null");
    let shape = &unsafe { &*pieces }.shape;
    let capsules = shape.area.as_ref().map_or(&shape.capsules, |area| &area.capsules);
    unsafe { *count = capsules.len() };
    if capsules.is_empty() { std::ptr::null() } else { capsules.as_ptr() }
}

/// Frees the shape's pieces, cuts and capsules once the caller has copied
/// them, keeping what `ink_curve_touches` reads; the shape then has no
/// pieces.
///
/// # Safety
/// As for `ink_pieces_count`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_release_lists(pieces: *mut InkPieces) {
    assert!(!pieces.is_null(), "ink_pieces_release_lists: pieces is null");
    let shape = &mut unsafe { &mut *pieces }.shape;
    shape.pieces = Vec::new();
    shape.cuts = Vec::new();
    shape.capsules = Vec::new();
}

/// # Safety
/// `pieces` came from `ink_record_pieces`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_free(pieces: *mut InkPieces) {
    assert!(!pieces.is_null(), "ink_pieces_free: pieces is null");
    drop(unsafe { Box::from_raw(pieces) });
}

unsafe fn slice<'a, T>(items: *const T, count: usize) -> &'a [T] {
    assert!(count > 0 && !items.is_null(), "{count} items behind {items:?}");
    unsafe { std::slice::from_raw_parts(items, count) }
}

unsafe fn boxed<T>(items: Vec<T>, count: *mut usize) -> *mut T {
    assert!(!count.is_null(), "an out count is null");
    let items = items.into_boxed_slice();
    unsafe { *count = items.len() };
    Box::into_raw(items) as *mut T
}

unsafe fn unbox<T>(items: *mut T, count: usize) {
    assert!(!items.is_null(), "freeing a null list");
    drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(items, count)) });
}
