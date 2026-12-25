import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// A notebook open to read only, tried at every door the editor has
/// (`Docs/Contract.md`, *A notebook open to read is not changed*).
@Suite("Read only")
@MainActor
struct ReadOnlyTests {
    /// Everything a notebook holds that an edit would move.
    private struct Held: Equatable {
        let index: NotebookIndex
        let pages: [PageID: PageRevision]
        let versions: [UInt64]
        let canUndo: Bool, canRedo: Bool
        let isTyping: Bool, isDirty: Bool

        @MainActor init(_ notebook: Notebook) {
            index = notebook.index
            pages = Dictionary(uniqueKeysWithValues: notebook.index.heldPageIDs.compactMap { page in
                notebook.state(of: page)?.content.map { (page, $0.revision) }
            })
            versions = notebook.index.heldPageIDs.map(notebook.contentVersion)
            canUndo = notebook.canUndo
            canRedo = notebook.canRedo
            isTyping = notebook.hasTextSession
            isDirty = notebook.isDirty
        }
    }

    @MainActor private struct Desk {
        let scratch: Scratch
        let notebook: Notebook
        let surface: RecordingSurface
        let editor: EditorViewModel
        let board: UIPasteboard
        let text: LayerID, image: LayerID, link: LayerID, note: LayerID, sticky: LayerID, shape: LayerID, table: LayerID
        let strokes: [StrokeID]
        let task: CanvasSelection
        var page: PageID { notebook.pageIDs[0] }
    }

    private static let tag = NoteTag(id: TagID(of: "exam"), name: "exam", color: .red)
    private static let box = PageRect(x: 100, y: 100, width: 100, height: 50)
    private static let arrow = ArrowLayer(from: ArrowEnd(at: PagePoint(x: 10, y: 10)), to: ArrowEnd(at: PagePoint(x: 90, y: 90)), ArrowLook())

    /// Two pages and one in the trash; on the first, ink and one of each
    /// thing that can be put on it, a bookmark, a side tab, a tag, and a step to undo and one to
    /// redo.
    private func desk(_ name: String) async throws -> Desk {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let trashed = notebook.appendPage()
        notebook.appendPage()
        try notebook.movePageToTrash(trashed)
        notebook.bookmark(page, titled: "Start")
        notebook.addSideTab(named: "Start", color: .blue, at: page)
        notebook.put(Self.tag, on: page)
        let words = TextRun(string: "read me", style: .body)
        let list = TextLayer(rect: PageRect(x: 100, y: 400, width: 200, height: 40), runs: [words], alignment: .leading, paragraphs: [.todo])
        let text = Layer(id: LayerID(), transform: .identity, payload: .text(list)), asset = AssetRef(id: AssetID(), format: .heic)
        let image = Layer(
            id: LayerID(), transform: .placing(sourceWidth: 40, sourceHeight: 40, at: (300, 300), scale: 1),
            payload: .image(ImageLayer(asset: asset, naturalSize: PixelSize(width: 40, height: 40)))
        )
        let link = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: Self.box, target: .internalPage(page))))
        let note = Layer(id: LayerID(), transform: .identity, payload: .note(NoteLayer(rect: Self.box, anchor: Self.box, text: "why")))
        try notebook.insertLayer(text, on: page)
        try await notebook.addLayer(image, assetData: photo(), on: page)
        try notebook.insertLayers([link, note], on: page)
        let sticky = try notebook.addSticky(StickyNote.colors[0], on: page, shown: nil)
        let shape = try notebook.addShape(.oval, ShapeLook(), on: page, shown: nil)
        let table = try notebook.addTable(rows: 2, columns: 2, on: page, shown: nil)
        let ink = TestInk.drawing(strokes: 2), written = PageTaskTests.line(2, at: 300, 600)
        notebook.inkChanged(on: page, Ink(strokes: written + ink.strokes))
        guard case .accepted(let task) = notebook.editSelection(on: page, .strokes(Set(written.map(\.id))), edit: .makeTask(eachLine: false)) else { throw CancellationError() }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 3))
        notebook.undo()
        await notebook.flush()
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let board = UIPasteboard.withUniqueName()
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pasteboard: board)
        editor.canvasHost.view.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        return Desk(
            scratch: scratch, notebook: notebook, surface: surface, editor: editor, board: board,
            text: text.id, image: image.id, link: link.id, note: note.id, sticky: sticky, shape: shape, table: table, strokes: ink.strokes.map(\.id), task: task
        )
    }

    private func photo() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
    }

    private func pdf() -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { $0.beginPage() }
    }

    // MARK: Kept on this device

    @Test("It is kept for the notebook on this device as it changes, and for no other, and nothing of it is in the notebook")
    func isKept() async throws {
        let scratch = try Scratch("read-only-kept")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        #expect(!notebook.isReading)
        await notebook.flush()
        let before = Held(notebook)
        notebook.setReading(true)
        #expect(Held(notebook) == before, "nothing to save")
        #expect(await notebook.close() == .clean)
        let store = notebook.store
        #expect(await store.readReading())
        let again = try await Notebook.open(store: store, schedule: fast)
        #expect(again.isReading)
        again.setReading(false)
        again.setReading(true)
        again.setReading(false)
        #expect(await again.close() == .clean)
        #expect(await !store.readReading(), "the last word stands")

        let space = try SpaceStore(base: scratch.root.appendingPathComponent("two"))
        let one = NotebookID(), other = NotebookID()
        try await space.setReading(true, one)
        #expect(await space.isReading(one))
        #expect(await !space.isReading(other))
        withExtendedLifetime(scratch) {}
    }

    @Test("The editor opens the way the notebook was left, and tells the canvas")
    func opensAsLeft() async throws {
        let scratch = try Scratch("read-only-opens")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        notebook.setReading(true)
        let surface = RecordingSurface()
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate)
        #expect(editor.isReading)
        #expect(surface.environments.last?.isReading == true)
        withExtendedLifetime(scratch) {}
    }

    // MARK: On and off

    @Test("On, the canvas is told, with no ruler and no pull to add a page; off, all of it is as it was")
    func onAndOff() async throws {
        let desk = try await desk("read-only-toggle"), editor = desk.editor
        editor.select(.ink(.brush))
        editor.setRuler(out: true)
        editor.setZoomWindow(out: true)
        let tool = editor.tool
        #expect(editor.canUndo && editor.canRedo)
        editor.setReading(true)
        var told = try #require(desk.surface.environments.last)
        #expect(told.isReading && !told.isRulerOut && told.zoomWindow == nil && !told.scrolling.pullsToAddPage)
        #expect(!editor.canUndo && !editor.canRedo)
        #expect(desk.surface.calls.contains(.commitTextEditing))
        editor.setReading(false)
        told = try #require(desk.surface.environments.last)
        #expect(!told.isReading && told.isRulerOut && told.zoomWindow != nil && told.scrolling.pullsToAddPage)
        #expect(editor.tool == tool && editor.canUndo && editor.canRedo)
        editor.undo()
        editor.redo()
        #expect(desk.notebook.state(of: desk.page)?.content?.ink.strokes.count == 5)
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("The zoom window comes and goes from its button, its key and its own Close, and only where there is room and something to write")
    func zoomWindow() async throws {
        let desk = try await desk("zoom-window"), editor = desk.editor, surface = desk.surface
        #expect(!editor.showsZoomWindow && editor.zoomWindowLift == 0 && surface.environments.last?.zoomWindow == nil)
        let place = CGRect(x: 16, y: 470, width: 1162, height: 348)
        editor.setZoomWindowPlace(place, lifting: 340)
        #expect(surface.zoomWindowPlaces.last == place)
        #expect(editor.zoomWindowLift == 0, "nothing makes room for one that is away")
        editor.setZoomWindow(out: true)
        #expect(editor.showsZoomWindow && editor.zoomWindowLift == 340)
        editor.apply(zoomWindow: ZoomWindowSetup(isRightToLeft: true, hand: .left))
        #expect(surface.environments.last?.zoomWindow == ZoomWindowSetup(isRightToLeft: true, hand: .left))

        // Its bar's thickness, for a tool that has one.
        editor.select(.ink(.ball))
        editor.zoomWindowWidthsRequested(at: CGRect(x: 1, y: 2, width: 44, height: 52))
        #expect(editor.zoomWindowWidths?.frame == CGRect(x: 1, y: 2, width: 44, height: 52))
        editor.dismissZoomWindowWidths()
        editor.selectLasso()
        editor.zoomWindowWidthsRequested(at: .zero)
        #expect(editor.zoomWindowWidths == nil)

        // The window shrinks to where there is none, and grows again.
        editor.setZoomWindowPlace(nil, lifting: 0)
        #expect(!editor.showsZoomWindow && !editor.canShowZoomWindow && surface.environments.last?.zoomWindow == nil)
        editor.setZoomWindowPlace(place, lifting: 340)
        #expect(editor.showsZoomWindow)

        editor.setReading(true)
        #expect(!editor.showsZoomWindow && editor.zoomWindowLift == 0)
        editor.setZoomWindow(out: false)
        editor.setZoomWindow(out: true)
        #expect(!editor.isZoomWindowOut, "not offered while it is read only")
        editor.setReading(false)
        #expect(!editor.showsZoomWindow)
        editor.setZoomWindow(out: true)
        editor.binding.zoomWindowPutAway()
        #expect(!editor.showsZoomWindow && surface.environments.last?.zoomWindow == nil)
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("It doesn't come on while the Pencil is on a page, and what was just typed is kept as it does")
    func finishesFirst() async throws {
        let desk = try await desk("read-only-finishes"), editor = desk.editor
        desk.surface.isStrokeInFlight = true
        editor.setReading(true)
        #expect(!editor.isReading && !desk.notebook.isReading)
        desk.surface.isStrokeInFlight = false

        let trash = desk.notebook.pageIDs.count
        editor.binding.textBoxRequested(on: desk.page, at: PagePoint(x: 60, y: 600), typing: .builtIn)
        try await waitUntil { desk.surface.openBox != nil }
        desk.surface.type("half a thought")
        editor.setReading(true)
        #expect(editor.isReading && !desk.notebook.hasTextSession)
        let words = desk.notebook.state(of: desk.page)?.content?.layers.contains { layer in
            if case .text(let text) = layer.payload { text.runs.map(\.string).joined() == "half a thought" } else { false }
        }
        #expect(words == true && desk.notebook.pageIDs.count == trash)
        withExtendedLifetime(desk.scratch) {}
    }

    private static func isRefused<Value>(_ result: Result<Value, EditorViewModel.WriteRefusal>) -> Bool {
        if case .failure(.openToRead) = result { true } else { false }
    }

    // MARK: The doors

    /// Every request the app can make of the editor that would change the
    /// notebook, by the control, key or gesture that makes it.
    private func doors(_ desk: Desk) throws -> [(String, @MainActor () async -> Void)] {
        let editor = desk.editor, binding = editor.binding, page = desk.page, second = desk.notebook.pageIDs[1]
        let trashed = try #require(editor.trashedPages.first?.id), tab = desk.notebook.index.tabs[0].id
        let picked = CanvasSelection.region(Set(desk.strokes), [desk.image])
        let drawn = try #require(desk.notebook.state(of: page)?.content?.layers.first { $0.id == desk.shape })
        let shape = StyledSelection(layer: drawn, isLow: false)
        let listed = try #require(desk.notebook.heldTasks[page]?.first { $0.id.written != nil })
        let photo = photo(), pdf = pdf()
        let address = try #require(WebAddress("https://example.com"))
        let editing = LinkEditing(page: page, layer: desk.link, target: .internalPage(page))
        return [
            ("undo", { editor.undo() }), ("redo", { editor.redo() }),
            ("two fingers", { binding.undoTapped(by: .zero) }),
            ("bookmark", { editor.toggleBookmark() }), ("name a bookmark", { editor.bookmark(second, titled: "Here") }),
            ("take a bookmark off", { editor.removeBookmark(page) }),
            ("add a side tab", {
                binding.pageBecameCurrent(second)
                editor.addSideTab(named: "Next", color: .red)
                binding.pageBecameCurrent(page)
            }),
            ("rename a side tab", { editor.renameSideTab(tab, to: "Later") }), ("recolor a side tab", { editor.recolorSideTab(tab, to: .green) }),
            ("move a side tab", {
                binding.pageBecameCurrent(second)
                editor.moveSideTabHere(tab)
                binding.pageBecameCurrent(page)
            }),
            ("delete a side tab", { editor.removeSideTab(tab) }),
            ("put a tag on", { editor.put(NoteTag(id: TagID(of: "lab"), name: "lab", color: .green)) }), ("take a tag off", { editor.take(Self.tag) }),
            ("rotate", { editor.rotateCurrentPage(by: .clockwise) }),
            ("clear", { editor.clearCurrentPage() }), ("delete items", { editor.deleteItems([.pen]) }),
            ("trash the page", { editor.moveCurrentPageToTrash() }), ("trash another", { editor.movePageToTrash(second) }),
            ("restore", { editor.restorePage(trashed) }), ("discard", { editor.discardPage(second) }),
            ("move a page", { editor.movePage(second, before: page) }), ("add a page after", { editor.addPage(after: page) }),
            ("add a page", { await editor.addPage(.after, template: .blank) }),
            ("a photo as a page", { await editor.addPages(.after, photos: [photo]) }),
            ("this page flattened", { await editor.addPageFlatteningCurrentPage(.after, size: .letter, orientation: .portrait) }),
            ("duplicate", { await editor.duplicatePage(page) }),
            ("template", { await editor.setTemplate(PageTemplate(.lined)) }),
            ("paper photo", { await editor.setPaper(photo: photo) }),
            ("photo", { await editor.importImage(photo) }), ("PDF", { await editor.importPDF(pdf) }), ("scan", { await editor.importScan([photo]) }),
            ("page link", { await editor.addLink(to: .internalPage(second)) }), ("web link", { await editor.addLink(to: address, saying: "x") }),
            ("retarget", { editor.retarget(editing, to: .internalPage(second)) }), ("remove a link", { editor.remove(editing) }),
            ("replace a link", { await editor.replace(editing, with: address, saying: "x") }),
            ("date", { editor.insertDate(DateStamp.allCases[0]) }),
            ("paste a page", { await editor.pastePage() }),
            ("paste words", { desk.board.string = "words"; binding.pasteRequested(on: page, at: PagePoint(x: 100, y: 100)) }),
            ("paste a photo", { desk.board.image = UIImage(data: photo); binding.pasteRequested(on: page, at: PagePoint(x: 100, y: 100)) }),
            ("cut", { binding.copyBeforeCut(on: page, picked) { _ = binding.selectionEdited(on: page, picked, edit: .delete) } }),
            ("move a selection", { _ = binding.selectionEdited(on: page, picked, edit: .transform(PageSpaceTransform(a: 1, b: 0, c: 0, d: 1, tx: 9, ty: 9))) }),
            ("delete a selection", { _ = binding.selectionEdited(on: page, picked, edit: .delete) }),
            ("color a selection", { _ = binding.selectionEdited(on: page, picked, edit: .recolor(RGBA8(red: 200, green: 0, blue: 0, alpha: 255))) }),
            ("move a photo", { _ = binding.layerTransformed(on: page, layer: desk.image, to: .placing(sourceWidth: 40, sourceHeight: 40, at: (1, 1), scale: 2)) }),
            ("move a box", { _ = binding.layerMoved(on: page, layer: desk.text, to: PagePoint(x: 1, y: 1)) }),
            ("delete a photo", { binding.layerDeleteRequested(on: page, layer: desk.image) }),
            ("a sticky note", { editor.insertSticky() }), ("fold a note", { binding.stickyFolded(on: page, layer: desk.sticky, isFolded: true) }),
            ("type on a note", { binding.textEditRequested(on: page, layer: desk.sticky) }),
            ("a table", { editor.insertTable(rows: 2, columns: 2) }), ("a row", { _ = binding.tableEdited(on: page, layer: desk.table, .addRow(at: 0)) }),
            ("type in a cell", {
                guard let table = desk.notebook.state(of: page)?.content?.layers.first(where: { $0.id == desk.table })?.table else { return }
                binding.cellTyped(on: page, layer: desk.table, table.cell(0, 0))
            }),
            ("color a note", { _ = binding.selectionEdited(on: page, .layer(desk.sticky), edit: .recolor(StickyNote.colors[2])) }),
            ("a shape", { editor.insertShape(.star) }), ("an arrow", { editor.insertArrow() }),
            ("an element", { await editor.placeElement(ElementDrawing(ink: Ink(strokes: [TestInk.line(from: .zero, to: CGPoint(x: 40, y: 0), width: 2)]), layers: []), assets: [:]) }),
            ("a flashcard", {
                editor.draftCard(.region([], [desk.text]), on: page)
                #expect(editor.cardDraft != nil, "it only reads the page")
                editor.cardDraft = nil
            }),
            ("draw an arrow", { _ = binding.arrowDrawn(on: page, .new(Self.arrow)) }), ("type in a shape", { binding.textEditRequested(on: page, layer: desk.shape) }),
            ("fill a shape", {
                binding.styledSelected(on: page, shape)
                editor.restyle(.fill(nil))
            }),
            ("a layer", { editor.editPlies(.add) }), ("name a layer", { editor.editPlies(.name(PlyID(ownOf: page), "Drawing")) }),
            ("hide a layer", { editor.editPlies(.hide(PlyID(ownOf: page), true)) }), ("lock a layer", { editor.editPlies(.lock(PlyID(ownOf: page), true)) }),
            ("see through a layer", { editor.editPlies(.seeThrough(PlyID(ownOf: page), 40)) }),
            ("move to a layer", {
                editor.editPlies(.add)
                editor.write(on: PlyID(ownOf: page))
                if let ply = binding.pliesRequested(on: page).first { _ = binding.plyMoveRequested(on: page, picked, to: ply.id) }
            }),
            ("My notes", { binding.asideChanged(beside: page, Ink(strokes: [TestInk.line(from: .zero, to: CGPoint(x: 40, y: 0), width: 2)])) }),
            ("tape", { _ = binding.tapeLaid(on: page, over: Self.box, color: TapeLayer.colors[0]) }),
            ("lock a photo", { binding.layerLockRequested(on: page, layer: desk.image, locked: true) }),
            ("keep a note", { binding.noteKeepRequested(on: page, layer: desk.note) }),
            ("type on the page", { binding.textBoxRequested(on: page, at: PagePoint(x: 10, y: 700), typing: .builtIn) }),
            ("type in a box", { binding.textEditRequested(on: page, layer: desk.text) }),
            ("tick", { binding.textTickRequested(on: page, layer: desk.text, cell: nil, paragraph: 0) }),
            ("make a task", { _ = binding.selectionEdited(on: page, picked, edit: .makeTask(eachLine: false)) }),
            ("tick tasks", { _ = binding.selectionEdited(on: page, desk.task, edit: .tick(true)) }),
            ("give a day", { _ = binding.selectionEdited(on: page, desk.task, edit: .due(TaskDay("2026-12-24"))) }),
            ("remove a task", { _ = binding.selectionEdited(on: page, desk.task, edit: .unmakeTask) }),
            ("tick a circle", { binding.taskTickRequested(on: page, task: listed.id.written!) }),
            ("tick from the list", { _ = await editor.tick(listed, true) }),
            ("pull past the end", { binding.boundaryReached(.end, seq: ReportSeq(7)) }),
            ("pull past the start", { binding.boundaryReached(.start, seq: ReportSeq(8)) }),
            ("remove a background", { binding.imageBackgroundRemovalRequested(on: page, layer: desk.image, placement: .identity) }),
            ("crop a photo", { binding.imageCropRequested(on: page, layer: desk.image, placement: .identity) }),
            ("the assistant's text", { #expect(Self.isRefused(await editor.write("words", on: page))) }),
            ("the assistant's page", { #expect(Self.isRefused(await editor.addPage(after: page, holding: "words"))) }),
            ("the assistant's notes", { #expect(editor.placeNotes([NoteLayer(rect: Self.box, anchor: Self.box, text: "no")], on: page) == nil) }),
            ("the assistant's picture", { #expect(await !editor.insertPicture(photo, size: PixelSize(width: 20, height: 20))) }),
            ("keep the notes", { #expect(!editor.keepNotes([desk.note], on: page)) }),
            ("dismiss a note", { #expect(!editor.dismissNote(desk.note, on: page)) }),
            ("clear the notes", { editor.clearNotes(on: page) }),
            ("squeeze", {
                editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: .zero, setup: .test)
                editor.pencilSqueezeEnded(writing: .lasso, effect: .wheel, system: .ignore, at: .zero, setup: .test)
            }),
            ("double tap undoes", { editor.perform(.undo, system: .ignore, setup: .test) }),
            ("hold still", { editor.pencilHeldStill(at: .zero, effect: .wheel, setup: .test) }),
        ]
    }

    @Test("Nothing gets in by any door, nothing complains, and every pull is answered")
    func everyDoor() async throws {
        let desk = try await desk("read-only-doors"), editor = desk.editor
        await editor.copyCurrentPage()
        #expect(editor.canPastePage, "a page is still copied")
        let doors = try doors(desk)
        editor.setReading(true)
        let held = Held(desk.notebook), tool = editor.tool
        for (name, open) in doors {
            await open()
            await Task.yield()
            #expect(Held(desk.notebook) == held, "\(name)")
            #expect(editor.lastContentError == nil, "\(name)")
        }
        #expect(editor.tool == tool)
        #expect(editor.wheel == nil && desk.surface.rings.isEmpty && desk.surface.temporaryTool == nil)
        #expect(!editor.isPhotoLifted && editor.tapNote == nil && !desk.notebook.hasTextSession)
        let answered = desk.surface.calls.compactMap { call -> ReportSeq? in
            if case .setPages(_, _, let answering) = call { answering } else { nil }
        }
        #expect(answered == [ReportSeq(7), ReportSeq(8)])
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("The same doors are open when it is off, so the test before this one tries real ones")
    func theDoorsWork() async throws {
        for index in 0..<(try await doors(desk("read-only-count"))).count {
            let desk = try await desk("read-only-open-\(index)")
            await desk.editor.copyCurrentPage()
            let (name, open) = try doors(desk)[index]
            // These change nothing by themselves, or say so when they do.
            guard !["squeeze", "hold still", "remove a background", "crop a photo", "paper photo", "cut", "a flashcard"].contains(name), !name.hasPrefix("the assistant's"),
                  !name.hasPrefix("keep the"), !name.hasPrefix("dismiss") else { continue }
            let held = Held(desk.notebook)
            await open()
            let deadline = ContinuousClock.now + .seconds(3)
            while Held(desk.notebook) == held, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            #expect(Held(desk.notebook) != held, "\(name)")
            withExtendedLifetime(desk.scratch) {}
        }
    }

    @Test("Tape is lifted and put back in it, one strip or all of a page's, which changes nothing it holds")
    func answers() async throws {
        let desk = try await desk("read-only-answers"), notebook = desk.notebook, page = desk.page, binding = desk.editor.binding
        let strips = Set([try notebook.layTape(TapeLayer.colors[0], over: Self.box, on: page), try notebook.layTape(TapeLayer.colors[1], over: Self.box, on: page)])
        await notebook.flush()
        desk.editor.setReading(true)
        let held = Held(notebook)
        binding.tapesLifted(on: page, layers: [strips.first!], isLifted: true)
        #expect(notebook.liftedTapes == [strips.first!] && notebook.liftsTapes(on: page) == true)
        binding.tapesLifted(on: page, layers: strips, isLifted: true)
        #expect(notebook.liftedTapes == strips && notebook.liftsTapes(on: page) == false)
        binding.tapesLifted(on: page, layers: strips, isLifted: false)
        #expect(notebook.liftedTapes.isEmpty && Held(notebook) == held && !held.isDirty)
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("What reads still works: a page copied, one kept as a template, the pages turned, and their look")
    func whatReads() async throws {
        let desk = try await desk("read-only-reads"), editor = desk.editor
        editor.setReading(true)
        await editor.copyCurrentPage()
        #expect(editor.canPastePage && editor.lastContentError == nil)
        #expect(await editor.currentPageAsTemplate() != nil)
        #expect(editor.scroll(to: desk.notebook.pageIDs[1]))
        editor.setOwnAppearance(.dark)
        #expect(editor.appearance == .dark)
        withExtendedLifetime(desk.scratch) {}
    }

    // MARK: The notebook's own refusal

    @Test("The notebook refuses each edit that can say why, whoever asks")
    func theNotebookRefuses() async throws {
        let desk = try await desk("read-only-notebook"), notebook = desk.notebook, page = desk.page
        let copied = CopiedPage(source: NotebookID(), geometry: .letter, paper: .drawn(.blank), content: PageRevision(ink: Ink(), layers: []), assets: [:])
        notebook.setReading(true)
        let held = Held(notebook), photo = photo(), pdf = pdf()
        let edits: [(String, @MainActor () async throws -> Void)] = [
            ("insertLayer", { try notebook.insertLayer(textLayer("x"), on: page) }),
            ("addLayer", { try await notebook.addLayer(textLayer("x"), assetData: nil, on: page) }),
            ("insertLayers", { try notebook.insertLayers([textLayer("x")], on: page) }),
            ("importImage", { try await notebook.importImage(photo, on: page) }),
            ("importPDF", { _ = try await notebook.importPDF(pdf) }), ("importScan", { _ = try await notebook.importScan([photo]) }),
            ("importImageAsPaper", { try await notebook.importImageAsPaper(photo, on: page) }),
            ("storeImageAsset", { _ = try await notebook.storeImageAsset(photo) }), ("flatten", { _ = try await notebook.flatten(page) }),
            ("addPage", { _ = try await notebook.addPage(at: .last, geometry: .letter, paper: .drawn(.blank)) }),
            ("duplicatePage", { _ = try await notebook.duplicatePage(page) }), ("setPaper", { try await notebook.setPaper(.drawn(PageTemplate(.grid)), on: page) }),
            ("rotatePage", { try notebook.rotatePage(page, by: .half) }), ("deleteItems", { try notebook.deleteItems([.pen], on: page) }),
            ("movePageToTrash", { try notebook.movePageToTrash(page) }), ("restorePage", { try notebook.restorePage(notebook.trash[0].id) }),
            ("pastePage", { _ = try await notebook.pastePage(copied, after: page) }),
            ("pasteStrokes", { try notebook.pasteStrokes(TestInk.drawing(strokes: 1), on: page, centredOn: PagePoint(x: 9, y: 9)) }),
            ("pasteText", { try notebook.pasteText("x", style: .body, alignment: .leading, on: page, centredOn: PagePoint(x: 9, y: 9)) }),
            ("pasteSelection", {
                try await notebook.pasteSelection(
                    TestInk.drawing(strokes: 1), layers: [], assets: [:], from: NotebookID(), on: page, centredOn: PagePoint(x: 9, y: 9)
                ) { true }
            }),
            ("addSticky", { _ = try notebook.addSticky(StickyNote.colors[0], on: page, shown: nil) }),
            ("addTable", { _ = try notebook.addTable(rows: 2, columns: 2, on: page, shown: nil) }),
            ("addShape", { _ = try notebook.addShape(.star, ShapeLook(), on: page, shown: nil) }),
            ("addArrow", { _ = try notebook.addArrow(ArrowLook(), on: page, shown: nil) }),
            ("layTape", { try notebook.layTape(TapeLayer.colors[0], over: Self.box, on: page) }),
            ("editPlies", { try notebook.editPlies(.add, on: page) }), ("write", { _ = try notebook.write(on: PlyID(ownOf: page), of: page) }),
            ("move to a ply", { _ = try notebook.move(.strokes(Set(desk.strokes)), to: PlyID(), on: page) }),
            ("insertWords", { _ = try notebook.insertWords("x", typing: .builtIn, on: page, shown: nil) }),
            ("addLinkedText", { try notebook.addLinkedText("x", opening: "https://example.com", typing: .body, on: page) }),
            ("replaceLink", { try notebook.replaceLink(desk.link, on: page, with: "x", opening: "https://example.com", typing: .body) }),
        ]
        for (name, edit) in edits {
            await #expect(throws: (any Error).self, "\(name)") { try await edit() }
            #expect(Held(notebook) == held, "\(name)")
        }
        let outcomes: [(String, TransformOutcome)] = [
            ("transform", notebook.transformLayer(on: page, layer: desk.image, to: .identity)),
            ("move", notebook.moveRectLayer(on: page, layer: desk.text, to: PagePoint(x: 0, y: 0))),
            ("lock", notebook.setLayerLock(desk.image, on: page, locked: true)), ("delete", notebook.deleteLayer(desk.image, on: page)),
            ("retarget", notebook.retargetLink(desk.link, on: page, to: .internalPage(notebook.pageIDs[1]))),
            ("restyle", notebook.restyle(desk.shape, on: page, .fill(nil))),
            ("fold", notebook.foldSticky(desk.sticky, on: page, true)), ("table", notebook.editTable(desk.table, on: page, .header(false))),
            ("keep", notebook.keepNotes([desk.note], on: page, style: .body)),
        ]
        for (name, outcome) in outcomes { #expect(outcome == .refused(reason: Notebook.openToRead), "\(name)") }
        #expect(notebook.editSelection(on: page, .strokes(Set(desk.strokes)), edit: .delete) == .refused(reason: Notebook.openToRead))
        #expect(!notebook.makeRoom(for: Set(desk.strokes), in: desk.table, on: page))
        #expect(Held(notebook) == held)
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("An import that is still on its way when it comes on is refused as it lands, and says so")
    func landsLate() async throws {
        let scratch = try Scratch("read-only-late")
        let store = HeldAssetStore(try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: 1)))
        let notebook = try await Notebook.open(store: store, schedule: fast), page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate
        )
        await store.hold()
        let photo = photo(), pdf = pdf()
        let starts: [@MainActor () async -> Void] = [{ await editor.importPDF(pdf) }, { await editor.importImage(photo) }, { await editor.importScan([photo]) }]
        for (count, start) in starts.enumerated() {
            let importing = Task { await start() }
            while await store.gate.arrivals <= count { try await Task.sleep(for: .milliseconds(5)) }
            editor.setReading(true)
            let held = Held(notebook)
            await store.release()
            await importing.value
            #expect(Held(notebook) == held)
            #expect(editor.lastContentError != nil)
            editor.setReading(false)
            await store.hold()
        }
        await store.release()
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A whiteboard's too: its ground, its names and its boards stay")
    func whiteboard() async throws {
        let scratch = try Golden.copy("golden-read-only-board")
        let space = try SpaceStore(base: scratch.root)
        let package = WhiteboardPackage(space: space, whiteboardID: Golden.whiteboard)
        let notebook = try await Notebook.open(store: package, schedule: fast), board = notebook.currentPageID
        let editor = EditorViewModel(binding: EditorBinding(notebook: notebook, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate)
        editor.setReading(true)
        let held = Held(notebook)
        for ground in BoardGround.Kind.allCases { editor.setBoardGround(ground) }
        editor.addBoard()
        editor.nameBoard(board, "Mine")
        editor.deleteBoard(board)
        await editor.duplicateBoard(board)
        #expect(Held(notebook) == held && editor.lastContentError == nil)
        _ = await notebook.close()
        #expect(await package.readReading())
        #expect(await package.readView()?.currentPageID == board, "where it was left is beside it, as it was")
        withExtendedLifetime(scratch) {}
    }
}
