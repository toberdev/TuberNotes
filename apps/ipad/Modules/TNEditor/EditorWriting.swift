import Foundation
import TNModel
import TNNotebook

/// What the assistant writes on the person's pages once they have said it
/// may: words in a text box, as the text tool sets them, or a page to hold
/// them. The editor knows nothing of who wrote them, and each is undone as
/// the person's own is.
extension EditorViewModel {
    /// The page the person counts as `number`.
    package func askablePage(number: Int) -> AskablePage? { askablePage(offset: number - 1 - currentPageIndex) }

    /// Counts up each time what is on `page` changes while it is open, so a
    /// picture of it can be known to be as it is now.
    package func version(of page: PageID) -> UInt64 { notebook.contentVersion(of: page) }

    /// Why words did not go on a page.
    package enum WriteRefusal: Error, Equatable, Sendable {
        case noPage
        /// What is on the page leaves no room under it for the words.
        case noRoom
        case notReady
        /// The person has the notebook open to read only.
        case openToRead
    }

    /// In from the page's sides, and between the words and what is above
    /// them.
    private static let writingMargin = 48.0
    private static let writingGap = 24.0
    /// How wide the words are on a board, which has no sides: a page's width
    /// of them.
    private static let boardWriting = 520.0

    /// `words` in a text box under everything on `page`, as wide as its
    /// margins allow, as one undo step. The page is brought on screen, so
    /// the person sees them land.
    package func write(_ words: String, on page: PageID) async -> Result<Void, WriteRefusal> {
        guard !isReading else { return .failure(.openToRead) }
        commitTextEditing()
        guard let record = notebook.index.record(of: page) else { return .failure(.noPage) }
        guard await isReady(page) else { return .failure(.notReady) }
        let style = palette.text.style
        let runs = [TextRun(string: words, style: style)]
        let isBoard = record.geometry.isBoard
        let width = isBoard ? Self.boardWriting : record.geometry.width - 2 * Self.writingMargin
        let height = Double(TextTypesetting.size(of: runs, width: CGFloat(width)).height)
        guard let ground = await notebook.noteGround(of: page) else { return .failure(.notReady) }
        let there = ground.content + ground.labels
        let foot = there.map { $0.y + $0.height }.max()
        let edge = record.geometry.rect, centre = notebook.camera(of: page).centre
        let y = foot.map { $0 + Self.writingGap } ?? (isBoard ? centre.y - height / 2 : Self.writingMargin)
        guard y + height <= edge.maxY - Self.writingGap else { return .failure(.noRoom) }
        // On a board, in line with what is there, or in the middle of the
        // screen.
        let left = there.map(\.x).min() ?? centre.x - width / 2
        let x = isBoard ? min(max(left, edge.minX), edge.maxX - width) : Self.writingMargin
        let box = PageRect(x: x, y: y, width: width, height: height)
        let layer = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: box, runs: runs, alignment: .leading)))
        guard !isReading else { return .failure(.openToRead) }
        do {
            try notebook.insertLayers([layer], on: page)
        } catch {
            lastContentError = error
            return .failure(.notReady)
        }
        binding.drain()
        if isBoard {
            binding.surface.reveal(CGRect(x: box.x, y: box.y, width: box.width, height: box.height), on: page)
            _ = scroll(to: page)
        }
        return .success(())
    }

    /// A new page after `page`, on paper like it, holding `words`. The page
    /// stays if the words don't fit on it, since adding one isn't undone.
    package func addPage(after page: PageID, holding words: String) async -> Result<Int, WriteRefusal> {
        guard !isReading else { return .failure(.openToRead) }
        let before = Set(notebook.pageIDs)
        guard before.contains(page) else { return .failure(.noPage) }
        addPage(after: page)
        guard let index = notebook.pageIDs.firstIndex(where: { !before.contains($0) }) else { return .failure(.notReady) }
        if !words.isEmpty, case .failure(let refusal) = await write(words, on: notebook.pageIDs[index]) { return .failure(refusal) }
        return .success(index + 1)
    }

    /// Whether `page` can be written on, once it has been brought near the
    /// screen. A page is read in a few milliseconds; one that has not come
    /// in three seconds is not coming.
    private func isReady(_ page: PageID) async -> Bool {
        if notebook.state(of: page)?.content != nil { return true }
        _ = scroll(to: page)
        for _ in 0..<150 {
            if notebook.state(of: page)?.content != nil { return true }
            try? await Task.sleep(for: .milliseconds(20))
            if Task.isCancelled { return false }
        }
        return false
    }
}
