import Foundation

/// The words of a web page, out of its markup: what a reader would read,
/// without its scripts, its styles and the furniture round it.
package enum WebText {
    package static func words(of html: String) -> (title: String, text: String) {
        let title = first("<title[^>]*>(.*?)</title>", in: html).map { plain($0) } ?? ""
        var body = html
        for tag in ["script", "style", "noscript", "svg", "head", "header", "nav", "footer", "aside", "form", "iframe", "template"] {
            body = replace("<\(tag)\\b[^>]*>.*?</\(tag)\\s*>", in: body, with: " ")
        }
        body = replace("<!--.*?-->", in: body, with: " ")
        // The article when the page marks one, or all of it.
        let article = first("<article\\b[^>]*>(.*)</article>", in: body) ?? first("<main\\b[^>]*>(.*)</main>", in: body)
        if let article, plain(article).count > 400 { body = article }
        body = replace("<(br|/p|/div|/li|/tr|/h[1-6]|/section|/blockquote|/pre)\\b[^>]*>", in: body, with: "\n")
        return (title, plain(body))
    }

    /// Markup taken out, entities read, and runs of space made one.
    package static func plain(_ markup: String) -> String {
        let bare = entities(in: replace("<[^>]+>", in: markup, with: " "))
        return bare.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// Every web address in `text`, without the punctuation after one.
    package static func addresses(in text: String) -> [URL] {
        matches("https?://[^\\s<>\"“”\\[\\]{}|\\\\^`]+", in: text).compactMap { found in
            var found = Substring(found)
            while let last = found.last, ".,;:!?'’*".contains(last) || (last == ")" && !found.contains("(")) { found.removeLast() }
            return URL(string: String(found))
        }
    }

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "hellip": "…", "times": "×", "minus": "−", "deg": "°",
        "le": "≤", "ge": "≥", "ne": "≠", "infin": "∞", "sum": "∑", "int": "∫", "pi": "π", "middot": "·", "copy": "©",
    ]

    private static func entities(in text: String) -> String {
        guard text.contains("&") else { return text }
        var out = "", rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            out += rest[..<start]
            let after = rest.index(after: start)
            guard let end = rest[after...].prefix(12).firstIndex(of: ";"), let read = entity(rest[after..<end]) else {
                out += "&"
                rest = rest[after...]
                continue
            }
            out += read
            rest = rest[rest.index(after: end)...]
        }
        return out + rest
    }

    private static func entity(_ name: Substring) -> String? {
        guard name.first == "#" else { return named[String(name)] }
        let digits = name.dropFirst()
        let code = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) }
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
    }

    private static func replace(_ pattern: String, in text: String, with new: String) -> String {
        regex(pattern)?.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: new) ?? text
    }

    private static func first(_ pattern: String, in text: String) -> String? {
        guard let match = regex(pattern)?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        (regex(pattern)?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []).compactMap {
            Range($0.range, in: text).map { String(text[$0]) }
        }
    }
}
