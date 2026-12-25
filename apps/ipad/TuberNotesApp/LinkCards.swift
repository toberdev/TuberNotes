import SwiftUI
import TNEditor
import TNModel

/// A link touched and held, or one that may not go where it looks to: where
/// it does go, and what can be done about it.
struct LinkCardView: View {
    let editor: EditorViewModel
    let card: LinkCard

    @Environment(\.macaron) private var theme

    private static let width: CGFloat = 288
    /// The most it takes with its arrow, for the side of the link it opens
    /// on: three lines of address and two rows.
    static let height: CGFloat = 260

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            place
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
            Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Spacing.m)
            if card.page == nil {
                MenuRow("Open link", symbol: .openOutside) { editor.openLink(of: card) }
                MenuRow("Copy link", symbol: .copy) { editor.copyLink(of: card) }
            } else {
                MenuRow("Go to page", symbol: .arrowRight) { editor.openLink(of: card) }
            }
        }
        .frame(width: Self.width)
    }

    @ViewBuilder private var place: some View {
        if let page = card.page {
            Text("Page \(page)")
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
        } else if case .address(let address) = card.link.target {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                // The site first and by itself: the rest of an address can
                // be made to read like another one. Its end is what says
                // whose it is, so a long one loses its start.
                Text(verbatim: address.place)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .truncationMode(.head)
                if address.whole != address.place {
                    Text(verbatim: address.whole)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// The address of some words, asked for beside them: typed or pasted, saved,
/// or taken off.
struct LinkAddressCard: View {
    let editor: EditorViewModel
    let asked: LinkAddressing

    /// What it takes with its arrow, for the side of the words it opens on.
    static let height: CGFloat = 210

    @State private var typed: String
    @FocusState private var isFocused: Bool
    @Environment(\.macaron) private var theme

    init(editor: EditorViewModel, asked: LinkAddressing) {
        self.editor = editor
        self.asked = asked
        _typed = State(initialValue: asked.held.flatMap(WebAddress.init(_:))?.whole ?? "")
    }

    private var address: WebAddress? { WebAddress(typed: typed) }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            MacaronHeading(text: "Link")
            AddressField(text: $typed, submit: save).focused($isFocused)
            HStack(spacing: Spacing.s) {
                if asked.held != nil {
                    MacaronButton(title: "Remove link") { editor.setLinkAddress(nil) }
                }
                Spacer(minLength: 0)
                MacaronButton(title: "Save", fill: theme.accent, isEnabled: address != nil, action: save)
            }
        }
        .padding(Spacing.xs)
        .frame(width: 300)
        // After the popover is up: asked for with it, the keyboard is lost
        // to the page's own as that one goes.
        .task {
            try? await Task.sleep(for: .milliseconds(150))
            isFocused = true
        }
    }

    private func save() {
        if let address { editor.setLinkAddress(address) }
    }
}

/// Where a web address or an email is typed.
struct AddressField: View {
    @Binding var text: String
    let submit: () -> Void

    var body: some View {
        MacaronField(prompt: "example.com", text: $text, symbol: .web)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit(submit)
            .accessibilityLabel("Web address")
    }
}

/// What a bubble shows, kept while it closes: a bubble whose content went
/// with the value it is about would be seen empty on its way out.
struct LastShown<Value: Identifiable, Content: View>: View {
    let value: Value?
    @ViewBuilder let content: (Value) -> Content

    @State private var last: Value?

    var body: some View {
        ZStack {
            if let shown = value ?? last { content(shown).id(shown.id) }
        }
        .onChange(of: value?.id, initial: true) { if let value { last = value } }
    }
}
