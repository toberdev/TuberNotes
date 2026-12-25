import Foundation
import TNFormat
import TNModel
import TNNotebook
#if DEBUG
import TNCanvas
#endif

/// What a question about the notebook may draw: a page, as one picture.
/// The editor knows nothing of who is asked; the app hands the picture on.
extension EditorViewModel {
    /// A page the question can attach: its identity, its number as the
    /// person counts, and its size in points.
    package struct AskablePage: Equatable, Sendable {
        package let id: PageID
        package let number: Int
        package let geometry: PageGeometry
    }

    /// The page `offset` from the one on screen, if the notebook has it.
    package func askablePage(offset: Int = 0) -> AskablePage? {
        let position = currentPageIndex + offset
        let ids = notebook.pageIDs
        guard ids.indices.contains(position), let record = notebook.index.record(of: ids[position]) else { return nil }
        return AskablePage(id: ids[position], number: position + 1, geometry: record.geometry)
    }

    /// `page` as a PNG of `width` by `height` pixels, drawn from custody
    /// with unsaved ink, as an export is. An open text box commits first,
    /// for the reason an export commits it: the draft is the canvas's until
    /// the session ends (`Docs/Contract.md`, *An export or an insert commits
    /// an open text box first*). Nil when the page cannot be read.
    package func picture(of page: PageID, region: PageRect? = nil, width: Int, height: Int) async -> Data? {
        commitTextEditing()
        guard let record = notebook.index.record(of: page), let revision = await notebook.revision(of: page) else { return nil }
        // What tape hides is the person's to ask about.
        func lifted(_ layers: [Layer]) -> [Layer] { layers.lifting(Set(layers.map(\.id))) }
        return await notebook.renderer.snapshot(
            geometry: record.geometry, paper: record.paper, layers: lifted(revision.layers), ink: revision.ink, beside: revision.beside.mapping(lifted),
            region: region, width: width, height: height
        )
    }

    /// A picture of something the assistant made, onto the page on screen as
    /// an image from Insert goes on it, one undo step: in the clear part of
    /// the page where there is one, and otherwise where Insert puts an image,
    /// in the middle. False, with the refusal shown, when the page cannot
    /// take it.
    package func insertPicture(_ picture: Data, size: PixelSize) async -> Bool {
        commitTextEditing()
        let page = currentPageID
        var middle: PagePoint?
        if let geometry = notebook.index.record(of: page)?.geometry, let ground = await notebook.noteGround(of: page) {
            let fit = Notebook.importFit(of: size, in: geometry)
            middle = Notebook.clearPlace(
                width: Double(size.width) * fit, height: Double(size.height) * fit, in: geometry, avoiding: ground.content + ground.labels
            )
        }
        return await contentChange { () async throws(FormatFault) in
            try await notebook.importImage(picture, on: page, centredOn: middle)
        } != nil
    }

    /// A question about a lasso selection, as the editor holds it until the
    /// person puts it or sets it aside: the page, the part of it the question
    /// is about, and where the selection is in the window. `serial` makes
    /// the same selection asked twice two asks.
    package struct SelectionAsk: Equatable, Sendable, Identifiable {
        package let page: AskablePage
        package let region: PageRect
        package let frame: CGRect
        package let serial: UInt64
        package var id: UInt64 { serial }
    }

    /// How far around a selection its picture reaches, in points: enough to
    /// show what the writing sits in.
    static let selectionContext = 24.0

    /// The selection's Ask: its frame and some of the page around it, kept
    /// on the page.
    func askRequested(on page: PageID, about region: PageRect, at frame: CGRect) {
        guard let position = notebook.pageIDs.firstIndex(of: page), let record = notebook.index.record(of: page) else { return }
        let geometry = record.geometry
        let x0 = max(0, region.x - Self.selectionContext), y0 = max(0, region.y - Self.selectionContext)
        let x1 = min(geometry.width, region.x + region.width + Self.selectionContext)
        let y1 = min(geometry.height, region.y + region.height + Self.selectionContext)
        guard x1 > x0, y1 > y0 else { return }
        selectionAsk = SelectionAsk(
            page: AskablePage(id: page, number: position + 1, geometry: geometry),
            region: PageRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0),
            frame: frame,
            serial: (selectionAsk?.serial ?? 0) + 1
        )
    }

    /// Whether the question about the lasso on `page` is being worked on.
    package func showAsking(_ isWorking: Bool, on page: PageID) { binding.surface.showAsking(isWorking, on: page) }

    /// The question is put or set aside.
    package func dismissSelectionAsk() { selectionAsk = nil }

    #if DEBUG
    /// A launch hook's lasso round the ink on the page on screen, and its
    /// Ask chosen: the canvas's own path, from the frame up.
    package func poseSelectionAsk() {
        (canvasHost as? PagedCanvasController)?.poseSelection(.ask, on: currentPageID)
    }

    /// The same with Writing pressed.
    package func poseSelectionWriting() {
        (canvasHost as? PagedCanvasController)?.poseSelection(.writing, on: currentPageID)
    }
    #endif
}
