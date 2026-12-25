import SwiftUI
import TNLibrary
import TNModel

/// Making a flashcard, or changing one: what is asked and what answers it,
/// side by side, each line of writing on the side it is on. A touch on a line
/// moves it to the other, and either side takes typed words under what was
/// written.
struct CardSheet: View {
    /// Keeps the card. Answers whether it was kept: the sheet goes when it is.
    let save: (CardDraft) async -> Bool

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var draft: CardDraft
    @State private var width: CGFloat = CardSheet.width
    @State private var isSaving = false
    private let opened: CardDraft

    static let width: CGFloat = 760
    static let height: CGFloat = 520
    /// Narrower than this, the answer is under the question.
    static let beside: CGFloat = 560

    init(draft: CardDraft, save: @escaping (CardDraft) async -> Bool) {
        self.save = save
        opened = draft
        _draft = State(initialValue: draft)
    }

    var body: some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: Self.height)
            .background(theme.chrome.color)
            .presentationBackground(theme.chrome.color)
            .presentationCornerRadius(MacaronRadius.sheet)
            .presentationSizing(.fitted)
            .interactiveDismissDisabled(draft != opened)
            .alert(workspace.cards.refusal ?? "", isPresented: Binding { workspace.cards.refusal != nil } set: { if !$0 { workspace.cards.refusal = nil } }) {
                Button("OK") { workspace.cards.refusal = nil }
            }
    }

    private var isBeside: Bool { width >= Self.beside && !typeSize.isAccessibilitySize }

    private var content: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Text(draft.card == nil ? "New card" : "Edit card")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !draft.isTaped {
                    SheetWord(title: "Swap") { change { draft.swap() } }
                        .accessibilityLabel("Swap question and answer")
                }
            }
            // At the largest text the two are taller than any sheet.
            if typeSize.isAccessibilitySize {
                ScrollView { sides.frame(minHeight: Self.height) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                sides
            }
            footer
        }
        .padding(MacaronRadius.sheetInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var sides: some View {
        if isBeside {
            HStack(spacing: Spacing.m) {
                side(.question)
                side(.answer)
            }
        } else {
            VStack(spacing: Spacing.m) {
                side(.question)
                side(.answer)
            }
        }
    }

    private func side(_ side: CardDraft.Side) -> some View {
        let pieces = draft.pieces.filter { $0.side == side }
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
        return VStack(alignment: .leading, spacing: Spacing.s) {
            Text(side.title)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
                .accessibilityAddTraits(.isHeader)
            ZStack {
                if !draft.has(side), !(draft.isTaped && side == .question) {
                    Text(draft.pieces.isEmpty ? "Type below." : "Tap a line to move it here, or type below.")
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .multilineTextAlignment(.center)
                        .transition(.opacity)
                }
                if !pieces.isEmpty {
                    CardPicture(
                        drawing: draft.written(on: side), notebook: draft.notebook, name: "\(draft.id) \(side)", files: draft.files, most: 1.4,
                        parts: pieces.filter { !$0.isTape }.map { piece in
                            .init(id: piece.id, box: piece.box, label: "Line \(piece.id + 1), move to \(side.other.title)")
                        }
                    ) { piece in change { draft.put(piece, on: side.other) } }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 72, maxHeight: .infinity)
            TextField(side.title, text: words(side), prompt: Text(pieces.isEmpty ? "Type the \(side.title.lowercased())" : "Add words").foregroundStyle(theme.muted.color), axis: .vertical)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .tint(theme.accent.color)
                .lineLimit(1...4)
                .accessibilityLabel(side.title)
                .frame(minHeight: 44)
                .overlay(alignment: .top) { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(theme.panel.color))
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
        .accessibilityElement(children: .contain)
    }

    private func words(_ side: CardDraft.Side) -> Binding<String> {
        switch side {
        case .question: $draft.questionWords
        case .answer: $draft.answerWords
        }
    }

    @ViewBuilder private var footer: some View {
        let cancel = SheetButton(title: "Cancel", isPrimary: false) { dismiss() }.keyboardShortcut(.cancelAction)
        let keep = SheetButton(title: draft.card == nil ? "Save card" : "Save", icon: .cards) {
            guard !isSaving else { return }
            isSaving = true
            Task {
                if await save(draft) { dismiss() }
                isSaving = false
            }
        }
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!draft.isReady || isSaving)
        .opacity(draft.isReady ? 1 : 0.45)
        HStack(spacing: Spacing.m) {
            cancel
            keep
        }
        .frame(maxWidth: isBeside ? 420 : .infinity)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func change(_ act: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), act)
    }
}

extension CardDraft.Side {
    var title: String { self == .question ? "Question" : "Answer" }
    var other: CardDraft.Side { self == .question ? .answer : .question }
}
