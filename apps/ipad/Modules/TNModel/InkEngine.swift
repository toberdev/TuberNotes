import CoreGraphics
import Foundation
import Synchronization
internal import TuberCore
import TNCore

/// The Swift face of the Rust ink engine, `crates/tubercore`. This file and no
/// other names it: every stroke's shape, live or kept, and every page's ink
/// bytes come through here, so the canvas, the renderer and the notebook
/// draw the same shapes, and another platform gets them from the same
/// crate.
///
/// The engine aborts on a value it calls invalid (`panic = "abort"`). Every
/// value is checked on this side first, with `TNPrecondition`, so a trap
/// names what was wrong in the app's own words, and bytes from a file are
/// refused by the engine's reader, which never aborts on what it reads.
package enum InkEngine {
    /// The brush version a new stroke is drawn with, and the newest this
    /// build can draw.
    package static let brushVersion = ink_brush_version()

    /// The identity the core derives for a board's tile: `TileID`'s, which
    /// alone asks. The log names the tile by it, so the two cannot differ.
    static func tileID(board: UUID, column: Int32, row: Int32) -> UUID {
        var id = uuid_t(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeBytes(of: board.uuid) { board in
            withUnsafeMutableBytes(of: &id) { id in
                tn_tile_id(
                    board.assumingMemoryBound(to: UInt8.self).baseAddress!, column, row,
                    id.assumingMemoryBound(to: UInt8.self).baseAddress!
                )
            }
        }
        return UUID(uuid: id)
    }

    /// The identity the core derives for a page's own ply: `PlyID(ownOf:)`'s,
    /// which alone asks.
    static func plyID(page: UUID) -> UUID {
        var id = uuid_t(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeBytes(of: page.uuid) { page in
            withUnsafeMutableBytes(of: &id) { id in
                tn_ply_id(page.assumingMemoryBound(to: UInt8.self).baseAddress!, id.assumingMemoryBound(to: UInt8.self).baseAddress!)
            }
        }
        return UUID(uuid: id)
    }

    /// The identity the core derives for a table's cell: `TableCell`'s, which
    /// alone asks.
    static func cellID(row: UUID, column: UUID) -> UUID {
        var id = uuid_t(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
        withUnsafeBytes(of: row.uuid) { row in
            withUnsafeBytes(of: column.uuid) { column in
                withUnsafeMutableBytes(of: &id) { id in
                    tn_cell_id(
                        row.assumingMemoryBound(to: UInt8.self).baseAddress!, column.assumingMemoryBound(to: UInt8.self).baseAddress!,
                        id.assumingMemoryBound(to: UInt8.self).baseAddress!
                    )
                }
            }
        }
        return UUID(uuid: id)
    }

    /// The pen as it comes, at its middle width.
    package static func defaults(_ kind: PenKind, color: RGBA8) -> Pen {
        let settings = ink_pen_defaults(kind.rawValue)
        let thousandths = { (v: Float) in UInt16((v * 1000).rounded()) }
        return Pen(
            kind: kind,
            color: color,
            widthMicrometres: UInt32((settings.width_mm * 1000).rounded()),
            tipSharpness: thousandths(settings.tip_sharpness),
            pressureSensitivity: thousandths(settings.pressure_sensitivity),
            tipFlatness: thousandths(settings.tip_flatness),
            stabilization: thousandths(settings.stabilization)
        )
    }

    /// The kind's three widths in millimetres, thinnest first.
    package static func widthPresetsMM(_ kind: PenKind) -> [Double] {
        (0..<3).map { (Double(ink_pen_width_preset(kind.rawValue, $0)) * 1000).rounded() / 1000 }
    }

    /// The settings the pen reads, in `PenSetting` order. The engine's
    /// answer, so a pen menu offers exactly what the pen draws with.
    package static func settings(_ kind: PenKind) -> [PenSetting] {
        let bits = ink_pen_settings(kind.rawValue)
        return PenSetting.allCases.filter { setting in
            let bit: UInt32 = switch setting {
            case .tipSharpness: UInt32(INK_SETTING_TIP_SHARPNESS)
            case .pressureSensitivity: UInt32(INK_SETTING_PRESSURE_SENSITIVITY)
            case .tipFlatness: UInt32(INK_SETTING_TIP_FLATNESS)
            case .stabilization: UInt32(INK_SETTING_STABILIZATION)
            }
            return bits & bit != 0
        }
    }

    // MARK: Appearance

    /// The night twin of a colour: `night_twin` in `appearance.rs`, the one
    /// home of the mapping. Its own inverse to within a byte's rounding.
    package static func nightTwin(_ color: RGBA8) -> RGBA8 {
        RGBA8(rgba: ink_night_twin(color.rgba))
    }

    /// The colour a pen's stroke is drawn in on a page of either
    /// appearance: the twin by night, but for the highlighter.
    package static func drawnColor(of pen: Pen, dark: Bool) -> RGBA8 {
        RGBA8(rgba: ink_pen_rgba(pen.kind.rawValue, pen.color.rgba, dark))
    }

    /// The paper of a page of either appearance.
    package static func paper(dark: Bool) -> RGBA8 {
        RGBA8(rgba: ink_paper_rgba(dark))
    }

    /// The color the highlighter lays for a color of a palette: its hue, as
    /// light on white paper as every other highlight, so that ink of the same
    /// color reads on it (the Contract's *A highlight is as light as any
    /// other*). One that is a highlight already comes back as it is.
    package static func highlight(_ color: RGBA8) -> RGBA8 {
        RGBA8(rgba: ink_highlight(color.rgba, PenKind.highlighterOpacity))
    }

    /// `color` moved just far enough to have a contrast of `least` with
    /// `paper`, its hue kept.
    package static func legible(_ color: RGBA8, on paper: RGBA8, least: Double) -> RGBA8 {
        TNPrecondition.require(least >= 1 && least <= 4.58, "a contrast not every paper has: \(least)")
        return RGBA8(rgba: ink_legible(color.rgba, paper.rgba, least))
    }

    static func tint(of color: RGBA8) -> ColorTint {
        let tint = ink_tint(color.rgba)
        return ColorTint(hue: tint.hue, vividness: tint.vividness, lightness: tint.lightness)
    }

    static func color(of tint: ColorTint) -> RGBA8 {
        RGBA8(rgba: ink_tint_rgba(InkTint(hue: tint.hue, vividness: tint.vividness, lightness: tint.lightness)))
    }

    /// The few colors a photo is made of, the one there is most of first.
    package static func photoColors(_ pixels: [RGBA8], most: Int) -> [RGBA8] {
        TNPrecondition.require(most > 0, "\(most) colors asked of a photo")
        var colors = [UInt32](repeating: 0, count: most)
        let found = pixels.map(\.rgba).withUnsafeBufferPointer { pixels in
            colors.withUnsafeMutableBufferPointer { ink_photo_colors(pixels.baseAddress, pixels.count, $0.baseAddress, most) }
        }
        return colors.prefix(found).map(RGBA8.init(rgba:))
    }

    static func check(_ pen: Pen, version: UInt32) -> Bool {
        ink_brush_check(brush(pen, version: version)) == InkBrushFaultNone
    }

    fileprivate static func brush(_ pen: Pen, version: UInt32) -> InkBrush {
        InkBrush(
            kind: pen.kind.rawValue,
            version: version,
            rgba: pen.color.rgba,
            width_um: pen.widthMicrometres,
            tip_sharpness: pen.tipSharpness,
            pressure_sensitivity: pen.pressureSensitivity,
            tip_flatness: pen.tipFlatness,
            stabilization: pen.stabilization,
            line: number(of: pen.line)
        )
    }

    /// The engine's number for a line, which is the page's.
    private static func number(of line: LineLook) -> UInt32 {
        switch line {
        case .solid: UInt32(INK_LINE_SOLID)
        case .dashed: UInt32(INK_LINE_DASHED)
        case .dotted: UInt32(INK_LINE_DOTTED)
        }
    }

    // MARK: Shapes

    /// A stroke's curve before its mask, as the engine holds it, with the
    /// grid that finds its points near an eraser: drawn once for a stroke's
    /// samples and shared by every revision of them. Made on first use, as
    /// a stroke's shape is.
    package final class CurveCache: Sendable {
        fileprivate let curve = Mutex<EngineCurve?>(nil)

        package init() {}

        /// The curve of a stroke whose shape was drawn from it.
        fileprivate var made: OpaquePointer {
            guard let curve = curve.withLock({ $0 }) else { TNPrecondition.fail("a shape asked about before its curve was drawn") }
            return curve.pointer
        }

        fileprivate func pointer(for stroke: InkStroke) -> EngineCurve {
            curve.withLock { held in
                if let held { return held }
                let made = EngineCurve(withRecord(stroke) { record in
                    guard let curve = ink_record_curve(record) else { TNPrecondition.fail("the engine drew no curve") }
                    return curve
                })
                held = made
                return made
            }
        }
    }

    /// The engine's curve, freed with the last stroke that shares it. The
    /// engine never changes a curve once drawn and builds its grid under a
    /// lock of its own, so any thread may ask.
    fileprivate final class EngineCurve: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { ink_curve_free(pointer) }
    }

    /// What the engine keeps of a shape after the app has copied its lists:
    /// which points have ink left, for `touches`.
    package final class ShapeHandle: @unchecked Sendable {
        fileprivate let pointer: OpaquePointer
        fileprivate init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { ink_pieces_free(pointer) }
    }

    /// The stroke's pieces of ink, drawn again from its curve by its brush
    /// version's pen, less its mask, in its own coordinates, with what
    /// carves them.
    static func shape(of stroke: InkStroke, from cache: CurveCache)
        -> (pieces: [[InkKnot]], cuts: [[KnotCut]]?, capsules: [EraseCapsule], area: FilledArea?, engine: ShapeHandle)
    {
        let curve = cache.pointer(for: stroke)
        return withRecord(stroke) { record in
            guard let shape = ink_curve_shape(curve.pointer, record) else { TNPrecondition.fail("the engine drew no pieces") }
            let handle = ShapeHandle(shape)
            let pieceCount = ink_pieces_count(shape)
            var pieces: [[InkKnot]] = []
            pieces.reserveCapacity(pieceCount)
            var cuts: [[KnotCut]] = []
            for index in 0..<pieceCount {
                var count = 0
                guard let piece = ink_piece(shape, index, &count) else { TNPrecondition.fail("the engine returned an empty piece") }
                pieces.append((0..<count).map { InkKnot(x: piece[$0].x, y: piece[$0].y, r: piece[$0].r) })
                var cutCount = 0
                if let cut = ink_piece_cuts(shape, index, &cutCount) {
                    TNPrecondition.require(cutCount == count, "a piece of \(count) points with \(cutCount) cuts")
                    cuts.append((0..<cutCount).map { KnotCut(first: cut[$0].first, count: cut[$0].count, covered: cut[$0].covered != 0) })
                }
            }
            var capsuleCount = 0
            let capsules: [EraseCapsule] = ink_pieces_capsules(shape, &capsuleCount).map { list in
                (0..<capsuleCount).map { EraseCapsule(ax: list[$0].ax, ay: list[$0].ay, bx: list[$0].bx, by: list[$0].by, r: list[$0].r) }
            } ?? []
            TNPrecondition.require(cuts.isEmpty || cuts.count == pieceCount, "cuts for \(cuts.count) of \(pieceCount) pieces")
            let area = Self.area(of: shape)
            // Copied: the engine keeps only what `touches` reads.
            ink_pieces_release_lists(shape)
            return (pieces, cuts.isEmpty ? nil : cuts, capsules, area, handle)
        }
    }

    /// What is left of a fill; nil for a line, and for one with nothing left.
    private static func area(of shape: OpaquePointer) -> FilledArea? {
        var count = 0, rings = 0
        guard let points = ink_pieces_outline(shape, &count), let starts = ink_pieces_ring_starts(shape, &rings) else { return nil }
        return FilledArea(rings: (0..<rings).map { ring in
            let end = ring + 1 < rings ? Int(starts[ring + 1]) : count
            return (Int(starts[ring])..<end).map { SIMD2(points[$0].x, points[$0].y) }
        })
    }

    /// The area a tap fills (`Ink.fillArea`), from the shapes the engine
    /// holds of `edges`, lowest first, each with its stretch of the order.
    static func fillArea(at point: CGPoint, zoom: Double, among edges: [(stroke: InkStroke, part: Int)]) -> FillAnswer {
        TNPrecondition.require(zoom.isFinite && zoom > 0 && point.x.isFinite && point.y.isFinite, "a fill asked for at \(point), zoom \(zoom)")
        let list = edges.map { edge in
            let engine = edge.stroke.engine
            let affine = edge.stroke.transform.affine
            return InkFillEdge(
                curve: engine.curve, pieces: engine.shape, a: affine.a, b: affine.b, c: affine.c, d: affine.d, tx: affine.tx, ty: affine.ty,
                part: UInt32(edge.part)
            )
        }
        // The strokes hold what the pointers name, and `edges` the strokes.
        let found: OpaquePointer? = withExtendedLifetime(edges) {
            list.withUnsafeBufferPointer { ink_fill_find($0.baseAddress, $0.count, point.x, point.y, zoom) }
        }
        guard let found else { TNPrecondition.fail("the engine returned no fill") }
        defer { ink_fill_free(found) }
        var index = 0
        switch ink_fill_found(found, &index) {
        case UInt32(INK_FILL_OPEN): return .nothing
        case UInt32(INK_FILL_AGAIN): return .fill(edges[index].stroke.id)
        default:
            var count = 0
            guard let points = ink_fill_points(found, &count) else { TNPrecondition.fail("the engine found an area with no outline") }
            return .area((0..<count).map {
                StrokeSample(t: points[$0].t, x: points[$0].x, y: points[$0].y, force: 0, altitude: 0, azimuth: 0, roll: 0)
            }, part: index)
        }
    }

    /// Whether `sweep`, in the stroke's own coordinates, touches the ink
    /// `shape` left of the stroke's curve.
    static func touches(_ sweep: EraserSweep, curve cache: CurveCache, shape: ShapeHandle) -> Bool {
        // The cache already holds the curve: `shape` was drawn from it.
        let curve = cache.curve.withLock { $0 }
        guard let curve else { TNPrecondition.fail("a shape asked about before its curve was drawn") }
        let engine = InkSweep(
            ax: Float(sweep.from.x), ay: Float(sweep.from.y),
            bx: Float(sweep.to.x), by: Float(sweep.to.y),
            radius: Float(sweep.radius)
        )
        return ink_curve_touches(curve.pointer, shape.pointer, engine)
    }

    /// What a standard eraser's move takes past its circle (`standard_bite`
    /// in `mask.rs`): stretches of the stroke's line, each its points in the
    /// stroke's own coordinates. `sweep`, `reach` and `others`, the discs of
    /// the ink the bite stops short of, are in the stroke's own coordinates.
    static func bite(_ sweep: EraserSweep, reach: Double, others: [InkKnot], curve cache: CurveCache, shape: ShapeHandle) -> [[CGPoint]] {
        let curve = cache.curve.withLock { $0 }
        guard let curve else { TNPrecondition.fail("a bite asked for before the stroke's curve was drawn") }
        TNPrecondition.require(reach.isFinite && reach >= 0, "a bite reaching \(reach)")
        let engine = InkSweep(
            ax: Float(sweep.from.x), ay: Float(sweep.from.y),
            bx: Float(sweep.to.x), by: Float(sweep.to.y),
            radius: Float(sweep.radius)
        )
        let knots = others.map { TuberCore.InkKnot(x: $0.x, y: $0.y, r: $0.r) }
        let bite: OpaquePointer? = knots.withUnsafeBufferPointer { buffer in
            ink_curve_bite(curve.pointer, shape.pointer, engine, Float(reach), buffer.baseAddress, buffer.count)
        }
        guard let bite else { TNPrecondition.fail("the engine returned no bite") }
        defer { ink_bite_free(bite) }
        return (0..<ink_bite_count(bite)).map { index in
            var count = 0
            guard let path = ink_bite_path(bite, index, &count) else { TNPrecondition.fail("the engine returned an empty stretch") }
            return (0..<count).map { CGPoint(x: Double(path[$0].x), y: Double(path[$0].y)) }
        }
    }

    /// The stroke's triangles on the page, every three one triangle: the
    /// ones its live stroke drew under the Pencil, moved by its transform.
    /// Its pieces' alone: a precise cut is not carved from them, so this is
    /// for a stroke no precise erase reached, as a preview's is.
    package static func mesh(of stroke: InkStroke) -> [SIMD2<Float>] {
        let affine = stroke.transform.affine
        let identity = stroke.transform == .identity
        var out: [SIMD2<Float>] = []
        for piece in stroke.drawn.pieces {
            let knots = piece.map { TuberCore.InkKnot(x: $0.x, y: $0.y, r: $0.r) }
            knots.withUnsafeBufferPointer { buffer in
                var count = 0
                guard let base = buffer.baseAddress, let vertices = ink_curve_mesh(base, buffer.count, &count) else {
                    TNPrecondition.fail("the engine returned no mesh")
                }
                defer { ink_vertices_free(vertices, count) }
                out.reserveCapacity(out.count + count)
                for i in 0..<count {
                    let v = vertices[i]
                    if identity {
                        out.append(SIMD2(v.x, v.y))
                    } else {
                        let p = CGPoint(x: Double(v.x), y: Double(v.y)).applying(affine)
                        out.append(SIMD2(Float(p.x), Float(p.y)))
                    }
                }
            }
        }
        return out
    }

    /// The engine's own curve and shape of a stroke, for as long as the
    /// stroke is held.
    static func pointers(_ curve: CurveCache, _ shape: ShapeHandle) -> (curve: OpaquePointer, shape: OpaquePointer) {
        (curve.made, shape.pointer)
    }

    // MARK: Bytes

    /// A page's ink as bytes: the notebook format's stroke records,
    /// oldest first.
    package static func encode(_ ink: Ink) -> Data {
        guard let writer = ink_page_writer_new() else { TNPrecondition.fail("the engine made no page writer") }
        defer { ink_page_writer_free(writer) }
        for stroke in ink.strokes {
            withRecord(stroke) { ink_page_writer_add(writer, $0) }
        }
        var count = 0
        guard let bytes = ink_page_writer_bytes(writer, &count) else { TNPrecondition.fail("the engine wrote no bytes") }
        return Data(bytes: bytes, count: count)
    }

    /// A page's ink from its bytes, or the reason the engine refused them.
    package static func decode(_ data: Data) -> Result<Ink, InkDecodeFault> {
        var fault = InkReadFaultNone
        let reader: OpaquePointer? = data.withUnsafeBytes { buffer in
            ink_page_reader_new(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, &fault)
        }
        guard let reader else { return .failure(InkDecodeFault(fault)) }
        defer { ink_page_reader_free(reader) }
        var strokes: [InkStroke] = []
        let count = ink_page_reader_count(reader)
        strokes.reserveCapacity(count)
        for index in 0..<count {
            let record = ink_page_reader_stroke(reader, index)
            let rgba = record.brush.rgba
            guard let kind = PenKind(rawValue: record.brush.kind), let line = LineLook.allCases.first(where: { number(of: $0) == record.brush.line })
            else { return .failure(.badBrush) }
            let pen = Pen(
                kind: kind,
                color: RGBA8(red: UInt8(rgba >> 24), green: UInt8(rgba >> 16 & 0xFF), blue: UInt8(rgba >> 8 & 0xFF), alpha: UInt8(rgba & 0xFF)),
                widthMicrometres: record.brush.width_um,
                tipSharpness: record.brush.tip_sharpness,
                pressureSensitivity: record.brush.pressure_sensitivity,
                tipFlatness: record.brush.tip_flatness,
                stabilization: record.brush.stabilization,
                line: line
            )
            let samples = (0..<record.point_count).map { i in
                let p = record.points[i]
                return StrokeSample(t: p.t, x: p.x, y: p.y, force: p.force, altitude: p.altitude, azimuth: p.azimuth, roll: p.roll)
            }
            let mask = (0..<record.area_count).map { i in
                let area = record.areas[i]
                let places = (0..<Int(area.count)).map { j in
                    let place = record.places[Int(area.first) + j]
                    return EraseArea.Place(x: place.x, y: place.y)
                }
                guard let kind = EraseArea.Kind(rawValue: area.kind) else {
                    TNPrecondition.fail("the engine read an erase of kind \(area.kind), which its check refuses")
                }
                return EraseArea(radius: area.radius, places: places, kind: kind)
            }
            let t = record.transform
            let id = withUnsafeBytes(of: record.id) { UUID(uuid: $0.load(as: uuid_t.self)) }
            strokes.append(InkStroke(
                id: StrokeID(id),
                pen: pen,
                brushVersion: record.brush.version,
                created: record.created_ms,
                transform: StrokeTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty),
                samples: samples,
                mask: mask
            ))
        }
        return .success(Ink(strokes: strokes))
    }

    /// The stroke as the engine's record, for the length of `body`.
    private static func withRecord<R>(_ stroke: InkStroke, _ body: (UnsafePointer<InkStrokeRecord>) -> R) -> R {
        let points = stroke.samples.map {
            InkPoint(t: $0.t, x: $0.x, y: $0.y, force: $0.force, altitude: $0.altitude, azimuth: $0.azimuth, roll: $0.roll)
        }
        var areas: [InkArea] = []
        var places: [InkPlace] = []
        for area in stroke.mask {
            areas.append(InkArea(radius: area.radius, first: UInt32(places.count), count: UInt32(area.places.count), kind: area.kind.rawValue))
            places.append(contentsOf: area.places.map { InkPlace(x: $0.x, y: $0.y) })
        }
        let t = stroke.transform
        return points.withUnsafeBufferPointer { points in
            areas.withUnsafeBufferPointer { areas in
                places.withUnsafeBufferPointer { places in
                    var record = InkStrokeRecord(
                        id: stroke.id.raw.uuid,
                        brush: brush(stroke.pen, version: stroke.brushVersion),
                        created_ms: stroke.created,
                        transform: InkTransform(a: t.a, b: t.b, c: t.c, d: t.d, tx: t.tx, ty: t.ty),
                        points: points.baseAddress, point_count: points.count,
                        areas: areas.baseAddress, area_count: areas.count,
                        places: places.baseAddress, place_count: places.count
                    )
                    return body(&record)
                }
            }
        }
    }
}

/// Why the engine refused a page's ink bytes.
package enum InkDecodeFault: String, Error, Sendable, Equatable {
    case truncated, unknownFormat, overflow, badBrush, badSamples, badMask, badTransform
    /// A stroke drawn by a newer build's pen: the page needs an update.
    case newerBrush

    fileprivate init(_ fault: InkReadFault) {
        switch fault {
        case InkReadFaultTruncated: self = .truncated
        case InkReadFaultUnknownFormat: self = .unknownFormat
        case InkReadFaultOverflow: self = .overflow
        case InkReadFaultBadBrush: self = .badBrush
        case InkReadFaultNewerBrush: self = .newerBrush
        case InkReadFaultBadSamples: self = .badSamples
        case InkReadFaultBadMask: self = .badMask
        case InkReadFaultBadTransform: self = .badTransform
        default: TNPrecondition.fail("the engine refused a page with no fault")
        }
    }
}

/// A point on a stroke's centre line and the half-width drawn there, in the
/// stroke's own page points: the centre of one of the discs it is drawn
/// with.
package struct InkKnot: Sendable, Equatable {
    package let x: Float
    package let y: Float
    package let r: Float

    package init(x: Float, y: Float, r: Float) {
        self.x = x
        self.y = y
        self.r = r
    }
}

// MARK: - Live strokes

/// One Pencil sample as the touch reported it, in page points.
package struct PenSample: Sendable, Equatable {
    package var x: Float
    package var y: Float
    /// Seconds, on the clock `UITouch.timestamp` reads.
    package var t: Double
    /// Force over the most the device reports: 0 to 1.
    package var force: Float
    package var altitude: Float
    package var azimuth: Float
    package var roll: Float
    /// When `force` is the Pencil's estimate, the number its final force
    /// will come back under (`UITouch.estimationUpdateIndex`); nil when the
    /// force is final.
    package var forceUpdate: Int?

    package init(x: Float, y: Float, t: Double, force: Float, altitude: Float, azimuth: Float, roll: Float, forceUpdate: Int? = nil) {
        self.x = x
        self.y = y
        self.t = t
        self.force = force
        self.altitude = altitude
        self.azimuth = azimuth
        self.roll = roll
        self.forceUpdate = forceUpdate
    }

    /// The force a finger draws at, which reports none: Apple's "average
    /// touch" of 1 against the Pencil's maximum of about 4.17.
    package static let ordinaryForce: Float = 0.24
}

/// A stroke under the Pencil: samples in, triangles out, and the stroke
/// as the page keeps it when it finishes. The engine keeps each sample in
/// whole numbers and draws from those, so the kept stroke draws exactly
/// the triangles this one drew.
///
/// Not safe to call from two threads at once. The canvas's renderer holds
/// it under its own lock, which is why the class is unchecked: the lock is
/// the renderer's, and the engine's stroke is touched nowhere else.
package final class LiveStroke: @unchecked Sendable {
    package let pen: Pen
    private let handle: OpaquePointer
    private var scratch: [InkSample] = []
    private var expecting: [Bool] = []
    /// The samples whose final force is still to come: each one's number
    /// from the Pencil, to its index among every sample the stroke took.
    private var awaiting: [Int: Int] = [:]
    /// How many real samples the stroke has taken.
    private var taken = 0
    private var isFinished = false

    package init(pen: Pen) {
        TNPrecondition.require(pen.isValid, "a stroke was begun with a pen the engine cannot draw: \(pen)")
        self.pen = pen
        guard let handle = ink_stroke_begin_brush(InkEngine.brush(pen, version: InkEngine.brushVersion)) else {
            TNPrecondition.fail("the engine began no stroke")
        }
        self.handle = handle
        scratch.reserveCapacity(64)
    }

    deinit {
        ink_stroke_free(handle)
    }

    /// Real samples, oldest first. A sample whose force is an estimate is
    /// drawn with it until its final force comes (`updateForces`).
    package func add(_ samples: [PenSample]) {
        TNPrecondition.require(!isFinished, "samples were added to a finished stroke")
        fill(samples)
        expecting.removeAll(keepingCapacity: true)
        for (offset, sample) in samples.enumerated() {
            if let number = sample.forceUpdate { awaiting[number] = taken + offset }
            expecting.append(sample.forceUpdate != nil)
        }
        taken += samples.count
        scratch.withUnsafeBufferPointer { samples in
            expecting.withUnsafeBufferPointer { flags in
                ink_stroke_add_expecting(handle, samples.baseAddress, flags.baseAddress, samples.count)
            }
        }
    }

    /// The Pencil's final forces, by the number each estimate went out
    /// under, as fractions of the most it reports. The widths they reach
    /// are drawn again; a number this stroke never took is not its own, and
    /// is let fall: it belongs to a stroke a hold drew again.
    package func updateForces(_ updates: [(number: Int, force: Float)]) {
        TNPrecondition.require(!isFinished, "forces were updated on a finished stroke")
        for update in updates {
            guard let index = awaiting.removeValue(forKey: update.number) else { continue }
            ink_stroke_update_force(handle, index, update.force)
        }
    }

    /// The Pencil's predictions; they replace the last ones and are never
    /// kept.
    package func predict(_ samples: [PenSample]) {
        TNPrecondition.require(!isFinished, "predictions were added to a finished stroke")
        fill(samples)
        scratch.withUnsafeBufferPointer { ink_stroke_predict(handle, $0.baseAddress, $0.count) }
    }

    /// No more samples: the stroke as the page keeps it, or nil for one
    /// that never had a sample.
    package func finish(id: StrokeID, created: Date) -> InkStroke? {
        TNPrecondition.require(!isFinished, "a stroke was finished twice")
        isFinished = true
        ink_stroke_finish(handle)
        let samples = kept
        guard !samples.isEmpty else { return nil }
        return InkStroke(
            id: id,
            pen: pen,
            brushVersion: InkEngine.brushVersion,
            created: Int64((created.timeIntervalSince1970 * 1000).rounded()),
            transform: .identity,
            samples: samples,
            mask: []
        )
    }

    /// The real samples so far, as the page keeps them: what a hold reads
    /// its shape from.
    package var kept: [StrokeSample] {
        var count = 0
        guard let points = ink_stroke_points(handle, &count), count > 0 else { return [] }
        return (0..<count).map { i in
            let p = points[i]
            return StrokeSample(t: p.t, x: p.x, y: p.y, force: p.force, altitude: p.altitude, azimuth: p.azimuth, roll: p.roll)
        }
    }

    /// Bytes per vertex in `withStable` and `withTail`: two floats.
    package static let vertexStride = MemoryLayout<InkVertex>.stride

    /// The settled triangles, in page points, which only ever grow. The
    /// pointer is valid inside `body` only.
    package func withStable<R>(_ body: (UnsafeRawPointer?, Int) -> R) -> R {
        var count = 0
        let vertices = ink_stroke_stable(handle, &count)
        return body(vertices.map(UnsafeRawPointer.init), count)
    }

    /// The triangles still moving: rebuilt by every sample, replaced whole.
    package func withTail<R>(_ body: (UnsafeRawPointer?, Int) -> R) -> R {
        var count = 0
        let vertices = ink_stroke_tail(handle, &count)
        return body(vertices.map(UnsafeRawPointer.init), count)
    }

    private func fill(_ samples: [PenSample]) {
        scratch.removeAll(keepingCapacity: true)
        for sample in samples {
            TNPrecondition.require(sample.x.isFinite && sample.y.isFinite, "a pen sample off the page's plane: \(sample)")
            scratch.append(InkSample(
                x: sample.x, y: sample.y, t: sample.t,
                force: sample.force, altitude: sample.altitude, azimuth: sample.azimuth, roll: sample.roll
            ))
        }
    }
}

// MARK: - Draw and hold

/// The shape draw and hold read in a stroke (`shape.rs`): read once, when
/// the Pencil has held still long enough, and followed by an open shape's
/// end as the Pencil moves on. The canvas holds one for one tool use.
package final class HeldShape {
    /// What the engine read: its `ShapeKind` numbers.
    package enum Kind: UInt32, Sendable, CaseIterable {
        /// `curve`: lines and arcs in turn, what a stroke no clean shape
        /// fits becomes.
        case line = 1, arc, polyline, triangle, rectangle, polygon, ellipse, circle, curve
    }

    private let handle: OpaquePointer

    /// What it is now: a join can make lines a polygon.
    package var kind: Kind {
        guard let kind = Kind(rawValue: ink_shape_kind(handle)) else {
            TNPrecondition.fail("the engine read a shape of kind \(ink_shape_kind(handle))")
        }
        return kind
    }

    /// Whether the shape's end follows the Pencil: a line, an arc or a line
    /// that turns at corners. A closed shape stays as it was read.
    package var isOpen: Bool { ink_shape_is_open(handle) }

    private init(_ handle: OpaquePointer) {
        self.handle = handle
        _ = kind
    }

    /// Where an open shape begins and ends; nil for a closed one.
    package var ends: (start: CGPoint, end: CGPoint)? {
        var four = [Float](repeating: 0, count: 4)
        guard ink_shape_ends(handle, &four) else { return nil }
        return (CGPoint(x: Double(four[0]), y: Double(four[1])), CGPoint(x: Double(four[2]), y: Double(four[3])))
    }

    /// An open shape's start, or its end, put on `point` exactly: the end
    /// of a shape already on the page.
    package func meet(start: Bool, at point: CGPoint) {
        TNPrecondition.require(point.x.isFinite && point.y.isFinite, "a shape met a point off the page's plane: \(point)")
        ink_shape_meet(handle, start, Float(point.x), Float(point.y))
    }

    /// The open shape joined into one with the strokes it meets: `before`'s
    /// points end where it starts, `after`'s start where it ends, and with
    /// `closes` its end is `before`'s start and the whole closes.
    package func join(before: [CGPoint], after: [CGPoint], closes: Bool) {
        let engine = { (points: [CGPoint]) in
            points.map { InkSample(x: Float($0.x), y: Float($0.y), t: 0, force: 0, altitude: 0, azimuth: 0, roll: 0) }
        }
        let (first, second) = (engine(before), engine(after))
        first.withUnsafeBufferPointer { b in
            second.withUnsafeBufferPointer { a in
                ink_shape_join(handle, b.baseAddress, b.count, a.baseAddress, a.count, closes)
            }
        }
    }

    deinit {
        ink_shape_free(handle)
    }

    /// The shape the stroke through `points` was meant to be, of the
    /// families `families` allows, or nil for a stroke too short to be
    /// one: any longer stroke snaps, to its lines and arcs when no clean
    /// shape fits.
    package static func read(_ points: [CGPoint], families: ShapeFamilies = .all) -> HeldShape? {
        let engine = points.map { InkSample(x: Float($0.x), y: Float($0.y), t: 0, force: 0, altitude: 0, azimuth: 0, roll: 0) }
        let handle: OpaquePointer? = engine.withUnsafeBufferPointer { ink_shape_read($0.baseAddress, $0.count, families.bits) }
        return handle.map(HeldShape.init)
    }

    /// The Pencil moved on to `sample`: an open shape's end goes with it.
    package func follow(to sample: PenSample) {
        TNPrecondition.require(sample.x.isFinite && sample.y.isFinite, "a pen sample off the page's plane: \(sample)")
        ink_shape_follow(handle, sample.x, sample.y)
    }

    /// The shape drawn by `pen` as a live stroke, from samples the engine
    /// writes along it a second apart, at `like`'s force and angles.
    package func stroke(_ pen: Pen, like: PenSample) -> LiveStroke {
        TNPrecondition.require(pen.isValid, "a shape drawn with a pen the engine cannot draw: \(pen)")
        var count = 0
        guard let samples = ink_shape_samples(handle, InkEngine.brush(pen, version: InkEngine.brushVersion), Self.engine(like), &count), count > 0 else {
            TNPrecondition.fail("the engine wrote a shape with no samples")
        }
        defer { ink_samples_free(samples, count) }
        let live = LiveStroke(pen: pen)
        live.add((0..<count).map { i in
            let s = samples[i]
            return PenSample(x: s.x, y: s.y, t: s.t, force: s.force, altitude: s.altitude, azimuth: s.azimuth, roll: s.roll)
        })
        return live
    }

    private static func engine(_ sample: PenSample) -> InkSample {
        InkSample(x: sample.x, y: sample.y, t: sample.t, force: sample.force, altitude: sample.altitude, azimuth: sample.azimuth, roll: sample.roll)
    }
}

/// Which shapes draw and hold may make, as Settings sets them: a family
/// each, and the options within one (`shape.rs`, `Families`). A family
/// off falls through to the next shape that fits; the lines and arcs that
/// follow any stroke belong to no family, so a hold always snaps, and with
/// arcs off those are lines alone.
package struct ShapeFamilies: Codable, Equatable, Sendable {
    /// A line, and a line that turns at sharp corners.
    package var lines: Bool
    /// A line within 3 degrees of a multiple of 15 lies on it.
    package var snapsAngles: Bool
    /// An arc, and arcs among a curve's lines.
    package var arcs: Bool
    package var rectangles: Bool
    /// A rectangle with nearly equal sides is a square.
    package var squares: Bool
    package var ellipses: Bool
    /// A nearly round ellipse is a circle.
    package var circles: Bool
    /// A triangle, and another polygon.
    package var polygons: Bool

    package init(
        lines: Bool = true, snapsAngles: Bool = true, arcs: Bool = true, rectangles: Bool = true,
        squares: Bool = true, ellipses: Bool = true, circles: Bool = true, polygons: Bool = true
    ) {
        self.lines = lines
        self.snapsAngles = snapsAngles
        self.arcs = arcs
        self.rectangles = rectangles
        self.squares = squares
        self.ellipses = ellipses
        self.circles = circles
        self.polygons = polygons
    }

    /// Every family and option on: how a fresh install comes.
    package static let all = ShapeFamilies()

    /// Whether a shape near an even one is made even: a line on a 15° angle, a
    /// square, a circle. Settings has one switch for the three, and a record
    /// kept when each had its own keeps what it says until that is touched.
    package var snapsEven: Bool {
        get { snapsAngles || squares || circles }
        set {
            snapsAngles = newValue
            squares = newValue
            circles = newValue
        }
    }

    /// A record missing a family, saved before it was one, has it on.
    package init(from decoder: any Decoder) throws {
        let record = try decoder.container(keyedBy: CodingKeys.self)
        func read(_ key: CodingKeys) throws -> Bool { try record.decodeIfPresent(Bool.self, forKey: key) ?? true }
        self.init(
            lines: try read(.lines), snapsAngles: try read(.snapsAngles), arcs: try read(.arcs),
            rectangles: try read(.rectangles), squares: try read(.squares), ellipses: try read(.ellipses),
            circles: try read(.circles), polygons: try read(.polygons)
        )
    }

    /// The engine's `Families` bits.
    package var bits: UInt32 {
        let each: [(Bool, UInt32)] = [
            (lines, 1), (snapsAngles, 1 << 1), (arcs, 1 << 2), (rectangles, 1 << 3),
            (squares, 1 << 4), (ellipses, 1 << 5), (circles, 1 << 6), (polygons, 1 << 7),
        ]
        return each.reduce(0) { $0 | ($1.0 ? $1.1 : 0) }
    }
}

extension InkStroke {
    /// Whether draw and hold made this stroke a shape: the engine writes a
    /// shape's own points a second apart (`crates/tubercore/src/shape.rs`),
    /// and a hand's samples arrive hundreds of times a second.
    package var isHeldShape: Bool {
        samples.count >= 2 && zip(samples, samples.dropFirst()).allSatisfy { $1.t &- $0.t == Self.shapeSampleSpacing }
    }

    /// A second, in the samples' tenths of a millisecond.
    private static let shapeSampleSpacing: UInt32 = 10_000

    /// A stroke drawn through `points` at a steady speed and pressure, the
    /// way a Pencil would have drawn it: what a seeded page and a test draw
    /// without a Pencil. The engine draws it as it draws every stroke.
    package static func drawn(
        _ pen: Pen,
        through points: [CGPoint],
        pointsPerSecond: Double = 300,
        force: Float = PenSample.ordinaryForce,
        id: StrokeID = StrokeID(),
        created: Date = Date()
    ) -> InkStroke {
        TNPrecondition.require(!points.isEmpty && pointsPerSecond > 0, "a drawn stroke needs points and a speed")
        let live = LiveStroke(pen: pen)
        var t = 0.0
        var previous = points[0]
        var samples: [PenSample] = []
        for point in points {
            t += hypot(point.x - previous.x, point.y - previous.y) / pointsPerSecond
            previous = point
            samples.append(PenSample(x: Float(point.x), y: Float(point.y), t: t, force: force, altitude: 1.1, azimuth: 0, roll: 0))
        }
        live.add(samples)
        guard let stroke = live.finish(id: id, created: created) else {
            TNPrecondition.fail("a stroke drawn through \(points.count) points kept nothing")
        }
        return stroke
    }
}
