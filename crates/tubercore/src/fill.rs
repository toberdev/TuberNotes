//! A fill: an area of a page painted one colour, and how paint bucket finds
//! it.
//!
//! A fill is a stroke record of its own kind, `INK_FILL`, whose samples are
//! the area's outline: rings of points, each ring closed, its number in the
//! samples' `t`. A place is inside when it is inside an odd number of rings,
//! so the rings need no order and no winding, and a hole is a ring like any
//! other. The outline is exact at every zoom, and everything a page does with
//! a stroke, a move, an erase, an undo, it does with a fill.
//!
//! `find_fill` is what a tap asks: the area round it that the page's lines
//! close. It works on a raster of the lines near the tap, because closing the
//! gaps a hand leaves is a question about the space between the lines and not
//! about the lines, and then puts the outline it traced back onto the lines
//! themselves, so the raster is not in the answer. The outline runs along the
//! middle of each line, where the ink hides it: no paper shows between the
//! line and the colour, and no colour past the line.

use super::*;
use std::collections::HashMap;

/// A fill's number among the kinds a stroke record may have: the one after
/// the pens'. It is no pen, and nothing is drawn with it.
pub const INK_FILL: u32 = 4;

/// Where each ring of an outline starts among its points.
pub(crate) fn ring_starts(points: &[InkPoint]) -> Vec<u32> {
    (0..points.len()).filter(|&i| i == 0 || points[i].t != points[i - 1].t).map(|i| i as u32).collect()
}

/// Whether the points are an outline: rings numbered from 0 with none left
/// out, three points or more in each, and nothing but a place in a point.
pub(crate) fn is_outline(points: &[InkPoint]) -> bool {
    let mut in_ring = 0;
    for (i, p) in points.iter().enumerate() {
        if p.force != 0 || p.altitude != 0 || p.azimuth != 0 || p.roll != 0 {
            return false;
        }
        let before = if i == 0 { None } else { Some(points[i - 1].t) };
        if before != Some(p.t) {
            if p.t != before.map_or(0, |t| t.wrapping_add(1)) || (i > 0 && in_ring < 3) {
                return false;
            }
            in_ring = 0;
        }
        in_ring += 1;
    }
    in_ring >= 3
}

// MARK: What a mask leaves of a fill

/// What a mask leaves of a fill, in its own coordinates.
///
/// Both erasers that cut take a fill along their own outline: a line has a
/// width to be taken across, and an area has not. So all a fill keeps of its
/// mask is the capsules the erasers swept.
#[derive(Clone, Debug, PartialEq)]
pub struct FilledArea {
    pub points: Vec<InkVertex>,
    /// Where each ring starts in `points`.
    pub starts: Vec<u32>,
    pub capsules: Vec<InkCapsule>,
    /// Least x, least y, greatest x, greatest y.
    pub bounds: [f32; 4],
}

impl FilledArea {
    /// `None` when the capsules took all of it.
    pub(crate) fn new(knots: &[InkKnot], starts: &[u32], capsules: Vec<InkCapsule>) -> Option<FilledArea> {
        let mut b = [f32::MAX, f32::MAX, f32::MIN, f32::MIN];
        for k in knots {
            b = [b[0].min(k.x), b[1].min(k.y), b[2].max(k.x), b[3].max(k.y)];
        }
        let reaches = |c: &InkCapsule| {
            c.ax.min(c.bx) - c.r < b[2] && c.ax.max(c.bx) + c.r > b[0] && c.ay.min(c.by) - c.r < b[3] && c.ay.max(c.by) + c.r > b[1]
        };
        let area = FilledArea {
            points: knots.iter().map(|k| InkVertex { x: k.x, y: k.y }).collect(),
            starts: starts.to_vec(),
            capsules: capsules.into_iter().filter(reaches).collect(),
            bounds: b,
        };
        (area.capsules.is_empty() || area.has_colour_left()).then_some(area)
    }

    /// Each ring, closed: its points as pairs of ends.
    fn edges(&self) -> impl Iterator<Item = (InkVertex, InkVertex)> + '_ {
        (0..self.starts.len()).flat_map(move |n| {
            let from = self.starts[n] as usize;
            let to = self.starts.get(n + 1).map_or(self.points.len(), |&s| s as usize);
            let ring = &self.points[from..to];
            (0..ring.len()).map(move |i| (ring[i], ring[(i + 1) % ring.len()]))
        })
    }

    fn is_cut(&self, x: f32, y: f32) -> bool {
        self.capsules.iter().any(|c| c.distance(x, y) < c.r)
    }

    /// Whether there is colour at a place.
    pub fn contains(&self, x: f32, y: f32) -> bool {
        let [x0, y0, x1, y1] = self.bounds;
        if x < x0 || x > x1 || y < y0 || y > y1 {
            return false;
        }
        let mut inside = false;
        for (a, b) in self.edges() {
            if (a.y > y) != (b.y > y) && x < a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) {
                inside = !inside;
            }
        }
        inside && !self.is_cut(x, y)
    }

    /// The places a level line at `y` enters and leaves the rings, in order.
    fn crossings(&self, y: f32, out: &mut Vec<f32>) {
        out.clear();
        for (a, b) in self.edges() {
            if (a.y > y) != (b.y > y) {
                out.push(a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x));
            }
        }
        out.sort_unstable_by(f32::total_cmp);
    }

    /// Looked for on a mesh fine enough that what it misses is a crumb: a
    /// hundredth of the fill across, or half a point.
    fn has_colour_left(&self) -> bool {
        let [x0, y0, x1, y1] = self.bounds;
        let step = ((x1 - x0).max(y1 - y0) / 128.0).max(0.5);
        let mut at = Vec::new();
        let mut y = y0 + step / 2.0;
        while y < y1 {
            self.crossings(y, &mut at);
            // Only the capsules that reach the line are asked along it.
            let near: Vec<&InkCapsule> = self.capsules.iter().filter(|c| c.ay.min(c.by) - c.r < y && c.ay.max(c.by) + c.r > y).collect();
            for span in at.chunks_exact(2) {
                let mut x = span[0] + (span[1] - span[0]).min(step) / 2.0;
                while x < span[1] {
                    if !near.iter().any(|c| c.distance(x, y) < c.r) {
                        return true;
                    }
                    x += step;
                }
            }
            y += step;
        }
        false
    }

    /// Whether an eraser's move touches colour.
    pub fn touches(&self, sweep: InkSweep) -> bool {
        let [x0, y0, x1, y1] = self.bounds;
        let r = sweep.radius;
        if sweep.ax.min(sweep.bx) - r > x1 || sweep.ax.max(sweep.bx) + r < x0 || sweep.ay.min(sweep.by) - r > y1 || sweep.ay.max(sweep.by) + r < y0 {
            return false;
        }
        // Under the eraser, or at the place on the outline nearest it.
        let length = distance(sweep.ax, sweep.ay, sweep.bx, sweep.by);
        let steps = (length / (r * 0.5)).ceil().clamp(1.0, 256.0) as usize;
        for i in 0..=steps {
            let u = i as f32 / steps as f32;
            let (cx, cy) = (sweep.ax + (sweep.bx - sweep.ax) * u, sweep.ay + (sweep.by - sweep.ay) * u);
            for (share, sides) in [(0.0, 1), (0.5, 6), (0.95, 12)] {
                for n in 0..sides {
                    let angle = n as f32 / sides as f32 * TAU;
                    if self.contains(cx + r * share * angle.cos(), cy + r * share * angle.sin()) {
                        return true;
                    }
                }
            }
        }
        self.edges().any(|(a, b)| {
            let (dx, dy) = (b.x - a.x, b.y - a.y);
            let square = (dx * dx + dy * dy).max(1e-12);
            [(sweep.ax, sweep.ay), (sweep.bx, sweep.by)].iter().any(|&(px, py)| {
                let t = (((px - a.x) * dx + (py - a.y) * dy) / square).clamp(0.0, 1.0);
                let (x, y) = (a.x + dx * t, a.y + dy * t);
                distance(x, y, px, py) < r && !self.is_cut(x, y)
            })
        })
    }
}

// MARK: Finding an area

/// What a tap is asked about: a stroke or a fill of the page, and how it
/// lies there.
pub struct FillEdge<'a> {
    pub curve: &'a InkCurve,
    pub shape: &'a InkShape,
    /// The stroke's own coordinates onto the page: a, b, c, d, tx, ty.
    pub affine: [f64; 6],
    /// Which stretch of the page's order it is in, lowest first.
    pub part: u32,
}

/// What a tap found.
#[derive(Clone, Debug, PartialEq)]
pub enum FillFound {
    /// Nothing closes the place that was tapped.
    Open,
    /// An area to fill, its rings in 1/1024 page point, and the lowest
    /// stretch of the page's order a line round it is in.
    Area { rings: Vec<Vec<InkPlace>>, part: u32 },
    /// A fill, by its place in the list asked about: the colour that was
    /// tapped, with nothing drawn since to part it.
    Fill(usize),
}

/// The widest gap between a line's end and other ink that counts as closed,
/// in screen points, so zooming in gives finer control: a hand that means to
/// meet a line misses it by a few points of glass, whatever the zoom.
pub const FILL_GAP: f64 = 12.0;
/// And no wider than this share of the area it opens: the mouth of a u is no
/// gap in it.
const GAP_SHARE: f32 = 0.4;
/// How far from the tap an area may be, in screen points, when the tap is on
/// a line, and when it is on paper nothing closes.
const LINE_REACH: f64 = 10.0;
const PAPER_REACH: f64 = 4.5;
/// Paper narrower than this either side of its middle, in screen points and
/// in page points, closed in between lines, is part of the lines: the
/// slivers a line drawn twice leaves. The inside of the smallest o is wider.
const SLIVER: (f64, f64) = (0.75, 0.35);
/// The widest a pocket in writing is, in page points either side of its
/// middle: the inside of a c, or the space between two letters.
const POCKET: f64 = 3.0;

/// Pixels a page point and pixels a side, for each look at the page: near
/// and as fine as the screen first, then further out, until one is all the
/// ink there is. Most areas are found in the first. A page seen from further
/// off than its own size is looked at as from there, and a whole page finely
/// enough to tell the inside of a written o, so what is filled holds up when
/// it is zoomed in on. `across` is the ink's greater side.
fn looks(zoom: f64, across: f64) -> Vec<(f64, f64)> {
    const PAGE: (f64, f64) = (2.0, 1600.0);
    let finest = 2.0 * zoom.max(1.0);
    let mut looks = vec![(finest, 640.0)];
    let mut fineness = finest;
    while fineness > PAGE.0 {
        looks.push((fineness, 1280.0));
        fineness /= 2.0;
    }
    looks.extend([PAGE, (1.0, 1280.0), (0.5, 1280.0), (0.25, 1280.0), (0.125, 1280.0)]);
    let whole = looks.iter().position(|(scale, side)| side / scale >= across).unwrap_or(looks.len() - 1);
    looks.truncate(whole + 1);
    looks
}

/// The area a tap at `at` fills, where the page is seen at `zoom` screen
/// points a page point. `edges` are the page's lines and fills, lowest first.
pub fn find_fill(edges: &[FillEdge], at: (f64, f64), zoom: f64) -> FillFound {
    assert!(at.0.is_finite() && at.1.is_finite() && zoom.is_finite() && zoom > 0.0, "a fill asked for at {at:?}, zoom {zoom}");
    let under = edges.iter().rposition(|e| {
        e.shape.area.as_ref().is_some_and(|area| inverse(e.affine).is_some_and(|back| {
            let p = apply(back, at.0, at.1);
            area.contains(p.0 as f32, p.1 as f32)
        }))
    });
    let open = under.map_or(FillFound::Open, FillFound::Fill);
    let bounds: Vec<[f64; 4]> = edges.iter().map(bounds_of).collect();
    let ink = edges.iter().zip(&bounds).enumerate().filter(|(i, _)| Some(*i) != under).fold([f64::MAX, f64::MAX, f64::MIN, f64::MIN], |all, (_, (_, b))| {
        [all[0].min(b[0]), all[1].min(b[1]), all[2].max(b[2]), all[3].max(b[3])]
    });
    // Past the ink there is paper enough for a gap to open onto.
    let pad = 1.5 * FILL_GAP / zoom;
    let ink = [ink[0] - pad, ink[1] - pad, ink[2] + pad, ink[3] + pad];
    if !(ink[0]..=ink[2]).contains(&at.0) || !(ink[1]..=ink[3]).contains(&at.1) {
        return open;
    }
    let look = |(scale, side): (f64, f64)| Look::new(edges, &bounds, under, ink, at, scale, side, zoom);
    let answer = |area: TracedArea| match under {
        Some(fill) if area.is_all_of_under => FillFound::Fill(fill),
        _ => FillFound::Area { rings: area.rings, part: area.part },
    };
    // Gaps are closed first only where a line ends, which is where a hand
    // leaves one: the neck of a bottle is not a gap. Then, if that leaves
    // the place open, wherever two lines come near.
    let mut looks = looks(zoom, (ink[2] - ink[0]).max(ink[3] - ink[1])).into_iter();
    let nearest = look(looks.next().expect("there is a first look"));
    let mut strict = vec![nearest.area(false)];
    if matches!(strict[0], Closed::Yes(_)) {
        return first(strict).map_or(open, answer);
    }
    let mut loose = vec![nearest.area(true)];
    if matches!(strict[0], Closed::No) && !matches!(loose[0], Closed::Unseen) {
        return first(loose).map_or(open, answer);
    }
    // The looks further out are taken at once: which will hold the whole of
    // the area can't be told beforehand.
    std::thread::scope(|threads| {
        let further: Vec<_> = looks
            .map(|one| {
                let look = &look;
                threads.spawn(move || {
                    let look = look(one);
                    match look.area(false) {
                        Closed::Yes(area) => (Closed::Yes(area), Closed::No),
                        strict => (strict, look.area(true)),
                    }
                })
            })
            .collect();
        for thread in further {
            let (one, other) = thread.join().expect("a look panicked");
            strict.push(one);
            loose.push(other);
        }
    });
    first(strict).or_else(|| first(loose)).map_or(open, answer)
}

/// The area the nearest look that saw all of it found.
fn first(looks: Vec<Closed>) -> Option<TracedArea> {
    for look in looks {
        match look {
            Closed::Yes(area) => return Some(area),
            Closed::No => return None,
            Closed::Unseen => {}
        }
    }
    None
}

fn apply(m: [f64; 6], x: f64, y: f64) -> (f64, f64) {
    (m[0] * x + m[2] * y + m[4], m[1] * x + m[3] * y + m[5])
}

fn inverse(m: [f64; 6]) -> Option<[f64; 6]> {
    let det = m[0] * m[3] - m[1] * m[2];
    if det.abs() < 1e-12 {
        return None;
    }
    let (a, b, c, d) = (m[3] / det, -m[1] / det, -m[2] / det, m[0] / det);
    Some([a, b, c, d, -(a * m[4] + c * m[5]), -(b * m[4] + d * m[5])])
}

/// Everything of an edge, on the page.
fn bounds_of(edge: &FillEdge) -> [f64; 4] {
    let mut b = [f64::MAX, f64::MAX, f64::MIN, f64::MIN];
    let scale = (edge.affine[0] * edge.affine[3] - edge.affine[1] * edge.affine[2]).abs().sqrt();
    for k in &edge.curve.knots {
        let (x, y) = apply(edge.affine, f64::from(k.x), f64::from(k.y));
        let r = f64::from(k.r) * scale;
        b = [b[0].min(x - r), b[1].min(y - r), b[2].max(x + r), b[3].max(y + r)];
    }
    b
}

enum Closed {
    Yes(TracedArea),
    /// It runs out past all the ink.
    No,
    /// It runs out of the part looked at.
    Unseen,
}

/// What a tap is on, in one look.
enum Tapped {
    Room(u32),
    /// Paper that runs out past all the ink, or a blot with none near.
    Nothing,
    /// Paper that runs out of the look.
    Unseen,
}

struct TracedArea {
    rings: Vec<Vec<InkPlace>>,
    part: u32,
    is_all_of_under: bool,
}

/// A stretch of a line's middle, in the look's pixels.
#[derive(Clone, Copy)]
struct Stretch {
    a: (f32, f32),
    b: (f32, f32),
    ra: f32,
    rb: f32,
    /// The stretch of the page's order the line is in; `u32::MAX` for the
    /// edge of a fill, which is always beneath whatever is filled next.
    part: u32,
}

impl Stretch {
    /// The nearest place on the middle, and how wide the line is there.
    fn nearest(&self, x: f32, y: f32) -> (f32, f32, f32) {
        let (dx, dy) = (self.b.0 - self.a.0, self.b.1 - self.a.1);
        let square = dx * dx + dy * dy;
        let t = if square < 1e-12 { 0.0 } else { (((x - self.a.0) * dx + (y - self.a.1) * dy) / square).clamp(0.0, 1.0) };
        (self.a.0 + dx * t, self.a.1 + dy * t, self.ra + (self.rb - self.ra) * t)
    }
}

/// A pixel nothing covers, one under a line, one another fill has.
const PAPER: u8 = 0;
const LINE: u8 = 1;
const COLOUR: u8 = 2;
/// Off the look: a margin all round it, so no neighbour needs asking after.
const OUTSIDE: u8 = 3;
const MARGIN: usize = 2;

/// Distances are counted in fifths of a pixel, by the chamfer of 5, 7 and 11.
const UNIT: f32 = 5.0;
const FAR: u16 = 60_000;

/// The page's lines near a tap, as pixels.
struct Look {
    /// Pixels a page point, and the page's place of the look's corner.
    scale: f64,
    corner: (f64, f64),
    width: usize,
    height: usize,
    stride: usize,
    what: Vec<u8>,
    /// For each pixel under a line, which stretch of it is nearest, from 1.
    nearest: Vec<u32>,
    stretches: Vec<Stretch>,
    /// The ends of the lines: a place and the width there.
    ends: Buckets<(f32, f32, f32)>,
    /// How far each pixel is from any line, and the ones near enough to be
    /// in a gap, furthest first.
    away: Vec<u16>,
    order: Vec<u32>,
    /// Whether a side is where the ink ends, and not where the look does:
    /// left, top, right, bottom.
    is_last: [bool; 4],
    /// Where the fill under the tap shows.
    under: Option<Vec<bool>>,
    under_is_whole: bool,
    tap: (f32, f32),
    /// Pixels a screen point.
    fineness: f32,
}

/// Things found by where they are, in squares of 32 pixels.
struct Buckets<T> {
    columns: usize,
    rows: usize,
    held: HashMap<usize, Vec<T>>,
}

impl<T: Copy> Buckets<T> {
    fn new(width: usize, height: usize) -> Buckets<T> {
        Buckets { columns: width / 32 + 1, rows: height / 32 + 1, held: HashMap::new() }
    }

    /// Puts `thing` in every square within `reach` of its place.
    fn put(&mut self, thing: T, x: f32, y: f32, reach: f32) {
        let cell = |v: f32, count: usize| ((v / 32.0).floor().max(0.0) as usize).min(count - 1);
        for row in cell(y - reach, self.rows)..=cell(y + reach, self.rows) {
            for column in cell(x - reach, self.columns)..=cell(x + reach, self.columns) {
                self.held.entry(row * self.columns + column).or_default().push(thing);
            }
        }
    }

    fn at(&self, x: f32, y: f32) -> &[T] {
        let (column, row) = (((x / 32.0) as usize).min(self.columns - 1), ((y / 32.0) as usize).min(self.rows - 1));
        self.held.get(&(row * self.columns + column)).map_or(&[], Vec::as_slice)
    }
}

impl Look {
    /// `ink` holds the tap and everything on the page.
    #[allow(clippy::too_many_arguments)]
    fn new(edges: &[FillEdge], bounds: &[[f64; 4]], under: Option<usize>, ink: [f64; 4], at: (f64, f64), scale: f64, side: f64, zoom: f64) -> Look {
        // Round the tap, and no further past the ink than it need be.
        let across = side / scale;
        let from = |tap: f64, first: f64, last: f64| (tap - across / 2.0).min(last - across).max(first);
        let (left, top) = (from(at.0, ink[0], ink[2]), from(at.1, ink[1], ink[3]));
        let view = [left, top, left + across, top + across];
        let is_last = [ink[0] >= view[0], ink[1] >= view[1], ink[2] <= view[2], ink[3] <= view[3]];
        let seen = [ink[0].max(view[0]), ink[1].max(view[1]), ink[2].min(view[2]), ink[3].min(view[3])];
        let width = (((seen[2] - seen[0]) * scale).ceil() as usize).max(1);
        let height = (((seen[3] - seen[1]) * scale).ceil() as usize).max(1);
        let stride = width + 2 * MARGIN;
        let size = stride * (height + 2 * MARGIN);
        let mut look = Look {
            scale,
            corner: (seen[0], seen[1]),
            width,
            height,
            stride,
            what: vec![OUTSIDE; size],
            nearest: vec![0; size],
            stretches: Vec::new(),
            ends: Buckets::new(width, height),
            order: Vec::new(),
            away: vec![FAR; size],
            is_last,
            under: None,
            under_is_whole: false,
            tap: (((at.0 - seen[0]) * scale) as f32, ((at.1 - seen[1]) * scale) as f32),
            fineness: (scale / zoom) as f32,
        };
        for y in 0..height {
            let row = look.index(0, y);
            look.what[row..row + width].fill(PAPER);
        }
        let mut close = vec![f32::MAX; size];
        let is_seen = |b: &[f64; 4]| b[2] >= seen[0] && b[0] <= seen[2] && b[3] >= seen[1] && b[1] <= seen[3];
        for (edge, b) in edges.iter().zip(bounds) {
            if !edge.curve.is_fill() && is_seen(b) {
                look.draw_line(edge, &mut close);
            }
        }
        for (i, (edge, b)) in edges.iter().zip(bounds).enumerate() {
            let Some(area) = &edge.shape.area else { continue };
            if !is_seen(b) {
                continue;
            }
            if Some(i) == under {
                look.under_is_whole = b[0] >= seen[0] && b[1] >= seen[1] && b[2] <= seen[2] && b[3] <= seen[3];
                let mut mask = vec![false; size];
                look.each_pixel_of(area, edge.affine, |i| mask[i] = true);
                look.under = Some(mask);
            } else {
                look.draw_fill(area, edge.affine, &mut close);
            }
        }
        look.measure();
        look
    }

    fn index(&self, x: usize, y: usize) -> usize {
        (y + MARGIN) * self.stride + x + MARGIN
    }

    fn place(&self, index: usize) -> (usize, usize) {
        (index % self.stride - MARGIN, index / self.stride - MARGIN)
    }

    fn pixels(&self, affine: [f64; 6]) -> impl Fn(f32, f32) -> (f32, f32) + 'static {
        let (scale, corner) = (self.scale, self.corner);
        move |x, y| {
            let p = apply(affine, f64::from(x), f64::from(y));
            (((p.0 - corner.0) * scale) as f32, ((p.1 - corner.1) * scale) as f32)
        }
    }

    /// Every run of ink the line has left, as stretches of its middle about a
    /// pixel long, and the ends of each.
    fn draw_line(&mut self, edge: &FillEdge, close: &mut [f32]) {
        let on = self.pixels(edge.affine);
        let grown = ((edge.affine[0] * edge.affine[3] - edge.affine[1] * edge.affine[2]).abs().sqrt() * self.scale) as f32;
        let knots = &edge.curve.knots;
        let mut i = 0;
        while i < knots.len() {
            if !edge.shape.left[i] {
                i += 1;
                continue;
            }
            let first = i;
            while i + 1 < knots.len() && edge.shape.left[i + 1] {
                i += 1;
            }
            let last = i;
            i += 1;
            for end in [first, last] {
                let (x, y) = on(knots[end].x, knots[end].y);
                let r = knots[end].r * grown;
                if self.is_near(x, y, r + 64.0) {
                    self.ends.put((x, y, r), x, y, r + FILL_GAP as f32 * self.fineness / 2.0 + 2.0);
                }
            }
            let mut from = (on(knots[first].x, knots[first].y), knots[first].r * grown);
            if first == last {
                self.draw_stretch(Stretch { a: from.0, b: from.0, ra: from.1, rb: from.1, part: edge.part }, close);
            }
            for (k, knot) in knots.iter().enumerate().take(last + 1).skip(first + 1) {
                let to = (on(knot.x, knot.y), knot.r * grown);
                if k < last && distance(from.0.0, from.0.1, to.0.0, to.0.1) < 1.0 {
                    continue;
                }
                self.draw_stretch(Stretch { a: from.0, b: to.0, ra: from.1, rb: to.1, part: edge.part }, close);
                from = to;
            }
        }
    }

    fn is_near(&self, x: f32, y: f32, reach: f32) -> bool {
        x + reach > 0.0 && y + reach > 0.0 && x - reach < self.width as f32 && y - reach < self.height as f32
    }

    /// The pixels whose middles the stretch covers, or comes within half a
    /// pixel of, so the thinnest line has no way through it.
    fn draw_stretch(&mut self, stretch: Stretch, close: &mut [f32]) {
        let reach = stretch.ra.max(stretch.rb) + 0.5;
        let x0 = (stretch.a.0.min(stretch.b.0) - reach - 0.5).floor().max(0.0);
        let y0 = (stretch.a.1.min(stretch.b.1) - reach - 0.5).floor().max(0.0);
        let x1 = (stretch.a.0.max(stretch.b.0) + reach - 0.5).ceil().min(self.width as f32 - 1.0);
        let y1 = (stretch.a.1.max(stretch.b.1) + reach - 0.5).ceil().min(self.height as f32 - 1.0);
        if x0 > x1 || y0 > y1 {
            return;
        }
        self.stretches.push(stretch);
        let number = self.stretches.len() as u32;
        for y in y0 as usize..=y1 as usize {
            let row = self.index(0, y);
            for x in x0 as usize..=x1 as usize {
                let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
                let (nx, ny, r) = stretch.nearest(px, py);
                let d = (px - nx) * (px - nx) + (py - ny) * (py - ny);
                if d <= (r + 0.5) * (r + 0.5) && d < close[row + x] {
                    close[row + x] = d;
                    self.what[row + x] = LINE;
                    self.nearest[row + x] = number;
                }
            }
        }
    }

    /// Calls `visit` with every pixel of the look the area's colour is on.
    fn each_pixel_of(&self, area: &FilledArea, affine: [f64; 6], mut visit: impl FnMut(usize)) {
        let on = self.pixels(affine);
        let grown = ((affine[0] * affine[3] - affine[1] * affine[2]).abs().sqrt() * self.scale) as f32;
        let knots: Vec<InkKnot> = area.points.iter().map(|p| { let (x, y) = on(p.x, p.y); InkKnot { x, y, r: 0.0 } }).collect();
        let capsules = area.capsules.iter().map(|c| {
            let (a, b) = (on(c.ax, c.ay), on(c.bx, c.by));
            InkCapsule { ax: a.0, ay: a.1, bx: b.0, by: b.1, r: c.r * grown }
        }).collect();
        let Some(area) = FilledArea::new(&knots, &area.starts, capsules) else { return };
        let mut at = Vec::new();
        for y in area.bounds[1].max(0.0) as usize..(area.bounds[3].ceil().max(0.0) as usize).min(self.height) {
            let py = y as f32 + 0.5;
            area.crossings(py, &mut at);
            let row = self.index(0, y);
            for span in at.chunks_exact(2) {
                let from = (span[0] - 0.5).ceil().max(0.0) as usize;
                let to = (span[1] - 0.5).ceil().clamp(0.0, self.width as f32) as usize;
                for x in from..to {
                    if area.capsules.is_empty() || !area.is_cut(x as f32 + 0.5, py) {
                        visit(row + x);
                    }
                }
            }
        }
    }

    /// Another fill is an edge as a line is, its colour and its outline: a
    /// new one goes up to it and not over it.
    fn draw_fill(&mut self, area: &FilledArea, affine: [f64; 6], close: &mut [f32]) {
        let mut held = Vec::new();
        self.each_pixel_of(area, affine, |i| held.push(i));
        for i in held {
            if self.what[i] == PAPER {
                self.what[i] = COLOUR;
            }
        }
        let on = self.pixels(affine);
        for (a, b) in area.edges() {
            let (from, to) = (on(a.x, a.y), on(b.x, b.y));
            let steps = if area.capsules.is_empty() { 1 } else { (distance(from.0, from.1, to.0, to.1) / 2.0).ceil().max(1.0) as usize };
            let along = |n: usize| { let u = n as f32 / steps as f32; (from.0 + (to.0 - from.0) * u, from.1 + (to.1 - from.1) * u) };
            for n in 0..steps {
                let u = (n as f32 + 0.5) / steps as f32;
                if area.is_cut(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u) {
                    continue;
                }
                self.draw_stretch(Stretch { a: along(n), b: along(n + 1), ra: 0.0, rb: 0.0, part: u32::MAX }, close);
            }
        }
    }

    /// The furthest from a line the middle of a gap can be, as `away` counts.
    fn widest(&self) -> u16 {
        ((FILL_GAP / 2.0) as f32 * self.fineness * UNIT).ceil() as u16
    }

    fn sliver(&self) -> f32 {
        (SLIVER.0 as f32 * self.fineness).min((SLIVER.1 * self.scale) as f32) * UNIT
    }

    /// How far each pixel of paper is from anything on it.
    fn measure(&mut self) {
        for (away, &what) in self.away.iter_mut().zip(&self.what) {
            if what == LINE || what == COLOUR {
                *away = 0;
            }
        }
        for y in 0..self.height {
            let row = self.index(0, y);
            chamfer(&mut self.away, self.stride, row, self.width);
        }
        self.away.reverse();
        for y in (0..self.height).rev() {
            let last = self.away.len() - 1 - (self.index(0, y) + self.width - 1);
            chamfer(&mut self.away, self.stride, last, self.width);
        }
        self.away.reverse();
        // Sorted by counting.
        let widest = self.widest();
        let mut counts = vec![0u32; widest as usize + 1];
        for y in 0..self.height {
            let row = self.index(0, y);
            for &away in &self.away[row..row + self.width] {
                if away != 0 && away < widest {
                    counts[(widest - away) as usize] += 1;
                }
            }
        }
        for n in 1..counts.len() {
            counts[n] += counts[n - 1];
        }
        let mut order = vec![0u32; counts[counts.len() - 1] as usize];
        for y in 0..self.height {
            let row = self.index(0, y);
            for (x, &away) in self.away[row..row + self.width].iter().enumerate() {
                if away != 0 && away < widest {
                    let slot = &mut counts[(widest - away) as usize - 1];
                    order[*slot as usize] = (row + x) as u32;
                    *slot += 1;
                }
            }
        }
        self.order = order;
    }

    /// The area at the tap.
    ///
    /// The paper is gathered into rooms from the middle of each outwards: the
    /// pixels furthest from any line first, each joining the room beside it.
    /// Where two rooms meet, the paper between them is a gap when it is
    /// narrow, both in itself and beside the rooms, and then they stay two,
    /// parted by the shortest way across; else they are one room.
    fn area(&self, anywhere: bool) -> Closed {
        let mut rooms = Rooms::new(self.what.len());
        let mut gaps: Vec<Gap> = Vec::new();
        let mut gaps_at: Buckets<u32> = Buckets::new(self.width, self.height);
        let widest = self.widest();
        let s = self.stride;
        // Further from any line than a gap can be, it is all one room.
        for y in 0..self.height {
            for i in self.index(0, y)..self.index(0, y) + self.width {
                let away = self.away[i];
                if away < widest {
                    continue;
                }
                let (left, above) = (rooms.of[i - 1], rooms.of[i - s]);
                let room = match (left, above) {
                    (0, 0) => rooms.add(away),
                    (0, one) | (one, 0) => rooms.root(one),
                    (one, other) => {
                        let (one, other) = (rooms.root(one), rooms.root(other));
                        if one == other { one } else { rooms.join(one, other) }
                    }
                };
                rooms.of[i] = room;
                rooms.take(room, away, self.sides(i), self.place(i));
            }
        }
        for &i in &self.order {
            let i = i as usize;
            let away = self.away[i];
            // The room up the slope is the pixel's own: taken in any other
            // order, a room would creep along the lines of its neighbour.
            let beside = [i - s, i - 1, i + 1, i + s];
            let mut mine = 0u32;
            let mut highest = 0;
            for other in beside {
                if rooms.of[other] != 0 && self.away[other] > highest {
                    highest = self.away[other];
                    mine = rooms.of[other];
                }
            }
            if mine != 0 {
                mine = rooms.root(mine);
            }
            for other in beside {
                let other = rooms.of[other];
                if other == 0 {
                    continue;
                }
                let other = rooms.root(other);
                if mine == other {
                    continue;
                }
                let gap = f32::from(away);
                let least = f32::from(rooms.peak[mine as usize].min(rooms.peak[other as usize]));
                if gap >= GAP_SHARE * least {
                    mine = rooms.join(mine, other);
                    continue;
                }
                let (x, y) = self.place(i);
                let (x, y) = (x as f32 + 0.5, y as f32 + 0.5);
                let pair = (mine.min(other), mine.max(other));
                let known = gaps_at.at(x, y).iter().any(|&n| {
                    let gap = &gaps[n as usize];
                    let (a, b) = (rooms.root(gap.rooms.0), rooms.root(gap.rooms.1));
                    (a.min(b), a.max(b)) == pair && distance(gap.x, gap.y, x, y) <= gap.reach
                });
                if known {
                    continue;
                }
                let is_gap = anywhere || self.ends.at(x, y).iter().any(|end| distance(end.0, end.1, x, y) <= gap / UNIT + end.2 + 2.0);
                if !is_gap {
                    mine = rooms.join(mine, other);
                    continue;
                }
                let reach = 2.0 * gap / UNIT + 3.0;
                gaps_at.put(gaps.len() as u32, x, y, reach);
                gaps.push(Gap { rooms: pair, x, y, reach });
            }
            if mine == 0 {
                mine = rooms.add(away);
            }
            rooms.of[i] = mine;
            rooms.take(mine, away, self.sides(i), self.place(i));
        }
        let room = match self.tapped(&mut rooms) {
            Tapped::Room(room) => room,
            Tapped::Nothing => return Closed::No,
            Tapped::Unseen => return Closed::Unseen,
        };
        let mut taken = vec![false; rooms.peak.len()];
        taken[room as usize] = true;
        self.take_in_pockets(&mut rooms, &gaps, room, &mut taken);
        self.trace(&mut rooms, &gaps, &taken)
    }

    /// Which of the look's sides a pixel is at, as bits.
    fn sides(&self, index: usize) -> u8 {
        let (x, y) = self.place(index);
        u8::from(x == 0) | u8::from(y == 0) << 1 | u8::from(x + 1 == self.width) << 2 | u8::from(y + 1 == self.height) << 3
    }

    /// The rooms near the tap: how far each is and which, the tap's own
    /// among them whatever its distance.
    fn near_tap(&self, rooms: &mut Rooms) -> Vec<(f32, u32)> {
        let (tx, ty) = ((self.tap.0.max(0.0) as usize).min(self.width - 1), (self.tap.1.max(0.0) as usize).min(self.height - 1));
        let is_paper = self.what[self.index(tx, ty)] == PAPER;
        let reach = (if is_paper { PAPER_REACH } else { LINE_REACH }) as f32 * self.fineness;
        let span = reach.ceil() as usize;
        let mut near: Vec<(f32, u32)> = Vec::new();
        for y in ty.saturating_sub(span)..(ty + span + 1).min(self.height) {
            for x in tx.saturating_sub(span)..(tx + span + 1).min(self.width) {
                let i = self.index(x, y);
                if rooms.of[i] == 0 {
                    continue;
                }
                let d = if (x, y) == (tx, ty) { 0.0 } else { distance(x as f32 + 0.5, y as f32 + 0.5, self.tap.0, self.tap.1) };
                if d > reach {
                    continue;
                }
                let room = rooms.root(rooms.of[i]);
                match near.iter_mut().find(|n| n.1 == room) {
                    Some(known) => known.0 = known.0.min(d),
                    None => near.push((d, room)),
                }
            }
        }
        near.sort_by(|a, b| a.0.total_cmp(&b.0));
        near
    }

    /// The closed room at the tap, or the nearest within reach of a tap on a
    /// line, or on paper that runs out past all the ink. A room that runs out
    /// of the look may yet be closed, and is waited for. A sliver only when
    /// there is nothing else.
    fn tapped(&self, rooms: &mut Rooms) -> Tapped {
        let sliver = self.sliver();
        let last = (0..4).filter(|&side| self.is_last[side]).fold(0u8, |bits, side| bits | 1 << side);
        let mut crumb = Tapped::Nothing;
        for (_, room) in self.near_tap(rooms) {
            let sides = rooms.sides[room as usize];
            if sides & last != 0 {
                continue;
            }
            if sides != 0 {
                return Tapped::Unseen;
            }
            if f32::from(rooms.peak[room as usize]) >= sliver {
                return Tapped::Room(room);
            }
            if matches!(crumb, Tapped::Nothing) {
                crumb = Tapped::Room(room);
            }
        }
        crumb
    }

    /// A gap parts two areas whichever is tapped, but not the paper round
    /// writing from the pockets in it: the colour goes on into every pocket
    /// that opens off this room and no other, so a box filled round a few
    /// words has no crumbs of paper left between their letters.
    fn take_in_pockets(&self, rooms: &mut Rooms, gaps: &[Gap], room: u32, taken: &mut [bool]) {
        let mut beside: HashMap<u32, Vec<u32>> = HashMap::new();
        for gap in gaps {
            let (a, b) = (rooms.root(gap.rooms.0), rooms.root(gap.rooms.1));
            if a != b {
                beside.entry(a).or_default().push(b);
                beside.entry(b).or_default().push(a);
            }
        }
        let peak = rooms.peak[room as usize].min((POCKET * self.scale) as u16 * UNIT as u16);
        let mut seen = vec![false; taken.len()];
        seen[room as usize] = true;
        for &start in beside.get(&room).map_or(&[][..], Vec::as_slice) {
            if seen[start as usize] {
                continue;
            }
            seen[start as usize] = true;
            let (mut group, mut next, mut is_pocket) = (vec![start], 0, true);
            while next < group.len() {
                let one = group[next];
                next += 1;
                is_pocket &= rooms.sides[one as usize] == 0 && rooms.peak[one as usize] < peak;
                for &other in beside.get(&one).map_or(&[][..], Vec::as_slice) {
                    if !seen[other as usize] {
                        seen[other as usize] = true;
                        group.push(other);
                    }
                }
            }
            if is_pocket {
                for one in group {
                    taken[one as usize] = true;
                }
            }
        }
    }

    /// The outline of the rooms taken, run under the lines round them.
    fn trace(&self, rooms: &mut Rooms, gaps: &[Gap], taken: &[bool]) -> Closed {
        const NEITHER: u8 = 0;
        const IN: u8 = 1;
        const OUT: u8 = 2;
        let sliver = self.sliver();
        let mut has_gap = vec![false; taken.len()];
        for gap in gaps {
            for room in [gap.rooms.0, gap.rooms.1] {
                has_gap[rooms.root(room) as usize] = true;
            }
        }
        // Each pixel under a line goes with the paper nearest it, so between
        // two sides of a line the outline is at its middle: as far past the
        // paper as the widest line is wide.
        let widest = self.stretches.iter().map(|s| s.ra.max(s.rb)).fold(0.0f32, f32::max);
        let grow = (widest * 2.0) as usize + 4;
        let [x0, y0, x1, y1] = (1..taken.len()).filter(|&room| taken[room]).map(|room| rooms.within[room]).fold([usize::MAX, usize::MAX, 0, 0], spread);
        let (x0, y0) = (x0.saturating_sub(grow), y0.saturating_sub(grow));
        let (x1, y1) = ((x1 + grow).min(self.width - 1), (y1 + grow).min(self.height - 1));
        let mut side = vec![NEITHER; self.what.len()];
        let mut under_taken = 0usize;
        // A pixel round what is looked at is out, so nothing asks past it.
        for y in 0..y1 - y0 + 1 + 2 * MARGIN {
            let row = (y0 + y) * self.stride + x0;
            side[row..row + x1 - x0 + 1 + 2 * MARGIN].fill(OUT);
        }
        for y in y0..=y1 {
            for x in x0..=x1 {
                let i = self.index(x, y);
                side[i] = match self.what[i] {
                    LINE => NEITHER,
                    PAPER => {
                        let room = rooms.root(rooms.of[i]) as usize;
                        if taken[room] {
                            IN
                        } else if rooms.sides[room] == 0 && !has_gap[room] && f32::from(rooms.peak[room]) < sliver {
                            NEITHER
                        } else {
                            OUT
                        }
                    }
                    _ => OUT,
                };
                under_taken += usize::from(side[i] == IN && self.under.as_ref().is_some_and(|under| under[i]));
            }
        }
        let s = self.stride;
        let mut from = vec![0u16; self.what.len()];
        for y in y0..=y1 {
            for i in self.index(x0, y)..=self.index(x1, y) {
                if side[i] == NEITHER {
                    from[i] = FAR;
                }
            }
        }
        let steps = [(1, 5), (s, 5), (s + 1, 7), (s - 1, 7), (2 * s + 1, 11), (2 * s - 1, 11), (s + 2, 11), (s - 2, 11)];
        for y in y0..=y1 {
            for i in self.index(x0, y)..=self.index(x1, y) {
                if from[i] != 0 {
                    for (back, cost) in steps {
                        let d = from[i - back] + cost;
                        if side[i - back] != NEITHER && d < from[i] {
                            from[i] = d;
                            side[i] = side[i - back];
                        }
                    }
                }
            }
        }
        for y in (y0..=y1).rev() {
            for i in (self.index(x0, y)..=self.index(x1, y)).rev() {
                if from[i] != 0 {
                    for (ahead, cost) in steps {
                        let d = from[i + ahead] + cost;
                        if side[i + ahead] != NEITHER && d < from[i] {
                            from[i] = d;
                            side[i] = side[i + ahead];
                        }
                    }
                }
            }
        }
        // Up to the bare edge an eraser cut in another fill, the colour goes
        // a pixel past it, which is under what the tap paints.
        for y in y0..=y1 {
            for i in self.index(x0, y)..=self.index(x1, y) {
                if self.what[i] == COLOUR && [i - s, i - 1, i + 1, i + s].iter().any(|&n| side[n] == IN && self.what[n] == PAPER) {
                    side[i] = IN;
                }
            }
        }
        let mut part = u32::MAX;
        let rings = self.rings(&side, IN, (x0, y0, x1, y1), &mut part);
        if rings.is_empty() {
            return Closed::No;
        }
        // Everything of the fill beneath but what a line has since hidden.
        let under = self.under.as_ref().map_or(0, |under| under.iter().zip(&self.what).filter(|(under, what)| **under && **what == PAPER).count());
        let is_all_of_under = self.under_is_whole && under > 0 && under_taken as f64 >= under as f64 * 0.97;
        Closed::Yes(TracedArea { rings, part: if part == u32::MAX { 0 } else { part }, is_all_of_under })
    }

    /// Every ring round the pixels of `side` that are `inside`, put back on
    /// the middles of the lines it runs under and thinned to the points it
    /// takes to draw it.
    fn rings(&self, side: &[u8], inside: u8, within: (usize, usize, usize, usize), part: &mut u32) -> Vec<Vec<InkPlace>> {
        let s = self.stride;
        let is_in = |i: usize| side[i] == inside && self.what[i] != OUTSIDE;
        let mut walked = vec![false; side.len()];
        let mut rings = Vec::new();
        for y in within.1..=within.3 {
            for x in within.0..=within.2 {
                let start = self.index(x, y);
                if walked[start] || !is_in(start) || is_in(start - s) {
                    continue;
                }
                // Round the pixels with them on the right: east, south, west,
                // north. `i` is the pixel below and right of the corner.
                let mut ring: Vec<(f32, f32, f32)> = Vec::new();
                let (mut i, mut way) = (start, 0);
                loop {
                    let (cx, cy) = ((i % s) as f32 - MARGIN as f32, (i / s) as f32 - MARGIN as f32);
                    let (inner, outer, x, y, ahead) = match way {
                        0 => (i, i - s, cx + 0.5, cy, i + 1),
                        1 => (i - 1, i, cx, cy + 0.5, i + s),
                        2 => (i - s - 1, i - 1, cx - 0.5, cy, i - 1),
                        _ => (i - s, i - s - 1, cx, cy - 0.5, i - s),
                    };
                    if way == 0 {
                        if walked[inner] {
                            break;
                        }
                        walked[inner] = true;
                    }
                    ring.push(self.on_line(inner, outer, x, y, part));
                    i = ahead;
                    let (right, left) = match way {
                        0 => (i, i - s),
                        1 => (i - 1, i),
                        2 => (i - s - 1, i - 1),
                        _ => (i - s, i - s - 1),
                    };
                    if !is_in(right) {
                        way = (way + 1) % 4;
                    } else if is_in(left) {
                        way = (way + 3) % 4;
                    }
                }
                if let Some(ring) = self.on_page(&ring) {
                    rings.push(ring);
                }
            }
        }
        rings
    }

    /// A place between two pixels, moved to the middle of the line it is
    /// under, and how far from there the outline may be thinned to: a little
    /// of the line's width, so it stays under it. Across a gap there is no
    /// line, and the steps between pixels are what is thinned away.
    fn on_line(&self, inner: usize, outer: usize, x: f32, y: f32, part: &mut u32) -> (f32, f32, f32) {
        let mut best: Option<(f32, f32, f32, f32, u32)> = None;
        for i in [inner, outer] {
            if self.nearest[i] == 0 {
                continue;
            }
            let stretch = &self.stretches[self.nearest[i] as usize - 1];
            let (nx, ny, r) = stretch.nearest(x, y);
            let d = distance(nx, ny, x, y);
            if best.is_none_or(|b| d < b.0) {
                best = Some((d, nx, ny, r, stretch.part));
            }
        }
        let Some((_, nx, ny, r, of)) = best else { return (x, y, 0.8) };
        *part = (*part).min(of);
        (nx, ny, (r * 0.25).min(0.05 * self.scale as f32).max(0.01))
    }

    /// A ring in the page's units, or `None` for one with nothing in it.
    fn on_page(&self, ring: &[(f32, f32, f32)]) -> Option<Vec<InkPlace>> {
        let thinned = thin(ring);
        let units = |v: f32, corner: f64| ((corner + f64::from(v) / self.scale) * POSITION_UNITS).round() as i32;
        let mut places: Vec<InkPlace> =
            thinned.iter().map(|p| InkPlace { x: units(p.0, self.corner.0), y: units(p.1, self.corner.1) }).collect();
        places.dedup();
        while places.len() > 1 && places[0] == places[places.len() - 1] {
            places.pop();
        }
        let doubled: f64 = (0..thinned.len())
            .map(|n| (thinned[n], thinned[(n + 1) % thinned.len()]))
            .map(|(a, b)| f64::from(a.0) * f64::from(b.1) - f64::from(b.0) * f64::from(a.1))
            .sum();
        (places.len() >= 3 && doubled.abs() > 0.5).then_some(places)
    }
}

/// One row of a chamfer's pass down a raster: each pixel no further than a
/// pixel before it and the step from there. The rows above are taken all at
/// once, which the processor does many pixels at a time, and the pixel to the
/// left last.
fn chamfer(away: &mut [u16], stride: usize, row: usize, width: usize) {
    let (above, below) = away.split_at_mut(row);
    let far = &above[row - 2 * stride - 1..row - 2 * stride + width + 1];
    let near = &above[row - stride - 2..row - stride + width + 2];
    let own = &mut below[..width];
    for (x, d) in own.iter_mut().enumerate() {
        let straight = near[x + 2] + 5;
        let slant = near[x + 1].min(near[x + 3]) + 7;
        let long = near[x].min(near[x + 4]).min(far[x]).min(far[x + 2]) + 11;
        *d = (*d).min(straight).min(slant).min(long);
    }
    let mut left = FAR;
    for d in own {
        *d = (*d).min(left + 5);
        left = *d;
    }
}

/// Where two rooms nearly meet.
struct Gap {
    rooms: (u32, u32),
    x: f32,
    y: f32,
    /// Meetings of the two this near are across the same gap.
    reach: f32,
}

/// The paper parted into rooms, by a union of each pixel's with its
/// neighbours'.
struct Rooms {
    /// Each pixel's room as it was given, from 1; 0 for none.
    of: Vec<u32>,
    parent: Vec<u32>,
    /// How far the middle of the room is from any line.
    peak: Vec<u16>,
    /// The sides of the look it reaches, as bits.
    sides: Vec<u8>,
    /// Least x, least y, greatest x, greatest y.
    within: Vec<[usize; 4]>,
}

/// What holds both boxes.
fn spread(a: [usize; 4], b: [usize; 4]) -> [usize; 4] {
    [a[0].min(b[0]), a[1].min(b[1]), a[2].max(b[2]), a[3].max(b[3])]
}

impl Rooms {
    fn new(pixels: usize) -> Rooms {
        Rooms { of: vec![0; pixels], parent: vec![0], peak: vec![0], sides: vec![0], within: vec![[usize::MAX, usize::MAX, 0, 0]] }
    }

    fn add(&mut self, peak: u16) -> u32 {
        let room = self.parent.len() as u32;
        self.parent.push(room);
        self.peak.push(peak);
        self.sides.push(0);
        self.within.push([usize::MAX, usize::MAX, 0, 0]);
        room
    }

    /// Counts a pixel in.
    fn take(&mut self, room: u32, away: u16, sides: u8, at: (usize, usize)) {
        let room = room as usize;
        self.peak[room] = self.peak[room].max(away);
        self.sides[room] |= sides;
        self.within[room] = spread(self.within[room], [at.0, at.1, at.0, at.1]);
    }

    fn root(&mut self, room: u32) -> u32 {
        let mut at = room;
        while self.parent[at as usize] != at {
            let above = self.parent[at as usize];
            self.parent[at as usize] = self.parent[above as usize];
            at = above;
        }
        at
    }

    fn join(&mut self, a: u32, b: u32) -> u32 {
        // The one with the higher middle keeps its number.
        let (kept, gone) = if self.peak[a as usize] >= self.peak[b as usize] { (a, b) } else { (b, a) };
        self.parent[gone as usize] = kept;
        self.sides[kept as usize] |= self.sides[gone as usize];
        self.within[kept as usize] = spread(self.within[kept as usize], self.within[gone as usize]);
        kept
    }
}

/// A closed ring with the points left out that lie within their own
/// tolerance of the line the rest draw: Douglas and Peucker's, from the two
/// points furthest apart.
fn thin(ring: &[(f32, f32, f32)]) -> Vec<(f32, f32)> {
    if ring.len() < 4 {
        return ring.iter().map(|p| (p.0, p.1)).collect();
    }
    let first = ring[0];
    let far = (0..ring.len()).max_by(|&a, &b| distance(ring[a].0, ring[a].1, first.0, first.1).total_cmp(&distance(ring[b].0, ring[b].1, first.0, first.1))).unwrap_or(0);
    let n = ring.len();
    let mut keep = vec![false; n + 1];
    keep[0] = true;
    keep[far] = true;
    let at = |k: usize| ring[k % n];
    let mut spans = vec![(0, far), (far, n)];
    while let Some((a, b)) = spans.pop() {
        let (pa, pb) = (at(a), at(b));
        let (mut worst, mut over) = (0, 1.0f32);
        for k in a + 1..b {
            let p = ring[k];
            let share = distance_to_segment(p.0, p.1, pa.0, pa.1, pb.0, pb.1) / p.2;
            if share > over {
                (worst, over) = (k, share);
            }
        }
        if worst != 0 {
            keep[worst] = true;
            spans.push((a, worst));
            spans.push((worst, b));
        }
    }
    ring.iter().zip(keep).filter(|(_, kept)| *kept).map(|(p, _)| (p.0, p.1)).collect()
}

// MARK: C boundary

/// A stroke or a fill of the page, as a tap is asked about it.
#[repr(C)]
#[derive(Clone, Copy)]
pub struct InkFillEdge {
    pub curve: *const InkCurve,
    pub pieces: *const InkPieces,
    /// The stroke's own coordinates onto the page: x is a·x + c·y + tx.
    pub a: f64,
    pub b: f64,
    pub c: f64,
    pub d: f64,
    pub tx: f64,
    pub ty: f64,
    /// Which stretch of the page's order it is in, lowest first.
    pub part: u32,
}

/// What a tap found, held for the app.
pub struct InkFill {
    found: FillFound,
    /// The area's outline, as the samples of its record.
    points: Vec<InkPoint>,
}

pub const INK_FILL_OPEN: u32 = 0;
pub const INK_FILL_AREA: u32 = 1;
pub const INK_FILL_AGAIN: u32 = 2;

/// `find_fill`, to be freed with `ink_fill_free`.
///
/// # Safety
/// `edges` points at `count` edges, or `count` is 0; each edge's `pieces`
/// came from `ink_curve_shape` with its `curve`, and none is freed while
/// this runs. Any thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_fill_find(edges: *const InkFillEdge, count: usize, x: f64, y: f64, zoom: f64) -> *mut InkFill {
    let edges = if count == 0 { &[][..] } else { unsafe { slice(edges, count) } };
    let edges: Vec<FillEdge> = edges
        .iter()
        .map(|e| {
            assert!(!e.curve.is_null() && !e.pieces.is_null(), "ink_fill_find: an edge is null");
            FillEdge {
                curve: unsafe { &*e.curve },
                shape: &unsafe { &*e.pieces }.shape,
                affine: [e.a, e.b, e.c, e.d, e.tx, e.ty],
                part: e.part,
            }
        })
        .collect();
    let found = find_fill(&edges, (x, y), zoom);
    let mut points = Vec::new();
    if let FillFound::Area { rings, .. } = &found {
        for (t, ring) in rings.iter().enumerate() {
            points.extend(ring.iter().map(|p| InkPoint { t: t as u32, x: p.x, y: p.y, ..InkPoint::default() }));
        }
    }
    Box::into_raw(Box::new(InkFill { found, points }))
}

/// An `INK_FILL_*`. `index` is set to the fill's place among the edges for
/// `INK_FILL_AGAIN`, and to the lowest stretch of the page's order a line
/// round the area is in for `INK_FILL_AREA`.
///
/// # Safety
/// `fill` came from `ink_fill_find` and is not yet freed; `index` is
/// writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_fill_found(fill: *const InkFill, index: *mut usize) -> u32 {
    assert!(!fill.is_null() && !index.is_null(), "ink_fill_found: a null argument");
    let (what, at) = match &unsafe { &*fill }.found {
        FillFound::Open => (INK_FILL_OPEN, 0),
        FillFound::Area { part, .. } => (INK_FILL_AREA, *part as usize),
        FillFound::Fill(at) => (INK_FILL_AGAIN, *at),
    };
    unsafe { *index = at };
    what
}

/// The area's outline, valid until the fill is freed; null, with a count of
/// 0, when there is no area.
///
/// # Safety
/// As for `ink_fill_found`; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_fill_points(fill: *const InkFill, count: *mut usize) -> *const InkPoint {
    assert!(!fill.is_null() && !count.is_null(), "ink_fill_points: a null argument");
    let points = &unsafe { &*fill }.points;
    unsafe { *count = points.len() };
    if points.is_empty() { std::ptr::null() } else { points.as_ptr() }
}

/// # Safety
/// `fill` came from `ink_fill_find`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_fill_free(fill: *mut InkFill) {
    assert!(!fill.is_null(), "ink_fill_free: fill is null");
    drop(unsafe { Box::from_raw(fill) });
}

/// What is left of a fill: its outline's points, valid until the pieces are
/// freed; null, with a count of 0, for a line and for a fill with nothing
/// left. `ink_pieces_capsules` is what cuts it.
///
/// # Safety
/// `pieces` came from `ink_record_pieces` or `ink_curve_shape` and is not
/// yet freed; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_outline(pieces: *const InkPieces, count: *mut usize) -> *const InkVertex {
    assert!(!pieces.is_null() && !count.is_null(), "ink_pieces_outline: a null argument");
    let Some(area) = &unsafe { &*pieces }.shape.area else {
        unsafe { *count = 0 };
        return std::ptr::null();
    };
    unsafe { *count = area.points.len() };
    area.points.as_ptr()
}

/// Where each ring of the outline starts among its points.
///
/// # Safety
/// As for `ink_pieces_outline`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_ring_starts(pieces: *const InkPieces, count: *mut usize) -> *const u32 {
    assert!(!pieces.is_null() && !count.is_null(), "ink_pieces_ring_starts: a null argument");
    let Some(area) = &unsafe { &*pieces }.shape.area else {
        unsafe { *count = 0 };
        return std::ptr::null();
    };
    unsafe { *count = area.starts.len() };
    area.starts.as_ptr()
}

#[cfg(test)]
mod tests {
    use super::*;

    type Path = Vec<(f64, f64)>;

    /// A page of lines and fills, as the app hands one over.
    #[derive(Default)]
    struct Page {
        held: Vec<(InkCurve, InkShape, [f64; 6], u32)>,
    }

    const FLAT: [f64; 6] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];

    fn ball(width_mm: f32) -> InkBrush {
        InkBrush {
            kind: InkPenKind::Ball as u32,
            version: BRUSH_VERSION,
            rgba: 0x141414FF,
            width_um: (width_mm * 1000.0) as u32,
            tip_sharpness: 0,
            pressure_sensitivity: 500,
            tip_flatness: 0,
            stabilization: 100,
            line: INK_LINE_SOLID,
        }
    }

    fn paint() -> InkBrush {
        InkBrush { kind: INK_FILL, version: BRUSH_VERSION, rgba: 0xFFCC00FF, width_um: 1, tip_sharpness: 0, pressure_sensitivity: 0, tip_flatness: 0, stabilization: 0, line: INK_LINE_SOLID }
    }

    /// Samples along a path, two points apart.
    fn along(path: &[(f64, f64)]) -> Vec<InkPoint> {
        let mut out: Path = vec![path[0]];
        for w in path.windows(2) {
            let length = (w[1].0 - w[0].0).hypot(w[1].1 - w[0].1);
            let steps = (length / 2.0).ceil().max(1.0) as usize;
            for n in 1..=steps {
                let u = n as f64 / steps as f64;
                out.push((w[0].0 + (w[1].0 - w[0].0) * u, w[0].1 + (w[1].1 - w[0].1) * u));
            }
        }
        let units = |v: f64| (v * POSITION_UNITS).round() as i32;
        out.iter().enumerate().map(|(i, p)| InkPoint { t: i as u32 * 42, x: units(p.0), y: units(p.1), force: 20000, ..InkPoint::default() }).collect()
    }

    fn circle(at: (f64, f64), r: f64, from: f64, to: f64) -> Path {
        (0..=180).map(|i| { let a = (from + (to - from) * f64::from(i) / 180.0).to_radians(); (at.0 + r * a.cos(), at.1 + r * a.sin()) }).collect()
    }

    impl Page {
        fn put(&mut self, brush: InkBrush, points: &[InkPoint], erased: &[(f64, f64, f64)], affine: [f64; 6], part: u32) {
            let places: Vec<InkPlace> = erased.iter().map(|e| InkPlace { x: (e.0 * 1024.0) as i32, y: (e.1 * 1024.0) as i32 }).collect();
            let areas: Vec<InkArea> = erased.iter().enumerate().map(|(i, e)| InkArea { radius: (e.2 * 1024.0) as u32, first: i as u32, count: 1, kind: INK_ERASE_STANDARD }).collect();
            let curve = InkCurve::of_record(brush, points);
            let shape = mask(&curve, &areas, &places);
            self.held.push((curve, shape, affine, part));
        }

        fn line(&mut self, path: &[(f64, f64)]) -> &mut Page {
            self.put(ball(0.6), &along(path), &[], FLAT, 0);
            self
        }

        fn tap(&self, x: f64, y: f64, zoom: f64) -> FillFound {
            let edges: Vec<FillEdge> = self.held.iter().map(|(curve, shape, affine, part)| FillEdge { curve, shape, affine: *affine, part: *part }).collect();
            find_fill(&edges, (x, y), zoom)
        }

        fn area(&self, x: f64, y: f64, zoom: f64) -> Vec<Vec<InkPlace>> {
            match self.tap(x, y, zoom) {
                FillFound::Area { rings, .. } => rings,
                other => panic!("a tap at {x}, {y} at zoom {zoom} found {other:?}"),
            }
        }

        fn fill(&mut self, rings: &[Vec<InkPlace>]) {
            let points = outline(rings);
            assert!(is_outline(&points));
            self.put(paint(), &points, &[], FLAT, 0);
        }
    }

    /// Pictures of taps to look at, as SVG in the directory `FILL_PICTURES`
    /// names: `FILL_PICTURES=/some/where cargo test -- --ignored pictures`.
    fn picture(page: &Page, taps: &[(f64, f64)], zoom: f64, view: [f64; 4], name: &str) {
        let Ok(dir) = std::env::var("FILL_PICTURES") else { return };
        let mut out = format!("<svg xmlns='http://www.w3.org/2000/svg' width='1400' height='{}' viewBox='{} {} {} {}'><rect x='-999' y='-999' width='9999' height='9999' fill='white'/>", 1400.0 * view[3] / view[2], view[0], view[1], view[2], view[3]);
        for (n, tap) in taps.iter().enumerate() {
            if let FillFound::Area { rings, .. } = page.tap(tap.0, tap.1, zoom) {
                let d: String = rings.iter().map(|ring| ring.iter().enumerate().map(|(i, p)| format!("{}{:.3} {:.3}", if i == 0 { "M" } else { "L" }, f64::from(p.x) / 1024.0, f64::from(p.y) / 1024.0)).collect::<String>() + "Z").collect();
                out += &format!("<path d='{d}' fill='hsl({} 90% 70%)' fill-rule='evenodd'/>", n * 67 % 360);
            }
        }
        for (_, shape, m, _) in &page.held {
            for piece in &shape.pieces {
                for w in piece.windows(2) {
                    out += &format!("<path d='M{:.3} {:.3}L{:.3} {:.3}' stroke='black' stroke-opacity='0.5' stroke-width='{:.3}' stroke-linecap='round' transform='matrix({} {} {} {} {} {})'/>", w[0].x, w[0].y, w[1].x, w[1].y, 2.0 * w[0].r, m[0], m[1], m[2], m[3], m[4], m[5]);
                }
            }
        }
        for tap in taps {
            out += &format!("<circle cx='{}' cy='{}' r='{}' fill='red'/>", tap.0, tap.1, view[2] / 300.0);
        }
        std::fs::write(format!("{dir}/{name}.svg"), out + "</svg>").unwrap();
    }

    fn outline(rings: &[Vec<InkPlace>]) -> Vec<InkPoint> {
        rings.iter().enumerate().flat_map(|(t, ring)| ring.iter().map(move |p| InkPoint { t: t as u32, x: p.x, y: p.y, ..InkPoint::default() })).collect()
    }

    fn shape(rings: &[Vec<InkPlace>]) -> FilledArea {
        let curve = InkCurve::of_record(paint(), &outline(rings));
        mask(&curve, &[], &[]).area.expect("an area")
    }

    /// Square points inside the rings.
    fn size(rings: &[Vec<InkPlace>]) -> f64 {
        let one = |ring: &Vec<InkPlace>| -> f64 {
            (0..ring.len()).map(|i| (ring[i], ring[(i + 1) % ring.len()])).map(|(a, b)| f64::from(a.x) * f64::from(b.y) - f64::from(b.x) * f64::from(a.y)).sum::<f64>() / 2.0 / 1024.0 / 1024.0
        };
        rings.iter().map(one).sum::<f64>().abs()
    }

    /// How far a ring strays from where `off` puts a place on the line.
    fn strays(rings: &[Vec<InkPlace>], off: impl Fn(f64, f64) -> f64) -> f64 {
        let mut worst = 0.0f64;
        for ring in rings {
            for i in 0..ring.len() {
                let (a, b) = (ring[i], ring[(i + 1) % ring.len()]);
                for n in 0..8 {
                    let u = f64::from(n) / 8.0;
                    let x = (f64::from(a.x) + (f64::from(b.x) - f64::from(a.x)) * u) / 1024.0;
                    let y = (f64::from(a.y) + (f64::from(b.y) - f64::from(a.y)) * u) / 1024.0;
                    worst = worst.max(off(x, y));
                }
            }
        }
        worst
    }

    #[test]
    fn a_circle_fills_to_the_middle_of_its_line_at_every_zoom() {
        let mut page = Page::default();
        page.line(&circle((300.0, 400.0), 60.0, 0.0, 365.0));
        for zoom in [0.3, 0.5, 1.0, 2.0, 4.0, 8.0] {
            let rings = page.area(310.0, 390.0, zoom);
            assert_eq!(rings.len(), 1, "zoom {zoom}");
            let stray = strays(&rings, |x, y| ((x - 300.0).hypot(y - 400.0) - 60.0).abs());
            // The pen's own smoothing draws it a little in; its half-width is 0.85.
            assert!(stray < 0.5, "at zoom {zoom} the outline is {stray} from the line's middle");
            assert!((size(&rings) - 60.0 * 60.0 * std::f64::consts::PI).abs() < 60.0, "zoom {zoom}: {}", size(&rings));
            assert!(rings[0].len() < 200, "{} points for a circle at zoom {zoom}", rings[0].len());
        }
    }

    #[test]
    fn a_dashed_circle_fills_as_a_solid_one_does() {
        // 3 mm wide: its gaps are far wider than the ones a hand leaves.
        for line in [INK_LINE_DASHED, INK_LINE_DOTTED] {
            let mut page = Page::default();
            page.put(InkBrush { line, ..ball(3.0) }, &along(&circle((300.0, 400.0), 90.0, 0.0, 365.0)), &[], FLAT, 0);
            let rings = page.area(300.0, 400.0, 1.0);
            assert_eq!(rings.len(), 1);
            // It goes straight across a gap, so a little inside the curve.
            let whole = 90.0 * 90.0 * std::f64::consts::PI;
            assert!((0.98 * whole..1.005 * whole).contains(&size(&rings)), "{line}: {} of {whole}", size(&rings));
        }
    }

    #[test]
    fn a_hole_stays_a_hole_and_is_an_area_of_its_own() {
        let mut page = Page::default();
        page.line(&circle((300.0, 300.0), 80.0, 0.0, 365.0)).line(&circle((300.0, 300.0), 25.0, 0.0, 365.0));
        let around = page.area(300.0, 350.0, 1.0);
        assert_eq!(around.len(), 2);
        let area = shape(&around);
        assert!(area.contains(300.0, 350.0) && !area.contains(300.0, 300.0));
        let inner = page.area(300.0, 300.0, 1.0);
        assert_eq!(inner.len(), 1);
        assert!((size(&inner) - 25.0 * 25.0 * std::f64::consts::PI).abs() < 30.0);
    }

    #[test]
    fn a_gap_a_hand_leaves_closes_and_an_open_shape_does_not() {
        for gap in [2.0, 5.0, 8.0] {
            let mut page = Page::default();
            let open = (gap / 60.0f64).to_degrees();
            page.line(&circle((300.0, 300.0), 60.0, 0.0, 360.0 - open));
            let rings = page.area(300.0, 300.0, 1.0);
            assert!((size(&rings) - 60.0 * 60.0 * std::f64::consts::PI).abs() < 150.0, "a gap of {gap}: {}", size(&rings));
            assert!(strays(&rings, |x, y| (x - 300.0).hypot(y - 300.0) - 60.0) < 1.5, "a gap of {gap} lets colour out");
            // Zoomed in, the same gap is wide open.
            assert_eq!(page.tap(300.0, 300.0, 8.0) == FillFound::Open, gap > 3.0, "a gap of {gap} at zoom 8");
        }
        let mut page = Page::default();
        page.line(&circle((300.0, 300.0), 60.0, 0.0, 310.0));
        assert_eq!(page.tap(300.0, 300.0, 1.0), FillFound::Open);
        assert_eq!(page.tap(300.0, 500.0, 1.0), FillFound::Open);
        assert_eq!(Page::default().tap(300.0, 500.0, 1.0), FillFound::Open);
    }

    #[test]
    fn four_lines_that_miss_each_others_ends_are_a_square() {
        let mut page = Page::default();
        page.line(&[(100.0, 104.0), (100.0, 196.0)]).line(&[(105.0, 100.0), (203.0, 100.0)]).line(&[(200.0, 97.0), (200.0, 194.0)]).line(&[(98.0, 200.0), (196.0, 200.0)]);
        let rings = page.area(150.0, 150.0, 1.0);
        assert!((size(&rings) - 10_000.0).abs() < 120.0, "{}", size(&rings));
        let area = shape(&rings);
        assert!(!area.contains(95.0, 150.0) && !area.contains(95.0, 95.0) && area.contains(103.0, 110.0));
    }

    #[test]
    fn a_narrow_place_between_lines_is_not_a_gap() {
        // A bottle: a body 80 across, and a neck 8 across and 60 long.
        let mut page = Page::default();
        page.line(&[(196.0, 100.0), (196.0, 160.0), (160.0, 200.0), (160.0, 300.0), (240.0, 300.0), (240.0, 200.0), (204.0, 160.0), (204.0, 100.0), (196.0, 100.0)]);
        for (x, y) in [(200.0, 250.0), (200.0, 120.0)] {
            let area = shape(&page.area(x, y, 1.0));
            assert!(area.contains(200.0, 110.0) && area.contains(200.0, 280.0), "tapped at {x}, {y}");
        }
    }

    #[test]
    #[ignore = "draws pictures to look at"]
    fn pictures() {
        let mut page = Page::default();
        page.line(&[(100.0, 104.0), (100.0, 196.0)]).line(&[(105.0, 100.0), (203.0, 100.0)]).line(&[(200.0, 97.0), (200.0, 194.0)]).line(&[(98.0, 200.0), (196.0, 200.0)]);
        picture(&page, &[(150.0, 150.0)], 1.0, [90.0, 90.0, 120.0, 120.0], "square");
        let mut page = Page::default();
        page.line(&[(196.0, 100.0), (196.0, 160.0), (160.0, 200.0), (160.0, 300.0), (240.0, 300.0), (240.0, 200.0), (204.0, 160.0), (204.0, 100.0), (196.0, 100.0)]);
        picture(&page, &[(200.0, 250.0), (200.0, 120.0)], 1.0, [150.0, 90.0, 100.0, 220.0], "bottle");
        let page = writing(600);
        let taps: Path = (0..40).map(|i| (32.0 + f64::from(i % 20) * 5.6, 31.0 + f64::from(i / 20) * 14.5)).collect();
        picture(&page, &taps, 2.0, [25.0, 20.0, 60.0, 60.0], "writing");
        // Drawn by a quick hand: a cloud of arcs that miss, a star, a box
        // gone round twice, a wide pen's ring, and hatching.
        let mut page = Page::default();
        for n in 0..7 {
            let a = f64::from(n) / 7.0 * 360.0;
            let at = (80.0 + 40.0 * a.to_radians().cos(), 80.0 + 26.0 * a.to_radians().sin());
            page.line(&circle(at, 20.0 + f64::from(n % 3), a - 78.0, a + 74.0));
        }
        let point = |i: i32| { let a = (f64::from(i) * 144.0 - 90.0 + f64::from(i % 3)).to_radians(); (210.0 + 50.0 * a.cos(), 80.0 + 50.0 * a.sin()) };
        page.line(&(0..=5).map(point).collect::<Path>());
        page.line(&[(300.0, 40.0), (380.0, 42.0), (379.0, 120.0), (301.0, 119.0), (300.5, 41.0), (381.0, 40.5), (377.5, 121.0), (303.0, 118.0), (299.0, 38.0)]);
        page.put(ball(4.0), &along(&circle((80.0, 200.0), 40.0, 0.0, 330.0)), &[], FLAT, 0);
        page.line(&[(160.0, 160.0), (260.0, 160.0), (260.0, 240.0), (160.0, 240.0), (160.0, 158.0)]);
        for n in 0..9 {
            page.line(&[(158.0 + f64::from(n) * 11.0, 238.0), (170.0 + f64::from(n) * 11.0, 163.0)]);
        }
        page.line(&circle((340.0, 200.0), 40.0, 0.0, 170.0)).line(&circle((340.0, 196.0), 40.0, 180.0, 355.0));
        let taps = [(80.0, 80.0), (210.0, 80.0), (210.0, 45.0), (340.0, 80.0), (301.0, 80.0), (80.0, 200.0), (165.0, 200.0), (205.0, 200.0), (253.0, 200.0), (340.0, 200.0)];
        let mut boxed = writing(1500);
        boxed.line(&[(20.0, 20.0), (600.0, 20.0), (600.0, 260.0), (20.0, 260.0), (20.0, 20.0)]);
        for (zoom, name) in [(1.0, "boxed"), (3.0, "boxed-near"), (0.4, "boxed-far")] {
            picture(&boxed, &[(25.0, 25.0)], zoom, [10.0, 10.0, 200.0, 200.0], name);
        }
        for (zoom, name) in [(1.0, "shapes"), (3.0, "shapes-near"), (0.4, "shapes-far")] {
            picture(&page, &taps, zoom, [10.0, 10.0, 400.0, 400.0], name);
        }
    }

    /// Whatever is on the page and wherever the tap: an answer, never a trap,
    /// and an area is a sound outline that stays within the ink.
    #[test]
    fn any_page_and_any_tap_get_an_answer() {
        let mut seed = 0x2545F491u32;
        let mut next = |from: f64, to: f64| {
            seed ^= seed << 13;
            seed ^= seed >> 17;
            seed ^= seed << 5;
            from + (to - from) * f64::from(seed) / f64::from(u32::MAX)
        };
        let (mut areas, mut again) = (0, 0);
        for _ in 0..60 {
            let mut page = Page::default();
            for n in 0..next(1.0, 14.0) as usize {
                let path: Path = (0..next(1.0, 9.0) as usize).map(|_| (next(100.0, 260.0), next(100.0, 260.0))).collect();
                let affine = if n % 4 == 3 { [next(0.4, 1.5), next(-0.5, 0.5), next(-0.5, 0.5), next(0.4, 1.5), next(-40.0, 40.0), next(-40.0, 40.0)] } else { FLAT };
                let erased: Vec<(f64, f64, f64)> = (0..next(0.0, 3.0) as usize).map(|_| (next(100.0, 260.0), next(100.0, 260.0), next(1.0, 20.0))).collect();
                page.put(ball(next(0.1, 5.0) as f32), &along(&path), &erased, affine, n as u32 / 5);
            }
            for _ in 0..12 {
                let (x, y, zoom) = (next(60.0, 300.0), next(60.0, 300.0), next(-2.0, 3.0).exp2());
                match page.tap(x, y, zoom) {
                    FillFound::Open => {}
                    FillFound::Fill(_) => again += 1,
                    FillFound::Area { rings, .. } => {
                        areas += 1;
                        assert!(is_outline(&outline(&rings)));
                        let b = shape(&rings).bounds;
                        assert!(b[0] > -80.0 && b[1] > -80.0 && b[2] < 560.0 && b[3] < 560.0, "{b:?}");
                        page.fill(&rings);
                    }
                }
            }
        }
        assert!(areas > 50 && again > 5, "{areas} areas, {again} fills tapped again");
    }

    #[test]
    fn a_line_across_parts_two_areas_and_a_tap_on_it_takes_the_nearer() {
        let mut page = Page::default();
        page.line(&[(100.0, 100.0), (200.0, 100.0), (200.0, 200.0), (100.0, 200.0), (100.0, 100.0)]).line(&[(140.0, 95.0), (140.0, 205.0)]);
        assert!((size(&page.area(110.0, 150.0, 1.0)) - 4000.0).abs() < 60.0);
        assert!((size(&page.area(180.0, 150.0, 1.0)) - 6000.0).abs() < 60.0);
        assert!((size(&page.area(139.6, 150.0, 1.0)) - 4000.0).abs() < 60.0);
        assert!((size(&page.area(140.4, 150.0, 1.0)) - 6000.0).abs() < 60.0);
        // On the outer line, and a hair outside it.
        assert!((size(&page.area(200.0, 150.0, 1.0)) - 6000.0).abs() < 60.0);
        assert!((size(&page.area(203.0, 150.0, 1.0)) - 6000.0).abs() < 60.0);
        assert_eq!(page.tap(212.0, 150.0, 1.0), FillFound::Open);
    }

    #[test]
    fn circles_that_cross_have_three_areas() {
        let mut page = Page::default();
        page.line(&circle((200.0, 200.0), 60.0, 0.0, 365.0)).line(&circle((260.0, 200.0), 60.0, 0.0, 365.0));
        let (left, both, right) = (size(&page.area(170.0, 200.0, 1.0)), size(&page.area(230.0, 200.0, 1.0)), size(&page.area(290.0, 200.0, 1.0)));
        let whole = 60.0 * 60.0 * std::f64::consts::PI;
        let lens = 2.0 * 3600.0 * (0.5f64).acos() - 30.0 * (4.0f64 * 3600.0 - 3600.0).sqrt();
        assert!((both - lens).abs() < 60.0, "{both} against {lens}");
        assert!((left - (whole - lens)).abs() < 100.0 && (right - (whole - lens)).abs() < 100.0);
    }

    #[test]
    fn a_spiral_is_open_and_a_spiral_closed_at_its_mouth_is_one_area() {
        let turn = |i: i32| { let a = f64::from(i) * 0.05; (300.0 + (10.0 + 4.0 * a) * a.cos(), 300.0 + (10.0 + 4.0 * a) * a.sin()) };
        let spiral: Path = (0..=500).map(turn).collect();
        let mut page = Page::default();
        page.line(&spiral);
        assert_eq!(page.tap(300.0, 300.0, 1.0), FillFound::Open);
        // From its outer end in to the turn before.
        page.line(&[turn(500), turn(500 - 126)]);
        let area = shape(&page.area(300.0, 300.0, 1.0));
        assert!(area.contains(300.0, 300.0));
        let along = (300..370).step_by(10).filter(|&i| { let (x, y) = turn(i); let a = f64::from(i) * 0.05; area.contains((x + 12.0 * a.cos()) as f32, (y + 12.0 * a.sin()) as f32) }).count();
        assert!(along >= 6, "the colour runs all the way round: {along}");
    }

    #[test]
    fn a_tap_on_colour_is_that_fill_until_a_line_parts_it() {
        let mut page = Page::default();
        page.line(&[(100.0, 100.0), (300.0, 100.0), (300.0, 200.0), (100.0, 200.0), (100.0, 100.0)]);
        let rings = page.area(200.0, 150.0, 1.0);
        page.fill(&rings);
        assert_eq!(page.tap(200.0, 150.0, 1.0), FillFound::Fill(1));
        assert_eq!(page.tap(200.0, 150.0, 6.0), FillFound::Fill(1));
        // Writing on it leaves it the fill it was.
        page.line(&[(150.0, 140.0), (170.0, 160.0), (180.0, 130.0)]);
        assert_eq!(page.tap(250.0, 150.0, 1.0), FillFound::Fill(1));
        // A line across parts it, and each side is then its own area.
        page.line(&[(240.0, 95.0), (240.0, 205.0)]);
        assert!((size(&page.area(270.0, 150.0, 1.0)) - 6000.0).abs() < 80.0);
        // The lines rubbed out from round it, it is still there to recolour.
        page.held.remove(0);
        assert_eq!(page.tap(110.0, 150.0, 1.0), FillFound::Fill(0));
    }

    #[test]
    fn a_hole_rubbed_in_a_fill_can_be_filled() {
        let mut page = Page::default();
        page.line(&[(100.0, 100.0), (300.0, 100.0), (300.0, 200.0), (100.0, 200.0), (100.0, 100.0)]);
        let rings = page.area(200.0, 150.0, 1.0);
        page.put(paint(), &outline(&rings), &[(200.0, 150.0, 20.0)], FLAT, 0);
        assert_eq!(page.tap(120.0, 150.0, 1.0), FillFound::Fill(1));
        let hole = page.area(200.0, 150.0, 1.0);
        assert!((size(&hole) - 400.0 * std::f64::consts::PI).abs() < 100.0, "{}", size(&hole));
        assert!(size(&hole) > 400.0 * std::f64::consts::PI, "the new colour goes under the old one's edge");
    }

    #[test]
    fn what_was_erased_is_no_wall() {
        let mut page = Page::default();
        page.put(ball(0.6), &along(&circle((300.0, 300.0), 60.0, 0.0, 365.0)), &[(360.0, 300.0, 20.0)], FLAT, 0);
        assert_eq!(page.tap(300.0, 300.0, 1.0), FillFound::Open);
    }

    #[test]
    fn a_moved_and_grown_stroke_is_filled_where_it_lies() {
        let mut page = Page::default();
        page.put(ball(0.6), &along(&circle((0.0, 0.0), 30.0, 0.0, 365.0)), &[], [0.0, 2.0, -2.0, 0.0, 400.0, 300.0], 3);
        let FillFound::Area { rings, part } = page.tap(400.0, 340.0, 1.0) else { panic!("open") };
        assert_eq!(part, 3);
        assert!(strays(&rings, |x, y| ((x - 400.0).hypot(y - 300.0) - 60.0).abs()) < 1.0);
    }

    #[test]
    fn writing_inside_is_gone_round_and_its_bowls_are_their_own() {
        let mut page = Page::default();
        page.line(&[(100.0, 100.0), (400.0, 100.0), (400.0, 300.0), (100.0, 300.0), (100.0, 100.0)]);
        // An o eleven across, and two letters four apart.
        page.line(&circle((250.0, 200.0), 5.5, 0.0, 365.0)).line(&[(200.0, 190.0), (200.0, 210.0)]).line(&[(204.0, 190.0), (204.0, 210.0)]);
        let area = shape(&page.area(300.0, 250.0, 1.0));
        assert!(!area.contains(250.0, 200.0), "the o's bowl is its own");
        assert!(area.contains(202.0, 200.0), "between two letters is the page round them");
        assert!((size(&page.area(250.0, 200.0, 1.0)) - 5.5 * 5.5 * std::f64::consts::PI).abs() < 12.0);
    }

    #[test]
    fn an_outline_is_checked_like_any_samples() {
        let square = [(0, 0), (1024, 0), (1024, 1024), (0, 1024)].map(|(x, y)| InkPlace { x, y }).to_vec();
        let good = outline(&[square.clone(), square.clone()]);
        let record = |points: Vec<InkPoint>| StrokeRecord { id: [1; 16], brush: paint(), created_ms: 5, transform: InkTransform::IDENTITY, points, areas: vec![], places: vec![] };
        assert_eq!(record(good.clone()).check(), Ok(()));
        assert_eq!(decode_page(&encode_page(&[record(good.clone())])), Ok(vec![record(good.clone())]));
        assert_eq!(record(good[..2].to_vec()).check(), Err(InkReadFault::BadSamples), "two points");
        assert_eq!(record(good[..6].to_vec()).check(), Err(InkReadFault::BadSamples), "a second ring of two");
        assert_eq!(record(good[4..].to_vec()).check(), Err(InkReadFault::BadSamples), "no first ring");
        let mut skipped = good.clone();
        skipped[4..].iter_mut().for_each(|p| p.t = 2);
        assert_eq!(record(skipped).check(), Err(InkReadFault::BadSamples), "a ring left out");
        let mut pressed = good.clone();
        pressed[0].force = 1;
        assert_eq!(record(pressed).check(), Err(InkReadFault::BadSamples), "a point with a force");
        let mut wide = record(good);
        wide.brush.width_um = 300;
        assert_eq!(wide.check(), Err(InkReadFault::BadBrush), "a width");
    }

    #[test]
    fn an_eraser_cuts_a_fill_along_its_own_path_and_a_fill_all_erased_is_gone() {
        let square = [(0, 0), (100, 0), (100, 100), (0, 100)].map(|(x, y)| InkPlace { x: x * 1024, y: y * 1024 }).to_vec();
        let curve = InkCurve::of_record(paint(), &outline(&[square]));
        let places = [InkPlace { x: 0, y: 50 * 1024 }, InkPlace { x: 100 * 1024, y: 50 * 1024 }];
        for kind in [INK_ERASE_STANDARD, INK_ERASE_PRECISE] {
            let cut = mask(&curve, &[InkArea { radius: 10 * 1024, first: 0, count: 2, kind }], &places);
            let area = cut.area.as_ref().expect("some is left");
            assert!(!area.contains(50.0, 50.0) && !area.contains(50.0, 59.0) && area.contains(50.0, 61.0) && area.contains(50.0, 39.0));
            let dab = |x, y, radius| InkSweep { ax: x, ay: y, bx: x, by: y, radius };
            assert!(!cut.touches(&curve, dab(50.0, 50.0, 5.0)) && cut.touches(&curve, dab(50.0, 65.0, 5.0)) && cut.touches(&curve, dab(50.0, 57.0, 5.0)));
            assert!(!cut.touches(&curve, dab(120.0, 80.0, 15.0)) && cut.touches(&curve, dab(120.0, 80.0, 25.0)));
            let gone = mask(&curve, &[InkArea { radius: 60 * 1024, first: 0, count: 2, kind }], &places);
            assert!(gone.area.is_none() && !gone.touches(&curve, dab(50.0, 50.0, 5.0)));
        }
    }

    /// Lines of writing, about as many strokes and samples as a hand makes.
    fn writing(strokes: usize) -> Page {
        let mut page = Page::default();
        for n in 0..strokes {
            let (column, row) = (n % 100, n / 100);
            let at = (30.0 + column as f64 * 5.6, 30.0 + row as f64 * 14.5);
            let path: Path = (0..12).map(|i| { let a = f64::from(i) * 0.6 + n as f64; (at.0 + 2.4 * a.cos() + f64::from(i) * 0.2, at.1 + 3.5 * (a * 1.3).sin()) }).collect();
            page.put(ball(0.3), &along(&path), &[], FLAT, 0);
        }
        page
    }

    #[test]
    fn a_page_of_five_thousand_strokes_answers() {
        let mut page = writing(5000);
        page.line(&[(20.0, 20.0), (600.0, 20.0), (600.0, 770.0), (20.0, 770.0), (20.0, 20.0)]);
        let rings = page.area(25.0, 25.0, 1.0);
        assert!(rings.len() > 100);
        assert_eq!(page.tap(610.0, 400.0, 1.0), FillFound::Open);
    }

    /// How long a tap takes: `cargo test --release -- --ignored --nocapture tap_takes`.
    #[test]
    #[ignore = "a measurement, not a check"]
    fn how_long_a_tap_takes() {
        let time = |name: &str, page: &Page, x: f64, y: f64, zoom: f64| {
            let mut times: Vec<f64> = (0..15).map(|_| { let start = std::time::Instant::now(); let found = page.tap(x, y, zoom); std::hint::black_box(&found); start.elapsed().as_secs_f64() * 1000.0 }).collect();
            times.sort_by(f64::total_cmp);
            let what = match page.tap(x, y, zoom) { FillFound::Open => "open".to_string(), FillFound::Fill(_) => "a fill".into(), FillFound::Area { rings, .. } => format!("{} rings, {} points", rings.len(), rings.iter().map(Vec::len).sum::<usize>()) };
            println!("{name}: {:.1} ms, at best {:.1} ({what})", times[7], times[0]);
        };
        for strokes in [600, 5000] {
            let mut page = writing(strokes);
            page.line(&circle((200.0, 200.0), 6.0, 0.0, 365.0));
            for zoom in [0.5, 1.0, 3.0] {
                time(&format!("{strokes} strokes, zoom {zoom}, a letter"), &page, 200.0, 200.0, zoom);
                time(&format!("{strokes} strokes, zoom {zoom}, open, amid them"), &page, 301.0, 37.5, zoom);
            }
            page.line(&[(20.0, 20.0), (600.0, 20.0), (600.0, 770.0), (20.0, 770.0), (20.0, 20.0)]);
            for zoom in [0.5, 1.0, 3.0] {
                time(&format!("{strokes} strokes, zoom {zoom}, a frame round the page"), &page, 25.0, 25.0, zoom);
            }
        }
        let mut page = Page::default();
        page.line(&circle((300.0, 400.0), 60.0, 0.0, 365.0));
        time("one circle", &page, 300.0, 400.0, 1.0);
    }
}
