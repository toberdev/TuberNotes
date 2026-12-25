//! The triangles a line is handed over as: discs, and the joins between them
//! (behavior.md, section 8, "Two lists of triangles").

use crate::geometry::{InkKnot, InkVertex};
use std::f32::consts::TAU;
use std::sync::LazyLock;

/// `U`: sides of a disc for each point of half-width, and the fewest and most.
const SIDES_PER_POINT: f32 = 6.0;
const FEWEST_SIDES: usize = 10;
const MOST_SIDES: usize = 32;

/// Centres closer than this need no join.
const SAME_PLACE: f32 = 0.000001;

/// The rim of a disc of radius 1 for every number of sides, from +x toward +y,
/// the first corner again at the end.
static RIMS: LazyLock<Vec<Vec<InkVertex>>> = LazyLock::new(|| {
    let rim = |sides: usize| {
        (0..=sides)
            .map(|corner| {
                let angle = TAU * (corner % sides) as f32 / sides as f32;
                InkVertex {
                    x: angle.cos(),
                    y: angle.sin(),
                }
            })
            .collect()
    };
    (FEWEST_SIDES..=MOST_SIDES).map(rim).collect()
});

/// Adds the disc at `at`: a triangle for each side, from the centre.
pub(crate) fn disc(at: InkKnot, out: &mut Vec<InkVertex>) {
    let sides = ((at.r * SIDES_PER_POINT).ceil() as usize).clamp(FEWEST_SIDES, MOST_SIDES);
    let rim = &RIMS[sides - FEWEST_SIDES];
    let corner = |on: InkVertex| InkVertex {
        x: at.x + at.r * on.x,
        y: at.y + at.r * on.y,
    };
    out.extend(rim.windows(2).flat_map(|side| {
        [
            InkVertex { x: at.x, y: at.y },
            corner(side[0]),
            corner(side[1]),
        ]
    }));
}

/// Adds the two triangles that join the disc `a` to the disc `b` after it.
/// Left is 90 degrees from the way of travel, turning from +x toward +y.
pub(crate) fn join(a: InkKnot, b: InkKnot, out: &mut Vec<InkVertex>) {
    let far = a.distance(b);
    if far < SAME_PLACE {
        return;
    }
    let (left_x, left_y) = (-(b.y - a.y) / far, (b.x - a.x) / far);
    let side = |at: InkKnot, r: f32| InkVertex {
        x: at.x + left_x * r,
        y: at.y + left_y * r,
    };
    let (a_left, a_right) = (side(a, a.r), side(a, -a.r));
    let (b_left, b_right) = (side(b, b.r), side(b, -b.r));
    out.extend_from_slice(&[a_left, a_right, b_left, b_left, a_right, b_right]);
}

/// Carries a line on to its next disc, joined to the one before if there is one.
pub(crate) fn carry_on(before: &mut Option<InkKnot>, next: InkKnot, out: &mut Vec<InkVertex>) {
    if let Some(before) = *before {
        join(before, next, out);
    }
    disc(next, out);
    *before = Some(next);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn knot(x: f32, y: f32, r: f32) -> InkKnot {
        InkKnot { x, y, r }
    }

    fn sides(r: f32) -> usize {
        let mut out = Vec::new();
        disc(knot(3.0, 4.0, r), &mut out);
        out.len() / 3
    }

    #[test]
    fn a_disc_has_six_sides_a_point_of_half_width_from_10_to_32() {
        assert_eq!(
            [0.1, 1.5, 2.0, 2.01, 5.0, 40.0].map(sides),
            [10, 10, 12, 13, 30, 32]
        );
    }

    #[test]
    fn a_disc_is_a_closed_fan_from_plus_x_toward_plus_y() {
        let mut out = Vec::new();
        disc(knot(3.0, 4.0, 2.0), &mut out);
        assert_eq!(out[1], InkVertex { x: 5.0, y: 4.0 });
        assert!(out[2].y > 4.0);
        assert_eq!(out[out.len() - 1], out[1]);
        for (i, triangle) in out.as_chunks::<3>().0.iter().enumerate() {
            assert_eq!(triangle[0], InkVertex { x: 3.0, y: 4.0 });
            assert!((distance(triangle[1]) - 2.0).abs() < 1e-6);
            if i > 0 {
                assert_eq!(triangle[1], out[3 * i - 1]);
            }
        }
        fn distance(v: InkVertex) -> f32 {
            (v.x - 3.0).hypot(v.y - 4.0)
        }
    }

    #[test]
    fn a_join_is_as_wide_at_each_end_as_the_disc_there() {
        let mut out = Vec::new();
        join(knot(0.0, 0.0, 1.0), knot(10.0, 0.0, 3.0), &mut out);
        // Going toward +x, left is toward +y.
        let corner = |x: f32, y: f32| InkVertex { x, y };
        let (a_left, a_right, b_left, b_right) = (
            corner(0.0, 1.0),
            corner(0.0, -1.0),
            corner(10.0, 3.0),
            corner(10.0, -3.0),
        );
        assert_eq!(out, [a_left, a_right, b_left, b_left, a_right, b_right]);
    }

    #[test]
    fn discs_in_one_place_are_not_joined() {
        let mut out = Vec::new();
        join(knot(5.0, 5.0, 1.0), knot(5.0, 5.0, 2.0), &mut out);
        assert!(out.is_empty());
    }
}
