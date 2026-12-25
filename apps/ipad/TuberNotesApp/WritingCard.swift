import SwiftUI
import TNEditor
import TNModel
import TNRender

/// What can be done with the handwriting in a lasso selection, on a pane of
/// glass beside it. Its own pane and not a popover: the page has to stay in
/// sight, and be moved about, while a slider straightens what is on it.
struct WritingCard: View {
    let editor: EditorViewModel
    let writing: EditorViewModel.Handwriting
    /// What some ink says, read as a page of the notebook is.
    let read: Read
    /// The LaTeX of some ink; nil where nothing on this iPad can say, and
    /// then there is no tab for it.
    let formula: Formula?

    typealias Read = @MainActor (Ink, _ onBoard: Bool) async -> [WrittenLine]?
    typealias Formula = @Sendable (Ink) async -> String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width: CGFloat = 440
    static let inset = Spacing.m
    /// A capsule button's corner, and the inset round it.
    static let radius = MacaronRadius.around(MacaronRadius.capsule(36), by: inset)

    var body: some View {
        VStack(spacing: Spacing.s) {
            HStack(spacing: Spacing.xs) {
                CardClose { editor.finishHandwriting(keeping: false) }
                    // Its glyph as far in as the panel under it.
                    .padding(.leading, -Spacing.s)
                tabs
            }
            ZStack(alignment: .top) {
                switch use {
                case .text:
                    TypePanel(editor: editor, writing: writing, read: read)
                        .transition(.giveWay)
                case .math:
                    if let formula { MathPanel(editor: editor, writing: writing, read: formula).transition(.giveWay) }
                case .straighten:
                    StraightenPanel(editor: editor, writing: writing).transition(.giveWay)
                }
            }
        }
        .padding(Self.inset)
        .glassPanel(radius: Self.radius)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Writing")
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }

    private var uses: [EditorViewModel.HandwritingUse] { EditorViewModel.HandwritingUse.allCases.filter { $0 != .math || formula != nil } }
    private var use: EditorViewModel.HandwritingUse { uses.contains(editor.handwritingUse) ? editor.handwritingUse : .text }

    private var tabs: some View {
        GlassTrack {
            ForEach(uses, id: \.self) { use in
                GlassSegment(title: use.name, isChosen: self.use == use) {
                    withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { editor.useHandwriting(for: use) }
                }
                // The track shares its width out evenly, and in a narrow
                // window a third of it is less than the longest name.
                .frame(minWidth: use == .straighten ? 86 : 44)
                .accessibilityShowsLargeContentViewer { Text(use.name) }
            }
        }
        .environment(\.glassMetrics, .editor)
        .frame(minHeight: 44)
    }

    /// Where the card goes, by its corner on the canvas: under the toolbar and
    /// in line with it, as if it had come out of it, or over what is selected,
    /// or beside it, and only when none of those has room, over it at the
    /// foot of the page. `clear` is what the chrome and the keyboard leave.
    static func place(_ card: CGSize, bar: CGRect, around: CGRect, clear: CGRect) -> CGPoint {
        let gap = Spacing.s, area = clear.insetBy(dx: gap, dy: gap)
        let taken = bar.union(around)
        let x = max(area.minX, min(bar.minX, area.maxX - card.width))
        let under = taken.maxY + gap, over = taken.minY - gap - card.height
        if under + card.height <= area.maxY { return CGPoint(x: x, y: max(under, area.minY)) }
        if over >= area.minY { return CGPoint(x: x, y: min(over, area.maxY - card.height)) }
        let y = max(area.minY, min(around.minY, area.maxY - card.height))
        for taken in [taken, around] {
            let after = taken.maxX + gap, before = taken.minX - gap - card.width
            if after + card.width <= area.maxX { return CGPoint(x: max(after, area.minX), y: y) }
            if before >= area.minX { return CGPoint(x: min(before, area.maxX - card.width), y: y) }
        }
        return CGPoint(x: max(area.minX, min(area.midX - card.width / 2, area.maxX - card.width)), y: max(area.minY, area.maxY - card.height))
    }
}

extension WritingCard {
    /// Whether the card, at `card`, goes to its place for writing that has
    /// come to a stand: only from over it or its toolbar, and only to where
    /// it covers none of the writing.
    static func makesWay(_ card: CGRect, bar: CGRect, around: CGRect, clear: CGRect) -> Bool {
        guard card.intersects(around) || card.intersects(bar) else { return false }
        return !CGRect(origin: place(card.size, bar: bar, around: around, clear: clear), size: card.size).intersects(around)
    }
}

extension EditorViewModel.HandwritingUse {
    var name: String {
        switch self {
        case .text: "Text"
        case .math: "Math"
        case .straighten: "Straighten"
        }
    }
}

/// The way out of the card, which leaves the page as it was.
private struct CardClose: View {
    let action: () -> Void
    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            IconView(.close)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(PressGive())
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("Close")
    }
}

/// What a panel of the card shows on its recessed ground: words to change, or
/// a formula. As tall while it is waited for as with a little in it, so the
/// card hardly moves when it comes.
private struct CardWell<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(\.macaron) private var theme

    var body: some View {
        ZStack { content() }
            .frame(maxWidth: .infinity, minHeight: 88)
            .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.inside(WritingCard.radius, by: WritingCard.inset), style: .continuous))
    }
}

/// Why there is nothing to use, and what to do about it.
private struct CardNothing: View {
    let what: String
    let next: String
    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.xxs) {
            Text(what)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
            Text(next)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(Spacing.m)
        .accessibilityElement(children: .combine)
    }
}

/// The two things to do with what was read, side by side, or one over the
/// other where they don't fit.
private struct CardActions: View {
    let copy: String
    let canUse: Bool
    /// Nil where `canUse` says it.
    var canReplace: Bool?
    /// Nil where it can only be copied.
    let replace: (() -> Void)?
    let onCopy: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copies = 0
    @State private var isCopied = false

    var body: some View {
        // Measured as they are at rest: "Copied" is shorter, and two that then
        // had room beside each other would change places under the finger.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.s) { buttons() }.hidden().overlay { HStack(spacing: Spacing.s) { buttons(isCopied: isCopied) } }
            VStack(spacing: 0) { buttons() }.hidden().overlay { VStack(spacing: 0) { buttons(isCopied: isCopied) } }
        }
        .task(id: copies) {
            guard copies > 0 else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { isCopied = true }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { isCopied = false }
        }
    }

    @ViewBuilder private func buttons(isCopied: Bool = false) -> some View {
        LibraryActionButton(title: isCopied ? "Copied" : copy, icon: isCopied ? .check : .copy, isPrimary: false, isEnabled: canUse, fillsWidth: true) {
            onCopy()
            copies += 1
        }
        if let replace {
            LibraryActionButton(title: "Replace writing", isEnabled: canReplace ?? canUse, fillsWidth: true, action: replace)
        }
    }
}

/// What the writing says, to change, copy or put on the page.
private struct TypePanel: View {
    let editor: EditorViewModel
    @Bindable var writing: EditorViewModel.Handwriting
    let read: WritingCard.Read

    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: Spacing.xs) {
            CardWell {
                switch writing.reading {
                case .looking:
                    ProgressView().accessibilityLabel("Reading")
                case .nothing:
                    CardNothing(what: "Couldn't read this writing", next: "Select a line or two of it.")
                case .found:
                    TextField("Text", text: $writing.words, axis: .vertical)
                        .lineLimit(typeSize.isAccessibilitySize ? 1...3 : 2...8)
                        .font(Macaron.body(.body))
                        .foregroundStyle(theme.text.color)
                        .tint(theme.accent.color)
                        .padding(Spacing.m)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            if case .found(let found) = writing.reading, let note = Self.note(found.unread) {
                Text(note)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Spacing.m)
            }
            if writing.reading != .nothing {
                CardActions(
                    copy: "Copy text", canUse: canUse,
                    replace: editor.canTypeHandwriting ? { editor.typeHandwriting() } : nil,
                    onCopy: editor.copyHandwriting
                )
            }
        }
        .task { await editor.readHandwriting(by: read) }
    }

    /// Why there is a gap among the words.
    static func note(_ unread: Int) -> String? {
        switch unread {
        case 0: nil
        case 1: "Couldn't read 1 line. Type it in the gap."
        default: "Couldn't read \(unread) lines. Type them in the gaps."
        }
    }

    private var canUse: Bool {
        guard case .found = writing.reading else { return false }
        return !writing.words.allSatisfy(\.isWhitespace)
    }
}

/// The formula the writing is, set in type over its LaTeX, which can be put
/// right by hand: what is set follows as it is typed.
private struct MathPanel: View {
    let editor: EditorViewModel
    @Bindable var writing: EditorViewModel.Handwriting
    let read: WritingCard.Formula

    @Environment(\.macaron) private var theme

    var body: some View {
        let set = Result { () throws(MathMarkup.Fault) in try MathMarkup(writing.latex) }
        let setting = (try? set.get()).flatMap { MathSetting($0) }
        VStack(spacing: Spacing.xs) {
            CardWell {
                switch writing.formula {
                case .looking:
                    ProgressView().accessibilityLabel("Reading")
                case .nothing:
                    CardNothing(what: "Couldn't read a formula here", next: "Select one formula and nothing else.")
                case .found:
                    VStack(spacing: 0) {
                        Group {
                            if let setting {
                                FormulaView(setting: setting).accessibilityLabel("Formula").accessibilityValue(writing.latex)
                            } else if case .failure(let fault) = set {
                                CardNothing(what: "This LaTeX can't be set", next: fault.reason.prefix(1).uppercased() + fault.reason.dropFirst() + ".")
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 72)
                        Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Spacing.m)
                        TextField("LaTeX", text: $writing.latex, axis: .vertical)
                            .lineLimit(1...4)
                            // macaron: one-off LaTeX is code, whose brackets are told apart in one width
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(theme.text.color)
                            .tint(theme.accent.color)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .keyboardType(.asciiCapable)
                            .padding(.horizontal, Spacing.m)
                            .frame(minHeight: 44)
                    }
                }
            }
            if writing.formula != .nothing {
                CardActions(
                    copy: "Copy LaTeX", canUse: writing.formula == .found && !writing.latex.allSatisfy(\.isWhitespace),
                    canReplace: writing.formula == .found && setting != nil,
                    replace: { Task { await editor.writeFormula() } }, onCopy: editor.copyFormula
                )
            }
        }
        .task { await editor.readFormula(by: read) }
    }
}

/// A formula as large as it reads well, and smaller where it is long.
private struct FormulaView: View {
    let setting: MathSetting
    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .title2) private var em: CGFloat = 24

    var body: some View {
        FormulaShape(setting: setting)
            .fill(theme.text.color)
            .aspectRatio(setting.size, contentMode: .fit)
            .frame(maxWidth: setting.size.width * em, maxHeight: min(setting.size.height * em, 120))
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
    }
}

private struct FormulaShape: Shape {
    let setting: MathSetting

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / setting.size.width, rect.height / setting.size.height)
        return Path(setting.outline).applying(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale, tx: rect.midX - setting.size.width * scale / 2, ty: rect.midY - setting.size.height * scale / 2
        ))
    }
}

/// Three sliders, and the page itself for a preview.
private struct StraightenPanel: View {
    let editor: EditorViewModel
    let writing: EditorViewModel.Handwriting

    var body: some View {
        VStack(spacing: Spacing.xs) {
            switch writing.lines {
            case .looking, .found:
                sliders(writing.straightening).padding(.horizontal, Spacing.xs)
                LibraryActionButton(title: "Done", isEnabled: writing.straightening != nil, fillsWidth: true) { editor.finishHandwriting(keeping: true) }
                    .keyboardShortcut(.defaultAction)
            case .noLines:
                CardWell { CardNothing(what: "No lines of writing here", next: "Select writing that runs across the page.") }
            }
        }
        .task { await editor.straightenHandwriting() }
    }

    private func sliders(_ found: Straightening?) -> some View {
        VStack(spacing: 0) {
            CardSlider(name: "Straighten", value: binding(\.straight), range: 0...1, reading: Self.percent(writing.settings.straight), onSlide: editor.slideHandwriting)
            CardSlider(name: "Same size", value: binding(\.even), range: 0...1, reading: Self.percent(writing.settings.even), onSlide: editor.slideHandwriting)
            if let found, found.spacings.lowerBound < found.spacings.upperBound {
                CardSlider(
                    name: "Line spacing", value: binding(\.spacing), range: found.spacings, step: found.spacingStep,
                    reading: Self.percent(writing.settings.spacing), onSlide: editor.slideHandwriting
                )
            }
        }
        .disabled(found == nil)
    }

    private func binding(_ part: WritableKeyPath<StraightenSettings, Double>) -> Binding<Double> {
        Binding { writing.settings[keyPath: part] } set: { value in
            var settings = writing.settings
            settings[keyPath: part] = value
            editor.straighten(settings)
        }
    }

    private static func percent(_ value: Double) -> String { value.formatted(.percent.precision(.fractionLength(0))) }
}

extension EditorViewModel.Handwriting {
    var straightening: Straightening? { if case .found(let found) = lines { found } else { nil } }
}

/// A name and its slider on one line, or one over the other in large text.
private struct CardSlider: View {
    let name: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    var step: Double?
    let reading: String
    /// A finger came down on it, or let go.
    let onSlide: (Bool) -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth: CGFloat = 104

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: Spacing.m))
        layout {
            Text(name)
                .font(Macaron.body(.subheadline))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .frame(width: typeSize.isAccessibilitySize ? nil : nameWidth, alignment: .leading)
                .accessibilityHidden(true)
            slider
                .tint(theme.accent.color)
                .accessibilityValue(reading)
                .frame(minHeight: 44)
        }
    }

    @ViewBuilder private var slider: some View {
        if let step {
            Slider(value: value, in: range, step: step) { Text(name) } onEditingChanged: { onSlide($0) }
        } else {
            Slider(value: value, in: range) { Text(name) } onEditingChanged: { onSlide($0) }
        }
    }
}

/// Puts the card on the canvas, clear of the chrome and the keyboard.
struct WritingCardLayer: View {
    let editor: EditorViewModel
    /// What the chrome covers of the canvas.
    let clear: UIEdgeInsets
    let size: CGSize
    /// Something else came up over the page, or the notebook is on its way
    /// out: the card goes, and what it did stays.
    let isCovered: Bool
    let read: WritingCard.Read
    let formula: WritingCard.Formula?
    /// The card is coming up.
    let onOpen: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cardSize = CGSize.zero
    @State private var keyboard: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if let writing = editor.handwriting {
                let area = CGRect(origin: .zero, size: size).inset(by: UIEdgeInsets(
                    top: clear.top, left: clear.left, bottom: max(clear.bottom, keyboard), right: clear.right
                ))
                let place = WritingCard.place(cardSize, bar: writing.bar, around: writing.around, clear: area)
                WritingCard(editor: editor, writing: writing, read: read, formula: formula)
                    .frame(width: min(WritingCard.width, max(0, area.width - 2 * Spacing.s)))
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { cardSize = $0 }
                    .opacity(cardSize == .zero ? 0 : 1)
                    .offset(x: place.x, y: place.y)
                    .onChange(of: writing.timesLeft) {
                        if let left = writing.left, WritingCard.makesWay(CGRect(origin: place, size: cardSize), bar: left.bar, around: left.around, clear: area) { editor.uncoverHandwriting() }
                    }
                    .transition(.appear(reduced: reduceMotion))
                    .id(writing.id)
            }
        }
        .background { KeyboardReader { height, _ in keyboard = height } }
        .onChange(of: editor.handwriting?.id) { _, writing in
            if writing != nil { onOpen() }
        }
        .onChange(of: isCovered) { _, isCovered in
            if isCovered { editor.finishHandwriting(keeping: true) }
        }
        .onChange(of: editor.currentPageID) { editor.finishHandwriting(keeping: true) }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: editor.handwriting?.id)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: keyboard)
        // With the page, which moves on this spring.
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: editor.handwriting?.around)
    }
}
