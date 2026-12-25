import Foundation
import TNFormat
import TNModel

/// Where things are in the folder (`Docs/Cloud.md`). Every file but the
/// first is written by the one iPad its path names.
enum CloudPath {
    /// What the folder is, and its key when it is encrypted. Never sealed.
    static let about = "TuberNotes.json"
    static let devices = "Devices"

    static func head(_ device: UUID) -> String { "\(devices)/\(device.uuidString)" }
    static func notes(_ device: UUID) -> String { "Notes/\(device.uuidString)" }
    static func files(_ device: UUID) -> String { "Files/\(device.uuidString)" }

    static func pack(_ pack: PackID, of scope: UUID, on device: UUID) -> String {
        "\(notes(device))/\(scope.uuidString).\(pack.text)"
    }

    static func asset(_ name: String, of document: UUID, on device: UUID) -> String {
        "\(files(device))/\(document.uuidString).\(name)"
    }
}

extension PackID {
    var text: String { "\(writer.uuidString).\(first).\(count)" }

    init?(text: String) {
        let parts = text.split(separator: ".")
        guard parts.count == 3, let writer = UUID.canonical(String(parts[0])),
              let first = UInt64(parts[1]), let count = UInt64(parts[2]), first > 0, count > 0,
              first <= UInt64(Int64.max), count <= UInt64(Int64.max)
        else { return nil }
        self.init(writer: writer, first: first, count: count)
    }
}

/// `TuberNotes.json`.
struct FolderAbout: Codable, Equatable, CloudFormat {
    static let currentFormat = 1

    var format = currentFormat
    /// Absent in a folder that is not encrypted.
    var key: LockedKey?
}

/// One scope as an iPad's head lists it: what the iPad held of it, the packs
/// it put in the folder, and the assets with their SHA-256.
struct ScopeHead: Codable, Sendable, Equatable {
    var version: [String: UInt64] = [:]
    var packs: [String] = []
    var assets: [String: String] = [:]

    var writers: [UUID: UInt64] {
        version.reduce(into: [:]) { held, entry in if let writer = UUID.canonical(entry.key) { held[writer] = entry.value } }
    }

    var packIDs: [PackID] { packs.compactMap(PackID.init(text:)) }
}

/// What one iPad has in the folder. It is written after everything it names
/// and read before any of it, so a backup cut short is the one before it.
///
/// Its format is the library's own version, so one from a later app, whose
/// patches may hold what this build has no way to read, is refused before
/// any of them is fetched.
struct DeviceHead: Codable, Sendable, Equatable, CloudFormat {
    static var currentFormat: Int { SpaceStore.schema }

    /// A document deleted for good, still in the folder until then.
    struct Kept: Codable, Sendable, Equatable {
        let name: String
        let until: Date
        let scope: ScopeHead
    }

    var format = currentFormat
    let device: UUID
    var name: String
    var updated: Date
    /// The library's own scope, which `scopes` lists like any other.
    var root: UUID
    /// Whether the iPad takes changes from the folder too.
    var syncs: Bool
    var scopes: [String: ScopeHead] = [:]
    var kept: [String: Kept] = [:]
    /// This iPad's own settings, which a sync leaves alone and a restore
    /// brings back: each one's key and its JSON.
    var ownSettings: [String: Data] = [:]

    func scope(_ id: UUID) -> ScopeHead? { scopes[id.uuidString] }

    /// Every file it names but itself.
    var paths: Set<String> {
        var paths = Set<String>()
        for (scope, held) in Array(scopes) + kept.map({ ($0.key, $0.value.scope) }) {
            guard let scope = UUID.canonical(scope) else { continue }
            for pack in held.packIDs { paths.insert(CloudPath.pack(pack, of: scope, on: device)) }
            for name in held.assets.keys { paths.insert(CloudPath.asset(name, of: scope, on: device)) }
        }
        return paths
    }
}

/// A file that says which build could write it.
protocol CloudFormat: Codable {
    static var currentFormat: Int { get }
}

/// Read version first, so a newer file refuses by its number.
private struct FormatOnly: Decodable { let format: Int }

enum CloudCoding {
    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func decode<T: CloudFormat>(_ type: T.Type, _ data: Data, from path: String) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let format = try? decoder.decode(FormatOnly.self, from: data).format else { throw CloudFault.damaged(path) }
        guard format <= T.currentFormat else { throw CloudFault.newerApp }
        guard let value = try? decoder.decode(type, from: data) else { throw CloudFault.damaged(path) }
        return value
    }
}
