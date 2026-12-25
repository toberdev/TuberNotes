import CoreGraphics
import Foundation
import TNFormat
import TNModel

/// Putting a saved element on a page (`Docs/Contract.md`, *An element is a copy
/// to put down again*).
extension Notebook {
    /// The size and the scale something `width` by `height` as saved is put on
    /// `record` at: what it was, made smaller for a page it is too big for,
    /// and on a board as large on the screen as on a page.
    private func scaleForElement(width: Double, height: Double, on record: PageRecord) -> Double {
        guard !record.geometry.isBoard else { return 1 / camera(of: record.id).zoom }
        let edge = 16.0
        return min(1, (record.geometry.width - 2 * edge) / max(width, 1), (record.geometry.height - 2 * edge) / max(height, 1))
    }

    /// How much larger than on the page an element made of part of `page` is
    /// kept: a board's is the size it is on the screen.
    package func scaleOfElement(from page: PageID) -> Double {
        index.record(of: page)?.geometry.isBoard == true ? camera(of: page).zoom : 1
    }

    /// `drawing` on `page` as one step, above everything there, about `point`,
    /// or in the clear place nearest the middle of `shown`. Answers what it is
    /// there, to be selected.
    package func placeElement(
        _ drawing: ElementDrawing, assets: [String: Data], on page: PageID, at point: PagePoint?, shown: PageRect?, canCommit: @MainActor () -> Bool
    ) async throws(FormatFault) -> CanvasSelection {
        guard case .ready(let content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        let whole = drawing.box, scale = scaleForElement(width: whole.width, height: whole.height, on: record)
        guard let sized = scale == 1 ? drawing : drawing.moved(by: CGAffineTransform(scaleX: scale, y: scale)) else {
            throw .invalidWrite("it can't be made that size")
        }
        let (width, height) = (whole.width * scale, whole.height * scale)
        let origin = placeForNew(width: width, height: height, on: record, holding: content, at: point, shown: shown)
        let middle = PagePoint(x: origin.x + width / 2, y: origin.y + height / 2)
        // From no notebook: its photos are the library's, and are written here.
        return try await pasteSelection(
            sized.ink, layers: sized.layers, assets: assets, from: NotebookID(), on: page, centredOn: middle, canCommit: canCommit
        )
    }
}
