//! What stabilization does to handwriting, at each setting.
//!
//!     cargo run --release --example stabilization
//!
//! Synthetic handwriting with a hand's jitter: an 'e', an 'l', an 'o' and
//! "hello", each at a small size (3 mm x-height) and a large one (7 mm),
//! drawn with the ball pen at 0.5 mm. The pen moves as a hand does, slower
//! where the line bends (the two-thirds power law) and stopping at a
//! reversal; samples come at 240 Hz, two to a 120 Hz frame, and each
//! carries a small noise and a 9 Hz tremor. The clean path, without the
//! jitter, is what the hand meant.
//!
//! For each brush version and setting it prints:
//!
//! - **loops**: the area of the holes the ink leaves (an 'e''s eye, an
//!   'o''s inside, an 'l''s loop), as a share of the holes the clean path
//!   drawn at the same width leaves. 100% keeps every loop open; 0% has
//!   shut them.
//! - **small e**: the same, for the small 'e' alone.
//! - **off**: how far the finished line strays from the clean path, mean
//!   and most, in points: corners cut and turns pulled inside.
//! - **jitter**: what is left of the jitter on a slow, straight line, as a
//!   share of the jitter in the samples (root mean square, about the line).
//! - **trail**: how far behind the newest sample the line's settled knots
//!   are, along the path, mean over every frame, in points and in
//!   milliseconds: what the preview has to cover.
//! - **redraw**: the most any point of the line drawn one frame moved by
//!   the next, after the first tenth of the stroke: how much the ink near
//!   the nib swims.

use tubercore::{InkPenKind, InkPenSettings, InkPenStyle, InkSample, InkStroke, POINTS_PER_MM};

type P = (f32, f32);

fn distance(a: P, b: P) -> f32 {
    ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt()
}

fn nearest_on(line: &[P], p: P) -> f32 {
    if line.len() == 1 {
        return distance(line[0], p);
    }
    let mut nearest = f32::MAX;
    for pair in line.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        let (dx, dy) = (b.0 - a.0, b.1 - a.1);
        let length = dx * dx + dy * dy;
        let u = if length > 0.0 { (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / length).clamp(0.0, 1.0) } else { 0.0 };
        nearest = nearest.min(distance((a.0 + dx * u, a.1 + dy * u), p));
    }
    nearest
}

/// A small deterministic random source.
struct Random(u64);

impl Random {
    fn next(&mut self) -> f32 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        ((z ^ (z >> 31)) >> 40) as f32 / (1u64 << 24) as f32
    }

    fn normal(&mut self) -> f32 {
        let (a, b) = (self.next().max(1e-7), self.next());
        (-2.0 * a.ln()).sqrt() * (std::f32::consts::TAU * b).cos()
    }
}

/// Catmull-Rom through `points`, densely, as one smooth run.
fn spline(points: &[P]) -> Vec<P> {
    let mut out = vec![points[0]];
    for i in 0..points.len() - 1 {
        let p0 = points[i.saturating_sub(1)];
        let (p1, p2) = (points[i], points[i + 1]);
        let p3 = points[(i + 2).min(points.len() - 1)];
        let steps = ((distance(p1, p2) / 0.05) as usize).max(4);
        for k in 1..=steps {
            let t = k as f32 / steps as f32;
            let (t2, t3) = (t * t, t * t * t);
            let axis = |a: f32, b: f32, c: f32, d: f32| {
                0.5 * (2.0 * b + (-a + c) * t + (2.0 * a - 5.0 * b + 4.0 * c - d) * t2 + (-a + 3.0 * b - 3.0 * c + d) * t3)
            };
            out.push((axis(p0.0, p1.0, p2.0, p3.0), axis(p0.1, p1.1, p2.1, p3.1)));
        }
    }
    out
}

/// A letter's path in x-heights, y down, the baseline at 0: smooth runs
/// joined at reversals, where the pen stops.
fn letter(name: char) -> Vec<Vec<P>> {
    match name {
        'e' => vec![vec![(0.0, -0.4), (0.35, -0.45), (0.62, -0.62), (0.5, -0.95), (0.22, -0.98), (0.04, -0.7), (0.05, -0.28), (0.28, -0.02), (0.6, -0.04), (0.8, -0.2)]],
        'l' => vec![vec![(0.0, -0.1), (0.25, -0.8), (0.42, -1.55), (0.38, -1.95), (0.2, -1.95), (0.12, -1.5), (0.12, -0.6), (0.25, -0.05), (0.5, -0.02), (0.7, -0.2)]],
        'o' => vec![vec![(0.42, -0.98), (0.12, -0.85), (0.0, -0.45), (0.15, -0.05), (0.45, -0.02), (0.65, -0.35), (0.6, -0.8), (0.4, -1.0), (0.3, -0.9), (0.55, -0.92), (0.85, -0.85)]],
        // A down stroke, then back up it from the baseline into the arch.
        'h' => vec![vec![(0.1, -2.0), (0.05, -1.0), (0.0, 0.0)], vec![(0.0, 0.0), (0.04, -0.55), (0.25, -0.95), (0.5, -0.9), (0.6, -0.5), (0.62, 0.0)]],
        _ => unreachable!(),
    }
}

/// Letters written as one stroke, each beginning where the last ended.
fn word(text: &str) -> Vec<Vec<P>> {
    let mut runs: Vec<Vec<P>> = Vec::new();
    let mut x = 0.0;
    for name in text.chars() {
        let parts = letter(name);
        let width = parts.iter().flatten().map(|p| p.0).fold(0f32, f32::max);
        for (k, part) in parts.into_iter().enumerate() {
            let moved: Vec<P> = part.iter().map(|p| (p.0 + x, p.1)).collect();
            match runs.last_mut() {
                // Joined to the letter before as one smooth run.
                Some(last) if k == 0 => last.extend(moved),
                _ => runs.push(moved),
            }
        }
        x += width;
    }
    runs
}

/// The clean path, scaled and placed, and the samples a hand gives along
/// it at `speed` points a second on average.
fn write(runs: &[Vec<P>], x_height: f32, speed: f32, jitter: bool, random: &mut Random) -> (Vec<P>, Vec<InkSample>) {
    let place = |p: &P| (100.0 + p.0 * x_height, 100.0 + p.1 * x_height);
    let mut path: Vec<P> = Vec::new();
    // Each point's speed, before scaling: the two-thirds power law, and
    // slowing to a stop at each reversal.
    let mut pace: Vec<f32> = Vec::new();
    for run in runs {
        let dense: Vec<P> = spline(&run.iter().map(place).collect::<Vec<_>>());
        let n = dense.len();
        let mut along = vec![0f32; n];
        for i in 1..n {
            along[i] = along[i - 1] + distance(dense[i - 1], dense[i]);
        }
        for i in 0..n {
            let (a, b, c) = (dense[i.saturating_sub(3)], dense[i], dense[(i + 3).min(n - 1)]);
            let (ab, bc, ca) = (distance(a, b), distance(b, c), distance(c, a));
            let cross = ((b.0 - a.0) * (c.1 - a.1) - (b.1 - a.1) * (c.0 - a.0)).abs();
            let curvature = if ab * bc * ca > 0.0 { 2.0 * cross / (ab * bc * ca) } else { 0.0 };
            let law = curvature.max(1.0 / (4.0 * x_height)).powf(-1.0 / 3.0);
            let to_end = along[i].min(along[n - 1] - along[i]);
            let stop = (to_end / (0.25 * x_height)).clamp(0.08, 1.0).sqrt();
            path.push(b);
            pace.push(law * stop);
        }
    }
    let mut length = 0.0;
    let mut time = 0.0;
    for i in 1..path.len() {
        let step = distance(path[i - 1], path[i]);
        length += step;
        time += step / (0.5 * (pace[i - 1] + pace[i]));
    }
    let scale = speed / (length / time);
    // Walk the path in time.
    let mut samples = Vec::new();
    let (mut t, mut i, mut into) = (0f64, 1usize, 0f32);
    let phase = (random.next() * 6.3, random.next() * 6.3);
    let dt = 1.0 / 240.0;
    while i < path.len() {
        let (a, b) = (path[i - 1], path[i]);
        let step = distance(a, b);
        let u = if step > 0.0 { into / step } else { 0.0 };
        let p = (a.0 + (b.0 - a.0) * u, a.1 + (b.1 - a.1) * u);
        let (mut x, mut y) = p;
        if jitter {
            let tremor = 0.18;
            let w = std::f32::consts::TAU * 9.0 * t as f32;
            x += tremor * (w + phase.0).sin() + 0.06 * random.normal();
            y += tremor * (w * 1.13 + phase.1).sin() + 0.06 * random.normal();
        }
        samples.push(InkSample { x, y, t, force: 0.24, altitude: 1.0, azimuth: 0.0, roll: 0.0 });
        t += dt;
        let mut left = scale * 0.5 * (pace[i - 1] + pace[i]) * dt as f32;
        while i < path.len() && left > 0.0 {
            let step = distance(path[i - 1], path[i]);
            if into + left < step {
                into += left;
                left = 0.0;
            } else {
                left -= step - into;
                into = 0.0;
                i += 1;
            }
        }
    }
    let last = path[path.len() - 1];
    samples.push(InkSample { x: last.0, y: last.1, t, force: 0.24, altitude: 1.0, azimuth: 0.0, roll: 0.0 });
    (path, samples)
}

struct Live {
    curve: Vec<P>,
    trail: f32,
    trail_ms: f32,
    redraw: f32,
}

/// Draws the samples as the canvas does, two a frame with one prediction,
/// and finishes.
fn draw(style: InkPenStyle, samples: &[InkSample]) -> Live {
    let mut stroke = InkStroke::new(style);
    let (mut trails, mut redraw) = (Vec::new(), 0f32);
    let mut previous: Vec<P> = Vec::new();
    let mut along = vec![0f32; samples.len()];
    for i in 1..samples.len() {
        along[i] = along[i - 1] + distance((samples[i - 1].x, samples[i - 1].y), (samples[i].x, samples[i].y));
    }
    for at in (0..samples.len()).step_by(2) {
        let end = (at + 2).min(samples.len());
        let ahead: Vec<InkSample> = samples.get(end).map(|s| vec![*s]).unwrap_or_default();
        stroke.add(&samples[at..end]);
        stroke.predict(&ahead);
        let now = stroke.drawn_curve();
        trails.push(knot_trail(&mut stroke, samples, &along, end));
        if at > samples.len() / 10 {
            for &p in &previous {
                redraw = redraw.max(nearest_on(&now, p));
            }
        }
        previous = now;
    }
    stroke.finish();
    let curve = stroke.drawn_curve();
    let mean = trails.iter().map(|t| t.0).sum::<f32>() / trails.len() as f32;
    let mean_ms = trails.iter().map(|t| t.1).sum::<f32>() / trails.len() as f32;
    Live { curve, trail: mean, trail_ms: mean_ms, redraw }
}

/// How far the newest knot (the filtered place) trails the newest sample:
/// along the samples to the one nearest it, and in time.
fn knot_trail(stroke: &mut InkStroke, samples: &[InkSample], along: &[f32], end: usize) -> (f32, f32) {
    let knot = stroke.newest_knot();
    let Some(knot) = knot else { return (0.0, 0.0) };
    let mut best = (f32::MAX, end - 1);
    for i in (end.saturating_sub(120))..end {
        let d = distance((samples[i].x, samples[i].y), knot);
        if d < best.0 {
            best = (d, i);
        }
    }
    let newest = end - 1;
    (along[newest] - along[best.1], ((samples[newest].t - samples[best.1].t) * 1000.0) as f32)
}

/// The area of the holes in ink drawn along `lines` at `radius`, in square
/// points.
fn holes(lines: &[Vec<P>], radius: f32) -> f32 {
    let cell = 0.08f32;
    let all: Vec<P> = lines.iter().flatten().copied().collect();
    let (mut lo, mut hi) = ((f32::MAX, f32::MAX), (f32::MIN, f32::MIN));
    for p in &all {
        lo = (lo.0.min(p.0), lo.1.min(p.1));
        hi = (hi.0.max(p.0), hi.1.max(p.1));
    }
    let margin = radius + 2.0 * cell;
    let origin = (lo.0 - margin, lo.1 - margin);
    let (w, h) = (((hi.0 - lo.0 + 2.0 * margin) / cell) as usize + 1, ((hi.1 - lo.1 + 2.0 * margin) / cell) as usize + 1);
    let mut ink = vec![false; w * h];
    for line in lines {
        // Dense enough that discs overlap.
        for pair in line.windows(2) {
            let steps = ((distance(pair[0], pair[1]) / (cell * 0.5)) as usize).max(1);
            for k in 0..=steps {
                let u = k as f32 / steps as f32;
                let c = (pair[0].0 + (pair[1].0 - pair[0].0) * u, pair[0].1 + (pair[1].1 - pair[0].1) * u);
                let (cx, cy) = ((c.0 - origin.0) / cell, (c.1 - origin.1) / cell);
                let r = radius / cell;
                for y in ((cy - r).floor().max(0.0) as usize)..=((cy + r).ceil() as usize).min(h - 1) {
                    for x in ((cx - r).floor().max(0.0) as usize)..=((cx + r).ceil() as usize).min(w - 1) {
                        if (x as f32 - cx).powi(2) + (y as f32 - cy).powi(2) <= r * r {
                            ink[y * w + x] = true;
                        }
                    }
                }
            }
        }
    }
    let mut outside = vec![false; w * h];
    let mut stack = vec![0usize];
    outside[0] = true;
    while let Some(at) = stack.pop() {
        let (x, y) = (at % w, at / w);
        let mut visit = |n: usize| {
            if !ink[n] && !outside[n] {
                outside[n] = true;
                stack.push(n);
            }
        };
        if x > 0 { visit(at - 1) }
        if x + 1 < w { visit(at + 1) }
        if y > 0 { visit(at - w) }
        if y + 1 < h { visit(at + w) }
    }
    let count = (0..w * h).filter(|&i| !ink[i] && !outside[i]).count();
    count as f32 * cell * cell
}

struct Row {
    loops: f32,
    /// The small 'e''s eye alone.
    small_e: f32,
    off: (f32, f32),
    trail: (f32, f32),
    redraw: f32,
}

fn measure(style: InkPenStyle, cases: &[(Vec<Vec<P>>, Vec<Vec<InkSample>>, f32)]) -> Row {
    let radius = 0.5 * style.width;
    let (mut kept, mut meant) = (0f32, 0f32);
    let mut small_e = 0f32;
    let (mut off_sum, mut off_n, mut off_max) = (0f32, 0usize, 0f32);
    let (mut trail, mut trail_ms, mut redraw, mut strokes) = (0f32, 0f32, 0f32, 0);
    for (paths, strokes_samples, _) in cases {
        let mut drawn = Vec::new();
        for (path, samples) in paths.iter().zip(strokes_samples) {
            let live = draw(style, samples);
            for &p in path.iter().step_by(4) {
                let d = nearest_on(&live.curve, p);
                off_sum += d;
                off_n += 1;
                off_max = off_max.max(d);
            }
            trail += live.trail;
            trail_ms += live.trail_ms;
            redraw = redraw.max(live.redraw);
            strokes += 1;
            drawn.push(live.curve);
        }
        let (m, k) = (holes(paths, radius), holes(&drawn, radius));
        if small_e == 0.0 {
            // The first case is the small 'e'.
            small_e = k / m;
        }
        meant += m;
        kept += k;
    }
    Row { loops: kept / meant, small_e, off: (off_sum / off_n as f32, off_max), trail: (trail / strokes as f32, trail_ms / strokes as f32), redraw }
}

/// What is left of the jitter on a slow straight line, as a share of the
/// samples' own.
fn jitter_left(style: InkPenStyle, random: &mut Random) -> f32 {
    let runs = vec![vec![(0.0, 0.0), (6.0, 0.0)]];
    let (_, samples) = write(&runs, 10.0, 30.0, true, random);
    let rms = |points: &[P]| {
        let middle: Vec<&P> = points.iter().filter(|p| p.0 > 110.0 && p.0 < 150.0).collect();
        (middle.iter().map(|p| (p.1 - 100.0).powi(2)).sum::<f32>() / middle.len() as f32).sqrt()
    };
    let raw: Vec<P> = samples.iter().map(|s| (s.x, s.y)).collect();
    let live = draw(style, &samples);
    // The drawn curve, evenly: its points are spaced by the pen.
    rms(&live.curve) / rms(&raw)
}

fn main() {
    let mut random = Random(19);
    // Each case: the clean paths, one per stroke, their samples, and the
    // x-height.
    let mut cases = Vec::new();
    for (x_height_mm, speed) in [(3.0f32, 50.0f32), (7.0, 110.0)] {
        let x_height = x_height_mm * POINTS_PER_MM;
        for text in ["e", "l", "o", "ello"] {
            let runs = word(text);
            let mut paths = Vec::new();
            let mut strokes = Vec::new();
            // Each run of a word is its own stroke here only where the pen
            // lifts; the runs of one letter join at a reversal, one stroke.
            let (path, samples) = write(&runs, x_height, speed, true, &mut random);
            paths.push(path);
            strokes.push(samples);
            cases.push((paths, strokes, x_height));
        }
        let (path, samples) = write(&word("h"), x_height, speed, true, &mut random);
        cases.push((vec![path], vec![samples], x_height));
    }
    let settings = |version: u32, stabilization: f32| {
        let mut pen = InkPenSettings::defaults(InkPenKind::Ball);
        pen.width_mm = 0.5;
        pen.stabilization = stabilization;
        pen.style_for(version)
    };
    println!("brush  setting   loops  small e    off mean/most   jitter   trail pt/ms    redraw");
    let steps: Vec<f32> = std::env::args().nth(1).map_or(vec![0.0, 0.1, 0.2, 0.3, 0.35, 0.4, 0.5, 0.7, 1.0], |a| a.split(',').map(|v| v.parse().unwrap()).collect());
    let versions: Vec<u32> = std::env::args().nth(2).map_or(vec![2, 3], |a| a.split(',').map(|v| v.parse().unwrap()).collect());
    for &version in &versions {
        for &stabilization in &steps {
            let style = settings(version, stabilization);
            let row = measure(style, &cases);
            let jitter = jitter_left(style, &mut Random(7));
            println!(
                "v{}     {:>5.0}%   {:>5.0}%   {:>5.0}%   {:>5.2}/{:<5.2}    {:>5.0}%   {:>5.2}/{:<5.1}   {:>5.2}",
                version,
                stabilization * 100.0,
                row.loops * 100.0,
                row.small_e * 100.0,
                row.off.0,
                row.off.1,
                jitter * 100.0,
                row.trail.0,
                row.trail.1,
                row.redraw
            );
        }
    }
}
