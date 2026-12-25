import Foundation

/// How a drawn paper is set out: where its marks begin, how many areas they
/// fill, and the rules between those. Every layout is a value of this one
/// type, Cornell's and Legal's too, and `PaperRenderer` draws what the value
/// says without knowing any by name (`Docs/Contract.md`, *A drawn paper is a
/// template*).
///
/// Lengths are points, except where a layout must hold on a page of any
/// size: `side` and `footer` are shares of the page.
package struct PaperLayout: Sendable, Hashable {
    /// How far in from each edge the marks begin and end. At 0 they run off
    /// that edge.
    package struct Margins: Sendable, Hashable {
        package var top, bottom, leading, trailing: Double

        package init(top: Double = 0, bottom: Double = 0, leading: Double = 0, trailing: Double = 0) {
            self.top = top
            self.bottom = bottom
            self.leading = leading
            self.trailing = trailing
        }
    }

    /// A rule down the page.
    package struct Side: Sendable, Hashable {
        /// Where, as a share of the page's width.
        package var at: Double
        package var double: Bool
        /// Whether the marks begin at it, leaving what is before it clear.
        package var clear: Bool

        package init(at: Double, double: Bool = false, clear: Bool = false) {
            self.at = at
            self.double = double
            self.clear = clear
        }
    }

    /// Lines in groups, as music is written on.
    package struct Staff: Sendable, Hashable {
        package var lines: Int
        /// From the last line of a group to the first of the next.
        package var gap: Double

        package init(lines: Int, gap: Double) {
            self.lines = lines
            self.gap = gap
        }
    }

    package var margins: Margins
    package var columns: Int
    package var rows: Int
    /// Between two columns, and between two rows.
    package var gap: Double
    /// Whether each area has a rule round it.
    package var frames: Bool
    /// Whether there is a rule at the top margin.
    package var header: Bool
    package var side: Side?
    /// How much of the page's height is set off at the foot.
    package var footer: Double?
    /// Whether each line starts with a box to check.
    package var checkboxes: Bool
    package var staff: Staff?

    package init(
        margins: Margins = Margins(), columns: Int = 1, rows: Int = 1, gap: Double = 0, frames: Bool = false,
        header: Bool = false, side: Side? = nil, footer: Double? = nil, checkboxes: Bool = false, staff: Staff? = nil
    ) {
        self.margins = margins
        self.columns = columns
        self.rows = rows
        self.gap = gap
        self.frames = frames
        self.header = header
        self.side = side
        self.footer = footer
        self.checkboxes = checkboxes
        self.staff = staff
    }

    // MARK: What each part may be

    package static let marginRange: ClosedRange<Double> = 0...288
    package static let areaRange: ClosedRange<Int> = 1...12
    package static let gapRange: ClosedRange<Double> = 0...72
    package static let sideRange: ClosedRange<Double> = 0.05...0.6
    package static let footerRange: ClosedRange<Double> = 0.05...0.6
    package static let staffLines: ClosedRange<Int> = 2...12
    package static let staffGaps: ClosedRange<Double> = 8...144

    /// Why this is no layout, or nil when it is one.
    package var fault: String? {
        for margin in [margins.top, margins.bottom, margins.leading, margins.trailing] where !Self.marginRange.contains(margin) {
            return "a margin is outside its bounds: \(margin)"
        }
        if !Self.areaRange.contains(columns) || !Self.areaRange.contains(rows) { return "\(columns) by \(rows) areas are outside their bounds" }
        if !Self.gapRange.contains(gap) { return "a gap is outside its bounds: \(gap)" }
        if gap != 0, columns == 1, rows == 1 { return "one area has no gap" }
        if let side, !Self.sideRange.contains(side.at) { return "a side rule is outside its bounds: \(side.at)" }
        if let footer, !Self.footerRange.contains(footer) { return "a footer is outside its bounds: \(footer)" }
        if let staff, !Self.staffLines.contains(staff.lines) || !Self.staffGaps.contains(staff.gap) { return "a staff is outside its bounds" }
        if staff != nil, checkboxes { return "a staff has no checkboxes" }
        return nil
    }

    // MARK: Those with a name

    /// Ruled from edge to edge, below room for a title.
    package static let ruled = PaperLayout(margins: Margins(top: 72))
    /// From edge to edge on every side.
    package static let full = PaperLayout()
    /// A column for cues beside the notes, and room under both for a summary.
    package static let cornell = PaperLayout(margins: Margins(top: 72), header: true, side: Side(at: 0.28, clear: true), footer: 0.18)
    /// A double margin down the leading side.
    package static let legal = PaperLayout(margins: Margins(top: 72), side: Side(at: 0.15, double: true))
    package static let twoColumns = PaperLayout(margins: Margins(top: 72, leading: 36, trailing: 36), columns: 2, gap: 24)
    package static let threeColumns = PaperLayout(margins: Margins(top: 72, leading: 36, trailing: 36), columns: 3, gap: 24)

    /// The layouts a record writes by name: the ones a build had before a
    /// layout could be anything else, so the pages it wrote read as they did
    /// and there is still one way to write each.
    package static let named: [(name: String, layout: PaperLayout)] = [
        ("cornell", .cornell), ("legal", .legal), ("twoColumns", .twoColumns), ("threeColumns", .threeColumns),
    ]
}

/// The record's own shape: a name, or an object of what the layout has. A
/// key is absent when the layout has nothing there.
extension PaperLayout: Codable {
    private enum CodingKeys: String, CodingKey {
        case margins, columns, rows, gap, frames, header, side, footer, checkboxes, staff
    }

    package init(from decoder: Decoder) throws {
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            guard let known = Self.named.first(where: { $0.name == name }) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "paper layout \(name) is not one this build writes"))
            }
            self = known.layout
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            margins: try container.decodeIfPresent(Margins.self, forKey: .margins) ?? Margins(),
            columns: try container.decodeIfPresent(Int.self, forKey: .columns) ?? 1,
            rows: try container.decodeIfPresent(Int.self, forKey: .rows) ?? 1,
            gap: try container.decodeIfPresent(Double.self, forKey: .gap) ?? 0,
            frames: try container.decodeIfPresent(Bool.self, forKey: .frames) ?? false,
            header: try container.decodeIfPresent(Bool.self, forKey: .header) ?? false,
            side: try container.decodeIfPresent(Side.self, forKey: .side),
            footer: try container.decodeIfPresent(Double.self, forKey: .footer),
            checkboxes: try container.decodeIfPresent(Bool.self, forKey: .checkboxes) ?? false,
            staff: try container.decodeIfPresent(Staff.self, forKey: .staff)
        )
        if let fault { throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: fault)) }
    }

    package func encode(to encoder: Encoder) throws {
        if let known = Self.named.first(where: { $0.layout == self }) {
            var container = encoder.singleValueContainer()
            try container.encode(known.name)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        if margins != Margins() { try container.encode(margins, forKey: .margins) }
        if columns != 1 { try container.encode(columns, forKey: .columns) }
        if rows != 1 { try container.encode(rows, forKey: .rows) }
        if gap != 0 { try container.encode(gap, forKey: .gap) }
        if frames { try container.encode(true, forKey: .frames) }
        if header { try container.encode(true, forKey: .header) }
        try container.encodeIfPresent(side, forKey: .side)
        try container.encodeIfPresent(footer, forKey: .footer)
        if checkboxes { try container.encode(true, forKey: .checkboxes) }
        try container.encodeIfPresent(staff, forKey: .staff)
    }
}

extension PaperLayout.Staff: Codable {}

extension PaperLayout.Margins: Codable {
    private enum CodingKeys: String, CodingKey { case top, bottom, leading, trailing }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            top: try container.decodeIfPresent(Double.self, forKey: .top) ?? 0,
            bottom: try container.decodeIfPresent(Double.self, forKey: .bottom) ?? 0,
            leading: try container.decodeIfPresent(Double.self, forKey: .leading) ?? 0,
            trailing: try container.decodeIfPresent(Double.self, forKey: .trailing) ?? 0
        )
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        if top != 0 { try container.encode(top, forKey: .top) }
        if bottom != 0 { try container.encode(bottom, forKey: .bottom) }
        if leading != 0 { try container.encode(leading, forKey: .leading) }
        if trailing != 0 { try container.encode(trailing, forKey: .trailing) }
    }
}

extension PaperLayout.Side: Codable {
    private enum CodingKeys: String, CodingKey { case at, double, clear }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            at: try container.decode(Double.self, forKey: .at),
            double: try container.decodeIfPresent(Bool.self, forKey: .double) ?? false,
            clear: try container.decodeIfPresent(Bool.self, forKey: .clear) ?? false
        )
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(at, forKey: .at)
        if double { try container.encode(true, forKey: .double) }
        if clear { try container.encode(true, forKey: .clear) }
    }
}
