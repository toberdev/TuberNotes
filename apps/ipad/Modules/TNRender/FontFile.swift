import CoreText
import Foundation

/// Why a font wasn't taken. What a person reads is the app's to say.
package enum FontFault: Error, Equatable, Sendable {
    /// Not a TrueType or OpenType font, or one CoreText can't read.
    case notAFont
    case tooBig
    /// Every style in it is one the app or the iPad has already.
    case alreadyHere(String)
    /// The host was never reached.
    case offline
    /// Google answered, and not with the font.
    case refused
    /// It couldn't be written, for want of room or for anything else.
    case notKept
}

/// One style in a font file, by the names CoreText matches it with.
package struct FontFace: Codable, Hashable, Sendable {
    package let postScriptName: String
    package let family: String
    /// "Bold Italic", as the font calls it.
    package let style: String
    /// How heavy it is, as CoreText has it: 0 for a regular, and 1 the most.
    package let weight: Double
    package let isBold: Bool
    package let isItalic: Bool
}

/// A font file read as the untrusted bytes it is: from a server or from
/// Files, it is checked here before CoreText registers it, and nothing in it
/// is ever run.
package struct FontFile: Sendable {
    package let data: Data
    package let faces: [FontFace]
    /// What the font says of itself: whose it is, and on what terms.
    package let copyright: String?
    package let terms: String?
    package let termsAddress: String?

    /// The largest font Google serves is 25 MB; a Chinese collection with
    /// every weight is under this.
    package static let limit = 64 << 20
    private static let mostFaces = 128
    private static let longestName = 200

    package init(_ data: Data) throws(FontFault) {
        guard data.count <= Self.limit else { throw .tooBig }
        guard !Self.directories(of: data).isEmpty else { throw .notAFont }
        let descriptors = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor] ?? []
        guard !descriptors.isEmpty, descriptors.count <= Self.mostFaces else { throw .notAFont }
        var faces: [FontFace] = []
        for descriptor in descriptors {
            func text(_ key: CFString) -> String { CTFontDescriptorCopyAttribute(descriptor, key) as? String ?? "" }
            let traits = CTFontDescriptorCopyAttribute(descriptor, kCTFontTraitsAttribute) as? [String: Any]
            let symbolic = CTFontSymbolicTraits(rawValue: (traits?[kCTFontSymbolicTrait as String] as? NSNumber)?.uint32Value ?? 0)
            let face = FontFace(
                postScriptName: text(kCTFontNameAttribute), family: text(kCTFontFamilyNameAttribute), style: text(kCTFontStyleNameAttribute),
                weight: (traits?[kCTFontWeightTrait as String] as? NSNumber)?.doubleValue ?? 0,
                isBold: symbolic.contains(.traitBold), isItalic: symbolic.contains(.traitItalic)
            )
            // A name that begins with a dot is one the system hides, so
            // nobody could choose it.
            guard Self.isName(face.postScriptName), Self.isName(face.family) else { throw .notAFont }
            faces.append(face)
        }
        let font = CTFontCreateWithFontDescriptor(descriptors[0], 12, nil)
        guard CTFontGetGlyphCount(font) > 1 else { throw .notAFont }
        func name(_ key: CFString) -> String? {
            (CTFontCopyName(font, key) as String?).map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20_000)) }
                .flatMap { $0.isEmpty ? nil : $0 }
        }
        self.data = data
        self.faces = faces
        copyright = name(kCTFontCopyrightNameKey)
        terms = name(kCTFontLicenseNameKey)
        termsAddress = name(kCTFontLicenseURLNameKey)
    }

    private static func isName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= longestName && !name.hasPrefix(".") && !name.contains(where: \.isNewline)
    }

    // MARK: The file's own structure

    private struct Table {
        let tag: UInt32
        let checksum: UInt32
        let range: Range<Int>
    }

    /// Each font's directory in the file, one or, in a collection, several;
    /// none when the file isn't a font or a table in it runs past its end.
    private static func directories(of data: Data) -> [(version: UInt32, tables: [Table])] {
        func word(_ at: Int) -> UInt32? {
            guard at >= 0, at + 4 <= data.count else { return nil }
            return data[(data.startIndex + at)..<(data.startIndex + at + 4)].reduce(0) { $0 << 8 | UInt32($1) }
        }
        func directory(_ at: Int) -> (version: UInt32, tables: [Table])? {
            // TrueType, OpenType with PostScript outlines, and Apple's own
            // TrueType. A web font is none of the three.
            guard let version = word(at), [0x0001_0000, 0x4F54_544F, 0x7472_7565].contains(version),
                  let count = word(at + 4).map({ Int($0 >> 16) }), (1...512).contains(count) else { return nil }
            var tables: [Table] = []
            for index in 0..<count {
                let entry = at + 12 + 16 * index
                guard let tag = word(entry), let checksum = word(entry + 4), let start = word(entry + 8), let length = word(entry + 12),
                      Int(start) + Int(length) <= data.count else { return nil }
                tables.append(Table(tag: tag, checksum: checksum, range: Int(start)..<(Int(start) + Int(length))))
            }
            return (version, tables)
        }
        guard word(0) == 0x7474_6366 else { return directory(0).map { [$0] } ?? [] }
        guard let count = word(8), (1...UInt32(mostFaces)).contains(count) else { return [] }
        let found = (0..<Int(count)).compactMap { word(12 + 4 * $0).flatMap { directory(Int($0)) } }
        return found.count == Int(count) ? found : []
    }

    /// The file as files of one font each. A collection's fonts share tables,
    /// and a configuration profile takes one font at a time
    /// (`FontProfile`), so each is written out with its own.
    package var singles: [Data] {
        guard data.starts(with: Data("ttcf".utf8)) else { return [data] }
        return Self.directories(of: data).map { version, tables in
            func bytes(_ value: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) } }
            func half(_ value: Int) -> [UInt8] { Array(bytes(UInt32(value)).suffix(2)) }
            let power = Int.bitWidth - 1 - tables.count.leadingZeroBitCount
            var head = Data(bytes(version) + half(tables.count) + half(16 << power) + half(power) + half(16 * tables.count - (16 << power)))
            var body = Data()
            let start = 12 + 16 * tables.count
            for table in tables {
                head.append(contentsOf: bytes(table.tag) + bytes(table.checksum) + bytes(UInt32(start + body.count)) + bytes(UInt32(table.range.count)))
                body.append(data[(data.startIndex + table.range.lowerBound)..<(data.startIndex + table.range.upperBound)])
                body.append(Data(count: (4 - body.count % 4) % 4))
            }
            return head + body
        }
    }
}

/// A font to draw with and not to keep: read from memory, checked as any
/// other, and never registered, so nothing but the view that holds it can
/// use it.
package struct PreviewFont: @unchecked Sendable {
    private let descriptor: CTFontDescriptor
    package let bytes: Int

    @concurrent
    package static func read(_ data: Data) async throws(FontFault) -> PreviewFont {
        let file = try FontFile(data)
        guard let descriptor = (CTFontManagerCreateFontDescriptorsFromData(file.data as CFData) as? [CTFontDescriptor])?.first else { throw .notAFont }
        return PreviewFont(descriptor: descriptor, bytes: data.count)
    }

    private init(descriptor: CTFontDescriptor, bytes: Int) {
        self.descriptor = descriptor
        self.bytes = bytes
    }

    package func font(size: CGFloat) -> CTFont { CTFontCreateWithFontDescriptor(descriptor, size, nil) }

    /// Whether every letter of `text` is in it. One that isn't is drawn in
    /// a face of the system's.
    package func covers(_ text: String) -> Bool {
        let font = font(size: 12)
        return text.unicodeScalars.allSatisfy { letter in
            if letter.properties.isWhitespace || letter.properties.isDefaultIgnorableCodePoint { return true }
            let units = Array(String(letter).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) && glyphs[0] != 0
        }
    }
}
