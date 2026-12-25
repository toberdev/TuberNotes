import SwiftUI
import TNLibrary
import TNModel

/// What stands for a page of a locked notebook: a lock on a plain ground. The
/// lock is a share of the cover's size, so one drawn large and flown down into
/// a cover is that cover.
struct LockedCover: View {
    @Environment(\.macaron) private var theme

    private static let share: CGFloat = 0.25

    var body: some View {
        theme.segment.color
            .overlay {
                GeometryReader { proxy in
                    // A recent card's is wide and low, a cover's is a page's.
                    let side = min(proxy.size.width * Self.share, proxy.size.height * 0.5)
                    Image(icon: .lock)
                        .resizable()
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(theme.text.color, theme.accent.color)
                        .scaledToFit()
                        .frame(width: side, height: side)
                        .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
            .accessibilityHidden(true)
    }
}

/// What the lock is about and what to tap, in the app's own window and over
/// a notebook alike.
struct LockCard: View {
    let face: LockFace
    let desk: LockDesk
    let act: (LockFace.Act) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    static let width: CGFloat = 400

    var body: some View {
        VStack(spacing: 0) {
            IconView(face.icon)
                // macaron: one-off the one picture in the window, as large as the system's own there
                .font(.system(size: 52))
                .foregroundStyle(theme.text.color)
                .frame(height: 60)
                .contentTransition(.opacity)
                .accessibilityHidden(true)
            Text(face.title)
                .font(Macaron.title(.title2))
                .foregroundStyle(theme.text.color)
                .lineLimit(3)
                .truncationMode(.middle)
                .padding(.top, Spacing.l)
                .accessibilityAddTraits(.isHeader)
            Text(face.words)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.muted.color)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .padding(.top, Spacing.xs)
            VStack(spacing: Spacing.s) {
                ForEach(Array(face.choices.enumerated()), id: \.offset) { index, choice in
                    if choice.act == .cancel, face.choices.count > 1 {
                        LockCancel(title: choice.title) { act(choice.act) }
                    } else {
                        SheetButton(title: choice.title, icon: choice.icon, isPrimary: index == 0) { act(choice.act) }
                    }
                }
            }
            .padding(.top, Spacing.l)
            .disabled(desk.isAsking)
            if face.hasAgain { again.padding(.top, Spacing.s) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    /// How long it stays open, in the line at the foot.
    private var again: some View {
        VStack(spacing: Spacing.xs) {
            Rectangle().fill(theme.hairline).frame(height: Macaron.line)
            LockAgainMenu(chosen: Bindable(desk).draft)
        }
    }
}

/// *Lock again* and its choices, the words one over the other where they need
/// the room.
private struct LockAgainMenu: View {
    @Binding var chosen: LockAgain

    @Environment(\.macaron) private var theme

    var body: some View {
        Menu {
            Picker(LockAgain.heading, selection: $chosen) {
                ForEach(LockAgain.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.m) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    value.fixedSize()
                }
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    heading
                    value
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, Spacing.xs)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .menuOrder(.fixed)
        .buttonStyle(PressGive())
        .accessibilityLabel(LockAgain.heading)
        .accessibilityValue(chosen.title)
    }

    private var heading: some View {
        Text(LockAgain.heading)
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.muted.color)
    }

    private var value: some View {
        HStack(spacing: Spacing.xs) {
            Text(chosen.title)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
            IconView(.choose)
                .font(Macaron.title(.caption2))
                .foregroundStyle(theme.muted.color)
        }
    }
}

/// The way out, in words alone under the buttons, as wide as they are.
private struct LockCancel: View {
    let title: String
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .keyboardShortcut(.cancelAction)
    }
}

/// The app's own window about a lock, no taller than what it says.
struct LockSheet: View {
    let window: LockDesk.Window
    let desk: LockDesk

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What it says, measured; until then the sheet asks what it says itself, so
    /// it doesn't come in too tall and shrink.
    @State private var height: CGFloat?

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(minWidth: 0, idealWidth: LockCard.width, maxWidth: .infinity, idealHeight: height)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .presentationDetents([height.map { .height($0) } ?? .medium])
    }

    /// All of it but the sheet it is on.
    var content: some View {
        LockCard(face: LockFace(window.request, after: window.fault, owner: desk.kind), desk: desk) { act in
            switch act {
            case .go(let way): desk.answer(by: way)
            case .without: desk.finish(.without)
            case .cancel: desk.finish(.no)
            }
        }
        .padding(MacaronRadius.sheetInset)
        .padding(.top, Spacing.s)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: window.fault)
    }
}

extension View {
    /// The lock's window over this, while it is up and `isHere`: Settings is
    /// presented over the rest of the app, and shows it over itself.
    func lockWindow(of workspace: Workspace, isHere: Bool) -> some View {
        let desk = workspace.lockDesk
        return sheet(item: Binding { isHere ? desk.window(in: workspace) : nil } set: { if $0 == nil, isHere, desk.window(in: workspace) != nil { desk.finish(.no) } }) { window in
            // As it is now: it says something else after another try.
            LockSheet(window: desk.window ?? window, desk: desk)
                .environment(\.macaron, workspace.theme)
        }
    }
}

/// What lies over a notebook that is locked, in its own tab: nothing of the
/// page, what to do, and the way back.
struct LockScreen: View {
    let notebook: NotebookID
    let name: String
    let safeArea: EdgeInsets
    let safeTop: CGFloat
    /// Whether the notebook fills the window: flying into its cover it is the
    /// ground alone.
    let isOut: Bool
    let leave: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var desk: LockDesk { workspace.lockDesk }

    var body: some View {
        theme.ground.color
            .overlay {
                GeometryReader { proxy in
                    ScrollView {
                        card
                            .padding(.horizontal, MacaronGlass.margin)
                            // Clear of Home, where the words are tall.
                            .padding(.vertical, MacaronGlass.rowBottom + Spacing.l)
                            .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .padding(.top, MacaronGlass.top(belowSafeArea: safeTop))
                .padding(.bottom, safeArea.bottom)
            }
            .overlay(alignment: .topLeading) {
                GlassCapsule { GlassButton(name: "Home", icon: .home, action: leave) }
                    .environment(\.glassMetrics, .editor)
                    .padding(.leading, MacaronGlass.margin + safeArea.leading)
                    .padding(.top, MacaronGlass.top(belowSafeArea: safeTop) + MacaronGlass.rowTop)
            }
            .opacity(isOut ? 1 : 0)
            .background(theme.ground.color)
            .contentShape(.rect)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
    }

    private var card: some View {
        let fault = desk.refused.flatMap { $0.notebook == notebook ? $0.fault : nil }
        return LockCard(face: LockFace(over: name, after: fault, owner: desk.kind), desk: desk) { act in
            if case .go(let way) = act { Task { await desk.openFront(in: workspace, by: way) } }
        }
        .padding(MacaronRadius.sheetInset)
        .padding(.top, Spacing.s)
        .frame(maxWidth: LockCard.width)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: fault)
    }
}
