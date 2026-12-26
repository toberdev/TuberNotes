import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRecording
@testable import TNRender

/// `Fixtures/Golden/v<N>/` (`Docs/Contract.md`, *A golden corpus pins every
/// version the format has written*): a library as a build at space schema
/// N left it, its space and its assets, and `manifest.sha256` naming every
/// file in it with its digest. What the generator wrote is spelled here
/// once, for it and for the tests that read the corpus back.
enum Golden {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Golden", isDirectory: true)
    /// The space's schema version (`SCHEMA_VERSION` in `crates/tubercore`).
    static let schema = 10
    static let current = corpus(schema)
    static func corpus(_ version: Int) -> URL { directory.appendingPathComponent("v\(version)", isDirectory: true) }
    /// Those that hold one library, but for what the later number added, so
    /// that the same tests read them all. 7, 8 and 9 are what a real library was
    /// left at.
    static let alike = [7, 8, 9, schema]
    /// `layers` as the corpus at `version` has them: 8 added the table.
    static func held(_ layers: [Layer], at version: Int) -> [Layer] { version < 8 ? layers.filter { $0.table == nil } : layers }
    static let manifestName = "manifest.sha256"
    static let spaceName = "Library.tnspace"

    static let blank = "Blank.tubernotes"
    static let pages = "Pages.tubernotes"
    static let papers = "Templates.tubernotes"
    static let physics = "Physics"
    static let lecture = "Physics/Lecture.tubernotes"
    static let week = "Physics/Week 1"
    static let worksheet = "Physics/Week 1/Worksheet.tubernotes"
    static let physicsDecoration = FolderDecoration(color: .blue, symbol: .school)
    static let marks = ["Homework 1", ""]
    /// Blank's first page: one of the assistant's notes, beside the first
    /// line of ink.
    static let note = NoteLayer(
        rect: PageRect(x: 430, y: 46, width: 150, height: 16),
        anchor: PageRect(x: 70, y: 44, width: 352, height: 20),
        text: "a fountain pen at its thinnest"
    )

    /// Three strips of tape on that page: one over the third line of ink, one
    /// turned a little, and one that is locked.
    static let tapes = [
        (TapeLayer(color: TapeLayer.colors[0]), PageSpaceTransform.unitSquare(to: PageRect(x: 100, y: 118, width: 140, height: 28))),
        (TapeLayer(color: TapeLayer.colors[2]), PageSpaceTransform(a: 150, b: 15, c: -2.5, d: 25, tx: 420, ty: 480)),
        (TapeLayer(color: TapeLayer.colors[1]), PageSpaceTransform.unitSquare(to: PageRect(x: 100, y: 640, width: 90, height: 28))),
    ]

    /// Its sticky notes: one written on, one turned and typed on, and one
    /// written on and folded up, with a line on the first and the third that
    /// runs past its edge.
    static let stickies = [
        (StickyNote(width: 168, height: 156, color: StickyNote.colors[0]), PageSpaceTransform.unitSquare(to: PageRect(x: 420, y: 520, width: 168, height: 156))),
        (StickyNote(width: 200, height: 120, color: StickyNote.colors[1], text: words("exam likes this", on: 200)),
         PageSpaceTransform(a: 200, b: -10, c: 6, d: 120, tx: 60, ty: 380)),
        (StickyNote(width: 100, height: 80, color: StickyNote.colors[4]), PageSpaceTransform.unitSquare(to: PageRect(x: 300, y: 380, width: 150, height: 120))),
    ]
    /// The whiteboard's one note, on its first board, over the middle's own
    /// tiles, with a line on it.
    static let boardSticky = Layer(
        id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000571CC")!),
        transform: .unitSquare(to: PageRect(x: -300, y: -250, width: 336, height: 312)),
        payload: .sticky(StickyNote(width: 168, height: 156, color: StickyNote.colors[2])), raised: 1_900_000_000_000
    )

    /// The tables on the second page of Templates, as they were put there: one
    /// with words and writing, a color on a row and one on a column, whose
    /// third row was then deleted with the line in it and whose last column was
    /// moved to the front; and one that is turned.
    static let tables: [Layer] = {
        func id(_ n: Int) -> UUID { UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000\(String(format: "%05d", n))")! }
        func typed(_ string: String, _ paragraphs: [TextParagraph] = []) -> CellWords { CellWords(runs: [TextRun(string: string, style: .body)], paragraphs: paragraphs)! }
        let columns = [
            TableLayer.Column(id: TableColumnID(raw: id(10)), width: 120), TableLayer.Column(id: TableColumnID(raw: id(11)), width: 150, alignment: .center, color: TableLook.colors[3].color),
            TableLayer.Column(id: TableColumnID(raw: id(12)), width: 90, alignment: .trailing),
        ]
        let whole = TableLayer(columns: columns, rows: [
            TableLayer.Row(id: TableRowID(raw: id(20)), height: 44, words: [columns[0].id: typed("Test"), columns[1].id: typed("Use it when"), columns[2].id: typed("Example")]),
            TableLayer.Row(id: TableRowID(raw: id(21)), height: 64, color: TableLook.colors[1].color, words: [columns[0].id: typed("Integral")]),
            TableLayer.Row(id: TableRowID(raw: id(22)), height: 64, words: [columns[1].id: typed("a row deleted")]),
            TableLayer.Row(id: TableRowID(raw: id(23)), height: 80, words: [columns[0].id: typed("Ratio\nRoot", [.done, .todo])]),
        ], hasHeader: true)
        let turned = TableLayer(
            columns: (30..<32).map { TableLayer.Column(id: TableColumnID(raw: id($0)), width: 80) }, rows: [TableLayer.Row(id: TableRowID(raw: id(40)), height: 64)]
        )
        return [
            Layer(id: LayerID(raw: id(1)), transform: .translation(x: 60, y: 120), payload: .table(whole), raised: 1_900_000_000_000),
            Layer(id: LayerID(raw: id(2)), transform: PageSpaceTransform(a: 1.2, b: 0.2, c: -0.2, d: 1.2, tx: 200, ty: 520), payload: .table(turned), raised: 1_900_000_000_001),
        ]
    }()
    /// A line in each of three of the first's cells, and one in the turned
    /// one's second.
    static func tableInk() throws -> [InkStroke] {
        try [(0, 1, 1), (0, 2, 2), (0, 3, 0), (1, 0, 1)].map { table, row, column in
            let places = try #require(TablePlaces(tables[table])), cell = places.table.cell(row, column), paper = try #require(places.paper(of: cell))
            let from = CGPoint(x: 10, y: 30).applying(paper.toPage), to = CGPoint(x: 70, y: 34).applying(paper.toPage)
            return try #require(try line(.ball, .thin, from: (from.x, from.y), to: (to.x, to.y)).held(by: paper))
        }
    }
    /// The first one after its row was deleted and its column moved.
    static let editedTable: Layer = {
        let table = tables[0].table!
        return tables[0].with(table.with(columns: [table.columns[2], table.columns[0], table.columns[1]], rows: [table.rows[0], table.rows[1], table.rows[3]]))
    }()
    /// The plies of the third page of Templates, from the lowest: the page's
    /// own first.
    static let plies: [(name: String, isHidden: Bool, isLocked: Bool, seenThrough: Int)] = [
        ("Color", false, false, 40), ("Terms", true, false, 0), ("Outline", false, true, 0), ("Labels", false, false, 0),
    ]
    /// How far down the page the line on each is, on its table's cell or its
    /// note for the two that have one.
    static let plyLines = [100.0, 220, 460, 640]

    /// The whiteboard's, with a line in its last cell.
    static let boardTable: Layer = {
        func id(_ n: Int) -> UUID { UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000\(String(format: "%05d", n))")! }
        return Layer(
            id: LayerID(raw: id(3)), transform: PageSpaceTransform(a: 2, b: 0, c: 0, d: 2, tx: -900, ty: -260), payload: .table(TableLayer(
                columns: (50..<52).map { TableLayer.Column(id: TableColumnID(raw: id($0)), width: 100) }, rows: (60..<62).map { TableLayer.Row(id: TableRowID(raw: id($0)), height: 64) }
            )), raised: 1_900_000_000_003
        )
    }()

    /// The shapes on its last page, under its links: each form, two of them
    /// with words and one turned, and an arrow of each route between them, the
    /// last with one end loose.
    static let shapes: [Layer] = {
        let shapes = ShapeForm.allCases.enumerated().map { n, form in
            let place = PageRect(x: 60 + 170 * Double(n % 3), y: 260 + 160 * Double(n / 3), width: form.size.width, height: form.size.height)
            let turn = n == 4 ? PageSpaceTransform(a: 130, b: 20, c: -18, d: 116, tx: place.x + 12, ty: place.y) : .unitSquare(to: place)
            let shape = ShapeLayer(
                width: form.size.width, height: form.size.height, form: form, fill: n == 0 ? nil : ShapeLayer.fills[n % 6].color,
                border: ShapeLayer.lines[n % 4].color, line: LineLook.allCases[n % 3], text: n < 2 ? TextLayer(
                    rect: PageRect(x: 8, y: 28, width: 144, height: 24), runs: [TextRun(string: ["Glucose", "Pyruvate"][n], style: .body)], alignment: .center
                ) : nil
            )
            return Layer(id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000005A0\(10 + n)")!), transform: turn, payload: .shape(shape))
        }
        func arrow(_ n: Int, _ from: ArrowEnd, _ to: ArrowEnd, _ look: ArrowLook, _ text: TextLayer? = nil) -> Layer {
            Layer(
                id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000005A1\(10 + n)")!), transform: .identity,
                payload: .arrow(ArrowLayer(from: from, to: to, look).with(text: .some(text)))
            )
        }
        func on(_ side: ShapeSide, _ n: Int) -> ArrowEnd { ArrowEnd(on: side, of: shapes[n])! }
        let words = TextLayer(rect: PageRect(x: -40, y: -9, width: 80, height: 18), runs: [TextRun(string: "no oxygen", style: .body)], alignment: .center)
        return shapes + [
            arrow(0, on(.right, 0), on(.left, 1), ArrowLook()), arrow(1, on(.bottom, 1), on(.top, 4), ArrowLook(route: .curved), words),
            arrow(2, on(.right, 2), on(.top, 7), ArrowLook(color: ShapeLayer.lines[2].color, line: .dashed, route: .stepped, isTwoHeaded: true)),
            arrow(3, on(.bottom, 6), ArrowEnd(at: PagePoint(x: 200, y: 740)), ArrowLook(line: .dotted)),
        ]
    }()

    /// One of each on the whiteboard's first board, drawn larger than their own
    /// points are.
    static let boardShapes: [Layer] = {
        let box = Layer(
            id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000005A2F0")!),
            transform: .unitSquare(to: PageRect(x: 100, y: -250, width: 320, height: 160)),
            payload: .shape(ShapeLayer(width: 160, height: 80, form: .rounded, fill: ShapeLayer.fills[3].color, border: ShapeLayer.lines[3].color)), raised: 1_900_000_000_001
        )
        return [box, Layer(
            id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000005A2F1")!), transform: .identity,
            payload: .arrow(ArrowLayer(from: ArrowEnd(on: .right, of: box)!, to: ArrowEnd(at: PagePoint(x: 700, y: -100)), ArrowLook(), scale: 2)), raised: 1_900_000_000_002
        )]
    }()

    /// What is saved to use again: one of everything an element can hold, and
    /// one of two strokes.
    static let elementNames = ["Glycolysis", "Signature"]
    static let elementPhoto = AssetRef(id: AssetID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000A57E3")!), format: .heic)
    static let elementLayers: [Layer] = {
        func id(_ n: Int) -> LayerID { LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000E1E0\(n)")!) }
        let photo = ImageLayer(asset: elementPhoto, naturalSize: PixelSize(width: 120, height: 160))
        let away = LinkTarget.externalPage(notebook: NotebookID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000E1EA0")!), page: PageID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000E1EB0")!))
        return [
            Layer(id: id(1), transform: .unitSquare(to: PageRect(x: 0, y: 0, width: 120, height: 160)), payload: .image(photo)),
            Layer(id: id(2), transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: 0, y: 180, width: 160, height: 24), runs: [TextRun(string: "Glucose to pyruvate", style: .body)], alignment: .leading
            ))),
            Layer(id: id(3), transform: .identity, payload: .link(LinkLayer(rect: PageRect(x: 0, y: 220, width: 100, height: 24), target: away))),
            Layer(id: id(4), transform: .unitSquare(to: PageRect(x: 0, y: 250, width: 100, height: 28)), payload: .tape(TapeLayer(color: TapeLayer.colors[0]))),
            Layer(id: id(5), transform: .unitSquare(to: PageRect(x: 200, y: 0, width: 168, height: 156)), payload: .sticky(stickies[0].0), raised: 1_900_000_000_000),
            tables[0].withTransform(.translation(x: 400, y: 0)),
        ] + shapes[..<2] + [shapes[ShapeForm.allCases.count]]
    }()
    /// A line on nothing, one on its sticky note and one in its table.
    static func elementInk() throws -> Ink {
        Ink(strokes: [
            try line(.ball, .medium, from: (0, 300), to: (200, 300)),
            try #require(try line(.ball, .thin, from: (220, 40), to: (340, 40)).held(by: elementLayers[4])),
            [elementLayers[5]].landing(try line(.ball, .thin, from: (420, 80), to: (500, 82)), from: CGPoint(x: 420, y: 80)),
        ])
    }

    /// Pages lying on the whiteboard's last board, one on each of the saved
    /// templates' papers, side by side, the second of them turned.
    static let leaves: [Layer] = papersNow.enumerated().map { n, paper in
        let x = Double(n) * 700
        return Layer(
            id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000005A3\(10 + n)")!),
            transform: n == 1 ? PageSpaceTransform(a: 0, b: 612, c: -792, d: 0, tx: x + 792, ty: 900) : .unitSquare(to: PageRect(x: x, y: 0, width: 612, height: 792)),
            payload: .leaf(PageLeaf(width: 612, height: 792, paper: paper)), raised: n == 2 ? 1_900_000_000_003 : nil
        )
    }.stacked

    /// The box round where `transform` puts a layer.
    static func box(_ transform: PageSpaceTransform) -> PageRect {
        let box = CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform.affine)
        return PageRect(x: box.minX, y: box.minY, width: box.width, height: box.height)
    }

    static func words(_ string: String, on width: Double) -> TextLayer {
        let column = StickyNote.column(on: width)
        return TextLayer(rect: PageRect(x: column.x, y: column.y, width: column.width, height: 24), runs: [TextRun(string: string, style: .body)], alignment: .leading)
    }

    /// The papers of the pages in Pages, as they were added. The first and
    /// the third are in its trash.
    static let templates = [
        PageTemplate(.grid, spacing: 12, color: .dark),
        PageTemplate(.lined, spacing: 20, layout: .cornell, color: .yellow),
        PageTemplate(.dotted, spacing: 30, color: .blue),
        PageTemplate(.blank, color: .green),
    ]
    static let trashedMark = "Put away"
    /// Its side tabs, by the place in `templates` of the page each stands at:
    /// one there, and one at a page in the trash.
    static let sideTabs: [(name: String, color: LabelColor, page: Int)] = [("Homework", .yellow, 1), ("Lab", .green, 2)]
    /// The library's tags, the second called something else since it was put
    /// on, and the places of the pages each is on: one in the trash.
    static let tags: [(tag: NoteTag, now: String?, pages: [Int])] = [
        (NoteTag(id: TagID(of: "exam 2"), name: "exam 2", color: .red), nil, [1, 2]), (NoteTag(id: TagID(of: "ask"), name: "ask", color: .blue), "ask in office hours", [1]),
    ]
    static let deletedTag = NoteTag(id: TagID(of: "todo"), name: "todo", color: .gray)

    /// What a person can make in the template editor, with every key a drawn
    /// paper may carry between them: the pages of Templates, and saved
    /// templates each.
    static let newTemplates = [
        PageTemplate(
            .lined, spacing: 22,
            layout: PaperLayout(
                margins: .init(top: 90, bottom: 40, leading: 30, trailing: 24), columns: 2, rows: 2, gap: 12, frames: true, header: true,
                side: .init(at: 0.25, double: true, clear: true), footer: 0.2, checkboxes: true
            ),
            color: .custom(RGBA8(red: 0xF4, green: 0xC2, blue: 0xC2, alpha: 0xFF)), weight: 0.75,
            lineColor: RGBA8(red: 0x33, green: 0x66, blue: 0xCC, alpha: 0xFF), marginColor: RGBA8(red: 0x20, green: 0x80, blue: 0x50, alpha: 0xFF),
            artwork: TemplateArtwork(asset: printed[0], sourcePageIndex: 0, keepsColors: true)
        ),
        PageTemplate(.lined, spacing: 7, layout: PaperLayout(margins: .init(top: 84), staff: .init(lines: 5, gap: 45))),
        PageTemplate(
            .blank, layout: PaperLayout(margins: .init(top: 108, bottom: 36, leading: 36, trailing: 36), columns: 7, rows: 6, frames: true),
            color: .custom(RGBA8(red: 0x5A, green: 0x10, blue: 0x30, alpha: 0xFF)), weight: 1, artwork: TemplateArtwork(asset: printed[1])
        ),
        PageTemplate(.grid, layout: PaperLayout(margins: .init(top: 40, bottom: 40, leading: 40, trailing: 40)), weight: 0.25),
        PageTemplate(.dotted, spacing: 9, layout: PaperLayout(margins: .init(top: 72)), color: .dark, weight: 1.5),
    ]
    /// Pages of a day, a week that begins on a Monday, and a month whose first
    /// row begins in the month before.
    static let planners = [
        PageTemplate.blank.with(planner: Planner(.day, from: PlannerDay(number: 20_810))),
        PageTemplate(.blank, color: .yellow, weight: 1).with(planner: Planner(.week, from: PlannerDay(number: 20_808))),
        PageTemplate.blank.with(planner: Planner(.month, of: PlannerDay(number: 20_810), firstWeekday: 1)),
    ]
    /// What this build writes: the earlier versions have `newTemplates` alone.
    static let papersNow = newTemplates + planners
    static let printed = [
        AssetRef(id: AssetID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000A57E1")!), format: .pdf),
        AssetRef(id: AssetID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000A57E2")!), format: .heic),
    ]
    /// A saved template's name, by its place in `papersNow`.
    static func templateName(_ place: Int) -> String { "Template \(place + 1)" }

    /// What was recorded into Lecture, a pause in the middle of it and its
    /// words read; the whiteboard has one with neither a name nor words.
    static let recording = Recording(
        id: RecordingID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-000000005EC0")!),
        audio: AssetRef(id: AssetID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000005EC0A5")!), format: .m4a),
        stretches: [RecordingStretch(start: 1_797_980_000_000, length: 600), RecordingStretch(start: 1_797_980_060_000, length: 400)],
        name: "Limits",
        transcript: Transcript(language: "en-US", lines: [
            TranscriptLine(start: 0, end: 580, text: "A limit is what a function approaches."), TranscriptLine(start: 620, end: 990, text: "Next, continuity."),
        ])
    )
    static let unread = Recording(
        id: RecordingID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-000000005EC1")!),
        audio: AssetRef(id: AssetID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000005EC1A5")!), format: .m4a),
        stretches: [RecordingStretch(start: 1_797_990_000_000, length: 1000)]
    )

    /// The lecture's flashcards: one of everything a card can hold, its answer
    /// beneath tape, answered on both sides of midnight; and one paused, with
    /// no page and nothing answered. And the whiteboard's one.
    static let cardIDs = (0..<3).map { CardID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000000CA0\($0)")!) }
    static let cardReviews = [(1_797_980_400_000, 20_809, CardAnswer.again), (1_797_981_100_000, 20_809, .hard), (1_798_066_800_000, 20_810, .good), (1_798_300_000_000, 20_813, .easy)]
        .enumerated().map { n, one in
            CardReview(id: ReviewID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000CA0A\(n)")!), at: Int64(one.0), day: StudyDay(number: one.1), answer: one.2)
        }
    static func cards(page: PageID, board: PageID) throws -> [Flashcard] {
        let typed = Layer(id: LayerID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-0000000CA1A0")!), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 0, y: 0, width: 180, height: 24), runs: [TextRun(string: "Where is it made?", style: .body)], alignment: .leading
        )))
        let words = ElementDrawing(ink: Ink(), layers: [typed]), line = ElementDrawing(ink: Ink(strokes: [try line(.ball, .medium, from: (8, 262), to: (90, 262))]), layers: [])
        return [
            Flashcard(id: cardIDs[0], question: ElementDrawing(ink: try elementInk(), layers: elementLayers), answer: line, isTaped: true, page: page, made: 1_797_980_000_000, reviews: cardReviews),
            Flashcard(id: cardIDs[1], question: words, answer: line, page: nil, made: 1_797_980_000_001, isPaused: true),
            Flashcard(id: cardIDs[2], question: line, answer: words, page: board, made: 1_797_980_000_002),
        ]
    }

    /// Text typed each way it can be, on the last page of Templates.
    static let texts: [TextLayer] = {
        let runs = [TextRun(string: "one\ntwo", style: .body)], rect = PageRect(x: 72, y: 72, width: 200, height: 48)
        return [
            TextLayer(rect: rect, runs: runs, alignment: .leading, paragraphs: [.todo, .done], spacing: 24, hugs: true),
            TextLayer(rect: rect, runs: runs, alignment: .leading, mode: .page),
            TextLayer(rect: rect, runs: runs, alignment: .leading, mode: .markdown),
            TextLayer(rect: rect, runs: [TextRun(string: "marked", style: TextStyle(
                font: .system, size: 16, bold: false, italic: false, underline: false, color: TextStyle.body.color, highlight: TextStyle.marker, link: "https://example.com"
            ))], alignment: .leading),
        ]
    }()

    /// What is written beside Blank's first page and the whiteboard's first
    /// board: My notes.
    static func aside() throws -> Ink {
        Ink(strokes: [try line(.ball, .medium, from: (40, 40), to: (420, 48)), try line(.highlighter, .medium, from: (40, 90), to: (200, 90))])
    }

    /// The two tasks written under them: the first due and done.
    static let taskLines: [(from: (Double, Double), to: (Double, Double))] = [((120, 500), (330, 506)), ((120, 540), (300, 540))]
    static let taskDay = TaskDay("2026-12-24")

    /// The whiteboard, by an identity of its own: no library entry names one
    /// yet, so nothing else in the corpus says where it is.
    static let whiteboard = NotebookID(raw: UUID(uuidString: "5B0A2D00-0000-4000-8000-00000000B0A2")!)
    static let grounds: [BoardGround] = [.blank, .grid, .dotted]
    /// As the corpus at `version` has them: 9 added three that say where their
    /// marks are, as a board from GoodNotes does.
    static func grounds(at version: Int) -> [BoardGround] {
        version < 9 ? grounds : grounds + zip(grounds, [6.75, 13.5, 13.63]).map { ground, spacing in
            BoardGround(ground.kind, marks: BoardGround.Marks(spacing: spacing, origin: CGPoint(x: -1.25, y: 30))!)
        }
    }
    /// Its first board's tiles, and how many strokes are in each: one in
    /// each cell around the middle and two in the last of them, one in the
    /// far corner, and one whose only stroke was moved away.
    static let tiles: [TileCell: Int] = [
        TileCell(column: 0, row: 0): 1, TileCell(column: -1, row: 0): 1, TileCell(column: 0, row: -1): 1,
        TileCell(column: -1, row: -1): 2, TileCell(column: 63, row: -64): 1, TileCell(column: 2, row: 1): 0,
    ]
    static let camera = BoardCamera(centre: CGPoint(x: -512.5, y: 300), zoom: 0.75)

    /// Blank's third page: a box at each alignment, the first holding a run
    /// in each style a run can carry, the last one locked.
    static let boxes: [(alignment: TextAlignment, runs: [TextRun])] = {
        let styles: [TextStyle] = [
            .body,
            .body.with(bold: true),
            .body.with(italic: true),
            .body.with(underline: true),
            .body.with(color: RGBA8(red: 0xC2, green: 0x19, blue: 0x19, alpha: 0xFF)),
            .body.with(size: 32),
        ]
        return [
            (.leading, styles.enumerated().map { TextRun(string: "Style \($0.offset). ", style: $0.element) }),
            (.center, [TextRun(string: "Centred", style: .body)]),
            (.trailing, [TextRun(string: "Locked", style: .body)]),
        ]
    }()

    /// The pen the bar handed the canvas for `kind` at `width` when the
    /// corpus was written: each kind at the engine's own three, from before
    /// the pen's kinds shared one set, in the black and the yellow of then. The
    /// bytes are fixed, so this is too.
    static func pen(_ kind: InkKind, _ width: ToolWidth) throws -> Pen {
        let preset = InkPreset(color: ToolColor(rgba: RGBA8(rgba: kind == .highlighter ? 0xF2C2_00FF : 0x1414_14FF)), widthMicrometres: kind.micrometres(width), tuning: .defaults(kind))
        let canvasTool = EditorTool.ink(kind, preset).canvasTool
        let pen: Pen? = if case .pen(let pen, _, _) = canvasTool { pen } else { nil }
        return try #require(pen)
    }

    /// Every ink at every width, in the order Blank's first page holds them.
    static func everyPen() throws -> [Pen] {
        try InkKind.allCases.flatMap { kind in try ToolWidth.allCases.map { try pen(kind, $0) } }
    }

    /// A line drawn by the engine with the bar's pen, and erased where the
    /// pixel eraser swept along `erasedAlong`, 20 points either side.
    static func line(
        _ kind: InkKind, _ width: ToolWidth, from: (Double, Double), to: (Double, Double), erasedAlong: [CGPoint] = []
    ) throws -> InkStroke {
        let pen = try pen(kind, width)
        let stroke = InkStroke.drawn(pen, through: TestInk.polyline([CGPoint(x: from.0, y: from.1), CGPoint(x: to.0, y: to.1)]))
        guard !erasedAlong.isEmpty else { return stroke }
        let units = StrokeSample.positionUnits
        let places = erasedAlong.map { EraseArea.Place(x: Int32(($0.x * units).rounded()), y: Int32(($0.y * units).rounded())) }
        return stroke.erasing(EraseArea(radius: UInt32(20 * units), places: places, kind: .standard), replacingLast: false)
    }

    /// The dashed line and the dotted one on Blank's first page, the first cut
    /// by the standard eraser: 10 added them.
    static func dashed(at version: Int) throws -> [InkStroke] {
        guard version >= 10 else { return [] }
        return try [(InkKind.ball, LineLook.dashed, 580.0), (.fountain, .dotted, 600)].map { kind, line, y in
            var pen = try pen(kind, .thick)
            pen.line = line
            let stroke = InkStroke.drawn(pen, through: TestInk.polyline([CGPoint(x: 72, y: y), CGPoint(x: 420, y: y)]))
            return line == .dotted ? stroke : TestInk.erased(stroke, along: [CGPoint(x: 232, y: y)], radius: 20)
        }
    }

    /// Paint bucket's two on Blank's first page, beside its lines: one round
    /// a hole, and one the standard eraser cut, drawn in the rings here, on
    /// whole points.
    static let fills: [(color: RGBA8, rings: [[SIMD2<Float>]])] = [
        (RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF), [
            [SIMD2(440, 100), SIMD2(560, 100), SIMD2(560, 220), SIMD2(440, 220)],
            [SIMD2(480, 140), SIMD2(480, 180), SIMD2(520, 180), SIMD2(520, 140)],
        ]),
        (RGBA8(red: 0xF2, green: 0xC2, blue: 0x00, alpha: 0xFF), [[SIMD2(440, 260), SIMD2(560, 260), SIMD2(500, 360)]]),
    ]
    static let fillCut = [CGPoint(x: 480, y: 240), CGPoint(x: 480, y: 380)]

    /// What is seen of the picture on Pages.
    static let crop = ImageCrop(x: 30, y: 20, width: 200, height: 120, turns: 1)

    /// A letter page, a letter page turned a quarter, and an A5 landscape.
    static func lecturePDF() throws -> Data {
        let sizes = [CGSize(width: 612, height: 792), CGSize(width: 612, height: 792), CGSize(width: 595.28, height: 419.53)]
        let document = try #require(PDFDocument(data: try Fixture.shapedPDF(sizes: sizes)))
        let turned = try #require(document.page(at: 1))
        turned.rotation = 90
        return try #require(document.dataRepresentation())
    }

    /// Every file under `root`, hidden ones among them, by path from it. A
    /// `.DS_Store` is the Finder's, not the corpus's.
    static func files(under root: URL) throws -> [String] {
        let base = root.resolvingSymlinksInPath().path + "/"
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        var paths: [String] = []
        for case let url as URL in enumerator where url.lastPathComponent != ".DS_Store" {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            paths.append(String(url.resolvingSymlinksInPath().path.dropFirst(base.count)))
        }
        return paths.sorted()
    }

    /// `shasum -a 256` lines for every file under `root` but the manifest:
    /// what the generator writes beside the files and the test recomputes.
    static func manifest(of root: URL) throws -> String {
        try files(under: root).filter { $0 != manifestName }.map { path in
            let digest = SHA256.hash(data: try Data(contentsOf: root.appendingPathComponent(path)))
            return digest.map { String(format: "%02x", $0) }.joined() + "  " + path + "\n"
        }.joined()
    }

    /// A copy of the current corpus, or of another version's, as a library
    /// base, for anything that opens it: opening a space writes beside it, and nothing may write to
    /// the checked-in files.
    static func copy(_ name: String, of version: URL = current) throws -> Scratch {
        let scratch = try Scratch(name)
        for item in try FileManager.default.contentsOfDirectory(atPath: version.path) where item != manifestName {
            try FileManager.default.copyItem(at: version.appendingPathComponent(item), to: scratch.root.appendingPathComponent(item))
        }
        return scratch
    }

    /// What a file is, by where it sits, and its production reader: the
    /// file's kind, and a read that throws if this build does not read it.
    static func reader(of path: String) throws -> (family: String, read: (Data) throws -> Void)? {
        let name = URL(fileURLWithPath: path).lastPathComponent
        if path == spaceName {
            return ("space", { _ in })
        }
        guard path.hasPrefix("Assets/"), let asset = AssetRef(fileName: name) else { return nil }
        switch asset.format {
        case .heic:
            return ("heic", { data in
                _ = try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            })
        case .pdf:
            return ("pdf", { data in try #require((PDFSource(data: data)?.pageCount ?? 0) > 0) })
        case .m4a:
            return ("m4a", { data in try #require(AVAudioPlayer(data: data).duration > 0.5) })
        }
    }

    /// A layer's fields, a table's with what is under it, or a row's, a column's
    /// or a cell's.
    private static func table(_ node: SpaceNode, in space: Space) throws -> [(family: String, data: Data, again: Data)] {
        var found: [(family: String, data: Data, again: Data)] = []
        if let data = node.fields["layer"] {
            let id = LayerID(raw: node.id), parts = try SpaceStore.table(SpaceStore.HeldTable(space.tree(node.id, includingDead: true, depth: 2)), of: id)
            found.append(("layer", data, try LayerFile.encode(LayerFile.decode(data, expecting: id, parts: parts).get(), apart: true)))
        }
        if let data = node.fields["row"] { found.append(("tableRow", data, try Codecs.encode(Codecs.decodeStrict(TableFiles.Row.self, from: data)))) }
        if let data = node.fields["column"] { found.append(("tableColumn", data, try Codecs.encode(Codecs.decodeStrict(TableFiles.Column.self, from: data)))) }
        if let data = node.fields["cell"] {
            let cell = try Codecs.decodeStrict(TableFiles.Cell.self, from: data)
            #expect(node.id == TableCell(row: TableRowID(raw: try #require(node.parent)), column: cell.column).raw)
            found.append(("cell", data, try Codecs.encode(cell)))
        }
        if let data = node.fields["words"] { found.append(("words", data, try Codecs.encode(Codecs.decodeStrict(CellWords.self, from: data)))) }
        return found
    }

    /// Every JSON field a corpus's space holds, by the field it is in, each
    /// with the bytes this build writes for what its production reader read.
    /// Every page's ink is read too, and every tile's, and so is what is dead
    /// under a notebook: a page in its trash is.
    static func fields(of version: Int = schema) throws -> [(family: String, data: Data, again: Data)] {
        let scratch = try copy("golden-fields", of: corpus(version))
        let space = try Space(at: scratch.root.appendingPathComponent(spaceName))
        var found: [(family: String, data: Data, again: Data)] = []
        var notebooks: [UUID] = []
        for node in try space.tree(space.root) {
            if let data = node.fields["folder"] {
                found.append(("folder", data, try Codecs.encode(Codecs.decodeStrict(FolderFile.self, from: data))))
            }
            if let data = node.fields["template"] {
                found.append(("template", data, try Codecs.encode(Codecs.decodeStrict(TemplateRecord.self, from: data))))
            }
            if let data = node.fields["element"] {
                found.append(("element", data, try Codecs.encode(Codecs.decodeStrict(ElementRecord.self, from: data))))
                for (field, data) in node.fields where field.hasPrefix("layer/") {
                    let id = LayerID(raw: try #require(UUID(uuidString: String(field.dropFirst("layer/".count)))))
                    found.append(("layer", data, try LayerFile.encode(LayerFile.decode(data, expecting: id).get())))
                }
            }
            if let data = node.fields["trashed"] {
                found.append(("trashed", data, try Codecs.encode(Codecs.decodeStrict(TrashOrigin.self, from: data))))
            }
            if node.kind == "entry", let bytes = node.fields["notebook"], bytes.count == 16 {
                notebooks.append(bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) })
            }
        }
        func addCard(_ node: SpaceNode) throws {
            if let data = node.fields["review"] { found.append(("review", data, try Codecs.encode(Codecs.decodeStrict(ReviewRecord.self, from: data)))) }
            guard let data = node.fields["card"] else { return }
            found.append(("card", data, try Codecs.encode(Codecs.decodeStrict(CardRecord.self, from: data))))
            for (field, data) in node.fields where field.hasPrefix("question/layer/") || field.hasPrefix("answer/layer/") {
                let id = LayerID(raw: try #require(field.split(separator: "/").last.flatMap { UUID(uuidString: String($0)) }))
                found.append(("layer", data, try LayerFile.encode(LayerFile.decode(data, expecting: id).get())))
            }
        }
        for notebook in notebooks {
            for node in try space.tree(notebook, includingDead: true) {
                if let data = node.fields["page"] {
                    found.append(("page", data, try Codecs.encode(Codecs.decodeStrict(PageRecord.self, from: data))))
                }
                if let data = node.fields["trashed"] {
                    found.append(("pageTrash", data, try Codecs.encode(Codecs.decodeStrict(SpaceStore.TrashMark.self, from: data))))
                }
                found += try table(node, in: space)
                if let data = node.fields["recording"] {
                    found.append(("recording", data, try Codecs.encode(Codecs.decodeStrict(SpaceStore.RecordingRecord.self, from: data))))
                }
                try addCard(node)
                if let data = node.fields["transcript"] {
                    found.append(("transcript", data, try Codecs.encode(Codecs.decodeStrict(Transcript.self, from: data))))
                }
                if node.fields["inked"] != nil {
                    _ = try InkEngine.decode(space.inkBytes(of: PageID(raw: node.id))).get()
                }
                if node.kind == "ply" { _ = try space.inks(under: node.id).mapValues { try InkEngine.decode($0).get() } }
            }
            if let data = try space.local("view/\(notebook.uuidString)") {
                found.append(("view", data, try Codecs.encode(Codecs.decodeStrict(ViewState.self, from: data))))
            }
        }
        for node in try space.tree(whiteboard.raw) {
            try addCard(node)
            if let data = node.fields["board"] {
                found.append(("board", data, try Codecs.encode(Codecs.decodeStrict(BoardRecord.self, from: data))))
            }
            if let data = node.fields["tile"] {
                let cell = try Codecs.decodeStrict(TileCell.self, from: data)
                found.append(("tile", data, try Codecs.encode(cell)))
                let tile = TileID(of: cell, on: BoardID(raw: try #require(node.parent)))
                _ = try InkEngine.decode(space.inkBytes(of: tile)).get()
            }
            found += try table(node, in: space)
        }
        if let data = try space.local("view/\(whiteboard)") {
            found.append(("whiteboardView", data, try Codecs.encode(Codecs.decodeStrict(WhiteboardViewState.self, from: data))))
        }
        return found
    }
}

@Suite("Format: the golden corpus")
@MainActor
struct GoldenCorpusTests {
    @Test("Every version's corpus is the bytes its manifest names, no more and no fewer")
    func manifestsHold() throws {
        let versions = try FileManager.default.contentsOfDirectory(atPath: Golden.directory.path).filter { $0.hasPrefix("v") }
        #expect(versions.contains(Golden.current.lastPathComponent))
        for version in versions {
            let root = Golden.directory.appendingPathComponent(version)
            let written = try String(contentsOf: root.appendingPathComponent(Golden.manifestName), encoding: .utf8)
            #expect(written.split(separator: "\n") == (try Golden.manifest(of: root)).split(separator: "\n"), "\(version)")
        }
    }

    @Test("Every file reads through its production reader, every JSON field encodes again byte for byte, and every kind of each is there", arguments: Golden.alike)
    func everyFileReads(version: Int) throws {
        var families = Set<String>()
        let corpus = Golden.corpus(version)
        for path in try Golden.files(under: corpus) where path != Golden.manifestName {
            guard let reader = try Golden.reader(of: path) else {
                Issue.record("\(path) is no file the format writes")
                continue
            }
            families.insert(reader.family)
            do {
                try reader.read(try Data(contentsOf: corpus.appendingPathComponent(path)))
            } catch {
                Issue.record("\(path) does not read: \(error)")
            }
        }
        #expect(families == ["space", "heic", "pdf", "m4a"])
        let fields = try Golden.fields(of: version)
        for field in fields { #expect(field.again == field.data, "a \(field.family) field encodes again differently") }
        #expect(Set(fields.map(\.family)) == Set([
            "folder", "trashed", "page", "pageTrash", "layer", "view", "board", "tile", "whiteboardView", "template", "element", "recording", "transcript",
            "card", "review",
        ]).union(version < 8 ? [] : ["tableRow", "tableColumn", "cell", "words"]))
    }

    @Test("Every object in the corpus carries exactly its pin's keys, and every pin is in the current one", arguments: Golden.alike)
    func keySetsAreThePins(version: Int) throws {
        let objects = try Golden.fields(of: version).flatMap { keySets(of: try jsonObject($0.data), at: $0.family) }
        for object in objects { #expect(isPinned(object), "\(object.path) carries \(object.keys.sorted())") }
        guard version == Golden.schema else { return }
        #expect(Set(objects.map(\.path)) == Set(spaceKeyPins.keys))
        #expect(optionalKeys(in: objects) == Set(spaceOptionalKeys.values.joined()))
    }

    @Test("The library reads back as the generator left it: the tree, the decoration, the stars, the trash", arguments: Golden.alike)
    func libraryReads(version: Int) async throws {
        let scratch = try Golden.copy("golden-library", of: Golden.corpus(version))
        let store = try LibraryStore(base: scratch.root)
        let tree = try await store.listTree(under: "")
        #expect(tree.map(\.relativePath) == [Golden.blank, Golden.pages, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet, Golden.papers])
        #expect(tree.allSatisfy { $0.fault == nil && $0.identity != nil })
        #expect(try await store.folderFile(of: Golden.physics).decoration == Golden.physicsDecoration)
        #expect(try await store.folderFile(of: Golden.week).decoration == .plain)
        let starred = tree.filter { [Golden.blank, Golden.physics].contains($0.relativePath) }.compactMap(\.identity)
        #expect(try await store.favorites() == Set(starred))
        #expect(tree.filter(\.isLocked).map(\.relativePath) == [Golden.papers])
        let origins = try await store.listTrash().map { try $0.origin.get() }
        #expect(Set(origins.map { LibraryPath.join($0.originPathHint, $0.originName) }) == ["Old notes.tubernotes", "Physics/Old folder"])
    }

    @Test("The saved templates read back, the newest first and the deleted one gone, each with what it prints; and so do the pages made on them", arguments: Golden.alike)
    func templatesRead(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.papers, at: version)
        let library = try LibraryStore(base: scratch.root)
        let saved = try await library.templates()
        #expect(saved.map(\.paper) == Golden.papersNow.reversed())
        #expect(saved.map(\.name) == Golden.papersNow.indices.reversed().map(Golden.templateName))
        #expect(saved.map(\.size) == saved.map { $0.paper.artwork == nil ? nil : .letter })
        for ref in Golden.printed { #expect(try await !library.templateAssets.readAsset(ref).isEmpty) }
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        #expect(loaded.index.pages.map(\.paper) == Golden.papersNow.map(Paper.drawn))
        let typed = try await store.loadPage(try #require(loaded.index.pageIDs.last))
        #expect(typed.faults.isEmpty && typed.layers.map(\.payload) == Golden.texts.map(LayerPayload.text))
    }

    @Test("The tasks read back, off the page, off the list of them all, and out of an element: the words of each, its circle, its day and its check", arguments: Golden.alike)
    func tasksRead(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.papers, at: version), page = try #require(try await store.load().index.pageIDs.last)
        let bytes = try await store.loadPage(page), ink = try Ink(data: try #require(bytes.inkArchive)).marked(bytes.tasks)
        #expect(bytes.tasks.count == 2 && ink.tasks == bytes.tasks && ink.strokes.count == Golden.taskLines.count + 3)
        let made = try #require(ink.tasks.first { $0.due != nil }), other = try #require(ink.tasks.first { $0.due == nil })
        #expect(made.due == Golden.taskDay && ink.isDone(made.id) && !ink.isDone(other.id))
        #expect(made.id == TaskID(of: made.words.map(StrokeID.init)) && ink.strokes.contains { $0.id == made.id.circle && TaskLook.isMark($0) })
        let listed = try await store.space.listedTasks(of: store.notebookID)
        #expect(listed[page]?.count == 4 && listed[page]?.filter(\.isDone).count == 2)
        // The checklist typed in a table's cell.
        if version < 8 {
            #expect(listed.count == 1)
        } else {
            let table = Golden.tables[0].id, cell = Golden.tables[0].table!.cell(3, 0), second = try await store.load().index.pageIDs[1]
            #expect(listed.count == 2 && listed[second]?.map(\.isDone) == [true, false])
            #expect(listed[second]?.map(\.words) == [.typed("Ratio", in: table, cell: cell, paragraph: 0), .typed("Root", in: table, cell: cell, paragraph: 1)])
        }
        let element = try #require(try await LibraryStore(base: scratch.root).elements().last).drawing.ink
        #expect(element.tasks.count == 1 && element.strokes.count == 3)
    }

    @Test("The tables read back with their words, their colors and what is written in each cell; the deleted row is dead and has its own still")
    func tablesRead() async throws {
        let (scratch, store) = try await notebook(Golden.papers)
        let page = try await store.load().index.pageIDs[1], bytes = try await store.loadPage(page)
        #expect(bytes.faults.isEmpty && bytes.layers == [Golden.editedTable, Golden.tables[1]])
        let ink = try Golden.tableInk()
        let held = try bytes.held.mapValues { try Ink(data: $0).strokes }
        #expect(Set(held.keys.compactMap(\.cell)) == Set([ink[0], ink[2], ink[3]].compactMap(\.hold?.cell)))
        for line in [ink[0], ink[2], ink[3]] {
            let hold = try #require(line.hold), kept = try #require(held[InkHolder(layer: hold.layer, cell: hold.cell)]?.first)
            #expect(kept.transform == hold.place && kept.samples == line.samples)
        }
        let nodes = try await store.space.nodes(of: Golden.tables[0].id.raw)
        let row = try #require(nodes.first { $0.id == Golden.tables[0].table!.rows[2].id.raw })
        #expect(!row.alive && nodes.contains { $0.parent == row.id && $0.kind == "cell" && $0.fields["words"] != nil })
        withExtendedLifetime(scratch) {}
    }

    @Test("A page's plies read back with what is on each and what is said of them, field by field; one that was deleted is dead with what is on it, and so is a page's own")
    func pliesRead() async throws {
        let (scratch, store) = try await notebook(Golden.papers), pages = try await store.load().index.pageIDs, page = pages[2]
        guard case .ready(let content) = await Notebook.decode(try await store.loadPage(page)) else { Issue.record("does not read"); return }
        let every = content.revision.everyPly
        #expect(every.map(\.ply.name) == Golden.plies.map(\.name) && every.map(\.ply.isHidden) == Golden.plies.map(\.isHidden))
        #expect(every.map(\.ply.isLocked) == Golden.plies.map(\.isLocked) && every.map(\.ply.seenThrough) == Golden.plies.map(\.seenThrough))
        #expect(every[0].ply.id == PlyID(ownOf: page) && content.revision.writtenOn == every[3].ply.id)
        #expect(every.map { $0.content.layers.map(\.payload.kind) } == [[], [.table], [.sticky], []])
        for (line, on) in zip(Golden.plyLines, every) { #expect(on.content.ink.strokes.count == 1 && on.content.ink.strokes.allSatisfy { abs($0.pagePoints[0].y - line) < 0.5 }) }
        let table = try #require(TablePlaces(every[1].content.layers[0])), at = try #require(every[1].content.ink.strokes[0].hold?.cell)
        #expect(table.at(at).map { [$0.row, $0.column] } == [0, 1] && every[2].content.ink.strokes[0].hold?.layer == every[2].content.layers[0].id)

        let nodes = try await store.space.nodes(of: page.raw).filter { $0.kind == "ply" }
        #expect(nodes.count == 5 && nodes.count { $0.alive } == 4 && nodes.allSatisfy { $0.parent == page.raw })
        let said = Dictionary(uniqueKeysWithValues: nodes.map { (String(decoding: $0.fields["name"] ?? Data(), as: UTF8.self), $0) })
        #expect(said["Color"]?.fields.filter { $0.key != "name" } == ["seen-through": Data([40])])
        #expect(said["Terms"]?.fields.filter { $0.key != "name" } == ["hidden": Data([1])] && said["Outline"]?.fields.filter { $0.key != "name" } == ["locked": Data([1])])
        #expect(said["Labels"]?.fields.keys.sorted() == ["name"])
        let gone = try #require(said["Layer 5"]), under = try await store.space.nodes(of: gone.id).dropFirst()
        #expect(!gone.alive && under.map(\.kind) == ["stroke"] && under.allSatisfy { !$0.alive })

        guard case .ready(let other) = await Notebook.decode(try await store.loadPage(pages[3])) else { Issue.record("does not read"); return }
        #expect(other.revision.everyPly.map(\.ply.name) == ["Layer 2"] && other.revision.writtenOn != PlyID(ownOf: pages[3]) && other.ink.strokes.count == 1)
        let own = try await store.space.nodes(of: pages[3].raw)
        #expect(own.first { $0.id == PlyID(ownOf: pages[3]).raw }?.alive == false && own.contains { $0.parent == pages[3].raw && $0.kind == "stroke" && !$0.alive })
        withExtendedLifetime(scratch) {}
    }

    @Test("The saved elements read back in order, the deleted one gone: everything one can hold, where it was, with its photo", arguments: Golden.alike)
    func elementsRead(version: Int) async throws {
        let scratch = try Golden.copy("golden-elements", of: Golden.corpus(version))
        let library = try LibraryStore(base: scratch.root), saved = try await library.elements()
        #expect(saved.map(\.name) == Golden.elementNames)
        let whole = try #require(saved.first).drawing
        #expect(whole.layers == Golden.held(Golden.elementLayers, at: version))
        #expect(whole.ink.strokes.map { $0.hold?.layer } == [nil] + Golden.held(Golden.elementLayers, at: version).filter(\.holdsInk).map(\.id))
        #expect(try await library.assets(of: whole).keys.sorted() == [Golden.elementPhoto.fileName])
        #expect(saved.last?.drawing.layers.isEmpty == true && saved.last?.drawing.ink.strokes.count == 3)
    }

    @Test("The flashcards read back in the order they were made: one of everything, taped and answered four times, one paused, and a whiteboard's; the deleted one is gone", arguments: Golden.alike)
    func cardsRead(version: Int) async throws {
        let (scratch, lecture) = try await notebook(Golden.lecture, at: version)
        let library = try LibraryStore(base: scratch.root)
        let page = try #require(try await lecture.load().index.pageIDs.first), board = try #require(try await lecture.space.loadWhiteboard(Golden.whiteboard).boards.first).id.page
        let cards = try Golden.cards(page: page, board: board)
        let held = try await library.cards(of: lecture.notebookID)
        #expect(held.map(\.id) == Array(Golden.cardIDs[..<2]) && held.map(\.page) == [page, nil] && held.map(\.isPaused) == [false, true] && held.map(\.isTaped) == [true, false])
        #expect(held.map(\.question.layers) == cards[..<2].map { Golden.held($0.question.layers, at: version) })
        #expect(held[0].question.ink.strokes.map { $0.hold?.layer } == [nil] + Golden.held(Golden.elementLayers, at: version).filter(\.holdsInk).map(\.id))
        #expect(held[0].reviews.sorted { $0.at < $1.at } == Golden.cardReviews && held[1].reviews.isEmpty)
        #expect(try await library.cards(of: Golden.whiteboard).map(\.id) == [Golden.cardIDs[2]])
        #expect(try await !lecture.space.readAsset(Golden.elementPhoto, of: lecture.notebookID).isEmpty)
    }

    @Test("The recordings read back, each with its audio: one paused, named and read, and one with neither a name nor words; the deleted one is gone and its audio with it", arguments: Golden.alike)
    func recordingsRead(version: Int) async throws {
        let (scratch, lecture) = try await notebook(Golden.lecture, at: version)
        defer { withExtendedLifetime(scratch) {} }
        for (document, recording) in [(lecture.notebookID, Golden.recording), (Golden.whiteboard, Golden.unread)] {
            let held = try await lecture.space.recordings(of: document)
            #expect(held.recordings == [recording] && held.faults.isEmpty)
            #expect(try AVAudioPlayer(contentsOf: lecture.space.assetURL(recording.audio, of: document)).duration >= 1)
        }
        let deleted = try #require(try await lecture.space.deletedAudio(of: lecture.notebookID.raw).first)
        #expect(!FileManager.default.fileExists(atPath: lecture.space.assetURL(deleted, of: lecture.notebookID).path))
    }

    @Test("What is put in a library a build at schema 7 wrote leaves the rest of it as it was, object by object, and it opens again")
    func versionSevenIsAddedTo() async throws {
        let scratch = try Golden.copy("golden-v7", of: Golden.corpus(7))
        func objects() async throws -> [UUID: SpaceNode] {
            let store = try LibraryStore(base: scratch.root)
            var all = try await store.space.nodes(of: await store.space.root)
            for item in try await store.listTree(under: "") where item.kind == .notebook { all += try await store.space.nodes(of: try #require(item.notebookID).raw) }
            all += try await store.space.nodes(of: Golden.whiteboard.raw)
            return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        }
        let before = try await objects()
        #expect(before.count > 150)
        let path = Golden.papers, page: PageID, layered: PageID, drawn: PageRevision
        let stroke = try Golden.line(.ball, .medium, from: (100, 700), to: (300, 700)), over = try Golden.line(.ball, .medium, from: (100, 720), to: (300, 720))
        do {
            let library = Library(store: try LibraryStore(base: scratch.root)), blank = try await checkedOut(Golden.blank, in: library)
            layered = blank.pageIDs[0]
            drawn = try #require(await blank.revision(of: layered))
            try blank.editPlies(.add, on: layered)
            blank.inkChanged(on: layered, Ink(strokes: [over]))
            try blank.editPlies(.hide(PlyID(ownOf: layered), true), on: layered)
            let shut = await blank.close()
            #expect(shut == .clean)
            library.release(Golden.blank)
            let notebook = try await checkedOut(path, in: library)
            page = try #require(notebook.pageIDs.last)
            let was = try #require(await notebook.revision(of: page)).ink
            try notebook.insertLayers(Golden.tables, on: page)
            notebook.inkChanged(on: page, Ink(strokes: was.strokes + [stroke] + (try Golden.tableInk())))
            let closed = await notebook.close()
            #expect(closed == .clean)
            library.release(path)
        }
        let after = try await objects()
        for (id, node) in before where id != page.raw { #expect(after[id] == node, "\(node.kind) \(id) changed") }
        let held = try #require(before[page.raw]), now = try #require(after[page.raw])
        #expect(now.fields == held.fields.merging(["inked": Data([1])]) { $1 } && now.parent == held.parent && now.alive)
        #expect(Set(after.values.filter { before[$0.id] == nil }.map(\.kind)).isSubset(of: ["layer", "stroke", "row", "column", "cell", "ply"]))
        let blank = try await LibraryStore(base: scratch.root).notebookStore(at: Golden.blank)
        guard case .ready(let inPlies) = await Notebook.decode(try await blank.loadPage(layered)) else { Issue.record("does not read"); return }
        let plies = inPlies.revision.everyPly
        #expect(plies.map(\.ply.isHidden) == [true, false] && plies.last?.content.ink.strokes.map(\.id) == [over.id])
        #expect(plies[0].content == PlyContent(ink: drawn.ink, layers: drawn.layers))
        let store = try await LibraryStore(base: scratch.root).notebookStore(at: path)
        let bytes = try await store.loadPage(page)
        #expect(bytes.faults.isEmpty && bytes.layers.map(\.payload) == Golden.texts.map(LayerPayload.text) + Golden.tables.map(\.payload) && bytes.held.count == 4)
        #expect(try Ink(data: try #require(bytes.inkArchive)).strokes.last?.id == stroke.id && bytes.tasks.count == 2)
    }

    @Test("A board a build at schema 8 wrote takes marks of its own, and nothing else in the library changes, object by object, and it opens again")
    func versionEightTakesMarks() async throws {
        let scratch = try Golden.copy("golden-v8", of: Golden.corpus(8))
        func objects() async throws -> [UUID: SpaceNode] {
            let store = try LibraryStore(base: scratch.root)
            var all = try await store.space.nodes(of: await store.space.root)
            for item in try await store.listTree(under: "") where item.kind == .notebook { all += try await store.space.nodes(of: try #require(item.notebookID).raw) }
            all += try await store.space.nodes(of: Golden.whiteboard.raw)
            return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        }
        let before = try await objects()
        let ground = BoardGround(.dotted, marks: BoardGround.Marks(spacing: 150.0 / 11, origin: CGPoint(x: 3, y: -4)))
        let store = try SpaceStore(base: scratch.root), index = try await store.loadWhiteboard(Golden.whiteboard)
        let board = index.boards[0]
        #expect(index.boards.map(\.ground) == Golden.grounds)
        let report = try await store.saveWhiteboard(index.with(boards: index.boards.map { $0.id == board.id ? BoardRecord(id: $0.id, ground: ground, name: $0.name) : $0 }), tiles: [])
        #expect(report.refusals.isEmpty)
        let after = try await objects()
        #expect(after.count == before.count)
        for (id, node) in before where id != board.id.raw { #expect(after[id] == node, "\(node.kind) \(id) changed") }
        let held = try #require(before[board.id.raw]), now = try #require(after[board.id.raw])
        #expect(now.fields.filter { $0.key != "board" } == held.fields.filter { $0.key != "board" } && now.parent == held.parent)
        #expect(try await SpaceStore(base: scratch.root).loadWhiteboard(Golden.whiteboard).boards.map(\.ground) == [ground] + Golden.grounds.dropFirst())
    }

    @Test("A dashed line drawn in a library a build at schema 9 wrote changes nothing else in it, object by object, and it opens again")
    func versionNineTakesDashes() async throws {
        let scratch = try Golden.copy("golden-v9", of: Golden.corpus(9))
        func objects() async throws -> [UUID: SpaceNode] {
            let store = try LibraryStore(base: scratch.root)
            var all = try await store.space.nodes(of: await store.space.root)
            for item in try await store.listTree(under: "") where item.kind == .notebook { all += try await store.space.nodes(of: try #require(item.notebookID).raw) }
            all += try await store.space.nodes(of: Golden.whiteboard.raw)
            return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        }
        let before = try await objects(), dashed = try Golden.dashed(at: 10)
        let page: PageID
        do {
            let library = Library(store: try LibraryStore(base: scratch.root)), blank = try await checkedOut(Golden.blank, in: library)
            page = blank.pageIDs[0]
            let was = try #require(await blank.revision(of: page)).ink
            blank.inkChanged(on: page, Ink(strokes: was.strokes + dashed))
            let closed = await blank.close()
            #expect(closed == .clean)
            library.release(Golden.blank)
        }
        let after = try await objects()
        for (id, node) in before where id != page.raw { #expect(after[id] == node, "\(node.kind) \(id) changed") }
        // The two and what was erased of the first.
        #expect(after.values.filter { before[$0.id] == nil }.map(\.kind).sorted() == ["erase", "stroke", "stroke"])
        let bytes = try await LibraryStore(base: scratch.root).notebookStore(at: Golden.blank).loadPage(page)
        #expect(try bytes.faults.isEmpty && Ink(data: #require(bytes.inkArchive)).strokes.suffix(2).map(\.pen) == dashed.map(\.pen))
    }

    @Test("My notes read back beside the page and the board they were written beside, and are on neither")
    func asidesRead() async throws {
        let (scratch, blank) = try await notebook(Golden.blank)
        defer { withExtendedLifetime(scratch) {} }
        let pages = try await blank.load().index.pageIDs, wanted = try Golden.aside().strokes.map(\.pen)
        #expect(try Ink(data: try #require(try await blank.loadAside(of: pages[0]))).strokes.map(\.pen) == wanted)
        #expect(try await blank.loadAside(of: pages[1]) == nil)
        let page = try Ink(data: try #require(try await blank.loadPage(pages[0]).inkArchive))
        #expect(!page.strokes.contains { $0.pen == wanted[1] && $0.bounds.maxX < 210 && $0.bounds.minY < 95 && $0.bounds.maxY > 85 })
        let board = try #require(try await blank.space.loadWhiteboard(Golden.whiteboard).boards.first)
        #expect(try Ink(data: try #require(try await blank.space.loadAside(of: board.id.page))).strokes.map(\.pen) == wanted)
        let (old, before) = try await notebook(Golden.blank, at: 7)
        defer { withExtendedLifetime(old) {} }
        for page in pages { #expect(try await before.loadAside(of: page) == nil) }
    }

    @Test("A library a build at schema 6 wrote opens with every record it had, fills and all, and opens again")
    func versionSixOpens() async throws {
        let scratch = try Golden.copy("golden-v6", of: Golden.directory.appendingPathComponent("v6"))
        for _ in 0..<2 {
            let store = try LibraryStore(base: scratch.root)
            let tree = try await store.listTree(under: "")
            #expect(tree.map(\.relativePath) == [Golden.blank, Golden.pages, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet, Golden.papers])
            #expect(try await store.listTrash().count == 2)
            #expect(try await store.templates().map(\.paper) == Golden.newTemplates.reversed())
            var strokes: [InkStroke] = [], layers: [Layer] = []
            for item in tree where item.kind == .notebook {
                let notebook = try await store.notebookStore(at: item.relativePath)
                let loaded = try await notebook.load()
                #expect(loaded.pageFaults.isEmpty)
                #expect(try await store.space.recordings(of: notebook.notebookID).recordings == (item.relativePath == Golden.lecture ? [Golden.recording] : []))
                for page in loaded.index.heldPageIDs {
                    let bytes = try await notebook.loadPage(page)
                    #expect(bytes.faults.isEmpty)
                    strokes += try bytes.inkArchive.map { try Ink(data: $0).strokes } ?? []
                    layers += bytes.layers
                }
            }
            #expect(strokes.count == (try Golden.everyPen().count + 2) + 2 + 2 + 3 + Golden.fills.count)
            #expect(strokes.filter(\.isFill).map(\.pen.color) == Golden.fills.map(\.color))
            #expect(layers.contains { $0.payload == .note(Golden.note) } && !layers.contains { $0.tape != nil })
            #expect(try await store.space.loadWhiteboard(Golden.whiteboard).boards.map(\.ground) == Golden.grounds)
        }
    }

    @Test("A library a build at schema 5 wrote opens with every record it had, recordings and all, and opens again")
    func versionFiveOpens() async throws {
        let scratch = try Golden.copy("golden-v5", of: Golden.directory.appendingPathComponent("v5"))
        for _ in 0..<2 {
            let store = try LibraryStore(base: scratch.root)
            let tree = try await store.listTree(under: "")
            #expect(tree.map(\.relativePath) == [Golden.blank, Golden.pages, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet, Golden.papers])
            #expect(try await store.listTrash().count == 2)
            #expect(try await store.templates().map(\.paper) == Golden.newTemplates.reversed())
            var strokes: [InkStroke] = []
            for item in tree where item.kind == .notebook {
                let notebook = try await store.notebookStore(at: item.relativePath)
                let loaded = try await notebook.load()
                #expect(loaded.pageFaults.isEmpty)
                #expect(try await store.space.recordings(of: notebook.notebookID).recordings == (item.relativePath == Golden.lecture ? [Golden.recording] : []))
                for page in loaded.index.heldPageIDs {
                    let bytes = try await notebook.loadPage(page)
                    #expect(bytes.faults.isEmpty)
                    strokes += try bytes.inkArchive.map { try Ink(data: $0).strokes } ?? []
                }
            }
            #expect(strokes.count == (try Golden.everyPen().count + 2) + 2 + 2 + 3 && !strokes.contains(where: \.isFill))
            #expect(try await store.space.loadWhiteboard(Golden.whiteboard).boards.map(\.ground) == Golden.grounds)
        }
    }

    @Test("A library a build at schema 4 wrote opens with every record it had, saved templates and all, and opens again")
    func versionFourOpens() async throws {
        let scratch = try Golden.copy("golden-v4", of: Golden.directory.appendingPathComponent("v4"))
        for _ in 0..<2 {
            let store = try LibraryStore(base: scratch.root)
            let tree = try await store.listTree(under: "")
            #expect(tree.map(\.relativePath) == [Golden.blank, Golden.pages, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet, Golden.papers])
            #expect(try await store.listTrash().count == 2)
            #expect(try await store.templates().map(\.paper) == Golden.newTemplates.reversed())
            var strokes = 0
            for item in tree where item.kind == .notebook {
                let notebook = try await store.notebookStore(at: item.relativePath)
                let loaded = try await notebook.load()
                #expect(loaded.pageFaults.isEmpty)
                #expect(try await store.space.recordings(of: notebook.notebookID) == .init())
                for page in loaded.index.heldPageIDs {
                    let bytes = try await notebook.loadPage(page)
                    #expect(bytes.faults.isEmpty)
                    strokes += try bytes.inkArchive.map { try Ink(data: $0).strokes.count } ?? 0
                }
            }
            #expect(strokes == (try Golden.everyPen().count + 2) + 2 + 2 + 3)
            #expect(try await store.space.loadWhiteboard(Golden.whiteboard).boards.map(\.ground) == Golden.grounds)
        }
    }

    @Test("A library a build at schema 3 wrote opens with every record it had, every page drawn paper and all, and opens again")
    func versionThreeOpens() async throws {
        let scratch = try Golden.copy("golden-v3", of: Golden.directory.appendingPathComponent("v3"))
        for _ in 0..<2 {
            let store = try LibraryStore(base: scratch.root)
            let tree = try await store.listTree(under: "")
            #expect(tree.map(\.relativePath) == [Golden.blank, Golden.pages, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet])
            #expect(try await store.listTrash().count == 2)
            #expect(try await store.templates().isEmpty)
            var strokes = 0
            for item in tree where item.kind == .notebook {
                let notebook = try await store.notebookStore(at: item.relativePath)
                let loaded = try await notebook.load()
                #expect(loaded.pageFaults.isEmpty)
                for page in loaded.index.heldPageIDs {
                    let bytes = try await notebook.loadPage(page)
                    #expect(bytes.faults.isEmpty)
                    strokes += try bytes.inkArchive.map { try Ink(data: $0).strokes.count } ?? 0
                }
                // Each record encodes again to the bytes that build wrote.
                for node in try await store.space.nodes(under: notebook.notebookID) {
                    guard let page = node.fields["page"] else { continue }
                    #expect(try Codecs.encode(Codecs.decodeStrict(PageRecord.self, from: page)) == page)
                }
            }
            #expect(strokes == (try Golden.everyPen().count + 2) + 2 + 2 + 3)
            #expect(try await store.space.loadWhiteboard(Golden.whiteboard).boards.map(\.ground) == Golden.grounds)
        }
    }

    /// That nothing in the space but its number changes is proved in the
    /// core (`crates/tubercore/src/log/space.rs`); this is the library over it.
    @Test("A library a build at schema 2 wrote opens with every notebook, page and stroke in it, and opens again")
    func versionTwoOpens() async throws {
        let scratch = try Golden.copy("golden-v2", of: Golden.directory.appendingPathComponent("v2"))
        for _ in 0..<2 {
            let store = try LibraryStore(base: scratch.root)
            let tree = try await store.listTree(under: "")
            #expect(tree.map(\.relativePath) == [Golden.blank, Golden.physics, Golden.lecture, Golden.week, Golden.worksheet])
            #expect(try await store.listTrash().count == 2)
            var strokes: [Int] = []
            for path in [Golden.blank, Golden.lecture, Golden.worksheet] {
                let notebook = try await store.notebookStore(at: path)
                let loaded = try await notebook.load()
                #expect(loaded.pageFaults.isEmpty)
                for page in loaded.index.pageIDs {
                    let bytes = try await notebook.loadPage(page)
                    #expect(bytes.faults.isEmpty)
                    let ink = try bytes.inkArchive.map { try Ink(data: $0).strokes } ?? []
                    // Written by brush version 1's pens, which still draw it:
                    // a build keeps every brush version it has written.
                    #expect(ink.allSatisfy { $0.brushVersion == 1 && $0.isVisible })
                    strokes.append(ink.count)
                }
            }
            #expect(strokes == [try Golden.everyPen().count + 2, 0, 0, 0, 2, 0, 0, 0, 3, 0])
        }
    }

    /// The corpus at `version` as a library, and the notebook at `path` in it.
    private func notebook(_ path: String, at version: Int = Golden.schema) async throws -> (Scratch, NotebookStore) {
        let scratch = try Golden.copy("golden-notebook", of: Golden.corpus(version))
        return (scratch, try await LibraryStore(base: scratch.root).notebookStore(at: path))
    }

    @Test("Blank reads back as flow 1 wrote it: four papers, every ink, a dashed line and a dotted one, two fills, a note, tape, sticky notes, text in every style, links, shapes and arrows, marks, page two in view", arguments: Golden.alike)
    func blankReads(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.blank, at: version)
        defer { withExtendedLifetime(scratch) {} }
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        let index = loaded.index
        let ids = index.pageIDs
        #expect(index.pages.map(\.paper) == DrawnPaper.allCases.map { Paper.drawn(PageTemplate($0)) })
        #expect(index.bookmarks == [PageBookmark(page: ids[0], title: Golden.marks[0]), PageBookmark(page: ids[3], title: Golden.marks[1])])
        #expect(await store.readView() == ViewState(currentPageID: ids[1]))
        var pages: [PageBytes] = []
        for id in ids { pages.append(try await store.loadPage(id)) }
        #expect(pages.allSatisfy { $0.faults.isEmpty })

        // Every ink at every width, then the stroke the pixel eraser cut, the
        // one that ran off the page, the dashed two and paint bucket's.
        let strokes = try Ink(data: try #require(pages[0].inkArchive)).strokes
        let pens = try Golden.everyPen()
        let dashed = try Golden.dashed(at: version)
        try #require(strokes.count == pens.count + 2 + dashed.count + Golden.fills.count)
        for (stroke, wrote) in zip(strokes.dropFirst(pens.count + 2), dashed) {
            #expect(stroke.pen == wrote.pen && stroke.drawn.pieces == wrote.drawn.pieces && stroke.drawn.pieces.count > 20)
        }
        for (stroke, pen) in zip(strokes, pens) {
            #expect(stroke.pen == pen)
            // The version when the corpus was written, whatever this build
            // draws a new stroke with.
            #expect(stroke.brushVersion == (version < 8 ? 3 : 4))
            #expect(stroke.isVisible)
        }
        #expect(!strokes[pens.count].mask.isEmpty && strokes[pens.count].isVisible)
        let paper = CGRect(x: 0, y: 0, width: index.pages[0].width, height: index.pages[0].height)
        #expect(!paper.contains(strokes[pens.count + 1].bounds))
        let fills = strokes.suffix(Golden.fills.count)
        for (fill, wrote) in zip(fills, Golden.fills) {
            #expect(fill.isFill && fill.isVisible && fill.pen == .fill(wrote.color))
            #expect(fill.drawn.area?.rings == wrote.rings)
        }
        #expect(!fills.first!.hasColor(at: CGPoint(x: 500, y: 160)) && fills.first!.hasColor(at: CGPoint(x: 460, y: 160)), "the hole is a hole")
        #expect(!fills.last!.hasColor(at: CGPoint(x: 480, y: 280)) && fills.last!.hasColor(at: CGPoint(x: 510, y: 280)), "and the cut a cut")
        // One of the assistant's notes, beside the ink and apart from it, the
        // tape, every strip down, and the sticky notes, one folded.
        let tapes = Golden.tapes.count, layers = pages[0].layers
        #expect(layers.prefix(1 + tapes).map(\.payload) == [.note(Golden.note)] + Golden.tapes.map { .tape($0.0) })
        #expect(layers.dropFirst().prefix(tapes).map(\.transform) == Golden.tapes.map(\.1) && layers.count(where: \.locked) == 1)
        let stickies = Array(layers.dropFirst(1 + tapes))
        #expect(stickies.map(\.transform) == Golden.stickies.map(\.1) && stickies.allSatisfy { $0.raised != nil })
        #expect(stickies.compactMap(\.sticky) == Golden.stickies.enumerated().map { $1.0.with(isFolded: $0 == 2, tucked: Ink()) })
        // What is on each is filed on it, at its place on the paper, and none
        // of it with the page's.
        #expect(Set(pages[0].held.keys) == Set(stickies.map { InkHolder(layer: $0.id) }))
        for (n, note) in stickies.enumerated() {
            let data = try #require(pages[0].held[InkHolder(layer: note.id)])
            let line = try #require(Ink(data: data).strokes.first)
            let start = try #require(line.pagePoints.first), box = Golden.box(note.transform)
            let wanted = CGPoint(x: box.x + 20, y: box.y + 60).applying(note.paperToPage.inverted())
            #expect(hypot(start.x - wanted.x, start.y - wanted.y) < 0.02, "note \(n)")
        }

        // Drawn on and erased to nothing: the flag stays, and the page
        // holds an empty drawing.
        #expect(pages[1].file.hasInk)
        let erased = try Ink(data: try #require(pages[1].inkArchive))
        #expect(erased.strokes.isEmpty)

        // Never drawn on: no flag and no ink.
        #expect(!pages[2].file.hasInk && pages[2].inkArchive == nil)
        let boxes = pages[2].layers.compactMap { if case .text(let text) = $0.payload { text } else { nil } }
        #expect(boxes.map(\.alignment) == Golden.boxes.map(\.alignment))
        #expect(boxes.map(\.runs) == Golden.boxes.map(\.runs))
        #expect(pages[2].layers.map(\.locked) == [false, false, true])

        let lecture = try await LibraryStore(base: scratch.root).notebookStore(at: Golden.lecture).load().index
        let targets = pages[3].layers.compactMap { if case .link(let link) = $0.payload { link.target } else { nil } }
        #expect(targets == [.internalPage(ids[1]), .externalPage(notebook: lecture.notebookID, page: lecture.pageIDs[0])])
        #expect(pages[3].layers.dropFirst(2) == Golden.shapes[...], "every form, and every way an arrow goes")
        #expect(Golden.shapes.joined == Golden.shapes, "each end is where its side is")
    }

    @Test("Lecture reads back as flow 2 wrote it: a PDF's pages turned and sized as it says, highlights, a clipping, a turned photo, photo paper", arguments: Golden.alike)
    func lectureReads(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.lecture, at: version)
        defer { withExtendedLifetime(scratch) {} }
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        let records = loaded.index.pages
        try #require(records.count == 4)
        let pdf = try #require(records[0].paperAsset)
        #expect(records.prefix(3).map(\.paper) == (0..<3).map { Paper.pdf(pdf, sourcePageIndex: $0) })
        let sizes = records.prefix(3).map { [$0.width, $0.height].map { ($0 * 100).rounded() / 100 } }
        #expect(sizes == [[612, 792], [792, 612], [595.28, 419.53]])
        #expect(records[3].paperAsset?.format == .heic)
        for record in records.dropFirst() {
            #expect(try await store.loadPage(record.id).faults.isEmpty)
        }

        let slide = try await store.loadPage(records[0].id)
        #expect(slide.faults.isEmpty)
        let highlights = try Ink(data: try #require(slide.inkArchive))
        #expect(highlights.strokes.map(\.pen.kind) == [.highlighter, .highlighter])
        try #require(slide.layers.count == 2)
        guard case .pdf(let clipping) = slide.layers[0].payload, case .image = slide.layers[1].payload else {
            Issue.record("the slide's layers are \(slide.layers.map(\.payload.kind))")
            return
        }
        #expect(clipping.asset == pdf && clipping.sourcePageIndex == 2)
        #expect(slide.layers[1].transform.b != 0, "the photo is turned on the page")
    }

    @Test("Pages reads back as it was left: rotated pages on their templates, a picture above the ink, cropped and turned, and two pages in the trash with what they had", arguments: Golden.alike)
    func pagesRead(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.pages, at: version)
        defer { withExtendedLifetime(scratch) {} }
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        let index = loaded.index
        #expect(index.pages.map(\.paper.drawn) == [Golden.templates[1], Golden.templates[3]])
        #expect(index.pages.map(\.geometry) == [.letter.rotated(by: .clockwise), .letter.rotated(by: .half)])
        let page = try await store.loadPage(index.pages[0].id)
        #expect(page.faults.isEmpty && page.layers.count == 2)
        #expect(page.layers.map { $0.raised != nil } == [false, true])
        guard case .image(let photo) = page.layers[1].payload else { Issue.record("no picture"); return }
        #expect(photo.crop == Golden.crop && photo.naturalSize == PixelSize(width: 300, height: 200))
        let ink = try Ink(data: try #require(page.inkArchive))
        let line = try #require(ink.strokes.first)
        #expect(line.bounds.height > line.bounds.width, "written across the page, and down it once the page is rotated")

        #expect(Set(index.trash.map(\.record.paper.drawn)) == [Golden.templates[0], Golden.templates[2]])
        let first = try #require(index.trash.first { $0.record.paper.drawn == Golden.templates[0] })
        let third = try #require(index.trash.first { $0.record.paper.drawn == Golden.templates[2] })
        #expect(index.tabs.map(\.name) == Golden.sideTabs.map(\.name) && index.tabs.map(\.color) == Golden.sideTabs.map(\.color))
        #expect(index.tabs.map(\.page) == [index.pages[0].id, third.id])
        #expect(index.sections.map { [$0.first, $0.last] } == [[0, 0], [1, 1]], "the second stands at the page after its own")
        let tags = try await SpaceStore(base: scratch.root).libraryTags()
        #expect(tags.all.map(\.name) == ["ask in office hours", "exam 2"] && tags.held.keys.contains(Golden.deletedTag.id))
        #expect(tags.tags(for: index.tags[index.pages[0].id]).map(\.name) == ["ask in office hours", "exam 2"])
        #expect(tags.tags(for: index.tags[third.id]).map(\.name) == ["exam 2"] && tags.tags(for: index.tags[index.pages[1].id]).isEmpty)
        #expect(index.tags[index.pages[1].id] == [Golden.deletedTag.id: Golden.deletedTag.mark], "its mark is still there")
        #expect(first.after == nil && first.bookmark == nil)
        #expect(third.after == index.pages[0].id && third.bookmark == Golden.trashedMark)
        let held = try await store.loadPage(third.id)
        #expect(try Ink(data: try #require(held.inkArchive)).strokes.count == 1)
        #expect(index.restoring(third.id).restoring(first.id).pages.map(\.paper.drawn) == Golden.templates)
    }

    @Test("Worksheet reads back as flow 3 wrote it, with the page the import replaced dead in the log and an asset a crash left beside it", arguments: Golden.alike)
    func worksheetReads(version: Int) async throws {
        let (scratch, store) = try await notebook(Golden.worksheet, at: version)
        defer { withExtendedLifetime(scratch) {} }
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        let records = loaded.index.pages
        try #require(records.count == 2)
        guard case .pdf(let pdf, 0) = records[0].paper, case .image(let flattened) = records[1].paper else {
            Issue.record("the worksheet's papers are \(records.map(\.paper))")
            return
        }
        let sheet = try await store.loadPage(records[0].id)
        #expect(sheet.faults.isEmpty)
        #expect(try Ink(data: try #require(sheet.inkArchive)).strokes.count == 3)
        #expect(try await store.loadPage(records[1].id).faults.isEmpty)

        // The blank first page the import took the place of: dead, and kept.
        let held = try await store.space.deadPages(of: store.notebookID)
        #expect(held == 1)

        // A photo whose layer never landed.
        let assets = try FileManager.default.contentsOfDirectory(atPath: store.space.assetsDirectory(of: store.notebookID).path)
        #expect(Set(assets).subtracting([pdf.fileName, flattened.fileName]).count == 1)
    }
}

extension GoldenCorpusTests {
    @Test("The whiteboard reads back: its boards in order, every tile and what is in it, a stroke moved home, and the view it was left at", arguments: Golden.alike)
    func whiteboardReads(version: Int) async throws {
        let scratch = try Golden.copy("golden-whiteboard", of: Golden.corpus(version))
        let store = try SpaceStore(base: scratch.root)
        #expect(try await store.document(Golden.whiteboard) == .whiteboard)
        let index = try await store.loadWhiteboard(Golden.whiteboard)
        #expect(index.boards.map(\.ground) == Golden.grounds(at: version))
        let first = index.boards[0].id
        #expect(try await store.loadTiles(of: first) == BoardTiles(cells: Set(Golden.tiles.keys), refused: [:]))
        var moved = 0
        for (cell, count) in Golden.tiles {
            let ink = try Ink(data: try await store.loadTile(TileID(of: cell, on: first)))
            #expect(ink.strokes.count == count)
            #expect(ink.strokes.allSatisfy { BoardGrid.home(of: $0) == cell && $0.isVisible })
            moved += ink.strokes.count { $0.transform != .identity }
        }
        #expect(moved == 1)
        let bytes = try await WhiteboardPackage(space: store, whiteboardID: Golden.whiteboard).loadPage(PageID(raw: first.raw))
        #expect(bytes.faults.isEmpty && bytes.layers == Golden.held([Golden.boardSticky, Golden.boardTable] + Golden.boardShapes, at: version))
        if version >= 8 {
            let cell = try #require(bytes.held[InkHolder(layer: Golden.boardTable.id, cell: Golden.boardTable.table!.cell(1, 1))])
            #expect(try Ink(data: cell).strokes.count == 1)
        }
        let held = try #require(bytes.held[InkHolder(layer: Golden.boardSticky.id)])
        #expect(try Ink(data: held).strokes.count == 1)
        #expect(try await store.loadTiles(of: index.boards[1].id).cells == [TileCell(column: 0, row: 0)])
        #expect(try await store.loadTiles(of: index.boards[2].id).cells.isEmpty)
        let pages = try await store.loadBoard(index.boards[2].id, of: Golden.whiteboard)
        #expect(pages.faults.isEmpty && pages.layers == Golden.leaves)
        for ref in Golden.printed { #expect(try await !store.readAsset(ref, of: Golden.whiteboard).isEmpty) }
        #expect(await store.readWhiteboardView(of: Golden.whiteboard)
            == WhiteboardViewState(board: index.boards[1].id, cameras: [first: Golden.camera, index.boards[1].id: .home]))
    }
}

extension SpaceStore {
    func nodes(under notebook: NotebookID) throws -> [SpaceNode] { try space.tree(notebook.raw, includingDead: true) }

    func deadPages(of notebook: NotebookID) throws -> Int {
        try space.tree(notebook.raw, includingDead: true, depth: 1).dropFirst().filter { $0.kind == Kind.page && !$0.alive }.count
    }
}

#if DEBUG
/// Writes the corpus for the current version into `Fixtures/Golden/v<N>/`,
/// over whatever is there, through the APIs the three flows use. Run it on
/// purpose and alone; `TEST_RUNNER_` is how the variable reaches the
/// simulator's test process:
///
///     TEST_RUNNER_TN_WRITE_GOLDEN=1 xcodebuild test -project TuberNotes.xcodeproj \
///       -scheme TuberNotes -only-testing:TNTests/GoldenCorpusGenerator \
///       -destination "platform=iOS Simulator,name=$(< Tools/pinned-simulator)"
///
/// While the current version is still being made, run it again after any
/// change to a record's keys, a merge of two branches' among them: the pins
/// and the corpus must agree on every key.
///
/// An older version's directory is never written again: it is the input of
/// the step that leaves it.
@Suite("Format: the golden corpus generator")
@MainActor
struct GoldenCorpusGenerator {
    @Test(
        "Writes the corpus for the current version",
        .enabled(if: ProcessInfo.processInfo.environment["TN_WRITE_GOLDEN"] != nil, "Rewrites the checked-in corpus, so it runs only on purpose")
    )
    func write() async throws {
        let scratch = try Scratch("golden-write")
        let library = Library(store: try LibraryStore(base: scratch.root))
        let store = library.store
        let physics = try await store.createFolder(named: Golden.physics, in: "")
        try await store.setDecoration(Golden.physicsDecoration, at: physics.relativePath)
        _ = try await store.createFolder(named: "Week 1", in: physics.relativePath)
        let lecture = try await writeLecture(in: library)
        try await writeWorksheet(in: library)
        try await writePages(in: library)
        try await writeTemplates(in: library)
        try await writeElements(in: library)
        let blank = try await writeBlank(in: library, linkingTo: lecture)
        try await store.setFavorite(blank, true)
        try await store.setFavorite(try #require(physics.identity), true)
        try await store.setLocked(try await store.notebookStore(at: Golden.papers).notebookID, true)
        let oldNotes = try await store.createNotebook(named: "Old notes", in: "")
        _ = try await library.trash(at: oldNotes.relativePath)
        let oldFolder = try await store.createFolder(named: "Old folder", in: physics.relativePath)
        _ = try await library.trash(at: oldFolder.relativePath)
        try await placeCrashLeftover(in: try await store.notebookStore(at: Golden.worksheet))
        try await writeWhiteboard(in: store.space, printed: store.templateAssets)
        try await writeRecordings(in: store.space, lecture: lecture.notebook)
        try await writeCards(in: store, lecture: lecture.notebook)

        // The space and its log, copied while the library is idle, then
        // opened and closed alone, so the copy's log is folded into the one
        // file a closed space is.
        let files = FileManager.default
        let staging = try Scratch("golden-stage")
        let staged = staging.root.appendingPathComponent(Golden.spaceName).path
        for suffix in ["", "-wal"] where files.fileExists(atPath: store.space.spaceURL.path + suffix) {
            try files.copyItem(atPath: store.space.spaceURL.path + suffix, toPath: staged + suffix)
        }
        do { _ = try Space(at: URL(fileURLWithPath: staged)) }
        #expect(!files.fileExists(atPath: staged + "-wal"))

        if files.fileExists(atPath: Golden.current.path) { try files.removeItem(at: Golden.current) }
        try files.createDirectory(at: Golden.current, withIntermediateDirectories: true)
        try files.copyItem(atPath: staged, toPath: Golden.current.appendingPathComponent(Golden.spaceName).path)
        try files.copyItem(at: store.space.assetsRoot, to: Golden.current.appendingPathComponent("Assets"))
        try Golden.manifest(of: Golden.current)
            .write(to: Golden.current.appendingPathComponent(Golden.manifestName), atomically: true, encoding: .utf8)
    }

    /// Flow 2: a lecture PDF in place of the blank first page, highlights,
    /// a clipping of the third slide, a photo turned on the page, and a photo
    /// as a new page's paper. Returns the notebook and its first slide, for
    /// Blank's link into it.
    private func writeLecture(in library: Library) async throws -> (notebook: NotebookID, page: PageID) {
        let item = try await library.store.createNotebook(named: "Lecture", in: Golden.physics)
        let notebook = try await checkedOut(item.relativePath, in: library)
        let pdf = try Golden.lecturePDF()
        let slides = try await notebook.importPDF(pdf)
        let asset = try #require(notebook.paper(of: slides[0])?.asset)
        notebook.inkChanged(on: slides[0], Ink(strokes: [
            try Golden.line(.highlighter, .medium, from: (72, 120), to: (420, 120)),
            try Golden.line(.highlighter, .thick, from: (72, 180), to: (300, 180)),
        ]))
        let extent = try #require(PDFSource(data: pdf)?.page(at: 2).flatMap { PDFSource.displayExtent(of: $0) })
        let clipping = Layer(
            id: LayerID(),
            transform: .placing(sourceWidth: extent.width, sourceHeight: extent.height, at: (72, 420), scale: 0.5),
            payload: .pdf(PDFLayer(asset: asset, sourcePageIndex: 2, sourceExtent: extent)))
        try await notebook.addLayer(clipping, assetData: pdf, on: slides[0])
        try await notebook.importImage(try Fixture.imageData(width: 300, height: 200), on: slides[0])
        let photo = try #require(notebook.state(of: slides[0])?.content?.layers.last)
        let turned = photo.transform.concatenating(PageSpaceTransform(a: 0.8, b: 0.6, c: -0.6, d: 0.8, tx: 120, ty: -40))
        #expect(notebook.transformLayer(on: slides[0], layer: photo.id, to: turned) == .accepted)
        let photoPage = notebook.appendPage(after: slides.last)
        try await notebook.importImageAsPaper(try Fixture.imageData(width: 300, height: 400), on: photoPage)
        try await close(notebook, at: item.relativePath, in: library)
        return (notebook.notebookID, slides[0])
    }

    /// Flow 3: a worksheet PDF in place of the blank first page, answers
    /// written on it, and the page flattened into a new one to hand in.
    private func writeWorksheet(in library: Library) async throws {
        let item = try await library.store.createNotebook(named: "Worksheet", in: Golden.week)
        let notebook = try await checkedOut(item.relativePath, in: library)
        let sheet = try #require(try await notebook.importPDF(try Fixture.pdfData(pages: 1)).first)
        notebook.inkChanged(on: sheet, Ink(strokes: [
            try Golden.line(.fountain, .thin, from: (60, 120), to: (300, 130)),
            try Golden.line(.brush, .medium, from: (60, 220), to: (240, 210)),
            try Golden.line(.ball, .thin, from: (60, 320), to: (330, 330)),
        ]))
        let flattened = try await notebook.flatten(sheet)
        let geometry = try #require(notebook.index.record(of: sheet)).geometry
        _ = try await notebook.addPage(at: .after(sheet), geometry: geometry, paper: .asset(.image(flattened)))
        try await close(notebook, at: item.relativePath, in: library)
    }

    /// What is done to a page as a whole, on papers with every part of a
    /// template set between them: one written on, with a picture brought
    /// above the ink, and rotated a quarter; one rotated a half; and two
    /// moved to the trash, one of them the first page, which follows none.
    private func writePages(in library: Library) async throws {
        let item = try await library.store.createNotebook(named: "Pages", in: "")
        let notebook = try await checkedOut(item.relativePath, in: library)
        try await notebook.setPaper(.drawn(Golden.templates[0]), on: notebook.pageIDs[0])
        for template in Golden.templates.dropFirst() {
            try await notebook.addPage(at: .last, geometry: .letter, paper: .drawn(template))
        }
        let pages = notebook.pageIDs
        notebook.inkChanged(on: pages[1], Ink(strokes: [try Golden.line(.ball, .medium, from: (200, 200), to: (520, 210))]))
        try notebook.insertLayer(textLayer("Heading", rect: PageRect(x: 72, y: 30, width: 300, height: 40)), on: pages[1])
        try await notebook.importImage(try Fixture.imageData(width: 300, height: 200), on: pages[1])
        let picture = try #require(notebook.state(of: pages[1])?.content?.layers.last)
        #expect(notebook.editSelection(on: pages[1], .layer(picture.id), edit: .bringToFront) == .accepted(.layer(picture.id)))
        try await notebook.cropPhoto(picture.id, on: pages[1], to: Golden.crop, original: try notebook.photo(on: pages[1], layer: picture.id))
        try notebook.rotatePage(pages[1], by: .clockwise)
        try notebook.rotatePage(pages[3], by: .half)
        notebook.inkChanged(on: pages[2], Ink(strokes: [try Golden.line(.fountain, .thin, from: (72, 100), to: (300, 100))]))
        notebook.bookmark(pages[2], titled: Golden.trashedMark)
        for tab in Golden.sideTabs { notebook.addSideTab(named: tab.name, color: tab.color, at: pages[tab.page]) }
        let shelf = TagShelf(store: library.store), space = library.store.space
        for made in Golden.tags + [(tag: Golden.deletedTag, now: nil, pages: [3])] {
            try await space.keepTag(made.tag)
            for page in made.pages { notebook.put(made.tag, on: pages[page]) }
            if let now = made.now { await shelf.rename(made.tag, to: now) }
        }
        await shelf.delete(Golden.deletedTag)
        #expect(shelf.refusal == nil)
        try notebook.movePageToTrash(pages[2])
        try notebook.movePageToTrash(pages[0])
        try await close(notebook, at: item.relativePath, in: library)
    }

    /// What the template editor makes: each saved in the library with what it
    /// prints, one more saved and deleted, and a notebook with a page on each,
    /// which holds its own copy.
    private func writeTemplates(in library: Library) async throws {
        let prints = [try Fixture.pdfData(pages: 1), try #require(ImageImport.normalize(try Fixture.imageData(width: 120, height: 160))).heic]
        func asset(of template: PageTemplate) -> TemplateAsset? {
            template.artwork.map { TemplateAsset(ref: $0.asset, data: prints[Golden.printed.firstIndex(of: $0.asset)!]) }
        }
        let shelf = TemplateShelf(store: library.store)
        for (place, template) in Golden.papersNow.enumerated() {
            _ = try #require(await shelf.save(template, named: Golden.templateName(place), size: .letter, asset: asset(of: template)))
        }
        await shelf.delete(try #require(await shelf.save(.lined, named: "Deleted", size: nil)))
        #expect(shelf.refusal == nil)
        let item = try await library.store.createNotebook(named: "Templates", in: "", geometry: .letter, paper: Golden.newTemplates[0])
        let notebook = try await checkedOut(item.relativePath, in: library)
        for template in Golden.papersNow.dropFirst() {
            if let asset = asset(of: template) { try await notebook.holdArtwork(asset.data, as: asset.ref) }
            try await notebook.addPage(at: .last, geometry: .letter, paper: .drawn(template))
        }
        let last = try #require(notebook.pageIDs.last)
        notebook.windowChanged(to: notebook.pageIDs)
        try await waitUntil { notebook.state(of: last)?.content != nil }
        for text in Golden.texts {
            try notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(text)), on: last)
        }
        let lines = try Golden.taskLines.map { try Golden.line(.ball, .medium, from: $0.from, to: $0.to) }
        notebook.inkChanged(on: last, Ink(strokes: lines))
        for (n, line) in lines.enumerated() {
            guard case .accepted(let made) = notebook.editSelection(on: last, .strokes([line.id]), edit: .makeTask(eachLine: false)) else { throw CancellationError() }
            guard n == 0 else { continue }
            #expect(notebook.editSelection(on: last, made, edit: .due(Golden.taskDay)) == .accepted(made))
            _ = notebook.editSelection(on: last, made, edit: .tick(true))
        }
        // Kept before the row goes, so that it is dead with what is in it and
        // not never there.
        let second = notebook.pageIDs[1], table = Golden.tables[0].table!
        try notebook.insertLayers(Golden.tables, on: second)
        notebook.inkChanged(on: second, Ink(strokes: try Golden.tableInk()))
        await notebook.flush()
        #expect(notebook.editTable(Golden.tables[0].id, on: second, .delete(.row(table.rows[2].id))) == .accepted)
        #expect(notebook.editTable(Golden.tables[0].id, on: second, .move(.column(table.columns[2].id), to: 0)) == .accepted)
        try await writePlies(in: notebook, on: notebook.pageIDs[2], notebook.pageIDs[3])
        try await close(notebook, at: item.relativePath, in: library)
    }

    /// A page of four plies and a fifth that was deleted, and one whose own was.
    private func writePlies(in notebook: Notebook, on page: PageID, _ other: PageID) async throws {
        func write(_ y: Double, from x: Double = 100, on page: PageID) throws {
            let line = try Golden.line(.ball, .medium, from: (x, y), to: (x + 100, y + 4)), there = try #require(notebook.state(of: page)?.content)
            notebook.inkChanged(on: page, Ink(strokes: there.ink.strokes + [there.layers.landing(line, from: CGPoint(x: x, y: y))]))
        }
        func plies() -> [Ply] { notebook.plies(on: page)?.all ?? [] }
        try write(Golden.plyLines[0], on: page)
        try notebook.editPlies(.add, on: page)
        let table = try notebook.addTable(rows: 2, columns: 2, on: page, shown: nil)
        let there = try #require(notebook.state(of: page)?.content?.layers.first { $0.id == table }), size = try #require(there.table).size
        #expect(notebook.transformLayer(on: page, layer: table, to: .unitSquare(to: PageRect(x: 60, y: 200, width: size.width, height: size.height))) == .accepted)
        try write(Golden.plyLines[1], from: 70 + size.width / 2, on: page)
        try notebook.editPlies(.add, on: page)
        let note = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 80, y: 420, width: 200, height: 160)),
            payload: .sticky(StickyNote(width: 200, height: 160, color: StickyNote.colors[1])), raised: 1_900_000_000_000
        )
        try notebook.insertLayer(note, on: page)
        try write(Golden.plyLines[2], on: page)
        try notebook.editPlies(.add, on: page)
        try write(Golden.plyLines[3], on: page)
        try notebook.editPlies(.add, on: page)
        try write(700, on: page)
        await notebook.flush()
        try notebook.editPlies(.delete(try #require(plies().last).id), on: page)
        for (ply, said) in zip(plies(), Golden.plies) {
            try notebook.editPlies(.name(ply.id, said.name), on: page)
            if said.seenThrough > 0 { try notebook.editPlies(.seeThrough(ply.id, said.seenThrough), on: page) }
            if said.isHidden { try notebook.editPlies(.hide(ply.id, true), on: page) }
            if said.isLocked { try notebook.editPlies(.lock(ply.id, true), on: page) }
        }
        try write(100, on: other)
        try notebook.editPlies(.add, on: other)
        try write(140, on: other)
        await notebook.flush()
        try notebook.editPlies(.delete(PlyID(ownOf: other)), on: other)
    }

    /// Two elements saved, one of them a task, and one deleted.
    private func writeElements(in library: Library) async throws {
        let shelf = ElementShelf(store: library.store)
        let photo = try #require(ImageImport.normalize(try Fixture.imageData(width: 120, height: 160))).heic
        let strokes = Ink(strokes: [
            try Golden.line(.fountain, .medium, from: (0, 0), to: (140, 12)), try Golden.line(.fountain, .thin, from: (20, 24), to: (120, 24)),
        ])
        let task = try #require(strokes.makingTasks([strokes.strokes.map(\.id)], on: .letter, []))
        for (name, drawing) in [
            (Golden.elementNames[1], ElementDrawing(ink: task.ink, layers: [])), ("Deleted", ElementDrawing(ink: strokes, layers: [])),
            (Golden.elementNames[0], ElementDrawing(ink: try Golden.elementInk(), layers: Golden.elementLayers)),
        ] {
            _ = try #require(await shelf.save(drawing, named: name, assets: [Golden.elementPhoto.fileName: photo]))
        }
        await shelf.delete(try #require(shelf.elements.first { $0.name == "Deleted" }))
        #expect(shelf.refusal == nil)
    }

    /// Two flashcards of the lecture's, a third deleted, and one of the
    /// whiteboard's.
    private func writeCards(in store: LibraryStore, lecture: NotebookID) async throws {
        let photo = try #require(ImageImport.normalize(try Fixture.imageData(width: 120, height: 160))).heic
        let page = try #require(try await store.space.load(lecture).index.pageIDs.first), board = try #require(try await store.space.loadWhiteboard(Golden.whiteboard).boards.first).id.page
        let cards = try Golden.cards(page: page, board: board)
        let deleted = Flashcard(question: cards[1].question, answer: cards[1].answer, page: page, made: 1)
        for (card, document) in [(cards[0], lecture), (cards[1], lecture), (deleted, lecture), (cards[2], Golden.whiteboard)] {
            #expect(try await store.keep(card, files: [Golden.elementPhoto: photo], in: document))
            for review in card.reviews { try await store.answer(card.id, review, in: document) }
        }
        try await store.pause(cards[1].id, true, in: lecture)
        try await store.delete(deleted.id, in: lecture)
    }

    /// Two recordings, and a third deleted.
    private func writeRecordings(in store: SpaceStore, lecture: NotebookID) async throws {
        let sound = try await TestSound.kept(seconds: 1)
        let deleted = Recording(id: RecordingID(), audio: AssetRef(id: AssetID(), format: .m4a), stretches: Golden.unread.stretches)
        for (recording, document) in [(Golden.recording, lecture), (deleted, lecture), (Golden.unread, Golden.whiteboard)] {
            #expect(try await store.keep(recording, audio: sound, in: document))
        }
        try await store.delete(deleted.id, in: lecture)
    }

    /// Flow 1: the four papers; every ink at every width, a stroke the pixel
    /// eraser cut, one that ran off the page and two fills; a page drawn on and erased;
    /// text through a session at each alignment, the last box locked; a link
    /// inside the notebook and one into the lecture; a titled and an untitled
    /// mark; and the second page in view. Returns its identity, for a star.
    private func writeBlank(in library: Library, linkingTo lecture: (notebook: NotebookID, page: PageID)) async throws -> ItemIdentity {
        let item = try await library.store.createNotebook(named: "Blank", in: "")
        let notebook = try await checkedOut(item.relativePath, in: library)
        var pages = notebook.pageIDs
        for paper in [DrawnPaper.lined, .grid, .dotted] {
            pages.append(try await notebook.addPage(at: pages.last.map(PagePlace.after) ?? .last, geometry: .letter, paper: .drawn(PageTemplate(paper))))
        }

        // The pixel eraser masks the stroke it cuts rather than splitting it.
        var strokes = try Golden.everyPen().enumerated().map { offset, pen in
            let y = 48 + 40 * Double(offset)
            return InkStroke.drawn(pen, through: TestInk.polyline([CGPoint(x: 72, y: y), CGPoint(x: 420, y: y + 12)]))
        }
        strokes.append(try Golden.line(
            .fountain, .medium, from: (72, 560), to: (420, 560), erasedAlong: [CGPoint(x: 72, y: 560), CGPoint(x: 232, y: 560)]
        ))
        strokes.append(try Golden.line(.fountain, .medium, from: (480, 700), to: (700, 860)))
        strokes += try Golden.dashed(at: Golden.schema)
        let units = StrokeSample.positionUnits, newest = strokes.map(\.created).max() ?? 0
        let fills = Golden.fills.enumerated().map { n, fill in
            TestInk.fill(fill.rings.map { $0.map { CGPoint(x: Double($0.x), y: Double($0.y)) } }, color: fill.color, created: newest + 1 + Int64(n))
        }
        strokes.append(fills[0])
        strokes.append(fills[1].erasing(
            EraseArea(radius: UInt32(8 * units), places: Golden.fillCut.map { EraseArea.Place(x: Int32($0.x * units), y: Int32($0.y * units)) }, kind: .standard),
            replacingLast: false
        ))
        notebook.inkChanged(on: pages[0], Ink(strokes: strokes))
        let raised = PageStack.time(above: Ink(strokes: strokes), [])
        let stickies = Golden.stickies.enumerated().map { n, note in
            Layer(id: LayerID(), transform: note.1, payload: .sticky(note.0), raised: raised + Int64(n))
        }
        try notebook.insertLayers(
            [Layer(id: LayerID(), transform: .identity, payload: .note(Golden.note))]
                + Golden.tapes.enumerated().map { n, tape in Layer(id: LayerID(), transform: tape.1, payload: .tape(tape.0), locked: n == 2) } + stickies,
            on: pages[0]
        )
        // One line on each, the page's first and the last past its note's
        // edge, and the last note folded over its line.
        let on = try stickies.enumerated().map { n, note in
            let box = Golden.box(note.transform)
            let line = try Golden.line(.ball, .medium, from: (box.x + 20, box.y + 60), to: (box.x + box.width + (n == 1 ? -40 : 30), box.y + 64))
            return try #require(line.held(by: note))
        }
        notebook.inkChanged(on: pages[0], Ink(strokes: strokes + on))
        #expect(notebook.foldSticky(stickies[2].id, on: pages[0], true) == .accepted)

        notebook.inkChanged(on: pages[1], Ink(strokes: [try Golden.line(.fountain, .thin, from: (72, 100), to: (300, 100))]))
        notebook.inkChanged(on: pages[1], Ink())
        #expect(await notebook.takeUpAside(of: pages[0]) == Ink())
        notebook.asideChanged(beside: pages[0], try Golden.aside())

        for (offset, box) in Golden.boxes.enumerated() {
            let place = PagePoint(x: 72, y: 72 + 140 * Double(offset))
            notebook.createTextBox(on: pages[2], at: place, typing: TextTyping(style: .body, alignment: box.alignment, mode: .free))
            let content = try #require(notebook.state(of: pages[2])?.content)
            let layer = try #require(content.layers.first { $0.id == content.textEditing?.layer })
            notebook.endTextEditing(on: pages[2], layer: layer.id, TextLayer(rect: TextLayer.newBox.moved(to: place), runs: box.runs, alignment: box.alignment))
        }
        let last = try #require(notebook.state(of: pages[2])?.content?.layers.last)
        #expect(notebook.setLayerLock(last.id, on: pages[2], locked: true) == .accepted)

        try notebook.addLinkLayer(on: pages[3], rect: PageRect(x: 72, y: 72, width: 200, height: 44), target: .internalPage(pages[1]))
        try notebook.addLinkLayer(
            on: pages[3], rect: PageRect(x: 72, y: 160, width: 200, height: 44),
            target: .externalPage(notebook: lecture.notebook, page: lecture.page))
        try notebook.insertLayers(Golden.shapes, on: pages[3])
        notebook.bookmark(pages[0], titled: Golden.marks[0])
        notebook.bookmark(pages[3], titled: Golden.marks[1])
        notebook.pageBecameCurrent(pages[1])
        try await close(notebook, at: item.relativePath, in: library)
        return try #require(item.identity)
    }

    /// A whiteboard of six boards, through the store, since nothing above it
    /// makes one yet: ink on every side of the first one's middle and in a
    /// corner of the board, then a stroke moved into another tile, which
    /// leaves the one it came from empty; a line on the second; and the
    /// second in view.
    private func writeWhiteboard(in store: SpaceStore, printed: any AssetReading) async throws {
        let boards = Golden.grounds(at: Golden.schema).map { BoardRecord(id: BoardID(), ground: $0) }
        let index = WhiteboardIndex(id: Golden.whiteboard, createdAt: Date(), boards: boards)
        try await store.createWhiteboard(index.with(boards: [boards[0]]))
        func write(_ strokes: [InkStroke], _ cell: TileCell, on board: BoardID) -> TileWrite {
            TileWrite(board: board, cell: cell, ink: InkEngine.encode(Ink(strokes: strokes.filter { BoardGrid.home(of: $0) == cell })))
        }
        var strokes = [
            try Golden.line(.ball, .medium, from: (200, 200), to: (600, 240)),
            try Golden.line(.fountain, .medium, from: (-300, 300), to: (260, 420)),
            try Golden.line(.brush, .thin, from: (80, -500), to: (340, -480)),
            try Golden.line(.highlighter, .thick, from: (-700, -700), to: (-400, -700)),
            try Golden.line(.ball, .thin, from: (65_500, -65_500), to: (65_536, -65_536)),
            try Golden.line(.ball, .thick, from: (2_100, 1_100), to: (2_300, 1_180)),
        ]
        _ = try await store.saveWhiteboard(index, tiles: Golden.tiles.keys.map { write(strokes, $0, on: boards[0].id) })
        strokes[5] = try #require(strokes[5].transformed(by: CGAffineTransform(translationX: -2_800, y: -1_900)))
        let report = try await store.saveWhiteboard(index, tiles: Golden.tiles.keys.map { write(strokes, $0, on: boards[0].id) })
        #expect(report.refusals.isEmpty)
        let on = try #require(Golden.line(.ball, .medium, from: (-260, -150), to: (100, -140)).held(by: Golden.boardSticky))
        let page = PageID(raw: boards[0].id.raw), layers = [Golden.boardSticky, Golden.boardTable] + Golden.boardShapes
        let written = try [Golden.boardTable].landing(Golden.line(.ball, .medium, from: (-680, -100), to: (-560, -96)), from: CGPoint(x: -680, y: -100))
        let plan = try await store.layerPlan(PageWrite(
            file: PageFile(pageID: page, hasInk: true, layers: layers.map(\.id)), ink: .unchanged, layerFiles: layers,
            held: Ink(strokes: [on, written]).filed(among: layers).held.filter { !$0.value.isEmpty }.mapValues(InkEngine.encode), tables: [Golden.boardTable.id]
        ), of: index.id).get()
        #expect(try await store.saveWhiteboard(index, tiles: [], layers: [plan]).notes.isEmpty)
        let other = try Golden.line(.fountain, .thick, from: (100, 100), to: (400, 160))
        _ = try await store.saveWhiteboard(
            index, tiles: [write([other], TileCell(column: 0, row: 0), on: boards[1].id)], layers: [], asides: [page: InkEngine.encode(try Golden.aside())]
        )
        for ref in Golden.printed { try await store.writeAsset(try await printed.readAsset(ref), ref, of: index.id) }
        let sheets = PageWrite(
            file: PageFile(pageID: boards[2].id.page, hasInk: false, layers: Golden.leaves.map(\.id)), ink: .unchanged, layerFiles: Golden.leaves
        )
        #expect(try await store.saveWhiteboard(index, tiles: [], layers: [try await store.layerPlan(sheets, of: index.id).get()]).refusals.isEmpty)
        try await store.writeWhiteboardView(
            WhiteboardViewState(board: boards[1].id, cameras: [boards[0].id: Golden.camera, boards[1].id: .home]), of: index.id)
    }

    /// What a crash can leave beside a saved notebook, placed by hand because
    /// no writer leaves it on purpose: a photo whose asset landed and whose
    /// layer never did. A save is one transaction, so nothing else is left.
    private func placeCrashLeftover(in worksheet: NotebookStore) async throws {
        let index = try await worksheet.load().index
        let flattened = try #require(index.pages[1].paperAsset)
        try await worksheet.writeAsset(try await worksheet.readAsset(flattened), AssetRef(id: AssetID(), format: .heic))
    }

    private func close(_ notebook: Notebook, at path: String, in library: Library) async throws {
        let outcome = await notebook.close()
        try #require(outcome == .clean, "\(path) closed \(outcome)")
        library.release(path)
    }
}
#endif

/// Checked out as the app opens a notebook, with every page held ready as
/// the window holds the ones it shows, so an import can take the place of
/// a blank first page.
@MainActor
private func checkedOut(_ path: String, in library: Library) async throws -> Notebook {
    var opened: Notebook?
    if case .opened(let notebook) = await library.checkout(path, schedule: fast) { opened = notebook }
    let notebook = try #require(opened, "\(path) did not open")
    notebook.windowChanged(to: notebook.pageIDs)
    try await waitUntil { notebook.pageIDs.allSatisfy { notebook.state(of: $0)?.content != nil } }
    return notebook
}

private extension SpaceStore {
    /// An object and all under it, dead ones too.
    func nodes(of id: UUID) throws -> [SpaceNode] { try space.tree(id, includingDead: true) }
}
