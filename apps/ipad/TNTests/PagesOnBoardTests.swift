import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

private typealias Item = TNLibrary.LibraryItem

/// A notebook made into a whiteboard, and its pages once they are on one.
@Suite("Whiteboard: from a notebook") @MainActor
struct PagesOnBoardTests {
    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
    }

    private struct OneAsset: AssetReading {
        let data: Data
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { data }
    }

    /// One page to be saved in a notebook.
    private struct Page {
        var id = PageID()
        var geometry = PageGeometry.letter
        var paper = Paper.drawn(.blank)
        var strokes: [InkStroke] = []
        var layers: [Layer] = []
        var tags: [TagID: TagMark] = [:]
    }

    private let scratch: Scratch
    private let library: Library
    private var space: SpaceStore { library.store.space }

    init() throws {
        scratch = try Scratch("pages-on-board")
        library = Library(store: try LibraryStore(base: scratch.root))
    }

    private func notebook(_ name: String = "Notes", assets: [AssetRef: Data] = [:], appearance: PageAppearance? = nil, pages: [Page]) async throws -> Item {
        let item = try await library.store.createNotebook(named: name, in: "")
        let id = try #require(item.notebookID), store = NotebookStore(space: space, notebookID: id)
        for (ref, data) in assets { try await store.writeAsset(data, ref) }
        let records = pages.map { PageRecord(id: $0.id, geometry: $0.geometry, paper: $0.paper) }
        let tags = PageTags(Dictionary(uniqueKeysWithValues: pages.map { ($0.id, $0.tags) }))
        let index = NotebookIndex(notebookID: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), pages: records, bookmarks: [], tags: tags, appearance: appearance)
        let report = try await store.save(SaveBatch(index: index, indexChanged: true, pages: zip(records, pages).map { record, page in
            let ink = Ink(strokes: page.strokes).filed(among: page.layers), hasInk = !page.strokes.isEmpty
            return PageWrite(
                file: PageFile(pageID: record.id, hasInk: hasInk, layers: page.layers.map(\.id)),
                ink: hasInk ? .archive(InkEngine.encode(ink.own)) : .unchanged, layerFiles: page.layers, held: ink.held.mapValues(InkEngine.encode),
                tasks: Ink(strokes: page.strokes).tasks(among: page.layers)
            )
        }))
        try #require(report.refusals.isEmpty, "\(report.refusals)")
        return item
    }

    private func whiteboard(from item: Item, as layout: PagesLayout = .row) async throws -> (Item, WhiteboardIndex) {
        let source = try #require(item.notebookID)
        let done = try await library.makeWhiteboard(from: source, laidOut: layout, named: "\(item.name) whiteboard", in: "") { _, _ in }
        let made = try #require(done)
        return (made, try await space.loadWhiteboard(try #require(made.notebookID)))
    }

    private func read(_ board: BoardID, of whiteboard: Item) async throws -> (layers: [Layer], ink: Ink) {
        let store = WhiteboardPackage(space: space, whiteboardID: try #require(whiteboard.notebookID))
        guard case .ready(let content) = await Notebook.decode(try await store.loadPage(board.page)) else {
            Issue.record("the board does not read")
            return ([], Ink())
        }
        return (content.layers, content.ink)
    }

    private static func line(_ x: Double, _ y: Double, at time: Int64) -> InkStroke {
        TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: x + 100, y: y + 6)).renewed(at: time)
    }

    private static func sheet(_ x: Double, _ y: Double, _ paper: PageTemplate = .lined, raised: Int64? = nil) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 612, height: 792)),
            payload: .leaf(PageLeaf(width: 612, height: 792, paper: paper)), raised: raised
        )
    }

    private static func sticky(_ x: Double, _ y: Double, raised: Int64) -> Layer {
        Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 168, height: 156)), payload: .sticky(.new(StickyNote.colors[1])), raised: raised)
    }

    // MARK: Where the pages go

    @Test("Every page has a place of its own on a board, in order, however many there are and whatever sizes they come in", arguments: PagesLayout.allCases)
    func everyPageHasAPlace(layout: PagesLayout) throws {
        var random = SystemRandomNumberGenerator()
        let least = PageBounds.minEdge, most = PageBounds.maxEdge
        for count in [1, 2, 3, 5, 49, 50, 51, 300] {
            for mixed in [false, true] {
                let sizes = (0..<count).map { _ in
                    mixed ? CGSize(width: .random(in: least...most, using: &random), height: .random(in: least...most, using: &random)) : CGSize(width: 612, height: 792)
                }
                let boards = PagesOnBoard.boards(for: sizes, as: layout)
                #expect(boards.map(\.pages).flatMap(Array.init) == Array(0..<count))
                if !mixed { #expect(boards.count == (count + 49) / 50) }
                for board in boards {
                    #expect(board.pages.count == board.corners.count && (1...PagesOnBoard.mostPages).contains(board.pages.count))
                    let places = zip(board.pages, board.corners).map { CGRect(origin: $1, size: sizes[$0]) }
                    #expect(places.allSatisfy { BoardExtent.contains($0.origin) && BoardExtent.contains(CGPoint(x: $0.maxX, y: $0.maxY)) }, "past the edge")
                    for (n, place) in places.enumerated() {
                        #expect(!places[(n + 1)...].contains { $0.insetBy(dx: -90, dy: -90).intersects(place) }, "too near another")
                    }
                    switch layout {
                    case .row: #expect(Set(places.map(\.minY)).count == 1 && places.map(\.minX) == places.map(\.minX).sorted())
                    case .column: #expect(Set(places.map(\.minX)).count == 1 && places.map(\.minY) == places.map(\.minY).sorted())
                    case .grid where !mixed && places.count > 2:
                        let whole = places.reduce(CGRect.null) { $0.union($1) }
                        #expect((0.5...2.6).contains(whole.width / whole.height), "\(count): \(whole.size)")
                    case .grid: break
                    }
                    // It opens on a page, not on the space beside one.
                    let seen = CGSize(width: 700 / board.camera.zoom, height: 700 / board.camera.zoom)
                    let view = CGRect(x: board.camera.centre.x - seen.width / 2, y: board.camera.centre.y - seen.height / 2, width: seen.width, height: seen.height)
                    #expect(view.intersects(places[0]))
                }
            }
        }
        #expect(PagesOnBoard.boards(for: [], as: layout).isEmpty)
    }

    // MARK: Making one

    @Test("Everything on a page is on the board where it was, still what it was, under a new identity: ink, words, a photo, tape, a sticky note and a table with their ink, a shape and its arrow, and a link that goes to its page still")
    func everythingComes() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic), printed = AssetRef(id: AssetID(), format: .pdf), second = PageID()
        let shape = Fixture.shapeLayer(), arrow = Fixture.arrowLayer(on: shape).withRaised(3_000)
        let note = Self.sticky(300, 300, raised: 5_000), table = TableTests.table(200, 500, raised: 7_000)
        let words = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 60, y: 60, width: 300, height: 40), runs: [TextRun(string: "Krebs cycle", style: .body)], alignment: .leading
        )))
        let image = Fixture.imageLayer(asset: photo).withLock(true)
        let layers: [Layer] = [words, image, shape, Fixture.tapeLayer(), Fixture.linkLayer(to: second), Fixture.noteLayer(), arrow, note, table].stacked
        let on = Self.line(310, 340, at: 6_000).held(by: note)!, inACell = try TableTests.line(in: table, 1, 2, at: 8_000)
        let pages = [
            Page(paper: .drawn(.lined), strokes: [Self.line(50, 200, at: 1_000), Self.line(50, 300, at: 4_000), on, inACell], layers: layers),
            Page(id: second, geometry: PageGeometry.letter.rotated(by: .clockwise), paper: .pdf(printed, sourcePageIndex: 1), strokes: [Self.line(400, 90, at: 2_000)]),
            Page(geometry: PageGeometry(width: 500, height: 400), paper: .image(photo)),
        ]
        let item = try await notebook(assets: [photo: Fixture.imageData(width: 300, height: 200), printed: Fixture.pdfData(pages: 2)], appearance: .dark, pages: pages)
        let source = try #require(item.notebookID), before = try await space.patches(of: source)
        let (made, index) = try await whiteboard(from: item)
        #expect(made.document == .whiteboard && made.name == "Notes whiteboard")
        #expect(try await space.patches(of: source) == before, "the notebook was written to")
        #expect(index.boards.count == 1 && index.boards[0].ground == .dotted && index.boards[0].name == nil && index.appearance == .dark)
        let corners = PagesOnBoard.boards(for: pages.map { CGSize(width: $0.geometry.width, height: $0.geometry.height) }, as: .row)[0].corners
        let (there, ink) = try await read(index.boards[0].id, of: made)

        let leaves = there.compactMap { layer in layer.leaf.map { (layer, $0) } }
        #expect(leaves.count == 3)
        #expect(leaves.map(\.1.paper.pattern) == [.lined, .blank, .blank])
        #expect(leaves[1].1.paper.artwork == TemplateArtwork(asset: printed, sourcePageIndex: 1, keepsColors: true))
        #expect(leaves[1].1.width == 612 && leaves[1].1.height == 792, "a page's paper is upright, and the sheet is turned")
        #expect(leaves[2].1.paper.artwork == TemplateArtwork(asset: photo, keepsColors: true))
        for (n, leaf) in leaves.enumerated() {
            let box = Golden.box(leaf.0.transform), size = pages[n].geometry
            #expect(abs(box.x - corners[n].x) < 0.01 && abs(box.y - corners[n].y) < 0.01 && abs(box.width - size.width) < 0.01 && abs(box.height - size.height) < 0.01)
        }
        // Each asset once, and read back by the whiteboard's own store.
        let store = WhiteboardPackage(space: space, whiteboardID: index.id)
        for ref in [photo, printed] { #expect(try await !store.readAsset(ref).isEmpty) }

        // The first page's things, less the assistant's note.
        #expect(there.count == 3 + layers.count - 1)
        #expect(Set(there.map(\.id)).isDisjoint(with: layers.map(\.id)) && !there.contains(where: \.isNote) && !there.contains(where: \.locked))
        func only(_ kind: LayerKind) throws -> Layer { try #require(there.filter { $0.payload.kind == kind }.first) }
        let typed = try only(.text), sticky = try only(.sticky), box = try only(.shape), line = try #require(only(.arrow).arrow)
        guard case .text(let text) = typed.payload, case .link(let link) = try only(.link).payload else { Issue.record("no words"); return }
        #expect(text.string == "Krebs cycle" && abs(text.rect.x - 60 - corners[0].x) < 0.01 && abs(text.rect.y - 60 - corners[0].y) < 0.01)
        #expect(line.from.hold?.layer == box.id, "the arrow is on the shape's copy")
        #expect(link.target == .externalPage(notebook: source, page: second))
        // The ink, where it was and in the order it was, the note's on the note.
        #expect(ink.strokes.count == 5)
        let grid = try only(.table), places = try #require(TablePlaces(grid)), written = try #require(ink.strokes.first { $0.hold?.layer == grid.id })
        #expect(written.hold?.cell == places.table.cell(1, 2) && abs(written.bounds.minX - inACell.bounds.minX - corners[0].x) < 0.1)
        let held = try #require(ink.strokes.first { $0.hold?.layer == sticky.id })
        #expect(held.hold?.layer == sticky.id && abs(held.bounds.minX - on.bounds.minX - corners[0].x) < 0.1 && abs(held.bounds.minY - on.bounds.minY - corners[0].y) < 0.1)
        for (stroke, corner) in [(pages[0].strokes[0], corners[0]), (pages[0].strokes[1], corners[0]), (pages[1].strokes[0], corners[1])] {
            #expect(ink.strokes.contains { abs($0.bounds.minX - stroke.bounds.minX - corner.x) < 0.1 && abs($0.bounds.minY - stroke.bounds.minY - corner.y) < 0.1 })
        }
        #expect(Set(ink.strokes.map(\.id)).isDisjoint(with: pages.flatMap(\.strokes).map(\.id)))
        // The arrow still lies between the two lines it lay between.
        let raised = try #require(only(.arrow).raised), own = ink.strokes.filter { $0.hold == nil && $0.bounds.minX < corners[0].x + 300 }.sorted { $0.order < $1.order }
        #expect(own.count == 2 && own[0].order < raised && own[1].order >= raised && (sticky.raised ?? 0) > own[1].order)
    }

    @Test("A board has the tags of all the pages on it")
    func tags() async throws {
        func marks(_ names: [String]) -> [TagID: TagMark] { Dictionary(uniqueKeysWithValues: names.map { (TagID(of: $0), TagMark(name: $0, color: .blue)) }) }
        let pages = [["exam"], ["exam", "lab"], []].map { Page(strokes: [Self.line(100, 100, at: 1_000)], tags: marks($0)) }
        let (_, index) = try await whiteboard(from: try await notebook(pages: pages))
        let board = try #require(index.boards.first).id
        #expect(index.boards.count == 1 && index.tags[board.page] == marks(["exam", "lab"]))
    }

    @Test("A page's tasks stay the notebook's and are listed once: on the board their words are writing, with no circle, and so on a folded note")
    func tasks() async throws {
        func page(_ number: Int64, due: TaskDay? = nil, done: Bool = false, layers: [Layer] = []) throws -> Page {
            var ink = Ink(strokes: (0..<3).map { Self.line(100, 100 + 60 * Double($0), at: 1_000 * number + Int64($0)) })
            ink = try #require(ink.makingTasks([[ink.strokes[1].id]], on: .letter, [])).ink
            let task = try #require(ink.tasks.first?.id)
            ink = ink.giving(due, to: [task])
            if done { ink = ink.ticking(task, true) }
            return Page(strokes: ink.strokes, layers: layers)
        }
        let list = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 60, y: 400, width: 300, height: 60), runs: [TextRun(string: "pack\nbook", style: .body)], alignment: .leading, paragraphs: [.todo, .done]
        )))
        let note = Self.sticky(300, 300, raised: 5_000), on = Self.line(310, 340, at: 6_000).held(by: note)!
        let tucked = try #require(Ink(strokes: [on]).makingTasks([[on.id]], on: .letter, [note])).ink
        let folded = note.with(try #require(note.sticky).with(isFolded: true, tucked: Ink(strokes: tucked.strokes.map(\.filed))))
        let pages = [try page(1, due: TaskDay("2026-12-24"), layers: [list]), try page(2, done: true, layers: [folded]), try page(3)]
        let item = try await notebook(pages: pages), source = try #require(item.notebookID)
        #expect(try await space.listedTasks(of: source).values.map(\.count).sorted() == [1, 2, 3])
        let (made, index) = try await whiteboard(from: item)
        let board = try #require(index.boards.first).id, (layers, ink) = try await read(board, of: made)
        #expect(ink.strokes.count == 9 && ink.tasks(among: layers).isEmpty && !ink.strokes.contains(where: TaskLook.isMark))
        #expect(layers.compactMap(\.sticky).map(\.tucked.strokes.count) == [1])
        #expect(layers.contains { $0.typedText?.checklist.count == 2 }, "a typed checklist keeps its look")
        #expect(try await space.listedTasks(of: index.id).isEmpty)
        #expect(ListedTask.all(in: ink, layers, on: board.page, isBoard: true).isEmpty)
    }

    @Test("Fifty pages with something in front of the ink on each part the board's ink no more than one of them does")
    func thePartsAreShared() async throws {
        let pages = (0..<50).map { n -> Page in
            let start = Int64(n) * 100_000
            let front = [Fixture.tapeLayer().withRaised(start + 10), Fixture.tapeLayer().withRaised(start + 20)]
            return Page(strokes: [1, 11, 12, 21].map { Self.line(40, Double($0) * 10 + 40, at: start + Int64($0)) }, layers: front)
        }
        let (made, index) = try await whiteboard(from: try await notebook(pages: pages), as: .grid)
        let (layers, ink) = try await read(index.boards[0].id, of: made)
        #expect(Set(layers.compactMap(\.raised)).count == 2 && layers.count == 150 && ink.strokes.count == 200)
        // On every page the four lines are still under and over what they were.
        for leaf in layers.enumerated().filter({ $0.element.leaf != nil }) {
            let on = layers.contents(ofLeafAt: leaf.offset, ink)
            let times = layers.filter { on.layers.contains($0.id) }.compactMap(\.raised).sorted()
            let orders = ink.strokes.filter { on.strokes.contains($0.id) }.sorted { $0.bounds.minY < $1.bounds.minY }.map(\.order)
            try #require(times.count == 2 && orders.count == 4)
            #expect(orders[0] < times[0] && orders[1] >= times[0] && orders[2] < times[1] && orders[3] >= times[1])
        }
    }

    @Test("Three hundred pages go on six boards, named by their pages, and each opens where its pages are")
    func aLongNotebook() async throws {
        let item = try await notebook(pages: (0..<300).map { n -> Page in Page(strokes: [Self.line(40, 60, at: Int64(1_000 + n))]) })
        let source = try #require(item.notebookID)
        let counted = try #require(await library.pagesToLayOut(of: source))
        #expect(counted.sizes.count == 300 && counted.recordings == 0)
        var told: [Int] = []
        let clock = ContinuousClock.now
        let done = try await library.makeWhiteboard(from: source, laidOut: .grid, named: "Board", in: "") { done, _ in told.append(done) }
        let made = try #require(done)
        #expect(ContinuousClock.now - clock < .seconds(20))
        #expect(told == Array(0..<300))
        let index = try await space.loadWhiteboard(try #require(made.notebookID))
        #expect(index.boards.map(\.name) == ["Pages 1\u{2013}50", "Pages 51\u{2013}100", "Pages 101\u{2013}150", "Pages 151\u{2013}200", "Pages 201\u{2013}250", "Pages 251\u{2013}300"])
        let view = try #require(await space.readWhiteboardView(of: index.id))
        #expect(view.board == index.boards[0].id && Set(view.cameras.keys) == Set(index.boards.map(\.id)))
        let last = try await read(index.boards[5].id, of: made)
        #expect(last.layers.count == 50 && last.ink.strokes.count == 50)
    }

    @Test("Stopped at any page it leaves nothing behind, and one of a page that doesn't read says so and leaves nothing")
    func stopping() async throws {
        let item = try await notebook(pages: (0..<60).map { n -> Page in Page(strokes: [Self.line(40, 60, at: Int64(1_000 + n))]) })
        let id = try #require(item.notebookID), documents = try await space.documentCount()
        for page in [0, 1, 49, 50, 59] {
            let making = Task { @MainActor in
                try await library.makeWhiteboard(from: id, laidOut: .row, named: "Board", in: "") { done, _ in
                    if done == page { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            #expect(try await making.value == nil)
            try await expectOnlyNotes(documents)
        }
        try await space.breakPage(try await space.load(id).index.pageIDs[55], of: id)
        await #expect(throws: LibraryError.self) { try await library.makeWhiteboard(from: id, laidOut: .row, named: "Board", in: "") { _, _ in } }
        try await expectOnlyNotes(documents)
        await #expect(throws: LibraryError.self) { try await library.makeWhiteboard(from: NotebookID(), laidOut: .row, named: "Board", in: "") { _, _ in } }
    }

    private func expectOnlyNotes(_ documents: Int) async throws {
        #expect(try await space.documentCount() == documents)
        #expect(try await library.store.list(folder: "").map(\.name) == ["Notes"])
    }

    // MARK: A page on a board

    @Test("What is on a page goes with it: its ink, its words and its photo, but not what is locked, under it, beside it or on a page lying over it")
    func whatIsOnAPage() throws {
        let under = Self.line(100, 100, at: 10)
        let page = Self.sheet(0, 0, raised: 100), other = Self.sheet(300, 0, raised: 200), note = Self.sticky(40, 40, raised: 150)
        let locked = Fixture.tapeLayer().withRaised(160).withLock(true), words = textLayer("on it").withRaised(170)
        let on = Self.line(100, 300, at: 120), held = Self.line(60, 80, at: 180).held(by: note)!, overBoth = Self.line(400, 300, at: 210), betweenThem = Self.line(400, 400, at: 130)
        let beside = Self.line(2_000, 0, at: 140)
        let layers = [page, other, note, locked, words].stacked, ink = Ink(strokes: [under, on, betweenThem, beside, held, overBoth]).inOrder
        func contents(_ layer: Layer) -> (strokes: Set<StrokeID>, layers: Set<LayerID>) {
            let found = layers.contents(ofLeafAt: layers.firstIndex { $0.id == layer.id }!, ink)
            return (found.strokes, Set(found.layers))
        }
        #expect(contents(page).strokes == [on.id, betweenThem.id], "what the other page covers is on this one still")
        #expect(contents(page).layers == [note.id, words.id])
        #expect(contents(other).strokes == [overBoth.id] && contents(other).layers.isEmpty)
    }

    @Test("A page moved over writing covers it, with what is on it still on it; one moved over nothing keeps its place; and undo puts both back")
    func aPageCovers() async throws {
        let open = try await OpenBoard.new("board-page-over")
        try await open.load([open.board])
        let notebook = open.notebook, page = Self.sheet(0, 0), on = Self.line(100, 100, at: 1_000), beside = Self.line(2_000, 100, at: 2_000)
        try notebook.insertLayer(page, on: open.board)
        notebook.inkChanged(on: open.board, Ink(strokes: [on, beside]))
        func content() -> PageContent { notebook.state(of: open.board)!.content! }
        let picked = CanvasSelection.region([on.id], [page.id])
        guard case .accepted(let near) = notebook.editSelection(on: open.board, picked, edit: .transform(.translation(x: 0, y: 900))) else { Issue.record("refused"); return }
        #expect(near.strokeIDs == [on.id] && content().layers[0].raised == nil)
        guard case .accepted(let over) = notebook.editSelection(on: open.board, near, edit: .transform(.translation(x: 1_900, y: -900))) else { Issue.record("refused"); return }
        let after = content()
        let raised = try #require(after.layers[0].raised)
        let moved = try #require(after.ink.strokes.first { over.strokeIDs.contains($0.id) })
        #expect(moved.order >= raised && after.ink.strokes.first { $0.id == beside.id }!.order < raised)
        #expect(over.layerIDs == [page.id] && abs(moved.bounds.minX - on.bounds.minX - 1_900) < 0.1)
        // From there it is over that writing already, and a nudge is a nudge.
        guard case .accepted(let nudged) = notebook.editSelection(on: open.board, over, edit: .transform(.translation(x: 5, y: 5))) else { Issue.record("refused"); return }
        #expect(nudged == over && content().layers[0].raised == raised)
        for _ in 0..<3 { #expect(notebook.undo() == open.board) }
        #expect(content().layers == [page] && content().ink.strokes.map(\.id) == [on.id, beside.id])
        #expect(notebook.redo() == open.board && notebook.redo() == open.board)
        await notebook.flush()
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.state(of: open.board)?.content?.layers == content().layers)
        #expect(again.state(of: open.board)?.content?.ink == content().ink)
    }

    @Test("A page is duplicated, sized, turned, locked, copied to another notebook with its paper, and deleted, with what is on it")
    func aPageIsAnItem() async throws {
        let open = try await OpenBoard.new("board-page-item")
        try await open.load([open.board])
        let notebook = open.notebook, printed = AssetRef(id: AssetID(), format: .heic), photo = try Fixture.imageData(width: 60, height: 80)
        let page = Self.sheet(0, 0, PageTemplate.blank.with(artwork: TemplateArtwork(asset: printed, keepsColors: true))), on = Self.line(100, 100, at: 1_000)
        try await notebook.addLayer(page, assetData: photo, on: open.board)
        notebook.inkChanged(on: open.board, Ink(strokes: [on]))
        let picked = CanvasSelection.region([on.id], [page.id])
        guard case .accepted(let twin) = notebook.editSelection(on: open.board, picked, edit: .duplicate(.translation(x: 100, y: 100))) else { Issue.record("refused"); return }
        var content = try #require(notebook.state(of: open.board)?.content)
        #expect(content.layers.count == 2 && content.ink.strokes.count == 2 && twin.layerIDs.count == 1 && twin.strokeIDs.count == 1)
        // The copy lies over the first, and so over its writing.
        let copy = try #require(content.layers.first { twin.layerIDs.contains($0.id) }), line = try #require(content.ink.strokes.first { twin.strokeIDs.contains($0.id) })
        #expect(try #require(copy.raised) > content.ink.strokes.first { $0.id == on.id }!.order && line.order >= copy.raised!)
        let turned = PageSpaceTransform(CGAffineTransform(translationX: 400, y: 400).rotated(by: 0.4).scaledBy(x: 0.5, y: 0.5).translatedBy(x: -400, y: -400))
        guard case .accepted(let sized) = notebook.editSelection(on: open.board, twin, edit: .transform(turned)) else { Issue.record("refused"); return }
        content = try #require(notebook.state(of: open.board)?.content)
        #expect(content.layers.first { sized.layerIDs.contains($0.id) }?.leaf == copy.leaf, "its paper is what it was, drawn smaller")
        #expect(notebook.setLayerLock(page.id, on: open.board, locked: true) == .accepted)
        #expect(notebook.setLayerLock(page.id, on: open.board, locked: false) == .accepted)

        // Pasted in a notebook, it is a sheet of its paper on the page, and
        // brings the photo printed on it.
        let (scratch, other, target) = try await readyPage("page-pasted")
        let pasted = try await other.pasteSelection(
            Ink(strokes: [on]), layers: [page], assets: [printed.fileName: photo], from: notebook.notebookID, on: target, centredOn: PagePoint(x: 306, y: 396)
        ) { true }
        let sheet = try #require(other.state(of: target)?.content?.layers.first { pasted.layerIDs.contains($0.id) }), brought = try #require(sheet.payload.asset)
        #expect(brought != printed && sheet.leaf?.paper.artwork?.keepsColors == true)
        #expect(try await other.store.readAsset(brought) == photo)
        _ = await other.close()
        withExtendedLifetime(scratch) {}

        guard case .accepted = notebook.editSelection(on: open.board, sized, edit: .delete) else { Issue.record("refused"); return }
        #expect(notebook.state(of: open.board)?.content?.layers.map(\.id) == [page.id] && notebook.state(of: open.board)?.content?.ink.strokes.count == 1)
        #expect(await notebook.close() == .clean)
    }

    @Test("Pushed about at random, a board of pages holds everything it had, saves as it is and undoes to where it was")
    func pushedAbout() async throws {
        let pages = (0..<6).map { n -> Page in
            let note = Self.sticky(200, 400, raised: 1_000), start = Int64(n) * 10
            return Page(
                paper: .drawn(.lined), strokes: [Self.line(40, 60, at: 500 + start), Self.line(40, 600, at: 1_100 + start), Self.line(210, 430, at: 1_200 + start).held(by: note)!],
                layers: [Fixture.shapeLayer(), note].stacked
            )
        }
        let (made, index) = try await whiteboard(from: try await notebook(pages: pages), as: .grid)
        guard case .opened(let notebook) = await library.checkout(made.relativePath, schedule: fast) else { Issue.record("did not open"); return }
        let board = index.boards[0].id.page
        notebook.windowChanged(to: [board])
        try await waitUntil { notebook.state(of: board)?.content != nil }
        func content() -> PageContent { notebook.state(of: board)!.content! }
        let start = (content().layers, content().ink)
        var random = SystemRandomNumberGenerator(), edits = 0
        for _ in 0..<120 {
            let now = content(), leaves = now.layers.indices.filter { now.layers[$0].leaf != nil }
            guard let at = leaves.randomElement(using: &random) else { break }
            let on = now.layers.contents(ofLeafAt: at, now.ink), picked = CanvasSelection.region(on.strokes, [now.layers[at].id] + on.layers)
            let by = PageSpaceTransform.translation(x: .random(in: -900...900, using: &random), y: .random(in: -900...900, using: &random))
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<6: _ = notebook.editSelection(on: board, picked, edit: .transform(by))
            case 6: _ = notebook.editSelection(on: board, picked, edit: .bringToFront)
            case 7: _ = notebook.editSelection(on: board, picked, edit: .sendToBack)
            case 8: _ = notebook.undo()
            default: _ = notebook.redo()
            }
            edits += 1
            let after = content()
            #expect(after.layers.count == start.0.count && after.ink.strokes.count == start.1.strokes.count)
            #expect(after.layers == after.layers.stacked && after.ink == after.ink.inOrder)
            let ids = Set(after.layers.map(\.id))
            #expect(after.ink.strokes.allSatisfy { $0.hold.map { ids.contains($0.layer) } ?? true })
        }
        #expect(edits == 120)
        await notebook.flush()
        #expect(!notebook.isDirty)
        let saved = try await read(index.boards[0].id, of: made)
        #expect(saved.layers == content().layers && saved.ink == content().ink)
        while notebook.canUndo { _ = notebook.undo() }
        #expect(content().layers == start.0 && content().ink.strokes.map(\.id) == start.1.strokes.map(\.id))
        #expect(await notebook.close() == .clean)
        library.release(made.relativePath)
    }

    // MARK: How one is drawn

    @Test("A page on a board is white paper with its rules by day and dark by night, a photo it prints is turned over then, and pages of one paper share a picture")
    func drawn() async throws {
        let renderer = Renderer(assets: OneAsset(data: try Fixture.imageData(width: 60, height: 80)))
        let plain = Self.sheet(0, 0), twin = Self.sheet(2_000, 0)
        let printed = Self.sheet(0, 2_000, PageTemplate.blank.with(artwork: TemplateArtwork(asset: AssetRef(id: AssetID(), format: .heic), keepsColors: true)))
        func pictures(_ appearance: PageAppearance) async throws -> [RaisedPicture] {
            try #require(await renderer.boardComposite(layers: [plain, twin, printed], appearance: appearance, notes: 1)).raised
        }
        let day = try await pictures(.light), night = try await pictures(.dark)
        #expect(day.map(\.layer) == [plain.id, twin.id, printed.id] && day[0].image === day[1].image && day[0].image !== day[2].image)
        #expect(abs(day[1].rect.x - day[0].rect.x - 2_000) < 0.01)
        func middle(_ picture: RaisedPicture) -> Int { luminance(of: picture.image, x: picture.image.width / 2, y: picture.image.height / 2 + 3) }
        #expect(middle(day[0]) > 225 && middle(night[0]) < 70)
        #expect(abs(middle(day[2]) + middle(night[2]) - 255) < 70, "\(middle(day[2])) by day, \(middle(night[2])) by night")
        // Clear past the shadow, and round at the corner.
        #expect(pixel(day[0].image, x: 0, y: 0).a < 8)
        // A second asking draws nothing again.
        let again = try await pictures(.light)
        #expect(zip(day, again).allSatisfy { $0.image === $1.image })
    }

    @Test("Fifty pages of a PDF are drawn within the room there is for them, and what is in view is drawn again at the screen's own sharpness")
    func fiftyPictures() async throws {
        let renderer = Renderer(assets: OneAsset(data: try Fixture.pdfData(pages: 50))), printed = AssetRef(id: AssetID(), format: .pdf)
        let corners = PagesOnBoard.boards(for: Array(repeating: CGSize(width: 612, height: 792), count: 50), as: .grid)[0].corners
        let layers = corners.enumerated().map { n, corner in
            Self.sheet(corner.x, corner.y, PageTemplate.blank.with(artwork: TemplateArtwork(asset: printed, sourcePageIndex: n, keepsColors: true)))
        }
        let clock = ContinuousClock.now
        let made = try #require(await renderer.boardComposite(layers: layers, appearance: .light, notes: 1))
        #expect(ContinuousClock.now - clock < .seconds(20))
        print("fifty pages of a PDF drawn in \(ContinuousClock.now - clock)")
        #expect(made.raised.count == 50)
        let pixels = made.raised.reduce(0.0) { $0 + Double($1.image.width * $1.image.height) }
        #expect(pixels < Renderer.leafPixels * 1.35, "\(pixels / 1_048_576) M pixels")
        #expect(Double(made.raised[0].image.width) / made.raised[0].rect.width >= 1)
        let view = CGRect(x: corners[0].x + 100, y: corners[0].y + 100, width: 300, height: 200)
        let detail = try #require(await renderer.boardDetail(layers: layers, over: view, at: 4, appearance: .light))
        #expect(detail.raised.count == 1 && detail.raised[0].image.width == 1_200)
    }

    @Test("Seventy slides put on a board as photos are drawn within the room there is for them, and what is in view is drawn again as sharp as the photo")
    func seventyPhotos() async throws {
        let renderer = Renderer(assets: OneAsset(data: try Fixture.imageData(width: 2_000, height: 1_125)))
        let slide = ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: PixelSize(width: 2_000, height: 1_125))
        let layers = (0..<70).map { n in
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 0, y: Double(n) * 600, width: 1_000, height: 562.5)), payload: .image(slide))
        }
        let made = try #require(await renderer.boardComposite(layers: layers, appearance: .light, notes: 1))
        #expect(made.raised.count == 70 && made.raised.allSatisfy(\.isThinned))
        let pixels = made.raised.reduce(0.0) { $0 + Double($1.image.width * $1.image.height) }
        #expect(pixels < Renderer.layerPixels * 1.05, "\(pixels / 1_048_576) M pixels")
        #expect(pixels > Renderer.layerPixels * 0.45, "\(pixels / 1_048_576) M pixels")
        let view = CGRect(x: 100, y: 100, width: 300, height: 200)
        let detail = try #require(await renderer.boardDetail(layers: layers, over: view, at: 4, appearance: .light))
        #expect(detail.raised.count == 1 && detail.raised[0].image.width == 600, "the photo has two pixels a point")
        // One more is drawn like the others, and draws none of them again.
        let another = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 2_000, y: 0, width: 1_000, height: 562.5)), payload: .image(slide))
        let more = try #require(await renderer.boardComposite(layers: layers + [another], appearance: .light, notes: 1))
        #expect(zip(made.raised, more.raised).allSatisfy { $0.image === $1.image })
        // A few are as sharp as ever.
        let few = try #require(await renderer.boardComposite(layers: Array(layers.prefix(5)), appearance: .light, notes: 1))
        #expect(few.raised.allSatisfy { !$0.isThinned && $0.image.width >= 2_000 })
    }

    @Test("Exported, a board's pages are in the PDF with their paper, and read out again as words where a PDF was under one")
    func exported() async throws {
        let renderer = Renderer(assets: NoAssets())
        let layers = [Self.sheet(0, 0, PageTemplate(.blank, color: .custom(RGBA8(red: 40, green: 90, blue: 200, alpha: 255)))), textLayer("words")]
        let sheet = BoardSheet(ground: nil, layers: layers, ink: Ink(), camera: .home)
        #expect(sheet.part.width >= 612 && sheet.part.height >= 792)
        for style in BoardExportStyle.allCases {
            let data = try #require(await renderer.boardPDF(count: 1, style: style) { _ in sheet })
            let page = try #require(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1))
            let image = try rasterized(page, scale: 1)
            let middle = pixel(image, x: image.width / 2, y: image.height / 2)
            #expect(middle.b > middle.r + 80, "\(style): \(middle)")
        }
    }

    @Test("A whiteboard of pages goes out in a .spud and comes back in with its pages and what is printed on them")
    func carried() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic)
        let item = try await notebook(assets: [photo: Fixture.imageData(width: 60, height: 80)], pages: [Page(paper: .image(photo), strokes: [Self.line(40, 60, at: 1_000)])])
        let (made, index) = try await whiteboard(from: item)
        let store = WhiteboardPackage(space: space, whiteboardID: index.id), data = try #require(try await store.spud(named: made.name))
        let away = try Scratch("pages-on-board-away"), other = Library(store: try LibraryStore(base: away.root))
        let brought = try #require(try await other.importSpud(data, named: "Back", in: "") { _, _ in })
        let id = try #require(brought.notebookID), there = try await other.store.space.loadWhiteboard(id)
        let page = try await WhiteboardPackage(space: other.store.space, whiteboardID: id).loadPage(there.boards[0].id.page)
        let leaf = try #require(page.layers.first?.leaf)
        #expect(page.faults.isEmpty && page.layers.count == 1)
        #expect(try await !other.store.space.readAsset(try #require(leaf.paper.artwork?.asset), of: id).isEmpty)
        // And a duplicate has its own.
        let twin = try await library.duplicateNotebook(at: made.relativePath), twinID = try #require(twin.notebookID)
        let copied = try await WhiteboardPackage(space: space, whiteboardID: twinID).loadPage(try await space.loadWhiteboard(twinID).boards[0].id.page)
        #expect(try await !space.readAsset(try #require(copied.layers.first?.leaf?.paper.artwork?.asset), of: twinID).isEmpty)
    }
}
