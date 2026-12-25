import SwiftUI
import TNAssistant
import TNModel

// MARK: - Checked work

/// The person's work line by line, each with its tick or its cross, and
/// under a line what there is to say about it.
struct CheckCard: View {
    let check: AskCard.Check

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(check.lines.indices, id: \.self) { index in
                let line = check.lines[index]
                if index > 0 { CardLine() }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        Text(line.work)
                            .font(Self.work)
                            .foregroundStyle((theme.cardInks.first ?? theme.text).color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        CardMark(isRight: line.isRight)
                    }
                    if !line.note.isEmpty {
                        Text(line.note)
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.text.color)
                            .padding(.trailing, Spacing.l)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.m)
                .accessibilityElement(children: .combine)
            }
        }
    }

    // macaron: one-off the person's own line is set as mathematics is, in an italic serif, so it reads apart from what is said about it.
    private static let work = Font.system(.body, design: .serif).italic()
}

// MARK: - Plan

/// What to do, day by day, each with a circle to tick.
struct PlanCard: View {
    let plan: AskCard.Plan
    let use: AskCardUse

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ForEach(plan.items.indices, id: \.self) { index in
                if index > 0 { CardLine() }
                row(index)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let item = plan.items[index]
        let isDone = use.done.contains(index)
        // A day is said once, by the first thing on it.
        let isFirstOfDay = index == 0 || plan.items[index - 1].day != item.day
        return HStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                Text(isFirstOfDay ? item.day : "")
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 48, alignment: .leading)
                    .accessibilityLabel(item.day)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(item.title)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle((isDone ? theme.muted : theme.text).color)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Spacing.m) { about(item) }
                        VStack(alignment: .leading, spacing: Spacing.xxs) { about(item) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Spacing.s)
            tick(isDone, index)
        }
        .padding(.leading, Spacing.m)
        .frame(minHeight: 56)
    }

    @ViewBuilder private func about(_ item: AskCard.Plan.Item) -> some View {
        if !item.detail.isEmpty {
            Text(item.detail)
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
        }
        CardSourceChip(number: item.source, isInline: true)
    }

    private func tick(_ isDone: Bool, _ index: Int) -> some View {
        Button {
            withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) {
                if use.done.remove(index) == nil { use.done.insert(index) }
            }
        } label: {
            ZStack {
                Circle().strokeBorder(theme.edge, lineWidth: Macaron.dashLine)
                if isDone {
                    Circle().fill(theme.ink.color)
                        .overlay {
                            IconView(.check)
                                .font(Macaron.title(.caption2))
                                .foregroundStyle(theme.label(on: theme.ink).color)
                        }
                        .transition(.appear(reduced: reduceMotion))
                }
            }
            .frame(width: Macaron.swatch, height: Macaron.swatch)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
        }
        .buttonStyle(PressGive())
        .accessibilityLabel(plan.items[index].title)
        .accessibilityValue(isDone ? "Done" : "Not done")
    }
}

// MARK: - Table

/// Rows and columns, the first column naming the rows. The columns share
/// the card's width by what is in them, wrapping where they must; a table
/// whose longest words still do not fit scrolls sideways.
struct TableCard: View {
    let table: AskCard.Table

    @Environment(\.macaron) private var theme
    @Environment(\.fontResolutionContext) private var fonts
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.isCardPrint) private var isPrint

    /// The width the columns have, measured, or a print's own.
    @State private var room: CGFloat = 0

    private static let gap = Spacing.m
    private static let inset = Spacing.m

    var body: some View {
        let needs = needs
        let width = isPrint ? CardPrint.width : room
        let widths = TableColumns.widths(needs, sharing: width - 2 * Self.inset - Self.gap * CGFloat(needs.count - 1))
        let whole = widths.reduce(0, +) + 2 * Self.inset + Self.gap * CGFloat(needs.count - 1)
        Group {
            if isPrint || whole <= width + 1 {
                rows(widths, whole: max(whole, width))
            } else {
                ScrollView(.horizontal) { rows(widths, whole: whole) }
                    .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
    }

    private func rows(_ widths: [CGFloat], whole: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if table.columns.contains(where: { !$0.isEmpty }) {
                row(table.columns, widths: widths, isHeading: true)
            }
            ForEach(table.rows.indices, id: \.self) { index in
                CardLine()
                row(table.rows[index], widths: widths, isHeading: false)
            }
        }
        .frame(width: max(0, whole))
    }

    private func row(_ cells: [String], widths: [CGFloat], isHeading: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Self.gap) {
            ForEach(cells.indices, id: \.self) { column in
                Text(cells[column])
                    .font(font(column, isHeading: isHeading))
                    .foregroundStyle((isHeading ? theme.muted : theme.text).color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: widths[column], alignment: .leading)
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, isHeading ? Spacing.s : Spacing.m)
        .accessibilityElement(children: .combine)
    }

    private func font(_ column: Int, isHeading: Bool) -> Font {
        if isHeading { return Macaron.body(.caption) }
        return column == 0 ? Macaron.title(.footnote) : Macaron.body(.footnote)
    }

    /// What each column takes: on one line, and at the least, which is its
    /// longest word.
    private var needs: [TableColumns.Need] {
        table.columns.indices.map { column in
            var need = TableColumns.Need(whole: 0, least: 0)
            for (words, isHeading) in [(table.columns[column], true)] + table.rows.map({ ($0[column], false) }) {
                let font = font(column, isHeading: isHeading).resolve(in: fonts).ctFont as UIFont
                func width(_ words: String) -> CGFloat {
                    // A point over, so rounding never wraps the longest.
                    words.isEmpty ? 0 : (words as NSString).size(withAttributes: [.font: font]).width.rounded(.up) + 1
                }
                need.whole = max(need.whole, width(words))
                need.least = max(need.least, words.split(separator: " ").map { width(String($0)) }.max() ?? 0)
            }
            return need
        }
    }
}

/// How a table's columns share a width.
enum TableColumns {
    struct Need: Equatable {
        /// Wide enough for the column on one line each.
        var whole: CGFloat
        /// Wide enough for its longest word.
        var least: CGFloat
    }

    /// The widest a column that wraps is made when the table scrolls.
    static let widest: CGFloat = 180

    /// Every column whole, and what is over shared out, when they fit;
    /// otherwise each at its longest word, and the rest of the room shared
    /// among those that want it, one that wants less than its share taking
    /// only that, so as few as can be wrap; and where the longest words do
    /// not fit, wider than `room`.
    static func widths(_ needs: [Need], sharing room: CGFloat) -> [CGFloat] {
        let whole = needs.reduce(0) { $0 + $1.whole }, least = needs.reduce(0) { $0 + $1.least }
        if whole <= room {
            let over = (room - whole) / CGFloat(needs.count)
            return needs.map { $0.whole + over }
        }
        guard least <= room else { return needs.map { min(max($0.least, widest), $0.whole) } }
        var widths = needs.map(\.least), left = room - least
        let wanting = needs.indices.sorted { needs[$0].whole - needs[$0].least < needs[$1].whole - needs[$1].least }
        for (index, column) in wanting.enumerated() {
            let more = min(needs[column].whole - needs[column].least, left / CGFloat(wanting.count - index))
            widths[column] += more
            left -= more
        }
        return widths
    }
}
