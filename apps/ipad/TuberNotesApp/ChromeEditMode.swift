import SwiftUI
import TNEditor
import TNModel
import UIKit

/// The chrome's edit mode, while it is open: the layout's controls as the
/// chrome draws them, the one in the finger, and where everything was last
/// laid out. As iPadOS's own edit modes are, Control Center's and the Home
/// Screen's: the controls wiggle, a finger carries one to another place or
/// into the tray, and the rest make room where it would land
/// (`Docs/Contract.md`, *The chrome is the person's to arrange*).
///
/// The order a drag shows before its drop is this object's; a drop hands
/// the whole placement to `Workspace.arrange`, which writes it. The frames
/// are kept unobserved: they are read by the finger, and a view drawn from
/// them would lay itself out again at each one.
@MainActor @Observable final class ChromeArranging {
    let layout: EditorLayout
    /// The layout's controls as the chrome draws them.
    var draft: ChromePlacement
    /// The control in the finger.
    private(set) var carried: ChromeItem?
    /// Where the finger is, in `ChromeSpace`.
    private(set) var finger: CGPoint = .zero
    /// Where the finger took the control, from the control's centre, so it
    /// is carried from where it was held.
    private(set) var grab: CGSize = .zero

    /// Each control's frame in `ChromeSpace`, as it was last laid out.
    @ObservationIgnored var items: [ChromeItem: CGRect] = [:]
    /// Each place's, the tray's among them.
    @ObservationIgnored var places: [ChromePlace: CGRect] = [:]
    /// The places whose controls run down: the toolbar standing on a side.
    @ObservationIgnored var standing: Set<ChromePlace> = []
    /// The placement before the drag, which a drag the system cancels, or
    /// one carried out of every place, goes back to.
    @ObservationIgnored private var before: ChromePlacement?

    /// How far outside a place a control still lands in it.
    static let reach: CGFloat = 12

    init(layout: EditorLayout, draft: ChromePlacement) {
        self.layout = layout
        self.draft = draft
    }

    /// The control drawn at `point`, in a place or in the tray.
    func item(at point: CGPoint) -> ChromeItem? {
        items.first { $0.value.contains(point) && draft.place(of: $0.key) != nil }?.key
    }

    func lift(_ item: ChromeItem, from start: CGPoint, at point: CGPoint) {
        guard let frame = items[item] else { return }
        before = draft
        grab = CGSize(width: start.x - frame.midX, height: start.y - frame.midY)
        finger = point
        carried = item
    }

    /// The finger moved: the controls where it would land make room for it,
    /// and carried out of every place, it goes back where it was.
    func carry(to point: CGPoint, animation: Animation) {
        finger = point
        guard let carried else { return }
        let goal = target(at: point) ?? before.flatMap { was in
            was.place(of: carried).map { ($0, was.index(of: carried) ?? 0) }
        }
        guard let (place, index) = goal else { return }
        if draft.place(of: carried) == place, place == .tray || draft.index(of: carried) == index { return }
        withAnimation(animation) { draft.move(carried, to: place, at: index) }
    }

    /// The finger lifted: the control glides into the place it made, and the
    /// placement it lands in is what to write.
    func drop(at point: CGPoint, animation: Animation) -> ChromePlacement {
        carry(to: point, animation: animation)
        before = nil
        guard let carried, let frame = items[carried] else {
            self.carried = nil
            return draft
        }
        withAnimation(animation) {
            finger = CGPoint(x: frame.midX + grab.width, y: frame.midY + grab.height)
        } completion: {
            if self.carried == carried { self.carried = nil }
        }
        return draft
    }

    func cancel(animation: Animation) {
        withAnimation(animation) {
            if let before { draft = before }
            carried = nil
        }
        before = nil
    }

    /// The place the finger is over, or within reach of, the nearest when it
    /// is near two and the smaller when it is over two, and where in its run
    /// the control would go: after every control there whose centre the
    /// finger has passed.
    func target(at point: CGPoint) -> (ChromePlace, Int)? {
        guard let carried else { return nil }
        let near = places.filter { $0.value.insetBy(dx: -Self.reach, dy: -Self.reach).contains(point) }
        func rank(_ frame: CGRect) -> (CGFloat, CGFloat) { (Self.distance(from: point, to: frame), frame.width * frame.height) }
        guard let place = near.min(by: { rank($0.value) < rank($1.value) })?.key else {
            return nil
        }
        if place == .tray {
            return EditorArrangement.canLeaveOut(carried, in: layout) ? (.tray, 0) : nil
        }
        let down = standing.contains(place)
        let passed = draft.items(in: place).filter { other in
            guard other != carried, let frame = items[other] else { return false }
            return down ? frame.midY < point.y : frame.midX < point.x
        }
        return (place, passed.count)
    }

    private static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }
}

extension EnvironmentValues {
    /// The chrome's edit mode, while it is open.
    @Entry var chromeArranging: ChromeArranging?
}

extension View {
    /// A control a person can carry while the edit mode is open: it wiggles,
    /// leaves a gap where it is while it is in the finger, and says where it
    /// was laid out.
    func arrangeable(_ item: ChromeItem) -> some View {
        modifier(Arrangeable(item: item))
    }

    /// A place controls can be carried to, while the edit mode is open.
    func arrangePlace(_ place: ChromePlace, standing: Bool = false) -> some View {
        modifier(ArrangePlace(place: place, standing: standing))
    }

    /// The menu a hold on the chrome brings out, with its one row, the way
    /// into the edit mode.
    func customizesChrome<S: Shape>(preview shape: S) -> some View {
        contentShape(.contextMenuPreview, shape)
            .contextMenu { CustomizeChromeButton() }
    }
}

/// The wiggle is drawn, not laid out: a visual effect turns the control's
/// look and nothing it measures, so a cap's frame, which its settings hang
/// off, stays still under it and nothing runs per frame but the system's
/// interpolation. The glass around it is never turned.
private struct Arrangeable: ViewModifier {
    let item: ChromeItem

    @Environment(\.chromeArranging) private var arranging
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let wiggles = arranging != nil && !reduceMotion
        // Half lean one way and half the other, each on its own beat.
        let lean: Double = item.order.isMultiple(of: 2) ? 1 : -1
        let swing = wiggles ? MacaronCurve.wiggle * 2 * lean : 0
        let rest = wiggles ? -MacaronCurve.wiggle * lean : 0
        content
            .animation(wiggles ? MacaronCurve.wiggling(beat: item.order) : MacaronCurve.control) {
                $0.visualEffect { view, _ in view.rotationEffect(.degrees(swing)) }
            }
            .animation(MacaronCurve.settle) {
                $0.visualEffect { view, _ in view.rotationEffect(.degrees(rest)) }
            }
            .opacity(arranging?.carried == item ? 0 : 1)
            .background {
                if let arranging {
                    Color.clear
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { arranging.items[item] = $0 }
                }
            }
            .accessibilityActions {
                if let arranging {
                    if let place = arranging.draft.place(of: item), let at = arranging.draft.index(of: item) {
                        if at > 0 { Button("Move earlier") { move(item, to: place, at: at - 1, in: arranging) } }
                        if at < arranging.draft.items(in: place).count - 1 {
                            Button("Move later") { move(item, to: place, at: at + 1, in: arranging) }
                        }
                    }
                    if EditorArrangement.canLeaveOut(item, in: arranging.layout) {
                        Button("Leave out") { move(item, to: .tray, at: 0, in: arranging) }
                    }
                }
            }
    }

    private func move(_ item: ChromeItem, to place: ChromePlace, at index: Int, in arranging: ChromeArranging) {
        arranging.draft.move(item, to: place, at: index)
        workspace.app.arrange(arranging.draft, in: arranging.layout)
    }
}

private struct ArrangePlace: ViewModifier {
    let place: ChromePlace
    let standing: Bool

    @Environment(\.chromeArranging) private var arranging

    func body(content: Content) -> some View {
        content.background {
            if let arranging {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { arranging.places[place] = $0 }
                    .onChange(of: standing, initial: true) { _, down in
                        if down { arranging.standing.insert(place) } else { arranging.standing.remove(place) }
                    }
            }
        }
    }
}

/// A place with nothing in it, while the edit mode is open: a dashed
/// outline a control wide in the accent, as a toolbar slot is, so there is
/// something to carry a control to.
struct EmptyPlace: View {
    var standing = false

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        let shape = Capsule()
        let along = metrics.control + 2 * metrics.inset
        shape
            .fill(theme.slotFill)
            .overlay { shape.strokeBorder(theme.slotLine, style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash)) }
            .frame(width: standing ? metrics.capsule : along, height: standing ? along : metrics.capsule)
            .accessibilityHidden(true)
    }
}

/// *Customize toolbar*: the way into the edit mode, in the menu a hold on
/// the chrome brings out and in More.
struct CustomizeChromeButton: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated static let title = "Customize toolbar"

    var body: some View {
        Button(Self.title, icon: .customize) { workspace.arrangeChrome(true, reduced: reduceMotion) }
    }
}

/// What the edit mode lays over the chrome: the finger's layer, which
/// takes every touch so the canvas under it takes none; the tray, rising
/// from the bottom edge; and the control in the finger, in a capsule of its
/// own. Laid out in `ChromeSpace`, as the chrome is.
struct ChromeEditOverlay: View {
    let arranging: ChromeArranging
    let editor: EditorViewModel
    let insert: InsertChoices
    let onPageAction: (ChromePageAction) -> Void
    /// How far up the tray sits: clear of a toolbar parked along the bottom.
    let trayLift: CGFloat

    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// What Reset took away, until the edit mode closes.
    @State private var beforeReset: ChromePlacement?

    private var curve: Animation { MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion) }
    private var isBuiltIn: Bool { arranging.draft == EditorArrangement.builtIn[arranging.layout] }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(.rect)
                    .gesture(fingerDrag)
                    .simultaneousGesture(
                        SpatialTapGesture(coordinateSpace: ChromeSpace.space).onEnded { tap(at: $0.location) }
                    )
                    .accessibilityHidden(true)

                ChromeTray(
                    arranging: arranging, canReset: !isBuiltIn, canUndoReset: isBuiltIn && beforeReset != nil,
                    done: close, reset: reset, putBack: putBack
                )
                    .frame(width: min(proxy.size.width - 2 * MacaronGlass.margin, ChromeTray.widest))
                    .frame(width: proxy.size.width, height: proxy.size.height - MacaronGlass.margin - trayLift, alignment: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))

                if let carried = arranging.carried {
                    WritingBar(
                        editor: editor,
                        row: [.item(carried)],
                        vertical: false,
                        isLifted: true,
                        insert: insert,
                        onPageAction: onPageAction,
                        requestSettings: { _ in }
                    )
                    .fixedSize()
                    .environment(\.chromeArranging, nil)
                    .position(x: arranging.finger.x - arranging.grab.width, y: arranging.finger.y - arranging.grab.height - MacaronGlass.lift)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
                }
            }
        }
        .task { await holdForScreenshot() }
    }

    private var fingerDrag: ArrangeDrag {
        ArrangeDrag { start, point in
            guard let item = arranging.item(at: start) else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                arranging.lift(item, from: start, at: point)
            }
        } changed: { point in
            arranging.carry(to: point, animation: curve)
        } ended: { point in
            guard arranging.carried != nil else { return }
            workspace.app.arrange(arranging.drop(at: point, animation: curve), in: arranging.layout)
        } cancelled: {
            arranging.cancel(animation: curve)
        }
    }

    /// A tap on a control in the tray puts it back; on the tray's glass, or
    /// on a control in its place, it does nothing; anywhere else, it closes
    /// the edit mode, as a tap on the Home Screen's wallpaper does.
    private func tap(at point: CGPoint) {
        if let item = arranging.item(at: point) {
            if arranging.draft.place(of: item) == .tray { putBack(item) }
            return
        }
        if arranging.places[.tray]?.contains(point) == true { return }
        close()
    }

    private func putBack(_ item: ChromeItem) {
        let (place, index) = EditorArrangement.putBack(item, in: arranging.draft, layout: arranging.layout)
        withAnimation(curve) { arranging.draft.move(item, to: place, at: index) }
        workspace.app.arrange(arranging.draft, in: arranging.layout)
    }

    /// The built-in arrangement, or the person's own again straight after.
    private func reset() {
        let builtIn = EditorArrangement.builtIn[arranging.layout], next = isBuiltIn ? beforeReset ?? builtIn : builtIn
        beforeReset = isBuiltIn ? nil : arranging.draft
        withAnimation(curve) { arranging.draft = next }
        workspace.app.arrange(arranging.draft, in: arranging.layout)
    }

    /// On the pane's spring, as it came: the tray is a panel at the foot.
    private func close() {
        workspace.arrangeChrome(false, reduced: reduceMotion)
    }

    /// `-TNArrangeDrag <control>`: the control carried to the end of the
    /// leading place and held there. Late, so every place has laid itself
    /// out and said where it is.
    private func holdForScreenshot() async {
        guard let item = LaunchScene.current.arrangeDrag else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard let frame = arranging.items[item], let leading = arranging.places[.leading] else { return }
        let start = CGPoint(x: frame.midX, y: frame.midY)
        let last = arranging.draft.items(in: .leading).filter { $0 != item }.last.flatMap { arranging.items[$0] }
        let goal = last.map { CGPoint(x: $0.maxX + 6, y: $0.midY) } ?? CGPoint(x: leading.minX + 24, y: leading.midY)
        withAnimation(curve) { arranging.lift(item, from: start, at: start) }
        try? await Task.sleep(for: .seconds(0.4))
        // Most of the way there, so the lifted capsule and the gap it made
        // are both seen.
        let held = CGPoint(x: goal.x + 8, y: goal.y + 12)
        arranging.carry(to: goal, animation: curve)
        withAnimation(curve) { arranging.carry(to: held, animation: curve) }
    }
}

/// The tray: a panel of frosted glass at the foot of the edit mode, with
/// Reset and Done along its top and, under them, what is left out, each a
/// glass cap with its glyph and its name.
///
/// Only Reset and Done take a touch here. The panel's body and its caps
/// pass every touch down to the edit mode's finger layer under them, which
/// carries a cap out of the tray, or puts one back on a tap.
private struct ChromeTray: View {
    let arranging: ChromeArranging
    let canReset: Bool
    let canUndoReset: Bool
    let done: () -> Void
    let reset: () -> Void
    let putBack: (ChromeItem) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    static let widest: CGFloat = 620
    private static let header: CGFloat = 44
    private static let cell: CGFloat = 76

    var body: some View {
        let left = arranging.draft.items(in: .tray)
        VStack(alignment: .leading, spacing: Spacing.s) {
            Color.clear.frame(height: Self.header)
            if left.isEmpty {
                Text("Drag here to leave out")
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .frame(maxWidth: .infinity, minHeight: 64)
            } else {
                MacaronRun {
                    ForEach(left, id: \.self) { item in
                        cap(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.m)
        .glassPanel(radius: MacaronRadius.popover)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { arranging.places[.tray] = $0 }
        .allowsHitTesting(false)
        .overlay(alignment: .top) {
            HStack {
                action(canUndoReset ? "Undo reset" : "Reset", font: Macaron.body(.subheadline), colour: theme.text.color, perform: reset)
                    .disabled(!canReset && !canUndoReset)
                    .opacity(canReset || canUndoReset ? 1 : 0.4)
                Spacer(minLength: 0)
                action("Done", font: Macaron.title(.subheadline), colour: theme.accent.color, perform: done)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, Spacing.s)
            .padding(.top, Spacing.xs)
        }
    }

    private func cap(_ item: ChromeItem) -> some View {
        VStack(spacing: Spacing.xs) {
            IconView(item.symbol)
                .font(metrics.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: metrics.control, height: metrics.control)
                .frame(width: metrics.capsule, height: metrics.capsule)
                .frostedGlass(in: Circle())
            Text(item.title)
                .font(Macaron.body(.caption2))
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
        }
        .frame(width: Self.cell)
        .opacity(arranging.carried == item ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: ChromeSpace.space) } action: { arranging.items[item] = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(item.title))
        .accessibilityHint(Text("Puts it back"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { putBack(item) }
    }

    private func action(_ title: String, font: Font, colour: Color, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(title)
                .font(font)
                .foregroundStyle(colour)
                .padding(.horizontal, Spacing.m)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// The edit mode's finger: a pan by a finger or a pointer, never the
/// Pencil, which only taps chrome, reporting where it began and where it
/// is in `ChromeSpace`. UIKit's pan, as `ChromeDrag` is, because SwiftUI's
/// drag cannot refuse a touch type.
struct ArrangeDrag: UIGestureRecognizerRepresentable {
    var began: (_ start: CGPoint, _ point: CGPoint) -> Void
    var changed: (_ point: CGPoint) -> Void
    var ended: (_ point: CGPoint) -> Void
    var cancelled: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.allowedTouchTypes = [UITouch.TouchType.direct, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        pan.maximumNumberOfTouches = 1
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let point = context.converter.location(in: ChromeSpace.space)
        let moved = context.converter.translation(in: ChromeSpace.space) ?? .zero
        switch pan.state {
        case .began: began(CGPoint(x: point.x - moved.x, y: point.y - moved.y), point)
        case .changed: changed(point)
        case .ended: ended(point)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}
