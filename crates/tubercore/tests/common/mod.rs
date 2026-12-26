//! What the tests share: strokes to draw, and reading discs back out of
//! triangles.
#![allow(dead_code, reason = "each test file uses some of it")]

use tubercore::{InkBrush, InkCurve, InkKnot, InkPenKind, InkSample, InkStroke, InkVertex};

pub const FOUNTAIN: u32 = 0;
pub const BALL: u32 = 1;
pub const BRUSH: u32 = 2;
pub const HIGHLIGHTER: u32 = 3;

/// The Pencil's time between samples.
pub const TICK: f64 = 1.0 / 240.0;

/// A pen as it comes.
pub fn pen(kind: u32, version: u32) -> InkBrush {
    let (width_um, tip_sharpness, tip_flatness, stabilization) = match kind {
        FOUNTAIN => (450, 500, 330, 0),
        BALL => (350, 0, 0, 100),
        BRUSH => (1000, 0, 0, 0),
        _ => (5000, 0, 0, 300),
    };
    InkBrush {
        kind,
        version,
        rgba: 0xFF,
        width_um,
        tip_sharpness,
        pressure_sensitivity: 500,
        tip_flatness,
        stabilization,
        line: 0,
    }
}

/// The brush's width in points.
pub fn width(brush: InkBrush) -> f32 {
    brush.width_um as f32 / 1000.0 * tubercore::POINTS_PER_MM
}

pub fn at(x: f32, y: f32, t: f64, force: f32) -> InkSample {
    InkSample {
        x,
        y,
        t: 100.0 + t,
        force,
        altitude: 0.9,
        azimuth: 0.6,
        roll: 0.0,
    }
}

/// Samples at the Pencil's pace through these places, all of one force.
pub fn through(places: &[(f32, f32)], force: f32) -> Vec<InkSample> {
    places
        .iter()
        .enumerate()
        .map(|(i, &(x, y))| at(x, y, i as f64 * TICK, force))
        .collect()
}

/// A straight line across the page, `step` points a sample.
pub fn line(count: usize, step: f32, force: f32) -> Vec<InkSample> {
    through(
        &(0..count)
            .map(|i| (50.0 + step * i as f32, 50.0))
            .collect::<Vec<_>>(),
        force,
    )
}

/// A stroke that never leaves the page, however long: round and round.
pub fn circling(count: usize) -> Vec<InkSample> {
    (0..count)
        .map(|i| (i as f32 * 0.01, f64::from(i as u32) * TICK))
        .map(|(a, t)| at(300.0 + 50.0 * a.cos(), 300.0 + 50.0 * a.sin(), t, 0.3))
        .collect()
}

pub fn begin(brush: InkBrush) -> InkStroke {
    InkStroke::new(brush.style())
}

/// The whole stroke at once, finished.
pub fn draw(brush: InkBrush, samples: &[InkSample]) -> InkStroke {
    let mut stroke = begin(brush);
    stroke.add(samples);
    stroke.finish();
    stroke
}

/// The line now: settled, then moving.
pub fn drawn(stroke: &mut InkStroke) -> Vec<InkKnot> {
    let mut all = stroke.stable().to_vec();
    all.extend_from_slice(stroke.tail());
    discs(&all)
}

pub fn again(brush: InkBrush, stroke: &InkStroke) -> Vec<InkKnot> {
    InkCurve::of_record(brush, stroke.points()).knots
}

/// The discs in a list of triangles. A disc's triangles all begin at its
/// centre, and its rim begins straight across from it.
pub fn discs(vertices: &[InkVertex]) -> Vec<InkKnot> {
    assert_eq!(vertices.len() % 3, 0, "only whole triangles");
    let triangles = vertices.as_chunks::<3>().0;
    let mut out = Vec::new();
    let mut i = 0;
    while i < triangles.len() {
        let centre = triangles[i][0];
        let same = triangles[i..]
            .iter()
            .take(10)
            .take_while(|t| t[0] == centre)
            .count();
        if same < 10 {
            // A join: two triangles.
            i += 2;
            continue;
        }
        let rim = triangles[i][1];
        out.push(InkKnot {
            x: centre.x,
            y: centre.y,
            r: rim.x - centre.x,
        });
        i += 1;
        while triangles[i - 1][2] != rim {
            i += 1;
        }
    }
    out
}

#[track_caller]
pub fn near(a: f32, b: f32, by: f32) {
    assert!((a - b).abs() <= by, "{a} is not within {by} of {b}");
}

#[track_caller]
pub fn same_line(a: &[InkKnot], b: &[InkKnot], by: f32) {
    assert_eq!(a.len(), b.len(), "as many discs");
    for (i, (a, b)) in a.iter().zip(b).enumerate() {
        let off = (a.x - b.x)
            .abs()
            .max((a.y - b.y).abs())
            .max((a.r - b.r).abs());
        assert!(off <= by, "disc {i}: {a:?} is not {b:?}");
    }
}

/// How far a place is from a line, along the straight joins.
pub fn off_line(x: f32, y: f32, line: &[InkKnot]) -> f32 {
    line.windows(2)
        .map(|w| {
            let (dx, dy) = (w[1].x - w[0].x, w[1].y - w[0].y);
            let square = dx * dx + dy * dy;
            let u = if square > 0.0 {
                (((x - w[0].x) * dx + (y - w[0].y) * dy) / square).clamp(0.0, 1.0)
            } else {
                0.0
            };
            (x - w[0].x - dx * u).hypot(y - w[0].y - dy * u)
        })
        .fold(f32::MAX, f32::min)
}

pub fn kind(brush: InkBrush) -> InkPenKind {
    InkPenKind::from_raw(brush.kind)
}

/// Numbers that look like chance and are the same on every run.
pub struct Dice(pub u64);

impl Dice {
    pub fn share(&mut self) -> f32 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        (self.0 >> 40) as f32 / (1u64 << 24) as f32
    }
    pub fn below(&mut self, most: usize) -> usize {
        (self.share() * most as f32) as usize
    }
}
