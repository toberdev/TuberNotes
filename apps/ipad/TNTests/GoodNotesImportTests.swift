import CoreGraphics
import Foundation
import ImageIO
import Testing
import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
import TNRecording
@testable import TNRender

@Suite("GoodNotes: the file")
struct GoodNotesFileTests {
    private func strokes(_ content: GoodNotesFile.Content) -> [GoodNotesFile.Stroke] {
        content.items.compactMap { if case .stroke(let stroke) = $0 { stroke } else { nil } }
    }

    @Test("Pages come in the order of their keys, a deleted one stays out, and the last name given holds")
    func pages() throws {
        var fixture = GoodNotesFixture(pages: [
            .init(order: "b", size: (1122, 1452)), .init(order: "a", size: (1452, 1122)),
            .init(order: "ab", isDeleted: true), .init(order: "aB", size: (660, 660)),
        ])
        fixture.renamed = [("Cells", 9), ("Older", 3)]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.name == "Cells")
        // 1/132 inch to 1/72, and a capital sorts before a small letter.
        #expect(file.pages.map(\.size) == [CGSize(width: 792, height: 612), CGSize(width: 360, height: 360), CGSize(width: 612, height: 792)])
        #expect(file.pages.allSatisfy { !$0.hasUnreadChange } && file.recordings.isEmpty && file.lostRecordings == 0)
    }

    @Test("A page that was moved is where it was last put, whatever order that was written in")
    func movedPages() throws {
        var fixture = GoodNotesFixture(pages: [.init(order: "a", size: (11, 11)), .init(order: "b", size: (22, 22)), .init(order: "c", size: (33, 33))])
        let last = fixture.pages[2].id
        fixture.moved = [(last, "A", 3), (last, "ab", 2)]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.pages.map(\.size?.width) == [18, 6, 12])
        #expect(file.pages.allSatisfy { !$0.hasUnreadChange })
    }

    @Test("A stroke is read in page points, moved as it was moved")
    func stroke() throws {
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], width: 5.5, color: .color(1, 0.5, 0, 0.5), isHighlighter: true, moved: (11, 0), depth: 1),
        ])])
        let file = try GoodNotesFile(fixture.data)
        let stroke = try #require(strokes(try file.content(of: file.pages[0])).first)
        #expect(stroke.start == CGPoint(x: 12, y: 12))
        #expect(stroke.curves.map(\.control) == [CGPoint(x: 18, y: 12)] && stroke.curves.map(\.end) == [CGPoint(x: 24, y: 24)])
        #expect(stroke.width == 3 && stroke.widths == nil && stroke.tool == .highlighter && !stroke.isRuled)
        #expect(stroke.color == GoodNotesFile.Color(red: 1, green: 0.5, blue: 0, alpha: 0.5))
    }

    @Test("An older file's stroke, a pencil's, and one whose width changes are read for what they are")
    func kindsOfStroke() throws {
        // Across, then down: a nib held upright draws its length, then its
        // thickness. Turned on its side it does the other.
        let turns = [(control: (120.0, 110.0), end: (130.0, 110.0)), (control: (130.0, 120.0), end: (130.0, 130.0))]
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (110, 110), turns, width: 5.5, depth: 1, isOlder: true),
            GoodNotesFixture.pencil(from: (110, 110), to: (220, 110), width: 11, depth: 2),
            GoodNotesFixture.changing(from: (110, 110), turns, radii: [11, 22, 33], depth: 3),
            GoodNotesFixture.changing(from: (110, 110), turns, radii: [11, 22, 33], flatness: 0.5, depth: 4),
            GoodNotesFixture.changing(from: (110, 110), turns, radii: [11, 22, 33], flatness: 0.5, angle: .pi / 2, depth: 5),
        ])])
        let file = try GoodNotesFile(fixture.data)
        let content = try file.content(of: file.pages[0])
        let strokes = strokes(content)
        #expect(content.unread == 0 && strokes.count == 5)
        #expect(strokes.map(\.tool) == [.pen, .pencil, .pen, .pen, .pen])
        #expect(strokes[0].width == 3 && strokes[0].curves.count == 2)
        #expect(strokes[1].width == 6 && strokes[1].curves.map(\.end) == [CGPoint(x: 120, y: 60)])
        #expect(strokes[2].widths == [12, 24, 36] && strokes[2].width == 36)
        func near(_ widths: [Double]?, _ expected: [Double]) -> Bool { zip(widths ?? [], expected).allSatisfy { abs($0 - $1) < 1e-4 } && widths?.count == expected.count }
        #expect(near(strokes[3].widths, [12, 24, 18]))
        #expect(near(strokes[4].widths, [6, 12, 36]))
    }

    /// The routes and the heads are GoodNotes' own, from its PDF of arrows
    /// like these, moved and rounded.
    @Test("An arrow goes the way GoodNotes draws it, from a shape's border or a point of its own")
    func arrows() throws {
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            // Its middle is at 330, 220; its border takes a unit and a half more.
            GoodNotesFixture.box(id: "box", x: 220, y: 110, width: 220, height: 220, text: "", depth: 1),
            GoodNotesFixture.elbow(from: .on("box", angle: 0), to: .free(550, 440), depth: 2),
            GoodNotesFixture.elbow(from: .free(660, 550), to: .on("box", angle: -.pi / 2), depth: 3),
            GoodNotesFixture.elbow(from: .free(110, 660), to: .free(330, 880), bends: [(220, 770)], depth: 4),
            GoodNotesFixture.elbow(from: .free(110, 660), to: .free(330, 880), goesDownFirst: true, depth: 5),
            GoodNotesFixture.curve(from: .free(0, 1100), through: [(110, 1000), (220, 1100)], to: .free(330, 1000), depth: 6),
            GoodNotesFixture.elbow(from: .on("gone", angle: 0), to: .free(0, 0), depth: 7),
        ])])
        let file = try GoodNotesFile(fixture.data)
        let content = try file.content(of: file.pages[0])
        #expect(content.unread == 1, "one end is on nothing")
        // Each is a route, then its head.
        let lines = strokes(content).map { stroke in ([stroke.start] + stroke.curves.map(\.end)).map { CGPoint(x: $0.x * 11 / 6, y: $0.y * 11 / 6) } }
        try #require(lines.count == 10)
        func near(_ a: CGPoint, _ x: Double, _ y: Double) -> Bool { hypot(a.x - x, a.y - y) < 1e-3 }
        func passes(_ line: [CGPoint], _ x: Double, _ y: Double) -> Bool { line.contains { near($0, x, y) } }
        // Across to the corner, round it by 16, and down.
        #expect(near(lines[0][0], 441.5, 220) && passes(lines[0], 534, 220) && passes(lines[0], 550, 236) && near(lines[0].last!, 550, 440))
        #expect(near(lines[1][0], 559, 431) && near(lines[1][1], 550, 440) && near(lines[1][2], 541, 431))
        #expect(near(lines[2].last!, 330, 331.5) && passes(lines[2], 346, 550))
        #expect(near(lines[3][1], 330, 331.5) && lines[3][0].y > 340, "the head points up into the box")
        #expect(passes(lines[4], 220, 676) && passes(lines[4], 220, 864))
        #expect(passes(lines[6], 110, 864) && passes(lines[6], 126, 880))
        #expect(passes(lines[8], 110, 1000) && passes(lines[8], 220, 1100) && near(lines[8].last!, 330, 1000))
    }

    @Test("Things come bottom to top, what is written on a note is the note's, and what was deleted is gone")
    func order() throws {
        let line = [(control: (20.0, 10.0), end: (30.0, 10.0))]
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (10, 10), line, width: 3, depth: 9),
            GoodNotesFixture.stroke(from: (0, 0), line, width: 2, depth: 40, parent: "note"),
            GoodNotesFixture.stickyNote(id: "note", x: 110, y: 220, side: 440, text: "Mitosis", depth: 5),
            GoodNotesFixture.stroke(from: (10, 10), line, width: 1, depth: 2),
            GoodNotesFixture.stroke(from: (10, 10), line, width: 8, depth: 3, isDeleted: true),
            GoodNotesFixture.stickyNote(id: "gone", x: 0, y: 0, side: 440, text: "", depth: 5, isDeleted: true),
            GoodNotesFixture.stroke(from: (10, 10), line, width: 9, depth: 4, parent: "gone"),
        ])])
        let file = try GoodNotesFile(fixture.data)
        let content = try file.content(of: file.pages[0])
        #expect(content.unread == 0)
        func kind(_ item: GoodNotesFile.Item) -> String {
            switch item {
            case .stroke(let stroke): "stroke \(Int((stroke.width * 11 / 6).rounded()))"
            case .stickyNote(let note): "note \(note.text.runs.map(\.string).joined()) with \(note.written.map(kind).joined(separator: ", "))"
            default: "other"
            }
        }
        #expect(content.items.map(kind) == ["stroke 1", "note Mitosis with stroke 2", "stroke 3"])
        // Written from the note's corner.
        guard case .stickyNote(let note) = content.items[1], case .stroke(let on)? = note.written.first else { return }
        #expect(on.start == CGPoint(x: 60, y: 120))
    }

    @Test("Older text boxes, a filled rectangle, a line that begins at one width and a page changed later all come in")
    func olderKinds() throws {
        let rtf = #"{\rtf1\ansi{\fonttbl\f0\fnil Helvetica;}\f0\fs48 Cell wall}"#
        let page = GoodNotesFixture.Page(order: "a", size: (1122, 1452), elements: GoodNotesFixture.filledRectangle(
            x: 110, y: 220, width: 330, height: 110, fill: .color(1, 0.5, 0, 0.25), depth: 1
        ) + [
            GoodNotesFixture.oldTextBox(x: 110, y: 550, width: 440, height: 110, rtf: rtf, padding: 11, depth: 5),
            GoodNotesFixture.mixed(width: 4.4, ((11, 11), (22, 22), (33, 11)), radii: (2.2, 5.5), ((110, 11), (121, 22), (132, 11)), depth: 6),
            GoodNotesFixture.emptyTextBox(depth: 7),
        ])
        var fixture = GoodNotesFixture(pages: [page, .init(order: "b")])
        fixture.extraEvents = [
            GoodNotesFixture.paper("new", size: (660, 880)),
            GoodNotesFixture.change(page.id, kind: 3, to: Proto().string(1, "new"), count: 2),
            GoodNotesFixture.change(page.id, kind: 63, to: Proto().integer(1, 3), count: 4),
            GoodNotesFixture.change(page.id, kind: 63, to: Proto().integer(1, 1), count: 3),
            GoodNotesFixture.change(page.id, kind: 57, to: Proto().integer(1, 1), count: 1),
            GoodNotesFixture.change(fixture.pages[1].id, kind: 57, to: Proto().integer(1, 1), count: 1),
            GoodNotesFixture.change(fixture.pages[1].id, kind: 57, to: Proto(), count: 2),
        ]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.pages.allSatisfy { !$0.hasUnreadChange })
        #expect(file.pages.map(\.size) == [CGSize(width: 360, height: 480), CGSize(width: 612, height: 792)])
        #expect(file.pages.map(\.quarterTurns) == [3, 0] && file.pages.map(\.isBookmarked) == [true, false])
        let content = try file.content(of: file.pages[0])
        #expect(content.unread == 0 && content.items.count == 5, "the empty text box shows nothing and is not missed")
        guard case .shape(let filling) = content.items[0], case .stroke(let outline) = content.items[1], case .shape(let words) = content.items[2],
              case .stroke(let even) = content.items[3], case .stroke(let line) = content.items[4] else { Issue.record("\(content.items)"); return }
        #expect(filling.frame == CGRect(x: 60, y: 120, width: 180, height: 60) && filling.fill?.alpha == 0.25 && filling.border == nil)
        #expect(outline.isRuled && outline.start == CGPoint(x: 60, y: 120) && outline.curves.map(\.end).last == outline.start)
        #expect(words.frame == CGRect(x: 60, y: 300, width: 240, height: 60) && words.textBox?.inset == 6 && !words.text.isEmpty && words.fill == nil)
        #expect(even.widths == nil && abs(even.width - 2.4) < 1e-6 && even.curves.count == 1)
        #expect(line.start == CGPoint(x: 60, y: 6) && line.widths?.map { ($0 * 10).rounded() / 10 } == [2.4, 6])
    }

    @Test("What the reader has not met is counted, and an unmet change to a page is said")
    func unread() throws {
        let page = GoodNotesFixture.Page(order: "a", elements: [.init(kind: 77, body: Proto().integer(1, 1))])
        var fixture = GoodNotesFixture(pages: [page, .init(order: "b")])
        #expect(try GoodNotesFile(fixture.data).pages.map(\.hasUnreadChange) == [false, false])
        fixture.extraEvents = [Proto().string(1, page.id.uuidString).message(77, Proto().integer(1, 1))]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.pages.map(\.hasUnreadChange) == [true, false])
        #expect(try file.content(of: file.pages[0]).unread == 1)
    }

    @Test("A board is dotted by the paper GoodNotes names for one, and by none, and its color and the name somebody gave it are read")
    func boards() throws {
        func board(_ order: String, _ ground: String?) -> GoodNotesFixture.Page { .init(order: order, size: nil, ground: ground) }
        let dotted = GoodNotesFile.Board.Ground.dotted.rawValue
        var fixture = GoodNotesFixture(pages: [board("a", dotted), board("b", nil), board("c", UUID().uuidString), board("d", dotted.lowercased())])
        fixture.pages[3].color = .color(0.1, 0.1, 0.2)
        let look = Proto().message(2, Proto().message(1, Proto().message(1, .color(0.9, 0.9, 0.9)).message(2, .color(0.1, 0.1, 0.3))))
        func named(_ page: Int, _ name: String, count: UInt64) -> Proto {
            GoodNotesFixture.change(fixture.pages[page].id, kind: 64, to: Proto().string(1, name), count: count)
        }
        fixture.extraEvents = [named(0, "Board 1", count: 1), named(1, "Board 2", count: 1), named(1, " Heart ", count: 2),
            GoodNotesFixture.change(fixture.pages[2].id, kind: 292, to: Proto().message(1, look), count: 2)]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.pages.map(\.board?.ground) == [.dotted, .dotted, nil, .dotted] && file.pages.allSatisfy { $0.board != nil })
        #expect(file.pages.map(\.board?.name) == [nil, "Heart", nil, nil] && file.isWhiteboard)
        #expect(file.pages.allSatisfy { !$0.hasUnreadChange })
        #expect(file.pages.map { $0.board?.color.map { ($0.blue * 10).rounded() } } == [nil, nil, 3, 2])
        #expect(try GoodNotesFile(GoodNotesFixture(pages: [.init(order: "a")]).data).pages[0].board == nil)
    }

    @Test("A recording has its start, its length, its name and what was said in it, in order, and one that was deleted isn't there")
    func recordings() throws {
        var fixture = GoodNotesFixture(pages: [.init(order: "a")])
        fixture.attachments = ["one": Data([1]), "two": Data([2]), "three": Data([3])]
        let (first, second, gone) = ("R1", "R2", "R3")
        fixture.extraEvents = [
            GoodNotesFixture.heard(in: second, "and that is it", from: 4.0004, to: 5.5), GoodNotesFixture.heard(in: second, " \n", from: 1, to: 2),
            GoodNotesFixture.heard(in: second, " Hello ", from: 0, to: 0.75), GoodNotesFixture.heard(in: gone, "nothing", from: 0, to: 1),
            GoodNotesFixture.heard(in: second, "backwards", from: 9, to: 8), GoodNotesFixture.heard(in: second, "never", from: .nan, to: 8),
            GoodNotesFixture.recording(second, attachment: "two", began: 1_789_000_100_000.4, length: 60.5, name: "Limits"),
            GoodNotesFixture.recording(first, attachment: "one"), GoodNotesFixture.recording(attachment: "nowhere"),
            GoodNotesFixture.recording(attachment: "one", began: 0), GoodNotesFixture.recording(attachment: "one", began: .infinity),
            GoodNotesFixture.recording(attachment: "one", length: 0),
            GoodNotesFixture.recording(gone, attachment: "three"), GoodNotesFixture.recordingDeleted(gone),
        ]
        let file = try GoodNotesFile(fixture.data)
        #expect(file.recordings == [
            .init(audio: "one", stretch: RecordingStretch(start: 1_789_000_000_000, length: 60_000), name: nil, transcript: nil),
            .init(audio: "two", stretch: RecordingStretch(start: 1_789_000_100_000, length: 60_500), name: "Limits", transcript: Transcript(language: "en", lines: [
                TranscriptLine(start: 0, end: 750, text: "Hello"), TranscriptLine(start: 4000, end: 5500, text: "and that is it"),
                TranscriptLine(start: 9000, end: 9000, text: "backwards"),
            ])),
        ])
        #expect(file.lostRecordings == 4 && file.recordings.allSatisfy { $0.transcript?.fault == nil })
        #expect(throws: GoodNotesFault.self, "it is no .m4a") { try file.audio(of: file.recordings[0]) }

        for (given, tag) in [("en_US", "en-US"), ("zh-Hans", "zh-Hans"), (nil, "und"), ("", "und")] {
            fixture.extraEvents = [GoodNotesFixture.recording(first, attachment: "one"), GoodNotesFixture.heard(in: first, "Hi", from: 0, to: 1, language: given)]
            #expect(try GoodNotesFile(fixture.data).recordings.first?.transcript?.language == tag)
        }
    }

    @Test("What was drawn while recording knows when, whichever event says so, and nothing else does")
    func drawnWhileRecording() throws {
        func line(_ id: String, depth: UInt64) -> GoodNotesFixture.Element { GoodNotesFixture.stroke(id: id, from: (11, 22), [((22, 22), (33, 44))], depth: depth) }
        var fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [line("S0", depth: 1), line("S1", depth: 2), line("S2", depth: 3), line("S3", depth: 4)])])
        fixture.extraEvents = [
            GoodNotesFixture.drawn(in: "R1", [("S2", 7.25)]), GoodNotesFixture.drawn(in: "nowhere", [("S0", 1)]),
            GoodNotesFixture.recording("R1", attachment: "gone", drawn: [("S1", 0), ("erased", 2), ("S2", 9)]),
        ]
        let file = try GoodNotesFile(fixture.data)
        #expect(strokes(try file.content(of: file.pages[0])).map(\.written) == [nil, 1_789_000_000_000, 1_789_000_007_250, nil])
    }

    @Test("Things keep their order whatever time they say, and as many as can keep that time")
    func times() {
        func things(_ written: [Int64?]) -> [ImportTimes.Thing] {
            // One nobody timed is a picture.
            written.map { time in
                ImportTimes.Thing(time.map { .stroke(.init(
                    start: .zero, curves: [], width: 1, widths: nil, color: .init(red: 0, green: 0, blue: 0, alpha: 1), tool: .pen,
                    isRuled: false, line: .solid, written: $0
                )) } ?? .image(.init(attachment: "", frame: .zero, angle: 0)))
            }
        }
        func starts(_ written: [Int64?], _ recordings: [Int64] = [1000]) -> [Int64] { ImportTimes.starts(of: things(written), recordings: recordings, now: 90_000) }
        #expect(starts([]) == [])
        #expect(starts([nil, nil, nil]) == [89_991, 89_994, 89_997])
        #expect(starts([1500, 1600, 1700]) == [1500, 1600, 1700])
        // Before the recording, in the midst of it, and since.
        #expect(starts([nil, nil, 1500, nil, 1700, nil]) == [994, 997, 1500, 1501, 1700, 89_997])
        // Between two recordings.
        #expect(starts([1500, nil, 5500], [1000, 5000]) == [1500, 4997, 5500])
        // Brought to the front since, and sent to the back.
        #expect(starts([1500, 1600, 1550, 1700]) == [1500, 1549, 1550, 1700])
        #expect(starts([1500, 1600, 1700, 1400]) == [1500, 1600, 1700, 1701])
        #expect(starts([1900, 1500, 1600, 1700]) == [1499, 1500, 1600, 1700])
        // Put on in one moment.
        #expect(starts([1500, 1500, 1501]) == [1499, 1500, 1501])
        // From a clock ahead of this one.
        #expect(starts([99_000, nil]) == [99_000, 99_001])

        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let written = (0..<40).map { _ in Bool.random(using: &random) ? Int64.random(in: 1000...1400, using: &random) : nil }
            let made = starts(written, [1000, 1200]), rooms = things(written).map(\.room)
            #expect(zip(zip(made, made.dropFirst()), rooms).allSatisfy { $0.1 - $0.0 >= $1 }, "\(written)")
        }
    }

    @Test("A dashed line is known by its dashes, and a dotted one by dots")
    func dashes() throws {
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], depth: 1, dashes: [10.9, 14.5]),
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], depth: 2),
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], depth: 3, isOlder: true),
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], depth: 4, dashes: [0, 7]),
        ])])
        let file = try GoodNotesFile(fixture.data)
        #expect(strokes(try file.content(of: file.pages[0])).map(\.line) == [.dashed, .solid, .solid, .dotted])
    }

    @Test("A file that is no notebook, an empty one and a damaged one are each refused for what they are")
    func refusals() throws {
        #expect(throws: GoodNotesFault.notGoodNotes) { try GoodNotesFile(Data("%PDF-1.7".utf8)) }
        #expect(throws: GoodNotesFault.notGoodNotes) { try GoodNotesFile(GoodNotesFixture.zip([("word/document.xml", Data("x".utf8))])) }
        #expect(throws: GoodNotesFault.empty) { try GoodNotesFile(GoodNotesFixture(pages: [.init(order: "a", isDeleted: true)]).data) }
        #expect(throws: GoodNotesFault.damaged("index.events.pb")) {
            try GoodNotesFile(GoodNotesFixture.zip([("index.events.pb", Data([200, 1])), ("index.notes.pb", Data())]))
        }
    }

    /// The bytes are somebody else's: whatever they say, the reader refuses
    /// or reads, and does not trap. The same changes every run.
    @Test("No damage to a file stops the app")
    func damage() throws {
        let whole = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (11, 22), [((22, 22), (33, 44))], depth: 1),
            GoodNotesFixture.ruledLine([(10, 10), (200, 10)], depth: 2),
            GoodNotesFixture.box(id: "box", x: 10, y: 10, width: 100, height: 100, text: "Cell", depth: 3),
            GoodNotesFixture.changing(from: (11, 22), [((22, 22), (33, 44))], radii: [1, 2], flatness: 0.6, depth: 4),
            GoodNotesFixture.changing(from: (11, 22), [((22, 22), (33, 44))], radii: [9, 9], isTape: true, depth: 5),
            GoodNotesFixture.pencil(from: (11, 22), to: (33, 44), width: 2, depth: 6),
            GoodNotesFixture.ellipse(at: (50, 50), radii: (20, 10), angle: 0.3, depth: 7),
            GoodNotesFixture.elbow(from: .on("box", angle: 1), to: .free(300, 300), bends: [(200, 200)], depth: 8),
            GoodNotesFixture.curve(from: .free(0, 0), through: [(10, 20)], to: .on("box", angle: 0), depth: 9),
            GoodNotesFixture.textBox(x: 5, y: 5, text: [GoodNotesFixture.run("a", isBold: true)], size: (20, 20), depth: 10),
        ])]).data
        func read(_ data: Data) {
            guard let file = try? GoodNotesFile(data) else { return }
            for page in file.pages { _ = try? file.content(of: page) }
        }
        for length in stride(from: 0, to: whole.count, by: 7) { read(whole.prefix(length)) }
        var seed: UInt64 = 1
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }
        for _ in 0..<3000 {
            var data = whole
            for _ in 0...next(3) { data[next(data.count)] = UInt8(next(256)) }
            read(data)
        }
    }
}

@Suite("GoodNotes: the import")
@MainActor
struct GoodNotesImportTests {
    private func makeLibrary() throws -> (Scratch, Library) {
        let scratch = try Scratch("goodnotes")
        return (scratch, Library(store: try LibraryStore(base: scratch.root), richText: { RichText.read($0, scale: $1) }))
    }

    private func picture(_ width: Int, _ height: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0.5, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pages(_ made: GoodNotesImport, in library: Library) async throws -> [(record: PageRecord, layers: [Layer], ink: Ink)] {
        let store = try await library.store.package(at: made.item.relativePath)
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty && loaded.index.appearance == .light)
        var pages: [(record: PageRecord, layers: [Layer], ink: Ink)] = []
        for record in loaded.index.pages {
            let bytes = try await store.loadPage(record.id)
            #expect(bytes.faults.isEmpty)
            guard case .ready(let content) = await Notebook.decode(bytes) else { Issue.record("a page does not read"); continue }
            pages.append((record, content.layers, content.ink))
        }
        return pages
    }

    @Test("An older text box is typed text, and a turned page comes in turned with its bookmark")
    func olderPage() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let rtf = #"{\rtf1\ansi{\fonttbl\f0\fnil Helvetica;}\f0\fs44 Cell \b wall}"#
        let page = GoodNotesFixture.Page(order: "a", elements: [
            GoodNotesFixture.oldTextBox(x: 110, y: 550, width: 440, height: 110, rtf: rtf, padding: 11, depth: 5),
            GoodNotesFixture.stroke(from: (110, 110), [((220, 110), (330, 110))], depth: 6),
        ])
        var fixture = GoodNotesFixture(pages: [page, .init(order: "b", elements: [
            GoodNotesFixture.oldTextBox(x: 110, y: 550, width: 440, height: 110, rtf: rtf, padding: 11, depth: 5),
        ])])
        fixture.extraEvents = [
            GoodNotesFixture.change(page.id, kind: 63, to: Proto().integer(1, 1), count: 1),
            GoodNotesFixture.change(page.id, kind: 57, to: Proto().integer(1, 1), count: 1),
        ]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "Old", in: "") { _, _ in })
        #expect(made.differences.isEmpty)
        let pages = try await pages(made, in: library)
        #expect(pages.map(\.record.geometry) == [PageGeometry(width: 792, height: 612, rotation: .clockwise), .letter])
        // Along the top before, so down the right side now.
        let line = try #require(pages[0].ink.strokes.first).bounds
        #expect(abs(line.midX - (792 - 60)) < 1 && abs(line.minY - 60) < 3 && abs(line.maxY - 180) < 3)
        guard case .text(let words) = pages[1].layers.first?.payload else { Issue.record("\(pages[1].layers)"); return }
        #expect(words.runs.map(\.string) == ["Cell ", "wall"] && words.runs.map(\.bold) == [false, true])
        #expect(words.runs.allSatisfy { abs($0.size - 12) < 1e-9 && $0.font == TextFont.family("Helvetica").rawValue })
        #expect(words.rect.x == 66 && words.rect.y == 306)
        let store = try await library.store.notebookStore(at: made.item.relativePath)
        #expect(try await store.load().index.bookmarks == [PageBookmark(page: pages[0].record.id, title: "")])
    }

    @Test("A notebook comes in under its own name with its pages, ink, pictures and text, and says how much was left out")
    func wholeNotebook() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createFolder(named: "Year 1", in: "")
        var fixture = GoodNotesFixture(pages: [
            .init(order: "b", paper: "paper"),
            .init(order: "a", elements: [
                GoodNotesFixture.stroke(from: (110, 110), [((220, 110), (330, 110))], width: 5.5, depth: 1),
                GoodNotesFixture.image("photo", x: 440, y: 440, width: 220, height: 110, depth: 2),
                GoodNotesFixture.box(x: 110, y: 660, width: 330, height: 110, text: "Nucleus", depth: 3),
                GoodNotesFixture.image("recording", x: 0, y: 0, width: 220, height: 110, depth: 4),
            ]),
        ])
        fixture.attachments = ["photo": try picture(40, 20), "paper": try picture(30, 40), "recording": Data("not a picture".utf8)]
        var told: [Int] = []
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "File name", in: "Year 1") { done, count in
            told.append(done)
            #expect(count == 2)
        })
        #expect(told == [0, 1])
        #expect(made.item.relativePath == "Year 1/Biology.tubernotes")
        let pages = try await pages(made, in: library)
        #expect(made.differences == [ImportDifference(.pictures, 1, on: pages[0].record.id)])
        #expect(pages.map(\.record.geometry) == [.letter, .letter])
        #expect(pages[0].record.paper == .drawn(.blank))
        guard case .image = pages[1].record.paper else { Issue.record("the paper is \(pages[1].record.paper)"); return }
        // The line, and the box's border.
        #expect(pages[0].ink.strokes.count == 2)
        #expect(pages[0].ink.strokes.map(\.pen.kind) == [.ball, .ball])
        #expect(pages[0].ink.strokes[0].pen.widthMicrometres == 1058)
        #expect(pages[0].ink.strokes[1].isHeldShape)
        // Made one after another, so the space keeps them side by side.
        let identities = pages[0].ink.strokes.map(\.id.raw.uuidString)
        #expect(Set(identities).count == 2 && Set(identities.map { $0.dropLast(8) }).count == 1)
        #expect(pages[0].layers.count == 2)
        guard case .image(let image) = pages[0].layers[0].payload, case .text(let text) = pages[0].layers[1].payload else {
            Issue.record("the layers are \(pages[0].layers)")
            return
        }
        #expect(image.naturalSize == PixelSize(width: 40, height: 20))
        #expect(pages[0].layers[0].transform == .unitSquare(to: PageRect(x: 240, y: 240, width: 120, height: 60)))
        #expect(text.runs.map(\.string) == ["Nucleus"] && text.runs[0].size == 12)

        // A second time is a second notebook, sharing nothing with the first.
        let again = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "Year 1") { _, _ in })
        #expect(again.item.name == "Biology (1)")
        #expect(again.item.notebookID != made.item.notebookID)
        let theirs = try await self.pages(again, in: library)[0].ink.strokes.map(\.id)
        #expect(Set(theirs).isDisjoint(with: pages[0].ink.strokes.map(\.id)))
    }

    @Test("A long PDF, which GoodNotes gives an identity for each hundred pages, is kept once")
    func sharedPDF() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        var fixture = GoodNotesFixture(pages: [
            .init(order: "a", paper: "first", paperPage: 1), .init(order: "b", paper: "second", paperPage: 3),
        ])
        fixture.attachments = ["first": try Fixture.pdfData(pages: 3)]
        fixture.sharing = ["second": "first"]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        #expect(made.differences.isEmpty)
        let papers = try await pages(made, in: library).map(\.record.paper)
        guard case .pdf(let one, 0)? = papers.first, case .pdf(let other, 2)? = papers.last else { Issue.record("\(papers)"); return }
        #expect(one == other)
    }

    @Test("A recording comes in with its audio as it is, plays, and has what was drawn meanwhile at its place in it, in the order of the page")
    func recordings() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        func line(_ id: String, _ y: Double, depth: UInt64) -> GoodNotesFixture.Element {
            GoodNotesFixture.stroke(id: id, from: (110, y), [(control: (220, y), end: (330, y))], depth: depth)
        }
        let sound = try await TestSound.kept(seconds: 2), began: Int64 = 1_789_000_000_000
        var fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            line("before", 110, depth: 1), line("one", 220, depth: 2),
            GoodNotesFixture.image("photo", x: 0, y: 0, width: 440, height: 440, depth: 3),
            line("two", 220, depth: 4), line("front", 330, depth: 5), line("three", 440, depth: 6), line("after", 550, depth: 7),
        ])])
        fixture.attachments = ["photo": try picture(20, 20), "sound": sound]
        fixture.extraEvents = [
            GoodNotesFixture.recording("R1", attachment: "sound", began: Double(began), length: 2, drawn: [("one", 0.5), ("two", 1.25), ("front", 0.25)]),
            GoodNotesFixture.drawn(in: "R1", [("three", 1.75)]), GoodNotesFixture.heard(in: "R1", "One tone", from: 0.25, to: 1.5),
        ]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        #expect(made.differences.isEmpty)
        let id = try #require(made.item.notebookID), space = library.store.space
        let held = try await space.recordings(of: id), recording = try #require(held.recordings.first)
        #expect(held.faults.isEmpty && held.recordings.count == 1 && recording.stretches == [RecordingStretch(start: began, length: 2000)])
        #expect(recording.transcript == Transcript(language: "en", lines: [TranscriptLine(start: 250, end: 1500, text: "One tone")]))
        #expect(try await space.readAsset(recording.audio, of: id) == sound)

        let page = try await pages(made, in: library)[0], raised = try #require(page.layers.first?.raised)
        let strokes = page.ink.inOrder.strokes, created = strokes.map(\.created)
        #expect(strokes.map { ($0.bounds.midY / 60).rounded() } == [1, 2, 2, 3, 4, 5], "bottom to top, as they were")
        #expect([created[1], created[2], created[4]].map { $0 - began } == [500, 1250, 1750])
        #expect(created[0] < began && created[1] < raised && raised <= created[2] && created[3] == created[2] + 1)
        #expect(created[5] > began + 2000 && created[5] <= Int64(Date().timeIntervalSince1970 * 1000))

        // As the recordings' list has it, and its player.
        let book = RecordingBook(store: space, speech: ScriptedSpeech([])), player = RecordingPlayer()
        await book.load(id)
        #expect(book.recordings(of: id) == [recording])
        player.open(recording, in: id, audio: book.audio(of: recording, in: id))
        let lines = try #require(recording.transcript?.lines)
        player.seek(to: lines[0].start)
        #expect(player.item?.recording == recording && abs(player.time - 250) < 50)
        #expect(recording.transcript?.line(at: Int(created[1] - recording.stretches[0].start)) == 0, "a stroke's place in the audio is in the line being said")
        player.close()
        // Another copy has one of its own.
        let copy = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in }?.item.notebookID)
        #expect(try await space.recordings(of: copy).recordings.map(\.id) != [recording.id])
    }

    @Test("What covered something still covers it, and what is written on it stays on it")
    func order() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let line = [(control: (220.0, 110.0), end: (330.0, 110.0))]
        var fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (110, 110), line, depth: 1),
            GoodNotesFixture.image("photo", x: 0, y: 0, width: 440, height: 440, depth: 2),
            GoodNotesFixture.stroke(from: (110, 110), line, depth: 3),
            GoodNotesFixture.image("photo", x: 600, y: 600, width: 220, height: 110, depth: 4),
        ])])
        fixture.attachments = ["photo": try picture(20, 20)]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        let page = try await pages(made, in: library)[0]
        #expect(page.layers.map { $0.raised == nil } == [true, false])
        // One asset for both.
        #expect(page.layers[0].payload.asset == page.layers[1].payload.asset)
        let raised = try #require(page.layers[1].raised)
        let created = page.ink.strokes.map(\.created)
        #expect(created[0] < raised && raised <= created[1])
        // Nothing is from the future, so what is written next goes on top.
        #expect(created[1] <= Int64(Date().timeIntervalSince1970 * 1000))
    }

    /// GoodNotes keeps the line it drew and our engine draws its own from
    /// samples, so this is the distance between the two. A corner's outside is
    /// cut a little more, as a held shape's of our own is.
    @Test("The engine's line is GoodNotes' to an eighth of a point, and a corner to a quarter")
    func fidelity() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        // A letter's loop, about 12 points across, and a ruled corner.
        let loop: [(control: (Double, Double), end: (Double, Double))] = [
            ((114, 210), (118, 202)), ((122, 194), (118, 189)), ((114, 184), (109, 190)), ((104, 196), (108, 206)), ((112, 216), (124, 212)),
        ]
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.stroke(from: (110, 218), loop, width: 4, depth: 1),
            GoodNotesFixture.ruledLine([(330, 330), (550, 330), (550, 550)], width: 4, depth: 2),
        ])])
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        let page = try await pages(made, in: library)[0]
        let file = try GoodNotesFile(fixture.data)
        let theirs = try file.content(of: file.pages[0]).items.compactMap { if case .stroke(let stroke) = $0 { stroke } else { nil } }
        #expect(page.ink.strokes.count == 2 && theirs.count == 2)
        for (ours, theirs) in zip(page.ink.strokes, theirs) {
            let path = CGMutablePath()
            path.move(to: theirs.start)
            for curve in theirs.curves { path.addQuadCurve(to: curve.end, control: curve.control) }
            func stroked(_ grown: Double) -> CGPath {
                path.copy(strokingWithWidth: theirs.width + grown, lineCap: .round, lineJoin: .round, miterLimit: 1).normalized(using: .winding)
            }
            let drawn = ours.outline.normalized(using: .winding)
            // Half on each side of the line.
            #expect(drawn.subtracting(stroked(0.25)).isEmpty, "ink outside GoodNotes' line")
            #expect(stroked(theirs.isRuled ? -0.5 : -0.25).subtracting(drawn).isEmpty, "GoodNotes' line without ink")
        }
    }

    /// GoodNotes gives a radius at each point; ours come from how hard the
    /// pen is pressed there, drawn by the engine.
    @Test("A line whose width changes is drawn as wide as GoodNotes', by the fountain pen or the brush", arguments: [
        ([1.0, 1.5, 2.2, 1.6, 1.1, 0.9], PenKind.fountain), ([1.4, 2.5, 5.6, 5, 3, 1.2], .brush),
    ])
    func changingWidths(radii: [Double], kind: PenKind) async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let curves = (0..<5).map { step in
            let x = 110 + 44 * Double(step)
            return (control: (x + 22, step % 2 == 0 ? 90.0 : 130.0), end: (x + 44, 110.0))
        }
        let fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
            GoodNotesFixture.changing(from: (110, 110), curves, radii: radii, depth: 1),
        ])])
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        #expect(made.differences.isEmpty)
        let stroke = try #require(try await pages(made, in: library)[0].ink.strokes.first)
        #expect(stroke.pen.kind == kind)
        let knots = stroke.drawn.pieces.flatMap(\.self)
        // At each curve's end but the last, which a brush draws to a point.
        for (index, radius) in radii.enumerated().dropFirst().dropLast() {
            let at = CGPoint(x: 60 + 24 * Double(index), y: 60)
            let knot = try #require(knots.min { hypot(Double($0.x) - at.x, Double($0.y) - at.y) < hypot(Double($1.x) - at.x, Double($1.y) - at.y) })
            #expect(abs(Double(knot.r) - radius * 6 / 11) < 0.1, "the radius at \(at) is \(knot.r)")
        }
    }

    @Test("Tape, a turned picture, an ellipse and typed text are where GoodNotes has them")
    func placedThings() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        typealias Fixture = GoodNotesFixture
        let words = [
            Fixture.run("Mitosis ", font: "Georgia", size: 24), Fixture.run("bold", isBold: true), Fixture.run("slant", isItalic: true),
            Fixture.run("page", link: "https://example.com"), Fixture.run("site", highlight: .color(0, 1, 0), link: "www.example.com"),
            Fixture.run("clear", highlight: .color(1, 1, 1, 0), link: "not one"),
        ]
        var fixture = Fixture(pages: [.init(order: "a", elements: [
            Fixture.stroke(from: (110, 110), [((220, 110), (330, 110))], depth: 1),
            // An upright nib 44 long, going across: a strip over the line.
            Fixture.changing(from: (110, 110), [((220, 110), (330, 110))], radii: [22, 22], flatness: 0.1, color: .color(1, 0, 0), isTape: true, depth: 2),
            Fixture.image("photo", x: 440, y: 440, width: 220, height: 110, angle: .pi / 2, depth: 3),
            Fixture.ellipse(at: (330, 880), radii: (110, 55), angle: .pi / 2, depth: 4),
            Fixture.textBox(x: 440, y: 880, text: words, size: (100, 29), depth: 5),
        ])])
        fixture.attachments = ["photo": try picture(40, 20)]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        #expect(made.differences.map(\.kind) == [.links])
        let page = try await pages(made, in: library)[0]

        let photo = try #require(page.layers.first { $0.raised == nil && $0.payload.kind == .image })
        // A quarter turn clockwise: its left top corner is on the right.
        let corner = photo.transform.apply(x: 0, y: 0), opposite = photo.transform.apply(x: 1, y: 1)
        #expect(hypot(corner.x - 330, corner.y - 210) < 1e-3 && hypot(opposite.x - 270, opposite.y - 330) < 1e-3, "\(photo.transform)")

        let tape = try #require(page.layers.first { $0.raised != nil })
        #expect(tape.tape?.color == RGBA8(red: 255, green: 0, blue: 0, alpha: 255), "tape is tape here too")
        let strip = CGRect(x: tape.transform.tx, y: tape.transform.ty, width: tape.transform.a, height: tape.transform.d)
        #expect(abs(strip.minY - 48) < 0.05 && abs(strip.maxY - 72) < 0.05 && abs(strip.minX - 58.8) < 0.05 && abs(strip.maxX - 181.2) < 0.05, "\(strip)")

        let ring = page.ink.strokes[1]
        #expect(ring.isHeldShape)
        let round = ring.outline.boundingBoxOfPath.insetBy(dx: 12.0 / 11, dy: 12.0 / 11)
        #expect(abs(round.width - 60) < 0.3 && abs(round.height - 120) < 0.3 && abs(round.midX - 180) < 0.1 && abs(round.midY - 480) < 0.1, "\(round)")

        let text = try #require(page.layers.compactMap { if case .text(let text) = $0.payload { text } else { nil } }.first)
        #expect(text.runs.map(\.string) == ["Mitosis ", "bold", "slant", "page", "site", "clear"])
        #expect(text.runs.map(\.bold) == [false, true, false, false, false, false] && text.runs.map(\.italic) == [false, false, true, false, false, false])
        #expect(text.runs.map(\.style.font) == [.family("Georgia"), .system, .system, .system, .system, .system])
        #expect(text.runs.map(\.link) == [nil, nil, nil, "https://example.com", "https://www.example.com", nil])
        #expect(text.runs.map(\.highlight) == [nil, nil, nil, nil, "#00FF00B3", nil])
        #expect(text.runs.last?.underline == true, "a link that opens nothing here")
        // Ten units in from the box's corner, and wide enough for one line.
        #expect(abs(text.rect.x - 450 * 6 / 11) < 1e-3 && abs(text.rect.y - 890 * 6 / 11) < 1e-3)
        let whole = TextTypesetting.size(of: text.runs, width: 10_000)
        #expect(text.rect.width >= whole.width && text.rect.height == whole.height)
    }

    @Test("A sticky note comes in as one, what is written on it held by it and its words typed on it, turned with a turned page")
    func stickyNotes() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        typealias Fixture = GoodNotesFixture
        let line = [(control: (100.0, 110.0), end: (200.0, 110.0))]
        let elements = [
            Fixture.stroke(from: (110, 330), [((220, 330), (330, 330))], depth: 1),
            Fixture.stickyNote(id: "note", x: 110, y: 220, side: 440, text: "Mitosis", depth: 2),
            Fixture.stroke(from: (10, 110), line, depth: 3, parent: "note"),
            Fixture.stickyNote(id: "over", x: 330, y: 440, side: 440, text: "", depth: 4),
        ]
        let turned = Fixture.Page(order: "b", elements: elements)
        var fixture = Fixture(pages: [.init(order: "a", elements: elements), turned])
        fixture.extraEvents = [Fixture.change(turned.id, kind: 63, to: Proto().integer(1, 1), count: 1)]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        #expect(made.differences.isEmpty)
        let pages = try await pages(made, in: library)
        for page in pages {
            let notes = page.layers.filter { $0.sticky != nil }
            try #require(notes.count == 2 && page.layers.count == 2)
            #expect(notes[0].sticky?.text?.string == "Mitosis" && notes[1].sticky?.text == nil)
            #expect(notes.allSatisfy { $0.sticky?.width == 240 && abs($0.paperScale - 1) < 1e-9 } && notes[1].raised! > notes[0].raised!)
            #expect(page.ink.strokes.map { $0.hold?.layer } == [nil, notes[0].id])
            // 60 down the note's own paper, however it is turned.
            let start = try #require(page.ink.strokes[1].pagePoints.first).applying(notes[0].paperToPage.inverted())
            #expect(abs(start.x - 10 * 6 / 11) < 0.02 && abs(start.y - 60) < 0.02, "\(start)")
        }
        #expect(abs(pages[1].layers[0].paperToPage.b - 1) < 1e-9)
    }

    @Test("A whiteboard comes in as a whiteboard, its middle on ours and opened on all of it", arguments: [4000.0, 40_000, 400_000])
    func whiteboard(reach: Double) async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        // GoodNotes' boards have their middle a long way from zero.
        let x = 250_000.0, y = 250_100.0
        var fixture = GoodNotesFixture(pages: [
            .init(order: "a", size: nil, elements: [
                GoodNotesFixture.stroke(from: (x - reach, y - 50), [((x, y), (x + reach, y + 50))], depth: 1),
                GoodNotesFixture.image("photo", x: x - 20, y: y - 20, width: 40, height: 20, depth: 2),
                GoodNotesFixture.box(x: x - 40, y: y + 20, width: 80, height: 20, text: "Cell", depth: 3),
            ]),
            .init(order: "b", size: nil),
        ])
        fixture.attachments = ["photo": try picture(40, 20)]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        let store = try await library.store.package(at: made.item.relativePath)
        let index = try await store.load().index
        #expect(made.item.document == .whiteboard && made.differences == (reach > 200_000 ? [ImportDifference(.sizes, 1, on: index.pages[0].id)] : []))
        #expect(index.kind == .whiteboard && index.pages.count == 2 && index.appearance == .light)
        let board = try await store.loadPage(index.pages[0].id)
        #expect(board.faults.isEmpty)
        let stroke = try #require(board.ink?.strokes.first)
        // As long as it was, unless that is more than a board is wide.
        let length = min(2 * reach * 6 / 11, 2 * BoardExtent.halfEdge)
        #expect(abs(stroke.bounds.midX) < 1 && abs(stroke.bounds.midY) < 1 && abs(stroke.bounds.width - length) < 5, "\(stroke.bounds)")
        // The photo, and the shape's border and its words, which a board
        // takes as a clipping.
        #expect(board.layers.map(\.payload.kind) == [.image, .pdf] && board.ink?.strokes.count == 2)
        let view = try #require(await store.readView())
        let camera = try #require(view.cameras[index.pages[0].id])
        #expect(view.currentPageID == index.pages[0].id && camera.centre == .zero)
        #expect(Renderer.cover(at: camera).contains(stroke.bounds) || camera.zoom == BoardCamera.minimumZoom)
        // It opens, and can be written on and saved.
        let notebook = try await Notebook.open(store: store, schedule: fast)
        notebook.windowChanged(to: index.pageIDs)
        for page in index.pageIDs { try await waitUntil { notebook.state(of: page)?.content != nil } }
        #expect(notebook.state(of: index.pages[0].id)?.content?.ink.strokes.count == 2)
    }

    @Test("What was written along GoodNotes' dots is along ours, as far from them as it was, and a scaled board's marks are scaled with it", arguments: [600.0, 400_000])
    func lineUp(reach: Double) async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        // Lines a few units over a row of dots, where a hand writes, and the
        // corner of nothing on the grid.
        let over = 3.0, rows = [0, 1, 4, 9], columns = [0.0, 7, 12]
        let fixture = GoodNotesFixture(pages: [
            .init(order: "a", size: nil, elements: rows.enumerated().map { number, row in
                let y = 250_000 + 25 * Double(row) - over, x = 250_000 + 25 * columns[number % 3]
                return GoodNotesFixture.stroke(from: (x, y), [((x + reach / 2, y), (x + reach, y))], depth: UInt64(number + 1))
            }),
            .init(order: "b", size: nil), .init(order: "c", size: nil, ground: UUID().uuidString), .init(order: "d", size: nil, color: .color(0, 0, 0)),
        ])
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        let boards = try await library.store.space.loadWhiteboard(#require(made.item.notebookID)).boards
        #expect(boards.map(\.ground.kind) == [.dotted, .dotted, .blank, .dotted] && boards.allSatisfy { $0.ground.marks != nil })
        let content = try await pages(made, in: library)[0], ground = boards[0].ground, spacing = try #require(ground.spacing)
        // 25 of GoodNotes' units.
        let scale = spacing / (150.0 / 11)
        #expect(reach < 1000 ? abs(scale - 1) < 1e-9 : scale < 0.65)
        func after(_ value: Double, _ origin: Double) -> Double { (value - origin) / spacing - ((value - origin) / spacing).rounded(.down) }
        for stroke in content.ink.strokes {
            let first = try #require(stroke.samples.first), start = CGPoint(x: Double(first.x) / StrokeSample.positionUnits, y: Double(first.y) / StrokeSample.positionUnits)
            #expect(abs(after(start.y, ground.origin.y) - (1 - over / 25)) < 2e-3, "\(start) over \(ground.origin)")
            #expect(min(after(start.x, ground.origin.x), 1 - after(start.x, ground.origin.x)) < 2e-3)
        }
        let kinds = made.differences.map(\.kind)
        #expect(kinds == (reach < 1000 ? [.grounds, .colors] : [.grounds, .colors, .sizes]))
        #expect(made.differences[0].page == boards[2].id.page && made.differences[1].page == boards[3].id.page)
    }

    @Test("Each way a notebook differs is counted by itself, with the first page it is on, and a board keeps the name somebody gave it")
    func differences() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        func line(_ y: Double, dashes: [Double] = [], depth: UInt64) -> GoodNotesFixture.Element {
            GoodNotesFixture.stroke(from: (110, y), [((220, y), (330, y))], depth: depth, dashes: dashes)
        }
        var fixture = GoodNotesFixture(pages: [
            .init(order: "a", elements: [line(100, depth: 1)]),
            .init(order: "b", elements: [line(100, dashes: [10, 14], depth: 1), line(200, dashes: [0, 7], depth: 2), GoodNotesFixture.pencil(from: (100, 300), to: (300, 300), width: 4, depth: 3)]),
            .init(order: "c", paper: "gone", elements: [
                line(100, dashes: [10, 14], depth: 1), .init(kind: 77, body: Proto().integer(1, 1)),
                GoodNotesFixture.textBox(x: 100, y: 500, text: [GoodNotesFixture.run("See", link: "goodnotes://page/3")], size: (200, 40), depth: 2),
            ]),
        ])
        fixture.attachments = ["audio": GoodNotesFixture.audio(1), "damaged": Data([1])]
        fixture.extraEvents = [
            GoodNotesFixture.recording(attachment: "audio"), GoodNotesFixture.recording(attachment: "damaged"), GoodNotesFixture.recording(attachment: "nowhere"),
            GoodNotesFixture.outlined(fixture.pages[1].id, "one", title: "Cells"), GoodNotesFixture.outlined(fixture.pages[1].id, "one", title: "The cell"),
            GoodNotesFixture.outlined(fixture.pages[2].id, title: "Organelles"),
            Proto().string(1, fixture.pages[1].id.uuidString).message(77, Proto().integer(1, 1)),
        ]
        let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
        let ids = try await pages(made, in: library).map(\.record.id)
        #expect(made.differences == [
            ImportDifference(.things, 1, on: ids[2]), ImportDifference(.papers, 1, on: ids[2]), ImportDifference(.recordings, 2),
            ImportDifference(.outline, 2, on: ids[1]),
            ImportDifference(.changes, 1, on: ids[1]), ImportDifference(.pencil, 1, on: ids[1]),
            ImportDifference(.links, 1, on: ids[2]),
        ])
        // The dashed lines and the dotted one came in as they were.
        let lines = try await pages(made, in: library).map { page in page.ink.strokes.map(\.pen.line) }
        #expect(lines == [[.solid], [.dashed, .dotted, .solid], [.dashed]])

        var board = GoodNotesFixture(pages: [.init(order: "a", size: nil), .init(order: "b", size: nil)])
        board.extraEvents = [GoodNotesFixture.change(board.pages[1].id, kind: 64, to: Proto().string(1, "Heart"), count: 1)]
        let whiteboard = try #require(try await library.importGoodNotes(board.data, named: "", in: "") { _, _ in })
        #expect(try await library.store.space.loadWhiteboard(#require(whiteboard.item.notebookID)).boards.map(\.name) == [nil, "Heart"])
        #expect(whiteboard.differences.isEmpty)
    }

    @Test("A notebook with a whiteboard among its pages keeps it as a page round everything on it")
    func whiteboardAmongPages() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        for reach in [4000.0, 400_000.0] {
            let fixture = GoodNotesFixture(pages: [
                .init(order: "a", size: nil, elements: [GoodNotesFixture.stroke(from: (-reach, -50), [((0, 0), (reach, 50))], depth: 1)]),
                .init(order: "b"),
            ])
            let made = try #require(try await library.importGoodNotes(fixture.data, named: "", in: "") { _, _ in })
            let page = try await pages(made, in: library)[0]
            #expect(page.record.geometry.isWithinBounds)
            let bounds = page.ink.strokes[0].outline.boundingBoxOfPath
            let whole = CGRect(x: 0, y: 0, width: page.record.width, height: page.record.height)
            #expect(whole.contains(bounds) && bounds.width > whole.width * 0.8)
        }
    }

    @Test("An import that is refused or stopped leaves nothing behind")
    func leavesNothing() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let line = [(control: (220.0, 110.0), end: (330.0, 110.0))]
        let page = GoodNotesFixture.Page(order: "a", elements: [
            GoodNotesFixture.stroke(from: (110, 110), line, depth: 1),
            GoodNotesFixture.image("photo", x: 0, y: 0, width: 220, height: 220, depth: 2),
        ])
        var second = page
        second.id = UUID()
        second.order = "b"
        let data = GoodNotesFixture(pages: [page, second], attachments: ["photo": try picture(20, 20)]).data
        // Where every notebook's assets are, a directory named for each.
        let assets = library.store.space.assetsDirectory(of: NotebookID()).deletingLastPathComponent()
        func kept() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? [] }

        await #expect(throws: LibraryError.goodNotes(.notGoodNotes)) {
            try await library.importGoodNotes(Data("%PDF".utf8), named: "", in: "") { _, _ in }
        }
        // The folder went while the pages were being made.
        await #expect(throws: LibraryError.self) {
            try await library.importGoodNotes(data, named: "", in: "Nowhere") { _, _ in }
        }
        #expect(kept().isEmpty)
        // Stopped with one page in.
        var begun: [String] = []
        var stopped: Task<GoodNotesImport?, any Error>?
        stopped = Task { @MainActor in
            try await library.importGoodNotes(data, named: "", in: "") { made, _ in
                if made == 1 {
                    begun = kept()
                    stopped?.cancel()
                }
            }
        }
        #expect(try await stopped?.value == nil)

        #expect(try await library.store.list(folder: "").isEmpty)
        #expect(kept().isEmpty)
        let id = NotebookID(raw: try #require(begun.first.flatMap { UUID(uuidString: $0) }))
        #expect(try await library.store.space.root(of: id) == nil)
    }
}
