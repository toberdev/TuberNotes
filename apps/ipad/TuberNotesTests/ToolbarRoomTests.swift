import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The toolbar in a window with no room for all of it.
@Suite("The toolbar in a narrow window", .serialized)
@MainActor
struct ToolbarRoomTests {
    private func runs(in view: UIView) -> [UIScrollView] {
        let across = GlassMetrics.editor.control
        var found = view.subviews.flatMap(runs(in:))
        if let scroll = view as? UIScrollView {
            let size = scroll.bounds.size
            if abs(min(size.width, size.height) - across) < 0.5, max(size.width, size.height) > 250 { found.append(scroll) }
        }
        return found
    }

    @Test("It stays inside the window at every edge, scrolls to the rest of its controls, and shows the tool that is taken")
    func fits() async throws {
        let workspace = Workspace()
        let title = "Toolbar \(UUID().uuidString.prefix(4))"
        let made = try await workspace.library.store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let slot = workspace.toolbarSlot
        defer { workspace.toolbarSlot = slot }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        let size = CGSize(width: 390, height: 500)
        shown.frame = CGRect(origin: .zero, size: size)
        for place in ToolbarSlot.allCases {
            workspace.toolbarSlot = place
            editor.select(.ink(editor.lastPen))
            shown.layoutIfNeeded()
            func inside() -> UIScrollView? {
                runs(in: shown).first { run in
                    let frame = run.convert(run.bounds, to: shown)
                    return CGRect(origin: .zero, size: size).contains(frame) && (frame.width < frame.height) == place.isVertical
                }
            }
            try await waitUntil { inside() != nil }
            let run = try #require(inside(), "\(place)")
            func along(_ point: CGPoint) -> CGFloat { place.isVertical ? point.y : point.x }
            let end = place.isVertical ? run.contentSize.height - run.bounds.height : run.contentSize.width - run.bounds.width
            #expect(end > 1, "\(place)")
            // The pen is the first of them.
            try await waitUntil(.seconds(10)) { along(run.contentOffset) < 1 }
            // Scrolled to its end with another tool in hand, a pen taken from
            // the wheel or the keyboard brings its button back.
            editor.selectText()
            try await Task.sleep(for: .seconds(0.5))
            run.setContentOffset(place.isVertical ? CGPoint(x: 0, y: end) : CGPoint(x: end, y: 0), animated: false)
            try await Task.sleep(for: .seconds(0.2))
            editor.select(.ink(editor.lastPen))
            try await waitUntil(.seconds(10)) { along(run.contentOffset) < 1 }
        }
    }
}
