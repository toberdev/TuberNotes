//! Replays strokes logged on an iPad by the ink-latency spike, since removed
//! (its Documents/strokes.txt), through the engine and paints them, so
//! smoothing can be tuned on real handwriting without a Pencil.
//!
//!     cargo run --release --example replay -- strokes.txt out.ppm [options]
//!
//! Options: `--last N` paints only the last N strokes (default all);
//! `--stabilization S` overrides each stroke's setting (0 to 1);
//! `--scale K` pixels per point (default 3, the iPad's); `--raw` paints the
//! samples as logged, as a thin red line over the ink; `--wiggle` prints,
//! instead of painting, how far the drawn line moves from one frame to the
//! next while the pen is down, and on lift.

use tubercore::{InkPenKind, InkPenSettings, InkSample, InkStroke, InkVertex};

struct Logged {
    pen: InkPenSettings,
    /// Screen points per page point when it was drawn; positions are page
    /// points. 1 in a log from before zoom.
    zoom: f32,
    samples: Vec<InkSample>,
    /// What each touch event delivered: its real samples, as a range of
    /// `samples`, and the predictions it came with. A log from before events
    /// were recorded has none; it replays two samples a frame, as 240 Hz
    /// samples reach a 120 Hz screen.
    events: Vec<(std::ops::Range<usize>, Vec<InkSample>)>,
}

impl Logged {
    fn frames(&self) -> Vec<(std::ops::Range<usize>, Vec<InkSample>)> {
        if !self.events.is_empty() {
            return self.events.clone();
        }
        (0..self.samples.len()).step_by(2).map(|i| (i..(i + 2).min(self.samples.len()), Vec::new())).collect()
    }
}

fn parse(text: &str) -> Vec<Logged> {
    let mut strokes: Vec<Logged> = Vec::new();
    for (number, line) in text.lines().enumerate() {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.is_empty() {
            continue;
        }
        let value = |i: usize| -> f32 {
            fields.get(i).and_then(|f| f.parse().ok()).unwrap_or_else(|| panic!("line {}: field {i} is not a number: {line}", number + 1))
        };
        if fields[0] == "event" {
            let stroke = strokes.last_mut().unwrap_or_else(|| panic!("line {}: an event before any stroke", number + 1));
            let at = stroke.samples.len();
            stroke.events.push((at..at, Vec::new()));
            continue;
        }
        if fields[0] == "stroke" {
            let kind: u32 = fields[1].parse().unwrap_or_else(|_| panic!("line {}: no pen kind", number + 1));
            // A width logged as "0.65mm"; one with no unit, from before
            // widths were millimetres, is in points.
            let width_mm = match fields[2].strip_suffix("mm") {
                Some(mm) => mm.parse().unwrap_or_else(|_| panic!("line {}: no width", number + 1)),
                None => value(2) / tubercore::POINTS_PER_MM,
            };
            let pen = InkPenSettings {
                kind,
                width_mm,
                tip_sharpness: value(3),
                pressure_sensitivity: value(4),
                tip_flatness: value(5),
                stabilization: value(6),
            };
            InkPenKind::from_raw(kind);
            let zoom = if fields.len() > 7 { value(7) } else { 1.0 };
            strokes.push(Logged { pen, zoom, samples: Vec::new(), events: Vec::new() });
        } else {
            let stroke = strokes.last_mut().unwrap_or_else(|| panic!("line {}: a sample before any stroke", number + 1));
            // "p" marks a prediction; "r", or no mark in an older log, a real sample.
            let (predicted, o) = match fields[0] {
                "p" => (true, 1),
                "r" => (false, 1),
                _ => (false, 0),
            };
            let t: f64 = fields[o].parse().unwrap_or_else(|_| panic!("line {}: no time", number + 1));
            let sample = InkSample { x: value(o + 1), y: value(o + 2), t, force: value(o + 3), altitude: value(o + 4), azimuth: value(o + 5), roll: 0.0 };
            if predicted {
                let event = stroke.events.last_mut().unwrap_or_else(|| panic!("line {}: a prediction outside an event", number + 1));
                event.1.push(sample);
            } else {
                stroke.samples.push(sample);
                if let Some(event) = stroke.events.last_mut() {
                    event.0.end = stroke.samples.len();
                }
            }
        }
    }
    strokes
}

/// A greyscale coverage canvas, supersampled 4x4 per pixel.
struct Canvas {
    width: usize,
    height: usize,
    ink: Vec<bool>,
    raw: Vec<bool>,
}

const SUPER: usize = 4;

impl Canvas {
    fn new(width: usize, height: usize) -> Self {
        let n = width * SUPER * height * SUPER;
        Canvas { width, height, ink: vec![false; n], raw: vec![false; n] }
    }

    fn triangle(&mut self, a: (f32, f32), b: (f32, f32), c: (f32, f32), raw: bool) {
        let (w, h) = (self.width * SUPER, self.height * SUPER);
        let min_x = a.0.min(b.0).min(c.0).floor().max(0.0) as usize;
        let max_x = (a.0.max(b.0).max(c.0).ceil() as usize).min(w);
        let min_y = a.1.min(b.1).min(c.1).floor().max(0.0) as usize;
        let max_y = (a.1.max(b.1).max(c.1).ceil() as usize).min(h);
        let edge = |p: (f32, f32), q: (f32, f32), x: f32, y: f32| (q.0 - p.0) * (y - p.1) - (q.1 - p.1) * (x - p.0);
        let area = edge(a, b, c.0, c.1);
        if area.abs() < 1e-9 {
            return;
        }
        for y in min_y..max_y {
            for x in min_x..max_x {
                let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
                let (e0, e1, e2) = (edge(a, b, px, py), edge(b, c, px, py), edge(c, a, px, py));
                let inside = if area > 0.0 { e0 >= 0.0 && e1 >= 0.0 && e2 >= 0.0 } else { e0 <= 0.0 && e1 <= 0.0 && e2 <= 0.0 };
                if inside {
                    let i = y * w + x;
                    if raw { self.raw[i] = true } else { self.ink[i] = true }
                }
            }
        }
    }

    fn write_ppm(&self, path: &str) {
        let w = self.width * SUPER;
        let mut out = format!("P6 {} {} 255\n", self.width, self.height).into_bytes();
        for y in 0..self.height {
            for x in 0..self.width {
                let (mut ink, mut raw) = (0u32, 0u32);
                for sy in 0..SUPER {
                    for sx in 0..SUPER {
                        let i = (y * SUPER + sy) * w + x * SUPER + sx;
                        ink += u32::from(self.ink[i]);
                        raw += u32::from(self.raw[i]);
                    }
                }
                let n = (SUPER * SUPER) as f32;
                let (ink, raw) = (ink as f32 / n, raw as f32 / n);
                let shade = |white: f32, colour: f32, cover: f32| white + (colour - white) * cover;
                let grey = shade(255.0, 20.0, ink);
                let pixel = [shade(grey, 230.0, raw), shade(grey, 0.0, raw), shade(grey, 0.0, raw)];
                out.extend(pixel.iter().map(|v| v.round() as u8));
            }
        }
        std::fs::write(path, out).unwrap_or_else(|e| panic!("{path}: {e}"));
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    assert!(args.len() >= 3, "usage: replay strokes.txt out.ppm [--last N] [--stabilization S] [--scale K] [--raw]");
    let option = |name: &str| args.iter().position(|a| a == name).map(|i| args[i + 1].parse::<f32>().unwrap_or_else(|_| panic!("{name} takes a number")));
    let text = std::fs::read_to_string(&args[1]).unwrap_or_else(|e| panic!("{}: {e}", args[1]));
    let mut strokes = parse(&text);
    if let Some(last) = option("--last") {
        let keep = (last as usize).min(strokes.len());
        strokes.drain(..strokes.len() - keep);
    }
    assert!(!strokes.is_empty(), "no strokes");
    let scale = option("--scale").unwrap_or(3.0);
    let stabilization = option("--stabilization");
    let show_raw = args.iter().any(|a| a == "--raw");
    if args.iter().any(|a| a == "--wiggle") {
        return wiggle(&strokes, stabilization);
    }

    let all = strokes.iter().flat_map(|s| s.samples.iter());
    let (min_x, min_y, max_x, max_y) = all.fold((f32::MAX, f32::MAX, f32::MIN, f32::MIN), |(a, b, c, d), s| (a.min(s.x), b.min(s.y), c.max(s.x), d.max(s.y)));
    let margin = 6.0;
    let (ox, oy) = (min_x - margin, min_y - margin);
    let width = ((max_x - min_x + 2.0 * margin) * scale).ceil() as usize;
    let height = ((max_y - min_y + 2.0 * margin) * scale).ceil() as usize;
    let mut canvas = Canvas::new(width, height);
    let k = scale * SUPER as f32;
    let at = |v: InkVertex| ((v.x - ox) * k, (v.y - oy) * k);

    for logged in &strokes {
        let mut pen = logged.pen;
        if let Some(s) = stabilization {
            pen.stabilization = s;
        }
        let mut stroke = InkStroke::new(pen.style());
        stroke.add(&logged.samples);
        stroke.finish();
        for t in stroke.stable().chunks_exact(3) {
            canvas.triangle(at(t[0]), at(t[1]), at(t[2]), false);
        }
        if show_raw {
            // A 0.25 pt line through the samples as they came.
            for pair in logged.samples.windows(2) {
                let (a, b) = (pair[0], pair[1]);
                let (dx, dy) = (b.x - a.x, b.y - a.y);
                let length = (dx * dx + dy * dy).sqrt().max(1e-6);
                let (nx, ny) = (-dy / length * 0.125, dx / length * 0.125);
                let v = |x: f32, y: f32| at(InkVertex { x, y });
                let (p, q, r, s) = (v(a.x + nx, a.y + ny), v(a.x - nx, a.y - ny), v(b.x - nx, b.y - ny), v(b.x + nx, b.y + ny));
                canvas.triangle(p, q, r, true);
                canvas.triangle(p, r, s, true);
            }
        }
    }
    canvas.write_ppm(&args[2]);
    println!("{} strokes, {width}x{height} px", strokes.len());
}

/// For each stroke: the largest distance any already-drawn point of the
/// live line moves between two frames, the average of that over the
/// stroke's frames, and how far the line moves on lift, in screen points.
fn wiggle(strokes: &[Logged], stabilization: Option<f32>) {
    let (mut worst, mut total, mut frames, mut lift_worst) = (0f32, 0f32, 0usize, 0f32);
    // How far each drawn prediction lies from where the pen then went.
    let mut strays: Vec<f32> = Vec::new();
    for (n, logged) in strokes.iter().enumerate() {
        let mut pen = logged.pen;
        if let Some(s) = stabilization {
            pen.stabilization = s;
        }
        let mut stroke = InkStroke::new(pen.style());
        let mut previous: Vec<(usize, f32, f32, bool)> = Vec::new();
        let (mut stroke_worst, mut stroke_total, mut stroke_frames) = (0f32, 0f32, 0usize);
        // How far the drawn shape changed: each point the last frame drew,
        // predictions aside, to the nearest point of this frame's line. A
        // point sliding along the line itself does not count.
        let moved = |a: &[(usize, f32, f32, bool)], b: &[(usize, f32, f32, bool)]| {
            let Some(&(first, ..)) = b.first() else { return 0.0 };
            let mut most = 0f32;
            for &(i, x, y, predicted) in a {
                // Settled points are no longer in this frame's line: they
                // cannot have moved.
                if predicted || i < first {
                    continue;
                }
                let mut nearest = if b.len() == 1 { ((b[0].1 - x).powi(2) + (b[0].2 - y).powi(2)).sqrt() } else { f32::MAX };
                for pair in b.windows(2) {
                    let ((_, ax, ay, _), (_, bx, by, _)) = (pair[0], pair[1]);
                    let (dx, dy) = (bx - ax, by - ay);
                    let length = dx * dx + dy * dy;
                    let u = if length > 0.0 { (((x - ax) * dx + (y - ay) * dy) / length).clamp(0.0, 1.0) } else { 0.0 };
                    let (px, py) = (ax + dx * u, ay + dy * u);
                    nearest = nearest.min(((px - x).powi(2) + (py - y).powi(2)).sqrt());
                }
                most = most.max(nearest);
            }
            most
        };
        for (range, predicted) in logged.frames() {
            let newest = range.end;
            stroke.add(&logged.samples[range]);
            stroke.predict(&predicted);
            let now = stroke.live_points();
            let future: Vec<(f32, f32)> = logged.samples[newest.saturating_sub(1)..(newest + 30).min(logged.samples.len())].iter().map(|s| (s.x, s.y)).collect();
            if future.len() >= 3 {
                for &(_, x, y, is_predicted) in &now {
                    if !is_predicted {
                        continue;
                    }
                    let nearest = future
                        .windows(2)
                        .map(|w| {
                            let ((ax, ay), (bx, by)) = (w[0], w[1]);
                            let (dx, dy) = (bx - ax, by - ay);
                            let length = dx * dx + dy * dy;
                            let u = if length > 0.0 { (((x - ax) * dx + (y - ay) * dy) / length).clamp(0.0, 1.0) } else { 0.0 };
                            ((ax + dx * u - x).powi(2) + (ay + dy * u - y).powi(2)).sqrt()
                        })
                        .fold(f32::MAX, f32::min);
                    strays.push(nearest * logged.zoom);
                }
            }
            if !previous.is_empty() {
                let most = moved(&previous, &now) * logged.zoom;
                stroke_worst = stroke_worst.max(most);
                stroke_total += most;
                stroke_frames += 1;
            }
            previous = now;
        }
        stroke.finish();
        let lift = moved(&previous, &stroke.live_points()) * logged.zoom;
        println!("stroke {:2} at {:.0}%: {:3} frames, worst {:.2} pt, average {:.2} pt, on lift {:.2} pt", n + 1, logged.zoom * 100.0, stroke_frames, stroke_worst, stroke_total / stroke_frames.max(1) as f32, lift);
        worst = worst.max(stroke_worst);
        total += stroke_total;
        frames += stroke_frames;
        lift_worst = lift_worst.max(lift);
    }
    println!("all: worst {worst:.2} pt, average {:.2} pt a frame, worst on lift {lift_worst:.2} pt", total / frames.max(1) as f32);
    if !strays.is_empty() {
        strays.sort_by(f32::total_cmp);
        let at = |q: f32| strays[((strays.len() - 1) as f32 * q) as usize];
        println!("predictions drawn off the pen's path: median {:.2} pt, 90th {:.2} pt, worst {:.2} pt", at(0.5), at(0.9), at(1.0));
    }
}
