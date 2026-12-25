import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

@Suite("Insert's menu")
@MainActor
struct InsertMenuTests {
    @Test("Two groups: what comes in from outside, and what is put on the page")
    func rows() {
        #expect(InsertRow.groups(isWhiteboard: false, hasCamera: true, canScan: true, isRecording: false, hasAddPage: true)
            == [[.photo, .camera, .scan, .pdf, .record], [.elements, .table, .link, .date]])
        #expect(InsertRow.groups(isWhiteboard: false, hasCamera: false, canScan: false, isRecording: true, hasAddPage: true)
            == [[.photo, .pdf, .stopRecording], [.elements, .table, .link, .date]])
        #expect(InsertRow.groups(isWhiteboard: true, hasCamera: true, canScan: true, isRecording: false, hasAddPage: false)
            == [[.photo, .camera, .record], [.elements, .table, .link]], "a board has no pages, and takes no typed words yet")
    }

    /// The document menu has no Add page, and the panel with its place and
    /// templates is reached from nowhere else.
    @Test("Add page stays only where the bars have no Add page of their own")
    func addPage() {
        let layouts = EditorLayout.allCases.map { layout in
            InsertRow.groups(
                isWhiteboard: false, hasCamera: true, canScan: true, isRecording: false,
                hasAddPage: EditorArrangement.builtIn[layout].place(of: .addPage) != .tray
            ).joined().contains(.addPage)
        }
        #expect(zip(EditorLayout.allCases, layouts).allSatisfy { $0 == .topRow ? $1 : !$1 })
    }
}

@Suite("Insert's table")
@MainActor
struct TablePickerTests {
    @Test("The squares count from the first corner, hold at the last row and column a little past the edge, and are left by going well past it")
    func sizes() {
        let square = TablePicker.square, most = TablePicker.most
        #expect(square >= 44)
        #expect(TablePicker.size(at: CGPoint(x: 1, y: 1)) == .init(rows: 1, columns: 1))
        #expect(TablePicker.size(at: CGPoint(x: square * 2.5, y: square * 4.5)) == .init(rows: 5, columns: 3))
        #expect(TablePicker.size(at: CGPoint(x: -20, y: TablePicker.grid.height + 20)) == .init(rows: most.rows, columns: 1))
        #expect(TablePicker.size(at: CGPoint(x: TablePicker.grid.width + 60, y: 100)) == nil)
        #expect(TablePicker.Size(rows: 1, columns: 2).words == "1 row, 2 columns")
        #expect(most.rows <= TableLayer.mostRows && most.columns <= TableLayer.mostColumns)
    }

    @Test("It is all in the window at every size of words, on its side and in a third of the screen too")
    func fits() async throws {
        let library = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: library) }
        let notebook = try await Notebook.create(at: library, schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pages: .matchApp) { _ in }
        for size in [DynamicTypeSize.large, .accessibility5] {
            let whole = UIHostingController(rootView: TablePicker(editor: editor).dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 4_000, height: 4_000))
            // What a popover leaves of a window 390 wide, and of 11 inches on
            // its side under the bars.
            #expect(whole.width <= 390 - 20 && whole.height <= 834 - 200, "\(size): \(whole)")
        }
        #expect(await editor.close() == .clean)
    }
}
