import CryptoKit
import Foundation

/// A font as Settings installs one for every app: a configuration profile
/// with a `com.apple.font` payload for each of its fonts
/// (https://developer.apple.com/documentation/devicemanagement/font).
///
/// CoreText can't do it: `CTFontManagerErrors.h` says of a font registered
/// for good that it must be in the app's bundle or an on-demand resource, and
/// one the person chose is neither. A profile is the way that is left, and
/// iPadOS makes the person approve it.
package enum FontProfile {
    /// What a browser must be told it is, to hand it to Settings.
    package static let type = "application/x-apple-aspen-config"

    /// What Settings calls it, there and in the list a person removes it from.
    package static func title(of font: String) -> String { "\(font) font" }

    /// The same font makes the same profile, so installing it again replaces
    /// the one there rather than adding another.
    package static func data(for font: String, _ files: [FontFile]) throws -> Data {
        let base = "com.tubernotes.font.\(mark(font))"
        let payloads = files.flatMap(\.singles).map { data -> [String: Any] in
            let id = "\(base).\(mark(data))"
            return [
                "PayloadType": "com.apple.font", "PayloadVersion": 1, "PayloadIdentifier": id, "PayloadUUID": uuid(id),
                "PayloadDisplayName": font, "Font": data,
            ]
        }
        let profile: [String: Any] = [
            "PayloadType": "Configuration", "PayloadVersion": 1, "PayloadIdentifier": base, "PayloadUUID": uuid(base),
            "PayloadDisplayName": title(of: font), "PayloadOrganization": "TuberNotes",
            "PayloadDescription": "Lets the other apps on this iPad use \(font). It holds the font and changes nothing else.",
            "PayloadContent": payloads,
        ]
        return try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
    }

    private static func mark(_ text: String) -> String { mark(Data(text.utf8)) }
    private static func mark(_ data: Data) -> String { SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined() }

    private static func uuid(_ id: String) -> String {
        let bytes = Array(SHA256.hash(data: Data(id.utf8)))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        )).uuidString
    }
}
