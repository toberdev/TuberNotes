//! Distances, and the places the engine is asked about.

/// A triangle's corner, in page points.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct InkVertex {
    pub x: f32,
    pub y: f32,
}

/// A place on a line and the line's half-width there, in page points.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct InkKnot {
    pub x: f32,
    pub y: f32,
    pub r: f32,
}

impl InkKnot {
    /// The knot a share `u` of the way from this one to `to`, width and all.
    /// Exactly this one at 0, and where both are the same.
    pub(crate) fn toward(self, to: InkKnot, u: f32) -> InkKnot {
        InkKnot {
            x: self.x + (to.x - self.x) * u,
            y: self.y + (to.y - self.y) * u,
            r: self.r + (to.r - self.r) * u,
        }
    }

    pub(crate) fn distance(self, to: InkKnot) -> f32 {
        distance(self.x, self.y, to.x, to.y)
    }
}

/// One move of an eraser: a disc of `radius` swept from a to b. Only its type
/// lives here.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkSweep {
    pub ax: f32,
    pub ay: f32,
    pub bx: f32,
    pub by: f32,
    pub radius: f32,
}

pub(crate) fn distance(ax: f32, ay: f32, bx: f32, by: f32) -> f32 {
    let (dx, dy) = (bx - ax, by - ay);
    (dx * dx + dy * dy).sqrt()
}

/// How far the place p is from the straight line between a and b, ends included.
pub(crate) fn distance_to_segment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32) -> f32 {
    let (dx, dy) = (bx - ax, by - ay);
    let square = dx * dx + dy * dy;
    if square == 0.0 {
        return distance(px, py, ax, ay);
    }
    let along = (((px - ax) * dx + (py - ay) * dy) / square).clamp(0.0, 1.0);
    distance(px, py, ax + dx * along, ay + dy * along)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_place_is_as_far_from_a_segment_as_from_its_nearest_point() {
        assert_eq!(distance_to_segment(5.0, 3.0, 0.0, 0.0, 10.0, 0.0), 3.0);
        assert_eq!(distance_to_segment(13.0, 4.0, 0.0, 0.0, 10.0, 0.0), 5.0);
        assert_eq!(distance_to_segment(-3.0, -4.0, 0.0, 0.0, 10.0, 0.0), 5.0);
        assert_eq!(distance_to_segment(3.0, 4.0, 0.0, 0.0, 0.0, 0.0), 5.0);
    }
}
