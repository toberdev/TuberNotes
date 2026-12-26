import SwiftUI
import TNAssistant
import TNCore
import TNEditor
import TNModel
import TNRender
import UIKit

/// Where a question is put. Docked, it is a white card: what is attached,
/// the words, and a row under them with what can be added, how far the
/// answer may look, how full the conversation is, the model, and send, the
/// pane's one ink-black action. Floating, it is one line until it is used,
/// and then the same card. Its parts are the same views in both, so it
/// grows from one to the other.
///
/// While an answer is worked on, a light travels round it (`AskBeam`). It
/// never asks for a key: with the chosen model's provider not connected it
/// says so, and Connect opens Settings at the accounts.
struct AskComposer: View {
    let editor: EditorViewModel
    let ask: AskTab
    let placement: AskPlacement
    /// A question was sent from here: its turn, and where its words were,
    /// in the pane's coordinates, for them to fly from.
    let onSent: (AskTurn, CGRect) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isFocused: Bool
    /// Where the words are, for a question to fly from.
    @State private var words = CGRect.zero

    private var session: AskSession { ask.session }
    private var canAsk: Bool { workspace.app.canAsk(session.model.provider) }

    /// The row of controls: a whole touch tall.
    nonisolated static let row: CGFloat = 44
    /// The composer's corners: a capsule's when it is one line, and the same
    /// as it grows, concentric with the send button in its corner.
    nonisolated static let radius = MacaronRadius.capsule(row)

    /// Whether it is the card. Floating, it is while there is something in
    /// it or about to be.
    private var isOpen: Bool {
        placement == .docked || isFocused || !ask.draft.isEmpty || ask.selection != nil || !ask.attached.isEmpty
    }

    var body: some View {
        let attachments = ask.attachments(on: editor)
        VStack(alignment: .leading, spacing: 0) {
            if !canAsk {
                HStack(spacing: Spacing.s) {
                    AskNotice(symbol: .alert, text: "\(session.model.provider.name) isn't connected")
                    Spacer(minLength: 0)
                    AskConnectButton(provider: session.model.provider)
                }
                .padding(.horizontal, Spacing.l)
                .transition(.opacity)
            }
            if isOpen, ask.selection != nil || !attachments.isEmpty {
                chips(attachments)
                    .transition(.appear(reduced: reduceMotion))
            }
            ComposerLayout(isOpen: isOpen, isUnderChips: ask.selection != nil || !attachments.isEmpty || !canAsk) {
                addContext
                field
                AskReachMenu()
                    .shown(isOpen)
                AskContextRing(session: session)
                    .shown(isOpen)
                AskModelMenu(session: session)
                sendButton
            }
        }
        .macaronSurface(theme.askCard, radius: Self.radius, elevation: .floating)
        .overlay {
            // The one place the focus blue shows: the composer the keyboard
            // is typing into.
            RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                .strokeBorder(theme.accent.color.opacity(isFocused ? 0.55 : 0), lineWidth: Macaron.line)
        }
        .overlay {
            if ask.isWorking {
                AskBeam(radius: Self.radius).transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.linger, reduced: reduceMotion), value: ask.isWorking)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isFocused)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: isOpen)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: canAsk)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        // The pane rides the keyboard on one curve while the composer opens
        // or closes on another: its parts keep to it, not to the pane.
        .geometryGroup()
    }

    private var placeholder: String {
        if ask.selection != nil { return "Ask about the selection" }
        let page = editor.isWhiteboard ? "board" : "page"
        // The page on screen goes with the question on its own, unless only
        // what is attached may be looked at.
        if ask.attached.isEmpty { return workspace.askPreferences.reach == .attached ? "Ask a question" : "Ask about this \(page)" }
        return ask.attached.count == 1 ? "Ask about this \(page)" : "Ask about these \(page)s"
    }

    private var field: some View {
        TextField(
            placeholder,
            text: Binding(get: { ask.draft }, set: { ask.draft = $0 }),
            prompt: Text(placeholder).foregroundStyle(theme.faint.color),
            axis: .vertical
        )
        .lineLimit(isOpen ? 1...6 : 1...1)
        .font(AskType.words)
        .foregroundStyle(theme.text.color)
        .tint(theme.accent.color)
        .focused($isFocused)
        .submitLabel(.send)
        .onSubmit(send)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(AskPane.space)) } action: { words = $0 }
    }

    private var addContext: some View {
        // The pages beside this one, and this one, that are not attached yet.
        let pages = [0, -1, 1].compactMap { offset in
            ask.attached.contains(offset) ? nil : editor.askablePage(offset: offset).map { (offset: offset, title: $0.title, number: $0.number) }
        }
        return Menu {
            Section {
                ForEach(SelectionAskCard.quick, id: \.label) { quick in
                    Button(quick.label, icon: quick.symbol) {
                        isFocused = false
                        ask.askAboutPage(quick.question, on: editor)
                    }
                }
            }
            .disabled(!canAsk || session.isAnswering)
            ForEach(pages, id: \.offset) { page in
                Button(page.offset == 0 ? "This \(editor.isWhiteboard ? "board" : "page") (\(page.number))" : page.title, icon: editor.isWhiteboard ? .whiteboard : .page) {
                    withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
                        ask.attached.append(page.offset)
                        ask.attached.sort()
                    }
                }
            }
            Button("Select on the \(editor.isWhiteboard ? "board" : "page")", icon: .lasso) { editor.selectLasso() }
        } label: {
            IconView(.plus)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.muted.color)
                .frame(width: Self.row, height: Self.row)
                .contentShape(.rect)
        }
        .accessibilityLabel("Ask or add")
    }

    private func chips(_ attachments: [(offset: Int, page: EditorViewModel.AskablePage)]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.xs) {
                if let selection = ask.selection {
                    AttachmentChip(editor: editor, page: selection.page, region: selection.region) {
                        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { ask.selection = nil }
                    }
                    .transition(.appear(reduced: reduceMotion))
                }
                ForEach(attachments, id: \.offset) { attachment in
                    AttachmentChip(editor: editor, page: attachment.page) {
                        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
                            ask.attached.removeAll { $0 == attachment.offset }
                        }
                    }
                    .transition(.appear(reduced: reduceMotion))
                }
            }
            .padding(.horizontal, Spacing.s)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, Spacing.s)
        // The run goes under the card's edge, not over it.
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: Self.radius, topTrailingRadius: Self.radius, style: .continuous))
    }

    private var canSend: Bool {
        canAsk && (!ask.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !ask.pictures(on: editor).isEmpty)
    }

    private var sendButton: some View {
        let answering = session.isAnswering
        let isLive = answering || canSend
        return Button {
            if answering { session.stop() } else { send() }
        } label: {
            IconView(answering ? .stop : .arrowUp)
                .font(Macaron.title(answering ? .caption : .subheadline))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle((isLive ? theme.label(on: theme.ink) : theme.faint).color)
                .frame(width: MacaronGlass.control, height: MacaronGlass.control)
                .background {
                    if isLive {
                        Circle().fill(theme.ink.color)
                    } else {
                        Circle().fill(theme.track)
                    }
                }
                .frame(width: Self.row, height: Self.row)
                .contentShape(.circle)
        }
        .buttonStyle(PressGive())
        .disabled(!isLive)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isLive)
        .accessibilityLabel(answering ? "Stop" : "Send")
    }

    private func send() {
        guard canSend, !session.isAnswering else { return }
        let from = words
        ask.send(on: editor)
        // The keyboard goes as the question leaves, as in a chat.
        isFocused = false
        if let turn = session.turns.last { onSent(turn, from) }
    }
}

private extension View {
    /// Drawn and touched only while `isShown`; laid out all the same, so it
    /// fades where it stands.
    func shown(_ isShown: Bool) -> some View {
        opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .accessibilityHidden(!isShown)
    }
}

/// Where the composer's parts go, in the order it lists them: what can be
/// added, the words, the reach, the ring, the model and send. Open, the
/// words have the width and the rest a row under them; closed, everything
/// shown is on one line. One layout for both, so each part travels from its
/// place in one to its place in the other.
private struct ComposerLayout: Layout {
    let isOpen: Bool
    /// Whether something is above the words, which then need less room.
    let isUnderChips: Bool

    private static let row = AskComposer.row
    /// How far the words stand in from the card's edge, which is where the
    /// glyph in the row under them starts.
    private static let inset = Spacing.l
    /// The least the words get on the one line, before the model gives up
    /// its name.
    private static let leastWords: CGFloat = 136

    private func frames(in width: CGFloat, _ subviews: Subviews) -> (parts: [CGRect], height: CGFloat) {
        TNPrecondition.require(subviews.count == 6, "the composer lays out its six parts, not \(subviews.count)")
        let row = Self.row
        let field = subviews[1], reach = subviews[2], ring = subviews[3], model = subviews[4]
        let send = width - row
        let ringWidth = ring.sizeThatFits(.unspecified).width
        // What the row has for the reach and the model once the rest is in.
        let room = send - row - ringWidth
        let reachLeast = reach.sizeThatFits(ProposedViewSize(width: 0, height: row)).width
        let forModel = isOpen ? room - reachLeast : send - row - Self.leastWords
        let modelWidth = model.sizeThatFits(ProposedViewSize(width: max(0, forModel), height: row)).width
        let modelStart = send - modelWidth
        // As wide closed as open, so it doesn't change as it fades.
        let reachWidth = reach.sizeThatFits(ProposedViewSize(width: max(0, room - modelWidth), height: row)).width
        let top: CGFloat, wordsFrame: CGRect
        if isOpen {
            let above = isUnderChips ? Spacing.s : Spacing.m
            let fits = width - 2 * Self.inset
            let height = field.sizeThatFits(ProposedViewSize(width: fits, height: nil)).height
            wordsFrame = CGRect(x: Self.inset, y: above, width: fits, height: height)
            top = above + height + Spacing.xxs
        } else {
            let fits = max(0, modelStart - row)
            let height = field.sizeThatFits(ProposedViewSize(width: fits, height: nil)).height
            wordsFrame = CGRect(x: row, y: max(0, (row - height) / 2), width: fits, height: height)
            top = 0
        }
        let parts = [
            CGRect(x: 0, y: top, width: row, height: row),
            wordsFrame,
            CGRect(x: row, y: top, width: reachWidth, height: row),
            CGRect(x: modelStart - ringWidth, y: top, width: ringWidth, height: row),
            CGRect(x: modelStart, y: top, width: modelWidth, height: row),
            CGRect(x: send, y: top, width: row, height: row),
        ]
        return (parts, max(top + row, wordsFrame.maxY))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions(by: CGSize(width: AskLayout.floatingWidth, height: 0)).width
        return CGSize(width: width, height: frames(in: width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, frames(in: bounds.width, subviews).parts) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

/// How far the answer may look past what is attached: the preference, as
/// the composer shows it. Where there is no room for the word, its glyph
/// says it.
struct AskReachMenu: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    var body: some View {
        let reach = workspace.askPreferences.reach
        Menu {
            Picker("Can look in", selection: Binding(get: { reach }, set: { workspace.askPreferences.reach = $0 })) {
                ForEach(AskReach.allCases, id: \.self) { reach in
                    Label(reach.name, icon: reach.symbol).tag(reach)
                }
            }
            .pickerStyle(.inline)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.xs) {
                    IconView(reach.symbol).font(Macaron.body(.footnote))
                    Text(reach.name).font(Macaron.title(.footnote)).lineLimit(1).fixedSize()
                }
                .padding(.trailing, Spacing.xs)
                IconView(reach.symbol)
                    .font(Macaron.body(.footnote))
                    .frame(width: 36)
            }
            .foregroundStyle(theme.muted.color)
            .frame(height: AskComposer.row)
            .contentShape(.rect)
        }
        // Nearest first, though the menu opens upward.
        .menuOrder(.fixed)
        .buttonStyle(PressGive())
        .accessibilityLabel("Can look in: \(reach.name)")
    }
}

extension AskReach {
    var name: String {
        switch self {
        case .attached: "Attached"
        case .notebook: "This notebook"
        case .library: "Library"
        }
    }

    var symbol: Icon {
        switch self {
        case .attached: .paperclip
        case .notebook: .notebook
        case .library: .shelf
        }
    }
}

/// What is attached: the page, or the part of one a lasso selected, drawn
/// small, its name, and the × that takes it off. The picture is only to be
/// seen; what is sent is drawn at send, as every picture is.
struct AttachmentChip: View {
    let editor: EditorViewModel
    let page: EditorViewModel.AskablePage
    /// The part of the page selected, or nil for all of it.
    var region: PageRect?
    let onRemove: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.displayScale) private var displayScale
    @State private var picture: CGImage?

    private static let height: CGFloat = 36
    private static let inset = Spacing.xs
    /// Before the picture, whose corners are a page's and tighter than the
    /// chip's.
    private static let lead: CGFloat = 6
    /// The room the × has at the chip's end.
    private static let removal = Spacing.xxl
    /// The most of the chip a wide selection's picture takes.
    private static let widest: CGFloat = 72
    /// Concentric with the composer's own corner.
    private static let radius = MacaronRadius.inside(AskComposer.radius, by: Spacing.s)

    private var title: String { region == nil ? page.title : "Selection" }

    private var pictureSize: CGSize {
        let height = Self.height - 2 * Self.inset
        let ratio = region.map { $0.width / max($0.height, 1) } ?? (page.isBoard ? 1 / Renderer.boardAspect : page.geometry.width / page.geometry.height)
        return CGSize(width: min(max(height * ratio, height * 0.7), Self.widest), height: height)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        HStack(spacing: Spacing.s) {
            thumbnail
            Text(title)
                .font(Macaron.title(.footnote).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.leading, Self.lead)
        .padding(.trailing, Self.removal)
        .frame(height: Self.height)
        .background(theme.track, in: shape)
        .overlay(alignment: .trailing) {
            Button(action: onRemove) {
                IconView(.close)
                    .font(Macaron.title(.caption2))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: Self.removal, height: Self.height)
                    // A whole touch, reaching past the chip above and below
                    // and over its name.
                    .contentShape(Rectangle().inset(by: -Spacing.xs))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(region == nil ? "Remove \(page.place)" : "Remove the selection")
        }
        .task(id: Drawn(page: page.id, region: region)) { await draw() }
    }

    private struct Drawn: Equatable {
        let page: PageID
        let region: PageRect?
    }

    private var thumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
        return Group {
            if let picture {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .transition(.opacity)
            } else {
                Color.clear
            }
        }
        .frame(width: pictureSize.width, height: pictureSize.height)
        .background(theme.paper.color)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
        .accessibilityHidden(true)
    }

    private func draw() async {
        guard let region else {
            // The pages sidebar's own picture of the page. A page still
            // loading has none yet.
            for _ in 0 ..< 10 {
                if let drawn = await editor.thumbnail(of: page.id) { return show(drawn) }
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled else { return }
            }
            return
        }
        guard region.width > 0, region.height > 0 else { return }
        // Enough pixels to fill the frame, whichever way it is cropped.
        let scale = Double(displayScale) * max(pictureSize.width / region.width, pictureSize.height / region.height)
        let width = max(1, Int((region.width * scale).rounded())), height = max(1, Int((region.height * scale).rounded()))
        guard let png = await editor.picture(of: page.id, region: region, width: width, height: height),
              let image = UIImage(data: png)?.cgImage else { return }
        show(image)
    }

    private func show(_ image: CGImage) {
        withAnimation(MacaronCurve.fadeIn) { picture = image }
    }
}

extension Theme {
    /// The white card the Ask pane's notes sit in and its quick questions
    /// are drawn on: the paper by day, and after dark a step up from the chrome, since a
    /// white card on the dark pane would be the brightest thing on screen.
    var askCard: RGBA8 { invertsMix ? Theme.mix(chrome, toward: ink, 0.06) : paper }

    /// The field a question is typed into, in the pane and on the
    /// selection's card: a step off the chrome by day as after dark, so it
    /// stands apart from the pane by its fill and needs no ring
    /// (`Docs/Design/Feel.md`, *Crisp edges, one to a boundary*).
    var askField: RGBA8 { Theme.mix(chrome, toward: ink, 0.06) }
}
