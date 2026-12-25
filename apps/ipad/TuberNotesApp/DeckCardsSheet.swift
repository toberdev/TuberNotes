import SwiftUI
import TNLibrary
import TNModel

/// Every card of a deck, those paused with them: to look through, change,
/// pause and take out.
struct DeckCardsSheet: View {
    let desk: CardDesk
    let deck: NotebookID

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var editing: CardDraft?
    /// What is asked about, one card or those ticked.
    @State private var deleting: [Flashcard] = []
    @State private var isDeleting = false
    /// The cards ticked, while cards are being ticked.
    @State private var ticked: Set<CardID>?

    static let width: CGFloat = 620
    static let row: CGFloat = 72

    /// As tall as its rows, up to a sheet's worth.
    static func height(for cards: Int) -> CGFloat { min(88 + CGFloat(max(cards, 1)) * (row + Macaron.line) + Spacing.xl, 640) }

    var body: some View {
        let cards = desk.deck(deck)?.cards ?? []
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(desk.deck(deck)?.name ?? "Cards")
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    Text(ticked.map { "\($0.count) selected" } ?? (cards.count == 1 ? "1 card" : "\(cards.count) cards"))
                        .font(Macaron.body(.footnote).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 0)
                if let ticked {
                    SheetWord(title: "Delete", role: .destructive) { delete(cards.filter { ticked.contains($0.id) }) }
                        .disabled(ticked.isEmpty)
                } else {
                    SheetWord(title: "Select") { change { ticked = [] } }
                }
                SheetWord(title: "Done") { if ticked == nil { dismiss() } else { change { ticked = nil } } }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                        DeckCardRow(card: card, deck: deck, isFirst: index == 0, isTicked: ticked.map { $0.contains(card.id) }) {
                            if ticked == nil { editing = CardDraft(changing: card, in: deck) } else { change { ticked?.formSymmetricDifference([card.id]) } }
                        } menu: { menu(card) }
                            .transition(.opacity)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous))
                .macaronSurface(theme.chrome, radius: MacaronRadius.tray)
                // The ring is drawn on the edge, which the scroll would cut.
                .padding(Macaron.line)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding([.horizontal, .top], MacaronRadius.sheetInset)
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: Self.height(for: cards.count), alignment: .top)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .sheet(item: $editing) { draft in
            CardSheet(draft: draft) { draft in
                guard let card = draft.made(at: .now) else { return false }
                return await desk.keep([card], files: draft.files, in: draft.notebook)
            }
        }
        .alert(deleting.count == 1 ? "Delete this card?" : "Delete \(deleting.count) cards?", isPresented: $isDeleting, presenting: deleting) { gone in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                change {
                    for card in gone { desk.delete(card, in: deck) }
                    ticked = nil
                }
            }
        } message: { gone in
            Text(gone.count == 1
                ? "The page it came from stays as it is. This can't be undone."
                : "The pages they came from stay as they are. This can't be undone.")
        }
        // The last of them is gone, and so is the deck.
        .onChange(of: cards.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
    }

    private func change(_ act: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), act)
    }

    private func delete(_ cards: [Flashcard]) {
        deleting = cards
        isDeleting = true
    }

    @ViewBuilder private func menu(_ card: Flashcard) -> some View {
        Button("Edit", icon: .rename) { editing = CardDraft(changing: card, in: deck) }
        if card.isPaused {
            Button("Resume", icon: .play) { change { desk.pause(card, false, in: deck) } }
        } else {
            Button("Pause", icon: .pause) { change { desk.pause(card, true, in: deck) } }
        }
        if let held = desk.deck(deck), let page = card.page, held.place(of: card) != nil {
            Button("Go to \(held.isWhiteboard ? "board" : "page")", icon: .page) {
                dismiss()
                workspace.show(page, of: deck)
            }
        }
        Divider()
        Button("Delete", icon: .trash, role: .destructive) { delete([card]) }
    }
}

/// A card in its deck: what it asks and what answers it, small, and when it
/// comes back.
struct DeckCardRow<MenuContent: View>: View {
    let card: Flashcard
    let deck: NotebookID
    let isFirst: Bool
    /// Whether it is ticked, while cards are being ticked.
    var isTicked: Bool?
    let open: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button(action: open) {
                HStack(spacing: Spacing.m) {
                    if let isTicked {
                        IconView(isTicked ? .selected : .unselected)
                            .font(Macaron.body(.body))
                            .foregroundStyle((isTicked ? theme.accent : theme.muted).color)
                            .transition(.opacity)
                    }
                    CardPicture(drawing: card.question, notebook: deck, name: "\(card.id) question small", most: 0.9)
                    CardPicture(drawing: card.answer, notebook: deck, name: "\(card.id) answer small", most: 0.9)
                    Text(status)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(width: 96, alignment: .trailing)
                }
                .padding(.vertical, Spacing.s)
                .contentShape(.rect)
                .opacity(card.isPaused ? 0.5 : 1)
            }
            .buttonStyle(PressGive())
            .accessibilityLabel("\(card.words.question ?? "Handwritten question"), \(status)")
            .accessibilityAddTraits(isTicked == true ? .isSelected : [])
            if isTicked == nil {
                Menu { menu() } label: {
                    IconView(.more)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Card options")
                .transition(.opacity)
            }
        }
        .padding(.leading, Spacing.m)
        .padding(.trailing, isTicked == nil ? Spacing.xs : Spacing.m)
        .frame(height: DeckCardsSheet.row)
        .overlay(alignment: .top) { if !isFirst { Rectangle().fill(theme.hairline).frame(height: Macaron.line) } }
    }

    private var status: String { Self.status(of: card, on: StudyDay(.now)) }

    static func status(of card: Flashcard, on today: StudyDay) -> String {
        if card.isPaused { return "Paused" }
        guard card.standing.last != nil else { return "New" }
        let due = card.standing.due(from: today)
        return due <= today ? "Due today" : "Due \(ReviewView.when(due, from: today))"
    }
}
