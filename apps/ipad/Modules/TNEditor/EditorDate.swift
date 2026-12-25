import Foundation
import TNFormat
import TNModel
import TNNotebook

/// The date and the time, from Insert: typed words like any others, in the
/// text tool's style.
extension EditorViewModel {
    /// The date written as `stamp` says, on the page being read, where it is
    /// clear, and selected so it can be moved. One undo takes it off.
    package func insertDate(_ stamp: DateStamp, at date: Date = .now) {
        guard !isWhiteboard, !isReading else { return }
        lastContentError = nil
        commitTextEditing()
        let page = currentPageID
        do {
            let layer = try notebook.insertWords(
                stamp.words(for: date), typing: palette.typing, on: page, shown: binding.surface.shownPart(of: page)
            )
            binding.drain()
            binding.surface.selectInserted(.layer(layer), on: page)
        } catch {
            lastContentError = error
            binding.drain()
        }
    }
}
