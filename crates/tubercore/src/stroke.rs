//! A stroke: samples in, settled and moving triangles out.
//!
//! The stroke's line is a list of knots. The first ones are the guide points
//! made so far, which never move again. After them come, for one frame at a
//! time, the points that carry the line on to the nib, and the prediction. The
//! curve through the knots is made a piece at a time, and a piece settles once
//! nothing to come can change any knot it depends on.

use crate::average::{Moment, TOO_CLOSE, close_in_time, mean_of_newest, within_stretch};
use crate::curve::Curve;
use crate::geometry::{InkKnot, InkVertex, distance};
use crate::dash::Walk;
use crate::pen::{FEWEST_AVERAGED, InkPenStyle, Smoothing, Version};
use crate::record::{InkPoint, POSITION_UNITS, TIME_UNITS};
use std::f64::consts::TAU;

/// `D₂`: the closest two of version 4's guide points come.
const CLOSEST_GUIDES: f32 = 0.1;
/// `Z`: how many samples fewer version 4 averages at each step to the nib.
const FEWER_EACH_STEP: usize = 3;
/// `L_tap`: a shorter line is a tap.
const TAP_LENGTH: f64 = 1.0;
/// `H`: how many samples an estimated force is waited for.
const LONGEST_WAIT: usize = 64;
/// `V_max`: a faster pen is taken for a wrong time. Points a second.
const FASTEST: f64 = 5000.0;
/// `T_v`: how slowly the filter's speed follows the pen's, in seconds.
const SPEED_SETTLING: f64 = 0.04;
/// `R`: the share of the way version 1's thinning speed goes to each new speed.
const THINNING_FOLLOW: f64 = 0.3;

/// What the Pencil sends: a place in page points, a time in seconds, a force
/// from 0 to 1 and angles in radians.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkSample {
    pub x: f32,
    pub y: f32,
    pub t: f64,
    pub force: f32,
    pub altitude: f32,
    pub azimuth: f32,
    pub roll: f32,
}

/// The widths at one sample in use (section 3).
#[derive(Clone, Copy, Debug)]
struct Widths {
    /// Everything but the force part, which may come late.
    unpressed: f32,
    /// `w`, the width this sample asks for.
    own: f32,
    /// `b`, smoothed.
    smooth: f32,
}

/// The first prediction, as it is drawn.
#[derive(Clone, Copy, Debug)]
struct Prediction {
    x: f32,
    y: f32,
    /// The newest smoothed width when it was given, which it keeps.
    width: f32,
}

pub struct InkStroke {
    style: InkPenStyle,
    curve: Curve,
    finished: bool,

    /// The time of the first sample.
    start: Option<f64>,
    /// Every sample, as the page keeps it, and whether its force is an estimate
    /// that has not been replaced.
    kept: Vec<InkPoint>,
    estimated: Vec<bool>,

    /// The samples in use: where they were, which kept sample each is, and the
    /// widths there. One entry each in all three.
    used: Vec<Moment>,
    numbers: Vec<usize>,
    widths: Vec<Widths>,
    /// The first sample in use whose force may still change.
    first_waiting: usize,
    /// The newest sample, when it was too close to the last one in use.
    left_out: Option<(f32, f32)>,
    /// The filter's speed, and the one that thins version 1's line.
    speed: f64,
    thinning_speed: f64,
    /// The nib part of the newest sample's width, and the place version 4 reads
    /// the way the pen moves from.
    nib_part: f32,
    way_from: (f32, f32),
    /// How many samples were averaged at the newest one.
    averaged: usize,
    prediction: Option<Prediction>,

    /// For each guide point, the sample in use it was made at.
    guides: Vec<usize>,
    /// The guide points, then this frame's points on to the nib.
    line: Vec<InkKnot>,
    /// How far along the line each of its knots is.
    along: Vec<f64>,

    /// The first disc has settled, and so many of the curve's pieces.
    begun: bool,
    settled_pieces: usize,
    /// Where the settled ink ends, for what comes to go on from.
    settled_end: Walk,
    settled: Vec<InkVertex>,
    moving: Vec<InkVertex>,
    /// Something came since the triangles were last made.
    stale: bool,
}

// MARK: What comes in (section 2)

impl InkStroke {
    pub fn new(style: InkPenStyle) -> InkStroke {
        InkStroke {
            curve: Curve::new(style.kind, style.version),
            style,
            finished: false,
            start: None,
            kept: Vec::new(),
            estimated: Vec::new(),
            used: Vec::new(),
            numbers: Vec::new(),
            widths: Vec::new(),
            first_waiting: 0,
            left_out: None,
            speed: 0.0,
            thinning_speed: 0.0,
            nib_part: 1.0,
            way_from: (0.0, 0.0),
            averaged: 0,
            prediction: None,
            guides: Vec::new(),
            line: Vec::new(),
            along: Vec::new(),
            begun: false,
            settled_pieces: 0,
            settled_end: Walk::new(style.line, style.width),
            settled: Vec::new(),
            moving: Vec::new(),
            stale: false,
        }
    }

    /// Adds samples whose forces are all final.
    pub fn add(&mut self, samples: &[InkSample]) {
        self.assert_open("a sample");
        for sample in samples {
            self.add_sample(sample, false);
        }
    }

    /// Adds samples, each marked if its force is an estimate and the final one
    /// is still to come.
    pub fn add_expecting(&mut self, samples: &[InkSample], estimated: &[bool]) {
        self.assert_open("a sample");
        assert_eq!(
            samples.len(),
            estimated.len(),
            "every sample is an estimate or not"
        );
        for (sample, &estimated) in samples.iter().zip(estimated) {
            self.add_sample(sample, estimated);
        }
    }

    /// Adds samples a page kept, to draw their stroke again.
    pub fn add_points(&mut self, points: &[InkPoint]) {
        self.assert_open("a sample");
        for &point in points {
            self.add_point(point, false);
        }
    }

    /// The final force of a sample, by its number among all of them from 0.
    /// Ignored if the sample's force was final already, or was waited for too long.
    pub fn update_force(&mut self, number: usize, force: f32) {
        self.assert_open("a force");
        assert!(
            number < self.kept.len(),
            "a force for sample {number} of {}",
            self.kept.len()
        );
        let used = self.numbers.binary_search(&number);
        // What has come since, counted over the samples of the same sort.
        let since = match used {
            Ok(at) => self.used.len() - 1 - at,
            Err(_) => self.kept.len() - 1 - number,
        };
        if !std::mem::take(&mut self.estimated[number]) || since >= LONGEST_WAIT {
            return;
        }
        self.kept[number].force = InkPoint::quantize_force(force);
        if let Ok(at) = used {
            self.press(at);
            self.stale = true;
        }
    }

    /// Replaces the last predictions. Only the first is drawn.
    pub fn predict(&mut self, predictions: &[InkSample]) {
        self.assert_open("a prediction");
        self.prediction = None;
        self.stale = true;
        let (Some(start), Some(nib), Some(widths)) =
            (self.start, self.used.last(), self.widths.last())
        else {
            return;
        };
        let Some(first) = predictions
            .first()
            .filter(|p| p.x.is_finite() && p.y.is_finite())
        else {
            return;
        };
        let (x, y) = place(&InkPoint::quantize(first, start));
        if distance(nib.x, nib.y, x, y) >= TOO_CLOSE {
            self.prediction = Some(Prediction {
                x,
                y,
                width: widths.smooth,
            });
        }
    }

    /// The pen lifted: the line gets its end, and all of it settles.
    pub fn finish(&mut self) {
        if self.finished {
            return;
        }
        self.finished = true;
        self.stale = false;
        self.moving.clear();
        self.prediction = None;
        if !self.used.is_empty() {
            self.settle_all();
        }
    }

    fn assert_open(&self, what: &str) {
        assert!(!self.finished, "{what} after the stroke finished");
    }

    fn add_sample(&mut self, sample: &InkSample, estimated: bool) {
        assert!(
            sample.x.is_finite() && sample.y.is_finite(),
            "a sample at no place"
        );
        let start = *self.start.get_or_insert(sample.t);
        self.add_point(InkPoint::quantize(sample, start), estimated);
    }

    fn add_point(&mut self, point: InkPoint, estimated: bool) {
        assert!(
            !estimated || self.style.version > Version::One,
            "version 1 is never drawn with estimated forces"
        );
        let number = self.kept.len();
        self.kept.push(point);
        self.estimated.push(estimated);
        self.stale = true;

        let (x, y) = place(&point);
        let t = f64::from(point.t) / TIME_UNITS;
        let before = self.used.last().copied();
        if let Some(before) = before
            && self.style.version < Version::Four
            && distance(before.x, before.y, x, y) < TOO_CLOSE
        {
            self.left_out = Some((x, y));
            return;
        }
        self.left_out = None;
        self.used.push(Moment { x, y, t });
        self.numbers.push(number);

        let mut passed = 0.0;
        if let Some(before) = before {
            passed = (t - before.t).max(0.0);
            self.follow_speed(f64::from(distance(before.x, before.y, x, y)), passed);
            self.turn_nib(before, x, y);
        } else {
            self.way_from = (x, y);
        }
        let thinned = 1.0 + self.style.thinning * self.thinning_speed as f32 / 1000.0;
        self.widths.push(Widths {
            unpressed: self.style.width * self.nib_part / thinned,
            own: 0.0,
            smooth: 0.0,
        });
        self.press(self.used.len() - 1);
        self.add_guide(passed);
    }
}

/// A kept sample's place, in page points.
fn place(point: &InkPoint) -> (f32, f32) {
    (
        (f64::from(point.x) / POSITION_UNITS) as f32,
        (f64::from(point.y) / POSITION_UNITS) as f32,
    )
}

/// The share of the way an exponential filter goes in the time `passed` when it
/// settles in the time `settling` [5]. No time, no way.
fn filter_share(passed: f64, settling: f64) -> f64 {
    1.0 - (-passed / settling).exp()
}

// MARK: Speed and width (section 3)

impl InkStroke {
    /// Reads the pen's speed. With no time passed there is none to read.
    fn follow_speed(&mut self, far: f64, passed: f64) {
        if passed > 0.0 {
            let speed = (far / passed).min(FASTEST);
            self.speed += (speed - self.speed) * filter_share(passed, SPEED_SETTLING);
            self.thinning_speed += (speed - self.thinning_speed) * THINNING_FOLLOW;
        }
    }

    /// Reads the nib part of the width at a new sample at (x, y), from the way
    /// the pen came: from the sample before or, in version 4, from the last place
    /// far enough away to tell. Until there is one it stays as it was.
    fn turn_nib(&mut self, before: Moment, x: f32, y: f32) {
        if self.style.version < Version::Four {
            self.way_from = (before.x, before.y);
        }
        let (from_x, from_y) = self.way_from;
        if distance(from_x, from_y, x, y) >= TOO_CLOSE {
            self.way_from = (x, y);
            self.nib_part = self.style.nib_part(x - from_x, y - from_y);
        }
    }

    /// Works out the widths that follow from the force of the sample in use `at`:
    /// its own, and the smoothed ones it has a part in.
    fn press(&mut self, at: usize) {
        let force = f32::from(self.kept[self.numbers[at]].force) / f32::from(u16::MAX);
        self.widths[at].own = self.widths[at].unpressed * self.style.pressure.part(force);
        if self.style.version == Version::One {
            // Exponential smoothing [5]. No force comes late here, so `at` is the newest.
            let own = self.widths[at].own;
            let last = if at == 0 {
                own
            } else {
                self.widths[at - 1].smooth
            };
            self.widths[at].smooth = last + self.style.width_follow * (own - last);
            return;
        }
        for i in at..self.widths.len().min(at + FEWEST_AVERAGED) {
            let newest = &self.widths[(i + 1).saturating_sub(FEWEST_AVERAGED)..=i];
            let mean = newest.iter().map(|w| w.own).sum::<f32>() / newest.len() as f32;
            self.widths[i].smooth = mean;
        }
    }
}

// MARK: The guide points (section 4)

impl InkStroke {
    /// Makes the newest sample's guide point, `passed` seconds after the one before.
    fn add_guide(&mut self, passed: f64) {
        self.line.truncate(self.guides.len());
        self.along.truncate(self.guides.len());
        let last = self.line.last().copied();
        let (x, y) = match self.style.smoothing {
            Smoothing::Filter(cutoff) => {
                self.averaged = self.used.len().min(FEWEST_AVERAGED);
                let (x, y) = mean_of_newest(&self.used, self.averaged);
                match (cutoff, last) {
                    (Some(cutoff), Some(last)) => {
                        let share = filter_share(passed, 1.0 / (TAU * cutoff.at(self.speed)));
                        let toward = |from: f32, to: f32| {
                            (f64::from(from) + (f64::from(to) - f64::from(from)) * share) as f32
                        };
                        (toward(last.x, x), toward(last.y, y))
                    }
                    _ => (x, y),
                }
            }
            Smoothing::Count(most) => {
                self.averaged = close_in_time(&self.used, most);
                mean_of_newest(&self.used, self.averaged)
            }
            Smoothing::Stretch(size) => {
                self.averaged = within_stretch(&self.used, size, self.speed);
                let (x, y) = mean_of_newest(&self.used, self.averaged);
                if last.is_some_and(|last| distance(last.x, last.y, x, y) < CLOSEST_GUIDES) {
                    return;
                }
                (x, y)
            }
        };
        self.push_knot(x, y, self.widths[self.used.len() - 1].smooth);
        self.guides.push(self.used.len() - 1);
    }

    /// Adds a knot to the end of the line, its width not yet tapered.
    fn push_knot(&mut self, x: f32, y: f32, width: f32) {
        let along = match (self.line.last(), self.along.last()) {
            (Some(last), Some(along)) => along + f64::from(distance(last.x, last.y, x, y)),
            _ => 0.0,
        };
        self.line.push(InkKnot {
            x,
            y,
            r: width / 2.0,
        });
        self.along.push(along);
    }
}

// MARK: On to the nib (section 5)

impl InkStroke {
    /// Carries the line on from the last guide point to the pen.
    fn reach_nib(&mut self) {
        let newest = self.used.len() - 1;
        let nib = self.used[newest];
        let width = self.widths[newest].smooth;
        match self.style.version {
            Version::One | Version::Two => {
                for i in self.first_untrailed()..=newest {
                    self.push_knot(self.used[i].x, self.used[i].y, self.widths[i].smooth);
                }
            }
            Version::Three => {
                for most in (1..self.averaged).rev() {
                    let (x, y) = mean_of_newest(&self.used, close_in_time(&self.used, most));
                    if !self.ends_at(x, y) {
                        self.push_knot(x, y, width);
                    }
                }
            }
            Version::Four => {
                let mut count = self.averaged;
                while count > FEWER_EACH_STEP + 1 {
                    count -= FEWER_EACH_STEP;
                    let (x, y) = mean_of_newest(&self.used, count);
                    if self.gap_to(x, y) > CLOSEST_GUIDES {
                        self.push_knot(x, y, width);
                    }
                }
                if !self.ends_at(nib.x, nib.y) {
                    self.push_knot(nib.x, nib.y, width);
                }
            }
        }
        if self.style.version > Version::One
            && let Some((x, y)) = self.left_out
            && !self.ends_at(x, y)
        {
            self.push_knot(x, y, width);
        }
    }

    /// Versions 1 and 2: the first of the newest samples that the line goes
    /// through on its way to the nib. They are as many as are, along the samples,
    /// a shorter way than the straight one from the last guide point.
    fn first_untrailed(&self) -> usize {
        let newest = self.used.len() - 1;
        let gap = self.gap_to(self.used[newest].x, self.used[newest].y);
        if gap < TOO_CLOSE {
            let alone = self.style.version == Version::Two && gap > 0.0;
            return if alone { newest } else { newest + 1 };
        }
        let mut first = newest;
        let mut way = 0.0;
        while first > 1 {
            let (a, b) = (self.used[first - 1], self.used[first]);
            way += distance(a.x, a.y, b.x, b.y);
            if way >= gap {
                break;
            }
            first -= 1;
        }
        first
    }

    fn gap_to(&self, x: f32, y: f32) -> f32 {
        self.line
            .last()
            .map_or(f32::INFINITY, |end| distance(end.x, end.y, x, y))
    }

    fn ends_at(&self, x: f32, y: f32) -> bool {
        self.line.last().is_some_and(|end| (end.x, end.y) == (x, y))
    }
}

// MARK: The ends, and what has settled (sections 6 and 8)

impl InkStroke {
    /// The first knot whose width a piece still to settle shows. The curve's
    /// pieces are counted so that it has the piece's own number.
    fn first_open_knot(&self) -> usize {
        self.settled_pieces
    }

    /// Lays out the line as it is now, but for the tapers: the guide points not
    /// yet settled with the widths as they are now, then on to the nib.
    fn lay_out(&mut self) {
        self.line.truncate(self.guides.len());
        self.along.truncate(self.guides.len());
        for i in self.first_open_knot()..self.guides.len() {
            self.line[i].r = self.widths[self.guides[i]].smooth / 2.0;
        }
        self.reach_nib();
    }

    fn taper_start(&mut self) {
        for i in self.first_open_knot()..self.line.len() {
            self.line[i].r *= self.style.taper(self.along[i], self.style.taper_start);
        }
    }

    /// The first guide points the end taper never touches.
    fn untapered(&self) -> usize {
        if self.style.version == Version::One {
            1
        } else {
            2
        }
    }

    fn taper_end(&mut self) {
        let length = self.along.last().copied().unwrap_or(0.0);
        for i in self.first_open_knot().max(self.untapered())..self.line.len() {
            self.line[i].r *= self
                .style
                .taper(length - self.along[i], self.style.taper_end);
        }
    }

    /// Makes both lists of triangles again, if anything came since the last time.
    fn refresh(&mut self) {
        if !std::mem::take(&mut self.stale) || self.used.is_empty() {
            return;
        }
        self.lay_out();
        if let Some(Prediction { x, y, width }) = self.prediction {
            self.push_knot(x, y, width);
        }
        self.taper_start();
        self.settle();
        self.moving.clear();
        let mut end = self.settled_end;
        if !self.begun {
            end.draw(self.line[0], &mut self.moving);
        }
        for piece in self.settled_pieces..self.curve.pieces(self.line.len()) {
            self.curve.piece(&self.line, piece, |disc| {
                end.draw(disc, &mut self.moving)
            });
        }
    }

    /// Settles what nothing to come can change.
    fn settle(&mut self) {
        while self.first_waiting < self.used.len() && !self.waits_for(self.first_waiting) {
            self.first_waiting += 1;
        }
        // However the stroke goes on, it is at least as long as its guide points.
        let last = self.guides.len() - 1;
        let sure_length = self.along[last];
        let first_version = self.style.version == Version::One;
        // A line that may yet turn out a tap has widths that may change.
        let no_tap = if first_version {
            self.style.taper_start == 0.0 || sure_length >= TAP_LENGTH
        } else {
            !self.style.has_tapers() || (sure_length >= TAP_LENGTH && self.used.len() > 2)
        };
        if !self.begun && (first_version || (no_tap && self.first_waiting > 0)) {
            self.settle_first_disc();
        }
        while self.begun && no_tap {
            // The last knot whose width this piece shows. The piece also turns on
            // the knot after that one: version 1's spline on where it is, and the
            // others on there being one, or this piece would go to the line's end.
            let shown = self.settled_pieces + if first_version { 1 } else { 2 };
            if shown >= last || self.guides[shown] >= self.first_waiting {
                break;
            }
            if sure_length - self.along[shown] < f64::from(self.style.taper_end) {
                break;
            }
            self.settle_piece();
        }
    }

    /// Whether a sample in use has an estimate that may still be replaced.
    fn waits_for(&self, at: usize) -> bool {
        self.estimated[self.numbers[at]] && self.used.len() - 1 - at < LONGEST_WAIT
    }

    fn settle_first_disc(&mut self) {
        self.begun = true;
        self.settled_end.draw(self.line[0], &mut self.settled);
    }

    fn settle_piece(&mut self) {
        self.curve.piece(&self.line, self.settled_pieces, |disc| {
            self.settled_end.draw(disc, &mut self.settled)
        });
        self.settled_pieces += 1;
    }

    /// Ends the line: the end taper, or a tap's own widths, and all of it settled.
    fn settle_all(&mut self) {
        self.lay_out();
        let short = self.along.last().is_some_and(|&length| length < TAP_LENGTH);
        let first_version = self.style.version == Version::One;
        if first_version || !(short || self.used.len() <= 2) {
            self.taper_start();
            self.taper_end();
        }
        if !self.begun {
            self.settle_first_disc();
        }
        if first_version && short && self.style.taper_start > 0.0 {
            // Version 1's tap: a whole dot over the tapered one.
            self.line[0].r = self.widths[0].smooth / 2.0;
            self.settle_first_disc();
        }
        while self.settled_pieces < self.curve.pieces(self.line.len()) {
            self.settle_piece();
        }
    }
}

// MARK: What goes out (sections 8 and 9)

impl InkStroke {
    /// The triangles that never change again.
    pub fn stable(&mut self) -> &[InkVertex] {
        self.refresh();
        &self.settled
    }

    /// The triangles after them, made again whenever something comes.
    pub fn tail(&mut self) -> &[InkVertex] {
        self.refresh();
        &self.moving
    }

    /// The samples the page keeps.
    pub fn points(&self) -> &[InkPoint] {
        &self.kept
    }

    /// The finished line's guide points, tapers included.
    pub fn kept(&self) -> &[InkKnot] {
        assert!(
            self.finished,
            "a stroke has its guide points once it is finished"
        );
        &self.line
    }

    /// For the measuring programs: the live line's guide points as (number, x, y,
    /// whether it is the prediction).
    pub fn live_points(&mut self) -> Vec<(usize, f32, f32, bool)> {
        self.refresh();
        let real = self.line.len() - usize::from(self.prediction.is_some());
        self.line
            .iter()
            .enumerate()
            .map(|(i, knot)| (i, knot.x, knot.y, i >= real))
            .collect()
    }

    /// For the measuring programs: where the newest guide point is.
    pub fn newest_knot(&mut self) -> Option<(f32, f32)> {
        self.refresh();
        let last = self.guides.len().checked_sub(1)?;
        Some((self.line[last].x, self.line[last].y))
    }

    /// For the measuring programs: the places along the centre line now,
    /// without the prediction.
    pub fn drawn_curve(&mut self) -> Vec<(f32, f32)> {
        self.refresh();
        let real = self.line.len() - usize::from(self.prediction.is_some());
        let mut out = Vec::new();
        self.curve
            .whole(&self.line[..real], |disc| out.push((disc.x, disc.y)));
        out
    }
}
