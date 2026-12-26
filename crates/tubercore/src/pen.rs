//! The four pens, their settings, and what a pen's settings come to in each
//! brush version (behavior.md, sections 1, 3, 4 and 6). The letters are those of
//! numbers.md, whose values are used as they are.

use crate::dash::InkLine;

/// Page points in a millimetre.
pub const POINTS_PER_MM: f32 = 72.0 / 25.4;
/// `F₀`: the force the pen's own width is drawn at.
pub const ORDINARY_FORCE: f32 = 0.24;

/// The bits of [`InkPenKind::settings`].
pub const INK_SETTING_TIP_SHARPNESS: u32 = 1;
pub const INK_SETTING_PRESSURE_SENSITIVITY: u32 = 2;
pub const INK_SETTING_TIP_FLATNESS: u32 = 4;
pub const INK_SETTING_STABILIZATION: u32 = 8;

/// `F₁`: a firm press, past which the line grows no wider.
const FIRM_FORCE: f32 = 0.6;
/// `A` and `B`: how width follows force below and above the ordinary.
const LIGHT_POWER: f32 = 0.6;
const FIRM_POWER: f32 = 0.8;
/// `S_pen`: the swing of the width at full sensitivity.
const FOUNTAIN_SWING: f32 = 0.5;
const BRUSH_SWING: f32 = 0.7;
/// `Q`: the share of the swing that is left at sensitivity 0.
const LEAST_SWING: f32 = 0.1;
/// `P_min`: the least version 1's force part can be.
const LEAST_FORCE_PART: f32 = 0.05;
/// `E`: the edge of the flattest nib, as a share of the width.
const FLATTEST_EDGE: f32 = 0.15;

/// `L₁` and `L₂`, the fountain pen's tapers in widths, and `Y`, how much of the
/// tip the full sharpness takes away.
const FOUNTAIN_TAPERS: (f32, f32) = (2.4, 6.0);
const SHARPEST: f32 = 0.9;
/// `L₃` and `L₄`, the brush's tapers in widths, and `ρ_b`, its tip.
const BRUSH_TAPERS: (f32, f32) = (1.0, 2.8);
const BRUSH_TIP: f32 = 0.08;

/// `A₀`: the fewest places averaged, and the widths averaged.
pub(crate) const FEWEST_AVERAGED: usize = 3;
/// `N₁₀₀`: the samples averaged at 100% stabilization.
const MOST_AVERAGED: usize = 16;

/// `c₀` and `β` at 10% and at 100%: a still pen's cutoff in hertz, and the
/// hertz more for each point a second.
const STILL_CUTOFF: (f64, f64) = (8.0, 1.0);
const CUTOFF_SLOPE: (f64, f64) = (0.29, 0.018);

#[repr(u32)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InkPenKind {
    Fountain = 0,
    Ball = 1,
    Brush = 2,
    Highlighter = 3,
}

impl InkPenKind {
    pub fn from_raw(raw: u32) -> InkPenKind {
        match raw {
            0 => InkPenKind::Fountain,
            1 => InkPenKind::Ball,
            2 => InkPenKind::Brush,
            3 => InkPenKind::Highlighter,
            _ => panic!("there is no pen {raw}"),
        }
    }

    /// The widths offered, in millimetres, thinnest first.
    pub fn width_presets(self) -> [f32; 3] {
        match self {
            InkPenKind::Fountain => [0.3, 0.45, 0.75],
            InkPenKind::Ball => [0.2, 0.35, 0.6],
            InkPenKind::Brush => [0.6, 1.0, 1.5],
            InkPenKind::Highlighter => [3.0, 5.0, 8.0],
        }
    }

    /// The settings this pen reads besides its width, as `INK_SETTING_` bits.
    pub fn settings(self) -> u32 {
        match self {
            InkPenKind::Fountain => {
                INK_SETTING_TIP_SHARPNESS
                    | INK_SETTING_PRESSURE_SENSITIVITY
                    | INK_SETTING_TIP_FLATNESS
                    | INK_SETTING_STABILIZATION
            }
            InkPenKind::Brush => INK_SETTING_PRESSURE_SENSITIVITY | INK_SETTING_STABILIZATION,
            InkPenKind::Ball | InkPenKind::Highlighter => INK_SETTING_STABILIZATION,
        }
    }

    /// `Δ`: how far apart the line's points are, in page points.
    pub fn curve_spacing(self) -> f32 {
        match self {
            InkPenKind::Fountain | InkPenKind::Ball => 0.75,
            InkPenKind::Brush => 0.6,
            InkPenKind::Highlighter => 1.0,
        }
    }
}

/// A brush version. A stroke is always drawn by the one it was written with.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub(crate) enum Version {
    One,
    Two,
    Three,
    Four,
}

impl Version {
    pub fn from_raw(raw: u32) -> Version {
        match raw {
            1 => Version::One,
            2 => Version::Two,
            3 => Version::Three,
            4 => Version::Four,
            _ => panic!("there is no brush version {raw}"),
        }
    }
}

/// A pen's settings: the width in millimetres, the rest from 0 to 1.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkPenSettings {
    pub kind: u32,
    pub width_mm: f32,
    pub tip_sharpness: f32,
    pub pressure_sensitivity: f32,
    pub tip_flatness: f32,
    pub stabilization: f32,
}

impl InkPenSettings {
    /// The pen as it comes.
    pub fn defaults(kind: InkPenKind) -> InkPenSettings {
        let (tip_sharpness, tip_flatness, stabilization) = match kind {
            InkPenKind::Fountain => (0.5, 0.33, 0.0),
            InkPenKind::Ball => (0.0, 0.0, 0.1),
            InkPenKind::Brush => (0.0, 0.0, 0.0),
            InkPenKind::Highlighter => (0.0, 0.0, 0.3),
        };
        InkPenSettings {
            kind: kind as u32,
            width_mm: kind.width_presets()[1],
            tip_sharpness,
            pressure_sensitivity: 0.5,
            tip_flatness,
            stabilization,
        }
    }

    /// This pen ready to draw a new stroke.
    pub fn style(&self) -> InkPenStyle {
        self.style_for(4)
    }

    /// This pen ready to draw a stroke of a brush version. Stops the program at
    /// a pen or version there is none of, or a setting out of its range,
    /// whether or not the pen reads it.
    pub fn style_for(&self, version: u32) -> InkPenStyle {
        let kind = InkPenKind::from_raw(self.kind);
        let version = Version::from_raw(version);
        assert!(
            self.width_mm > 0.0 && self.width_mm.is_finite(),
            "a pen {} mm wide",
            self.width_mm
        );
        // Every setting has to be in its range. One the pen does not read then
        // counts as 0.
        let read = |bit: u32, value: f32, name: &str| {
            assert!((0.0..=1.0).contains(&value), "a {name} of {value}");
            if kind.settings() & bit == 0 {
                0.0
            } else {
                value
            }
        };
        let sharpness = read(
            INK_SETTING_TIP_SHARPNESS,
            self.tip_sharpness,
            "tip sharpness",
        );
        let sensitivity = read(
            INK_SETTING_PRESSURE_SENSITIVITY,
            self.pressure_sensitivity,
            "pressure sensitivity",
        );
        let flatness = read(INK_SETTING_TIP_FLATNESS, self.tip_flatness, "tip flatness");
        let stabilization = read(
            INK_SETTING_STABILIZATION,
            self.stabilization,
            "stabilization",
        );

        let width = self.width_mm * POINTS_PER_MM;
        // The table of section 6.
        let (tapers, taper_tip) = match kind {
            InkPenKind::Fountain => (
                (FOUNTAIN_TAPERS.0 * sharpness, FOUNTAIN_TAPERS.1 * sharpness),
                1.0 - SHARPEST * sharpness,
            ),
            InkPenKind::Brush => (BRUSH_TAPERS, BRUSH_TIP),
            InkPenKind::Ball | InkPenKind::Highlighter => ((0.0, 0.0), 1.0),
        };
        InkPenStyle {
            width,
            taper_start: tapers.0 * width,
            taper_end: tapers.1 * width,
            taper_tip,
            kind,
            version,
            pressure: Pressure::new(kind, version, sensitivity),
            nib_edge: 1.0 - (1.0 - FLATTEST_EDGE) * flatness,
            thinning: if version == Version::One {
                FirstPen::of(kind).map_or(0.0, |pen| pen.thinning)
            } else {
                0.0
            },
            width_follow: FirstPen::of(kind).map_or(1.0, |pen| pen.follow),
            smoothing: Smoothing::new(version, stabilization),
            line: InkLine::Solid,
        }
    }
}

/// A pen ready to draw with: what its settings come to in one brush version.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct InkPenStyle {
    /// `W`, the line's width at ordinary force, in points.
    pub width: f32,
    /// How far each end's taper reaches, in points; 0 for none.
    pub taper_start: f32,
    pub taper_end: f32,
    /// `ρ`: what a taper leaves of the width at the very end.
    pub(crate) taper_tip: f32,
    pub(crate) kind: InkPenKind,
    pub(crate) version: Version,
    pub(crate) pressure: Pressure,
    /// `e`: the nib's edge as a share of its breadth; 1 is round.
    pub(crate) nib_edge: f32,
    /// `K`: how much speed thins version 1's line; 0 for the others.
    pub(crate) thinning: f32,
    /// `J`: the share of the way version 1's width goes to each new one.
    pub(crate) width_follow: f32,
    pub(crate) smoothing: Smoothing,
    /// Solid, but for a page's brush that says otherwise.
    pub(crate) line: InkLine,
}

impl InkPenStyle {
    pub(crate) fn has_tapers(&self) -> bool {
        self.taper_start > 0.0 || self.taper_end > 0.0
    }

    /// The nib part of a width (section 3): how wide an ellipse is across the way
    /// (dx, dy) the pen moves, between its two tangents that way [4], against the
    /// mean of its breadth and its edge. The edge lies along (1, 1).
    pub(crate) fn nib_part(&self, dx: f32, dy: f32) -> f32 {
        if self.nib_edge == 1.0 {
            return 1.0;
        }
        // Twice the square of the way, split along and across the edge.
        let (along, across) = ((dx + dy) * (dx + dy), (dx - dy) * (dx - dy));
        let e = self.nib_edge;
        ((across + e * e * along) / (across + along)).sqrt() / ((1.0 + e) / 2.0)
    }

    /// What is left of the width at `far` from an end whose taper is `length`
    /// long (section 6). The easing is perfect-freehand's [3].
    pub(crate) fn taper(&self, far: f64, length: f32) -> f32 {
        if far >= f64::from(length) {
            return 1.0;
        }
        let u = far as f32 / length;
        self.taper_tip + (1.0 - self.taper_tip) * u * (2.0 - u)
    }
}

/// How the width follows force: the force part of section 3.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Pressure {
    /// One width at every force.
    Even,
    /// Versions 2 to 4: an even swing either side of the set width.
    Swing(f32),
    /// Version 1: a share of a full press's width, against the ordinary force's.
    Share { pen: FirstPen, sensitivity: f32 },
}

impl Pressure {
    fn new(kind: InkPenKind, version: Version, sensitivity: f32) -> Pressure {
        let swing = match kind {
            InkPenKind::Fountain => FOUNTAIN_SWING,
            InkPenKind::Brush => BRUSH_SWING,
            InkPenKind::Ball | InkPenKind::Highlighter => return Pressure::Even,
        };
        match FirstPen::of(kind) {
            Some(pen) if version == Version::One => Pressure::Share { pen, sensitivity },
            _ => Pressure::Swing(swing * (LEAST_SWING + (1.0 - LEAST_SWING) * sensitivity)),
        }
    }

    /// The force part of the width at `force`, 0 to 1.
    pub fn part(self, force: f32) -> f32 {
        match self {
            Pressure::Even => 1.0,
            Pressure::Swing(swing) => 1.0 + swing * swing_at(force),
            Pressure::Share { pen, sensitivity } => {
                let against = pen.share(force) / pen.share(ORDINARY_FORCE) - 1.0;
                (1.0 + 2.0 * sensitivity * against).max(LEAST_FORCE_PART)
            }
        }
    }
}

/// `g(f)`: −1 at no force, 0 at the ordinary, 1 from a firm press on.
fn swing_at(force: f32) -> f32 {
    if force < ORDINARY_FORCE {
        (force / ORDINARY_FORCE).powf(LIGHT_POWER) - 1.0
    } else if force < FIRM_FORCE {
        ((force - ORDINARY_FORCE) / (FIRM_FORCE - ORDINARY_FORCE)).powf(FIRM_POWER)
    } else {
        1.0
    }
}

/// The numbers only version 1's fountain pen and brush have.
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct FirstPen {
    /// `M`: the width at no force, as a share of the width at full force.
    least: f32,
    /// `G` and `C`: force is multiplied by the one and raised to the other.
    gain: f32,
    power: f32,
    /// `J`.
    follow: f32,
    /// `K`.
    thinning: f32,
}

impl FirstPen {
    fn of(kind: InkPenKind) -> Option<FirstPen> {
        match kind {
            InkPenKind::Fountain => Some(FirstPen {
                least: 0.3,
                gain: 2.2,
                power: 0.75,
                follow: 0.35,
                thinning: 0.25,
            }),
            InkPenKind::Brush => Some(FirstPen {
                least: 0.1,
                gain: 2.0,
                power: 1.3,
                follow: 0.25,
                thinning: 0.6,
            }),
            InkPenKind::Ball | InkPenKind::Highlighter => None,
        }
    }

    /// `d(f)`.
    fn share(self, force: f32) -> f32 {
        self.least + (1.0 - self.least) * (self.gain * force).min(1.0).powf(self.power)
    }
}

/// How the line is smoothed (section 4).
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) enum Smoothing {
    /// Versions 1 and 2: the mean of a few, then a filter whose cutoff rises with
    /// speed; at stabilization 0, no filter.
    Filter(Option<Cutoff>),
    /// Version 3: the mean of up to this many samples.
    Count(usize),
    /// Version 4: the mean over a stretch of time, sized by this many samples.
    Stretch(usize),
}

impl Smoothing {
    fn new(version: Version, stabilization: f32) -> Smoothing {
        let more = (MOST_AVERAGED - FEWEST_AVERAGED) as f32 * stabilization.sqrt();
        let count = FEWEST_AVERAGED + more.round() as usize;
        match version {
            Version::One | Version::Two => {
                Smoothing::Filter((stabilization > 0.0).then(|| Cutoff::new(stabilization.into())))
            }
            Version::Three => Smoothing::Count(count),
            Version::Four => Smoothing::Stretch(count),
        }
    }
}

/// The 1€ filter's cutoff, in hertz: a straight line in the pen's speed [6].
#[derive(Clone, Copy, Debug, PartialEq)]
pub(crate) struct Cutoff {
    still: f64,
    slope: f64,
}

impl Cutoff {
    /// Between 10% and 100% each number goes evenly in ratio, and on past 10%.
    fn new(stabilization: f64) -> Cutoff {
        let u = (stabilization - 0.1) / 0.9;
        let between = |(low, high): (f64, f64)| low * (high / low).powf(u);
        Cutoff {
            still: between(STILL_CUTOFF),
            slope: between(CUTOFF_SLOPE),
        }
    }

    pub fn at(self, speed: f64) -> f64 {
        self.still + self.slope * speed
    }
}
