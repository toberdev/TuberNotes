import SwiftUI
import TNLibrary
import TNModel
import TNRender

/// What a search found on the pages, under the titles: one card of rows in
/// the order they were found, the kinds to narrow it to over it when there
/// is a choice, and how many pages could not be looked at under it.
///
/// One card, not one for each kind: rows are added at the end as pages are
/// read, and a card above another would push it down as it grew.
struct LibraryFound: View {
    let search: LibrarySearch
    let onOpen: (LibrarySearch.Result) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(search.tags) { FoundTagCard(found: $0) }
            if !search.kinds.isEmpty { kinds.transition(.opacity) }
            if !search.shown.isEmpty { rows.transition(.opacity) }
            if let unread = Self.unread(search, workspace.readingAhead) {
                Text(unread)
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .contentTransition(.numericText())
                    .padding(.horizontal, Spacing.xs)
                    .transition(.opacity)
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: search.kinds.isEmpty)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: search.kind)
        .animation(MacaronCurve.motion(MacaronCurve.fadeIn, reduced: reduceMotion), value: search.unread)
    }

    /// That some pages have not been read, once everything else has been
    /// looked at, and what they wait for when they do.
    static func unread(_ search: LibrarySearch, _ ahead: ReadAhead) -> String? {
        guard search.isDone, let note = ReadAhead.note(unread: search.unread) else { return nil }
        return ahead.wait.map { "\(note). \($0.sentence)" } ?? note
    }

    private var kinds: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Spacing.s) {
                FoundChip(title: "Everything", count: nil, isChosen: search.kind == nil) { search.kind = nil }
                ForEach(search.kinds, id: \.self) { kind in
                    FoundChip(title: kind.plural, count: search.counts[kind, default: 0], isChosen: search.kind == kind) { search.kind = kind }
                }
            }
        }
        .scrollIndicators(.hidden)
        // The chips' rings and shadows, past the row's own edge.
        .scrollClipDisabled()
    }

    private var rows: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(search.shown.enumerated()), id: \.element.id) { index, row in
                Group {
                    switch row {
                    case .result(let result):
                        FoundRow(result: result) { onOpen(result) }
                    case .more(let more):
                        FoundMoreRow(more: more) { Task { await search.expand(more) } }
                    }
                }
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Macaron.inset) }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
        .macaronSurface(radius: Macaron.chipRadius)
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: search.shown.map(\.id))
    }
}

/// A tag it was found in the name of, and the pages and boards that have it:
/// the first few, until the rest are asked for.
private struct FoundTagCard: View {
    let found: LibrarySearch.FoundTag

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isWhole = false

    private var shown: ArraySlice<TagPlace> { isWhole ? found.places[...] : found.places.prefix(LibrarySearch.pagesShown) }

    var body: some View {
        LazyVStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                TagSlip(tag: found.tag)
                Text(tagPlaces(found.places.count))
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Macaron.inset)
            .frame(minHeight: 48)
            ForEach(shown) { place in
                hairline
                TagPlaceRow(place: place, isHere: false) { Task { await workspace.open(place) } }
            }
            if shown.count < found.places.count {
                hairline
                Button { withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { isWhole = true } } label: {
                    HStack(spacing: Spacing.m) {
                        IconView(.chevronDown).font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color)
                        Text("\((found.places.count - shown.count).formatted()) more")
                            .font(Macaron.body(.subheadline).monospacedDigit())
                            .foregroundStyle(theme.text.color)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Macaron.inset)
                    .frame(minHeight: 48)
                    .contentShape(.rect)
                }
                .buttonStyle(LibraryPressStyle())
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
        .macaronSurface(radius: Macaron.chipRadius)
    }

    private var hairline: some View { Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(.horizontal, Macaron.inset) }
}

extension ReadAhead.Wait {
    var sentence: String {
        switch self {
        case .charger: "Older notebooks are read while the iPad charges."
        case .lowPower: "Reading waits until Low Power Mode is off."
        case .heat: "Reading waits until the iPad cools down."
        }
    }
}

extension PageLine.Kind {
    /// What a row calls it, and what the choice of it does.
    var title: String {
        switch self {
        case .handwriting: "Handwriting"
        case .typed: "Typed"
        case .pdf: "PDF"
        case .picture: "Picture"
        }
    }

    var plural: String {
        switch self {
        case .handwriting, .typed: title
        case .pdf: "PDFs"
        case .picture: "Pictures"
        }
    }
}

/// One kind to narrow the results to: ink black when it is the one chosen.
private struct FoundChip: View {
    let title: String
    let count: Int?
    let isChosen: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.xs) {
                Text(title).font(Macaron.title(.subheadline))
                if let count {
                    Text(count, format: .number)
                        .font(Macaron.body(.subheadline).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: count)
                }
            }
            .foregroundStyle((isChosen ? theme.label(on: theme.ink) : theme.text).color)
            .padding(.horizontal, Spacing.l)
            .frame(height: 36)
            .background { Capsule().fill((isChosen ? theme.ink : theme.chrome).color) }
            .overlay { Capsule().strokeBorder(theme.edge, lineWidth: Macaron.line) }
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isChosen)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The pages of a notebook past the first few, and the way to them.
private struct FoundMoreRow: View {
    let more: LibrarySearch.More
    let action: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                IconView(.chevronDown)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: FoundRow.page.width)
                Text("\(more.pages.formatted()) more in \(more.place.name)")
                    .font(Macaron.body(.subheadline).monospacedDigit())
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Macaron.inset)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
    }
}

/// One page it was found on: the page small, the line with what was found
/// marked in it, where that is, and which kind of writing. Handwriting is
/// the person's own ink, cut from the page.
private struct FoundRow: View {
    static let page = CGSize(width: 44, height: 58)

    let result: LibrarySearch.Result
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var isNarrow: Bool { sizeClass == .compact }

    var body: some View {
        let passage = FoundPassage(result.match)
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                FoundPagePicture(result: result)
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    if result.match.kind == .handwriting {
                        FoundWriting(result: result, passage: passage)
                    } else {
                        FoundPassageText(passage: passage)
                    }
                    Text(whereItIs)
                        .font(Macaron.body(.caption).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !isNarrow {
                    Text(result.match.kind.title)
                        .font(Macaron.body(.caption))
                        .foregroundStyle(theme.muted.color)
                }
            }
            .padding(.horizontal, Macaron.inset)
            .padding(.vertical, Spacing.m)
            .contentShape(.rect)
        }
        .buttonStyle(LibraryPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(passage.text), \(whereItIs), \(result.match.kind.title)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
    }

    private var whereItIs: String {
        let place = "\(result.place.name) · \(result.place.isBoard ? "board" : "page") \(result.match.number.formatted())"
        return isNarrow ? "\(place) · \(result.match.kind.title)" : place
    }
}

/// The words round what was found, and which characters of them it is. A
/// long line starts near it, so it is never cut off the end of the row.
struct FoundPassage: Equatable {
    let text: String
    let ranges: [Range<Int>]

    private static let lead = 40

    init(_ match: PageMatch) {
        // The line it is on, or the two a phrase is broken over.
        var text = "", ranges: [Range<Int>] = []
        for (n, part) in match.parts.prefix(2).enumerated() {
            if n > 0 { text += part.index == match.parts[n - 1].index + 1 ? " " : " … " }
            let start = text.count
            text += part.text
            ranges += part.ranges.map { $0.lowerBound + start..<$0.upperBound + start }
        }
        self.init(text, ranges)
    }

    init(_ text: String, _ ranges: [Range<Int>]) {
        guard let first = ranges.first?.lowerBound, first > Self.lead else {
            self.text = text
            self.ranges = ranges
            return
        }
        let characters = Array(text)
        let earliest = first - Self.lead / 2
        let cut = characters[earliest..<first].firstIndex(of: " ").map { $0 + 1 } ?? earliest
        self.text = "… " + String(characters[cut...])
        self.ranges = ranges.map { $0.lowerBound - cut + 2..<$0.upperBound - cut + 2 }
    }
}

/// A passage in the interface's own words, with what was found on the
/// highlighter's yellow.
private struct FoundPassageText: View {
    let passage: FoundPassage

    @Environment(\.macaron) private var theme

    var body: some View {
        marked
            .font(Macaron.body(.subheadline))
            .foregroundStyle(theme.text.color)
            .lineLimit(2)
            .textRenderer(FoundRenderer(wash: theme.foundWash))
    }

    private var marked: Text {
        let characters = Array(passage.text)
        var text = Text(verbatim: ""), at = 0
        for range in passage.ranges where range.lowerBound >= at && range.upperBound <= characters.count {
            let before = Text(verbatim: String(characters[at..<range.lowerBound]))
            let found = Text(verbatim: String(characters[range])).customAttribute(FoundWords())
            text = Text("\(text)\(before)\(found)")
            at = range.upperBound
        }
        return Text("\(text)\(Text(verbatim: String(characters[at...])))")
    }
}

private struct FoundWords: TextAttribute {}

private struct FoundRenderer: TextRenderer {
    let wash: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line where run[FoundWords.self] != nil {
                context.fill(Path(roundedRect: run.typographicBounds.rect.insetBy(dx: -1.5, dy: 0), cornerRadius: 3), with: .color(wash))
            }
        }
        for line in layout { context.draw(line) }
    }
}

extension Theme {
    /// The highlighter under what a search found: the page's own, by day and
    /// after dark (`TextTypesetting.highlight`).
    var foundWash: Color { Color(cgColor: TextTypesetting.highlight(true, appearance: invertsMix ? .dark : .light)) }
}

/// The page a result is on, small. It fades in when it is drawn; until then
/// it is a page with nothing on it.
private struct FoundPagePicture: View {
    let result: LibrarySearch.Result

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var picture: CGImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous)
        let appearance = PageAppearance.resolve(notebook: nil, setting: workspace.pages, themeIsDark: theme.invertsMix)
        ZStack {
            appearance.paper.color
            if let picture {
                Image(decorative: picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: FoundRow.page.width, height: FoundRow.page.height, alignment: .top)
                    .transition(.opacity)
            }
        }
        .frame(width: FoundRow.page.width, height: FoundRow.page.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
        .accessibilityHidden(true)
        .task(id: "\(result.match.page)|\(appearance)") {
            let drawn = await workspace.reader.thumbnail(of: result.match, in: result.place, appearance: appearance)
            guard !Task.isCancelled else { return }
            withAnimation(MacaronCurve.fadeIn) { picture = drawn }
        }
    }
}

/// The line something was found on, in the person's own writing, with the
/// yellow under the words. A line longer than the row is shown from near
/// what was found, and fades out at the end.
private struct FoundWriting: View {
    let result: LibrarySearch.Result
    let passage: FoundPassage

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.displayScale) private var displayScale
    @State private var writing: Writing?
    /// The line could not be drawn: its page changed since it was found.
    @State private var isGone = false

    private struct Writing {
        let image: CGImage
        let size: CGSize
        /// Where the line starts in it: ink that leans out of the line is
        /// before that.
        let lead: CGFloat
        let marks: [CGRect]
    }

    private static let height: CGFloat = 36
    /// How tall the line itself is drawn, within that.
    private static let line: CGFloat = 26

    var body: some View {
        ZStack(alignment: .leading) {
            if let writing {
                GeometryReader { proxy in
                    let start = Self.start(of: writing, in: proxy.size.width)
                    ink(writing)
                        .offset(x: -start, y: (Self.height - writing.size.height) / 2)
                        .frame(width: proxy.size.width, height: Self.height, alignment: .topLeading)
                        .clipped()
                        .mask { fade(from: start > writing.lead, to: writing.size.width - start > proxy.size.width) }
                }
                .transition(.opacity)
            } else if isGone {
                FoundPassageText(passage: passage)
            }
        }
        .frame(height: Self.height)
        .task(id: "\(result.match.id)|\(theme.invertsMix)") { await draw() }
    }

    private func ink(_ writing: Writing) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(writing.marks.indices, id: \.self) { n in
                let mark = writing.marks[n]
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(theme.foundWash)
                    .frame(width: mark.width, height: mark.height)
                    .offset(x: mark.minX, y: mark.minY)
            }
            Image(decorative: writing.image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: writing.size.width, height: writing.size.height)
        }
        .frame(width: writing.size.width, height: writing.size.height, alignment: .topLeading)
    }

    /// Where in the line the row starts: at its start, or, when what was
    /// found would be off the end, a little before that.
    private static func start(of writing: Writing, in width: CGFloat) -> CGFloat {
        guard let mark = writing.marks.first, writing.size.width > width, mark.maxX > width - 24 else { return writing.lead }
        return min(max(0, mark.minX - 48), writing.size.width - width)
    }

    private func fade(from isCutBefore: Bool, to isCutAfter: Bool) -> some View {
        LinearGradient(
            stops: [
                .init(color: isCutBefore ? .clear : .black, location: 0), .init(color: .black, location: 0.05),
                .init(color: .black, location: 0.92), .init(color: isCutAfter ? .clear : .black, location: 1),
            ],
            startPoint: .leading, endPoint: .trailing
        )
    }

    private func draw() async {
        let part = result.match.parts[0]
        let scale = Self.line / max(1, part.line.region.height)
        let drawn = await workspace.reader.writing(
            of: result.match, in: result.place, scale: scale * displayScale, appearance: theme.invertsMix ? .dark : .light
        )
        guard !Task.isCancelled else { return }
        guard let drawn else {
            isGone = true
            return
        }
        // Ink that reaches out of its line is drawn smaller rather than cut.
        let shown = min(scale, Self.height / max(1, drawn.region.height))
        let marks = part.regions.map { region in
            CGRect(
                x: (region.x - drawn.region.x) * shown, y: (region.y - drawn.region.y) * shown,
                width: region.width * shown, height: region.height * shown
            ).insetBy(dx: -2, dy: 0)
        }
        withAnimation(MacaronCurve.fadeIn) {
            writing = Writing(
                image: drawn.image, size: CGSize(width: drawn.region.width * shown, height: drawn.region.height * shown),
                lead: max(0, (part.line.region.x - drawn.region.x) * shown - 2), marks: marks
            )
        }
    }
}
