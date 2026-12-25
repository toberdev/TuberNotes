//! How close the live line keeps to the Pencil, and what it costs to draw.
//!
//!     cargo run --release --example tip_gap
//!
//! Synthetic handwriting, so the numbers compare one engine with another
//! and not with a hand: a cursive loop (x runs on while the tip circles)
//! at three speeds, sampled at 240 Hz and delivered two samples a frame at
//! 120 Hz, as a Pencil's reach a ProMotion screen. Each frame carries one
//! prediction a sample ahead, where the Pencil then goes: the best the
//! Pencil's own first prediction can do.
//!
//! For each pen and speed it prints, over every frame of the stroke:
//!
//! - **gap**: how far the end of the drawn line, predictions left out,
//!   stops short of the newest real sample, in points. The visible lag the
//!   engine adds on top of the system's; 0 is the line reaching the tip.
//! - **lead**: how far the drawn prediction carries the line past the
//!   newest sample.
//! - **wiggle**: the most any point of the curve the last frame drew
//!   (predictions left out) moved by the next frame, measured off the new
//!   curve: how much the ink near the tip redraws as samples arrive.
//! - **lift**: the most any point of the line moves when the pen lifts.
//! - **cost**: engine time per frame (add, predict, rebuild the tail), in
//!   microseconds, median and 99th percentile, on this computer.

use std::time::Instant;
use tubercore::{InkPenKind, InkPenSettings, InkPenStyle, InkSample, InkStroke};

fn cursive(speed: f32, seconds: f32) -> Vec<InkSample> {
    let count = (seconds * 240.0) as usize;
    // A loop 12 points across, as a letter about 4 mm high, drawn while the
    // line runs on at a third of the speed.
    let radius = 6.0f32;
    let run = speed / 3.0;
    let turn = (speed * 2.0 / 3.0) / radius;
    (0..count)
        .map(|i| {
            let t = i as f32 / 240.0;
            let angle = turn * t;
            let force = 0.24 + 0.08 * (angle * 0.5).sin();
            InkSample {
                x: 100.0 + run * t + radius * angle.sin(),
                y: 100.0 + radius * (1.0 - angle.cos()),
                t: f64::from(t),
                force,
                altitude: 1.0,
                azimuth: 0.0,
                roll: 0.0,
            }
        })
        .collect()
}

fn distance(a: (f32, f32), b: (f32, f32)) -> f32 {
    ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt()
}

fn nearest_on(line: &[(usize, f32, f32, bool)], p: (f32, f32)) -> f32 {
    let mut nearest = f32::MAX;
    if line.len() == 1 {
        nearest = distance((line[0].1, line[0].2), p);
    }
    for pair in line.windows(2) {
        let (a, b) = ((pair[0].1, pair[0].2), (pair[1].1, pair[1].2));
        let (dx, dy) = (b.0 - a.0, b.1 - a.1);
        let length = dx * dx + dy * dy;
        let u = if length > 0.0 { (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / length).clamp(0.0, 1.0) } else { 0.0 };
        nearest = nearest.min(distance((a.0 + dx * u, a.1 + dy * u), p));
    }
    nearest
}

struct Result {
    gap: (f32, f32),
    lead: f32,
    wiggle: f32,
    lift: f32,
    cost: (f64, f64),
}

fn measure(style: InkPenStyle, samples: &[InkSample]) -> Result {
    let mut stroke = InkStroke::new(style);
    let (mut gaps, mut leads, mut wiggle, mut costs) = (Vec::new(), Vec::new(), 0f32, Vec::new());
    let mut previous: Vec<(usize, f32, f32, bool)> = Vec::new();
    let mut previous_curve: Vec<(usize, f32, f32, bool)> = Vec::new();
    for at in (0..samples.len()).step_by(2) {
        let end = (at + 2).min(samples.len());
        let newest = samples[end - 1];
        let ahead: Vec<InkSample> = samples.get(end).map(|s| vec![*s]).unwrap_or_default();
        let started = Instant::now();
        stroke.add(&samples[at..end]);
        stroke.predict(&ahead);
        let _ = stroke.tail();
        costs.push(started.elapsed().as_secs_f64() * 1e6);
        let line = stroke.live_points();
        let real: Vec<_> = line.iter().copied().filter(|p| !p.3).collect();
        if let (Some(last_real), Some(last)) = (real.last(), line.last()) {
            gaps.push(distance((last_real.1, last_real.2), (newest.x, newest.y)));
            if last.3 {
                leads.push(distance((last.1, last.2), (newest.x, newest.y)));
            }
        }
        // Ignore the stroke's first tenth, where the line is a few points.
        let now: Vec<(usize, f32, f32, bool)> = stroke.drawn_curve().into_iter().map(|(x, y)| (0, x, y, false)).collect();
        if at > samples.len() / 10 {
            for &(_, x, y, _) in &previous_curve {
                wiggle = wiggle.max(nearest_on(&now, (x, y)));
            }
        }
        previous_curve = now;
        previous = line;
    }
    let shown: Vec<_> = previous.iter().copied().filter(|p| !p.3).collect();
    stroke.finish();
    let finished = stroke.live_points();
    let lift = shown.iter().map(|&(_, x, y, _)| nearest_on(&finished, (x, y))).fold(0f32, f32::max);
    gaps.sort_by(f32::total_cmp);
    costs.sort_by(f64::total_cmp);
    let mean = |v: &[f32]| if v.is_empty() { 0.0 } else { v.iter().sum::<f32>() / v.len() as f32 };
    Result {
        gap: (mean(&gaps), gaps.last().copied().unwrap_or(0.0)),
        lead: mean(&leads),
        wiggle,
        lift,
        cost: (costs[costs.len() / 2], costs[costs.len() * 99 / 100]),
    }
}

fn main() {
    println!("pen        brush  speed   gap mean/max   lead   wiggle   lift   cost µs p50/p99");
    for kind in [InkPenKind::Ball, InkPenKind::Fountain, InkPenKind::Brush, InkPenKind::Highlighter] {
        for version in [1, 2, 3] {
        for speed in [100.0, 300.0, 1000.0] {
            let samples = cursive(speed, 1.5);
            let style = InkPenSettings::defaults(kind).style_for(version);
            // Warm the caches once, then measure.
            let _ = measure(style, &samples);
            let r = measure(style, &samples);
            println!(
                "{:<12} v{}  {:>5}   {:>5.3}/{:<5.3}   {:>5.2}   {:>6.3}   {:>5.3}   {:>6.1}/{:<6.1}",
                format!("{kind:?}"),
                version,
                speed,
                r.gap.0,
                r.gap.1,
                r.lead,
                r.wiggle,
                r.lift,
                r.cost.0,
                r.cost.1
            );
        }
        }
    }
}
