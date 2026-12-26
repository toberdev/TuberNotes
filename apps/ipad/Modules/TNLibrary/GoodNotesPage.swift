import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNRender

/// RTF as a text box's runs, and whether it is centered; nil for what is not
/// RTF. The number is how many points one of its is.
package typealias RichTextReader = @Sendable (_ rtf: Data, _ scale: Double) -> (runs: [TextRun], isCentered: Bool)?

/// A page of a GoodNotes notebook made into one of ours: ink our engine
/// draws, pictures, and text boxes (`Docs/GoodNotes.md`, *What each thing
/// becomes*).
struct GoodNotesPage {
    private let richText: RichTextReader
    private(set) var record: PageRecord
    /// Where a whiteboard is first looked at: all of what is on it.
    let camera: BoardCamera?
    private(set) var ink = Ink()
    private(set) var layers: [Layer] = []
    /// What the layers and the paper name that no page before this one did.
    fileprivate(set) var assets: [(ref: AssetRef, data: Data)] = []
    /// What on the page is not here, or not as GoodNotes had it.
    fileprivate(set) var differences: [ImportDifference.Kind: Int]
    /// Whether only that is wanted, and where things lie: no picture is made.
    private let isLookedAt: Bool
    fileprivate var identities: ImportIdentities

    fileprivate init(
        record: PageRecord, camera: BoardCamera?, assets: [(ref: AssetRef, data: Data)], differences: [ImportDifference.Kind: Int], isLookedAt: Bool,
        identities: ImportIdentities, richText: @escaping RichTextReader
    ) {
        self.richText = richText
        self.record = record
        self.camera = camera
        self.assets = assets
        self.differences = differences
        self.isLookedAt = isLookedAt
        self.identities = identities
    }

    private mutating func note(_ kind: ImportDifference.Kind, _ count: Int = 1) { differences[kind, default: 0] += count }

    /// How far inside a bend, in page points, an imported line may run. The
    /// engine averages three samples and curves through the middles, which
    /// cuts a bend by 11/24 of the samples' second difference, so a curve is
    /// sampled as finely as it bends and no finer: at an even half point, a
    /// highlighter's scribble had several times the samples it needed.
    private static let cut = 0.1

    // MARK: The order

    private var time: Int64 = 0
    /// When each thing still to be put on the page is, at the earliest.
    private var starts: ArraySlice<Int64> = []
    /// Whether a stroke is the last thing put on the page.
    private var isOnStroke = false
    /// Where ink and raised layers lie, so far.
    private var covered: [CGRect] = []

    private mutating func add(_ stroke: InkStroke, bounds: CGRect) {
        ink.strokes.append(stroke)
        covered.append(bounds)
        isOnStroke = true
    }

    private mutating func nextStrokeTime() -> Int64 {
        time += 1
        return time
    }

    /// Beneath the ink, where a picture put on a page of ours starts, unless
    /// it covers something there: then above it, as in GoodNotes.
    private mutating func add(_ payload: LayerPayload, over bounds: CGRect, placed transform: PageSpaceTransform? = nil) {
        var raised: Int64?
        if covered.contains(where: { $0.intersects(bounds) }) {
            if isOnStroke { time += 1 }
            isOnStroke = false
            raised = time
            covered.append(bounds)
        }
        let isPicture = payload.asset != nil
        let rect = PageRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height)
        // Beneath the ink comes before all that is raised, as a page keeps them.
        let place = raised == nil ? layers.count { $0.raised == nil } : layers.count
        layers.insert(Layer(id: LayerID(raw: identities.next()), transform: transform ?? (isPicture ? .unitSquare(to: rect) : .identity), payload: payload, raised: raised), at: place)
    }

    // MARK: Strokes

    private static let ordinary: (force: UInt16, altitude: UInt16) = (
        UInt16(PenSample.ordinaryForce * 65535), UInt16(1.1 / (2 * Double.pi) * 65535)
    )

    /// How dark a pencil's line is against the lead's own colour, for want of
    /// its grain. Taste: averaged over the line GoodNotes' grain is lighter,
    /// a quarter as dark on a thin line and a seventh on a wide one, and
    /// writing in so light a tone is hard to read.
    private static let pencilTone = 0.45

    /// The force at which a pen that follows pressure all it can draws `times`
    /// its width, where its width goes `swing` either side of 1: the other way
    /// round from `swing_at` in `crates/tubercore/src/pen.rs`, which a
    /// brush version never changes.
    private static func force(drawing times: Double, swing: Double) -> UInt16 {
        let answer = min(max((times - 1) / swing, -1), 1), ordinary = Double(PenSample.ordinaryForce)
        let force = answer < 0 ? ordinary * pow(1 + answer, 1 / 0.6) : ordinary + (0.6 - ordinary) * pow(answer, 1 / 0.8)
        return UInt16((force * 65535).rounded())
    }

    /// The pen that draws a line `width` wide, or one that goes between
    /// `widths`, and how hard it is pressed at each point. The fountain pen
    /// is widest at three times its thinnest and keeps blunt ends; past that
    /// it takes the brush, which reaches further and draws to a point.
    private static func pen(_ tool: GoodNotesFile.Stroke.Tool, _ color: GoodNotesFile.Color, width: Double, widths: [Double]?) -> (pen: Pen, forces: [UInt16]?) {
        // A pencil's colour is thinned, a highlighter's made up for its own.
        let opacity: Double = switch tool {
        case .pen: 1
        case .highlighter: PenKind.highlighterOpacity
        case .pencil: 1 / pencilTone
        }
        func pen(_ kind: PenKind, _ width: Double, sensitivity: UInt16 = 0) -> Pen {
            Pen(
                kind: kind, color: RGBA8(color, drawnAt: opacity),
                widthMicrometres: UInt32(min(max(width * 25_400 / 72, 1), 1e9).rounded()),
                tipSharpness: 0, pressureSensitivity: sensitivity, tipFlatness: 0, stabilization: 0
            )
        }
        if tool == .highlighter { return (pen(.highlighter, width), nil) }
        guard let widths, let thin = widths.min(), let wide = widths.max(), wide > thin * 1.01 else { return (pen(.ball, width), nil) }
        let isBrush = wide > 3 * thin, swing = isBrush ? 0.7 : 0.5
        let middle = max((thin + wide) / 2, wide / (1 + swing))
        return (pen(isBrush ? .brush : .fountain, middle, sensitivity: 1000), widths.map { force(drawing: $0 / middle, swing: swing) })
    }

    /// A line `width` wide through `points`, or as wide at each as `widths`
    /// says. GoodNotes doesn't keep how fast one was drawn, so it is at a steady
    /// 300 points a second, and a ruled line's samples are a second apart, which
    /// is how a held shape's are known (`InkStroke.isHeldShape`).
    private mutating func draw(
        _ points: [CGPoint], width: Double, widths: [Double]? = nil, color: GoodNotesFile.Color, tool: GoodNotesFile.Stroke.Tool = .pen, isRuled: Bool = false,
        line: LineLook = .solid
    ) -> Bool {
        var (pen, forces) = Self.pen(tool, color, width: width, widths: widths)
        pen.line = line
        let units = points.map { CGPoint(x: ($0.x * StrokeSample.positionUnits).rounded(), y: ($0.y * StrokeSample.positionUnits).rounded()) }
        // Inside what a sample can hold, with room to be moved, and as many
        // as ten minutes of writing would have.
        guard pen.isValid, !units.isEmpty, units.count <= 1 << 17, units.allSatisfy({ max(abs($0.x), abs($0.y)) < 0x1p30 }) else { return false }
        var t: UInt32 = 0
        var samples: [StrokeSample] = []
        samples.reserveCapacity(units.count)
        for (index, unit) in units.enumerated() {
            if index > 0 {
                let moved = points[index].distance(to: points[index - 1])
                t += isRuled ? 10_000 : UInt32(min(max(moved / 300 * 10_000, 1), 5000))
            }
            samples.append(StrokeSample(
                t: t, x: Int32(unit.x), y: Int32(unit.y),
                force: forces?[index] ?? Self.ordinary.force, altitude: Self.ordinary.altitude, azimuth: 0, roll: 0
            ))
        }
        let xs = points.map(\.x), ys = points.map(\.y)
        let bounds = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        add(InkStroke(
            id: StrokeID(identities.next()), pen: pen, brushVersion: InkEngine.brushVersion, created: nextStrokeTime(),
            transform: .identity, samples: samples, mask: []
        ), bounds: bounds.insetBy(dx: -width / 2, dy: -width / 2))
        return true
    }

    /// Points along a stroke, close enough together to keep its curves, and
    /// where its width changes how wide it is at each.
    static func points(along stroke: GoodNotesFile.Stroke) -> (points: [CGPoint], widths: [Double]?) {
        if stroke.isRuled, stroke.curves.count > 1 || stroke.start.isMiddle(stroke.curves[0].control, stroke.curves[0].end) {
            return (points(joining: [stroke.start] + stroke.curves.map(\.end)), nil)
        }
        var points = [stroke.start], widths = stroke.widths.map { [$0[0]] }
        for (index, curve) in stroke.curves.enumerated() {
            let from = points[points.count - 1]
            // The second difference of a quadratic in n even steps is twice
            // this over n squared.
            let bend = hypot(from.x - 2 * curve.control.x + curve.end.x, from.y - 2 * curve.control.y + curve.end.y)
            var least = (bend * 11 / 12 / cut).squareRoot()
            // The engine averages widths as it does places.
            if let all = stroke.widths { least = max(least, abs(all[index + 1] - all[index]) / cut) }
            let steps = max(1, Int(min(least.rounded(.up), 10_000)))
            for step in 1...steps {
                let u = Double(step) / Double(steps), v = 1 - u
                if let all = stroke.widths { widths?.append(v * all[index] + u * all[index + 1]) }
                points.append(CGPoint(
                    x: v * v * from.x + 2 * u * v * curve.control.x + u * u * curve.end.x,
                    y: v * v * from.y + 2 * u * v * curve.control.y + u * u * curve.end.y
                ))
            }
        }
        return (points, widths)
    }

    /// What a strip of tape covers. Turned upright and stretched until its nib
    /// is round, it is a line of one width.
    private static func area(of tape: GoodNotesFile.Tape) -> CGPath {
        let line = CGMutablePath()
        line.move(to: tape.start)
        for curve in tape.curves { line.addQuadCurve(to: curve.end, control: curve.control) }
        var round = CGAffineTransform(rotationAngle: -tape.angle).concatenating(CGAffineTransform(scaleX: tape.nib.height / tape.nib.width, y: 1))
        var back = round.inverted()
        let strip = line.copy(using: &round)?.copy(strokingWithWidth: tape.nib.height, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return strip?.copy(using: &back) ?? line
    }

    /// Where a strip of ours lies to cover what `tape` does: along its line
    /// and across its nib. Nil for one that bends, or that runs along its nib,
    /// which no strip of ours does.
    private static func strip(over tape: GoodNotesFile.Tape) -> PageSpaceTransform? {
        guard let end = tape.curves.last?.end else { return nil }
        let start = tape.start, length = start.distance(to: end)
        guard length > 1 else { return nil }
        let along = CGPoint(x: (end.x - start.x) / length, y: (end.y - start.y) / length)
        let across = CGPoint(x: -sin(tape.angle) * tape.nib.height, y: cos(tape.angle) * tape.nib.height)
        func aside(_ point: CGPoint) -> Double { abs((point.x - start.x) * along.y - (point.y - start.y) * along.x) }
        guard tape.curves.allSatisfy({ max(aside($0.control), aside($0.end)) < tape.nib.height / 12 }),
              abs(along.x * across.y - along.y * across.x) > tape.nib.height / 2 else { return nil }
        // Half the nib's thickness past either end.
        let from = CGPoint(x: start.x - along.x * tape.nib.width / 2, y: start.y - along.y * tape.nib.width / 2), covered = length + tape.nib.width
        return PageSpaceTransform(
            a: along.x * covered, b: along.y * covered, c: across.x, d: across.y, tx: from.x - across.x / 2, ty: from.y - across.y / 2
        )
    }

    /// Points along straight lines between `corners`, spaced as the engine
    /// spaces a held shape's (`edge` in `crates/tubercore/src/shape.rs`): a few
    /// apart, and close on either side of a corner, which keeps it sharp.
    private static func points(joining corners: [CGPoint]) -> [CGPoint] {
        var points = [corners[0]]
        for (from, to) in zip(corners, corners.dropFirst()) {
            let length = from.distance(to: to)
            let near = [0.3, 0.9].filter { $0 < length / 2 }
            let between = stride(from: 3.9, to: length - 3.9, by: max(3, length / 10_000))
            for at in near + between + near.reversed().map({ length - $0 }) {
                points.append(CGPoint(x: from.x + (to.x - from.x) * at / length, y: from.y + (to.y - from.y) * at / length))
            }
            points.append(to)
        }
        return points
    }

    /// The outline of a shape, closed.
    private static func outline(of shape: GoodNotesFile.Shape) -> [CGPoint] {
        var corners: [CGPoint]
        switch shape.outline {
        case .polygon(let points): corners = points
        case .ellipse:
            let radii = CGSize(width: shape.frame.width / 2, height: shape.frame.height / 2)
            return points(joining: GoodNotesFile.ellipse(at: CGPoint(x: shape.frame.midX, y: shape.frame.midY), radii: radii))
        case .roundedRectangle(let radius):
            let frame = shape.frame
            let radius = min(max(radius, 0), frame.width / 2, frame.height / 2)
            corners = []
            let steps = (GoodNotesFile.sides(ofCircle: radius) + 3) / 4
            for (index, centre) in [
                CGPoint(x: frame.maxX - radius, y: frame.minY + radius), CGPoint(x: frame.maxX - radius, y: frame.maxY - radius),
                CGPoint(x: frame.minX + radius, y: frame.maxY - radius), CGPoint(x: frame.minX + radius, y: frame.minY + radius),
            ].enumerated() {
                for step in 0...steps {
                    let angle = (Double(index) - 1 + Double(step) / Double(steps)) * .pi / 2
                    corners.append(CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle)))
                }
            }
        }
        corners.append(corners[0])
        return points(joining: corners)
    }

    /// The page turned with everything on it, as `Notebook.rotatePage` does.
    /// GoodNotes keeps what is on a turned page as it lay before.
    fileprivate mutating func turn(by turn: PageRotation) throws(FormatFault) {
        let geometry = record.geometry.rotated(by: turn), move = turn.transform(width: record.width, height: record.height)
        let layers = layers.compactMap { $0.rotated(by: move, onto: geometry) }
        guard layers.count == self.layers.count, let ink = ink.moved(by: move, among: layers) else { throw .invalidWrite("something on a turned page cannot be turned") }
        self.ink = ink
        self.layers = layers
        record = record.with(paper: record.paper, geometry: geometry)
    }

    // MARK: Everything on the page

    /// Puts `items` on the page, bottom to top, the last of them at `now`:
    /// what a page of ours is ordered by is when each thing was put there,
    /// and GoodNotes keeps only the order, but for what was drawn while
    /// recording, one of the recordings that began at `recordings`.
    fileprivate mutating func add(
        _ items: [GoodNotesFile.Item], placed place: Placement, now: Int64, recordings: [Int64], from source: inout GoodNotesPages
    ) {
        let things = items.flatMap { item in
            guard case .stickyNote(let note) = item else { return [ImportTimes.Thing(item)] }
            return [ImportTimes.Thing(item)] + note.written.map(ImportTimes.Thing.init)
        }
        starts = ImportTimes.starts(of: things, recordings: recordings, now: now)[...]
        time = (starts.first ?? now) - 1
        for item in items { add(item.moved(from: place.origin, scaledBy: place.scale), from: &source) }
    }

    private mutating func add(_ item: GoodNotesFile.Item, from source: inout GoodNotesPages) {
        let start = starts.removeFirst()
        // Layers with no ink between them keep one time, to be drawn as one.
        let isStroke = if case .stroke = item { true } else { false }
        if isOnStroke || isStroke { time = max(time, start - 1) }
        switch item {
        case .stroke(let stroke):
            let (points, widths) = Self.points(along: stroke)
            guard draw(points, width: stroke.width, widths: widths, color: stroke.color, tool: stroke.tool, isRuled: stroke.isRuled, line: stroke.line) else { return note(.lines) }
            // An import before there were dashed lines drew it solid.
            if isLookedAt, stroke.line != .solid { note(.dashes) }
            if stroke.tool == .pencil { note(.pencil) }
        case .tape(let tape):
            if let placed = Self.strip(over: tape) {
                let color = RGBA8(tape.color)
                add(.tape(TapeLayer(color: RGBA8(red: color.red, green: color.green, blue: color.blue, alpha: 0xFF))), over: placed.bounds, placed: placed)
            } else {
                fillPicture(Self.area(of: tape), tape.color)
            }
        case .image(let image):
            guard let picture = source.picture(image.attachment, into: &assets) else { return note(.pictures) }
            let placed = image.placed
            add(picture, over: placed.bounds, placed: placed)
        case .shape(let shape):
            let outline = Self.outline(of: shape)
            if let fill = shape.fill {
                let path = CGMutablePath()
                path.addLines(between: outline)
                fillPicture(path, fill)
            }
            if let border = shape.border, !draw(outline, width: border.width, color: border.color, isRuled: true) { note(.lines) }
            if let box = shape.textBox {
                write(shape.text, in: shape.frame.insetBy(dx: box.inset, dy: box.inset), widest: box.widest.map { $0 - 2 * box.inset })
            } else {
                write(shape.text, in: shape.frame, isCenteredDown: true)
            }
        case .stickyNote(let note):
            let first = ink.strokes.count, paper = add(note)
            for item in note.written { add(item, from: &source) }
            guard let paper else { return }
            for index in first..<ink.strokes.count { ink.strokes[index] = ink.strokes[index].held(by: paper) ?? ink.strokes[index] }
        }
    }

    /// A sticky note's paper and the words on it. Nil for one of a shape no
    /// note of ours can have, whose paper is a picture.
    private mutating func add(_ note: GoodNotesFile.StickyNote) -> Layer? {
        let frame = note.frame, sides = StickyNote.sides
        // Its own points are the page's, but for one too small or too large.
        let short = min(frame.width, frame.height), long = max(frame.width, frame.height)
        let scale = min(short / sides.lowerBound, max(1, long / sides.upperBound))
        guard long / scale <= sides.upperBound else {
            fillPicture(CGPath(rect: frame, transform: nil), note.color)
            write(note.text, in: frame.insetBy(dx: StickyNote.margin, dy: StickyNote.margin))
            return nil
        }
        let color = RGBA8(note.color), width = frame.width / scale
        var height = frame.height / scale
        var text: TextLayer?
        // A board takes no text yet, so its words are a clipping on the note.
        if !record.geometry.isBoard, scale == 1, let words = words(note.text) {
            let column = StickyNote.column(on: width)
            let size = TextTypesetting.size(of: words.runs, width: column.width)
            text = TextLayer(
                rect: PageRect(x: column.x, y: column.y, width: column.width, height: max(size.height, 1)), runs: words.runs, alignment: words.isCentered ? .center : .leading
            )
            height = min(max(height, size.height + 2 * StickyNote.margin), sides.upperBound)
        }
        // Raised whatever it lies on, and with a time of its own for what is
        // written on it.
        if isOnStroke { time += 1 }
        let layer = Layer(
            id: LayerID(raw: identities.next()), transform: .unitSquare(to: PageRect(x: frame.minX, y: frame.minY, width: width * scale, height: height * scale)),
            payload: .sticky(StickyNote(width: width, height: height, color: RGBA8(red: color.red, green: color.green, blue: color.blue, alpha: 0xFF), text: text)), raised: time
        )
        isOnStroke = true
        covered.append(frame)
        layers.append(layer)
        if text == nil { write(note.text, in: frame.insetBy(dx: StickyNote.margin * scale, dy: StickyNote.margin * scale)) }
        return layer
    }

    private mutating func fillPicture(_ path: CGPath, _ color: GoodNotesFile.Color) {
        guard !isLookedAt else { return }
        guard let picture = ImageImport.picture(of: path, filled: RGBA8(color)) else { return note(.things) }
        let asset = AssetRef(id: AssetID(), format: .heic)
        assets.append((asset, picture.heic))
        add(.image(ImageLayer(asset: asset, naturalSize: picture.size)), over: path.boundingBoxOfPath)
    }

    /// The color behind text, as thin as GoodNotes draws it: measured on its
    /// PDF, where words in black stay readable on a dark one.
    private static func highlight(_ color: GoodNotesFile.Color) -> RGBA8 {
        let whole = RGBA8(color)
        return RGBA8(red: whole.red, green: whole.green, blue: whole.blue, alpha: UInt8((Double(whole.alpha) * 0.7).rounded()))
    }

    /// A text box over `frame`, as high as its text. A font this iPad lacks
    /// is drawn in another, so a frame that was made to fit its text is made
    /// to fit it as it is here, up to `widest`: else a line would break that
    /// did not.
    private mutating func write(_ text: GoodNotesFile.Text, in frame: CGRect, isCenteredDown: Bool = false, widest: Double? = nil) {
        guard frame.width > 0, let (runs, isCentered) = words(text) else { return }
        var width = frame.width
        if let widest, widest > width { width = max(width, TextTypesetting.size(of: runs, width: widest).width) }
        let height = max(TextTypesetting.size(of: runs, width: width).height, 1)
        let box = CGRect(x: frame.minX, y: isCenteredDown ? frame.midY - height / 2 : frame.minY, width: width, height: height)
        let rect = PageRect(x: box.minX, y: box.minY, width: box.width, height: box.height)
        let layer = TextLayer(rect: rect, runs: runs, alignment: isCentered ? .center : .leading)
        guard record.geometry.isBoard else { return add(.text(layer), over: box) }
        // A board takes no text yet, so its words are a clipping.
        guard !isLookedAt else { return }
        guard let pdf = ImageImport.clipping(of: layer), let extent = PDFSource(data: pdf)?.page(at: 0).flatMap(PDFSource.displayExtent) else { return note(.text) }
        let asset = AssetRef(id: AssetID(), format: .pdf)
        assets.append((asset, pdf))
        add(.pdf(PDFLayer(asset: asset, sourcePageIndex: 0, sourceExtent: extent)), over: box)
    }

    /// `text` as we keep words; nil when there are none, or none that read.
    private mutating func words(_ text: GoodNotesFile.Text) -> (runs: [TextRun], isCentered: Bool)? {
        guard !text.isEmpty else { return nil }
        var isCentered = text.isCentered, unopened = 0
        var runs = TextRun.merging(text.runs.map { run in
            // GoodNotes takes an address without its scheme. One that opens
            // nothing here is underlined, as it was.
            let link = run.link.flatMap { link in (link.contains("://") ? [link] : [link, "https://" + link]).first { TextRun.address($0) != nil } }
            if run.link != nil, link == nil { unopened += 1 }
            return TextRun(string: run.string, style: TextStyle(
                font: run.font.map(TextFont.family) ?? .system, size: run.size, bold: run.isBold, italic: run.isItalic,
                underline: run.link != nil && link == nil, color: RGBA8(run.color), highlight: run.highlight.map(Self.highlight), link: link
            ))
        })
        if let rich = text.rich {
            guard let read = richText(rich.rtf, rich.scale) else { note(.text); return nil }
            (runs, isCentered) = read
        }
        guard runs.contains(where: { !$0.string.isEmpty }) else { return nil }
        guard runs.allSatisfy(\.isValid) else { note(.text); return nil }
        if unopened > 0 { note(.links, unopened) }
        return (runs, isCentered)
    }
}

/// When the things on an imported page are said to have been put there.
///
/// Both what a page is ordered by and where in a recording a stroke was drawn
/// are a stroke's one time. The order is kept whole. Of the strokes whose
/// time is known as many keep it as rise with the order, and one moved to
/// the front since takes a time among those round it.
enum ImportTimes {
    struct Thing {
        /// When it was drawn, where that is known.
        let written: Int64?
        /// Milliseconds it has to itself. A shape is at most three things,
        /// and a stroke is one: hundreds can have been put on in a moment.
        let room: Int64

        init(_ item: GoodNotesFile.Item) {
            written = item.written
            room = if case .stroke = item { 1 } else { 3 }
        }
    }

    /// When each of `things`, bottom to top, is put on the page, with its room
    /// before the next. One whose time isn't known was drawn before the
    /// recording what is over it was drawn in, of those that began at
    /// `recordings`, if what is under it allows, and the last ones just now.
    static func starts(of things: [Thing], recordings: [Int64], now: Int64) -> [Int64] {
        var beneath: [Int64] = [], all: Int64 = 0
        for thing in things {
            beneath.append(all)
            all += thing.room
        }
        // Less the room of what is beneath, so that they need only not fall.
        let levels = zip(things, beneath).map { thing, beneath in thing.written.map { $0 - beneath } }
        var kept = rise(in: levels)[...], floor = Int64.min
        return things.indices.map { index in
            if let next = kept.first, let time = things[next].written, let ceiling = levels[next] {
                let began = recordings.last { $0 <= time } ?? time
                floor = max(floor, min(levels[index] ?? began - beneath[next], ceiling))
                if next == index { kept.removeFirst() }
            } else {
                floor = max(floor, levels[index] ?? now - all)
            }
            return floor + beneath[index]
        }
    }

    /// Where the most of `levels` that never fall are.
    private static func rise(in levels: [Int64?]) -> [Int] {
        // The last of the best run of each length, and what comes before each.
        var ends: [Int] = [], before: [Int?] = Array(repeating: nil, count: levels.count)
        for (index, level) in levels.enumerated() {
            guard let level else { continue }
            var low = 0, high = ends.count
            while low < high {
                let middle = (low + high) / 2
                if levels[ends[middle]]! <= level { low = middle + 1 } else { high = middle }
            }
            if low > 0 { before[index] = ends[low - 1] }
            if low == ends.count { ends.append(index) } else { ends[low] = index }
        }
        var rise: [Int] = [], at = ends.last
        while let index = at {
            rise.append(index)
            at = before[index]
        }
        return rise.reversed()
    }
}

/// The identities of what an import makes, one after another from a random
/// one. The space keeps what it holds by identity, so things made apart are
/// each a write of another part of its file, and a library brought in is a
/// million of them (`TNTests/ImportWritesTests` counts what they cost).
struct ImportIdentities {
    private let first = UUID().uuid
    private var made: UInt32 = 0

    mutating func next() -> UUID {
        defer { made += 1 }
        var uuid = first
        (uuid.12, uuid.13, uuid.14, uuid.15) = (UInt8(made >> 24), UInt8(made >> 16 & 0xFF), UInt8(made >> 8 & 0xFF), UInt8(made & 0xFF))
        return UUID(uuid: uuid)
    }
}

/// The pages of a GoodNotes notebook, or a whiteboard's boards, each made
/// when it is asked for. A picture or a PDF more than one page uses is one
/// asset.
struct GoodNotesPages {
    private let file: GoodNotesFile
    private let richText: RichTextReader
    private let now: Int64
    /// Whether the pages are only looked at, to compare with ones that are in
    /// the library: they are made without their pictures.
    private let isLookedAt: Bool
    private var pictures: [String: LayerPayload?] = [:]
    private var papers: [String: PaperAsset?] = [:]
    private var identities = ImportIdentities()

    private enum PaperAsset {
        case pdf(AssetRef, pageCount: Int)
        case image(AssetRef)
    }

    init(_ file: GoodNotesFile, now: Date = Date(), isLookedAt: Bool = false, richText: @escaping RichTextReader) {
        self.file = file
        self.richText = richText
        self.isLookedAt = isLookedAt
        self.now = Int64((now.timeIntervalSince1970 * 1000).rounded())
    }

    var count: Int { file.pages.count }

    mutating func page(at index: Int) throws(FormatFault) -> GoodNotesPage {
        let source = file.pages[index]
        let content: GoodNotesFile.Content
        do { content = try file.content(of: source) } catch { throw .invalidWrite("page \(index + 1): \(error)") }
        let place = file.isWhiteboard ? Placement(onBoard: content.items) : Placement(size: source.size, items: content.items)
        guard file.isWhiteboard || place.geometry.isWithinBounds else { throw .invalidWrite("page \(index + 1) is outside the page bounds") }
        var assets: [(ref: AssetRef, data: Data)] = []
        var differences: [ImportDifference.Kind: Int] = [
            .things: content.unread, .outline: source.outlined, .changes: source.hasUnreadChange ? 1 : 0,
        ]
        var paper = Paper.drawn(.blank)
        if let wanted = source.paper {
            if let found = self.paper(wanted, into: &assets) { paper = found } else { differences[.papers] = 1 }
        }
        if source.size != nil || file.isWhiteboard, place.scale != 1 { differences[.sizes] = 1 }
        let record: PageRecord
        if file.isWhiteboard {
            if source.board?.ground == nil { differences[.grounds] = 1 }
            if let color = source.board?.color, !color.isWhite { differences[.colors] = 1 }
            record = PageRecord(id: PageID(raw: identities.next()), ground: BoardGround(source.board?.ground?.kind ?? .blank, marks: place.marks))
        } else {
            record = PageRecord(id: PageID(raw: identities.next()), geometry: place.geometry, paper: paper)
        }
        var page = GoodNotesPage(
            record: record, camera: place.camera, assets: assets, differences: differences, isLookedAt: isLookedAt, identities: identities,
            richText: richText
        )
        page.add(content.items, placed: place, now: now, recordings: file.recordings.map(\.stretch.start), from: &self)
        identities = page.identities
        if let turn = PageRotation(rawValue: source.quarterTurns * 90) { try page.turn(by: turn) }
        return page
    }

    /// An attachment as what a layer shows, or nil for one that is neither a
    /// picture nor a PDF, such as a recording.
    fileprivate mutating func picture(_ attachment: String, into assets: inout [(ref: AssetRef, data: Data)]) -> LayerPayload? {
        if let known = pictures[attachment] { return known }
        let made: LayerPayload? = autoreleasepool {
            guard let data = try? file.attachment(attachment) else { return nil }
            if let pdf = PDFSource(data: data) {
                guard let extent = pdf.page(at: 0).flatMap(PDFSource.displayExtent) else { return nil }
                let asset = AssetRef(id: AssetID(), format: .pdf)
                if !isLookedAt { assets.append((asset, data)) }
                return .pdf(PDFLayer(asset: asset, sourcePageIndex: 0, sourceExtent: extent))
            }
            if isLookedAt {
                return ImageImport.size(of: data).map { .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: $0)) }
            }
            guard let image = ImageImport.normalize(data), image.size.isValid else { return nil }
            let asset = AssetRef(id: AssetID(), format: .heic)
            assets.append((asset, image.heic))
            return .image(ImageLayer(asset: asset, naturalSize: image.size))
        }
        pictures[attachment] = .some(made)
        return made
    }

    private mutating func paper(_ source: GoodNotesFile.PaperSource, into assets: inout [(ref: AssetRef, data: Data)]) -> Paper? {
        guard let kept = file.file(of: source.attachment) else { return nil }
        if papers[kept] == nil {
            papers[kept] = .some(autoreleasepool {
                guard let data = try? file.attachment(source.attachment) else { return nil }
                if let pdf = PDFSource(data: data) {
                    let asset = AssetRef(id: AssetID(), format: .pdf)
                    if !isLookedAt { assets.append((asset, data)) }
                    return .pdf(asset, pageCount: pdf.pageCount)
                }
                if isLookedAt { return ImageImport.size(of: data).map { _ in .image(AssetRef(id: AssetID(), format: .heic)) } }
                guard let image = ImageImport.normalize(data), image.size.isValid else { return nil }
                let asset = AssetRef(id: AssetID(), format: .heic)
                assets.append((asset, image.heic))
                return .image(asset)
            })
        }
        switch papers[kept] {
        case .pdf(let asset, let count)?? where source.pageIndex < count: return .pdf(asset, sourcePageIndex: source.pageIndex)
        case .image(let asset)??: return .image(asset)
        default: return nil
        }
    }
}

/// Where what is on a GoodNotes page goes on ours: the page's size, and how
/// far everything is moved and scaled to it.
private struct Placement {
    let geometry: PageGeometry
    let scale: Double
    let origin: CGPoint
    var camera: BoardCamera?

    /// Where GoodNotes' marks lie on a board of ours (`Docs/Contract.md`, *A
    /// board from GoodNotes keeps its grid*).
    var marks: BoardGround.Marks? {
        BoardGround.Marks(spacing: GoodNotesFile.Board.spacing * scale, origin: CGPoint(x: -origin.x * scale, y: -origin.y * scale))
    }

    /// A board keeps the size of what is on it, unless that is more than a
    /// board holds. Its middle goes to the board's own, since GoodNotes'
    /// boards reach farther than ours and have theirs somewhere else, and
    /// the camera takes in all of it, no larger than it was written.
    init(onBoard items: [GoodNotesFile.Item]) {
        let content = items.reduce(CGRect.null) { $0.union(Self.bounds(of: $1)) }
        let frame = content.isNull ? .zero : content
        geometry = .board
        // Short of the edge, so that no rounding takes a stroke past it.
        scale = min(1, 2 * (BoardExtent.halfEdge - 1) / max(frame.width, frame.height, 1))
        origin = CGPoint(x: frame.midX, y: frame.midY)
        let room = Renderer.cover(at: .home).insetBy(dx: 40, dy: 40)
        let fit = min(room.width / max(frame.width * scale, 1), room.height / max(frame.height * scale, 1))
        camera = BoardCamera(centre: .zero, zoom: min(max(fit, BoardCamera.minimumZoom), 1))
    }

    /// A page keeps its size, unless ours can't be so big or so small. A
    /// whiteboard among pages has none: it becomes a page round everything on
    /// it, with the margin GoodNotes' own PDF of one has.
    init(size: CGSize?, items: [GoodNotesFile.Item]) {
        var frame = CGRect(origin: .zero, size: size ?? .zero)
        if size == nil {
            let content = items.reduce(CGRect.null) { $0.union(Self.bounds(of: $1)) }
            let letter = PageGeometry.letter
            if content.isNull {
                frame.size = CGSize(width: letter.width, height: letter.height)
            } else {
                let margin = max(content.width, content.height) / 20
                let width = max(content.width + 2 * margin, letter.width), height = max(content.height + 2 * margin, letter.height)
                frame = CGRect(x: content.midX - width / 2, y: content.midY - height / 2, width: width, height: height)
            }
        }
        let long = max(frame.width, frame.height), short = min(frame.width, frame.height)
        let largest = PageBounds.maxEdge / long
        let scale = min(max(PageBounds.minEdge / short, 1), largest)
        // Too long and narrow for one scale to bring both edges in bounds, it
        // has room left over along the narrow one.
        func edge(_ length: Double) -> Double { min(max(length * scale, PageBounds.minEdge), PageBounds.maxEdge) }
        self.scale = scale
        geometry = PageGeometry(width: edge(frame.width), height: edge(frame.height))
        origin = frame.origin
    }

    private static func bounds(of item: GoodNotesFile.Item) -> CGRect {
        switch item {
        case .stroke(let stroke):
            return bounds(of: stroke.curves, from: stroke.start).insetBy(dx: -stroke.width / 2, dy: -stroke.width / 2)
        case .tape(let tape):
            let reach = max(tape.nib.width, tape.nib.height) / 2
            return bounds(of: tape.curves, from: tape.start).insetBy(dx: -reach, dy: -reach)
        case .image(let image): return image.placed.bounds
        case .shape(let shape): return shape.frame
        case .stickyNote(let note): return note.written.reduce(note.frame) { $0.union(bounds(of: $1)) }
        }
    }

    private static func bounds(of curves: [GoodNotesFile.Stroke.Curve], from start: CGPoint) -> CGRect {
        ([start] + curves.map(\.end)).reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }
}

private extension GoodNotesFile.Color {
    /// To the byte a color of ours is.
    var isWhite: Bool { RGBA8(self) == .white }
}

private extension GoodNotesFile.Image {
    /// Where the picture's unit square goes: onto its frame, then turned
    /// about the frame's middle.
    var placed: PageSpaceTransform {
        guard angle != 0 else {
            return .unitSquare(to: PageRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height))
        }
        let across = CGVector(dx: frame.width * cos(angle), dy: frame.width * sin(angle))
        let down = CGVector(dx: -frame.height * sin(angle), dy: frame.height * cos(angle))
        return PageSpaceTransform(
            a: across.dx, b: across.dy, c: down.dx, d: down.dy,
            tx: frame.midX - (across.dx + down.dx) / 2, ty: frame.midY - (across.dy + down.dy) / 2
        )
    }
}

private extension PageSpaceTransform {
    /// The rect round where the unit square goes.
    var bounds: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1).applying(CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty)) }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> Double { hypot(other.x - x, other.y - y) }

    /// Whether `middle` is halfway from here to `end`, as a ruled line's is.
    func isMiddle(_ middle: CGPoint, _ end: CGPoint) -> Bool {
        middle.distance(to: CGPoint(x: (x + end.x) / 2, y: (y + end.y) / 2)) < 1e-6
    }
}

private extension RGBA8 {
    init(_ color: GoodNotesFile.Color) {
        self.init(red: Self.byte(color.red), green: Self.byte(color.green), blue: Self.byte(color.blue), alpha: Self.byte(color.alpha))
    }

    /// From 0 to 1, as a byte.
    private static func byte(_ part: Double) -> UInt8 { UInt8((min(max(part, 0), 1) * 255).rounded()) }

    /// The solid colour that, drawn at `opacity`, looks on white paper as
    /// `color` does: our pens have a fixed opacity each, GoodNotes' colours
    /// their own.
    init(_ color: GoodNotesFile.Color, drawnAt opacity: Double) {
        func solid(_ part: Double) -> UInt8 { Self.byte(1 - (1 - part) * color.alpha / opacity) }
        self.init(red: solid(color.red), green: solid(color.green), blue: solid(color.blue), alpha: 255)
    }
}
