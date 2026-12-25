//! The finished line: widths, tapers, taps, corners and smoothing
//! (behavior.md, sections 3 to 7).

mod common;
use common::*;
use std::f32::consts::TAU;
use tubercore::*;

const EVERY_PEN: [u32; 4] = [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER];

// MARK: Taps and dashes (section 6)

#[test]
fn a_tap_is_one_round_dot_as_wide_as_its_force_gives() {
    for version in 2..=4 {
        for kind in EVERY_PEN {
            let brush = pen(kind, version);
            let line = drawn(&mut draw(brush, &[at(50.0, 60.0, 0.0, ORDINARY_FORCE)]));
            assert_eq!(line.len(), 1);
            assert_eq!((line[0].x, line[0].y), (50.0, 60.0));
            near(2.0 * line[0].r, width(brush), 1e-3);
        }
        let light = drawn(&mut draw(pen(BRUSH, version), &[at(50.0, 60.0, 0.0, 0.05)]));
        let firm = drawn(&mut draw(pen(BRUSH, version), &[at(50.0, 60.0, 0.0, 0.6)]));
        assert!(firm[0].r > 1.5 * light[0].r);
    }
}

#[test]
fn a_tap_is_drawn_as_the_start_of_a_stroke_until_the_pen_lifts() {
    let brush = pen(BRUSH, 4);
    let mut stroke = begin(brush);
    stroke.add(&[at(50.0, 60.0, 0.0, ORDINARY_FORCE)]);
    near(2.0 * drawn(&mut stroke)[0].r, 0.08 * width(brush), 1e-3);
    assert!(stroke.stable().is_empty(), "a tap's width may still change");
    stroke.finish();
    near(2.0 * drawn(&mut stroke)[0].r, width(brush), 1e-3);
}

#[test]
fn samples_all_in_one_place_are_one_dot() {
    for version in 1..=4 {
        for kind in EVERY_PEN {
            let line = drawn(&mut draw(
                pen(kind, version),
                &through(&[(50.0, 60.0); 20], 0.3),
            ));
            assert!(line.iter().all(|d| (d.x, d.y) == (50.0, 60.0)));
            let widest = line.iter().map(|d| d.r).fold(0.0, f32::max);
            near(line[line.len() - 1].r, widest, 1e-6);
        }
    }
}

#[test]
fn a_wavering_tap_shorter_than_a_point_has_no_tapers() {
    let brush = pen(BRUSH, 4);
    let short = draw(brush, &line(5, 0.2, ORDINARY_FORCE));
    assert!(
        short
            .kept()
            .iter()
            .all(|k| (2.0 * k.r - width(brush)).abs() < 1e-3)
    );
    let long = draw(brush, &line(5, 0.3, ORDINARY_FORCE));
    near(2.0 * long.kept()[0].r, 0.08 * width(brush), 1e-3);
}

#[test]
fn two_samples_are_a_bar_with_round_ends() {
    for version in 2..=4 {
        let brush = pen(BRUSH, version);
        let bar = drawn(&mut draw(
            brush,
            &through(&[(50.0, 50.0), (58.0, 50.0)], ORDINARY_FORCE),
        ));
        assert_eq!((bar[0].x, bar[bar.len() - 1].x), (50.0, 58.0));
        assert!(bar.iter().all(|d| (2.0 * d.r - width(brush)).abs() < 1e-3));
    }
    // A third sample, and it has a tapered start again.
    let dash = draw(pen(BRUSH, 4), &line(3, 4.0, ORDINARY_FORCE));
    near(2.0 * dash.kept()[0].r, 0.08 * width(pen(BRUSH, 4)), 1e-3);
}

#[test]
fn version_1_taps_put_a_whole_dot_over_the_tapered_one() {
    let brush = pen(FOUNTAIN, 1);
    let mut stroke = begin(brush);
    stroke.add(&[at(50.0, 60.0, 0.0, ORDINARY_FORCE)]);
    let tapered = 1.0 - 0.9 * 0.5;
    near(2.0 * drawn(&mut stroke)[0].r, tapered * width(brush), 1e-3);
    assert!(
        !stroke.stable().is_empty(),
        "version 1 settles its first disc at once"
    );
    stroke.finish();
    let both = drawn(&mut stroke);
    assert_eq!(both.len(), 2);
    near(2.0 * both[1].r, width(brush), 1e-3);
    // Drawn again there is only the whole dot.
    let line = again(brush, &stroke);
    assert_eq!(line.len(), 1);
    near(2.0 * line[0].r, width(brush), 1e-3);
}

// MARK: Tapers (section 6)

fn ease(tip: f32, far: f32, length: f32) -> f32 {
    let u = (far / length).min(1.0);
    tip + (1.0 - tip) * u * (2.0 - u)
}

#[test]
fn both_ends_taper_over_their_own_lengths() {
    // The fountain pen's nib is made round, so only the tapers change its width.
    let fountain = InkBrush {
        tip_flatness: 0,
        ..pen(FOUNTAIN, 4)
    };
    for version in 1..=4 {
        for (brush, start, end, tip) in [
            (fountain, 2.4 * 0.5, 6.0 * 0.5, 0.55),
            (pen(BRUSH, 4), 1.0, 2.8, 0.08),
        ] {
            let brush = InkBrush { version, ..brush };
            let w = width(brush);
            let stroke = draw(brush, &line(80, 0.5, ORDINARY_FORCE));
            let length = 0.5 * 79.0;
            // Version 1's line also thins with speed, evenly on an even line.
            let middle = stroke.kept()[45].r;
            for knot in &stroke.kept()[30..] {
                near(
                    knot.r / middle,
                    ease(tip, length - (knot.x - 50.0), end * w),
                    2e-3,
                );
            }
            if version > 1 {
                near(2.0 * middle, w, 1e-3);
                for knot in &stroke.kept()[..30] {
                    near(2.0 * knot.r / w, ease(tip, knot.x - 50.0, start * w), 2e-3);
                }
            }
        }
    }
}

#[test]
fn the_first_guide_points_never_get_the_end_taper() {
    let brush = pen(BRUSH, 4);
    let w = width(brush);
    // Three samples 1 point apart: the whole line is inside the end taper.
    let stroke = draw(brush, &line(3, 1.0, ORDINARY_FORCE));
    let knots = stroke.kept();
    let length = 2.0;
    for (i, knot) in knots.iter().enumerate() {
        let far = knot.x - 50.0;
        let end = if i < 2 {
            1.0
        } else {
            ease(0.08, length - far, 2.8 * w)
        };
        near(2.0 * knot.r, w * ease(0.08, far, w) * end, 1e-3);
    }
}

#[test]
fn sharpness_0_and_the_even_pens_have_round_ends() {
    for brush in [
        InkBrush {
            tip_sharpness: 0,
            ..pen(FOUNTAIN, 4)
        },
        pen(BALL, 4),
        pen(HIGHLIGHTER, 4),
    ] {
        let brush = InkBrush {
            tip_flatness: 0,
            ..brush
        };
        let line = drawn(&mut draw(brush, &line(40, 1.0, ORDINARY_FORCE)));
        assert!(line.iter().all(|d| (2.0 * d.r - width(brush)).abs() < 1e-3));
    }
}

// MARK: Width (section 3)

#[test]
fn the_ball_pen_and_highlighter_are_one_width_always() {
    let samples: Vec<InkSample> = (0..60)
        .map(|i| {
            at(
                50.0 + (i * i) as f32 * 0.05,
                50.0 + (i as f32).sin(),
                f64::from(i) * TICK,
                i as f32 / 59.0,
            )
        })
        .collect();
    for version in 1..=4 {
        for kind in [BALL, HIGHLIGHTER] {
            let brush = pen(kind, version);
            assert!(
                drawn(&mut draw(brush, &samples))
                    .iter()
                    .all(|d| (d.r - width(brush) / 2.0).abs() < 1e-5)
            );
        }
    }
}

/// The width in the middle of a long line of one force, over the set width.
fn part(brush: InkBrush, force: f32) -> f32 {
    2.0 * draw(brush, &line(80, 1.0, force)).kept()[40].r / width(brush)
}

#[test]
fn width_swings_evenly_either_side_of_the_ordinary_force() {
    for version in 2..=4 {
        for (kind, swing) in [(FOUNTAIN, 0.5), (BRUSH, 0.7)] {
            for sensitivity in [0, 500, 1000] {
                let brush = InkBrush {
                    tip_flatness: 0,
                    pressure_sensitivity: sensitivity,
                    ..pen(kind, version)
                };
                let swing = swing * (0.1 + 0.9 * f32::from(sensitivity) / 1000.0);
                near(part(brush, 0.0), 1.0 - swing, 1e-3);
                near(part(brush, 0.24), 1.0, 1e-3);
                near(
                    part(brush, 0.12),
                    1.0 + swing * (0.5f32.powf(0.6) - 1.0),
                    1e-3,
                );
                near(part(brush, 0.42), 1.0 + swing * 0.5f32.powf(0.8), 1e-3);
                near(part(brush, 0.6), 1.0 + swing, 1e-3);
                near(part(brush, 1.0), 1.0 + swing, 1e-3);
            }
        }
    }
}

#[test]
fn version_1_follows_force_and_thins_with_speed() {
    let brush = InkBrush {
        tip_flatness: 0,
        ..pen(FOUNTAIN, 1)
    };
    let share = |f: f32| 0.3 + 0.7 * (2.2 * f).min(1.0).powf(0.75);
    // A point a sample is 240 points a second, and 40 samples are plenty to
    // bring both smoothings home.
    let thinning = 1.0 + 0.25 * 240.0 / 1000.0;
    for force in [0.0, 0.1, 0.24, 0.5, 1.0] {
        near(
            part(brush, force),
            (1.0 + (share(force) / share(0.24) - 1.0)) / thinning,
            2e-3,
        );
    }
    // The most sensitive brush would be under nothing at no force.
    let brush = InkBrush {
        pressure_sensitivity: 1000,
        ..pen(BRUSH, 1)
    };
    near(part(brush, 0.0), 0.05 / (1.0 + 0.6 * 0.24), 2e-3);
}

#[test]
fn a_flat_nib_is_thinnest_down_to_the_right() {
    for version in 1..=4 {
        for flatness in [0, 330, 1000] {
            let brush = InkBrush {
                tip_flatness: flatness,
                tip_sharpness: 0,
                ..pen(FOUNTAIN, version)
            };
            let e = 1.0 - 0.85 * f32::from(flatness) / 1000.0;
            let toward = |x: f32, y: f32| {
                let places: Vec<_> = (0..60)
                    .map(|i| (100.0 + x * i as f32, 100.0 + y * i as f32))
                    .collect();
                2.0 * draw(brush, &through(&places, ORDINARY_FORCE)).kept()[30].r / width(brush)
            };
            let speed = if version == 1 {
                1.0 + 0.25 * 0.24 * 2f32.sqrt()
            } else {
                1.0
            };
            let mean = (1.0 + e) / 2.0;
            near(toward(1.0, 1.0) * speed, e / mean, 2e-3);
            near(toward(-1.0, -1.0) * speed, e / mean, 2e-3);
            near(toward(1.0, -1.0) * speed, 1.0 / mean, 2e-3);
            let across = ((1.0 + e * e) / 2.0).sqrt() / mean;
            near(toward(2f32.sqrt(), 0.0) * speed, across, 2e-3);
        }
    }
}

#[test]
fn width_is_the_mean_of_the_newest_three() {
    let brush = pen(BRUSH, 4);
    let mut samples = line(60, 2.0, ORDINARY_FORCE);
    samples[30].force = 1.0;
    let stroke = draw(brush, &samples);
    // At stabilization 0 and this speed a guide point is the mean of three
    // places, so guide 30 lies on sample 29.
    let wider: Vec<usize> = (20..40)
        .filter(|&i| 2.0 * stroke.kept()[i].r > width(brush) * 1.001)
        .collect();
    assert_eq!(wider, [30, 31, 32]);
    near(
        2.0 * stroke.kept()[31].r / width(brush),
        1.0 + 0.7 * 0.55 / 3.0,
        1e-3,
    );
}

// MARK: The curve (section 7)

/// Samples a second apart, which version 4 does not smooth: the guide points
/// are the places themselves.
fn held(kind: u32, places: &[(f32, f32)]) -> InkStroke {
    let samples: Vec<InkSample> = places
        .iter()
        .enumerate()
        .map(|(i, &(x, y))| at(x, y, i as f64, ORDINARY_FORCE))
        .collect();
    draw(pen(kind, 4), &samples)
}

#[test]
fn a_turn_of_more_than_90_degrees_stays_sharp() {
    let line = drawn(&mut held(BALL, &[(50.0, 50.0), (60.0, 50.0), (59.0, 60.0)]));
    assert!(line.iter().any(|d| (d.x, d.y) == (60.0, 50.0)));
}

#[test]
fn a_turn_straight_back_reaches_its_end() {
    let line = drawn(&mut held(BALL, &[(50.0, 50.0), (70.0, 50.0), (55.0, 50.0)]));
    assert!(line.iter().any(|d| (d.x, d.y) == (70.0, 50.0)));
}

#[test]
fn a_turn_of_exactly_90_degrees_is_rounded() {
    let mut square = held(BALL, &[(50.0, 50.0), (60.0, 50.0), (60.0, 60.0)]);
    let line = drawn(&mut square);
    // The quadratic is nearest its control halfway along, at (57.5, 52.5).
    near(off_line(60.0, 50.0, &line), 2.5 * 2f32.sqrt(), 0.05);
    assert_eq!(square.kept().len(), 3);
}

#[test]
fn version_1_goes_through_every_guide_point() {
    let stroke = draw(
        pen(BALL, 1),
        &through(
            &[
                (50.0, 50.0),
                (55.0, 51.0),
                (58.0, 56.0),
                (54.0, 60.0),
                (49.0, 57.0),
            ],
            0.3,
        ),
    );
    let mut line = Vec::new();
    stroke_curve(InkPenKind::Ball, 1, stroke.kept(), &mut line);
    for knot in stroke.kept() {
        assert!(line.contains(knot), "{knot:?}");
    }
}

#[test]
fn a_curve_is_given_out_by_the_pens_spacing() {
    let knots = |xs: &[f32]| {
        xs.iter()
            .map(|&x| InkKnot { x, y: 0.0, r: 1.0 })
            .collect::<Vec<_>>()
    };
    let count = |kind, version, xs: &[f32]| {
        let mut out = Vec::new();
        stroke_curve(kind, version, &knots(xs), &mut out);
        out.len()
    };
    // No finished line is without a guide point.
    assert!(std::panic::catch_unwind(|| count(InkPenKind::Ball, 4, &[])).is_err());
    assert_eq!(count(InkPenKind::Ball, 4, &[0.0]), 1);
    // The first disc, then the length over the spacing, rounded up.
    for version in 1..=4 {
        assert_eq!(count(InkPenKind::Ball, version, &[0.0, 1.6]), 1 + 3);
        assert_eq!(count(InkPenKind::Fountain, version, &[0.0, 1.6]), 1 + 3);
        assert_eq!(count(InkPenKind::Brush, version, &[0.0, 1.9]), 1 + 4);
        assert_eq!(count(InkPenKind::Highlighter, version, &[0.0, 1.6]), 1 + 2);
        assert_eq!(
            count(InkPenKind::Highlighter, version, &[0.0, 400.0]),
            1 + 48
        );
        assert_eq!(count(InkPenKind::Highlighter, version, &[0.0, 0.0]), 1 + 1);
    }
    // Version 1 has a piece between every two points, and the others one for
    // every point inside: 0 to 1.5 and 1.5 to 3, or all of it led by the middle.
    assert_eq!(
        count(InkPenKind::Highlighter, 1, &[0.0, 1.5, 3.0]),
        1 + 2 + 2
    );
    assert_eq!(count(InkPenKind::Highlighter, 2, &[0.0, 1.5, 3.0]), 1 + 3);
    // Straight back is a corner: 1.5 there and 0.75 back, each on its own.
    assert_eq!(
        count(InkPenKind::Highlighter, 4, &[0.0, 1.5, 0.75]),
        1 + 2 + 1
    );
}

#[test]
fn the_width_follows_the_curve() {
    let knots = [(0.0, 1.0), (4.0, 3.0), (8.0, 1.0)].map(|(x, r)| InkKnot { x, y: 0.0, r });
    let mut line = Vec::new();
    stroke_curve(InkPenKind::Highlighter, 4, &knots, &mut line);
    // Halfway: a quarter of each end and half of the middle.
    near(line[4].x, 4.0, 1e-5);
    near(line[4].r, 2.0, 1e-5);
}

#[test]
fn the_triangles_cover_everywhere_nearer_than_the_half_width() {
    let mut stroke = held(
        HIGHLIGHTER,
        &[(50.0, 50.0), (80.0, 55.0), (60.0, 75.0), (90.0, 90.0)],
    );
    let line = drawn(&mut stroke);
    let mesh = stroke.stable().to_vec();
    let inside = |x: f32, y: f32| {
        mesh.as_chunks::<3>().0.iter().any(|t| {
            let side =
                |a: InkVertex, b: InkVertex| (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
            let s = [side(t[0], t[1]), side(t[1], t[2]), side(t[2], t[0])];
            s.iter().all(|&s| s >= -1e-3) || s.iter().all(|&s| s <= 1e-3)
        })
    };
    let r = line[0].r;
    let mut tried = 0;
    for i in 0..120 {
        for j in 0..120 {
            let (x, y) = (35.0 + 0.6 * i as f32, 35.0 + 0.6 * j as f32);
            // A disc of 32 sides is a two-hundredth short of its circle.
            if off_line(x, y, &line) < r * 0.99 {
                assert!(inside(x, y), "nothing covers ({x}, {y})");
                tried += 1;
            }
        }
    }
    assert!(tried > 1000);
}

// MARK: Smoothing (section 4)

#[test]
fn version_4_averages_a_slow_pen_for_longer() {
    // Three samples' worth of time at stabilization 0, and up to twice that as
    // the pen moves less than 0.2 of a point a sample.
    for (step, samples) in [(1.0, 3.0), (0.15, 4.0), (0.11, 5.0)] {
        let mut stroke = begin(pen(BRUSH, 4));
        stroke.add(&line(150, step, 0.3));
        // The mean of so many is half of all but one of them behind the nib.
        let behind = 50.0 + 149.0 * step - stroke.newest_knot().unwrap().0;
        near(behind / step, (samples - 1.0) / 2.0, 0.02);
    }
}

#[test]
fn held_shapes_are_not_smoothed_by_version_4() {
    let places = [
        (50.0, 50.0),
        (60.0, 50.0),
        (60.0, 60.0),
        (50.0, 60.0),
        (50.0, 50.0),
    ];
    for stabilization in [0, 500, 1000] {
        let samples: Vec<InkSample> = places
            .iter()
            .enumerate()
            .map(|(i, &(x, y))| at(x, y, i as f64, 0.3))
            .collect();
        let stroke = draw(
            InkBrush {
                stabilization,
                ..pen(BALL, 4)
            },
            &samples,
        );
        assert_eq!(
            stroke.kept().iter().map(|k| (k.x, k.y)).collect::<Vec<_>>(),
            places
        );
    }
}

/// How far the middle of a line strays from the middle of its own height.
fn swing(line: &[InkKnot], from: f32, to: f32) -> f32 {
    let ys: Vec<f32> = line
        .iter()
        .filter(|k| k.x > from && k.x < to)
        .map(|k| k.y)
        .collect();
    (ys.iter().copied().fold(f32::MIN, f32::max) - ys.iter().copied().fold(f32::MAX, f32::min))
        / 2.0
}

#[test]
fn full_stabilization_calms_a_10_hertz_tremor() {
    let samples: Vec<InkSample> = (0..960)
        .map(|i| {
            at(
                50.0 + 0.1 * i as f32,
                50.0 + 0.3 * (TAU * 10.0 * i as f32 / 240.0).sin(),
                f64::from(i) * TICK,
                0.3,
            )
        })
        .collect();
    let left = |stabilization| {
        swing(
            draw(
                InkBrush {
                    stabilization,
                    ..pen(BALL, 4)
                },
                &samples,
            )
            .kept(),
            80.0,
            120.0,
        ) / 0.3
    };
    assert!(left(1000) < 0.25, "{} is left", left(1000));
    assert!(left(0) > 0.8);
}

#[test]
fn full_stabilization_keeps_a_small_loops_size_but_in_version_2() {
    // 2.4 points in radius at 50 points a second.
    let turn = 50.0 / 2.4 / 240.0;
    let samples: Vec<InkSample> = (0..240)
        .map(|i| {
            at(
                50.0 + 2.4 * (turn * i as f32).cos(),
                50.0 + 2.4 * (turn * i as f32).sin(),
                f64::from(i) * TICK,
                0.3,
            )
        })
        .collect();
    let kept = |version| {
        let stroke = draw(
            InkBrush {
                stabilization: 1000,
                ..pen(BALL, version)
            },
            &samples,
        );
        let knots = &stroke.kept()[stroke.kept().len() / 2..stroke.kept().len() - 10];
        knots
            .iter()
            .map(|k| (k.x - 50.0).hypot(k.y - 50.0))
            .sum::<f32>()
            / knots.len() as f32
            / 2.4
    };
    assert!(
        kept(3) > 0.85 && kept(4) > 0.85,
        "{} and {}",
        kept(3),
        kept(4)
    );
    // The filter alone, by its own arithmetic: a cutoff of 1.9 hertz against a
    // loop drawn 3.3 times a second leaves half.
    let (cutoff, loops) = (1.0 + 0.018 * 50.0, 50.0 / 2.4 / TAU);
    near(kept(2), 1.0 / (1.0 + (loops / cutoff).powi(2)).sqrt(), 0.02);
}

#[test]
fn version_4s_guide_points_are_never_closer_than_a_tenth() {
    let samples: Vec<InkSample> = (0..200)
        .map(|i| at(50.0 + 0.03 * i as f32, 50.0, f64::from(i) * TICK, 0.3))
        .collect();
    let mut stroke = begin(pen(BALL, 4));
    stroke.add(&samples);
    let knots = stroke.live_points();
    let end = knots.len() - 1;
    assert!(
        knots[..end]
            .windows(2)
            .all(|w| (w[1].1 - w[0].1).hypot(w[1].2 - w[0].2) >= 0.0999)
    );
}

#[test]
fn versions_1_to_3_leave_out_samples_too_close_to_the_last_in_use() {
    // The last sample is 0.15 on from the one before.
    let mut samples = line(20, 1.0, 0.3);
    samples.push(at(69.15, 50.0, 20.0 * TICK, 0.3));
    let end = |version| {
        let line = drawn(&mut draw(pen(BALL, version), &samples));
        line[line.len() - 1].x
    };
    // Version 1 forgets it, and the rest draw on to it.
    assert_eq!(end(1), 69.0);
    for version in 2..=4 {
        near(end(version), 69.15, 1e-3);
    }
    // It is kept all the same.
    assert_eq!(draw(pen(BALL, 1), &samples).points().len(), 21);
}

#[test]
fn no_time_between_samples_is_no_speed() {
    for version in 1..=4 {
        for kind in EVERY_PEN {
            let timed = line(40, 1.0, 0.3);
            let still: Vec<InkSample> = timed.iter().map(|&s| InkSample { t: 0.0, ..s }).collect();
            let line = drawn(&mut draw(pen(kind, version), &still));
            assert!(
                line.iter()
                    .all(|d| d.x.is_finite() && d.y == 50.0 && d.r > 0.0)
            );
            near(line[line.len() - 1].x, 89.0, 1e-3);
        }
    }
}
