import SwiftUI
import TNAssistant
import TNEditor
import TNModel
import UIKit

/// An answer's card, as the conversation draws it: the tray, its title row,
/// and the card for its kind.
struct AskCardView: View {
    let card: AskCard
    let turn: AskTurn
    let ask: AskTab
    let editor: EditorViewModel

    var body: some View {
        let use = ask.cards.use(of: card, in: turn)
        Group {
            switch card {
            case .check(let check):
                CardTray(title: check.title, symbol: symbol, trailing: insert(use)) { CheckCard(check: check) }
            case .graph(let graph):
                CardTray(title: graph.title, symbol: symbol, trailing: insert(use)) { GraphCard(graph: graph, use: use) }
            case .flashcards(let flashcards):
                DeckCard(flashcards: flashcards, symbol: symbol, use: use)
            case .quiz(let quiz):
                QuizCard(quiz: quiz, symbol: symbol, use: use)
            case .table(let table):
                CardTray(title: table.title, symbol: symbol, trailing: insert(use)) { TableCard(table: table) }
            case .timeline(let timeline):
                CardTray(title: timeline.title, symbol: symbol, trailing: insert(use)) { TimelineCard(timeline: timeline, use: use) }
            case .plan(let plan):
                CardTray(title: plan.title, symbol: symbol, trailing: insert(use)) { PlanCard(plan: plan, use: use) }
            }
        }
        .environment(\.cardSources, CardSources(byNumber: turn.sources, open: ask.openSource))
    }

    private var symbol: Icon {
        switch card {
        case .check: .checklist
        case .graph: .graph
        case .flashcards: .cards
        case .quiz: .quiz
        case .table: .table
        case .timeline: .clock
        case .plan: .calendar
        }
    }

    @ViewBuilder private func insert(_ use: AskCardUse) -> some View {
        if !editor.isReading { CardInsert(use: use, editor: editor) }
    }
}

// MARK: - The tray

/// The recessed tray round a card: a title row, and what is under it on a
/// white card.
struct CardTray<Trailing: View, Content: View>: View {
    let title: String
    let symbol: Icon
    let trailing: Trailing
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            CardTitle(title: title, symbol: symbol) { trailing }
            content().cardFace()
        }
        .cardTray()
    }
}

/// A tray's title row: its kind's glyph, its name, and at the end what can
/// be done with it or how far through it the person is.
struct CardTitle<Trailing: View>: View {
    let title: String
    let symbol: Icon
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            IconView(symbol)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
                .accessibilityHidden(true)
            Text(title)
                .font(Macaron.title(.footnote))
                .foregroundStyle(theme.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.s)
            trailing()
        }
        .padding(.horizontal, Spacing.s)
        .padding(.top, Spacing.xs)
        .padding(.bottom, Spacing.s)
        .frame(minHeight: 32)
    }
}

/// How far through something the person is, at the end of its title row.
struct CardCount: View {
    let number: Int
    let total: Int

    @Environment(\.macaron) private var theme

    var body: some View {
        Text("\(number) of \(total)")
            .font(Macaron.body(.footnote).monospacedDigit())
            .foregroundStyle(theme.muted.color)
            .contentTransition(.numericText(value: Double(number)))
            .fixedSize()
    }
}

/// A button along a tray's foot: a white cap in the card's corner. Drawn 40
/// tall and touched through the tray's inset round it, which makes 44.
struct CardButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Macaron.title(.footnote))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background {
                    RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
                        .fill(theme.askCard.color)
                        .strokeBorder(theme.hairline, lineWidth: Macaron.line)
                }
                .contentShape(.rect.inset(by: -Spacing.xxs))
        }
        .buttonStyle(PressGive())
    }
}

/// The hairline between two rows of a card.
struct CardLine: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Rectangle().fill(theme.hairline).frame(height: Macaron.line)
    }
}

extension View {
    /// The white card inside a tray.
    func cardFace() -> some View { modifier(CardFace()) }
    /// The tray a card sits in.
    func cardTray() -> some View { modifier(CardTrayGround()) }
}

private struct CardFace: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.askCard.color, in: RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous))
    }
}

private struct CardTrayGround: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content
            .padding(MacaronRadius.trayInset)
            .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous))
    }
}

extension Theme {
    /// A line that is right and one that is not, a choice too: Slate's own
    /// green and red in every theme, since a theme's inks need have neither,
    /// and by night their twins, as ink is.
    var rightMark: RGBA8 { markInk(3) }
    var wrongMark: RGBA8 { markInk(2) }

    private func markInk(_ index: Int) -> RGBA8 {
        (invertsMix ? PageAppearance.dark : .light).draws(Theme.slate.palette[index])
    }

    /// The pen inks a card draws in, the first for a line of the person's
    /// work and for a graph's main curve: the theme's own, but for the
    /// near-black, which the words are in, and any violet, which is the
    /// assistant's marks on a page.
    var cardInks: [RGBA8] {
        palette.dropFirst().filter { !$0.isViolet }.map { (invertsMix ? PageAppearance.dark : .light).draws($0) }
    }
}

private extension RGBA8 {
    /// Between blue and magenta on the color wheel.
    var isViolet: Bool {
        let (r, g, b) = (Double(red), Double(green), Double(blue))
        let most = max(r, g, b), spread = most - min(r, g, b)
        guard spread > 0, most == b else { return false }
        return (240...300).contains(240 + 60 * (r - g) / spread)
    }
}

/// Whether a line or a choice was right: a tick or a cross, which its color
/// only repeats.
struct CardMark: View {
    let isRight: Bool

    @Environment(\.macaron) private var theme

    var body: some View {
        IconView(isRight ? .check : .close)
            .font(Macaron.title(.footnote))
            .foregroundStyle((isRight ? theme.rightMark : theme.wrongMark).color)
            .frame(width: Spacing.l)
            .accessibilityLabel(isRight ? "Right" : "Wrong")
            // The system reads a tick as a selection.
            .accessibilityRemoveTraits(.isSelected)
    }
}

// MARK: - Sources

/// The places a turn read, by number, and what opening one does.
struct CardSources {
    var byNumber: [Int: AskSource] = [:]
    var open: (AskSource) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var cardSources = CardSources()
    /// Drawn for a page rather than the pane: nothing to press, and all of
    /// it showing.
    @Entry var isCardPrint = false
}

/// The place a card's fact came from, which opens it. Nothing when the card
/// names no source, or one this chat was never given.
struct CardSourceChip: View {
    let number: Int?
    /// Set in a line of small words, with no capsule round it.
    var isInline = false

    @Environment(\.cardSources) private var sources
    @Environment(\.macaron) private var theme
    @Environment(\.isCardPrint) private var isPrint

    var body: some View {
        if let number, let source = sources.byNumber[number] {
            if !isPrint {
                Button { sources.open(source) } label: {
                    label(source)
                        // Its touch reaches past it, over the space round it.
                        .contentShape(.rect.inset(by: -(44 - Self.height) / 2))
                }
                .buttonStyle(PressGive())
                .accessibilityLabel("Open \(source.title)")
            } else if isInline {
                label(source)
            }
        }
    }

    private static let height: CGFloat = 24

    private func label(_ source: AskSource) -> some View {
        HStack(spacing: Spacing.xs) {
            IconView(.notebook)
                .font(Macaron.body(.caption2))
                .foregroundStyle(theme.muted.color)
            Text(source.title)
                .font(Macaron.body(.caption))
                .foregroundStyle((isInline ? theme.muted : theme.text).color)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, isInline ? 0 : Spacing.s)
        .frame(height: isInline ? nil : Self.height)
        .background(isInline ? .clear : theme.track, in: Capsule())
    }
}

// MARK: - Insert

/// Puts the card on the page the person is on, as a picture they can move
/// like any other.
struct CardInsert: View {
    let use: AskCardUse
    let editor: EditorViewModel

    @Environment(\.macaron) private var theme
    @Environment(\.cardSources) private var sources
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage: Equatable {
        case ready, inserting, inserted
    }

    @State private var stage = Stage.ready

    var body: some View {
        Button {
            guard stage != .inserting, let print = CardPrint.picture(of: use, sources: sources) else { return }
            stage = .inserting
            Task {
                stage = await editor.insertPicture(print.png, size: print.size) ? .inserted : .ready
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                IconView(stage == .inserted ? .check : .insert)
                    .font(Macaron.body(.footnote))
                Text(stage == .inserted ? "Inserted" : "Insert")
                    .font(Macaron.title(.footnote))
            }
            .foregroundStyle(theme.muted.color)
            .contentTransition(.opacity)
            .fixedSize()
            .contentShape(.rect.inset(by: -Spacing.m))
        }
        .buttonStyle(PressGive())
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: stage)
        .task(id: stage) {
            guard stage == .inserted else { return }
            // As long as Copy says it copied.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            stage = .ready
        }
        .accessibilityLabel(stage == .inserted ? "Inserted" : "Insert on page")
    }
}

/// A card as it is put on a page: its name and what is on it, on white and
/// by day whatever the app is drawn in, as an export is, with nothing to
/// press.
struct CardPrint: View {
    let use: AskCardUse

    @Environment(\.macaron) private var theme

    /// A page's column, about what the picture is set at on Letter paper, so
    /// its words come out the size they are in the pane.
    static let width: CGFloat = 368
    /// A table too wide for its words to wrap is as wide as it has to be.
    private var isTable: Bool { if case .table = use.card { true } else { false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(use.card.title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .padding(.horizontal, Spacing.m)
                .padding(.top, Spacing.m)
                .padding(.bottom, Spacing.s)
            switch use.card {
            case .check(let check): CheckCard(check: check)
            case .graph(let graph): GraphCard(graph: graph, use: use)
            case .table(let table): TableCard(table: table)
            case .timeline(let timeline): TimelineCard(timeline: timeline, use: use)
            case .plan(let plan): PlanCard(plan: plan, use: use)
            // Gone through, not looked at; neither offers Insert.
            case .flashcards, .quiz: EmptyView()
            }
        }
        .frame(minWidth: Self.width, maxWidth: isTable ? nil : Self.width, alignment: .leading)
        .fixedSize(horizontal: isTable, vertical: true)
        .background {
            RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
                .fill(theme.paper.color)
                .strokeBorder(theme.hairline, lineWidth: Macaron.line)
        }
    }

    /// The print as a PNG at three pixels a point, with its size.
    @MainActor
    static func picture(of use: AskCardUse, sources: CardSources) -> (png: Data, size: PixelSize)? {
        let renderer = ImageRenderer(
            content: CardPrint(use: use)
                .environment(\.macaron, .slate)
                .environment(\.colorScheme, .light)
                .environment(\.isCardPrint, true)
                .environment(\.cardSources, sources)
                .dynamicTypeSize(.large)
        )
        renderer.scale = 3
        guard let image = renderer.cgImage, let png = UIImage(cgImage: image).pngData() else { return nil }
        return (png, PixelSize(width: image.width, height: image.height))
    }
}
