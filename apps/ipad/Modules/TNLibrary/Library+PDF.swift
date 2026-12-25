import Foundation
import TNFormat
import TNModel
import TNRender

extension Library {
    /// A PDF as a new notebook in `folder`, each of its pages a page's paper.
    ///
    /// Made as a GoodNotes import is, whole before the library names it, so
    /// one that is refused or runs out of room leaves nothing behind.
    package func importPDF(_ data: Data, named name: String, in folder: String) async throws(LibraryError) -> LibraryItem {
        try await Self.makePDF(data, named: name, in: folder, store: store)
    }

    @concurrent
    private nonisolated static func makePDF(_ data: Data, named name: String, in folder: String, store: LibraryStore) async throws(LibraryError) -> LibraryItem {
        let id = NotebookID(), asset = AssetRef(id: AssetID(), format: .pdf)
        do throws(FormatFault) {
            guard let source = PDFSource(data: data), source.pageCount > 0 else { throw .invalidWrite("PDF could not be opened") }
            let records = try source.records(on: asset)
            try await store.space.writeAsset(data, asset, of: id)
            try await store.space.createNotebook(NotebookIndex(notebookID: id, createdAt: Date(), pages: records, bookmarks: []))
        } catch {
            try? await store.abandon(id)
            throw .format(error)
        }
        do { return try await store.enter(id, named: name, in: folder) } catch {
            try? await store.abandon(id)
            throw error
        }
    }
}
