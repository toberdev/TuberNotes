import SwiftUI
import TNAssistant
import TNEditor
import TNModel
import UIKit

/// The page and the Ask pane beside it or over it.
///
/// Docked, the pane is a flush column at the trailing edge and the page
/// gives it its width; floating, it is a card of glass the person drags
/// anywhere clear of the chrome. It is one view in both, so a change of
/// place is one morph: the column shrinks into the card, and the card grows
/// back into the column, turning around from wherever it is when the other
/// is asked for. Opened, it comes in from the trailing edge, and it leaves
/// the same way, but for a floating card dragged well away from that edge,
/// which opens and closes where it stands, growing in and shrinking out as
/// a system window does, rather than flying across the screen.
///
/// The page is handed the width the docked pane takes, `dock`, which changes
/// as the pane starts to move, in the same animation. The editor gives the
/// chrome that much less room and tells the canvas it as an inset, so the
/// chrome and the page make way on the pane's spring while the canvas keeps
/// its size (`Docs/Contract.md`, *The conversation costs no ink*). The
/// canvas runs under the pane the whole time, so nothing behind the editor
/// ever shows. The keyboard resizes neither: the editor keeps no keyboard
/// safe area (`EditorHost`), and the pane lifts itself above the keyboard
/// where the keyboard would cover it.
struct AskStage<Page: View>: View {
    let editor: EditorViewModel
    /// How far down the chrome along the top reaches, from the editor's top:
    /// the floating pane settles below it.
    let chromeBottom: CGFloat
    /// How far the chrome reaches in from the sides and the foot, past the
    /// margin: a toolbar parked there and the pages sidebar while it is out,
    /// each with its gap. The floating pane settles clear of them.
    let chromeSides: EdgeInsets
    /// The page, given the width the docked pane takes from its trailing
    /// side: the pane's whole width while it is docked or docking, and none
    /// while it floats, is closed or is on its way to either.
    @ViewBuilder let page: (_ dock: CGFloat) -> Page

    @Environment(Workspace.self) private var workspace
    @Environment(\.editorSafeArea) private var safeArea
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where the pane is drawn, which follows where it is asked to be.
    @State private var shown: AskLayout.Place = .closed
    /// Whether the pane is still on its way out past the trailing edge, so
    /// it stays on the stage until it is there.
    @State private var isLeaving = false
    /// Counts the moves, so the end of a leave knows whether another move
    /// has begun since: a spring turned around reports the first motion's
    /// end too, and the pane must not be taken off the stage on its way
    /// back in.
    @State private var moves = 0
    /// How far the floating pane has been dragged, until it is let go.
    @State private var drag: CGSize = .zero
    /// The floating pane is far enough into the dock that letting go docks
    /// it: the column it would dock into is drawn, outlined, under it.
    @State private var isOverDock = false
    /// How far the docked keyboard reaches up the editor.
    @State private var keyboard: CGFloat = 0

    /// A whiteboard has no page to ask about.
    private var ask: AskTab? { editor.isWhiteboard ? nil : workspace.tabs.first { $0.id == editor.notebookID }?.ask }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let layout = AskLayout(size: size, clear: clearance, keyboard: keyboard)
            let target = target(in: size)
            ZStack(alignment: .topLeading) {
                page(shown == .docked ? AskLayout.dockedWidth : 0)
                    .frame(width: size.width, height: size.height)
                if isOverDock, target == .floating, AskLayout.canDock(in: size.width) {
                    DockPreview(rect: layout.rect(for: .docked, opening: .docked, spot: workspace.askSpot, dragged: .zero))
                }
                if let ask, shown != .closed || target != .closed || isLeaving {
                    pane(ask, layout: layout, size: size)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .background {
                KeyboardReader { height, isAnimated in
                    withAnimation(isAnimated ? MacaronCurve.keyboard : nil) { keyboard = height }
                }
            }
            .onChange(of: target, initial: true) { old, new in move(to: new, from: old) }
            #if DEBUG
            .task { await tourForRecording() }
            #endif
        }
    }

    #if DEBUG
    /// `-TNAskTour`: the pane put through every move it makes, each by the
    /// change its own buttons make, with a second ask a moment into two of
    /// them so the turn is on the recording too.
    private func tourForRecording() async {
        guard LaunchScene.current.askTour, workspace.activeTabID == editor.notebookID else { return }
        let steps: [(after: Double, step: () -> Void)] = [
            (3.0, { workspace.isAskOpen = false }),
            (1.2, { workspace.isAskOpen = true }),
            (1.2, { workspace.isAskOpen = false }),
            (0.12, { workspace.isAskOpen = true }),
            (1.2, { workspace.placeAsk(.floating) }),
            (1.2, { workspace.placeAsk(.docked) }),
            (0.12, { workspace.placeAsk(.floating) }),
            (1.2, { workspace.isAskOpen = false }),
            (1.2, { workspace.isAskOpen = true }),
            (1.2, { workspace.placeAsk(.docked) }),
            (1.2, { workspace.isAskOpen = false }),
        ]
        for (after, step) in steps {
            try? await Task.sleep(for: .seconds(after))
            guard !Task.isCancelled else { return }
            step()
        }
    }
    #endif

    /// Where the pane is asked to be at this width.
    private func target(in size: CGSize) -> AskLayout.Place {
        guard workspace.isAskOpen, ask != nil else { return .closed }
        return placement(in: size) == .docked ? .docked : .floating
    }

    /// The place the pane opens into, or leaves from, at this width: it
    /// docks only where the page keeps room beside it.
    private func placement(in size: CGSize) -> AskPlacement {
        AskLayout.canDock(in: size.width) ? workspace.askPlacement : .floating
    }

    /// One motion to `target`, from wherever the pane is: the pane, and the
    /// chrome and the page making way for it, all on the one spring.
    private func move(to target: AskLayout.Place, from old: AskLayout.Place) {
        moves += 1
        guard old != target, shown != target else {
            // The first pass, or a change that ends where the pane already is.
            withTransaction(Transaction(animation: nil)) {
                shown = target
                isLeaving = false
            }
            return
        }
        let move = moves
        isLeaving = target == .closed
        withAnimation(MacaronCurve.motion(AskLayout.morph, reduced: reduceMotion)) {
            drag = .zero
            isOverDock = false
            shown = target
        } completion: {
            // Past the edge, and nothing asked of it since: off the stage.
            guard moves == move, isLeaving else { return }
            isLeaving = false
        }
    }

    private func pane(_ ask: AskTab, layout: AskLayout, size: CGSize) -> some View {
        let opens = placement(in: size)
        let isFloating = shown == .floating || (shown == .closed && opens == .floating)
        let inPlace = layout.opensInPlace(opening: opens, spot: workspace.askSpot)
        let rect = layout.rect(for: shown, opening: opens, spot: workspace.askSpot, dragged: drag)
        // Closed where it stands: a little smaller, and gone. Under Reduce
        // Motion it only fades.
        let shrunk = shown == .closed && inPlace && !reduceMotion
        // Under Reduce Motion the pane does not travel: each place is a
        // pane of its own, and one cross-fades into the other.
        let identity = reduceMotion ? AnyHashable(shown) : AnyHashable(0)
        return AskPane(
            editor: editor,
            ask: ask,
            placement: isFloating ? .floating : .docked,
            canDock: AskLayout.canDock(in: size.width),
            keyboardInset: max(0, rect.maxY - (size.height - keyboard)),
            footInset: isFloating ? 0 : safeArea.bottom,
            move: isFloating ? AskPane.Move(changed: { carry($0, layout: layout, size: size) }, ended: { settle($0, layout: layout, size: size) }, over: putBack) : nil
        )
        // Laid out at the card's width in both places, the column's extra
        // width a margin either side, so the morph moves the frame, the
        // corners and the glass and never wraps the answer again.
        .frame(width: min(AskLayout.floatingWidth, rect.width))
        .frame(width: rect.width, height: rect.height)
        .clipShape(RoundedRectangle(cornerRadius: isFloating ? AskLayout.corner : 0, style: .continuous))
        .background { AskPaneGround(isFloating: isFloating) }
        // On the pace of a small panel, quicker going than coming, whatever
        // the morph the pane's place moves on.
        .animation(shown == .closed ? MacaronCurve.leave : MacaronCurve.arrive) {
            $0.scaleEffect(shrunk ? AskLayout.inPlaceScale : 1).opacity(shrunk ? 0 : 1)
        }
        .offset(x: rect.minX, y: rect.minY)
        // Out of the way of the sidebar or a toolbar as it comes, at its pace.
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: chromeSides)
        .opacity(reduceMotion && shown == .closed ? 0 : 1)
        .id(identity)
        .transition(.opacity)
        .allowsHitTesting(shown != .closed)
        .accessibilityHidden(shown == .closed)
    }

    /// The floating pane under the finger, and the dock's outline shown or
    /// taken away as it reaches into the dock or comes back out.
    private func carry(_ value: DragGesture.Value, layout: AskLayout, size: CGSize) {
        drag = value.translation
        let card = layout.rect(for: .floating, opening: .floating, spot: workspace.askSpot, dragged: drag)
        let over = AskLayout.canDock(in: size.width) && layout.reachesDock(card)
        guard over != isOverDock else { return }
        withAnimation(MacaronCurve.motion(over ? MacaronCurve.arrive : MacaronCurve.leave, reduced: reduceMotion)) {
            isOverDock = over
        }
    }

    /// A drag the system took is never let go of: the pane is back where it
    /// was, and the dock's outline gone. After one that was, there is nothing
    /// to put back.
    private func putBack() {
        guard drag != .zero || isOverDock else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) {
            isOverDock = false
            drag = .zero
        }
    }

    /// The floating pane let go: it carries on a little the way it was
    /// thrown and settles clear of the chrome. It docks only when it was
    /// let go far into the dock, its outline showing, or flung at the dock
    /// hard (`AskLayout.docks`); any other drag or flick toward that side
    /// only moves it.
    private func settle(_ value: DragGesture.Value, layout: AskLayout, size: CGSize) {
        let card = layout.rect(for: .floating, opening: .floating, spot: workspace.askSpot, dragged: value.translation)
        let docks = AskLayout.canDock(in: size.width) && layout.docks(card, velocity: value.velocity)
        withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduceMotion)) { isOverDock = false }
        if docks {
            withAnimation(MacaronCurve.motion(AskLayout.morph, reduced: reduceMotion)) { drag = .zero }
            workspace.placeAsk(.docked)
            return
        }
        let thrown = value.predictedEndTranslation
        let base = layout.rect(for: .floating, opening: .floating, spot: workspace.askSpot, dragged: .zero)
        let spot = layout.spot(for: base.offsetBy(dx: thrown.width, dy: thrown.height))
        withAnimation(MacaronCurve.motion(AskLayout.morph, reduced: reduceMotion)) {
            workspace.askSpot = spot
            drag = .zero
        }
    }

    /// What the floating pane keeps clear of, from each edge of the editor:
    /// the window's insets, the chrome along the top, and what the chrome
    /// holds at the sides and the foot.
    private var clearance: EdgeInsets {
        let margin = MacaronGlass.margin
        return EdgeInsets(
            top: chromeBottom + MacaronGlass.rowGap,
            leading: safeArea.leading + margin + chromeSides.leading,
            bottom: safeArea.bottom + margin + chromeSides.bottom,
            trailing: safeArea.trailing + margin + chromeSides.trailing
        )
    }
}

/// The column the floating pane would dock into, outlined, under the card
/// while letting go would dock it: the toolbar's target slot, in the dock's
/// shape, so docking is seen before the finger lifts.
private struct DockPreview: View {
    let rect: CGRect

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AskLayout.corner, style: .continuous)
        shape
            .fill(theme.slotTarget)
            .overlay { shape.strokeBorder(theme.accent.color, style: StrokeStyle(lineWidth: 2, dash: Macaron.dash)) }
            .padding(MacaronGlass.margin)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.appear(reduced: reduceMotion))
    }
}

/// What the pane is drawn on. Docked, the chrome's own surface, flush, with
/// a hairline along the page; floating, the kit's frosted glass with its
/// edge and its shadow. The glass is under both, so the morph between them
/// is the surface fading off the glass as the corners round.
private struct AskPaneGround: View {
    let isFloating: Bool

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: isFloating ? AskLayout.corner : 0, style: .continuous)
        ZStack {
            Color.clear.glassEffect(.regular.tint(theme.glassTint), in: shape)
            shape.fill(theme.chrome.color).opacity(isFloating ? 0 : 1)
        }
        .overlay { shape.strokeBorder(theme.glassEdge, lineWidth: Macaron.line).opacity(isFloating ? 1 : 0) }
        .overlay(alignment: .leading) {
            Rectangle().fill(theme.hairline).frame(width: Macaron.line).opacity(isFloating ? 0 : 1)
        }
        .background { GlassShadow(shape: shape, isLifted: false).opacity(isFloating ? 1 : 0) }
        .allowsHitTesting(false)
    }
}

/// The Ask pane's sizes and places, and the rule for when it may dock: only
/// where the page keeps `minimumPage` points beside it, which is the room
/// the top row needs for its three capsules. An iPad docks in landscape and
/// floats in portrait, the 13-inch included.
struct AskLayout {
    static let dockedWidth: CGFloat = 360
    /// The card's width, and the width the conversation is laid out at in
    /// both places, so docking and floating never wrap it again.
    static let floatingWidth: CGFloat = 340
    static let floatingHeight: CGFloat = 560
    /// The floating pane's corners: round the composer at its foot, so the
    /// pane, the composer and the send button in it are concentric.
    static let corner = MacaronRadius.around(AskComposer.radius, by: AskPane.inset)
    static let minimumPage: CGFloat = 800
    /// How much of the floating card must be carried past the trailing
    /// edge for letting go to dock it: two fifths of its width, 136 points.
    /// Docking had been a throw whose projected end passed the edge, and
    /// almost any flick toward that side passed it (the maintainer,
    /// 2026-12-20: "virtually any swipe in the direction of where the
    /// sidepanel would sit, it would usually resize to side panel"). Two
    /// fifths is a drag nobody makes on the way to moving the card.
    static let dockReach: CGFloat = 0.4
    /// How fast a fling must be going toward the trailing edge, in points
    /// a second, to dock the card from where it is let go. A brisk flick to
    /// move the card goes 1000 to 2000; this is a hard fling.
    static let dockFling: CGFloat = 2500
    /// How far the floating card may stand from its place against the
    /// trailing edge and still come in from past that edge and leave the
    /// same way: half its width. Further, the slide would carry it across
    /// the screen, so it grows in where it stands instead, and shrinks out
    /// there (the maintainer, 2026-12-19: dragged to the left side, "it has
    /// to travel back across the screen to the right side").
    static let slideReach: CGFloat = floatingWidth / 2
    /// How small the card is as it grows in where it stands, or shrinks
    /// out: the system's scale for a window coming and going.
    static let inPlaceScale: CGFloat = 0.92

    /// The morph between places, and the way in and out: a spring with no
    /// bounce, which a second ask turns around from where it is. It is the
    /// kit's `pane`, the spring the canvas moves the page on when it is told
    /// new insets, so the pane, the chrome making way for it and the page
    /// arrive together.
    static let morph = MacaronCurve.pane

    static func canDock(in width: CGFloat) -> Bool { width - dockedWidth >= minimumPage }

    enum Place: Hashable {
        case closed, docked, floating
    }

    let size: CGSize
    /// What the floating pane keeps clear of.
    let clear: EdgeInsets
    let keyboard: CGFloat

    /// Where the pane is drawn for `place`. Closed, it is where it opens
    /// into, past the trailing edge, so it comes in from the side.
    func rect(for place: Place, opening: AskPlacement, spot: UnitPoint, dragged: CGSize) -> CGRect {
        switch place {
        case .docked:
            return docked
        case .floating:
            return floating(at: spot).offsetBy(dx: dragged.width, dy: dragged.height)
        case .closed:
            let open = opening == .docked ? docked : floating(at: spot)
            // Where it stands, when it is far from the edge it would slide
            // in from.
            if opensInPlace(opening: opening, spot: spot) { return open }
            // Past the edge by the shadow's reach, so none of it shows.
            return open.offsetBy(dx: size.width - open.minX + 24, dy: 0)
        }
    }

    /// Whether the floating card, at `card`, reaches far enough into the
    /// dock that letting it go docks it: `dockReach` of it past the
    /// trailing edge.
    func reachesDock(_ card: CGRect) -> Bool {
        card.maxX - size.width >= card.width * Self.dockReach
    }

    /// Whether the floating card, let go at `card` going at `velocity`,
    /// docks: let go far enough into the dock, or flung at it hard, mostly
    /// sideways, from the trailing half.
    func docks(_ card: CGRect, velocity: CGSize) -> Bool {
        if reachesDock(card) { return true }
        return velocity.width >= Self.dockFling
            && velocity.width >= 2 * abs(velocity.height)
            && card.midX >= size.width / 2
    }

    /// Whether the pane opens and closes where it stands rather than
    /// sliding in from past the trailing edge: floating, further than
    /// `slideReach` from its place against that edge.
    func opensInPlace(opening: AskPlacement, spot: UnitPoint) -> Bool {
        guard opening == .floating else { return false }
        let here = floating(at: spot)
        let againstTheEdge = floating(at: UnitPoint(x: 1, y: spot.y))
        return againstTheEdge.minX - here.minX > Self.slideReach
    }

    private var docked: CGRect {
        CGRect(x: size.width - Self.dockedWidth, y: 0, width: Self.dockedWidth, height: size.height)
    }

    /// The room the floating pane may stand in: clear of the chrome, and
    /// above the keyboard when it is up.
    private var room: CGRect {
        let bottom = max(clear.bottom, keyboard + MacaronGlass.margin)
        return CGRect(
            x: clear.leading, y: clear.top,
            width: max(0, size.width - clear.leading - clear.trailing),
            height: max(0, size.height - clear.top - bottom)
        )
    }

    /// The floating pane at `spot`, a point in the room it may stand in:
    /// the top-leading corner is (0, 0), the bottom-trailing (1, 1). Where
    /// the room is shorter than the pane, as above the keyboard in landscape,
    /// the pane is as tall as the room.
    func floating(at spot: UnitPoint) -> CGRect {
        FloatingRoom(area: room).place(CGSize(width: Self.floatingWidth, height: Self.floatingHeight), at: spot)
    }

    /// The spot that puts the floating pane nearest `rect`, within its room.
    func spot(for rect: CGRect) -> UnitPoint { FloatingRoom(area: room).spot(for: rect) }
}

/// Where something that floats over the page may stand, and where in it: a
/// share of the way across and down, so it keeps its side as the room changes.
struct FloatingRoom {
    let area: CGRect

    /// `size`, or as much of it as there is room for, at `spot`: (0, 0) is the
    /// top-leading corner and (1, 1) the bottom-trailing.
    func place(_ size: CGSize, at spot: UnitPoint) -> CGRect {
        let width = min(size.width, area.width), height = min(size.height, area.height)
        return CGRect(x: area.minX + (area.width - width) * spot.x, y: area.minY + (area.height - height) * spot.y, width: width, height: height)
    }

    /// The spot nearest `rect`.
    func spot(for rect: CGRect) -> UnitPoint {
        func along(_ offset: CGFloat, _ free: CGFloat) -> CGFloat {
            free > 0 ? min(1, max(0, offset / free)) : 1
        }
        return UnitPoint(
            x: along(rect.minX - area.minX, area.width - rect.width), y: along(rect.minY - area.minY, area.height - rect.height)
        )
    }
}

// MARK: - The keyboard

/// How far the docked keyboard reaches up over this view, read by a UIKit
/// view laid out where it stands.
///
/// The editor keeps no keyboard safe area, so SwiftUI never says where the
/// keyboard is; this does, from the keyboard's own notifications. A
/// floating or split keyboard is not docked and covers nothing that moves
/// for it. The callback says whether the change should follow the
/// keyboard's motion, or happen at once, as on a rotation.
struct KeyboardReader: UIViewRepresentable {
    let onChange: (CGFloat, Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.onChange = onChange
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.onChange = onChange
    }

    final class Probe: UIView {
        var onChange: ((CGFloat, Bool) -> Void)?
        /// Where the keyboard is, in the screen's coordinates; nil when it is
        /// down.
        private var keyboard: CGRect?
        private var reported: CGFloat = 0
        private var observers: [any NSObjectProtocol] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            let center = NotificationCenter.default
            for name in [UIResponder.keyboardWillChangeFrameNotification, UIResponder.keyboardWillHideNotification] {
                observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
                    let hides = note.name == UIResponder.keyboardWillHideNotification
                    MainActor.assumeIsolated {
                        self?.keyboard = hides ? nil : frame
                        self?.report(animated: true)
                    }
                })
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        isolated deinit {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report(animated: false)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report(animated: false)
        }

        private func report(animated: Bool) {
            var overlap: CGFloat = 0
            if let keyboard, keyboard.height > 0, let screen = window?.windowScene?.screen {
                let docked = keyboard.maxY >= screen.bounds.maxY - 1 && keyboard.width >= screen.bounds.width - 1
                if docked {
                    let local = convert(keyboard, from: screen.coordinateSpace)
                    overlap = max(0, bounds.maxY - local.minY)
                }
            }
            guard overlap != reported else { return }
            reported = overlap
            onChange?(overlap, animated)
        }
    }
}
