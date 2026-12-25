import Foundation
import TNCore

/// What a drawn paper is ruled with: the kind a page's record names. How
/// far apart, set out how and on what color is `PageTemplate`'s.
package enum DrawnPaper: String, Codable, Sendable, Hashable, CaseIterable {
    case blank, lined, grid, dotted

    /// How far apart the marks are, in points, on a page whose record does
    /// not say: every page written before a record could. Nil for `blank`,
    /// which has none.
    package var standardSpacing: Double? {
        switch self {
        case .blank: nil
        case .lined: 24
        case .grid, .dotted: 18
        }
    }

    /// Half across a dot, and how thick a rule is, in points: on a page, and
    /// on a board at 100%.
    package static let dotRadius: Double = 0.5
    package static let ruleWidth: Double = 0.5

    /// How a page whose record does not say is set out.
    package var standardLayout: PaperLayout {
        switch self {
        case .lined: .ruled
        case .blank, .grid, .dotted: .full
        }
    }

    /// The color of every rule, grid line, and dot nobody chose one for, in
    /// every theme: a page renders and exports the same wherever it is
    /// opened, so the app's paper preview reads it here instead of from the
    /// theme.
    package static let markColor = RGBA8(red: 0x94, green: 0xA6, blue: 0xBF, alpha: 0xFF)

    /// A dot's, fainter than a rule's: it stands among the words and not
    /// under them. Writing between dots darker than this, or larger than
    /// `dotRadius`, looked like thinner ink.
    package static let dotColor = RGBA8(red: 0xD0, green: 0xD2, blue: 0xD3, alpha: 0xFF)

    /// The color of this pattern's marks where nobody chose one.
    package var automaticColor: RGBA8 { self == .dotted ? Self.dotColor : Self.markColor }

    /// The rules a layout with one down the page adds, kept apart from the
    /// lines.
    package static let marginColor = RGBA8(red: 0xE0, green: 0x8A, blue: 0x8A, alpha: 0xFF)
}

/// The color of a drawn paper's ground. White is the light page's white and
/// the dark page's night paper, a tint is a tint of whichever the page is,
/// and `dark` is the night paper on every page. Any other is itself on every
/// page (`PageAppearance.fill(_:)`).
package enum PaperColor: Sendable, Hashable {
    case white, yellow, green, blue, dark
    /// Always opaque.
    case custom(RGBA8)

    /// The ones with a name, which a record writes; the rest are written as
    /// their hex.
    package static let presets: [PaperColor] = [.white, .yellow, .green, .blue, .dark]

    package var name: String {
        switch self {
        case .white: "white"
        case .yellow: "yellow"
        case .green: "green"
        case .blue: "blue"
        case .dark: "dark"
        case .custom(let color): color.hex
        }
    }

    package init?(name: String) {
        if let preset = Self.presets.first(where: { $0.name == name }) {
            self = preset
        } else if let color = PageTemplate.opaque(name) {
            self = .custom(color)
        } else {
            return nil
        }
    }
}

/// What is printed on a drawn paper over its pattern: a picture, or a page
/// of a PDF. It is drawn over the paper's own color, whatever that is, unless
/// it is to keep its own colors, as a photo may (`Docs/Contract.md`, *Artwork
/// is print, and never stuck to a color*).
package struct TemplateArtwork: Sendable, Hashable {
    package let asset: AssetRef
    /// Which page of a PDF; nil for a picture alone.
    package let sourcePageIndex: Int?
    package var keepsColors: Bool

    package init(asset: AssetRef, sourcePageIndex: Int? = nil, keepsColors: Bool = false) {
        if let fault = Self.fault(asset, sourcePageIndex) { TNPrecondition.fail(fault) }
        self.asset = asset
        self.sourcePageIndex = sourcePageIndex
        self.keepsColors = keepsColors
    }

    private static func fault(_ asset: AssetRef, _ page: Int?) -> String? {
        switch (asset.format, page) {
        case (.pdf, let page?) where page >= 0: nil
        case (.heic, nil): nil
        default: "artwork \(asset.fileName) at page \(String(describing: page))"
        }
    }
}

extension TemplateArtwork: Codable {
    private enum CodingKeys: String, CodingKey { case asset, sourcePageIndex, colors }
    private static let kept = "kept"

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let asset = try container.decode(AssetRef.self, forKey: .asset)
        let page = asset.format == .pdf
            ? try container.decode(Int.self, forKey: .sourcePageIndex) : try container.decodeIfPresent(Int.self, forKey: .sourcePageIndex)
        if let fault = Self.fault(asset, page) {
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: fault))
        }
        let colors = try container.decodeIfPresent(String.self, forKey: .colors)
        guard colors == nil || colors == Self.kept else {
            throw DecodingError.dataCorruptedError(
                forKey: .colors, in: container, debugDescription: "artwork colors \(colors ?? "") are not ones this build writes"
            )
        }
        self.init(asset: asset, sourcePageIndex: page, keepsColors: colors != nil)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(asset, forKey: .asset)
        try container.encodeIfPresent(sourcePageIndex, forKey: .sourcePageIndex)
        if keepsColors { try container.encode(Self.kept, forKey: .colors) }
    }
}

/// A drawn paper: what it is ruled with, how far apart, how it is set out,
/// its colors, and what is printed on it. There is one value for one
/// template, so one can be compared with the one a page has.
package struct PageTemplate: Sendable, Hashable {
    package let pattern: DrawnPaper
    /// Points between lines, squares or dots; nil for `blank` alone.
    package let spacing: Double?
    package let layout: PaperLayout
    package let color: PaperColor
    /// How thick every rule is, in points.
    package let weight: Double
    /// The pattern's color and the layout's rules', as kept, which a dark
    /// page draws as their twins. Nil is automatic: what reads on the paper.
    package let lineColor: RGBA8?
    package let marginColor: RGBA8?
    package let artwork: TemplateArtwork?
    /// The date it is of, for a page of a planner: it is ruled by that and by
    /// nothing else, so it is blank paper laid out as blank paper is.
    package let planner: Planner?

    /// The closest and the farthest apart marks may be, and the thinnest and
    /// the thickest a rule. Whole points, and quarters of one, are what the
    /// sliders offer.
    package static let spacings: ClosedRange<Double> = 5...72
    package static let weights: ClosedRange<Double> = 0.25...3
    package static let standardWeight: Double = 0.5

    /// The lines typed text sits on: where the first is and how far apart
    /// they are, for a page ruled down its whole height, as `PaperRenderer`
    /// draws them. Boxes and staves are not lines to write along.
    package var rules: (first: Double, spacing: Double)? { pattern == .lined || pattern == .grid ? rows : nil }

    /// The same, and rows of dots, which a hand writes along as it does a
    /// line.
    package var rows: (first: Double, spacing: Double)? {
        guard let spacing, pattern != .blank,
              layout.staff == nil, layout.rows == 1, !layout.frames else { return nil }
        let top = layout.margins.top
        return (top > 0 ? top : top + spacing, spacing)
    }

    /// With no spacing or layout said, the pattern's own.
    package init(
        _ pattern: DrawnPaper, spacing: Double? = nil, layout: PaperLayout? = nil, color: PaperColor = .white,
        weight: Double = standardWeight, lineColor: RGBA8? = nil, marginColor: RGBA8? = nil, artwork: TemplateArtwork? = nil, planner: Planner? = nil
    ) {
        if let fault = Self.fault(pattern, spacing, layout, color, weight, lineColor, marginColor, planner) { TNPrecondition.fail(fault) }
        self.pattern = pattern
        self.spacing = spacing ?? pattern.standardSpacing
        self.layout = layout ?? pattern.standardLayout
        self.color = color
        self.weight = weight
        self.lineColor = lineColor
        self.marginColor = marginColor
        self.artwork = artwork
        self.planner = planner
    }

    package static let blank = PageTemplate(.blank)
    package static let lined = PageTemplate(.lined)
    package static let grid = PageTemplate(.grid)
    package static let dotted = PageTemplate(.dotted)

    // MARK: The same paper with one thing changed

    /// Ruled with another pattern, at that pattern's own spacing. What only
    /// the old pattern had goes with it: a layout nobody changed, a color for
    /// lines there are none of, checkboxes and staves off lined paper, and a
    /// planner's date.
    package func with(pattern next: DrawnPaper) -> PageTemplate {
        guard next != pattern else { return self }
        var layout = layout == pattern.standardLayout ? next.standardLayout : layout
        if next != .lined {
            layout.checkboxes = false
            layout.staff = nil
        }
        let keepsSpacing = spacing != pattern.standardSpacing && next != .blank
        return PageTemplate(
            next, spacing: keepsSpacing ? spacing : nil, layout: layout, color: color, weight: weight,
            lineColor: next == .blank ? nil : lineColor, marginColor: marginColor, artwork: artwork
        )
    }

    /// The same paper with its marks `spacing` points apart, for a paper
    /// that has any.
    package func with(spacing: Double) -> PageTemplate { changed(spacing: spacing) }
    package func with(layout: PaperLayout) -> PageTemplate { changed(layout: layout) }
    package func with(color: PaperColor) -> PageTemplate { changed(color: color) }
    package func with(weight: Double) -> PageTemplate { changed(weight: weight) }
    package func with(lineColor: RGBA8?) -> PageTemplate { changed(lineColor: .some(lineColor)) }
    package func with(marginColor: RGBA8?) -> PageTemplate { changed(marginColor: .some(marginColor)) }
    package func with(artwork: TemplateArtwork?) -> PageTemplate { changed(artwork: .some(artwork)) }
    package func with(planner: Planner) -> PageTemplate { changed(planner: planner) }

    /// With the date a page made on `day` has.
    package func dated(_ day: PlannerDay = PlannerDay(.now)) -> PageTemplate {
        planner.map { with(planner: Planner($0.span, of: day)) } ?? self
    }

    /// The same for every date: what tells one planner paper from another, and
    /// what a template is known by, since next week's is no other template.
    package var undated: PageTemplate {
        planner.map { with(planner: Planner($0.span, of: PlannerDay(number: 365), firstWeekday: 1)) } ?? self
    }

    private func changed(
        spacing: Double? = nil, layout: PaperLayout? = nil, color: PaperColor? = nil, weight: Double? = nil,
        lineColor: RGBA8?? = nil, marginColor: RGBA8?? = nil, artwork: TemplateArtwork?? = nil, planner: Planner? = nil
    ) -> PageTemplate {
        PageTemplate(
            pattern, spacing: spacing ?? self.spacing, layout: layout ?? self.layout, color: color ?? self.color, weight: weight ?? self.weight,
            lineColor: lineColor ?? self.lineColor, marginColor: marginColor ?? self.marginColor, artwork: artwork ?? self.artwork,
            // Set out another way, it is no planner's.
            planner: (layout ?? self.layout) == pattern.standardLayout ? planner ?? self.planner : nil
        )
    }

    /// Why these are no template, or nil when they are one.
    private static func fault(
        _ pattern: DrawnPaper, _ spacing: Double?, _ layout: PaperLayout?, _ color: PaperColor, _ weight: Double, _ lineColor: RGBA8?, _ marginColor: RGBA8?, _ planner: Planner?
    ) -> String? {
        if planner != nil, pattern != .blank || (layout ?? pattern.standardLayout) != pattern.standardLayout { return "a planner's page is ruled by its date" }
        if let spacing {
            if pattern == .blank { return "blank paper has no spacing" }
            if !spacings.contains(spacing) { return "spacing is outside its bounds: \(spacing)" }
        }
        if !weights.contains(weight) { return "a rule's weight is outside its bounds: \(weight)" }
        if pattern == .blank, lineColor != nil { return "blank paper has no lines to color" }
        if let layout {
            if let fault = layout.fault { return fault }
            if pattern != .lined, layout.checkboxes || layout.staff != nil { return "\(pattern.rawValue) paper has no lines to group or check" }
        }
        var colors = [lineColor, marginColor].compactMap(\.self)
        if case .custom(let color) = color { colors.append(color) }
        if let clear = colors.first(where: { $0.alpha != 0xFF }) { return "a paper's colors are opaque: \(clear.hex)" }
        return nil
    }

    /// An opaque color spelled the one way it is written, or nil.
    fileprivate static func opaque(_ hex: String) -> RGBA8? {
        guard let color = RGBA8(hex: hex), color.alpha == 0xFF, color.hex == hex else { return nil }
        return color
    }
}

/// The record's own shape: the kind, and a key for each thing the default
/// does not say: `{ "kind": "lined", "spacing": 20, "layout": "cornell",
/// "color": "yellow" }`. A key that spells out a default is not written, so
/// a strict read refuses it; a name or a number no template has is refused.
extension PageTemplate: Codable {
    private enum CodingKeys: String, CodingKey { case kind, spacing, layout, color, weight, lineColor, marginColor, artwork, planner }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .kind)
        guard let pattern = DrawnPaper(rawValue: name) else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container, debugDescription: "paper kind \(name) is not one this build writes"
            )
        }
        func named<Value>(_ key: CodingKeys, _ read: (String) -> Value?) throws -> Value? {
            guard let name = try container.decodeIfPresent(String.self, forKey: key) else { return nil }
            guard let known = read(name) else {
                throw DecodingError.dataCorruptedError(
                    forKey: key, in: container, debugDescription: "paper \(key.rawValue) \(name) is not one this build writes"
                )
            }
            return known
        }
        let spacing = try container.decodeIfPresent(Double.self, forKey: .spacing)
        let layout = try container.decodeIfPresent(PaperLayout.self, forKey: .layout)
        let color = try named(.color, PaperColor.init(name:)) ?? .white
        let weight = try container.decodeIfPresent(Double.self, forKey: .weight) ?? Self.standardWeight
        let lineColor = try named(.lineColor, Self.opaque), marginColor = try named(.marginColor, Self.opaque)
        let planner = try container.decodeIfPresent(Planner.self, forKey: .planner)
        if let fault = Self.fault(pattern, spacing, layout, color, weight, lineColor, marginColor, planner) {
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath, debugDescription: fault))
        }
        self.init(
            pattern, spacing: spacing, layout: layout, color: color, weight: weight, lineColor: lineColor, marginColor: marginColor,
            artwork: try container.decodeIfPresent(TemplateArtwork.self, forKey: .artwork), planner: planner
        )
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(pattern.rawValue, forKey: .kind)
        if spacing != pattern.standardSpacing { try container.encodeIfPresent(spacing, forKey: .spacing) }
        if layout != pattern.standardLayout { try container.encode(layout, forKey: .layout) }
        if color != .white { try container.encode(color.name, forKey: .color) }
        if weight != Self.standardWeight { try container.encode(weight, forKey: .weight) }
        try container.encodeIfPresent(lineColor?.hex, forKey: .lineColor)
        try container.encodeIfPresent(marginColor?.hex, forKey: .marginColor)
        try container.encodeIfPresent(artwork, forKey: .artwork)
        try container.encodeIfPresent(planner, forKey: .planner)
    }
}

/// What lies under everything on a page, for whoever paints the page before
/// its paper has been drawn and must know which way the page is drawn.
package enum PageGround: Sendable, Hashable {
    /// A photo or a PDF page.
    case picture
    case color(PaperColor)
}

/// A page's paper: drawn procedurally, or an asset that fills the page.
package enum Paper: Sendable, Hashable {
    case drawn(PageTemplate)
    case image(AssetRef)
    case pdf(AssetRef, sourcePageIndex: Int)

    /// The asset it names: the picture it is, or a drawn paper's artwork.
    package var asset: AssetRef? {
        switch self {
        case .drawn(let template): template.artwork?.asset
        case .image(let asset), .pdf(let asset, _): asset
        }
    }

    package var drawn: PageTemplate? {
        if case .drawn(let drawn) = self { return drawn }
        return nil
    }

    /// Whether it is a picture and not drawn, with artwork or without.
    package var isAsset: Bool { drawn == nil }

    package var ground: PageGround {
        if case .drawn(let template) = self { return .color(template.color) }
        return .picture
    }

    /// The paper a page is drawn on when it must be a light one: white for
    /// one that makes a page dark, and otherwise itself. A flattened page is a picture whose ink
    /// is then drawn by day, and the colours in a question's picture are the
    /// ones the notebook keeps.
    package var byDay: Paper {
        if case .drawn(let template) = self, PageAppearance.light.page(ground).isDark { return .drawn(template.with(color: .white)) }
        return self
    }
}

/// The on-disk shape, keyed by kind so the kind is read before any payload
/// key: a `PageTemplate`'s own, `{ "kind": "lined" }`, `{ "kind": "image", "asset": "UUID.heic" }`,
/// `{ "kind": "pdf", "asset": "UUID.pdf", "sourcePageIndex": 3 }`. A kind
/// this build does not write is not a paper; the index naming it is refused.
extension Paper: Codable {
    private enum CodingKeys: String, CodingKey { case kind, asset, sourcePageIndex }

    /// The two kind names that are not a `DrawnPaper` case.
    package static let imageKind = "image"
    package static let pdfKind = "pdf"

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .kind)
        switch name {
        case Self.imageKind:
            self = .image(try Self.asset(.heic, from: container))
        case Self.pdfKind:
            let index = try container.decode(Int.self, forKey: .sourcePageIndex)
            guard index >= 0 else {
                throw DecodingError.dataCorruptedError(
                    forKey: .sourcePageIndex, in: container, debugDescription: "sourcePageIndex is negative: \(index)"
                )
            }
            self = .pdf(try Self.asset(.pdf, from: container), sourcePageIndex: index)
        default:
            self = .drawn(try PageTemplate(from: decoder))
        }
    }

    /// The asset's format is stated only by its file name, so a kind that
    /// disagrees with it names two different pictures and is refused.
    private static func asset(
        _ format: AssetFormat, from container: KeyedDecodingContainer<CodingKeys>
    ) throws -> AssetRef {
        let asset = try container.decode(AssetRef.self, forKey: .asset)
        guard asset.format == format else {
            throw DecodingError.dataCorruptedError(
                forKey: .asset, in: container,
                debugDescription: "paper of kind \(format.rawValue) names \(asset.fileName)"
            )
        }
        return asset
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .drawn(let template):
            try template.encode(to: encoder)
        case .image(let asset):
            try container.encode(Self.imageKind, forKey: .kind)
            try container.encode(asset, forKey: .asset)
        case .pdf(let asset, let index):
            try container.encode(Self.pdfKind, forKey: .kind)
            try container.encode(asset, forKey: .asset)
            try container.encode(index, forKey: .sourcePageIndex)
        }
    }
}
