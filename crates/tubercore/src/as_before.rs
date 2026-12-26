//! What the pens drew before they were written again from their description,
//! and must go on drawing: these tests are older than the engine they check.
//! `tests/` has the ones written from the description.

use super::*;
use crate::average::TOO_CLOSE;
use crate::pen::Smoothing;

const PENS: [InkPenKind; 4] = [InkPenKind::Fountain, InkPenKind::Ball, InkPenKind::Brush, InkPenKind::Highlighter];

fn style(kind: InkPenKind) -> InkPenStyle {
    InkPenSettings::defaults(kind).style()
}

fn with(kind: InkPenKind, change: impl FnOnce(&mut InkPenSettings)) -> InkPenStyle {
    let mut settings = InkPenSettings::defaults(kind);
    change(&mut settings);
    settings.style()
}

fn sample(x: f32, y: f32, force: f32) -> InkSample {
    InkSample { x, y, t: 0.0, force, altitude: 1.0, azimuth: 0.0, roll: 0.0 }
}

/// A wavy line with no timestamps.
fn line(count: usize, force: f32) -> Vec<InkSample> {
    (0..count).map(|i| sample(10.0 + i as f32 * 2.0, 50.0 + (i as f32 * 0.3).sin() * 8.0, force)).collect()
}

/// A straight line along x, 2 points a sample, at a steady speed.
fn timed_line(count: usize, force: f32, points_per_second: f32) -> Vec<InkSample> {
    let step = 2.0;
    (0..count)
        .map(|i| InkSample { t: f64::from(i as f32 * step / points_per_second), ..sample(i as f32 * step, 0.0, force) })
        .collect()
}

fn bounds(vertices: &[InkVertex]) -> (f32, f32, f32, f32) {
    vertices.iter().fold((f32::MAX, f32::MAX, f32::MIN, f32::MIN), |(a, b, c, d), v| {
        (a.min(v.x), b.min(v.y), c.max(v.x), d.max(v.y))
    })
}

/// The half-width halfway along a finished line, clear of its tapers.
fn middle_radius(style: InkPenStyle, samples: &[InkSample]) -> f32 {
    let mut stroke = InkStroke::new(style);
    stroke.add(samples);
    stroke.finish();
    stroke.kept()[stroke.kept().len() / 2].r
}

#[test]
fn every_pen_comes_valid_with_widths_thinnest_first() {
    for kind in PENS {
        let _ = style(kind);
        let widths = kind.width_presets();
        assert!(widths[0] < widths[1] && widths[1] < widths[2], "{kind:?}: {widths:?}");
        assert_eq!(InkPenKind::from_raw(kind as u32), kind);
    }
}

#[test]
fn a_pen_reads_exactly_the_settings_it_names() {
    type Set = fn(&mut InkPenSettings, f32);
    let settings: [(u32, &str, Set); 4] = [
        (INK_SETTING_TIP_SHARPNESS, "tip sharpness", |s, v| s.tip_sharpness = v),
        (INK_SETTING_PRESSURE_SENSITIVITY, "pressure sensitivity", |s, v| s.pressure_sensitivity = v),
        (INK_SETTING_TIP_FLATNESS, "tip flatness", |s, v| s.tip_flatness = v),
        (INK_SETTING_STABILIZATION, "stabilization", |s, v| s.stabilization = v),
    ];
    for kind in PENS {
        for (bit, name, set) in settings {
            // Both ends, so a default at either one still moves.
            let changed = [0.0, 1.0].iter().any(|&v| with(kind, |s| set(s, v)) != style(kind));
            assert_eq!(changed, kind.settings() & bit != 0, "{kind:?} and {name}");
        }
        assert_eq!(ink_pen_settings(kind as u32), kind.settings());
    }
}

#[test]
fn every_vertex_is_finite_and_triangles_are_whole() {
    for kind in PENS {
        let mut stroke = InkStroke::new(style(kind));
        stroke.add(&line(200, 0.3));
        stroke.predict(&[sample(420.0, 50.0, 0.3), sample(424.0, 51.0, 0.3)]);
        let stable = stroke.stable().to_vec();
        let tail = stroke.tail().to_vec();
        for v in stable.iter().chain(tail.iter()) {
            assert!(v.x.is_finite() && v.y.is_finite(), "{kind:?}: {v:?}");
        }
        assert_eq!(stable.len() % 3, 0);
        assert_eq!(tail.len() % 3, 0);
    }
}

#[test]
fn stable_vertices_only_grow() {
    for kind in PENS {
        let samples: Vec<InkSample> = timed_line(200, 0.3, 400.0)
            .into_iter()
            .enumerate()
            .map(|(i, s)| InkSample { y: (i as f32 * 0.3).sin() * 8.0 + if i % 2 == 0 { 0.4 } else { -0.4 }, ..s })
            .collect();
        let mut stroke = InkStroke::new(with(kind, |s| s.stabilization = 0.5));
        let mut before: Vec<InkVertex> = Vec::new();
        for chunk in samples.chunks(3) {
            stroke.add(chunk);
            stroke.predict(&[sample(chunk[0].x + 30.0, 0.0, 0.3)]);
            let _ = stroke.tail();
            let now = stroke.stable();
            assert_eq!(&now[..before.len()], &before[..], "{kind:?}: a settled vertex moved");
            before = now.to_vec();
        }
        stroke.finish();
        assert_eq!(&stroke.stable()[..before.len()], &before[..], "{kind:?}: finishing moved a settled vertex");
    }
}

#[test]
fn predictions_never_reach_the_stable_list() {
    for kind in PENS {
        let mut predicting = InkStroke::new(style(kind));
        let mut plain = InkStroke::new(style(kind));
        for chunk in line(60, 0.3).chunks(3) {
            predicting.add(chunk);
            predicting.predict(&[sample(900.0, 900.0, 1.0), sample(950.0, 950.0, 1.0)]);
            plain.add(chunk);
        }
        assert_eq!(predicting.stable(), plain.stable());
        predicting.finish();
        plain.finish();
        assert_eq!(predicting.stable(), plain.stable(), "{kind:?}: a prediction survived the finish");
    }
}

#[test]
fn the_tail_draws_ahead_of_the_last_real_sample() {
    let mut stroke = InkStroke::new(style(InkPenKind::Fountain));
    stroke.add(&[sample(0.0, 0.0, 0.3), sample(10.0, 0.0, 0.3), sample(20.0, 0.0, 0.3)]);
    let (_, _, reach_without, _) = bounds(stroke.tail());
    stroke.predict(&[sample(30.0, 0.0, 0.3), sample(40.0, 0.0, 0.3)]);
    let (_, _, reach_with, _) = bounds(stroke.tail());
    assert!(reach_without < 22.0, "{reach_without}");
    // The first prediction only.
    assert!(reach_with > 28.0 && reach_with < 32.0, "{reach_with}");
}

#[test]
fn finishing_settles_the_whole_stroke_and_empties_the_tail() {
    for kind in PENS {
        let mut stroke = InkStroke::new(style(kind));
        stroke.add(&line(30, 0.3));
        stroke.finish();
        assert!(stroke.tail().is_empty());
        let (_, _, reach, _) = bounds(stroke.stable());
        let last = line(30, 0.3)[29];
        let r = 0.5 * style(kind).width;
        assert!((reach - r - last.x).abs() < 3.0, "{kind:?}: the finished stroke stops short: {reach} vs {}", last.x + r);
    }
}

#[test]
fn harder_pressure_draws_wider() {
    for kind in [InkPenKind::Fountain, InkPenKind::Brush] {
        let r = |force: f32| middle_radius(style(kind), &timed_line(100, force, 300.0));
        let (light, ordinary, firm) = (r(0.03), r(ORDINARY_FORCE), r(0.7));
        assert!(light < ordinary && ordinary < firm, "{kind:?}: {light} {ordinary} {firm}");
    }
}

#[test]
fn version_one_without_pressure_sensitivity_is_one_width() {
    for kind in [InkPenKind::Fountain, InkPenKind::Brush] {
        let mut settings = InkPenSettings::defaults(kind);
        settings.pressure_sensitivity = 0.0;
        let r = |force: f32| middle_radius(settings.style_for(1), &timed_line(100, force, 300.0));
        assert!((r(0.03) - r(0.7)).abs() < 1e-4, "{kind:?}");
    }
}

/// The width factor a style gives a force, from the engine's own curve.
fn factor(style: InkPenStyle, force: f32) -> f32 {
    style.pressure.part(force)
}

#[test]
fn each_pressure_step_swings_the_width_wider() {
    let steps = [0.0, 0.25, 0.5, 0.75, 1.0];
    for kind in [InkPenKind::Fountain, InkPenKind::Brush] {
        let mut last = 0.0;
        for step in steps {
            let style = with(kind, |s| s.pressure_sensitivity = step);
            let (light, ordinary, firm) = (factor(style, 0.0), factor(style, ORDINARY_FORCE), factor(style, 0.6));
            assert!((ordinary - 1.0).abs() < 1e-6, "{kind:?} at {step}: ordinary pressure draws {ordinary} of the width");
            let swing = firm - light;
            assert!(swing > last, "{kind:?}: the {step} step swings {swing}, no more than the step before");
            last = swing;
            // Harder is never thinner.
            let mut previous = 0.0;
            for i in 0..=100 {
                let f = factor(style, i as f32 / 100.0);
                assert!(f >= previous, "{kind:?} at {step}: thinner at {} than below it", i as f32 / 100.0);
                previous = f;
            }
        }
        // Min stays near the nominal width; Max is the spec's range.
        let min = with(kind, |s| s.pressure_sensitivity = 0.0);
        assert!(factor(min, 0.0) > 0.9 && factor(min, 1.0) < 1.1, "{kind:?}: Min swings past a tenth");
    }
    let max = |kind| with(kind, |s| s.pressure_sensitivity = 1.0);
    let range = |kind| (factor(max(kind), 0.0), factor(max(kind), 1.0));
    let (brush_light, brush_firm) = range(InkPenKind::Brush);
    assert!((brush_light - 0.3).abs() < 1e-5 && (brush_firm - 1.7).abs() < 1e-5, "the brush at Max: {brush_light} to {brush_firm}");
    let (fountain_light, fountain_firm) = range(InkPenKind::Fountain);
    assert!((fountain_light - 0.5).abs() < 1e-5 && (fountain_firm - 1.5).abs() < 1e-5, "the fountain pen at Max: {fountain_light} to {fountain_firm}");
    // At every step the brush swings wider than the fountain pen.
    for step in steps {
        let swing = |kind| {
            let style = with(kind, |s| s.pressure_sensitivity = step);
            factor(style, 1.0) - factor(style, 0.0)
        };
        assert!(swing(InkPenKind::Brush) > swing(InkPenKind::Fountain), "at {step}");
    }
}

/// The ball pen's width in points for each in millimetres, at 72 points to
/// the inch: the width set exactly, at every pressure along the line.
const BALL_WIDTHS: [(f32, f32); 3] = [(0.3, 0.850_393_7), (0.5, 1.417_322_9), (0.7, 1.984_252_1)];

#[test]
fn ball_pen_is_the_width_set() {
    for (mm, points) in BALL_WIDTHS {
        let style = with(InkPenKind::Ball, |s| s.width_mm = mm);
        assert!((style.width - points).abs() < 1e-5, "{mm} mm draws {} points, not {points}", style.width);
        // One width whatever the pressure and speed: a light stroke that
        // presses hard halfway, fast.
        let samples: Vec<InkSample> = timed_line(120, 0.05, 900.0)
            .into_iter()
            .enumerate()
            .map(|(i, s)| InkSample { force: if i > 60 { 0.9 } else { 0.05 }, y: (i as f32 * 0.2).sin() * 6.0, ..s })
            .collect();
        let mut stroke = InkStroke::new(style);
        stroke.add(&samples);
        stroke.finish();
        let mut curve = Vec::new();
        stroke_curve(InkPenKind::Ball, BRUSH_VERSION, stroke.kept(), &mut curve);
        for point in &curve {
            assert!((2.0 * point.r - points).abs() < 1e-5, "{mm} mm: a point {} wide", 2.0 * point.r);
        }
        // Round ends: the ink reaches half a width past each end and no
        // further, and the line ends on the last sample.
        let last = InkPoint::quantize(&samples[samples.len() - 1], 0.0).sample();
        let end = curve[curve.len() - 1];
        assert!(distance(end.x, end.y, last.x, last.y) < 1e-4, "the line stops {} short", distance(end.x, end.y, last.x, last.y));
        let (left, _, _, _) = bounds(stroke.stable());
        assert!((left - (samples[0].x - 0.5 * points)).abs() < 0.02, "the start reaches {left}");
    }
}

#[test]
fn the_curve_joins_at_midpoints_and_ends_on_the_last_knot() {
    for kind in PENS {
        let stroke = finished(kind, &timed_line(40, 0.3, 300.0).into_iter().enumerate().map(|(i, s)| InkSample { y: (i as f32 * 0.4).sin() * 5.0, ..s }).collect::<Vec<_>>());
        let knots = stroke.kept();
        let mut curve = Vec::new();
        stroke_curve(kind, BRUSH_VERSION, knots, &mut curve);
        let on_curve = |x: f32, y: f32| curve.iter().any(|p| distance(p.x, p.y, x, y) < 1e-4);
        assert!(on_curve(knots[0].x, knots[0].y), "{kind:?}: the curve does not start on the first knot");
        let last = knots[knots.len() - 1];
        assert!(distance(curve[curve.len() - 1].x, curve[curve.len() - 1].y, last.x, last.y) < 1e-5, "{kind:?}: it does not end on the last");
        for pair in knots[1..knots.len() - 1].windows(2) {
            let (mx, my) = (0.5 * (pair[0].x + pair[1].x), 0.5 * (pair[0].y + pair[1].y));
            assert!(on_curve(mx, my), "{kind:?}: no join at the midpoint ({mx}, {my})");
        }
    }
}

#[test]
fn a_reversal_stays_sharp_and_a_bend_stays_round() {
    // Out and back along x, 3 points a sample, then a gentle arc: the
    // curve passes through the knot where the line turns back, and
    // cuts the corners of the arc's knots as the midpoint fit does.
    let timed = |i: usize, x: f32, y: f32| InkSample { t: i as f64 / 240.0, ..sample(x, y, 0.3) };
    let mut samples: Vec<InkSample> = (0..=10).map(|i| timed(i, i as f32 * 3.0, 0.0)).collect();
    samples.extend((1..=10).map(|i| timed(10 + i, 30.0 - i as f32 * 3.0, 1.0)));
    let stroke = finished(InkPenKind::Ball, &samples);
    let knots = stroke.kept();
    let mut curve = Vec::new();
    stroke_curve(InkPenKind::Ball, BRUSH_VERSION, knots, &mut curve);
    let tip = knots.iter().copied().fold(knots[0], |a, k| if k.x > a.x { k } else { a });
    let reach = curve.iter().map(|p| p.x).fold(f32::MIN, f32::max);
    assert!((reach - tip.x).abs() < 1e-4, "the reversal is rounded {} short of its knot", tip.x - reach);
    let arc: Vec<InkSample> = (0..30).map(|i| {
        let a = i as f32 * 0.08;
        timed(i, 50.0 * a.cos(), 50.0 * a.sin())
    }).collect();
    let stroke = finished(InkPenKind::Ball, &arc);
    let mut curve = Vec::new();
    stroke_curve(InkPenKind::Ball, BRUSH_VERSION, stroke.kept(), &mut curve);
    let cut = stroke.kept()[5..25].iter().filter(|k| !curve.iter().any(|p| distance(p.x, p.y, k.x, k.y) < 1e-3)).count();
    assert!(cut >= 18, "the arc's knots are on the curve: only {cut} of 20 are cut");
}

#[test]
fn a_tap_is_one_disc_as_wide_as_the_pressure() {
    for kind in PENS {
        let dot = |force: f32| {
            let mut stroke = finished(kind, &[sample(5.0, 5.0, force)]);
            let (left, top, right, bottom) = bounds(stroke.stable());
            // A disc is a polygon of ten sides or more.
            assert!(((right - left) - (bottom - top)).abs() < 0.06 * (right - left), "{kind:?}: a tap is not round");
            assert_eq!(stroke.kept().len(), 1);
            right - left
        };
        let style = style(kind);
        let (light, firm) = (dot(0.05), dot(0.7));
        assert!((light - style.width * style.pressure.part(0.05)).abs() < 1e-3, "{kind:?}: a light tap is {light} wide");
        assert!((firm - style.width * style.pressure.part(0.7)).abs() < 1e-3, "{kind:?}: a firm tap is {firm} wide");
        if kind.settings() & INK_SETTING_PRESSURE_SENSITIVITY != 0 {
            assert!(firm > light * 1.2, "{kind:?}: a firm tap {firm} is not wider than a light one {light}");
        } else {
            assert!((firm - light).abs() < 1e-4, "{kind:?}: pressure sized a tap of a one-width pen");
        }
    }
}

#[test]
fn a_two_sample_dash_is_a_capsule() {
    for kind in PENS {
        let style = with(kind, |s| {
            s.tip_sharpness = 1.0;
            s.tip_flatness = 0.0;
        });
        let mut stroke = InkStroke::new(style);
        stroke.add(&[InkSample { t: 0.0, ..sample(10.0, 10.0, 0.3) }, InkSample { t: 0.004, ..sample(30.0, 10.0, 0.3) }]);
        stroke.finish();
        let r = 0.5 * style.width * style.pressure.part(0.3);
        for knot in stroke.kept() {
            assert!((knot.r - r).abs() < 1e-3, "{kind:?}: an end {} wide, not {}", 2.0 * knot.r, 2.0 * r);
        }
        let (left, top, right, bottom) = bounds(stroke.stable());
        assert!((left - (10.0 - r)).abs() < 0.02 && (right - (30.0 + r)).abs() < 0.02, "{kind:?}: {left} to {right}");
        assert!((bottom - top - 2.0 * r).abs() < 0.02, "{kind:?}: {} high", bottom - top);
    }
}

#[test]
fn width_is_averaged_as_the_place_is() {
    // A step from light to firm pressure reaches its new width over the
    // newest three samples, not at once and not slowly.
    let style = with(InkPenKind::Brush, |s| s.pressure_sensitivity = 1.0);
    let samples: Vec<InkSample> = timed_line(60, 0.05, 300.0).into_iter().enumerate().map(|(i, s)| InkSample { force: if i < 30 { 0.05 } else { 0.6 }, ..s }).collect();
    let mut stroke = InkStroke::new(style);
    stroke.add(&samples);
    stroke.finish();
    let (light, firm) = (0.5 * style.width * style.pressure.part(0.05), 0.5 * style.width * style.pressure.part(0.6));
    // One knot a sample here, and these are clear of both tapers.
    let bases: Vec<f32> = stroke.kept().iter().map(|k| k.r).collect();
    // A force is kept to 1/65535, so the widths are near, not equal.
    let near = |a: f32, b: f32| (a - b).abs() < 1e-4;
    assert!(near(bases[29], light), "{}", bases[29]);
    assert!(near(bases[30], (2.0 * light + firm) / 3.0), "{}", bases[30]);
    assert!(near(bases[31], (light + 2.0 * firm) / 3.0), "{}", bases[31]);
    assert!(near(bases[32], firm), "{}", bases[32]);
}

#[test]
fn a_thick_stroke_folding_over_itself_has_no_holes() {
    // A wide brush pressed hard through a hairpin and a loop. Every
    // place nearer the centre line than its half-width is covered by a
    // triangle: the stroke is one opaque union, so where it crosses
    // itself nothing darkens (the renderer draws it in one colour) and
    // nothing is left out.
    let style = with(InkPenKind::Brush, |s| {
        s.width_mm = 4.0;
        s.pressure_sensitivity = 1.0;
    });
    let samples: Vec<InkSample> = (0..200)
        .map(|i| {
            let t = i as f32 / 240.0;
            let a = t * 9.0;
            InkSample { t: f64::from(t), force: 0.2 + 0.5 * (t * 4.0).sin().abs(), ..sample(40.0 + 25.0 * a.sin(), 40.0 + 12.0 * (2.0 * a).sin(), 0.0) }
        })
        .collect();
    let mut stroke = InkStroke::new(style);
    stroke.add(&samples);
    stroke.finish();
    let mut curve = Vec::new();
    stroke_curve(InkPenKind::Brush, BRUSH_VERSION, stroke.kept(), &mut curve);
    let triangles: Vec<&[InkVertex]> = stroke.stable().chunks_exact(3).collect();
    // Triangles by the 2-point cells their bounds touch.
    let cell = 2.0;
    let mut cells: std::collections::HashMap<(i32, i32), Vec<usize>> = std::collections::HashMap::new();
    for (n, t) in triangles.iter().enumerate() {
        let (l, tp, r, b) = bounds(t);
        for cx in (l / cell).floor() as i32..=(r / cell).floor() as i32 {
            for cy in (tp / cell).floor() as i32..=(b / cell).floor() as i32 {
                cells.entry((cx, cy)).or_default().push(n);
            }
        }
    }
    let inside = |t: &[InkVertex], x: f32, y: f32| {
        let edge = |a: InkVertex, b: InkVertex| (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x);
        let (e0, e1, e2) = (edge(t[0], t[1]), edge(t[1], t[2]), edge(t[2], t[0]));
        (e0 >= 0.0 && e1 >= 0.0 && e2 >= 0.0) || (e0 <= 0.0 && e1 <= 0.0 && e2 <= 0.0)
    };
    let (mut checked, mut holes) = (0, 0);
    for gx in 0..400 {
        for gy in 0..400 {
            let (x, y) = (gx as f32 * 0.2, gy as f32 * 0.2);
            let within = curve.windows(2).any(|w| {
                let r = w[0].r.min(w[1].r) * 0.95;
                distance_to_segment((x, y), (w[0].x, w[0].y), (w[1].x, w[1].y)) < r
            });
            if !within {
                continue;
            }
            checked += 1;
            let key = ((x / cell).floor() as i32, (y / cell).floor() as i32);
            let covered = cells.get(&key).is_some_and(|list| list.iter().any(|&n| inside(triangles[n], x, y)));
            if !covered {
                holes += 1;
            }
        }
    }
    assert!(checked > 5000, "the test reached only {checked} places");
    assert_eq!(holes, 0, "{holes} of {checked} places inside the stroke are not drawn");
}

/// A stroke whose forces arrive as the Pencil's: each sample's estimate
/// first, a quarter less than its real force, and the real force
/// `lag` samples later; and the stroke drawn again from what it kept.
fn estimated(kind: InkPenKind, samples: &[InkSample], lag: usize) -> (InkStroke, InkStroke) {
    let mut stroke = InkStroke::new(style(kind));
    for (i, chunk) in samples.chunks(2).enumerate() {
        let guesses: Vec<InkSample> = chunk.iter().map(|s| InkSample { force: s.force * 0.75, ..*s }).collect();
        stroke.add_expecting(&guesses, &vec![true; chunk.len()]);
        stroke.predict(&[InkSample { x: chunk[chunk.len() - 1].x + 2.0, ..chunk[chunk.len() - 1] }]);
        let _ = stroke.tail();
        let done = (i * 2 + chunk.len()).saturating_sub(lag);
        for j in done.saturating_sub(2)..done {
            stroke.update_force(j, samples[j].force);
        }
    }
    // The last of them come before the pen lifts.
    if lag < samples.len() {
        for j in samples.len() - lag..samples.len() {
            stroke.update_force(j, samples[j].force);
        }
    }
    stroke.finish();
    let mut again = InkStroke::new(style(kind));
    again.add_points(stroke.points());
    again.finish();
    (stroke, again)
}

fn rising_pressure(count: usize) -> Vec<InkSample> {
    timed_line(count, 0.1, 300.0)
        .into_iter()
        .enumerate()
        .map(|(i, s)| InkSample { force: 0.05 + 0.6 * i as f32 / count as f32, y: (i as f32 * 0.2).sin() * 4.0, ..s })
        .collect()
}

#[test]
fn a_final_force_redraws_the_widths_it_reaches() {
    for kind in PENS {
        let samples = rising_pressure(120);
        let (mut live, mut again) = estimated(kind, &samples, 6);
        assert_eq!(live.stable(), again.stable(), "{kind:?}: the stroke drawn under the Pencil is not the stroke kept");
        for (point, sample) in live.points().iter().zip(&samples) {
            assert_eq!(point.force, InkPoint::quantize(sample, 0.0).force, "{kind:?}: a final force was not kept");
        }
        let mut plain = InkStroke::new(style(kind));
        plain.add(&samples);
        plain.finish();
        assert_eq!(live.stable(), plain.stable(), "{kind:?}: estimates left a mark");
    }
}

#[test]
fn pieces_wait_for_the_final_forces_they_read() {
    let samples = rising_pressure(40);
    let mut stroke = InkStroke::new(style(InkPenKind::Brush));
    stroke.add_expecting(&samples[..20], &[true; 20]);
    assert!(stroke.stable().is_empty(), "drawn on an estimate");
    assert!(!stroke.tail().is_empty(), "nothing drawn while forces are on their way");
    for j in 0..10 {
        stroke.update_force(j, samples[j].force);
    }
    // Samples to 9 are final, so ink has settled, and none of it past sample 9.
    let (_, _, reach, _) = bounds(stroke.stable());
    let r = InkPenSettings::defaults(InkPenKind::Brush).style().width;
    assert!(reach > samples[6].x && reach < samples[9].x + r, "settled to {reach} with samples to 9 final");
}

#[test]
fn a_final_force_that_never_comes_is_not_waited_for() {
    let samples = rising_pressure(200);
    let (mut live, mut again) = estimated(InkPenKind::Brush, &samples, usize::MAX / 2);
    assert_eq!(live.stable(), again.stable());
    let mut stroke = InkStroke::new(style(InkPenKind::Brush));
    stroke.add_expecting(&samples, &[true; 200]);
    let (_, _, reach, _) = bounds(stroke.stable());
    assert!(reach > samples[100].x, "the whole stroke waits in the tail: settled to {reach}");
}

#[test]
fn the_stroke_ends_on_its_last_sample_at_every_smoothing() {
    for kind in PENS {
        for stabilization in [0.0, 0.1, 0.5, 1.0] {
            let samples = trembling(200, 0.5);
            let mut stroke = InkStroke::new(with(kind, |s| s.stabilization = stabilization));
            stroke.add(&samples);
            stroke.finish();
            let mut curve = Vec::new();
            stroke_curve(kind, BRUSH_VERSION, stroke.kept(), &mut curve);
            let last = InkPoint::quantize(&samples[samples.len() - 1], 0.0).sample();
            let end = curve[curve.len() - 1];
            assert!(distance(end.x, end.y, last.x, last.y) < 1e-4, "{kind:?} at {stabilization}: the line stops {} short", distance(end.x, end.y, last.x, last.y));
        }
    }
}

#[test]
fn more_pressure_sensitivity_swings_wider() {
    let swing = |sensitivity: f32| {
        let r = |force: f32| {
            middle_radius(with(InkPenKind::Fountain, |s| s.pressure_sensitivity = sensitivity), &timed_line(100, force, 300.0))
        };
        r(0.7) - r(0.03)
    };
    assert!(swing(0.25) < swing(0.5) && swing(0.5) < swing(1.0));
}

#[test]
fn a_tap_is_a_dot() {
    for kind in PENS {
        let mut stroke = InkStroke::new(style(kind));
        stroke.add(&[sample(5.0, 5.0, 0.3)]);
        stroke.finish();
        assert!(!stroke.stable().is_empty(), "{kind:?}");
    }
}

#[test]
fn repeated_samples_add_nothing() {
    let mut stroke = InkStroke::new(style(InkPenKind::Fountain));
    stroke.add(&[sample(5.0, 5.0, 0.3); 50]);
    stroke.finish();
    let mut single = InkStroke::new(style(InkPenKind::Fountain));
    single.add(&[sample(5.0, 5.0, 0.3)]);
    single.finish();
    assert_eq!(stroke.stable(), single.stable());
}

#[test]
fn a_sample_too_close_to_keep_is_still_drawn_to() {
    // The line reaches a slow pen: a sample nearer the last kept one
    // than the filter keeps is drawn to, and the next replaces it.
    let mut stroke = InkStroke::new(with(InkPenKind::Ball, |s| s.stabilization = 0.0));
    stroke.add(&[sample(0.0, 0.0, 0.3), sample(5.0, 0.0, 0.3), sample(10.0, 0.0, 0.3)]);
    stroke.add(&[sample(10.1, 0.0, 0.3)]);
    let (_, _, reach, _) = bounds(stroke.tail());
    let r = 0.5 * style(InkPenKind::Ball).width;
    assert!((reach - (10.1 + r)).abs() < 1e-3, "the live line reaches {reach}, not the pen");
    stroke.add(&[sample(10.15, 0.0, 0.3)]);
    stroke.finish();
    let (_, _, reach, _) = bounds(stroke.stable());
    assert!((reach - (10.15 + r)).abs() < 1e-3, "the finished line reaches {reach}");
    // Version 1 stopped at the last kept sample.
    let mut old = InkStroke::new(InkPenSettings { stabilization: 0.0, ..InkPenSettings::defaults(InkPenKind::Ball) }.style_for(1));
    old.add(&[sample(0.0, 0.0, 0.3), sample(5.0, 0.0, 0.3), sample(10.0, 0.0, 0.3), sample(10.15, 0.0, 0.3)]);
    old.finish();
    let (_, _, reach, _) = bounds(old.stable());
    assert!(reach < 10.15 + r - 0.1, "{reach}");
}

#[test]
fn a_sharp_turn_stays_near_its_samples() {
    for kind in PENS {
        let mut stroke = InkStroke::new(style(kind));
        stroke.add(&[sample(0.0, 0.0, 0.3), sample(50.0, 0.0, 0.3), sample(50.5, 0.4, 0.3), sample(0.0, 1.0, 0.3)]);
        stroke.finish();
        let (left, top, right, bottom) = bounds(stroke.stable());
        let r = style(kind).width * 2.0;
        assert!(left > -r && right < 50.5 + r && top > -r && bottom < 1.0 + r, "{kind:?}: {left} {top} {right} {bottom}");
    }
}

#[test]
fn the_brush_is_pointed_at_both_ends() {
    let mut stroke = InkStroke::new(style(InkPenKind::Brush));
    stroke.add(&timed_line(100, 0.3, 400.0));
    stroke.finish();
    let knots = stroke.kept();
    let (first, middle, last) = (knots[0].r, knots[50].r, knots[knots.len() - 1].r);
    assert!(first < middle * 0.15, "start {first} vs middle {middle}");
    assert!(last < middle * 0.15, "end {last} vs middle {middle}");
}

#[test]
fn tip_sharpness_points_the_fountain_pen() {
    let ends = |sharpness: f32| {
        let mut stroke = InkStroke::new(with(InkPenKind::Fountain, |s| {
            s.tip_sharpness = sharpness;
            s.tip_flatness = 0.0;
        }));
        stroke.add(&timed_line(100, 0.3, 400.0));
        stroke.finish();
        let knots = stroke.kept();
        (knots[0].r / knots[50].r, knots[knots.len() - 1].r / knots[50].r)
    };
    let (blunt_start, blunt_end) = ends(0.0);
    assert!(blunt_start > 0.9 && blunt_end > 0.9, "round ends taper: {blunt_start} {blunt_end}");
    let (sharp_start, sharp_end) = ends(1.0);
    assert!(sharp_start < 0.2 && sharp_end < 0.2, "sharp ends are blunt: {sharp_start} {sharp_end}");
}

#[test]
fn a_flat_nib_is_thin_along_its_edge() {
    let diagonal = |dy: f32| (0..100).map(|i| sample(i as f32, i as f32 * dy, 0.3)).collect::<Vec<_>>();
    let flat = with(InkPenKind::Fountain, |s| {
        s.tip_flatness = 1.0;
        s.pressure_sensitivity = 0.0;
    });
    let round = with(InkPenKind::Fountain, |s| {
        s.tip_flatness = 0.0;
        s.pressure_sensitivity = 0.0;
    });
    // y is down: (1, 1) runs down and to the right, along the edge.
    let along = middle_radius(flat, &diagonal(1.0));
    let across = middle_radius(flat, &diagonal(-1.0));
    let neither = middle_radius(round, &diagonal(1.0));
    assert!(along < across * 0.3, "along {along} vs across {across}");
    assert!(along < neither && neither < across, "{along} {neither} {across}");
}

/// A slow stroke along x, 30 points a second sampled at 240 Hz, with a
/// 10 Hz sideways tremor: a hand's, at the Pencil's rate.
fn trembling(count: usize, amplitude: f32) -> Vec<InkSample> {
    (0..count)
        .map(|i| {
            let t = i as f64 / 240.0;
            let y = amplitude * (TAU * 10.0 * t as f32).sin();
            InkSample { t, ..sample(30.0 * t as f32, y, 0.3) }
        })
        .collect()
}

/// The largest sideways swing of the finished line, away from its two
/// ends and the catch-up to the lift point.
fn wobble(stroke: &InkStroke) -> f32 {
    let knots = stroke.kept();
    let middle = &knots[knots.len() / 6..knots.len() * 5 / 6];
    middle.iter().map(|k| k.y.abs()).fold(0.0, f32::max)
}

#[test]
fn stabilization_irons_out_tremor() {
    let after = |stabilization: f32| {
        let mut stroke = InkStroke::new(with(InkPenKind::Ball, |s| s.stabilization = stabilization));
        stroke.add(&trembling(480, 0.5));
        stroke.finish();
        wobble(&stroke)
    };
    let none = after(0.0);
    let default = after(InkPenSettings::defaults(InkPenKind::Ball).stabilization);
    let full = after(1.0);
    assert!(none <= 0.5, "0% makes the tremor worse: {none}");
    assert!(default < 0.8 * 0.5, "the ball pen's default leaves {default} of a 0.5 tremor");
    // 100% averages an eighth of a second of this line, which keeps a
    // small loop open and leaves a fifth of a 10 Hz tremor.
    assert!(full < 0.25 * 0.5, "100% leaves {full} of a 0.5 tremor");
}

#[test]
fn a_small_loop_stays_open_at_full_stabilization() {
    // The eye of an 'e' 3 mm high: a circle 2.4 points across the
    // centre line, written at 50 points a second, twice round.
    let (radius, speed) = (2.4f32, 50.0f32);
    let samples: Vec<InkSample> = (0..(2.0 * TAU * radius / speed * 240.0) as usize)
        .map(|i| {
            let t = i as f32 / 240.0;
            let angle = speed / radius * t;
            InkSample { t: f64::from(t), ..sample(50.0 + radius * angle.cos(), 50.0 + radius * angle.sin(), 0.24) }
        })
        .collect();
    let kept = |version: u32| {
        let mut pen = InkPenSettings::defaults(InkPenKind::Ball);
        pen.stabilization = 1.0;
        let mut stroke = InkStroke::new(pen.style_for(version));
        stroke.add(&samples);
        stroke.finish();
        // The second time round, clear of the start and the end.
        let curve = stroke.drawn_curve();
        let round = &curve[curve.len() / 2..curve.len() * 3 / 4];
        round.iter().map(|&(x, y)| distance(x, y, 50.0, 50.0)).sum::<f32>() / round.len() as f32 / radius
    };
    assert!(kept(3) > 0.85, "version 3 at 100% pulls the loop in to {} of its size", kept(3));
    // Version 2's filter at 100% shut it: why version 3 exists.
    assert!(kept(2) < 0.6, "version 2 at 100% keeps {} of the loop", kept(2));
}

#[test]
fn ten_percent_averages_seven_samples_and_full_sixteen() {
    let count = |stabilization: f32| {
        let mut pen = InkPenSettings::defaults(InkPenKind::Ball);
        pen.stabilization = stabilization;
        match pen.style_for(3).smoothing {
            Smoothing::Count(count) => count,
            other => panic!("version 3 smooths by {other:?}"),
        }
    };
    assert_eq!([count(0.0), count(0.1), count(0.5), count(1.0)], [3, 7, 12, 16]);
}

#[test]
fn drawn_ink_never_moves() {
    let samples = trembling(480, 0.5);
    let mut stroke = InkStroke::new(with(InkPenKind::Ball, |s| s.stabilization = 1.0));
    stroke.add(&samples[..240]);
    let mut guides = vec![stroke.newest_knot().expect("a guide point")];
    let early_stable = stroke.stable().to_vec();
    for chunk in samples[240..].chunks(2) {
        stroke.add(chunk);
        stroke.predict(&[InkSample { x: chunk[chunk.len() - 1].x + 3.0, ..chunk[chunk.len() - 1] }]);
        let _ = stroke.tail();
        guides.extend(stroke.newest_knot());
    }
    stroke.finish();
    for guide in guides {
        assert!(stroke.kept().iter().any(|k| (k.x, k.y) == guide), "the guide point {guide:?} moved");
    }
    assert_eq!(&stroke.stable()[..early_stable.len()], &early_stable[..], "settled ink moved");
}

#[test]
fn the_live_line_reaches_the_pen_and_predictions_carry_it_on() {
    for stabilization in [0.0, 0.1, 1.0] {
        let samples = trembling(240, 0.5);
        let mut stroke = InkStroke::new(with(InkPenKind::Ball, |s| s.stabilization = stabilization));
        stroke.add(&samples);
        let (_, _, reach, _) = bounds(stroke.tail());
        let newest = samples[samples.len() - 1];
        assert!(reach >= newest.x, "{stabilization}: the live line stops {} short of the pen", newest.x - reach);
        // Four predictions, 2 points on over 17 ms, as the Pencil's are.
        let ahead: Vec<InkSample> =
            (1..=4).map(|i| InkSample { x: newest.x + 0.5 * i as f32, t: newest.t + f64::from(i) / 240.0, ..newest }).collect();
        stroke.predict(&ahead);
        let (_, _, predicted_reach, _) = bounds(stroke.tail());
        // Only the first is drawn, 0.5 points on from the newest sample,
        // and the live line may stop short of that sample by less than
        // the preview's shortest.
        let carried = predicted_reach - reach;
        assert!(
            carried > 0.5 - 1e-3 && carried < 0.5 + TOO_CLOSE,
            "{stabilization}: the prediction carried the line on {carried}, not 0.5"
        );
    }
}

#[test]
fn lifting_the_pen_does_not_move_the_line() {
    for stabilization in [0.1, 1.0] {
        let mut stroke = InkStroke::new(with(InkPenKind::Ball, |s| s.stabilization = stabilization));
        stroke.add(&trembling(240, 0.5));
        let shown = stroke.live_points();
        let live: Vec<(f32, f32)> = shown.iter().map(|p| (p.1, p.2)).collect();
        stroke.finish();
        // Every point of the finished line's end lies on the line the
        // pen last showed.
        for k in stroke.kept() {
            let nearest = live
                .windows(2)
                .map(|w| distance_to_segment((k.x, k.y), w[0], w[1]))
                .fold(f32::MAX, f32::min);
            assert!(nearest < 1e-3, "{stabilization}: lifting moved the line {nearest} points");
        }
    }
}

fn distance_to_segment(p: (f32, f32), a: (f32, f32), b: (f32, f32)) -> f32 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let length = dx * dx + dy * dy;
    let u = if length > 0.0 { (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / length).clamp(0.0, 1.0) } else { 0.0 };
    distance(p.0, p.1, a.0 + dx * u, a.1 + dy * u)
}

#[test]
fn the_ball_pens_smoothing_keeps_a_circle_round() {
    let radius = 10.0;
    let samples: Vec<InkSample> = (0..=180)
        .map(|i| {
            let a = i as f32 / 180.0 * TAU;
            let tremor = 0.4 * (i as f32 * 1.7).sin();
            InkSample { t: f64::from(i as f32) / 120.0, ..sample(50.0 + (radius + tremor) * a.cos(), 50.0 + (radius + tremor) * a.sin(), 0.3) }
        })
        .collect();
    let mut stroke = InkStroke::new(style(InkPenKind::Ball));
    stroke.add(&samples);
    stroke.finish();
    let middle = &stroke.kept()[20..stroke.kept().len() - 20];
    let distances: Vec<f32> = middle.iter().map(|k| distance(50.0, 50.0, k.x, k.y)).collect();
    let (low, high) = distances.iter().fold((f32::MAX, f32::MIN), |(a, b), &d| (a.min(d), b.max(d)));
    assert!(high - low < 0.25, "not round: {low} to {high}");
    assert!(low > radius * 0.8, "shrunk to {low}");
}

#[test]
fn the_end_taper_waits_in_the_tail_until_the_pen_lifts() {
    let style = style(InkPenKind::Brush);
    let mut stroke = InkStroke::new(style);
    let samples = timed_line(100, 0.3, 400.0);
    stroke.add(&samples);
    let (_, _, settled_reach, _) = bounds(stroke.stable());
    let end = samples[99].x;
    assert!(settled_reach < end - style.taper_end + style.width * 2.0, "{settled_reach} vs {end}");
    let (_, _, live_reach, _) = bounds(stroke.tail());
    assert!(live_reach > end, "the live tip is not drawn: {live_reach}");
}

#[test]
fn version_one_draws_thinner_when_fast() {
    let r = |speed: f32| middle_radius(InkPenSettings::defaults(InkPenKind::Brush).style_for(1), &timed_line(100, 0.3, speed));
    let (slow, fast) = (r(100.0), r(2000.0));
    assert!(fast < slow * 0.6, "fast {fast} vs slow {slow}");
}

#[test]
fn speed_never_changes_a_width() {
    for kind in PENS {
        let r = |speed: f32| middle_radius(style(kind), &timed_line(100, 0.3, speed));
        let (slow, fast) = (r(100.0), r(2000.0));
        assert!((fast - slow).abs() < 1e-5, "{kind:?}: fast {fast} vs slow {slow}");
    }
}

#[test]
fn a_brush_tap_is_a_whole_dot() {
    let style = style(InkPenKind::Brush);
    let mut stroke = InkStroke::new(style);
    stroke.add(&[sample(5.0, 5.0, ORDINARY_FORCE)]);
    stroke.finish();
    let (left, _, right, _) = bounds(stroke.stable());
    assert!(right - left > style.width * 0.95, "{}", right - left);
}

#[test]
fn the_ball_pen_is_one_width() {
    let widths = |force: f32, speed: f32| {
        let mut stroke = InkStroke::new(style(InkPenKind::Ball));
        let samples: Vec<InkSample> = timed_line(100, force, speed)
            .into_iter()
            .enumerate()
            .map(|(i, s)| InkSample { force: force * (1.0 + 0.3 * (i as f32).sin()), ..s })
            .collect();
        stroke.add(&samples);
        stroke.finish();
        stroke.kept().iter().map(|k| k.r).collect::<Vec<_>>()
    };
    let width = style(InkPenKind::Ball).width;
    for r in [widths(0.05, 300.0), widths(0.6, 2000.0)].concat() {
        assert!((r - 0.5 * width).abs() < 1e-5, "a ball pen line {} wide, not {width}", 2.0 * r);
    }
}

#[test]
fn the_c_boundary_round_trips() {
    unsafe {
        let stroke = ink_stroke_begin(ink_pen_defaults(InkPenKind::Brush as u32));
        assert_eq!(ink_pen_width_preset(InkPenKind::Brush as u32, 1), InkPenKind::Brush.width_presets()[1]);
        let samples = line(10, 0.3);
        ink_stroke_add(stroke, samples.as_ptr(), samples.len());
        ink_stroke_predict(stroke, std::ptr::null(), 0);
        let mut stable = 0usize;
        let mut tail = 0usize;
        let _ = ink_stroke_stable(stroke, &mut stable);
        let _ = ink_stroke_tail(stroke, &mut tail);
        assert!(stable > 0 && tail > 0);
        ink_stroke_finish(stroke);
        let _ = ink_stroke_tail(stroke, &mut tail);
        assert_eq!(tail, 0);
        let _ = ink_stroke_stable(stroke, &mut stable);
        let mut knots = 0usize;
        let kept = ink_stroke_knots(stroke, &mut knots);
        assert!(knots > 1);
        let mut vertices = 0usize;
        let mesh = ink_mesh(InkPenKind::Brush as u32, BRUSH_VERSION, kept, knots, &mut vertices);
        assert_eq!(vertices, stable);
        ink_vertices_free(mesh, vertices);
        let mut points = 0usize;
        let curve = ink_curve(InkPenKind::Brush as u32, BRUSH_VERSION, kept, knots, &mut points);
        assert!(points >= knots);
        ink_knots_free(curve, points);
        ink_stroke_free(stroke);
    }
}

fn finished(kind: InkPenKind, samples: &[InkSample]) -> InkStroke {
    let mut stroke = InkStroke::new(style(kind));
    stroke.add(samples);
    stroke.finish();
    stroke
}

#[test]
fn a_kept_stroke_draws_exactly_what_the_pen_drew() {
    for kind in PENS {
        for samples in [line(60, 0.3), timed_line(80, 0.2, 300.0), trembling(120, 0.5)] {
            let mut stroke = finished(kind, &samples);
            let mut mesh = Vec::new();
            stroke_mesh(kind, BRUSH_VERSION, stroke.kept(), &mut mesh);
            assert_eq!(mesh, stroke.stable(), "{kind:?}: the kept stroke draws differently");
        }
    }
}

#[test]
fn a_kept_tap_is_the_whole_dot() {
    let stroke = finished(InkPenKind::Brush, &[sample(10.0, 10.0, 0.3), sample(10.3, 10.0, 0.3)]);
    let kept = stroke.kept();
    let full = 0.5 * style(InkPenKind::Brush).width * style(InkPenKind::Brush).pressure.part(0.3);
    assert!((kept[0].r - full).abs() < 1e-3, "the dot's knot is {} wide, not {}", kept[0].r, full);
}

#[test]
fn the_curve_is_every_disc_the_mesh_draws() {
    for kind in PENS {
        let stroke = finished(kind, &line(40, 0.3));
        let mut curve = Vec::new();
        stroke_curve(kind, BRUSH_VERSION, stroke.kept(), &mut curve);
        let mut discs = 0;
        let mut mesh = Vec::new();
        stroke_mesh(kind, BRUSH_VERSION, stroke.kept(), &mut mesh);
        for point in &curve {
            let sides = ((point.r * 6.0).ceil() as usize).clamp(10, 32);
            discs += sides * 3;
        }
        // A quad joins two points that are apart; the filter holds
        // still on a line with no timestamps, so some are not.
        let quads = curve.windows(2).filter(|p| distance(p[0].x, p[0].y, p[1].x, p[1].y) >= 1e-6).count() * 6;
        assert_eq!(mesh.len(), discs + quads, "{kind:?}");
    }
}

/// What a brush version draws, summed: for each pen at its defaults and
/// at both ends of its settings, and for strokes with and without
/// timestamps, a tap and a two-sample dash, the count and sums of the
/// triangles' corners and of the kept curve's points. Sums and not bits,
/// so another computer's `sin` and `powf` cannot fail it; any change to
/// what a pen does moves them far past the tolerance.
fn version_sums(version: u32) -> Vec<[f64; 7]> {
    let wavy: Vec<InkSample> = (0..90)
        .map(|i| {
            let t = i as f32 / 240.0;
            InkSample { t: f64::from(t), force: 0.1 + 0.5 * (t * 7.0).sin().abs(), ..sample(20.0 + 300.0 * t, 40.0 + 9.0 * (t * 23.0).sin(), 0.0) }
        })
        .collect();
    let inputs: [Vec<InkSample>; 5] = [
        line(60, 0.3),
        wavy,
        trembling(120, 0.5),
        vec![sample(5.0, 5.0, 0.4)],
        vec![InkSample { t: 0.0, ..sample(5.0, 5.0, 0.4) }, InkSample { t: 0.004, ..sample(9.0, 6.0, 0.2) }],
    ];
    let mut sums = Vec::new();
    for kind in PENS {
        for ends in [None, Some(0u16), Some(1000u16)] {
            let defaults = InkPenSettings::defaults(kind);
            let thousandths = |v: f32| (v * 1000.0).round() as u16;
            let setting = |v: f32| ends.unwrap_or(thousandths(v));
            let brush = InkBrush {
                kind: kind as u32,
                version,
                rgba: 0xFF,
                width_um: (defaults.width_mm * 1000.0).round() as u32,
                tip_sharpness: setting(defaults.tip_sharpness),
                pressure_sensitivity: setting(defaults.pressure_sensitivity),
                tip_flatness: setting(defaults.tip_flatness),
                stabilization: setting(defaults.stabilization),
                line: INK_LINE_SOLID,
            };
            for samples in &inputs {
                let mut stroke = InkStroke::new(brush.style());
                stroke.add(samples);
                stroke.finish();
                let mut row = [0f64; 7];
                for v in stroke.stable() {
                    row[0] += 1.0;
                    row[1] += f64::from(v.x);
                    row[2] += f64::from(v.y);
                }
                for k in record_curve(brush, stroke.points()) {
                    row[3] += 1.0;
                    row[4] += f64::from(k.x);
                    row[5] += f64::from(k.y);
                    row[6] += f64::from(k.r) * f64::from(k.x);
                }
                sums.push(row);
            }
        }
    }
    sums
}

#[test]
fn brush_version_one_draws_as_it_always_did() {
    // Taken from the engine before version 2's pens were written: a
    // page's version 1 strokes must keep their shape.
    let sums = version_sums(1);
    assert_eq!(sums.len(), VERSION_ONE_SUMS.len());
    for (i, (now, then)) in sums.iter().zip(VERSION_ONE_SUMS.iter()).enumerate() {
        for (a, b) in now.iter().zip(then.iter()) {
            // A sum of signed places near zero differs in its fifth
            // decimal between an optimised build and a debug one.
            assert!((a - b).abs() <= 1e-3 + 1e-6 * b.abs(), "case {i}: version 1 now draws {now:?}, not {then:?}");
        }
    }
}

#[test]
fn brush_version_two_draws_as_it_always_did() {
    // Taken from the engine before version 3's stabilization was
    // written: a page's version 2 strokes must keep their shape.
    let sums = version_sums(2);
    assert_eq!(sums.len(), VERSION_TWO_SUMS.len());
    for (i, (now, then)) in sums.iter().zip(VERSION_TWO_SUMS.iter()).enumerate() {
        for (a, b) in now.iter().zip(then.iter()) {
            assert!((a - b).abs() <= 1e-3 + 1e-6 * b.abs(), "case {i}: version 2 now draws {now:?}, not {then:?}");
        }
    }
}

#[test]
fn brush_version_three_draws_as_it_always_did() {
    // Taken from the engine before version 4 averaged every sample: a
    // page's version 3 strokes must keep their shape.
    let sums = version_sums(3);
    assert_eq!(sums.len(), VERSION_THREE_SUMS.len());
    for (i, (now, then)) in sums.iter().zip(VERSION_THREE_SUMS.iter()).enumerate() {
        for (a, b) in now.iter().zip(then.iter()) {
            assert!((a - b).abs() <= 1e-3 + 1e-6 * b.abs(), "case {i}: version 3 now draws {now:?}, not {then:?}");
        }
    }
}

/// How many times a line changes the way it bends in 10 points of its
/// length, but for bends under half a degree in a quarter point.
fn bend_changes(line: &[(f32, f32)]) -> f32 {
    let mut even = vec![line[0]];
    let mut from = line[0];
    for &to in line {
        while distance(from.0, from.1, to.0, to.1) >= 0.25 {
            let u = 0.25 / distance(from.0, from.1, to.0, to.1);
            from = (from.0 + (to.0 - from.0) * u, from.1 + (to.1 - from.1) * u);
            even.push(from);
        }
    }
    let bends: Vec<f32> = even
        .windows(3)
        .map(|p| {
            let (ax, ay, bx, by) = (p[1].0 - p[0].0, p[1].1 - p[0].1, p[2].0 - p[1].0, p[2].1 - p[1].1);
            (ax * by - ay * bx).atan2(ax * bx + ay * by)
        })
        .filter(|bend| bend.abs() > 0.009)
        .collect();
    bends.windows(2).filter(|b| (b[0] > 0.0) != (b[1] > 0.0)).count() as f32 / (even.len() as f32 * 0.25) * 10.0
}

#[test]
fn writing_at_its_own_size_does_not_wobble() {
    // Downstrokes that bend one way, as an l does, slowing and
    // quickening as a hand does. The Pencil says where it is to about
    // 0.0127 points at the zoom the maintainer writes at, and its
    // samples come 0.1 to 0.35 points apart: dropping those under 0.2
    // left the average uneven steps.
    let strokes: Vec<Vec<InkSample>> = (0..40)
        .map(|n| {
            let lean = 0.9 + 0.02 * n as f32;
            (0..70)
                .map(|i| {
                    let t = i as f32 / 240.0;
                    let along = 50.0 * t + 1.6 * (6.0 * std::f32::consts::PI * t + n as f32).sin();
                    let aside = along * along / 80.0;
                    let grid = |v: f32| (v / 0.0127).round() * 0.0127;
                    let (x, y) = (along * lean.cos() - aside * lean.sin(), along * lean.sin() + aside * lean.cos());
                    InkSample { t: f64::from(t), ..sample(grid(x), grid(y), 0.3) }
                })
                .collect()
        })
        .collect();
    let wobble = |version: u32| {
        let changes = strokes.iter().map(|samples| {
            let mut stroke = InkStroke::new(InkPenSettings::defaults(InkPenKind::Ball).style_for(version));
            stroke.add(samples);
            stroke.finish();
            bend_changes(&stroke.drawn_curve())
        });
        changes.sum::<f32>() / strokes.len() as f32
    };
    let (before, now) = (wobble(3), wobble(4));
    assert!(now < 0.5 * before, "the line changes its bend {now} times in 10 points, {before} before");
}

#[test]
fn a_line_ends_without_a_hook() {
    // The last stretch closes on the Pencil a few samples at a time:
    // one at a time followed the jitter of a pen being lifted.
    let closing = |version: u32| {
        let mut stroke = InkStroke::new(InkPenSettings { stabilization: 1.0, ..InkPenSettings::defaults(InkPenKind::Ball) }.style_for(version));
        stroke.add(&trembling(240, 0.0));
        let guide = stroke.newest_knot().expect("a guide point");
        stroke.finish();
        let knots = stroke.kept();
        let (last, tip) = (knots[knots.len() - 1], stroke.points()[stroke.points().len() - 1].sample());
        assert_eq!((last.x, last.y), (tip.x, tip.y), "the line stops short of the Pencil");
        knots.iter().rev().take_while(|k| (k.x, k.y) != guide).count()
    };
    let (before, now) = (closing(3), closing(4));
    assert!(10 * now < 6 * before, "{now} knots close the line, {before} before");
}

#[rustfmt::skip]
const VERSION_THREE_SUMS: [[f64; 7]; 60] = [
    [8274.0, 571548.2544898987, 415214.3689651489, 230.0, 15887.840256690979, 11541.459312438965, 10978.692985079071],
    [6942.0, 526158.5495300293, 289032.1444606781, 193.0, 14628.12490272522, 8035.920166015625, 10895.530917117016],
    [2226.0, 16684.327582240105, -10.641401134431362, 62.0, 464.6875, -0.30615234375, 293.319518731907],
    [30.0, 150.00000095367432, 150.0, 1.0, 5.0, 5.0, 3.6473694443702698],
    [246.0, 1722.018277168274, 1352.9269695281982, 7.0, 49.00000047683716, 38.49999952316284, 33.1542153348272],
    [8274.0, 571548.2493200302, 415214.43712997437, 230.0, 15887.840256690979, 11541.459312438965, 10254.03754415159],
    [6942.0, 526158.7488555908, 289032.0741329193, 193.0, 14628.12490272522, 8035.920166015625, 9675.717764354307],
    [2226.0, 16684.12500795722, -10.631864383816719, 62.0, 464.6875, -0.30615234375, 299.9100546166301],
    [30.0, 149.99999904632568, 150.0, 1.0, 5.0, 5.0, 3.2723206281661987],
    [246.0, 1722.0024418830872, 1352.9902906417847, 7.0, 49.00000047683716, 38.49999952316284, 31.725034820389624],
    [7014.0, 481870.5390405655, 350479.0880584717, 195.0, 13396.839967727661, 9743.256130218506, 10803.51498801526],
    [6582.0, 493870.0552368164, 274125.7513446808, 183.0, 13731.25, 7621.857173919678, 12571.291053204332],
    [2694.0, 20135.571509495378, -23.26910990476607, 75.0, 560.5625, -0.6567281419411302, 286.3048323937692],
    [30.0, 150.0, 150.0, 1.0, 5.0, 5.0, 4.022417962551117],
    [246.0, 1722.029938697815, 1352.8803067207336, 7.0, 49.00000047683716, 38.49999952316284, 35.17415472097127],
    [7914.0, 549876.2452955246, 396750.5581512451, 220.0, 15285.840147018433, 11028.57377243042, 7582.739589358255],
    [6870.0, 517271.2473754883, 286135.00111579895, 191.0, 14381.249927520752, 7955.446592330933, 7134.005877233789],
    [2370.0, 17746.12502257526, -20.92418146133423, 66.0, 494.1875, -0.592050313949585, 245.1481308490038],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1722.0000224113464, 1352.9999732971191, 7.0, 49.00000047683716, 38.49999952316284, 24.307086753954735],
    [8274.0, 571548.2492294312, 415214.43759155273, 230.0, 15887.840256690979, 11541.459312438965, 7881.369566669305],
    [6942.0, 526158.7464199066, 289032.0497665405, 193.0, 14628.12490272522, 8035.920166015625, 7256.471407960369],
    [2226.0, 16684.125023826957, -10.631856143474579, 62.0, 464.6875, -0.30615234375, 230.51427252590656],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1722.0000224113464, 1352.9999732971191, 7.0, 49.00000047683716, 38.49999952316284, 24.307086753954735],
    [7014.0, 481872.23882961273, 350479.1230278015, 195.0, 13396.839967727661, 9743.256130218506, 6645.676448698284],
    [6582.0, 493871.2499771118, 274125.78207969666, 183.0, 13731.25, 7621.857173919678, 6811.564986407757],
    [2694.0, 20135.62502525747, -23.252585439011455, 75.0, 560.5625, -0.6567281419411302, 278.07431207597256],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1722.0000224113464, 1352.9999732971191, 7.0, 49.00000047683716, 38.49999952316284, 24.307086753954735],
    [10110.0, 695320.8867559433, 507979.2516555786, 281.0, 19326.00017261505, 14118.272026062012, 28815.402208790205],
    [10587.0, 810765.8230991364, 438467.2189350128, 267.0, 20191.874361038208, 11135.425252914429, 35479.332722274834],
    [2226.0, 16684.02908719331, -10.644975014030933, 62.0, 464.6875, -0.30615234375, 518.2575385533273],
    [33.0, 165.00000095367432, 165.00000047683716, 1.0, 5.0, 5.0, 8.512725830078125],
    [285.0, 1989.0414509773254, 1565.8342349529266, 8.0, 56.0, 44.00000047683716, 88.60486742262083],
    [10110.0, 695320.9646806717, 507979.2821884155, 281.0, 19326.00017261505, 14118.272026062012, 26832.48937113643],
    [9606.0, 726452.6269435883, 400614.0709037781, 267.0, 20191.874361038208, 11135.425252914429, 28952.911605173802],
    [2226.0, 16684.03566351533, -10.644067995250225, 62.0, 464.6875, -0.30615234375, 482.59400281868875],
    [30.0, 150.00000190734863, 149.99999856948853, 1.0, 5.0, 5.0, 7.345907688140869],
    [282.0, 1974.0075464248657, 1550.9698719978333, 8.0, 56.0, 44.00000047683716, 81.04913365810677],
    [8922.0, 616726.9183721542, 445591.88132858276, 248.0, 17142.840220451355, 12385.289234161377, 27233.79216703182],
    [12594.0, 961686.9637088776, 519936.3300457001, 280.0, 21174.999494552612, 11700.324663162231, 43152.819972451645],
    [2694.0, 20135.46035527438, -23.328288104385123, 75.0, 560.5625, -0.6567281419411302, 599.3933114893734],
    [36.0, 180.00000190734863, 180.0, 1.0, 5.0, 5.0, 9.679544568061829],
    [303.0, 2097.9325108528137, 1660.4128875732422, 8.0, 56.0, 44.00000047683716, 96.16059924572642],
    [18864.0, 1295684.3834767342, 944382.1963348389, 185.0, 12706.846890449524, 9261.375442504883, 90048.52519573753],
    [18354.0, 1382929.2191581726, 764778.5356044769, 180.0, 13562.578125, 7500.388366699219, 96112.76427313685],
    [7032.0, 52619.25073685894, -65.39106989651918, 69.0, 516.3125, -0.6449036598205566, 3658.9077051877975],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4242.000270366669, 3333.000063896179, 6.0, 42.00000190734863, 33.000000953674316, 297.6378302318858],
    [19068.0, 1307225.9682860374, 958190.3367843628, 187.0, 12819.999682426453, 9396.749366760254, 90850.39574328183],
    [18354.0, 1382482.969051361, 765547.9190750122, 180.0, 13558.203125, 7507.931343078613, 96081.76033422351],
    [6318.0, 47353.500665780404, -30.838355094194412, 62.0, 464.6875, -0.30615234375, 3293.0612260103226],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4242.000270366669, 3333.000063896179, 6.0, 42.00000190734863, 33.000000953674316, 297.6378302318858],
    [19476.0, 1337912.3879113197, 973556.8308372498, 191.0, 13120.846934318542, 9547.401271820068, 92982.38415110581],
    [18354.0, 1383311.7191963196, 763879.4547214508, 180.0, 13566.328125, 7491.573848724365, 96139.33907791972],
    [7644.0, 57132.750794496635, -66.5972316339612, 75.0, 560.5625, -0.6567281419411302, 3972.4904016256332],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4242.000270366669, 3333.000063896179, 6.0, 42.00000190734863, 33.000000953674316, 297.6378302318858],
];

#[rustfmt::skip]
const VERSION_TWO_SUMS: [[f64; 7]; 60] = [
    [8238.0, 566965.4478569031, 413696.02780532837, 229.0, 15760.540291786194, 11499.283248901367, 10907.658635274925],
    [6906.0, 521457.2999572754, 287329.27732276917, 192.0, 14497.534616470337, 7988.618309020996, 10820.580596774691],
    [2190.0, 16157.82968223095, 1.645744152367115, 61.0, 450.0625, 0.03515625, 287.37240201979876],
    [30.0, 150.00000095367432, 150.0, 1.0, 5.0, 5.0, 3.6473694443702698],
    [246.0, 1722.018277168274, 1352.9269695281982, 7.0, 49.00000047683716, 38.49999952316284, 33.1542153348272],
    [8238.0, 566965.4505605698, 413696.09885787964, 229.0, 15760.540291786194, 11499.283248901367, 10171.877958485677],
    [6906.0, 521457.49855041504, 287329.2072811127, 192.0, 14497.534616470337, 7988.618309020996, 9590.585286079313],
    [2190.0, 16157.62500795722, 1.6552453488111496, 61.0, 450.0625, 0.03515625, 290.47105626016855],
    [30.0, 149.99999904632568, 150.0, 1.0, 5.0, 5.0, 3.2723206281661987],
    [246.0, 1722.0024418830872, 1352.9902906417847, 7.0, 49.00000047683716, 38.49999952316284, 31.725034820389624],
    [9510.0, 577605.6688652039, 467890.167137146, 274.0, 16152.720414161682, 13488.00390625, 12387.335075518018],
    [6834.0, 503122.07200050354, 283496.58671951294, 190.0, 13988.243354797363, 7882.157321929932, 12732.538843561679],
    [2550.0, 16269.640946756117, 29.103887223172933, 71.0, 453.18826836068183, 0.7961744032800198, 270.1794788227014],
    [30.0, 150.0, 150.0, 1.0, 5.0, 5.0, 4.022417962551117],
    [246.0, 1591.4305481910706, 1320.2304825782776, 7.0, 45.37223958969116, 37.59306001663208, 32.57142394868862],
    [9510.0, 577603.9348974228, 467890.04296875, 274.0, 16152.720414161682, 13488.00390625, 8012.766816995902],
    [6978.0, 522647.61038017273, 290445.30510139465, 194.0, 14530.59334564209, 8075.177257537842, 7208.089609462482],
    [2226.0, 16350.336414426565, -8.271892501506954, 62.0, 455.4155942350626, -0.24059784412384033, 225.9148231920353],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1665.9837384223938, 1338.9959087371826, 7.0, 47.443992614746094, 38.110997676849365, 23.53520884579264],
    [8238.0, 566965.4504852295, 413696.0993041992, 229.0, 15760.540291786194, 11499.283248901367, 7818.220772467208],
    [6906.0, 521457.49611473083, 287329.1829147339, 192.0, 14497.534616470337, 7988.618309020996, 7191.690395702863],
    [2190.0, 16157.625023826957, 1.6552534699440002, 61.0, 450.0625, 0.03515625, 223.25935123860836],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1722.0000224113464, 1352.9999732971191, 7.0, 49.00000047683716, 38.49999952316284, 24.307086753954735],
    [9510.0, 577603.9348974228, 467890.04296875, 274.0, 16152.720414161682, 13488.00390625, 8012.766816995902],
    [6834.0, 503123.0108203888, 283496.58738708496, 190.0, 13988.243354797363, 7882.157321929932, 6939.049863918595],
    [2550.0, 16270.152688542381, 29.051906673121266, 71.0, 453.18826836068183, 0.7961744032800198, 224.80992925016898],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1591.4006328582764, 1320.3501529693604, 7.0, 45.37223958969116, 37.59306001663208, 22.507488851461204],
    [10110.0, 695285.8748235703, 507988.6962623596, 281.0, 19325.027943611145, 14118.534549713135, 28830.73887813263],
    [10587.0, 810751.761095047, 438471.60547065735, 267.0, 20191.483736038208, 11135.547109603882, 35492.963617476424],
    [2190.0, 16157.52926171571, 1.6404930427670479, 61.0, 450.0625, 0.03515625, 514.65742525924],
    [33.0, 165.00000095367432, 165.00000047683716, 1.0, 5.0, 5.0, 8.512725830078125],
    [285.0, 1989.0414509773254, 1565.8342349529266, 8.0, 56.0, 44.00000047683716, 88.60486742262083],
    [10110.0, 695285.9535646439, 507988.72720718384, 281.0, 19325.027943611145, 14118.534549713135, 26846.77070387688],
    [9606.0, 726438.5648479462, 400618.457447052, 267.0, 20191.483736038208, 11135.547109603882, 28964.604554665795],
    [2190.0, 16157.535826593637, 1.6415116265416145, 61.0, 450.0625, 0.03515625, 479.2416297439486],
    [30.0, 150.00000190734863, 149.99999856948853, 1.0, 5.0, 5.0, 7.345907688140869],
    [282.0, 1974.0075464248657, 1550.9698719978333, 8.0, 56.0, 44.00000047683716, 81.04913365810677],
    [11310.0, 703891.8671293259, 556287.4269714355, 324.0, 19660.70875930786, 15943.486221313477, 29957.728737042005],
    [12135.0, 925095.6900482178, 497773.4829826355, 268.0, 20132.349126815796, 11120.420112609863, 41859.15236142988],
    [2550.0, 16270.06454522349, 29.1741987260757, 71.0, 453.18826836068183, 0.7961744032800198, 555.8208503506769],
    [36.0, 180.00000190734863, 180.0, 1.0, 5.0, 5.0, 9.679544568061829],
    [303.0, 1933.9028086662292, 1619.4053859710693, 8.0, 51.73553228378296, 42.933881759643555, 88.83785340314637],
    [23412.0, 1347102.4090662003, 1153425.8513183594, 233.0, 13245.06282043457, 11481.411277770996, 93862.65474731561],
    [18150.0, 1370000.86435318, 756097.1323814392, 178.0, 13435.82954788208, 7415.276571273804, 95214.54595489288],
    [6420.0, 46820.04960481475, -56.598238959908485, 63.0, 459.45758701860905, -0.5587001293897629, 3255.9988482738295],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4046.420572280884, 3284.105136871338, 6.0, 40.08255386352539, 32.520638942718506, 284.0496148215493],
    [19068.0, 1307162.2183318138, 958207.5509338379, 187.0, 12819.374682426453, 9396.918132781982, 90845.96666902422],
    [18354.0, 1382414.7911262512, 765571.6121063232, 180.0, 13557.534713745117, 7508.163627624512, 96077.0234993374],
    [6216.0, 45861.75065815101, 3.9751300513744354, 61.0, 450.0625, 0.03515625, 3189.4194873571396],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4242.000270366669, 3333.000063896179, 6.0, 42.00000190734863, 33.000000953674316, 297.6378302318858],
    [23412.0, 1347102.4090662003, 1153425.8513183594, 233.0, 13245.06282043457, 11481.411277770996, 93862.65474731561],
    [18558.0, 1381788.985502243, 770397.9582366943, 182.0, 13551.399362564087, 7555.4807472229, 96033.54463002802],
    [7236.0, 46180.579185139635, 81.59889449586626, 71.0, 453.18826836068183, 0.7961744032800198, 3211.5706030855617],
    [96.0, 480.00001287460327, 479.99999475479126, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 3937.5171308517456, 3256.879241466522, 6.0, 39.014873027801514, 32.25371837615967, 276.4833721626994],
];

#[rustfmt::skip]
const VERSION_ONE_SUMS: [[f64; 7]; 60] = [
    [8202.0, 563831.1806468964, 412279.42448425293, 228.0, 15673.474672317505, 11459.933464050293, 11190.461715672163],
    [6978.0, 521546.2699146271, 290276.4579105377, 194.0, 14500.006618499756, 8070.482538223267, 10921.67687936678],
    [2190.0, 15890.427486360073, 4.427759200334577, 61.0, 442.625, 0.1025390625, 290.2673390097916],
    [60.0, 300.00000190734863, 299.99999809265137, 1.0, 5.0, 5.0, 4.068920314311981],
    [246.0, 1722.0141196250916, 1352.943525314331, 7.0, 49.0, 38.5, 24.96525147321472],
    [8202.0, 563831.0882329941, 412279.50704956055, 228.0, 15673.474672317505, 11459.933464050293, 9996.468002464282],
    [6978.0, 521546.51355552673, 290276.2579231262, 194.0, 14500.006618499756, 8070.482538223267, 8551.24419095373],
    [2190.0, 15890.250597298145, 4.437050133943586, 61.0, 442.625, 0.1025390625, 279.74823309481144],
    [30.0, 150.00000095367432, 150.0, 1.0, 5.0, 5.0, 3.1889763474464417],
    [246.0, 1722.0038871765137, 1352.984459400177, 7.0, 49.0, 38.5, 30.63751180766613],
    [9540.0, 577360.0498065948, 470332.48179244995, 275.0, 16147.555093765259, 13564.179470062256, 13283.69068449053],
    [7077.0, 521169.6738986969, 293703.1832332611, 194.0, 14332.49743270874, 8051.002380371094, 14330.815411180383],
    [2550.0, 16000.263882925734, 29.78371894726297, 71.0, 445.69188950397074, 0.8046759255230427, 281.7674924730111],
    [60.0, 300.0000009536743, 300.0, 1.0, 5.0, 5.0, 4.948864281177521],
    [282.0, 1940.1784563064575, 1542.5256276130676, 8.0, 55.06038856506348, 43.76509714126587, 5.270646649046785],
    [9540.0, 577357.983373642, 470332.3632621765, 275.0, 16147.555093765259, 13564.179470062256, 8010.204525646366],
    [7014.0, 525769.784860611, 292090.4996623993, 195.0, 14617.320413589478, 8120.877107620239, 7251.111728670692],
    [2226.0, 16081.647547096014, -6.79967512562871, 62.0, 447.94159784913063, -0.20971271395683289, 222.20725016766008],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1725.9729866981506, 1353.9932403564453, 7.0, 49.110360622406006, 38.52759027481079, 24.36183252693229],
    [8202.0, 563831.088186264, 412279.50704956055, 228.0, 15673.474672317505, 11459.933464050293, 7775.030772384649],
    [6978.0, 521546.4882450104, 290276.2951965332, 194.0, 14500.006618499756, 8070.482538223267, 7192.916696240595],
    [2190.0, 15890.250024050474, 4.441393494606018, 61.0, 442.625, 0.1025390625, 219.56988272070885],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [246.0, 1722.0000066757202, 1352.9999933242798, 7.0, 49.0, 38.5, 24.3070867061615],
    [9540.0, 577357.983373642, 470332.3632621765, 275.0, 16147.555093765259, 13564.179470062256, 8010.204525646366],
    [6978.0, 515516.15756988525, 289575.0095100403, 194.0, 14332.49743270874, 8051.002380371094, 7109.82158801405],
    [2550.0, 16000.658047761768, 29.71831343625672, 71.0, 445.69188950397074, 0.8046759255230427, 221.09125311032585],
    [30.0, 150.00000095367432, 149.99999904632568, 1.0, 5.0, 5.0, 2.4803149700164795],
    [282.0, 1940.1739926338196, 1542.5434846878052, 8.0, 55.06038856506348, 43.76509714126587, 27.313421202570225],
    [10941.0, 752921.9804201126, 550007.6908493042, 282.0, 19436.084901809692, 14168.627334594727, 33475.30616989577],
    [12951.0, 1016969.6893234253, 531673.9479637146, 269.0, 20288.246614456177, 11220.134586334229, 46617.26927671257],
    [2283.0, 16424.834930628538, 1.8671121687068535, 61.0, 442.625, 0.1025390625, 569.1551107428968],
    [75.0, 375.00000190734863, 375.0000014305115, 1.0, 5.0, 5.0, 12.271312475204468],
    [318.0, 2226.007022857666, 1748.971758365631, 9.0, 62.999999046325684, 49.49999952316284, 33.283016819544116],
    [10146.0, 699284.0499572754, 509792.07191848755, 282.0, 19436.084901809692, 14168.627334594727, 26541.90870627697],
    [9678.0, 729922.1833400726, 403663.6137237549, 269.0, 20288.246614456177, 11220.134586334229, 23057.616236307018],
    [2190.0, 15890.119101956487, 4.420395620167241, 61.0, 442.625, 0.1025390625, 451.27183844707906],
    [60.0, 300.0000014305115, 299.9999985694885, 1.0, 5.0, 5.0, 7.086614370346069],
    [318.0, 2226.001045227051, 1748.9956769943237, 9.0, 62.999999046325684, 49.49999952316284, 21.48677401532342],
    [13347.0, 864935.3439874649, 657998.0747909546, 326.0, 19826.51377105713, 16062.591796875, 39384.242494706436],
    [18312.0, 1442835.5069637299, 745992.0410480499, 270.0, 20231.445316314697, 11206.379989624023, 70793.93933582914],
    [2880.0, 17956.85880954936, 32.116691849892945, 71.0, 445.69188950397074, 0.8046759255230427, 694.2141795474948],
    [93.0, 465.00000381469727, 465.0000014305115, 1.0, 5.0, 5.0, 17.456010580062866],
    [318.0, 2198.334442615509, 1742.0281529426575, 9.0, 62.23115015029907, 49.307785987854004, 17.78228251980785],
    [23610.0, 1365679.1616792679, 1164413.3030319214, 235.0, 13427.776081085205, 11592.072570800781, 95157.47413943893],
    [18252.0, 1383224.6051139832, 760916.0973148346, 179.0, 13565.474061965942, 7462.5213260650635, 96133.28666234577],
    [6420.0, 46057.20659161756, -53.95758020412177, 63.0, 451.9750574603677, -0.5363440215587616, 3202.973044995883],
    [96.0, 480.00001287460327, 479.9999942779541, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4310.423787355423, 3350.1059188842773, 6.0, 42.67082071304321, 33.16770553588867, 302.3916614330292],
    [19068.0, 1317134.1999058723, 958024.1593894958, 187.0, 12917.139207839966, 9395.120178222656, 91538.78741372532],
    [18252.0, 1380319.7334032059, 761440.9967670441, 179.0, 13536.994930267334, 7467.667398452759, 95931.46603160548],
    [6216.0, 45103.50067302237, 11.20846575498581, 61.0, 442.625, 0.1025390625, 3136.7127912044525],
    [96.0, 480.00001287460327, 479.9999942779541, 1.0, 5.0, 5.0, 35.43307304382324],
    [708.0, 4956.0000872612, 3893.9999618530273, 7.0, 49.0, 38.5, 347.2441158294678],
    [23610.0, 1365679.1616792679, 1164413.3030319214, 235.0, 13427.776081085205, 11592.072570800781, 95157.47413943893],
    [18558.0, 1381637.5117359161, 770287.4384040833, 182.0, 13549.914323806763, 7554.397220611572, 96023.02079459837],
    [7236.0, 45416.32353011916, 82.82638853421668, 71.0, 445.69188950397074, 0.8046759255230427, 3158.4466551667583],
    [96.0, 480.00001287460327, 479.9999942779541, 1.0, 5.0, 5.0, 35.43307304382324],
    [606.0, 4110.955769538879, 3300.2388257980347, 6.0, 40.71525192260742, 32.6788125038147, 288.5332990742827],
];

#[test]
fn the_highlighter_is_one_wide_width() {
    let stroke = finished(InkPenKind::Highlighter, &timed_line(60, 0.6, 800.0));
    let width = style(InkPenKind::Highlighter).width;
    assert!(width > 3.0 * style(InkPenKind::Ball).width);
    for knot in stroke.kept() {
        assert!((knot.r - 0.5 * width).abs() < 1e-5, "a highlighter knot {} wide, not {width}", 2.0 * knot.r);
    }
}
