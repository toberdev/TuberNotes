//! What a frame costs as a stroke grows: two samples a frame with a prediction,
//! forces 9 samples late, for each pen as it comes. The best of several runs, in
//! microseconds a frame, for each stretch of the stroke.
//!
//! cargo run --release --example long_stroke

use std::time::Instant;
use tubercore::{InkPenKind, InkPenSettings, InkSample, InkStroke};

const RUNS: usize = 20;
const FRAMES: usize = 16_000;
const STRETCH: usize = 2_000;

fn main() {
    let samples: Vec<InkSample> = (0..2 * FRAMES)
        .map(|i| {
            let along = i as f32 * 0.02;
            InkSample {
                x: 300.0 + 200.0 * (along * 0.05).sin(),
                y: 300.0 + 20.0 * along.sin(),
                t: i as f64 / 240.0,
                force: 0.3,
                altitude: 0.9,
                azimuth: 0.6,
                roll: 0.0,
            }
        })
        .collect();
    println!("microseconds a frame, by how many samples the stroke already has");
    print!("{:<12}", "");
    (0..FRAMES / STRETCH).for_each(|s| print!("{:>8}", 2 * s * STRETCH));
    println!();
    for kind in [
        InkPenKind::Fountain,
        InkPenKind::Ball,
        InkPenKind::Brush,
        InkPenKind::Highlighter,
    ] {
        let mut best = [f64::MAX; FRAMES / STRETCH];
        for _ in 0..RUNS {
            let mut stroke = InkStroke::new(InkPenSettings::defaults(kind).style());
            for (stretch, frames) in samples.chunks(2 * STRETCH).enumerate() {
                let started = Instant::now();
                for (i, pair) in frames.chunks(2).enumerate() {
                    let given = 2 * (stretch * STRETCH + i);
                    for late in [9, 10] {
                        if given >= late {
                            stroke.update_force(given - late, 0.32);
                        }
                    }
                    stroke.add_expecting(pair, &[true, true]);
                    stroke.predict(&[InkSample {
                        x: pair[1].x + 0.5,
                        ..pair[1]
                    }]);
                    std::hint::black_box(stroke.stable().len());
                    std::hint::black_box(stroke.tail().len());
                }
                best[stretch] =
                    best[stretch].min(started.elapsed().as_secs_f64() * 1e6 / STRETCH as f64);
            }
        }
        print!("{:<12}", format!("{kind:?}"));
        best.iter().for_each(|b| print!("{b:>8.2}"));
        println!();
    }
}
