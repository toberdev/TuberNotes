//! Draw and hold: the shape a stroke was meant to be.
//!
//! A person who draws and then holds the Pencil still at the stroke's end
//! is asking for the shape they drew: a line, an arc, a line that turns at
//! sharp corners, an ellipse or a circle, a triangle, a rectangle or
//! another polygon. This reads which, once, from the stroke's own samples,
//! and writes the shape back as samples the pens draw like any others, so
//! the shape is the person's ink in their pen and at their pressure, and a
//! page keeps it as it keeps every stroke (`record.rs`).
//!
//! The reading tries the clean shapes first, each only when Settings has
//! its family on (`Families`): a closed stroke as a polygon, a rectangle
//! or an ellipse; an open one as a line, a line turning at sharp corners,
//! or an arc. When none fits, the stroke is split where it turns and each
//! stretch fitted as a line or an arc, the fewest stretches that keep to
//! the ink (`pieces`): a candy cane is a line into an arc, an S two arcs,
//! a U an arc between two lines. That fit always finds one, so every
//! stroke long enough to be a shape snaps to something.
//!
//! The samples are the shape's own points, a second apart. A second is far
//! longer than any pen's filter takes to reach its target (`InkStroke::pull`
//! moves 99.8% of the way at its slowest), so the line passes through
//! every point, and the speed it measures is a few points a second, which
//! thins no pen. Straight edges get points close either side of each
//! corner, so the newest-three average the pens take of every sample cuts
//! a corner by a fraction of a point; curves get points a few degrees
//! apart. A closed shape runs on past its start as far as the pen's two
//! tapers reach, so the thin start and the thin end lie over full-width
//! ink and the seam does not show.
//!
//! Every threshold here is taste, tuned by eye in the
//! maintainer's walkthrough of 2026-12-18. That a stroke which
//! is none of the clean shapes still snaps, to its lines and arcs, is the
//! maintainer's ask of 2026-12-20, after a candy cane held did nothing:
//! a scribble held becomes the lines and arcs that follow it.

use super::*;

/// A point on the page.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pt {
    pub x: f32,
    pub y: f32,
}

impl Pt {
    fn new(x: f32, y: f32) -> Pt {
        Pt { x, y }
    }
    fn sub(self, o: Pt) -> Pt {
        Pt::new(self.x - o.x, self.y - o.y)
    }
    fn add(self, o: Pt) -> Pt {
        Pt::new(self.x + o.x, self.y + o.y)
    }
    fn scale(self, k: f32) -> Pt {
        Pt::new(self.x * k, self.y * k)
    }
    fn dot(self, o: Pt) -> f32 {
        self.x * o.x + self.y * o.y
    }
    fn cross(self, o: Pt) -> f32 {
        self.x * o.y - self.y * o.x
    }
    fn length(self) -> f32 {
        self.dot(self).sqrt()
    }
    fn to(self, o: Pt) -> f32 {
        o.sub(self).length()
    }
}

/// What a hold read in a stroke. The C boundary passes one as its number.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShapeKind {
    Line = 1,
    Arc = 2,
    /// A line that turns at sharp corners: an arrow, a tick, a zigzag.
    Polyline = 3,
    Triangle = 4,
    Rectangle = 5,
    /// A closed shape of four corners that are not square, or of five or
    /// more.
    Polygon = 6,
    Ellipse = 7,
    Circle = 8,
    /// Lines and arcs one after another, open or closed: a candy cane, a
    /// J, an S, a hook, or anything else no clean shape fits.
    Curve = 9,
}

/// Which shapes a hold may make, as Settings sets them: a family each,
/// and the options within one. The path of lines and arcs that every
/// stroke has is no family: with every family off, it is what a hold
/// makes, and with arcs off its stretches are all straight.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Families(pub u32);

impl Families {
    /// A line, and a line that turns at sharp corners.
    pub const LINES: u32 = 1;
    /// A line's angle locks to the nearest 15 degrees near one.
    pub const ANGLES: u32 = 1 << 1;
    /// An arc, and arcs among the lines of a path.
    pub const ARCS: u32 = 1 << 2;
    pub const RECTANGLES: u32 = 1 << 3;
    /// A rectangle whose sides are nearly equal is a square.
    pub const SQUARES: u32 = 1 << 4;
    pub const ELLIPSES: u32 = 1 << 5;
    /// An ellipse nearly round is a circle.
    pub const CIRCLES: u32 = 1 << 6;
    /// A triangle, and another polygon.
    pub const POLYGONS: u32 = 1 << 7;
    pub const ALL: Families = Families(0xFF);

    fn has(self, bit: u32) -> bool {
        self.0 & bit != 0
    }
}

/// The shape, in page points.
#[derive(Clone, Debug, PartialEq)]
pub enum Geometry {
    Line { a: Pt, b: Pt },
    /// From `a` to `b`, through the point `bulge` of the chord's length to
    /// the left of the chord's middle, looking from `a` to `b`: negative
    /// bows to the right.
    Arc { a: Pt, b: Pt, bulge: f32 },
    /// Straight from each point to the next; closed when the last runs back
    /// to the first.
    Corners { points: Vec<Pt>, closed: bool },
    /// Centre, the two radii, the first along `angle` from the x axis, and
    /// where on it the stroke began, as an angle, going `clockwise` or not.
    Ellipse { centre: Pt, rx: f32, ry: f32, angle: f32, start: f32, clockwise: bool },
    /// From `start` through each bend's end in turn, straight or bowed;
    /// closed when the last bend ends back at `start`.
    Path { start: Pt, bends: Vec<Bend>, closed: bool },
}

/// One stretch of a path, to `to`: straight when `bulge` is 0, otherwise
/// an arc bowed as `Geometry::Arc`'s is.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Bend {
    pub to: Pt,
    pub bulge: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HeldShape {
    pub kind: ShapeKind,
    pub geometry: Geometry,
    /// A line whose angle locks to the nearest 15 degrees as its end
    /// follows the Pencil.
    pub snaps_angle: bool,
}

impl HeldShape {
    fn new(kind: ShapeKind, geometry: Geometry) -> HeldShape {
        HeldShape { kind, geometry, snaps_angle: false }
    }
}

/// The shortest stroke a hold reads a shape in, in points along it: a dab
/// held still is a dot.
const SHORTEST: f32 = 12.0;
/// The most a line may bow from the chord between its ends: this share of
/// the chord, or `WOBBLE` points on a short one. A hold asks for a shape, so
/// this is more generous than the highlighter's straightening on lift.
const LINE_BOW: f32 = 0.08;
const WOBBLE: f32 = 2.0;
/// How much longer than its chord a line's path may run.
const LINE_DETOUR: f32 = 1.15;
/// A turn sharper than this, in degrees, over a window of the path, is a
/// corner.
const CORNER: f32 = 50.0;
/// The window corners are read over: this share of the path, within
/// `WINDOW_RANGE` points.
const WINDOW_SHARE: f32 = 0.04;
const WINDOW_RANGE: (f32, f32) = (2.5, 14.0);
/// A side shorter than this share of the path, at an open end, is the
/// Pencil landing or lifting, not a side.
const STUB: f32 = 0.06;
/// How far a side may bow from straight: this share of its length, or
/// `WOBBLE` points.
const SIDE_BOW: f32 = 0.1;
/// The most corners a shape may have.
const MOST_CORNERS: usize = 12;
/// How close a closed shape's end comes to its start: this share of its
/// box's diagonal, or 3 points.
const CLOSING: f32 = 0.2;
/// How far a rectangle's corners may be from square, in degrees, and how
/// close to level it is drawn level.
const SQUARE: f32 = 18.0;
const LEVEL: f32 = 8.0;
/// How far an arc's points may stray from its circle: this share of its
/// chord, or `WOBBLE` points.
const ARC_STRAY: f32 = 0.07;
/// How far a point of an ellipse may stray, as a share of its radius
/// there: on average and at most.
const ELLIPSE_STRAY: (f32, f32) = (0.07, 0.22);
/// An ellipse at least this round is a circle; one thinner than the other
/// end of the range is a line drawn twice.
const ROUND: f32 = 0.85;
const THINNEST: f32 = 0.15;
/// A line within `ANGLE_SNAP` degrees of a multiple of `ANGLE_STEP` lies
/// on it.
const ANGLE_STEP: f32 = 15.0;
const ANGLE_SNAP: f32 = 3.0;
/// A rectangle whose sides differ by no more than this share of the
/// longer is a square.
const SQUARE_SIDES: f32 = 0.1;
/// How far a stretch of a path may stray from its line or arc: this share
/// of its length, within `FIT_RANGE` points.
const FIT_SHARE: f32 = 0.05;
const FIT_RANGE: (f32, f32) = (2.0, 7.0);
/// About how many places a path is tried for its stretches' ends, besides
/// its corners.
const FIT_STOPS: usize = 48;

/// The shape a stroke through `points` was meant to be, of the families
/// `families` allows; none only for a stroke too short to be a shape.
pub fn read_shape(points: &[Pt], families: Families) -> Option<HeldShape> {
    let (path, length) = resample(points)?;
    let n = path.len();
    let (x0, y0, x1, y1) = bounds(&path);
    let diagonal = ((x1 - x0).powi(2) + (y1 - y0).powi(2)).sqrt();
    let window = (length * WINDOW_SHARE).clamp(WINDOW_RANGE.0, WINDOW_RANGE.1);
    let step = length / (n - 1) as f32;

    // Closed: where the path comes back to its start, late in the stroke.
    let first = path[0];
    let (back, gap) = (n * 6 / 10..n).map(|i| (i, path[i].to(first))).fold((n - 1, f32::MAX), |best, c| if c.1 < best.1 { c } else { best });
    if gap <= (CLOSING * diagonal).max(3.0) && length >= 2.0 * diagonal {
        let ring = &path[..=back];
        if let Some(shape) = polygon(ring, window, step, first, families) {
            return Some(shape);
        }
        if families.has(Families::ELLIPSES)
            && let Some(shape) = ellipse(ring, first, families.has(Families::CIRCLES))
        {
            return Some(shape);
        }
        return Some(fitted(ring, step, window, families, true));
    }

    if families.has(Families::LINES) {
        if let Some(mut line) = line(&path) {
            if families.has(Families::ANGLES) {
                line.snaps_angle = true;
                if let Geometry::Line { a, b } = &mut line.geometry {
                    *b = snap_angle(*a, *b);
                }
            }
            return Some(line);
        }
        if let Some(corners) = polyline(&path, length, window, step) {
            return Some(corners);
        }
    }
    if families.has(Families::ARCS)
        && let Some(arc) = arc(&path)
    {
        return Some(arc);
    }
    Some(fitted(&path, step, window, families, false))
}

/// The end of a line from `a` towards `b`, on the nearest multiple of
/// `ANGLE_STEP` degrees when it lies within `ANGLE_SNAP` of one: `b`
/// carried square onto that direction, so the end stays by the Pencil.
fn snap_angle(a: Pt, b: Pt) -> Pt {
    let d = b.sub(a);
    if d.length() < 1e-3 {
        return b;
    }
    let angle = d.y.atan2(d.x).to_degrees();
    let nearest = (angle / ANGLE_STEP).round() * ANGLE_STEP;
    if (angle - nearest).abs() > ANGLE_SNAP {
        return b;
    }
    let u = Pt::new(nearest.to_radians().cos(), nearest.to_radians().sin());
    a.add(u.scale(d.dot(u)))
}

/// The stroke at an even spacing along it, and its length; none for a
/// stroke too short to be a shape.
fn resample(points: &[Pt]) -> Option<(Vec<Pt>, f32)> {
    let points: Vec<Pt> = points.iter().copied().filter(|p| p.x.is_finite() && p.y.is_finite()).collect();
    if points.len() < 2 {
        return None;
    }
    let length: f32 = points.windows(2).map(|w| w[0].to(w[1])).sum();
    if length < SHORTEST {
        return None;
    }
    let spacing = (length / 256.0).max(0.5);
    let mut out = vec![points[0]];
    let mut carried = 0.0f32;
    for w in points.windows(2) {
        let (a, b) = (w[0], w[1]);
        let d = a.to(b);
        if d <= 0.0 {
            continue;
        }
        let mut at = spacing - carried;
        while at <= d {
            out.push(a.add(b.sub(a).scale(at / d)));
            at += spacing;
        }
        carried = d - (at - spacing);
    }
    if out.last().is_some_and(|p| p.to(points[points.len() - 1]) > spacing * 0.25) {
        out.push(points[points.len() - 1]);
    }
    (out.len() >= 3).then_some((out, length))
}

fn bounds(points: &[Pt]) -> (f32, f32, f32, f32) {
    points.iter().fold((f32::MAX, f32::MAX, f32::MIN, f32::MIN), |(x0, y0, x1, y1), p| (x0.min(p.x), y0.min(p.y), x1.max(p.x), y1.max(p.y)))
}

/// The farthest any of `points` lies from the line through `a` and `b`.
fn bow(points: &[Pt], a: Pt, b: Pt) -> f32 {
    let along = b.sub(a);
    let chord = along.length().max(1e-6);
    points.iter().map(|p| (along.cross(p.sub(a)) / chord).abs()).fold(0.0, f32::max)
}

fn line(path: &[Pt]) -> Option<HeldShape> {
    let (a, b) = (path[0], path[path.len() - 1]);
    let chord = a.to(b);
    let length: f32 = path.windows(2).map(|w| w[0].to(w[1])).sum();
    if chord < SHORTEST || length > LINE_DETOUR * chord || bow(path, a, b) > (LINE_BOW * chord).max(WOBBLE) {
        return None;
    }
    Some(HeldShape::new(ShapeKind::Line, Geometry::Line { a, b }))
}

/// The turn at each point of `path`, in degrees, over `k` points either
/// side; around the ring when `closed`.
fn turns(path: &[Pt], k: usize, closed: bool) -> Vec<f32> {
    let n = path.len();
    (0..n)
        .map(|i| {
            let (before, after) = if closed {
                (path[(i + n - k % n) % n], path[(i + k) % n])
            } else {
                if i < k || i + k >= n {
                    return 0.0;
                }
                (path[i - k], path[i + k])
            };
            let (u, v) = (path[i].sub(before), after.sub(path[i]));
            if u.length() < 1e-6 || v.length() < 1e-6 {
                return 0.0;
            }
            u.cross(v).atan2(u.dot(v)).abs().to_degrees()
        })
        .collect()
}

/// The sharpest point of each run of sharp turns.
fn corners(path: &[Pt], window: f32, step: f32, closed: bool) -> Vec<usize> {
    let n = path.len();
    let k = ((window / step).round() as usize).clamp(1, n / 4).max(1);
    let turn = turns(path, k, closed);
    let sharp: Vec<bool> = turn.iter().map(|&t| t > CORNER).collect();
    if !sharp.iter().any(|&s| s) {
        return Vec::new();
    }
    // Runs of sharp points, around the ring when closed: begin a ring's
    // walk at a point that is not sharp so no run is split.
    let begin = if closed { (0..n).find(|&i| !sharp[i]).unwrap_or(0) } else { 0 };
    let mut found = Vec::new();
    let mut run: Option<usize> = None;
    for s in 0..n {
        let i = (begin + s) % n;
        if sharp[i] {
            run = Some(match run {
                Some(best) if turn[best] >= turn[i] => best,
                _ => i,
            });
        } else if let Some(best) = run.take() {
            found.push(best);
        }
    }
    if let Some(best) = run {
        found.push(best);
    }
    found.sort_unstable();
    found
}

/// The line through `points` that fits them best: a point on it and its
/// direction.
fn fit_line(points: &[Pt]) -> (Pt, Pt) {
    let n = points.len() as f32;
    let c = points.iter().fold(Pt::new(0.0, 0.0), |s, p| s.add(*p)).scale(1.0 / n);
    let (mut xx, mut xy, mut yy) = (0.0f32, 0.0f32, 0.0f32);
    for p in points {
        let d = p.sub(c);
        xx += d.x * d.x;
        xy += d.x * d.y;
        yy += d.y * d.y;
    }
    let angle = 0.5 * (2.0 * xy).atan2(xx - yy);
    (c, Pt::new(angle.cos(), angle.sin()))
}

/// Where two lines meet, unless they are close to parallel.
fn meet(a: (Pt, Pt), b: (Pt, Pt)) -> Option<Pt> {
    let denominator = a.1.cross(b.1);
    if denominator.abs() < 15f32.to_radians().sin() {
        return None;
    }
    let t = b.0.sub(a.0).cross(b.1) / denominator;
    Some(a.0.add(a.1.scale(t)))
}

/// The middle of a side, its ends trimmed where a rounded corner bends it.
fn middle(side: &[Pt]) -> &[Pt] {
    let trim = side.len() / 7;
    if side.len() - 2 * trim >= 2 { &side[trim..side.len() - trim] } else { side }
}

/// Whether a side is straight enough to be one.
fn straight(side: &[Pt]) -> bool {
    let (a, b) = (side[0], side[side.len() - 1]);
    let length = a.to(b);
    length > 0.0 && bow(middle(side), a, b) <= (SIDE_BOW * length).max(WOBBLE)
}

/// The corners of the line between them, each where the sides either
/// side of it meet, or the sharpest point itself where they meet badly.
fn vertices(path: &[Pt], at: &[usize], sides: &[(usize, usize)], closed: bool) -> Vec<Pt> {
    let lines: Vec<(Pt, Pt)> = sides.iter().map(|&(from, to)| fit_line(middle(&slice_ring(path, from, to)))).collect();
    let reach = path.windows(2).map(|w| w[0].to(w[1])).sum::<f32>() / (sides.len() as f32 * 3.0);
    let corner = |i: usize, before: usize, after: usize| {
        let sharp = path[at[i]];
        meet(lines[before], lines[after]).filter(|p| p.to(sharp) <= reach).unwrap_or(sharp)
    };
    if closed {
        (0..at.len()).map(|i| corner(i, (i + at.len() - 1) % at.len(), i)).collect()
    } else {
        let project = |p: Pt, (c, d): (Pt, Pt)| c.add(d.scale(p.sub(c).dot(d)));
        let mut out = vec![project(path[0], lines[0])];
        out.extend((0..at.len()).map(|i| corner(i, i, i + 1)));
        out.push(project(path[path.len() - 1], lines[lines.len() - 1]));
        out
    }
}

/// The points from `from` to `to`, both included, around the ring.
fn slice_ring(path: &[Pt], from: usize, to: usize) -> Vec<Pt> {
    if from <= to {
        path[from..=to].to_vec()
    } else {
        path[from..].iter().chain(path[..=to].iter()).copied().collect()
    }
}

fn polyline(path: &[Pt], length: f32, window: f32, step: f32) -> Option<HeldShape> {
    let n = path.len();
    let mut at = corners(path, window, step, false);
    // A stub at either end is the Pencil landing or lifting.
    let stub = STUB * length;
    let along = |i: usize| i as f32 * step;
    while at.first().is_some_and(|&c| along(c) < stub) {
        at.remove(0);
    }
    while at.last().is_some_and(|&c| along(n - 1 - c) < stub) {
        at.pop();
    }
    if at.is_empty() || at.len() + 1 > MOST_CORNERS {
        return None;
    }
    let mut sides = Vec::with_capacity(at.len() + 1);
    let mut from = 0;
    for &c in &at {
        sides.push((from, c));
        from = c;
    }
    sides.push((from, n - 1));
    if !sides.iter().all(|&(a, b)| b > a && straight(&path[a..=b])) {
        return None;
    }
    let points = vertices(path, &at, &sides, false);
    Some(HeldShape::new(ShapeKind::Polyline, Geometry::Corners { points, closed: false }))
}

/// A triangle or another polygon, with `POLYGONS`, or a rectangle, with
/// `RECTANGLES`; four square corners with rectangles off are a polygon of
/// four.
fn polygon(ring: &[Pt], window: f32, step: f32, start: Pt, families: Families) -> Option<HeldShape> {
    if !families.has(Families::POLYGONS) && !families.has(Families::RECTANGLES) {
        return None;
    }
    let at = corners(ring, window, step, true);
    if at.len() < 3 || at.len() > MOST_CORNERS {
        return None;
    }
    let sides: Vec<(usize, usize)> = (0..at.len()).map(|i| (at[i], at[(i + 1) % at.len()])).collect();
    if !sides.iter().all(|&(a, b)| straight(&slice_ring(ring, a, b))) {
        return None;
    }
    let mut points = vertices(ring, &at, &sides, true);
    let angle = |i: usize| {
        let (a, b, c) = (points[(i + points.len() - 1) % points.len()], points[i], points[(i + 1) % points.len()]);
        let (u, v) = (a.sub(b), c.sub(b));
        u.cross(v).atan2(u.dot(v)).abs().to_degrees()
    };
    let square = points.len() == 4 && (0..4).all(|i| (angle(i) - 90.0).abs() <= SQUARE);
    let kind = if square && families.has(Families::RECTANGLES) {
        points = rectangle(ring, &sides, &points, families.has(Families::SQUARES));
        ShapeKind::Rectangle
    } else if !families.has(Families::POLYGONS) {
        return None;
    } else if points.len() == 3 {
        ShapeKind::Triangle
    } else {
        ShapeKind::Polygon
    };
    // Begin where the stroke began, at the corner nearest it, going the
    // way the stroke went.
    let nearest = (0..points.len()).min_by(|&a, &b| points[a].to(start).total_cmp(&points[b].to(start))).unwrap_or(0);
    points.rotate_left(nearest);
    Some(HeldShape::new(kind, Geometry::Corners { points, closed: true }))
}

/// A rectangle with square corners, level when drawn nearly level, whose
/// sides lie where the drawn ones did on average, and a square when
/// `squares` and its sides are nearly equal. `corners` are the four
/// corners in the order drawn.
fn rectangle(ring: &[Pt], sides: &[(usize, usize)], corners: &[Pt], squares: bool) -> Vec<Pt> {
    // The sides' directions, folded onto a quarter turn and averaged.
    let (mut c, mut s) = (0.0f32, 0.0f32);
    for i in 0..4 {
        let d = corners[(i + 1) % 4].sub(corners[i]);
        let a = d.y.atan2(d.x) * 4.0;
        c += a.cos();
        s += a.sin();
    }
    let mut angle = s.atan2(c) / 4.0;
    if angle.to_degrees().abs() <= LEVEL {
        angle = 0.0;
    }
    let (u, v) = (Pt::new(angle.cos(), angle.sin()), Pt::new(-angle.sin(), angle.cos()));
    // Each side's offset along the axis across it, from its middle points.
    let mut across: [Vec<f32>; 2] = [Vec::new(), Vec::new()];
    for &(from, to) in sides {
        let side = slice_ring(ring, from, to);
        let d = side[side.len() - 1].sub(side[0]);
        let along_u = d.dot(u).abs() >= d.dot(v).abs();
        let mid = middle(&side);
        let mean = mid.iter().map(|p| if along_u { p.dot(v) } else { p.dot(u) }).sum::<f32>() / mid.len() as f32;
        across[usize::from(!along_u)].push(mean);
    }
    // Two sides each way, or the drawn corners' own extents when the hand
    // made the sides one way three.
    let extent = |values: &[f32], axis: Pt| -> (f32, f32) {
        if values.len() == 2 {
            (values[0].min(values[1]), values[0].max(values[1]))
        } else {
            corners.iter().map(|p| p.dot(axis)).fold((f32::MAX, f32::MIN), |(lo, hi), x| (lo.min(x), hi.max(x)))
        }
    };
    let (mut v0, mut v1) = extent(&across[0], v);
    let (mut u0, mut u1) = extent(&across[1], u);
    let (width, height) = (u1 - u0, v1 - v0);
    if squares && (width - height).abs() <= SQUARE_SIDES * width.max(height) {
        let side = (width + height) / 2.0;
        let (um, vm) = ((u0 + u1) / 2.0, (v0 + v1) / 2.0);
        (u0, u1, v0, v1) = (um - side / 2.0, um + side / 2.0, vm - side / 2.0, vm + side / 2.0);
    }
    let at = |a: f32, b: f32| u.scale(a).add(v.scale(b));
    let mut out = vec![at(u0, v0), at(u1, v0), at(u1, v1), at(u0, v1)];
    // The way the hand went round: counter to the box's own order, the
    // other way.
    let drawn = signed_area(corners);
    if drawn.signum() != signed_area(&out).signum() {
        out.reverse();
    }
    // Start at the box's corner nearest the first drawn corner.
    let nearest = (0..4).min_by(|&a, &b| out[a].to(corners[0]).total_cmp(&out[b].to(corners[0]))).unwrap_or(0);
    out.rotate_left(nearest);
    out
}

fn signed_area(points: &[Pt]) -> f32 {
    (0..points.len()).map(|i| points[i].cross(points[(i + 1) % points.len()])).sum::<f32>() / 2.0
}

fn ellipse(ring: &[Pt], start: Pt, circles: bool) -> Option<HeldShape> {
    let n = ring.len() as f32;
    let centre = ring.iter().fold(Pt::new(0.0, 0.0), |s, p| s.add(*p)).scale(1.0 / n);
    let (mut xx, mut xy, mut yy) = (0.0f32, 0.0f32, 0.0f32);
    for p in ring {
        let d = p.sub(centre);
        xx += d.x * d.x;
        xy += d.x * d.y;
        yy += d.y * d.y;
    }
    let mut angle = 0.5 * (2.0 * xy).atan2(xx - yy);
    let local = |p: Pt, angle: f32| {
        let d = p.sub(centre);
        (d.x * angle.cos() + d.y * angle.sin(), -d.x * angle.sin() + d.y * angle.cos())
    };
    // The radii by least squares: a·u² + b·v² = 1 for a = 1/rx², b = 1/ry².
    let (mut s40, mut s22, mut s04, mut s20, mut s02) = (0.0f64, 0.0f64, 0.0f64, 0.0f64, 0.0f64);
    for p in ring {
        let (u, v) = local(*p, angle);
        let (u2, v2) = (f64::from(u * u), f64::from(v * v));
        s40 += u2 * u2;
        s22 += u2 * v2;
        s04 += v2 * v2;
        s20 += u2;
        s02 += v2;
    }
    let det = s40 * s04 - s22 * s22;
    if det.abs() < 1e-12 {
        return None;
    }
    let a = (s20 * s04 - s02 * s22) / det;
    let b = (s40 * s02 - s22 * s20) / det;
    if a <= 0.0 || b <= 0.0 {
        return None;
    }
    let (mut rx, mut ry) = ((1.0 / a.sqrt()) as f32, (1.0 / b.sqrt()) as f32);
    if ry > rx {
        std::mem::swap(&mut rx, &mut ry);
        angle += std::f32::consts::FRAC_PI_2;
    }
    if ry / rx < THINNEST || rx < SHORTEST / 4.0 {
        return None;
    }
    let strays: Vec<f32> = ring
        .iter()
        .map(|p| {
            let (u, v) = local(*p, angle);
            ((u / rx).powi(2) + (v / ry).powi(2)).sqrt() - 1.0
        })
        .map(f32::abs)
        .collect();
    let mean = strays.iter().sum::<f32>() / strays.len() as f32;
    if mean > ELLIPSE_STRAY.0 || strays.iter().copied().fold(0.0, f32::max) > ELLIPSE_STRAY.1 {
        return None;
    }
    // Which way the hand went round, and where it began.
    let clockwise = signed_area(ring) > 0.0;
    let round = circles && ry / rx >= ROUND;
    let (kind, rx, ry, angle) = if round {
        let r = ring.iter().map(|p| p.to(centre)).sum::<f32>() / n;
        (ShapeKind::Circle, r, r, 0.0)
    } else {
        (ShapeKind::Ellipse, rx, ry, angle)
    };
    let (u, v) = local(start, angle);
    let start = (v / ry).atan2(u / rx);
    Some(HeldShape::new(kind, Geometry::Ellipse { centre, rx, ry, angle, start, clockwise }))
}

/// The circle through three points, or none for three in a line.
fn circle(a: Pt, b: Pt, c: Pt) -> Option<(Pt, f32)> {
    let d = 2.0 * (a.x * (b.y - c.y) + b.x * (c.y - a.y) + c.x * (a.y - b.y));
    if d.abs() < 1e-6 {
        return None;
    }
    let (a2, b2, c2) = (a.dot(a), b.dot(b), c.dot(c));
    let centre = Pt::new(
        (a2 * (b.y - c.y) + b2 * (c.y - a.y) + c2 * (a.y - b.y)) / d,
        (a2 * (c.x - b.x) + b2 * (a.x - c.x) + c2 * (b.x - a.x)) / d,
    );
    Some((centre, centre.to(a)))
}

fn arc(path: &[Pt]) -> Option<HeldShape> {
    // The circle that fits best, by Kåsa's least squares.
    let n = path.len() as f64;
    let (mut sx, mut sy, mut sxx, mut syy, mut sxy, mut sxz, mut syz, mut sz) = (0.0f64, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
    let origin = path[0];
    for p in path {
        let (x, y) = (f64::from(p.x - origin.x), f64::from(p.y - origin.y));
        let z = x * x + y * y;
        sx += x;
        sy += y;
        sxx += x * x;
        syy += y * y;
        sxy += x * y;
        sxz += x * z;
        syz += y * z;
        sz += z;
    }
    // Solve [sxx sxy sx; sxy syy sy; sx sy n] [D E F] = -[sxz syz sz].
    let m = [[sxx, sxy, sx], [sxy, syy, sy], [sx, sy, n]];
    let r = [-sxz, -syz, -sz];
    let det3 = |m: [[f64; 3]; 3]| {
        m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
            + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
    };
    let det = det3(m);
    if det.abs() < 1e-9 {
        return None;
    }
    let solve = |col: usize| {
        let mut k = m;
        for row in 0..3 {
            k[row][col] = r[row];
        }
        det3(k) / det
    };
    let (d, e, f) = (solve(0), solve(1), solve(2));
    let (cx, cy) = (-d / 2.0, -e / 2.0);
    let radius_squared = cx * cx + cy * cy - f;
    if radius_squared <= 0.0 {
        return None;
    }
    let centre = Pt::new(cx as f32 + origin.x, cy as f32 + origin.y);
    let radius = radius_squared.sqrt() as f32;
    let (a, b) = (path[0], path[path.len() - 1]);
    let chord = a.to(b);
    if chord < SHORTEST || radius > 20.0 * chord {
        return None;
    }
    if path.iter().map(|p| (p.to(centre) - radius).abs()).fold(0.0, f32::max) > (ARC_STRAY * chord).max(WOBBLE) {
        return None;
    }
    // It must go round one way, not back and forth.
    let (mut swept, mut travelled) = (0.0f32, 0.0f32);
    for w in path.windows(2) {
        let (u, v) = (w[0].sub(centre), w[1].sub(centre));
        let turn = u.cross(v).atan2(u.dot(v));
        swept += turn;
        travelled += turn.abs();
    }
    if travelled - swept.abs() > 20f32.to_radians() || swept.abs() > 320f32.to_radians() || swept.abs() < 15f32.to_radians() {
        return None;
    }
    // Its ends on the circle, and the point halfway round between them.
    let on = |p: Pt| centre.add(p.sub(centre).scale(radius / p.to(centre).max(1e-6)));
    let (a, b) = (on(a), on(b));
    let from = a.sub(centre);
    let half = swept / 2.0;
    let mid = centre.add(Pt::new(from.x * half.cos() - from.y * half.sin(), from.x * half.sin() + from.y * half.cos()));
    Some(HeldShape::new(ShapeKind::Arc, Geometry::Arc { a, b, bulge: bulge(a, b, mid) }))
}

/// The farthest any point of `stretch` lies from the segment between its
/// ends: a stretch that runs on past an end and back is off it, as it is
/// not off the line through them.
fn off_segment(stretch: &[Pt]) -> f32 {
    let (a, b) = (stretch[0], stretch[stretch.len() - 1]);
    let d = b.sub(a);
    let squared = d.dot(d).max(1e-9);
    stretch.iter().map(|p| p.to(a.add(d.scale((p.sub(a).dot(d) / squared).clamp(0.0, 1.0))))).fold(0.0, f32::max)
}

/// How far a stretch of `length` points may stray from its line or arc.
fn tolerance(length: f32) -> f32 {
    (FIT_SHARE * length).clamp(FIT_RANGE.0, FIT_RANGE.1)
}

/// The arc from a stretch's first point to its last that fits the points
/// between best, as its bulge, and the farthest any point strays from it;
/// none for a stretch that goes back and forth round its circle, or runs
/// nearly all the way round it.
fn bowed(stretch: &[Pt]) -> Option<(f32, f32)> {
    let (a, b) = (stretch[0], stretch[stretch.len() - 1]);
    let chord = b.sub(a);
    let length = chord.length();
    if length < 1e-3 {
        return None;
    }
    // The centre lies on the chord's bisector, `mid + t·n` from `a`; a
    // point `q` from `a` on the circle has |q|² = 2 q·centre, which is
    // linear in t, so t comes by least squares.
    let normal = Pt::new(-chord.y, chord.x).scale(1.0 / length);
    let mid = chord.scale(0.5);
    let (mut num, mut den) = (0.0f64, 0.0f64);
    for p in stretch {
        let q = p.sub(a);
        let g = f64::from(2.0 * q.dot(normal));
        let k = f64::from(q.dot(q) - 2.0 * q.dot(mid));
        num += k * g;
        den += g * g;
    }
    if den < 1e-9 {
        return None;
    }
    let centre = a.add(mid).add(normal.scale((num / den) as f32));
    let radius = centre.to(a);
    if !radius.is_finite() || radius > 50.0 * length {
        return None;
    }
    let (mut swept, mut travelled) = (0.0f32, 0.0f32);
    for w in stretch.windows(2) {
        let (u, v) = (w[0].sub(centre), w[1].sub(centre));
        let turn = u.cross(v).atan2(u.dot(v));
        swept += turn;
        travelled += turn.abs();
    }
    if travelled - swept.abs() > 25f32.to_radians() || swept.abs() > 340f32.to_radians() {
        return None;
    }
    let error = stretch.iter().map(|p| (p.to(centre) - radius).abs()).fold(0.0, f32::max);
    let from = a.sub(centre);
    let half = swept / 2.0;
    let middle = centre.add(Pt::new(from.x * half.cos() - from.y * half.sin(), from.x * half.sin() + from.y * half.cos()));
    Some((bulge(a, b, middle), error))
}

/// One stretch of a path as `pieces` fits it: from the path's point
/// `from` to its point `to`, straight when `bulge` is 0.
#[derive(Clone, Copy, Debug)]
struct Piece {
    from: usize,
    to: usize,
    bulge: f32,
}

/// How a stretch of `path` from `from` to `to` fits best, as a line, or
/// with `arcs` as an arc when no line keeps to it, and what that costs:
/// a piece each, an arc a little more, and a little for how near its
/// tolerance it strays. None when neither keeps to it, unless `forced`,
/// which takes the line whatever its error.
fn fit(path: &[Pt], from: usize, to: usize, step: f32, arcs: bool, forced: bool) -> Option<(Piece, f32)> {
    let stretch = &path[from..=to];
    let tolerance = tolerance((to - from) as f32 * step);
    let straight = off_segment(stretch);
    if straight <= tolerance {
        return Some((Piece { from, to, bulge: 0.0 }, 1.0 + 0.3 * straight / tolerance));
    }
    if arcs
        && let Some((bulge, error)) = bowed(stretch)
        && error <= tolerance
    {
        return Some((Piece { from, to, bulge }, 1.15 + 0.3 * error / tolerance));
    }
    forced.then_some((Piece { from, to, bulge: 0.0 }, 3.0 + straight / tolerance))
}

/// The fewest lines and arcs, end to end, that keep to `path`: its ends
/// tried at its corners and at about `FIT_STOPS` places between, then each
/// joint slid to where its two pieces fit best. Two neighbouring places
/// can always be joined by a line, so there is always a fit.
fn pieces(path: &[Pt], step: f32, corners: &[usize], arcs: bool) -> Vec<Piece> {
    let n = path.len();
    let stride = (n / FIT_STOPS).max(1);
    let mut stops: Vec<usize> = (0..n).step_by(stride).chain(corners.iter().copied()).chain([n - 1]).collect();
    stops.sort_unstable();
    stops.dedup();
    let m = stops.len();
    // best[j]: the least cost of fitting up to stop j, and the piece that
    // ends there.
    let mut best: Vec<(f32, Option<(usize, Piece)>)> = vec![(f32::INFINITY, None); m];
    best[0].0 = 0.0;
    for j in 1..m {
        for i in 0..j {
            if !best[i].0.is_finite() {
                continue;
            }
            if let Some((piece, cost)) = fit(path, stops[i], stops[j], step, arcs, j == i + 1)
                && best[i].0 + cost < best[j].0
            {
                best[j] = (best[i].0 + cost, Some((i, piece)));
            }
        }
    }
    let mut out = Vec::new();
    let mut at = m - 1;
    while let Some((i, piece)) = best[at].1 {
        out.push(piece);
        at = i;
    }
    out.reverse();
    // Slide each joint to where its two pieces fit best together.
    for k in 1..out.len() {
        let (before, after) = (out[k - 1], out[k]);
        let joint = before.to;
        let mut chosen = (before, after, f32::INFINITY);
        let low = joint.saturating_sub(stride).max(before.from + 1);
        let high = (joint + stride).min(after.to - 1).max(low);
        for at in low..=high {
            let (Some((first, a)), Some((second, b))) =
                (fit(path, before.from, at, step, arcs, true), fit(path, at, after.to, step, arcs, true))
            else {
                continue;
            };
            if a + b < chosen.2 {
                chosen = (first, second, a + b);
            }
        }
        out[k - 1] = chosen.0;
        out[k] = chosen.1;
    }
    out
}

/// The path of lines and arcs that keeps to `path`, closed back to its
/// start when `closed`: a line, an arc or a line turning at corners when
/// it is only those, and a curve otherwise. Two lines that meet at a sharp
/// corner meet where their lines cross, as `vertices` puts a polyline's
/// corners; a stub of a piece at an open end, turned sharply off the
/// next, is the Pencil landing or lifting, and goes.
fn fitted(path: &[Pt], step: f32, window: f32, families: Families, closed: bool) -> HeldShape {
    let n = path.len();
    let length = (n - 1) as f32 * step;
    let corners = corners(path, window, step, false);
    let mut pieces = pieces(path, step, &corners, families.has(Families::ARCS));
    let turn_at = |a: &Piece, b: &Piece| {
        let (u, v) = (path[a.to].sub(path[a.from]), path[b.to].sub(path[b.from]));
        u.cross(v).atan2(u.dot(v)).abs().to_degrees()
    };
    let stub = |p: &Piece| ((p.to - p.from) as f32 * step) < STUB * length;
    if !closed {
        if pieces.len() > 1 && stub(&pieces[0]) && turn_at(&pieces[0], &pieces[1]) > CORNER {
            pieces.remove(0);
        }
        let last = pieces.len() - 1;
        if last > 0 && stub(&pieces[last]) && turn_at(&pieces[last - 1], &pieces[last]) > CORNER {
            pieces.pop();
        }
    }
    let mut points: Vec<Pt> = std::iter::once(path[pieces[0].from]).chain(pieces.iter().map(|p| path[p.to])).collect();
    for k in 1..pieces.len() {
        let (before, after) = (pieces[k - 1], pieces[k]);
        if before.bulge == 0.0 && after.bulge == 0.0 && turn_at(&before, &after) > CORNER {
            let lines = (fit_line(middle(&path[before.from..=before.to])), fit_line(middle(&path[after.from..=after.to])));
            let reach = (before.to - before.from).min(after.to - after.from) as f32 * step / 3.0;
            if let Some(p) = meet(lines.0, lines.1).filter(|p| p.to(points[k]) <= reach) {
                points[k] = p;
            }
        }
    }
    if closed {
        let last = points.len() - 1;
        points[last] = points[0];
    }
    let straight = pieces.iter().all(|p| p.bulge == 0.0);
    match (pieces.len(), straight, closed) {
        (1, true, false) => HeldShape::new(ShapeKind::Line, Geometry::Line { a: points[0], b: points[1] }),
        (1, false, false) => HeldShape::new(ShapeKind::Arc, Geometry::Arc { a: points[0], b: points[1], bulge: pieces[0].bulge }),
        (_, true, false) => HeldShape::new(ShapeKind::Polyline, Geometry::Corners { points, closed: false }),
        _ => HeldShape::new(
            ShapeKind::Curve,
            Geometry::Path { start: points[0], bends: pieces.iter().zip(&points[1..]).map(|(p, &to)| Bend { to, bulge: p.bulge }).collect(), closed },
        ),
    }
}

/// How far `mid` lies to the left of the chord from `a` to `b`, over the
/// chord's length.
fn bulge(a: Pt, b: Pt, mid: Pt) -> f32 {
    let chord = b.sub(a);
    let length = chord.length().max(1e-6);
    chord.cross(mid.sub(a.add(chord.scale(0.5)))) / (length * length)
}

impl HeldShape {
    /// Whether the shape has an end for the Pencil to carry on moving.
    pub fn is_open(&self) -> bool {
        match &self.geometry {
            Geometry::Line { .. } | Geometry::Arc { .. } => true,
            Geometry::Corners { closed, .. } | Geometry::Path { closed, .. } => !closed,
            Geometry::Ellipse { .. } => false,
        }
    }

    /// The Pencil moved on after the shape was read: an open shape's end
    /// follows it, an arc keeping its bow and a line its 15 degrees when
    /// it snaps them. A closed shape stays as it is.
    pub fn follow(&mut self, to: Pt) {
        let snaps = self.snaps_angle;
        match &mut self.geometry {
            Geometry::Line { a, b } => *b = if snaps { snap_angle(*a, to) } else { to },
            Geometry::Arc { b, .. } => *b = to,
            Geometry::Path { bends, closed: false, .. } => {
                if let Some(last) = bends.last_mut() {
                    last.to = to;
                }
            }
            Geometry::Corners { points, closed: false } => {
                if let Some(last) = points.last_mut() {
                    *last = to;
                }
            }
            Geometry::Corners { closed: true, .. } | Geometry::Path { closed: true, .. } | Geometry::Ellipse { .. } => {}
        }
    }

    /// Where an open shape begins and ends; none for a closed one.
    pub fn ends(&self) -> Option<(Pt, Pt)> {
        match &self.geometry {
            Geometry::Line { a, b } | Geometry::Arc { a, b, .. } => Some((*a, *b)),
            Geometry::Corners { points, closed: false } => Some((points[0], points[points.len() - 1])),
            Geometry::Path { start, bends, closed: false } => Some((*start, bends[bends.len() - 1].to)),
            Geometry::Corners { closed: true, .. } | Geometry::Path { closed: true, .. } | Geometry::Ellipse { .. } => None,
        }
    }

    /// An open shape's start moved to `to`, as its end follows the
    /// Pencil: onto the end of a shape already on the page.
    pub fn start_at(&mut self, to: Pt) {
        match &mut self.geometry {
            Geometry::Line { a, .. } | Geometry::Arc { a, .. } => *a = to,
            Geometry::Corners { points, closed: false } => points[0] = to,
            Geometry::Path { start, closed: false, .. } => *start = to,
            Geometry::Corners { closed: true, .. } | Geometry::Path { closed: true, .. } | Geometry::Ellipse { .. } => {}
        }
    }

    /// An open shape's end put at `to` exactly, its 15 degrees aside:
    /// onto the end of a shape already on the page.
    pub fn end_at(&mut self, to: Pt) {
        let snaps = std::mem::replace(&mut self.snaps_angle, false);
        self.follow(to);
        self.snaps_angle = snaps;
    }

    /// The open shape joined into one with the ink it meets: `before`, the
    /// points of a stroke ending where this one starts, and `after`, of one
    /// starting where this one ends, each straight from point to point;
    /// with `closes`, this one's end meets `before`'s start and the whole
    /// closes. Each corner where they meet is one point, so the pen draws
    /// it as one corner and not two ends; the stroke's points close to a
    /// straight line between their neighbours go, so a line drawn as a
    /// shape's samples is one line again. A closed shape stays as it is.
    pub fn join(&mut self, before: &[Pt], after: &[Pt], closes: bool) {
        let (start, mut bends) = match &self.geometry {
            Geometry::Line { a, b } => (*a, vec![Bend { to: *b, bulge: 0.0 }]),
            Geometry::Arc { a, b, bulge } => (*a, vec![Bend { to: *b, bulge: *bulge }]),
            Geometry::Corners { points, closed: false } => (points[0], points[1..].iter().map(|&to| Bend { to, bulge: 0.0 }).collect()),
            Geometry::Path { start, bends, closed: false } => (*start, bends.clone()),
            Geometry::Corners { closed: true, .. } | Geometry::Path { closed: true, .. } | Geometry::Ellipse { .. } => return,
        };
        let mut first = start;
        if before.len() >= 2 {
            let kept = simplified(before);
            first = kept[0];
            let mut joined: Vec<Bend> = kept[1..kept.len() - 1].iter().map(|&to| Bend { to, bulge: 0.0 }).collect();
            joined.push(Bend { to: start, bulge: 0.0 });
            joined.append(&mut bends);
            bends = joined;
        }
        if after.len() >= 2 {
            bends.extend(simplified(after)[1..].iter().map(|&to| Bend { to, bulge: 0.0 }));
        }
        if closes && let Some(last) = bends.last_mut() {
            last.to = first;
        }
        let straight = bends.iter().all(|b| b.bulge == 0.0);
        self.snaps_angle = false;
        if straight {
            let mut points: Vec<Pt> = std::iter::once(first).chain(bends.iter().map(|b| b.to)).collect();
            if closes {
                points.pop();
            }
            self.kind = match (closes, points.len()) {
                (false, 2) => ShapeKind::Line,
                (false, _) => ShapeKind::Polyline,
                (true, 3) => ShapeKind::Triangle,
                (true, _) => ShapeKind::Polygon,
            };
            self.geometry = if self.kind == ShapeKind::Line {
                Geometry::Line { a: points[0], b: points[1] }
            } else {
                Geometry::Corners { points, closed: closes }
            };
        } else {
            self.kind = ShapeKind::Curve;
            self.geometry = Geometry::Path { start: first, bends, closed: closes };
        }
    }

    /// The shape's own points, in order, and for a closed one back to its
    /// start and on past it by `overlap` points.
    pub fn outline(&self, overlap: f32) -> Vec<Pt> {
        let mut out = Vec::new();
        match &self.geometry {
            Geometry::Line { a, b } => edge(*a, *b, &mut out),
            Geometry::Corners { points, closed } => {
                let mut ring = points.clone();
                if *closed {
                    ring.push(points[0]);
                }
                for w in ring.windows(2) {
                    edge(w[0], w[1], &mut out);
                }
                if *closed && overlap > 0.0 {
                    // On along the first sides again.
                    let mut left = overlap;
                    for w in ring.windows(2) {
                        let d = w[0].to(w[1]);
                        if d <= 0.0 {
                            continue;
                        }
                        let end = if d >= left { w[0].add(w[1].sub(w[0]).scale(left / d)) } else { w[1] };
                        edge(w[0], end, &mut out);
                        left -= d;
                        if left <= 0.0 {
                            break;
                        }
                    }
                }
            }
            Geometry::Arc { a, b, bulge } => arc_points(*a, *b, *bulge, &mut out),
            Geometry::Path { start, bends, closed } => {
                let mut from = *start;
                out.push(from);
                for bend in bends {
                    if bend.bulge == 0.0 {
                        edge(from, bend.to, &mut out);
                    } else {
                        arc_points(from, bend.to, bend.bulge, &mut out);
                    }
                    from = bend.to;
                }
                if *closed && overlap > 0.0 {
                    // On along the start of the path again.
                    let ring = out.clone();
                    let mut left = overlap;
                    for w in ring.windows(2) {
                        let d = w[0].to(w[1]);
                        if d <= 0.0 {
                            continue;
                        }
                        if d >= left {
                            out.push(w[0].add(w[1].sub(w[0]).scale(left / d)));
                            break;
                        }
                        out.push(w[1]);
                        left -= d;
                    }
                }
            }
            Geometry::Ellipse { centre, rx, ry, angle, start, clockwise } => {
                let perimeter = std::f32::consts::PI * (3.0 * (rx + ry) - ((3.0 * rx + ry) * (rx + 3.0 * ry)).sqrt());
                let around = std::f32::consts::TAU * (1.0 + overlap / perimeter.max(1e-3));
                let steps = curve_steps(rx.max(*ry), around);
                let sign = if *clockwise { 1.0 } else { -1.0 };
                let (cos, sin) = (angle.cos(), angle.sin());
                for i in 0..=steps {
                    let t = start + sign * around * i as f32 / steps as f32;
                    let (u, v) = (rx * t.cos(), ry * t.sin());
                    out.push(Pt::new(centre.x + u * cos - v * sin, centre.y + u * sin + v * cos));
                }
            }
        }
        out
    }

    /// The shape as samples for `brush`'s pen: the outline a second apart,
    /// each with `like`'s force and angles, the first at `like`'s time.
    pub fn samples(&self, brush: InkBrush, like: InkSample) -> Vec<InkSample> {
        let style = brush.style();
        let outline = self.outline(style.taper_start + style.taper_end);
        outline.iter().enumerate().map(|(i, p)| InkSample { x: p.x, y: p.y, t: like.t + i as f64, ..like }).collect()
    }
}

/// An arc from `a` to `b` bowed by `bulge`, onto `out`, `a` left out when
/// `out` already ends there; a straight line when it is too flat for a
/// circle.
fn arc_points(a: Pt, b: Pt, bulge: f32, out: &mut Vec<Pt>) {
    let chord = b.sub(a);
    let length = chord.length();
    let mid = a.add(chord.scale(0.5)).add(Pt::new(-chord.y, chord.x).scale(bulge));
    match circle(a, mid, b) {
        None => edge(a, b, out),
        Some((centre, radius)) => {
            let (u, m, v) = (a.sub(centre), mid.sub(centre), b.sub(centre));
            let first = u.cross(m).atan2(u.dot(m));
            let second = m.cross(v).atan2(m.dot(v));
            let swept = first + second;
            let start = u.y.atan2(u.x);
            let steps = curve_steps(radius, swept.abs()).max((length / 2.0) as usize).max(2);
            let skip = usize::from(out.last().is_some_and(|last| last.to(a) <= 1e-3));
            for i in skip..=steps {
                let t = start + swept * i as f32 / steps as f32;
                out.push(centre.add(Pt::new(t.cos(), t.sin()).scale(radius)));
            }
        }
    }
}

/// `points` with each one that lies within a twentieth of a point of the
/// line its neighbours kept make left out, Douglas and Peucker's way; the
/// first and last always stay.
fn simplified(points: &[Pt]) -> Vec<Pt> {
    fn keep(points: &[Pt], from: usize, to: usize, out: &mut Vec<bool>) {
        if to <= from + 1 {
            return;
        }
        let (a, b) = (points[from], points[to]);
        let d = b.sub(a);
        let squared = d.dot(d).max(1e-12);
        let (far, at) = (from + 1..to)
            .map(|i| {
                let p = points[i];
                (p.to(a.add(d.scale((p.sub(a).dot(d) / squared).clamp(0.0, 1.0)))), i)
            })
            .fold((0.0f32, from), |best, c| if c.0 > best.0 { c } else { best });
        if far > 0.05 {
            out[at] = true;
            keep(points, from, at, out);
            keep(points, at, to, out);
        }
    }
    let mut kept = vec![false; points.len()];
    kept[0] = true;
    kept[points.len() - 1] = true;
    keep(points, 0, points.len() - 1, &mut kept);
    let mut out: Vec<Pt> = points.iter().zip(kept).filter(|(_, k)| *k).map(|(p, _)| *p).collect();
    // A point kept to split at, on a run that turned out straight, lies on
    // the line between the ones either side of it, and goes too.
    let mut i = 1;
    while i + 1 < out.len() {
        let (a, p, b) = (out[i - 1], out[i], out[i + 1]);
        let d = b.sub(a);
        if p.to(a.add(d.scale((p.sub(a).dot(d) / d.dot(d).max(1e-12)).clamp(0.0, 1.0)))) <= 0.05 {
            out.remove(i);
        } else {
            i += 1;
        }
    }
    out
}

/// Points round a curve of `radius` through `angle` radians, a few degrees
/// or two points apart, whichever is closer.
fn curve_steps(radius: f32, angle: f32) -> usize {
    let by_angle = angle / 4f32.to_radians();
    let by_length = radius * angle / 2.0;
    (by_angle.max(by_length).ceil() as usize).clamp(8, 4096)
}

/// A straight side from `a` to `b`, `a` left out when `out` already ends
/// there: points a few apart, and close either side of each end, so the
/// pens' newest-three average keeps the corners sharp.
fn edge(a: Pt, b: Pt, out: &mut Vec<Pt>) {
    if out.last().is_none_or(|last| last.to(a) > 1e-3) {
        out.push(a);
    }
    let length = a.to(b);
    if length <= 0.0 {
        return;
    }
    let mut at = Vec::new();
    for d in [0.3f32, 0.9] {
        if d < length / 2.0 {
            at.push(d);
        }
    }
    let mut d = 3.9f32;
    while d < length - 3.9 {
        at.push(d);
        d += 3.0;
    }
    for d in [length - 0.9, length - 0.3] {
        if d > length / 2.0 {
            at.push(d);
        }
    }
    at.sort_by(f32::total_cmp);
    let mut previous = 0.0f32;
    for d in at {
        if d - previous >= 0.25 && length - d >= 0.25 {
            out.push(a.add(b.sub(a).scale(d / length)));
            previous = d;
        }
    }
    out.push(b);
}

// MARK: C boundary

/// A shape a hold read, held for the app.
pub struct InkHeldShape {
    shape: HeldShape,
}

/// The shape the stroke through `samples` was meant to be, of the
/// `Families` bits in `families`, or null for a stroke too short to be
/// one. Free it with `ink_shape_free`. A bit no family has aborts.
///
/// # Safety
/// `samples` points at `count` samples, or `count` is 0.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_read(samples: *const InkSample, count: usize, families: u32) -> *mut InkHeldShape {
    assert!(families & !Families::ALL.0 == 0, "ink_shape_read: families {families:#x} name no family");
    let samples = if count == 0 { &[][..] } else { unsafe { std::slice::from_raw_parts(samples, count) } };
    let points: Vec<Pt> = samples.iter().map(|s| Pt::new(s.x, s.y)).collect();
    match read_shape(&points, Families(families)) {
        Some(shape) => Box::into_raw(Box::new(InkHeldShape { shape })),
        None => std::ptr::null_mut(),
    }
}

/// The shape's `ShapeKind`, as its number.
///
/// # Safety
/// `shape` came from `ink_shape_read` and is not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_kind(shape: *const InkHeldShape) -> u32 {
    assert!(!shape.is_null(), "ink_shape_kind: shape is null");
    unsafe { &*shape }.shape.kind as u32
}

/// Whether the shape's end follows the Pencil.
///
/// # Safety
/// As for `ink_shape_kind`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_is_open(shape: *const InkHeldShape) -> bool {
    assert!(!shape.is_null(), "ink_shape_is_open: shape is null");
    unsafe { &*shape }.shape.is_open()
}

/// Where an open shape begins and ends, into `ends` as x, y, x, y; false,
/// with `ends` untouched, for a closed one.
///
/// # Safety
/// As for `ink_shape_kind`; `ends` is four writable floats.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_ends(shape: *const InkHeldShape, ends: *mut f32) -> bool {
    assert!(!shape.is_null() && !ends.is_null(), "ink_shape_ends: a null pointer");
    let Some((a, b)) = unsafe { &*shape }.shape.ends() else { return false };
    unsafe { std::slice::from_raw_parts_mut(ends, 4) }.copy_from_slice(&[a.x, a.y, b.x, b.y]);
    true
}

/// An open shape's start, with `start`, or its end, otherwise, put at
/// (x, y) exactly.
///
/// # Safety
/// As for `ink_shape_kind`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_meet(shape: *mut InkHeldShape, start: bool, x: f32, y: f32) {
    assert!(!shape.is_null(), "ink_shape_meet: shape is null");
    assert!(x.is_finite() && y.is_finite(), "ink_shape_meet: a point off the page's plane");
    let shape = &mut unsafe { &mut *shape }.shape;
    if start { shape.start_at(Pt::new(x, y)) } else { shape.end_at(Pt::new(x, y)) }
}

/// The open shape joined with the strokes it meets: `before`'s samples end
/// where it starts, `after`'s start where it ends, either count 0 for
/// none, and `closes` closes it onto `before`'s start.
///
/// # Safety
/// As for `ink_shape_kind`; `before` and `after` point at their counts of
/// samples, or the count is 0.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_join(
    shape: *mut InkHeldShape,
    before: *const InkSample,
    before_count: usize,
    after: *const InkSample,
    after_count: usize,
    closes: bool,
) {
    assert!(!shape.is_null(), "ink_shape_join: shape is null");
    let points = |samples: *const InkSample, count: usize| -> Vec<Pt> {
        if count == 0 { Vec::new() } else { unsafe { std::slice::from_raw_parts(samples, count) }.iter().map(|s| Pt::new(s.x, s.y)).collect() }
    };
    let (before, after) = (points(before, before_count), points(after, after_count));
    unsafe { &mut *shape }.shape.join(&before, &after, closes);
}

/// The Pencil moved on to (x, y).
///
/// # Safety
/// As for `ink_shape_kind`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_follow(shape: *mut InkHeldShape, x: f32, y: f32) {
    assert!(!shape.is_null(), "ink_shape_follow: shape is null");
    assert!(x.is_finite() && y.is_finite(), "ink_shape_follow: a point off the page's plane");
    unsafe { &mut *shape }.shape.follow(Pt::new(x, y));
}

/// The shape as samples for the brush's pen, to be freed with
/// `ink_samples_free`. A brush this build cannot draw aborts.
///
/// # Safety
/// As for `ink_shape_kind`; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_samples(shape: *const InkHeldShape, brush: InkBrush, like: InkSample, count: *mut usize) -> *mut InkSample {
    assert!(!shape.is_null(), "ink_shape_samples: shape is null");
    let samples = unsafe { &*shape }.shape.samples(brush, like);
    unsafe { boxed(samples, count) }
}

/// # Safety
/// `samples` and `count` came from one `ink_shape_samples` call, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_samples_free(samples: *mut InkSample, count: usize) {
    unsafe { unbox(samples, count) };
}

/// # Safety
/// `shape` came from `ink_shape_read`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_shape_free(shape: *mut InkHeldShape) {
    assert!(!shape.is_null(), "ink_shape_free: shape is null");
    drop(unsafe { Box::from_raw(shape) });
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A hand's wobble: a slow wave across the line, `amount` points.
    fn wobble(i: usize, amount: f32) -> f32 {
        amount * ((i as f32 * 0.06).sin() * 0.6 + (i as f32 * 0.17).sin() * 0.4)
    }

    fn through(points: &[(f32, f32)], spacing: f32, shake: f32) -> Vec<Pt> {
        let mut out = Vec::new();
        for w in points.windows(2) {
            let (a, b) = (Pt::new(w[0].0, w[0].1), Pt::new(w[1].0, w[1].1));
            let d = a.to(b);
            let steps = (d / spacing).ceil().max(1.0) as usize;
            let normal = Pt::new(-(b.y - a.y) / d, (b.x - a.x) / d);
            for i in 0..steps {
                let p = a.add(b.sub(a).scale(i as f32 / steps as f32));
                out.push(p.add(normal.scale(wobble(out.len(), shake))));
            }
        }
        let last = points[points.len() - 1];
        out.push(Pt::new(last.0, last.1));
        out
    }

    fn round(cx: f32, cy: f32, rx: f32, ry: f32, from: f32, to: f32, shake: f32) -> Vec<Pt> {
        let steps = 200;
        (0..=steps)
            .map(|i| {
                let t = from + (to - from) * i as f32 / steps as f32;
                let r = 1.0 + wobble(i, shake) / rx;
                Pt::new(cx + rx * r * t.cos(), cy + ry * r * t.sin())
            })
            .collect()
    }

    fn kind(points: &[Pt]) -> Option<ShapeKind> {
        read_shape(points, Families::ALL).map(|s| s.kind)
    }

    /// Every family but the line's 15 degrees.
    const FREE_ANGLES: Families = Families(Families::ALL.0 & !Families::ANGLES);

    #[test]
    fn a_wobbly_line_is_a_line_between_its_ends() {
        let drawn = through(&[(10.0, 10.0), (60.0, 200.0)], 1.5, 3.0);
        let shape = read_shape(&drawn, FREE_ANGLES).expect("a shape");
        assert_eq!(shape.kind, ShapeKind::Line);
        assert_eq!(shape.geometry, Geometry::Line { a: drawn[0], b: drawn[drawn.len() - 1] });
    }

    #[test]
    fn a_line_near_a_fifteen_degree_angle_lies_on_it_and_keeps_it_as_it_follows() {
        // Drawn at 75.3 degrees: it lies at 75, as it follows too.
        let drawn = through(&[(10.0, 10.0), (60.0, 200.0)], 1.5, 3.0);
        let mut shape = read_shape(&drawn, Families::ALL).expect("a line");
        let angle = |shape: &HeldShape| {
            let Geometry::Line { a, b } = shape.geometry else { panic!("{shape:?}") };
            (b.y - a.y).atan2(b.x - a.x).to_degrees()
        };
        assert!((angle(&shape) - 75.0).abs() < 1e-3, "{}", angle(&shape));
        shape.follow(Pt::new(208.0, 12.0));
        assert!(angle(&shape).abs() < 1e-3, "near level is level: {}", angle(&shape));
        // Ten degrees off any is left as drawn.
        shape.follow(Pt::new(208.0, 10.0 + 198.0 * 10f32.to_radians().tan() + 198.0 * 0.0));
        assert!((angle(&shape) - 10.0).abs() < 0.1, "{}", angle(&shape));
    }

    #[test]
    fn a_dab_held_still_is_no_shape() {
        assert_eq!(kind(&through(&[(10.0, 10.0), (14.0, 12.0)], 0.5, 0.2)), None);
        assert_eq!(kind(&[Pt::new(3.0, 3.0)]), None);
    }

    #[test]
    fn a_gentle_curve_is_an_arc_through_its_ends() {
        let drawn = round(100.0, 300.0, 200.0, 200.0, -2.2, -0.9, 1.5);
        let shape = read_shape(&drawn, Families::ALL).expect("a shape");
        assert_eq!(shape.kind, ShapeKind::Arc);
        let Geometry::Arc { a, b, bulge } = shape.geometry else { panic!() };
        assert!(a.to(drawn[0]) < 2.0 && b.to(drawn[drawn.len() - 1]) < 2.0);
        assert!(bulge.abs() > 0.05, "it bows: {bulge}");
    }

    #[test]
    fn a_tick_and_an_arrow_turn_at_their_corners() {
        let tick = read_shape(&through(&[(0.0, 100.0), (30.0, 140.0), (110.0, 20.0)], 1.0, 1.0), Families::ALL).expect("a tick");
        assert_eq!(tick.kind, ShapeKind::Polyline);
        let Geometry::Corners { points, closed: false } = &tick.geometry else { panic!() };
        assert_eq!(points.len(), 3);
        assert!(points[1].to(Pt::new(30.0, 140.0)) < 3.0, "the corner is where the sides meet: {:?}", points[1]);
        // Shaft, then one barb back and the other: four points.
        let arrow = read_shape(&through(&[(0.0, 100.0), (120.0, 60.0), (95.0, 55.0), (110.0, 80.0)], 1.0, 0.5), Families::ALL).expect("an arrow");
        let Geometry::Corners { points, .. } = &arrow.geometry else { panic!("{arrow:?}") };
        assert_eq!(points.len(), 4);
    }

    #[test]
    fn closed_shapes_by_their_corners() {
        let triangle = through(&[(50.0, 0.0), (100.0, 90.0), (0.0, 90.0), (50.0, 2.0)], 1.0, 1.0);
        assert_eq!(kind(&triangle), Some(ShapeKind::Triangle));
        let rectangle = through(&[(0.0, 0.0), (160.0, 3.0), (158.0, 100.0), (2.0, 98.0), (1.0, 4.0)], 1.0, 1.2);
        let shape = read_shape(&rectangle, Families::ALL).expect("a rectangle");
        assert_eq!(shape.kind, ShapeKind::Rectangle);
        let Geometry::Corners { points, closed: true } = &shape.geometry else { panic!() };
        // Drawn within a degree of level, so level, with square corners.
        assert!((points[0].y - points[1].y).abs() < 1e-3 && (points[1].x - points[2].x).abs() < 1e-3, "{points:?}");
        let pentagon: Vec<(f32, f32)> =
            (0..=5).map(|i| { let t = -1.5708 + i as f32 * std::f32::consts::TAU / 5.0; (100.0 + 80.0 * t.cos(), 100.0 + 80.0 * t.sin()) }).collect();
        assert_eq!(kind(&through(&pentagon, 1.0, 1.0)), Some(ShapeKind::Polygon));
    }

    /// A rectangle drawn by hand: corners rounded over `corner` points,
    /// turned `tilt` degrees, starting partway along its top and running
    /// a little past where it began.
    fn hand_rectangle(w: f32, h: f32, corner: f32, tilt: f32) -> Vec<Pt> {
        let mut path = Vec::new();
        let (c, s) = (tilt.to_radians().cos(), tilt.to_radians().sin());
        let turn = |p: Pt| Pt::new(200.0 + p.x * c - p.y * s, 200.0 + p.x * s + p.y * c);
        let corners = [(w, 0.0, 0.0f32), (w, h, 90.0), (0.0, h, 180.0), (0.0, 0.0, 270.0)];
        path.push(Pt::new(w * 0.3, 0.0));
        for (x, y, heading) in corners {
            // Straight to the corner's start, then round it.
            let a = heading.to_radians();
            let (dx, dy) = (a.cos(), a.sin());
            let before = Pt::new(x - dx * corner, y - dy * corner);
            path.extend(through(&[(path[path.len() - 1].x, path[path.len() - 1].y), (before.x, before.y)], 1.0, 0.8).into_iter().skip(1));
            let centre = Pt::new(before.x - dy * corner, before.y + dx * corner);
            for i in 1..=12 {
                let t = a - std::f32::consts::FRAC_PI_2 + std::f32::consts::FRAC_PI_2 * i as f32 / 12.0;
                path.push(Pt::new(centre.x + corner * t.cos(), centre.y + corner * t.sin()));
            }
        }
        path.extend(through(&[(path[path.len() - 1].x, path[path.len() - 1].y), (w * 0.4, 1.0)], 1.0, 0.8).into_iter().skip(1));
        path.into_iter().map(turn).collect()
    }

    #[test]
    fn a_rectangle_with_rounded_corners_is_one_with_square_ones() {
        let shape = read_shape(&hand_rectangle(180.0, 110.0, 6.0, 0.0), Families::ALL).expect("a rectangle");
        assert_eq!(shape.kind, ShapeKind::Rectangle);
        let Geometry::Corners { points, .. } = &shape.geometry else { panic!() };
        let width = points[0].to(points[1]).max(points[1].to(points[2]));
        assert!((width - 180.0).abs() < 4.0, "{points:?}");
        // Turned 20 degrees, it stays turned, and square.
        let shape = read_shape(&hand_rectangle(150.0, 90.0, 5.0, 20.0), Families::ALL).expect("a turned rectangle");
        assert_eq!(shape.kind, ShapeKind::Rectangle);
        let Geometry::Corners { points, .. } = &shape.geometry else { panic!() };
        let side = points[1].sub(points[0]);
        let angle = side.y.atan2(side.x).to_degrees().rem_euclid(90.0);
        assert!((angle - 20.0).abs() < 3.0, "{angle}");
        let next = points[2].sub(points[1]);
        assert!(side.dot(next).abs() < 1e-2 * side.length() * next.length(), "square");
    }

    #[test]
    fn a_circle_drawn_past_its_start_is_a_circle() {
        let drawn = round(300.0, 300.0, 70.0, 70.0, 2.0, 2.0 + 6.9, 2.0);
        let shape = read_shape(&drawn, Families::ALL).expect("a circle");
        assert_eq!(shape.kind, ShapeKind::Circle);
        let Geometry::Ellipse { centre, rx, .. } = shape.geometry else { panic!() };
        assert!(centre.to(Pt::new(300.0, 300.0)) < 3.0 && (rx - 70.0).abs() < 3.0, "{centre:?} {rx}");
    }

    #[test]
    fn round_shapes_by_how_round() {
        assert_eq!(kind(&round(100.0, 100.0, 60.0, 58.0, 0.3, 0.3 + 6.4, 1.5)), Some(ShapeKind::Circle));
        let ellipse = read_shape(&round(100.0, 100.0, 90.0, 40.0, 1.0, 1.0 + 6.2, 1.5), Families::ALL).expect("an ellipse");
        assert_eq!(ellipse.kind, ShapeKind::Ellipse);
        let Geometry::Ellipse { rx, ry, .. } = ellipse.geometry else { panic!() };
        assert!((rx - 90.0).abs() < 6.0 && (ry - 40.0).abs() < 6.0, "{rx} {ry}");
    }

    #[test]
    fn a_scribble_stays_a_scribble() {
        let mut state = 7u32;
        let mut next = || {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 8) as f32 / (1u32 << 24) as f32
        };
        let (mut x, mut y, mut heading) = (100.0f32, 100.0f32, 0.0f32);
        let scribble: Vec<Pt> = (0..400)
            .map(|_| {
                heading += (next() - 0.5) * 1.6;
                x += heading.cos() * 1.5;
                y += heading.sin() * 1.5;
                Pt::new(x, y)
            })
            .collect();
        // Held, it becomes the lines and arcs that follow it.
        let shape = read_shape(&scribble, Families::ALL).expect("a scribble snaps too");
        assert_eq!(shape.kind, ShapeKind::Curve);
        let (most, _) = strays(&scribble, &shape);
        assert!(most < 7.5, "it keeps to the scribble: {most}");
    }

    /// How far the drawn points lie from the shape's line: the farthest,
    /// and on average.
    fn strays(drawn: &[Pt], shape: &HeldShape) -> (f32, f32) {
        let line = shape.outline(0.0);
        let off = |p: Pt| {
            line.windows(2)
                .map(|w| {
                    let (a, b) = (w[0], w[1]);
                    let d = b.sub(a);
                    let t = (p.sub(a).dot(d) / d.dot(d).max(1e-9)).clamp(0.0, 1.0);
                    p.to(a.add(d.scale(t)))
                })
                .fold(f32::MAX, f32::min)
        };
        let all: Vec<f32> = drawn.iter().map(|p| off(*p)).collect();
        (all.iter().copied().fold(0.0, f32::max), all.iter().sum::<f32>() / all.len() as f32)
    }

    /// An arc drawn round (`cx`, `cy`), as `round` draws one, from where
    /// the path so far ends.
    fn on_round(path: &mut Vec<Pt>, cx: f32, cy: f32, r: f32, from: f32, to: f32, shake: f32) {
        path.extend(round(cx, cy, r, r, from, to, shake).into_iter().skip(1));
    }

    fn on_through(path: &mut Vec<Pt>, to: (f32, f32), shake: f32) {
        let last = path[path.len() - 1];
        path.extend(through(&[(last.x, last.y), to], 1.5, shake).into_iter().skip(1));
    }

    /// Strokes no clean shape fits, and a few that one does, each as a
    /// hand would draw it, and the kind each should snap to.
    fn corpus() -> Vec<(&'static str, Vec<Pt>, ShapeKind)> {
        use std::f32::consts::{FRAC_PI_2, PI};
        let mut out = Vec::new();
        // A candy cane: up a shaft, over the top and down a little.
        let mut cane = through(&[(100.0, 320.0), (100.0, 140.0)], 1.5, 1.5);
        on_round(&mut cane, 135.0, 140.0, 35.0, PI, 2.0 * PI, 1.0);
        on_through(&mut cane, (170.0, 170.0), 1.0);
        out.push(("candy cane", cane, ShapeKind::Curve));
        // A J: down, then round the bottom to the left.
        let mut j = through(&[(200.0, 40.0), (200.0, 200.0)], 1.5, 1.5);
        on_round(&mut j, 165.0, 200.0, 35.0, 0.0, PI * 0.95, 1.0);
        out.push(("J", j, ShapeKind::Curve));
        // A U: down, round the bottom, up.
        let mut u = through(&[(100.0, 40.0), (100.0, 180.0)], 1.5, 1.5);
        on_round(&mut u, 150.0, 180.0, 50.0, PI, 0.0, 1.0);
        on_through(&mut u, (200.0, 40.0), 1.5);
        out.push(("U", u, ShapeKind::Curve));
        // An S: two bows, the second the other way.
        let mut s = round(150.0, 100.0, 50.0, 50.0, 0.0, -PI, 1.0);
        on_round(&mut s, 100.0, 150.0, 50.0, -FRAC_PI_2, FRAC_PI_2, 1.0);
        out.push(("S-curve", s, ShapeKind::Curve));
        // A hook: along, then tight round at the end.
        let mut hook = through(&[(50.0, 50.0), (250.0, 50.0)], 1.5, 1.5);
        on_round(&mut hook, 250.0, 75.0, 25.0, -FRAC_PI_2, FRAC_PI_2, 0.8);
        out.push(("hook", hook, ShapeKind::Curve));
        out.push(("zigzag", through(&[(0.0, 100.0), (40.0, 40.0), (80.0, 100.0), (120.0, 40.0), (160.0, 100.0)], 1.0, 1.0), ShapeKind::Polyline));
        out.push(("wobbly line", through(&[(10.0, 10.0), (260.0, 100.0)], 1.5, 3.0), ShapeKind::Line));
        // A spiral's first turn and a quarter, closing in: one that comes
        // back nearer its start reads as a circle.
        let spiral: Vec<Pt> = (0..=300)
            .map(|i| {
                let t = i as f32 / 300.0 * 2.5 * PI;
                let r = 90.0 - 60.0 * t / (2.5 * PI) + wobble(i, 1.0);
                Pt::new(200.0 + r * t.cos(), 200.0 + r * t.sin())
            })
            .collect();
        out.push(("spiral start", spiral, ShapeKind::Curve));
        out.push(("arrow", through(&[(0.0, 100.0), (120.0, 60.0), (95.0, 55.0), (110.0, 80.0)], 1.0, 0.5), ShapeKind::Polyline));
        // A wave, and a D: a closed stroke no polygon or ellipse fits.
        let wave: Vec<Pt> = (0..=300).map(|i| Pt::new(i as f32, 100.0 + 30.0 * (i as f32 / 300.0 * 2.0 * PI).sin() + wobble(i, 1.0))).collect();
        out.push(("wave", wave, ShapeKind::Curve));
        let mut d = through(&[(100.0, 250.0), (100.0, 50.0)], 1.5, 1.5);
        on_round(&mut d, 100.0, 150.0, 100.0, -FRAC_PI_2, FRAC_PI_2, 1.5);
        out.push(("D", d, ShapeKind::Curve));
        out
    }

    #[test]
    fn every_stroke_in_the_corpus_snaps_and_keeps_to_its_ink() {
        let mut snapped = 0;
        let corpus = corpus();
        for (name, drawn, expected) in &corpus {
            let shape = read_shape(drawn, Families::ALL).unwrap_or_else(|| panic!("{name} snapped to nothing"));
            snapped += 1;
            let (most, mean) = strays(drawn, &shape);
            let pieces = match &shape.geometry {
                Geometry::Path { bends, .. } => format!("{} bends, {} bowed", bends.len(), bends.iter().filter(|b| b.bulge != 0.0).count()),
                Geometry::Corners { points, .. } => format!("{} corners", points.len()),
                _ => String::new(),
            };
            eprintln!("{name:>13}: {:?} {pieces}, strays {most:.1} at most, {mean:.2} on average", shape.kind);
            assert_eq!(shape.kind, *expected, "{name}: {shape:?}");
            assert!(most < 7.5 && mean < 2.5, "{name} strays {most} at most, {mean} on average");
        }
        eprintln!("snapped {snapped} of {}", corpus.len());
        assert_eq!(snapped, corpus.len());
    }

    #[test]
    fn every_stroke_long_enough_snaps_and_quickly() {
        // Random walks from smooth to jagged, short to long, under every
        // family and none: each snaps, read in well under a frame.
        let mut state = 11u32;
        let mut next = || {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 8) as f32 / (1u32 << 24) as f32
        };
        let mut slowest = std::time::Duration::ZERO;
        for k in 0..300 {
            let (mut x, mut y, mut heading) = (300.0f32, 300.0f32, next() * std::f32::consts::TAU);
            let jag = 0.05 + next() * 1.5;
            let count = 20 + (next() * 900.0) as usize;
            let step = 0.5 + next() * 2.5;
            let stroke: Vec<Pt> = (0..count)
                .map(|_| {
                    heading += (next() - 0.5) * jag;
                    x += heading.cos() * step;
                    y += heading.sin() * step;
                    Pt::new(x, y)
                })
                .collect();
            let families = if k % 2 == 0 { Families::ALL } else { Families(0) };
            let started = std::time::Instant::now();
            let shape = read_shape(&stroke, families);
            slowest = slowest.max(started.elapsed());
            assert!(shape.is_some(), "stroke {k} of {count} samples snapped to nothing");
        }
        eprintln!("slowest read: {slowest:?}");
    }

    #[test]
    fn the_fit_keeps_its_pieces_few() {
        // A candy cane is a line into an arc, not a string of pieces, and
        // an S two bows.
        let corpus = corpus();
        let bends = |name: &str| {
            let (_, drawn, _) = corpus.iter().find(|c| c.0 == name).expect(name);
            match read_shape(drawn, Families::ALL).expect(name).geometry {
                Geometry::Path { bends, .. } => bends,
                other => panic!("{name}: {other:?}"),
            }
        };
        let cane = bends("candy cane");
        assert!(cane.len() <= 3 && cane[0].bulge == 0.0 && cane[1].bulge != 0.0, "{cane:?}");
        let s = bends("S-curve");
        assert!(s.len() == 2 && s[0].bulge.signum() != s[1].bulge.signum(), "{s:?}");
        let u = bends("U");
        assert!(u.len() == 3 && u[0].bulge == 0.0 && u[1].bulge != 0.0 && u[2].bulge == 0.0, "{u:?}");
    }

    #[test]
    fn a_family_off_falls_through_to_the_next_fit() {
        let corpus = corpus();
        let stroke = |name: &str| corpus.iter().find(|c| c.0 == name).expect(name).1.clone();
        // Arcs off: a candy cane is all lines.
        let no_arcs = Families(Families::ALL.0 & !Families::ARCS);
        let cane = read_shape(&stroke("candy cane"), no_arcs).expect("still a shape");
        assert_eq!(cane.kind, ShapeKind::Polyline);
        assert!(strays(&stroke("candy cane"), &cane).0 < 7.5);
        // Everything off: every stroke still snaps, to its lines and arcs.
        for (name, drawn, _) in &corpus {
            let shape = read_shape(drawn, Families(0)).unwrap_or_else(|| panic!("{name} snapped to nothing with every family off"));
            let (most, _) = strays(drawn, &shape);
            assert!(most < 7.5, "{name} with every family off strays {most}: {shape:?}");
        }
        // Circles off: a round ring is an ellipse; ellipses off, a curve.
        let ring = round(100.0, 100.0, 60.0, 58.0, 0.3, 0.3 + 6.4, 1.5);
        assert_eq!(kind(&ring), Some(ShapeKind::Circle));
        assert_eq!(read_shape(&ring, Families(Families::ALL.0 & !Families::CIRCLES)).map(|s| s.kind), Some(ShapeKind::Ellipse));
        let curve = read_shape(&ring, Families(Families::ALL.0 & !Families::ELLIPSES)).expect("a ring");
        assert_eq!(curve.kind, ShapeKind::Curve);
        assert!(!curve.is_open());
        // Rectangles off: four square corners are a polygon; polygons off
        // too, the closed lines that follow them.
        let box_ = hand_rectangle(180.0, 110.0, 6.0, 0.0);
        let no_rectangles = Families(Families::ALL.0 & !Families::RECTANGLES);
        assert_eq!(read_shape(&box_, no_rectangles).map(|s| s.kind), Some(ShapeKind::Polygon));
        let closed = read_shape(&box_, Families(no_rectangles.0 & !Families::POLYGONS & !Families::ELLIPSES)).expect("a box");
        assert!(!closed.is_open(), "{closed:?}");
    }

    #[test]
    fn a_nearly_square_rectangle_is_a_square_with_squares_on() {
        let drawn = hand_rectangle(150.0, 141.0, 5.0, 0.0);
        let sides = |families: Families| {
            let Geometry::Corners { points, .. } = read_shape(&drawn, families).expect("a rectangle").geometry else { panic!() };
            (points[0].to(points[1]), points[1].to(points[2]))
        };
        let (w, h) = sides(Families::ALL);
        assert!((w - h).abs() < 1e-3, "{w} {h}");
        let (w, h) = sides(Families(Families::ALL.0 & !Families::SQUARES));
        assert!((w - h).abs() > 5.0, "{w} {h}");
    }

    #[test]
    fn six_held_lines_join_into_one_closed_hexagon_at_shared_corners() {
        let corners: Vec<Pt> = (0..6).map(|i| { let t = i as f32 * std::f32::consts::TAU / 6.0; Pt::new(200.0 + 100.0 * t.cos(), 200.0 + 100.0 * t.sin()) }).collect();
        let line = |a: Pt, b: Pt| HeldShape::new(ShapeKind::Line, Geometry::Line { a, b });
        // The first line alone; each next one joined onto the path so far,
        // as its samples, the pen's points a second apart.
        let mut chain = line(corners[0], corners[1]);
        for i in 1..6 {
            let so_far = chain.outline(0.0);
            let mut next = line(corners[i], corners[(i + 1) % 6]);
            next.join(&so_far, &[], i == 5);
            chain = next;
        }
        assert_eq!(chain.kind, ShapeKind::Polygon);
        let Geometry::Corners { points, closed: true } = &chain.geometry else { panic!("{chain:?}") };
        assert_eq!(points.len(), 6, "one point a corner, no more: {points:?}");
        for (p, c) in points.iter().zip(&corners) {
            assert!(p.to(*c) < 1e-3, "{p:?} {c:?}");
        }
        // Drawn by the pen it runs on past its start, so the seam is one
        // corner too.
        let outline = chain.outline(8.0);
        assert!(outline[outline.len() - 1].to(corners[0]) > 7.0);
    }

    #[test]
    fn a_shape_joined_between_two_strokes_runs_through_them_and_keeps_its_bow() {
        let arc = HeldShape::new(ShapeKind::Arc, Geometry::Arc { a: Pt::new(100.0, 0.0), b: Pt::new(200.0, 0.0), bulge: 0.3 });
        let before = HeldShape::new(ShapeKind::Line, Geometry::Line { a: Pt::new(0.0, 0.0), b: Pt::new(100.0, 0.0) }).outline(0.0);
        let after = HeldShape::new(ShapeKind::Line, Geometry::Line { a: Pt::new(200.0, 0.0), b: Pt::new(200.0, 100.0) }).outline(0.0);
        let mut joined = arc.clone();
        joined.join(&before, &after, false);
        assert_eq!(joined.kind, ShapeKind::Curve);
        let Geometry::Path { start, bends, closed: false } = &joined.geometry else { panic!("{joined:?}") };
        assert_eq!(*start, Pt::new(0.0, 0.0));
        assert_eq!(bends.iter().map(|b| (b.to, b.bulge)).collect::<Vec<_>>(), vec![
            (Pt::new(100.0, 0.0), 0.0), (Pt::new(200.0, 0.0), 0.3), (Pt::new(200.0, 100.0), 0.0),
        ]);
        let mut moved = arc;
        moved.start_at(Pt::new(90.0, 5.0));
        moved.end_at(Pt::new(210.0, 3.0));
        assert_eq!(moved.ends(), Some((Pt::new(90.0, 5.0), Pt::new(210.0, 3.0))));
    }

    #[test]
    fn a_curves_end_follows_the_pencil_keeping_its_bows() {
        let (_, drawn, _) = corpus().into_iter().find(|c| c.0 == "candy cane").expect("a cane");
        let mut shape = read_shape(&drawn, Families::ALL).expect("a cane");
        let before = shape.clone();
        shape.follow(Pt::new(190.0, 200.0));
        let (Geometry::Path { bends: was, .. }, Geometry::Path { bends: now, .. }) = (&before.geometry, &shape.geometry) else { panic!() };
        assert_eq!(now.last().map(|b| b.to), Some(Pt::new(190.0, 200.0)));
        assert_eq!(now.iter().map(|b| b.bulge).collect::<Vec<_>>(), was.iter().map(|b| b.bulge).collect::<Vec<_>>());
        assert_eq!(now[..now.len() - 1], was[..was.len() - 1]);
    }

    #[test]
    fn an_open_shapes_end_follows_and_a_closed_one_stays() {
        let mut line = read_shape(&through(&[(0.0, 0.0), (100.0, 0.0)], 1.0, 0.5), Families::ALL).expect("a line");
        line.follow(Pt::new(100.0, 50.0));
        assert_eq!(line.geometry, Geometry::Line { a: Pt::new(0.0, 0.0), b: Pt::new(100.0, 50.0) });
        let mut circle = read_shape(&round(0.0, 0.0, 50.0, 50.0, 0.0, 6.4, 1.0), Families::ALL).expect("a circle");
        let before = circle.clone();
        circle.follow(Pt::new(300.0, 300.0));
        assert_eq!(circle, before);
        assert!(!circle.is_open());
    }

    #[test]
    fn the_samples_draw_the_shape_and_a_closed_one_overlaps_its_start_by_its_tapers() {
        let mut brush = InkBrush { kind: InkPenKind::Fountain as u32, version: BRUSH_VERSION, rgba: 0xFF, width_um: 450, tip_sharpness: 500, pressure_sensitivity: 500, tip_flatness: 0, stabilization: 1000, line: INK_LINE_SOLID };
        let like = InkSample { x: 0.0, y: 0.0, t: 5.0, force: 0.3, altitude: 1.0, azimuth: 0.0, roll: 0.0 };
        let square = HeldShape::new(
            ShapeKind::Rectangle,
            Geometry::Corners { points: vec![Pt::new(0.0, 0.0), Pt::new(100.0, 0.0), Pt::new(100.0, 100.0), Pt::new(0.0, 100.0)], closed: true },
        );
        let samples = square.samples(brush, like);
        assert_eq!(samples[0].t, 5.0);
        assert!(samples.windows(2).all(|w| w[1].t - w[0].t == 1.0), "a second apart");
        assert!(samples.iter().all(|s| s.force == 0.3));
        let style = brush.style();
        let last = samples[samples.len() - 1];
        assert!((last.x - (style.taper_start + style.taper_end)).abs() < 1e-3 && last.y == 0.0, "on past the start: {last:?}");
        // Drawn by the pen at full stabilization, the line keeps to the
        // square: no knot is more than a third of a point off its sides.
        let mut stroke = InkStroke::new(style);
        stroke.add(&samples);
        stroke.finish();
        for k in stroke.kept() {
            let off = [k.y.abs(), (k.x - 100.0).abs(), (k.y - 100.0).abs(), k.x.abs()].into_iter().fold(f32::MAX, f32::min);
            assert!(off < 0.35, "a knot {off} points off the square: {k:?}");
        }
        brush.kind = InkPenKind::Ball as u32;
        brush.tip_sharpness = 0;
        let ball = square.samples(brush, like);
        assert_eq!((ball[ball.len() - 1].x, ball[ball.len() - 1].y), (0.0, 0.0), "no taper, no overlap");
    }
}
