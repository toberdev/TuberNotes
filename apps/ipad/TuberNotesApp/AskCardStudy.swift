import SwiftUI
import TNAssistant
import TNModel

// MARK: - Flashcards

/// One flashcard at a time: a tap turns it over, and Again or Got it brings
/// the next. The ones for again come round until there are none.
struct DeckCard: View {
    let flashcards: AskCard.Flashcards
    let symbol: Icon
    let use: AskCardUse

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Every card's face is at least this tall, so the buttons stay under
    /// the finger from one to the next.
    private static let height: CGFloat = 176

    var body: some View {
        VStack(spacing: MacaronRadius.trayInset) {
            VStack(spacing: 0) {
                CardTitle(title: flashcards.title, symbol: symbol) {
                    if use.deck.top != nil { CardCount(number: use.deck.position + 1, total: use.deck.round.count) }
                }
                ZStack {
                    if let top = use.deck.top {
                        Flashcard(card: flashcards.cards[top], height: Self.height, isTurned: use.isTurned) {
                            withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) { use.isTurned.toggle() }
                        }
                        // A card that comes round again is a new one on top.
                        .id([use.deck.round.count, use.deck.position])
                        .transition(.dealt(reduced: reduceMotion))
                    } else {
                        CardEnd(title: flashcards.cards.count == 1 ? "1 card done" : "All \(flashcards.cards.count) cards done")
                            .frame(minHeight: Self.height)
                            .cardFace()
                            .transition(.opacity)
                    }
                }
            }
            HStack(spacing: MacaronRadius.trayInset) {
                if use.deck.top != nil {
                    CardButton(title: "Again") { next(again: true) }
                    CardButton(title: "Got it") { next(again: false) }
                } else {
                    CardButton(title: "Start over") { change { use.deck.startOver() } }
                }
            }
        }
        .cardTray()
    }

    private func next(again: Bool) { change { use.deck.next(again: again) } }

    private func change(_ act: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
            act()
            use.isTurned = false
        }
    }
}

private extension AnyTransition {
    /// A card dealt off the deck: it goes the way the deck is gone through
    /// as the next one comes up from under it.
    static func dealt(reduced: Bool) -> AnyTransition {
        reduced ? .opacity : .asymmetric(
            insertion: .scale(scale: 0.96).combined(with: .opacity),
            removal: .offset(x: -Spacing.xxxxl).combined(with: .opacity)
        )
    }
}

/// A flashcard, its two sides back to back, turned about its upright axis.
private struct Flashcard: View {
    let card: AskCard.Flashcards.Card
    let height: CGFloat
    let isTurned: Bool
    let onTurn: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Both sides are laid out, so the card keeps its size as it turns.
        ZStack {
            if reduceMotion {
                side(card.front, isBack: false).opacity(isTurned ? 0 : 1)
                side(card.back, isBack: true).opacity(isTurned ? 1 : 0)
            } else {
                side(card.front, isBack: false).modifier(Turn(angle: isTurned ? 180 : 0, isBack: false))
                side(card.back, isBack: true).modifier(Turn(angle: isTurned ? 180 : 0, isBack: true))
            }
        }
        .contentShape(.rect)
        .onTapGesture(perform: onTurn)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isTurned ? card.back : card.front)
        .accessibilityHint("Turns the card over")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTurn() }
    }

    private func side(_ words: String, isBack: Bool) -> some View {
        FlashcardSide(words: words, source: card.source, height: height)
            .allowsHitTesting(isBack == isTurned)
    }
}

private struct FlashcardSide: View {
    let words: String
    let source: Int?
    let height: CGFloat

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(words)
            .font(Macaron.body(.body))
            .foregroundStyle(theme.text.color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: height - 2 * Self.foot)
            .padding(.vertical, Self.foot)
            .padding(.horizontal, Spacing.l)
            .overlay(alignment: .bottom) {
                CardSourceChip(number: source).padding(.bottom, Spacing.m)
            }
            .cardFace()
    }

    /// Room under the words for the chip, and as much over them, so they
    /// stay in the middle.
    private static let foot = Spacing.xxxl
}

/// One side of a card that is turning. Which side shows is read off the
/// angle as it goes, so it changes edge on and not at either end.
private struct Turn: ViewModifier, Animatable {
    var angle: Double
    let isBack: Bool

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(isBack ? angle - 180 : angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
            .opacity((angle > 90) == isBack ? 1 : 0)
    }
}

/// What a deck or a quiz ends on.
private struct CardEnd<Under: View>: View {
    let title: String
    @ViewBuilder var under: () -> Under

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.m) {
            Text(title)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
            under()
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity)
    }
}

extension CardEnd where Under == EmptyView {
    init(title: String) { self.init(title: title) { EmptyView() } }
}

// MARK: - Quiz

/// One question at a time, its choices in rows. The first choice made
/// stands: it is marked where it is, with the right one, and why under them.
struct QuizCard: View {
    let quiz: AskCard.Quiz
    let symbol: Icon
    let use: AskCardUse

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let current = use.quiz.current {
                question(quiz.questions[current], at: current)
                    .id(current)
                    .transition(.opacity)
            } else {
                result.transition(.opacity)
            }
        }
        .cardTray()
    }

    private func question(_ question: AskCard.Quiz.Question, at index: Int) -> some View {
        let chosen = use.quiz.chosen[index]
        return VStack(spacing: 0) {
            CardTitle(title: question.ask, symbol: symbol) { CardCount(number: index + 1, total: quiz.questions.count) }
            VStack(spacing: 0) {
                ForEach(question.choices.indices, id: \.self) { choice in
                    if choice > 0 { CardLine() }
                    row(question, choice: choice, chosen: chosen)
                }
            }
            .cardFace()
            if chosen != nil {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(question.why)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.text.color)
                        .fixedSize(horizontal: false, vertical: true)
                    CardSourceChip(number: question.source)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.m)
                .transition(.opacity)
                CardButton(title: index + 1 < quiz.questions.count ? "Next" : "See the score") {
                    withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { use.quiz.next() }
                }
                .transition(.opacity)
            }
        }
    }

    private func row(_ question: AskCard.Quiz.Question, choice: Int, chosen: Int?) -> some View {
        let isChosen = chosen == choice, isAnswer = question.answer == choice
        // Once answered, the two that matter stay in the ink.
        let isQuiet = chosen != nil && !isChosen && !isAnswer
        return Button {
            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { use.quiz.choose(choice) }
        } label: {
            HStack(spacing: Spacing.m) {
                Text(Self.letters[choice])
                    .font(Macaron.title(.caption))
                    .foregroundStyle((isChosen ? theme.label(on: theme.ink) : theme.muted).color)
                    .frame(width: Macaron.heldSwatch, height: Macaron.heldSwatch)
                    .background(isChosen ? theme.ink.color : theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous))
                Text(question.choices[choice])
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle((isQuiet ? theme.muted : theme.text).color)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if chosen != nil, isChosen || isAnswer {
                    CardMark(isRight: isAnswer).transition(.appear(reduced: reduceMotion))
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(RowPress())
        .allowsHitTesting(chosen == nil)
    }

    /// A choice's letter; a quiz has five choices at most.
    private static let letters = ["A", "B", "C", "D", "E"]

    /// The count at the end, and which were which.
    private var result: some View {
        VStack(spacing: 0) {
            CardTitle(title: quiz.title, symbol: symbol) { EmptyView() }
            CardEnd(title: "\(use.quiz.score) of \(quiz.questions.count) right") {
                HStack(spacing: Spacing.s) {
                    ForEach(use.quiz.right.indices, id: \.self) { CardMark(isRight: use.quiz.right[$0]) }
                }
            }
            .frame(minHeight: 120)
            .cardFace()
            CardButton(title: "Try again") {
                withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { use.quiz.startOver() }
            }
            .padding(.top, MacaronRadius.trayInset)
        }
    }
}

/// A row pressed into the hover gray.
private struct RowPress: ButtonStyle {
    @Environment(\.macaron) private var theme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(theme.hairline.opacity(configuration.isPressed ? 1 : 0))
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

// MARK: - Timeline

/// Events along a line by when they were. One is chosen, and its words are
/// under the line; a tap or a finger drawn along the line chooses the
/// nearest.
struct TimelineCard: View {
    let timeline: AskCard.Timeline
    let use: AskCardUse

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCardPrint) private var isPrint

    private static let dot: CGFloat = 10
    private static let chosenDot: CGFloat = 16

    private var events: [AskCard.Timeline.Event] { timeline.events }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            line
            HStack {
                Text(ends.0)
                Spacer()
                Text(ends.1)
            }
            .font(Macaron.body(.caption).monospacedDigit())
            .foregroundStyle(theme.muted.color)
            .padding(.bottom, Spacing.m)
            CardLine()
            if isPrint { list } else { chosen }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.xs)
    }

    /// The first and last years, or the dates themselves when the whole line
    /// is a year or two, or too long ago for a year to say anything.
    private var ends: (String, String) {
        let from = events[0].year.rounded(.down), to = events[events.count - 1].year.rounded(.down)
        guard to - from >= 2, abs(from) < 10_000 else { return (events[0].date, events[events.count - 1].date) }
        func words(_ year: Double) -> String { year < 0 ? "\(Int(-year)) BC" : "\(Int(year))" }
        return (words(from), words(to))
    }

    private var line: some View {
        GeometryReader { proxy in
            let along = TimelineSpread.places(of: events.map(\.year), across: proxy.size.width, inset: Self.chosenDot / 2, apart: Self.dot + Spacing.xs)
            ZStack {
                Rectangle()
                    .fill(theme.edge)
                    .frame(height: Macaron.line)
                ForEach(events.indices, id: \.self) { index in
                    let isChosen = index == use.event && !isPrint
                    Circle()
                        .fill((isChosen ? theme.ink : theme.muted).color)
                        .strokeBorder(theme.askCard.color, lineWidth: Macaron.heldRing)
                        .frame(width: isChosen ? Self.chosenDot : Self.dot, height: isChosen ? Self.chosenDot : Self.dot)
                        .position(x: along[index], y: proxy.size.height / 2)
                        .zIndex(isChosen ? 1 : 0)
                }
            }
            .contentShape(.rect)
            .gesture(SpatialTapGesture().onEnded { choose(nearest: $0.location.x, of: along) })
            .gesture(SidewaysDrag { point, _ in choose(nearest: point.x, of: along) })
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel(timeline.title)
        .accessibilityValue("\(events[use.event].title), \(events[use.event].date)")
        .accessibilityAdjustableAction { direction in
            choose(direction == .increment ? min(use.event + 1, events.count - 1) : max(use.event - 1, 0))
        }
    }

    private func choose(nearest x: CGFloat, of along: [CGFloat]) {
        if let nearest = along.indices.min(by: { abs(along[$0] - x) < abs(along[$1] - x) }) { choose(nearest) }
    }

    private func choose(_ index: Int) {
        guard index != use.event else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { use.event = index }
    }

    private var chosen: some View {
        // Laid out at the tallest event's height, so the answer under the
        // card holds still from one to the next.
        ZStack(alignment: .topLeading) {
            ForEach(events.indices, id: \.self) { index in
                let event = events[index], isChosen = index == use.event
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(event.title)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Spacing.s) {
                        Text(event.date)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                        Spacer(minLength: 0)
                        CardSourceChip(number: event.source)
                    }
                    .frame(minHeight: 24)
                }
                .opacity(isChosen ? 1 : 0)
                .allowsHitTesting(isChosen)
                .accessibilityHidden(!isChosen)
            }
        }
        .padding(.vertical, Spacing.m)
    }

    /// Every event, for a page, where none can be chosen.
    private var list: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(events.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    Text(events[index].date)
                        .font(Macaron.body(.footnote).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .frame(width: 136, alignment: .leading)
                    Text(events[index].title)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.text.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, Spacing.m)
    }
}

/// Where along a line the events go.
enum TimelineSpread {
    /// By year, from `inset` to `inset` short of the end, and no two nearer
    /// than `apart`: where dates crowd, they are moved off each other as
    /// little as makes them so, in order, and closer than that only when
    /// there are more than the line has room for.
    static func places(of years: [Double], across width: CGFloat, inset: CGFloat, apart: CGFloat) -> [CGFloat] {
        guard let first = years.first, let last = years.last, years.count > 1 else { return years.map { _ in width / 2 } }
        let room = max(0, width - 2 * inset)
        let gap = min(apart, room / CGFloat(years.count - 1))
        guard last > first else { return years.indices.map { inset + (room - gap * CGFloat(years.count - 1)) / 2 + gap * CGFloat($0) } }
        var places = years.map { inset + room * CGFloat(($0 - first) / (last - first)) }
        for index in places.indices.dropFirst() { places[index] = max(places[index], places[index - 1] + gap) }
        // Pushed past the end, back from it.
        places[places.count - 1] = min(places[places.count - 1], inset + room)
        for index in places.indices.dropLast().reversed() { places[index] = min(places[index], places[index + 1] - gap) }
        return places
    }
}
