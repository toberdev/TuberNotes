//! Which of the newest samples are averaged for a guide point, and their mean
//! (behavior.md, section 4).

use crate::pen::FEWEST_AVERAGED;

/// `D₁`: places closer together than this are too close to tell apart.
pub(crate) const TOO_CLOSE: f32 = 0.2;
/// `T₁`: the Pencil's time between samples.
const SAMPLE_TIME: f64 = 1.0 / 240.0;
/// `Tₐ`: the time allowed for each sample averaged.
const TIME_ALLOWED: f64 = 1.0 / 120.0;
/// The least speed, so that nothing is divided by 0.
const LEAST_SPEED: f64 = 0.001;

/// Where and when a sample was.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Moment {
    pub x: f32,
    pub y: f32,
    /// Seconds since the stroke began.
    pub t: f64,
}

/// The mean place of the newest `count` samples. The sums are exact, as every
/// place is a whole number of 1/1024 points.
pub(crate) fn mean_of_newest(samples: &[Moment], count: usize) -> (f32, f32) {
    let newest = &samples[samples.len() - count..];
    let (x, y) = newest.iter().fold((0.0, 0.0), |(x, y), s| {
        (x + f64::from(s.x), y + f64::from(s.y))
    });
    ((x / count as f64) as f32, (y / count as f64) as f32)
}

/// How many of the newest samples version 3 averages when it may take `most`:
/// all of them, but past the first few only while they are close in time.
///
/// Two times can be exactly as far apart as is allowed. Rounding then decides,
/// and strokes already written look as they do because of which way it falls, so
/// this has to stay a comparison of seconds in double precision.
pub(crate) fn close_in_time(samples: &[Moment], most: usize) -> usize {
    let Some(newest) = samples.last() else {
        return 0;
    };
    let most = most.min(samples.len());
    let allowed = most as f64 * TIME_ALLOWED;
    let sure = most.min(FEWEST_AVERAGED);
    sure + samples
        .iter()
        .rev()
        .take(most)
        .skip(sure)
        .take_while(|s| newest.t - s.t <= allowed)
        .count()
}

/// How many of the newest samples version 4 averages at a pen's `speed`: those
/// within a stretch of time, longer for a slow pen [7]. `size` is `N`.
pub(crate) fn within_stretch(samples: &[Moment], size: usize, speed: f64) -> usize {
    let Some(newest) = samples.last() else {
        return 0;
    };
    let size = size as f64;
    let stretch = (size * f64::from(TOO_CLOSE) / speed.max(LEAST_SPEED))
        .clamp(size * SAMPLE_TIME, size * TIME_ALLOWED);
    let most = (stretch / SAMPLE_TIME).round() as usize;
    let oldest = stretch - SAMPLE_TIME / 2.0;
    1 + samples
        .iter()
        .rev()
        .take(most)
        .skip(1)
        .take_while(|s| newest.t - s.t <= oldest)
        .count()
}
