import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("Notebook outline: a PDF's sections on the notebook's own pages")
struct NotebookOutlineTests {
    private let asset = AssetRef(id: AssetID(), format: .pdf)

    private func entry(_ title: String, _ depth: Int, _ page: Int?) -> PDFOutlineEntry { PDFOutlineEntry(title: title, depth: depth, page: page) }

    /// Notebook pages by the PDF page each is, nil for one that is none.
    private func pages(_ places: [Int?], of asset: AssetRef? = nil) -> [OutlinePage] {
        places.map { place in OutlinePage(id: PageID(), place: place.map { PDFPlace(asset: asset ?? self.asset, page: $0) }) }
    }

    /// `title depth number`, a row at a time.
    private func lines(_ outline: NotebookOutline) -> [String] {
        outline.rows.map { "\($0.title) \($0.depth) \($0.number.map(String.init) ?? "-")" }
    }

    private var book: [PDFOutlineEntry] {
        [entry("One", 0, 0), entry("1.1", 1, 0), entry("1.2", 1, 2), entry("Two", 0, 4), entry("2.1", 1, 4), entry("2.2", 1, 5), entry("Three", 0, 7)]
    }

    private func outline(_ pages: [OutlinePage], _ entries: [PDFOutlineEntry]) -> NotebookOutline { NotebookOutline(pages: pages, outlines: [asset: entries]) }

    // MARK: Where a section is

    @Test("Numbers are the notebook's: pages added, moved and turned round move the sections with them")
    func numbersAreTheNotebooks() {
        #expect(lines(outline(pages([0, 1, 2, 3, 4, 5, 6, 7]), book)) == ["One 0 1", "1.1 1 1", "1.2 1 3", "Two 0 5", "2.1 1 5", "2.2 1 6", "Three 0 8"])
        #expect(lines(outline(pages([nil, 0, nil, 1, 2, 3, 4, 5, 6, 7]), book)) == ["One 0 2", "1.1 1 2", "1.2 1 5", "Two 0 7", "2.1 1 7", "2.2 1 8", "Three 0 10"])
        #expect(lines(outline(pages([7, 4, 5, 6, 0, 1, 2, 3]), book)) == ["One 0 5", "1.1 1 5", "1.2 1 7", "Two 0 2", "2.1 1 2", "2.2 1 3", "Three 0 1"])
    }

    @Test("A section whose first page is gone starts at the next of its own, and one with none left is not listed")
    func goneByPages() {
        // Without page 5 of the PDF, "Two" and "2.1" have nothing of 2.1's,
        // which was that page alone, and "Two" begins at 2.2.
        #expect(lines(outline(pages([0, 1, 2, 3, 5, 6, 7]), book)) == ["One 0 1", "1.1 1 1", "1.2 1 3", "Two 0 5", "2.2 1 5", "Three 0 7"])
        #expect(lines(outline(pages([1, 3]), book)) == ["One 0 1", "1.1 1 1", "1.2 1 2"])
        #expect(outline(pages([nil, nil]), book).isEmpty && outline([], book).isEmpty && outline(pages([0]), []).isEmpty)
    }

    @Test("A page there twice is the first of the two")
    func duplicated() {
        #expect(lines(outline(pages([0, 0, 1, 2, 2]), [entry("A", 0, 0), entry("B", 0, 2)])) == ["A 0 1", "B 0 4"])
    }

    @Test("An entry with no title goes by its page, and one with neither gives its place to what is under it")
    func untitled() {
        let read = outline(pages([nil, 0, 1, 2]), [entry("", 0, 0), entry("", 0, nil), entry("Inside", 1, 1), entry("", 0, nil), entry("After", 0, 2)])
        #expect(lines(read) == ["Page 2 0 2", "Inside 0 3", "After 0 4"])
    }

    @Test("An entry the PDF sends nowhere is a line of words, or opens what is under it")
    func nowhere() {
        let read = outline(pages([0, 1]), [entry("Part I", 0, nil), entry("A", 1, 0), entry("Notes", 0, nil), entry("Part II", 0, nil), entry("B", 1, 9)])
        #expect(lines(read) == ["Part I 0 -", "A 1 1", "Notes 0 -"], "Part II had one page, and it is not here")
        #expect(read.rows[0].hasInner && read.rows[0].page == nil && !read.rows[2].hasInner)
    }

    @Test("A section whose own pages are gone stays for one under it that is not")
    func keptForInner() {
        let read = outline(pages([5]), [entry("A", 0, 1), entry("Elsewhere", 1, 5), entry("B", 0, 2), entry("C", 0, 3), entry("D", 0, 6)])
        #expect(lines(read) == ["A 0 -", "Elsewhere 1 1", "C 0 1"])
    }

    @Test("Two PDFs are one after the other as their pages are, each under the pages it has")
    func twoPDFs() {
        let other = AssetRef(id: AssetID(), format: .pdf)
        let all = pages([0, 1], of: other) + pages([nil]) + pages([0, 1])
        let read = NotebookOutline(pages: all, outlines: [asset: [entry("Mine", 0, 1)], other: [entry("Theirs", 0, 0), entry("Theirs too", 1, 1)]])
        #expect(lines(read) == ["Pages 1\u{2013}2 -1 -", "Theirs 0 1", "Theirs too 1 2", "Pages 4\u{2013}5 -1 -", "Mine 0 5"])
        #expect(read.rows[0].isHeading && read.soleRoot == nil)
        #expect(read.section(at: 1) == read.rows[2].id && read.section(at: 4) == read.rows[4].id)
        #expect(lines(NotebookOutline(pages: all, outlines: [asset: [entry("Mine", 0, 1)], other: []])) == ["Mine 0 5"], "only one has an outline")
        #expect(lines(NotebookOutline(pages: all, outlines: [asset: [entry("Mine", 0, 1)], other: [entry("Gone", 0, 7)]])) == ["Pages 4\u{2013}5 -1 -", "Mine 0 5"])
    }

    // MARK: What is on the screen

    @Test("Only what is under an open entry shows, and what was open inside a closed one is open again with it")
    func folding() {
        let read = outline(pages(Array(0..<8)), [entry("A", 0, 0), entry("B", 1, 1), entry("C", 2, 2), entry("D", 1, 3), entry("E", 0, 4)])
        let ids = read.rows.map(\.id)
        func shown(_ opened: Int...) -> String { read.shown(opened: Set(opened.map { ids[$0] })).map(\.title).joined() }
        #expect(shown() == "AE" && shown(0) == "ABDE" && shown(0, 1) == "ABCDE" && shown(1) == "AE")
        #expect(read.path(to: ids[2]) == [ids[0], ids[1], ids[2]] && read.path(to: ids[4]) == [ids[4]])
        #expect(outline(pages([0, 1]), [entry("Book", 0, 0), entry("A", 1, 1)]).soleRoot != nil && read.soleRoot == nil)
    }

    // MARK: Which section a page is in

    @Test("A page is in the section that begins on it, as far in as its first ones do, or the last to begin before it")
    func section() {
        let read = outline(pages(Array(0..<8)), book)
        #expect((0..<8).map { index in read.section(at: index).flatMap(read.row)?.title } == ["1.1", "1.1", "1.2", "1.2", "2.1", "2.2", "2.2", "Three"])
    }

    @Test("A page of notes between two of a PDF's is in the section it was put in, and nothing is before the first")
    func sectionOfNotes() {
        let read = outline(pages([nil, 0, 1, nil, 2, 3]), [entry("A", 0, 1), entry("B", 0, 3)])
        #expect((0..<6).map { index in read.section(at: index).flatMap(read.row)?.title } == [nil, nil, "A", "A", "A", "B"])
        #expect(read.section(at: 9) == nil && NotebookOutline.none.section(at: 0) == nil)
    }

    @Test("A page moved out of its place is still in its own section, and an outline out of order finds it")
    func sectionFollowsThePDF() {
        let moved = outline(pages([3, 0, 1, 2]), [entry("A", 0, 0), entry("B", 0, 2)])
        #expect((0..<4).map { index in moved.section(at: index).flatMap(moved.row)?.title } == ["B", "A", "A", "B"])
        let mixed = outline(pages(Array(0..<6)), [entry("Late", 0, 4), entry("Early", 0, 1)])
        #expect((0..<6).map { index in mixed.section(at: index).flatMap(mixed.row)?.title } == [nil, "Early", "Early", "Early", "Late", "Late"])
    }

    @Test("Twenty thousand entries on two thousand pages are laid out in a moment")
    func long() {
        let entries = (0..<20_000).map { entry("Entry \($0)", $0 % 10 == 0 ? 0 : 1, $0 / 10) }, all = pages((0..<2_000).map(Optional.some))
        let start = Date(), read = outline(all, entries), took = -start.timeIntervalSinceNow
        #expect(read.rows.count == 20_000 && read.shown(opened: []).count == 2_000)
        #expect(took < 5, "\(took) s, in a debug build")
    }
}

/// The outline and the links of a notebook that is open, over a recording
/// surface.
@Suite("Editor: the way round a PDF")
@MainActor
struct EditorGuideTests {
    private struct Open {
        let scratch: Scratch
        let notebook: Notebook
        let surface: RecordingSurface
        let binding: EditorBinding
        let editor: EditorViewModel

        @MainActor func guided() async throws {
            try await waitUntil { editor.guide.presence != .unknown }
            await editor.guide.settle()
        }
    }

    private func opened(_ name: String, _ pdfs: [Data]) async throws -> Open {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let board = try #require(UIPasteboard(name: UIPasteboard.Name("com.tubernotes.test.\(name)"), create: true))
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pasteboard: board)
        binding.windowChanged(to: [notebook.pageIDs[0]])
        try await waitUntil { notebook.state(of: notebook.pageIDs[0])?.content != nil }
        // Ink on the first page, so a PDF goes after it.
        notebook.inkChanged(on: notebook.pageIDs[0], TestInk.drawing(strokes: 1))
        for pdf in pdfs { await editor.importPDF(pdf, .last) }
        return Open(scratch: scratch, notebook: notebook, surface: surface, binding: binding, editor: editor)
    }

    private func titles(_ open: Open) -> [String] {
        open.editor.guide.outline.rows.map { "\($0.title) \($0.number.map(String.init) ?? "-")" }
    }

    @Test("A notebook with no PDF has no outline, and one that takes a PDF in has it as soon as it is read")
    func appears() async throws {
        let open = try await opened("guide-appears", [])
        #expect(open.editor.guide.presence == .absent)
        await open.editor.importPDF(try Fixture.guidePDF(), .last)
        try await open.guided()
        #expect(open.editor.guide.presence == .present && titles(open) == ["Chapter 1 2", "Section 1.1 3", "Chapter 2 4"])
        await open.editor.importPDF(try Fixture.pdfData(pages: 1), .last)
        try await open.guided()
        #expect(open.editor.guide.presence == .present && open.editor.guide.outline.rows.count == 3)
        _ = await open.editor.close()
    }

    @Test("Moving, trashing and recovering pages move the sections, and an undo puts them back")
    func followsThePages() async throws {
        let open = try await opened("guide-pages", [try Fixture.guidePDF()])
        try await open.guided()
        let pages = open.notebook.pageIDs
        open.editor.movePage(pages[3], before: pages[0])
        #expect(titles(open) == ["Chapter 1 3", "Section 1.1 4", "Chapter 2 1"])
        open.editor.movePageToTrash(pages[2])
        #expect(titles(open) == ["Chapter 1 3", "Chapter 2 1"])
        open.editor.restorePage(pages[2])
        #expect(titles(open).count == 3)
        for page in pages.dropFirst() { open.editor.movePageToTrash(page) }
        #expect(open.editor.guide.presence == .absent && titles(open).isEmpty)
        _ = await open.editor.close()
    }

    @Test("The section follows the page, the one tapped stays marked on a page two begin on, and it is let go with the page")
    func marks() async throws {
        let two = RawPDF(pages: 3, catalog: "/Outlines 999 0 R", [:], RawPDF.outline([("(A)", "/Dest [0 /Fit]"), ("(B)", "/Dest [0 /Fit]"), ("(C)", "/Dest [2 /Fit]")])).data
        let open = try await opened("guide-marks", [two])
        try await open.guided()
        let guide = open.editor.guide, pages = open.notebook.pageIDs
        func marked() -> String? { guide.section.flatMap(guide.outline.row)?.title }
        #expect(marked() == nil, "the page before the PDF")
        open.binding.pageBecameCurrent(pages[1])
        #expect(marked() == "A")
        open.editor.follow(guide.outline.rows[1])
        #expect(marked() == "B" && open.surface.calls.last == .scroll(pages[1]))
        open.binding.inkChanged(on: pages[1], TestInk.drawing(strokes: 1), drawn: nil)
        #expect(marked() == "B", "writing on it changes nothing")
        open.binding.pageBecameCurrent(pages[2])
        #expect(marked() == "B", "the last to begin before it")
        open.binding.pageBecameCurrent(pages[1])
        #expect(marked() == "A")
        open.editor.follow(guide.outline.rows[2])
        #expect(marked() == "C" && open.surface.calls.last == .scroll(pages[3]), "marked as it is tapped")
        open.binding.pageBecameCurrent(pages[3])
        #expect(marked() == "C")
        _ = await open.editor.close()
    }

    @Test("The way to the section being read is open the first time the outline is seen, and what a person closes stays closed")
    func opensOnce() async throws {
        let open = try await opened("guide-open", [try Fixture.guidePDF()])
        try await open.guided()
        let guide = open.editor.guide, rows = guide.outline.rows
        open.binding.pageBecameCurrent(open.notebook.pageIDs[2])
        #expect(guide.opened.isEmpty && guide.marked == rows[0].id, "inside a closed one, that one is marked")
        guide.appeared()
        #expect(guide.opened == [rows[0].id] && guide.marked == rows[1].id)
        guide.toggle(rows[0].id)
        guide.disappeared()
        guide.appeared()
        #expect(guide.opened.isEmpty && guide.marked == rows[0].id)
        _ = await open.editor.close()
    }

    // MARK: Links

    @Test("The links of a page's PDF are told to the runtime with its content, and let go with it")
    func linksAreTold() async throws {
        let open = try await opened("guide-links", [try Fixture.guidePDF()])
        let pages = open.notebook.pageIDs
        open.binding.windowChanged(to: Array(pages[0...1]))
        try await waitUntil { open.surface.links[pages[1]] != nil }
        let told = try #require(open.surface.links[pages[1]]), paper = try #require(told.paper)
        #expect(paper.page == 0 && told.links[paper]?.count == 2)
        #expect(open.surface.links[pages[0]] == nil, "a page with no PDF is told nothing")
        #expect(open.binding.links?.held.map(\.page) == [0])
        open.binding.retired(pages[1], finalInk: nil)
        open.binding.windowChanged(to: [pages[0]])
        // Once what came in is saved, nothing holds the page.
        try await waitUntil {
            open.binding.intention { open.notebook.prune() }
            return open.binding.links?.held.isEmpty == true
        }
        _ = await open.editor.close()
    }

    private func touch(_ target: PageLinkTarget, words: String? = nil) -> TouchedLink {
        let origin: TouchedLink.Origin = words.map { .words(TypedLink(layer: LayerID(), stretch: 0, words: $0)) }
            ?? .pdf(PDFPlace(asset: AssetRef(id: AssetID(), format: .pdf), page: 0), area: CGRect(x: 0, y: 0, width: 1, height: 1))
        return TouchedLink(target: target, origin: origin, frame: CGRect(x: 10, y: 20, width: 30, height: 40))
    }

    @Test("A tap opens an address; a hold shows it; one that is not what it looks like is shown first")
    func addresses() async throws {
        let open = try await opened("guide-addresses", []), editor = open.editor, page = open.notebook.pageIDs[0]
        var went: [String] = []
        editor.onAddressActivated = { went.append($0.place) }
        let site = try #require(WebAddress("https://example.com/a")), lure = try #require(WebAddress("https://bank.com@example.com"))
        open.binding.linkTouched(on: page, touch(.address(site), words: "Read this"), .tap)
        #expect(went == ["example.com"] && editor.linkCard == nil)
        open.binding.linkTouched(on: page, touch(.address(site), words: "www.bank.com"), .tap)
        #expect(went.count == 1 && editor.linkCard?.link.frame.minX == 10)
        if let card = editor.linkCard { editor.openLink(of: card) }
        #expect(went.count == 2 && editor.linkCard == nil)
        open.binding.linkTouched(on: page, touch(.address(lure)), .tap)
        #expect(went.count == 2 && editor.linkCard != nil)
        editor.dismissLinkCard()
        open.binding.linkTouched(on: page, touch(.address(site)), .hold)
        if let card = editor.linkCard { editor.copyLink(of: card) }
        #expect(editor.pasteboard.url?.absoluteString == "https://example.com/a" && editor.linkCard == nil && went.count == 2)
        let mail = try #require(WebAddress("mailto:ada@example.com"))
        open.binding.linkTouched(on: page, touch(.address(mail), words: "Ada"), .copy)
        #expect(editor.pasteboard.string == "ada@example.com")
        // A PDF's words are read as it is tapped.
        editor.readWords = { _, _, _ in "www.bank.com" }
        open.binding.linkTouched(on: page, touch(.address(site)), .tap)
        try await waitUntil { editor.linkCard != nil }
        editor.dismissLinkCard()
        editor.readWords = { _, _, _ in "the first example" }
        open.binding.linkTouched(on: page, touch(.address(site)), .tap)
        try await waitUntil { went.count == 3 }
        #expect(editor.linkCard == nil)
        // One whose words are slow to read is shown and not opened late.
        editor.readWords = { _, _, _ in
            try? await Task.sleep(for: .milliseconds(900))
            return "the first example"
        }
        open.binding.linkTouched(on: page, touch(.address(site)), .tap)
        try await waitUntil { editor.linkCard != nil }
        try await Task.sleep(for: .milliseconds(500))
        #expect(went.count == 3 && editor.linkCard != nil)
        _ = await editor.close()
    }

    @Test("A jump inside a PDF goes to the notebook page that has that page now, and says so when none has")
    func jumps() async throws {
        let open = try await opened("guide-jumps", [try Fixture.guidePDF()]), editor = open.editor
        let pages = open.notebook.pageIDs
        var lost: [LostPDFPage] = []
        editor.onPDFPageLost = { lost.append($0) }
        guard case .pdf(let asset, _)? = open.notebook.index.pages.last?.paper else { Issue.record("no PDF page"); return }
        let link = touch(.pdf(PDFPlace(asset: asset, page: 2)))
        open.binding.linkTouched(on: pages[1], link, .tap)
        #expect(open.surface.calls.last == .scroll(pages[3]))
        editor.movePage(pages[3], before: pages[0])
        open.binding.linkTouched(on: pages[1], link, .hold)
        #expect(editor.linkCard?.page == 1)
        if let card = editor.linkCard { editor.openLink(of: card) }
        #expect(open.surface.calls.last == .scroll(pages[3]) && lost.isEmpty)
        editor.movePageToTrash(pages[3])
        open.binding.linkTouched(on: pages[1], link, .tap)
        open.binding.linkTouched(on: pages[1], link, .hold)
        open.binding.linkTouched(on: pages[1], touch(.pdf(PDFPlace(asset: asset, page: 9))), .tap)
        #expect(lost == [.inTrash, .inTrash, .gone] && editor.linkCard == nil)
        _ = await editor.close()
    }

    // MARK: Making them

    private func site(_ typed: String) -> WebAddress { WebAddress(typed: typed)! }

    private func text(_ open: Open) throws -> (layer: Layer, text: TextLayer) {
        let layers = open.notebook.state(of: open.notebook.pageIDs[0])?.content?.layers ?? []
        let layer = try #require(layers.last)
        guard case .text(let text) = layer.payload else { throw FormatFault.invalidWrite("not text") }
        return (layer, text)
    }

    @Test("A web link goes on the page as words that open it, below what is there, and an undo takes it off")
    func addsLink() async throws {
        let open = try await opened("guide-add", []), editor = open.editor
        await editor.addLink(to: site("example.com/a"), saying: "")
        let first = try text(open)
        #expect(first.text.string == "https://example.com/a" && first.text.runs.map(\.link) == ["https://example.com/a"] && first.text.hugs)
        await editor.addLink(to: site("ada@example.com"), saying: " Ask\nAda ")
        let second = try text(open)
        #expect(second.text.string == "Ask Ada" && second.text.runs.first?.link == "mailto:ada@example.com")
        #expect(second.text.rect.y >= first.text.rect.y + first.text.rect.height)
        #expect(try second.layer.validated() == second.layer)
        editor.undo()
        #expect(try text(open).layer.id == first.layer.id)
        _ = await editor.close()
    }

    @Test("Edit link on the page changes the words' address, or takes it off, one undo for each")
    func editsLink() async throws {
        let open = try await opened("guide-edit", []), editor = open.editor, page = open.notebook.pageIDs[0]
        await editor.addLink(to: site("example.com"), saying: "Notes")
        let layer = try text(open).layer.id
        func edit() throws {
            let origin = TouchedLink.Origin.words(TypedLink(layer: layer, stretch: 0, words: "Notes"))
            let address = try #require(WebAddress("https://example.com"))
            open.binding.linkTouched(on: page, TouchedLink(target: .address(address), origin: origin, frame: .zero), .edit)
        }
        try edit()
        #expect(editor.linkAddressing?.held == "https://example.com")
        editor.dismissLinkAddressing()
        #expect(try text(open).text.runs.map(\.link) == ["https://example.com"] && editor.linkAddressing == nil)
        try edit()
        editor.setLinkAddress(WebAddress(typed: "example.org"))
        #expect(try text(open).text.runs.map(\.link) == ["https://example.org"])
        try edit()
        editor.setLinkAddress(nil)
        #expect(try text(open).text.runs.map(\.link) == [nil] && text(open).text.string == "Notes")
        #expect(try text(open).text.runs.map(\.style.color) == [TextStyle.body.color], "a link's blue goes with it")
        editor.undo()
        #expect(try text(open).text.runs.map(\.link) == ["https://example.org"])
        editor.undo()
        #expect(try text(open).text.runs.map(\.link) == ["https://example.com"])
        _ = await editor.close()
    }

    @Test("Edit link on a link to a page asks with where it goes, then sends it elsewhere, makes it an address where it was, or takes it off, one undo for each")
    func editsPageLink() async throws {
        let open = try await opened("guide-retarget", [try Fixture.guidePDF()]), editor = open.editor, pages = open.notebook.pageIDs, page = pages[0]
        await editor.addLink(to: .internalPage(pages[2]))
        func layers() throws -> [Layer] { try #require(open.notebook.state(of: page)?.content).layers }
        let link = try #require(try layers().first)
        func target() throws -> LinkTarget? { if case .link(let held)? = try layers().first?.payload { held.target } else { nil } }

        open.binding.linkTargetRequested(on: page, layer: link.id)
        let asked = try #require(editor.linkEditing)
        #expect(asked.target == .internalPage(pages[2]) && asked.id == link.id)
        let before = open.notebook.contentVersion(of: page)
        editor.retarget(asked, to: .internalPage(pages[2]))
        #expect(open.notebook.contentVersion(of: page) == before, "the page it goes to already is no edit")
        let elsewhere = LinkTarget.externalPage(notebook: NotebookID(), page: PageID())
        editor.retarget(asked, to: elsewhere)
        #expect(try target() == elsewhere && layers().first?.rect == link.rect, "in the same place")
        editor.undo()
        #expect(try target() == .internalPage(pages[2]))

        await editor.replace(asked, with: site("example.com"), saying: "")
        let words = try text(open)
        #expect(try layers().count == 1 && words.text.runs.map(\.link) == ["https://example.com"])
        let was = try #require(link.rect)
        #expect(words.text.rect.x == was.x && abs(words.text.rect.y - was.y) < was.height, "where the link was: \(words.text.rect)")
        editor.undo()
        #expect(try target() == .internalPage(pages[2]) && layers().count == 1)

        editor.remove(asked)
        #expect(try layers().isEmpty)
        editor.undo()
        #expect(try target() == .internalPage(pages[2]))
        // Words are not a link to a page.
        editor.linkEditing = nil
        open.binding.linkTargetRequested(on: page, layer: LayerID())
        #expect(editor.linkEditing == nil)
        _ = await editor.close()
    }

    @Test("A locked link stays as it is")
    func lockedPageLink() async throws {
        let open = try await opened("guide-locked", []), editor = open.editor, page = open.notebook.pageIDs[0]
        await editor.addLink(to: .internalPage(page))
        let link = try #require(open.notebook.state(of: page)?.content?.layers.first)
        _ = open.notebook.setLayerLock(link.id, on: page, locked: true)
        editor.retarget(LinkEditing(page: page, layer: link.id, target: .internalPage(page)), to: .internalPage(PageID()))
        editor.remove(LinkEditing(page: page, layer: link.id, target: .internalPage(page)))
        #expect(open.notebook.state(of: page)?.content?.layers.first?.payload == link.payload)
        _ = await editor.close()
    }

    // MARK: Out in a PDF

    @Test("An exported PDF opens what the page does: typed words, a link to a page that went with it, and what the PDF brought")
    func exports() async throws {
        let open = try await opened("guide-export", [try Fixture.guidePDF()]), editor = open.editor, pages = open.notebook.pageIDs
        await editor.addLink(to: .internalPage(pages[2]))
        await editor.addLink(to: site("example.org"), saying: "Notes")
        let words = try text(open).text.rect
        // One to another notebook is drawn, and goes nowhere from a file.
        open.binding.windowChanged(to: [pages[0], pages[2]])
        try await waitUntil { open.notebook.state(of: pages[2])?.content != nil }
        open.binding.pageBecameCurrent(pages[2])
        await editor.addLink(to: .externalPage(notebook: NotebookID(), page: PageID()))

        func annotations(_ numbers: [Int]) async throws -> [[(place: String, rect: CGRect)]] {
            editor.export(EditorViewModel.ExportRequest(format: .pdf, pages: numbers, name: "Out"))
            try await waitUntil { editor.exportProgress == nil }
            let data = try #require(editor.exportedFiles.first?.data)
            let document = try #require(PDFDocument(data: data))
            editor.closeExport()
            return (0..<document.pageCount).map { index in
                document.page(at: index)!.annotations.compactMap { mark in
                    if let url = mark.url { return (url.absoluteString, mark.bounds) }
                    let page = (mark.action as? PDFActionGoTo)?.destination.page ?? mark.destination?.page
                    return page.map { ("page \(document.index(for: $0) + 1)", mark.bounds) }
                }
            }
        }

        let all = try await annotations([1, 2, 3, 4])
        #expect(all.map { $0.map(\.place) } == [["page 3", "https://example.org"], ["https://example.com", "page 4"], [], []])
        let rect = try #require(all[0].last?.rect), height = PageGeometry.letter.height
        #expect(abs(rect.maxY - (height - words.y)) < 1.5 && abs(rect.minX - words.x) < 1.5, "over the words, from the page's foot: \(rect)")
        // The imported page is as wide as the notebook's.
        let scale = open.notebook.index.pages[1].geometry.width / 400
        let web = try #require(all[1].first?.rect)
        #expect(abs(web.minX - 40 * scale) < 1 && abs(web.width - 100 * scale) < 1 && abs(web.maxY - 570 * scale) < 1)
        // A page left out is not gone to, and the numbers are the document's.
        #expect(try await annotations([1, 2]).map { $0.map(\.place) } == [["https://example.org"], ["https://example.com"]])
        #expect(try await annotations([4, 2]).map { $0.map(\.place) } == [[], ["https://example.com", "page 1"]])
        _ = await editor.close()
    }

    @Test("What a finger could not reach is not a link in the file, and a page turned round has them where they lie")
    func exportsCoveredAndTurned() async throws {
        let open = try await opened("guide-export-turned", [try Fixture.guidePDF()]), record = open.notebook.index.pages[1]
        let renderer = open.notebook.renderer
        func links(_ geometry: PageGeometry, _ layers: [Layer]) async throws -> [CGRect] {
            let data = try #require(await renderer.pdf(pageCount: 1, records: [record]) { _ in (geometry, record.paper, layers, Ink(), .none) })
            return try #require(PDFDocument(data: data)?.page(at: 0)).annotations.filter { $0.url != nil }.map(\.bounds)
        }
        let size = record.geometry, scale = size.width / 400
        #expect(try await links(size, []).count == 1)
        let cover = Fixture.textLayer().payload
        guard case .text(let text) = cover else { return }
        let over = Layer(id: LayerID(), transform: .identity, payload: .text(text.with(rect: PageRect(x: 0, y: 0, width: size.width, height: 100 * scale))))
        #expect(try await links(size, [over]).isEmpty)
        let turned = size.rotated(by: .clockwise), marks = try await links(turned, []), rect = try #require(marks.first)
        // 40 along and 30 to 60 down the upright page, so from the right
        // edge and 40 down once it is turned.
        #expect(abs(rect.maxX - (turned.width - 30 * scale)) < 1 && abs(rect.maxY - (turned.height - 40 * scale)) < 1 && abs(rect.height - 100 * scale) < 1, "\(rect)")
        _ = await open.editor.close()
    }
}
