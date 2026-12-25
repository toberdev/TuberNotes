import Foundation
import TNModel
import TNRender

/// Finds the passages that answer a question's words, over words read off
/// pages: no network and no index past the words themselves. A hand is read
/// with mistakes and a question is put in other forms than the notes, so a
/// word is found by its stem, by its start, and with one letter wrong.
package enum PageSearch {
    package struct Page: Sendable {
        package let notebook: NotebookID
        package let page: PageID
        package let number: Int
        package let lines: [PageLine]

        package init(notebook: NotebookID, page: PageID, number: Int, lines: [PageLine]) {
            self.notebook = notebook
            self.page = page
            self.number = number
            self.lines = lines
        }
    }

    /// A few neighbouring lines, and the part of the page they are on.
    package struct Hit: Sendable, Equatable {
        package let notebook: NotebookID
        package let page: PageID
        package let number: Int
        package let passage: String
        package let region: PageRect
        package let score: Double
    }

    /// The most passages a search gives, and the most from one page.
    static let mostHits = 20
    static let mostPerPage = 2
    /// The most lines apart two words of one passage are, counting both.
    static let reach = 4
    /// A passage worth less than this much of the best one is not given.
    static let worthOfBest = 0.4

    /// Best first. A passage is worth how many of the query's words it has,
    /// each weighed by how rare it is and by how like the word it is, and
    /// more when they stand close together.
    package static func hits(for query: String, in pages: [Page]) async -> [Hit] {
        let terms = terms(in: query)
        guard !terms.isEmpty else { return [] }
        // A word is compared with the query once, however often it is written.
        var known: [String: [(term: Int, likeness: Double)]] = [:]
        var found: [(page: Int, matches: [Match])] = []
        var pagesWith = [Int](repeating: 0, count: terms.count)
        for (index, page) in pages.enumerated() {
            if Task.isCancelled { return [] }
            var matches: [Match] = []
            var place = 0
            for (line, text) in page.lines.enumerated() {
                for word in words(in: text.text) {
                    let like: [(term: Int, likeness: Double)]
                    if let before = known[word] {
                        like = before
                    } else {
                        let letters = Word(word)
                        like = terms.enumerated().compactMap { term, asked in
                            let likeness = likeness(of: letters, to: asked)
                            return likeness > 0 ? (term, likeness) : nil
                        }
                        known[word] = like
                    }
                    for (term, likeness) in like { matches.append(Match(term: term, likeness: likeness, place: place, line: line)) }
                    place += 1
                }
            }
            guard !matches.isEmpty else { continue }
            for term in Set(matches.map(\.term)) { pagesWith[term] += 1 }
            found.append((index, matches))
        }
        let weights = pagesWith.map { log(1 + (Double(pages.count - $0) + 0.5) / (Double($0) + 0.5)) }
        let whole = weights.reduce(0, +)

        var hits: [Hit] = []
        for (index, matches) in found {
            let page = pages[index]
            var left = matches
            for _ in 0..<mostPerPage {
                guard let best = best(of: left, weights: weights) else { break }
                let lines = widened(best.lines, in: page.lines)
                hits.append(Hit(
                    notebook: page.notebook, page: page.page, number: page.number,
                    passage: page.lines[lines].map(\.text).joined(separator: "\n"),
                    region: page.lines[lines].dropFirst().reduce(page.lines[lines.lowerBound].region) { $0.union($1.region) },
                    score: best.worth / whole
                ))
                left.removeAll { lines.contains($0.line) }
            }
        }
        // The order given breaks a tie, so a search answers the same twice.
        let ranked = hits.enumerated().sorted { ($1.element.score, $0.offset) < ($0.element.score, $1.offset) }.map(\.element)
        guard let best = ranked.first else { return [] }
        return Array(ranked.prefix { $0.score >= best.score * worthOfBest }.prefix(mostHits))
    }

    // MARK: Passages

    private struct Match {
        let term: Int
        let likeness: Double
        /// Which word of the page, and which line it is on.
        let place: Int
        let line: Int
    }

    private static func best(of matches: [Match], weights: [Double]) -> (lines: ClosedRange<Int>, worth: Double)? {
        var best: (lines: ClosedRange<Int>, worth: Double)?
        for start in matches.indices {
            var likeness: [Int: Double] = [:]
            for match in matches[start...] {
                guard match.line - matches[start].line < reach else { break }
                likeness[match.term] = max(likeness[match.term] ?? 0, match.likeness)
                let has = likeness.reduce(0) { $0 + weights[$1.key] * $1.value }
                // One for words side by side, falling toward none.
                let closeness = Double(likeness.count) / Double(match.place - matches[start].place + 1)
                let worth = has * (0.75 + 0.25 * min(1, closeness))
                if worth > (best?.worth ?? 0) { best = (matches[start].line...match.line, worth) }
            }
        }
        return best
    }

    /// The lines with one either side, where that is the line above or below
    /// and not another part of the page.
    private static func widened(_ lines: ClosedRange<Int>, in page: [PageLine]) -> ClosedRange<Int> {
        func follow(_ a: Int, _ b: Int) -> Bool {
            let above = page[a].region, below = page[b].region
            let gap = below.y - (above.y + above.height)
            let across = min(above.x + above.width, below.x + below.width) - max(above.x, below.x)
            return across > 0 && gap < 1.5 * max(above.height, below.height) && below.y > above.y
        }
        var first = lines.lowerBound, last = lines.upperBound
        if first > page.startIndex, follow(first - 1, first) { first -= 1 }
        if last + 1 < page.endIndex, follow(last, last + 1) { last += 1 }
        return first...last
    }

    // MARK: Words

    /// A word with what it is compared by.
    struct Word {
        let letters: [Unicode.Scalar]
        let stem: [Unicode.Scalar]
        /// As the shapes a recognizer takes for one another, for a word with
        /// a letter in it: 5 for five is not an S.
        let shape: [Unicode.Scalar]?

        init(_ word: String) {
            letters = Array(word.unicodeScalars)
            stem = PageSearch.stem(letters)
            shape = letters.contains(where: \.properties.isAlphabetic) ? PageSearch.shape(letters) : nil
        }
    }

    /// Words that say nothing about what is looked for, left out of a query
    /// that has others.
    private static let fillers: Set<String> = [
        "a", "about", "an", "and", "are", "as", "at", "be", "by", "did", "do", "does", "find", "for", "from", "had", "has", "have", "how",
        "i", "in", "is", "it", "me", "my", "notes", "of", "on", "or", "page", "that", "the", "this", "to", "was", "we", "were", "what",
        "when", "where", "which", "who", "why", "with",
    ]

    /// The query's words, each once.
    static func terms(in query: String) -> [Word] {
        let all = words(in: query)
        let telling = all.filter { !fillers.contains($0) }
        var seen: Set<[Unicode.Scalar]> = []
        return (telling.isEmpty ? all : telling).map(Word.init).filter { seen.insert($0.stem).inserted }
    }

    /// The words of `text` in order, without case or accents. An apostrophe
    /// is inside its word. Chinese and Japanese are written with no spaces,
    /// so each of their characters is a word.
    static func words(in text: String) -> [String] {
        let isPlain = text.utf8.allSatisfy { $0 < 0x80 }
        let folded = isPlain ? text.lowercased() : text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var words: [String] = []
        var word = String.UnicodeScalarView()
        func end() {
            if !word.isEmpty { words.append(String(word)) }
            word.removeAll()
        }
        for scalar in folded.unicodeScalars {
            let properties = scalar.properties
            if properties.isIdeographic || (0x3040...0x30FF).contains(scalar.value) {
                end()
                words.append(String(scalar))
            } else if properties.isAlphabetic || properties.numericType != nil {
                word.append(scalar)
            } else if scalar != "'", scalar != "\u{2019}" {
                end()
            }
        }
        end()
        return words
    }

    /// How like `asked` a word on a page is, from 0, not at all, to 1.
    static func likeness(of word: Word, to asked: Word) -> Double {
        let a = word.letters, b = asked.letters
        if a == b { return 1 }
        if word.stem == asked.stem { return 0.9 }
        // A number is that number or it is another.
        guard let shape = word.shape, let askedShape = asked.shape else { return 0 }
        if b.count >= 3, a.starts(with: b) { return 0.75 }
        if a.count >= 4, b.count - a.count <= 3, b.starts(with: a) { return 0.6 }
        if min(a.count, b.count) >= 4, shape == askedShape { return 0.6 }
        if min(a.count, b.count) >= 6, isOneErrorApart(a, b) || isOneErrorApart(word.stem, asked.stem) { return 0.6 }
        // Integral and integration.
        let shared = zip(a, b).prefix { $0 == $1 }.count
        if shared >= 7, max(a.count, b.count) - shared <= 4 { return 0.5 }
        return 0
    }

    /// English endings taken off, roughly: enough that a word's forms agree,
    /// whether or not what is left is a word.
    static func stem(_ word: [Unicode.Scalar]) -> [Unicode.Scalar] {
        func ends(_ ending: String) -> Bool { word.suffix(ending.unicodeScalars.count).elementsEqual(ending.unicodeScalars) }
        var stem = word
        if word.count >= 5, ends("ies") {
            stem = word.dropLast(3) + ["y"]
        } else if word.count >= 5, ends("sses") {
            stem.removeLast(2)
        } else if word.count >= 4, ends("s"), !ends("ss"), !ends("us"), !ends("is") {
            stem.removeLast()
        }
        for ending in ["ing", "ed"] where stem.count >= ending.count + 3 && stem.suffix(ending.count).elementsEqual(ending.unicodeScalars) {
            stem.removeLast(ending.count)
            if let last = stem.last, last == stem.dropLast().last, !["l", "s", "z"].contains(last) { stem.removeLast() }
            break
        }
        if stem.count >= 4, stem.last == "e" { stem.removeLast() }
        return stem
    }

    /// The letters a recognizer takes for one another made the same: `rn`
    /// for `m`, `cl` for `d`, `1` and `i` for `l`, `0` for `o`, `5` for `s`.
    static func shape(_ word: [Unicode.Scalar]) -> [Unicode.Scalar] {
        var shape: [Unicode.Scalar] = []
        for letter in word {
            switch (shape.last, letter) {
            case ("r", "n"): shape[shape.count - 1] = "m"
            case ("c", "l"), ("c", "1"), ("c", "i"): shape[shape.count - 1] = "d"
            case ("v", "v"): shape[shape.count - 1] = "w"
            case (_, "1"), (_, "i"): shape.append("l")
            case (_, "0"): shape.append("o")
            case (_, "5"): shape.append("s")
            default: shape.append(letter)
            }
        }
        return shape
    }

    /// Whether one letter changed, added, left out or swapped with its
    /// neighbour makes one the other.
    static func isOneErrorApart(_ a: [Unicode.Scalar], _ b: [Unicode.Scalar]) -> Bool {
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        guard long.count - short.count <= 1 else { return false }
        let same = zip(short, long).prefix { $0 == $1 }.count
        if short.count < long.count { return short[same...] == long[(same + 1)...] }
        guard same < short.count else { return true }
        if short[(same + 1)...] == long[(same + 1)...] { return true }
        return same + 1 < short.count && short[same] == long[same + 1] && short[same + 1] == long[same]
            && short[(same + 2)...] == long[(same + 2)...]
    }
}

extension PageRect {
    /// The smallest rect around both.
    package func union(_ other: PageRect) -> PageRect {
        let left = min(x, other.x), top = min(y, other.y)
        return PageRect(
            x: left, y: top,
            width: max(x + width, other.x + other.width) - left, height: max(y + height, other.y + other.height) - top
        )
    }
}
