import CoreGraphics
import TNModel

/// The tags on the page being read (`Docs/Contract.md`, *A tag is a word the
/// library has, and a mark on a page*).
extension EditorViewModel {
    /// A tag touched beside its page, and where it is on the canvas. With no
    /// tag it is the label of those there was no room for.
    package struct TagCard: Identifiable {
        package let id: UInt64
        package let tag: TagID?
        package let frame: CGRect
    }

    /// The notebook's index as it is held, saved or not, for the library to
    /// find what is on its pages by.
    package var index: NotebookIndex { notebook.index }

    package func tagTouched(_ tag: TagID?, at frame: CGRect) {
        guard tag == nil || pageTags.contains(where: { $0.id == tag }) else { return }
        tagCard = TagCard(id: (tagCard?.id ?? 0) + 1, tag: tag, frame: frame)
    }

    package func dismissTagCard() { tagCard = nil }

    /// `tag` on the page being read, a board's too.
    package func put(_ tag: NoteTag) { binding.edit { notebook.put(tag, on: currentPageID) } }

    package func take(_ tag: NoteTag) { binding.edit { notebook.take(tag, off: currentPageID) } }

    #if DEBUG
    /// The first tag of the page touched, for the `-TNOrganize tagCard`
    /// screenshot.
    package func poseTag() { binding.surface.poseTag() }
    #endif
}
