import Foundation
import TNCore
import TNFormat
import TNModel

/// Which picture of a notebook a cover is: the day's or the night's, and
/// whether that is the notebook's own choice rather than the setting's, so a
/// cover kept under one is never taken for the other when the setting changes.
package struct CoverKey: Hashable, Sendable {
    package let notebook: NotebookID
    package let appearance: PageAppearance
    package let own: Bool
}

/// What a cover is a picture of: the notebook's last save, and with it, for a
/// whiteboard, where its board was last looked at.
package struct CoverStamp: Equatable, Sendable {
    package let saved: UInt64
    package let version: UInt64
}

/// The covers kept on this iPad between one launch and the next, so Home
/// opens on them and draws only what changed. Each can be made again from its
/// notebook, so they are among the app's caches and never in the library, and
/// the system may take them (`Docs/Contract.md`, *A cover is kept*).
///
/// Cache: covers by `CoverKey`, one file each, the last one drawn. Owner: this
/// actor, one for the library. Bound: `bound` bytes on the disk. Evictor:
/// `keep`, the notebook changed longest ago first; `sweep`, for what left the
/// library or was locked; and `forgetAll`.
package actor CoverStore {
    /// About a thousand, by day and by night together.
    package static let bound = 64 * 1024 * 1024
    /// Raised when a page is drawn otherwise than it was, which has every
    /// cover drawn again.
    static let edition = 1

    private struct Entry {
        let stamp: CoverStamp
        let bytes: Int
    }

    private let folder: URL
    private let files: any PackageFileSystem
    private let limit: Int
    /// What the folder holds, or nil until it has been looked in. The names
    /// say all of it, so nothing is opened to find out.
    private var held: [CoverKey: Entry]?
    /// Whose covers may be kept: what the library was last read to hold and
    /// not lock. None before it has been read.
    private var allowed: Set<NotebookID> = []

    package init(folder: URL, fileSystem: any PackageFileSystem = PosixFileSystem(), limit: Int = CoverStore.bound) {
        self.folder = folder
        files = fileSystem
        self.limit = limit
    }

    // MARK: Names

    private static func name(of key: CoverKey, _ entry: Entry) -> String {
        "\(edition)_\(key.notebook.raw.uuidString)_\(entry.stamp.saved)_\(entry.stamp.version)_\(key.appearance == .dark ? "dark" : "light")_\(key.own ? "own" : "set")_\(entry.bytes).jpg"
    }

    /// Nil for another edition's, and for what a write cut short left.
    private static func parse(_ name: String) -> (CoverKey, Entry)? {
        guard name.hasSuffix(".jpg") else { return nil }
        let parts = name.dropLast(4).split(separator: "_").map(String.init)
        guard parts.count == 7, Int(parts[0]) == edition, let id = UUID(uuidString: parts[1]),
              let saved = UInt64(parts[2]), let version = UInt64(parts[3]), ["dark", "light"].contains(parts[4]),
              ["own", "set"].contains(parts[5]), let bytes = Int(parts[6]) else { return nil }
        return (
            CoverKey(notebook: NotebookID(raw: id), appearance: parts[4] == "dark" ? .dark : .light, own: parts[5] == "own"),
            Entry(stamp: CoverStamp(saved: saved, version: version), bytes: bytes)
        )
    }

    private func file(_ key: CoverKey, _ entry: Entry) -> URL { folder.appendingPathComponent(Self.name(of: key, entry)) }

    private func look() -> [CoverKey: Entry] {
        if let held { return held }
        var found: [CoverKey: Entry] = [:]
        for name in (try? files.list(folder)) ?? [] {
            guard let (key, entry) = Self.parse(name) else {
                try? files.remove(folder.appendingPathComponent(name))
                continue
            }
            // Of two, which a write cut short leaves, the later save's.
            if let other = found[key] {
                let isLater = entry.stamp.saved >= other.stamp.saved
                try? files.remove(file(key, isLater ? other : entry))
                guard isLater else { continue }
            }
            found[key] = entry
        }
        held = found
        return found
    }

    // MARK: Asking

    /// The cover kept of `notebook` as it was saved at `saved`, in its own
    /// appearance or else in `followed`, or nil.
    func kept(of notebook: NotebookID, savedAt saved: UInt64, following followed: PageAppearance) -> (key: CoverKey, stamp: CoverStamp, data: Data)? {
        let held = look()
        for key in CoverKey.candidates(notebook, following: followed) {
            guard let entry = held[key], entry.stamp.saved == saved else { continue }
            guard let data = try? files.readMapped(file(key, entry)) else {
                // The system took it.
                self.held?[key] = nil
                continue
            }
            return (key, entry.stamp, data)
        }
        return nil
    }

    func holds(_ notebook: NotebookID, savedAt saved: UInt64, following followed: PageAppearance) -> Bool {
        let held = look()
        return CoverKey.candidates(notebook, following: followed).contains { held[$0]?.stamp.saved == saved }
    }

    // MARK: Keeping

    func keep(_ data: Data, _ stamp: CoverStamp, for key: CoverKey) {
        guard allowed.contains(key.notebook), data.count <= limit else { return }
        var held = look()
        let entry = Entry(stamp: stamp, bytes: data.count)
        if let old = held[key], old.stamp != stamp || old.bytes != entry.bytes { discard(key, old, from: &held) }
        do {
            try files.createDirectory(folder)
            try files.writeAtomically(data, to: file(key, entry), syncing: nil)
            held[key] = entry
        } catch {
            TNLog.event(.library, "a cover wasn't kept: \(error)")
        }
        var bytes = held.values.reduce(0) { $0 + $1.bytes }
        if bytes > limit {
            for (key, entry) in held.sorted(by: { $0.value.stamp.saved < $1.value.stamp.saved }) where bytes > limit {
                discard(key, entry, from: &held)
                bytes -= entry.bytes
            }
        }
        self.held = held
    }

    /// Only covers of `allowed` are kept from here on: the others' go.
    func sweep(keeping allowed: Set<NotebookID>) {
        self.allowed = allowed
        drop { !allowed.contains($0) }
    }

    /// `notebooks` were locked: nothing of them is kept, nor will be until the
    /// library says otherwise.
    func forget(_ notebooks: Set<NotebookID>) {
        allowed.subtract(notebooks)
        drop { notebooks.contains($0) }
    }

    func forgetAll() { drop { _ in true } }

    private func drop(_ isGone: (NotebookID) -> Bool) {
        var held = look()
        for (key, entry) in held where isGone(key.notebook) { discard(key, entry, from: &held) }
        self.held = held
    }

    private func discard(_ key: CoverKey, _ entry: Entry, from held: inout [CoverKey: Entry]) {
        try? files.remove(file(key, entry))
        held[key] = nil
    }

    #if DEBUG
    /// How many are kept, and in how many bytes.
    package var sizeForTesting: (count: Int, bytes: Int) { (look().count, look().values.reduce(0) { $0 + $1.bytes }) }
    #endif
}

extension CoverKey {
    /// Where a cover of `notebook` may be, given what the setting comes to: in
    /// the appearance the notebook has of its own, whichever that is, or in
    /// that one.
    static func candidates(_ notebook: NotebookID, following followed: PageAppearance) -> [CoverKey] {
        [CoverKey(notebook: notebook, appearance: followed, own: false)] + PageAppearance.allCases.map { CoverKey(notebook: notebook, appearance: $0, own: true) }
    }
}
