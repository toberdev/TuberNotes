import Compression
import Foundation
import Synchronization
@testable import TNFormat

/// A protobuf message being written: what a `.goodnotes` file is made of.
struct Proto {
    private(set) var data = Data()

    static func varint(_ value: UInt64) -> Data {
        var value = value, bytes = Data()
        while value >= 0x80 {
            bytes.append(UInt8(value & 0x7F) | 0x80)
            value >>= 7
        }
        bytes.append(UInt8(value))
        return bytes
    }

    func integer(_ field: UInt64, _ value: UInt64) -> Proto { adding(field, 0, Self.varint(value)) }
    func float(_ field: UInt64, _ value: Double) -> Proto {
        adding(field, 5, withUnsafeBytes(of: Float(value).bitPattern.littleEndian) { Data($0) })
    }
    func double(_ field: UInt64, _ value: Double) -> Proto {
        adding(field, 1, withUnsafeBytes(of: value.bitPattern.littleEndian) { Data($0) })
    }
    func bytes(_ field: UInt64, _ value: Data) -> Proto { adding(field, 2, Self.varint(UInt64(value.count)) + value) }
    func string(_ field: UInt64, _ value: String) -> Proto { bytes(field, Data(value.utf8)) }
    func message(_ field: UInt64, _ value: Proto) -> Proto { bytes(field, value.data) }

    /// Two floats, as a point, a size or an offset is.
    static func pair(_ a: Double, _ b: Double) -> Proto { Proto().float(1, a).float(2, b) }
    static func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> Proto {
        Proto().float(1, red).float(2, green).float(3, blue).float(4, alpha)
    }
    /// A value with the count that says which of several holds.
    static func register(_ value: Proto, count: UInt64) -> Proto { value.message(2, Proto().integer(1, count)) }

    private func adding(_ field: UInt64, _ wire: UInt64, _ value: Data) -> Proto {
        var next = self
        next.data += Self.varint(field << 3 | wire) + value
        return next
    }
}

/// A `.goodnotes` file made here, in GoodNotes' own units of 1/132 inch, to
/// the layout `Docs/GoodNotes.md` describes. Nobody's notes are in the
/// repository.
struct GoodNotesFixture {
    struct Element {
        var id = UUID().uuidString
        var isDeleted = false
        let kind: UInt64
        let body: Proto
    }

    struct Page {
        var id = UUID()
        var order: String
        /// Nil for a whiteboard.
        var size: (width: Double, height: Double)? = (1122, 1452)
        var paper: String?
        var paperPage: UInt64 = 1
        var isDeleted = false
        var elements: [Element] = []
        /// The paper a whiteboard names, which is in no file.
        var ground: String? = GoodNotesFile.Board.Ground.dotted.rawValue
        var color: Proto?
    }

    var name = "Biology"
    var renamed: [(name: String, count: UInt64)] = []
    var pages: [Page]
    var attachments: [String: Data] = [:]
    /// More identities, each for the file of one of `attachments`: a long
    /// PDF has one for each hundred pages.
    var sharing: [String: String] = [:]
    /// Pages put somewhere else after they were made.
    var moved: [(page: UUID, order: String, count: UInt64)] = []
    /// Events as they are, after the rest.
    var extraEvents: [Proto] = []

    // MARK: Elements

    /// A pen's line from `start` through quadratic curves.
    static func stroke(
        id: String = UUID().uuidString, from start: (Double, Double), _ curves: [(control: (Double, Double), end: (Double, Double))],
        width: Double = 4, color: Proto = .color(0, 0, 0), isHighlighter: Bool = false, moved: (Double, Double)? = nil,
        depth: UInt64, parent: String? = nil, isDeleted: Bool = false, isOlder: Bool = false, dashes: [Double] = []
    ) -> Element {
        var body = Proto().bytes(2, lz4(tpl(width: width, start: start, curves: curves, isOlder: isOlder, dashes: dashes)))
            .message(4, color).message(7, z(depth))
        if isHighlighter { body = body.integer(5, 1) }
        if let moved { body = body.message(6, .pair(moved.0, moved.1)) }
        if let parent { body = body.message(100, Proto().string(1, parent)) }
        return Element(id: id, isDeleted: isDeleted, kind: 7, body: body)
    }

    /// A line drawn and held until it was straight.
    static func ruledLine(_ corners: [(Double, Double)], width: Double = 4, depth: UInt64) -> Element {
        let points = corners.reduce(Proto()) { $0.message(1, .pair($1.0, $1.1)) }
        let body = Proto().bytes(2, lz4(tpl(width: width, start: nil, curves: []))).message(4, .color(0, 0, 0))
            .message(7, z(depth)).message(9, Proto().message(1, points))
        return Element(kind: 7, body: body)
    }

    /// An ellipse drawn and held.
    static func ellipse(at centre: (Double, Double), radii: (Double, Double), angle: Double, width: Double = 4, depth: UInt64) -> Element {
        let ellipse = Proto().message(1, .pair(centre.0, centre.1)).message(2, .pair(radii.0, radii.1)).float(3, angle)
        let body = Proto().bytes(2, lz4(tpl(width: width, start: nil, curves: []))).message(4, .color(0, 0, 0))
            .message(7, z(depth)).message(9, Proto().message(4, ellipse))
        return Element(kind: 7, body: body)
    }

    /// A rectangle drawn and held, and what fills it: two elements.
    static func filledRectangle(x: Double, y: Double, width: Double, height: Double, fill: Proto, depth: UInt64) -> [Element] {
        let held = Proto().message(3, Proto().message(1, .pair(x, y)).message(2, .pair(width, height)))
        let line = Proto().bytes(2, lz4(tpl(width: 4, start: nil, curves: []))).message(4, .color(0, 0, 0)).message(7, z(depth + 1)).message(9, held)
        let filling = Proto().message(2, Proto().message(1, .pair(x, y)).message(2, .pair(width, height))).message(3, z(depth)).message(4, held).message(7, fill)
        return [Element(kind: 9, body: filling), Element(kind: 7, body: line)]
    }

    /// A text box from before GoodNotes' text had styles of its own.
    static func oldTextBox(x: Double, y: Double, width: Double, height: Double, rtf: String, padding: Double, depth: UInt64) -> Element {
        let box = Proto().message(1, .pair(x, y)).message(2, .pair(width, height))
        return Element(kind: 8, body: Proto().message(2, box).message(5, z(depth)).bytes(6, Data(rtf.utf8)).message(7, .color(1, 1, 1, 0)).float(10, padding))
    }

    /// A text box nobody typed in.
    static func emptyTextBox(depth: UInt64) -> Element {
        let body = Proto().message(7, z(depth)).integer(9, 1).message(20, Proto().message(1, .pair(10, 10)).float(3, 1))
            .message(21, Proto().message(3, Proto().float(1, 32).float(2, 600))).message(22, Proto().message(1, Proto())).message(32, Proto())
        return Element(kind: 21, body: body)
    }

    /// Something said of a page after it was made: `kind` 3 its paper, 57 its
    /// bookmark, 63 how many quarters it is turned.
    static func change(_ page: UUID, kind: UInt64, to value: Proto, count: UInt64) -> Proto {
        Proto().string(1, page.uuidString).message(kind, Proto().message(3, .register(value, count: count)))
    }

    /// A recording, whose audio is `attachment`, `length` seconds long, and
    /// what was drawn in it, by its identity and how many seconds in.
    static func recording(
        _ id: String = UUID().uuidString, attachment: String, began: Double = 1_789_000_000_000, length: Double = 60, name: String? = nil,
        drawn: [(id: String, after: Double)] = []
    ) -> Proto {
        let body = Proto().string(1, id).string(2, attachment).integer(4, flicks(length)).message(5, moments(drawn))
            .message(6, .register(name.map { Proto().string(1, $0) } ?? Proto(), count: 1)).double(10, began)
        return Proto().string(1, id).message(160, body)
    }
    /// More of what was drawn in one.
    static func drawn(in recording: String, _ drawn: [(id: String, after: Double)]) -> Proto {
        Proto().string(1, recording).message(161, Proto().string(1, recording).message(3, moments(drawn)))
    }
    /// A line of what was said in one, from and to a second of it.
    static func heard(in recording: String, _ text: String, from start: Double, to end: Double, language: String? = "en") -> Proto {
        let id = UUID().uuidString
        var body = Proto().string(1, id).string(3, recording)
        // A zero is left out.
        if start != 0 { body = body.double(4, start) }
        if end != 0 { body = body.double(5, end) }
        if let language { body = body.string(6, language) }
        return Proto().string(1, id).message(210, body.message(7, .register(Proto().string(1, text), count: 1)))
    }
    private static func moments(_ drawn: [(id: String, after: Double)]) -> Proto {
        drawn.reduce(Proto()) { list, stroke in
            let moment = stroke.after == 0 ? Proto() : Proto().integer(1, flicks(stroke.after))
            return list.message(1, Proto().string(1, stroke.id).message(2, moment.string(2, UUID().uuidString)))
        }
    }
    private static func flicks(_ seconds: Double) -> UInt64 { UInt64(seconds * 705_600_000) }
    /// What starts as an `.m4a` does, and is no sound.
    static func audio(_ mark: UInt8) -> Data { Data([0, 0, 0, 24]) + Data("ftypM4A ".utf8) + Data([mark]) }

    /// An entry of an outline somebody made, on `page`.
    static func outlined(_ page: UUID, _ entry: String = UUID().uuidString, title: String) -> Proto {
        Proto().string(1, page.uuidString).message(65, Proto().string(1, page.uuidString).string(2, entry).message(5, .register(Proto().string(1, title), count: 1)))
    }
    static func recordingDeleted(_ id: String) -> Proto { Proto().string(1, id).message(163, Proto().string(1, id)) }

    static func paper(_ id: String, attachment: String? = nil, size: (Double, Double)) -> Proto {
        var body = Proto().string(2, id)
        if let attachment { body = body.string(4, attachment).integer(5, 1) }
        return Proto().string(1, id).message(2, body.message(8, .pair(size.0, size.1)))
    }

    /// A line drawn by a nib `radius` long either way and `flatness` as thick,
    /// turned `angle`: the radius at the start, then at each curve's end. A
    /// round nib has no flatness. `isTape` makes it a strip of tape.
    static func changing(
        from start: (Double, Double), _ curves: [(control: (Double, Double), end: (Double, Double))], radii: [Double],
        flatness: Double? = nil, angle: Double = 0, color: Proto = .color(0, 0, 0), isTape: Bool = false, depth: UInt64
    ) -> Element {
        let isFlat = flatness != nil
        let steps: [UInt16] = [isFlat ? 4 : 0] + curves.map { _ in isFlat ? 5 : 1 }
        let begin = [start.0, start.1, radii[0]] + (isFlat ? [angle] : [])
        var rest: [Double] = []
        for (curve, radius) in Swift.zip(curves, radii.dropFirst()) {
            rest += [curve.control.0, curve.control.1, radius, curve.end.0, curve.end.1, radius]
            if let flatness { rest += [angle, angle, flatness] }
        }
        // The outline that follows is the reader's to leave alone.
        let packed = tpl("vA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)", [number(UInt16(2)), array(steps), array(begin), array(rest), number(UInt32(0))])
        var body = Proto().bytes(2, lz4(packed)).integer(3, 1).message(4, color).message(7, z(depth))
        if isTape { body = body.message(20, Proto().message(1, Proto())) }
        return Element(kind: 7, body: body)
    }

    /// Two lines in one stroke: the first `width` wide, the second drawn by a
    /// round nib with those radii.
    static func mixed(
        width: Double, _ even: (start: (Double, Double), control: (Double, Double), end: (Double, Double)),
        radii: (Double, Double), _ changing: (start: (Double, Double), control: (Double, Double), end: (Double, Double)), depth: UInt64
    ) -> Element {
        let begin = [even.start.0, even.start.1, changing.start.0, changing.start.1, radii.0]
        let rest = [even.control.0, even.control.1, even.end.0, even.end.1]
            + [changing.control.0, changing.control.1, changing.end.0, changing.end.1, (radii.0 + radii.1) / 2, radii.1]
        let packed = tpl("vuA(v)A(u)A(u)A(v)A(v)A(u)A(u)A(u)A(u)A(v)", [
            number(UInt16(2)), float(width), array([0, 1, 2, 3] as [UInt16]), array(begin), array(rest), number(UInt32(0)),
        ])
        return Element(kind: 7, body: Proto().bytes(2, lz4(packed)).integer(3, 1).message(4, .color(0, 0, 0)).message(7, z(depth)))
    }

    static func pencil(from start: (Double, Double), to end: (Double, Double), width: Double, depth: UInt64) -> Element {
        let lean = [1.2, 0.9, 0.4]
        let curve = [-3e30, (start.0 + end.0) / 2, (start.1 + end.1) / 2] + lean + [end.0, end.1] + lean
        let one = number(UInt32(1)), none = number(UInt32(0)), steps: [UInt16] = [0, 1]
        let packed = tpl("vuA(v)A(S(uuuuu))A(S(uuuuuuuuuuu))A(S(uu))A(v)A(S(uu))A(S(uuuu))A(u)", [
            number(UInt16(1)), float(width), array(steps), one, floats([start.0, start.1] + lean), one, floats(curve), none, none, none, none, none,
        ])
        return Element(kind: 7, body: Proto().bytes(2, lz4(packed)).integer(3, 5).message(4, .color(0, 0, 0)).message(7, z(depth)))
    }

    /// `angle` turns the picture about the middle of its frame.
    static func image(_ attachment: String, x: Double, y: Double, width: Double, height: Double, angle: Double = 0, depth: UInt64) -> Element {
        let covers = (abs(width * cos(angle)) + abs(height * sin(angle)), abs(width * sin(angle)) + abs(height * cos(angle)))
        let middle = (x + width / 2, y + height / 2)
        let frame = Proto().message(1, .pair(middle.0 - covers.0 / 2, middle.1 - covers.1 / 2)).message(2, .pair(covers.0, covers.1))
        var own = Proto().message(1, .pair(middle.0, middle.1)).message(2, .pair(width, height))
        if angle != 0 { own = own.float(3, angle) }
        return Element(kind: 1, body: Proto().message(2, frame).message(3, own).string(4, attachment).message(5, z(depth)))
    }

    /// Text typed on the page, in a box that grows with it up to `widest`.
    static func textBox(x: Double, y: Double, text runs: [Proto], size: (Double, Double), widest: Double = 600, depth: UInt64) -> Element {
        let clear = Proto().message(1, Proto().message(1, .color(1, 1, 1, 0)))
        let text = Proto().message(1, Proto().bytes(2, lz4(runs.reduce(Proto()) { $0.message(1, $1) }.data)))
            .message(2, .pair(size.0, size.1)).message(10, .color(10, 10, 10, 10))
        let body = Proto().message(7, z(depth)).integer(9, 1).message(20, Proto().message(1, .pair(x, y)).float(3, 1))
            .message(21, Proto().message(3, Proto().float(1, 32).float(2, widest).float(3, 32).float(4, .infinity)))
            .message(22, Proto().message(1, Proto())).message(30, clear).message(32, text)
        return Element(kind: 21, body: body)
    }

    /// A run of a text box, in the style its fields give.
    static func run(_ string: String, font: String? = nil, size: Double? = nil, isBold: Bool = false, isItalic: Bool = false, highlight: Proto? = nil, link: String? = nil) -> Proto {
        func signed(_ value: Int64) -> UInt64 { UInt64(bitPattern: value) }
        var style = Proto().message(3, .color(0, 0, 0)).float(40, size ?? -404).integer(60, signed(isBold ? -30 : -404))
        if let font { style = style.string(30, font) }
        if isItalic { style = style.integer(50, 1) }
        if let link { style = style.string(4, link) }
        if let highlight { style = style.message(5, highlight) }
        return Proto().string(1, string).message(2, style)
    }

    enum End {
        case free(Double, Double)
        /// On a shape's border, `angle` counterclockwise from its right.
        case on(String, angle: Double)

        fileprivate var proto: Proto {
            switch self {
            case .free(let x, let y): Proto().message(1, .pair(x, y))
            case .on(let shape, let angle):
                Proto().message(2, angle == 0 ? Proto().message(1, Proto().string(1, shape)) : Proto().message(1, Proto().string(1, shape)).float(2, angle))
            }
        }
    }

    /// An arrow with square turns, through `bends`.
    static func elbow(from start: End, to end: End, bends: [(Double, Double)] = [], goesDownFirst: Bool = false, depth: UInt64) -> Element {
        var route = Proto().message(1, start.proto)
        for bend in bends { route = route.message(2, .pair(bend.0, bend.1)) }
        route = route.message(3, end.proto)
        if goesDownFirst { route = route.integer(4, 1) }
        return connector(21, route, depth: depth)
    }

    /// A smooth arrow through `points`.
    static func curve(from start: End, through points: [(Double, Double)], to end: End, depth: UInt64) -> Element {
        let route = points.reduce(Proto().message(1, start.proto)) { $0.message(2, .pair($1.0, $1.1)) }.message(3, end.proto)
        return connector(20, route, depth: depth)
    }

    private static func connector(_ form: UInt64, _ route: Proto, depth: UInt64) -> Element {
        Element(kind: 22, body: Proto().message(7, z(depth)).message(form, route).integer(31, 1)
            .message(32, Proto().float(1, 3).message(3, Proto().message(1, .color(0, 0, 0)))))
    }

    /// A box with a border and `text` in it.
    static func box(id: String = UUID().uuidString, x: Double, y: Double, width: Double, height: Double, text: String, depth: UInt64) -> Element {
        let body = Proto().message(7, z(depth)).message(20, Proto().message(1, .pair(x, y)).float(3, 1))
            .message(21, Proto().message(2, .pair(width, height)))
            .message(22, Proto().message(1, Proto().float(1, 10)))
            .message(31, Proto().float(1, 3).message(3, Proto().message(1, .color(1, 0, 0))))
            .message(32, self.text(text))
        return Element(id: id, kind: 21, body: body)
    }

    static func stickyNote(id: String = UUID().uuidString, x: Double, y: Double, side: Double, text: String, depth: UInt64, isDeleted: Bool = false) -> Element {
        let body = Proto().message(7, z(depth)).message(20, Proto().message(1, .pair(x, y)).float(3, 1))
            .message(21, Proto().message(2, .pair(side, side))).message(30, .color(1, 0.9, 0.4)).message(31, self.text(text))
        return Element(id: id, isDeleted: isDeleted, kind: 20, body: body)
    }

    private static func text(_ string: String) -> Proto {
        let run = Proto().string(1, string).message(2, Proto().message(3, .color(0, 0, 1)).float(40, 22))
        return Proto().message(1, Proto().bytes(2, lz4(Proto().message(1, run).data)))
    }

    private static func z(_ depth: UInt64) -> Proto { Proto().message(1, Proto().integer(1, depth)) }

    private static func number<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    private static func float(_ value: Double) -> Data { number(Float(value).bitPattern) }
    private static func floats(_ values: [Double]) -> Data { values.reduce(Data()) { $0 + float($1) } }
    private static func array(_ values: [UInt16]) -> Data { values.reduce(number(UInt32(values.count))) { $0 + number($1) } }
    private static func array(_ values: [Double]) -> Data { number(UInt32(values.count)) + floats(values) }

    /// A stroke's points: what `layout` says follows it, then that.
    private static func tpl(_ layout: String, _ parts: [Data]) -> Data {
        let text = Data("\(layout)\0".utf8), body = parts.reduce(Data(), +)
        return Data("tpl\0".utf8) + number(UInt32(8 + text.count + body.count)) + text + body
    }

    private static func tpl(
        width: Double, start: (Double, Double)?, curves: [(control: (Double, Double), end: (Double, Double))], isOlder: Bool = false, dashes: [Double] = []
    ) -> Data {
        let steps: [UInt16] = (start == nil ? [] : [0]) + curves.map { _ in 1 }
        let begin = start.map { [$0.0, $0.1] } ?? []
        let rest: [Double] = curves.flatMap { [$0.control.0, $0.control.1, $0.end.0, $0.end.1] }
        var parts = [number(UInt16(1)), float(width), array(steps), number(UInt32(begin.count / 2)), floats(begin), number(UInt32(curves.count)), floats(rest)]
        // Older files have no dashes after it. Each is in eight bytes.
        if !isOlder { parts += [number(UInt16(1)), number(UInt32(dashes.count))] + dashes.map { float($0) + Data(count: 4) } }
        return tpl("vuA(v)A(S(uu))A(S(uuuu))" + (isOlder ? "" : "vA(f)"), parts)
    }

    // MARK: The file

    var data: Data {
        let notebook = UUID().uuidString
        var events = [Proto().string(1, notebook).message(30, Proto().message(2, .register(Proto().string(1, name), count: 1)))]
        for (name, count) in renamed {
            events.append(Proto().string(1, notebook).message(31, Proto().message(2, .register(Proto().string(1, name), count: count))))
        }
        var contents: [Proto] = [], files: [(String, Data)] = []
        for page in pages {
            let paper = UUID().uuidString
            if let size = page.size {
                var body = Proto().string(2, paper)
                if let source = page.paper { body = body.string(4, source).integer(5, page.paperPage) }
                events.append(Proto().string(1, paper).message(2, body.message(8, .pair(size.width, size.height))))
            }
            var added = Proto().string(2, page.id.uuidString).message(4, .register(Proto().string(1, page.order), count: 1))
            if let named = page.size == nil ? page.ground : paper { added = added.message(3, Proto().string(1, named)) }
            if page.size == nil { added = added.integer(16, 1) }
            if let color = page.color {
                let look = Proto().message(2, Proto().message(1, .color(0.9, 0.9, 0.9)).message(2, color))
                added = added.message(17, .register(Proto().message(1, look), count: 1))
            }
            events.append(Proto().string(1, page.id.uuidString).message(54, added))
            if page.isDeleted {
                events.append(Proto().string(1, page.id.uuidString).message(56, Proto().message(3, .register(Proto().integer(1, 1), count: 2))))
            }
            guard !page.elements.isEmpty else { continue }
            let id = Self.contentID(of: page.id)
            contents.append(Proto().string(1, id).string(2, "notes/\(id)"))
            let records = page.elements.flatMap { element in
                [element.isDeleted ? Proto().string(1, element.id).integer(3, 1) : Proto().string(1, element.id), Proto().message(element.kind, element.body)]
            }
            files.append(("notes/\(id)", Self.stream(records)))
        }
        events += moved.map { move in
            Proto().string(1, move.page.uuidString).message(55, Proto().string(2, move.page.uuidString)
                .message(3, .register(Proto().string(1, move.order), count: move.count)))
        }
        let paths = attachments.keys.sorted().map { Proto().string(1, $0).string(2, "attachments/\($0)") }
            + sharing.keys.sorted().map { Proto().string(1, $0).string(2, "attachments/\(sharing[$0]!)") }
        files += attachments.sorted { $0.key < $1.key }.map { ("attachments/\($0.key)", $0.value) }
        files.append(("index.notes.pb", Self.stream(contents)))
        files.append(("index.attachments.pb", Self.stream(paths)))
        files.append(("index.events.pb", Self.stream(events + extraEvents)))
        return Self.zip(files)
    }

    /// The page's identity plus one, as a number.
    private static func contentID(of page: UUID) -> String {
        var bytes = withUnsafeBytes(of: page.uuid) { Array($0) }
        var index = 15
        while true {
            bytes[index] &+= 1
            if bytes[index] != 0 || index == 0 { break }
            index -= 1
        }
        return NSUUID(uuidBytes: bytes).uuidString
    }

    private static func stream(_ messages: [Proto]) -> Data {
        messages.reduce(Data()) { $0 + Proto.varint(UInt64($1.data.count)) + $1.data }
    }

    private static func lz4(_ data: Data) -> Data { pack(data, COMPRESSION_LZ4) }

    private static func pack(_ data: Data, _ algorithm: compression_algorithm) -> Data {
        var packed = Data(count: data.count * 2 + 256)
        let written = packed.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { source in
                compression_encode_buffer(
                    out.bindMemory(to: UInt8.self).baseAddress!, out.count,
                    source.bindMemory(to: UInt8.self).baseAddress!, source.count, nil, algorithm
                )
            }
        }
        return packed.prefix(written)
    }

    static func zip(_ files: [(name: String, data: Data)]) -> Data {
        func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var zip = Data(), directory = Data()
        for file in files {
            let name = Data(file.name.utf8)
            let packed = file.data.isEmpty ? Data() : pack(file.data, COMPRESSION_ZLIB)
            // Method, time, date, checksum (which the reader leaves alone),
            // both sizes, and how long the name is.
            let shared = bytes(UInt16(file.data.isEmpty ? 0 : 8)) + bytes(UInt32(0)) + bytes(UInt32(0))
                + bytes(UInt32(packed.count)) + bytes(UInt32(file.data.count)) + bytes(UInt16(name.count)) + bytes(UInt16(0))
            directory += bytes(UInt32(0x0201_4B50)) + bytes(UInt32(20)) + bytes(UInt16(0)) + shared
                + bytes(UInt16(0)) + bytes(UInt64(0)) + bytes(UInt32(zip.count)) + name
            zip += bytes(UInt32(0x0403_4B50)) + bytes(UInt16(20)) + bytes(UInt16(0)) + shared + name + packed
        }
        let end = bytes(UInt32(0x0605_4B50)) + bytes(UInt32(0)) + bytes(UInt16(files.count)) + bytes(UInt16(files.count))
            + bytes(UInt32(directory.count)) + bytes(UInt32(zip.count)) + bytes(UInt16(0))
        return zip + directory + end
    }
}

/// A file in memory, for an export to write.
final class MemoryFile: Sendable {
    private let bytes = Mutex(Data())
    var data: Data { bytes.withLock { $0 } }

    var sink: ByteSink {
        ByteSink(
            append: { data in self.bytes.withLock { $0.append(data) } },
            overwrite: { offset, data in self.bytes.withLock { $0.replaceSubrange(offset..<(offset + data.count), with: data) } },
            truncate: { length in self.bytes.withLock { $0.removeSubrange(length...) } }
        )
    }
}
