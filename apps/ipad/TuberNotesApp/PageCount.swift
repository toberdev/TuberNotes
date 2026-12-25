import SwiftUI
import TNEditor

/// Where you are, `8 / 18`, in a small capsule of glass in the page's
/// bottom-left corner, whenever the page changes: as the pages start to
/// move under a finger or slide to a page the sidebar or a jump asked for,
/// rolling to the page nearest the middle as they pass it, and when the
/// page changes under them, by an add or a delete. It fades 1.2 seconds
/// after they come to rest (`Docs/Design/Macaron.md`, *The page count*).
///
/// The editor places it; this only says when it shows.
struct PageCount: View {
    let editor: EditorViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowing = false
    @State private var fade: Task<Void, Never>?

    /// The page and how many, at rest. A change to either is a change of
    /// page: a page added after this one, or this one deleted and the next
    /// in its place, keeps the number and not the count.
    private struct Place: Equatable {
        let index: Int
        let count: Int
    }

    /// The page the pages are going to while they move, and the current
    /// one at rest.
    private var shown: Int { (editor.turningPageIndex ?? editor.currentPageIndex) + 1 }

    var body: some View {
        ZStack {
            if isShowing || LaunchScene.current.pagePill {
                GlassPill(text: "\(shown) / \(editor.pageCount)")
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: editor.turningPageIndex) { _, turning in
            show()
            if turning == nil { fadeLater() }
        }
        .onChange(of: Place(index: editor.currentPageIndex, count: editor.pageCount)) { _, _ in
            show()
            if editor.turningPageIndex == nil { fadeLater() }
        }
        .onDisappear { fade?.cancel() }
    }

    /// Up, and held up: the fade a rest started is called off.
    private func show() {
        fade?.cancel()
        fade = nil
        guard !isShowing else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { isShowing = true }
    }

    /// Gone 1.2 seconds after the pages came to rest. The check after the
    /// sleep is the currency check: a fade that finished sleeping as the
    /// pages moved again does not hide the count they showed.
    private func fadeLater() {
        fade?.cancel()
        fade = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.linger, reduced: reduceMotion)) { isShowing = false }
        }
    }
}
