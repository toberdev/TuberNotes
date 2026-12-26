//! A stroke while it is drawn: samples, predictions, late forces, settling and
//! the finish (behavior.md, sections 2, 5 and 8).

mod common;
use common::*;
use tubercore::*;

/// A wandering stroke of uneven speed and force.
fn wander(seed: u64, count: usize) -> Vec<InkSample> {
    let mut dice = Dice(seed);
    let (mut x, mut y, mut t, mut way) = (200.0, 200.0, 0.0, 0.0f32);
    (0..count)
        .map(|_| {
            way += (dice.share() - 0.5) * if dice.share() < 0.05 { 6.0 } else { 0.8 };
            let step = dice.share().powi(3) * 5.0;
            x += step * way.cos();
            y += step * way.sin();
            t += if dice.share() < 0.05 {
                0.0
            } else {
                TICK * f64::from(0.5 + dice.share())
            };
            at(x, y, t, dice.share())
        })
        .collect()
}

/// A pen of any kind and version with settings by chance.
fn any_pen(dice: &mut Dice, version: u32) -> InkBrush {
    let mut some = || [0, 100, 300, 500, 1000][dice.below(5)];
    let brush = InkBrush {
        tip_sharpness: some(),
        pressure_sensitivity: some(),
        tip_flatness: some(),
        stabilization: some(),
        ..pen(0, version)
    };
    let kind = dice.below(4) as u32;
    InkBrush {
        kind,
        width_um: pen(kind, version).width_um,
        line: dice.below(3) as u32,
        ..brush
    }
}

// MARK: Begin and finish

#[test]
fn a_stroke_with_no_samples_draws_and_keeps_nothing() {
    let mut stroke = begin(pen(FOUNTAIN, 4));
    assert!(stroke.stable().is_empty() && stroke.tail().is_empty());
    stroke.predict(&[at(50.0, 50.0, 0.0, 0.3)]);
    assert!(
        stroke.tail().is_empty(),
        "a prediction before the first sample does nothing"
    );
    stroke.finish();
    assert!(
        stroke.stable().is_empty()
            && stroke.tail().is_empty()
            && stroke.points().is_empty()
            && stroke.kept().is_empty()
    );
}

#[test]
fn finishing_twice_is_harmless() {
    let mut stroke = draw(pen(BRUSH, 4), &line(30, 1.0, 0.3));
    let once = stroke.stable().to_vec();
    stroke.finish();
    assert_eq!(stroke.stable(), once);
}

#[test]
fn nothing_moves_when_the_pen_lifts() {
    for seed in 0..40 {
        let mut dice = Dice(seed);
        let brush = any_pen(&mut dice, 1 + seed as u32 % 4);
        let mut stroke = begin(brush);
        stroke.add(&wander(seed, 100));
        let live = drawn(&mut stroke);
        stroke.finish();
        let done = drawn(&mut stroke);
        assert!(stroke.tail().is_empty(), "all of it is settled");
        let places = |line: &[InkKnot]| line.iter().map(|d| (d.x, d.y)).collect::<Vec<_>>();
        assert_eq!(places(&live), places(&done));
        assert!(
            live.iter().zip(&done).all(|(a, b)| b.r <= a.r),
            "the end taper only thins"
        );
    }
}

// MARK: Settled ink

#[test]
fn settled_ink_never_moves_and_the_stroke_drawn_again_is_the_stroke_drawn() {
    for seed in 0..240u64 {
        let version = 1 + seed as u32 % 4;
        let mut dice = Dice(seed * 77 + 5);
        let brush = any_pen(&mut dice, version);
        let samples = wander(seed + 1000, 40 + dice.below(300));
        let mut stroke = begin(brush);
        let mut settled: Vec<InkVertex> = Vec::new();
        let mut waiting: Vec<usize> = Vec::new();
        let mut given = 0;
        while given < samples.len() {
            // Some final forces, in any order, many of them very late.
            for _ in 0..dice.below(6) {
                if !waiting.is_empty() {
                    let number = waiting.swap_remove(dice.below(waiting.len()));
                    stroke.update_force(number, dice.share());
                }
            }
            let next = (given + dice.below(9)).min(samples.len());
            let expecting: Vec<bool> = (given..next)
                .map(|_| version > 1 && dice.share() < 0.4)
                .collect();
            waiting.extend((given..next).filter(|&i| expecting[i - given]));
            stroke.add_expecting(&samples[given..next], &expecting);
            given = next;
            if dice.share() < 0.7 && given > 0 {
                let nib = samples[given - 1];
                stroke.predict(&[InkSample {
                    x: nib.x + 4.0 * dice.share(),
                    y: nib.y - 3.0 * dice.share(),
                    ..nib
                }]);
            } else {
                stroke.predict(&[]);
            }
            let now = stroke.stable();
            assert_eq!(
                settled,
                now[..settled.len()],
                "seed {seed}: settled ink moved"
            );
            settled = now.to_vec();
        }
        stroke.finish();
        assert_eq!(
            settled,
            stroke.stable()[..settled.len()],
            "seed {seed}: settled ink moved at the end"
        );
        // The half-width read back from a triangle is a little rounded.
        same_line(&drawn(&mut stroke), &again(brush, &stroke), 1e-4);
    }
}

#[test]
fn nothing_of_a_tap_settles_before_the_pen_lifts() {
    // Its tapers go when it does, so not even its first disc is sure.
    for version in 2..=4 {
        for kind in [FOUNTAIN, BRUSH] {
            let brush = pen(kind, version);
            let samples = line(5, 0.21, 0.3);
            let mut stroke = begin(brush);
            for &sample in &samples {
                stroke.add(&[sample]);
                assert!(stroke.stable().is_empty());
            }
            stroke.finish();
            assert_eq!(stroke.stable(), draw(brush, &samples).stable());
        }
    }
}

#[test]
fn the_lists_together_are_the_whole_line() {
    for version in 1..=4 {
        let brush = pen(BALL, version);
        let mut stroke = begin(brush);
        for pair in line(60, 1.0, 0.3).chunks(2) {
            stroke.add(pair);
            let mut mesh = stroke.stable().to_vec();
            mesh.extend_from_slice(stroke.tail());
            // One disc, then a join of two triangles and a disc for each after.
            let discs = discs(&mesh);
            let sides = 10;
            assert_eq!(
                mesh.len(),
                3 * (discs.len() * sides + 2 * (discs.len() - 1))
            );
        }
    }
}

#[test]
fn the_moving_list_stays_short_however_long_the_stroke() {
    for version in 1..=4 {
        for kind in [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER] {
            let samples = circling(6000);
            let mut stroke = begin(pen(kind, version));
            let mut longest = [0, 0];
            for (i, pair) in samples.chunks(2).enumerate() {
                stroke.add(pair);
                let half = usize::from(i >= 1500);
                longest[half] = longest[half].max(stroke.tail().len());
            }
            assert!(longest[1] <= longest[0] * 11 / 10, "{longest:?}");
        }
    }
}

// MARK: The live end (section 5)

#[test]
fn the_live_line_ends_on_the_newest_sample() {
    for seed in 0..60 {
        // A dashed line's may be in a gap.
        let brush = InkBrush { line: 0, ..any_pen(&mut Dice(seed), 2 + seed as u32 % 3) };
        let mut stroke = begin(brush);
        for &sample in &wander(seed, 120) {
            stroke.add(&[sample]);
            let line = drawn(&mut stroke);
            let end = line[line.len() - 1];
            // A 1024th of a point is the kept samples' own rounding.
            assert!((end.x - sample.x).hypot(end.y - sample.y) < 1e-3);
        }
    }
}

#[test]
fn version_4_steps_down_to_the_nib_three_samples_at_a_time() {
    // At 40% it averages 3 + round(13 × √0.4) = 11, and a pen this fast has the
    // least stretch of time: 11 samples, then 8, 5, 2 and 1.
    let mut stroke = begin(InkBrush {
        stabilization: 400,
        ..pen(BALL, 4)
    });
    stroke.add(&line(60, 2.0, 0.3));
    let points = stroke.live_points();
    let ends: Vec<f32> = points[points.len() - 5..]
        .iter()
        .map(|p| p.1 - 50.0)
        .collect();
    // The mean of the newest k is (k − 1) / 2 samples behind the nib.
    for (end, k) in ends.iter().zip([11.0, 8.0, 5.0, 2.0, 1.0]) {
        near(*end, 2.0 * (59.0 - (k - 1.0) / 2.0), 1e-3);
    }
}

#[test]
fn version_3_steps_down_to_the_nib_a_sample_at_a_time() {
    // 7 samples at 10%, then 6 of them and so on.
    let mut stroke = begin(pen(BALL, 3));
    stroke.add(&line(60, 2.0, 0.3));
    let points = stroke.live_points();
    for (point, k) in points[points.len() - 7..]
        .iter()
        .zip([7.0, 6.0, 5.0, 4.0, 3.0, 2.0, 1.0])
    {
        near(point.1 - 50.0, 2.0 * (59.0 - (k - 1.0) / 2.0), 1e-3);
    }
}

// MARK: Predictions

fn predicted(stroke: &mut InkStroke, x: f32, y: f32) {
    stroke.predict(&[
        at(x, y, 1.0, 0.9),
        at(x + 20.0, y, 1.1, 0.9),
        at(x + 40.0, y, 1.2, 0.9),
    ]);
}

#[test]
fn only_the_first_prediction_is_drawn_and_an_empty_list_clears_it() {
    for version in 1..=4 {
        let mut stroke = begin(pen(BALL, version));
        stroke.add(&line(30, 1.0, 0.3));
        let plain = drawn(&mut stroke);
        predicted(&mut stroke, 82.0, 51.0);
        let line = drawn(&mut stroke);
        assert_eq!(
            (line[line.len() - 1].x, line[line.len() - 1].y),
            (82.0, 51.0)
        );
        assert!(line.iter().all(|d| d.x <= 82.0));
        predicted(&mut stroke, 81.0, 50.0);
        let line = drawn(&mut stroke);
        assert_eq!(line[line.len() - 1].x, 81.0, "the new ones replace the old");
        stroke.predict(&[]);
        assert_eq!(drawn(&mut stroke), plain);
    }
}

#[test]
fn a_prediction_that_is_no_place_or_too_close_is_not_drawn() {
    let mut stroke = begin(pen(BALL, 4));
    stroke.add(&line(30, 1.0, 0.3));
    let plain = drawn(&mut stroke);
    for x in [f32::NAN, f32::INFINITY, 79.1] {
        predicted(&mut stroke, x, 50.0);
        assert_eq!(drawn(&mut stroke), plain, "a prediction at {x}");
    }
    predicted(&mut stroke, 79.21, 50.0);
    assert_ne!(drawn(&mut stroke), plain);
}

#[test]
fn a_prediction_leaves_no_trace() {
    let samples = wander(9, 200);
    for version in 1..=4 {
        let brush = pen(BRUSH, version);
        let mut stroke = begin(brush);
        for pair in samples.chunks(2) {
            stroke.add(pair);
            predicted(&mut stroke, pair[0].x + 3.0, pair[0].y);
            stroke.stable();
        }
        stroke.finish();
        assert_eq!(stroke.points().len(), samples.len());
        same_line(&drawn(&mut stroke), &drawn(&mut draw(brush, &samples)), 0.0);
    }
}

#[test]
fn a_prediction_keeps_its_width_when_a_final_force_comes() {
    let mut stroke = begin(pen(BRUSH, 4));
    stroke.add_expecting(&line(30, 1.0, 0.1), &[true; 30]);
    predicted(&mut stroke, 81.0, 50.0);
    let before = drawn(&mut stroke);
    stroke.update_force(29, 0.6);
    let after = drawn(&mut stroke);
    assert_eq!(before[before.len() - 1], after[after.len() - 1]);
    assert_ne!(
        before[before.len() - 3],
        after[after.len() - 3],
        "the line before it is wider"
    );
    predicted(&mut stroke, 81.0, 50.0);
    let new = drawn(&mut stroke);
    assert!(
        new[new.len() - 1].r > after[after.len() - 1].r,
        "and so is the next prediction"
    );
}

// MARK: Late and missing forces

#[test]
fn a_late_force_gives_the_line_it_would_have_had() {
    let samples = wander(3, 150);
    for version in 2..=4 {
        for kind in [FOUNTAIN, BRUSH] {
            let brush = pen(kind, version);
            let mut late = begin(brush);
            let mut prompt = begin(brush);
            for i in 0..samples.len() {
                late.add_expecting(
                    &[InkSample {
                        force: 0.05,
                        ..samples[i]
                    }],
                    &[true],
                );
                late.stable();
                if i >= 9 {
                    late.update_force(i - 9, samples[i - 9].force);
                }
                prompt.add_expecting(
                    &[InkSample {
                        force: if i < 9 { samples[i].force } else { 0.05 },
                        ..samples[i]
                    }],
                    &[true],
                );
                if i >= 9 {
                    prompt.update_force(i - 9, samples[i - 9].force);
                }
            }
            for (i, sample) in samples.iter().enumerate().skip(samples.len() - 9) {
                late.update_force(i, sample.force);
            }
            let line = drawn(&mut late);
            let mut whole = begin(brush);
            whole.add(&samples);
            same_line(&line, &drawn(&mut whole), 0.0);
            late.finish();
            whole.finish();
            assert_eq!(late.points(), whole.points());
            assert_eq!(late.stable(), whole.stable());
        }
    }
}

#[test]
fn ink_whose_width_waits_for_a_force_does_not_settle() {
    for version in 2..=4 {
        let mut stroke = begin(pen(BRUSH, version));
        let mut expecting = [false; 60];
        expecting[20] = true;
        stroke.add_expecting(&line(60, 1.0, 0.3), &expecting);
        let settled = discs(stroke.stable());
        assert!(settled[settled.len() - 1].x < 70.0);
        stroke.update_force(20, 0.3);
        let settled = discs(stroke.stable());
        assert!(settled[settled.len() - 1].x > 80.0);
    }
}

/// Whether the final force of one sample still counts when so many have come
/// after it.
fn counts_after(version: u32, later: usize) -> bool {
    let mut stroke = begin(pen(BRUSH, version));
    let samples = line(20 + later + 1, 1.0, 0.1);
    let mut expecting = vec![false; samples.len()];
    expecting[20] = true;
    stroke.add_expecting(&samples, &expecting);
    let before = stroke.points()[20].force;
    stroke.stable();
    stroke.update_force(20, 0.6);
    let counted = stroke.points()[20].force != before;
    stroke.finish();
    let wide = stroke
        .kept()
        .iter()
        .any(|k| k.r > stroke.kept()[10].r * 1.05);
    assert_eq!(counted, wide, "the kept force and the line agree");
    counted
}

#[test]
fn an_estimate_is_waited_for_over_64_samples_and_no_more() {
    for version in 2..=4 {
        assert!(counts_after(version, 63));
        assert!(!counts_after(version, 64));
    }
}

#[test]
fn a_force_that_never_comes_stops_nothing_from_settling() {
    let samples = line(300, 1.0, 0.3);
    let mut stroke = begin(pen(BRUSH, 4));
    stroke.add_expecting(&samples, &[true; 300]);
    let settled = discs(stroke.stable());
    assert!(settled[settled.len() - 1].x > 50.0 + 300.0 - 64.0 - 10.0);
    stroke.finish();
    assert_eq!(stroke.stable(), draw(pen(BRUSH, 4), &samples).stable());
}

#[test]
fn a_force_changes_its_own_sample_and_the_next_two() {
    let mut stroke = begin(pen(BRUSH, 4));
    stroke.add_expecting(&line(40, 2.0, 0.24), &[true; 40]);
    stroke.stable();
    stroke.update_force(20, 0.6);
    stroke.finish();
    let knots = stroke.kept();
    let wide: Vec<usize> = (5..35)
        .filter(|&i| knots[i].r > knots[10].r * 1.01)
        .collect();
    assert_eq!(wide, [20, 21, 22]);
}

#[test]
fn a_force_that_was_final_already_is_ignored() {
    let mut stroke = begin(pen(BRUSH, 4));
    let samples = line(10, 1.0, 0.3);
    stroke.add_expecting(
        &samples,
        &[
            false, true, false, false, false, false, false, false, false, false,
        ],
    );
    stroke.update_force(0, 0.9);
    stroke.update_force(1, 0.5);
    stroke.update_force(1, 0.9);
    let forces: Vec<u16> = stroke.points().iter().take(3).map(|p| p.force).collect();
    assert_eq!(
        forces,
        [0.3, 0.5, 0.3].map(|f: f32| (f * 65535.0).round() as u16)
    );
}

#[test]
fn a_left_out_samples_force_is_kept_for_as_long_and_changes_no_line() {
    for version in 2..=3 {
        for (later, counts) in [(63, true), (64, false)] {
            // The second sample is too close to the first to be in use, and so
            // are all the rest but the last of each four.
            let mut stroke = begin(pen(BRUSH, version));
            let samples = line(2 + later, 0.06, 0.1);
            let mut expecting = vec![false; samples.len()];
            expecting[1] = true;
            stroke.add_expecting(&samples, &expecting);
            let (force, line) = (stroke.points()[1].force, drawn(&mut stroke));
            stroke.update_force(1, 0.6);
            assert_eq!(stroke.points()[1].force != force, counts);
            assert_eq!(drawn(&mut stroke), line);
        }
    }
}

// MARK: What the page keeps

fn kept(sample: InkSample) -> InkPoint {
    draw(pen(BALL, 4), &[at(0.0, 0.0, 0.0, 0.0), sample]).points()[1]
}

#[test]
fn samples_are_rounded_as_they_are_kept() {
    let point = kept(at(1.5, -2.25, 0.01234, 0.5));
    assert_eq!(
        (point.t, point.x, point.y, point.force),
        (123, 1536, -2304, 32768)
    );
    assert_eq!(
        kept(at(0.0, 0.0, -5.0, 0.0)).t,
        0,
        "never before the stroke began"
    );
    for (force, units) in [
        (-0.3, 0),
        (1.8, 65535),
        (f32::NAN, 0),
        (f32::INFINITY, 0),
        (f32::NEG_INFINITY, 0),
    ] {
        assert_eq!(kept(at(0.0, 0.0, 0.0, force)).force, units);
    }
    let quarter = std::f32::consts::FRAC_PI_2;
    for (angle, units) in [
        (quarter, 16384),
        (5.0 * quarter, 16384),
        (-quarter, 49151),
        (f32::NAN, 0),
        (f32::INFINITY, 0),
    ] {
        let point = kept(InkSample {
            altitude: angle,
            azimuth: angle,
            roll: angle,
            ..at(0.0, 0.0, 0.0, 0.3)
        });
        assert!(
            [point.altitude, point.azimuth, point.roll]
                .iter()
                .all(|&a| a.abs_diff(units) <= 1),
            "{angle}: {point:?}"
        );
    }
}

#[test]
fn only_the_rounded_sample_is_used() {
    let samples = wander(4, 80);
    let brush = pen(FOUNTAIN, 4);
    let mut stroke = draw(brush, &samples);
    let rounded: Vec<InkSample> = stroke
        .points()
        .iter()
        .map(|p| {
            at(
                p.x as f32 / 1024.0,
                p.y as f32 / 1024.0,
                f64::from(p.t) / 1e4,
                f32::from(p.force) / 65535.0,
            )
        })
        .collect();
    assert_eq!(stroke.stable(), draw(brush, &rounded).stable());
}

#[test]
fn the_angles_never_change_what_is_drawn() {
    let samples = wander(5, 80);
    let turned: Vec<InkSample> = samples
        .iter()
        .enumerate()
        .map(|(i, &s)| InkSample {
            altitude: i as f32,
            azimuth: 0.3,
            roll: -1.0,
            ..s
        })
        .collect();
    for version in 1..=4 {
        assert_eq!(
            draw(pen(FOUNTAIN, version), &samples).stable(),
            draw(pen(FOUNTAIN, version), &turned).stable()
        );
    }
}
