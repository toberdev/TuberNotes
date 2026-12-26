import SwiftUI
import TNAssistant
import TNEditor
import TNModel
import UIKit

/// One tab's conversation and the composer's state around it: what is
/// typed and what is attached. Held by the tab, so closing the pane keeps
/// both and closing the tab drops them (`Docs/Contract.md`, *Custody*).
@MainActor @Observable
final class AskTab {
    let session: AskSession
    /// What the conversation can do in this tab.
    let toolbox: NotebookToolbox
    /// What the person is typing.
    var draft = ""
    /// What the person has attached, as pages from the one on screen: 0 is
    /// this page. Nothing to start with: the page on screen goes along by
    /// itself (`NotebookToolbox.pageToSend`). A chip follows the page turn
    /// until send.
    var attached: [Int] = []
    /// A lasso selection attached from its Ask, as a chip of its own: the
    /// part of its page the selection's frame is around, which stays on
    /// that page through a turn.
    var selection: EditorViewModel.SelectionAsk?
    /// The last question about a lasso: its turn, and the page the lasso is
    /// on.
    private var lassoed: (turn: UInt64, page: PageID)?
    /// The notes the person kept or dismissed from the pane, and which.
    var resolved: [LayerID: NoteResolution] = [:]
    /// The opacity the notes had before they were hidden, for the eye to
    /// bring back.
    var shownOpacity = 1.0
    /// What the person has done with each of the conversation's cards.
    @ObservationIgnored let cards = AskCardUses()
    /// Opens a place an answer read, from its chip.
    @ObservationIgnored var openSource: (AskSource) -> Void = { _ in }
    /// Goes to what is remembered, from the turn that added to it.
    @ObservationIgnored var openMemory: () -> Void = {}

    /// The chat this tab is on, as it is kept.
    private(set) var chat = UUID()
    /// A temporary chat is not kept, and nothing is remembered from it. In a
    /// locked notebook every one is.
    var isTemporary: Bool { isAskedTemporary || isLocked }
    private var isAskedTemporary = false
    var isLocked = false {
        didSet {
            toolbox.isTemporary = isTemporary
            // What was said until then is not gone over either.
            if isLocked { resting?.cancel() }
        }
    }
    /// The place an answer points to that is open for a look.
    var peeked: AskSource?

    private let services: AskServices
    private var began = Date.now
    /// Counts down to going over a chat that has been let rest.
    private var resting: Task<Void, Never>?

    /// How long a chat rests before it is gone over.
    private static let rest: Duration = .seconds(120)

    init(session: AskSession, toolbox: NotebookToolbox, services: AskServices) {
        self.session = session
        self.toolbox = toolbox
        self.services = services
        toolbox.startOver(chat: chat)
        toolbox.holds = { [weak session] in session?.holds(picture: $0) ?? false }
        session.toolbox = toolbox
        session.compactionLimit = { [preferences = services.preferences] in AskCompaction.limit(preferences.compaction, window: $0) }
        session.onSettled = { [weak self] in self?.keep() }
        openSource = { [weak self] in self?.peeked = $0 }
    }

    /// A new chat in this tab. The one it was on is gone over for what to
    /// remember.
    func startOver(temporary: Bool = false) {
        leave()
        session.startOver()
        chat = UUID()
        began = .now
        isAskedTemporary = temporary
        toolbox.isTemporary = isTemporary
        toolbox.startOver(chat: chat)
        peeked = nil
    }

    /// Goes on with a kept chat in this tab.
    func resume(_ id: UUID) async {
        guard id != chat, let kept = await services.history.chat(id) else { return }
        startOver()
        chat = kept.id
        began = kept.created
        let turns = kept.turns.enumerated().map { AskTurn($0.element, id: UInt64($0.offset + 1)) }
        toolbox.startOver(chat: kept.id, sources: turns.flatMap { $0.sources.values }, links: turns.flatMap(\.links))
        session.resume(turns, summary: kept.summary)
    }

    /// Takes up where `other` was: this notebook's tab before it was closed
    /// and opened again.
    func takeUp(_ other: AskTab) {
        other.session.stop()
        startOver(temporary: other.isAskedTemporary)
        chat = other.chat
        began = other.began
        let turns = other.session.turns
        toolbox.startOver(chat: chat, sources: turns.flatMap { $0.sources.values }, links: turns.flatMap(\.links))
        session.model = other.session.model
        session.effort = other.session.effort
        session.resume(turns, summary: other.session.summary)
        draft = other.draft
    }

    /// The tab is closing, or the chat is being put away.
    func leave() {
        resting?.cancel()
        resting = nil
        if !isTemporary, !session.turns.isEmpty { services.left(chat) }
    }

    /// The chat's summary, with the turns it stands for counted among those
    /// that are kept.
    private func keptSummary(among turns: [AskTurn]) -> ChatSummary? {
        guard let made = session.summary else { return nil }
        let covered = Set(session.turns.prefix(made.turns).map(\.id))
        let count = turns.filter { covered.contains($0.id) }.count
        return ChatSummary(text: made.text, turns: count, made: made.made)
    }

    /// Keeps the chat as it stands, each time a turn ends, and goes over it
    /// once it has been let rest.
    private func keep() {
        let turns = session.turns.filter { !$0.answer.isEmpty || !$0.parts.isEmpty }
        guard !isTemporary, let first = turns.first else { return }
        services.history.save(AskChat(
            id: chat, title: ChatHistory.title(for: first.question), created: began, updated: .now, turns: turns.map(AskChat.Turn.init),
            summary: keptSummary(among: turns), notebook: toolbox.notebook
        ))
        resting?.cancel()
        let chat = self.chat
        resting = Task { [services] in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            services.left(chat)
        }
    }

    /// The chips, as the composer draws them and the turn records them.
    func attachments(on editor: EditorViewModel) -> [(offset: Int, page: EditorViewModel.AskablePage)] {
        attached.compactMap { offset in editor.askablePage(offset: offset).map { (offset, $0) } }
    }

    /// What one question attaches, chip by chip: a whole page or board, or
    /// the part of one a lasso selected; and, beside a big board, the part of
    /// it on the screen.
    struct Picture {
        let page: EditorViewModel.AskablePage
        /// Nil for the whole page, and for all that is on a board.
        let region: PageRect?
        var isOnScreen = false

        var chip: String { region == nil ? page.title : "Selection, \(page.place)" }
        /// What the model is told the picture is.
        var title: String {
            if region == nil { return page.isBoard ? "all that is on \(page.called)" : page.place }
            return "the part of \(page.called) \(isOnScreen ? "on their screen" : "the person selected")"
        }

        /// The picture's pixels and how they map to the page: a page from its
        /// corner at the largest size the provider reads as it is; a
        /// selection, and what is `occupied` of a board, from its own corner,
        /// at no more than a few pixels a point.
        func frame(in limits: ImageLimits, occupied: PageRect? = nil) -> (size: (width: Int, height: Int), origin: PagePoint, scale: Double) {
            guard let region = region ?? occupied else {
                let size = limits.largest(forPageWidth: page.geometry.width, height: page.geometry.height)
                return (size, PagePoint(x: 0, y: 0), Double(size.width) / page.geometry.width)
            }
            let size = limits.largest(forRegionWidth: region.width, height: region.height)
            return (size, PagePoint(x: region.x, y: region.y), Double(size.width) / region.width)
        }
    }

    /// The chips in order: the selection first, then the pages.
    func pictures(on editor: EditorViewModel) -> [Picture] {
        let selected = selection.map { [Picture(page: $0.page, region: $0.region)] } ?? []
        return selected + attachments(on: editor).map { Picture(page: $0.page, region: nil) }
    }

    /// Sends what is typed with what is attached. The pictures are drawn
    /// inside `send`, after the press, and from nothing but the chips.
    func send(on editor: EditorViewModel) {
        let pictures = pictures(on: editor)
        let question = draft
        // The provider asked is the one the pictures are sized for.
        let limits = session.model.provider.imageLimits
        guard !session.isAnswering else { return }
        draft = ""
        toolbox.limits = limits
        toolbox.asker = session.model.provider
        toolbox.heard(question)
        session.send(
            question,
            attaching: pictures.map { AskAttachment(title: $0.chip) },
            draw: { [toolbox] in
                toolbox.startQuestion()
                var images: [AskImage] = []
                for picture in pictures {
                    switch await Self.draw(picture, in: limits, on: editor, for: toolbox) {
                    case .drawn(let image): images.append(image)
                    case .empty: break
                    case .unreadable: return nil
                    }
                }
                // The page they are on goes too, as it is now, unless the
                // model has it so already or a chip just drew it.
                if let page = toolbox.pageToSend(), !pictures.contains(where: { $0.region == nil && $0.page.id == page.id }),
                   case .drawn(let image) = await Self.draw(Picture(page: page, region: nil), in: limits, on: editor, for: toolbox) {
                    images.append(image)
                }
                if let (page, part) = await toolbox.partToSend(in: limits),
                   case .drawn(let image) = await Self.draw(Picture(page: page, region: part, isOnScreen: true), in: limits, on: editor, for: toolbox) {
                    images.append(image)
                }
                return images
            }
        )
        lassoed = selection.flatMap { selection in session.turns.last.map { ($0.id, selection.page.id) } }
        // The next question starts with nothing attached.
        attached = []
        selection = nil
    }

    /// Whether an answer is being worked on, and not waiting for the
    /// person's word on a change.
    var isWorking: Bool {
        guard let turn = session.turns.last, turn.isOpen else { return false }
        return !turn.steps.contains { if case .asking = $0.state { true } else { false } }
    }

    /// The page whose lasso the answer being worked on is about.
    var workingLasso: PageID? { isWorking && lassoed?.turn == session.turns.last?.id ? lassoed?.page : nil }

    private enum Drawn {
        case drawn(AskImage)
        /// A board with nothing on it, which the model is told instead.
        case empty
        case unreadable
    }

    /// One picture, drawn and numbered.
    private static func draw(_ picture: Picture, in limits: ImageLimits, on editor: EditorViewModel, for toolbox: NotebookToolbox) async -> Drawn {
        let page = picture.page
        let version = editor.version(of: page.id)
        var region = picture.region
        if page.isBoard, region == nil {
            region = await editor.occupied(of: page.id)
            guard region != nil else {
                toolbox.foundEmpty(page)
                return .empty
            }
        }
        let (size, origin, scale) = picture.frame(in: limits, occupied: region)
        guard let png = await editor.picture(of: page.id, region: region, width: size.width, height: size.height) else { return .unreadable }
        let number = toolbox.number(
            NoteFrame(
                page: page.id, pageNumber: page.number, pageSize: page.isBoard ? nil : (page.geometry.width, page.geometry.height),
                origin: origin, scale: scale, pixels: (size.width, size.height)
            ),
            version: picture.region == nil || picture.isOnScreen ? version : nil, onScreen: picture.isOnScreen ? region : nil
        )
        return .drawn(AskImage(png: png, width: size.width, height: size.height, title: picture.title, number: number))
    }

    /// A question about the page on screen. It goes along by itself, but
    /// where the person lets the assistant see only what they attach, this
    /// attaches it.
    func askAboutPage(_ question: String, on editor: EditorViewModel) {
        guard !session.isAnswering else { return }
        draft = question
        attached = services.preferences.reach == .attached ? [0] : []
        send(on: editor)
    }

    /// A selection's question, from its card: the selection alone is
    /// attached, and the question is sent if the model can be asked;
    /// otherwise it waits in the composer until it can.
    func ask(_ question: String, about selection: EditorViewModel.SelectionAsk, on editor: EditorViewModel, sending: Bool) {
        guard !session.isAnswering else { return }
        self.selection = selection
        attached = []
        draft = question
        if sending { send(on: editor) }
    }

    /// An answer's notes onto their pages: each checked and laid out by
    /// `NotePlacement` against what the page holds, then each page's notes
    /// in one step, so one undo takes an answer's notes away.
    static func place(_ requests: [NoteRequest], frames: [NoteFrame], on editor: EditorViewModel) async -> [NoteOutcome] {
        var ground: [PageID: NoteGround] = [:]
        for frame in frames where ground[frame.page] == nil {
            if let held = await editor.noteGround(of: frame.page) {
                ground[frame.page] = NoteGround(content: held.content, labels: held.labels)
            }
        }
        let planned = NotePlacement.place(requests, frames: frames, ground: ground)
        var outcomes: [NoteOutcome?] = planned.map { result in
            if case .failure(let refusal) = result { .refused(refusal.reason) } else { nil }
        }
        var byPage: [PageID: [(index: Int, placed: NotePlacement.Placed)]] = [:]
        for (index, result) in planned.enumerated() {
            if case .success(let placed) = result { byPage[placed.page, default: []].append((index, placed)) }
        }
        for (page, notes) in byPage {
            if let layers = editor.placeNotes(notes.map(\.placed.note), on: page) {
                for (note, layer) in zip(notes, layers) {
                    outcomes[note.index] = .placed(page: page, layer: layer, pageNumber: note.placed.pageNumber)
                }
            } else {
                for note in notes {
                    outcomes[note.index] = .refused("\(editor.isWhiteboard ? "board" : "page") \(note.placed.pageNumber) could not take notes just then")
                }
            }
        }
        return outcomes.map { $0 ?? .refused("it was not placed") }
    }

    /// The page on screen's notes, kept or cleared, from the notes card.
    func keepAll(on editor: EditorViewModel) {
        let page = editor.currentPageID
        let notes = editor.notesInCustody.filter { $0.value == page }.map(\.key)
        guard editor.keepNotes(notes, on: page) else { return }
        for note in notes { resolved[note] = .kept }
    }

    func clear(on editor: EditorViewModel) {
        let page = editor.currentPageID
        for note in editor.notesInCustody where note.value == page { resolved[note.key] = .dismissed }
        editor.clearNotes(on: page)
    }

    /// Hidden is opacity 0; shown again is the opacity before it.
    func setNotesHidden(_ hidden: Bool, on editor: EditorViewModel) {
        if hidden {
            if editor.noteOpacity > 0 { shownOpacity = editor.noteOpacity }
            editor.setNoteOpacity(0)
        } else {
            editor.setNoteOpacity(shownOpacity)
        }
    }
}

/// What the person did with a note from the pane.
enum NoteResolution {
    case kept, dismissed
}

/// The Ask pane: a title row, then the conversation and the composer, or,
/// with no account to ask on, what connects one. `AskStage` places it,
/// docked or floating, and draws what it sits on.
struct AskPane: View {
    let editor: EditorViewModel
    let ask: AskTab
    let placement: AskPlacement
    /// Whether docking is possible at this width.
    let canDock: Bool
    /// How far the keyboard reaches over the pane's foot: the composer
    /// rises above it.
    let keyboardInset: CGFloat
    /// The window's inset at the pane's foot when the keyboard is down: the
    /// home indicator's, docked.
    let footInset: CGFloat
    /// What a drag on the title row does: floating, it carries the pane.
    let move: Move?

    struct Move {
        let changed: (DragGesture.Value) -> Void
        let ended: (DragGesture.Value) -> Void
        /// It is over, let go of or taken by the system, which says no more.
        let over: () -> Void
    }

    @GestureState private var isCarried = false

    /// The pane's own coordinates, which a question flies through on its
    /// way from the composer to its bubble.
    nonisolated static let space = "AskPane"

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.windowSafeTop) private var windowSafeTop
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var isShowingNotes = false
    @State private var isShowingHistory = false
    @State private var flight: AskFlight?

    /// Whether any model can be asked: on a key, or on the ChatGPT plan.
    private var isConnected: Bool { ProviderID.allCases.contains { workspace.app.canAsk($0) } }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isConnected {
                AskConversation(session: ask.session, ask: ask, editor: editor, flight: $flight)
                AskComposer(editor: editor, ask: ask, placement: placement) { turn, from in
                    // The words fly from where they were typed to their
                    // bubble; with less motion the bubble only fades in.
                    guard !reduceMotion, !turn.question.isEmpty else { return }
                    flight = AskFlight(turn: turn.id, words: turn.question, from: from)
                }
                // As tall as its words, up to their six lines: beside the
                // conversation, which takes any height, it would get one.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AskPane.inset)
                .padding(.top, Spacing.xs)
                .padding(.bottom, AskPane.inset + max(keyboardInset, footInset))
            } else {
                AskConnect()
                    .padding(.bottom, max(keyboardInset, footInset))
                    .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: isConnected)
        .coordinateSpace(.named(Self.space))
        .popover(item: Binding(get: { ask.peeked }, set: { ask.peeked = $0 }), attachmentAnchor: .point(.leading), arrowEdge: .trailing) { source in
            DensePopoverContent {
                AskSourcePeek(source: source, reader: workspace.ask.reader, asker: editor.notebookID) {
                    ask.peeked = nil
                    workspace.show(source)
                }
            }
            .presentationCompactAdaptation(.popover)
            .presentationBackground { FrostedPresentation() }
        }
        .overlay(alignment: .topLeading) {
            if let flight, flight.to != nil {
                AskFlightWords(flight: flight)
            }
        }
        .onChange(of: flight?.to != nil) { _, isLanding in
            guard isLanding, let turn = flight?.turn else { return }
            withAnimation(MacaronCurve.pane) {
                flight?.progress = 1
            } completion: {
                if flight?.turn == turn { flight = nil }
            }
        }
    }

    /// A new chat, and, held, a temporary one.
    private var newChat: some View {
        Menu {
            Button("New chat", icon: .newChat) { startOver(temporary: false) }
            Button("Temporary chat", icon: .eyeOff) { startOver(temporary: true) }
        } label: {
            IconView(.newChat)
                .font(Macaron.body(.subheadline))
        } primaryAction: {
            startOver(temporary: false)
        }
        .menuStyle(.button)
        .buttonStyle(PaneButtonStyle())
        .accessibilityLabel("New chat")
    }

    private func startOver(temporary: Bool) {
        withAnimation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion)) {
            flight = nil
            ask.startOver(temporary: temporary)
        }
    }

    /// How far the composer sits in from the pane's edges.
    nonisolated static let inset = Spacing.s

    private var header: some View {
        HStack(spacing: 0) {
            Text(ask.isTemporary ? "Temporary chat" : "Ask")
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .padding(.leading, Spacing.s)
            Spacer(minLength: 0)
            if !editor.notesInCustody.isEmpty || editor.noteOpacity < 1 {
                PaneButton(name: "AI notes", icon: .layers) { isShowingNotes.toggle() }
                    .popover(isPresented: $isShowingNotes) {
                        DensePopoverContent { AskNotesCard(editor: editor, ask: ask) }
                            .presentationCompactAdaptation(.popover)
                            .presentationBackground { FrostedPresentation() }
                    }
                    .transition(.opacity)
            }
            PaneButton(name: "Chats", icon: .history) { isShowingHistory.toggle() }
                .popover(isPresented: $isShowingHistory) {
                    DensePopoverContent {
                        AskHistoryView(history: workspace.ask.history, current: ask.chat) { chat in
                            isShowingHistory = false
                            flight = nil
                            Task { await ask.resume(chat) }
                        }
                    }
                    .presentationCompactAdaptation(.popover)
                    .presentationBackground { FrostedPresentation() }
                }
            newChat
            if canDock {
                PaneButton(
                    name: placement == .docked ? "Float" : "Dock",
                    icon: placement == .docked ? .floatPane : .dockPane
                ) {
                    workspace.placeAsk(placement == .docked ? .floating : .docked)
                }
            }
            PaneButton(name: "Close", icon: .close) { workspace.isAskOpen = false }
        }
        .padding(.leading, Spacing.s)
        .padding(.trailing, Spacing.xxs)
        // The top row's height, so that docked it lines up with the row.
        .frame(height: GlassMetrics.editor.capsule)
        // Docked, level with the top row beside it: clear of the status bar
        // and of the menu bar that comes down in its place.
        .padding(.top, placement == .docked ? MacaronGlass.top(belowSafeArea: windowSafeTop) + MacaronGlass.rowTop : Spacing.xs)
        .contentShape(.rect)
        .gesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .updating($isCarried) { _, isCarried, _ in isCarried = true }
                .onChanged { move?.changed($0) }
                .onEnded { move?.ended($0) },
            isEnabled: move != nil
        )
        .onChange(of: isCarried) { _, isCarried in if !isCarried { move?.over() } }
    }
}

/// No account to ask on: what to do about it, and the two ways in. Both
/// open Settings at its accounts; nothing here takes a key.
private struct AskConnect: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.l) {
            Spacer(minLength: 0)
            IconView(.ask)
                .font(Macaron.body(.title))
                .foregroundStyle(theme.faint.color)
                .accessibilityHidden(true)
            Text("No AI account")
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
            VStack(spacing: Spacing.xs) {
                MacaronButton(title: "Continue with ChatGPT", fill: theme.accent) {
                    workspace.openAssistantAccounts()
                }
                Button {
                    workspace.openAssistantAccounts()
                } label: {
                    Text("Add an API key")
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.muted.color)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, Spacing.xl)
    }
}

/// A glyph button in the pane: a 32-point glyph with the touch target of a
/// 44-point one, pressed into the hover grey.
struct PaneButton: View {
    let name: String
    let icon: Icon
    var isEnabled = true
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            // A glyph that changes, as Dock's does when the pane floats,
            // cross-fades: the symbols' replace, run on the morph's spring,
            // stopped part way and left Float's glyph shrunk to nothing.
            IconView(icon)
                .font(Macaron.body(.subheadline))
                .contentTransition(.opacity)
        }
        .buttonStyle(PaneButtonStyle())
        .disabled(!isEnabled)
        .accessibilityLabel(name)
    }
}

/// The pane's glyph buttons: muted, a circle of the hover grey under the
/// finger, and a little give.
struct PaneButtonStyle: ButtonStyle {
    @Environment(\.macaron) private var theme
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle((isEnabled ? theme.muted : theme.faint).color)
            .frame(width: MacaronGlass.control, height: MacaronGlass.control)
            .background {
                Circle().fill(theme.hover.color).opacity(configuration.isPressed ? 1 : 0)
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .animation(MacaronCurve.press, value: configuration.isPressed)
    }
}
