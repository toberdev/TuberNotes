//! A dashed or dotted line: which stretches of a line have ink
//! (behavior.md, section 10).
//!
//! The pattern is laid along the curve from the stroke's first point, and only
//! what came before a point decides it, so ink settles as the solid line's does
//! and the line drawn again has its dashes where they were.

use crate::geometry::{InkKnot, InkVertex};
use crate::mesh::{disc, join};

/// How a line is drawn along its length. The numbers are the page's.
#[repr(u32)]
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum InkLine {
    #[default]
    Solid = 0,
    Dashed = 1,
    Dotted = 2,
}

/// `I₁` and `I₂`: from one dash's first centre to its last, and to the next one's
/// first, in widths of the line. The ends are round, so a dash looks one width
/// longer than its first number and the gap after it one shorter.
const DASHES: (f32, f32) = (3.0, 7.0);
const DOTS: (f32, f32) = (0.0, 2.0);
/// `I₀`: the least width the pattern is measured in, in points, so the thinnest
/// line a page may hold is not a million dots.
const LEAST_WIDTH: f32 = 0.25;

impl InkLine {
    pub fn from_raw(raw: u32) -> Option<InkLine> {
        [InkLine::Solid, InkLine::Dashed, InkLine::Dotted].into_iter().find(|line| *line as u32 == raw)
    }
}

/// A walk along a line's discs that gives out the ones with ink.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Walk {
    line: InkLine,
    /// The pen's own width, in points.
    width: f32,
    /// The disc of the line it is at.
    at: Option<InkKnot>,
    /// How far into its dash and the gap after it that is, in widths.
    phase: f32,
    /// The last disc given out, which the next of the same dash is joined to.
    given: Option<InkKnot>,
}

impl Walk {
    pub fn new(line: InkLine, width: f32) -> Walk {
        Walk { line, width: width.max(LEAST_WIDTH), at: None, phase: 0.0, given: None }
    }

    /// Goes on to the line's next disc. `give` gets every disc with ink on the
    /// way, and whether it is the first of a dash.
    pub fn go(&mut self, next: InkKnot, mut give: impl FnMut(InkKnot, bool)) {
        let (on, every) = match self.line {
            InkLine::Solid => return give(next, self.at.replace(next).is_none()),
            InkLine::Dashed => DASHES,
            InkLine::Dotted => DOTS,
        };
        let Some(at) = self.at.replace(next) else {
            return give(next, true);
        };
        // By the pen's width and not the line's own, which the end taper changes
        // when the pen lifts: the dashes would move. No press doubles a line's
        // width, so the dots stay apart.
        let far = at.distance(next) / self.width;
        let mut gone = 0.0;
        loop {
            let is_dash = self.phase < on;
            let rest = if is_dash { on } else { every } - self.phase;
            if far - gone < rest {
                self.phase += far - gone;
                if is_dash {
                    give(next, false);
                }
                return;
            }
            gone += rest;
            let turn = at.toward(next, (gone / far).min(1.0));
            self.phase = if is_dash { on } else { 0.0 };
            give(turn, !is_dash);
        }
    }

    /// Goes on to the next disc and adds the triangles of the ink on the way.
    pub fn draw(&mut self, next: InkKnot, out: &mut Vec<InkVertex>) {
        let mut given = self.given;
        self.go(next, |knot, begins| {
            if let Some(before) = given.filter(|_| !begins) {
                join(before, knot, out);
            }
            disc(knot, out);
            given = Some(knot);
        });
        self.given = given;
    }
}

/// The discs of `curve` that have ink, and for each whether a dash begins
/// there. A solid line is one dash.
pub(crate) fn dashes(line: InkLine, width: f32, curve: &[InkKnot]) -> (Vec<InkKnot>, Vec<bool>) {
    let mut walk = Walk::new(line, width);
    let mut knots = Vec::with_capacity(curve.len());
    let mut begins = Vec::with_capacity(curve.len());
    for &knot in curve {
        walk.go(knot, |knot, first| {
            knots.push(knot);
            begins.push(first);
        });
    }
    (knots, begins)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn along(places: &[f32], r: f32) -> Vec<InkKnot> {
        places.iter().map(|&x| InkKnot { x, y: 0.0, r }).collect()
    }

    /// Where each dash begins and ends.
    fn ends(line: InkLine, width: f32, curve: &[InkKnot]) -> Vec<(f32, f32)> {
        let (knots, begins) = dashes(line, width, curve);
        let mut out: Vec<(f32, f32)> = Vec::new();
        for (knot, begins) in knots.iter().zip(begins) {
            if begins {
                out.push((knot.x, knot.x));
            }
            out.last_mut().unwrap().1 = knot.x;
        }
        out
    }

    fn near(a: &[(f32, f32)], b: &[(f32, f32)]) {
        assert_eq!(a.len(), b.len(), "{a:?} {b:?}");
        for (a, b) in a.iter().zip(b) {
            assert!((a.0 - b.0).abs() < 1e-3 && (a.1 - b.1).abs() < 1e-3, "{a:?} {b:?}");
        }
    }

    #[test]
    fn a_dash_is_three_widths_long_and_seven_from_the_next() {
        let expected = [(0.0, 6.0), (14.0, 20.0), (28.0, 34.0), (42.0, 43.0)];
        let fine: Vec<f32> = (0..=172).map(|i| i as f32 * 0.25).collect();
        near(&ends(InkLine::Dashed, 2.0, &along(&fine, 1.0)), &expected);
        // However few discs the line itself has.
        near(&ends(InkLine::Dashed, 2.0, &along(&[0.0, 43.0], 1.0)), &expected);
    }

    #[test]
    fn dots_are_two_widths_apart() {
        near(&ends(InkLine::Dotted, 1.5, &along(&[0.0, 0.4, 7.0, 9.5], 0.75)), &[(0.0, 0.0), (3.0, 3.0), (6.0, 6.0), (9.0, 9.0)]);
    }

    #[test]
    fn a_solid_line_is_one_dash_of_every_disc() {
        let curve = along(&[0.0, 1.0, 5.0], 1.0);
        assert_eq!(dashes(InkLine::Solid, 2.0, &curve), (curve, vec![true, false, false]));
    }

    #[test]
    fn how_hard_the_pen_is_pressed_does_not_move_a_dash() {
        for r in [0.1, 0.9] {
            near(&ends(InkLine::Dotted, 1.0, &along(&[0.0, 5.0], r)), &[(0.0, 0.0), (2.0, 2.0), (4.0, 4.0)]);
        }
    }

    #[test]
    fn a_point_stays_a_dot_and_a_pen_held_still_adds_none() {
        for line in [InkLine::Dashed, InkLine::Dotted] {
            assert_eq!(ends(line, 1.0, &along(&[3.0], 0.5)), [(3.0, 3.0)]);
            assert_eq!(ends(line, 1.0, &along(&[3.0, 3.0, 3.0], 0.5)), [(3.0, 3.0)]);
        }
    }

    #[test]
    fn the_thinnest_line_is_not_a_million_dots() {
        assert_eq!(ends(InkLine::Dotted, 0.002, &along(&[0.0, 500.0], 0.001)).len(), 1001);
    }
}
