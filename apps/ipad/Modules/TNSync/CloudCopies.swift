import Foundation
import TNFormat
import TNLibrary
import TNModel

/// A PDF of each notebook, in folders like the library's, for reading
/// without TuberNotes. They only ever go out: a change to one changes
/// nothing here.
extension CloudEngine {
    struct Copy: Codable, Equatable {
        let path: String
        let saved: Date
    }

    static let copiesFolder = "PDF"

    /// Writes the copies that are out of date, moves those whose notebook
    /// moved, and removes those whose notebook left the library or was
    /// locked: the folder is there to look through in Files. An encrypted
    /// folder gets none: a PDF there could be read by anyone who can read the
    /// folder.
    package func writeCopies(_ render: @Sendable (NotebookID) async -> Data?) async throws {
        guard !isEncrypted else { return }
        var held = await copies()
        var taken = Set<String>()
        var wanted: [NotebookID: Copy] = [:]
        for item in try await library.listTree(under: "") {
            guard let id = item.notebookID, !item.isLocked else { continue }
            wanted[id] = Copy(path: Self.path(for: item.relativePath, taken: &taken), saved: item.modifiedAt)
        }
        for (key, copy) in held where !wanted.contains(where: { $0.key.raw.uuidString == key }) {
            if !taken.contains(copy.path) { try await storage.delete(copy.path) }
            held[key] = nil
            try await keep(held)
        }
        for (id, copy) in wanted.sorted(by: { $0.value.path < $1.value.path }) where held[id.raw.uuidString] != copy {
            try Task.checkCancellation()
            // One that does not draw keeps the copy it had.
            guard let data = await render(id) else { continue }
            try await storage.write(data, to: copy.path)
            if let old = held[id.raw.uuidString], !taken.contains(old.path) { try await storage.delete(old.path) }
            held[id.raw.uuidString] = copy
            try await keep(held)
        }
    }

    /// Takes away the copies this iPad put there. A folder that is encrypted
    /// may hold none, or the notebooks would still be there to read.
    func removeCopies() async throws {
        var held = await copies()
        for (key, copy) in held {
            try await storage.delete(copy.path)
            held[key] = nil
            try await keep(held)
        }
    }

    private func copies() async -> [String: Copy] {
        await library.space.cloudNote("\(service).copies").flatMap { try? JSONDecoder().decode([String: Copy].self, from: $0) } ?? [:]
    }

    private func keep(_ copies: [String: Copy]) async throws {
        try await library.space.setCloudNote("\(service).copies", try JSONEncoder().encode(copies))
    }

    /// The library's path without what some service will not have in a name.
    static func path(for item: String, taken: inout Set<String>) -> String {
        let names = item.split(separator: "/").map { name in
            var name = String(name.map { "\"*:<>?\\|#%".contains($0) || $0.asciiValue.map { $0 < 32 } == true ? "-" : $0 })
            while name.hasSuffix(".") || name.hasSuffix(" ") { name.removeLast() }
            return name.isEmpty ? "-" : name
        }
        var path = ([copiesFolder] + names).joined(separator: "/")
        let suffix = ".\(LibraryStore.notebookExtension)"
        if path.hasSuffix(suffix) { path.removeLast(suffix.count) }
        var free = "\(path).pdf", count = 1
        // Services differ on whether A and a are one name, so here they are.
        while taken.contains(where: { $0.caseInsensitiveCompare(free) == .orderedSame }) {
            free = "\(path) (\(count)).pdf"
            count += 1
        }
        taken.insert(free)
        return free
    }
}
