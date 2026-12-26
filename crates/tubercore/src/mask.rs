//! What the erasers leave of a stroke.
//!
//! A stroke is drawn as the union of a disc at every point of its curve and
//! the quad between neighbours (`mesh.rs`). Its mask is the areas the eraser
//! swept, each one of two kinds:
//!
//! - **Standard** takes every disc of the line it touches, the whole width
//!   of the line there, so what is left are pieces of the line with round
//!   ends, cut across where the eraser crossed.
//! - **Precise** cuts the line exactly along its own outline: a disc it
//!   covers whole goes, and one it only reaches into stays, carved by the
//!   capsules of the eraser's path, which every renderer subtracts. So the
//!   precision eraser can shave the edge of a stroke, and a hole it makes in
//!   a filled scribble is the shape of the eraser's path.
//!
//! A fill (`fill.rs`) is an area and has no width to be taken across, so
//! either kind cuts it along the eraser's outline.
//!
//! The shape is drawn again from the samples and the mask whenever it is
//! needed, as the rest of a stroke is: the mask never cuts the samples.
//!
//! A curve is indexed once, by a grid of its points, so the mask and the
//! eraser's question of whether it touches a stroke cost what is near the
//! eraser rather than the whole stroke: an erase is redrawn on every move of
//! the Pencil, and a scribble is thousands of points.

use super::*;

/// An erase that takes the whole width of the line wherever it touches it.
pub const INK_ERASE_STANDARD: u32 = 0;
/// An erase that cuts the line exactly along its own outline.
pub const INK_ERASE_PRECISE: u32 = 1;

/// One move of a precise erase: the eraser from `a` to `b`, `r` either
/// side, in the stroke's own coordinates. The ink inside is cut away.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkCapsule {
    pub ax: f32,
    pub ay: f32,
    pub bx: f32,
    pub by: f32,
    pub r: f32,
}

impl InkCapsule {
    pub fn distance(&self, x: f32, y: f32) -> f32 {
        distance_to_segment(x, y, self.ax, self.ay, self.bx, self.by)
    }
}

/// What carves one point of a piece, its disc and the quad to the next
/// point: `count` of the shape's capsules from `first`. `covered` is 1 when
/// a capsule holds the whole disc, so the point draws nothing of its own
/// and is kept only to carry the line to the edge of the cut.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct InkKnotCut {
    pub first: u32,
    pub count: u32,
    pub covered: u32,
}

/// How far past a point's disc a capsule is still listed for it, in page
/// points, so the quad to the next point is carved too: points lie at most
/// a point apart (`curve_spacing`), and a neighbour's half-width differs by
/// a fraction of that.
const QUAD_SLACK: f32 = 1.5;

/// A stroke's curve, and a grid of where its points are, made the first
/// time something asks what is near: most strokes are only ever drawn. A
/// fill's is its outline (`fill.rs`): points of no width, a ring at a time.
pub struct InkCurve {
    pub knots: Vec<InkKnot>,
    /// Whether a dash begins at each point; empty for a solid line. The points
    /// are only those with ink, so between two dashes there are none.
    begins: Vec<bool>,
    /// Where each ring of a fill starts in `knots`; empty for a line.
    pub(crate) rings: Vec<u32>,
    grid: std::sync::OnceLock<Grid>,
    /// How far along the curve each point is, made the first time the
    /// standard eraser's bite measures it.
    lengths: std::sync::OnceLock<Vec<f32>>,
}

struct Grid {
    /// The widest half-width on the curve.
    widest: f32,
    origin: (f32, f32),
    cell: f32,
    columns: usize,
    rows: usize,
    /// Cell `c` holds `order[starts[c]..starts[c + 1]]`.
    starts: Vec<u32>,
    order: Vec<u32>,
}

impl Grid {
    fn new(knots: &[InkKnot]) -> Grid {
        let (mut x0, mut y0, mut x1, mut y1) = (f32::MAX, f32::MAX, f32::MIN, f32::MIN);
        let mut widest: f32 = 0.0;
        for k in knots {
            x0 = x0.min(k.x);
            y0 = y0.min(k.y);
            x1 = x1.max(k.x);
            y1 = y1.max(k.y);
            widest = widest.max(k.r);
        }
        let (w, h) = ((x1 - x0).max(1e-3), (y1 - y0).max(1e-3));
        // Cells a few half-widths across, but never more than a few per
        // point: a long thin line in a huge box needs no million cells.
        let n = knots.len() as f32;
        let cell = (2.0 * widest).max(4.0).max((w * h / (4.0 * n)).sqrt());
        let columns = (w / cell) as usize + 1;
        let rows = (h / cell) as usize + 1;
        let mut starts = vec![0u32; columns * rows + 1];
        let index = |k: &InkKnot| (((k.y - y0) / cell) as usize).min(rows - 1) * columns + (((k.x - x0) / cell) as usize).min(columns - 1);
        for k in knots {
            starts[index(k) + 1] += 1;
        }
        for c in 0..columns * rows {
            starts[c + 1] += starts[c];
        }
        let mut fill = starts.clone();
        let mut order = vec![0u32; knots.len()];
        for (i, k) in knots.iter().enumerate() {
            let c = index(k);
            order[fill[c] as usize] = i as u32;
            fill[c] += 1;
        }
        Grid { widest, origin: (x0, y0), cell, columns, rows, starts, order }
    }
}

impl InkCurve {
    pub fn new(knots: Vec<InkKnot>) -> InkCurve {
        assert!(!knots.is_empty(), "a curve has no points");
        InkCurve { knots, begins: Vec::new(), rings: Vec::new(), grid: std::sync::OnceLock::new(), lengths: std::sync::OnceLock::new() }
    }

    /// The curve of a stroke record that passes its check.
    pub fn of_record(brush: InkBrush, points: &[InkPoint]) -> InkCurve {
        let mut curve = InkCurve::new(record_curve(brush, points));
        if brush.kind == INK_FILL {
            curve.rings = ring_starts(points);
        } else if brush.line() != InkLine::Solid {
            (curve.knots, curve.begins) = dash::dashes(brush.line(), brush.style().width, &curve.knots);
        }
        curve
    }

    /// Whether the line is broken before point `i`: another dash begins there.
    fn is_broken_before(&self, i: usize) -> bool {
        self.begins.get(i).is_some_and(|&begins| begins)
    }

    /// The dashes, each its own piece; a solid line whole.
    fn dashes(&self) -> Vec<Vec<InkKnot>> {
        if self.begins.is_empty() {
            return vec![self.knots.clone()];
        }
        let starts = || (0..self.knots.len()).filter(|&i| i == 0 || self.begins[i]);
        starts().zip(starts().skip(1).chain([self.knots.len()])).map(|(from, to)| self.knots[from..to].to_vec()).collect()
    }

    pub fn is_fill(&self) -> bool {
        !self.rings.is_empty()
    }

    /// How far along the curve each point is, from its first.
    fn lengths(&self) -> &[f32] {
        self.lengths.get_or_init(|| {
            let mut s = 0.0f32;
            let mut out = Vec::with_capacity(self.knots.len());
            for (i, k) in self.knots.iter().enumerate() {
                if i > 0 {
                    let p = self.knots[i - 1];
                    s += distance(p.x, p.y, k.x, k.y);
                }
                out.push(s);
            }
            out
        })
    }

    /// Calls `visit` with every point whose disc may lie within `reach` of
    /// the segment from `a` to `b`, and perhaps a few more; each once.
    fn near(&self, a: (f32, f32), b: (f32, f32), reach: f32, mut visit: impl FnMut(usize)) {
        let grid = self.grid.get_or_init(|| Grid::new(&self.knots));
        let pad = reach + grid.widest;
        let (x0, y0) = (a.0.min(b.0) - pad, a.1.min(b.1) - pad);
        let (x1, y1) = (a.0.max(b.0) + pad, a.1.max(b.1) + pad);
        let column = |x: f32| ((x - grid.origin.0) / grid.cell).floor();
        let row = |y: f32| ((y - grid.origin.1) / grid.cell).floor();
        let (c0, c1) = (column(x0).max(0.0), column(x1).min(grid.columns as f32 - 1.0));
        let (r0, r1) = (row(y0).max(0.0), row(y1).min(grid.rows as f32 - 1.0));
        if c0 > c1 || r0 > r1 {
            return;
        }
        let (c0, c1, r0, r1) = (c0 as usize, c1 as usize, r0 as usize, r1 as usize);
        if (c1 - c0 + 1) * (r1 - r0 + 1) > self.knots.len() {
            // An eraser bigger than the stroke: every point is near.
            (0..self.knots.len()).for_each(visit);
            return;
        }
        for r in r0..=r1 {
            let from = grid.starts[r * grid.columns + c0] as usize;
            let to = grid.starts[r * grid.columns + c1 + 1] as usize;
            for &i in &grid.order[from..to] {
                visit(i as usize);
            }
        }
    }
}

/// The ink a mask leaves of a curve.
pub struct InkShape {
    /// Pieces of the line, each the discs it is drawn with.
    pub pieces: Vec<Vec<InkKnot>>,
    /// For each piece, what carves each of its points; empty when no
    /// precise erase reaches the stroke, which is the usual case.
    pub cuts: Vec<Vec<InkKnotCut>>,
    pub capsules: Vec<InkCapsule>,
    /// For each point of the curve, whether any of its ink is left; empty
    /// for a fill.
    pub(crate) left: Vec<bool>,
    /// What is left of a fill, which has no pieces: `None` for a line, and
    /// for a fill with nothing left.
    pub area: Option<FilledArea>,
}

impl InkShape {
    /// Whether a sweep touches any ink left.
    pub fn touches(&self, curve: &InkCurve, sweep: InkSweep) -> bool {
        assert!(sweep.radius.is_finite() && sweep.radius > 0.0, "an eraser's radius must be positive: {sweep:?}");
        if curve.is_fill() {
            return self.area.as_ref().is_some_and(|area| area.touches(sweep));
        }
        let mut hit = false;
        curve.near((sweep.ax, sweep.ay), (sweep.bx, sweep.by), sweep.radius, |i| {
            if !hit && self.left[i] {
                let k = curve.knots[i];
                hit = distance_to_segment(k.x, k.y, sweep.ax, sweep.ay, sweep.bx, sweep.by) < sweep.radius + k.r;
            }
        });
        hit
    }
}

/// What a standard eraser's move takes past its circle, as stretches of the
/// curve, each the points along it in the stroke's own coordinates.
///
/// The standard eraser takes more of a line than its circle covers: a touch at
/// the end of a letter's stroke takes it back to where it crosses another, or
/// about the circle's radius of it where nothing crosses. So from each run of
/// points `sweep` takes that still had ink, the bite goes on along the curve
/// either way for `reach`, measured along the line, and stops short of the
/// first point whose disc touches other ink: one of
/// `others` (the discs of the other strokes near it, in this stroke's
/// coordinates) or a part of this stroke far enough along it not to be its
/// own neighbour. It stops, too, where the line already has no ink. The
/// piece left ends against what it ran into.
///
/// Each stretch is kept as a standard area along it at the smallest radius,
/// which takes the discs within their own half-width of it, so each is
/// drawn in from its far end by that half-width and the area takes what the
/// bite reached and no more. A stretch shorter than that is left out.
pub fn standard_bite(curve: &InkCurve, shape: &InkShape, sweep: InkSweep, reach: f32, others: &[InkKnot]) -> Vec<Vec<(f32, f32)>> {
    assert!(sweep.radius.is_finite() && sweep.radius > 0.0, "an eraser's radius must be positive: {sweep:?}");
    assert!(reach.is_finite() && reach >= 0.0, "a bite's reach must not be negative: {reach}");
    if curve.is_fill() {
        // An area runs into nothing and has no length to take back.
        return Vec::new();
    }
    let knots = &curve.knots;
    let n = knots.len();
    let mut newly = vec![false; n];
    let mut any = false;
    curve.near((sweep.ax, sweep.ay), (sweep.bx, sweep.by), sweep.radius, |i| {
        let k = knots[i];
        if shape.left[i] && distance_to_segment(k.x, k.y, sweep.ax, sweep.ay, sweep.bx, sweep.by) < sweep.radius + k.r {
            newly[i] = true;
            any = true;
        }
    });
    if !any || reach <= 0.0 {
        return Vec::new();
    }
    let lengths = curve.lengths();
    let others = (!others.is_empty()).then(|| InkCurve::new(others.to_vec()));
    let mut bitten = vec![false; n];
    // Whether point `i` touches ink it should stop short of.
    let touches_other = |i: usize, bitten: &[bool]| {
        let k = knots[i];
        let mut hit = false;
        if let Some(others) = &others {
            others.near((k.x, k.y), (k.x, k.y), k.r, |j| {
                let o = others.knots[j];
                hit = hit || distance(k.x, k.y, o.x, o.y) < k.r + o.r;
            });
        }
        if !hit {
            curve.near((k.x, k.y), (k.x, k.y), k.r, |j| {
                if hit || !shape.left[j] || newly[j] || bitten[j] {
                    return;
                }
                let o = knots[j];
                let apart = (lengths[i] - lengths[j]).abs();
                hit = apart > 2.0 * (k.r + o.r) && distance(k.x, k.y, o.x, o.y) < k.r + o.r;
            });
        }
        hit
    };
    let mut i = 0;
    while i < n {
        if !newly[i] {
            i += 1;
            continue;
        }
        let first = i;
        while i + 1 < n && newly[i + 1] {
            i += 1;
        }
        let last = i;
        // Back from the run's first point, then on from its last.
        let mut j = first;
        while j > 0 {
            let at = j - 1;
            if !shape.left[at] || newly[at] || bitten[at] || lengths[first] - lengths[at] > reach || touches_other(at, &bitten) {
                break;
            }
            bitten[at] = true;
            j = at;
        }
        let mut j = last;
        while j + 1 < n {
            let at = j + 1;
            if !shape.left[at] || newly[at] || bitten[at] || lengths[at] - lengths[last] > reach || touches_other(at, &bitten) {
                break;
            }
            bitten[at] = true;
            j = at;
        }
        i += 1;
    }
    // Each stretch bitten, drawn in at an end that has ink beyond it.
    let mut out = Vec::new();
    let mut i = 0;
    while i < n {
        if !bitten[i] {
            i += 1;
            continue;
        }
        let first = i;
        while i + 1 < n && bitten[i + 1] {
            i += 1;
        }
        let last = i;
        i += 1;
        let kept_beyond = |at: Option<usize>| at.is_some_and(|a| a < n && shape.left[a] && !newly[a] && !bitten[a]);
        let mut from = first;
        let mut to = last;
        if kept_beyond(first.checked_sub(1)) {
            while from <= to && lengths[from] - lengths[first] < knots[first].r {
                from += 1;
            }
        }
        if kept_beyond(Some(last + 1)) {
            while to >= from && lengths[last] - lengths[to] < knots[last].r {
                if to == 0 {
                    break;
                }
                to -= 1;
            }
        }
        if from > to || (from == to && lengths[last] - lengths[first] < knots[last].r) {
            continue;
        }
        let points: Vec<(f32, f32)> = knots[from..=to].iter().map(|k| (k.x, k.y)).collect();
        let tolerance = knots[from..=to].iter().map(|k| k.r).fold(f32::MAX, f32::min) * 0.25;
        out.push(simplify(&points, tolerance.max(0.02)));
    }
    out
}

/// `points` with those dropped that lie within `tolerance` of the line the
/// rest draw: Douglas and Peucker's.
fn simplify(points: &[(f32, f32)], tolerance: f32) -> Vec<(f32, f32)> {
    if points.len() <= 2 {
        return points.to_vec();
    }
    let mut keep = vec![false; points.len()];
    keep[0] = true;
    keep[points.len() - 1] = true;
    let mut stack = vec![(0usize, points.len() - 1)];
    while let Some((a, b)) = stack.pop() {
        let (pa, pb) = (points[a], points[b]);
        let mut far = (0usize, 0.0f32);
        for (k, p) in points.iter().enumerate().take(b).skip(a + 1) {
            let d = distance_to_segment(p.0, p.1, pa.0, pa.1, pb.0, pb.1);
            if d > far.1 {
                far = (k, d);
            }
        }
        if far.1 > tolerance {
            keep[far.0] = true;
            stack.push((a, far.0));
            stack.push((far.0, b));
        }
    }
    points.iter().zip(keep).filter(|(_, k)| *k).map(|(p, _)| *p).collect()
}

/// The areas' places in page points: each area a list of moves, a dab when
/// it has one place.
fn moves(area: &InkArea, places: &[InkPlace]) -> Vec<((f32, f32), (f32, f32))> {
    let from = area.first as usize;
    let line: Vec<(f32, f32)> =
        places[from..from + area.count as usize].iter().map(|p| (p.x as f32 / POSITION_UNITS as f32, p.y as f32 / POSITION_UNITS as f32)).collect();
    if line.len() == 1 {
        return vec![(line[0], line[0])];
    }
    line.windows(2).map(|w| (w[0], w[1])).collect()
}

/// What `areas` leave of `curve`. The areas must pass `StrokeRecord::check`.
pub fn mask(curve: &InkCurve, areas: &[InkArea], places: &[InkPlace]) -> InkShape {
    let knots = &curve.knots;
    let n = knots.len();
    if curve.is_fill() {
        let swept = areas.iter().flat_map(|area| {
            let r = area.radius as f32 / POSITION_UNITS as f32;
            moves(area, places).into_iter().map(move |(a, b)| InkCapsule { ax: a.0, ay: a.1, bx: b.0, by: b.1, r })
        });
        let area = FilledArea::new(knots, &curve.rings, swept.collect());
        return InkShape { pieces: Vec::new(), cuts: Vec::new(), capsules: Vec::new(), left: Vec::new(), area };
    }
    if areas.is_empty() {
        return InkShape { pieces: curve.dashes(), cuts: Vec::new(), capsules: Vec::new(), left: vec![true; n], area: None };
    }
    let mut taken = vec![false; n];
    let mut covered = vec![false; n];
    let mut capsules: Vec<InkCapsule> = Vec::new();
    // Which capsule reaches which point, as (point, capsule).
    let mut reaches: Vec<(u32, u32)> = Vec::new();
    for area in areas {
        let radius = area.radius as f32 / POSITION_UNITS as f32;
        for (a, b) in moves(area, places) {
            match area.kind {
                INK_ERASE_STANDARD => curve.near(a, b, radius, |i| {
                    let k = knots[i];
                    if !taken[i] && distance_to_segment(k.x, k.y, a.0, a.1, b.0, b.1) < radius + k.r {
                        taken[i] = true;
                    }
                }),
                INK_ERASE_PRECISE => {
                    let capsule = InkCapsule { ax: a.0, ay: a.1, bx: b.0, by: b.1, r: radius };
                    let c = capsules.len() as u32;
                    let mut reached = false;
                    curve.near(a, b, radius + QUAD_SLACK, |i| {
                        let k = knots[i];
                        let d = capsule.distance(k.x, k.y);
                        if d < radius + k.r + QUAD_SLACK {
                            reached = true;
                            reaches.push((i as u32, c));
                            if d + k.r <= radius {
                                covered[i] = true;
                            }
                        }
                    });
                    if reached {
                        capsules.push(capsule);
                    }
                }
                kind => panic!("there is no erase kind {kind}"),
            }
        }
    }
    let open = |j: usize| !taken[j] && !covered[j];
    // A covered point next to one with ink left stays, to carry the line to
    // the cut's edge, where the capsules carve it.
    let joined = |i: usize| i > 0 && i < n && !curve.is_broken_before(i);
    let kept: Vec<bool> = (0..n).map(|i| open(i) || (!taken[i] && ((joined(i) && open(i - 1)) || (joined(i + 1) && open(i + 1))))).collect();

    reaches.sort_unstable();
    reaches.dedup();
    let carving = !reaches.is_empty();
    let is_dot = |i: usize| curve.is_broken_before(i) && (i + 1 == n || curve.is_broken_before(i + 1));
    let mut out_capsules: Vec<InkCapsule> = Vec::new();
    let mut pieces = Vec::new();
    let mut cuts = Vec::new();
    let mut piece: Vec<InkKnot> = Vec::new();
    let mut piece_cuts: Vec<InkKnotCut> = Vec::new();
    let mut at = 0usize;
    let mut previous: Option<(Vec<u32>, InkKnotCut)> = None;
    let end_piece = |piece: &mut Vec<InkKnot>, piece_cuts: &mut Vec<InkKnotCut>, pieces: &mut Vec<Vec<InkKnot>>, cuts: &mut Vec<Vec<InkKnotCut>>, is_dot: bool| {
        // One point left of a longer line is a crumb of it, and a dot is a
        // whole dash.
        if piece.len() > 1 || (piece.len() == 1 && is_dot) {
            pieces.push(std::mem::take(piece));
            if carving {
                cuts.push(std::mem::take(piece_cuts));
            }
        }
        piece.clear();
        piece_cuts.clear();
    };
    for i in 0..n {
        let start = at;
        while at < reaches.len() && reaches[at].0 as usize == i {
            at += 1;
        }
        if !kept[i] || curve.is_broken_before(i) {
            end_piece(&mut piece, &mut piece_cuts, &mut pieces, &mut cuts, i > 0 && is_dot(i - 1));
            previous = None;
        }
        if !kept[i] {
            continue;
        }
        piece.push(knots[i]);
        if carving {
            let list: Vec<u32> = reaches[start..at].iter().map(|r| r.1).collect();
            let mut cut = match &previous {
                Some((last, cut)) if *last == list => *cut,
                _ => {
                    let cut = InkKnotCut { first: out_capsules.len() as u32, count: list.len() as u32, covered: 0 };
                    out_capsules.extend(list.iter().map(|&c| capsules[c as usize]));
                    cut
                }
            };
            cut.covered = covered[i] as u32;
            piece_cuts.push(cut);
            previous = Some((list, cut));
        }
    }
    end_piece(&mut piece, &mut piece_cuts, &mut pieces, &mut cuts, is_dot(n - 1));
    InkShape { pieces, cuts, capsules: out_capsules, left: (0..n).map(open).collect(), area: None }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn line(from: (f32, f32), to: (f32, f32), r: f32, count: usize) -> Vec<InkKnot> {
        (0..count)
            .map(|i| {
                let u = i as f32 / (count - 1) as f32;
                InkKnot { x: from.0 + (to.0 - from.0) * u, y: from.1 + (to.1 - from.1) * u, r }
            })
            .collect()
    }

    fn scribble(count: usize, seed: u32) -> Vec<InkKnot> {
        let mut state = seed;
        let mut next = || {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 8) as f32 / (1u32 << 24) as f32
        };
        let (mut x, mut y, mut heading) = (200.0f32, 200.0f32, 0.0f32);
        (0..count)
            .map(|_| {
                heading += (next() - 0.5) * 0.9;
                x = (x + heading.cos() * 0.7).clamp(0.0, 400.0);
                y = (y + heading.sin() * 0.7).clamp(0.0, 400.0);
                InkKnot { x, y, r: 0.4 + next() * 0.6 }
            })
            .collect()
    }

    fn area(kind: u32, radius: f32, path: &[(f32, f32)], places: &mut Vec<InkPlace>) -> InkArea {
        let first = places.len() as u32;
        places.extend(path.iter().map(|p| InkPlace { x: (p.0 * 1024.0) as i32, y: (p.1 * 1024.0) as i32 }));
        InkArea { radius: (radius * 1024.0) as u32, first, count: path.len() as u32, kind }
    }

    /// The standard mask before the grid: every point against every move.
    fn taken_by_brute_force(knots: &[InkKnot], areas: &[InkArea], places: &[InkPlace]) -> Vec<bool> {
        knots
            .iter()
            .map(|k| {
                areas.iter().any(|area| {
                    let radius = area.radius as f32 / 1024.0;
                    moves(area, places).iter().any(|(a, b)| distance_to_segment(k.x, k.y, a.0, a.1, b.0, b.1) < radius + k.r)
                })
            })
            .collect()
    }

    #[test]
    fn the_grid_takes_what_every_point_against_every_move_takes() {
        for seed in 0..20 {
            let knots = scribble(3000, seed);
            let curve = InkCurve::new(knots.clone());
            let mut places = Vec::new();
            let path: Vec<(f32, f32)> = (0..40).map(|i| (50.0 + i as f32 * 8.0, 120.0 + (i as f32 * 0.4).sin() * 90.0)).collect();
            let areas = vec![area(INK_ERASE_STANDARD, 3.0 + seed as f32, &path, &mut places), area(INK_ERASE_STANDARD, 6.0, &[(210.0, 210.0)], &mut places)];
            let shape = mask(&curve, &areas, &places);
            let taken = taken_by_brute_force(&knots, &areas, &places);
            let mut expected = Vec::new();
            let mut piece = Vec::new();
            for (k, gone) in knots.iter().zip(&taken) {
                if *gone {
                    if piece.len() > 1 {
                        expected.push(std::mem::take(&mut piece));
                    }
                    piece.clear();
                } else {
                    piece.push(*k);
                }
            }
            if piece.len() > 1 {
                expected.push(piece);
            }
            assert_eq!(shape.pieces, expected, "seed {seed}");
            assert!(shape.cuts.is_empty() && shape.capsules.is_empty());
        }
    }

    #[test]
    fn standard_takes_the_whole_width_and_precise_only_what_it_covers() {
        // A line 4 points wide along y = 0, and an eraser 2 points across
        // brushing its top edge.
        let curve = InkCurve::new(line((0.0, 0.0), (100.0, 0.0), 2.0, 201));
        let path = [(50.0, -2.5), (50.0, -2.4)];
        let mut places = Vec::new();
        let standard = mask(&curve, &[area(INK_ERASE_STANDARD, 1.0, &path, &mut places)], &places);
        assert_eq!(standard.pieces.len(), 2, "standard cut the line across");
        let mut places = Vec::new();
        let precise = mask(&curve, &[area(INK_ERASE_PRECISE, 1.0, &path, &mut places)], &places);
        assert_eq!(precise.pieces.len(), 1, "precise left the line whole, only shaved");
        assert_eq!(precise.pieces[0].len(), 201);
        let cut: Vec<_> = precise.cuts[0].iter().filter(|c| c.count > 0).collect();
        assert!(!cut.is_empty(), "the shaved points are carved");
        assert!(cut.iter().all(|c| c.covered == 0), "no disc is covered whole");
        for c in &precise.cuts[0] {
            for capsule in &precise.capsules[c.first as usize..(c.first + c.count) as usize] {
                assert_eq!(capsule.r, 1.0);
            }
        }
    }

    #[test]
    fn a_precise_cut_through_the_line_keeps_a_point_each_side_to_reach_the_cut() {
        let curve = InkCurve::new(line((0.0, 0.0), (100.0, 0.0), 1.0, 201));
        let mut places = Vec::new();
        let areas = [area(INK_ERASE_PRECISE, 5.0, &[(50.0, -20.0), (50.0, 20.0)], &mut places)];
        let shape = mask(&curve, &areas, &places);
        assert_eq!(shape.pieces.len(), 2);
        let left = &shape.pieces[0];
        let right = &shape.pieces[1];
        // The last point of the left piece is the first one the cut covers:
        // the line runs on into the cut, and is carved at its edge.
        let last = left[left.len() - 1];
        assert!(last.x > 46.0 - 1e-3 && last.x < 46.5, "the left piece ends at {}", last.x);
        assert_eq!(shape.cuts[0].last().map(|c| c.covered), Some(1));
        assert!(right[0].x < 54.0 + 1e-3 && right[0].x > 53.5, "the right piece starts at {}", right[0].x);
        assert!(!shape.touches(&curve, InkSweep { ax: 50.0, ay: -20.0, bx: 50.0, by: 20.0, radius: 3.0 }));
        assert!(shape.touches(&curve, InkSweep { ax: 40.0, ay: -20.0, bx: 40.0, by: 20.0, radius: 3.0 }));
    }

    #[test]
    fn a_precise_erase_over_everything_leaves_nothing() {
        let curve = InkCurve::new(scribble(500, 3));
        let mut places = Vec::new();
        let areas = [area(INK_ERASE_PRECISE, 2000.0, &[(0.0, 0.0)], &mut places)];
        assert!(mask(&curve, &areas, &places).pieces.is_empty());
    }

    #[test]
    fn points_with_the_same_capsules_share_one_list() {
        let curve = InkCurve::new(line((0.0, 0.0), (100.0, 0.0), 1.0, 201));
        let mut places = Vec::new();
        let areas = [area(INK_ERASE_PRECISE, 10.0, &[(50.0, -10.5)], &mut places)];
        let shape = mask(&curve, &areas, &places);
        assert_eq!(shape.capsules.len(), 1, "one dab, listed once for every point it reaches");
    }

    /// The line left of `curve` once a dab at `at`, `radius` across, and
    /// its bite have taken their part, as each piece's first and last x.
    fn bitten(curve: &InkCurve, at: (f32, f32), radius: f32, reach: f32, others: &[InkKnot]) -> Vec<(f32, f32)> {
        let before = mask(curve, &[], &[]);
        let sweep = InkSweep { ax: at.0, ay: at.1, bx: at.0, by: at.1, radius };
        let mut places = Vec::new();
        let mut areas = vec![area(INK_ERASE_STANDARD, radius, &[at], &mut places)];
        for path in standard_bite(curve, &before, sweep, reach, others) {
            let first = places.len() as u32;
            places.extend(path.iter().map(|p| InkPlace { x: (p.0 * 1024.0).round() as i32, y: (p.1 * 1024.0).round() as i32 }));
            areas.push(InkArea { radius: 1, first, count: path.len() as u32, kind: INK_ERASE_STANDARD });
        }
        mask(curve, &areas, &places).pieces.iter().map(|p| (p[0].x, p[p.len() - 1].x)).collect()
    }

    #[test]
    fn the_standard_bite_takes_a_radius_more_of_the_line_past_the_circle() {
        let curve = InkCurve::new(line((0.0, 0.0), (200.0, 0.0), 1.0, 801));
        // Without the bite the dab takes x past 94: within 6 of 100.
        let pieces = bitten(&curve, (100.0, 0.0), 5.0, 0.0, &[]);
        assert_eq!(pieces.len(), 2);
        assert!((pieces[0].1 - 94.0).abs() <= 0.25 && (pieces[1].0 - 106.0).abs() <= 0.25, "{pieces:?}");
        // With it, 20 points more each way.
        let pieces = bitten(&curve, (100.0, 0.0), 5.0, 20.0, &[]);
        assert_eq!(pieces.len(), 2);
        assert!((pieces[0].1 - 74.0).abs() <= 0.5 && (pieces[1].0 - 126.0).abs() <= 0.5, "{pieces:?}");
    }

    #[test]
    fn the_standard_bite_stops_where_the_line_runs_into_other_ink() {
        let curve = InkCurve::new(line((0.0, 0.0), (200.0, 0.0), 1.0, 801));
        // A line across at x = 85: the bite stops short of touching it,
        // and the far side, where nothing crosses, takes its full reach.
        let across = line((85.0, -30.0), (85.0, 30.0), 1.0, 241);
        let pieces = bitten(&curve, (100.0, 0.0), 5.0, 20.0, &across);
        assert_eq!(pieces.len(), 2);
        assert!(pieces[0].1 > 86.5 && pieces[0].1 < 88.0, "the piece ends against the crossing: {pieces:?}");
        assert!((pieces[1].0 - 126.0).abs() <= 0.5, "{pieces:?}");
    }

    #[test]
    fn the_standard_bite_stops_where_the_line_crosses_itself() {
        // Along y = 0 to x = 100, round a loop, and back across the line
        // at x = 60, going on downwards.
        let mut knots = line((0.0, 0.0), (100.0, 0.0), 1.0, 401);
        knots.extend(line((100.0, 0.0), (100.0, 40.0), 1.0, 161).into_iter().skip(1));
        knots.extend(line((100.0, 40.0), (60.0, 40.0), 1.0, 161).into_iter().skip(1));
        knots.extend(line((60.0, 40.0), (60.0, -40.0), 1.0, 321).into_iter().skip(1));
        let curve = InkCurve::new(knots);
        let pieces = bitten(&curve, (40.0, 0.0), 3.0, 30.0, &[]);
        // From the dab at 40 the bite runs on towards 70, and stops short
        // of the line's own crossing at 60.
        let ends: Vec<f32> = pieces.iter().map(|p| p.0).collect();
        assert!(ends.iter().any(|&x| x > 57.5 && x < 59.0), "{pieces:?}");
    }

    #[test]
    fn a_dab_bigger_than_the_stroke_reaches_every_point() {
        let curve = InkCurve::new(line((0.0, 0.0), (3.0, 0.0), 0.5, 4));
        let mut places = Vec::new();
        let areas = [area(INK_ERASE_STANDARD, 500.0, &[(1.0, 0.0)], &mut places)];
        assert!(mask(&curve, &areas, &places).pieces.is_empty());
    }
}
