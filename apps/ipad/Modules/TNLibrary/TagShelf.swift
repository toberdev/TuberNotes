import Foundation
import Observation
import TNFormat
import TNModel

/// The library's tags as last read, and what a person does with them. Views
/// draw it; every change is the store's and then a read, so what is shown is
/// what is kept (`Docs/Contract.md`, *A tag is a word the library has, and a
/// mark on a page*).
@MainActor @Observable
package final class TagShelf {
    @ObservationIgnored private let store: LibraryStore
    package private(set) var tags = LibraryTags() {
        didSet { if tags != oldValue { onChange(tags) } }
    }
    /// The last refusal, until it is seen.
    package var refusal: String?
    /// Told the tags whenever they are not what they were: the open editors
    /// call theirs by them.
    @ObservationIgnored package var onChange: (LibraryTags) -> Void = { _ in }

    package init(store: LibraryStore) { self.store = store }

    package func reload() async {
        do { tags = try await store.space.libraryTags() } catch { refusal = error.description }
    }

    /// The tag called `typed`: the one there is, or a new one. Nil for a name
    /// of nothing, and when a new one could not be kept.
    package func tag(named typed: String) async -> NoteTag? {
        guard let name = TagName.clean(typed) else { return nil }
        if let held = tags.tag(named: name) { return held }
        let made = tags.new(named: name)
        return await perform { () async throws(FormatFault) in try await store.space.keepTag(made) } ? made : nil
    }

    /// `tag` called `typed` on every page that has it. A name of nothing
    /// changes nothing, and one another tag has makes the two one.
    package func rename(_ tag: NoteTag, to typed: String) async {
        guard let name = TagName.clean(typed), name != tag.name else { return }
        await perform { () async throws(FormatFault) in try await store.space.changeTag(tag.ids, name: name, color: nil, as: tag.mark) }
    }

    package func recolor(_ tag: NoteTag, to color: LabelColor) async {
        guard color != tag.color else { return }
        await perform { () async throws(FormatFault) in try await store.space.changeTag(tag.ids, name: nil, color: color, as: tag.mark) }
    }

    /// `tag` off every page there is, and out of the library.
    package func delete(_ tag: NoteTag) async {
        await perform { () async throws(FormatFault) in try await store.space.deleteTag(tag.ids) }
    }

    @discardableResult
    private func perform(_ act: () async throws(FormatFault) -> Void) async -> Bool {
        refusal = nil
        var isDone = true
        do { try await act() } catch {
            refusal = error.description
            isDone = false
        }
        await reload()
        return isDone
    }
}

extension SpaceStore {
    /// `copy`, from another library, with each tag on its pages one of this
    /// library's: the one it calls by that name, or a new one, which are
    /// answered to be kept once the copy is in.
    func adopting(_ copy: DocumentCopy) throws(FormatFault) -> (copy: DocumentCopy, new: [NoteTag]) {
        var tags = try libraryTags(), new: [NoteTag] = []
        let marks = copy.tags.pages.mapValues { marks in
            var ours: [TagID: TagMark] = [:]
            for (_, mark) in marks.sorted(by: { $0.key.raw.uuidString < $1.key.raw.uuidString }) {
                guard let name = TagName.clean(mark.name) else { continue }
                if tags.tag(named: name) == nil {
                    let made = NoteTag(id: tags.new(named: name).id, name: name, color: mark.color)
                    new.append(made)
                    tags = LibraryTags(tags.held.merging([made.id: made.mark]) { _, new in new })
                }
                let tag = tags.tag(named: name)!
                ours[tag.id] = tag.mark
            }
            return ours
        }
        return (copy.with(tags: PageTags(marks)), new)
    }
}
