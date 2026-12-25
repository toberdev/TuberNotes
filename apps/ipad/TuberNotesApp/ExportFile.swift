import Foundation
import SwiftUI
import TNFormat
import UniformTypeIdentifiers

/// A file written a part at a time because it can't be made in memory: a whole
/// library's export, which is as big as everything a person has written, and
/// the PDF a PowerPoint deck or a Word document becomes on its way into a
/// notebook. It is temporary: gone when it is discarded, or once nothing holds
/// this, or the next time the app starts if it ended first
/// (`Docs/Contract.md`, *The library goes out as GoodNotes backs its own up*).
final class ExportFile: Sendable {
    let url: URL
    private let handle: FileHandle

    private static let folder = URL.temporaryDirectory.appending(path: "Export", directoryHint: .isDirectory)

    init(named name: String) throws {
        let own = Self.folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        url = own.appending(path: name)
        // Closed to anyone while the iPad is locked before it is first
        // unlocked, as the library is, and open after: an export goes on when
        // the screen locks.
        guard FileManager.default.createFile(
            atPath: url.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        ) else { throw CocoaError(.fileWriteUnknown) }
        handle = try FileHandle(forUpdating: url)
    }

    /// Where its bytes come in, each at the end but for what is put over
    /// bytes already there. One writer at a time.
    var sink: ByteSink {
        ByteSink(
            append: { [handle] data in try handle.write(contentsOf: data) },
            overwrite: { [handle] offset, data in
                try handle.seek(toOffset: UInt64(offset))
                try handle.write(contentsOf: data)
                try handle.seekToEnd()
            },
            truncate: { [handle] length in try handle.truncate(atOffset: UInt64(length)) }
        )
    }

    /// How big it is.
    var byteCount: Int { (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }

    /// Takes away what an export left when the app ended before it did. Once
    /// a launch, so never one being written now.
    static func clear() { _ = leftovers }
    private static let leftovers: Void = { try? FileManager.default.removeItem(at: folder) }()

    /// Whether `error` is the iPad having no more room.
    static func isFull(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, error.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOSPC) { return true }
        return error.underlyingErrors.contains(where: isFull)
    }

    /// Deletes it now. SwiftUI keeps a view's last value after the view has
    /// gone, so a file nobody shows any more can still be held.
    func discard() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    deinit {
        try? handle.close()
        discard()
    }
}

/// A recording's audio on its way to another app, under the name it has here.
/// The file is the notebook's own, and the system hands on a copy of it.
struct SharedAudio: Transferable {
    let audio: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        // A name with a date in it can have a slash, which a file's can't.
        FileRepresentation(exportedContentType: .mpeg4Audio) { SentTransferredFile($0.audio) }
            .suggestedFileName { $0.name.replacingOccurrences(of: "/", with: "-") + ".m4a" }
    }
}
