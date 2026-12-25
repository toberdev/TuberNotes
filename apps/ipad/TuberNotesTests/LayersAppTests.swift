import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Layers as the app has them: where the panel stands and what gives way to
/// it, and how it is laid out.
@Suite("App: Layers")
@MainActor
struct LayersAppTests {
    private func open(_ workspace: Workspace) async throws -> (TNLibrary.LibraryItem, EditorViewModel) {
        let title = "Layers \(UUID().uuidString.prefix(4))"
        let made = try await workspace.library.store.createNotebook(named: title, in: "", geometry: .letter, paper: .lined)
        let opened = await workspace.open(path: made.id, name: title), editor = try #require(opened)
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        return (made, editor)
    }

    private func leave(_ workspace: Workspace, _ made: TNLibrary.LibraryItem) async throws {
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        let store = workspace.library.store
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
    }

    private func runtime(in controller: UIViewController?) -> PagedCanvasController? {
        (controller as? PagedCanvasController) ?? controller?.children.lazy.compactMap(runtime(in:)).first
    }

    @Test("The panel stands beside the page or under it, gives way to what else floats, and is gone while the notebook is open to read; one row in the menus has it, and no whiteboard does")
    func stands() async throws {
        let workspace = Workspace(), (made, editor) = try await open(workspace)
        let slot = workspace.toolbarSlot
        workspace.toolbarSlot = .top
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene), wide = CGSize(width: 1194, height: 834)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        shown.frame = CGRect(origin: .zero, size: wide)
        shown.layoutIfNeeded()
        try await waitUntil { self.runtime(in: shown.rootViewController)?.canvases[editor.currentPageID] != nil }
        let runtime = try #require(self.runtime(in: shown.rootViewController)), canvas = try #require(runtime.canvases[editor.currentPageID])
        let without = canvas.chromeInsets
        func reach(_ what: String, _ isSo: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(15)
            while !isSo(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(isSo(), "\(what): insets \(canvas.chromeInsets), \(runtime.view.bounds.size)")
            try await Task.sleep(for: .milliseconds(100))
        }
        func isBeside() -> Bool { canvas.chromeInsets.right > without.right + LayersPanel.width - 1 }
        func isUnder() -> Bool { canvas.chromeInsets.bottom > without.bottom + 120 }

        #expect(MenuAction.layers.isOffered(in: workspace.moment(for: .layers)))
        #expect(!MenuAction.layers.isOffered(in: MenuAction.Moment(isWhiteboard: true, tabs: 1)))
        workspace.perform(.layers)
        try await reach("beside the page") { isBeside() && !isUnder() }
        shown.frame.size = CGSize(width: 390, height: 844)
        shown.layoutIfNeeded()
        try await reach("under it") { isUnder() && !isBeside() }
        shown.frame.size = wide
        shown.layoutIfNeeded()
        try await reach("beside it again") { isBeside() }
        // It stays while layers come and go and the page is written on.
        editor.editPlies(.add)
        editor.editPlies(.add)
        commitStroke(on: canvas)
        #expect(editor.plies?.all.count == 3 && canvas.ink.strokes.count == 1 && editor.layerWrittenOn == "Layer 3")
        try await reach("still") { isBeside() }
        workspace.perform(.readOnly)
        try await reach("gone while it is only read") { !isBeside() }
        #expect(!MenuAction.layers.isOffered(in: workspace.moment(for: .layers)))
        workspace.perform(.readOnly)
        workspace.perform(.layers)
        try await reach("and back") { isBeside() }
        workspace.perform(.layers)
        try await reach("put away as it came") { !isBeside() }
        workspace.perform(.layers)
        try await reach("up") { isBeside() }
        workspace.startFinding()
        try await reach("away for Find") { !isBeside() }
        workspace.find.close()
        shown.isHidden = true
        shown.rootViewController = nil
        workspace.toolbarSlot = slot
        try await leave(workspace, made)
    }

    @Test("What is said of one: that it is written on, hidden, locked, and how far it is seen through; nothing of one that is only there")
    func status() {
        func says(_ ply: Ply, _ isWrittenOn: Bool = false) -> String? { LayersPanel.status(of: ply, isWrittenOn: isWrittenOn) }
        let id = PlyID()
        #expect(says(Ply(id: id, name: "A")) == nil && says(Ply(id: id, name: "A"), true) == "You're writing here")
        #expect(says(Ply(id: id, name: "A", isLocked: true)) == "Locked" && says(Ply(id: id, name: "A", seenThrough: 40)) == "40% see-through")
        #expect(says(Ply(id: id, name: "A", isHidden: true, isLocked: true, seenThrough: 5)) == "Hidden, locked, 5% see-through")
    }

    @Test("The panel and what is off its dots are whole at every size, with one, with four that say much, and with twelve", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func laidOut(_ typeSize: DynamicTypeSize) async throws {
        let dark = Theme.presets.first { $0.theme.invertsMix }?.theme, night = try #require(dark)
        let workspace = Workspace(), (made, editor) = try await open(workspace)
        for count in [1, 4, 12] {
            while (editor.plies?.all.count ?? 0) < count { editor.editPlies(.add) }
            if count == 4 {
                let ids = try #require(editor.plies).all.map(\.id)
                editor.editPlies(.name(ids[0], "The first drawing of the heart, from the lecture on Tuesday"))
                editor.editPlies(.seeThrough(ids[3], 40))
                editor.editPlies(.hide(ids[1], true))
                editor.editPlies(.lock(ids[1], true))
                editor.editPlies(.seeThrough(ids[1], 35))
            }
            for size in [CGSize(width: LayersPanel.width, height: 720), CGSize(width: 366, height: 320), CGSize(width: 720, height: 320)] {
                let screen = try LaidOutScreen(
                    LayersPanel(editor: editor) {}.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top),
                    in: workspace, size: size, typeSize: typeSize, theme: size.height > 400 ? .slate : night
                )
                let faults = try await screen.faults(), labels = try await screen.elements().map(\.label)
                #expect(faults.isEmpty, "\(count) at \(size), \(typeSize): \(faults)")
                #expect(labels.contains("Add a layer") && labels.contains("Close"), "\(count) at \(size), \(typeSize): \(labels)")
                if count == 1, size.height > 400 { #expect(labels.contains("Layer 1") && labels.contains("Hide Layer 1") && labels.contains("More for Layer 1") && labels.contains { $0.hasPrefix("Paper") }, "\(labels)") }
                screen.close()
            }
            let plies = try #require(editor.plies)
            for height in [700.0, 420] {
                let screen = try LaidOutScreen(
                    LayerCard(editor: editor, plies: plies, ply: plies.all[0], rename: {}, close: {}).frame(maxHeight: .infinity, alignment: .top),
                    in: workspace, size: CGSize(width: LayerCard.width, height: height), typeSize: typeSize
                )
                // The system's own slider and switch.
                let faults = try await screen.faults { $0 == "See-through" || $0 == "Locked" }
                #expect(faults.isEmpty, "the card of \(count), \(typeSize): \(faults)")
                screen.close()
            }
        }
        // None of them can be written on, and that is said.
        for ply in try #require(editor.plies).all where ply.takesWriting { editor.editPlies(.lock(ply.id, true)) }
        #expect(editor.plies?.writtenOn == nil)
        let screen = try LaidOutScreen(LayersPanel(editor: editor) {}.frame(maxHeight: .infinity, alignment: .top), in: workspace, size: CGSize(width: LayersPanel.width, height: 2_400), typeSize: typeSize)
        let labels = try await screen.elements().map(\.label), faults = try await screen.faults()
        #expect(labels.contains { $0.hasPrefix("Every layer is hidden or locked") } && faults.isEmpty, "\(faults)")
        screen.close()
        try await leave(workspace, made)
    }
}
