import Foundation

/// An address a link may take a person to: a web page or an email, and
/// nothing else. A file from anywhere can hold a link and a tap follows it,
/// so this is the one thing the app opens and the one place that says what
/// may be (`Docs/Contract.md`, *Links and tabs*).
package struct WebAddress: Hashable, Sendable {
    package let url: URL
    /// What it goes to: the site's name as the network knows it, or the
    /// email address. Never the words that were tapped.
    package let place: String
    package let isEmail: Bool

    /// The longest address one is read from. A link typed here is shorter
    /// (`TextRun.maximumLink`); a PDF's can carry a long query.
    package static let longest = 8192

    /// An address written out whole, as a file or a typed link holds one.
    /// Nil for any other scheme, and for a web address that names no site.
    package init?(_ written: String) {
        let trimmed = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.utf16.count <= Self.longest, !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              let url = URL(string: trimmed)
        else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard let host = Self.host(of: url), !host.isEmpty else { return nil }
            place = url.port.map { "\(host):\($0)" } ?? host
            isEmail = false
        case "mailto":
            let to = url.absoluteString.dropFirst("mailto:".count).prefix { $0 != "?" }
            guard !to.isEmpty else { return nil }
            // Decoded to be read, unless that brings out a character that
            // is not one: a line end, or a mark that turns words round.
            let read = to.removingPercentEncoding ?? String(to)
            place = read.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } ? String(to) : read
            isEmail = true
        default: return nil
        }
        self.url = url
    }

    /// An address as a person types one, which may leave out how it begins:
    /// `example.com/a` and `ada@example.com` as well as either written whole.
    /// Nil for words that are no address.
    package init?(typed: String) {
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !words.contains(where: \.isWhitespace) else { return nil }
        let found: WebAddress?
        if Self.scheme(of: words) != nil {
            found = WebAddress(words)
        } else if words.contains("@"), !words.contains("/") {
            found = Self.looksLikeEmail(words) ? WebAddress("mailto:" + words) : nil
        } else {
            found = WebAddress("https://" + words)
        }
        // A word with no dot in it is a word, and so is a section's number,
        // unless its scheme was typed.
        guard let found, found.url.absoluteString.utf16.count <= TextRun.maximumLink,
              found.isEmail || Self.scheme(of: words) != nil || found.hasDottedName
        else { return nil }
        self = found
    }

    /// The scheme `words` begin with, when they begin with one. The port in
    /// `example.com:8080` is not a scheme.
    private static func scheme(of words: String) -> Substring? {
        guard let colon = words.firstIndex(of: ":") else { return nil }
        let name = words[..<colon], rest = words[words.index(after: colon)...]
        guard let first = name.first, first.isASCII, first.isLetter,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }),
              rest.hasPrefix("//") || !(name.contains(".") || rest.first?.isNumber == true)
        else { return nil }
        return name
    }

    private static func looksLikeEmail(_ words: String) -> Bool {
        let halves = words.split(separator: "@", omittingEmptySubsequences: false)
        return halves.count == 2 && !halves[0].isEmpty && halves[1].contains(".") && !halves[1].hasPrefix(".") && !halves[1].hasSuffix(".")
    }

    private var hasDottedName: Bool {
        guard let host = url.host() else { return false }
        let names = host.split(separator: ".", omittingEmptySubsequences: false)
        guard names.count > 1, names.allSatisfy({ !$0.isEmpty }) else { return false }
        return names.count == 4 || !names.allSatisfy { $0.allSatisfy(\.isNumber) }
    }

    /// The whole address, for a person to read: an email without its
    /// scheme, and a web address as it was written.
    package var whole: String { isEmail ? place : url.absoluteString }

    /// Whether it may be made to look like it goes somewhere else: a name
    /// before an `@`, which reads as the site; a site's name in letters
    /// other than the plain ones; or tapped words that are themselves an
    /// address, of another place. A tap on one shows where it goes and
    /// waits.
    package func isDisguised(behind words: String?) -> Bool {
        if !isEmail {
            if url.user() != nil || url.password() != nil { return true }
            let host = Self.host(of: url)?.lowercased() ?? ""
            if host.contains("%") || host.split(separator: ".").contains(where: { $0.hasPrefix("xn--") }) { return true }
        }
        guard let words, let said = WebAddress(typed: words.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines))) else { return false }
        return said.isEmail != isEmail || said.bare != bare
    }

    /// The site as the network is asked for it, `xn--` and all. `URL`'s own
    /// `host` turns that back into the letters it stands for, which is how
    /// one site is made to read as another.
    private static func host(of url: URL) -> String? { URLComponents(string: url.absoluteString)?.encodedHost }

    /// The place, without what two spellings of one site differ in.
    private var bare: String {
        let name = isEmail ? place.lowercased() : url.host()?.lowercased() ?? ""
        return name.hasPrefix("www.") && !isEmail ? String(name.dropFirst(4)) : name
    }
}
