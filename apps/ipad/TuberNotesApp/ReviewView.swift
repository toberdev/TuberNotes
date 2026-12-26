import SwiftUI
import TNLibrary
import TNModel

/// Review: the cards due today, one at a time, and beside them, or behind a
/// button in a narrow window, what comes up and whose cards they are.
struct ReviewView: View {
    let desk: CardDesk

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var size = CGSize(width: 1_000, height: 700)
    @State private var isSideShown = false
    @State private var editing: CardDraft?
    @State private var listed: FlashcardDeck?
    @State private var deleting: Flashcard?

    /// Narrower than this, the side is behind a button.
    static let wide: CGFloat = 820
    static let side: CGFloat = 330

    static func isWide(_ size: CGSize) -> Bool { size.width >= wide }

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xl) {
            VStack(alignment: .leading, spacing: Spacing.m) {
                header
                sitting
            }
            if Self.isWide(size) {
                ReviewSide(desk: desk, sit: sit, list: { listed = $0 }, make: make, unlock: unlock)
                    .reviewSurface()
                    .frame(width: Self.side)
                    .padding(.top, Spacing.xs)
            }
        }
        .padding(.horizontal, Self.isWide(size) ? Spacing.xl : Macaron.inset)
        .padding(.bottom, Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .sheet(item: $editing) { draft in
            CardSheet(draft: draft) { draft in
                guard let card = draft.made(at: .now) else { return false }
                return await desk.keep([card], files: draft.files, in: draft.notebook)
            }
        }
        .sheet(item: $listed) { deck in DeckCardsSheet(desk: desk, deck: deck.id) }
        .confirmationDialog("Delete this card?", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, titleVisibility: .visible, presenting: deleting) { card in
            Button("Delete", role: .destructive) { change { desk.delete(card, in: deckID) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The page it came from stays as it is. This can't be undone.")
        }
        .task {
            await desk.reload()
            if workspace.sitting == nil { workspace.sit() }
            workspace.stageReview { shot in
                switch shot {
                case .answer: desk.showAnswer()
                case .side: isSideShown = true
                case .list: listed = deck
                case .edit: edit()
                default: break
                }
            }
        }
        // Not as another of these takes its place, which Home laid out another
        // way does: that one is going through the cards by now.
        .onDisappear { if workspace.isGone || !workspace.isInReview { workspace.rise() } }
    }

    private var deck: FlashcardDeck? { workspace.sitting.flatMap { desk.deck($0.deck) } }
    private var deckID: NotebookID { workspace.sitting?.deck ?? NotebookID() }
    private var card: Flashcard? { workspace.sitting?.card }

    private func sit(with id: NotebookID) {
        isSideShown = false
        change { workspace.sit(with: id) }
    }

    private func make(from deck: FlashcardDeck) {
        isSideShown = false
        Task { await workspace.askForCards(from: deck.id, named: deck.name) }
    }

    /// The side is out of the way of what asks its owner.
    private func unlock(_ id: NotebookID) {
        isSideShown = false
        workspace.openReview(id)
    }

    private func edit() {
        guard let card, let deck else { return }
        editing = CardDraft(changing: card, in: deck.id)
    }

    private func change(_ act: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), act)
    }

    // MARK: The top

    private var header: some View {
        HStack(spacing: Spacing.xs) {
            Text(deck?.name ?? LibrarySection.review.title)
                .folderTitleStyle(theme)
                .truncationMode(.middle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.s)
            if desk.canTakeBack {
                Button { change { desk.takeBack() } } label: {
                    IconView(.undo)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .keyboardShortcut("z", modifiers: .command)
                .accessibilityLabel("Undo last answer")
                .transition(.opacity)
            }
            if let deck {
                Text(Self.left(desk.dueToday(in: deck.id)))
                    .font(Macaron.body(.subheadline).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .contentTransition(.numericText())
                    .fixedSize()
            }
            if !Self.isWide(size) {
                Button { isSideShown = true } label: {
                    IconView(.barChart)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel("Coming up and decks")
                .popover(isPresented: $isSideShown) {
                    ReviewSide(desk: desk, sit: sit, list: { deck in
                        isSideShown = false
                        listed = deck
                    }, make: make, unlock: unlock)
                    .frame(idealWidth: Self.side)
                    .frame(maxHeight: 620)
                    .presentationBackground(theme.chrome.color)
                }
            }
        }
        .frame(minHeight: 48)
    }

    static func left(_ count: Int) -> String { count == 0 ? "Done for today" : "\(count) left today" }

    // MARK: The card

    @ViewBuilder private var sitting: some View {
        if let deck, let card {
            ReviewCard(card: card, deck: deck, isAnswerShown: workspace.sitting?.isAnswerShown == true) {
                change { desk.showAnswer() }
            } menu: {
                menu(card, deck)
            }
            .frame(maxHeight: Self.tallest(size))
            .id(card.id)
            .transition(.reviewed(reduced: reduceMotion))
            ReviewAnswers(isAnswerShown: workspace.sitting?.isAnswerShown == true, isNarrow: size.width < 520, next: desk.next(after:)) {
                change { desk.showAnswer() }
            } answer: { answer in
                change { desk.answer(answer) }
            }
        } else if desk.hasRead {
            rest
                .frame(maxWidth: .infinity, maxHeight: Self.tallest(size))
                .reviewSurface()
                .transition(.opacity)
        }
    }

    /// A card stands no taller than it is wide: past that it is empty paper.
    static func tallest(_ size: CGSize) -> CGFloat {
        let width = isWide(size) ? size.width - side - 3 * Spacing.xl : size.width - 2 * Macaron.inset
        return max(width * 0.86, 420)
    }

    @ViewBuilder private func menu(_ card: Flashcard, _ deck: FlashcardDeck) -> some View {
        Button("Edit", icon: .rename, action: edit)
        Button("Pause", icon: .pause) { change { desk.pause(card, true, in: deck.id) } }
        if let page = card.page, deck.place(of: card) != nil {
            Button("Go to \(deck.isWhiteboard ? "board" : "page")", icon: .page) { workspace.show(page, of: deck.id) }
        }
        Button("All cards", icon: .cards) { listed = deck }
        Divider()
        Button("Delete", icon: .trash, role: .destructive) { deleting = card }
    }

    // MARK: With nothing to ask

    private var rest: some View {
        let today = desk.deck(deckID), next = today.flatMap { desk.nextUp(in: $0.id) }
        let other = workspace.decks.first { $0.id != deckID && desk.dueToday(in: $0.id) > 0 }
        // The only cards there are.
        let locked = workspace.decks.isEmpty ? workspace.lockedDecks.first : nil
        return VStack(spacing: Spacing.m) {
            IconView(.cards)
                .font(Macaron.title(.title))
                .foregroundStyle(theme.muted.color)
            Text(today.map { $0.cards.allSatisfy(\.isPaused) ? "Every card here is paused" : "Done for today" } ?? (locked == nil ? "No cards" : "Your cards are locked"))
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
            if let next {
                Text(Self.comeBack(next.count, on: next.day, from: StudyDay(.now)))
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
            }
            if let other {
                SheetButton(title: "Review \(other.name)", icon: .cards) { sit(with: other.id) }
                    .frame(maxWidth: 300)
                    .padding(.top, Spacing.s)
            }
            if let locked {
                SheetButton(title: "Review \(locked.name)", icon: .lock) { unlock(locked.id) }
                    .frame(maxWidth: 300)
                    .padding(.top, Spacing.s)
            }
            if let today {
                SheetWord(title: "All cards") { listed = today }
            }
        }
        .multilineTextAlignment(.center)
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    static func comeBack(_ count: Int, on day: StudyDay, from today: StudyDay) -> String {
        "\(count == 1 ? "1 card comes" : "\(count) cards come") back \(when(day, from: today))."
    }

    /// When something comes back, in the fewest words that are true.
    static func when(_ next: CardStanding.Next, from now: Date) -> String {
        switch next {
        case .soon(let time):
            let minutes = max(Int((time.timeIntervalSince(now) / 60).rounded()), 1)
            return minutes == 1 ? "in 1 minute" : "in \(minutes) minutes"
        case .on(let day): return when(day, from: StudyDay(now))
        }
    }

    static func when(_ day: StudyDay, from today: StudyDay) -> String {
        let days = day.number - today.number
        if days < 1 { return "today" }
        if days == 1 { return "tomorrow" }
        if days <= 30 { return "in \(days) days" }
        let months = Int((Double(days) / 30.44).rounded())
        if months < 12 { return months == 1 ? "in 1 month" : "in \(months) months" }
        let years = (Double(days) / 365.25 * 2).rounded() / 2
        return years == 1 ? "in 1 year" : "in \(years.formatted(.number.precision(.fractionLength(0...1)))) years"
    }
}

extension View {
    /// Paper on the ground: what the card and the side are on.
    func reviewSurface() -> some View { modifier(ReviewSurface()) }
}

private struct ReviewSurface: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.panel, style: .continuous))
            .macaronSurface(theme.chrome, radius: MacaronRadius.panel)
    }
}

private extension AnyTransition {
    /// The next card comes up from under the one that goes.
    static func reviewed(reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .asymmetric(
            insertion: .scale(scale: 0.97).combined(with: .opacity),
            removal: .offset(x: -Spacing.xxxxl).combined(with: .opacity)
        )
    }
}

// MARK: - The card

/// One card: where it is from, its question, and under a line its answer. On
/// one made from tape the strips lift where they lie.
struct ReviewCard<MenuContent: View>: View {
    let card: Flashcard
    let deck: FlashcardDeck
    let isAnswerShown: Bool
    let show: () -> Void
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Text(Self.origin(of: card, in: deck))
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Menu { menu() } label: {
                    IconView(.more)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel("Card options")
            }
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.s)
            faces
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .reviewSurface()
        .contentShape(.rect)
        .onTapGesture { if !isAnswerShown { show() } }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var faces: some View {
        if card.isTaped {
            CardPicture(drawing: isAnswerShown ? card.lifted : card.question, notebook: deck.id, name: "\(card.id) \(isAnswerShown ? "lifted" : "taped")")
                .overlay { spoken(isAnswerShown ? "Answer: \(card.words.answer ?? "handwritten")" : question) }
        } else {
            GeometryReader { room in
                let share = Self.share(question: CardPicture.box(of: card.question).size, answer: CardPicture.box(of: card.answer).size, in: room.size)
                VStack(spacing: 0) {
                    CardPicture(drawing: card.question, notebook: deck.id, name: "\(card.id) question")
                        .overlay { spoken(question) }
                        .frame(height: room.size.height * share)
                    ZStack {
                        if isAnswerShown {
                            VStack(spacing: Spacing.l) {
                                Rectangle().fill(theme.hairline).frame(width: min(320, room.size.width), height: Macaron.line)
                                CardPicture(drawing: card.answer, notebook: deck.id, name: "\(card.id) answer")
                                    .overlay { spoken("Answer: \(card.words.answer ?? "handwritten")") }
                            }
                            .transition(.opacity)
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
    }

    private var question: String { "Question: \(card.words.question ?? "handwritten")" }

    /// A picture's words for VoiceOver, which has none of its own.
    private func spoken(_ words: String) -> some View {
        Color.clear.accessibilityElement().accessibilityLabel(words)
    }

    /// How much of the height the question has, the same before the answer is
    /// shown as after, so that nothing moves when it is.
    static func share(question: CGSize, answer: CGSize, in room: CGSize) -> CGFloat {
        func tall(_ size: CGSize) -> CGFloat {
            size.height * CardPicture.scale(of: CGRect(origin: .zero, size: size), in: CGSize(width: room.width, height: .greatestFiniteMagnitude))
        }
        let ask = tall(question), say = tall(answer)
        guard ask + say > 0 else { return 0.45 }
        return min(max(ask / (ask + say), 0.32), 0.62)
    }

    static func origin(of card: Flashcard, in deck: FlashcardDeck) -> String {
        guard let place = deck.place(of: card) else { return "From \(deck.name)" }
        return deck.isWhiteboard && deck.pages.count == 1 ? "From \(deck.name)" : "From \(deck.isWhiteboard ? "board" : "page") \(place) of \(deck.name)"
    }
}

// MARK: - The answers

/// Show answer, and then how well it was known, each with when it brings the
/// card back.
struct ReviewAnswers: View {
    let isAnswerShown: Bool
    let isNarrow: Bool
    let next: (CardAnswer) -> CardStanding.Next?
    let show: () -> Void
    let answer: (CardAnswer) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    static let height: CGFloat = 60

    var body: some View {
        Group {
            if !isAnswerShown {
                Button(action: show) {
                    Text("Show answer")
                        .font(Macaron.title(.body))
                        .foregroundStyle(theme.label(on: theme.ink).color)
                        .frame(maxWidth: .infinity, minHeight: Self.height)
                        .background(theme.ink.color, in: shape)
                        .contentShape(shape)
                }
                .buttonStyle(PressGive())
                .keyboardShortcut(.space, modifiers: [])
            } else if isNarrow || typeSize.isAccessibilitySize {
                Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
                    GridRow { button(.again); button(.hard) }
                    GridRow { button(.good); button(.easy) }
                }
            } else {
                HStack(spacing: Spacing.s) { ForEach(CardAnswer.allCases, id: \.self, content: button) }
            }
        }
        .transition(.opacity)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: MacaronRadius.panel, style: .continuous) }

    private func button(_ each: CardAnswer) -> some View {
        let when = next(each).map { ReviewView.when($0, from: .now) } ?? "", fill = each.fill(in: theme)
        return Button { answer(each) } label: {
            VStack(spacing: Spacing.xxs) {
                Text(each.title)
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.label(on: fill).color)
                Text(when)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.label(on: fill).color.opacity(0.8))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, Spacing.s)
            .frame(maxWidth: .infinity, minHeight: Self.height)
            .background(fill.color, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(PressGive())
        .keyboardShortcut(KeyEquivalent(each.key), modifiers: [])
        .accessibilityLabel("\(each.title), \(when)")
    }
}

extension CardAnswer {
    var title: String {
        switch self {
        case .again: "Again"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        }
    }

    var key: Character {
        switch self {
        case .again: "1"
        case .hard: "2"
        case .good: "3"
        case .easy: "4"
        }
    }

    /// The chrome, washed with the color it goes by: the theme's red, amber
    /// and green, and its accent.
    func fill(in theme: Theme) -> RGBA8 {
        let color = switch self {
        case .again: theme.recording
        case .hard: theme.secondary
        case .good: theme.known
        case .easy: theme.accent
        }
        return Theme.mix(theme.chrome, toward: color, theme.invertsMix ? 0.32 : 0.18)
    }
}

extension Theme {
    /// The green of its palette, whichever place that has.
    var known: RGBA8 {
        palette.max { Self.green($0) < Self.green($1) } ?? accent
    }

    private static func green(_ color: RGBA8) -> Int { 2 * Int(color.green) - Int(color.red) - Int(color.blue) }
}
