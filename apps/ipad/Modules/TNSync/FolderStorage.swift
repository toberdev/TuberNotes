import Foundation

/// A folder the person picked in Files: iCloud Drive's, or any other app's
/// that lets one be picked. The system carries it to and from iCloud, on its
/// own time.
///
/// Every touch goes through a file coordinator, so a file iCloud has not
/// brought here yet is fetched by the read, and one it is sending is not
/// changed under it. Those waits are long, so they are not made on the
/// threads Swift's tasks share.
package final class FolderStorage: CloudStorage {
    private let folder: URL
    private let queue = DispatchQueue(label: "com.tubernotes.cloud.folder", qos: .userInitiated)

    /// `folder` is where TuberNotes' own folder goes, or that folder itself
    /// when the person picked it again.
    package init(folder: URL) {
        self.folder = folder.lastPathComponent == "TuberNotes" ? folder : folder.appendingPathComponent("TuberNotes", isDirectory: true)
        picked = folder
    }

    private let picked: URL

    /// What to keep to reach the folder again after a launch.
    package static func bookmark(_ folder: URL) throws -> Data {
        let isScoped = folder.startAccessingSecurityScopedResource()
        defer { if isScoped { folder.stopAccessingSecurityScopedResource() } }
        return try folder.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// The folder, and a new bookmark when the old one has gone stale; `nil`
    /// when it is not there any more.
    package static func resolve(_ bookmark: Data) -> (folder: URL, renewed: Data?)? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale) else { return nil }
        return (url, isStale ? try? Self.bookmark(url) : nil)
    }

    package func list(_ folder: String) async throws -> [CloudFile] {
        try await touching { [self] in
            let url = url(folder)
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey]
            return try reading(url) { url in
                try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)).compactMap { file in
                    // One not brought here yet can be listed as a stand-in,
                    // `.name.icloud`.
                    var name = file.lastPathComponent
                    if name.hasPrefix("."), name.hasSuffix(".icloud") { return CloudFile(name: String(name.dropFirst().dropLast(7)), tag: nil) }
                    guard !name.hasPrefix(".") else { return nil }
                    let values = try? file.resourceValues(forKeys: keys)
                    guard values?.isDirectory != true else { return nil }
                    name = file.lastPathComponent
                    let tag = values?.contentModificationDate.map { "\($0.timeIntervalSinceReferenceDate)/\(values?.fileSize ?? 0)" }
                    return CloudFile(name: name, tag: tag)
                }
            } ?? []
        }
    }

    package func read(_ path: String) async throws -> Data {
        try await touching { [self] in
            guard let data = try reading(url(path), { try Data(contentsOf: $0) }) else { throw CloudFault.missing(path) }
            return data
        }
    }

    package func write(_ data: Data, to path: String) async throws {
        try await touching { [self] in
            let url = url(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try coordinating(.replacing, url) {
                try data.write(to: $0, options: .atomic)
            }
        }
    }

    package func delete(_ path: String) async throws {
        try await touching { [self] in
            let url = url(path)
            do {
                try coordinating(.deleting, url) {
                    try FileManager.default.removeItem(at: $0)
                }
            } catch CocoaError.fileNoSuchFile {}
        }
    }

    private func url(_ path: String) -> URL { path.isEmpty ? folder : folder.appendingPathComponent(path) }

    private func reading<T>(_ url: URL, _ body: (URL) throws -> T) throws -> T? {
        do {
            return try coordinating(.reading, url, body)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile { return nil }
    }

    private enum Access { case reading, replacing, deleting }

    /// A coordinator reports its own failure one way and the work's another.
    private func coordinating<T>(_ access: Access, _ url: URL, _ work: (URL) throws -> T) throws -> T {
        var refused: NSError?
        var result: Result<T, any Error>?
        let coordinator = NSFileCoordinator()
        switch access {
        case .reading: coordinator.coordinate(readingItemAt: url, options: [], error: &refused) { url in result = Result { try work(url) } }
        case .replacing: coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &refused) { url in result = Result { try work(url) } }
        case .deleting: coordinator.coordinate(writingItemAt: url, options: .forDeleting, error: &refused) { url in result = Result { try work(url) } }
        }
        if let result { return try result.get() }
        throw refused ?? CocoaError(.fileReadUnknown)
    }

    private func touching<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        do {
            return try await withCheckedThrowingContinuation { continuation in
                queue.async { [picked] in
                    let isScoped = picked.startAccessingSecurityScopedResource()
                    defer { if isScoped { picked.stopAccessingSecurityScopedResource() } }
                    continuation.resume(with: Result { try work() })
                }
            }
        } catch let error as CloudFault { throw error } catch let error as CocoaError {
            switch error.code {
            case .fileWriteOutOfSpace, .ubiquitousFileNotUploadedDueToQuota: throw CloudFault.full
            case .ubiquitousFileUnavailable, .ubiquitousFileUbiquityServerNotAvailable: throw CloudFault.offline
            case .fileReadNoPermission, .fileWriteNoPermission: throw CloudFault.signedOut
            default: throw CloudFault.refused("the folder: \(error.code.rawValue)")
            }
        }
    }
}
