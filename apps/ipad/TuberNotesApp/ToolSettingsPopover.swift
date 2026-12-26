import SwiftUI
import TNEditor
import TNModel
import UIKit

extension View {
    /// The settings of the tool in hand, in a popover off this view: a pen
    /// menu for a pen and the highlighter, the eraser menu for the eraser,
    /// the lasso's for the lasso.
    /// The chrome presents it off the cap of the tool in hand when that cap
    /// asks for the tool's settings.
    func toolSettingsPopover(isPresented: Binding<Bool>, editor: EditorViewModel) -> some View {
        popover(isPresented: isPresented) {
            DensePopoverContent { ToolSettingsPopover(editor: editor) }
                .presentationCompactAdaptation(.popover)
                .presentationBackground { FrostedPresentation() }
        }
    }
}

/// The popover's body on the kit's frosted glass: the system's regular glass
/// with the chrome at 80% laid in it, the tint `frostedGlass` uses (decided
/// 17 December 2026, Frosted over Clear and Regular). The one place the menus'
/// surface is chosen. It is a presentation background rather than
/// `glassPanel`, so the system still shapes it, arrow and all, and there is
/// one pane of glass and not a panel on top of the popover's own.
struct FrostedPresentation: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Rectangle()
            .fill(.clear)
            .glassEffect(.regular.tint(theme.glassTint), in: .rect)
    }
}

/// What the popover holds: the menu for the tool in hand. A tool with no
/// menu here, which is text and tape, closes it, because the toolbar
/// changed the tool while it was open.
struct ToolSettingsPopover: View {
    let editor: EditorViewModel

    @State private var room = PopoverRoom()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme

    var body: some View {
        Group {
            switch editor.tool {
            case .ink, .bucket:
                PenSettings(editor: editor)
            case .erase(let eraser):
                EraserSettings(editor: editor, eraser: eraser)
            case .lasso(let shape):
                LassoSettings(editor: editor, shape: shape)
            case .text, .tape:
                EmptyView()
            }
        }
        // Switches and sliders in the theme's accent, as Settings' are.
        .tint(theme.accent.color)
        .padding(ToolSettingsMetrics.padding)
        .frame(width: ToolSettingsMetrics.width)
        // One pen has more settings than another. The menu is placed whole:
        // the segment just let go is still coming back from its press, and
        // on its own it rode that spring to its new place in the popover.
        .geometryGroup()
        .background { PopoverRoomProbe(room: room) }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room.make($0) }
        .onChange(of: editor.tool.hasMenu) { _, hasMenu in
            if !hasMenu { dismiss() }
        }
    }
}

/// Takes a popover to a new size in the frame its menu does.
///
/// SwiftUI's popover follows a frame late and holds the menu in its middle
/// meanwhile, so switching to a pen with more settings threw the whole menu
/// up for that frame and one with fewer threw it down, which read as a flash
/// (the maintainer, 2026-12-22). Told here, only the popover's bottom edge
/// moves, and the menu stays where it is under the arrow. A menu whose
/// height is on its way somewhere tells it every frame (`RidingHeight`).
@MainActor
final class PopoverRoom {
    fileprivate weak var probe: UIView?

    func make(_ size: CGSize) {
        guard let popover = probe?.controller?.popoverPresentationController,
              let container = popover.containerView,
              !popover.presentedViewController.isBeingPresented,
              popover.presentedViewController.preferredContentSize != size
        else { return }
        UIView.performWithoutAnimation {
            popover.presentedViewController.preferredContentSize = size
            container.layoutIfNeeded()
        }
    }
}

struct PopoverRoomProbe: UIViewRepresentable {
    let room: PopoverRoom

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        room.probe = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { room.probe = view }
}

private extension UIView {
    /// The controller this view is in.
    var controller: UIViewController? {
        sequence(first: self as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
    }
}

/// As tall as the page on the menu, or as there is room for, when the page
/// scrolls. On its way to another page's height it is laid out anew every
/// frame, and tells the popover each: UIKit will not take a popover to a new
/// size on a spring from inside SwiftUI's layout, and its edge jumped to
/// where it was going while the pages were still sliding.
struct RidingHeight: ViewModifier, Animatable {
    var height: CGFloat
    let isKnown: Bool
    let onChange: @MainActor (CGFloat) -> Void

    nonisolated var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }

    func body(content: Content) -> some View {
        // Whole points: a spring's last moves are smaller than a pixel, and
        // each would lay the popover out again.
        let shown = height.rounded(.up)
        content
            .frame(idealHeight: isKnown ? shown : nil, maxHeight: isKnown ? shown : nil, alignment: .top)
            .onChange(of: shown) { _, shown in
                if isKnown { onChange(shown) }
            }
    }
}

/// A card in a bubble whose rows come and go. The bubble takes each new
/// height on the kit's spring, with the card's top where it was: SwiftUI's
/// own popover is the new size in one frame, before the card is.
private struct RidingBubble: ViewModifier {
    let width: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var height: CGFloat?
    @State private var room = PopoverRoom()

    func body(content: Content) -> some View {
        // The bubble's own padding, which a ring round a field reaches into.
        let inset = MacaronRadius.groupInset
        content
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { next in
                withAnimation(height == nil || reduceMotion ? nil : MacaronCurve.pane) { height = next }
            }
            .modifier(RidingHeight(height: height ?? 0, isKnown: height != nil) {
                room.make(CGSize(width: width + 2 * inset, height: $0 + 2 * inset))
            })
            .padding(inset)
            .clipped()
            .padding(-inset)
            .geometryGroup()
            .background { PopoverRoomProbe(room: room) }
    }
}

extension View {
    /// For what is in a `macaronBubble` and changes its height while it is up.
    func ridesBubble(width: CGFloat) -> some View { modifier(RidingBubble(width: width)) }
}

/// The menus' one set of sizes: dense, as the rest of the chrome is.
enum ToolSettingsMetrics {
    static let width: CGFloat = 312
    static let padding = Spacing.m
    static let gap = Spacing.s
    static let segment: CGFloat = 44
    static let preview: CGFloat = 76
    /// Concentric with the popover, `padding` in from its edge.
    static let groupRadius = MacaronRadius.inside(MacaronRadius.popover, by: padding)
    static let thicknessWidth: CGFloat = 248

    /// Screen points per page point at 100%, where a page draws at its real
    /// size: a page point is 1/72 inch and an iPad's point is 1/132.
    static let pageScale: CGFloat = 132.0 / 72.0

    /// How wide the pen preview draws a pen's nib on the screen, in points,
    /// by zooming in on the stroke rather than widening the pen: it
    /// shows a pen's character large, not its size. At the
    /// page's 100% a 0.45 mm nib is a hairline in which no setting shows.
    static let previewNib: CGFloat = 7
}

// MARK: The pen menu

/// A pen's menu: a live stroke in the pen as it is
/// set, the pen's style among the three pens, and every setting the engine
/// reads for that pen. No thickness: that is on the toolbar, off each of
/// the bar's widths (`WidthSizeSlider`).
///
/// A slider's moves change a draft, which the preview draws; the pen in
/// hand takes the draft when the slider is let go, so a drag is one tool
/// change and one write of the palette, not one per step.
///
/// One view for every kind: a menu made anew for each pen blinked as the
/// kinds were switched (the maintainer, 2026-12-22). Paint bucket is the
/// fourth of them, with a filled drawing for its stroke and nothing to set:
/// its color is the bar's.
private struct PenSettings: View {
    let editor: EditorViewModel

    /// The pen being adjusted, with its kind, so a draft is never shown or
    /// kept as another pen's.
    @State private var draft: (kind: InkKind, preset: InkPreset)?
    @State private var isDragging = false
    @Environment(\.macaron) private var theme

    /// The pen in hand; nil for paint bucket.
    private var held: (kind: InkKind, preset: InkPreset)? {
        if case .ink(let kind, let preset) = editor.tool { (kind, preset) } else { nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            MenuTitle(held?.kind.name ?? editor.tool.label)
            if let held {
                StrokePreview(pen: held.kind.pen(laid(held.kind, shown(held.kind, held.preset))))
            } else if let color = editor.tool.color {
                FillPreview(color: color.rgba, line: ToolColor.black.rgba)
            }
            if held?.kind != .highlighter { kinds }
            if let held { settings(held.kind, shown(held.kind, held.preset)) } else { explained }
        }
        // A slider the next pen does not have goes without its release.
        .onChange(of: held?.kind) { isDragging = false }
    }

    private func shown(_ kind: InkKind, _ preset: InkPreset) -> InkPreset {
        draft.flatMap { $0.kind == kind ? $0.preset : nil } ?? preset
    }

    /// The preset in the color it lays: a highlighter's is not the palette's.
    private func laid(_ kind: InkKind, _ preset: InkPreset) -> InkPreset {
        if case .ink(_, let laid) = editor.colors.laid(EditorTool.ink(kind, preset)) { laid } else { preset }
    }

    private var explained: some View {
        Text("Tap inside a closed shape to fill it")
            .font(Macaron.body(.caption))
            .foregroundStyle(theme.muted.color)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    @ViewBuilder private func settings(_ kind: InkKind, _ shown: InkPreset) -> some View {
        if kind == .highlighter {
            SettingsGroup {
                Toggle(isOn: Binding { shown.drawsStraight } set: { on in change(kind) { $0.drawsStraight = on } }) {
                    Text("Straighten lines")
                        .font(Macaron.body(.footnote))
                        .foregroundStyle(theme.text.color)
                }
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: ToolSettingsMetrics.segment)
            }
        }
        SettingsGroup {
            ForEach(Array(kind.settings.enumerated()), id: \.element) { index, setting in
                if index > 0 { GroupDivider() }
                SettingSlider(
                    name: setting.name,
                    reading: "\(Int((Double(shown.tuning[setting]) / 10).rounded()))%",
                    value: Binding {
                        Double(shown.tuning[setting]) / 1000
                    } set: { fraction in
                        change(kind) { $0.tuning[setting] = setting.stop(nearest: fraction) }
                    },
                    range: 0...1,
                    step: 1 / Double(setting.stops.count - 1),
                    marksSteps: setting.marksStops,
                    isDragging: $isDragging,
                    onRelease: commit
                )
            }
        }
    }

    /// The pen's kind, among its three: the engine's three nibs, each with
    /// its own settings, all with the pen's colour and width. Then paint
    /// bucket, which has a color of its own.
    private var kinds: some View {
        HStack(spacing: Spacing.xs) {
            ForEach(InkKind.pens, id: \.self) { other in
                SettingsSegment(name: other.name, symbol: other.symbol, isHeld: other == held?.kind) {
                    // Read again at the tap, as the bar's caps are.
                    guard editor.tool.isPen || editor.tool.isBucket else { return }
                    editor.select(.ink(other))
                }
            }
            SettingsSegment(name: "Paint bucket", symbol: .paintBucket, isHeld: editor.tool.isBucket) {
                guard editor.tool.isPen else { return }
                editor.selectBucket()
            }
        }
    }

    private func change(_ kind: InkKind, _ edit: (inout InkPreset) -> Void) {
        guard let held, held.kind == kind else { return }
        var next = shown(kind, held.preset)
        edit(&next)
        draft = (kind, next)
        // An adjustment that is no drag, a VoiceOver swipe, lands at once.
        if !isDragging { commit() }
    }

    private func commit() {
        defer { draft = nil }
        guard let draft, let held, draft.kind == held.kind, draft.preset != held.preset else { return }
        editor.setInkPreset(draft.preset)
    }
}

/// What paint bucket does, in its color: a drawing of two shapes that meet,
/// the one behind filled up to the lines of the one in front.
private struct FillPreview: View {
    let color: RGBA8
    let line: RGBA8

    var body: some View {
        Canvas { context, size in
            let r = size.height * 0.34
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let back = Path(ellipseIn: CGRect(x: middle.x - r * 1.75, y: middle.y - r, width: 2 * r, height: 2 * r))
            let front = Path(ellipseIn: CGRect(x: middle.x - r * 0.25, y: middle.y - r, width: 2 * r, height: 2 * r))
            context.fill(back.subtracting(front), with: .color(color.color))
            let stroke = StrokeStyle(lineWidth: 2.4, lineCap: .round)
            context.stroke(back, with: .color(line.color), style: stroke)
            context.stroke(front, with: .color(line.color), style: stroke)
        }
        .frame(height: ToolSettingsMetrics.preview)
        .paperCard()
        .accessibilityHidden(true)
    }
}

/// One of the bar's widths set to another size, on a slider in the bubble
/// off it: a pen's or the highlighter's thickness
/// in millimetres, an eraser's size in points across. Let go, the width is
/// that size for every tool sharing its set, and the tool in hand, which
/// sits on it, takes it. Under a pen's or the highlighter's is how that
/// width's line is drawn: solid, dashed or dotted.
struct WidthSizeSlider: View {
    let editor: EditorViewModel
    let width: ToolWidth

    @State private var draft: Double?
    @State private var isDragging = false

    var body: some View {
        if let run = editor.tool.widthRun {
            let size = draft ?? editor.palette.widths.size(width, in: run)
            VStack(spacing: Spacing.s) {
                SettingSlider(
                    name: run.sizeName,
                    reading: run.reading(size),
                    value: Binding { size } set: { value in
                        draft = value
                        if !isDragging { commit() }
                    },
                    range: run.range,
                    step: run.step,
                    marksSteps: false,
                    isDragging: $isDragging,
                    onRelease: commit
                )
                if case .ink(let kind, _) = editor.tool { lines(editor.palette.widths.line(width, for: kind)) }
            }
            .frame(width: ToolSettingsMetrics.thicknessWidth)
            .id(run)
        }
    }

    private func lines(_ line: LineLook) -> some View {
        GlassTrack {
            ForEach(LineLook.allCases, id: \.self) { look in
                GlassPictureSegment(name: look.name, isChosen: look == line) {
                    // Read again at the tap: another tool may be in hand.
                    guard case .ink = editor.tool else { return }
                    editor.setLine(look, on: width)
                } picture: {
                    LineSample(look: look)
                }
            }
        }
        .environment(\.glassMetrics, .editor)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Line")
    }

    private func commit() {
        defer { draft = nil }
        guard let draft, let run = editor.tool.widthRun, draft != editor.palette.widths.size(width, in: run) else { return }
        editor.resize(width, to: draft)
    }
}

extension WidthRun {
    /// What a width's size is called.
    var sizeName: String {
        switch self {
        case .pen: "Pen thickness"
        case .highlighter: "Highlighter thickness"
        case .eraser: "Eraser size"
        }
    }

    func reading(_ size: Double) -> String {
        switch self {
        case .pen, .highlighter: String(format: "%.2f mm", size)
        case .eraser: String(format: "%.0f pt", size)
        }
    }
}

/// The stroke at the top of the pen menu: the engine's own triangles for
/// one wave drawn light to firm to light, slow to quick to slow, so that
/// pressure, speed and the tip all show, zoomed in until the nib is
/// `previewNib` wide, on the paper the page has in every theme. The wave
/// dips, rises and falls again.
struct StrokePreview: View {
    let pen: Pen

    @Environment(\.macaron) private var theme

    var body: some View {
        Canvas { context, size in
            let zoom = min(max(ToolSettingsMetrics.previewNib / CGFloat(pen.widthPoints), ToolSettingsMetrics.pageScale), 12)
            context.fill(
                Self.path(Self.triangles(pen, in: size, zoom: zoom)),
                with: .color(pen.color.color.opacity(pen.kind.isHighlighter ? PenKind.highlighterOpacity : 1))
            )
        }
        .frame(height: ToolSettingsMetrics.preview)
        .paperCard()
        .accessibilityHidden(true)
    }

    static func path(_ triangles: [CGPoint]) -> Path {
        var path = Path()
        for start in stride(from: 0, to: triangles.count - 2, by: 3) {
            path.move(to: triangles[start])
            path.addLine(to: triangles[start + 1])
            path.addLine(to: triangles[start + 2])
            path.closeSubpath()
        }
        return path
    }

    /// Screen points, every three one triangle, for the wave drawn across
    /// `size` and seen at `zoom` screen points per page point.
    static func triangles(_ pen: Pen, in size: CGSize, zoom: CGFloat) -> [CGPoint] {
        let inset: CGFloat = 26
        let count = 72
        let live = LiveStroke(pen: pen)
        var samples: [PenSample] = []
        var t = 0.0
        var previous: CGPoint?
        for i in 0..<count {
            let u = Double(i) / Double(count - 1)
            let screen = CGPoint(
                x: inset + u * (size.width - 2 * inset),
                y: size.height / 2 + sin(2 * .pi * 0.98 * u + 0.15) * size.height * 0.28
            )
            let page = CGPoint(x: screen.x / zoom, y: screen.y / zoom)
            let swell = sin(u * .pi)
            if let previous {
                // Slow at the ends and quick through the middle, in page
                // points a second, as a hand writes at any zoom.
                t += hypot(page.x - previous.x, page.y - previous.y) / (60 + 200 * swell)
            }
            previous = page
            samples.append(PenSample(
                x: Float(page.x), y: Float(page.y), t: t,
                force: Float(0.06 + 0.5 * swell), altitude: 1.1, azimuth: 0, roll: 0
            ))
        }
        live.add(samples)
        guard let stroke = live.finish(id: StrokeID(), created: Date()) else { return [] }
        return InkEngine.mesh(of: stroke).map { CGPoint(x: CGFloat($0.x) * zoom, y: CGFloat($0.y) * zoom) }
    }
}

/// The eraser's size against a line of writing: the fountain pen as it
/// comes, at the page's 100%, and the eraser's outline over it at its size
/// on the glass, which is what the canvas draws under the Pencil at every
/// zoom.
private struct EraserPreview: View {
    let diameter: Double

    @Environment(\.macaron) private var theme

    var body: some View {
        // On the group's gray with no ring, as the settings' groups are: a
        // white card ringed on a white popover is two edges for one thing.
        // The line takes the words' colour, so it reads after dark too.
        let line = theme.text.color
        Canvas { context, size in
            let pen = InkEngine.defaults(.fountain, color: ToolColor.black.rgba)
            // At its size on the glass when it fits; a larger one is drawn
            // smaller, with the line of writing beside it shrunk alike, so
            // the two keep their proportion.
            let fits = min(1, (size.height - 12) / diameter)
            let scale = ToolSettingsMetrics.pageScale * fits
            context.fill(StrokePreview.path(StrokePreview.triangles(pen, in: size, zoom: scale)), with: .color(line))
            let across = diameter * fits
            let reach = CGRect(x: (size.width - across) / 2, y: (size.height - across) / 2, width: across, height: across)
            context.fill(Path(ellipseIn: reach), with: .color(Color.gray.opacity(0.14)))
            context.stroke(Path(ellipseIn: reach.insetBy(dx: 0.6, dy: 0.6)), with: .color(Color.gray.opacity(0.9)), lineWidth: 1.2)
        }
        .frame(height: ToolSettingsMetrics.preview)
        .background(theme.track, in: RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous))
        .accessibilityHidden(true)
    }
}

// MARK: The lasso menu

/// The lasso's menu: a loop by hand or a box.
private struct LassoSettings: View {
    let editor: EditorViewModel
    let shape: LassoShape

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            MenuTitle("Lasso")
            HStack(spacing: Spacing.xs) {
                ForEach(LassoShape.allCases, id: \.self) { other in
                    SettingsSegment(name: other.name, symbol: other.symbol, isHeld: other == shape) {
                        guard case .lasso = editor.tool else { return }
                        editor.setLassoShape(other)
                    }
                }
            }
        }
    }
}

// MARK: The eraser menu

/// The eraser's menu: the three kinds, each at the
/// size it keeps. The size is the bar's: its three widths, each set from a
/// double tap on it (the maintainer, 18 December 2026: "get rid of the size
/// customization from the eraser's context menu").
private struct EraserSettings: View {
    let editor: EditorViewModel
    let eraser: Eraser

    @Environment(\.macaron) private var theme

    /// The summary sits 4 under the modes it describes and 12 above the
    /// preview, so it reads as the modes' and not the picture's.
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuTitle("Eraser")
                .padding(.bottom, ToolSettingsMetrics.gap)
            HStack(spacing: Spacing.xs) {
                ForEach(EraserMode.allCases, id: \.self) { mode in
                    SettingsSegment(name: mode.name, symbol: mode.symbol, isHeld: mode == eraser.mode) {
                        guard case .erase = editor.tool else { return }
                        editor.selectEraser(mode)
                    }
                }
            }
            Text(eraser.mode.summary)
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.m)
            EraserPreview(diameter: eraser.diameter)
                .padding(.bottom, ToolSettingsMetrics.gap)
            options
        }
    }

    /// The two options, the same for every mode.
    private var options: some View {
        let options = editor.palette.eraserOptions
        return SettingsGroup {
            option("Erase highlighter only", isOn: options.highlighterOnly) { $0.highlighterOnly = $1 }
            GroupDivider()
            option("Switch back after erasing", isOn: options.switchesBack) { $0.switchesBack = $1 }
        }
    }

    private func option(_ title: String, isOn: Bool, set: @escaping (inout EraserOptions, Bool) -> Void) -> some View {
        Toggle(isOn: Binding {
            isOn
        } set: { on in
            var next = editor.palette.eraserOptions
            set(&next, on)
            editor.setEraserOptions(next)
        }) {
            Text(title)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.text.color)
        }
        .padding(.horizontal, Spacing.m)
        .frame(minHeight: ToolSettingsMetrics.segment)
    }
}

// MARK: Parts

private struct MenuTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(text)
            .font(Macaron.title(.subheadline))
            .foregroundStyle(theme.text.color)
            .frame(maxWidth: .infinity)
    }
}

/// One of a menu's choices: a glyph over its name, the one held on the
/// accent's wash, as the held tool is on the bar.
private struct SettingsSegment: View {
    let name: String
    let symbol: Icon
    let isHeld: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: Spacing.xs) {
                // One frame for every glyph, so the names share a baseline.
                IconView(symbol).font(Macaron.body(.body)).frame(height: 22)
                Text(name).font(Macaron.body(.caption2))
            }
            .foregroundStyle((isHeld ? theme.heldGlyph : theme.text).color)
            .frame(maxWidth: .infinity, minHeight: ToolSettingsMetrics.segment)
            .padding(.vertical, Spacing.xs)
            .background {
                RoundedRectangle(cornerRadius: MacaronRadius.inside(ToolSettingsMetrics.groupRadius, by: 2), style: .continuous)
                    .fill(isHeld ? theme.heldWash : .clear)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

/// The settings in one grouped card: a row each,
/// a hairline between.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(
                theme.track,
                in: RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous)
            )
    }
}

struct GroupDivider: View {
    @Environment(\.macaron) private var theme

    var body: some View {
        Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Spacing.m)
    }
}

/// A setting's name and reading over its slider: the name at the leading edge,
/// in sentence case as every word of the app is (`Docs/Design/Feel.md`), the
/// reading at the trailing one. A stepped slider stops at its steps, and marks
/// them when
/// `marksSteps`: the shape settings' few and not stabilization's hundred.
struct SettingSlider: View {
    let name: String
    let reading: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double
    let marksSteps: Bool
    @Binding var isDragging: Bool
    let onRelease: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.xxs) {
            HStack {
                Text(name)
                    .font(Macaron.body(.caption2))
                Spacer()
                Text(reading)
                    .font(Macaron.body(.caption2).monospacedDigit())
            }
            .foregroundStyle(theme.text.color)
            .accessibilityHidden(true)
            slider
                .controlSize(.small)
            .tint(theme.accent.color)
            .accessibilityValue(reading)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.top, Spacing.s)
        .padding(.bottom, Spacing.xs)
    }

    /// A stepped slider marks every step of its own accord, so one of many
    /// steps runs free and its value snaps to the step instead: a hundred
    /// marks under a track are a dotted line.
    @ViewBuilder private var slider: some View {
        if marksSteps {
            Slider(value: value, in: range, step: step) {
                Text(name)
            } tick: { at in
                SliderTick(at)
            } onEditingChanged: { editing($0) }
        } else {
            Slider(value: snapped, in: range) {
                Text(name)
            } onEditingChanged: { editing($0) }
        }
    }

    private var snapped: Binding<Double> {
        Binding {
            value.wrappedValue
        } set: { free in
            let steps = ((free - range.lowerBound) / step).rounded()
            value.wrappedValue = min(max(range.lowerBound + steps * step, range.lowerBound), range.upperBound)
        }
    }

    private func editing(_ editing: Bool) {
        isDragging = editing
        if !editing { onRelease() }
    }
}

private extension View {
    /// The paper a preview's ink lies on, white in every theme as the page
    /// is.
    func paperCard() -> some View {
        modifier(PaperCard())
    }
}

private struct PaperCard: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous)
        content
            .background(theme.paper.color, in: shape)
            .overlay { shape.strokeBorder(theme.hairline) }
            .clipShape(shape)
    }
}

// MARK: Names

extension InkKind {
    var name: String {
        switch self {
        case .fountain: "Fountain pen"
        case .ball: "Ball pen"
        case .brush: "Brush pen"
        case .highlighter: "Highlighter"
        }
    }

    /// The bar's glyph for the pen, so the menu and the bar agree.
    var symbol: Icon { EditorTool.ink(self, InkPreset(self, color: .black, width: .medium)).symbol }
}

extension EditorTool {
    /// Whether the popover has a menu for the tool.
    var hasMenu: Bool {
        switch self {
        case .ink, .bucket, .erase, .lasso: true
        case .text, .tape: false
        }
    }
}

extension LassoShape {
    var name: String {
        switch self {
        case .freehand: "Freehand"
        case .rectangle: "Rectangle"
        }
    }

    var symbol: Icon {
        switch self {
        case .freehand: .lasso
        case .rectangle: .lassoBox
        }
    }
}

extension EraserMode {
    var name: String {
        switch self {
        case .stroke: "Stroke"
        case .standard: "Standard"
        case .precision: "Precision"
        }
    }

    var symbol: Icon {
        switch self {
        case .stroke: .eraserStroke
        case .standard: .eraser
        case .precision: .eraserPrecise
        }
    }

    var summary: String {
        switch self {
        case .stroke: "Erases whole strokes"
        case .standard: "Erases the part it passes over"
        case .precision: "Erases only inside its outline"
        }
    }
}

extension PenSetting {
    /// What the four are called.
    var name: String {
        switch self {
        case .tipSharpness: "Tip sharpness"
        case .pressureSensitivity: "Pressure sensitivity"
        case .tipFlatness: "Tip flatness"
        case .stabilization: "Stroke stabilization"
        }
    }
}
