import CoreGraphics
import SwiftUI
import TNEditor
import TNModel

/// Naming a bookmark, from a page's menu: Cancel, Save, and Remove when the
/// page already has one. Saving an empty title is a bookmark nobody named,
/// which Bookmarks still lists.
struct BookmarkAlert: ViewModifier {
    let editor: EditorViewModel
    @Binding var page: NavigatorPage?
    @Binding var title: String

    func body(content: Content) -> some View {
        content.alert("Bookmark", isPresented: isPresented, presenting: page) { page in
            TextField("Title", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") { editor.bookmark(page.id, titled: title) }
            if page.bookmark != nil {
                Button("Remove", role: .destructive) { editor.removeBookmark(page.id) }
            }
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(get: { page != nil }, set: { if !$0 { page = nil } })
    }
}

extension View {
    func bookmarkAlert(
        editor: EditorViewModel,
        page: Binding<NavigatorPage?>,
        title: Binding<String>
    ) -> some View {
        modifier(BookmarkAlert(editor: editor, page: page, title: title))
    }
}

/// One page's pixels over a page-shaped placeholder. The fetch is keyed by
/// the content version and the loading flag, so it re-fires when the page
/// changes or its load settles, and is cancelled when the cell scrolls away.
///
/// The paper under it belongs to the card this sits on, so the placeholder
/// is nothing at all: a second white rectangle would square off the page's
/// corners.
struct PageThumbnail: View {
    let editor: EditorViewModel
    let page: NavigatorPage

    @State private var image: CGImage?

    private struct FetchKey: Equatable {
        let version: UInt64
        let isLoading: Bool
        /// A thumbnail is keyed by the appearance it was drawn in.
        let appearance: PageAppearance
    }

    var body: some View {
        ZStack {
            Color.clear
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
            }
        }
        .aspectRatio(page.picture.width / page.picture.height, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous))
        .task(id: FetchKey(version: page.version, isLoading: page.isLoading, appearance: editor.appearance)) {
            // nil while the page is loading: the placeholder, or the last
            // image, stays until the load settles and the key changes.
            if let fetched = await editor.thumbnail(of: page.id) { image = fetched }
        }
    }
}
