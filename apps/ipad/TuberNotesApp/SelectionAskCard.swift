import SwiftUI
import TNAssistant
import TNEditor
import TNModel
import UIKit

/// A lasso selection's Ask, in a popover that points at it: the quick
/// questions as tiles, as the document menu has its actions, and the
/// composer the Ask pane has, for any other. What it is about is what it
/// points at, so nothing here says it again. Whatever is pressed goes to the
/// tab's conversation in the pane with the selection alone attached, and the
/// pane opens on it; nothing is sent before the press.
struct SelectionAskCard: View {
    let editor: EditorViewModel
    let ask: AskTab
    let selection: EditorViewModel.SelectionAsk

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var question = ""
    @FocusState private var isFocused: Bool

    /// The quick questions, on this card about the selection and in the
    /// composer's + menu about the page: the words shown, fewer of them for
    /// a tile, the glyph, and what is asked.
    static let quick: [(label: String, tile: String, symbol: Icon, question: String)] = [
        ("Explain this", "Explain", .explain, "Explain this."),
        ("Check my work", "Check", .checklist, "Check my work here."),
        ("Next step", "Next step", .arrowRight, "What is the next step?"),
        ("Write it out neatly", "Type up", .write, "Write this out neatly, as typed text."),
    ]

    private var session: AskSession { ask.session }

    var body: some View {
        VStack(spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                ForEach(Self.quick, id: \.label) { quick in
                    MenuTile(quick.tile, symbol: quick.symbol) { put(quick.question) }
                        .accessibilityLabel(quick.label)
                }
            }
            composer
        }
        .padding(Self.inset)
        .frame(width: 340)
        .disabled(session.isAnswering)
    }

    private var composer: some View {
        let canSend = !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            TextField(
                "Ask about the selection",
                text: $question,
                prompt: Text("Ask about the selection").foregroundStyle(theme.faint.color),
                axis: .vertical
            )
            .lineLimit(1...4)
            .font(AskType.words)
            .foregroundStyle(theme.text.color)
            .tint(theme.accent.color)
            .focused($isFocused)
            .submitLabel(.send)
            .onSubmit { if canSend { put(question) } }
            .padding(.top, Spacing.m)
            .padding(.trailing, Spacing.m)
            HStack(spacing: 0) {
                AskReachMenu()
                Spacer(minLength: 0)
                AskModelMenu(session: session)
                sendButton(canSend)
            }
        }
        .padding(.leading, Spacing.l)
        .padding(.trailing, Spacing.xxs)
        .background(theme.track, in: RoundedRectangle(cornerRadius: Self.composerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Self.composerRadius, style: .continuous)
                .strokeBorder(theme.accent.color.opacity(isFocused ? 0.55 : 0), lineWidth: Macaron.line)
        }
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .animation(MacaronCurve.control, value: isFocused)
    }

    private func sendButton(_ canSend: Bool) -> some View {
        Button { put(question) } label: {
            IconView(.arrowUp)
                .font(Macaron.title(.subheadline))
                .foregroundStyle((canSend ? theme.label(on: theme.ink) : theme.faint).color)
                .frame(width: 32, height: 32)
                .background {
                    if canSend { Circle().fill(theme.ink.color) } else { Circle().fill(theme.track) }
                }
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(PressGive())
        .disabled(!canSend)
        .animation(MacaronCurve.control, value: canSend)
        .accessibilityLabel("Send")
    }

    /// The card's padding, and its composer's corners: concentric with the
    /// popover's, that far in.
    private static let inset = MacaronRadius.groupInset
    private static let composerRadius = MacaronRadius.group

    /// The question goes to the pane with the selection attached, and is
    /// sent there if the model can be asked; otherwise it waits in the
    /// composer, and the pane shows what connects an account.
    private func put(_ words: String) {
        ask.ask(words, about: selection, on: editor, sending: workspace.app.canAsk(session.model.provider))
        editor.dismissSelectionAsk()
        workspace.isAskOpen = true
    }
}
