import SwiftUI
import TNAssistant
import TNModel

/// What the assistant did on its way to an answer. While it works, the steps
/// are listed as they come, down a thin thread, the one under way last;
/// when the answer is in, they fold into one line that opens them again.
struct AskSteps: View {
    let turn: AskTurn
    /// What it is thinking about now, in the provider's words.
    let thought: String?
    let openSource: (AskSource) -> Void
    /// The person's word on the change a step asks about.
    let answerProposal: (Bool) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOpen = LaunchScene.current.askMenu == .steps

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !turn.isOpen, let summary = AskSummary.words(for: turn) {
                fold(summary).transition(.opacity)
            }
            if turn.isOpen || isOpen {
                list
                    .padding(.top, turn.isOpen ? 0 : Spacing.xs)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fold(_ summary: String) -> some View {
        Button {
            withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { isOpen.toggle() }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(summary)
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .multilineTextAlignment(.leading)
                IconView(.chevronDown)
                    .font(Macaron.title(.caption2))
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .foregroundStyle(theme.muted.color)
            .frame(minHeight: 28)
            // A whole touch, though the line sits close to what is round it.
            .contentShape(Rectangle().inset(by: -Spacing.s))
        }
        .buttonStyle(PressGive())
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    private var list: some View {
        let live = liveStep
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(turn.steps) { step in
                AskStepRow(
                    step: step, isLive: step.id == live, isLast: step.id == turn.steps.last?.id,
                    openSource: openSource, answerProposal: answerProposal
                )
                .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: turn.steps)
    }

    /// The step under way: the last tool still running, or, between tools,
    /// the thought it is on.
    private var liveStep: String? {
        guard turn.isOpen else { return nil }
        if let running = turn.steps.last(where: { $0.state == .running }) { return running.id }
        guard let thought, let last = turn.steps.last, last.kind == .thought, last.did == thought else { return nil }
        return last.id
    }
}

/// One step: its kind's glyph on the thread, what it did, and the pages it
/// did it with. A thought is a quieter line with a dot for a glyph. One
/// that failed or was turned down says so under what it would have done.
private struct AskStepRow: View {
    let step: AskStep
    let isLive: Bool
    let isLast: Bool
    let openSource: (AskSource) -> Void
    let answerProposal: (Bool) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsAll = false

    /// The thread's glyphs: how wide their column is, and how tall a line of
    /// words beside them.
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 20
    /// How many pages a step names before it says how many more there are.
    private static let most = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            // The question says what it would do, in the step's own place.
            if case .asking(let proposal) = step.state {
                AskProposalCard(proposal: proposal, answer: answerProposal)
                    .transition(.appear(reduced: reduceMotion))
            } else {
                words
                if !step.sources.isEmpty { sources }
            }
        }
        .padding(.leading, glyph + Spacing.s)
        .padding(.bottom, isLast ? 0 : Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .topLeading) { thread }
    }

    private var thread: some View {
        VStack(spacing: Spacing.xxs) {
            Group {
                if step.kind == .thought {
                    Circle().fill(isLive ? theme.text.color : theme.faint.color).frame(width: 5, height: 5)
                } else {
                    IconView(step.kind.symbol)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle((isLive ? theme.text : theme.muted).color)
                }
            }
            .frame(width: glyph, height: glyph)
            if !isLast {
                Rectangle().fill(theme.edge).frame(width: Macaron.line).frame(maxHeight: .infinity)
            }
        }
        .padding(.bottom, isLast ? 0 : Spacing.xxs)
        .accessibilityHidden(true)
    }

    @ViewBuilder private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch step.state {
            case .running, .asking:
                shown(step.doing)
            case .done:
                shown(step.did)
            case .skipped, .failed:
                shown(step.doing)
                Text(step.state == .skipped ? "Skipped" : "Didn't work")
                    .font(Macaron.body(.caption))
                    .foregroundStyle(theme.muted.color)
            }
        }
    }

    private func shown(_ words: String) -> some View {
        AskShimmer(words: words, isOn: isLive)
            .font(Macaron.body(step.kind == .thought ? .footnote : .subheadline))
            .foregroundStyle((isLive || isPlain ? theme.text : theme.muted).color)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            // The first line's middle is the glyph's.
            .padding(.vertical, step.kind == .thought ? Spacing.xxs : 0)
    }

    /// An action that came off, in the ink rather than muted.
    private var isPlain: Bool {
        guard step.kind != .thought else { return false }
        switch step.state {
        case .done, .asking, .running: return true
        case .skipped, .failed: return false
        }
    }

    private var sources: some View {
        let shown = showsAll || step.sources.count <= Self.most + 1 ? step.sources : Array(step.sources.prefix(Self.most))
        return MacaronRun {
            ForEach(shown) { source in
                AskSourceChip(words: source.chip) { openSource(source) }
                    .accessibilityLabel("Open \(source.title)")
            }
            if shown.count < step.sources.count {
                AskSourceChip(words: "\(step.sources.count - shown.count) more") {
                    withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { showsAll = true }
                }
            }
        }
    }
}

private struct AskSourceChip: View {
    let words: String
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Text(words)
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, Spacing.s)
                .frame(height: 28)
                .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
                // As much of a touch as the row of them leaves room for.
                .contentShape(Rectangle().inset(by: -Spacing.xs))
        }
        .buttonStyle(PressGive())
    }
}

extension AskSource {
    /// Its title, short enough for a chip: a long name is cut after a word,
    /// never the page.
    var chip: String {
        let most = 18
        guard name.count > most else { return title }
        var cut = name.prefix(most)
        if let space = cut.lastIndex(of: " ") { cut = cut[..<space] }
        return "\(cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)))…, \(shortPlace)"
    }
}

extension AskStep.Kind {
    var symbol: Icon {
        switch self {
        case .thought: .dot
        case .look: .eye
        case .search: .search
        case .read: .read
        case .note: .write
        case .card: .cards
        case .write: .typeText
        case .organize: .folder
        case .remember: .remember
        case .web: .web
        case .code: .code
        }
    }
}

/// A change the assistant asks to make, in the tray: what it is, and the
/// two answers. The step waits on one of them.
struct AskProposalCard: View {
    let proposal: AskProposal
    let answer: (Bool) -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.xs) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(proposal.title)
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                if !proposal.detail.isEmpty {
                    Text(proposal.detail)
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(8)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.m)
            .background(theme.askCard.color, in: RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous))
            HStack(spacing: Spacing.xs) {
                button("Not now", isMain: false) { answer(false) }
                button("Go ahead", isMain: true) { answer(true) }
            }
        }
        .padding(MacaronRadius.trayInset)
        .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous))
    }

    private func button(_ title: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let shape = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle((isMain ? theme.label(on: theme.ink) : theme.text).color)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background((isMain ? theme.ink : theme.askCard).color, in: shape)
                .contentShape(Rectangle().inset(by: -Spacing.xs))
        }
        .buttonStyle(PressGive())
    }
}

/// Words a light passes slowly over while what they say is going on. The
/// words are laid out once; only how strongly each letter is drawn changes.
struct AskShimmer: View {
    let words: String
    let isOn: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How long the light takes to cross and come again, in seconds.
    nonisolated static let pass: TimeInterval = 2.4

    var body: some View {
        let isMoving = isOn && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !isMoving)) { context in
            let along = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.pass) / Self.pass
            Text(verbatim: words).textRenderer(Light(along: isMoving ? along : nil, rest: isOn ? 0.62 : 1))
        }
    }

    private struct Light: TextRenderer {
        /// How far the light has got, from 0 to 1; nil with none.
        let along: Double?
        /// How strongly a letter away from the light is drawn.
        let rest: Double

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            let width = layout.map { $0.typographicBounds.rect.maxX }.max() ?? 0
            let reach = 56.0
            for line in layout {
                for run in line {
                    for letter in run {
                        var lit = context
                        lit.opacity = rest
                        if let along {
                            let front = -reach + (width + 2 * reach) * along
                            let near = max(0, 1 - abs(letter.typographicBounds.rect.midX - front) / reach)
                            lit.opacity = rest + (1 - rest) * near * near * (3 - 2 * near)
                        }
                        lit.draw(letter)
                    }
                }
            }
        }
    }
}

/// A finished turn's steps in one line.
enum AskSummary {
    /// "Read 5 pages in 3 notebooks, 12 s", or whatever it did most to the
    /// point; nil for a turn with no steps.
    static func words(for turn: AskTurn) -> String? {
        guard !turn.steps.isEmpty else { return nil }
        let time = turn.seconds.map(time)
        guard let deed = deed(of: turn.actions.filter { $0.state == .done }) else {
            // Nothing it tried came off, or it only thought.
            guard turn.actions.isEmpty else { return joined(turn.actions.count == 1 ? "1 step" : "\(turn.actions.count) steps", time) }
            return time.map { "Thought for \($0)" } ?? "Thought"
        }
        return joined(deed, time)
    }

    private static func joined(_ words: String, _ time: String?) -> String { time.map { "\(words), \($0)" } ?? words }

    private static func deed(of done: [AskStep]) -> String? {
        guard let first = done.first else { return nil }
        var pages: Set<PageID> = [], notebooks: Set<NotebookID> = []
        var read: AskSource?, boards = 0
        for source in done.filter({ $0.kind == .read || $0.kind == .look }).flatMap(\.sources) {
            if pages.insert(source.page).inserted, source.isBoard { boards += 1 }
            notebooks.insert(source.notebook)
            read = source
        }
        if let read {
            if pages.count == 1 { return "Read \(read.chip)" }
            let kind = boards == 0 ? "pages" : boards == pages.count ? "boards" : "pages and boards"
            return "Read \(pages.count) \(kind) in \(notebooks.count == 1 ? read.name : "\(notebooks.count) notebooks")"
        }
        if done.contains(where: { $0.kind == .search }) { return "Searched your notes" }
        if done.count == 1 { return first.did }
        if done.contains(where: { $0.kind == .web }) { return "Searched the web" }
        let notes = done.count { $0.kind == .note }
        return notes == done.count ? "Wrote \(notes) notes" : "\(done.count) steps"
    }

    /// "4 s", "1 min 12 s".
    static func time(_ seconds: Double) -> String {
        let whole = max(1, Int(seconds.rounded()))
        guard whole >= 60 else { return "\(whole) s" }
        return whole % 60 == 0 ? "\(whole / 60) min" : "\(whole / 60) min \(whole % 60) s"
    }
}
