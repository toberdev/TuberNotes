import Foundation

/// The licenses Google's fonts come under, each kept whole in the app
/// (`FontStore.text(of:)`).
package enum FontLicense: String, Codable, Sendable {
    case ofl, apache, ufl
}

/// One weight of a family, upright or not: "700i" in the list.
package struct FontStyleKey: Hashable, Sendable, Comparable {
    package let weight: Int
    package let isItalic: Bool

    package init(weight: Int, isItalic: Bool = false) {
        self.weight = weight
        self.isItalic = isItalic
    }

    init?(_ text: some StringProtocol) {
        guard let weight = Int(text.hasSuffix("i") ? text.dropLast() : text[...]) else { return nil }
        self.init(weight: weight, isItalic: text.hasSuffix("i"))
    }

    package static func < (lhs: Self, rhs: Self) -> Bool { (lhs.weight, lhs.isItalic ? 1 : 0) < (rhs.weight, rhs.isItalic ? 1 : 0) }
}

/// One family in the list of Google Fonts the app carries.
package struct GoogleFont: Decodable, Hashable, Identifiable, Sendable {
    package enum Kind: String, Codable, CaseIterable, Sendable {
        case serif, sans, handwriting, display, mono
    }

    package let name: String
    package let kinds: [Kind]
    /// What it covers, the one it is made for first, by the names
    /// `GoogleFontList.scripts` has.
    package let scripts: [String]
    package let styles: [FontStyleKey]
    package let license: FontLicense
    package let designer: String

    package var id: String { name }

    private enum Key: String, CodingKey { case name, kinds, scripts, styles, license, designer }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        self.init(
            name: try values.decode(String.self, forKey: .name), kinds: try values.decode([Kind].self, forKey: .kinds),
            scripts: try values.decode([String].self, forKey: .scripts),
            styles: try values.decode(String.self, forKey: .styles).split(separator: " ").compactMap(FontStyleKey.init),
            license: try values.decode(FontLicense.self, forKey: .license), designer: try values.decode(String.self, forKey: .designer)
        )
        guard !styles.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .styles, in: values, debugDescription: "\(name) has no style")
        }
    }

    package init(name: String, kinds: [Kind], scripts: [String], styles: [FontStyleKey], license: FontLicense, designer: String) {
        self.name = name
        self.kinds = kinds
        self.scripts = scripts
        self.styles = styles
        self.license = license
        self.designer = designer
    }

    /// The upright weights, lightest first; the slanted ones of a family that
    /// has no other.
    package var weights: [FontStyleKey] {
        let upright = styles.filter { !$0.isItalic }.sorted()
        return upright.isEmpty ? styles.sorted() : upright
    }

    /// The styles typed text has: the regular, or the weight nearest it, the
    /// bold, and the italic of each. They are what getting a family brings.
    package var typed: [FontStyleKey] {
        let regular = weights.min { abs($0.weight - 400) < abs($1.weight - 400) }!.weight
        let bold = weights.map(\.weight).filter { $0 >= 600 && $0 > regular }.min { abs($0 - 700) < abs($1 - 700) }
        return styles.filter { $0.weight == regular || $0.weight == bold }.sorted()
    }
}

/// Google's families, the most used first, and the scripts they cover. Made
/// by `Tools/fonts/list`, so looking through it asks no one for anything.
package struct GoogleFontList: Decodable, Sendable {
    package struct Script: Decodable, Sendable {
        package let name: String
        /// Words to show a font of it with.
        package let sample: String
        /// The letters a preview of it has: the sample's and the alphabet.
        package let letters: String
    }

    /// The day of the `google/fonts` commit it was made from.
    package let day: String
    package let scripts: [String: Script]
    package let families: [GoogleFont]
}

/// Google's side of a font: its CSS API, which needs no key and names the
/// files, and the files themselves
/// (https://developers.google.com/fonts/docs/css2). What is asked for is a
/// family's name, its styles and, for a preview, a fixed set of letters:
/// never words a person typed.
///
/// A client the API doesn't know as a browser is given whole TrueType files,
/// one to a style.
package struct GoogleFonts: Sendable {
    /// Fetches an address, giving up on a reply past `limit` bytes, and says
    /// how far it has got, 0 to 1. A test hands over a stand-in.
    package typealias Fetch = @Sendable (_ address: URL, _ limit: Int, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Data

    private let fetch: Fetch

    package init(fetch: @escaping Fetch) { self.fetch = fetch }

    /// Over the network, by `FontConnection`.
    package init() { self.init(fetch: Self.network()) }

    package static func network() -> Fetch {
        let connection = FontConnection()
        return { try await connection.fetch($0, limit: $1, progress: $2) }
    }

    static let sheetLimit = 256 << 10
    /// A preview is a few letters.
    static let previewLimit = 2 << 20

    /// The files of `styles`, whole.
    package func files(
        of family: String, _ styles: [FontStyleKey], progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws -> [FontStyleKey: Data] {
        let addresses = try await addresses(of: family, styles, letters: nil)
        guard Set(styles).isSubset(of: addresses.keys) else { throw FontFault.refused }
        let share = Shares(count: styles.count, report: progress)
        return try await withThrowingTaskGroup(of: (FontStyleKey, Data).self) { group in
            for (index, style) in styles.enumerated() {
                let address = addresses[style]!
                group.addTask { (style, try await fetch(address, FontFile.limit) { share.reached($0, of: index) }) }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// One style with `letters` alone, a few kilobytes, to be drawn with and
    /// not kept.
    package func preview(of family: String, _ style: FontStyleKey, letters: String) async throws -> PreviewFont {
        guard let address = try await addresses(of: family, [style], letters: letters)[style] else { throw FontFault.refused }
        return try await PreviewFont.read(fetch(address, Self.previewLimit) { _ in })
    }

    /// Where the API says each style's file is.
    private func addresses(of family: String, _ styles: [FontStyleKey], letters: String?) async throws -> [FontStyleKey: URL] {
        let sheet = try await fetch(Self.sheet(of: family, styles, letters: letters), Self.sheetLimit) { _ in }
        return Self.addresses(in: String(decoding: sheet, as: UTF8.self))
    }

    /// The API's address for `styles` of a family: its axes in the order it
    /// wants them, and every value in order.
    static func sheet(of family: String, _ styles: [FontStyleKey], letters: String?) -> URL {
        let hasItalic = styles.contains(where: \.isItalic)
        let values = styles.sorted { ($0.isItalic ? 1 : 0, $0.weight) < ($1.isItalic ? 1 : 0, $1.weight) }
            .map { hasItalic ? "\($0.isItalic ? 1 : 0),\($0.weight)" : "\($0.weight)" }
        var query = "family=\(encoded(family)):\(hasItalic ? "ital,wght" : "wght")@\(values.joined(separator: ";"))"
        if let letters {
            // Each letter once, in one order, so the same preview is always
            // the same request.
            let set = Set(letters.unicodeScalars.filter { !$0.properties.isWhitespace }).sorted { $0.value < $1.value }
            query += "&text=\(encoded(String(String.UnicodeScalarView(set))))"
        }
        var address = URLComponents()
        address.scheme = "https"
        address.host = "fonts.googleapis.com"
        address.path = "/css2"
        address.percentEncodedQuery = query
        return address.url!
    }

    private static func encoded(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))) ?? ""
    }

    /// The files a sheet names, by style. A block that isn't a TrueType file
    /// of Google's is passed over.
    static func addresses(in sheet: String) -> [FontStyleKey: URL] {
        var found: [FontStyleKey: URL] = [:]
        for block in sheet.split(separator: "@font-face") {
            guard let slant = block.firstMatch(of: #/font-style:\s*(\w+)/#)?.output.1,
                  let weight = block.firstMatch(of: #/font-weight:\s*(\d+)/#).flatMap({ Int($0.output.1) }),
                  let link = block.firstMatch(of: #/url\(["']?([^)"']+)["']?\)\s*format\(["']truetype["']\)/#)?.output.1,
                  let address = URL(string: String(link)), isGoogles(address)
            else { continue }
            found[FontStyleKey(weight: weight, isItalic: slant == "italic")] = address
        }
        return found
    }

    /// The two hosts anything here is asked of, over https.
    static func isGoogles(_ address: URL) -> Bool {
        address.scheme == "https" && ["fonts.googleapis.com", "fonts.gstatic.com"].contains(address.host()) && address.port == nil && address.user == nil
    }

    /// How far several files have got, as one number.
    private final class Shares: @unchecked Sendable {
        private let lock = NSLock()
        private var reached: [Double]
        private let report: @Sendable (Double) -> Void

        init(count: Int, report: @escaping @Sendable (Double) -> Void) {
            reached = Array(repeating: 0, count: count)
            self.report = report
        }

        func reached(_ fraction: Double, of index: Int) {
            let whole = lock.withLock {
                reached[index] = max(reached[index], fraction)
                return reached.reduce(0, +) / Double(reached.count)
            }
            report(whole)
        }
    }
}
