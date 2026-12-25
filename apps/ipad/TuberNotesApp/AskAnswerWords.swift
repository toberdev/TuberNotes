import SwiftUI
import TNAssistant
import TNModel
import UIKit

/// An answer's words as the Markdown they are written in, with the pages it
/// names as chips among them. While it arrives, each piece fades in as it
/// comes, so the newest words are lighter than the ones before them and the
/// answer runs on smoothly between publishes. The words are read and laid out
/// only when more arrive, at most twenty times a second (`AskSession`), and a
/// block that has not changed is left as it is; the fade only draws the
/// blocks it is in again.
struct AskAnswerWords: View {
    let text: String
    /// Every place the conversation has read, by the number the model calls
    /// it by.
    let sources: [Int: AskSource]
    /// The pages on the web this answer rests on, by number.
    var links: [Int: AskLink] = [:]
    let isArriving: Bool
    let openSource: (AskSource) -> Void

    @Environment(\.macaron) private var theme
    /// The pieces still fading in: where each starts in the text, and when
    /// it came.
    @State private var pieces: [Piece] = []

    struct Piece: Equatable {
        let start: Int
        let time: Date
    }

    /// How long a piece takes to come in.
    nonisolated static let fade: TimeInterval = 0.45

    var body: some View {
        let blocks = AskMarkdown(text, sources: sources, links: links, isArriving: isArriving).blocks
        VStack(alignment: .leading, spacing: 0) {
            ForEach(blocks.indices, id: \.self) { index in
                let end = index + 1 < blocks.count ? blocks[index + 1].start : .max
                // Those that came before it stand for the first of its words.
                let late = pieces.lastIndex { $0.start <= blocks[index].start } ?? 0
                AskAnswerBlock(block: blocks[index], pieces: Array(pieces[late...].prefix { $0.start < end }))
                    .equatable()
                    .padding(.top, Self.space(over: index, in: blocks))
            }
        }
        // A link takes the tint: a chip's words are the answer's color.
        .tint(theme.text.color)
        // What holding a selectable text offers. Selectable itself, SwiftUI
        // draws it without its renderer, and the chips and the fade are gone.
        .contextMenu {
            let copied = AskMarkdown(text, sources: sources, links: links).plain
            Button("Copy", icon: .copy) { UIPasteboard.general.string = copied }
            ShareLink(item: copied)
        }
        .environment(\.openURL, OpenURLAction { url in
            guard let number = AskCitations.number(of: url) else { return .systemAction }
            if let link = links[number] { return .systemAction(link.url) }
            guard let source = sources[number] else { return .discarded }
            openSource(source)
            return .handled
        })
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: text.count) { old, new in
            guard isArriving, new > old else { return }
            let now = Date.now
            pieces.removeAll { now.timeIntervalSince($0.time) > Self.fade }
            pieces.append(Piece(start: old, time: now))
        }
        .task(id: pieces.last?.time) {
            // Once the last piece is in, the timeline stops.
            guard !pieces.isEmpty else { return }
            try? await Task.sleep(for: .seconds(Self.fade))
            guard !Task.isCancelled else { return }
            let now = Date.now
            pieces.removeAll { now.timeIntervalSince($0.time) >= Self.fade }
        }
    }

    /// A heading stands nearer what it is over than what it follows.
    private static func space(over index: Int, in blocks: [AskMarkdown.Block]) -> CGFloat {
        guard index > 0 else { return 0 }
        let one = blocks[index - 1], next = blocks[index]
        if AskMarkdown.isTight(one, next) { return Spacing.s }
        if case .heading = one.kind { return Spacing.s }
        if case .heading = next.kind { return Spacing.xl }
        return Spacing.m
    }
}

/// One block of an answer: a paragraph, an item with its mark, a table.
private struct AskAnswerBlock: View, Equatable {
    let block: AskMarkdown.Block
    /// What of it is still fading in.
    let pieces: [AskAnswerWords.Piece]

    @Environment(\.macaron) private var theme
    /// As wide as a list's mark, growing with the words.
    @ScaledMetric(relativeTo: .subheadline) private var margin: CGFloat = 20

    nonisolated static func == (one: Self, other: Self) -> Bool { one.block == other.block && one.pieces == other.pieces }

    var body: some View {
        content.padding(.leading, CGFloat(block.depth) * margin)
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .paragraph:
            words
        case .heading(let level):
            AskAnswerText(words: block.pieces, pieces: pieces)
                .font(level <= 2 ? AskType.heading : AskType.subheading)
                .accessibilityAddTraits(.isHeader)
        case .item(let marker):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                mark(marker).frame(minWidth: margin, alignment: .leading)
                words
            }
            .accessibilityElement(children: .combine)
        case .quote:
            words
                .foregroundStyle(theme.muted.color)
                .padding(.leading, Spacing.m)
                .overlay(alignment: .leading) { Capsule().fill(theme.edge).frame(width: 3) }
        case .code:
            ScrollView(.horizontal) {
                AskAnswerText(words: block.pieces, pieces: pieces)
                    .fixedSize()
                    .padding(Spacing.m)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
        case .table(let columns, let rows):
            TableCard(table: AskCard.Table(title: "", columns: columns, rows: rows))
                .background(theme.track, in: RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous))
        case .rule:
            CardLine().padding(.vertical, Spacing.xs)
        }
    }

    private var words: some View { AskAnswerText(words: block.pieces, pieces: pieces).font(AskType.answer) }

    @ViewBuilder private func mark(_ marker: AskMarkdown.Marker) -> some View {
        switch marker {
        case .bullet:
            Text(verbatim: "•").font(AskType.answer).foregroundStyle(theme.muted.color).accessibilityHidden(true)
        case .number(let number):
            Text(verbatim: number).font(AskType.answer.monospacedDigit()).foregroundStyle(theme.muted.color).padding(.trailing, Spacing.xs)
        case .box(let isDone):
            Text(verbatim: isDone ? "☑\u{FE0E}" : "☐\u{FE0E}").font(AskType.answer).foregroundStyle(theme.muted.color)
                .accessibilityLabel(isDone ? "Done" : "Not done")
        }
    }
}

/// The words of a block, its citations chips, each piece still fading in at
/// the opacity its age gives it.
private struct AskAnswerText: View {
    let words: [AskMarkdown.Piece]
    let pieces: [AskAnswerWords.Piece]

    @Environment(\.macaron) private var theme

    var body: some View {
        let words = composed
        let chip = theme.track
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: pieces.isEmpty)) { context in
            words.textRenderer(Drawing(now: context.date, chip: chip))
        }
        .lineSpacing(5)
        .foregroundStyle(theme.text.color)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var composed: Text {
        var whole = Text(verbatim: "")
        for word in words {
            switch word {
            case .words(let words, let traits, let url, let place):
                let characters = Array(words)
                var start = 0
                while start < characters.count {
                    let end = min(pieces.first { $0.start > place + start }.map { $0.start - place } ?? characters.count, characters.count)
                    whole = Text("\(whole)\(arriving(run(String(characters[start ..< end]), traits, url), at: place + start))")
                    start = end
                }
                // Where it goes, unless its words say so: they are the
                // model's to choose.
                if let url, let host = url.host(), !words.localizedCaseInsensitiveContains(host) {
                    whole = Text("\(whole)\(arriving(run(" (\(host))", [], url).foregroundStyle(theme.muted.color), at: place))")
                }
            case .source(let source, let place):
                whole = Text("\(whole)\(chip(source.chip, number: source.number, at: place))")
            case .link(let link, let place):
                whole = Text("\(whole)\(chip(link.site, number: link.number, at: place))")
            }
        }
        return whole
    }

    private func run(_ words: String, _ traits: AskMarkdown.Traits, _ url: URL?) -> Text {
        var run = Text(verbatim: words)
        if let url {
            var link = AttributedString(words)
            link.link = url
            link.underlineStyle = .single
            run = Text(link)
        }
        if traits.contains(.code) { run = run.font(AskType.code) }
        if traits.contains(.bold) { run = run.fontWeight(.semibold) }
        if traits.contains(.italic) { run = run.italic() }
        if traits.contains(.struck) { run = run.strikethrough() }
        return run
    }

    private func arriving(_ words: Text, at place: Int) -> Text {
        guard let piece = pieces.last(where: { $0.start <= place }) else { return words }
        return words.customAttribute(Arrival(time: piece.time))
    }

    /// A citation's chip and the space before it. The space is the answer's,
    /// where a line may break; those inside the chip are not to break at.
    private func chip(_ name: String, number: Int, at place: Int) -> Text {
        var chip = AttributedString("\u{00A0}\(name)\u{00A0}".replacing(" ", with: "\u{00A0}"))
        chip.font = Macaron.title(.caption)
        chip.link = AskCitations.url(of: number)
        let drawn = arriving(Text(chip).customAttribute(Cited(number: number, place: place)), at: place)
        return Text("\(arriving(Text(verbatim: " "), at: place))\(drawn)")
    }

    /// When a run of the answer arrived.
    private struct Arrival: TextAttribute {
        let time: Date
    }

    /// A citation's run: which place it names, and where in the text it is,
    /// so two that name one place side by side are two chips.
    private struct Cited: TextAttribute, Equatable {
        let number: Int
        let place: Int
    }

    /// Draws a citation's runs on their chip, and each arrived run at the
    /// opacity its age gives it.
    private struct Drawing: TextRenderer {
        let now: Date
        let chip: Color

        /// How far a chip stands round its words.
        private static let around = CGSize(width: 1, height: 2.5)

        var displayPadding: EdgeInsets {
            EdgeInsets(top: Self.around.height, leading: Self.around.width, bottom: Self.around.height, trailing: Self.around.width)
        }

        func draw(layout: Text.Layout, in context: inout GraphicsContext) {
            for line in layout {
                var chips: [(cited: Cited, rect: CGRect, opacity: Double)] = []
                for run in line {
                    guard let cited = run[Cited.self] else { continue }
                    let rect = run.typographicBounds.rect
                    if chips.last?.cited == cited {
                        chips[chips.count - 1].rect = chips[chips.count - 1].rect.union(rect)
                    } else {
                        chips.append((cited, rect, opacity(of: run)))
                    }
                }
                for shown in chips {
                    var faded = context
                    faded.opacity = shown.opacity
                    let rect = shown.rect.insetBy(dx: -Self.around.width, dy: -Self.around.height)
                    faded.fill(RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous).path(in: rect), with: .color(chip))
                }
                for run in line {
                    var faded = context
                    faded.opacity = opacity(of: run)
                    faded.draw(run)
                }
            }
        }

        private func opacity(of run: Text.Layout.Run) -> Double {
            guard let arrival = run[Arrival.self] else { return 1 }
            return min(1, max(0.08, now.timeIntervalSince(arrival.time) / AskAnswerWords.fade))
        }
    }
}

/// The places an answer names. The model ends a sentence with a place's
/// number in square brackets, like [3]; the pane shows its name.
enum AskCitations {
    enum Part: Equatable {
        /// These characters, as they are.
        case words(Range<Int>)
        /// A place, and where in the text its number was.
        case source(AskSource, at: Int)
        /// A page on the web, the same way.
        case link(AskLink, at: Int)
    }

    /// `text` in order, cut at its citations, without the space before one.
    /// A number that names nothing is dropped, its space with it. While the
    /// answer is arriving, a citation still being written is held back.
    static func parts(of text: [Character], sources: [Int: AskSource], links: [Int: AskLink] = [:], isArriving: Bool) -> [Part] {
        var parts: [Part] = []
        var start = 0, index = 0
        func close(at end: Int) {
            if end > start { parts.append(.words(start ..< end)) }
        }
        while index < text.count {
            guard text[index] == "[" else { index += 1; continue }
            var end = index + 1
            while end < text.count, end - index <= 4, text[end].isASCII, text[end].isNumber { end += 1 }
            if end == text.count, isArriving {
                close(at: spaceless(index, in: text, from: start))
                return parts
            }
            guard end < text.count, end > index + 1, text[end] == "]", let number = Int(String(text[index + 1 ..< end])) else {
                index += 1
                continue
            }
            close(at: spaceless(index, in: text, from: start))
            if let source = sources[number] { parts.append(.source(source, at: index)) }
            if let link = links[number] { parts.append(.link(link, at: index)) }
            index = end + 1
            start = index
        }
        close(at: text.count)
        return parts
    }

    /// Back from `end` past the spaces before it, but no line break.
    private static func spaceless(_ end: Int, in text: [Character], from start: Int) -> Int {
        var end = end
        while end > start, text[end - 1] == " " { end -= 1 }
        return end
    }

    /// `text` as it is copied: each place's title in parentheses, and each
    /// web page's address.
    static func plain(_ text: String, sources: [Int: AskSource], links: [Int: AskLink] = [:]) -> String {
        let characters = Array(text)
        return parts(of: characters, sources: sources, links: links, isArriving: false).map { part in
            switch part {
            case .words(let range): String(characters[range])
            case .source(let source, _): " (\(source.title))"
            case .link(let link, _): " (\(link.url.absoluteString))"
            }
        }.joined()
    }

    private static let scheme = "tubernotes-source"

    static func url(of number: Int) -> URL { URL(string: "\(scheme):\(number)")! }

    static func number(of url: URL) -> Int? {
        guard url.scheme == scheme else { return nil }
        return Int(url.absoluteString.dropFirst(scheme.count + 1))
    }
}

extension AskSession {
    /// Every web page the conversation has come across, by its number.
    var links: [Int: AskLink] {
        Dictionary(turns.flatMap(\.links).map { ($0.number, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Every place the conversation has read, by its number.
    var sources: [Int: AskSource] {
        turns.reduce(into: [:]) { all, turn in all.merge(turn.sources) { first, _ in first } }
    }
}
