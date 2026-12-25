import CoreGraphics
import Foundation
import TNCore
@testable import TNFormat
import TNModel
@testable import TNNotebook
import TNRender
import Testing

/// Rotating, clearing, copying and trashing a page: each one save, and one
/// undo (`Notebook+PageActions.swift`).
@MainActor
@Suite("Notebook: page actions")
struct PageActionsTests {
    /// Every part of a template set, so what drops one is seen.
    private let styled = PageTemplate(.lined, spacing: 20, layout: .cornell, color: .yellow)

    /// A ready page of the styled paper with ink, a box of text, a picture, a
    /// locked picture and a note, saved, and the entries that made it.
    private func furnished(_ name: String) async throws -> (Scratch, Notebook, PageID) {
        let (scratch, notebook, page) = try await readyPage(name)
        try await notebook.setPaper(.drawn(styled), on: page)
        try await notebook.addLayer(Fixture.imageLayer(), assetData: try Fixture.imageData(width: 40, height: 30), on: page)
        try await notebook.addLayer(Fixture.imageLayer(), assetData: try Fixture.imageData(width: 40, height: 30), on: page)
        try notebook.insertLayer(textLayer("Heading", rect: PageRect(x: 20, y: 30, width: 200, height: 60)), on: page)
        try notebook.insertLayer(Fixture.noteLayer(), on: page)
        try notebook.insertLayer(Fixture.tapeLayer(), on: page)
        let shape = Fixture.shapeLayer()
        try notebook.insertLayers([shape, Fixture.arrowLayer(on: shape)], on: page)
        // The fill first, as the oldest.
        notebook.inkChanged(on: page, Ink(strokes: [
            TestInk.fill([[CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300), CGPoint(x: 200, y: 400)]]),
            TestInk.line(from: CGPoint(x: 100, y: 200), to: CGPoint(x: 300, y: 200)),
            TestInk.line(from: CGPoint(x: 100, y: 260), to: CGPoint(x: 300, y: 260), width: 12, kind: .highlighter),
        ]))
        let locked = try #require(notebook.state(of: page)?.content?.layers[1])
        #expect(notebook.setLayerLock(locked.id, on: page, locked: true) == .accepted)
        await notebook.flush()
        try #require(!notebook.isDirty)
        _ = notebook.drainChanges()
        return (scratch, notebook, page)
    }

    private func content(_ notebook: Notebook, _ page: PageID) throws -> PageContent {
        try #require(notebook.state(of: page)?.content)
    }

    // MARK: Rotating

    @Test("A rotation takes the paper, the ink and every layer round together, and one undo takes it back", arguments: PageRotation.allCases)
    func rotating(turn: PageRotation) async throws {
        let (scratch, notebook, page) = try await furnished("act-rotate-\(turn.rawValue)")
        let before = try content(notebook, page)
        let record = try #require(notebook.index.record(of: page))
        let move = turn.transform(width: record.width, height: record.height)

        try notebook.rotatePage(page, by: turn)

        let after = try content(notebook, page)
        let rotated = try #require(notebook.index.record(of: page))
        #expect(rotated.geometry == record.geometry.rotated(by: turn))
        #expect(rotated.paper == record.paper)
        for (old, new) in zip(before.ink.strokes, after.ink.strokes) {
            #expect(new.id == old.id)
            let there = old.bounds.applying(move.affine)
            #expect(abs(new.bounds.midX - there.midX) < 0.01 && abs(new.bounds.midY - there.midY) < 0.01)
            #expect(abs(new.bounds.width - there.width) < 0.01)
        }
        for (old, new) in zip(before.layers, after.layers) {
            #expect(new.id == old.id && new.locked == old.locked)
            switch (old.payload, new.payload) {
            case (.image, .image):
                #expect(new.transform == old.transform.concatenating(move), "a locked picture goes round with the page too")
            case (.text(let was), .text(let now)):
                #expect(now.runs == was.runs && now.rect.width == was.rect.width && now.rect.height == was.rect.height)
                #expect(now.rect.x >= 0 && now.rect.x + now.rect.width <= rotated.width)
                #expect(now.rect.y >= 0 && now.rect.y + now.rect.height <= rotated.height)
            case (.note(let was), .note(let now)):
                #expect(now.anchor == was.anchor.rotated(by: move))
            case (.tape(let was), .tape(let now)):
                #expect(now == was && new.transform == old.transform.concatenating(move))
            case (.shape(let was), .shape(let now)):
                #expect(now == was && new.transform == old.transform.concatenating(move))
            case (.arrow(let was), .arrow(let now)):
                let at = move.apply(x: was.to.at.x, y: was.to.at.y)
                #expect(now.held == was.held && now.text == was.text && hypot(now.to.at.x - at.x, now.to.at.y - at.y) < 1e-6)
            default:
                Issue.record("a layer changed its kind")
            }
        }
        // The shape, the ink and the turned picture go to the canvas in one
        // pass, in that order, so none is drawn on the other's page.
        let pushed = notebook.drainChanges().map { change -> String in
            switch change {
            case .rotating(_, let by): by == turn ? "rotating" : "the wrong way"
            case .structure: "structure"
            case .inkRestored: "ink"
            case .compositeUpdated(_, let composite, _, _):
                (composite.image.width > composite.image.height) == (rotated.width > rotated.height) ? "picture" : "stretched"
            default: "\(change)"
            }
        }
        #expect(pushed == ["rotating", "structure", "ink", "picture"])

        await notebook.flush()
        #expect(!notebook.isDirty)
        let saved = try await NotebookStore.at(scratch.notebookURL).load()
        #expect(saved.index == notebook.index)
        let bytes = try await NotebookStore.at(scratch.notebookURL).loadPage(page)
        #expect(bytes.layers == after.layers)
        #expect(try Ink(data: try #require(bytes.inkArchive)) == after.ink)

        #expect(notebook.undo() == page)
        #expect(try content(notebook, page).revision == before.revision)
        #expect(notebook.index.record(of: page) == record)
        #expect(notebook.redo() == page)
        #expect(try content(notebook, page).revision == after.revision)
        #expect(notebook.index.record(of: page) == rotated)
        #expect(notebook.undo() == page)
        #expect(notebook.undo() == page, "the entry under the rotation is the one before it")
        #expect(notebook.index.record(of: page) == record)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Paper is drawn round with the page: a rotated page is its upright picture, turned")
    func rotatedPaperIsDrawnRotated() async throws {
        let (scratch, notebook, page) = try await furnished("act-rotate-paper")
        let geometry = PageGeometry(width: 300, height: 400)
        let asset = try await notebook.storeImageAsset(try Fixture.imageData(width: 300, height: 400))
        for paper in [Paper.drawn(styled), .drawn(PageTemplate(.lined, layout: .legal, color: .dark)), .drawn(.dotted), .image(asset)] {
            let upright = try #require(await notebook.renderer.composite(geometry: geometry, paper: paper, layers: [], scale: 2, appearance: .light))
            for turn in PageRotation.allCases {
                let rotated = try #require(await notebook.renderer.composite(
                    geometry: geometry.rotated(by: turn), paper: paper, layers: [], scale: 2, appearance: .light))
                let turned = try #require(upright.rotated(by: turn, move: turn.transform(width: 300, height: 400)))
                #expect((rotated.image.width, rotated.image.height) == (turned.image.width, turned.image.height))
                var furthest = 0
                for x in stride(from: 1, to: rotated.image.width, by: 13) {
                    for y in stride(from: 1, to: rotated.image.height, by: 11) {
                        furthest = max(furthest, abs(luminance(of: rotated.image, x: x, y: y) - luminance(of: turned.image, x: x, y: y)))
                    }
                }
                #expect(furthest <= 24, "\(paper) by \(turn.rawValue): \(furthest)")
            }
        }
        withExtendedLifetime((scratch, page)) {}
    }

    @Test("Paper chosen for a rotated page lies upright on it, and stays so when the rotation is undone")
    func paperOnARotatedPage() async throws {
        let (scratch, notebook, page) = try await furnished("act-rotate-repaper")
        try notebook.rotatePage(page, by: .clockwise)
        try await notebook.setPaper(.drawn(styled), on: page)
        #expect(notebook.index.record(of: page)?.geometry == PageGeometry(width: 792, height: 612), "its own template, chosen again")
        await #expect(throws: PaperRefusal.pageNotEmpty) { try await notebook.setPaper(.drawn(.grid), size: .letter, on: page) }
        try await notebook.setPaper(.drawn(.grid), on: page)
        #expect(notebook.undo() == page)
        #expect(notebook.index.record(of: page)?.geometry == .letter)
        #expect(notebook.paper(of: page) == .drawn(.grid))
        withExtendedLifetime(scratch) {}
    }

    @Test("A page made at a rotated page's size is that size upright, and its duplicate is rotated as it is")
    func pagesMadeFromARotatedPage() async throws {
        let (scratch, notebook, page) = try await furnished("act-rotate-new")
        try notebook.rotatePage(page, by: .counterclockwise)
        for added in [notebook.appendPage(after: page), notebook.prependPage()] {
            #expect(notebook.index.record(of: added)?.geometry == .letter)
            #expect(notebook.paper(of: added) == .drawn(styled))
        }
        let copy = try await notebook.duplicatePage(page)
        #expect(notebook.index.record(of: copy)?.geometry == notebook.index.record(of: page)?.geometry)
        #expect(notebook.paper(of: copy) == .drawn(styled))
        withExtendedLifetime(scratch) {}
    }

    @Test("A rotation undone while its page is not loaded saves the page's shape and its ink together")
    func undoingARotationOnAnUnloadedPage() async throws {
        let (scratch, notebook, page) = try await furnished("act-rotate-unloaded")
        let before = try content(notebook, page)
        let other = notebook.appendPage(after: page)
        try notebook.rotatePage(page, by: .clockwise)
        await notebook.flush()
        notebook.windowChanged(to: [other])
        notebook.retired(page, finalInk: nil)
        notebook.prune()
        guard case .unloaded = notebook.state(of: page) else { Issue.record("the page should be unloaded"); return }

        #expect(notebook.undo() == page)
        // Not flushed: the save that the undo arms is the one under test.
        try await waitUntil { !notebook.isDirty && notebook.state(of: page)?.content != nil }
        let store = NotebookStore.at(scratch.notebookURL)
        #expect(try await store.load().index.record(of: page)?.geometry == .letter)
        #expect(try Ink(data: try #require(try await store.loadPage(page).inkArchive)) == before.ink)
    }

    // MARK: Clearing

    @Test("Clearing a page takes everything but what is locked and the paper, and one undo brings it all back")
    func clearing() async throws {
        let (scratch, notebook, page) = try await furnished("act-clear")
        let before = try content(notebook, page)
        #expect(notebook.itemCounts(on: page) == [.pen: 1, .highlighter: 1, .fill: 1, .text: 1, .image: 1, .note: 1, .tape: 1, .shape: 2])

        try notebook.deleteItems(Set(PageItemKind.allCases), on: page)

        let after = try content(notebook, page)
        #expect(after.ink.isEmpty)
        #expect(after.layers == [before.layers[1]], "the locked picture stays")
        #expect(notebook.paper(of: page) == .drawn(styled))
        #expect(notebook.itemCounts(on: page).isEmpty)
        let undos = notebook.canUndo
        try notebook.deleteItems(Set(PageItemKind.allCases), on: page)
        let again = try content(notebook, page)
        #expect(notebook.canUndo == undos && again.editSeq == after.editSeq, "nothing left to take is no edit")

        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).loadPage(page).layers == after.layers)
        #expect(notebook.undo() == page)
        #expect(try content(notebook, page).revision == before.revision)
        #expect(notebook.redo() == page)
        #expect(try content(notebook, page).revision == after.revision)
    }

    @Test("Deleting one kind of item leaves every other kind", arguments: [PageItemKind.pen, .highlighter, .fill, .text, .image, .note, .tape, .shape])
    func deletingAKind(kind: PageItemKind) async throws {
        let (scratch, notebook, page) = try await furnished("act-kind-\(kind)")
        let before = try content(notebook, page)
        var expected = notebook.itemCounts(on: page)
        expected[kind] = nil

        try notebook.deleteItems([kind], on: page)

        #expect(notebook.itemCounts(on: page) == expected)
        #expect(notebook.undo() == page)
        #expect(try content(notebook, page).revision == before.revision)
        withExtendedLifetime(scratch) {}
    }

    // MARK: The trash

    @Test("A page in the trash keeps its unsaved ink, its bookmark and its place, through a save and an open")
    func trashingAndRestoring() async throws {
        let (scratch, notebook, page) = try await furnished("act-trash")
        let next = notebook.appendPage(after: page)
        notebook.bookmark(page, titled: "Kept")
        let more = Ink(strokes: try content(notebook, page).ink.strokes + [TestInk.line(from: CGPoint(x: 50, y: 500), to: CGPoint(x: 200, y: 500))])
        notebook.inkChanged(on: page, more)
        let index = notebook.index
        let held = try content(notebook, page).revision
        #expect(notebook.currentPageID == page)
        _ = notebook.drainChanges()

        try notebook.movePageToTrash(page)

        #expect(notebook.pageIDs == [next] && notebook.pageCount == 1)
        #expect(notebook.currentPageID == next, "the page after it is the one shown")
        #expect(notebook.trash.map(\.id) == [page])
        #expect(await notebook.thumbnail(of: page) != nil)
        await notebook.flush()
        #expect(!notebook.isDirty)
        // Nothing more is said to the canvas of a page it was told is gone,
        // the picture that was being drawn when it went included.
        #expect(notebook.drainChanges().allSatisfy {
            switch $0 {
            case .structure, .unloaded: true
            case .content(let snapshot): snapshot.id != page
            case .compositeUpdated(let id, _, _, _): id != page
            default: false
            }
        })
        _ = await notebook.close()

        let reopened = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        #expect(reopened.pageIDs == [next])
        #expect(reopened.trash.map(\.record) == [try #require(index.record(of: page))])
        #expect(await reopened.revision(of: page) == held)
        try reopened.restorePage(page)
        #expect(reopened.index == index)
        #expect(reopened.trash.isEmpty)
        reopened.windowChanged(to: [page, next])
        try await waitUntil { reopened.state(of: page)?.content?.composite != nil }
        #expect(try content(reopened, page).revision == held)
        #expect(reopened.undo() == next, "the undo of a restore shows a page that is still there")
        #expect(reopened.trash.map(\.id) == [page])
        #expect(reopened.redo() == page)
        #expect(reopened.index == index)
        _ = await reopened.close()
    }

    @Test("Undo brings a page back from the trash, and then goes on to what was done on it before")
    func undoingATrash() async throws {
        let (scratch, notebook, page) = try await furnished("act-trash-undo")
        let next = notebook.appendPage(after: page)
        let before = try content(notebook, page).revision
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let index = notebook.index

        try notebook.movePageToTrash(page)
        #expect(notebook.undo() == page)
        #expect(notebook.index == index)
        #expect(notebook.undo() == page)
        #expect(await notebook.revision(of: page) == before)
        #expect(notebook.redo() == page)
        #expect(notebook.redo() == next)
        #expect(notebook.pageIDs == [next])
        withExtendedLifetime(scratch) {}
    }

    @Test("The only page, and a page with a text box open, are not moved to the trash")
    func whatStays() async throws {
        let (scratch, notebook, page) = try await furnished("act-trash-refused")
        #expect(throws: FormatFault.self) { try notebook.movePageToTrash(page) }
        notebook.appendPage(after: page)
        let box = try #require(try content(notebook, page).layers.first { if case .text = $0.payload { true } else { false } })
        notebook.beginTextEditing(on: page, layer: box.id)
        #expect(throws: FormatFault.self) { try notebook.movePageToTrash(page) }
        #expect(throws: FormatFault.self) { try notebook.rotatePage(page, by: .half) }
        #expect(throws: FormatFault.self) { try notebook.deleteItems([.pen], on: page) }
        #expect(notebook.pageCount == 2 && notebook.trash.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    @Test("The stroke that lands as its page goes to the trash is kept with the page, and is no entry of its own")
    func finalInkAfterTheTrash() async throws {
        let (scratch, notebook, page) = try await furnished("act-trash-final")
        notebook.appendPage(after: page)
        try notebook.movePageToTrash(page)
        let last = Ink(strokes: try content(notebook, page).ink.strokes + [TestInk.line(from: CGPoint(x: 50, y: 500), to: CGPoint(x: 200, y: 500))])
        notebook.retired(page, finalInk: last)
        await notebook.flush()
        #expect(try Ink(data: try #require(try await NotebookStore.at(scratch.notebookURL).loadPage(page).inkArchive)) == last)
        #expect(notebook.undo() == page)
        #expect(notebook.trash.isEmpty)
        #expect(await notebook.revision(of: page)?.ink == last)
    }

    // MARK: Pages put in

    /// Every way a person puts pages in, done to the page they are on.
    enum Putting: String, CaseIterable, CustomTestStringConvertible {
        case button, pullPastTheEnd, pullPastTheStart, sheet, duplicate, scan, pdf

        var testDescription: String { rawValue }
        var edit: UndoneEdit {
            switch self {
            case .button, .pullPastTheEnd, .pullPastTheStart, .sheet: .addedPages(1)
            case .duplicate: .duplicatedPage
            case .scan: .addedPages(2)
            case .pdf: .addedPages(3)
            }
        }

        @MainActor func act(on notebook: Notebook, _ page: PageID) async throws {
            switch self {
            case .button: notebook.appendPage(after: page)
            case .pullPastTheEnd: notebook.appendPage()
            case .pullPastTheStart: notebook.prependPage()
            case .sheet: try await notebook.addPage(at: .before(page), geometry: .letter, paper: .drawn(.grid))
            case .duplicate: try await notebook.duplicatePage(page)
            case .scan: _ = try await notebook.importScan([try Fixture.imageData(width: 40, height: 30), try Fixture.imageData(width: 30, height: 40)])
            case .pdf: try await notebook.importPDF(try Fixture.pdfData(pages: 3))
            }
        }
    }

    @Test("Undo after pages are put in takes the pages, and never the writing before them", arguments: Putting.allCases)
    func undoingAPagePutIn(_ way: Putting) async throws {
        let (scratch, notebook, page) = try await furnished("put-in-\(way.rawValue)")
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let written = try content(notebook, page).revision
        try await way.act(on: notebook, page)
        let made = notebook.index, new = made.pageIDs.filter { $0 != page }
        #expect(notebook.nextUndo == way.edit)
        await notebook.flush()

        #expect(notebook.undo() == page, "back to the page they were put beside")
        #expect(notebook.pageIDs == [page] && notebook.currentPageID == page && notebook.trash.isEmpty)
        #expect(try content(notebook, page).revision == written)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index == notebook.index)

        #expect(notebook.redo() == new[0])
        #expect(notebook.index == made)
        await notebook.flush()
        #expect(!notebook.isDirty)
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index == made)

        #expect(notebook.undo() == page)
        #expect(try notebook.undo() == page && content(notebook, page).revision != written, "then the stroke")
        withExtendedLifetime(scratch) {}
    }

    @Test("What was written on a new page goes first, and comes back with it")
    func writingOnAPagePutIn() async throws {
        let (scratch, notebook, page) = try await furnished("put-in-written")
        let new = notebook.appendPage(after: page), ink = TestInk.drawing(strokes: 2)
        notebook.inkChanged(on: new, ink)
        #expect(notebook.undo() == new && notebook.undo() == page)
        #expect(notebook.pageIDs == [page])
        #expect(notebook.redo() == new && notebook.redo() == new)
        #expect(try content(notebook, new).ink == ink)
        withExtendedLifetime(scratch) {}
    }

    @Test("A page put in that has My notes no entry holds goes to the trash, and a redo brings it back with them")
    func undoingAPageWithMyNotes() async throws {
        let (scratch, notebook, page) = try await furnished("put-in-aside")
        let new = notebook.appendPage(after: page), mine = TestInk.drawing(strokes: 1)
        _ = await notebook.takeUpAside(of: new)
        notebook.asideChanged(beside: new, mine)
        await notebook.flush()
        notebook.putAsidesAway()
        #expect(notebook.undo() == page)
        #expect(notebook.pageIDs == [page] && notebook.trash.map(\.id) == [new])
        #expect(notebook.redo() == new)
        #expect(notebook.pageIDs == [page, new] && notebook.trash.isEmpty)
        #expect(await notebook.takeUpAside(of: new) == mine)
        withExtendedLifetime(scratch) {}
    }

    @Test("A page put in goes with its mark, its tag and its side tab when it is undone, and a redo brings them all back")
    func undoingAPageThatIsMarked() async throws {
        let (scratch, notebook, page) = try await readyPage("put-in-marked")
        let new = notebook.appendPage(after: page), tag = NoteTag(id: TagID(), name: "exam", color: .red)
        notebook.bookmark(new, titled: "Here")
        notebook.put(tag, on: new)
        notebook.addSideTab(named: "Labs", color: .green, at: new)
        await notebook.flush()
        let marked = notebook.index
        notebook.undo()
        #expect(notebook.index.bookmarks.isEmpty && notebook.index.tabs.isEmpty && notebook.index.tags.pages.isEmpty)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index == notebook.index)
        notebook.redo()
        #expect(notebook.index == marked)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index == marked)
    }

    @Test("A PDF in place of a notebook's one blank page is not undone, and no undo leaves a notebook without a page")
    func noUndoOfTheFirstPages() async throws {
        let (scratch, notebook, page) = try await readyPage("put-in-first")
        try await notebook.importPDF(try Fixture.pdfData(pages: 2))
        #expect(notebook.pageCount == 2 && !notebook.pageIDs.contains(page) && !notebook.canUndo)
        // As an import that fills a new notebook does.
        let (otherScratch, other, blank) = try await readyPage("put-in-replaced")
        _ = try await other.importScan([try Fixture.imageData(width: 40, height: 30)])
        other.deletePage(blank)
        #expect(!other.canUndo && other.pageCount == 1)
        withExtendedLifetime((scratch, otherScratch)) {}
    }

    // MARK: Copying

    private func copy(_ notebook: Notebook, _ page: PageID) async throws -> CopiedPage {
        let record = try #require(notebook.index.record(of: page))
        let held = try content(notebook, page)
        var assets: [String: Data] = [:]
        for asset in Set(held.layers.compactMap(\.payload.asset)) { assets[asset.fileName] = try await notebook.store.readAsset(asset) }
        return CopiedPage(source: notebook.notebookID, geometry: record.geometry, paper: record.paper, content: held.revision, assets: assets)
    }

    @Test("A copied page pastes after a page of its own notebook with everything on it, and one undo takes it out and a redo puts it back")
    func pastingInTheSameNotebook() async throws {
        let (scratch, notebook, page) = try await furnished("act-paste")
        try notebook.rotatePage(page, by: .clockwise)
        let copied = try await copy(notebook, page)
        let source = try content(notebook, page)
        let last = notebook.appendPage(after: page)

        let pasted = try await notebook.pastePage(copied, after: page)

        #expect(notebook.pageIDs == [page, pasted, last])
        let made = try content(notebook, pasted)
        #expect(notebook.index.record(of: pasted)?.geometry == notebook.index.record(of: page)?.geometry)
        #expect(notebook.paper(of: pasted) == .drawn(styled))
        #expect(made.ink.shape == source.ink.shape)
        #expect(Set(made.ink.strokes.map(\.id)).isDisjoint(with: source.ink.strokes.map(\.id)))
        // An arrow is on the copies of the shapes it was on.
        let copies = Dictionary(uniqueKeysWithValues: zip(source.layers.map(\.id), made.layers.map(\.id)))
        let wanted = source.layers.map { $0.joined(to: copies).payload }
        #expect(made.layers.map(\.payload) == wanted)
        #expect(Set(made.layers.map(\.id)).isDisjoint(with: source.layers.map(\.id)))
        await notebook.flush()
        let store = NotebookStore.at(scratch.notebookURL)
        for (id, held) in [(page, source), (pasted, made)] {
            #expect(try Ink(data: try #require(try await store.loadPage(id).inkArchive)) == held.ink)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.assetsURL.path).count == 2, "the assets are the ones it has")

        let index = notebook.index
        notebook.inkChanged(on: pasted, Ink())
        #expect(notebook.undo() == pasted)
        try await notebook.setPaper(.drawn(.grid), on: pasted)
        let regridded = notebook.index
        #expect(notebook.undo() != pasted, "a page that is gone is not one to go to")
        #expect(notebook.pageIDs == [page, last] && notebook.trash.isEmpty)
        await notebook.flush()
        #expect(try await store.load().index == notebook.index)
        #expect(notebook.redo() == pasted)
        #expect(notebook.index == regridded)
        #expect(notebook.index.pageIDs == index.pageIDs)
        #expect(try content(notebook, pasted).revision == made.revision)
        await notebook.flush()
        #expect(try Ink(data: try #require(try await store.loadPage(pasted).inkArchive)) == made.ink)
        #expect(try await store.loadPage(pasted).layers == made.layers)
    }

    @Test("A page pasted in another notebook brings its paper and its pictures with it, and one that lost a picture is refused whole")
    func pastingInAnotherNotebook() async throws {
        let (scratch, notebook, page) = try await furnished("act-paste-from")
        let (otherScratch, other, first) = try await readyPage("act-paste-to")
        let paper = try await notebook.storeImageAsset(try Fixture.imageData(width: 200, height: 100))
        let photo = try await notebook.addPage(at: .after(page), geometry: .letter, paper: .asset(.image(paper)))
        try notebook.insertLayer(Fixture.linkLayer(to: page), on: photo)
        let copied = CopiedPage(
            source: notebook.notebookID, geometry: try #require(notebook.index.record(of: photo)).geometry, paper: .image(paper),
            content: PageRevision(ink: Ink(), layers: try content(notebook, photo).layers), assets: [paper.fileName: try await notebook.store.readAsset(paper)])

        let pasted = try await other.pastePage(copied, after: first)
        let named = try #require(other.paper(of: pasted)?.asset)
        #expect(named != paper)
        #expect(try await other.store.readAsset(named) == notebook.store.readAsset(paper))
        guard case .link(let link)? = try content(other, pasted).layers.first?.payload else { Issue.record("no link"); return }
        #expect(link.target == .externalPage(notebook: notebook.notebookID, page: page))
        await other.flush()
        #expect(try await NotebookStore.at(otherScratch.notebookURL).load().pageFaults.isEmpty)

        let furnished = try await copy(notebook, page)
        let broken = CopiedPage(source: furnished.source, geometry: furnished.geometry, paper: furnished.paper, content: furnished.content, assets: [:])
        let pages = other.pageIDs
        await #expect(throws: FormatFault.self) { try await other.pastePage(broken, after: first) }
        #expect(other.pageIDs == pages)
        withExtendedLifetime(scratch) {}
    }

    @Test("Several pages duplicate together after the last of them, in the order they stand in, held or not, as one step")
    func duplicatingSeveral() async throws {
        let (scratch, notebook, first) = try await readyPage("act-duplicate-several")
        let second = notebook.appendPage(after: first), third = notebook.appendPage(after: second), last = notebook.appendPage(after: third)
        notebook.inkChanged(on: first, TestInk.drawing(strokes: 1))
        notebook.inkChanged(on: third, TestInk.drawing(strokes: 3))
        #expect(await notebook.close() == .clean)

        // Read from their files, all but the one being read.
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        let copies = try await again.duplicatePages([third, first])
        #expect(again.pageIDs == [first, second, third] + copies + [last])
        func strokes() async -> [Int?] {
            var counts: [Int?] = []
            for copy in copies { counts.append(await again.revision(of: copy)?.ink.strokes.count) }
            return counts
        }
        #expect(await strokes() == [1, 3])
        await again.flush()
        #expect(again.undo() == third && again.pageIDs == [first, second, third, last] && again.trash.isEmpty && !again.canUndo)
        #expect(again.redo() == copies[0] && again.pageIDs == [first, second, third] + copies + [last])
        #expect(await strokes() == [1, 3])
        #expect(await again.close() == .clean)
        #expect(try await NotebookStore.at(scratch.notebookURL).load().pageFaults.isEmpty)
        await #expect(throws: FormatFault.self) { try await again.duplicatePages([first, PageID()]) }
    }

    @Test("Several pages paste together, first, last or beside one, their shared picture written once, and one undo takes them all out")
    func pastingSeveral() async throws {
        let (scratch, notebook, page) = try await furnished("act-paste-several")
        let (otherScratch, other, first) = try await readyPage("act-paste-several-to")
        let paper = try await notebook.storeImageAsset(try Fixture.imageData(width: 200, height: 100))
        var copies = [try await copy(notebook, page)]
        for _ in 0..<2 {
            copies.append(CopiedPage(
                source: notebook.notebookID, geometry: .letter, paper: .image(paper), content: PageRevision(ink: TestInk.drawing(strokes: 2), layers: []),
                assets: [paper.fileName: try await notebook.store.readAsset(paper)]
            ))
        }

        let pasted = try await other.pastePages(copies, from: notebook.notebookID, at: .before(first))
        #expect(pasted.count == 3 && other.pageIDs == pasted + [first] && other.currentPageID == first)
        #expect(other.paper(of: pasted[1]) == other.paper(of: pasted[2]) && other.paper(of: pasted[1])?.asset != paper)
        await other.flush()
        #expect(try FileManager.default.contentsOfDirectory(atPath: otherScratch.assetsURL.path).count == copies[0].assets.count + 1)
        for (id, copied) in zip(pasted, copies) { #expect(await other.revision(of: id)?.ink.shape == copied.content.ink.shape) }

        other.undo()
        #expect(other.pageIDs == [first] && other.trash.isEmpty)
        await other.flush()
        #expect(try await NotebookStore.at(otherScratch.notebookURL).load().index.pageIDs == [first])
        #expect(other.redo() == pasted[0] && other.pageIDs == pasted + [first])
        for (id, copied) in zip(pasted, copies) { #expect(await other.revision(of: id)?.ink.shape == copied.content.ink.shape) }
        other.undo()
        // Beside a page that has gone, they come back last.
        let next = other.appendPage(after: first)
        let more = try await other.pastePages(Array(copies[1...]), from: notebook.notebookID, at: .before(next))
        #expect(other.pageIDs == [first] + more + [next])
        other.undo()
        other.deletePage(next)
        other.redo()
        #expect(other.pageIDs == [first] + more)

        let broken = CopiedPage(source: notebook.notebookID, geometry: .letter, paper: .image(paper), content: PageRevision(ink: Ink(), layers: []), assets: [:])
        await #expect(throws: FormatFault.self) { try await other.pastePages([copies[0], broken], from: notebook.notebookID, at: .last) }
        await #expect(throws: FormatFault.self) { try await other.pastePages(copies, from: notebook.notebookID, at: .after(PageID())) }
        #expect(other.pageIDs == [first] + more, "all of them or none")
        await other.flush()
        #expect(try await NotebookStore.at(otherScratch.notebookURL).load().pageFaults.isEmpty)
        withExtendedLifetime(scratch) {}
    }
}
