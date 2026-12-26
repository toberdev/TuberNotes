//! A stroke as a page keeps it: the notebook format's stroke record.
//!
//! A page keeps a stroke's input, never its picture: the brush that drew it,
//! with the brush's version, and every real Pencil sample, as whole numbers.
//! The shape is drawn again from those whenever it is needed, by the pen of
//! that brush version, so a stroke looks exactly as it was drawn while the
//! pens keep improving, and a renderer on any platform draws the same shape.
//!
//! On top of the input a stroke has a transform, which a lasso move sets,
//! and a mask: the areas the eraser took, each standard or precise
//! (`mask.rs`). Erasing adds to the mask and never cuts the samples, so an
//! erase undoes by dropping its area, and an erase made while the stroke
//! moved stays with the stroke. Mask areas are in the stroke's own
//! coordinates, before its transform, for the same reason.
//!
//! Whole numbers, so a record stores identically on every platform:
//! positions in 1/1024 page point, times in 0.1 ms from the stroke's first
//! sample, force and angles in sixteen bits. 1/1024 point is far finer than
//! the Pencil reports.
//!
//! A fill is a record too, of the kind after the pens': its samples are its
//! outline (`fill.rs`), and everything else is a stroke's.
//!
//! The encoding packs a stroke's samples column by column, each value as its
//! difference from a prediction, in zigzag varints: position and time are
//! predicted from the two values before (they move steadily), force and the
//! angles from the one before. On real handwriting that is about 9 bytes a
//! sample against PencilKit's 19.

use super::*;

/// Position units in a page point.
pub const POSITION_UNITS: f64 = 1024.0;
/// Time units in a second: 0.1 ms.
pub const TIME_UNITS: f64 = 10_000.0;
/// Force units at the most the device reports.
const FORCE_UNITS: f32 = 65535.0;
/// Angle units in a full turn.
const ANGLE_UNITS: f32 = 65535.0 / TAU;
/// A transform's linear part, in units of 1.
pub const TRANSFORM_UNITS: f64 = 65536.0;

/// The brush version this build draws with, and the only one it can draw.
/// A change to what a pen does to its samples is a new version: a page
/// keeps each stroke's version, and a build meeting one it does not know
/// refuses the page rather than drawing the stroke differently.
pub const BRUSH_VERSION: u32 = 4;

/// How a stroke's line is drawn along its length (`dash.rs`).
pub const INK_LINE_SOLID: u32 = InkLine::Solid as u32;
pub const INK_LINE_DASHED: u32 = InkLine::Dashed as u32;
pub const INK_LINE_DOTTED: u32 = InkLine::Dotted as u32;
/// Where an encoded brush's line is: above its version, in the same number.
const LINE_SHIFT: u32 = 8;

/// One real Pencil sample, as a page keeps it.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub struct InkPoint {
    /// 0.1 ms after the stroke's first sample.
    pub t: u32,
    /// 1/1024 page point.
    pub x: i32,
    pub y: i32,
    /// Force over the most the device reports, 0 to 65535.
    pub force: u16,
    /// Angles over a full turn, 0 to 65535.
    pub altitude: u16,
    pub azimuth: u16,
    pub roll: u16,
}

impl InkPoint {
    /// The sample in whole numbers, its time counted from `start`.
    pub fn quantize(sample: &InkSample, start: f64) -> InkPoint {
        let position = |v: f32| (f64::from(v) * POSITION_UNITS).round().clamp(f64::from(i32::MIN), f64::from(i32::MAX)) as i32;
        let angle = |a: f32| if a.is_finite() { (a.rem_euclid(TAU) * ANGLE_UNITS).round().min(65535.0) as u16 } else { 0 };
        InkPoint {
            t: ((sample.t - start).max(0.0) * TIME_UNITS).round().min(f64::from(u32::MAX)) as u32,
            x: position(sample.x),
            y: position(sample.y),
            force: InkPoint::quantize_force(sample.force),
            altitude: angle(sample.altitude),
            azimuth: angle(sample.azimuth),
            roll: angle(sample.roll),
        }
    }

    /// A force in whole numbers. One that isn't a finite number is none.
    pub fn quantize_force(force: f32) -> u16 {
        if force.is_finite() { (force.clamp(0.0, 1.0) * FORCE_UNITS).round() as u16 } else { 0 }
    }

    /// The sample the pen is fed: its time in seconds from the stroke's
    /// first sample.
    pub fn sample(&self) -> InkSample {
        InkSample {
            x: (f64::from(self.x) / POSITION_UNITS) as f32,
            y: (f64::from(self.y) / POSITION_UNITS) as f32,
            t: f64::from(self.t) / TIME_UNITS,
            force: f32::from(self.force) / FORCE_UNITS,
            altitude: f32::from(self.altitude) / ANGLE_UNITS,
            azimuth: f32::from(self.azimuth) / ANGLE_UNITS,
            roll: f32::from(self.roll) / ANGLE_UNITS,
        }
    }
}

/// The brush a stroke was drawn with: its pen, the pen's version, its
/// colour, and the settings a person chose, as whole numbers.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InkBrush {
    /// An `InkPenKind` number, or `INK_FILL`.
    pub kind: u32,
    /// The brush version that draws it: `BRUSH_VERSION` for a new stroke.
    pub version: u32,
    /// Red, green, blue and alpha, a byte each, red highest.
    pub rgba: u32,
    /// Width in micrometres at ordinary pressure.
    pub width_um: u32,
    /// Each 0 to 1000, the settings of `InkPenSettings` in thousandths.
    pub tip_sharpness: u16,
    pub pressure_sensitivity: u16,
    pub tip_flatness: u16,
    pub stabilization: u16,
    /// An `INK_LINE_*`.
    pub line: u32,
}

/// The widest brush a page may hold, in micrometres: wider than any preset
/// by far, narrow enough that a corrupt width cannot ask for a page-sized
/// disc.
pub const MAX_WIDTH_UM: u32 = 50_000;

/// Why a brush cannot be drawn.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InkBrushFault {
    None = 0,
    UnknownPen = 1,
    /// Written by a newer build, whose pen this one does not have.
    NewerVersion = 2,
    BadWidth = 3,
    BadSetting = 4,
}

impl InkBrush {
    pub fn check(&self) -> InkBrushFault {
        if self.kind > INK_FILL {
            return InkBrushFault::UnknownPen;
        }
        if self.version == 0 || self.version > BRUSH_VERSION || InkLine::from_raw(self.line).is_none() {
            return InkBrushFault::NewerVersion;
        }
        if self.width_um == 0 || self.width_um > MAX_WIDTH_UM {
            return InkBrushFault::BadWidth;
        }
        if [self.tip_sharpness, self.pressure_sensitivity, self.tip_flatness, self.stabilization].iter().any(|&v| v > 1000) {
            return InkBrushFault::BadSetting;
        }
        // A fill has no line, so what a pen's line is made of is one value.
        let settings = [self.tip_sharpness, self.pressure_sensitivity, self.tip_flatness, self.stabilization];
        if self.kind == INK_FILL && (self.width_um != 1 || settings != [0; 4] || self.line != INK_LINE_SOLID) {
            return InkBrushFault::BadSetting;
        }
        InkBrushFault::None
    }

    /// The pen, for a brush that is one: a fill has none.
    pub fn kind(&self) -> InkPenKind {
        InkPenKind::from_raw(self.kind)
    }

    /// The engine's knobs for this brush, in its own version's pens.
    pub fn style(&self) -> InkPenStyle {
        assert_eq!(self.check(), InkBrushFault::None, "a brush this build cannot draw: {self:?}");
        let thousandths = |v: u16| f32::from(v) / 1000.0;
        let style = InkPenSettings {
            kind: self.kind,
            width_mm: self.width_um as f32 / 1000.0,
            tip_sharpness: thousandths(self.tip_sharpness),
            pressure_sensitivity: thousandths(self.pressure_sensitivity),
            tip_flatness: thousandths(self.tip_flatness),
            stabilization: thousandths(self.stabilization),
        }
        .style_for(self.version);
        InkPenStyle { line: self.line(), ..style }
    }

    /// How the brush's line is drawn along its length.
    pub fn line(&self) -> InkLine {
        InkLine::from_raw(self.line).expect("a brush that passed its check has a line there is")
    }
}

/// A stroke's transform: page point = (a·x + c·y + tx, b·x + d·y + ty) for
/// a point (x, y) of the stroke. The linear part is in 1/65536, the
/// translation in 1/1024 page point.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InkTransform {
    pub a: i32,
    pub b: i32,
    pub c: i32,
    pub d: i32,
    pub tx: i32,
    pub ty: i32,
}

impl InkTransform {
    pub const IDENTITY: InkTransform = InkTransform { a: 65536, b: 0, c: 0, d: 65536, tx: 0, ty: 0 };
}

/// One erase: a line the eraser swept, in the stroke's own coordinates,
/// `radius` either side. Its places are `count` entries of the record's
/// place list from `first`. One place is a dab.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InkArea {
    /// 1/1024 page point.
    pub radius: u32,
    pub first: u32,
    pub count: u32,
    /// `INK_ERASE_STANDARD` or `INK_ERASE_PRECISE`.
    pub kind: u32,
}

/// A place an eraser passed, in 1/1024 page point.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InkPlace {
    pub x: i32,
    pub y: i32,
}

/// One stroke record across the C boundary: the lists are the caller's,
/// or, from a page reader, the reader's.
#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct InkStrokeRecord {
    /// The stroke's identity, from birth. Sixteen bytes.
    pub id: [u8; 16],
    pub brush: InkBrush,
    /// When the stroke was put on the page, in milliseconds since 1970: its
    /// place in the page's order.
    pub created_ms: i64,
    pub transform: InkTransform,
    pub points: *const InkPoint,
    pub point_count: usize,
    pub areas: *const InkArea,
    pub area_count: usize,
    pub places: *const InkPlace,
    pub place_count: usize,
}

/// The furthest a stroke's time is from 1970, in milliseconds: 142,000
/// years, so a page always has a time later than everything on it, which a
/// double still holds exactly. A layer's `raised` is held to the same.
pub const MAX_TIME_MS: u64 = 1 << 52;

/// A stroke record held in Rust.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StrokeRecord {
    pub id: [u8; 16],
    pub brush: InkBrush,
    pub created_ms: i64,
    pub transform: InkTransform,
    pub points: Vec<InkPoint>,
    pub areas: Vec<InkArea>,
    pub places: Vec<InkPlace>,
}

impl StrokeRecord {
    /// # Safety
    /// The record's lists point at their counts of entries.
    pub unsafe fn from_c(record: &InkStrokeRecord) -> StrokeRecord {
        let list = |items, count| if count == 0 { Vec::new() } else { unsafe { slice(items, count) }.to_vec() };
        StrokeRecord {
            id: record.id,
            brush: record.brush,
            created_ms: record.created_ms,
            transform: record.transform,
            points: list(record.points, record.point_count),
            areas: if record.area_count == 0 { Vec::new() } else { unsafe { slice(record.areas, record.area_count) }.to_vec() },
            places: if record.place_count == 0 { Vec::new() } else { unsafe { slice(record.places, record.place_count) }.to_vec() },
        }
    }

    fn to_c(&self) -> InkStrokeRecord {
        InkStrokeRecord {
            id: self.id,
            brush: self.brush,
            created_ms: self.created_ms,
            transform: self.transform,
            points: self.points.as_ptr(),
            point_count: self.points.len(),
            areas: self.areas.as_ptr(),
            area_count: self.areas.len(),
            places: self.places.as_ptr(),
            place_count: self.places.len(),
        }
    }

    /// Whether the record is one a page may hold: a brush this build draws,
    /// at least one sample, times that never run back, for a fill samples
    /// that are an outline, a time of its own within `MAX_TIME_MS`, and
    /// areas of a kind this build knows, inside the place list with a radius
    /// and a place each.
    pub fn check(&self) -> Result<(), InkReadFault> {
        match self.brush.check() {
            InkBrushFault::None => {}
            InkBrushFault::NewerVersion => return Err(InkReadFault::NewerBrush),
            _ => return Err(InkReadFault::BadBrush),
        }
        if self.points.is_empty() || self.points.windows(2).any(|p| p[1].t < p[0].t) {
            return Err(InkReadFault::BadSamples);
        }
        if self.brush.kind == INK_FILL && !is_outline(&self.points) {
            return Err(InkReadFault::BadSamples);
        }
        if self.created_ms.unsigned_abs() > MAX_TIME_MS {
            return Err(InkReadFault::BadSamples);
        }
        for area in &self.areas {
            let end = u64::from(area.first) + u64::from(area.count);
            let known = area.kind == INK_ERASE_STANDARD || area.kind == INK_ERASE_PRECISE;
            if !known || area.radius == 0 || area.count == 0 || end > self.places.len() as u64 {
                return Err(InkReadFault::BadMask);
            }
        }
        Ok(())
    }
}

// MARK: Shape

/// The stroke's curve, in its own coordinates, before its dashes and its
/// mask: the centres and half-widths of the discs it is drawn with. Drawn
/// again from the samples by the brush's pen, exactly as the live stroke drew
/// them: `curve_mesh` of a solid line's is the live stroke's stable
/// triangles, and of a dashed one's pieces, one after another. A fill's is its
/// outline, points of no width.
pub fn record_curve(brush: InkBrush, points: &[InkPoint]) -> Vec<InkKnot> {
    assert!(!points.is_empty(), "a stroke record has no samples");
    if brush.kind == INK_FILL {
        let place = |v: i32| (f64::from(v) / POSITION_UNITS) as f32;
        return points.iter().map(|p| InkKnot { x: place(p.x), y: place(p.y), r: 0.0 }).collect();
    }
    let mut stroke = InkStroke::new(brush.style());
    stroke.add_points(points);
    stroke.finish();
    let mut curve = Vec::with_capacity(points.len() * 2);
    stroke_curve(brush.kind(), brush.version, stroke.kept(), &mut curve);
    curve
}

/// The stroke's curve less what its mask took: the pieces of ink left.
pub fn record_pieces(brush: InkBrush, points: &[InkPoint], areas: &[InkArea], places: &[InkPlace]) -> Vec<Vec<InkKnot>> {
    mask(&InkCurve::of_record(brush, points), areas, places).pieces
}

/// One piece's triangles: a disc at every curve point and the quad between
/// neighbours, in the order the live stroke drew them.
pub fn curve_mesh(points: &[InkKnot], out: &mut Vec<InkVertex>) {
    let mut before = None;
    for &point in points {
        mesh::carry_on(&mut before, point, out);
    }
}

/// Whether a sweep, in the stroke's own coordinates, touches any ink left.
pub fn pieces_touch(pieces: &[Vec<InkKnot>], sweep: InkSweep) -> bool {
    assert!(sweep.radius.is_finite() && sweep.radius > 0.0, "an eraser's radius must be positive: {sweep:?}");
    pieces.iter().flatten().any(|p| distance_to_segment(p.x, p.y, sweep.ax, sweep.ay, sweep.bx, sweep.by) < sweep.radius + p.r)
}

// MARK: Encoding

/// The page payload's own version: the first byte of every encoded page.
pub const PAGE_FORMAT: u8 = 2;

/// Why a page's bytes were refused.
#[repr(C)]
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InkReadFault {
    None = 0,
    /// The bytes end inside a value, or run on past the last stroke.
    Truncated = 1,
    /// A page format this build does not read.
    UnknownFormat = 2,
    /// A value too large for its field.
    Overflow = 3,
    BadBrush = 4,
    /// A brush version newer than this build: the page needs an update.
    NewerBrush = 5,
    BadSamples = 6,
    BadMask = 7,
    BadTransform = 8,
}

fn put(out: &mut Vec<u8>, mut value: u64) {
    while value >= 0x80 {
        out.push((value as u8) | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

fn zigzag(value: i64) -> u64 {
    ((value << 1) ^ (value >> 63)) as u64
}

fn unzigzag(value: u64) -> i64 {
    ((value >> 1) as i64) ^ -((value & 1) as i64)
}

struct Reader<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl Reader<'_> {
    fn byte(&mut self) -> Result<u8, InkReadFault> {
        let byte = *self.bytes.get(self.at).ok_or(InkReadFault::Truncated)?;
        self.at += 1;
        Ok(byte)
    }

    fn varint(&mut self) -> Result<u64, InkReadFault> {
        let mut value = 0u64;
        for shift in (0..64).step_by(7) {
            let byte = self.byte()?;
            let part = u64::from(byte & 0x7F);
            if shift == 63 && part > 1 {
                return Err(InkReadFault::Overflow);
            }
            value |= part << shift;
            if byte < 0x80 {
                return Ok(value);
            }
        }
        Err(InkReadFault::Overflow)
    }

    fn signed(&mut self) -> Result<i64, InkReadFault> {
        Ok(unzigzag(self.varint()?))
    }

    fn fits<T: TryFrom<i64>>(value: i64) -> Result<T, InkReadFault> {
        T::try_from(value).map_err(|_| InkReadFault::Overflow)
    }

    fn unsigned<T: TryFrom<u64>>(&mut self) -> Result<T, InkReadFault> {
        T::try_from(self.varint()?).map_err(|_| InkReadFault::Overflow)
    }

    /// A count of things each at least one byte long: never more than the
    /// bytes left, so a corrupt count cannot ask for a huge allocation.
    fn count(&mut self) -> Result<usize, InkReadFault> {
        let count: usize = self.unsigned()?;
        if count > self.bytes.len() - self.at {
            return Err(InkReadFault::Truncated);
        }
        Ok(count)
    }
}

/// Columns 0 to 2 (time, x, y) are predicted from the two values before.
const STEADY_COLUMNS: usize = 3;

fn columns(point: &InkPoint) -> [i64; 7] {
    [
        i64::from(point.t),
        i64::from(point.x),
        i64::from(point.y),
        i64::from(point.force),
        i64::from(point.altitude),
        i64::from(point.azimuth),
        i64::from(point.roll),
    ]
}

fn predict(column: usize, k: usize, p1: i64, p2: i64) -> i64 {
    if column < STEADY_COLUMNS && k >= 2 {
        2 * p1 - p2
    } else if k >= 1 {
        p1
    } else {
        0
    }
}

/// Appends one stroke.
pub fn encode_stroke(record: &StrokeRecord, out: &mut Vec<u8>) {
    out.extend_from_slice(&record.id);
    let brush = record.brush;
    put(out, u64::from(brush.kind));
    // A solid line adds nothing to the version. The others are over every
    // version a build that has only solid lines knows, so it refuses the
    // stroke as a newer brush's, which it is.
    put(out, u64::from(brush.version) | u64::from(brush.line) << LINE_SHIFT);
    out.extend_from_slice(&brush.rgba.to_be_bytes());
    put(out, u64::from(brush.width_um));
    for setting in [brush.tip_sharpness, brush.pressure_sensitivity, brush.tip_flatness, brush.stabilization] {
        put(out, u64::from(setting));
    }
    put(out, zigzag(record.created_ms));
    let t = record.transform;
    if t == InkTransform::IDENTITY {
        out.push(0);
    } else {
        out.push(1);
        for value in [t.a, t.b, t.c, t.d, t.tx, t.ty] {
            put(out, zigzag(i64::from(value)));
        }
    }
    put(out, record.areas.len() as u64);
    for area in &record.areas {
        put(out, u64::from(area.kind));
        put(out, u64::from(area.radius));
        put(out, u64::from(area.count));
        let mut last = InkPlace { x: 0, y: 0 };
        for place in &record.places[area.first as usize..(area.first + area.count) as usize] {
            put(out, zigzag(i64::from(place.x) - i64::from(last.x)));
            put(out, zigzag(i64::from(place.y) - i64::from(last.y)));
            last = *place;
        }
    }
    let rows: Vec<[i64; 7]> = record.points.iter().map(columns).collect();
    put(out, rows.len() as u64);
    for column in 0..7 {
        let (mut p1, mut p2) = (0i64, 0i64);
        for (k, row) in rows.iter().enumerate() {
            put(out, zigzag(row[column] - predict(column, k, p1, p2)));
            p2 = p1;
            p1 = row[column];
        }
    }
}

/// A page's strokes, oldest first.
pub fn encode_page(records: &[StrokeRecord]) -> Vec<u8> {
    let mut out = Vec::with_capacity(records.iter().map(|r| 64 + r.points.len() * 10).sum());
    out.push(PAGE_FORMAT);
    put(&mut out, records.len() as u64);
    for record in records {
        encode_stroke(record, &mut out);
    }
    out
}

fn decode_stroke(reader: &mut Reader) -> Result<StrokeRecord, InkReadFault> {
    let mut id = [0u8; 16];
    for byte in &mut id {
        *byte = reader.byte()?;
    }
    let kind = reader.unsigned()?;
    let version: u32 = reader.unsigned()?;
    let mut rgba = [0u8; 4];
    for byte in &mut rgba {
        *byte = reader.byte()?;
    }
    let width_um = reader.unsigned()?;
    let mut settings = [0u16; 4];
    for setting in &mut settings {
        *setting = reader.unsigned()?;
    }
    let brush = InkBrush {
        kind,
        version: version & ((1 << LINE_SHIFT) - 1),
        rgba: u32::from_be_bytes(rgba),
        width_um,
        tip_sharpness: settings[0],
        pressure_sensitivity: settings[1],
        tip_flatness: settings[2],
        stabilization: settings[3],
        line: version >> LINE_SHIFT,
    };
    let created_ms = reader.signed()?;
    let transform = match reader.byte()? {
        0 => InkTransform::IDENTITY,
        1 => {
            let mut values = [0i32; 6];
            for value in &mut values {
                *value = Reader::fits(reader.signed()?)?;
            }
            let [a, b, c, d, tx, ty] = values;
            if i64::from(a) * i64::from(d) - i64::from(b) * i64::from(c) == 0 {
                return Err(InkReadFault::BadTransform);
            }
            InkTransform { a, b, c, d, tx, ty }
        }
        _ => return Err(InkReadFault::BadTransform),
    };
    let area_count = reader.count()?;
    let mut areas = Vec::with_capacity(area_count);
    let mut places = Vec::new();
    for _ in 0..area_count {
        let kind = reader.unsigned()?;
        let radius = reader.unsigned()?;
        let count = reader.count()?;
        let first = Reader::fits(places.len() as i64)?;
        let mut last = (0i64, 0i64);
        for _ in 0..count {
            last = (last.0 + reader.signed()?, last.1 + reader.signed()?);
            places.push(InkPlace { x: Reader::fits(last.0)?, y: Reader::fits(last.1)? });
        }
        areas.push(InkArea { radius, first, count: Reader::fits(count as i64)?, kind });
    }
    let n = reader.count()?;
    let mut rows = vec![[0i64; 7]; n];
    for column in 0..7 {
        let (mut p1, mut p2) = (0i64, 0i64);
        for (k, row) in rows.iter_mut().enumerate() {
            let value = predict(column, k, p1, p2).checked_add(reader.signed()?).ok_or(InkReadFault::Overflow)?;
            row[column] = value;
            p2 = p1;
            p1 = value;
        }
    }
    let mut points = Vec::with_capacity(n);
    for row in rows {
        points.push(InkPoint {
            t: Reader::fits(row[0])?,
            x: Reader::fits(row[1])?,
            y: Reader::fits(row[2])?,
            force: Reader::fits(row[3])?,
            altitude: Reader::fits(row[4])?,
            azimuth: Reader::fits(row[5])?,
            roll: Reader::fits(row[6])?,
        });
    }
    let record = StrokeRecord { id, brush, created_ms, transform, points, areas, places };
    record.check()?;
    Ok(record)
}

/// One stroke alone, as the format's log keeps a stroke's record: the
/// same encoding a page uses for each of its strokes.
pub fn encode_stroke_alone(record: &StrokeRecord) -> Vec<u8> {
    let mut out = Vec::with_capacity(64 + record.points.len() * 10);
    encode_stroke(record, &mut out);
    out
}

/// One stroke from `encode_stroke_alone`'s bytes, all of them.
pub fn decode_stroke_alone(bytes: &[u8]) -> Result<StrokeRecord, InkReadFault> {
    let mut reader = Reader { bytes, at: 0 };
    let record = decode_stroke(&mut reader)?;
    if reader.at != bytes.len() {
        return Err(InkReadFault::Truncated);
    }
    Ok(record)
}

/// A transform alone: its six numbers, as a stroke's record holds them.
pub fn encode_transform(transform: InkTransform) -> Vec<u8> {
    let mut out = Vec::with_capacity(24);
    let t = transform;
    for value in [t.a, t.b, t.c, t.d, t.tx, t.ty] {
        put(&mut out, zigzag(i64::from(value)));
    }
    out
}

pub fn decode_transform(bytes: &[u8]) -> Result<InkTransform, InkReadFault> {
    let mut reader = Reader { bytes, at: 0 };
    let mut values = [0i32; 6];
    for value in &mut values {
        *value = Reader::fits(reader.signed()?)?;
    }
    if reader.at != bytes.len() {
        return Err(InkReadFault::Truncated);
    }
    let [a, b, c, d, tx, ty] = values;
    if i64::from(a) * i64::from(d) - i64::from(b) * i64::from(c) == 0 {
        return Err(InkReadFault::BadTransform);
    }
    Ok(InkTransform { a, b, c, d, tx, ty })
}

/// One erase area alone: its radius and its places, as a stroke's record
/// holds them.
pub fn encode_area(radius: u32, places: &[InkPlace]) -> Vec<u8> {
    let mut out = Vec::with_capacity(4 + places.len() * 4);
    put(&mut out, u64::from(radius));
    put(&mut out, places.len() as u64);
    let mut last = InkPlace { x: 0, y: 0 };
    for place in places {
        put(&mut out, zigzag(i64::from(place.x) - i64::from(last.x)));
        put(&mut out, zigzag(i64::from(place.y) - i64::from(last.y)));
        last = *place;
    }
    out
}

pub fn decode_area(bytes: &[u8]) -> Result<(u32, Vec<InkPlace>), InkReadFault> {
    let mut reader = Reader { bytes, at: 0 };
    let radius: u32 = reader.unsigned()?;
    let count = reader.count()?;
    let mut places = Vec::with_capacity(count);
    let mut last = (0i64, 0i64);
    for _ in 0..count {
        last = (last.0 + reader.signed()?, last.1 + reader.signed()?);
        places.push(InkPlace { x: Reader::fits(last.0)?, y: Reader::fits(last.1)? });
    }
    if reader.at != bytes.len() {
        return Err(InkReadFault::Truncated);
    }
    if radius == 0 || places.is_empty() {
        return Err(InkReadFault::BadMask);
    }
    Ok((radius, places))
}

/// A page's strokes from its bytes, or why the bytes were refused. Never
/// traps on what it reads: a corrupt page is a page fault, not a crash.
pub fn decode_page(bytes: &[u8]) -> Result<Vec<StrokeRecord>, InkReadFault> {
    let mut reader = Reader { bytes, at: 0 };
    if reader.byte()? != PAGE_FORMAT {
        return Err(InkReadFault::UnknownFormat);
    }
    let count = reader.count()?;
    let mut records = Vec::with_capacity(count);
    for _ in 0..count {
        records.push(decode_stroke(&mut reader)?);
    }
    if reader.at != bytes.len() {
        return Err(InkReadFault::Truncated);
    }
    Ok(records)
}

// MARK: C boundary

/// Why the brush cannot be drawn, or `None`.
#[unsafe(no_mangle)]
pub extern "C" fn ink_brush_check(brush: InkBrush) -> InkBrushFault {
    brush.check()
}

/// The brush version a new stroke is drawn with.
#[unsafe(no_mangle)]
pub extern "C" fn ink_brush_version() -> u32 {
    BRUSH_VERSION
}

/// A record's pieces of ink, in its own coordinates, to be freed with
/// `ink_pieces_free`. The record must pass `ink_record_check`.
///
/// # Safety
/// The record's lists point at their counts of entries.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_record_pieces(record: *const InkStrokeRecord) -> *mut InkPieces {
    assert!(!record.is_null(), "ink_record_pieces: record is null");
    let record = unsafe { StrokeRecord::from_c(&*record) };
    assert_eq!(record.check(), Ok(()), "a stroke record this build cannot draw");
    let curve = InkCurve::of_record(record.brush, &record.points);
    Box::into_raw(Box::new(InkPieces { shape: mask(&curve, &record.areas, &record.places) }))
}

/// A record's curve before its mask, in its own coordinates, to be freed
/// with `ink_curve_free`: what every mask of the same samples starts from,
/// so a stroke being erased is drawn again from it rather than from its
/// samples on every move. The record must pass `ink_record_check`; its
/// transform and its mask are not read.
///
/// # Safety
/// The record's lists point at their counts of entries.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_record_curve(record: *const InkStrokeRecord) -> *mut InkCurve {
    assert!(!record.is_null(), "ink_record_curve: record is null");
    let record = unsafe { StrokeRecord::from_c(&*record) };
    assert_eq!(record.check(), Ok(()), "a stroke record this build cannot draw");
    Box::into_raw(Box::new(InkCurve::of_record(record.brush, &record.points)))
}

/// What the record's mask leaves of `curve`, which must be the curve of the
/// record's own samples, to be freed with `ink_pieces_free`.
///
/// # Safety
/// `curve` came from `ink_record_curve` and is not yet freed; the record's
/// lists point at their counts of entries.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve_shape(curve: *const InkCurve, record: *const InkStrokeRecord) -> *mut InkPieces {
    assert!(!curve.is_null() && !record.is_null(), "ink_curve_shape: a null argument");
    let record = unsafe { StrokeRecord::from_c(&*record) };
    assert_eq!(record.check(), Ok(()), "a stroke record this build cannot draw");
    Box::into_raw(Box::new(InkPieces { shape: mask(unsafe { &*curve }, &record.areas, &record.places) }))
}

/// Whether the sweep, in the stroke's own coordinates, touches ink the
/// shape left of the curve.
///
/// # Safety
/// `pieces` came from `ink_curve_shape` with this `curve`; neither is freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve_touches(curve: *const InkCurve, pieces: *const InkPieces, sweep: InkSweep) -> bool {
    assert!(!curve.is_null() && !pieces.is_null(), "ink_curve_touches: a null argument");
    unsafe { &*pieces }.shape.touches(unsafe { &*curve }, sweep)
}

/// What a standard eraser's move takes past its circle, held for the app:
/// stretches of the curve, each its points in the stroke's own coordinates.
pub struct InkBite {
    paths: Vec<Vec<InkVertex>>,
}

/// The bite of `sweep` past its circle (`standard_bite`), to be freed with
/// `ink_bite_free`. `others` are the discs of the ink near the stroke that
/// the bite stops short of, in the stroke's own coordinates.
///
/// # Safety
/// As for `ink_curve_touches`; `others` points at `other_count` knots, or
/// `other_count` is 0.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve_bite(
    curve: *const InkCurve,
    pieces: *const InkPieces,
    sweep: InkSweep,
    reach: f32,
    others: *const InkKnot,
    other_count: usize,
) -> *mut InkBite {
    assert!(!curve.is_null() && !pieces.is_null(), "ink_curve_bite: a null argument");
    let others = if other_count == 0 { &[][..] } else { unsafe { slice(others, other_count) } };
    let paths = standard_bite(unsafe { &*curve }, &unsafe { &*pieces }.shape, sweep, reach, others)
        .into_iter()
        .map(|path| path.into_iter().map(|(x, y)| InkVertex { x, y }).collect())
        .collect();
    Box::into_raw(Box::new(InkBite { paths }))
}

/// # Safety
/// `bite` came from `ink_curve_bite` and is not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_bite_count(bite: *const InkBite) -> usize {
    assert!(!bite.is_null(), "ink_bite_count: bite is null");
    unsafe { &*bite }.paths.len()
}

/// One stretch's points, valid until the bite is freed.
///
/// # Safety
/// As for `ink_bite_count`; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_bite_path(bite: *const InkBite, index: usize, count: *mut usize) -> *const InkVertex {
    assert!(!bite.is_null() && !count.is_null(), "ink_bite_path: a null argument");
    let paths = &unsafe { &*bite }.paths;
    assert!(index < paths.len(), "there is no stretch {index} of {}", paths.len());
    unsafe { *count = paths[index].len() };
    paths[index].as_ptr()
}

/// # Safety
/// `bite` came from `ink_curve_bite`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_bite_free(bite: *mut InkBite) {
    assert!(!bite.is_null(), "ink_bite_free: bite is null");
    drop(unsafe { Box::from_raw(bite) });
}

/// # Safety
/// `curve` came from `ink_record_curve`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve_free(curve: *mut InkCurve) {
    assert!(!curve.is_null(), "ink_curve_free: curve is null");
    drop(unsafe { Box::from_raw(curve) });
}

/// Why a record cannot be held, or `None`.
///
/// # Safety
/// As for `ink_record_pieces`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_record_check(record: *const InkStrokeRecord) -> InkReadFault {
    assert!(!record.is_null(), "ink_record_check: record is null");
    match unsafe { StrokeRecord::from_c(&*record) }.check() {
        Ok(()) => InkReadFault::None,
        Err(fault) => fault,
    }
}

/// Whether the sweep, in the record's own coordinates, touches its ink.
///
/// # Safety
/// `pieces` came from `ink_record_pieces` and is not yet freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_pieces_touch(pieces: *const InkPieces, sweep: InkSweep) -> bool {
    assert!(!pieces.is_null(), "ink_pieces_touch: pieces is null");
    let shape = &unsafe { &*pieces }.shape;
    shape.area.as_ref().is_some_and(|area| area.touches(sweep)) || pieces_touch(&shape.pieces, sweep)
}

/// A piece's triangles, to be freed with `ink_vertices_free`.
///
/// # Safety
/// `points` points at `count` curve points, at least one.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_curve_mesh(points: *const InkKnot, count: usize, out_count: *mut usize) -> *mut InkVertex {
    let points = unsafe { slice(points, count) };
    let mut out = Vec::with_capacity(count * 40);
    curve_mesh(points, &mut out);
    unsafe { boxed(out, out_count) }
}

/// Encodes a page's strokes.
pub struct InkPageWriter {
    records: Vec<StrokeRecord>,
    bytes: Vec<u8>,
}

#[unsafe(no_mangle)]
pub extern "C" fn ink_page_writer_new() -> *mut InkPageWriter {
    Box::into_raw(Box::new(InkPageWriter { records: Vec::new(), bytes: Vec::new() }))
}

/// Adds the next stroke, oldest first. A record that fails
/// `ink_record_check` aborts: the app checks what it writes.
///
/// # Safety
/// `writer` is live; the record's lists point at their counts of entries.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_writer_add(writer: *mut InkPageWriter, record: *const InkStrokeRecord) {
    assert!(!writer.is_null() && !record.is_null(), "ink_page_writer_add: a null pointer");
    let record = unsafe { StrokeRecord::from_c(&*record) };
    assert_eq!(record.check(), Ok(()), "a stroke record that may not be written: {record:?}");
    unsafe { &mut *writer }.records.push(record);
}

/// The page's bytes, valid until the writer is freed.
///
/// # Safety
/// `writer` is live; `count` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_writer_bytes(writer: *mut InkPageWriter, count: *mut usize) -> *const u8 {
    assert!(!writer.is_null() && !count.is_null(), "ink_page_writer_bytes: a null pointer");
    let writer = unsafe { &mut *writer };
    writer.bytes = encode_page(&writer.records);
    unsafe { *count = writer.bytes.len() };
    writer.bytes.as_ptr()
}

/// # Safety
/// `writer` came from `ink_page_writer_new`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_writer_free(writer: *mut InkPageWriter) {
    assert!(!writer.is_null(), "ink_page_writer_free: writer is null");
    drop(unsafe { Box::from_raw(writer) });
}

/// A decoded page's strokes.
pub struct InkPageReader {
    records: Vec<StrokeRecord>,
}

/// The page's strokes, or null with `fault` set when the bytes are refused.
///
/// # Safety
/// `bytes` points at `count` bytes (or `count` is 0); `fault` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_reader_new(bytes: *const u8, count: usize, fault: *mut InkReadFault) -> *mut InkPageReader {
    assert!(!fault.is_null(), "ink_page_reader_new: fault is null");
    let bytes = if count == 0 { &[][..] } else { unsafe { slice(bytes, count) } };
    match decode_page(bytes) {
        Ok(records) => {
            unsafe { *fault = InkReadFault::None };
            Box::into_raw(Box::new(InkPageReader { records }))
        }
        Err(error) => {
            unsafe { *fault = error };
            std::ptr::null_mut()
        }
    }
}

/// # Safety
/// `reader` is live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_reader_count(reader: *const InkPageReader) -> usize {
    assert!(!reader.is_null(), "ink_page_reader_count: reader is null");
    unsafe { &*reader }.records.len()
}

/// One stroke, its lists valid until the reader is freed.
///
/// # Safety
/// `reader` is live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_reader_stroke(reader: *const InkPageReader, index: usize) -> InkStrokeRecord {
    assert!(!reader.is_null(), "ink_page_reader_stroke: reader is null");
    let records = &unsafe { &*reader }.records;
    assert!(index < records.len(), "there is no stroke {index} of {}", records.len());
    records[index].to_c()
}

/// # Safety
/// `reader` came from `ink_page_reader_new`, freed once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ink_page_reader_free(reader: *mut InkPageReader) {
    assert!(!reader.is_null(), "ink_page_reader_free: reader is null");
    drop(unsafe { Box::from_raw(reader) });
}

#[cfg(test)]
mod tests {
    use super::*;

    fn brush(kind: InkPenKind) -> InkBrush {
        let settings = InkPenSettings::defaults(kind);
        let thousandths = |v: f32| (v * 1000.0).round() as u16;
        InkBrush {
            kind: kind as u32,
            version: BRUSH_VERSION,
            rgba: 0x141414FF,
            width_um: (settings.width_mm * 1000.0).round() as u32,
            tip_sharpness: thousandths(settings.tip_sharpness),
            pressure_sensitivity: thousandths(settings.pressure_sensitivity),
            tip_flatness: thousandths(settings.tip_flatness),
            stabilization: thousandths(settings.stabilization),
            line: INK_LINE_SOLID,
        }
    }

    fn handwriting(count: usize) -> Vec<InkSample> {
        (0..count)
            .map(|i| {
                let t = 1000.0 + i as f64 / 240.0;
                let a = i as f32 * 0.21;
                InkSample {
                    x: 80.0 + a * 9.0 + (a * 2.3).sin() * 6.0,
                    y: 120.0 + (a * 1.7).cos() * 7.0,
                    t,
                    force: 0.2 + 0.1 * (a * 0.5).sin(),
                    altitude: 1.1,
                    azimuth: -0.6,
                    roll: 0.0,
                }
            })
            .collect()
    }

    fn drawn(kind: InkPenKind, samples: &[InkSample]) -> (InkStroke, StrokeRecord) {
        drawn_with(brush(kind), samples)
    }

    fn drawn_with(brush: InkBrush, samples: &[InkSample]) -> (InkStroke, StrokeRecord) {
        let mut stroke = InkStroke::new(brush.style());
        stroke.add(samples);
        stroke.finish();
        let record = StrokeRecord {
            id: [7; 16],
            brush,
            created_ms: 1_765_000_000_000,
            transform: InkTransform::IDENTITY,
            points: stroke.points().to_vec(),
            areas: vec![],
            places: vec![],
        };
        (stroke, record)
    }

    #[test]
    fn a_stroke_drawn_again_from_its_record_is_the_stroke_that_was_drawn() {
        for kind in [InkPenKind::Fountain, InkPenKind::Ball, InkPenKind::Brush, InkPenKind::Highlighter] {
            let (mut stroke, record) = drawn(kind, &handwriting(150));
            let pieces = record_pieces(record.brush, &record.points, &record.areas, &record.places);
            assert_eq!(pieces.len(), 1);
            let mut mesh = Vec::new();
            curve_mesh(&pieces[0], &mut mesh);
            assert_eq!(mesh, stroke.stable(), "{kind:?}: the record draws differently from the pen");
        }
    }

    #[test]
    fn a_dashed_line_drawn_again_has_its_dashes_where_they_were() {
        for kind in [InkPenKind::Fountain, InkPenKind::Ball, InkPenKind::Brush, InkPenKind::Highlighter] {
            for line in [INK_LINE_DASHED, INK_LINE_DOTTED] {
                let (mut stroke, record) = drawn_with(InkBrush { line, ..brush(kind) }, &handwriting(150));
                let pieces = record_pieces(record.brush, &record.points, &[], &[]);
                assert!(pieces.len() > 3, "{kind:?}: {} dashes", pieces.len());
                assert!(line == INK_LINE_DASHED || pieces.iter().all(|dot| dot.len() == 1));
                let mut mesh = Vec::new();
                pieces.iter().for_each(|piece| curve_mesh(piece, &mut mesh));
                assert_eq!(mesh, stroke.stable(), "{kind:?}: the record draws differently from the pen");
                assert_eq!(decode_page(&encode_page(std::slice::from_ref(&record))), Ok(vec![record]));
            }
        }
    }

    #[test]
    fn a_solid_line_is_written_as_it_was_before_there_were_others_and_a_dashed_one_is_a_newer_brush_to_those_builds() {
        let (_, mut record) = drawn(InkPenKind::Ball, &handwriting(20));
        let solid = encode_stroke_alone(&record);
        assert_eq!(solid[16..18], [InkPenKind::Ball as u8, BRUSH_VERSION as u8]);
        record.brush.line = INK_LINE_DOTTED;
        let mut reader = Reader { bytes: &encode_stroke_alone(&record), at: 17 };
        assert!(reader.varint().unwrap() > u64::from(BRUSH_VERSION));
        // As a line this build has none of is to it.
        record.brush.line = INK_LINE_DOTTED + 1;
        assert_eq!(decode_page(&encode_page(&[record])), Err(InkReadFault::NewerBrush));
    }

    #[test]
    fn an_erase_leaves_every_dash_it_does_not_reach_as_it_was() {
        for line in [INK_LINE_DASHED, INK_LINE_DOTTED] {
            let (_, record) = drawn_with(InkBrush { line, ..brush(InkPenKind::Ball) }, &handwriting(150));
            let whole = record_pieces(record.brush, &record.points, &[], &[]);
            let gone = whole[whole.len() / 2][0];
            let places = [InkPlace { x: (gone.x * 1024.0) as i32, y: (gone.y * 1024.0) as i32 }];
            for kind in [INK_ERASE_STANDARD, INK_ERASE_PRECISE] {
                let areas = [InkArea { radius: 2 * 1024, first: 0, count: 1, kind }];
                let left = record_pieces(record.brush, &record.points, &areas, &places);
                let reaches = |piece: &Vec<InkKnot>| pieces_touch(std::slice::from_ref(piece), InkSweep { ax: gone.x, ay: gone.y, bx: gone.x, by: gone.y, radius: 2.1 });
                let untouched: Vec<_> = whole.iter().filter(|piece| !reaches(piece)).collect();
                assert!(untouched.len() < whole.len() && untouched.len() > 3);
                assert!(untouched.iter().all(|piece| left.contains(piece)), "{line} {kind}: a dash out of reach changed");
                assert!(!left.contains(&whole[whole.len() / 2]));
            }
        }
    }

    #[test]
    fn samples_round_trip_through_whole_numbers() {
        let samples = handwriting(50);
        let start = samples[0].t;
        for sample in &samples {
            let point = InkPoint::quantize(sample, start);
            assert_eq!(InkPoint::quantize(&point.sample(), 0.0), point, "a kept sample is not a fixed point");
            let back = point.sample();
            assert!((back.x - sample.x).abs() <= 0.5 / 1024.0 + 1e-4 && (back.y - sample.y).abs() <= 0.5 / 1024.0 + 1e-4);
        }
    }

    #[test]
    fn a_page_round_trips() {
        let (_, mut first) = drawn(InkPenKind::Fountain, &handwriting(120));
        first.areas = vec![
            InkArea { radius: 3 * 1024, first: 0, count: 2, kind: INK_ERASE_STANDARD },
            InkArea { radius: 1024, first: 2, count: 1, kind: INK_ERASE_PRECISE },
        ];
        first.places = vec![InkPlace { x: 100 * 1024, y: 0 }, InkPlace { x: 100 * 1024, y: 300 * 1024 }, InkPlace { x: 7, y: -9 }];
        let (_, mut second) = drawn(InkPenKind::Highlighter, &handwriting(40));
        second.transform = InkTransform { a: 65536, b: 300, c: -300, d: 65536, tx: 5 * 1024, ty: -77 };
        second.id = [9; 16];
        let bytes = encode_page(&[first.clone(), second.clone()]);
        assert_eq!(decode_page(&bytes), Ok(vec![first, second]));
        let per_sample = bytes.len() as f32 / 160.0;
        assert!(per_sample < 12.0, "{per_sample} bytes a sample");
    }

    #[test]
    fn a_corrupt_page_is_refused_and_never_traps() {
        let (_, record) = drawn(InkPenKind::Ball, &handwriting(60));
        let bytes = encode_page(&[record]);
        assert_eq!(decode_page(&[]), Err(InkReadFault::Truncated));
        assert_eq!(decode_page(&[PAGE_FORMAT + 1, 0]), Err(InkReadFault::UnknownFormat));
        for end in 0..bytes.len() {
            assert!(decode_page(&bytes[..end]).is_err(), "a page cut at {end} bytes was read");
        }
        let mut longer = bytes.clone();
        longer.push(0);
        assert_eq!(decode_page(&longer), Err(InkReadFault::Truncated));
        // Every single-byte change either reads or is refused; none traps.
        for at in 0..bytes.len() {
            for flip in [0x01u8, 0x80, 0xFF] {
                let mut changed = bytes.clone();
                changed[at] ^= flip;
                let _ = decode_page(&changed);
            }
        }
    }

    #[test]
    fn an_erase_of_a_kind_this_build_does_not_know_is_refused() {
        let (_, mut record) = drawn(InkPenKind::Ball, &handwriting(20));
        record.places = vec![InkPlace { x: 0, y: 0 }];
        record.areas = vec![InkArea { radius: 1024, first: 0, count: 1, kind: INK_ERASE_PRECISE + 1 }];
        assert_eq!(record.check(), Err(InkReadFault::BadMask));
        assert_eq!(decode_page(&encode_page(&[record])), Err(InkReadFault::BadMask));
    }

    #[test]
    fn a_stroke_from_no_time_a_clock_gives_is_refused() {
        let (_, mut record) = drawn(InkPenKind::Ball, &handwriting(20));
        record.created_ms = MAX_TIME_MS as i64;
        assert_eq!(record.check(), Ok(()));
        record.created_ms = i64::MAX;
        assert_eq!(record.check(), Err(InkReadFault::BadSamples));
        record.created_ms = i64::MIN;
        assert_eq!(decode_page(&encode_page(&[record])), Err(InkReadFault::BadSamples));
    }

    #[test]
    fn a_newer_brush_is_refused_by_name() {
        let (_, mut record) = drawn(InkPenKind::Ball, &handwriting(20));
        record.brush.version = BRUSH_VERSION + 1;
        let bytes = encode_page(&[record]);
        assert_eq!(decode_page(&bytes), Err(InkReadFault::NewerBrush));
    }

    #[test]
    fn a_mask_takes_the_ink_under_it_and_leaves_the_rest() {
        let (_, record) = drawn(InkPenKind::Ball, &handwriting(150));
        let whole = record_pieces(record.brush, &record.points, &[], &[]);
        let middle = whole[0][whole[0].len() / 2];
        let places = [InkPlace { x: (middle.x * 1024.0) as i32, y: -100 * 1024 }, InkPlace { x: (middle.x * 1024.0) as i32, y: 400 * 1024 }];
        let areas = [InkArea { radius: 2 * 1024, first: 0, count: 2, kind: INK_ERASE_STANDARD }];
        let pieces = record_pieces(record.brush, &record.points, &areas, &places);
        assert!(pieces.len() >= 2, "a line across the stroke cut it into {} pieces", pieces.len());
        for point in pieces.iter().flatten() {
            assert!((point.x - middle.x).abs() >= 2.0, "ink left under the eraser at {point:?}");
        }
        let sweep = InkSweep { ax: middle.x, ay: -100.0, bx: middle.x, by: 400.0, radius: 2.0 };
        assert!(pieces_touch(&whole, sweep));
        assert!(!pieces_touch(&pieces, sweep));
    }

    #[test]
    fn a_mask_over_everything_leaves_nothing() {
        let (_, record) = drawn(InkPenKind::Brush, &handwriting(40));
        let places = [InkPlace { x: 0, y: 0 }];
        let areas = [InkArea { radius: 10_000 * 1024, first: 0, count: 1, kind: INK_ERASE_STANDARD }];
        assert!(record_pieces(record.brush, &record.points, &areas, &places).is_empty());
    }
}
