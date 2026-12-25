import Foundation
import TNFormat
import TNModel

extension Library {
    /// A `.spud` as a new notebook or whiteboard in `folder`, called what the
    /// file says, or `fallback` when that is no name for one. Nil when the
    /// task was cancelled first.
    ///
    /// Everything in the file is read before the library sees any of it
    /// (`SpudFile.open`). Then it is written as a GoodNotes import is, under
    /// new identities and named last, so one that fails or is cancelled
    /// leaves nothing behind, and one file opened twice is two notebooks.
    package func importSpud(
        _ data: Data, named fallback: String, in folder: String,
        progress: @escaping @MainActor (_ made: Int, _ of: Int) -> Void
    ) async throws(LibraryError) -> LibraryItem? {
        try await Self.open(data, named: fallback, in: folder, store: store, progress: progress)
    }

    @concurrent
    private nonisolated static func open(
        _ data: Data, named fallback: String, in folder: String, store: LibraryStore,
        progress: @MainActor (Int, Int) -> Void
    ) async throws(LibraryError) -> LibraryItem? {
        let file: SpudFile.Opened
        do { file = try await SpudFile.open(data) } catch { throw .spud(error) }
        let copy: DocumentCopy, tags: [NoteTag]
        do { (copy, tags) = try await store.space.adopting(file.copy) } catch { throw .format(error) }
        let steps = copy.steps
        for (made, step) in steps.enumerated() {
            await progress(made, steps.count)
            if Task.isCancelled {
                try? await store.abandon(copy.id)
                return nil
            }
            do { try await store.space.write(step, of: copy) } catch {
                try? await store.abandon(copy.id)
                throw .format(error)
            }
        }
        let name = (try? LibraryStore.validate(name: file.name)) == nil ? fallback : file.name
        let item: LibraryItem
        do { item = try await store.enter(copy.id, named: name, in: folder) } catch {
            try? await store.abandon(copy.id)
            throw error
        }
        // The pages say what theirs are called, so one that isn't kept here
        // is still there and still says so.
        for tag in tags { try? await store.space.keepTag(tag) }
        return item
    }
}
