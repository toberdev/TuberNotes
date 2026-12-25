import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// The page actions as the document menu asks for them, over a recording
/// surface and a pasteboard of the test's own (`EditorPageActions.swift`).
@Suite("Editor: page actions")
@MainActor
struct EditorPageActionsTests {
    private func loaded(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorViewModel, UIPasteboard) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let board = UIPasteboard.withUniqueName()
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pasteboard: board)
        return (scratch, notebook, surface, editor, board)
    }

    @Test("A rotation says which way the page goes before its new shape, and an undo says the other way")
    func rotationIsSaidFirst() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-rotate")
        let page = notebook.pageIDs[0]

        editor.rotateCurrentPage(by: .clockwise)
        #expect(surface.rotations == [.clockwise])
        #expect(notebook.currentRecord.geometry == PageGeometry(width: 792, height: 612, rotation: .clockwise))
        #expect(editor.navigatorPages[0].geometry == notebook.currentRecord.geometry)
        #expect(editor.newPageGeometry == .letter, "a new page is the size the page had")

        editor.undo()
        #expect(surface.rotations == [.clockwise, .counterclockwise])
        #expect(notebook.index.record(of: page)?.geometry == .letter)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Nothing is done to a page a Pencil is on")
    func aPencilHasThePage() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-pencil")
        let page = notebook.pageIDs[0]
        editor.addPage(after: page)
        editor.binding.inkChanged(on: page, TestInk.drawing(strokes: 2))
        let before = notebook.index
        surface.isStrokeInFlight = true

        editor.rotateCurrentPage(by: .half)
        editor.clearCurrentPage()
        editor.moveCurrentPageToTrash()

        #expect(notebook.index == before && notebook.state(of: page)?.content?.ink.strokes.count == 2)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Clearing a page takes the words just typed with everything else, and undo brings them back")
    func clearingCommitsFirst() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-clear")
        let page = notebook.pageIDs[0]
        editor.binding.inkChanged(on: page, TestInk.drawing(strokes: 2))
        #expect(editor.currentItemCounts == [.pen: 2])

        editor.clearCurrentPage()
        #expect(editor.currentItemCounts.isEmpty && editor.lastContentError == nil)
        #expect(surface.calls.contains(.commitTextEditing))
        editor.undo()
        #expect(editor.currentItemCounts == [.pen: 2])
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A page in the trash is listed there, and restoring it takes the reader to it")
    func trashIsMirrored() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-trash")
        let first = notebook.pageIDs[0]
        editor.addPage(after: first)
        #expect(editor.trashedPages.isEmpty && editor.canTrashPages)

        editor.movePageToTrash(first)
        #expect(editor.trashedPages.map(\.id) == [first])
        #expect(editor.navigatorPages.map(\.id) == notebook.pageIDs && editor.pageCount == 1)

        editor.restorePage(first)
        #expect(editor.trashedPages.isEmpty)
        #expect(notebook.pageIDs.first == first)
        #expect(surface.calls.last == .scroll(first))
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Restore all puts every page back where it was")
    func restoringAll() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-restore-all")
        for _ in 0..<4 { editor.addPage(after: notebook.pageIDs[0]) }
        let pages = notebook.pageIDs
        for page in [pages[1], pages[2], pages[4]] { editor.movePageToTrash(page) }
        #expect(notebook.pageIDs == [pages[0], pages[3]])
        editor.restoreAllPages()
        #expect(notebook.pageIDs == pages && editor.trashedPages.isEmpty && editor.lastContentError == nil)
        #expect(surface.calls.last == .scroll(pages[4]))
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Several photos as pages are in the order they were picked, before or after, and the reader goes to the first")
    func photosAsPages() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-photos")
        let first = notebook.pageIDs[0]
        let photos = try [(200, 100), (100, 100), (100, 200)].map { try Fixture.imageData(width: $0.0, height: $0.1) }
        await editor.addPages(.before, photos: photos)
        #expect(notebook.pageIDs.count == 4 && notebook.pageIDs.last == first && editor.lastContentError == nil)
        #expect(notebook.pageIDs.dropLast().map { notebook.index.record(of: $0)?.geometry.height } == [306, 612, 1224])
        #expect(surface.calls.last == .scroll(notebook.pageIDs[0]))
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A page is copied whole beside a picture of it, and pastes as a page after the one being read")
    func copyAndPaste() async throws {
        let (scratch, notebook, surface, editor, board) = try await loaded("page-copy")
        defer { UIPasteboard.remove(withName: board.name) }
        let page = notebook.pageIDs[0]
        let ink = TestInk.drawing(strokes: 3)
        editor.binding.inkChanged(on: page, ink)
        try await notebook.importImage(Fixture.imageData(width: 40, height: 30), on: page, centredOn: PagePoint(x: 300, y: 400))
        editor.rotateCurrentPage(by: .clockwise)
        #expect(!editor.canPastePage)

        await editor.copyCurrentPage()
        #expect(editor.lastContentError == nil && editor.canPastePage)
        let picture = try #require(board.data(forPasteboardType: UTType.png.identifier).flatMap(UIImage.init(data:)))
        #expect(picture.size.width > picture.size.height, "the picture is of the page as it lies")

        await editor.pastePage()
        let pasted = try #require(notebook.pageIDs.last)
        #expect(notebook.pageIDs == [page, pasted])
        #expect(surface.calls.last == .scroll(pasted))
        #expect(notebook.index.record(of: pasted)?.geometry == notebook.index.record(of: page)?.geometry)
        let source = try #require(notebook.state(of: page)?.content)
        let copy = try #require(notebook.state(of: pasted)?.content)
        #expect(copy.ink.shape == source.ink.shape && copy.layers.map(\.payload) == source.layers.map(\.payload))
        #expect(Set(copy.ink.strokes.map(\.id)).isDisjoint(with: source.ink.strokes.map(\.id)))

        editor.undo()
        #expect(notebook.pageIDs == [page], "one undo takes the pasted page out")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A page that is not the one being read is copied, rotated and pasted after, read from its files when it has to be")
    func fromAThumbnail() async throws {
        let scratch = try Scratch("page-thumbnail")
        let made = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let first = made.pageIDs[0]
        made.windowChanged(to: [first])
        try await waitUntil { made.state(of: first)?.content != nil }
        made.inkChanged(on: first, TestInk.drawing(strokes: 3))
        for _ in 0..<3 { made.appendPage() }
        _ = await made.close()

        let notebook = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        let (last, board) = (try #require(notebook.pageIDs.last), UIPasteboard.withUniqueName())
        defer { UIPasteboard.remove(withName: board.name) }
        notebook.windowChanged(to: [last])
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pasteboard: board)
        #expect(notebook.state(of: first)?.content == nil)

        await editor.copyPage(first)
        #expect(editor.lastContentError == nil && editor.canPastePage && notebook.state(of: first)?.content == nil, "and nothing is installed")
        await editor.pastePage(after: first)
        let pasted = notebook.pageIDs[1]
        #expect(notebook.pageIDs.count == 5 && notebook.state(of: pasted)?.content?.ink.strokes.count == 3)

        await editor.rotatePage(pasted, by: .clockwise)
        let was = try #require(notebook.index.record(of: first)).geometry, now = try #require(notebook.index.record(of: pasted)).geometry
        #expect(now.width == was.height && editor.lastContentError == nil)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A copied page that cannot be read is refused with a reason and adds nothing")
    func badCopiesAreRefused() async throws {
        let (scratch, notebook, _, editor, board) = try await loaded("page-copy-bad")
        defer { UIPasteboard.remove(withName: board.name) }
        board.setData(Data("not a page".utf8), forPasteboardType: Clipboard.pageType)
        await editor.pastePage()
        #expect(editor.lastContentError == .invalidWrite("the copied page can't be read"))
        #expect(notebook.pageCount == 1)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Lining up and the pull to add a page go down to the canvas with the rest of its environment")
    func preferencesReachTheCanvas() async throws {
        let (scratch, notebook, surface, editor, _) = try await loaded("page-preferences")
        #expect(surface.environments.last?.linesUp == true && surface.environments.last?.scrolling.pullsToAddPage == true)
        let told = surface.environments.count

        editor.apply(linesUp: false)
        #expect(surface.environments.last?.linesUp == false)
        editor.apply(linesUp: false)
        #expect(surface.environments.count == told + 1, "said once")
        editor.apply(scrolling: PageScrolling(direction: .horizontal, turning: .onePage, pullsToAddPage: false))
        #expect(surface.environments.last?.scrolling.pullsToAddPage == false && surface.environments.last?.linesUp == false)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }
}
