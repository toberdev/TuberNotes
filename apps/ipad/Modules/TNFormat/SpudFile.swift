import Foundation
import TNCore
import TNModel

/// A `.spud`: one notebook or whiteboard, whole and still editable, in one
/// file that can be kept anywhere and opened again (`Docs/Format.md`, *A
/// notebook in a file*).
///
/// It is made from a copy of the document as it is now, written into a store
/// in memory under identities of its own, so it holds nothing of the log it
/// came from. Reading one goes the other way: into a store in memory, where
/// everything in it has to read, and only then into the library, as a copy
/// again.
package enum SpudFile {
    package static let fileExtension = "spud"

    /// The version of the space a file was first written at. One is read by
    /// any build that reads that version or a later one.
    static let firstFormat: UInt32 = 5
    /// About how long one pack is.
    private static let packBytes = 4 * 1024 * 1024
    /// The most a file's packs come to. They are held in memory to be read;
    /// an asset is not.
    static let maxPatchBytes = 512 * 1024 * 1024
    private static let maxManifestBytes = 64 * 1024

    static let manifestName = "manifest.json"
    static func packName(_ number: Int) -> String { "packs/\(number).tnpk" }
    static let assetsPrefix = "assets/"

    /// What is read first: what the file is, before anything in it is.
    struct Manifest: Codable, Equatable {
        let formatVersion: UInt32
        let document: NotebookID
        let kind: String
        let name: String
    }

    // MARK: Making one

    /// `document` as `store` holds it, called `name`, or nil when the task
    /// was cancelled first.
    @concurrent
    static func data(of document: NotebookID, named name: String, from store: SpaceStore) async throws(DocumentCopyFault) -> Data? {
        let copy = try await store.wholeCopy(of: document)
        var entries: [(name: String, data: Data)] = []
        do throws(FormatFault) {
            let own = try SpaceStore()
            for step in copy.steps {
                if Task.isCancelled { return nil }
                try await own.write(step, of: copy)
            }
            let scope = copy.id.raw
            try await own.seal(scope, limit: packBytes, repackAt: .max)
            let manifest = Manifest(formatVersion: UInt32(SpaceStore.schema), document: copy.id, kind: copy.index.kind.rawValue, name: name)
            entries.append((manifestName, try Codecs.encode(manifest)))
            for (offset, pack) in try await own.packs(of: scope).enumerated() {
                entries.append((packName(offset + 1), try await own.pack(pack, of: scope)))
            }
        } catch {
            throw .format(error)
        }
        guard entries.reduce(0, { $0 + $1.data.count }) <= maxPatchBytes else { throw .tooBig }
        for (ref, data) in copy.files.sorted(by: { $0.key.fileName < $1.key.fileName }) { entries.append((assetsPrefix + ref.fileName, data)) }
        if Task.isCancelled { return nil }
        guard let data = ZipArchive.stored(entries) else { throw .tooBig }
        return data
    }

    // MARK: Opening one

    /// What a file held, all of it read, ready to be written into a library.
    package struct Opened: Sendable {
        /// As the file says it, which may be no name for an item.
        package let name: String
        package let copy: DocumentCopy
    }

    /// The file read whole, away from any library. The bytes are somebody
    /// else's: one thing in them that is not as this build writes it refuses
    /// the file.
    @concurrent
    package static func open(_ data: Data) async throws(SpudFault) -> Opened {
        let zip: ZipReader
        do { zip = try ZipReader(data) } catch { throw error == .notZip ? .notSpud : .damaged("directory") }
        // The version before anything else: a newer file may hold what this
        // build would call damaged.
        guard let first = zip.entries.first(where: { $0.name == manifestName }) else { throw .notSpud }
        let manifest = try manifest(first, in: zip)
        // Nothing in a file is packed, so what is in it is never more than
        // the file, however many times the directory names one part.
        guard zip.entries.reduce(0, { $0 + $1.size }) <= data.count else { throw .damaged("directory") }

        let store: SpaceStore
        do { store = try SpaceStore() } catch { throw .damaged("\(error)") }
        var packs: [String: Data] = [:]
        var assets: Set<AssetRef> = []
        var names: Set<String> = []
        for entry in zip.entries {
            guard names.insert(entry.name).inserted else { throw .damaged(entry.name) }
            if entry.name == manifestName { continue }
            if entry.name.hasPrefix(assetsPrefix) {
                // The name is only ever read into an identity and a format,
                // and what is written is named from those.
                let fileName = String(entry.name.dropFirst(assetsPrefix.count))
                guard let ref = AssetRef(fileName: fileName), ref.fileName == fileName else { throw .damaged(entry.name) }
                guard entry.size <= AssetBounds.maxBytes else { throw .tooBig(entry.name) }
                let bytes = try stored(entry, in: zip)
                do { try await store.writeAsset(bytes, ref, of: manifest.document) } catch { throw .damaged(entry.name) }
                assets.insert(ref)
            } else {
                packs[entry.name] = try stored(entry, in: zip)
            }
        }
        guard packs.values.reduce(0, { $0 + $1.count }) <= maxPatchBytes else { throw .tooBig("packs") }
        for number in 0..<packs.count {
            let name = packName(number + 1)
            guard let pack = packs[name] else { throw .damaged(packs.keys.sorted().first { !isPackName($0, of: packs.count) } ?? name) }
            do { try await store.ingest([pack]) } catch { throw .damaged(name) }
        }

        do {
            guard try await store.packs(of: manifest.document.raw).count == packs.count,
                  try await store.document(manifest.document)?.rawValue == manifest.kind else { throw SpudFault.damaged(manifestName) }
        } catch let fault as SpudFault { throw fault } catch { throw .damaged(manifestName) }
        let copy: DocumentCopy
        do { copy = try await store.wholeCopy(of: manifest.document) } catch {
            switch error {
            case .page(let number): throw .damaged("page \(number)")
            case .recording: throw .damaged("recording")
            case .tooBig, .format: throw .damaged("index")
            }
        }
        guard Set(copy.files.keys) == assets else { throw .damaged("assets") }
        guard (Date.distantPast ... .distantFuture).contains(copy.index.createdAt) else { throw .damaged("index") }
        guard copy.recordings.allSatisfy(\.isInTime) else { throw .damaged("recording") }
        return Opened(name: manifest.name, copy: copy)
    }

    private static func isPackName(_ name: String, of count: Int) -> Bool { (1...count).contains { packName($0) == name } }

    private static func manifest(_ entry: ZipReader.Entry, in zip: ZipReader) throws(SpudFault) -> Manifest {
        guard entry.size <= maxManifestBytes else { throw .damaged(manifestName) }
        let bytes = try stored(entry, in: zip)
        do throws(FormatFault) {
            guard let version = try Codecs.topLevelObject(of: bytes)["formatVersion"] as? UInt32 else { throw .missingKey("formatVersion") }
            if version > UInt32(SpaceStore.schema) { throw .newerFormat(found: version) }
            if version < firstFormat { throw .olderFormat(found: version) }
            return try Codecs.decodeStrict(Manifest.self, from: bytes)
        } catch {
            if case .newerFormat = error { throw .newer }
            throw .damaged(manifestName)
        }
    }

    /// An entry's bytes, stored as they are and as the zip's checksum says.
    private static func stored(_ entry: ZipReader.Entry, in zip: ZipReader) throws(SpudFault) -> Data {
        guard entry.method == 0, entry.packed == entry.size, let bytes = zip.packed(entry), ZipArchive.checksum(bytes) == entry.checksum else {
            throw .damaged(entry.name)
        }
        return bytes
    }
}

/// Why a `.spud` was refused. A person reads these, after "That notebook
/// couldn't be imported" (`Docs/Writing.md`).
package enum SpudFault: Error, Sendable, Equatable, CustomStringConvertible {
    /// Not a zip, or a zip of something else.
    case notSpud
    case newer
    /// The part named is not as it was written.
    case damaged(String)
    case tooBig(String)

    package var description: String {
        switch self {
        case .notSpud: "It isn't a TuberNotes file, or part of it is missing."
        case .newer: "It was made by a newer TuberNotes. Update the app to open it."
        // The name is the file's to say, and can be any length.
        case .damaged(let part): "The file is damaged (\(part.prefix(60))). Export it again."
        case .tooBig(let part): "\(part.prefix(60)) is too big."
        }
    }
}

private extension DocumentCopy.Index {
    var kind: DocumentKind {
        switch self {
        case .notebook: .notebook
        case .whiteboard: .whiteboard
        }
    }
}

private extension Recording {
    /// Whether every time in it is one a clock gives, so that adding them up
    /// is safe.
    var isInTime: Bool {
        let times = PageStack.times
        var length: Int64 = 0
        for stretch in stretches {
            guard times.contains(stretch.start), times.contains(Int64(stretch.length)) else { return false }
            length += Int64(stretch.length)
            guard times.contains(length) else { return false }
        }
        return transcript?.lines.allSatisfy { times.contains(Int64($0.start)) && times.contains(Int64($0.end)) } ?? true
    }
}
