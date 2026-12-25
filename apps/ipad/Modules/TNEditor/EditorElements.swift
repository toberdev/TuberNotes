import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNNotebook

/// What is selected, waiting for a name to be saved under.
package struct ElementDraft: Sendable, Equatable, Identifiable {
    package let id = UUID()
    package let drawing: ElementDrawing

    /// What it is called until a person says.
    package var name: String { drawing.words ?? "" }
}

/// Elements: a selection on its way into the library, and one of the library's
/// on its way onto a page.
extension EditorViewModel {
    /// Asks for a name for what is selected on the page being read, as the
    /// selection's menu does.
    package func saveSelectionAsElement() { binding.surface.requestElement(on: currentPageID) }

    func draftElement(_ selection: CanvasSelection, on page: PageID) {
        guard let content = notebook.state(of: page)?.content else { return }
        let ids = Set(selection.layerIDs), layers = content.layers.filter { ids.contains($0.id) && $0.payload.kind != .note }
        guard let drawing = ElementDrawing(
            content.ink.taken(by: selection), layers, from: notebook.notebookID, scale: notebook.scaleOfElement(from: page)
        ) else {
            lastContentError = .invalidWrite("that can't be saved as an element")
            return
        }
        elementDraft = ElementDraft(drawing: drawing)
    }

    /// Its photos and PDFs, by file name. Nil when one can't be read, which
    /// is said.
    package func assets(of draft: ElementDraft) async -> [String: Data]? {
        var assets: [String: Data] = [:]
        for asset in Set(draft.drawing.layers.compactMap(\.payload.asset)) {
            do { assets[asset.fileName] = try await notebook.store.readAsset(asset) } catch {
                lastContentError = error
                return nil
            }
        }
        return assets
    }

    /// A copy of a saved element on the page being read, or where a drag let
    /// it go, selected. One undo takes it off.
    package func placeElement(_ drawing: ElementDrawing, assets: [String: Data], at place: PageSpot? = nil) async {
        guard !isReading, !binding.surface.isStrokeInFlight else { return }
        let page = place?.page ?? currentPageID
        let placed = await contentChange { () async throws(FormatFault) in
            try await notebook.placeElement(
                drawing, assets: assets, on: page, at: place?.point, shown: binding.surface.shownPart(of: page)
            ) { !notebook.isClosed && !binding.surface.isStrokeInFlight }
        }
        guard let placed else { return }
        if case .layer(let layer) = placed { lastInserted = layer }
        binding.surface.selectInserted(placed, on: page)
    }

    /// The page, and the place on it, at a point of the canvas's view.
    package func place(at point: CGPoint) -> PageSpot? { binding.surface.place(at: point) }

    package func savedElement(near place: CGRect) { say(.savedElement, at: place) }
}
