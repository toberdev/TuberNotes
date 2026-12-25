import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook

/// A `.spud`: what goes out in one, what does not, and what it takes for one
/// to come in.
@Suite("Spud file")
@MainActor
struct SpudFileTests {
    private let scratch: Scratch
    private let library: Library
    private var space: SpaceStore { library.store.space }

    init() throws {
        scratch = try Scratch("spud")
        library = Library(store: try LibraryStore(base: scratch.root))
    }

    // MARK: Documents to send

    private struct Sent {
        let item: LibraryItem
        var id: NotebookID { item.notebookID! }
        /// Bytes only what was deleted has.
        let deleted: [(what: String, bytes: Data)]
        /// The same, of what was not.
        let kept: [(what: String, bytes: Data)]
        let assets: Set<AssetRef>
    }

    /// Bytes no two seeds have a stretch of in common.
    private func bytes(_ seed: UInt8, count: Int) -> Data {
        var state = UInt32(seed) &* 2_654_435_761
        return Data((0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: state >> 24)
        })
    }

    private func asset(_ format: AssetFormat, _ seed: UInt8, in document: NotebookID) async throws -> AssetRef {
        let ref = AssetRef(id: AssetID(), format: format)
        try await space.writeAsset(bytes(seed, count: 700), ref, of: document)
        return ref
    }

    private func text(_ words: String, raised: Int64? = nil) -> Layer {
        let run = TextRun(string: words, style: .body)
        return Layer(
            id: LayerID(), transform: .identity,
            payload: .text(TextLayer(rect: PageRect(x: 30, y: 30, width: 300, height: 80), runs: [run], alignment: .leading)), raised: raised
        )
    }

    /// The end of a stroke's record, which is its samples: the same whatever
    /// identity it has.
    private func samples(_ stroke: InkStroke) -> Data { InkEngine.encode(Ink(strokes: [stroke])).suffix(24) }

    private func recording(_ name: String, _ seed: UInt8, in document: NotebookID) async throws -> Recording {
        let recording = Recording(
            id: RecordingID(), audio: AssetRef(id: AssetID(), format: .m4a),
            stretches: [RecordingStretch(start: 1_766_000_000_000, length: 4_000), RecordingStretch(start: 1_766_000_060_000, length: 2_500)],
            name: name, transcript: Transcript(language: "en-US", lines: [TranscriptLine(start: 0, end: 900, text: "\(name) was said")])
        )
        #expect(try await space.keep(recording, audio: bytes(seed, count: 900), in: document))
        return recording
    }

    /// An open note, and what is written on it as a page's write has it.
    private func written(_ strokes: [InkStroke], on note: Layer) -> [InkHolder: Data] {
        Ink(strokes: strokes.map { $0.held(by: note)! }).filed(among: [note]).held.mapValues(InkEngine.encode)
    }

    private func note(_ x: Double, _ y: Double) -> Layer {
        Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 168, height: 156)), payload: .sticky(.new(StickyNote.colors[1])), raised: 1_766_000_000_700)
    }

    /// Four pages and a fifth in the trash, with a thing of every kind on
    /// them and a thing of every kind deleted.
    private func notebook(named name: String = "Biology") async throws -> Sent {
        let item = try await library.store.createNotebook(named: name, in: "")
        let id = item.notebookID!
        let photo = try await asset(.heic, 1, in: id), pdf = try await asset(.pdf, 2, in: id), print = try await asset(.pdf, 3, in: id)
        let gonePhoto = try await asset(.heic, 4, in: id), trashedPaper = try await asset(.heic, 5, in: id)
        let pages = [
            PageRecord(id: PageID(), geometry: PageGeometry(width: 792, height: 612, rotation: .clockwise), paper: .drawn(.lined)),
            PageRecord(id: PageID(), geometry: PageGeometry(width: 400, height: 600), paper: .pdf(pdf, sourcePageIndex: 1)),
            PageRecord(id: PageID(), geometry: .letter, paper: .drawn(PageTemplate(.grid, artwork: TemplateArtwork(asset: print, sourcePageIndex: 0)))),
            PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank)),
            PageRecord(id: PageID(), geometry: .letter, paper: .image(trashedPaper)),
        ]
        let store = NotebookStore(space: space, notebookID: id)
        let whole = TestInk.stroke([CGPoint(x: 11, y: 12), CGPoint(x: 90, y: 47), CGPoint(x: 160, y: 12)])
        let cut = TestInk.erased(TestInk.stroke([CGPoint(x: 10, y: 200), CGPoint(x: 210, y: 203)], kind: .highlighter), along: [CGPoint(x: 100, y: 200)], radius: 8)
        let fill = TestInk.fill([[CGPoint(x: 40, y: 400), CGPoint(x: 200, y: 402), CGPoint(x: 120, y: 520)]])
        let erased = TestInk.stroke([CGPoint(x: 301, y: 302), CGPoint(x: 377, y: 351), CGPoint(x: 420, y: 333)])
        let trashedInk = TestInk.stroke([CGPoint(x: 51, y: 602), CGPoint(x: 137, y: 651), CGPoint(x: 220, y: 633)])
        let onNote = TestInk.stroke([CGPoint(x: 520, y: 420), CGPoint(x: 561, y: 433), CGPoint(x: 640, y: 421)])
        let offNote = TestInk.stroke([CGPoint(x: 530, y: 471), CGPoint(x: 577, y: 483), CGPoint(x: 631, y: 472)])
        let tape = Fixture.tapeLayer(), note = note(500, 400), folded = Fixture.stickyLayer(), image = Fixture.imageLayer(asset: photo), gone = Fixture.imageLayer(asset: gonePhoto), goneText = text("deleted words")
        let shape = Fixture.shapeLayer(), arrow = Fixture.arrowLayer(on: shape)
        // A table with a row, its words and its writing deleted.
        let empty = TableTests.table(40, 560, rows: 3, columns: 2)
        let words = empty.table!.holding(TableTests.words("kept cell"), in: empty.table!.cell(0, 1))!.holding(TableTests.words("deleted cell"), in: empty.table!.cell(1, 1))!
        let fullTable = empty.with(words), table = empty.with(words.with(rows: [words.rows[0], words.rows[2]]))
        // Bent, since a straight line ends in the samples any other does.
        func inked(_ row: Int, _ points: [CGPoint]) throws -> InkStroke {
            let places = try #require(TablePlaces(fullTable)), paper = try #require(places.paper(of: places.table.cell(row, 0)))
            return try #require(TestInk.stroke(points.map { $0.applying(paper.toPage) }).held(by: paper))
        }
        let inACell = try inked(0, [CGPoint(x: 10, y: 20), CGPoint(x: 41, y: 33), CGPoint(x: 80, y: 21)])
        let inAGoneOne = try inked(1, [CGPoint(x: 12, y: 40), CGPoint(x: 37, y: 17), CGPoint(x: 91, y: 44)])
        let layers = [
            image, Fixture.linkLayer(to: pages[2].id), text("kept words"),
            Layer(id: LayerID(), transform: image.transform, payload: image.payload, locked: true, raised: 1_766_000_000_500), tape,
            note, folded, shape, arrow,
        ]
        func cells(_ strokes: [InkStroke]) -> [InkHolder: Data] { Ink(strokes: strokes).filed(among: [fullTable]).held.mapValues(InkEngine.encode) }
        var index = NotebookIndex(
            notebookID: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), pages: pages,
            bookmarks: [PageBookmark(page: pages[1].id, title: "Cells"), PageBookmark(page: pages[4].id, title: "Trashed title")],
            tabs: [
                SideTab(id: SideTabID(), name: "Trashed tab", color: .red, page: pages[4].id), SideTab(id: SideTabID(), name: "Labs", color: .green, page: pages[2].id),
                SideTab(id: SideTabID(), name: "Lectures", color: .purple, page: pages[0].id),
            ],
            tags: PageTags([pages[0].id: Self.marks("exam 2", "ask"), pages[2].id: Self.marks("exam 2"), pages[4].id: Self.marks("Trashed tag")]),
            appearance: .dark
        )
        func write(_ page: Int, _ strokes: [InkStroke], _ layers: [Layer], on held: [InkStroke] = [], in cells: [InkHolder: Data] = [:]) -> PageWrite {
            PageWrite(
                file: PageFile(pageID: pages[page].id, hasInk: true, layers: layers.map(\.id)),
                ink: .archive(InkEngine.encode(Ink(strokes: strokes))), layerFiles: layers, held: (held.isEmpty ? [:] : written(held, on: note)).merging(cells) { $1 }
            )
        }
        var report = try await store.save(SaveBatch(index: index, indexChanged: true, pages: [
            write(0, [whole, cut, fill, erased], layers + [gone, goneText, fullTable], on: [onNote, offNote], in: cells([inACell, inAGoneOne])), write(1, [whole], []), .newBlank(pages[2].id), .newBlank(pages[3].id), write(4, [trashedInk], []),
        ]))
        #expect(report.refusals.isEmpty)
        index = index.trashing(pages[4].id, at: Date())
        report = try await store.save(SaveBatch(index: index, indexChanged: true, pages: [write(0, [whole, cut, fill], layers + [table], on: [onNote], in: cells([inACell]))]))
        #expect(report.refusals.isEmpty)
        let kept = try await recording("Lecture", 6, in: id), deleted = try await recording("Deleted lecture", 7, in: id)
        try await space.delete(deleted.id, in: id)
        return Sent(
            item: item,
            deleted: [
                ("ink", samples(erased)), ("ink on a note", samples(offNote)), ("ink in a row", samples(inAGoneOne)), ("words in a row", Data("deleted cell".utf8)), ("the trashed page's ink", samples(trashedInk)), ("text", Data("deleted words".utf8)),
                ("the photo's name", Data(gonePhoto.fileName.utf8)), ("the photo", bytes(4, count: 700)),
                ("the trashed page's paper", bytes(5, count: 700)), ("its title", Data("Trashed title".utf8)), ("its side tab", Data("Trashed tab".utf8)), ("its tag", Data("Trashed tag".utf8)),
                ("the audio", bytes(7, count: 900)), ("its name", Data(deleted.audio.fileName.utf8)), ("what was said", Data("Deleted lecture".utf8)),
            ],
            kept: [
                ("ink", samples(whole)), ("ink on a note", samples(onNote)), ("ink in a cell", samples(inACell)), ("words in a cell", Data("kept cell".utf8)), ("a fill", samples(fill)), ("text", Data("kept words".utf8)), ("the photo", bytes(1, count: 700)),
                ("the title", Data("Cells".utf8)), ("the audio", bytes(6, count: 900)), ("what was said", Data("Lecture was said".utf8)),
            ],
            assets: [photo, pdf, print, kept.audio]
        )
    }

    private static func marks(_ names: String...) -> [TagID: TagMark] {
        Dictionary(uniqueKeysWithValues: names.map { (TagID(of: $0), TagMark(name: $0, color: .green)) })
    }

    private func whiteboard() async throws -> Sent {
        let item = try await library.store.createWhiteboard(named: "Ideas", in: "")
        let id = item.notebookID!
        let photo = try await asset(.heic, 1, in: id)
        let boards = [
            BoardRecord(id: BoardID(), ground: .dotted, name: "Plan"), BoardRecord(id: BoardID(), ground: .grid), BoardRecord(id: BoardID(), name: "Deleted board"),
        ]
        let index = WhiteboardIndex(id: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), boards: boards, tags: PageTags([boards[0].id.page: Self.marks("exam 2")]), appearance: .light)
        func line(_ x: Double, _ y: Double) -> InkStroke { TestInk.stroke([CGPoint(x: x, y: y), CGPoint(x: x + 120, y: y + 11)]) }
        let near = line(10, 10), far = line(-5_000, 9_000), erased = line(1_203, 77), gone = line(-333, -444)
        func tile(_ board: Int, _ strokes: [InkStroke]) -> [TileWrite] {
            Dictionary(grouping: strokes, by: BoardGrid.home(of:)).map { TileWrite(board: boards[board].id, cell: $0, ink: InkEngine.encode(Ink(strokes: $1))) }
        }
        let note = note(-900, 40), onNote = line(-880, 90), offNote = line(-870, 131)
        let layers = [Fixture.imageLayer(asset: photo), Fixture.linkLayer(to: boards[1].id.page), note]
        func write(_ strokes: [InkStroke]) -> PageWrite {
            PageWrite(
                file: PageFile(pageID: boards[0].id.page, hasInk: false, layers: layers.map(\.id)), ink: .unchanged, layerFiles: layers, held: written(strokes, on: note)
            )
        }
        #expect(try await space.saveWhiteboard(index, tiles: tile(0, [near, far, erased]) + tile(2, [gone])).refusals.isEmpty)
        #expect(try await space.saveWhiteboard(index, tiles: [], layers: [space.layerPlan(write([onNote, offNote]), of: id).get()]).notes.isEmpty)
        let plan = try await space.layerPlan(write([onNote]), of: id).get()
        let empty = TileWrite(board: boards[0].id, cell: BoardGrid.home(of: erased), ink: InkEngine.encode(Ink()))
        #expect(try await space.saveWhiteboard(index.with(boards: Array(boards[..<2])), tiles: [empty], layers: [plan]).refusals.isEmpty)
        let kept = try await recording("Meeting", 6, in: id)
        return Sent(
            item: item, deleted: [("ink", samples(erased)), ("ink on a note", samples(offNote)), ("a board's ink", samples(gone)), ("its name", Data("Deleted board".utf8))],
            kept: [("ink", samples(far)), ("ink on a note", samples(onNote)), ("a board's name", Data("Plan".utf8))], assets: [photo, kept.audio]
        )
    }

    // MARK: What a document is, whatever its identities

    private struct Contents: Equatable {
        struct Page: Equatable {
            var geometry: PageGeometry
            var paper: Paper
            var title: String?
            var strokes: [Stroke]
            var layers: [Layer]
            /// What is on each of its notes, by where the note is among them.
            var held: [Int: [Stroke]]
            /// And in each cell of its tables, by where that is.
            var cells: [[Int]: [Stroke]] = [:]
        }
        struct Stroke: Equatable {
            let pen: Pen, created: Int64, transform: StrokeTransform, samples: [StrokeSample], mask: [EraseArea]
        }
        var kind: DocumentKind
        var createdAt: Date
        var appearance: PageAppearance?
        var pages: [Page] = []
        /// Each side tab's name and color, and the place of its page.
        var sideTabs: [[String]] = []
        /// The names of the tags on each page.
        var tags: [[String]] = []
        var recordings: [Recording] = []
        var assets: [String: Data] = [:]
    }

    /// Everything in `id`, and its identities apart from it.
    private func contents(of id: NotebookID, in space: SpaceStore) async throws -> (Contents, ids: Set<UUID>) {
        let isBoard = try await space.document(id) == .whiteboard
        let store: any PackageStoring = isBoard ? WhiteboardPackage(space: space, whiteboardID: id) : NotebookStore(space: space, notebookID: id)
        let loaded = try await store.load()
        #expect(loaded.pageFaults.isEmpty)
        #expect(loaded.index.trash.isEmpty || space === self.space)
        var found = Contents(kind: loaded.index.kind, createdAt: loaded.index.createdAt, appearance: loaded.index.appearance)
        var ids: Set<UUID> = [id.raw]
        func same(_ number: Int) -> UUID { UUID(uuidString: "00000000-0000-0000-0000-\(String(format: "%012d", number))")! }
        for record in loaded.index.pages {
            let bytes = try await store.loadPage(record.id)
            #expect(bytes.faults.isEmpty)
            let ink = try bytes.ink ?? bytes.inkArchive.map { try InkEngine.decode($0).get() } ?? Ink()
            ids.insert(record.id.raw)
            ids.formUnion(ink.strokes.map(\.id.raw))
            ids.formUnion(bytes.layers.map(\.id.raw))
            func strokes(_ ink: Ink) -> [Contents.Stroke] {
                ink.strokes.map { .init(pen: $0.pen, created: $0.created, transform: $0.transform, samples: $0.samples, mask: $0.mask) }
                    .sorted { ($0.created, $0.samples[0].x) < ($1.created, $1.samples[0].x) }
            }
            var held: [Int: [Contents.Stroke]] = [:], cells: [[Int]: [Contents.Stroke]] = [:]
            for (holder, data) in bytes.held {
                let ink = try InkEngine.decode(data).get(), at = try #require(bytes.layers.firstIndex { $0.id == holder.layer })
                ids.formUnion(ink.strokes.map(\.id.raw))
                if let cell = holder.cell {
                    let place = try #require(TablePlaces(bytes.layers[at])?.at(cell))
                    cells[[at, place.row, place.column]] = strokes(ink)
                } else {
                    held[at] = strokes(ink)
                }
            }
            found.pages.append(Contents.Page(
                geometry: record.geometry, paper: record.paper, title: loaded.index.bookmarks.first { $0.page == record.id }?.title,
                strokes: strokes(ink),
                layers: bytes.layers.enumerated().map { number, layer in
                    var payload = layer.payload
                    if case .link(let link) = payload, case .internalPage(let target) = link.target {
                        let at = loaded.index.pageIDs.firstIndex(of: target)
                        #expect(at != nil, "a link goes to no page of its own notebook")
                        payload = .link(LinkLayer(rect: link.rect, target: .internalPage(PageID(raw: same(at ?? -1)))))
                    }
                    if case .arrow(let arrow) = payload {
                        // An end is on the shape of its own page it was on.
                        let places = Dictionary(uniqueKeysWithValues: bytes.layers.enumerated().map { ($0.element.id, LayerID(raw: same($0.offset))) })
                        #expect(arrow.held.allSatisfy { places[$0] != nil })
                        payload = .arrow(arrow.copied(onto: places))
                    }
                    if case .table(let table) = payload {
                        ids.formUnion(table.columns.map(\.id.raw) + table.rows.map(\.id.raw))
                        let columns = Dictionary(uniqueKeysWithValues: table.columns.enumerated().map { ($1.id, TableColumnID(raw: same($0))) })
                        payload = .table(TableLayer(
                            columns: table.columns.map { TableLayer.Column(id: columns[$0.id]!, width: $0.width, alignment: $0.alignment, color: $0.color) },
                            rows: table.rows.enumerated().map { at, row in
                                TableLayer.Row(
                                    id: TableRowID(raw: same(at)), height: row.height, color: row.color,
                                    words: Dictionary(uniqueKeysWithValues: row.words.map { (columns[$0]!, $1) })
                                )
                            }, hasHeader: table.hasHeader
                        ))
                    }
                    return Layer(id: LayerID(raw: same(number)), transform: layer.transform, payload: payload, locked: layer.locked, raised: layer.raised)
                },
                held: held, cells: cells
            ))
            for ref in bytes.layers.compactMap(\.payload.asset) + [record.paperAsset].compactMap(\.self) {
                found.assets[ref.fileName] = try await store.readAsset(ref)
            }
        }
        ids.formUnion(loaded.index.sections.map(\.id.raw))
        found.tags = loaded.index.pageIDs.map { loaded.index.tags[$0].values.map(\.name).sorted() }
        found.sideTabs = loaded.index.sections.map { [$0.tab.name, $0.tab.color.rawValue, "\($0.first)"] }
        let held = try await space.recordings(of: id)
        #expect(held.faults.isEmpty)
        for recording in held.recordings {
            ids.insert(recording.id.raw)
            found.assets[recording.audio.fileName] = try await store.readAsset(recording.audio)
            found.recordings.append(Recording(
                id: RecordingID(raw: same(0)), audio: recording.audio, stretches: recording.stretches, name: recording.name, transcript: recording.transcript
            ))
        }
        return (found, ids)
    }

    private func file(of sent: Sent, named name: String? = nil) async throws -> Data {
        try #require(try await SpudFile.data(of: sent.id, named: name ?? sent.item.name, from: space))
    }

    private func open(_ data: Data, in library: Library, named fallback: String = "File name", folder: String = "") async throws -> LibraryItem {
        try #require(try await library.importSpud(data, named: fallback, in: folder) { _, _ in })
    }

    private func anotherLibrary() throws -> (Scratch, Library) {
        let scratch = try Scratch("spud-other")
        return (scratch, Library(store: try LibraryStore(base: scratch.root)))
    }

    // MARK: Going out and coming in

    @Test("A notebook opens in another library as it was, under identities of its own, with every asset it names and no other")
    func notebookRoundTrip() async throws {
        try await roundTrip(try await notebook())
    }

    @Test("A whiteboard opens in another library as it was: its boards, their names and grounds, its ink in tiles and its pictures")
    func whiteboardRoundTrip() async throws {
        try await roundTrip(try await whiteboard())
    }

    private func roundTrip(_ sent: Sent) async throws {
        let (scratch, other) = try anotherLibrary()
        defer { withExtendedLifetime(scratch) {} }
        var told: [Int] = []
        let item = try #require(try await other.importSpud(try await file(of: sent), named: "File name", in: "") { made, _ in told.append(made) })
        #expect(told == Array(0..<told.count) && told.count > 3)
        #expect(item.name == sent.item.name && item.document == sent.item.document)
        let before = try await contents(of: sent.id, in: space), after = try await contents(of: item.notebookID!, in: other.store.space)
        #expect(before.0 == after.0)
        #expect(before.0.pages[0].held.values.map(\.count) == [1])
        #expect(before.0.kind == .whiteboard || Array(before.0.pages[0].cells.keys) == [[9, 0, 0]])
        #expect(!before.0.pages[0].strokes.isEmpty && !before.0.pages[0].layers.isEmpty && !before.0.recordings.isEmpty)
        #expect(before.ids.isDisjoint(with: after.ids))
        #expect(Set(after.0.assets.keys) == Set(sent.assets.map(\.fileName)))
        #expect(Set(try await other.store.space.assets(of: item.notebookID!.raw)) == sent.assets)
        // It can be written in, as any other can.
        guard case .opened(let notebook) = await other.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        notebook.windowChanged(to: [notebook.pageIDs[1]])
        try await waitUntil { notebook.state(of: notebook.pageIDs[1])?.content != nil }
        notebook.inkChanged(on: notebook.pageIDs[1], TestInk.drawing(strokes: 2))
        #expect(await notebook.close() == .clean)
        other.release(item.relativePath)
    }

    @Test("A file written by any version since the first opens")
    func anOlderFile() async throws {
        let sent = try await notebook()
        let data = try await file(of: sent)
        var parts = try entries(of: data)
        for version in Int(SpudFile.firstFormat)..<SpaceStore.schema {
            var manifest = try jsonObject(parts[0].data)
            manifest["formatVersion"] = version
            parts[0].data = try jsonData(manifest)
            let opened = try await open(try #require(ZipArchive.stored(parts)), in: library)
            #expect(try await contents(of: opened.notebookID!, in: space).0 == contents(of: sent.id, in: space).0)
        }
    }

    @Test("A file opened twice is two notebooks, and one opened where it was made is a third, each under the first free name")
    func openingTwice() async throws {
        let sent = try await notebook()
        let data = try await file(of: sent)
        let before = try await contents(of: sent.id, in: space)
        let first = try await open(data, in: library), second = try await open(data, in: library)
        #expect([first.name, second.name] == ["Biology (1)", "Biology (2)"])
        let ids = [before.ids, try await contents(of: first.notebookID!, in: space).ids, try await contents(of: second.notebookID!, in: space).ids]
        #expect(ids[0].isDisjoint(with: ids[1]) && ids[0].isDisjoint(with: ids[2]) && ids[1].isDisjoint(with: ids[2]))
        #expect(try await contents(of: sent.id, in: space) == before)
        try await library.refreshIdentities()
        #expect(library.identities.live.count == 3 && library.identities.collisions.isEmpty)
        // And what came in goes out again.
        let again = try #require(try await SpudFile.data(of: second.notebookID!, named: "Again", from: space))
        #expect(try await open(again, in: library).name == "Again")
    }

    @Test("It is called what the file says, and the file's own name when that is no name for a notebook")
    func names() async throws {
        let sent = try await notebook()
        _ = try await library.store.createFolder(named: "Year 1", in: "")
        #expect(try await open(try await file(of: sent, named: "Cells: part 1"), in: library, folder: "Year 1").relativePath == "Year 1/Cells: part 1.tubernotes")
        for bad in ["", "../../up", ".hidden", "a/b"] {
            #expect(try await open(try await file(of: sent, named: bad), in: library, folder: "Year 1").name.hasPrefix("File name"))
        }
    }

    @Test("Nothing deleted is in the file: no erased stroke, no page from the trash, no deleted recording, picture or word")
    func nothingDeleted() async throws {
        for sent in [try await notebook(), try await whiteboard()] {
            let data = try await file(of: sent)
            for (what, bytes) in sent.kept { #expect(data.range(of: bytes) != nil, "\(what) is missing, so its absence would say nothing") }
            for (what, bytes) in sent.deleted { #expect(data.range(of: bytes) == nil, "\(what) that was deleted is in the file") }
            // Nor is there a sign of any of it, or of whose library it was.
            let entries = try entries(of: data)
            let manifest = try jsonObject(entries[0].data)
            #expect(Set(manifest.keys) == ["document", "formatVersion", "kind", "name"])
            #expect(manifest["formatVersion"] as? Int == SpaceStore.schema)
            let own = NotebookID(raw: UUID(uuidString: manifest["document"] as! String)!)
            #expect(own != sent.id)
            let read = try SpaceStore()
            for entry in entries where entry.name.hasPrefix("packs/") { try await read.ingest([entry.data]) }
            let nodes = try await read.everything(under: own)
            #expect(nodes.count > 5 && nodes.allSatisfy(\.alive))
            #expect(nodes.allSatisfy { $0.fields["trashed"] == nil })
            #expect(try await read.writers(of: own) == 1)
            #expect(try await read.version(of: own.raw)[space.writer] == nil)
        }
    }

    @Test("A page that does not read, or a recording that does not, keeps the notebook from going out")
    func unreadable() async throws {
        let sent = try await notebook()
        let audio = try #require(try await space.recordings(of: sent.id).recordings.first).audio
        let held = space.assetURL(audio, of: sent.id)
        try FileManager.default.moveItem(at: held, to: scratch.root.appendingPathComponent("audio"))
        await #expect(throws: DocumentCopyFault.recording) { try await file(of: sent) }
        try FileManager.default.moveItem(at: scratch.root.appendingPathComponent("audio"), to: held)
        _ = try await file(of: sent)
        try await space.breakPage(try await space.load(sent.id).index.pageIDs[2], of: sent.id)
        await #expect(throws: DocumentCopyFault.page(3)) { try await file(of: sent) }
    }

    // MARK: Refusals

    private func entries(of data: Data) throws -> [(name: String, data: Data)] {
        let zip = try ZipReader(data)
        return try zip.entries.map { ($0.name, try #require(zip.packed($0))) }
    }

    /// Everything the library has on disk and in its listing.
    private func state(of library: Library, at root: URL) async throws -> (files: [String], items: [LibraryItem], patches: [UUID: UInt64]) {
        let files = try FileManager.default.subpathsOfDirectory(atPath: root.path).sorted()
        return (files, try await library.store.listTree(under: ""), try await library.store.space.version(of: await library.store.space.root))
    }

    /// `data` refused as `fault`, with nothing in the library or on disk that
    /// was not there.
    private func refuses(_ data: Data, _ fault: SpudFault, _ what: Comment) async throws {
        let before = try await state(of: library, at: scratch.root)
        await #expect(throws: LibraryError.spud(fault), what) { try await library.importSpud(data, named: "", in: "") { _, _ in } }
        let after = try await state(of: library, at: scratch.root)
        #expect(before.files == after.files && before.items == after.items && before.patches == after.patches, what)
    }

    @Test("A file that is not as it was written is refused whole, by the part that is wrong, and leaves nothing")
    func damaged() async throws {
        let sent = try await notebook()
        let good = try await file(of: sent)
        let parts = try entries(of: good)
        let pack = SpudFile.packName(1)
        let photo = try #require(parts.first { $0.name.hasSuffix(".heic") }).name
        func with(_ change: (inout [(name: String, data: Data)]) -> Void) -> Data {
            var changed = parts
            change(&changed)
            return ZipArchive.stored(changed)!
        }
        func set(_ name: String, _ change: (inout Data) -> Void) -> Data {
            with { parts in
                let at = parts.firstIndex { $0.name == name }!
                var data = Data(parts[at].data)
                change(&data)
                parts[at].data = data
            }
        }
        func manifest(_ key: String, _ value: Any) throws -> Data {
            var object = try jsonObject(parts[0].data)
            object[key] = value
            let bytes = try jsonData(object)
            return set(SpudFile.manifestName) { $0 = bytes }
        }

        try await refuses(Data("%PDF".utf8), .notSpud, "a PDF")
        try await refuses(Data(), .notSpud, "nothing")
        try await refuses(good.prefix(good.count / 2), .notSpud, "half a file")
        try await refuses(with { $0.removeFirst() }, .notSpud, "no manifest")
        try await refuses(GoodNotesFixture.zip(parts), .damaged(SpudFile.manifestName), "packed")

        // Newer, whatever else is in it.
        var newer = try manifest("formatVersion", SpaceStore.schema + 1)
        try await refuses(newer, .newer, "a newer version")
        newer = ZipArchive.stored([try entries(of: newer)[0], ("something/new", Data("?".utf8))])!
        try await refuses(newer, .newer, "a newer version with parts of its own")
        try await refuses(forged(try entries(of: newer)[0].data, [("something/packed", 1 << 30)]), .newer, "a newer version that packs its parts")
        #expect(SpudFault.newer.description.contains("newer TuberNotes"))
        try await refuses(try manifest("formatVersion", 4), .damaged(SpudFile.manifestName), "a version no file has")
        try await refuses(try manifest("formatVersion", "5"), .damaged(SpudFile.manifestName), "a version that is no number")
        try await refuses(try manifest("extra", 1), .damaged(SpudFile.manifestName), "a key of nobody's")
        try await refuses(try manifest("kind", "whiteboard"), .damaged(SpudFile.manifestName), "the other kind")
        try await refuses(try manifest("document", UUID().uuidString), .damaged(SpudFile.manifestName), "another document's packs")

        // The pack: its hash, its signature, one short, one of another's.
        try await refuses(set(pack) { $0[$0.count / 2] ^= 1 }, .damaged(pack), "a pack with a byte changed")
        try await refuses(set(pack) { $0[$0.count - 1] ^= 1 }, .damaged(pack), "a pack signed by nobody")
        try await refuses(with { $0.removeAll { $0.name == pack } }, .damaged(SpudFile.manifestName), "no pack")
        try await refuses(with { $0[$0.firstIndex { $0.name == pack }!].name = "packs/2.tnpk" }, .damaged("packs/2.tnpk"), "a pack left out")

        // An asset: gone, under another name, more than there should be, or
        // not the bytes it was.
        try await refuses(with { $0.removeAll { $0.name == photo } }, .damaged("page 1"), "a photo left out")
        let renamed = "assets/\(UUID().uuidString).heic"
        try await refuses(with { $0[$0.firstIndex { $0.name == photo }!].name = renamed }, .damaged("page 1"), "a photo under another name")
        try await refuses(with { $0.append((renamed, Data([1]))) }, .damaged("assets"), "a photo nothing names")
        try await refuses(with { $0.append($0.last!) }, .damaged(parts.last!.name), "one name twice")
        let audio = try #require(parts.first { $0.name.hasSuffix(".m4a") }).name
        try await refuses(with { $0.removeAll { $0.name == audio } }, .damaged("recording"), "a recording's audio left out")
        var flipped = good
        flipped[try #require(good.range(of: bytes(1, count: 700))).lowerBound + 9] ^= 1
        try await refuses(flipped, .damaged(photo), "a photo with a byte changed")

        // Names that go somewhere.
        let bare = String(photo.dropFirst("assets/".count))
        for name in ["assets/../\(bare)", "assets/../../Library.tnspace", "/assets/\(bare)", "assets/\(bare)/..", "assets/\(bare.lowercased())", "assets/sub/\(bare)"] {
            try await refuses(with { $0[$0.firstIndex { $0.name == photo }!].name = name }, .damaged(name), "\(name)")
        }
        // Good is good still.
        _ = try await open(good, in: library)
    }

    /// `manifest` and `room` empty bytes, under a directory that says besides
    /// that there are `entries`, all of them where the manifest is.
    private func forged(_ manifest: Data, room: Int = 0, _ entries: [(name: String, size: Int)]) -> Data {
        let body = ZipArchive.stored([(SpudFile.manifestName, manifest)])! + Data(count: room)
        func little<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        var directory = Data()
        for entry in [(name: SpudFile.manifestName, size: manifest.count)] + entries {
            directory += little(UInt32(0x0201_4B50)) + Data(count: 12) + little(ZipArchive.checksum(manifest)) + little(UInt32(entry.size)) + little(UInt32(entry.size))
            directory += little(UInt16(entry.name.utf8.count)) + Data(count: 12) + little(UInt32(0)) + Data(entry.name.utf8)
        }
        return body + directory + little(UInt32(0x0605_4B50)) + Data(count: 4) + little(UInt16(entries.count + 1)) + little(UInt16(entries.count + 1))
            + little(UInt32(directory.count)) + little(UInt32(body.count)) + little(UInt16(0))
    }

    @Test("A file cannot say it holds more than it is, and an asset over the limit is refused by its size")
    func sizes() async throws {
        let sent = try await notebook()
        let manifest = try entries(of: try await file(of: sent))[0].data
        // The one part named over and over, which would fill a disk.
        try await refuses(forged(manifest, (0..<50).map { ("assets/\($0)", manifest.count) }), .damaged("directory"), "one part fifty times")
        try await refuses(forged(manifest, [("assets/1", 1 << 30)]), .damaged("directory"), "a part bigger than the file")
        // Its bytes are never read, so they are nothing but room.
        let name = "assets/\(UUID().uuidString).heic", limit = AssetBounds.maxBytes
        try await refuses(forged(manifest, room: limit + 1, [(name, limit + 1)]), .tooBig(name), "an asset over the limit")
        try await refuses(forged(Data(count: 65 * 1024), []), .damaged(SpudFile.manifestName), "a manifest of any length")
    }

    @Test("A document whose ink or dates are no document's is refused, though every pack in it is good")
    func impossible() async throws {
        let sent = try await notebook()
        try await space.commitForTest(sent.id) { sets in
            sets.set(sent.id.raw, SpaceStore.Field.created, SpaceStore.encode(Date(timeIntervalSinceReferenceDate: .infinity)))
        }
        try await refuses(try await file(of: sent), .damaged("index"), "made at no time")
    }

    @Test("An opening that fails partway, or is stopped, leaves nothing in the library or on disk")
    func leavesNothing() async throws {
        let sent = try await notebook()
        let data = try await file(of: sent)
        for failing in 1...sent.assets.count {
            let scratch = try Scratch("spud-fails")
            let other = Library(store: try LibraryStore(base: scratch.root, fileSystem: FaultingFileSystem(faults: [.failStage(nth: failing)])))
            await #expect(throws: LibraryError.self) { try await other.importSpud(data, named: "", in: "") { _, _ in } }
            try await expectNothing(in: other, at: scratch.root)
        }
        let (scratch, other) = try anotherLibrary()
        await #expect(throws: LibraryError.notAFolder("Nowhere")) { try await other.importSpud(data, named: "", in: "Nowhere") { _, _ in } }
        try await expectNothing(in: other, at: scratch.root)

        var opening: Task<LibraryItem?, any Error>?
        opening = Task { @MainActor in
            try await other.importSpud(data, named: "", in: "") { made, count in
                if made == count - 2 { opening?.cancel() }
            }
        }
        #expect(try await opening?.value == nil)
        try await expectNothing(in: other, at: scratch.root)
        _ = try await open(data, in: other)
    }

    private func expectNothing(in library: Library, at root: URL) async throws {
        #expect(try await library.store.listTree(under: "").isEmpty)
        let assets = library.store.space.assetsRoot
        #expect(try FileManager.default.contentsOfDirectory(atPath: assets.path).isEmpty)
        #expect(try await library.store.space.documentCount() == 0)
    }

    @Test("A duplicate is a copy by the same hand, a damaged page in it copied as it is held")
    func duplicates() async throws {
        for sent in [try await notebook(), try await whiteboard()] {
            let before = try await contents(of: sent.id, in: space)
            let copy = try await library.duplicateNotebook(at: sent.item.relativePath)
            let after = try await contents(of: copy.notebookID!, in: space)
            #expect(before.0 == after.0 && before.ids.isDisjoint(with: after.ids))
            #expect(copy.name == "\(sent.item.name) copy")
        }
        let sent = try await notebook(named: "Broken")
        try await space.breakPage(try await space.load(sent.id).index.pageIDs[2], of: sent.id)
        let copy = try await library.duplicateNotebook(at: sent.item.relativePath).notebookID!
        let pages = try await space.load(copy).index.pageIDs
        #expect(try await space.loadPage(pages[0], of: copy).faults.isEmpty)
        #expect(try await !space.loadPage(pages[2], of: copy).faults.isEmpty)
    }
}

extension SpaceStore {
    func everything(under document: NotebookID) throws -> [SpaceNode] { try space.tree(document.raw, includingDead: true) }
    func writers(of document: NotebookID) throws -> Int { try space.version(scope: document.raw).count }
    /// How many documents have an asset directory or a patch: every scope the
    /// app could have left behind is one that was entered or dropped.
    func documentCount() throws -> Int {
        try fileSystem.list(assetsRoot).count + space.tree(space.root).dropFirst().count
    }
}
