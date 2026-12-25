import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The zoom window in the app's own window: where the chrome has it stand,
/// and what gives way to it.
@Suite("The zoom window in the app", .serialized)
@MainActor
struct ZoomWindowAppTests {
    private func window(in view: UIView) -> ZoomWindowView? {
        (view as? ZoomWindowView) ?? view.subviews.lazy.compactMap(window(in:)).first
    }

    @Test("It stands along the foot in every window, beside a toolbar at a side and under one at the foot, and one floating panel is up at a time")
    func stands() async throws {
        let workspace = Workspace()
        let store = workspace.library.store, title = "Zoom \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let slot = workspace.toolbarSlot
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        // One window, turned and made narrower as a person does it.
        let shown = UIWindow(windowScene: scene)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        for size in [CGSize(width: 1194, height: 834), CGSize(width: 834, height: 1194), CGSize(width: 390, height: 844), CGSize(width: 1194, height: 834)] {
            shown.frame = CGRect(origin: .zero, size: size)
            shown.layoutIfNeeded()
            for place in ToolbarSlot.allCases {
                workspace.toolbarSlot = place
                #expect(!editor.showsZoomWindow)
                editor.setZoomWindow(out: true)
                let beside = GlassMetrics.editor.capsule + MacaronGlass.rowGap
                let left = 16 + (place == .leading ? beside : 0), right = size.width - 16 - (place == .trailing ? beside : 0)
                func frame() -> CGRect? { window(in: shown).map { $0.convert($0.bounds, to: shown) } }
                // Once the window has been laid out and it has come up.
                try? await waitUntil(.seconds(10)) {
                    frame().map { abs($0.minX - left) < 0.5 && abs($0.maxX - right) < 0.5 && $0.maxY <= size.height - 15 } == true
                }
                let stands = try #require(frame(), "\(size) \(place)")
                #expect(abs(stands.minX - left) < 1 && abs(stands.maxX - right) < 1, "\(size) \(place): \(stands)")
                #expect(stands.maxY <= size.height - 15 && stands.minY > size.height / 2, "\(size) \(place): \(stands)")
                // A toolbar at the foot stands over it: its own place is a
                // margin over the safe area, and that much higher.
                let foot = size.height - shown.safeAreaInsets.bottom - 16 - editor.zoomWindowLift
                #expect(abs(foot - (stands.minY - MacaronGlass.rowGap)) < 1, "\(size) \(place): \(foot) over \(stands)")
                editor.setZoomWindow(out: false)
                #expect(editor.zoomWindowLift == 0)
                try await waitUntil { window(in: shown) == nil }
            }
        }
        // Turned with it out, it goes where the window now has it.
        editor.setZoomWindow(out: true)
        workspace.toolbarSlot = slot
        shown.frame = CGRect(x: 0, y: 0, width: 834, height: 1194)
        shown.layoutIfNeeded()
        try await waitUntil {
            guard let view = window(in: shown) else { return false }
            let frame = view.convert(view.bounds, to: shown)
            return CGRect(x: 15, y: 834, width: 804, height: 345).contains(frame)
        }
        editor.setZoomWindow(out: false)

        editor.setZoomWindow(out: true)
        try await Task.sleep(for: .seconds(0.5))
        workspace.startFinding()
        try await waitUntil { !editor.showsZoomWindow }
        editor.setZoomWindow(out: true)
        try await waitUntil { workspace.find.notebook == nil }
        #expect(editor.showsZoomWindow)
        workspace.perform(.readOnly)
        #expect(!editor.showsZoomWindow)
        workspace.perform(.zoomWindow)
        workspace.perform(.readOnly)
        workspace.perform(.zoomWindow)
        #expect(!editor.isZoomWindowOut, "the key puts away what it brought out")
        shown.isHidden = true
        shown.rootViewController = nil
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }

    private func runtime(in controller: UIViewController?) -> PagedCanvasController? {
        (controller as? PagedCanvasController) ?? controller?.children.lazy.compactMap(runtime(in:)).first
    }

    /// Until nothing on the page has moved for a moment.
    private func atRest(_ canvas: PageCanvasController) async throws {
        var last = CGPoint(x: CGFloat.infinity, y: 0), still = 0
        try await waitUntil(.seconds(10)) {
            still = canvas.scrollView.contentOffset == last ? still + 1 : 0
            last = canvas.scrollView.contentOffset
            return still > 30
        }
    }

    /// 11-inch in both its ways, and a narrow window of it.
    private static let lying = CGSize(width: 1210, height: 834), standing = CGSize(width: 834, height: 1210), narrow = CGSize(width: 390, height: 1210)

    @Test("Turned, or made narrow and wide again, a page at its fit is where it rests, or as little up from it as shows the whole frame between the bars and the window", arguments: [
        ToolbarSlot.top, .bottom, .leading,
    ])
    func turns(_ slot: ToolbarSlot) async throws {
        let workspace = Workspace()
        let store = workspace.library.store, title = "Zoom \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", paper: .lined)
        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let before = workspace.toolbarSlot
        workspace.toolbarSlot = slot
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        shown.frame = CGRect(origin: .zero, size: Self.lying)
        shown.layoutIfNeeded()
        editor.setZoomWindow(out: true)
        try await waitUntil { self.runtime(in: shown.rootViewController)?.zoomWindow?.frame != nil }
        let runtime = try #require(self.runtime(in: shown.rootViewController)), window = try #require(runtime.zoomWindow)
        let page = try #require(window.page), canvas = try #require(runtime.canvases[page])
        let lines = try #require(runtime.descriptor(of: page)?.writing), sheet = try #require(runtime.descriptor(of: page)).geometry.rect
        let count = ((sheet.maxY - lines.first) / lines.spacing).rounded(.down)
        for line in [0, 2, (count / 2).rounded(), count - 1] {
            // Onto the line by a finger, which scrolls the page to it.
            let y = lines.first + line * lines.spacing
            let place = try #require(runtime.placeOnGlass(of: page)), frame = try #require(window.frame).rect
            let from = CGPoint(x: place.origin.x + frame.midX * place.zoom, y: place.origin.y + frame.midY * place.zoom)
            window.land(1, at: from, time: 0)
            window.move(1, to: CGPoint(x: from.x + 10, y: from.y + (y - frame.minY - frame.height * ZoomPaper.lineAt) * place.zoom))
            window.lift(1, at: from)
            try await atRest(canvas)
            for size in [Self.standing, Self.lying, Self.narrow, Self.standing, Self.narrow, Self.lying] {
                shown.frame.size = size
                shown.layoutIfNeeded()
                try await waitUntil { runtime.view.bounds.size == size && runtime.zoomWindowPlace.map { abs($0.maxX - size.width) < 80 && abs($0.maxY - size.height) < 60 } == true }
                try await atRest(canvas)
                let area = CanvasRoom.open(size, insets: canvas.chromeInsets, foot: size.height - window.view.frame.minY)
                let now = canvas.scrollView.contentOffset.y, rest = -canvas.scrollView.contentInset.top
                let at = canvas.pageView.convert(try #require(window.frame).rect, to: runtime.view), atRest = at.offsetBy(dx: 0, dy: now - rest)
                let said: Comment = "\(slot), line \(Int(line)) at \(size): \(at) in \(area), \(now - rest) up"
                #expect(at.minY >= area.minY - 1 && at.maxY <= area.maxY + 1, said)
                if atRest.minY >= area.minY, atRest.maxY <= area.maxY - 12 {
                    #expect(abs(now - rest) < 1, said)
                } else {
                    #expect(now - rest <= max(0, atRest.maxY - area.maxY) + 80, said)
                }
            }
        }
        shown.isHidden = true
        shown.rootViewController = nil
        workspace.toolbarSlot = before
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }

    /// The words on the card, once they are read, and where they are.
    private func words(in view: UIView) -> (text: String, frame: CGRect)? {
        if let field = view as? any UIView & UITextInput, let all = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument),
           let text = field.text(in: all), !text.isEmpty {
            return (text, field.convert(field.bounds, to: nil))
        }
        return view.subviews.lazy.compactMap(words(in:)).first
    }

    @Test("Writing, from the toolbar of a lasso made in the window: the card comes up as the window goes, beside the writing where the page comes to rest, and does there all it does; the window put out again has the card go", arguments: [
        ToolbarSlot.top, .bottom,
    ])
    func writing(_ slot: ToolbarSlot) async throws {
        let workspace = Workspace()
        let store = workspace.library.store, title = "Zoom \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", paper: .lined)
        guard case .opened(let notebook) = await workspace.library.checkout(made.id) else { Issue.record("not opened"); return }
        let first = notebook.pageIDs[0]
        notebook.windowChanged(to: [first])
        try await waitUntil { notebook.state(of: first)?.content != nil }
        // Near the page's foot, for which the page comes up from its rest.
        notebook.inkChanged(on: first, HandwrittenSamples.page(["comes back again"], at: CGPoint(x: 90, y: 690)))
        #expect(await notebook.close() == .clean)
        workspace.library.release(made.id)

        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let before = workspace.toolbarSlot
        workspace.toolbarSlot = slot
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        editor.selectLasso()
        var moved: CGFloat = 0
        for size in [Self.standing, Self.lying, Self.narrow, Self.standing] {
            shown.frame = CGRect(origin: .zero, size: size)
            shown.layoutIfNeeded()
            try await waitUntil { self.runtime(in: shown.rootViewController)?.view.bounds.size == size }
            let runtime = try #require(self.runtime(in: shown.rootViewController))
            editor.setZoomWindow(out: true)
            try await waitUntil { runtime.zoomWindow?.frame != nil && runtime.zoomWindow?.isOut == true && runtime.zoomWindow?.closeUp != nil && editor.handwriting == nil }
            let zoom = try #require(runtime.zoomWindow), page = try #require(zoom.page), canvas = try #require(runtime.canvases[page])
            try await waitUntil { !canvas.ink.strokes.isEmpty }
            let ink = canvas.ink.strokes.reduce(CGRect.null) { $0.union($1.bounds) }
            // Onto the writing by a finger, which scrolls the page to it.
            let place = try #require(runtime.placeOnGlass(of: page)), frame = try #require(zoom.frame).rect
            let from = CGPoint(x: place.origin.x + frame.midX * place.zoom, y: place.origin.y + frame.midY * place.zoom)
            zoom.land(1, at: from, time: 0)
            zoom.move(1, to: CGPoint(x: from.x + (ink.midX - frame.midX) * place.zoom, y: from.y + (ink.midY - frame.midY) * place.zoom))
            zoom.lift(1, at: from)
            try await atRest(canvas)
            let up = canvas.scrollView.contentOffset.y

            canvas.pencilLands(inZoomWindow: true)
            canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
            canvas.pencilLeft()
            let bar = try #require(canvas.selectionBar)
            #expect(bar.isDescendant(of: try #require(canvas.closeUp)))
            try #require(bar.buttons.first { $0.accessibilityLabel == "Writing" }).sendActions(for: .primaryActionTriggered)
            #expect(!editor.isZoomWindowOut)
            try await waitUntil { window(in: shown) == nil && words(in: shown) != nil }
            try await atRest(canvas)
            moved = max(moved, abs(canvas.scrollView.contentOffset.y - up))

            let card = try #require(editor.handwriting), now = try #require(canvas.selectionBar), said: Comment = "\(slot) \(size)"
            guard case .strokes(let lasso) = canvas.phase else { Issue.record("not selected, \(slot) \(size)"); return }
            #expect(now.isDescendant(of: canvas.view) && now.isWritingUp, said)
            let around = canvas.pageView.convert(lasso.regionOnPage, to: runtime.view), over = now.convert(now.bounds, to: runtime.view)
            for (told, real) in [(card.around, around), (card.bar, over)] {
                #expect(abs(told.minX - real.minX) < 1 && abs(told.minY - real.minY) < 1 && abs(told.maxY - real.maxY) < 1, "\(slot) \(size): \(told), and it is at \(real)")
            }
            var field = CGRect.null
            try await waitUntil {
                let last = field
                field = words(in: shown)?.frame ?? .null
                return field == last
            }
            #expect(words(in: shown)?.text == card.words && !card.words.isEmpty, said)
            #expect(shown.bounds.contains(field) && !field.intersects(around) && !field.intersects(over), "\(slot) \(size): \(field) by \(around)")
        }
        #expect(moved > 100, "nowhere did the page come down under the card: \(moved)")

        let runtime = try #require(self.runtime(in: shown.rootViewController)), canvas = try #require(runtime.canvases[editor.currentPageID])
        func content() -> PageContent? { editor.notebook.state(of: editor.currentPageID)?.content }
        let was = try #require(content()?.ink.strokes)
        editor.useHandwriting(for: .straighten)
        try await waitUntil { canvas.selectionBar == nil }
        editor.finishHandwriting(keeping: true)
        #expect(content()?.ink.strokes.map(\.transform) != was.map(\.transform))
        editor.undo()
        #expect(content()?.ink.strokes == was)
        // Out again with the card up.
        canvas.selectStrokes(Set(was.map(\.id)))
        canvas.performSelectionAction(.writing)
        #expect(editor.handwriting != nil && canvas.selectionBar?.isWritingUp == true)
        editor.setZoomWindow(out: true)
        try await waitUntil { editor.handwriting == nil && window(in: shown) != nil }
        #expect(editor.isZoomWindowOut && canvas.selectionBar?.isWritingUp != true)
        // And typed, from the window.
        canvas.pencilLands(inZoomWindow: true)
        canvas.selectStrokes(Set(was.map(\.id)))
        canvas.pencilLeft()
        canvas.performSelectionAction(.writing)
        editor.useHandwriting(for: .text)
        try await waitUntil { words(in: shown) != nil }
        editor.typeHandwriting()
        #expect(content()?.ink.strokes.isEmpty == true && content()?.layers.count == 1 && editor.handwriting == nil)
        editor.undo()
        #expect(content()?.ink.strokes == was && content()?.layers.isEmpty == true)

        shown.isHidden = true
        shown.rootViewController = nil
        workspace.toolbarSlot = before
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }
}
