import SwiftUI
import TNModel

/// As many windows as the person opens. What is the app's is made here, once
/// (`AppDesk`), and each window's by its scene (`WindowScene`).
@main
struct TuberNotesApp: App {
    /// Nil where the library is a newer build's.
    @State private var app: AppDesk?
    @UIApplicationDelegateAdaptor private var menuBar: MenuBar

    init() {
        let app = AppDesk.opened()
        app?.reachOutside()
        _app = State(initialValue: app)
    }

    var body: some Scene {
        WindowGroup { WindowRoot() }
    }
}

/// What there is to see where a newer build wrote the library: why nothing
/// opens, and that nothing is lost.
struct NewerLibraryView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeChoice.system.resolve(dark: scheme == .dark)
        VStack(spacing: Spacing.s) {
            Text("Update TuberNotes to open your library")
                .font(Macaron.title(.title2))
                .foregroundStyle(theme.text.color)
            Text("A newer version of the app was the last to open it. Everything in it is still there.")
                .font(Macaron.body(.body))
                .foregroundStyle(theme.muted.color)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.ground.color)
    }
}
