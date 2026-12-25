import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNNotebook

/// What the dialog that makes a whiteboard says about a notebook before it is
/// asked to.
package struct PagesToLayOut: Sendable, Equatable {
    package let sizes: [CGSize]
    package let recordings: Int

    package init(sizes: [CGSize], recordings: Int) {
        self.sizes = sizes
        self.recordings = recordings
    }
}

extension Library {
    /// The size of every page of `notebook` as last saved, and how many
    /// recordings it has. Nil when it can't be read.
    package func pagesToLayOut(of notebook: NotebookID) async -> PagesToLayOut? {
        let package = NotebookStore(space: store.space, notebookID: notebook)
        guard let index = try? await package.load().index else { return nil }
        let recordings = (try? await store.space.recordings(of: notebook))?.recordings ?? []
        return PagesToLayOut(sizes: index.pages.map { CGSize(width: $0.geometry.width, height: $0.geometry.height) }, recordings: recordings.count)
    }

    /// `notebook` as a new whiteboard called `name` in `folder`, its pages set
    /// out as `layout` says. The notebook is only read, as it was last saved.
    /// Nil when the task was cancelled first.
    ///
    /// Made as an import is: a board at a time, and named last, so one that
    /// fails or is stopped leaves nothing behind.
    package func makeWhiteboard(
        from notebook: NotebookID, laidOut layout: PagesLayout, named name: String, in folder: String,
        progress: @escaping @MainActor (_ made: Int, _ of: Int) -> Void
    ) async throws(LibraryError) -> LibraryItem? {
        try await Self.makeWhiteboard(from: notebook, laidOut: layout, named: name, in: folder, store: store, progress: progress)
    }

    @concurrent
    private nonisolated static func makeWhiteboard(
        from source: NotebookID, laidOut layout: PagesLayout, named name: String, in folder: String, store: LibraryStore,
        progress: @MainActor (Int, Int) -> Void
    ) async throws(LibraryError) -> LibraryItem? {
        let id = NotebookID(), pages = NotebookStore(space: store.space, notebookID: source)
        let whiteboard = WhiteboardPackage(space: store.space, whiteboardID: id)
        do throws(FormatFault) {
            let index = try await pages.load().index
            let sets = PagesOnBoard.boards(for: index.pages.map { CGSize(width: $0.geometry.width, height: $0.geometry.height) }, as: layout)
            let records = sets.map { BoardRecord(id: BoardID(), ground: .dotted, name: sets.count == 1 ? nil : $0.name) }
            let tags = zip(records, sets).map { record, set in
                (record.id.page, set.pages.reduce(into: [TagID: TagMark]()) { tags, page in tags.merge(index.tags[index.pages[page].id]) { held, _ in held } })
            }
            let made = WhiteboardIndex(
                id: id, createdAt: Date(), boards: records, tags: PageTags(Dictionary(uniqueKeysWithValues: tags)), appearance: index.appearance
            )
            // Every board at once: what a save writes is the whole list.
            try await store.space.createWhiteboard(made)
            var written: Set<AssetRef> = []
            for (set, record) in zip(sets, records) {
                var sheets: [BoardedPage] = []
                for (number, corner) in zip(set.pages, set.corners) {
                    await progress(number, index.pages.count)
                    if Task.isCancelled {
                        try? await store.abandon(id)
                        return nil
                    }
                    let page = index.pages[number]
                    guard case .ready(let content) = await Notebook.decode(try await pages.loadPage(page.id)) else {
                        throw .invalidWrite("page \(number + 1) does not read")
                    }
                    let shown = content.revision.flat
                    let sheet = BoardedPage(page, shown.layers, shown.ink, at: corner, from: source)
                    for asset in Set(sheet.layers.compactMap(\.payload.asset)) where written.insert(asset).inserted {
                        try await whiteboard.writeAsset(try await pages.readAsset(asset), asset)
                    }
                    sheets.append(sheet)
                }
                let board = BoardedPage.gathered(sheets), ink = board.ink.filed(among: board.layers)
                let write = PageWrite(
                    file: PageFile(pageID: record.id.page, hasInk: !board.ink.isEmpty, layers: board.layers.map(\.id)),
                    ink: ink.own.isEmpty ? .unchanged : .strokes(ink.own), layerFiles: board.layers,
                    held: ink.held.filter { !$0.value.isEmpty }.mapValues(InkEngine.encode)
                )
                let report = try await whiteboard.save(SaveBatch(index: made.notebook, indexChanged: false, pages: [write]))
                if let refusal = report.refusals[record.id.page] { throw .invalidWrite("the board of pages \(set.pages) was refused: \(refusal)") }
            }
            try await whiteboard.writeView(ViewState(
                currentPageID: records[0].id.page, cameras: Dictionary(uniqueKeysWithValues: zip(records.map(\.id.page), sets.map(\.camera)))
            ))
            if Task.isCancelled {
                try? await store.abandon(id)
                return nil
            }
        } catch {
            try? await store.abandon(id)
            throw .format(error)
        }
        do {
            // Read as it is made: the notebook may have been locked meanwhile.
            let isLocked = try await store.scanIdentities().locks[source] ?? true
            return try await store.enter(id, named: name, in: folder, isLocked: isLocked)
        } catch {
            try? await store.abandon(id)
            throw error
        }
    }
}

extension PagesOnBoard {
    /// What its board is called when there is more than one.
    package var name: String { pages.count == 1 ? "Page \(pages.lowerBound + 1)" : "Pages \(pages.lowerBound + 1)\u{2013}\(pages.upperBound)" }
}

/// One page of a notebook where it lies on a board: its paper as a sheet, and
/// everything on it over that, each under a new identity.
struct BoardedPage: Sendable {
    let layers: [Layer]
    let ink: Ink

    /// The assistant's notes stay behind, with the page it was shown. A locked
    /// thing comes unlocked, or it would be left lying where the page was. A
    /// link to a page of the notebook goes to that page still, in the notebook.
    /// Its tasks stay the notebook's, or one thing to do would be two: here
    /// their words are writing.
    init(_ record: PageRecord, _ layers: [Layer], _ ink: Ink, at corner: CGPoint, from notebook: NotebookID) {
        let move = PageSpaceTransform.translation(x: corner.x, y: corner.y)
        let sheet = Layer(id: LayerID(), transform: record.geometry.paperPlacement.concatenating(move), payload: .leaf(PageLeaf(record)))
        let kept = layers.filter { !$0.isNote }.map(\.withoutTasks)
        let copies = kept.compactMap { layer -> (Layer, Layer)? in
            let copy = layer.copied()
            guard case .link(let link) = copy.payload, case .internalPage(let page) = link.target else { return copy.moved(by: move).map { (layer, $0) } }
            let away = Layer(id: copy.id, transform: copy.transform, payload: .link(LinkLayer(rect: link.rect, target: .externalPage(notebook: notebook, page: page))), raised: copy.raised)
            return away.moved(by: move).map { (layer, $0) }
        }
        let names = Dictionary(uniqueKeysWithValues: copies.map { ($0.0.id, $0.1.id) })
        let moved = copies.map { $0.1.joined(to: names) }
        self.layers = [sheet] + moved
        let loose = ink.withoutTasks.strokes.map { $0.hold == nil ? $0.transformed(by: move.affine) ?? $0 : $0 }
        self.ink = Ink(strokes: loose).copied(from: copies.map(\.0), onto: moved)
    }

    private init(layers: [Layer], ink: Ink) {
        self.layers = layers
        self.ink = ink
    }

    /// The pages of one board as that board's layers and ink.
    ///
    /// Each keeps its own order, retimed so that what lies first on one page is
    /// at the time of what lies first on every other. Kept at the times they
    /// were written, fifty pages with a photo in front on each would part the
    /// board's ink in fifty, and the canvas draws each part by itself. A sticky
    /// note has a time of its own there, since its ink is between it and what
    /// lies over it.
    static func gathered(_ pages: [BoardedPage], now: Date = Date()) -> BoardedPage {
        let stacks = pages.map { PageStack($0.layers) }
        let parts = zip(pages, stacks).map { page, stack in page.ink.filed(among: page.layers).own.parted(at: stack.raised.map(\.raised)) }
        let steps = Int64((parts.map(\.count).max() ?? 1) + 1)
        // A step has room for a note of each page, and then for the longest
        // stretch of ink any page has.
        let step = Int64(pages.count + (parts.joined().map(\.strokes.count).max() ?? 0) + 1)
        let start = Int64((now.timeIntervalSince1970 * 1000).rounded()) - steps * step
        var beneath: [Layer] = [], raised: [Layer] = [], strokes: [InkStroke] = []
        for (number, page) in pages.enumerated() {
            beneath += stacks[number].beneath
            var held: [LayerID: Layer] = [:]
            for (place, group) in stacks[number].raised.enumerated() {
                let time = start + Int64(place + 1) * step + (group.layers.contains(where: \.holdsInk) ? Int64(number) : 0)
                for layer in group.layers {
                    let timed = layer.withRaised(time)
                    raised.append(timed)
                    if timed.holdsInk { held[timed.id] = timed }
                }
            }
            for (place, part) in parts[number].enumerated() {
                let time = start + Int64(place) * step + Int64(pages.count)
                strokes += part.strokes.enumerated().map { $1.renewed(at: time + Int64($0)) }
            }
            strokes += page.ink.strokes.compactMap { stroke in stroke.hold.flatMap { held[$0.layer]?.paper(of: $0.cell) }.map { stroke.filed.placed(on: $0) } }
        }
        let layers = (beneath + raised).stacked
        return BoardedPage(layers: layers, ink: Ink(strokes: strokes).inOrder)
    }
}
