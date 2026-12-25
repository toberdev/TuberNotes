import Foundation
import TNCore
import TNModel

/// Which tags are on which page (`Docs/Contract.md`, *A tag is a word the
/// library has, and a mark on a page*). What a tag is called is the library's.
/// Neither of these is undoable, as marking a page is not.
extension Notebook {
    /// `tag` on `page`, which may have it already.
    package func put(_ tag: NoteTag, on page: PageID) {
        requireHeld(page)
        guard Set(index.tags[page].keys).isDisjoint(with: tag.ids) else { return }
        setTags(index.tags.putting([tag.id: tag.mark], on: page))
    }

    /// `tag` off `page`, under every identity it goes by.
    package func take(_ tag: NoteTag, off page: PageID) {
        requireHeld(page)
        setTags(index.tags.taking(tag.ids, off: page))
    }

    /// The tags on `page`, which is going for good, to the page that takes
    /// its place.
    func handTags(of page: PageID, to next: PageID) {
        setTags(index.tags.putting(index.tags[page], on: next).without(page))
    }

    /// What is on `page`, on its copy too.
    func copyTags(of page: PageID, to copy: PageID) {
        setTags(index.tags.putting(index.tags[page], on: copy))
    }

    func setTags(_ tags: PageTags) {
        requireWriting("a tag")
        guard tags != index.tags else { return }
        index = index.withTags(tags)
        indexSeq += 1
        markDirty()
    }

    private func requireHeld(_ page: PageID) {
        TNPrecondition.require(index.heldRecord(of: page) != nil, "a tag on page \(page), which the notebook does not hold")
    }
}
