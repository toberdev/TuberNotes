import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The Elements panel and a shape's card in the app's own window: the room each
/// takes, and what gives way to them.
@Suite("Elements in the app", .serialized)
@MainActor
struct ElementsAppTests {
    private func runtime(in controller: UIViewController?) -> PagedCanvasController? {
        (controller as? PagedCanvasController) ?? controller?.children.lazy.compactMap(runtime(in:)).first
    }

    @Test("The panel stands beside the page or under it by the width there is, the page and the foot make room for it, and one floating panel is up at a time; a shape's card takes the foot while it is selected")
    func stands() async throws {
        let workspace = Workspace()
        let store = workspace.library.store, title = "Elements \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title)), slot = workspace.toolbarSlot
        workspace.toolbarSlot = .top
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene), wide = CGSize(width: 1194, height: 834)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        shown.frame = CGRect(origin: .zero, size: wide)
        shown.layoutIfNeeded()
        try await waitUntil { self.runtime(in: shown.rootViewController)?.canvases[editor.currentPageID] != nil }
        let runtime = try #require(self.runtime(in: shown.rootViewController)), canvas = try #require(runtime.canvases[editor.currentPageID])
        let without = canvas.chromeInsets
        /// Until it is so, or says what it was still waiting for.
        func reach(_ what: String, _ isSo: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(15)
            while !isSo(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(isSo(), "\(what): insets \(canvas.chromeInsets), foot \(editor.footCover), \(runtime.view.bounds.size)")
        }
        func isBeside() -> Bool { canvas.chromeInsets.right > without.right + ElementsPanel.Place.width }
        func isUnder() -> Bool { canvas.chromeInsets.bottom > without.bottom + 160 }
        func isAway() -> Bool { !isBeside() && !isUnder() && editor.footCover == 0 }

        workspace.perform(.insert(.elements))
        try await reach("beside the page") { isBeside() }
        #expect(!isUnder() && editor.footCover == 0)
        for size in [CGSize(width: 834, height: 1194), CGSize(width: 390, height: 844), CGSize(width: 834, height: 600)] {
            shown.frame.size = size
            shown.layoutIfNeeded()
            try await reach("under it at \(size)") { isUnder() && !isBeside() }
            #expect(editor.footCover > 160 && editor.footCover < 220, "one row, whatever is in it. \(size): \(editor.footCover)")
        }
        // The page moves as it opens and not again: every tab, a search and one
        // that finds nothing are as tall, and as tall as was allowed for.
        let ways: [(ElementsPanel.Tab, String?)] = [(.mine, nil), (.shapes, nil), (.stickies, nil), (.shapes, ""), (.shapes, "star"), (.mine, "zzz")]
        for (tab, query) in ways {
            for width in [374.0, 720] {
                let panel = ElementsPanel(editor: editor, place: .foot, tab: .constant(tab), query: .constant(query)) {}
                let height = UIHostingController(rootView: panel.environment(workspace)).sizeThatFits(in: CGSize(width: width, height: 1_000)).height
                #expect(abs(height - ElementsPanel.Place.height) < 1, "\(tab) \(query ?? "-") at \(width): \(height)")
            }
        }
        shown.frame.size = wide
        shown.layoutIfNeeded()
        try await reach("beside it again") { isBeside() }

        // What it puts on the page is selected, and leaves it up.
        editor.insertShape(.star)
        try await reach("selected") { canvas.selection != nil }
        #expect(editor.styled != nil && isBeside() && editor.hasSelection)
        editor.saveSelectionAsElement()
        #expect(editor.elementDraft?.drawing.layers.count == 1)
        editor.elementDraft = nil

        // One at a time, each way.
        editor.setZoomWindow(out: true)
        try await reach("away for the zoom window") { !isBeside() }
        #expect(editor.showsZoomWindow)
        workspace.perform(.insert(.elements))
        try await reach("back from it") { isBeside() }
        #expect(!editor.showsZoomWindow)
        workspace.startFinding()
        try await reach("away for Find") { !isBeside() }
        workspace.perform(.insert(.elements))
        try await reach("back from that") { isBeside() && workspace.find.notebook == nil }
        workspace.perform(.readOnly)
        try await reach("away to read") { isAway() }
        workspace.perform(.readOnly)

        // The card, in every window, and gone with the selection.
        canvas.performSelectionAction(.deselect)
        editor.insertShape(.oval)
        for size in [wide, CGSize(width: 834, height: 1194), CGSize(width: 390, height: 844)] {
            shown.frame.size = size
            shown.layoutIfNeeded()
            try await reach("the card at \(size)") { runtime.view.bounds.size == size && editor.styled != nil && (editor.styled?.isLow == true || editor.footCover > 80) }
            #expect(editor.footCover < 330, "\(size): \(editor.footCover)")
        }
        canvas.performSelectionAction(.deselect)
        try await reach("all away") { isAway() }

        shown.isHidden = true
        shown.rootViewController = nil
        workspace.toolbarSlot = slot
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }
}
