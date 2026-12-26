import Foundation
import TNCore
import TNFormat
import TNModel

/// What an import made, and how it isn't what GoodNotes had.
package struct GoodNotesImport: Sendable {
    package let item: LibraryItem
    package let differences: [ImportDifference]

    package init(item: LibraryItem, differences: [ImportDifference]) {
        self.item = item
        self.differences = differences
    }
}

extension Library {
    /// A `.goodnotes` file as a new notebook in `folder`, or a whiteboard when
    /// that is what it is, called what GoodNotes calls it, or `fallback` when
    /// that is no name for one. Nil when the task was cancelled first.
    ///
    /// Made as a duplicate is: the assets and the pages are saved first,
    /// some at a time as they are made, and the library names the notebook last. An
    /// import that fails or is cancelled leaves nothing behind, and one cut
    /// short by the app ending leaves a notebook no entry names, which
    /// nothing lists. What it brought in differently goes on the list of that.
    package func importGoodNotes(
        _ data: Data, named fallback: String, in folder: String,
        progress: @escaping @MainActor (_ made: Int, _ of: Int) -> Void
    ) async throws(LibraryError) -> GoodNotesImport? {
        guard let made = try await Self.makeGoodNotes(data, named: nil, or: fallback, in: folder, store: store, richText: richText, progress: progress) else { return nil }
        var found = ImportFindings()
        found.take(made)
        await importDifferences.take(found)
        return made
    }

    /// How many pages an import saves together, and how many bytes of ink it
    /// lets wait. A save writes the parts of the space's file it touches
    /// twice, whole, and pages that go in together share most of them; nothing
    /// is lost by waiting, since nothing names the notebook until all of it is
    /// in.
    private nonisolated static let pagesPerSave = 16, inkPerSave = 1 << 20

    /// `name`, when it is given, is what the notebook is called, whatever
    /// GoodNotes calls it.
    @concurrent
    nonisolated static func makeGoodNotes(
        _ data: Data, named name: String?, or fallback: String, in folder: String, store: LibraryStore, richText: @escaping RichTextReader,
        progress: @MainActor (Int, Int) -> Void
    ) async throws(LibraryError) -> GoodNotesImport? {
        let file: GoodNotesFile
        do { file = try GoodNotesFile(data) } catch {
            TNLog.event(.library, "a GoodNotes notebook doesn't read: \(String(reflecting: error))")
            throw .goodNotes(error)
        }
        let id = NotebookID(), isBoard = file.isWhiteboard
        let notebook: any PackageStoring = isBoard
            ? WhiteboardPackage(space: store.space, whiteboardID: id) : NotebookStore(space: store.space, notebookID: id)
        let createdAt = Date()
        var differences: [ImportDifference] = []
        do throws(FormatFault) {
            var pages = GoodNotesPages(file, now: createdAt, richText: richText)
            var records: [PageRecord] = [], bookmarks: [PageBookmark] = [], cameras: [PageID: BoardCamera] = [:]
            var waiting: [PageWrite] = [], size = 0, isBegun = false
            for index in 0..<pages.count {
                await progress(index, pages.count)
                if Task.isCancelled {
                    try? await store.abandon(id)
                    return nil
                }
                let page = try pages.page(at: index)
                differences.add(page.differences, on: page.record.id)
                for asset in page.assets { try await notebook.writeAsset(asset.data, asset.ref) }
                records.append(page.record)
                if isBoard {
                    if let name = file.pages[index].board?.name { bookmarks.append(PageBookmark(page: page.record.id, title: name)) }
                } else if file.pages[index].isBookmarked {
                    bookmarks.append(PageBookmark(page: page.record.id, title: ""))
                }
                cameras[page.record.id] = page.camera
                let ink = page.ink.filed(among: page.layers), own = page.ink.isEmpty || isBoard ? Data() : InkEngine.encode(ink.own)
                let write = PageWrite(
                    file: PageFile(pageID: page.record.id, hasInk: !page.ink.isEmpty, layers: page.layers.map(\.id)),
                    ink: page.ink.isEmpty ? .unchanged : isBoard ? .strokes(ink.own) : .archive(own), layerFiles: page.layers,
                    held: ink.held.filter { !$0.value.isEmpty }.mapValues(InkEngine.encode)
                )
                waiting.append(write)
                size += own.count
                // A board is as large as many pages, and goes in by itself.
                guard isBoard || waiting.count == pagesPerSave || size >= inkPerSave || index == pages.count - 1 else { continue }
                // Light, as GoodNotes shows it: a dark page would turn the
                // writing on a yellow note as light as the note.
                let intended = NotebookIndex(
                    notebookID: id, createdAt: createdAt, pages: records, bookmarks: bookmarks, appearance: .light, kind: isBoard ? .whiteboard : .notebook
                )
                if !isBegun {
                    if isBoard { try await store.space.createWhiteboard(WhiteboardIndex(intended)) } else { try await store.space.createNotebook(intended) }
                }
                let report = try await notebook.save(SaveBatch(index: intended, indexChanged: isBegun, pages: waiting))
                if let (page, refusal) = report.refusals.first {
                    throw .invalidWrite("page \((records.firstIndex { $0.id == page } ?? 0) + 1) was refused: \(refusal)")
                }
                (waiting, size, isBegun) = ([], 0, true)
            }
            // What this iPad opens each board at, and draws its cover from.
            if isBoard { try await notebook.writeView(ViewState(currentPageID: records[0].id, cameras: cameras)) }
            let recordings = try await keepRecordings(of: file, in: id, store: store)
            if Task.isCancelled {
                try? await store.abandon(id)
                return nil
            }
            differences.add([.recordings: recordings.lost], on: nil)
        } catch {
            try? await store.abandon(id)
            throw .format(error)
        }
        let name = name ?? ((try? LibraryStore.validate(name: file.name)) == nil ? fallback : file.name)
        do {
            let item = try await store.enter(id, named: name, in: folder)
            return GoodNotesImport(item: item, differences: differences)
        } catch {
            try? await store.abandon(id)
            throw error
        }
    }

    /// The recordings of `file` kept with `document`, but for one that began
    /// when one it has did, or one deleted from it: how many went in, and how
    /// many can't, their audio missing or unreadable. Their audio is in memory
    /// one at a time, since an hour of it is tens of megabytes. Stops when the
    /// task is cancelled.
    nonisolated static func keepRecordings(
        of file: GoodNotesFile, in document: NotebookID, store: LibraryStore
    ) async throws(FormatFault) -> (kept: Int, lost: Int) {
        var kept = 0, lost = file.lostRecordings
        guard !file.recordings.isEmpty else { return (kept, lost) }
        let had = try await store.space.recordingStarts(of: document)
        for recording in file.recordings where !Task.isCancelled && !had.contains(recording.stretch.start) {
            guard let audio = try? file.audio(of: recording) else {
                lost += 1
                continue
            }
            let made = Recording(
                id: RecordingID(), audio: AssetRef(id: AssetID(), format: .m4a), stretches: [recording.stretch], name: recording.name,
                transcript: recording.transcript
            )
            // Not for a document that was deleted for good meanwhile.
            if try await store.space.keep(made, audio: audio, in: document) { kept += 1 }
        }
        return (kept, lost)
    }
}
