import CoreGraphics
import Foundation
import Synchronization
import TNCore

/// The pens a stroke is drawn with, and the one kind of stroke no pen draws:
/// a fill, an area painted one color (`Fill.swift`). The raw values are the engine's pen
/// numbers (`crates/tubercore`) and the ones a page's ink is written with, so a
/// case is never renumbered.
package enum PenKind: UInt32, Sendable, Codable {
    case fountain = 0
    case ball = 1
    case brush = 2
    case highlighter = 3
    case fill = 4

    /// The one translucent pen. The engine draws every pen as an opaque
    /// shape; a page's highlighter shapes are laid on it together, below
    /// the other ink, at this opacity, so where highlights cross they do
    /// not darken and a highlight never dims the writing it marks.
    package var isHighlighter: Bool { self == .highlighter }

    package static let highlighterOpacity: Double = 0.4
}

/// A pen as a person set it, in the whole numbers a stroke keeps: the
/// kind decides the shape, the colour paints it, and the rest made the
/// widths. A stroke's brush is its pen and the brush version that draws it.
package struct Pen: Sendable, Equatable, Codable {
    package var kind: PenKind
    package var color: RGBA8
    /// Width at ordinary pressure, in micrometres.
    package var widthMicrometres: UInt32
    /// Each 0 to 1000: thousandths of the engine's 0-to-1 settings.
    package var tipSharpness: UInt16
    package var pressureSensitivity: UInt16
    package var tipFlatness: UInt16
    package var stabilization: UInt16
    /// Solid, or in the engine's dashes or dots (`dash.rs`).
    package var line: LineLook

    package init(
        kind: PenKind,
        color: RGBA8,
        widthMicrometres: UInt32,
        tipSharpness: UInt16,
        pressureSensitivity: UInt16,
        tipFlatness: UInt16,
        stabilization: UInt16,
        line: LineLook = .solid
    ) {
        self.kind = kind
        self.color = color
        self.widthMicrometres = widthMicrometres
        self.tipSharpness = tipSharpness
        self.pressureSensitivity = pressureSensitivity
        self.tipFlatness = tipFlatness
        self.stabilization = stabilization
        self.line = line
    }

    package var widthMM: Double { Double(widthMicrometres) / 1000 }

    /// Width in page points: a page point is 1/72 inch.
    package var widthPoints: Double { widthMM * 72 / 25.4 }

    /// The same pen at another width, in millimetres.
    package func width(mm: Double) -> Pen {
        var pen = self
        pen.widthMicrometres = UInt32((mm * 1000).rounded())
        return pen
    }

    /// The engine's own check: a pen it can draw.
    package var isValid: Bool { InkEngine.check(self, version: InkEngine.brushVersion) }

    /// One of the settings, in thousandths.
    package subscript(_ setting: PenSetting) -> UInt16 {
        get {
            switch setting {
            case .tipSharpness: tipSharpness
            case .pressureSensitivity: pressureSensitivity
            case .tipFlatness: tipFlatness
            case .stabilization: stabilization
            }
        }
        set {
            switch setting {
            case .tipSharpness: tipSharpness = newValue
            case .pressureSensitivity: pressureSensitivity = newValue
            case .tipFlatness: tipFlatness = newValue
            case .stabilization: stabilization = newValue
            }
        }
    }
}

/// A pen's settings after its width, each 0 to 1000. Which a pen reads is
/// the engine's to say (`InkEngine.settings(_:)`); a pen ignores the rest.
package enum PenSetting: Sendable, CaseIterable {
    case tipSharpness, pressureSensitivity, tipFlatness, stabilization
}

/// Identities are separate types (`Docs/Contract.md`, Vocabulary). A
/// stroke has one from birth, which every later edit of it keeps, so an
/// erase or a move names the stroke it changed.
package struct StrokeID: Hashable, Sendable {
    package let raw: UUID
    package init(_ raw: UUID = UUID()) { self.raw = raw }
}

/// One real Pencil sample as a page keeps it: whole numbers.
package struct StrokeSample: Sendable, Equatable {
    /// 0.1 ms after the stroke's first sample.
    package let t: UInt32
    /// 1/1024 page point.
    package let x: Int32
    package let y: Int32
    /// Over the most the device reports, 0 to 65535.
    package let force: UInt16
    /// Over a full turn, 0 to 65535.
    package let altitude: UInt16
    package let azimuth: UInt16
    package let roll: UInt16

    package init(t: UInt32, x: Int32, y: Int32, force: UInt16, altitude: UInt16, azimuth: UInt16, roll: UInt16) {
        self.t = t
        self.x = x
        self.y = y
        self.force = force
        self.altitude = altitude
        self.azimuth = azimuth
        self.roll = roll
    }

    package static let positionUnits: Double = 1024

    package var point: CGPoint { CGPoint(x: Double(x) / Self.positionUnits, y: Double(y) / Self.positionUnits) }
}

/// A stroke's transform: a page point is `affine` applied to a point of
/// the stroke. Whole numbers, as everything a stroke keeps: the linear part
/// in 1/65536, the translation in 1/1024 page point.
package struct StrokeTransform: Sendable, Equatable {
    package let a: Int32, b: Int32, c: Int32, d: Int32
    package let tx: Int32, ty: Int32

    package init(a: Int32, b: Int32, c: Int32, d: Int32, tx: Int32, ty: Int32) {
        self.a = a
        self.b = b
        self.c = c
        self.d = d
        self.tx = tx
        self.ty = ty
    }

    package static let identity = StrokeTransform(a: 65536, b: 0, c: 0, d: 65536, tx: 0, ty: 0)

    /// The nearest whole-number transform, or nil for one that is not
    /// invertible or does not fit.
    package init?(_ affine: CGAffineTransform) {
        func linear(_ v: CGFloat) -> Int32? {
            let scaled = (v * 65536).rounded()
            return scaled.isFinite && abs(scaled) < Double(Int32.max) ? Int32(scaled) : nil
        }
        func shift(_ v: CGFloat) -> Int32? {
            let scaled = (v * StrokeSample.positionUnits).rounded()
            return scaled.isFinite && abs(scaled) < Double(Int32.max) ? Int32(scaled) : nil
        }
        guard let a = linear(affine.a), let b = linear(affine.b), let c = linear(affine.c), let d = linear(affine.d),
              let tx = shift(affine.tx), let ty = shift(affine.ty),
              Int64(a) * Int64(d) - Int64(b) * Int64(c) != 0
        else { return nil }
        self.init(a: a, b: b, c: c, d: d, tx: tx, ty: ty)
    }

    package var affine: CGAffineTransform {
        CGAffineTransform(
            a: Double(a) / 65536, b: Double(b) / 65536, c: Double(c) / 65536, d: Double(d) / 65536,
            tx: Double(tx) / StrokeSample.positionUnits, ty: Double(ty) / StrokeSample.positionUnits
        )
    }
}

/// One erase of a stroke: the line the eraser swept, in the stroke's own
/// coordinates, `radius` either side, in 1/1024 page point. Kept in the
/// stroke's coordinates so that the erased part moves with the stroke.
package struct EraseArea: Sendable, Equatable {
    package let radius: UInt32
    package let places: [Place]
    package let kind: Kind

    /// What the erase does to the ink under it. The raw values are the
    /// engine's (`INK_ERASE_*` in `crates/tubercore/src/mask.rs`), and the
    /// ones a page's ink is written with, so a case is never renumbered.
    package enum Kind: UInt32, Sendable, Equatable {
        /// Takes the whole width of the line wherever it touches it: the
        /// part of the stroke the eraser passed over goes, and the rest stays
        /// as pieces with round ends.
        case standard = 0
        /// Cuts the line exactly along the eraser's outline.
        case precise = 1
    }

    package struct Place: Sendable, Equatable {
        package let x: Int32
        package let y: Int32
        package init(x: Int32, y: Int32) { self.x = x; self.y = y }
    }

    package init(radius: UInt32, places: [Place], kind: Kind) {
        TNPrecondition.require(radius > 0 && !places.isEmpty, "an erase area with radius \(radius) and \(places.count) places")
        self.radius = radius
        self.places = places
        self.kind = kind
    }
}

/// What carves one point of a piece of ink, its disc and the quad to the
/// next point: `count` of its shape's capsules from `first`. `covered` when
/// one capsule holds the whole disc, so the point draws nothing of its own
/// and carries the line to the edge of the cut.
package struct KnotCut: Sendable, Equatable {
    package let first: UInt32
    package let count: UInt32
    package let covered: Bool

    package init(first: UInt32, count: UInt32, covered: Bool) {
        self.first = first
        self.count = count
        self.covered = covered
    }
}

/// One move of a precise erase, in the stroke's own coordinates: the ink
/// within `r` of the segment from `a` to `b` is cut away.
package struct EraseCapsule: Sendable, Equatable {
    package let ax: Float
    package let ay: Float
    package let bx: Float
    package let by: Float
    package let r: Float

    package init(ax: Float, ay: Float, bx: Float, by: Float, r: Float) {
        self.ax = ax
        self.ay = ay
        self.bx = bx
        self.by = by
        self.r = r
    }
}

/// A stroke: what a page keeps of it, and the shape drawn from that.
///
/// What it keeps is its input: an identity from birth, the pen and the
/// brush version that draw it, when it began, every real Pencil sample,
/// its transform and its mask. Its shape is drawn again from those by the
/// engine and cached here; it is never stored. Immutable, and a class so
/// that every revision of a page shares its strokes: a revision is an array
/// of references, and an edit makes a new stroke, never changes one.
package final class InkStroke: Sendable, Equatable {
    package let id: StrokeID
    package let pen: Pen
    package let brushVersion: UInt32
    /// Milliseconds since 1970: when it was put on the page, which is its
    /// place in the page's order (`PageStack`).
    package let created: Int64
    package let transform: StrokeTransform
    package let samples: [StrokeSample]
    package let mask: [EraseArea]
    /// The sticky note or the cell it is on, if it is on one (`InkHold.swift`).
    package let hold: InkHold?
    /// What it is of a task, if it is of one (`PageTask.swift`).
    package let task: TaskMark?

    /// The pieces of ink the mask left, in the stroke's own coordinates,
    /// and their bounds on the page. Drawn on first use.
    private let shape = Mutex<Shape?>(nil)
    /// The curve before the mask, which every revision of the same samples
    /// shares: a stroke erased on every move of the Pencil is masked again
    /// from it, not drawn again from its samples.
    private let curve: InkEngine.CurveCache

    package struct Shape: Sendable {
        /// Each piece the centres and half-widths of the discs it is drawn
        /// with, in the stroke's own coordinates.
        package let pieces: [[InkKnot]]
        /// For each piece, what carves each of its points, which every
        /// renderer subtracts; nil when no precise erase reaches the stroke.
        package let cuts: [[KnotCut]]?
        /// The capsules the cuts index, or for a fill all that cut it.
        package let capsules: [EraseCapsule]
        /// What is left of a fill, which has no pieces; nil for a line.
        package let area: FilledArea?
        /// Every disc, on the page: null when the mask took everything.
        package let bounds: CGRect
        /// The engine's own copy, for the eraser's question of what is
        /// touched.
        let engine: InkEngine.ShapeHandle
    }

    package convenience init(
        id: StrokeID,
        pen: Pen,
        brushVersion: UInt32,
        created: Int64,
        transform: StrokeTransform,
        samples: [StrokeSample],
        mask: [EraseArea],
        hold: InkHold? = nil,
        task: TaskMark? = nil
    ) {
        self.init(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: InkEngine.CurveCache())
    }

    private init(
        id: StrokeID,
        pen: Pen,
        brushVersion: UInt32,
        created: Int64,
        transform: StrokeTransform,
        samples: [StrokeSample],
        mask: [EraseArea],
        hold: InkHold?,
        task: TaskMark?,
        curve: InkEngine.CurveCache
    ) {
        TNPrecondition.require(InkEngine.check(pen, version: brushVersion), "a stroke with a brush this build cannot draw: \(pen) v\(brushVersion)")
        TNPrecondition.require(!samples.isEmpty, "a stroke with no samples")
        TNPrecondition.require(zip(samples, samples.dropFirst()).allSatisfy { $0.t <= $1.t }, "a stroke whose samples run back in time")
        self.id = id
        self.pen = pen
        self.brushVersion = brushVersion
        self.created = created
        self.transform = transform
        self.samples = samples
        self.mask = mask
        self.hold = hold
        self.task = task
        self.curve = curve
    }

    package static func == (lhs: InkStroke, rhs: InkStroke) -> Bool {
        lhs === rhs
            || (lhs.id == rhs.id && lhs.pen == rhs.pen && lhs.brushVersion == rhs.brushVersion
                && lhs.created == rhs.created && lhs.transform == rhs.transform
                && lhs.samples == rhs.samples && lhs.mask == rhs.mask && lhs.hold == rhs.hold
                && lhs.task == rhs.task)
    }

    package var drawn: Shape {
        shape.withLock { cached in
            if let cached { return cached }
            let drawn = InkEngine.shape(of: self, from: curve)
            var bounds = CGRect.null
            let affine = transform.affine
            for knot in drawn.pieces.joined() {
                let r = Double(knot.r)
                let disc = CGRect(x: Double(knot.x) - r, y: Double(knot.y) - r, width: 2 * r, height: 2 * r)
                bounds = bounds.union(disc.applying(affine))
            }
            for point in drawn.area?.rings.joined().map({ $0 }) ?? [] {
                bounds = bounds.union(CGRect(origin: CGPoint(x: Double(point.x), y: Double(point.y)).applying(affine), size: .zero))
            }
            let made = Shape(pieces: drawn.pieces, cuts: drawn.cuts, capsules: drawn.capsules, area: drawn.area, bounds: bounds, engine: drawn.engine)
            cached = made
            return made
        }
    }

    /// The engine's own curve and shape of it, for as long as this is held.
    var engine: (curve: OpaquePointer, shape: OpaquePointer) { InkEngine.pointers(curve, drawn.engine) }

    /// Every disc of the ink on the page; null when there is none left.
    package var bounds: CGRect { drawn.bounds }

    /// False once the mask has taken all of it.
    package var isVisible: Bool {
        let shape = drawn
        return !shape.pieces.isEmpty || shape.area != nil
    }

    // MARK: Edits: each makes a new stroke with the same identity

    /// Moved on the page by itself: `affine` after the transform it has, and
    /// off the note it was on (`Ink.settling(_:on:)`).
    package func transformed(by affine: CGAffineTransform) -> InkStroke? {
        guard let next = StrokeTransform(transform.affine.concatenating(affine)) else { return nil }
        return with(transform: next, hold: nil)
    }

    /// With one more erase area, or with its last area replaced: an eraser
    /// drag extends one area per stroke rather than adding one per sample.
    package func erasing(_ area: EraseArea, replacingLast: Bool) -> InkStroke {
        var next = mask
        if replacingLast { next.removeLast() }
        next.append(area)
        return with(mask: next)
    }

    /// With `areas` after the mask it has: an eraser drag's area and the
    /// bites it took, put on the stroke as it was before the drag.
    package func erasing(_ areas: [EraseArea]) -> InkStroke {
        with(mask: mask + areas)
    }

    /// The standard eraser's bite past its circle, for one move of the
    /// eraser on the page, as standard areas along the stretches of line it
    /// takes, in the stroke's own coordinates at the smallest radius: as
    /// much again of the line as `reach`, the circle's radius on the page,
    /// from each place `sweep` cuts it, stopping short where it runs into
    /// `others`' ink or a far part of its own (*Each eraser does one thing
    /// to ink, at its own size*). This stroke among `others` is passed over.
    package func standardBite(_ sweep: EraserSweep, reach: Double, stoppingAt others: [InkStroke]) -> [EraseArea] {
        let affine = transform.affine
        let inverse = affine.inverted()
        let scale = sqrt(abs(affine.a * affine.d - affine.b * affine.c))
        // Where the bite can reach: the sweep, a reach further along the
        // line, and the line's width either side.
        let pad = reach + 4 * halfWidth + 2
        let region = sweep.bounds.insetBy(dx: -pad, dy: -pad)
        var knots: [InkKnot] = []
        for other in others where other !== self && other.bounds.intersects(region) {
            let otherAffine = other.transform.affine
            let otherScale = sqrt(abs(otherAffine.a * otherAffine.d - otherAffine.b * otherAffine.c))
            let shape = other.drawn
            for (p, piece) in shape.pieces.enumerated() {
                for (k, knot) in piece.enumerated() {
                    if let cuts = shape.cuts, cuts[p][k].covered { continue }
                    let r = Double(knot.r) * otherScale
                    let page = CGPoint(x: Double(knot.x), y: Double(knot.y)).applying(otherAffine)
                    guard region.insetBy(dx: -r, dy: -r).contains(page) else { continue }
                    let own = page.applying(inverse)
                    knots.append(InkKnot(x: Float(own.x), y: Float(own.y), r: Float(r / scale)))
                }
            }
        }
        let shape = drawn
        let paths = InkEngine.bite(sweep.into(self), reach: reach / max(scale, 1e-6), others: knots, curve: curve, shape: shape.engine)
        let units = StrokeSample.positionUnits
        return paths.compactMap { path in
            let places = path.map { EraseArea.Place(x: Int32(($0.x * units).rounded()), y: Int32(($0.y * units).rounded())) }
            return places.isEmpty ? nil : EraseArea(radius: 1, places: places, kind: .standard)
        }
    }

    /// The same ink as a new stroke put on the page at `created`: a copy, or
    /// ink that takes another place in the page's order. A stroke's record,
    /// its time in it, is written once (`Docs/Format.md`).
    package func renewed(at created: Int64) -> InkStroke {
        InkStroke(id: StrokeID(), pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: curve)
    }

    /// The same stroke as if it had been made at `created`: for a page that is
    /// read or copied from and never kept, since a stroke's time is written
    /// once.
    func timed(at created: Int64) -> InkStroke {
        InkStroke(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: curve)
    }

    /// The line a dashed one is the dashes of, with the same ink erased.
    package var solid: InkStroke {
        guard pen.line != .solid else { return self }
        var pen = pen
        pen.line = .solid
        return InkStroke(
            id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task,
            curve: InkEngine.CurveCache()
        )
    }

    /// The same samples, so the same curve: a revision shares it.
    private func with(mask: [EraseArea]) -> InkStroke {
        InkStroke(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: curve)
    }

    func with(transform: StrokeTransform, hold: InkHold?) -> InkStroke {
        InkStroke(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: curve)
    }

    /// As much of a task as `task` says, or of none.
    package func with(task: TaskMark?) -> InkStroke {
        task == self.task ? self : InkStroke(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task, curve: curve)
    }

    // MARK: Questions the tools ask

    /// Whether a sweep on the page touches any of the ink left. The engine
    /// answers from a grid of the curve, so it costs what is near the
    /// sweep, not the whole stroke.
    package func touches(_ sweep: EraserSweep) -> Bool {
        guard bounds.intersects(sweep.bounds) else { return false }
        let shape = drawn
        return InkEngine.touches(sweep.into(self), curve: curve, shape: shape.engine)
    }

    /// The stroke's discs' centres on the page, for the gestures and the
    /// lasso, which read the line rather than its edges: every point with
    /// ink of its own left, so not one a precise cut covers. A fill is no
    /// line and has none.
    package var pagePoints: [CGPoint] { pageLines.flatMap(\.self) }

    /// The same centres as the lines of ink they are on: one line for a
    /// stroke nothing was erased from, and one for each part of one an
    /// eraser left. A dashed line is one all the same: its dashes are how it
    /// looks, and not where the pen went.
    package var pageLines: [[CGPoint]] {
        let affine = transform.affine
        let shape = solid.drawn
        guard let cuts = shape.cuts else {
            return shape.pieces.map { $0.map { CGPoint(x: Double($0.x), y: Double($0.y)).applying(affine) } }
        }
        var lines: [[CGPoint]] = []
        for (piece, cut) in zip(shape.pieces, cuts) {
            var line: [CGPoint] = []
            for (knot, carve) in zip(piece, cut) {
                guard !carve.covered else {
                    if !line.isEmpty { lines.append(line) }
                    line = []
                    continue
                }
                line.append(CGPoint(x: Double(knot.x), y: Double(knot.y)).applying(affine))
            }
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }

    /// The stroke's half-width at ordinary pressure, on the page.
    package var halfWidth: Double {
        let affine = transform.affine
        return pen.widthPoints / 2 * sqrt(abs(affine.a * affine.d - affine.b * affine.c))
    }
}

/// A page's ink: its strokes, oldest first, which is the order they are
/// drawn in. A value; empty means no strokes.
package struct Ink: Sendable, Equatable {
    package var strokes: [InkStroke]

    package init(strokes: [InkStroke] = []) {
        self.strokes = strokes
    }

    package var isEmpty: Bool { strokes.isEmpty }

    /// The union of every stroke's ink, or null for none.
    package var bounds: CGRect {
        strokes.reduce(CGRect.null) { $0.union($1.bounds) }
    }

    package static func == (lhs: Ink, rhs: Ink) -> Bool {
        lhs.strokes.count == rhs.strokes.count && zip(lhs.strokes, rhs.strokes).allSatisfy { $0 == $1 }
    }
}

/// An eraser's move from one point to another, `radius` either side.
package struct EraserSweep: Sendable, Equatable {
    package let from: CGPoint
    package let to: CGPoint
    package let radius: Double

    package init(from: CGPoint, to: CGPoint, radius: Double) {
        TNPrecondition.require(radius.isFinite && radius > 0, "an eraser sweep with radius \(radius)")
        self.from = from
        self.to = to
        self.radius = radius
    }

    /// Everything the sweep can touch.
    package var bounds: CGRect {
        CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
            .insetBy(dx: -radius, dy: -radius)
    }

    /// The same sweep in a stroke's own coordinates: before its transform,
    /// the radius scaled by how much the transform scales area.
    package func into(_ stroke: InkStroke) -> EraserSweep {
        let affine = stroke.transform.affine
        let inverse = affine.inverted()
        let scale = sqrt(abs(affine.a * affine.d - affine.b * affine.c))
        return EraserSweep(from: from.applying(inverse), to: to.applying(inverse), radius: radius / scale)
    }

    package func distance(to point: CGPoint) -> Double {
        let (dx, dy) = (to.x - from.x, to.y - from.y)
        let lengthSquared = dx * dx + dy * dy
        let t = lengthSquared < 1e-12 ? 0 : max(0, min(1, ((point.x - from.x) * dx + (point.y - from.y) * dy) / lengthSquared))
        return hypot(point.x - (from.x + dx * t), point.y - (from.y + dy * t))
    }
}
