//! The names, types and misuses that callers count on (behavior.md, sections 1,
//! 8 and 9).

mod common;
use common::*;
use std::mem::{offset_of, size_of};
use std::panic::catch_unwind;
use tubercore::*;

/// Whether a panic, which ends the app, stops this.
fn stops(work: impl FnOnce() + std::panic::UnwindSafe) -> bool {
    catch_unwind(work).is_err()
}

#[test]
fn structs_are_laid_out_as_in_c() {
    assert_eq!(
        (
            size_of::<InkSample>(),
            offset_of!(InkSample, t),
            offset_of!(InkSample, force),
            offset_of!(InkSample, roll)
        ),
        (32, 8, 16, 28)
    );
    assert_eq!(
        (
            size_of::<InkVertex>(),
            size_of::<InkKnot>(),
            size_of::<InkSweep>()
        ),
        (8, 12, 20)
    );
    assert_eq!(
        (
            size_of::<InkPenSettings>(),
            offset_of!(InkPenSettings, width_mm),
            offset_of!(InkPenSettings, stabilization)
        ),
        (24, 4, 20)
    );
    assert_eq!(
        (
            size_of::<InkPoint>(),
            offset_of!(InkPoint, force),
            offset_of!(InkPoint, roll)
        ),
        (20, 12, 18)
    );
    assert_eq!(
        (
            size_of::<InkBrush>(),
            offset_of!(InkBrush, width_um),
            offset_of!(InkBrush, stabilization)
        ),
        (24, 12, 22)
    );
}

#[test]
fn the_pens_as_they_come() {
    let of = |kind| {
        let s = ink_pen_defaults(kind);
        assert_eq!(s.kind, kind);
        [
            s.width_mm,
            s.tip_sharpness,
            s.pressure_sensitivity,
            s.tip_flatness,
            s.stabilization,
        ]
    };
    assert_eq!(of(FOUNTAIN), [0.45, 0.5, 0.5, 0.33, 0.0]);
    assert_eq!(of(BALL), [0.35, 0.0, 0.5, 0.0, 0.1]);
    assert_eq!(of(BRUSH), [1.0, 0.0, 0.5, 0.0, 0.0]);
    assert_eq!(of(HIGHLIGHTER), [5.0, 0.0, 0.5, 0.0, 0.3]);
    let presets = |kind| [0, 1, 2].map(|i| ink_pen_width_preset(kind, i));
    assert_eq!(
        [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER].map(presets),
        [
            [0.3, 0.45, 0.75],
            [0.2, 0.35, 0.6],
            [0.6, 1.0, 1.5],
            [3.0, 5.0, 8.0]
        ]
    );
    assert_eq!(
        [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER].map(|kind| ink_pen_settings(kind)),
        [15, 8, 10, 8]
    );
    assert_eq!(ink_points_per_mm(), 72.0 / 25.4);
}

#[test]
fn a_styles_width_and_tapers_are_in_points() {
    let w = 0.45 * 72.0 / 25.4;
    let style = InkPenSettings::defaults(InkPenKind::Fountain).style();
    near(style.width, w, 1e-6);
    near(style.taper_start, 1.2 * w, 1e-6);
    near(style.taper_end, 3.0 * w, 1e-6);
    let style = InkPenSettings::defaults(InkPenKind::Ball).style_for(2);
    assert_eq!((style.taper_start, style.taper_end), (0.0, 0.0));
}

#[test]
fn a_pen_ignores_a_setting_it_does_not_read() {
    let samples = line(50, 1.0, 0.7);
    for version in 1..=4 {
        for kind in [BALL, BRUSH, HIGHLIGHTER] {
            let plain = pen(kind, version);
            let mut odd = InkBrush {
                tip_sharpness: 1000,
                tip_flatness: 1000,
                ..plain
            };
            if kind != BRUSH {
                odd.pressure_sensitivity = 1000;
            }
            assert_eq!(draw(plain, &samples).stable(), draw(odd, &samples).stable());
        }
    }
}

#[test]
fn a_brush_there_is_none_of_stops_the_program() {
    let good = pen(FOUNTAIN, 4);
    for bad in [
        InkBrush { kind: 4, ..good },
        InkBrush { version: 0, ..good },
        InkBrush { version: 5, ..good },
        InkBrush {
            width_um: 0,
            ..good
        },
        InkBrush {
            tip_sharpness: 1001,
            ..good
        },
        InkBrush {
            pressure_sensitivity: 1001,
            ..good
        },
        InkBrush {
            tip_flatness: 1001,
            ..good
        },
        InkBrush {
            stabilization: 1001,
            ..good
        },
    ] {
        assert!(stops(move || drop(begin(bad))), "{bad:?}");
    }
    for bad in [-0.1, f32::NAN] {
        let settings = InkPenSettings {
            stabilization: bad,
            ..InkPenSettings::defaults(InkPenKind::Ball)
        };
        assert!(stops(move || _ = settings.style()));
    }
}

#[test]
fn a_setting_out_of_range_stops_the_program_on_every_pen() {
    // Whether or not the pen reads it.
    for kind in [FOUNTAIN, BALL, BRUSH, HIGHLIGHTER] {
        for version in 1..=4 {
            let good = pen(kind, version);
            for change in [
                |b: &mut InkBrush| b.tip_sharpness = 1001,
                |b: &mut InkBrush| b.pressure_sensitivity = 1001,
                |b: &mut InkBrush| b.tip_flatness = 1001,
                |b: &mut InkBrush| b.stabilization = 1001,
            ] {
                let mut bad = good;
                change(&mut bad);
                assert!(stops(move || drop(begin(bad))), "{bad:?}");
            }
        }
        for value in [-0.1, 1.1, f32::NAN] {
            for change in [
                |s: &mut InkPenSettings, v| s.tip_sharpness = v,
                |s: &mut InkPenSettings, v| s.pressure_sensitivity = v,
                |s: &mut InkPenSettings, v| s.tip_flatness = v,
                |s: &mut InkPenSettings, v| s.stabilization = v,
            ] {
                let mut bad = InkPenSettings::defaults(InkPenKind::from_raw(kind));
                change(&mut bad, value);
                assert!(stops(move || _ = bad.style()), "{bad:?}");
            }
        }
    }
}

#[test]
fn misusing_a_stroke_stops_the_program() {
    let sample = at(50.0, 50.0, 0.0, 0.3);
    let done = || draw(pen(BALL, 4), &[at(50.0, 50.0, 0.0, 0.3)]);
    assert!(stops(|| done().add(&[sample])));
    assert!(stops(|| done().predict(&[sample])));
    assert!(stops(|| done().predict(&[])));
    assert!(stops(|| done().update_force(0, 0.3)));
    let live = |version| {
        let mut stroke = begin(pen(BALL, version));
        stroke.add(&[at(50.0, 50.0, 0.0, 0.3)]);
        stroke
    };
    assert!(stops(|| live(4).update_force(1, 0.3)));
    for bad in [f32::NAN, f32::INFINITY] {
        assert!(stops(|| live(4).add(&[InkSample { x: bad, ..sample }])));
        assert!(stops(|| live(4).add(&[InkSample { y: bad, ..sample }])));
    }
    assert!(stops(|| live(1).add_expecting(&[sample], &[true])));
}

#[test]
fn the_c_functions_draw_what_the_rust_ones_do() {
    let samples = line(40, 1.0, 0.3);
    let brush = pen(FOUNTAIN, 4);
    let mut right = begin(brush);
    unsafe {
        let stroke = ink_stroke_begin_brush(brush);
        let mut count = 9;
        ink_stroke_tail(stroke, &mut count);
        assert_eq!(count, 0);
        // Nothing, from nowhere, is fine.
        ink_stroke_add_expecting(stroke, std::ptr::null(), std::ptr::null(), 0);
        ink_stroke_predict(stroke, std::ptr::null(), 0);
        let expecting = [true; 40];
        ink_stroke_add_expecting(stroke, samples.as_ptr(), expecting.as_ptr(), 40);
        ink_stroke_update_force(stroke, 39, 0.5);
        right.add_expecting(&samples, &expecting);
        right.update_force(39, 0.5);
        let tail = ink_stroke_tail(stroke, &mut count);
        assert_eq!(std::slice::from_raw_parts(tail, count), right.tail());
        let points = ink_stroke_points(stroke, &mut count);
        assert_eq!(std::slice::from_raw_parts(points, count), right.points());
        ink_stroke_finish(stroke);
        right.finish();
        let stable = ink_stroke_stable(stroke, &mut count);
        let stable = std::slice::from_raw_parts(stable, count);
        assert_eq!(stable, right.stable());

        // The finished guide points make the same triangles and points again.
        let mut knots = 0;
        let guide = ink_stroke_knots(stroke, &mut knots);
        let mesh = ink_mesh(brush.kind, 4, guide, knots, &mut count);
        assert_eq!(std::slice::from_raw_parts(mesh, count), stable);
        ink_vertices_free(mesh, count);
        let curve = ink_curve(brush.kind, 4, guide, knots, &mut count);
        same_line(
            std::slice::from_raw_parts(curve, count),
            &again(brush, &right),
            0.0,
        );
        ink_knots_free(curve, count);
        ink_stroke_free(stroke);

        // A stroke let go of before it finished is one the app cancelled.
        let stroke = ink_stroke_begin(ink_pen_defaults(BALL));
        ink_stroke_add(stroke, samples.as_ptr(), 40);
        ink_stroke_free(stroke);
    }
}

#[test]
fn the_measuring_programs_see_the_live_line() {
    let mut stroke = begin(pen(BALL, 4));
    assert_eq!(stroke.newest_knot(), None);
    stroke.add(&line(30, 1.0, 0.3));
    let plain = drawn(&mut stroke);
    stroke.predict(&[at(85.0, 50.0, 1.0, 0.3)]);
    let points = stroke.live_points();
    assert!(points.iter().enumerate().all(|(i, p)| p.0 == i));
    assert_eq!(points.iter().filter(|p| p.3).count(), 1);
    assert_eq!(
        points[points.len() - 1],
        (points.len() - 1, 85.0, 50.0, true)
    );
    let places: Vec<(f32, f32)> = plain.iter().map(|d| (d.x, d.y)).collect();
    assert_eq!(stroke.drawn_curve(), places);
    // At 10% it averages 7 samples, so the newest guide point is 3 behind.
    near(stroke.newest_knot().unwrap().0, 76.0, 1e-3);
}
