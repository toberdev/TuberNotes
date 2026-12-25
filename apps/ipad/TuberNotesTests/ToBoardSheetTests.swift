import SwiftUI
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The dialog that makes a whiteboard of a notebook, and what comes of it in
/// the app.
@Suite("A notebook to a whiteboard, in the app", .serialized)
@MainActor
struct ToBoardSheetTests {
    private static func pages(_ count: Int, recordings: Int = 0) -> PagesToLayOut {
        PagesToLayOut(sizes: Array(repeating: CGSize(width: 612, height: 792), count: count), recordings: recordings)
    }

    @Test("It says how many pages go where, by the count, and what stays")
    func words() {
        #expect(ToBoardSheet.words(for: Self.pages(1), as: .row) == "The page goes on one board. Your notebook stays as it is.")
        #expect(ToBoardSheet.words(for: Self.pages(3), as: .row) == "The 3 pages go on one board. Your notebook stays as it is.")
        #expect(ToBoardSheet.words(for: Self.pages(300), as: .grid) == "The 300 pages go on 6 boards, up to 50 on each. Your notebook stays as it is.")
        #expect(ToBoardSheet.words(for: Self.pages(3, recordings: 1), as: .row).hasSuffix("stays as it is. Its recording stays there."))
        #expect(ToBoardSheet.words(for: Self.pages(3, recordings: 4), as: .row).hasSuffix("stays as it is. Its 4 recordings stay there."))
    }

    @Test("It fits a narrow window and the largest text, no taller than what it holds and its buttons 44 points tall")
    func fits() throws {
        let long = BoardRequest(id: NotebookID(), name: "Cell respiration and photosynthesis, lecture 4 of the spring term", folder: "", pages: Self.pages(300, recordings: 12))
        let short = BoardRequest(id: NotebookID(), name: "Notes", folder: "", pages: Self.pages(3))
        for request in [short, long] {
            for (width, size) in [(520, DynamicTypeSize.large), (390, .large), (390, .accessibility3), (320, .accessibility5), (520, .accessibility5)] {
                let sheet = ToBoardSheet(request: request) { _ in }.content.dynamicTypeSize(size).frame(width: CGFloat(width))
                let fitted = UIHostingController(rootView: sheet).sizeThatFits(in: CGSize(width: CGFloat(width), height: 4000))
                #expect(fitted.width <= CGFloat(width) + 0.5 && fitted.height > 150, "\(size) at \(width): \(fitted)")
                #expect(fitted.height < (size.isAccessibilitySize ? 1_100 : 330), "\(size) at \(width): \(fitted)")
            }
        }
        for size in [DynamicTypeSize.xSmall, .large, .accessibility5] {
            let button = UIHostingController(rootView: SheetButton(title: "Make whiteboard", icon: .whiteboard) {}.dynamicTypeSize(size))
            #expect(button.sizeThatFits(in: CGSize(width: 240, height: 400)).height >= 44)
        }
    }

    @Test("Asked for from an open notebook it has the last stroke, the whiteboard lands beside it under a name of its own and opens, and a second one gets a number")
    func made() async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "To board \(UUID().uuidString.prefix(4))"
        let folder = try await store.createFolder(named: title, in: "")
        let item = try await store.createNotebook(named: "Notes", in: folder.relativePath), id = try #require(item.notebookID)
        let editor = try #require(await workspace.open(path: item.relativePath, name: "Notes"))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        editor.notebook.inkChanged(on: editor.currentPageID, strokeDrawing(strokes: 3))

        await workspace.askForWhiteboard(from: id, at: item.relativePath, named: "Notes")
        let request = try #require(workspace.boardRequest)
        #expect(request.pages.sizes.count == 1 && request.folder == folder.relativePath && request.pages.recordings == 0)
        workspace.boardRequest = nil
        var made: [String] = []
        for name in ["Notes whiteboard", "Notes whiteboard (1)"] {
            workspace.makeWhiteboard(from: request, laidOut: .row)
            #expect(workspace.importing?.kind == .whiteboard && workspace.importing?.isOfOne == true)
            // Another, asked for meanwhile, is told to wait.
            await workspace.askForWhiteboard(from: id, at: item.relativePath, named: "Notes")
            #expect(workspace.boardRequest == nil && workspace.banner?.contains("still being made") == true)
            workspace.banner = nil
            try await waitUntil { workspace.importing == nil && (workspace.activeTabID != id || workspace.banner != nil) }
            #expect(workspace.activeTab?.name == name && workspace.banner == nil)
            let tab = try #require(workspace.activeTab), board = tab.editor.notebook
            #expect(tab.editor.isWhiteboard && LibraryPath.parent(of: tab.path) == folder.relativePath)
            try await waitUntil { board.state(of: board.pageIDs[0])?.content != nil }
            let content = try #require(board.state(of: board.pageIDs[0])?.content)
            #expect(content.ink.strokes.count == 3 && content.layers.count == 1 && content.layers[0].leaf != nil)
            made.append(tab.path)
            workspace.activeTabID = id
        }
        // Stopped, there is none.
        workspace.makeWhiteboard(from: request, laidOut: .row)
        workspace.stopImporting()
        try await waitUntil { workspace.importing == nil }
        #expect(try await store.list(folder: folder.relativePath).count == 3)

        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: folder.relativePath))
    }
}
