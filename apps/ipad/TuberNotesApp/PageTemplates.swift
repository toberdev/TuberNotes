import SwiftUI
import TNModel
import TNRender

/// The templates as the app offers them: what each is called, the ones the
/// picker lists, and the picture of a page of one.
///
/// A page keeps its paper as a `PageTemplate`. A style is which of these
/// names that paper goes by, so a page ruled 20 points apart is Ruled narrow
/// though no thumbnail is ruled quite like it. Each is a value a person
/// could have made in the template editor; one they did make may go by none
/// of these names.
enum TemplateStyle: Hashable, CaseIterable {
    case blank, dotted, squared, ruledNarrow, ruledWide
    case cornell, legal, twoColumns, threeColumns
    case toDo, daily, weekly, monthly
    case music, tablature
    case calendarDay, calendarWeek, calendarMonth

    static let essentials: [TemplateStyle] = [.blank, .dotted, .squared, .ruledNarrow, .ruledWide]
    static let writing: [TemplateStyle] = [.cornell, .legal, .twoColumns, .threeColumns]
    static let planning: [TemplateStyle] = [.toDo, .daily, .weekly, .monthly]
    static let musical: [TemplateStyle] = [.music, .tablature]
    /// Those that know their date (`Planner`), and show the iPad's calendars.
    static let dated: [TemplateStyle] = [.calendarDay, .calendarWeek, .calendarMonth]

    /// Lines this far apart, in points, are narrow ruling.
    private static let narrow: Double = 18
    /// Ruled this far apart or farther is wide: half way between the two.
    private static let wide: Double = 21
    /// How far apart a template's dots are.
    private static let dots: Double = 16

    init?(_ template: PageTemplate) {
        // Print on a page is more than any of these names says.
        guard template.artwork == nil else { return nil }
        if let planner = template.planner {
            self = switch planner.span {
            case .day: .calendarDay
            case .week: .calendarWeek
            case .month: .calendarMonth
            }
            return
        }
        if template.pattern == .lined, template.layout == .ruled {
            self = (template.spacing ?? 0) < Self.wide ? .ruledNarrow : .ruledWide
            return
        }
        guard let style = Self.allCases.first(where: { $0.template.pattern == template.pattern && $0.template.layout == template.layout }) else { return nil }
        self = style
    }

    /// The style as it is before anything about it is changed. A legal pad
    /// is yellow.
    var template: PageTemplate {
        switch self {
        case .blank: .blank
        case .dotted: PageTemplate(.dotted, spacing: Self.dots)
        case .squared: .grid
        case .ruledNarrow: PageTemplate(.lined, spacing: Self.narrow)
        case .ruledWide: .lined
        case .cornell: PageTemplate(.lined, layout: .cornell)
        case .legal: PageTemplate(.lined, layout: .legal, color: .yellow)
        case .twoColumns: PageTemplate(.lined, layout: .twoColumns)
        case .threeColumns: PageTemplate(.lined, layout: .threeColumns)
        case .toDo: Self.lines(28, PaperLayout(margins: Self.inset(top: 84), header: true, checkboxes: true))
        case .daily: Self.lines(26, PaperLayout(margins: Self.inset(top: 90), header: true, side: .init(at: 0.2), footer: 0.24))
        case .weekly: PageTemplate(.lined, layout: PaperLayout(margins: Self.inset(top: 84), columns: 2, rows: 4, gap: 12, frames: true))
        case .monthly: PageTemplate(.blank, layout: PaperLayout(margins: Self.inset(top: 108), columns: 7, rows: 6, frames: true))
        case .music: Self.lines(7, PaperLayout(margins: Self.inset(top: 84), staff: .init(lines: 5, gap: 45)))
        case .tablature: Self.lines(9, PaperLayout(margins: Self.inset(top: 84), staff: .init(lines: 6, gap: 45)))
        case .calendarDay: .blank.with(planner: Planner(.day, of: PlannerDay(.now)))
        case .calendarWeek: .blank.with(planner: Planner(.week, of: PlannerDay(.now)))
        case .calendarMonth: .blank.with(planner: Planner(.month, of: PlannerDay(.now)))
        }
    }

    /// Lines this many points of the page apart.
    private static func lines(_ apart: Double, _ layout: PaperLayout) -> PageTemplate {
        PageTemplate(.lined, spacing: apart, layout: layout)
    }

    /// Clear of the edges, with room for a title at the top.
    private static func inset(top: Double) -> PaperLayout.Margins {
        PaperLayout.Margins(top: top, bottom: 36, leading: 36, trailing: 36)
    }

    var name: String {
        switch self {
        case .blank: "Blank"
        case .dotted: "Dotted"
        case .squared: "Squared"
        case .ruledNarrow: "Ruled narrow"
        case .ruledWide: "Ruled wide"
        case .cornell: "Cornell"
        case .legal: "Legal"
        case .twoColumns: "Two columns"
        case .threeColumns: "Three columns"
        case .toDo: "To-do list"
        case .daily: "Daily planner"
        case .weekly: "Weekly planner"
        case .monthly: "Monthly planner"
        case .music: "Music staves"
        case .tablature: "Guitar tablature"
        case .calendarDay: "Calendar day"
        case .calendarWeek: "Calendar week"
        case .calendarMonth: "Calendar month"
        }
    }
}

extension PageNames {
    static func color(_ color: PaperColor) -> String {
        switch color {
        case .white: "White"
        case .yellow: "Yellow"
        case .green: "Green"
        case .blue: "Blue"
        case .dark: "Dark"
        case .custom: "Custom color"
        }
    }

    /// What a paper is called when it is nobody's saved template.
    static func template(_ template: PageTemplate) -> String { TemplateStyle(template)?.name ?? "Custom" }

    /// What the spacing is between, or nil for a page with no marks.
    static func spacing(_ pattern: DrawnPaper) -> String? {
        switch pattern {
        case .blank: nil
        case .dotted: "Dot spacing"
        case .grid: "Square size"
        case .lined: "Line spacing"
        }
    }

    /// The template in words, for someone who can't see its picture.
    static func spoken(_ template: PageTemplate, called name: String) -> String {
        let dates = template.planner.map { PlannerWords().title($0) }.flatMap { $0 == name ? nil : $0 }
        return [name, dates, template.color == .white ? nil : color(template.color).lowercased()].compactMap(\.self).joined(separator: ", ")
    }

    /// A distance on the page as a ruler reads it: 24 points are 8.5 mm.
    static func millimeters(_ points: Double) -> String {
        Measurement(value: points / 72 * 25.4, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(1))))
    }
}

/// A page of a template with nothing on it, drawn by what draws the page
/// itself, as large as it is given room for and in the page's shape.
struct TemplatePicture: View {
    let template: PageTemplate
    let geometry: PageGeometry
    /// The notebook's appearance, which the page would be drawn in.
    let appearance: PageAppearance

    @Environment(\.displayScale) private var displayScale
    @Environment(\.templateArt) private var art
    /// The page with its print, once that is read; the last one stays up
    /// while the next is drawn, so a color dragged through does not blink.
    @State private var printed: CGImage?
    @State private var pixels = 0

    /// What the printed picture is of, and what draws it, which a sheet
    /// may have only once it is up.
    private struct Print: Equatable {
        let art: ObjectIdentifier?
        let template: PageTemplate
        let geometry: PageGeometry
        let appearance: PageAppearance
        let pixels: Int
    }

    /// The closest together the standard squares may be drawn, on screen.
    private static let closest: CGFloat = 5

    var body: some View {
        Canvas { [template, geometry, appearance, displayScale] context, size in
            let scale = size.width / geometry.width
            context.withCGContext { context in
                context.scaleBy(x: scale, y: scale)
                PaperRenderer.drawPage(
                    template, geometry: geometry, appearance: appearance,
                    reduced: Self.reduced(scale, displayScale), in: context
                )
            }
        }
        .overlay {
            if template.artwork != nil, let printed {
                Image(decorative: printed, scale: displayScale).resizable()
            }
        }
        .aspectRatio(geometry.width / geometry.height, contentMode: .fit)
        .onGeometryChange(for: Int.self) { [displayScale] in Int(($0.size.width * displayScale).rounded()) } action: { pixels = $0 }
        .task(id: Print(art: art.map(ObjectIdentifier.init), template: template, geometry: geometry, appearance: appearance, pixels: pixels)) {
            guard template.artwork != nil, pixels > 0, let art else { return }
            let scale = CGFloat(pixels) / displayScale / geometry.width
            let image = await art.renderer.picture(
                of: template, geometry: geometry, appearance: appearance, reduced: Self.reduced(scale, displayScale), width: pixels
            )
            if let image, !Task.isCancelled { printed = image }
        }
        .accessibilityHidden(true)
    }

    private static func reduced(_ scale: CGFloat, _ displayScale: CGFloat) -> PaperRenderer.Reduction {
        PaperRenderer.Reduction(
            hairline: 1 / (displayScale * scale),
            markEvery: max(1, Int((closest / (18 * scale)).rounded(.up)))
        )
    }
}

/// A template to tap: a small page of it, and its name under it. The chosen
/// one wears the ring the current page wears in the pages sidebar, and a
/// check.
struct TemplateTile: View {
    let template: PageTemplate
    let geometry: PageGeometry
    let appearance: PageAppearance
    let caption: String
    let width: CGFloat
    /// The shape of the tiles beside it, when a page drawn for another shape
    /// stands among them, so every name is on one line.
    var beside: PageGeometry?
    var isChosen = false
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Between the page's edge and the ring round it.
    private static let markGap: CGFloat = 3
    /// The tallest a page is drawn, of its width: a longer one is drawn
    /// narrower instead.
    private static let tallest: CGFloat = 1.42

    /// How tall a page of this shape stands in a tile.
    static func height(of geometry: PageGeometry, width: CGFloat) -> CGFloat {
        width * min(tallest, geometry.height / geometry.width)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
        Button(action: action) {
            VStack(spacing: Spacing.s) {
                TemplatePicture(template: template, geometry: geometry, appearance: appearance)
                    .clipShape(shape)
                    .macaronSurface(appearance.fill(.color(template.color)), radius: MacaronRadius.tile, elevation: .card)
                    // On top as well, where the page would cover the ring.
                    .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
                    .overlay {
                        RoundedRectangle(cornerRadius: MacaronRadius.around(MacaronRadius.tile, by: Self.markGap), style: .continuous)
                            .strokeBorder(theme.accent.color, lineWidth: 2)
                            .padding(-Self.markGap)
                            .opacity(isChosen ? 1 : 0)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        IconCheck()
                            .font(Macaron.title(.body))
                            .padding(Spacing.xs)
                            .opacity(isChosen ? 1 : 0)
                            .scaleEffect(isChosen || reduceMotion ? 1 : 0.6)
                    }
                    .frame(width: width, height: Self.height(of: beside ?? geometry, width: width))
                Text(caption)
                    .font(Macaron.body(.caption))
                    .foregroundStyle((isChosen ? theme.text : theme.muted).color)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity)
                    // Into the room between two pages, so a name a little
                    // wider than its page stays on one line.
                    .padding(.horizontal, -Spacing.s)
            }
            .frame(width: width)
            .contentShape(.rect)
        }
        .buttonStyle(TemplatePress())
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(PageNames.spoken(template, called: caption))
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { action() }
    }
}

/// A page gives a little under the finger, as a card does.
private struct TemplatePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(MacaronCurve.settle, value: configuration.isPressed)
    }
}
