import SwiftUI
import TNEditor
import TNModel
import UIKit

/// What presenting puts round the page (`PresentLayout`): a column beside it or
/// a bar at its foot, and My notes under it. None of it is on the other screen.

// MARK: Beside the page

/// What is on the screen and how, and the talk: its time, its page and its end.
struct PresentColumn: View {
    let editor: EditorViewModel
    let desk: PresentDesk
    let layout: PresentLayout

    static let radius: CGFloat = 28

    var body: some View {
        VStack(spacing: Spacing.m) {
            ScrollView {
                PresentChoices(editor: editor, desk: desk)
                    .padding(Spacing.l)
            }
            .scrollBounceBehavior(.basedOnSize)
            .modifier(HuggingGlass(radius: Self.radius))
            PresentTalk(editor: editor, desk: desk, layout: layout)
                .padding(Spacing.l)
                .glassPanel(radius: Self.radius)
        }
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Presenting")
    }
}

/// A scroll view no taller than what is in it, on glass.
private struct HuggingGlass: ViewModifier {
    let radius: CGFloat
    @State private var tall: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { tall = $1 }
            .frame(maxHeight: tall > 0 ? tall : nil)
            .glassPanel(radius: radius)
            .frame(maxHeight: .infinity, alignment: .top)
    }
}

/// What the other screen has now, and the three ways to have it.
struct PresentChoices: View {
    let editor: EditorViewModel
    let desk: PresentDesk

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let screen = "No screen yet. Plug in a cable, or choose Screen Mirroring in Control Center."
    static let captured = "This iPad's screen is being recorded or mirrored as it is."

    @Environment(\.isSceneCaptured) private var isCaptured

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("On the screen")
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
                .accessibilityAddTraits(.isHeader)
            picture
            if !desk.hasScreen, !isCaptured || desk.options.mode != .everything {
                Text(isCaptured ? Self.captured : Self.screen)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.appear(reduced: reduceMotion))
            }
            Rectangle().fill(theme.hairline).frame(height: Macaron.line)
            VStack(spacing: Spacing.xs) {
                ForEach(PresentMode.allCases, id: \.self) { mode in
                    PresentChoice(mode: mode, isChosen: desk.options.mode == mode) { desk.choose(mode) }
                }
            }
            // The chosen one's wash is as far from the panel's edge all round.
            .padding(.horizontal, -Spacing.s)
            .padding(.bottom, -Spacing.s)
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: desk.options.mode)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: desk.hasScreen)
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous)
        return ZStack {
            AudiencePicture(editor: editor)
                .opacity(desk.options.mode == .everything ? 0 : 1)
            if desk.options.mode == .everything {
                VStack(spacing: Spacing.s) {
                    IconView(.landscape).font(Macaron.title(.title2))
                    Text("All of this iPad").font(Macaron.body(.footnote))
                }
                .foregroundStyle(theme.muted.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.track)
                .transition(.appear(reduced: reduceMotion))
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.hairline, lineWidth: Macaron.line) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(desk.options.mode == .everything ? "The other screen shows all of this iPad" : "What the other screen shows")
    }
}

/// The page as the other screen has it, drawn by the page's own canvas a few
/// times a second.
private struct AudiencePicture: UIViewRepresentable {
    let editor: EditorViewModel

    func makeUIView(context: Context) -> UIView { editor.audienceView(frames: 30) }
    func updateUIView(_ view: UIView, context: Context) {}
}

private struct PresentChoice: View {
    let mode: PresentMode
    let isChosen: Bool
    let choose: () -> Void

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var glyph: CGFloat = 24

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Spacing.m) {
                IconView(mode.symbol)
                    .font(Macaron.body(.body))
                    .frame(width: glyph)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(mode.title)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                    Text(mode.note)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                IconView(.check)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.heldGlyph.color)
                    .opacity(isChosen ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(theme.text.color)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .frame(minHeight: 52)
            .background {
                RoundedRectangle(cornerRadius: PresentColumn.radius - Spacing.s, style: .continuous)
                    .fill(theme.heldWash)
                    .opacity(isChosen ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The time, the page with its arrows, My notes and the end.
private struct PresentTalk: View {
    let editor: EditorViewModel
    let desk: PresentDesk
    let layout: PresentLayout

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.m) {
            HStack(alignment: .firstTextBaseline) {
                PresentTime(desk: desk, size: .title)
                Spacer(minLength: Spacing.s)
                PresentPageCount(editor: editor)
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
            }
            HStack(spacing: Spacing.s) {
                button("Previous \(editor.pageWord)", .chevronLeft, isEnabled: editor.canTurn(by: -1)) { editor.turn(by: -1) }
                button("Next \(editor.pageWord)", .chevronRight, isEnabled: editor.canTurn(by: 1)) { editor.turn(by: 1) }
                button("My notes", .note, isHeld: layout.notes != nil, isEnabled: layout.canShowNotes) { desk.showNotes(layout.notes == nil) }
            }
            PresentStop(title: "Stop presenting", width: .infinity) { desk.stop() }
        }
    }

    private func button(_ name: String, _ icon: Icon, isHeld: Bool = false, isEnabled: Bool, act: @escaping () -> Void) -> some View {
        Button(action: act) {
            IconView(icon)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(isHeld ? theme.heldGlyph.color : theme.text.color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { Capsule().fill(isHeld ? theme.heldWash : theme.track) }
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(.capsule)
        }
        .buttonStyle(PressGive())
        .disabled(!isEnabled)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

extension EditorViewModel {
    var pageWord: String { isWhiteboard ? "board" : "page" }
    func canTurn(by step: Int) -> Bool { (0..<pageCount).contains(shownPageIndex + step) }
}

private struct PresentPageCount: View {
    let editor: EditorViewModel
    var isShort = false

    var body: some View {
        let count = "\(editor.shownPageIndex + 1) of \(editor.pageCount)"
        Text(isShort ? count : "\(editor.pageWord.capitalized) \(count)")
            .lineLimit(1)
            .accessibilityLabel("\(editor.pageWord.capitalized) \(count)")
    }
}

/// How long it has been. It counts by itself, and a tap offers to count from
/// nothing again, so that no stray tap loses it.
struct PresentTime: View {
    let desk: PresentDesk
    let size: TypeScale

    @Environment(\.macaron) private var theme

    var body: some View {
        Menu {
            Button("Start the time again", icon: .timer) { desk.restartTime() }
        } label: {
            if let session = desk.session {
                TimelineView(.periodic(from: session.began, by: 1)) { context in
                    Text(RecordingWords.time(Int(context.date.timeIntervalSince(session.began) * 1000)))
                        .font(Macaron.title(size).monospacedDigit())
                        .foregroundStyle(theme.text.color)
                        .contentTransition(.identity)
                        .lineLimit(1)
                        .fixedSize()
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
            }
        }
        .accessibilityLabel("Time presenting")
        .accessibilityHint("Offers to start it again")
    }
}

/// The end of it, one tap away wherever presenting is seen.
struct PresentStop: View {
    let title: String
    var width: CGFloat?
    let stop: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: stop) {
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.label(on: theme.ink).color)
                .lineLimit(1)
                .padding(.horizontal, Spacing.l)
                .frame(maxWidth: width, minHeight: width == nil ? GlassMetrics.editor.wash : 44)
                .background { Capsule().fill(theme.ink.color) }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel("Stop presenting")
    }
}

// MARK: At the foot of the page

/// All of the column in one line, for a page with no room beside it.
struct PresentBar: View {
    let editor: EditorViewModel
    let desk: PresentDesk
    let layout: PresentLayout
    /// How wide it may be.
    let room: CGFloat

    @State private var isChoosing = false
    @Environment(\.macaron) private var theme

    var body: some View {
        GlassCapsule {
            PresentTime(desk: desk, size: .subheadline)
                .padding(.horizontal, Spacing.s)
            GlassDivider()
            GlassButton(name: "Previous \(editor.pageWord)", icon: .chevronLeft, isEnabled: editor.canTurn(by: -1)) { editor.turn(by: -1) }
            if room >= 480 {
                PresentPageCount(editor: editor, isShort: true)
                    .font(MacaronGlass.count)
                    .foregroundStyle(theme.text.color)
            }
            GlassButton(name: "Next \(editor.pageWord)", icon: .chevronRight, isEnabled: editor.canTurn(by: 1)) { editor.turn(by: 1) }
            GlassDivider()
            GlassButton(name: "On the screen", icon: .present, isHeld: isChoosing) { isChoosing = true }
                .macaronBubble(isPresented: $isChoosing, arrowEdge: .bottom) {
                    PresentChoices(editor: editor, desk: desk)
                        .padding(Spacing.l)
                        .frame(width: PresentLayout.side)
                }
            GlassButton(name: "My notes", icon: .note, isHeld: layout.notes != nil, isEnabled: layout.canShowNotes) { desk.showNotes(layout.notes == nil) }
            PresentStop(title: "Stop") { desk.stop() }
                .padding(.leading, Spacing.xs)
                .padding(.trailing, GlassMetrics.editor.washInset - MacaronGlass.gap)
        }
        .environment(\.glassMetrics, .editor)
        .fixedSize()
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Presenting")
        .task {
            #if DEBUG
            guard LaunchScene.current.present == .choosing else { return }
            try? await Task.sleep(for: .seconds(1))
            isChoosing = true
            #endif
        }
    }
}

// MARK: My notes

/// Handwriting under the page that only whoever holds the iPad sees.
struct PresentNotes: View {
    let editor: EditorViewModel
    let desk: PresentDesk
    /// The iPad's own screen is being recorded or shown somewhere.
    let isCaptured: Bool

    static let title = "My notes, only on this iPad"

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.s) {
                Text(Self.title)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                GlassButton(name: "Fold My notes away", icon: .chevronDown) { desk.showNotes(false) }
            }
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.xs)
            .environment(\.glassMetrics, .editor)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(theme.seatRow.color)
        .clipShape(.rect(cornerRadius: PresentColumn.radius, style: .continuous))
        .macaronSurface(theme.seatRow, radius: PresentColumn.radius, elevation: .floating)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Self.title)
    }

    @ViewBuilder private var content: some View {
        if isCaptured {
            said("This screen is being recorded or shown, so My notes are hidden.") {
                Button { desk.showsNotesWhileCaptured = true } label: {
                    Text("Show them anyway")
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .padding(.horizontal, Spacing.l)
                        .frame(minHeight: 44)
                        .background { Capsule().fill(theme.track) }
                        .contentShape(.capsule)
                }
                .buttonStyle(PressGive())
            }
        } else if editor.asideState == .unreadable {
            said("My notes on this \(editor.pageWord) can't be read. They are kept as they are.") {}
        } else {
            AsidePaper(editor: editor)
        }
    }

    private func said(_ words: String, @ViewBuilder button: () -> some View) -> some View {
        VStack(spacing: Spacing.m) {
            Text(words)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.muted.color)
                .multilineTextAlignment(.center)
            button()
        }
        .padding(.horizontal, Spacing.l)
    }
}

/// The canvas they are written on, which is the editor's, in a holder of
/// SwiftUI's.
private struct AsidePaper: UIViewRepresentable {
    let editor: EditorViewModel

    func makeUIView(context: Context) -> UIView {
        let holder = UIView(), paper = editor.asideView()
        paper.frame = holder.bounds
        paper.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        holder.addSubview(paper)
        return holder
    }

    func updateUIView(_ holder: UIView, context: Context) {}
}

// MARK: The laser

/// The laser's three colors, on the bar while it is in the hand.
struct LaserSwatches: View {
    let editor: EditorViewModel
    let vertical: Bool

    @Environment(\.glassMetrics) private var metrics

    var body: some View {
        ForEach(EditorViewModel.laserColors) { color in
            let isHeld = color == editor.laserColor
            GlassControl(name: "\(color.name) laser", length: metrics.swatchCap, vertical: vertical) {
                editor.setLaserColor(color)
            } label: {
                GlassSwatch(colour: color.color, isHeld: isHeld)
            }
            .accessibilityAddTraits(isHeld ? .isSelected : [])
        }
    }
}

// MARK: Away from the page

/// Presenting goes on while its notebook is not in front, and this says so over
/// whatever is, with the way back and the end.
struct PresentCapsule: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var desk: PresentDesk { workspace.present }

    /// In the window that has the notebook while that is not in front there. In
    /// another only while that one is off the screen: beside it, it would say what
    /// is there to be seen.
    static func isUp(in workspace: Workspace) -> Bool {
        guard let session = workspace.present.session, let holder = workspace.present.holder else { return false }
        return holder === workspace ? workspace.activeTabID != session.notebook : holder.phase == .background
    }

    var body: some View {
        if let session = desk.session, Self.isUp(in: workspace) {
            GlassCapsule {
                Button { workspace.goTo(session.notebook) } label: {
                    HStack(spacing: Spacing.s) {
                        IconView(.present).font(GlassMetrics.editor.icon)
                        // What the room sees meanwhile.
                        Text(desk.shows == .blank && desk.hasScreen ? "The screen is black" : "Presenting")
                            .font(Macaron.title(.subheadline))
                            .lineLimit(1)
                    }
                    .foregroundStyle(theme.text.color)
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: GlassMetrics.editor.control)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Goes back to what you are presenting")
                GlassDivider()
                PresentStop(title: "Stop") { desk.stop() }
                    .padding(.trailing, GlassMetrics.editor.washInset - MacaronGlass.gap)
            }
            .environment(\.glassMetrics, .editor)
            .fixedSize()
            .macaronDenseText()
            .transition(.arrive(from: .bottom, reduced: reduceMotion))
        }
    }
}
