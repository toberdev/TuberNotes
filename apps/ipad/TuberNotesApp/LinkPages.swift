import Foundation
import TNEditor
import TNModel

/// A page offered as somewhere a link can go, and what is said under it.
struct LinkPage: Identifiable, Equatable {
    /// From 1, as the person counts.
    let number: Int
    let page: NavigatorPage
    /// Its bookmark's name, or the section that was looked for.
    let title: String?

    var id: PageID { page.id }

    /// The pages of a notebook that answer `query`, in their order; every one
    /// for a query of nothing. A number finds the pages that begin with it,
    /// so 1 finds 1, 10 and 12. Words find a bookmark's name and the title of
    /// a section that begins on the page. A board answers to its own name.
    static func found(for query: String, in pages: [NavigatorPage], outline: [OutlineRow], onWhiteboard: Bool) -> [LinkPage] {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = pages.enumerated().map { LinkPage(number: $0.offset + 1, page: $0.element, title: onWhiteboard ? nil : $0.element.bookmark.flatMap { $0.isEmpty ? nil : $0 }) }
        guard !words.isEmpty else { return all }
        if let digits = digits(in: words, after: onWhiteboard ? "board" : "page") {
            let numbered = all.filter { String($0.number).hasPrefix(digits) }
            if digits != words || !numbered.isEmpty { return numbered }
        }
        if onWhiteboard { return all.filter { BoardCell(page: $0.page, number: $0.number).name.localizedStandardContains(words) } }
        var sections: [PageID: String] = [:]
        for row in outline {
            guard let page = row.page, sections[page] == nil, row.title.localizedStandardContains(words) else { continue }
            sections[page] = row.title
        }
        return all.compactMap { found in
            if found.title?.localizedStandardContains(words) == true { return found }
            return sections[found.id].map { LinkPage(number: found.number, page: found.page, title: $0) }
        }
    }

    /// The number typed, alone or after the word for what it counts.
    private static func digits(in words: String, after name: String) -> String? {
        var rest = Substring(words)
        if let start = words.range(of: name, options: [.anchored, .caseInsensitive]) { rest = words[start.upperBound...].drop(while: \.isWhitespace) }
        guard !rest.isEmpty, rest.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return String(rest)
    }

    /// The page Return goes to: the one with exactly the number typed, or the
    /// only one found.
    static func answer(to query: String, among found: [LinkPage], onWhiteboard: Bool) -> LinkPage? {
        let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        if let number = digits(in: words, after: onWhiteboard ? "board" : "page").flatMap({ Int($0) }), let page = found.first(where: { $0.number == number }) { return page }
        return found.count == 1 ? found[0] : nil
    }
}
