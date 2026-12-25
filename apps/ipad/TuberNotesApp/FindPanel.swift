import SwiftUI
import TNEditor

/// Find's panel, on glass at the top of the open notebook: what to look
/// for, which place it is at and of how many, the one before and the one
/// after, and the way to put it away. The page makes room for it, so what is
/// found is never under it.
///
/// Return goes to the next place. With the keyboard on the screen the first
/// Return puts that away instead, because it is over half of the page.
struct FindPanel: View {
    let editor: EditorViewModel

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    @State private var keyboard: CGFloat = 0

    static let width: CGFloat = 420
    private static let radius: CGFloat = 22

    private var find: NotebookFind { workspace.find }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                IconView(.search)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .padding(.leading, Spacing.l)
                    .padding(.trailing, Spacing.s)
                    .accessibilityHidden(true)
                field
                count
                GlassButton(name: "Previous", icon: .chevronUp, isEnabled: !find.matches.isEmpty) { find.previous() }
                GlassButton(name: "Next", icon: .chevronDown, isEnabled: !find.matches.isEmpty) { find.next() }
                GlassButton(name: "Close", icon: .close) { find.close() }
                    .keyboardShortcut(.cancelAction)
            }
            .frame(height: GlassMetrics.editor.capsule)
            if let note {
                Text(note)
                    .font(Macaron.body(.caption).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.m)
                    .contentTransition(.numericText())
                    .transition(.opacity)
            }
        }
        .environment(\.glassMetrics, .editor)
        .glassPanel(radius: Self.radius)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: note)
        .background { KeyboardReader { height, _ in keyboard = height } }
        .onAppear { isFocused = true }
        .onChange(of: find.asks) { isFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Find")
    }

    private var field: some View {
        let prompt = editor.isWhiteboard ? "Find in whiteboard" : "Find in notebook"
        return TextField(prompt, text: Bindable(find).text, prompt: Text(prompt).foregroundStyle(theme.faint.color))
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
            .tint(theme.accent.color)
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .focused($isFocused)
            .onSubmit(submit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
    }

    /// Which place of how many, or that there is none, in the room the
    /// widest of them takes so the buttons stand still.
    private var count: some View {
        Text(countText ?? "")
            .font(Macaron.body(.footnote).monospacedDigit())
            .foregroundStyle(theme.muted.color)
            .lineLimit(1)
            .contentTransition(.numericText())
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: countText)
            .padding(.horizontal, Spacing.xs)
            .fixedSize()
    }

    private var countText: String? {
        guard !find.isEmpty else { return nil }
        guard !find.matches.isEmpty else { return find.isDone ? "Not found" : nil }
        guard let current = find.current else { return "\(find.matches.count)" }
        return "\(current + 1) of \(find.matches.count)"
    }

    private var note: String? { find.isEmpty ? nil : ReadAhead.note(unread: find.unread, of: editor.isWhiteboard ? .board : .page) }

    private func submit() {
        // The keyboard on the screen covers half the page: Return puts it
        // away and shows the place again. A keyboard in the hand is over
        // nothing, so it keeps the field and goes on.
        guard keyboard < 100 else { return find.again() }
        isFocused = true
        find.next()
    }
}
