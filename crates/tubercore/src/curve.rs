//! The curve through the guide points, given out as discs close enough together
//! that straight joins follow it (behavior.md, section 7).

use crate::geometry::{InkKnot, InkVertex};
use crate::mesh::carry_on;
use crate::pen::{InkPenKind, Version};

/// `X`: the most steps in one piece.
const MOST_STEPS: f32 = 48.0;
/// `ε`: the least the spline's parameter grows between two points.
const LEAST_GROWTH: f32 = 0.0001;

/// How a pen's guide points become a curve. The curve is made of pieces, each
/// decided by the few guide points around it, so ink can settle a piece at a time.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Curve {
    pub version: Version,
    /// `Δ`, the pen's spacing.
    pub spacing: f32,
}

impl Curve {
    pub fn new(kind: InkPenKind, version: Version) -> Curve {
        Curve {
            version,
            spacing: kind.curve_spacing(),
        }
    }

    /// Gives every disc of a line.
    pub fn whole(self, line: &[InkKnot], mut give: impl FnMut(InkKnot)) {
        if let Some(&first) = line.first() {
            give(first);
        }
        for index in 0..self.pieces(line.len()) {
            self.piece(line, index, &mut give);
        }
    }

    /// How many pieces a line of so many guide points has.
    pub fn pieces(self, points: usize) -> usize {
        match (self.version, points) {
            (_, 0 | 1) => 0,
            (Version::One, _) => points - 1,
            (_, 2) => 1,
            (_, _) => points - 2,
        }
    }

    /// Gives the discs of one piece, all but the one it starts on.
    pub fn piece(self, line: &[InkKnot], index: usize, mut give: impl FnMut(InkKnot)) {
        if self.version == Version::One {
            return self.spline(line, index, give);
        }
        if line.len() == 2 {
            return self.straight(line[0], line[1], &mut give);
        }
        // The piece of a quadratic B-spline that a point leads, from halfway to
        // the point before to halfway to the point after [12]. The first and
        // last pieces go all the way to the line's ends.
        let (before, control, after) = (line[index], line[index + 1], line[index + 2]);
        let start = if index == 0 {
            before
        } else {
            before.toward(control, 0.5)
        };
        let end = if index + 3 == line.len() {
            after
        } else {
            control.toward(after, 0.5)
        };
        if turns_sharply(before, control, after) {
            self.straight(start, control, &mut give);
            self.straight(control, end, &mut give);
            return;
        }
        let steps = self.steps(start.distance(control) + control.distance(end));
        for step in 1..steps {
            let u = step as f32 / steps as f32;
            // (1 − u)² start + 2u(1 − u) control + u² end, as steps from the
            // control, which loses nothing far from the page's corner.
            let (from, to) = ((1.0 - u) * (1.0 - u), u * u);
            give(InkKnot {
                x: control.x + (start.x - control.x) * from + (end.x - control.x) * to,
                y: control.y + (start.y - control.y) * from + (end.y - control.y) * to,
                r: control.r + (start.r - control.r) * from + (end.r - control.r) * to,
            });
        }
        give(end);
    }

    /// A centripetal Catmull–Rom piece, from one point to the next, by Barry and
    /// Goldman's pyramid of straight steps [10]. Version 1.
    fn spline(self, line: &[InkKnot], index: usize, mut give: impl FnMut(InkKnot)) {
        let (p1, p2) = (line[index], line[index + 1]);
        let p0 = line[index.saturating_sub(1)];
        let p3 = line[(index + 2).min(line.len() - 1)];
        let growth = |a: InkKnot, b: InkKnot| a.distance(b).sqrt().max(LEAST_GROWTH);
        // The parameter at each point, counted from p1.
        let t0 = -growth(p0, p1);
        let t2 = growth(p1, p2);
        let t3 = t2 + growth(p2, p3);
        let steps = self.steps(p1.distance(p2));
        for step in 1..steps {
            let u = step as f32 / steps as f32;
            let t = t2 * u;
            let a1 = p0.toward(p1, (t - t0) / -t0);
            let a2 = p1.toward(p2, u);
            let a3 = p2.toward(p3, (t - t2) / (t3 - t2));
            let b1 = a1.toward(a2, (t - t0) / (t2 - t0));
            let b2 = a2.toward(a3, t / t3);
            // The width does not follow the spline: it runs evenly.
            give(InkKnot {
                r: a2.r,
                ..b1.toward(b2, u)
            });
        }
        give(p2);
    }

    fn straight(self, from: InkKnot, to: InkKnot, give: &mut impl FnMut(InkKnot)) {
        let steps = self.steps(from.distance(to));
        for step in 1..steps {
            give(from.toward(to, step as f32 / steps as f32));
        }
        give(to);
    }

    fn steps(self, length: f32) -> u32 {
        (length / self.spacing).ceil().clamp(1.0, MOST_STEPS) as u32
    }
}

/// Whether the line turns by more than 90 degrees at `at`. At exactly 90, or
/// where two of the points are one, the steps' dot product is 0 and it does not.
fn turns_sharply(before: InkKnot, at: InkKnot, after: InkKnot) -> bool {
    let step = |a: InkKnot, b: InkKnot| {
        (
            f64::from(b.x) - f64::from(a.x),
            f64::from(b.y) - f64::from(a.y),
        )
    };
    let ((ax, ay), (bx, by)) = (step(before, at), step(at, after));
    ax * bx + ay * by < 0.0
}

/// Stops the program at guide points no finished line has.
fn check(knots: &[InkKnot]) {
    assert!(!knots.is_empty(), "a finished line has no guide points");
    for knot in knots {
        assert!(
            knot.x.is_finite() && knot.y.is_finite() && knot.r.is_finite() && knot.r > 0.0,
            "no finished line has the guide point {knot:?}"
        );
    }
}

/// Adds to `out` the points of a finished line, from its guide points.
pub fn stroke_curve(kind: InkPenKind, version: u32, knots: &[InkKnot], out: &mut Vec<InkKnot>) {
    check(knots);
    Curve::new(kind, Version::from_raw(version)).whole(knots, |disc| out.push(disc));
}

/// Adds to `out` the triangles of a finished line, from its guide points.
pub fn stroke_mesh(kind: InkPenKind, version: u32, knots: &[InkKnot], out: &mut Vec<InkVertex>) {
    check(knots);
    let mut before = None;
    Curve::new(kind, Version::from_raw(version))
        .whole(knots, |disc| carry_on(&mut before, disc, out));
}
