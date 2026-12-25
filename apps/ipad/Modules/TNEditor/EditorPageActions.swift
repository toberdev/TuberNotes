import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender
import UIKit
import UniformTypeIdentifiers

/// The page actions, as the document menu asks for them. Each is the
/// notebook's own edit with a content change's manners: an open text box
/// commits first, and a refusal is said in `lastContentError`.
extension EditorViewModel {
    package func rotateCurrentPage(by turn: PageRotation) {
        pageEdit { () throws(FormatFault) in try notebook.rotatePage(notebook.currentPageID, by: turn) }
    }

    /// Any page, from its thumbnail. It is gone to first: there it is seen to
    /// turn, and one the notebook does not hold is read.
    package func rotatePage(_ page: PageID, by turn: PageRotation) async {
        guard !isReading, !binding.surface.isStrokeInFlight, scroll(to: page) else { return }
        await notebook.loaded(page)
        pageEdit { () throws(FormatFault) in try notebook.rotatePage(page, by: turn) }
    }

    /// How many items of each kind are on the current page that a delete
    /// would take. A page whose text box is open counts it as it was.
    package var currentItemCounts: [PageItemKind: Int] {
        notebook.itemCounts(on: notebook.currentPageID)
    }

    /// Whether anything on the current page is locked, and so stays when its
    /// kind is deleted.
    package var hasLockedItems: Bool {
        notebook.state(of: notebook.currentPageID)?.content?.layers.contains(where: \.locked) ?? false
    }

    package func deleteItems(_ kinds: Set<PageItemKind>) {
        pageEdit { () throws(FormatFault) in try notebook.deleteItems(kinds, on: notebook.currentPageID) }
    }

    package func clearCurrentPage() { deleteItems(Set(PageItemKind.allCases)) }

    package var isCurrentPageBookmarked: Bool { navigatorPages[currentPageIndex].bookmark != nil }

    /// The current page's bookmark, on or off. A name typed for it comes back
    /// with it.
    package func toggleBookmark() {
        let page = navigatorPages[currentPageIndex]
        if let title = page.bookmark {
            takenBookmark = (page.id, title)
            removeBookmark(page.id)
        } else {
            bookmark(page.id, titled: takenBookmark.flatMap { $0.page == page.id ? $0.title : nil } ?? "")
        }
    }

    // MARK: The page trash

    /// `page` into the notebook's trash. The only page stays, and the refusal
    /// changes nothing, an open text box included.
    package func movePageToTrash(_ page: PageID) {
        guard canTrashPages else {
            lastContentError = .invalidWrite("the only page can't be moved to the trash")
            return
        }
        pageEdit { () throws(FormatFault) in try notebook.movePageToTrash(page) }
    }

    /// Several of them, as one step. All of them can't go.
    package func movePagesToTrash(_ pages: Set<PageID>) {
        pageEdit { () throws(FormatFault) in try notebook.movePagesToTrash(Array(pages)) }
    }

    /// False when the notebook has one page, which stays.
    package var canTrashPages: Bool { pageCount > 1 }

    package func moveCurrentPageToTrash() { movePageToTrash(notebook.currentPageID) }

    /// `page` back where it was, and the reader is taken to it.
    package func restorePage(_ page: PageID) {
        pageEdit { () throws(FormatFault) in try notebook.restorePage(page) }
        scroll(to: page)
    }

    /// Every page in the trash, the last one in first, so each finds the
    /// pages it was among.
    package func restoreAllPages() {
        let pages = trashedPages.map(\.id)
        pageEdit { () throws(FormatFault) in
            for page in pages { try notebook.restorePage(page) }
        }
        if let first = pages.first { scroll(to: first) }
    }

    /// The page a new notebook was made with, once an import has filled it.
    /// Nobody put it there and nobody asks for it back, so it is deleted for
    /// good (`Docs/Contract.md`, *The page trash gives a page back*).
    package func discardPage(_ page: PageID) {
        commitTextEditing()
        binding.edit { notebook.deletePage(page) }
    }

    // MARK: Copying a page

    /// The current page on the pasteboard, whole, beside a picture of it for
    /// another app. A page of an imported PDF carries that whole file, since
    /// its paper is a page of it.
    package func copyCurrentPage() async { await copyPage(notebook.currentPageID) }

    package func copyPage(_ page: PageID) async {
        let token = UUID()
        activeCopy = token
        let count = pasteboard.changeCount
        await contentChange(edits: false) { () async throws(FormatFault) in
            guard let record = notebook.index.record(of: page) else { throw .invalidWrite("no such page \(page)") }
            let content = try await notebook.readContent(of: page)
            let copied = try await copy(of: record, holding: content.revision)
            var item: [String: Any] = [Clipboard.pageType: try copied.data()]
            let edge = max(record.geometry.width, record.geometry.height)
            let scale = min(Self.pictureScale, Self.pictureEdge / edge)
            if let picture = await notebook.renderer.snapshot(
                geometry: record.geometry, paper: record.paper, layers: content.layers, ink: content.ink, beside: content.revision.beside,
                width: Int((record.geometry.width * scale).rounded()), height: Int((record.geometry.height * scale).rounded())
            ) {
                item[UTType.png.identifier] = picture
            }
            // Something copied while the page was read is the newer copy.
            guard activeCopy == token, pasteboard.changeCount == count else { return }
            pasteboard.setItems([item], options: [:])
        }
    }

    /// The page whole, with the files it prints and shows, and what is beside it.
    /// Those in `read` are not read again: every page of a PDF names all of it.
    private func copy(of record: PageRecord, holding revision: PageRevision, read: [String: Data] = [:]) async throws(FormatFault) -> CopiedPage {
        var assets: [String: Data] = [:]
        for asset in Set(revision.everyContent.flatMap(\.layers).compactMap(\.payload.asset) + [record.paper.asset].compactMap(\.self)) {
            assets[asset.fileName] = if let known = read[asset.fileName] { known } else { try await notebook.store.readAsset(asset) }
        }
        return CopiedPage(
            source: notebook.notebookID, geometry: record.geometry, paper: record.paper,
            content: revision, assets: assets, tags: notebook.index.tags[record.id],
            aside: await notebook.takeUpAside(of: record.id) ?? Ink()
        )
    }

    /// Copies of `pages` of the notebook `source` holds, open in another window,
    /// before `target` or last, in the order they stand in there and as one step.
    /// A whiteboard and a notebook take no pages from each other.
    package func takePages(_ pages: [PageID], from source: EditorViewModel, before target: PageID?) async {
        guard source !== self, !isWhiteboard, !source.isWhiteboard else { return }
        // Its open text box has words on the page as it is seen.
        source.commitTextEditing()
        await contentChange { () async throws(FormatFault) in
            var copies: [CopiedPage] = [], read: [String: Data] = [:]
            for page in source.notebook.pageIDs where pages.contains(page) {
                guard let record = source.notebook.index.record(of: page), let revision = await source.notebook.revision(of: page) else {
                    throw .invalidWrite("page \(page) is not ready")
                }
                let copied = try await source.copy(of: record, holding: revision, read: read)
                read.merge(copied.assets) { one, _ in one }
                copies.append(copied)
            }
            try await notebook.pastePages(copies, from: source.notebookID, at: target.map(PagePlace.before) ?? .last)
        }
    }

    /// Two pixels a point, and no edge past what another app's page shows.
    private static let pictureScale = 2.0
    private static let pictureEdge = 2048.0

    /// Whether Paste page has a page to paste. Asks for the type alone, which
    /// never raises the system's paste prompt.
    package var canPastePage: Bool { pasteboard.contains(pasteboardTypes: [Clipboard.pageType]) }

    /// The copied page after `page`, or after the current one, and the reader is
    /// taken to it.
    package func pastePage(after page: PageID? = nil) async {
        guard let data = pasteboard.data(forPasteboardType: Clipboard.pageType) else { return }
        let pasted = await contentChange { () async throws(FormatFault) in
            try await notebook.pastePage(CopiedPage(data), after: page ?? notebook.currentPageID)
        }
        if let pasted { binding.surface.scroll(to: pasted) }
    }

    /// `contentChange`'s shape in one turn. A Pencil on the page has the
    /// page: nothing moves under it, and the tap that asked did nothing.
    func pageEdit(_ act: () throws(FormatFault) -> Void) {
        guard !isReading, !binding.surface.isStrokeInFlight else { return }
        lastContentError = nil
        commitTextEditing()
        do { try act() } catch { lastContentError = error }
        binding.drain()
    }
}

/// A page as `Clipboard.pageType` holds it. It is input, so what does not
/// read is refused, never repaired.
extension CopiedPage {
    private struct Record: Codable {
        var notebook: String
        /// The page's record, for its size, its rotation and its paper. Its
        /// identity means nothing in a paste.
        var page: Data
        var strokes: Data
        /// What is written on its sticky notes (`CopiedInk`).
        var held: [String: Data]?
        var tasks: Data?
        var layers: [Data]
        var assets: [String: Data]
        var tags: [Mark]?
        /// Its plies, from the lowest. What is above is then what shows of them
        /// as one, for an app from before there were any.
        var plies: [OnPly]?
        /// Which of them is written on.
        var chosen: Int?
        /// What is written beside it, when anything is.
        var aside: Data?
        struct Mark: Codable { var tag: String, name: String, color: String }
    }

    private struct OnPly: Codable {
        var name: String
        var isHidden: Bool
        var isLocked: Bool
        var seenThrough: Int
        var strokes: Data
        var held: [String: Data]?
        var tasks: Data?
        var layers: [Data]
    }

    func data() throws(FormatFault) -> Data {
        func files(_ layers: [Layer]) throws(FormatFault) -> [Data] {
            var files: [Data] = []
            for layer in layers { files.append(try LayerFile.encode(layer)) }
            return files
        }
        let every = content.everyPly, shown = content.flat, copied = CopiedInk(shown.ink, among: shown.layers)
        var plies: [OnPly] = []
        for (ply, content) in every {
            let ink = CopiedInk(content.ink, among: content.layers)
            plies.append(OnPly(
                name: ply.name, isHidden: ply.isHidden, isLocked: ply.isLocked, seenThrough: ply.seenThrough,
                strokes: ink.own, held: ink.held, tasks: ink.tasks, layers: try files(content.layers)
            ))
        }
        let record = Record(
            notebook: source.raw.uuidString,
            page: try Codecs.encode(PageRecord(id: PageID(), geometry: geometry, paper: paper)),
            strokes: copied.own, held: copied.held, tasks: copied.tasks, layers: try files(shown.layers), assets: assets,
            tags: tags.map { Record.Mark(tag: $0.key.raw.uuidString, name: $0.value.name, color: $0.value.color.rawValue) },
            plies: plies.isEmpty ? nil : plies, chosen: every.firstIndex { $0.ply.id == content.writtenOn },
            aside: aside.isEmpty ? nil : InkEngine.encode(aside)
        )
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        do { return try encoder.encode(record) } catch { throw .invalidWrite("the page could not be copied: \(error)") }
    }

    init(_ data: Data) throws(FormatFault) {
        guard let record = try? PropertyListDecoder().decode(Record.self, from: data),
              let notebook = UUID(uuidString: record.notebook) else { throw .invalidWrite("the copied page can't be read") }
        let page = try Codecs.decodeStrict(PageRecord.self, from: record.page)
        let content: PageRevision
        if let plies = record.plies {
            var every: [(ply: Ply, content: PlyContent)] = []
            for on in plies {
                let ply = Ply(id: PlyID(), name: on.name, isHidden: on.isHidden, isLocked: on.isLocked, seenThrough: on.seenThrough)
                guard ply.fault == nil else { throw .invalidWrite("a layer of the copied page can't be read") }
                every.append((ply, try Self.read(on.layers, CopiedInk(own: on.strokes, held: on.held, tasks: on.tasks))))
            }
            guard !every.isEmpty else { throw .invalidWrite("the copied page has no layers") }
            content = PageRevision(every, chosen: record.chosen.flatMap { every.indices.contains($0) ? every[$0].ply.id : nil })
        } else {
            let own = try Self.read(record.layers, CopiedInk(own: record.strokes, held: record.held, tasks: record.tasks))
            content = PageRevision(ink: own.ink, layers: own.layers)
        }
        var tags: [TagID: TagMark] = [:]
        for mark in record.tags ?? [] {
            guard let id = UUID(uuidString: mark.tag), let name = TagName.clean(mark.name) else { throw .invalidWrite("a tag on the copied page can't be read") }
            tags[TagID(raw: id)] = TagMark(name: name, color: LabelColor(rawValue: mark.color))
        }
        var aside = Ink()
        if let bytes = record.aside {
            guard case .success(let read) = InkEngine.decode(bytes) else { throw .invalidWrite("the notes beside the copied page can't be read") }
            aside = read
        }
        self.init(source: NotebookID(raw: notebook), geometry: page.geometry, paper: page.paper, content: content, assets: record.assets, tags: tags, aside: aside)
    }

    private static func read(_ files: [Data], _ strokes: CopiedInk) throws(FormatFault) -> PlyContent {
        var layers: [Layer] = []
        for file in files {
            guard let object = try? JSONSerialization.jsonObject(with: file) as? [String: Any],
                  let named = object["layerID"] as? String, let uuid = UUID(uuidString: named),
                  case .success(let layer) = LayerFile.decode(file, expecting: LayerID(raw: uuid))
            else { throw .invalidWrite("something on the copied page can't be read") }
            layers.append(layer)
        }
        switch strokes.read(among: layers) {
        case .success(let read): return PlyContent(ink: read.ink, layers: read.layers)
        case .failure(.newerBrush): throw .invalidWrite("the copied page needs a newer TuberNotes")
        case .failure: throw .invalidWrite("the copied page's strokes can't be read")
        }
    }
}

extension NavigatorPage {
    /// What holds this page's place among another notebook's: its shape, and a
    /// name of its own, since a copy of a notebook has pages of the same names.
    package func placeholder() -> NavigatorPage {
        NavigatorPage(id: PageID(), geometry: geometry, paper: paper, version: 0, isCurrent: false, isDeletable: false, isLoading: false, bookmark: nil)
    }
}
