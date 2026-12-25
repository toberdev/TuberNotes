import Foundation
import TNAssistant
import TNRender

/// An answer read as the Markdown models write: headings, lists, checklists,
/// quotes, code and tables by how a line starts; bold, italic, code and links
/// by the marks round words; and formulas, in plain characters.
///
/// It keeps where in the answer each word is, so the words can fade in as
/// they arrive. An answer is read again each time more of it comes, so what
/// is still being written is held back or taken for what it will be: a mark
/// is never shown and then taken away. A mark that turns out to be none, as
/// in `2 * 3`, is what was written.
struct AskMarkdown: Equatable {
    struct Traits: OptionSet, Hashable {
        let rawValue: Int
        static let bold = Traits(rawValue: 1), italic = Traits(rawValue: 2), code = Traits(rawValue: 4), struck = Traits(rawValue: 8)
    }

    /// One run of a block, and where in the answer it starts.
    enum Piece: Equatable {
        case words(String, Traits, URL?, at: Int)
        case source(AskSource, at: Int)
        case link(AskLink, at: Int)
    }

    enum Marker: Equatable {
        case bullet
        /// As the answer counts, `3.` or `b)`.
        case number(String)
        case box(isDone: Bool)
    }

    enum Kind: Equatable {
        case paragraph, quote, code, rule
        /// 1 is the largest.
        case heading(Int)
        case item(Marker)
        case table(columns: [String], rows: [[String]])
    }

    struct Block: Equatable {
        let kind: Kind
        /// How many lists it is in, itself not counted.
        let depth: Int
        /// Where in the answer it starts.
        let start: Int
        var pieces: [Piece] = []
    }

    private(set) var blocks: [Block] = []

    private let text: [Character]
    private let sources: [Int: AskSource]
    private let links: [Int: AskLink]
    private let isArriving: Bool

    static func == (one: AskMarkdown, other: AskMarkdown) -> Bool { one.blocks == other.blocks }

    init(_ answer: String, sources: [Int: AskSource] = [:], links: [Int: AskLink] = [:], isArriving: Bool = false) {
        text = Array(answer)
        self.sources = sources
        self.links = links
        self.isArriving = isArriving
        readBlocks()
    }

    // MARK: - Blocks

    /// A line without its break, and the spaces it starts with.
    private struct Line {
        let range: Range<Int>
        let indent: Int
        var isBlank: Bool { range.isEmpty }
    }

    private var lines: [Line] {
        var lines: [Line] = [], start = 0
        func add(_ end: Int) {
            var from = start, indent = 0, to = end
            while from < to, text[from].isWhitespace { indent += text[from] == "\t" ? 4 : 1; from += 1 }
            while to > from, text[to - 1].isWhitespace { to -= 1 }
            lines.append(Line(range: from ..< to, indent: indent))
        }
        for index in text.indices where text[index].isNewline {
            add(index)
            start = index + 1
        }
        add(text.count)
        return lines
    }

    private mutating func readBlocks() {
        let lines = lines
        /// The indents of the lists open here, outermost first.
        var lists: [Int] = []
        /// What a paragraph, an item or a quote has so far.
        var open: (kind: Kind, depth: Int, content: [Range<Int>])?
        var isAfterBlank = true

        func close() {
            guard let block = open else { return }
            open = nil
            // Only the last block can have a mark still to come.
            add(block.kind, block.depth, block.content)
        }
        func add(_ kind: Kind, _ depth: Int, _ content: [Range<Int>]) {
            guard let start = content.first?.lowerBound else { return }
            let end = content.last!.upperBound
            let isLast = isArriving && !text[end...].contains { !$0.isWhitespace }
            blocks.append(Block(kind: kind, depth: depth, start: start, pieces: pieces(of: content, isArriving: isLast)))
        }

        var index = 0
        while index < lines.count {
            let line = lines[index], words = text[line.range], isLast = index == lines.count - 1
            index += 1
            if line.isBlank { close(); isAfterBlank = true; continue }
            if isArriving, isLast, Self.mayStart(words) { close(); break }

            if let fence = Self.fence(words) {
                close()
                var content: [Range<Int>] = [], end = index
                while end < lines.count {
                    let next = lines[end]
                    end += 1
                    if let closing = Self.fence(text[next.range]), closing.mark == fence.mark, closing.count >= fence.count, closing.isBare { break }
                    // As it was written, less the fence's own indent.
                    let first = next.range.lowerBound - max(0, next.indent - line.indent)
                    content.append(max(first, 0) ..< next.range.upperBound)
                }
                if isArriving, end == lines.count, let last = content.last, !last.isEmpty, text[last].allSatisfy({ $0 == fence.mark }) { content.removeLast() }
                index = end
                let joined = content.map { String(text[$0]) }.joined(separator: "\n")
                if !content.isEmpty {
                    blocks.append(Block(kind: .code, depth: lists.count, start: content[0].lowerBound, pieces: [.words(joined, .code, nil, at: content[0].lowerBound)]))
                }
                isAfterBlank = true
                continue
            }
            if Self.isRule(words) {
                close()
                lists = []
                blocks.append(Block(kind: .rule, depth: 0, start: line.range.lowerBound))
                isAfterBlank = true
                continue
            }
            if let level = Self.heading(words) {
                close()
                lists = []
                var end = line.range.upperBound
                while end > line.range.lowerBound + level, text[end - 1] == "#" { end -= 1 }
                while end > line.range.lowerBound + level, text[end - 1] == " " { end -= 1 }
                add(.heading(level), 0, [min(line.range.lowerBound + level + 1, end) ..< end])
                isAfterBlank = true
                continue
            }
            if words.contains("|") {
                let next = index < lines.count ? text[lines[index].range] : []
                if isArriving, words.first == "|", index >= lines.count - 1, next.allSatisfy({ "|-: ".contains($0) }) {
                    // A table whose second line, which says it is one, is not
                    // all there.
                    close()
                    break
                }
                if Self.divides(next, words) {
                    close()
                    let start = line.range.lowerBound
                    let columns = cells(line.range)
                    var rows: [[String]] = []
                    index += 1
                    while index < lines.count, !lines[index].isBlank, text[lines[index].range].contains("|") {
                        let row = lines[index].range
                        index += 1
                        if isArriving, index == lines.count, text[row].last != "|" || row.count < 2 { break }
                        let cells = cells(row)
                        rows.append(columns.indices.map { $0 < cells.count ? cells[$0] : "" })
                    }
                    blocks.append(Block(kind: .table(columns: columns, rows: rows), depth: 0, start: start))
                    isAfterBlank = true
                    continue
                }
            }
            if words.first == ">" {
                var from = line.range.lowerBound
                while from < line.range.upperBound, text[from] == ">" || text[from] == " " { from += 1 }
                let content = from ..< line.range.upperBound
                if case .quote? = open?.kind { open!.content.append(content) } else { close(); open = (.quote, 0, [content]) }
                lists = []
                isAfterBlank = false
                continue
            }
            if let (marker, length) = Self.marker(words) {
                close()
                while let last = lists.last, last >= line.indent { lists.removeLast() }
                open = (.item(marker), min(lists.count, 4), [line.range.lowerBound + length ..< line.range.upperBound])
                lists.append(line.indent)
                isAfterBlank = false
                continue
            }
            if open != nil, !isAfterBlank {
                open!.content.append(line.range)
            } else {
                // More of an item, under it, or the end of the lists.
                while let last = lists.last, line.indent < last + 2 { lists.removeLast() }
                open = (.paragraph, min(lists.count, 4), [line.range])
            }
            isAfterBlank = false
        }
        close()
    }

    /// Whether a line that may not be all there could still turn out to be
    /// only the start of a heading, an item, a rule, a fence or a quote.
    private static func mayStart(_ line: ArraySlice<Character>) -> Bool {
        guard let first = line.first else { return false }
        switch first {
        case "#": return line.count <= 6 && line.allSatisfy { $0 == "#" }
        case "-", "*", "_": return line.allSatisfy { $0 == first || $0 == " " } || Array(line) == ["-", " ", "["] || (line.count <= 5 && Array(line.prefix(3)) == ["-", " ", "["])
        case "`", "~": return line.allSatisfy { $0 == first } || fence(line) != nil
        case ">": return line.count == 1
        default: return first.isNumber && line.count <= 4 && line.dropLast().allSatisfy(\.isNumber) && (line.last!.isNumber || ".)".contains(line.last!))
        }
    }

    private static func fence(_ line: ArraySlice<Character>) -> (mark: Character, count: Int, isBare: Bool)? {
        guard let mark = line.first, mark == "`" || mark == "~" else { return nil }
        let count = line.prefix { $0 == mark }.count, rest = line.dropFirst(count)
        guard count >= 3, !rest.contains("`") else { return nil }
        return (mark, count, rest.isEmpty)
    }

    private static func isRule(_ line: ArraySlice<Character>) -> Bool {
        guard let mark = line.first, "-*_".contains(mark) else { return false }
        return line.allSatisfy { $0 == mark || $0 == " " } && line.count { $0 == mark } >= 3
    }

    private static func heading(_ line: ArraySlice<Character>) -> Int? {
        let count = line.prefix { $0 == "#" }.count
        return (1 ... 6).contains(count) && line.dropFirst(count).first == " " ? count : nil
    }

    private static func marker(_ line: ArraySlice<Character>) -> (Marker, length: Int)? {
        let start = Array(line.prefix(6))
        guard let first = start.first else { return nil }
        if "-*•".contains(first), start.count > 1, start[1] == " " {
            let length = 1 + line.dropFirst().prefix { $0 == " " }.count
            let box = Array(line.dropFirst(length).prefix(4))
            if box.count == 4, box[0] == "[", box[2] == "]", box[3] == " ", " xX".contains(box[1]) { return (.box(isDone: box[1] != " "), length + 4) }
            return (.bullet, length)
        }
        let digits = line.prefix { $0.isASCII && $0.isNumber }.count
        guard (1 ... 3).contains(digits), start.count > digits + 1, ".)".contains(start[digits]), start[digits + 1] == " " else { return nil }
        return (.number(String(start[0 ... digits])), digits + 1 + line.dropFirst(digits + 1).prefix { $0 == " " }.count)
    }

    // MARK: - Tables

    /// Whether `line` is the row of dashes under a table's `heading`.
    private static func divides(_ line: ArraySlice<Character>, _ heading: ArraySlice<Character>) -> Bool {
        guard line.contains("-"), line.contains("|"), line.allSatisfy({ "|-: ".contains($0) }) else { return false }
        func count(_ line: ArraySlice<Character>) -> Int { line.count { $0 == "|" } - (line.first == "|" ? 1 : 0) - (line.last == "|" ? 1 : 0) }
        return count(line) == count(heading)
    }

    private func cells(_ row: Range<Int>) -> [String] {
        var cells: [Range<Int>] = [], start = row.lowerBound, index = row.lowerBound, isCode = false
        while index < row.upperBound {
            switch text[index] {
            case "\\": index += 1
            case "`": isCode.toggle()
            case "|" where !isCode:
                cells.append(start ..< index)
                start = index + 1
            default: break
            }
            index += 1
        }
        if start < row.upperBound { cells.append(start ..< row.upperBound) }
        if text[row.lowerBound] == "|", !cells.isEmpty { cells.removeFirst() }
        return cells.map { cell in
            Self.plain(pieces(of: [cell], isArriving: false)).replacing("<br>", with: "\n").trimmingCharacters(in: .whitespaces)
        }
    }

    // MARK: - Words

    /// The runs of a block's lines, a break between each and the next.
    private func pieces(of content: [Range<Int>], isArriving: Bool) -> [Piece] {
        // The block's characters by themselves, and where each came from.
        var words: [Character] = [], from: [Int] = []
        for (number, line) in content.enumerated() {
            if number > 0 { words.append("\n"); from.append(max(0, line.lowerBound - 1)) }
            words += text[line]
            from += line
        }
        let read = Inline(words, isArriving: isArriving)
        var pieces: [Piece] = []
        for part in AskCitations.parts(of: read.masked, sources: sources, links: links, isArriving: isArriving) {
            switch part {
            case .source(let source, let place): pieces.append(.source(source, at: from[place]))
            case .link(let link, let place): pieces.append(.link(link, at: from[place]))
            case .words(let range):
                var start = range.lowerBound
                while start < range.upperBound {
                    var end = start + 1
                    let look = read.looks[start]
                    while end < range.upperBound, read.looks[end] == look { end += 1 }
                    switch look {
                    case .hidden: break
                    case .shown(let traits, let url): pieces.append(.words(String(words[start ..< end]), traits, url, at: from[start]))
                    case .formula(let formula): pieces.append(.words(formula, [], nil, at: from[start]))
                    }
                    start = end
                }
            }
        }
        return pieces
    }

    /// The marks inside a block, read as CommonMark does but for two things
    /// students write: a star between two letters or numbers is a times sign,
    /// and a formula is a formula.
    private struct Inline {
        enum Look: Equatable {
            case hidden
            case shown(Traits, URL?)
            /// Every character of a formula's source is the whole formula.
            case formula(String)
        }

        private struct Delimiter {
            let mark: Character
            var range: Range<Int>
            let opens: Bool
            let closes: Bool
        }

        /// How long a formula that has begun is waited for: past this, what
        /// began it was a price or a name.
        private static let longestHeld = 80

        private(set) var looks: [Look]
        /// The characters, with none that could be a citation in code, a
        /// formula or a link.
        private(set) var masked: [Character]
        private let words: [Character]
        private let isArriving: Bool

        init(_ words: [Character], isArriving: Bool) {
            self.words = words
            self.isArriving = isArriving
            masked = words
            looks = Array(repeating: .shown([], nil), count: words.count)
            pair(scan())
        }

        private mutating func hide(_ range: Range<Int>) {
            for index in range { looks[index] = .hidden; masked[index] = " " }
        }

        private mutating func add(_ traits: Traits, _ url: URL? = nil, to range: Range<Int>) {
            for index in range {
                guard case .shown(let old, let address) = looks[index] else { continue }
                looks[index] = .shown(old.union(traits), url ?? address)
            }
        }

        private func find(_ mark: [Character], from start: Int) -> Int? {
            guard words.count >= mark.count else { return nil }
            return (start ..< max(start, words.count - mark.count + 1)).first { words[$0] == mark[0] && Array(words[$0 ..< $0 + mark.count]) == mark }
        }

        /// Reads what stands by itself, code, formulas, links and characters
        /// after a backslash, and gives the marks left to pair.
        private mutating func scan() -> [Delimiter] {
            var delimiters: [Delimiter] = [], index = 0
            /// Where a link's address is, to be passed over.
            var addresses: [Int: Int] = [:]
            while index < words.count {
                if let end = addresses[index] { index = end; continue }
                let sign = words[index], next = index + 1 < words.count ? words[index + 1] : nil
                switch sign {
                case "\\" where next == "(" || next == "[":
                    index = formula(from: index, opening: 2, closing: ["\\", next == "(" ? ")" : "]"])
                case "$":
                    index = next == "$" ? formula(from: index, opening: 2, closing: ["$", "$"]) : dollar(at: index)
                case "\\":
                    if let next, next.isASCII, next.isPunctuation || next.isSymbol {
                        hide(index ..< index + 1)
                        if next == "[" { masked[index + 1] = " " }
                        index += 2
                    } else {
                        index += 1
                    }
                case "`":
                    index = code(at: index)
                case "[", "!":
                    if let end = link(at: index) {
                        addresses[end.close] = end.after
                        // A picture's bracket is read with it.
                        index += sign == "!" ? 2 : 1
                    } else {
                        index += 1
                    }
                case "*", "_", "~":
                    var end = index
                    while end < words.count, words[end] == sign { end += 1 }
                    if let mark = delimiter(sign, index ..< end) { delimiters.append(mark) }
                    index = end
                default:
                    index += 1
                }
            }
            return delimiters
        }

        private mutating func code(at start: Int) -> Int {
            var open = start
            while open < words.count, words[open] == "`" { open += 1 }
            var index = open
            while index < words.count {
                guard words[index] == "`" else { index += 1; continue }
                var end = index
                while end < words.count, words[end] == "`" { end += 1 }
                if end - index == open - start {
                    show(open ..< index)
                    hide(start ..< open)
                    hide(index ..< end)
                    return end
                }
                index = end
            }
            guard isArriving else { return open }
            hide(start ..< open)
            show(open ..< words.count)
            return words.count
        }

        private mutating func show(_ code: Range<Int>) {
            add(.code, to: code)
            for index in code where masked[index] == "[" { masked[index] = " " }
        }

        private mutating func formula(from start: Int, opening: Int, closing: [Character]) -> Int {
            guard let end = find(closing, from: start + opening) else {
                guard isArriving else { return start + opening }
                hide(start ..< words.count)
                return words.count
            }
            return place(start + opening ..< end, in: start ..< end + closing.count)
        }

        /// A price is not a formula: one mark on each side is, when what is
        /// between them reads as one.
        private mutating func dollar(at start: Int) -> Int {
            let line = words[start...].firstIndex(of: "\n") ?? words.count
            if isArriving, line == words.count, words.count - start < Self.longestHeld, start + 1 == words.count || !(words[start + 1].isWhitespace || words[start + 1].isNumber),
               start + 1 == words.count || !words[(start + 1)...].dropFirst().contains("$") {
                hide(start ..< words.count)
                return words.count
            }
            guard let end = words[(start + 1) ..< line].firstIndex(of: "$"), end > start + 1,
                  !words[start + 1].isWhitespace, !words[end - 1].isWhitespace, end + 1 == words.count || !words[end + 1].isNumber
            else { return start + 1 }
            let inside = words[start + 1 ..< end]
            guard inside.contains(where: { "\\^_=+".contains($0) }) || (inside.count == 1 && inside.first!.isLetter) else { return start + 1 }
            return place(start + 1 ..< end, in: start ..< end + 1)
        }

        private mutating func place(_ source: Range<Int>, in whole: Range<Int>) -> Int {
            let written = String(words[source]).trimmingCharacters(in: .whitespacesAndNewlines)
            let shown = (try? MathMarkup(written))?.words ?? written
            for index in whole { looks[index] = .formula(shown); masked[index] = "x" }
            return whole.upperBound
        }

        /// A link's words, or a picture's: where they end, and where what
        /// follows its address starts.
        private mutating func link(at start: Int) -> (close: Int, after: Int)? {
            let open = words[start] == "!" ? start + 1 : start
            guard open < words.count, words[open] == "[" else { return nil }
            var close = open + 1, depth = 1
            while close < words.count {
                if words[close] == "[" { depth += 1 } else if words[close] == "]" { depth -= 1 }
                if depth == 0 { break }
                close += 1
            }
            if isArriving, close + 1 >= words.count, words[(open + 1)...].contains(where: { !$0.isNumber && !", ]".contains($0) }) {
                // The words of what is likely a link, and not a citation.
                hide(start ..< open + 1)
                if close < words.count { hide(close ..< close + 1) }
                return nil
            }
            guard close + 1 < words.count, words[close + 1] == "(" else { return nil }
            var end = close + 2, inner = 1
            while end < words.count, !words[end].isNewline {
                if words[end] == "(" { inner += 1 } else if words[end] == ")" { inner -= 1 }
                if inner == 0 { break }
                end += 1
            }
            guard end < words.count, words[end] == ")" else {
                guard isArriving, end == words.count else { return nil }
                hide(start ..< open + 1)
                hide(close ..< end)
                return (close, end)
            }
            let address = String(words[close + 2 ..< end]).split(separator: " ").first.map(String.init) ?? ""
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil else {
                // Words that go nowhere the app would send anyone.
                guard !address.isEmpty else { return nil }
                hide(start ..< open + 1)
                hide(close ..< end + 1)
                return (close, end + 1)
            }
            if open == start { add([], url, to: open + 1 ..< close) }
            hide(start ..< open + 1)
            hide(close ..< end + 1)
            return (close, end + 1)
        }

        private mutating func delimiter(_ mark: Character, _ range: Range<Int>) -> Delimiter? {
            let before = range.lowerBound > 0 ? words[range.lowerBound - 1] : " "
            let after = range.upperBound < words.count ? words[range.upperBound] : " "
            func isMark(_ sign: Character) -> Bool { sign.isPunctuation || sign.isSymbol }
            let left = !after.isWhitespace && (!isMark(after) || before.isWhitespace || isMark(before))
            let right = !before.isWhitespace && (!isMark(before) || after.isWhitespace || isMark(after))
            let isInWord = (before.isLetter || before.isNumber) && (after.isLetter || after.isNumber)
            switch mark {
            case "~" where range.count != 2: return nil
            case "_" where isInWord, "*" where isInWord && range.count == 1: return nil
            default: break
            }
            // The end of what has come: whether it opens or closes is not
            // known, and neither shows it.
            if isArriving, range.upperBound == words.count, !right {
                hide(range)
                return nil
            }
            return Delimiter(mark: mark, range: range, opens: left, closes: right)
        }

        private mutating func pair(_ marks: [Delimiter]) {
            var opened: [Delimiter] = []
            for var mark in marks {
                while mark.closes, !mark.range.isEmpty, let match = opened.lastIndex(where: { $0.mark == mark.mark }) {
                    let count = min(2, opened[match].range.count, mark.range.count)
                    let inside = opened[match].range.upperBound ..< mark.range.lowerBound
                    add(mark.mark == "~" ? .struck : count == 2 ? .bold : .italic, to: inside)
                    hide(opened[match].range.upperBound - count ..< opened[match].range.upperBound)
                    hide(mark.range.lowerBound ..< mark.range.lowerBound + count)
                    opened[match].range = opened[match].range.lowerBound ..< opened[match].range.upperBound - count
                    mark.range = mark.range.lowerBound + count ..< mark.range.upperBound
                    opened.removeSubrange((opened[match].range.isEmpty ? match : match + 1)...)
                }
                if mark.opens, !mark.range.isEmpty {
                    opened.append(mark)
                } else if isArriving, mark.range.upperBound == words.count {
                    hide(mark.range)
                }
            }
            guard isArriving else { return }
            // Still open: shown as they will be once they close.
            for mark in opened {
                add(mark.mark == "~" ? .struck : mark.range.count >= 2 ? .bold : .italic, to: mark.range.upperBound ..< words.count)
                hide(mark.range)
            }
        }
    }

    // MARK: - As it is copied

    /// The answer with no marks in it, its citations by name: what goes to
    /// another app, or is read out.
    var plain: String {
        var whole = ""
        for (index, block) in blocks.enumerated() {
            if index > 0 { whole += Self.isTight(blocks[index - 1], block) ? "\n" : "\n\n" }
            let margin = String(repeating: "  ", count: block.depth), words = Self.plain(block.pieces)
            switch block.kind {
            case .paragraph, .quote, .heading, .code: whole += margin + words.replacing("\n", with: "\n" + margin)
            case .rule: whole += "———"
            case .item(let marker):
                let mark = switch marker {
                case .bullet: "•"
                case .number(let number): number
                case .box(let isDone): isDone ? "☑" : "☐"
                }
                whole += "\(margin)\(mark) \(words.replacing("\n", with: "\n\(margin)  "))"
            case .table(let columns, let rows): whole += ([columns] + rows).map { $0.joined(separator: "\t") }.joined(separator: "\n")
            }
        }
        return whole
    }

    private static func plain(_ pieces: [Piece]) -> String {
        pieces.map { piece in
            switch piece {
            case .words(let words, _, _, _): words
            case .source(let source, _): " (\(source.title))"
            case .link(let link, _): " (\(link.url.absoluteString))"
            }
        }.joined()
    }

    /// Whether two blocks stand close, as one list's items do.
    static func isTight(_ one: Block, _ next: Block) -> Bool {
        if case .item = one.kind, case .item = next.kind { return true }
        return false
    }
}
