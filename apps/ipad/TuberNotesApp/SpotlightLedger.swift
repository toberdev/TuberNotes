import Foundation
import TNModel

/// What this iPad's Spotlight was given, so that it is given only what changed.
/// It is among the app's caches and never in the library: without it, or with
/// one of another build's, the index is made again (`Docs/Contract.md`,
/// *Outside the app*).
///
/// A file for each notebook, so a page written on is one small write.
struct SpotlightLedger: Sendable {
    private let folder: URL

    init(folder: URL) { self.folder = folder }

    static let ofTheApp = SpotlightLedger(folder: URL.cachesDirectory.appending(path: "Spotlight", directoryHint: .isDirectory))

    struct Entry: Codable, Equatable, Sendable {
        /// What the notebook was as it was last gone through.
        struct Stamp: Codable, Equatable, Sendable {
            let name: String
            let folder: String
            let modified: Date
            let readPages: Int
            let cards: UInt64
        }

        /// Raised whenever an item is put together otherwise, which puts every
        /// one in again.
        static let edition = 1
        var edition = Entry.edition
        var stamp: Stamp
        /// `SpotlightItem.mark` of each item that is in, by its identifier.
        var items: [String: UInt64]
    }

    private func file(of notebook: NotebookID) -> URL { folder.appending(path: "\(notebook.raw.uuidString).json") }
    private var markFile: URL { folder.appending(path: "mark") }

    private func write(_ data: Data, to file: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    /// The mark the index carries too, or nil when nothing was given to one.
    var mark: String? { (try? Data(contentsOf: markFile)).flatMap { String(data: $0, encoding: .utf8) } }

    /// Forgets everything, and goes with the index that carries `mark`.
    func start(over mark: String?) throws {
        try? FileManager.default.removeItem(at: folder)
        if let mark { try write(Data(mark.utf8), to: markFile) }
    }

    func entry(of notebook: NotebookID) -> Entry? {
        guard let data = try? Data(contentsOf: file(of: notebook)), let entry = try? JSONDecoder().decode(Entry.self, from: data), entry.edition == Entry.edition else { return nil }
        return entry
    }

    func set(_ entry: Entry?, of notebook: NotebookID) throws {
        guard let entry else {
            try? FileManager.default.removeItem(at: file(of: notebook))
            return
        }
        try write(try JSONEncoder().encode(entry), to: file(of: notebook))
    }

    /// Every notebook that has one, readable or not.
    var notebooks: Set<NotebookID> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.compactMap { $0.hasSuffix(".json") ? UUID(uuidString: String($0.dropLast(5))).map(NotebookID.init(raw:)) : nil })
    }
}
