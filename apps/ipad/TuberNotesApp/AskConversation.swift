import SwiftUI
import TNAssistant
import TNEditor
import TNModel
import UIKit

// MARK: - The conversation

/// The tab's turns, newest last. A question just asked is brought to the
/// top, with the room below it for its answer, which streams in under it
/// without pulling the view down; a button takes the person to the end when
/// the answer runs past it. With nothing asked yet it is empty: the
/// quick questions are in the composer's + menu, so nothing in the pane
/// competes with the field.
struct AskConversation: View {
    let session: AskSession
    let ask: AskTab
    let editor: EditorViewModel
    @Binding var flight: AskFlight?

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var position = ScrollPosition(idType: UInt64.self)
    /// The height the turns are shown in, so the newest can fill it.
    @State private var viewport: CGFloat = 0
    @State private var isAtEnd = true
    /// The question held at the top, until the person scrolls.
    @State private var held: UInt64?

    private static let gap = Spacing.xxl
    private static let top = Spacing.s
    /// How far up from the composer the words begin to go.
    private static let foot = Spacing.l
    private static let leastForButton: CGFloat = 160

    var body: some View {
        let sources = session.sources, links = session.links
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.gap) {
                ForEach(session.turns) { turn in
                    if let summary = session.summary, turn.id == firstSinceCompacting(summary) {
                        AskCompactedLine().padding(.horizontal, Spacing.l)
                    }
                    AskTurnView(
                        turn: turn, sources: sources, links: links, ask: ask, editor: editor,
                        isFlying: flight?.turn == turn.id,
                        onLanding: { frame in if flight?.turn == turn.id, flight?.to != frame { flight?.to = frame } },
                        onRetry: session.retry
                    )
                    // The newest fills the view, so it can stand at the top.
                    .frame(minHeight: turn.id == session.turns.last?.id ? max(0, viewport - Self.top) : nil, alignment: .top)
                    // In the turn, not round them all: a turn brought to the
                    // top is brought to the leading edge too.
                    .padding(.horizontal, Spacing.l)
                }
            }
            .scrollTargetLayout()
            .padding(.top, Self.top)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($position, anchor: .top)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .sizeChanges)
        .onScrollGeometryChange(for: CGFloat.self) { $0.containerSize.height } action: { _, height in viewport = height }
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 24
        } action: { _, atEnd in
            withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) { isAtEnd = atEnd }
        }
        .onChange(of: session.turns.last?.id) { _, newest in
            held = newest
            if newest != nil { bringUp() }
        }
        // The composer closing and the keyboard going both leave more room,
        // and the question that was as far up as it could go goes the rest.
        .onChange(of: viewport) { if held != nil { bringUp() } }
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { held = nil }
        }
        // An answer running on under the composer goes out before its edge.
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.foot)
            }
        }
        .overlay(alignment: .bottom) {
            // With the keyboard up there can be too little of the
            // conversation left to put a button over.
            if !isAtEnd, !session.turns.isEmpty, viewport > Self.leastForButton {
                toEnd
                    .padding(.bottom, Spacing.s)
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: session.turns.isEmpty)
    }

    /// The turn the chat went on with once it was compacted.
    private func firstSinceCompacting(_ summary: ChatSummary) -> UInt64? {
        session.turns.indices.contains(summary.turns) ? session.turns[summary.turns].id : nil
    }

    /// Brings the question held to the top.
    private func bringUp() {
        // Laid out first, then brought to the top.
        Task { @MainActor in
            guard let held else { return }
            // On the pane's spring, the one the question's words fly up on,
            // so the two arrive together.
            withAnimation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion)) {
                position.scrollTo(id: held, anchor: .top)
            }
        }
    }

    /// Down to the end of the answer.
    private var toEnd: some View {
        ScrollToEndButton(name: "Scroll to the end") {
            held = nil
            withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                position.scrollTo(edge: .bottom)
            }
        }
    }
}

/// Down to the end of words that are still coming, or to where they are
/// being played, on the glass.
struct ScrollToEndButton: View {
    let name: String
    var pointsUp = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            IconView(pointsUp ? .arrowUp : .arrowDown)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(width: 36, height: 36)
                .frostedGlass(in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// A plain button that gives a little under the finger.
struct PressGive: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}

// MARK: - A question on its way

/// A question just sent, flying from the composer to its bubble: the words
/// as they were typed, where they were, and, once the bubble is laid out,
/// where they land. The bubble shows its own words when they have landed.
struct AskFlight: Equatable {
    let turn: UInt64
    let words: String
    /// Where the words were in the composer, in the pane's coordinates.
    let from: CGRect
    /// Where they go in their bubble, once it is laid out.
    var to: CGRect?
    /// How far along: 0 in the composer, 1 in the bubble.
    var progress: Double = 0
}

/// The words in flight, drawn over the pane.
struct AskFlightWords: View {
    let flight: AskFlight

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(flight.words)
            .font(AskType.words)
            .foregroundStyle(theme.text.color)
            .modifier(FlightPath(progress: flight.progress, from: flight.from, to: flight.to ?? flight.from))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The words' frame along the way. Only the progress animates: the landing
/// follows the bubble live, so words aimed at a bubble that is still being
/// scrolled into place arrive where it ends up.
private struct FlightPath: ViewModifier, Animatable {
    var progress: Double
    let from: CGRect
    let to: CGRect

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let t = CGFloat(progress)
        let width = from.width + (to.width - from.width) * t
        content
            .frame(width: max(1, width), alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .offset(x: from.minX + (to.minX - from.minX) * t, y: from.minY + (to.minY - from.minY) * t)
    }
}

/// The sizes the conversation sets words at.
enum AskType {
    /// A question, in the composer and in its bubble, the same size in both
    /// so it flies without changing.
    static let words = Macaron.body(.subheadline)
    /// An answer.
    static let answer = Macaron.body(.subheadline)
    /// The headings in one, close to its own size: it stands beside a page.
    static let heading = Macaron.title(.body), subheading = Macaron.title(.subheadline)
    // macaron: one-off code lines up only in a font whose letters are as wide as each other.
    static let code = Font.system(.footnote, design: .monospaced)
}

// MARK: - A turn

private struct AskTurnView: View {
    let turn: AskTurn
    /// Every place the conversation has read, for the answer's citations.
    let sources: [Int: AskSource]
    let links: [Int: AskLink]
    let ask: AskTab
    let editor: EditorViewModel
    let isFlying: Bool
    let onLanding: (CGRect) -> Void
    let onRetry: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            question
            if !isFlying, !turn.steps.isEmpty {
                AskSteps(
                    turn: turn, thought: turn.isOpen ? ask.session.thought : nil,
                    openSource: { ask.openSource($0) }, answerProposal: ask.session.answerProposal
                )
                .transition(.opacity)
            }
            answer
            if !turn.notes.isEmpty {
                AskNoteTray(notes: turn.notes, images: turn.images, ask: ask, editor: editor)
                    .transition(.appear(reduced: reduceMotion))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: phase)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: turn.notes.isEmpty)
    }

    /// Where the answer is, as the view changes with it: the dot while
    /// nothing has come, the steps on the way to it, the words, then how it
    /// ended.
    private enum Phase: Equatable {
        case flying, waiting, steps, words, ended
    }

    private var phase: Phase {
        if isFlying { return .flying }
        guard turn.isOpen else { return .ended }
        if !turn.parts.isEmpty { return .words }
        return turn.steps.isEmpty ? .waiting : .steps
    }

    /// The question, at the trailing side, with what it carried under it.
    @ViewBuilder private var question: some View {
        if !turn.question.isEmpty || !turn.attachments.isEmpty {
            VStack(alignment: .trailing, spacing: Spacing.s) {
                if !turn.question.isEmpty {
                    let shape = RoundedRectangle(cornerRadius: AskTurnView.bubbleRadius, style: .continuous)
                    Text(turn.question)
                        .font(AskType.words)
                        .foregroundStyle(theme.text.color)
                        .textSelection(.enabled)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(AskPane.space)) } action: { frame in
                            if isFlying { onLanding(frame) }
                        }
                        // Hidden while its words fly in, and shown the moment
                        // they land, with no fade: the words in flight are
                        // gone in the same frame.
                        .opacity(isFlying ? 0 : 1)
                        .animation(nil, value: isFlying)
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, Spacing.s)
                        .background {
                            shape.fill(theme.track)
                                .scaleEffect(isFlying ? 0.9 : 1)
                                .opacity(isFlying ? 0 : 1)
                                .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isFlying)
                        }
                }
                if !turn.attachments.isEmpty {
                    HStack(spacing: Spacing.xs) {
                        ForEach(turn.attachments, id: \.self) { attachment in
                            Label(attachment.title, icon: attachment.title.hasPrefix("Selection") ? .lasso : attachment.title.hasPrefix("Board") ? .whiteboard : .page)
                                .font(Macaron.body(.caption))
                                .foregroundStyle(theme.muted.color)
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    .opacity(isFlying ? 0 : 1)
                    .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isFlying)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, Spacing.xxxl)
        }
    }

    /// A question's bubble: a pane's corner, as round as a capsule on one
    /// line and no rounder on several.
    static let bubbleRadius = MacaronRadius.panel

    @ViewBuilder private var answer: some View {
        switch phase {
        case .flying, .steps:
            EmptyView()
        case .waiting:
            AskThinking()
                .transition(reduceMotion ? .opacity : .scale(scale: 0.2).combined(with: .opacity))
        case .words, .ended:
            VStack(alignment: .leading, spacing: Spacing.s) {
                if !turn.parts.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        ForEach(Array(turn.parts.enumerated()), id: \.offset) { index, part in
                            switch part {
                            case .words(let words):
                                AskAnswerWords(
                                    text: words, sources: sources, links: links, isArriving: turn.isOpen && index == turn.parts.count - 1,
                                    openSource: { ask.openSource($0) }
                                )
                            case .card(let card):
                                AskCardView(card: card, turn: turn, ask: ask, editor: editor)
                                    .transition(.appear(reduced: reduceMotion))
                            }
                        }
                    }
                }
                ending
            }
        }
    }

    /// The answer's words as they are copied: no marks, its citations by name.
    private var copied: String { AskMarkdown(turn.answer, sources: sources, links: links).plain }

    /// How the answer ended, and what can be done with it.
    @ViewBuilder private var ending: some View {
        switch turn.state {
        case .waiting, .streaming:
            EmptyView()
        case .ended(.finished), .ended(.calls), .ended(.paused):
            actions
        case .ended(.cutOff):
            AskNotice(symbol: .cut, text: "Cut off here")
            actions
        case .ended(.declined):
            AskNotice(symbol: .hand, text: "\(turn.provider.name) declined to answer this.")
        case .stopped:
            AskNotice(symbol: .stop, text: "Stopped")
            if !turn.answer.isEmpty || !turn.remembered.isEmpty { actions }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                AskNotice(symbol: .alert, text: failure.words(from: turn.provider))
                if failure.isRetryable {
                    AskTextButton(title: "Retry", action: onRetry)
                } else if failure == .planLimitReached {
                    // ChatGPT's settings say which limit, and for how long.
                    AskTextButton(title: "Manage usage") { openURL(ChatGPTAuthority.usage) }
                } else if failure.needsAccount {
                    AskConnectButton(provider: turn.provider)
                }
            }
            .transition(.opacity)
        }
    }

    /// What can be done with the answer: copy its words, and go to what was
    /// remembered from it.
    @ViewBuilder private var actions: some View {
        if !turn.answer.isEmpty || !turn.remembered.isEmpty {
            AskAnswerActions(answer: turn.answer.isEmpty ? nil : copied, openMemory: turn.remembered.isEmpty ? nil : { ask.openMemory() })
                .transition(.opacity)
        }
    }
}

extension AskFailure {
    /// Each way an answer can fail, said as what went wrong and then, in a
    /// sentence of its own, what to do.
    func words(from provider: ProviderID) -> String {
        switch self {
        case .noKey: "\(provider.name) isn't connected."
        case .keyRefused: "\(provider.name) refused the key. Check it in Settings."
        case .rateLimited(let wait): wait.map { "Too many questions at once. Try again in \($0) s." } ?? "Too many questions at once. Try again shortly."
        case .busy: "\(provider.name) is busy. Try again shortly."
        case .offline: "You're offline."
        case .refused(let message): message
        case .broken: "The answer broke off."
        case .signInEnded: "ChatGPT ended this iPad's sign-in."
        case .planLimitReached: "You've reached a ChatGPT usage limit."
        case .planNotEligible: "ChatGPT plan usage isn't offered to this account or workspace."
        }
    }

    /// A failure an account fixes: none to ask on, or one that ended.
    var needsAccount: Bool {
        switch self {
        case .noKey, .keyRefused, .signInEnded: true
        default: false
        }
    }
}

/// Nothing has come yet: one dot in the ink, breathing, where the answer's
/// first word will be.
struct AskThinking: View {
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .fill(theme.text.color)
            .frame(width: 12, height: 12)
            .phaseAnimator([false, true]) { dot, isFull in
                dot
                    .scaleEffect(reduceMotion || isFull ? 1 : 0.72)
                    .opacity(isFull ? 1 : 0.45)
            } animation: { _ in MacaronCurve.linger }
            // On the first line, where the words will start.
            .frame(height: 20)
            .accessibilityLabel("Answering")
    }
}

/// What can be done with an answer that has ended: copy it, and see what was
/// remembered from it.
private struct AskAnswerActions: View {
    /// Nil for an answer with no words to copy.
    let answer: String?
    /// Nil when nothing was remembered.
    let openMemory: (() -> Void)?

    @State private var isCopied = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let answer {
                PaneButton(name: isCopied ? "Copied" : "Copy", icon: isCopied ? .check : .copy) {
                    UIPasteboard.general.string = answer
                    isCopied = true
                }
                // Its touch reaches back past the answer's edge, so the
                // glyph lines up with the words.
                .padding(.leading, -Spacing.m)
            }
            if let openMemory {
                Button(action: openMemory) {
                    AskNotice(symbol: AskStep.Kind.remember.symbol, text: "Remembered")
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
            }
        }
        .task(id: isCopied) {
            guard isCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            isCopied = false
        }
    }
}

/// Where the model's own memory of the chat above is a summary.
private struct AskCompactedLine: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: Spacing.m) {
            line
            Text("Summarized above")
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
                .fixedSize()
            line
        }
        .accessibilityElement(children: .combine)
    }

    private var line: some View { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
}

/// One quiet line about how an answer ended.
struct AskNotice: View {
    let symbol: Icon
    let text: String

    @Environment(\.macaron) private var theme

    var body: some View {
        Label(text, icon: symbol)
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.muted.color)
            .labelStyle(.titleAndIcon)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A quiet button in words, in the accent.
struct AskTextButton: View {
    let title: String
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Macaron.title(.footnote))
                .foregroundStyle(theme.accent.color)
                .frame(minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Opens Settings at the accounts, where `provider` is connected.
struct AskConnectButton: View {
    let provider: ProviderID

    @Environment(Workspace.self) private var workspace

    var body: some View {
        AskTextButton(title: "Connect") { workspace.openAssistantAccounts() }
            .accessibilityLabel("Connect \(provider.name)")
    }
}

// MARK: - Notes

/// An answer's notes, in the tray: a recessed track holding a white card,
/// one row to a note, divided by hairlines.
private struct AskNoteTray: View {
    let notes: [AskNote]
    let images: [AskImage]
    let ask: AskTab
    let editor: EditorViewModel

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: 0) {
            ForEach(notes) { note in
                if note.id != notes.first?.id {
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.leading, AskNoteRow.wordsStart)
                }
                AskNoteRow(note: note, picture: picture(of: note), ask: ask, editor: editor)
            }
        }
        .background(theme.askCard.color, in: RoundedRectangle(cornerRadius: AskNoteTray.cardRadius, style: .continuous))
        .padding(AskNoteTray.inset)
        .background(theme.track, in: RoundedRectangle(cornerRadius: AskNoteTray.trayRadius, style: .continuous))
    }

    /// The tray's corners, and the card's inside them, concentric.
    static let trayRadius = MacaronRadius.tray
    static let inset = MacaronRadius.trayInset
    static let cardRadius = MacaronRadius.card

    /// The picture a note's box is in, when the note named one this turn sent.
    private func picture(of note: AskNote) -> AskImage? {
        images.first { $0.number == note.request.image }
    }
}

/// One of an answer's notes: the ink its box covers, cropped from the
/// picture that was sent, so the person sees what the model meant; the
/// note's words in the notes' violet; and what can be done with it. A tap
/// goes to its page.
private struct AskNoteRow: View {
    let note: AskNote
    let picture: AskImage?
    let ask: AskTab
    let editor: EditorViewModel

    @Environment(\.macaron) private var theme
    @State private var crop: CGImage?

    private static let lead = Spacing.s
    private static let picture = CGSize(width: 64, height: 40)
    private static let gap = Spacing.m
    /// Where the row's words start, which is where the hairline between
    /// two rows starts.
    static let wordsStart = lead + picture.width + gap

    var body: some View {
        HStack(alignment: .center, spacing: Self.gap) {
            thumbnail
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(note.request.text.isEmpty ? "A note with no words" : note.request.text)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(isOnPage ? NoteLayer.color.color : theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let status {
                    Text(status)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                }
            }
            Spacer(minLength: 0)
            if case .placed(let page, let layer, _) = note.outcome, isOnPage, !editor.isReading {
                HStack(spacing: 0) {
                    PaneButton(name: "Keep as text", icon: .check) {
                        if editor.keepNotes([layer], on: page) { ask.resolved[layer] = .kept }
                    }
                    PaneButton(name: "Dismiss", icon: .close) {
                        if editor.dismissNote(layer, on: page) { ask.resolved[layer] = .dismissed }
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, Self.lead)
        .padding(.vertical, Spacing.s)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture {
            if case .placed(let page, _, _) = note.outcome { _ = editor.scroll(to: page) }
        }
        .task(id: note.id) {
            guard let picture else { return }
            crop = await Self.crop(picture, to: note.request.box)
        }
        .accessibilityElement(children: .combine)
    }

    private var isOnPage: Bool {
        guard case .placed(_, let layer, _) = note.outcome else { return false }
        return editor.notesInCustody[layer] != nil
    }

    /// One short line when the note is not on its page.
    private var status: String? {
        switch note.outcome {
        case nil: return "Placing"
        case .refused(let reason): return "Not placed: \(reason)"
        case .placed(_, let layer, let number):
            if isOnPage { return nil }
            let place = editor.isWhiteboard ? "board" : "page"
            return switch ask.resolved[layer] {
            case .kept: "Kept as text on \(place) \(number)"
            case .dismissed: "Dismissed"
            case nil: "No longer on \(place) \(number)"
            }
        }
    }

    @ViewBuilder private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
        Group {
            if let crop {
                Image(decorative: crop, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                theme.paper.color
            }
        }
        .frame(width: Self.picture.width, height: Self.picture.height)
        .background(theme.paper.color)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
    }

    /// The box, and a little of the page around it, out of the picture that
    /// was sent. Off the main thread: the picture is decoded whole.
    nonisolated static func crop(_ picture: AskImage, to box: [Double]) async -> CGImage? {
        guard box.count == 4, box.allSatisfy(\.isFinite) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let image = UIImage(data: picture.png)?.cgImage else { return nil }
            let around = 16.0
            let rect = CGRect(x: box[0] - around, y: box[1] - around, width: box[2] - box[0] + 2 * around, height: box[3] - box[1] + 2 * around)
                .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
            guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
            return image.cropping(to: rect.integral)
        }.value
    }
}

/// The page's AI notes as one layer: shown, dimmed or hidden for this tab,
/// all kept as text, or all cleared, after the layers card in the mock.
struct AskNotesCard: View {
    let editor: EditorViewModel
    let ask: AskTab

    @Environment(\.macaron) private var theme

    private var count: Int { editor.notesInCustody.values.filter { $0 == editor.currentPageID }.count }
    private var isHidden: Bool { editor.noteOpacity == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Circle().fill(NoteLayer.color.color).frame(width: 10, height: 10)
                Text("AI notes")
                    .font(Macaron.title(.subheadline))
                    .foregroundStyle(theme.text.color)
                Spacer(minLength: Spacing.s)
                Text("\(count) on this \(editor.isWhiteboard ? "board" : "page")")
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                PaneButton(name: isHidden ? "Show" : "Hide", icon: isHidden ? .eyeOff : .eye) {
                    ask.setNotesHidden(!isHidden, on: editor)
                }
            }
            HStack(spacing: Spacing.m) {
                Text("Opacity")
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                Slider(
                    value: Binding(get: { editor.noteOpacity }, set: { editor.setNoteOpacity($0) }),
                    in: 0...1
                )
                .tint(NoteLayer.color.color)
            }
            HStack(spacing: Spacing.s) {
                MacaronButton(title: "Keep all as text", isEnabled: count > 0 && !editor.isReading) {
                    ask.keepAll(on: editor)
                }
                MacaronButton(title: "Clear", isEnabled: count > 0 && !editor.isReading) {
                    ask.clear(on: editor)
                }
            }
        }
        .padding(Spacing.l)
        .frame(width: 300)
    }
}
