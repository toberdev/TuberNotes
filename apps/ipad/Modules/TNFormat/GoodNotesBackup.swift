import Foundation

/// GoodNotes' backup of everything: one zip of a `.goodnotes` file for each
/// notebook, in folders as GoodNotes has them, and `.goodnotesmeta`, which
/// says how each folder looks (`Docs/GoodNotes.md`, *A backup*). A zip of
/// `.goodnotes` files made any other way reads the same.
package struct GoodNotesBackup: Sendable {
    package struct Notebook: Sendable {
        /// The folders it is in, from the outermost.
        package let folders: [String]
        package let name: String
        package let byteCount: Int
        fileprivate let entry: ZipReader.Entry
    }

    /// What GoodNotes calls a folder's color, or its six hexadecimal digits
    /// after a `#`, and its symbol.
    package struct FolderLook: Sendable, Equatable {
        package let color: String
        package let symbol: String

        package init(color: String, symbol: String) {
            self.color = color
            self.symbol = symbol
        }
    }

    package let notebooks: [Notebook]
    /// What the notebooks come to.
    package var byteCount: Int { notebooks.reduce(0) { $0 + $1.byteCount } }
    /// By the folder's names, from the outermost.
    package let looks: [[String]: FolderLook]
    private let zip: ZipReader

    /// The most one notebook may be. It is in memory while it is read.
    private static let maxNotebookBytes = 1024 * 1024 * 1024
    package static let fileExtension = "goodnotes"
    private static let extensionWithDot = "." + fileExtension

    package init(_ source: ByteSource) throws(GoodNotesFault) {
        let zip: ZipReader
        do { zip = try ZipReader(source) } catch {
            switch error {
            case .notZip: throw .notBackup
            case .damaged: throw .damaged("directory")
            }
        }
        self.zip = zip
        notebooks = zip.entries.compactMap { entry in
            let parts = entry.name.split(separator: "/").map(String.init)
            // A Mac adds a folder of its own, and files that start with a dot.
            guard let file = parts.last, parts.first != "__MACOSX", !file.hasPrefix("."),
                  file.lowercased().hasSuffix(Self.extensionWithDot) else { return nil }
            return Notebook(
                folders: Array(parts.dropLast()), name: String(file.dropLast(Self.extensionWithDot.count)),
                byteCount: entry.size, entry: entry
            )
        }
        guard !notebooks.isEmpty else { throw .notBackup }
        // How the folders look is worth having and not worth refusing for.
        let meta = zip.entries.first { $0.name == ".goodnotesmeta" }
            .flatMap { try? GoodNotesArchive.read($0, of: zip, atMost: 16 * 1024 * 1024) }
            .flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
        looks = Dictionary((meta?.items ?? []).map { item in
            (item.path.split(separator: "/").map(String.init), FolderLook(color: item.color ?? "", symbol: item.symbol ?? ""))
        }, uniquingKeysWith: { $1 })
    }

    /// The notebook's `.goodnotes` file.
    package func read(_ notebook: Notebook) throws(GoodNotesFault) -> Data {
        try GoodNotesArchive.read(notebook.entry, of: zip, atMost: Self.maxNotebookBytes)
    }

    fileprivate struct Meta: Codable {
        struct Item: Codable {
            let path: String
            let color: String?
            let symbol: String?
        }

        var compatibilityVersion: Int?
        let items: [Item]
    }
}

/// GoodNotes' backup of everything being written, a notebook at a time.
package final class GoodNotesBackupWriter {
    private let zip: ZipWriter
    private var folders: [GoodNotesBackup.Meta.Item] = []
    private var taken: Set<String> = []

    package init(to sink: ByteSink) {
        zip = ZipWriter(sink)
    }

    /// `path` is the names of the folders it is in and its own.
    package func add(folder path: [String], look: GoodNotesBackup.FolderLook) {
        folders.append(.init(path: Self.joined(path), color: look.color, symbol: look.symbol))
    }

    /// Begins the notebook at `path`. It is in the backup once `end` is
    /// called, and `abandon` takes it out again.
    package func begin(_ path: [String], isWhiteboard: Bool) throws -> GoodNotesWriter {
        let whole = Self.joined(path)
        // Two names that differ in case alone are one file on a Mac.
        let free = sequence(first: 1) { $0 + 1 }.lazy.map { $0 == 1 ? whole : "\(whole) \($0)" }.first { !self.taken.contains($0.lowercased()) } ?? whole
        taken.insert(free.lowercased())
        try zip.begin("\(free).\(GoodNotesBackup.fileExtension)")
        return GoodNotesWriter(named: path.last ?? "", isWhiteboard: isWhiteboard, in: ZipWriter(in: zip))
    }

    package func end() throws { try zip.end() }
    package func abandon() throws { try zip.abandon() }

    package func finish() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try zip.add(encoder.encode(GoodNotesBackup.Meta(compatibilityVersion: 1, items: folders)), named: ".goodnotesmeta")
        try zip.finish()
    }

    /// Names with accents are written one way, whatever way they were typed.
    private static func joined(_ path: [String]) -> String { path.joined(separator: "/").precomposedStringWithCanonicalMapping }
}
