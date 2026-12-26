import CoreGraphics
import Foundation
import TNModel

/// A `.goodnotes` file being written, a page at a time: the other way round
/// from `GoodNotesFile`, in the same page points and the same items.
///
/// Every field GoodNotes' own files always have is written, those this app
/// has no use for among them, as `Docs/GoodNotes.md` lists them under *What a
/// file of ours says*. Nothing here has been opened in GoodNotes.
package final class GoodNotesWriter {
    package struct Page {
        /// Nil for a whiteboard, as its paper is.
        let size: CGSize?
        let paper: GoodNotesFile.PaperSource?
        /// A whiteboard's alone.
        let ground: GoodNotesFile.Board.Ground?
        let quarterTurns: Int
        let isBookmarked: Bool
        /// Bottom to top.
        let items: [GoodNotesFile.Item]

        /// `paper` is a page of what `attach` made of a PDF.
        package init(
            size: CGSize?, paper: (attachment: String, page: Int)?, ground: GoodNotesFile.Board.Ground? = nil, quarterTurns: Int = 0, isBookmarked: Bool = false,
            items: [GoodNotesFile.Item]
        ) {
            self.size = size
            self.ground = ground
            self.paper = paper.map { GoodNotesFile.PaperSource(attachment: $0.attachment, pageIndex: $0.page) }
            self.quarterTurns = quarterTurns
            self.isBookmarked = isBookmarked
            self.items = items
        }
    }

    package static let pointsPerUnit = GoodNotesFile.points(1)

    /// Where the middle of a whiteboard is, across and down. GoodNotes'
    /// boards run from 0, and what is on one is round here. One of its dots
    /// is here too.
    package static let boardMiddle = GoodNotesFile.points(250_000)

    /// GoodNotes' own count of its format, which a file says it needs: the
    /// oldest seen with everything written here, and the one its whiteboards
    /// came with.
    private enum Version {
        static let pages: UInt64 = 24, boards: UInt64 = 31
    }

    /// The cover GoodNotes gives a notebook. The identity is one of the app's
    /// own, spelled out in the app itself, and the same in every notebook.
    private static let cover = "5A53E89E-F4C2-4548-8DD3-E9DF9FB4592E"

    private let zip: ZipWriter
    private let isWhiteboard: Bool
    private let notebook = GoodNotesWriter.identity()
    private let now: Double
    /// Which device a change was made on, a number of its own for each.
    private let device = UInt64.random(in: 1...UInt64(Int64.max))
    /// Goes up with every change, whatever the clock says.
    private var clock: UInt64
    private var change: UInt64 = 0
    private var events = Data()
    private var contents = Data()
    private var attachments = Data()
    private var firstPage: String?
    private var count = 0

    init(named name: String, isWhiteboard: Bool, now: Date = Date(), in zip: ZipWriter) {
        self.zip = zip
        self.isWhiteboard = isWhiteboard
        self.now = (now.timeIntervalSince1970 * 1000).rounded()
        clock = UInt64(max(self.now, 0))
        event(notebook, 30, [
            .text(1, notebook), register(2, [.text(1, name)]),
            // The papers a new page and the cover are made from, neither of
            // them in the file, upright, and the language handwriting is
            // read in.
            register(3, [.text(1, Self.identity())]), register(6, [.text(1, "P")]), register(7, [.text(1, Self.cover)]), .text(9, "en_US"),
        ], signed: (time: 10, event: 11, device: 13, clock: 14), [
            .whole(15, isWhiteboard ? 4 : 0), .message(17, []), .message(18, []), register(19, []), .whole(20, version),
        ])
    }

    /// A notebook that is a file of its own.
    package convenience init(named name: String, isWhiteboard: Bool, now: Date = Date(), to sink: ByteSink) {
        self.init(named: name, isWhiteboard: isWhiteboard, now: now, in: ZipWriter(sink, modified: now))
    }

    private var version: UInt64 { isWhiteboard ? Version.boards : Version.pages }

    /// A picture, or a PDF of one page, for an item to show: what the item
    /// calls it by.
    package func attach(_ data: Data) throws -> String {
        let id = try store(data)
        name(id, for: id, size: data.count, pages: nil)
        return id
    }

    /// A PDF for pages to be written on.
    package struct Document {
        fileprivate let parts: [String]
        fileprivate let pageCount: Int

        /// Page `index` of it, from 0, as a page's paper; nil when it has no
        /// such page.
        package func page(_ index: Int) -> (attachment: String, page: Int)? {
            (0..<pageCount).contains(index) ? (parts[index / GoodNotesWriter.partLength], index) : nil
        }
    }

    /// GoodNotes calls a PDF by another name for each hundred pages of it,
    /// though every name is the same file's and has all its pages.
    private static let partLength = 100

    package func attach(_ data: Data, pageCount: Int) throws -> Document {
        let file = try store(data)
        return Document(parts: stride(from: 0, to: pageCount, by: Self.partLength).map { first in
            let id = first == 0 ? file : Self.identity()
            name(id, for: file, size: data.count, pages: first..<min(first + Self.partLength, pageCount))
            return id
        }, pageCount: pageCount)
    }

    private func store(_ data: Data) throws -> String {
        let file = Self.identity()
        try zip.add(data, named: "attachments/\(file)")
        return file
    }

    private func name(_ id: String, for file: String, size: Int, pages: Range<Int>?) {
        attachments.append(message: [.text(1, id), .text(2, "attachments/\(file)")])
        event(id, 6, [
            .text(1, id), .text(2, file), .whole(5, UInt64(size)), .text(6, notebook),
        ], signed: (time: 10, event: 11, device: 14, clock: 15), [
            .message(12, pages.map { [.whole(1, UInt64($0.lowerBound) + 1), .whole(2, UInt64($0.count))] } ?? []), .whole(16, Version.pages),
        ])
    }

    package func add(_ page: Page) throws {
        let id = Self.identity(), paper = page.ground?.rawValue ?? Self.identity()
        if let source = page.paper, let size = page.size {
            event(paper, 2, [
                .text(1, notebook), .text(2, paper), .text(4, source.attachment), .whole(5, UInt64(source.pageIndex) + 1),
                .message(8, [.float(1, Self.units(size.width)), .float(2, Self.units(size.height))]),
            ], signed: (time: 10, event: 11, device: 15, clock: 16), [
                register(12, []), register(13, []), register(17, []), register(19, []), .whole(21, Version.pages),
            ])
        }
        // Text in the pages' order, with room for a page between any two.
        let order = String(format: "M%06dV", count)
        event(id, 54, [
            .text(1, notebook), .text(2, id), register(3, [.text(1, paper)]), register(4, [.text(1, order)]),
        ], signed: (time: 10, event: 11, device: 13, clock: 14), [.whole(15, version), .whole(16, page.size == nil ? 1 : 0)])
        if page.isBookmarked { change(id, 57, to: 1) }
        if page.quarterTurns != 0 { change(id, 63, to: UInt64(page.quarterTurns)) }
        firstPage = firstPage ?? id
        count += 1

        let content = GoodNotesFile.contentID(of: id) ?? Self.identity()
        contents.append(message: [.text(1, content), .text(2, "notes/\(content)")])
        try zip.add(elements(page.items), named: "notes/\(content)", isDeflated: true)
        guard !page.items.isEmpty else { return }
        event(content, 102, [.text(1, content)], signed: (time: 10, event: 11, device: 13, clock: 14), [.whole(15, Version.pages), .text(16, notebook)])
    }

    /// Everything but the pages and what is on them. `thumbnail` is a JPEG of
    /// the first page.
    package func finish(thumbnail: Data?) throws {
        if let firstPage {
            // The last page looked at.
            event(notebook, 10, [.text(1, notebook), .text(2, firstPage)], signed: (time: 10, event: 11, device: 13, clock: 14), [.whole(15, Version.pages)])
        }
        try zip.add([ProtoField.whole(1, isWhiteboard ? 4 : 0)].encoded, named: "document.info.pb")
        // What handwriting reads as, which GoodNotes works out for itself.
        try zip.add(Data(), named: "index.search.pb")
        try zip.add(contents, named: "index.notes.pb", isDeflated: true)
        try zip.add(events, named: "index.events.pb", isDeflated: true)
        if let thumbnail { try zip.add(thumbnail, named: "thumbnail.jpg") }
        try zip.add(attachments, named: "index.attachments.pb", isDeflated: true)
        try zip.add([ProtoField.whole(1, version)].encoded, named: "schema.pb")
        try zip.finish()
    }

    // MARK: Values

    private static func identity() -> String { UUID().uuidString }

    /// The other way round from `GoodNotesFile.points`.
    static func units(_ points: Double) -> Double { points * 11 / 6 }

    private static func pair(_ number: UInt64, _ x: Double, _ y: Double) -> ProtoField { .message(number, [.float(1, units(x)), .float(2, units(y))]) }

    /// A value that can change, set once. The hash says which of two set at
    /// once holds, so it is any number.
    private static func first() -> [ProtoField] { [.whole(1, 1), .whole(2, UInt64(UInt32.random(in: 1 ... .max)))] }

    private func register(_ number: UInt64, _ value: [ProtoField]) -> ProtoField { .message(number, value + [.message(2, Self.first())]) }

    private func change(_ page: String, _ kind: UInt64, to value: UInt64) {
        event(page, kind, [
            .text(1, notebook), .text(2, page), register(3, [.whole(1, value)]),
        ], signed: (time: 10, event: 11, device: 13, clock: 14), [.whole(15, Version.pages)])
    }

    /// Something that happened to `subject`: `fields`, then when it happened
    /// and on what device, under the numbers this kind of event has for
    /// them, then the `rest`.
    private func event(
        _ subject: String, _ kind: UInt64, _ fields: [ProtoField], signed: (time: UInt64, event: UInt64, device: UInt64, clock: UInt64), _ rest: [ProtoField]
    ) {
        clock += 1
        let body = fields + [.double(signed.time, now), .text(signed.event, Self.identity()), .whole(signed.device, device), .whole(signed.clock, clock)] + rest
        events.append(message: [.text(1, subject), .message(kind, body)])
    }

    // MARK: What is on a page

    /// Pairs of messages: what an element is, then the element.
    private func elements(_ items: [GoodNotesFile.Item]) -> Data {
        var data = Data()
        for (place, item) in items.enumerated() {
            let id = Self.identity(), set = Self.first()
            let depth = [ProtoField.message(1, [.whole(1, UInt64(place) + 1), .whole(2, UInt64(UInt32.random(in: 1 ... .max)))])]
            guard let element = Self.element(item, id: id, depth: depth, set: set) else { continue }
            change += 1
            var header: [ProtoField] = [.text(1, id), .message(2, set)]
            if case .image(let image) = item { header.append(.text(4, image.attachment)) }
            // The hash of no text at all, as every header seen has it.
            header += [.whole(8, device), .whole(9, change), .whole(14, 5381), .whole(16, Version.pages)]
            data.append(message: header)
            data.append(message: [element])
        }
        return data
    }

    /// Nil for a kind of thing no page of ours has.
    private static func element(_ item: GoodNotesFile.Item, id: String, depth: [ProtoField], set: [ProtoField]) -> ProtoField? {
        switch item {
        case .stroke(let stroke):
            let points = Packing.lz4(StrokePoints.packed(stroke))
            return .message(7, [
                .text(1, id), .bytes(2, points), .whole(3, stroke.widths == nil ? 0 : 1), .message(4, color(stroke.color)),
                .whole(5, stroke.tool == .highlighter ? 1 : 0), .message(6, []), .message(7, depth), .message(9, []),
                .message(15, set), .message(20, []), .whole(21, Version.pages),
            ])
        case .image(let image):
            let frame = image.frame
            let covers = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
                .applying(CGAffineTransform(rotationAngle: image.angle)).offsetBy(dx: frame.midX, dy: frame.midY)
            return .message(1, [
                .text(1, id), .message(2, [pair(1, covers.minX, covers.minY), pair(2, covers.width, covers.height)]),
                .message(3, [pair(1, frame.midX, frame.midY), pair(2, frame.width, frame.height), .float(3, image.angle)]),
                .text(4, image.attachment), .message(5, depth), .message(15, set), .whole(18, Version.pages),
            ])
        case .shape(let shape):
            // A text box, in the form every GoodNotes that reads this version
            // of the format has, whose words are RTF.
            guard let box = shape.textBox, let words = shape.text.rich else { return nil }
            let inner = shape.frame.insetBy(dx: box.inset, dy: box.inset)
            let clear: [ProtoField] = [.float(1, 1), .float(2, 1), .float(3, 1)]
            return .message(8, [
                .text(1, id), .message(2, [pair(1, shape.frame.minX, shape.frame.minY), pair(2, shape.frame.width, shape.frame.height)]),
                .message(3, [pair(1, inner.minX, inner.minY), pair(2, inner.width, inner.height)]),
                .message(4, [.float(1, 1), .float(4, 1)]), .message(5, depth), .bytes(6, words.rtf),
                .message(7, shape.fill.map(color) ?? clear), .message(9, clear), .float(10, units(box.inset)), .message(15, set),
                .message(18, [.float(2, 5)]), .message(19, [.float(4, 0.2)]), .message(21, []), .whole(27, Version.pages),
            ])
        case .tape, .stickyNote: return nil
        }
    }

    private static func color(_ color: GoodNotesFile.Color) -> [ProtoField] {
        [.float(1, color.red), .float(2, color.green), .float(3, color.blue), .float(4, color.alpha)]
    }
}

// MARK: Ours as GoodNotes has them

extension GoodNotesFile.Color {
    init(_ color: RGBA8, opacity: Double = 1) {
        self.init(red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255, alpha: Double(color.alpha) / 255 * opacity)
    }
}

extension GoodNotesFile.Item {
    /// The ink that is left of `stroke`, a line for each part of it, moved by
    /// `move` from where it lies on its page. `color` is the one it is drawn
    /// in there. GoodNotes has dashes and dots for a line of one width; one
    /// whose width changes goes as its dashes, a line each.
    package static func strokes(_ stroke: InkStroke, color: RGBA8, moved move: CGAffineTransform = .identity) -> [GoodNotesFile.Item] {
        let affine = stroke.transform.affine.concatenating(move)
        let scale = abs(affine.a * affine.d - affine.b * affine.c).squareRoot()
        let isHighlighter = stroke.pen.kind.isHighlighter
        let color = GoodNotesFile.Color(color, opacity: isHighlighter ? PenKind.highlighterOpacity : 1)
        let hasOneWidth = isHighlighter || stroke.pen.kind == .ball, line = hasOneWidth ? stroke.pen.line : .solid
        return (hasOneWidth ? stroke.solid : stroke).leanLines.map { knots in
            let (curves, widths) = Self.curves(through: knots.map { knot in
                (CGPoint(x: Double(knot.x), y: Double(knot.y)).applying(affine), 2 * Double(knot.r) * scale)
            })
            let thin = widths.min() ?? 0, wide = widths.max() ?? 0
            // The importer's own measure of a line of one width.
            let isEven = isHighlighter || wide <= thin * 1.01
            return .stroke(GoodNotesFile.Stroke(
                start: CGPoint(x: Double(knots[0].x), y: Double(knots[0].y)).applying(affine), curves: curves,
                width: isEven ? (thin + wide) / 2 : wide, widths: isEven ? nil : widths, color: color, tool: isHighlighter ? .highlighter : .pen, isRuled: false,
                line: line
            ))
        }
    }

    /// How far inside a bend, in page points and in width, the curves of a
    /// line run past its points: with the points' own `leanSlack`, a line is
    /// as it was to a fifteenth of a point.
    private static let cut = 0.05

    /// `points`, each with how wide the line is there, as quadratic curves
    /// that round every bend they can: each goes from halfway to a point,
    /// by it, to halfway to the next. A bend that would cut more than `cut`
    /// is a corner, and the line goes to it.
    private static func curves(through points: [(at: CGPoint, width: Double)]) -> (curves: [GoodNotesFile.Stroke.Curve], widths: [Double]) {
        typealias Place = (at: CGPoint, width: Double)
        func halfway(_ a: Place, _ b: Place) -> Place { (CGPoint(x: (a.at.x + b.at.x) / 2, y: (a.at.y + b.at.y) / 2), (a.width + b.width) / 2) }
        var from = points[0], curves: [GoodNotesFile.Stroke.Curve] = [], widths = [from.width]
        func go(by control: CGPoint, to end: Place) {
            curves.append(.init(control: control, end: end.at))
            widths.append(end.width)
            from = end
        }
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            let end = halfway(point, next)
            let bend = hypot(from.at.x - 2 * point.at.x + end.at.x, from.at.y - 2 * point.at.y + end.at.y)
            if max(bend, abs(from.width - 2 * point.width + end.width)) / 4 < cut {
                go(by: point.at, to: end)
            } else {
                go(by: halfway(from, point).at, to: point)
            }
        }
        // A dot goes from its one point to itself.
        let last = points[points.count - 1]
        go(by: halfway(from, last).at, to: last)
        return (curves, widths)
    }

    /// Where a layer's unit square goes, as a picture's frame and how far it
    /// is turned about its middle; nil for one that is slanted or shown in a
    /// mirror, which GoodNotes has no way to say.
    package static func frame(of placed: PageSpaceTransform) -> (frame: CGRect, angle: Double)? {
        let (width, height) = placed.unitExtents
        guard placed.determinant > 0, abs(placed.a * placed.c + placed.b * placed.d) < 1e-6 * width * height else { return nil }
        let middle = placed.apply(x: 0.5, y: 0.5)
        return (
            CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height),
            placed.b == 0 && placed.a > 0 ? 0 : atan2(placed.b, placed.a)
        )
    }

    package static func image(_ attachment: String, in place: (frame: CGRect, angle: Double)) -> GoodNotesFile.Item {
        .image(GoodNotesFile.Image(attachment: attachment, frame: place.frame, angle: place.angle))
    }

    /// A text box round words that take up `rect`, which are RTF in
    /// GoodNotes' units.
    package static func words(_ rtf: Data, in rect: CGRect) -> GoodNotesFile.Item {
        // The room GoodNotes leaves round words of its own.
        let inset = GoodNotesFile.points(10)
        return .shape(GoodNotesFile.Shape(
            frame: rect.insetBy(dx: -inset, dy: -inset), outline: .roundedRectangle(radius: 0), fill: nil, border: nil,
            text: GoodNotesFile.Text(runs: [], isCentered: false, rich: (rtf, GoodNotesFile.points(1))), textBox: .init(inset: inset, widest: nil)
        ))
    }
}

extension StrokePoints {
    /// A stroke's line in GoodNotes' layout for its kind, which this type
    /// reads back.
    static func packed(_ stroke: GoodNotesFile.Stroke) -> Data {
        func units(_ point: CGPoint) -> [Float] { [Float(GoodNotesWriter.units(point.x)), Float(GoodNotesWriter.units(point.y))] }
        let begins = [0] + stroke.curves.map { _ in 1 as UInt16 }
        guard let widths = stroke.widths else {
            var body = Self.even[0] + number(2 as UInt16)
            body.append(Float(GoodNotesWriter.units(stroke.width)))
            body += array(begins) + rows([units(stroke.start)]) + rows(stroke.curves.map { units($0.control) + units($0.end) })
            // How long a dash is and how long the gap after it, for the ends
            // are round: each a float in eight bytes.
            let dashes: [Double] = switch stroke.line {
            case .solid: []
            case .dashed: [3, 4]
            case .dotted: [0, 2]
            }
            body += number(1 as UInt16) + number(UInt32(dashes.count))
            for dash in dashes {
                body.append(Float(GoodNotesWriter.units(dash * stroke.width)))
                body += number(0 as UInt32)
            }
            return whole(body)
        }
        let radii = widths.map { Float(GoodNotesWriter.units($0 / 2)) }
        var goes: [Float] = []
        for (index, curve) in stroke.curves.enumerated() {
            goes += units(curve.control) + [(radii[index] + radii[index + 1]) / 2] + units(curve.end) + [radii[index + 1]]
        }
        let outline = Outline(of: stroke)
        var body = Self.changing + number(2 as UInt16)
        body += array(begins) + floats(units(stroke.start) + [radii[0]]) + floats(goes)
        body += array(outline.counts) + array(outline.steps) + floats(outline.moves) + floats([]) + floats(outline.curves) + floats([]) + array([])
        return whole(body)
    }

    private static func whole(_ body: Data) -> Data { Data("tpl\0".utf8) + number(UInt32(8 + body.count)) + body }

    private static func number(_ value: some FixedWidthInteger) -> Data {
        var data = Data()
        data.append(value)
        return data
    }

    private static func array(_ values: [UInt16]) -> Data {
        var data = number(UInt32(values.count))
        for value in values { data.append(value) }
        return data
    }

    private static func floats(_ values: [Float]) -> Data {
        var data = number(UInt32(values.count))
        for value in values { data.append(value) }
        return data
    }

    /// Counted by the row, where `floats` counts numbers.
    private static func rows(_ rows: [[Float]]) -> Data {
        var data = number(UInt32(rows.count))
        for value in rows.joined() { data.append(value) }
        return data
    }

    /// A line whose width changes, as an outline to fill, which GoodNotes
    /// keeps beside it: for each curve a closed path round what its nib
    /// covers. GoodNotes' own go round the nibs in arcs of a layout not
    /// known, so here they are curves, which the same arrays hold.
    private struct Outline {
        /// How many steps each curve's path has. A guess: GoodNotes has a
        /// number for each curve here, and what it counts isn't known.
        var counts: [UInt16] = []
        /// 0 begins a path, 2 goes on by a cubic curve.
        var steps: [UInt16] = []
        var moves: [Float] = []
        var curves: [Float] = []

        init(of stroke: GoodNotesFile.Stroke) {
            var from = stroke.start
            for (index, curve) in stroke.curves.enumerated() {
                let radii = (stroke.widths ?? [])[index...].prefix(2).map { $0 / 2 }
                add(from, curve.control, curve.end, radii[radii.startIndex], radii[radii.startIndex + 1])
                from = curve.end
            }
        }

        private mutating func add(_ start: CGPoint, _ control: CGPoint, _ end: CGPoint, _ first: Double, _ last: Double) {
            func way(_ from: CGPoint, _ to: CGPoint) -> CGVector? {
                let length = hypot(to.x - from.x, to.y - from.y)
                return length > 1e-6 ? CGVector(dx: (to.x - from.x) / length, dy: (to.y - from.y) / length) : nil
            }
            let across = way(start, end) ?? CGVector(dx: 1, dy: 0)
            let out = way(start, control) ?? across, back = way(control, end) ?? across
            // Off to one side of the way it goes: `side` is 1 or -1.
            func beside(_ point: CGPoint, _ way: CGVector, _ reach: Double, _ side: Double) -> CGPoint {
                CGPoint(x: point.x - way.dy * reach * side, y: point.y + way.dx * reach * side)
            }
            func ahead(_ point: CGPoint, _ way: CGVector, _ reach: Double) -> CGPoint { CGPoint(x: point.x + way.dx * reach, y: point.y + way.dy * reach) }
            let turn = CGVector(dx: out.dx + back.dx, dy: out.dy + back.dy), length = hypot(turn.dx, turn.dy)
            // Halfway round a bend the outside is farther off than the nib.
            let middle = length > 0.2 ? CGVector(dx: turn.dx / length, dy: turn.dy / length) : across
            let reach = (first + last) / 2 * min(2 / max(length, 1), 2)
            // How far along its tangents a cubic's controls are for it to be a
            // quarter of a circle.
            let round = 0.5523
            func cap(_ point: CGPoint, _ way: CGVector, _ radius: Double, from side: Double) {
                let tip = ahead(point, way, radius), a = beside(point, way, radius, side), b = beside(point, way, radius, -side)
                go(ahead(a, way, radius * round), beside(tip, way, radius * round, side), tip)
                go(beside(tip, way, radius * round, -side), ahead(b, way, radius * round), b)
            }
            // A quadratic curve as the cubic it is.
            func bend(_ a: CGPoint, _ control: CGPoint, _ b: CGPoint) {
                go(
                    CGPoint(x: a.x + (control.x - a.x) * 2 / 3, y: a.y + (control.y - a.y) * 2 / 3),
                    CGPoint(x: b.x + (control.x - b.x) * 2 / 3, y: b.y + (control.y - b.y) * 2 / 3), b
                )
            }
            let before = steps.count, begins = beside(start, out, first, 1)
            steps.append(0)
            moves += units(begins)
            bend(begins, beside(control, middle, reach, 1), beside(end, back, last, 1))
            cap(end, back, last, from: 1)
            bend(beside(end, back, last, -1), beside(control, middle, reach, -1), beside(start, out, first, -1))
            cap(start, CGVector(dx: -out.dx, dy: -out.dy), first, from: 1)
            counts.append(UInt16(steps.count - before))
        }

        private mutating func go(_ first: CGPoint, _ second: CGPoint, _ end: CGPoint) {
            steps.append(2)
            curves += units(first) + units(second) + units(end)
        }

        private func units(_ point: CGPoint) -> [Float] { [Float(GoodNotesWriter.units(point.x)), Float(GoodNotesWriter.units(point.y))] }
    }
}
