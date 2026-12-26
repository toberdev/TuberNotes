import CoreGraphics
import Foundation
import TNModel

/// A GoodNotes notebook as its `.goodnotes` file holds it, in page points
/// with the origin at the top left and y down, as a page of ours has them.
///
/// GoodNotes publishes no description of the format. `Docs/GoodNotes.md` is
/// ours, worked out from exported notebooks and checked against GoodNotes'
/// own PDFs of them, and says what each number read here is.
package struct GoodNotesFile: Sendable {
    package let name: String
    /// In the notebook's order.
    package let pages: [Page]
    /// What was recorded in it, the oldest first.
    package let recordings: [Recording]
    /// How many more were, whose audio isn't in the file or that don't say
    /// when they began.
    package let lostRecordings: Int
    /// Every page of it is a whiteboard's. No file seen mixes the two.
    package var isWhiteboard: Bool { pages.allSatisfy { $0.size == nil } }
    private let archive: GoodNotesArchive
    private let attachments: [String: String]
    /// When each thing drawn while recording was, by its identity, in
    /// milliseconds since 1970.
    private let times: [String: Int64]

    package struct Recording: Sendable, Equatable {
        /// The attachment its audio is.
        package let audio: String
        package let stretch: RecordingStretch
        /// Nil for one nobody named.
        package let name: String?
        /// Nil when nothing was read in it.
        package let transcript: Transcript?
    }

    package struct Page: Sendable {
        /// Nil for a whiteboard, which has no edges.
        package let size: CGSize?
        package let paper: PaperSource?
        /// How many quarters it is turned, clockwise.
        package let quarterTurns: Int
        package let isBookmarked: Bool
        /// Nil for a page.
        package let board: Board?
        /// Something was changed about it in a way this reader has not met, so
        /// its place or its paper may not be what GoodNotes shows.
        package let hasUnreadChange: Bool
        /// How many entries of an outline somebody made are on it.
        package let outlined: Int
        /// Where in the file what is on the page is; nil for an empty page.
        fileprivate let content: String?
    }

    /// What a whiteboard's board is like behind what is on it.
    package struct Board: Sendable, Equatable {
        /// What it is marked with; nil for one this reader does not know.
        package let ground: Ground?
        /// Its color; nil where the file gives none.
        package let color: Color?
        /// What its person called it, and nil for the name GoodNotes gave it.
        package let name: String?

        /// By the paper a board names, which is in no file. The dotted one's
        /// is GoodNotes' own; what it calls the others isn't known, so those
        /// two are ours, for a file this app wrote.
        package enum Ground: String, Sendable, CaseIterable {
            case dotted = "7E6CA4A6-7B89-57B5-84BF-FC9C3B4B7132"
            case grid = "F04B8159-8A9A-442B-B180-77E277E4A18D"
            case blank = "CA6AA5A9-D451-49F2-B908-DDADED7659DF"
        }

        /// How far apart its marks are, down and across, counted from the
        /// corner its points are.
        package static let spacing = points(25)
    }

    /// What is on a page.
    package struct Content: Sendable {
        /// Bottom to top.
        package var items: [Item] = []
        /// How many things on the page could not be read.
        package var unread = 0
    }

    /// The page of a PDF, or the picture, a page is written on.
    package struct PaperSource: Sendable, Equatable {
        package let attachment: String
        package let pageIndex: Int
    }

    package enum Item: Sendable {
        case stroke(Stroke)
        case tape(Tape)
        case image(Image)
        case shape(Shape)
        case stickyNote(StickyNote)
    }

    /// A line through quadratic curves: GoodNotes keeps what it drew, not
    /// what the Pencil reported.
    package struct Stroke: Sendable {
        package let start: CGPoint
        package let curves: [Curve]
        /// Where the width changes, the most of it.
        package let width: Double
        /// Where the width changes, what it is at the start and at the end of
        /// each curve; nil for a line of one width.
        package let widths: [Double]?
        package let color: Color
        package let tool: Tool
        /// Drawn and held until it was straight: `curves` has its corners.
        package let isRuled: Bool
        /// GoodNotes draws it in dashes or dots.
        package let isDashed: Bool
        /// When it was drawn, in milliseconds since 1970: known only for one
        /// drawn while recording.
        package var written: Int64? = nil

        /// The fountain, ball and brush pens are told apart by the widths
        /// they draw and by nothing else.
        package enum Tool: Sendable { case pen, highlighter, pencil }

        package struct Curve: Sendable {
            package let control: CGPoint
            package let end: CGPoint
        }
    }

    /// A strip over what it hides, drawn by a flat nib held at one angle.
    package struct Tape: Sendable {
        package let start: CGPoint
        package let curves: [Stroke.Curve]
        /// The nib's thickness and its length.
        package let nib: CGSize
        /// How far the nib is turned from upright, in radians, clockwise.
        package let angle: Double
        package let color: Color
    }

    package struct Image: Sendable {
        package let attachment: String
        /// Before it is turned.
        package let frame: CGRect
        /// How far it is turned about its middle, in radians, clockwise.
        package let angle: Double
    }

    package struct Shape: Sendable {
        package let frame: CGRect
        package let outline: Outline
        /// Nil for a shape with nothing but its border.
        package let fill: Color?
        /// Nil for a shape with no border.
        package let border: (width: Double, color: Color)?
        package let text: Text
        /// For a text box, whose text starts at its top; nil for a shape,
        /// whose text is centred down it.
        package let textBox: TextBox?

        package enum Outline: Sendable {
            case roundedRectangle(radius: Double)
            case ellipse
            case polygon([CGPoint])
        }

        package struct TextBox: Sendable {
            /// The room round the text.
            package let inset: Double
            /// How wide the box may grow with its text; nil for one as wide
            /// as it was made.
            package let widest: Double?
        }
    }

    package struct StickyNote: Sendable {
        package let frame: CGRect
        package let color: Color
        package let text: Text
        /// What is written on it, bottom to top, where it is on the page.
        package let written: [Item]
    }

    package struct Text: Sendable, Equatable {
        package let runs: [Run]
        package let isCentered: Bool
        /// The words of an older text box, in place of `runs`, and how many
        /// points one of its is.
        package var rich: (rtf: Data, scale: Double)?

        package static func == (a: Text, b: Text) -> Bool {
            a.runs == b.runs && a.isCentered == b.isCentered && a.rich?.rtf == b.rich?.rtf && a.rich?.scale == b.rich?.scale
        }

        package struct Run: Sendable, Equatable {
            package let string: String
            /// The family's name; nil where the file gives none.
            package let font: String?
            package let size: Double
            package let color: Color
            package let isBold: Bool
            package let isItalic: Bool
            /// The color behind the text.
            package let highlight: Color?
            /// The address it opens, as it was typed.
            package let link: String?
        }

        package var isEmpty: Bool { rich == nil && runs.allSatisfy(\.string.isEmpty) }
    }

    /// Each 0 to 1.
    package struct Color: Sendable, Equatable {
        package let red: Double
        package let green: Double
        package let blue: Double
        package let alpha: Double
    }

    /// GoodNotes measures in 1/132 inch, a page point is 1/72. Exact where
    /// the answer is a whole number, so a Letter page is Letter to the bit.
    static func points(_ units: Double) -> Double { units * 6 / 11 }

    /// What is on `page`, read now: a long notebook's writing is never all in
    /// memory. Every page was read once when the file was opened, so a
    /// damaged one has refused the file already.
    package func content(of page: Page) throws(GoodNotesFault) -> Content {
        guard let path = page.content else { return Content() }
        return try Self.content(path, in: archive, times: times)
    }

    /// Which file in the archive `attachment` is. A long PDF has an identity
    /// for each hundred pages, and one file.
    package func file(of attachment: String) -> String? { attachments[attachment] }

    package func attachment(_ id: String) throws(GoodNotesFault) -> Data {
        guard let path = attachments[id] else { throw .damaged("attachment \(id)") }
        return try archive.read(path)
    }

    /// A recording's audio, which is an `.m4a` as it is.
    package func audio(of recording: Recording) throws(GoodNotesFault) -> Data {
        let data = try attachment(recording.audio)
        guard data.dropFirst(4).starts(with: Data("ftyp".utf8)) else { throw .damaged("attachment \(recording.audio)") }
        return data
    }
}

extension GoodNotesFile.Item {
    /// When it was drawn, for a stroke that says so.
    package var written: Int64? {
        if case .stroke(let stroke) = self { return stroke.written }
        return nil
    }

    /// This, when it is a stroke, as one drawn at `time`.
    fileprivate func written(at time: Int64?) -> GoodNotesFile.Item {
        guard let time, case .stroke(var stroke) = self else { return self }
        stroke.written = time
        return .stroke(stroke)
    }

    /// This, on a page whose corner is at `origin` of this one and which is
    /// `scale` times as big.
    package func moved(from origin: CGPoint, scaledBy scale: Double) -> GoodNotesFile.Item {
        func place(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - origin.x) * scale, y: (point.y - origin.y) * scale) }
        func place(_ rect: CGRect) -> CGRect {
            CGRect(origin: place(rect.origin), size: CGSize(width: rect.width * scale, height: rect.height * scale))
        }
        func place(_ text: GoodNotesFile.Text) -> GoodNotesFile.Text {
            GoodNotesFile.Text(runs: text.runs.map {
                .init(string: $0.string, font: $0.font, size: $0.size * scale, color: $0.color, isBold: $0.isBold, isItalic: $0.isItalic, highlight: $0.highlight, link: $0.link)
            }, isCentered: text.isCentered, rich: text.rich.map { ($0.rtf, $0.scale * scale) })
        }
        func place(_ curves: [GoodNotesFile.Stroke.Curve]) -> [GoodNotesFile.Stroke.Curve] {
            curves.map { .init(control: place($0.control), end: place($0.end)) }
        }
        switch self {
        case .stroke(let stroke):
            return .stroke(GoodNotesFile.Stroke(
                start: place(stroke.start), curves: place(stroke.curves), width: stroke.width * scale, widths: stroke.widths?.map { $0 * scale },
                color: stroke.color, tool: stroke.tool, isRuled: stroke.isRuled, isDashed: stroke.isDashed, written: stroke.written
            ))
        case .tape(let tape):
            return .tape(GoodNotesFile.Tape(
                start: place(tape.start), curves: place(tape.curves),
                nib: CGSize(width: tape.nib.width * scale, height: tape.nib.height * scale), angle: tape.angle, color: tape.color
            ))
        case .image(let image):
            return .image(GoodNotesFile.Image(attachment: image.attachment, frame: place(image.frame), angle: image.angle))
        case .shape(let shape):
            let outline: GoodNotesFile.Shape.Outline = switch shape.outline {
            case .roundedRectangle(let radius): .roundedRectangle(radius: radius * scale)
            case .ellipse: .ellipse
            case .polygon(let points): .polygon(points.map { place($0) })
            }
            return .shape(GoodNotesFile.Shape(
                frame: place(shape.frame), outline: outline, fill: shape.fill,
                border: shape.border.map { ($0.width * scale, $0.color) }, text: place(shape.text),
                textBox: shape.textBox.map { .init(inset: $0.inset * scale, widest: $0.widest.map { $0 * scale }) }
            ))
        case .stickyNote(let note):
            return .stickyNote(GoodNotesFile.StickyNote(
                frame: place(note.frame), color: note.color, text: place(note.text), written: note.written.map { $0.moved(from: origin, scaledBy: scale) }
            ))
        }
    }
}

// MARK: - The notebook

extension GoodNotesFile {
    package init(_ data: Data) throws(GoodNotesFault) {
        let archive = try GoodNotesArchive(data)
        guard archive.has("index.events.pb"), archive.has("index.notes.pb") else { throw .notGoodNotes }
        let events = try Self.stream("index.events.pb", in: archive)
        let contents = try Self.paths("index.notes.pb", in: archive)
        attachments = try Self.paths("index.attachments.pb", in: archive)
        self.archive = archive

        var name = Latest<String>()
        var papers: [String: ProtoMessage] = [:]
        var added: [(id: String, event: ProtoMessage)] = []
        // Text that sorts in the pages' order, so that a page can go between
        // two others without either changing.
        var orders: [String: Latest<String>] = [:]
        var deleted: [String: Latest<Bool>] = [:]
        // The paper a page is on, how it is turned, and whether it is marked.
        var wanted: [String: Latest<String>] = [:], turns: [String: Latest<UInt64>] = [:], bookmarked: [String: Latest<Bool>] = [:]
        var names: [String: Latest<String>] = [:], colors: [String: Latest<Color>] = [:]
        var recorded: [String: ProtoMessage] = [:], unheard: Set<String> = []
        var heard: [String: [(line: TranscriptLine, language: String?)]] = [:]
        // How far into which recording each thing was drawn.
        var moments: [(recording: String, thing: String, after: UInt64)] = []
        var outlined: [String: Set<String>] = [:]
        var unknown: Set<String> = []
        for event in events {
            guard let subject = event.string(1), let kind = event.fields.first(where: { $0.number > 1 })?.number,
                  let body = event.message(kind)
            else { throw .damaged("index.events.pb") }
            switch EventKind(rawValue: kind) {
            case .notebookCreated, .notebookRenamed:
                if let title = body.message(2) { name.take(title.string(1), title) }
            case .paper: papers[subject] = body
            case .pageAdded:
                added.append((subject, body))
                if let order = body.message(4) { orders[subject, default: Latest()].take(order.string(1), order) }
                if let paper = body.message(3) { wanted[subject, default: Latest()].take(paper.string(1), paper) }
                if let look = body.message(17) { colors[subject, default: Latest()].take(look.message(1)?.message(2)?.message(2).flatMap(Self.color), look) }
            case .pageMoved:
                if let order = body.message(3) { orders[subject, default: Latest()].take(order.string(1), order) }
            case .pageDeleted:
                if let flag = body.message(3) { deleted[subject, default: Latest()].take(flag.integer(1) == 1, flag) }
            case .pagePaper:
                if let paper = body.message(3) { wanted[subject, default: Latest()].take(paper.string(1), paper) }
            case .pageTurned:
                if let turn = body.message(3) { turns[subject, default: Latest()].take(turn.integer(1) ?? 0, turn) }
            case .pageBookmarked:
                if let flag = body.message(3) { bookmarked[subject, default: Latest()].take(flag.integer(1) == 1, flag) }
            case .boardNamed:
                if let title = body.message(3) { names[subject, default: Latest()].take(title.string(1), title) }
            case .outlined: outlined[subject, default: []].insert(body.string(2) ?? "")
            case .boardColored:
                if let look = body.message(3) { colors[subject, default: Latest()].take(look.message(1)?.message(2)?.message(1)?.message(2).flatMap(Self.color), look) }
            case .recorded, .drawnRecording:
                if kind == 160 { recorded[subject] = body }
                for thing in body.message(kind == 160 ? 5 : 3)?.messages(1) ?? [] {
                    if let id = thing.string(1), let moment = thing.message(2) { moments.append((subject, id, moment.integer(1) ?? 0)) }
                }
            case .recordingDeleted: unheard.insert(subject)
            case .heard:
                if let recording = body.string(3), let line = Self.line(body) { heard[recording, default: []].append((line, body.string(6))) }
            case .known: break
            case nil: unknown.insert(subject)
            }
        }

        let live = added.filter { deleted[$0.id]?.value != true }
        guard !live.isEmpty else { throw .empty }
        let ordered = live.sorted { (orders[$0.id]?.value ?? "").utf8.lexicographicallyPrecedes((orders[$1.id]?.value ?? "").utf8) }
        var pages: [Page] = []
        for (id, event) in ordered {
            let content = Self.contentID(of: id).flatMap { contents[$0] }
            if let content { _ = try Self.content(content, in: archive) }
            let paper = wanted[id]?.value.flatMap { papers[$0] }
            // A whiteboard names a paper that isn't in the file.
            let isBoard = event.integer(16) == 1, size = isBoard ? nil : paper?.message(8).flatMap(Self.size)
            guard isBoard || size != nil else { throw .damaged("page \(pages.count + 1)") }
            // One that names no paper is on GoodNotes' own choice.
            let ground = wanted[id]?.value.map { Board.Ground(rawValue: $0.uppercased()) } ?? .dotted
            let board = Board(ground: ground, color: colors[id]?.value, name: names[id]?.value.flatMap(Self.given))
            pages.append(Page(
                size: size, paper: isBoard ? nil : paper.flatMap(Self.paperSource), quarterTurns: Int((turns[id]?.value ?? 0) % 4),
                isBookmarked: bookmarked[id]?.value == true, board: isBoard ? board : nil, hasUnreadChange: unknown.contains(id),
                outlined: outlined[id]?.count ?? 0, content: content
            ))
        }
        self.name = name.value ?? ""
        self.pages = pages
        let kept = recorded.filter { !unheard.contains($0.key) }, files = Set(attachments.keys)
        recordings = kept.compactMap { id, body in
            guard let audio = body.string(2), files.contains(audio), let stretch = Self.stretch(body) else { return nil }
            let lines = (heard[id] ?? []).sorted { ($0.line.start, $0.line.end) < ($1.line.start, $1.line.end) }
            // Of all it was heard in. A tag for none is `und`.
            let language = lines.lazy.compactMap(\.language).first { !$0.isEmpty }.map { Locale(identifier: $0).identifier(.bcp47) }
            return Recording(
                audio: audio, stretch: stretch, name: body.message(6)?.string(1).flatMap { $0.isEmpty ? nil : $0 },
                transcript: lines.isEmpty ? nil : Transcript(language: language ?? "und", lines: lines.map(\.line))
            )
        }.sorted { ($0.stretch.start, $0.audio) < ($1.stretch.start, $1.audio) }
        lostRecordings = kept.count - recordings.count
        // One that was deleted was still being made when these were drawn.
        let began = recorded.compactMapValues { Self.stretch($0)?.start }
        times = Dictionary(moments.compactMap { moment in
            began[moment.recording].map { (moment.thing, $0 + Int64(moment.after / Self.flicks)) }
        }, uniquingKeysWith: min)
    }

    /// How many of what GoodNotes counts a recording in there are in a
    /// millisecond.
    private static let flicks: UInt64 = 705_600

    /// When a recording began and how long it is.
    private static func stretch(_ body: ProtoMessage) -> RecordingStretch? {
        guard let began = body.double(10), began >= 1, began < 1e14, let length = body.integer(4), length >= flicks else { return nil }
        return RecordingStretch(start: Int64(began.rounded()), length: Int(length / flicks))
    }

    /// Something heard in a recording; nil for a line of no words, or of no
    /// place in it.
    private static func line(_ body: ProtoMessage) -> TranscriptLine? {
        let text = body.message(7)?.string(1)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let start = body.double(4) ?? 0, end = body.double(5) ?? 0
        guard !text.isEmpty, (0..<1e9).contains(start), (0..<1e9).contains(end) else { return nil }
        let from = Int((start * 1000).rounded())
        return TranscriptLine(start: from, end: max(from, Int((end * 1000).rounded())), text: text)
    }

    /// A board's name, but for the one GoodNotes gives each, which says where
    /// it was when it was made and nothing more.
    private static func given(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name.wholeMatch(of: /Board \d+/) != nil ? nil : name
    }

    private enum EventKind {
        case notebookCreated, notebookRenamed, paper, pageAdded, pageMoved, pageDeleted, pagePaper, pageTurned, pageBookmarked
        case outlined, boardNamed, boardColored, recorded, recordingDeleted, heard
        /// More of what was drawn while recording.
        case drawnRecording
        /// Met, and nothing a page shows: attachments, covers, the last page
        /// looked at, handwriting search and its language, that a recording
        /// was read, and a PDF's outline, which is read from the PDF.
        case known

        init?(rawValue: UInt64) {
            switch rawValue {
            case 30: self = .notebookCreated
            case 31: self = .notebookRenamed
            case 2: self = .paper
            case 54: self = .pageAdded
            case 55: self = .pageMoved
            case 56: self = .pageDeleted
            case 3: self = .pagePaper
            case 63: self = .pageTurned
            case 57: self = .pageBookmarked
            case 64: self = .boardNamed
            case 65: self = .outlined
            case 292: self = .boardColored
            case 160: self = .recorded
            case 161: self = .drawnRecording
            case 163: self = .recordingDeleted
            case 210: self = .heard
            case 6, 10, 33, 34, 60, 62, 102...106, 213: self = .known
            default: return nil
            }
        }
    }

    /// A value more than one event may set: the one with the highest count
    /// holds, whatever order they are in.
    private struct Latest<Value> {
        private(set) var value: Value?
        private var count: UInt64 = 0

        mutating func take(_ value: Value?, _ register: ProtoMessage) {
            let count = register.message(2)?.integer(1) ?? 0
            guard let value, self.value == nil || count >= self.count else { return }
            self.value = value
            self.count = count
        }
    }

    private static func stream(_ name: String, in archive: GoodNotesArchive) throws(GoodNotesFault) -> [ProtoMessage] {
        guard let messages = ProtoMessage.stream(try archive.read(name)) else { throw .damaged(name) }
        return messages
    }

    /// An index of what is where in the zip: an identity and a path.
    private static func paths(_ name: String, in archive: GoodNotesArchive) throws(GoodNotesFault) -> [String: String] {
        guard archive.has(name) else { return [:] }
        var paths: [String: String] = [:]
        for entry in try stream(name, in: archive) {
            guard let id = entry.string(1), let path = entry.string(2) else { throw .damaged(name) }
            paths[id] = path
        }
        return paths
    }

    /// What is on a page is kept under the page's identity plus one.
    static func contentID(of page: String) -> String? {
        guard let id = UUID(uuidString: page) else { return nil }
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        for index in bytes.indices.reversed() {
            bytes[index] &+= 1
            if bytes[index] != 0 { break }
        }
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)).uuidString }
    }

    private static func paperSource(_ paper: ProtoMessage) -> PaperSource? {
        guard let attachment = paper.string(4), !attachment.isEmpty else { return nil }
        // Counted from 1.
        return PaperSource(attachment: attachment, pageIndex: Int(clamping: max(paper.integer(5) ?? 1, 1) - 1))
    }
}

// MARK: - A page

extension GoodNotesFile {
    /// Where a thing lies in its page's stack: a count, and for one put
    /// between two others a second count within it.
    private struct Depth: Comparable {
        let place: UInt64
        let within: UInt64
        let tie: UInt64

        init(_ message: ProtoMessage?) {
            let value = message?.message(1)
            place = value?.integer(1) ?? 0
            within = value?.integer(3) ?? 0
            tie = value?.integer(2) ?? 0
        }

        static func < (a: Depth, b: Depth) -> Bool { (a.place, a.within, a.tie) < (b.place, b.within, b.tie) }
    }

    private struct Placed {
        let id: String
        let parent: String?
        let depth: Depth
        let item: Item
    }

    /// The file is pairs: what an element is, then the element.
    private static func content(_ path: String, in archive: GoodNotesArchive, times: [String: Int64] = [:]) throws(GoodNotesFault) -> Content {
        let records = try stream(path, in: archive)
        guard records.count.isMultiple(of: 2) else { throw .damaged(path) }
        var placed: [Placed] = []
        var origins: [String: CGPoint] = [:]
        var shapes: [String: Shape] = [:]
        var strokes: [(id: String, body: ProtoMessage)] = [], connectors: [(id: String, body: ProtoMessage)] = []
        var unread = 0
        for index in stride(from: 0, to: records.count, by: 2) {
            let header = records[index]
            guard header.integer(3) != 1 else { continue }
            guard let id = header.string(1), let kind = records[index + 1].fields.first?.number, let body = records[index + 1].message(kind) else {
                unread += 1
                continue
            }
            let read: (item: Item, depth: UInt64)?
            switch kind {
            // After the rest: one may be written on a shape or a note, and
            // is placed from its corner, or go from a shape to another.
            case 7: strokes.append((id, body)); continue
            case 22: connectors.append((id, body)); continue
            case 1: read = image(body).map { (.image($0), 5) }
            case 20: read = stickyNote(body).map { (.stickyNote($0), 7) }
            case 21:
                // A text box nobody typed in has no size, and shows nothing.
                if frame(body) == nil, text(body.message(32)).isEmpty { continue }
                read = shape(body).map { (.shape($0), 7) }
            case 8: read = oldTextBox(body).map { (.shape($0), 5) }
            case 9: read = filling(body).map { (.shape($0), 3) }
            default: read = nil
            }
            guard let read else { unread += 1; continue }
            if case .shape(let shape) = read.item { (origins[id], shapes[id]) = (shape.frame.origin, shape) }
            if case .stickyNote(let note) = read.item { origins[id] = note.frame.origin }
            placed.append(Placed(id: id, parent: nil, depth: Depth(body.message(read.depth)), item: read.item))
        }
        for (id, body) in strokes {
            let parent = body.message(100)?.string(1)
            // One on a note that was deleted went with it.
            if let parent, origins[parent] == nil { continue }
            guard let lines = lines(of: body, from: parent.flatMap { origins[$0] } ?? .zero) else { unread += 1; continue }
            placed += lines.map { Placed(id: id, parent: parent, depth: Depth(body.message(7)), item: $0.written(at: times[id])) }
        }
        for (id, body) in connectors {
            guard let lines = connector(body, between: shapes) else { unread += 1; continue }
            placed += lines.map { Placed(id: id, parent: nil, depth: Depth(body.message(7)), item: .stroke($0).written(at: times[id])) }
        }
        // What is written on a note or a shape lies right on it.
        let children = Dictionary(grouping: placed.filter { $0.parent != nil }, by: { $0.parent ?? "" })
        let items = placed.filter { $0.parent == nil }.sorted { $0.depth < $1.depth }.flatMap { element -> [Item] in
            let written = (children[element.id] ?? []).sorted { $0.depth < $1.depth }.map(\.item)
            guard case .stickyNote(let note) = element.item else { return [element.item] + written }
            return [.stickyNote(StickyNote(frame: note.frame, color: note.color, text: note.text, written: written))]
        }
        return Content(items: items, unread: unread)
    }

    /// The lines of a stroke, or its tape, moved by `origin`: one for nearly
    /// all, two where part of one was rubbed out.
    private static func lines(of body: ProtoMessage, from origin: CGPoint) -> [Item]? {
        guard let packed = body.bytes(2), let bytes = Unpacking.lz4(packed), let ink = StrokePoints(bytes),
              let color = body.message(4).flatMap(color)
        else { return nil }
        let isRuled = ink.lines.isEmpty
        let lines = isRuled ? body.message(9).flatMap(heldShape).map { [$0] } : ink.lines
        guard let lines else { return nil }
        let isTape = body.message(20)?.has(1) == true
        let tool: Stroke.Tool = ink.isPencil ? .pencil : body.integer(5) == 1 ? .highlighter : .pen
        let moved = body.message(6).map { CGPoint(x: $0.float(1) ?? 0, y: $0.float(2) ?? 0) } ?? .zero
        func place(_ point: CGPoint) -> CGPoint {
            CGPoint(x: origin.x + points(point.x + moved.x), y: origin.y + points(point.y + moved.y))
        }
        var items: [Item] = []
        for line in lines {
            let curves = line.curves.map { Stroke.Curve(control: place($0.control), end: place($0.end)) }
            let widths = line.widths.map(points)
            let width = widths.max() ?? points(ink.width)
            guard width > 0 else { return nil }
            if isTape {
                // Its nib is one all along, and a round one where it says none.
                let nib = line.nibs.first, long = points(nib.map { 2 * $0.radius } ?? ink.width)
                items.append(.tape(Tape(
                    start: place(line.start), curves: curves, nib: CGSize(width: long * (nib?.flatness ?? 1), height: long),
                    angle: nib?.angle ?? 0, color: color
                )))
            } else {
                items.append(.stroke(Stroke(
                    start: place(line.start), curves: curves, width: width, widths: widths.isEmpty ? nil : widths,
                    color: color, tool: tool, isRuled: isRuled, isDashed: ink.isDashed
                )))
            }
        }
        return items
    }

    /// A shape that was drawn and held: straight lines by their corners, a
    /// curve by its three points, a rectangle, or an ellipse.
    private static func heldShape(_ message: ProtoMessage) -> StrokePoints.Line? {
        func raw(_ message: ProtoMessage?) -> CGPoint? {
            let x = message?.float(1) ?? 0, y = message?.float(2) ?? 0
            return x.isFinite && y.isFinite ? CGPoint(x: x, y: y) : nil
        }
        if let curve = message.message(2) {
            guard let start = raw(curve.message(1)), let control = raw(curve.message(2)), let end = raw(curve.message(3)) else { return nil }
            return StrokePoints.Line(start: start, curves: [(control, end)])
        }
        if let ellipse = message.message(4) {
            guard let centre = raw(ellipse.message(1)), let radii = raw(ellipse.message(2)), min(radii.x, radii.y) > 0,
                  let angle = Optional(ellipse.float(3) ?? 0), angle.isFinite
            else { return nil }
            return StrokePoints.Line(joining: Self.ellipse(at: centre, radii: CGSize(width: radii.x, height: radii.y), angle: angle))
        }
        if let box = message.message(3) {
            guard let corner = raw(box.message(1)), let size = raw(box.message(2)), min(size.x, size.y) >= 0 else { return nil }
            let far = CGPoint(x: corner.x + size.x, y: corner.y + size.y)
            return StrokePoints.Line(joining: [corner, CGPoint(x: far.x, y: corner.y), far, CGPoint(x: corner.x, y: far.y), corner])
        }
        guard let corners = message.message(1)?.messages(1)?.map(raw), !corners.contains(nil) else { return nil }
        return StrokePoints.Line(joining: corners.compactMap(\.self))
    }

    /// How many lines go round a circle so that they are the circle to a
    /// thirtieth of what `radius` is measured in.
    package static func sides(ofCircle radius: Double) -> Int {
        Int(min(max((.pi / acos(1 - 1 / 30 / max(radius, 1))).rounded(.up), 12), 360))
    }

    /// Points round an ellipse, the last on the first.
    package static func ellipse(at centre: CGPoint, radii: CGSize, angle: Double = 0) -> [CGPoint] {
        let count = sides(ofCircle: max(radii.width, radii.height))
        return (0...count).map { step in
            let at = 2 * Double.pi * Double(step % count) / Double(count)
            let x = radii.width * cos(at), y = radii.height * sin(at)
            return CGPoint(x: centre.x + x * cos(angle) - y * sin(angle), y: centre.y + x * sin(angle) + y * cos(angle))
        }
    }

    private static func image(_ body: ProtoMessage) -> Image? {
        guard let attachment = body.string(4), let frame = body.message(2), let corner = frame.message(1).flatMap(point), let size = frame.message(2).flatMap(size)
        else { return nil }
        // The frame is what the picture covers. Turned, the picture itself is
        // smaller: its middle, its own size and the angle are beside it.
        guard let turned = body.message(3), let angle = turned.float(3), angle.isFinite, angle != 0,
              let middle = turned.message(1).flatMap(point), let own = turned.message(2).flatMap(self.size)
        else { return Image(attachment: attachment, frame: CGRect(origin: corner, size: size), angle: 0) }
        let origin = CGPoint(x: middle.x - own.width / 2, y: middle.y - own.height / 2)
        return Image(attachment: attachment, frame: CGRect(origin: origin, size: own), angle: angle)
    }

    private static func shape(_ body: ProtoMessage) -> Shape? {
        guard let frame = frame(body), let form = body.message(22) else { return nil }
        let outline: Shape.Outline
        if let rounded = form.message(1) {
            outline = .roundedRectangle(radius: points(rounded.float(1) ?? 0))
        } else if form.has(2) {
            outline = .ellipse
        } else if let corners = form.message(3)?.message(1)?.messages(1), corners.count > 2 {
            // Each from 0 to 1 across the frame.
            outline = .polygon(corners.map { corner in
                let at = corner.message(1)
                return CGPoint(x: frame.minX + (at?.float(1) ?? 0) * frame.width, y: frame.minY + (at?.float(2) ?? 0) * frame.height)
            })
        } else {
            return nil
        }
        var border: (width: Double, color: Color)?
        if let line = body.message(31), let width = line.float(1), width > 0,
           let color = line.message(3)?.message(1).flatMap(color), color.alpha > 0 {
            border = (points(width), color)
        }
        let fill = body.message(30)?.message(1)?.message(1).flatMap(color).flatMap { $0.alpha > 0 ? $0 : nil }
        var textBox: Shape.TextBox?
        if body.integer(9) == 1 {
            let inset = textInset(body)
            let widest = body.message(21)?.message(3)?.float(2).flatMap { $0.isFinite && $0 > 0 ? points($0) : nil }
            textBox = Shape.TextBox(inset: inset, widest: widest)
        }
        return Shape(frame: frame, outline: outline, fill: fill, border: border, text: text(body.message(32)), textBox: textBox)
    }

    /// What fills a shape that was drawn and held, an element of its own
    /// under the line round it.
    private static func filling(_ body: ProtoMessage) -> Shape? {
        guard let line = body.message(4).flatMap(heldShape), let fill = body.message(7).flatMap(color) else { return nil }
        let corners = ([line.start] + line.curves.map(\.end)).map { CGPoint(x: points($0.x), y: points($0.y)) }
        let path = CGMutablePath()
        path.addLines(between: corners)
        return Shape(frame: path.boundingBoxOfPath, outline: .polygon(corners), fill: fill, border: nil, text: Text(runs: [], isCentered: false), textBox: nil)
    }

    /// A text box from before GoodNotes' text had styles of its own: its
    /// words are RTF, and the box is as big as it was drawn.
    private static func oldTextBox(_ body: ProtoMessage) -> Shape? {
        guard let box = body.message(2), let corner = box.message(1).flatMap(point), let size = box.message(2).flatMap(size),
              let rtf = body.bytes(6)
        else { return nil }
        let inset = body.float(10).flatMap { (0...1000).contains($0) ? points($0) : nil } ?? 0
        let fill = body.message(7).flatMap(color).flatMap { $0.alpha > 0 ? $0 : nil }
        return Shape(
            frame: CGRect(origin: corner, size: size), outline: .roundedRectangle(radius: 0), fill: fill, border: nil,
            text: Text(runs: [], isCentered: false, rich: (rtf, points(1))),
            textBox: Shape.TextBox(inset: inset, widest: nil)
        )
    }

    private static func stickyNote(_ body: ProtoMessage) -> StickyNote? {
        guard let frame = frame(body), let color = body.message(30).flatMap(color) else { return nil }
        return StickyNote(frame: frame, color: color, text: text(body.message(31)), written: [])
    }

    /// The room round a text box's text, which is the same on every side.
    private static func textInset(_ body: ProtoMessage) -> Double {
        body.message(32)?.message(10)?.float(1).flatMap { (0...1000).contains($0) ? points($0) : nil } ?? 0
    }

    /// A shape's or a note's: its corner, and its size times its scale. A text
    /// box that grows with its text says how far it may, and the text says
    /// how big it is.
    private static func frame(_ body: ProtoMessage) -> CGRect? {
        guard let place = body.message(20), let corner = place.message(1).flatMap(point), let extent = body.message(21) else { return nil }
        var size = (extent.message(2) ?? extent.message(1)).flatMap(size)
        if size == nil, extent.has(3), let text = body.message(32)?.message(2).flatMap(self.size) {
            let inset = textInset(body)
            size = CGSize(width: text.width + 2 * inset, height: text.height + 2 * inset)
        }
        guard let size else { return nil }
        let scale = place.float(3) ?? 1
        guard scale.isFinite, scale > 0 else { return nil }
        return CGRect(origin: corner, size: CGSize(width: size.width * scale, height: size.height * scale))
    }

    private static func text(_ message: ProtoMessage?) -> Text {
        let plain = message?.message(5)?.message(1)
        let packed = message?.message(1)?.bytes(2)
        let runs = packed.flatMap(Unpacking.lz4).flatMap(ProtoMessage.init)?.messages(1) ?? []
        // A run says -404 for what it leaves to the text's own style. A
        // weight is -60 for regular and -30 for bold.
        func size(_ style: ProtoMessage?) -> Double? { style?.float(40).flatMap { $0 > 0 ? $0 : nil } }
        func weight(_ style: ProtoMessage?) -> Int64? { style?.integer(60).map(Int64.init(bitPattern:)).flatMap { $0 == -404 ? nil : $0 } }
        return Text(
            runs: runs.map { run in
                Text.Run(
                    string: run.string(1) ?? "",
                    font: (run.message(2)?.string(30) ?? plain?.string(30)).flatMap { $0.isEmpty ? nil : $0 },
                    size: points(size(run.message(2)) ?? size(plain) ?? 24),
                    color: run.message(2)?.message(3).flatMap(color) ?? plain?.message(3).flatMap(color) ?? Color(red: 0, green: 0, blue: 0, alpha: 1),
                    isBold: (weight(run.message(2)) ?? weight(plain) ?? -60) >= -30,
                    isItalic: (run.message(2)?.integer(50) ?? plain?.integer(50)) == 1,
                    highlight: run.message(2)?.message(5).flatMap(color).flatMap { $0.alpha > 0 ? $0 : nil },
                    link: run.message(2)?.string(4).flatMap { $0.isEmpty ? nil : $0 }
                )
            },
            isCentered: runs.first?.message(3)?.integer(4) == 2
        )
    }

    // MARK: Values. Protobuf leaves a zero out, so a missing one is 0.

    static func point(_ message: ProtoMessage) -> CGPoint? {
        let x = message.float(1) ?? 0, y = message.float(2) ?? 0
        guard x.isFinite, y.isFinite else { return nil }
        return CGPoint(x: points(x), y: points(y))
    }

    private static func size(_ message: ProtoMessage) -> CGSize? {
        guard let width = message.float(1), let height = message.float(2), width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return CGSize(width: points(width), height: points(height))
    }

    static func color(_ message: ProtoMessage) -> Color? {
        let parts = (1...4).map { message.float($0) ?? 0 }
        guard parts.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return Color(red: parts[0], green: parts[1], blue: parts[2], alpha: parts[3])
    }
}
