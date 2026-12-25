import Foundation
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// The app's own ways into a notebook that is open to read only: every row of
/// the menu bar, with its key, and Insert.
@Suite("Read only: the app")
@MainActor
struct ReadOnlyAppTests {
    @Test("No row of the menu bar and no key changes the notebook, Insert has nothing to offer, and its row turns it off")
    func menuBar() async throws {
        let workspace = Workspace(), store = workspace.library.store
        let title = "Read only \(UUID().uuidString.prefix(8))"
        let made = try await store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title))
        let notebook = editor.notebook
        try await waitUntil { notebook.state(of: editor.currentPageID)?.content != nil }
        editor.addPage(after: editor.currentPageID)
        editor.binding.inkChanged(on: editor.currentPageID, strokeDrawing(strokes: 2))
        await editor.copyCurrentPage()
        #expect(!workspace.insertRows(in: editor).isEmpty && workspace.holds(.readOnly) == false)

        workspace.perform(.readOnly)
        #expect(editor.isReading && workspace.isReading(editor.notebookID) && workspace.holds(.readOnly) == true)
        #expect(workspace.insertRows(in: editor).isEmpty)
        // Nothing here leaves the notebook or puts a panel up over it. A new
        // window is the system's, and takes the keyboard from every test after.
        let elsewhere: Set<MenuAction> = [.settings, .newWindow, .openInNewWindow, .newTab, .home, .closeTab, .nextTab, .previousTab, .share, .printPage, .saveTemplate, .customizeToolbar, .readOnly, .lock]
        let index = notebook.index, ink = notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count, tool = editor.tool
        for action in MenuBar.actions where !elsewhere.contains(action) {
            if case .appearance = action { continue }
            let options = (workspace.browser.options, workspace.savedEditorChrome)
            workspace.perform(action)
            await hop()
            #expect(notebook.index == index, "\(action)")
            workspace.browser.options = options.0
            workspace.app.arrangeEditor(options.1)
        }
        #expect(notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count == ink && editor.tool == tool && !editor.isRulerOut && !editor.isZoomWindowOut)

        workspace.perform(.readOnly)
        #expect(!editor.isReading)
        workspace.perform(.bookmark)
        #expect(notebook.index != index)
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }
}
