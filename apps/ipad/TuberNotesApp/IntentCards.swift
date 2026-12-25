import AppIntents
import SwiftUI
import TNModel

// What Siri shows under its words. The system draws the glass and the corners.

/// The notebook just made, and a way into it.
struct MadeNotebookCard: View {
    let notebook: NotebookEntity

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeChoice.system.resolve(dark: scheme == .dark)
        HStack(spacing: Spacing.m) {
            Image(icon: .notebook).font(Macaron.title(.title2)).foregroundStyle(theme.accent.color)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(notebook.name).font(Macaron.title(.body)).lineLimit(2)
                if !notebook.folder.isEmpty { Text(notebook.folder).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color).lineLimit(1) }
            }
            Spacer(minLength: Spacing.m)
            Button(intent: OpenNotebook(notebook)) {
                Text("Open").font(Macaron.title(.body)).frame(minWidth: IntentCards.touch, minHeight: IntentCards.touch)
            }
        }
        .foregroundStyle(theme.text.color)
        .padding(Spacing.l)
    }
}

/// The pages an answer is from, the latest first, each a tap away.
struct WrittenAboutCard: View {
    let found: WrittenAbout

    static let most = 3

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = ThemeChoice.system.resolve(dark: scheme == .dark)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(found.pages.prefix(Self.most), id: \.page) { page in
                Button(intent: OpenFoundPage(page)) {
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(page.title).font(Macaron.title(.body)).lineLimit(1)
                        Text(page.words).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, minHeight: IntentCards.touch, alignment: .leading)
                    .padding(.vertical, Spacing.s)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
            }
        }
        .foregroundStyle(theme.text.color)
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, found.pages.isEmpty ? 0 : Spacing.s)
    }
}

enum IntentCards {
    static let touch: CGFloat = 44
}
