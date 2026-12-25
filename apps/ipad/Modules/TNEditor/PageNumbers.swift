import Foundation

/// Page numbers as a person writes them: "1-3, 5".
package enum PageNumbers {
    /// The pages `text` names, of a notebook of `count`; nil when it names
    /// one that isn't there, or isn't page numbers. No text is no pages. A
    /// range whose end is still to be typed is its first page.
    package static func pages(in text: String, of count: Int) -> Set<Int>? {
        var pages: Set<Int> = []
        let closed = text.replacingOccurrences(of: #"\s*[-–—]\s*"#, with: "-", options: .regularExpression)
        for piece in closed.split(whereSeparator: { ",;".contains($0) || $0.isWhitespace }) {
            let ends = piece.split(separator: "-").map { Int($0) }
            guard (1...2).contains(ends.count), let first = ends.first!, let last = ends.last!,
                  first >= 1, last >= 1, max(first, last) <= count
            else { return nil }
            pages.formUnion(min(first, last)...max(first, last))
        }
        return pages
    }

    /// `pages` in order, a run of them as its ends.
    package static func text(for pages: Set<Int>) -> String {
        var runs: [ClosedRange<Int>] = []
        for page in pages.sorted() {
            if let run = runs.last, run.upperBound == page - 1 {
                runs[runs.count - 1] = run.lowerBound...page
            } else {
                runs.append(page...page)
            }
        }
        return runs.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound)" }.joined(separator: ", ")
    }
}
