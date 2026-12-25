import SwiftUI
import TNEditor
import TNLibrary
import TNModel

/// Everything about a template that can be changed, beside the page it
/// makes, which stays put and redraws as each thing is. Every template is
/// one value, so every control is here for every template, Cornell's side
/// rule and a planner's boxes alike.
struct TemplateEditor: View {
    @Binding var draft: TemplateDraft
    /// Whether it is being named and kept; otherwise it is a page's own.
    let isKeeping: Bool
    let geometry: PageGeometry
    let appearance: PageAppearance
    /// Another page of the PDF the draft came from.
    var choosePage: (Int) -> Void = { _ in }
    /// Turns a page's own paper into a template to name and keep.
    var keep: (() -> Void)?

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isNarrow = false

    static let preview = CGSize(width: 176, height: 230)
    /// What the preview beside the controls needs; with less it is over them.
    private nonisolated static let wide: CGFloat = 520

    private var paper: PageTemplate { draft.paper }

    var body: some View {
        Group {
            if isNarrow {
                ScrollView {
                    VStack(spacing: Spacing.xl) {
                        side
                        controls
                    }
                    .padding(MacaronRadius.sheetInset)
                }
            } else {
                HStack(alignment: .top, spacing: 0) {
                    side
                        .padding(.leading, MacaronRadius.sheetInset)
                        .padding(.top, MacaronRadius.sheetInset)
                    ScrollView {
                        controls.padding(MacaronRadius.sheetInset)
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, alignment: .top)
        .onGeometryChange(for: Bool.self) { $0.size.width < Self.wide } action: { isNarrow = $0 }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: shape)
    }

    /// What decides which rows there are; a drag that changes a number moves
    /// none of them.
    private var shape: [Bool] {
        let layout = paper.layout
        return [
            paper.pattern == .blank, paper.pattern == .lined, layout.columns * layout.rows > 1, layout.side != nil, layout.footer != nil,
            layout.staff != nil, paper.artwork != nil, isKeeping, hasRules,
        ]
    }

    // MARK: The page

    /// Its name, or the way to give it one, is under the page, in sight
    /// wherever the controls are scrolled to.
    private var side: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            let outline = RoundedRectangle(cornerRadius: MacaronRadius.card, style: .continuous)
            TemplatePicture(template: paper, geometry: geometry, appearance: appearance)
                .clipShape(outline)
                .macaronSurface(appearance.fill(.color(paper.color)), radius: MacaronRadius.card, elevation: .card)
                .overlay { outline.strokeBorder(theme.edge, lineWidth: Macaron.line) }
                .frame(width: Self.preview.width, height: Self.preview.height, alignment: .top)
            if let keep {
                LibraryActionButton(title: "Save as template", isPrimary: false, fillsWidth: true, action: keep)
                    .transition(.opacity)
            }
            if isKeeping {
                section("Name") {
                    LibraryTrayRow(isFirst: true) {
                        TextField("Name", text: $draft.name, prompt: Text(TemplateShelf.unnamed))
                            .font(Macaron.body(.subheadline))
                            .foregroundStyle(theme.text.color)
                            .submitLabel(.done)
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(width: Self.preview.width)
    }

    // MARK: The controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            if paper.artwork != nil { artwork.transition(.appear(reduced: reduceMotion)) }
            section("Paper") {
                LibraryTrayRow(isFirst: true) {
                    name("Color")
                    Spacer(minLength: 0)
                    PaperColors(color: paper.color, appearance: appearance) { draft.paper = paper.with(color: $0) }
                }
                // A planner's page is ruled by its date.
                if paper.planner == nil { LibraryTrayRow {
                    Picker("Pattern", selection: Binding { paper.pattern } set: { draft.paper = paper.with(pattern: $0) }) {
                        ForEach([DrawnPaper.blank, .dotted, .grid, .lined], id: \.self) { Text(Self.name(of: $0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } }
            }
            if paper.pattern != .blank { lines.transition(.appear(reduced: reduceMotion)) }
            if paper.planner == nil {
                margins
                areas
                rules
            }
        }
    }

    private static func name(of pattern: DrawnPaper) -> String {
        switch pattern {
        case .blank: "Blank"
        case .dotted: "Dots"
        case .grid: "Squares"
        case .lined: "Lines"
        }
    }

    /// What is printed under the ink.
    private var artwork: some View {
        section("Artwork") {
            if let source = draft.source {
                stepper("Page", value: source.page + 1, in: 1...source.pageCount, reading: "\(source.page + 1) of \(source.pageCount)", isFirst: true) { choosePage($0 - 1) }
            }
            toggle("Original colors", isFirst: draft.source == nil, isOn: Binding { paper.artwork?.keepsColors ?? false } set: { keeps in
                guard var artwork = paper.artwork else { return }
                artwork.keepsColors = keeps
                draft.paper = paper.with(artwork: artwork)
            })
            LibraryTrayButton(title: "Remove artwork", icon: .remove) {
                draft.paper = paper.with(artwork: nil)
                draft.source = nil
            }
        }
    }

    private enum Ruling: CaseIterable {
        case plain, checkboxes, staves

        var name: String {
            switch self {
            case .plain: "Plain"
            case .checkboxes: "Checkboxes"
            case .staves: "Staves"
            }
        }
    }

    private var ruling: Binding<Ruling> {
        Binding {
            paper.layout.staff != nil ? .staves : paper.layout.checkboxes ? .checkboxes : .plain
        } set: { next in
            set {
                $0.checkboxes = next == .checkboxes
                $0.staff = next == .staves ? $0.staff ?? PaperLayout.Staff(lines: 5, gap: 45) : nil
            }
        }
    }

    private var lines: some View {
        section(Self.name(of: paper.pattern)) {
            slider("Spacing", value: paper.spacing ?? PageTemplate.spacings.lowerBound, in: PageTemplate.spacings, step: 1, isFirst: true, reading: PageNames.millimeters) {
                draft.paper = paper.with(spacing: $0)
            }
            slider("Thickness", value: paper.weight, in: PageTemplate.weights, step: 0.25, reading: { "\($0.formatted()) pt" }) {
                draft.paper = paper.with(weight: $0)
            }
            colorRow("Color", chosen: paper.lineColor, automatic: appearance.lineColor(of: paper.with(lineColor: nil))) {
                draft.paper = paper.with(lineColor: $0)
            }
            if paper.pattern == .lined {
                LibraryTrayRow {
                    Picker("Ruling", selection: ruling) {
                        ForEach(Ruling.allCases, id: \.self) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if let staff = paper.layout.staff {
                    stepper("Lines", value: staff.lines, in: PaperLayout.staffLines) { lines in set { $0.staff?.lines = lines } }
                    slider("Gap", value: staff.gap, in: PaperLayout.staffGaps, step: 1, reading: PageNames.millimeters) { gap in set { $0.staff?.gap = gap } }
                }
            }
        }
    }

    private var margins: some View {
        section("Margins") {
            margin("Top", \.top, isFirst: true)
            margin("Bottom", \.bottom)
            margin("Left", \.leading)
            margin("Right", \.trailing)
        }
    }

    private func margin(_ title: String, _ edge: WritableKeyPath<PaperLayout.Margins, Double>, isFirst: Bool = false) -> some View {
        slider(title, value: paper.layout.margins[keyPath: edge], in: PaperLayout.marginRange, step: 2, isFirst: isFirst, reading: PageNames.millimeters) { inset in
            set { $0.margins[keyPath: edge] = inset }
        }
    }

    private var areas: some View {
        section("Columns and rows") {
            stepper("Columns", value: paper.layout.columns, in: PaperLayout.areaRange, isFirst: true) { count in divide { $0.columns = count } }
            stepper("Rows", value: paper.layout.rows, in: PaperLayout.areaRange) { count in divide { $0.rows = count } }
            if paper.layout.columns * paper.layout.rows > 1 {
                slider("Gap", value: paper.layout.gap, in: PaperLayout.gapRange, step: 2, reading: PageNames.millimeters) { gap in set { $0.gap = gap } }
            }
            toggle("Boxes", isOn: Binding { paper.layout.frames } set: { frames in set { $0.frames = frames } })
        }
    }

    /// Two areas come apart by a gap that can be seen, and one has none.
    private func divide(_ change: (inout PaperLayout) -> Void) {
        let wasOne = paper.layout.columns * paper.layout.rows == 1
        set {
            change(&$0)
            if $0.columns * $0.rows == 1 { $0.gap = 0 } else if wasOne { $0.gap = 24 }
        }
    }

    private enum SideRule: CaseIterable {
        case none, single, double

        var name: String {
            switch self {
            case .none: "None"
            case .single: "Single"
            case .double: "Double"
            }
        }
    }

    private var sideRule: Binding<SideRule> {
        Binding {
            paper.layout.side.map { $0.double ? .double : .single } ?? .none
        } set: { next in
            set {
                guard next != .none else { return $0.side = nil }
                var side = $0.side ?? PaperLayout.Side(at: 0.15)
                side.double = next == .double
                $0.side = side
            }
        }
    }

    private var hasRules: Bool {
        let layout = paper.layout
        return layout.header || layout.side != nil || layout.footer != nil || layout.frames
    }

    private var rules: some View {
        section("Rules") {
            toggle("Header", isFirst: true, isOn: Binding { paper.layout.header } set: { header in set { $0.header = header } })
            toggle("Footer", isOn: Binding { paper.layout.footer != nil } set: { footer in set { $0.footer = footer ? 0.18 : nil } })
            if let footer = paper.layout.footer {
                share("Height", footer, of: geometry.height, in: PaperLayout.footerRange) { share in set { $0.footer = share } }
            }
            LibraryTrayRow {
                name("Side")
                Picker("Side", selection: sideRule) {
                    ForEach(SideRule.allCases, id: \.self) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if let side = paper.layout.side {
                share("Position", side.at, of: geometry.width, in: PaperLayout.sideRange) { at in set { $0.side?.at = at } }
                toggle("Keep left side clear", isOn: Binding { side.clear } set: { clear in set { $0.side?.clear = clear } })
            }
            if hasRules {
                colorRow("Color", chosen: paper.marginColor, automatic: appearance.marginColor(of: paper.with(marginColor: nil))) {
                    draft.paper = paper.with(marginColor: $0)
                }
            }
        }
    }

    private func set(_ change: (inout PaperLayout) -> Void) {
        var layout = paper.layout
        change(&layout)
        draft.paper = paper.with(layout: layout)
    }

    // MARK: Their rows

    private func card(@ViewBuilder rows: () -> some View) -> some View {
        let rows = rows()
        return LibraryTray { LibraryTrayCard { rows } }
    }

    private func section(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            MacaronHeading(text: title)
            card(rows: rows)
        }
    }

    /// Every row's name is in one column, so every slider starts on one line.
    private func name(_ text: String) -> some View { TemplateRowName(text: text) }

    private func slider(
        _ title: String, value: Double, in range: ClosedRange<Double>, step: Double, isFirst: Bool = false,
        reading: (Double) -> String, change: @escaping (Double) -> Void
    ) -> some View {
        let reading = reading(value)
        return LibraryTrayRow(isFirst: isFirst) {
            name(title)
            Slider(value: Binding { min(max(value, range.lowerBound), range.upperBound) } set: { free in
                // Off zero in whole steps, whatever the range begins at.
                let stepped = min(max((free / step).rounded() * step, range.lowerBound), range.upperBound)
                let exact = (stepped * 100).rounded() / 100
                if exact != value { change(exact) }
            }, in: range) { Text(title) }
                .controlSize(.small)
                .tint(theme.accent.color)
                .accessibilityValue(reading)
            TemplateRowReading(text: reading)
        }
    }

    /// A share of the page, read as the length it comes to on this one.
    private func share(_ title: String, _ value: Double, of whole: Double, in range: ClosedRange<Double>, change: @escaping (Double) -> Void) -> some View {
        slider(title, value: value, in: range, step: 0.01, reading: { PageNames.millimeters($0 * whole) }, change: change)
    }

    private func stepper(_ title: String, value: Int, in range: ClosedRange<Int>, reading: String? = nil, isFirst: Bool = false, change: @escaping (Int) -> Void) -> some View {
        LibraryTrayRow(isFirst: isFirst) {
            name(title)
            Spacer(minLength: 0)
            Text(reading ?? "\(value)")
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.muted.color)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .accessibilityHidden(true)
            Stepper(title, value: Binding { value } set: { change($0) }, in: range)
                .labelsHidden()
                .accessibilityValue(reading ?? "\(value)")
        }
    }

    private func toggle(_ title: String, isFirst: Bool = false, isOn: Binding<Bool>) -> some View {
        LibraryTrayRow(isFirst: isFirst) {
            Toggle(isOn: isOn) {
                Text(title)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
            }
            .tint(theme.accent.color)
        }
    }

    /// A rule's color, as the page draws it, or left to follow the paper.
    /// What is chosen on a dark page is kept as its day twin, as ink is.
    private func colorRow(_ title: String, chosen: RGBA8?, automatic: RGBA8, change: @escaping (RGBA8?) -> Void) -> some View {
        let page = appearance.page(.color(paper.color))
        let shown = chosen.map { page.draws($0) }
        return LibraryTrayRow {
            name(title)
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                TemplateSwatch(fill: automatic, name: "Automatic", isHeld: chosen == nil, isAutomatic: true) { change(nil) }
                ForEach(Self.ruleColors, id: \.name) { name, color in
                    TemplateSwatch(fill: page.draws(color), name: name, isHeld: chosen == color) { change(color) }
                }
                ColorWell(name: "Custom color", color: shown ?? automatic, isHeld: chosen.map { chosen in !Self.ruleColors.contains { $0.color == chosen } } ?? false) {
                    change(page.keeps($0))
                }
            }
            .padding(.trailing, -Spacing.s)
        }
    }

    /// The pens a new library starts with, whatever the app's theme is now:
    /// a page's colors are the page's.
    private static let ruleColors = Array(zip(["Black", "Blue", "Red"], Theme.slate.palette)).map { (name: $0, color: $1) }
}

/// The colors a paper comes in, and any other.
struct PaperColors: View {
    let color: PaperColor
    let appearance: PageAppearance
    let choose: (PaperColor) -> Void

    /// On a dark page white paper is the night paper, which is what dark
    /// paper is on any page, so there it is called dark and offered once.
    private var offered: [PaperColor] { PaperColor.presets.filter { $0 != .dark || appearance == .light } }

    private func isHeld(_ candidate: PaperColor) -> Bool {
        candidate == color || (candidate == .white && color == .dark && appearance == .dark)
    }

    private var isCustom: Bool {
        if case .custom = color { return true }
        return false
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(offered, id: \.self) { candidate in
                TemplateSwatch(
                    fill: appearance.fill(.color(candidate)),
                    name: PageNames.color(candidate == .white && appearance == .dark ? .dark : candidate),
                    isHeld: isHeld(candidate)
                ) { choose(candidate) }
            }
            ColorWell(name: "Custom color", color: appearance.fill(.color(color)), isHeld: isCustom) { choose(.custom($0)) }
        }
        .padding(.trailing, -Spacing.s)
    }
}

/// A color to tap, 24 across in a target of its own, with the accent's ring
/// clear round the one held.
struct TemplateSwatch: View {
    let fill: RGBA8
    let name: String
    let isHeld: Bool
    /// The color that follows the paper wears an A.
    var isAutomatic = false
    let action: () -> Void

    @Environment(\.macaron) private var theme

    static let width: CGFloat = 40

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(fill.color)
                .overlay { Circle().strokeBorder(theme.edge, lineWidth: Macaron.line) }
                .overlay {
                    if isAutomatic {
                        Text("A").font(Macaron.title(.caption2)).foregroundStyle(theme.label(on: fill).color)
                    }
                }
                .frame(width: 24, height: 24)
                .modifier(SwatchRing(isHeld: isHeld))
                .frame(width: Self.width, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

private struct SwatchRing: ViewModifier {
    let isHeld: Bool

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            // macaron: one-off, the ring stands clear of the swatch it is around
            .overlay { Circle().strokeBorder(theme.accent.color, lineWidth: 2).padding(-4).opacity(isHeld ? 1 : 0) }
            .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isHeld)
    }
}

/// The system's color well: any color at all, off its own picker.
struct ColorWell: View {
    let name: String
    let color: RGBA8
    let isHeld: Bool
    let choose: (RGBA8) -> Void

    var body: some View {
        ColorPicker(name, selection: Binding { color.color } set: { next in
            let picked = ToolColor(UIColor(next)).rgba
            let opaque = RGBA8(red: picked.red, green: picked.green, blue: picked.blue, alpha: 0xFF)
            if opaque != color { choose(opaque) }
        }, supportsOpacity: false)
            .labelsHidden()
            // As wide across as a swatch in its ring, which the system's own
            // well, drawn for a toolbar, is not.
            .scaleEffect(0.86)
            .frame(width: TemplateSwatch.width, height: 44)
            .accessibilityAddTraits(isHeld ? .isSelected : [])
    }
}

/// A row's name in the column every row of the editor shares.
private struct TemplateRowName: View {
    let text: String

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 72

    var body: some View {
        Text(text)
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
    }
}

/// What a slider stands at, in a column of its own at the trailing edge.
private struct TemplateRowReading: View {
    let text: String

    @Environment(\.macaron) private var theme
    @ScaledMetric(relativeTo: .footnote) private var width: CGFloat = 56

    var body: some View {
        Text(text)
            .font(Macaron.body(.footnote).monospacedDigit())
            .foregroundStyle(theme.muted.color)
            .lineLimit(1)
            .frame(width: width, alignment: .trailing)
            .accessibilityHidden(true)
    }
}
