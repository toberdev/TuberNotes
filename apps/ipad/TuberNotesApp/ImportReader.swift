import Foundation
import TNEditor
import TNFormat
import TNRender
import UniformTypeIdentifiers

/// The one file the app target is allowed to read. A document picked from
/// Files arrives as a security-scoped URL that only this process, only now,
/// may open; the bytes go straight to the notebook, which owns every other
/// byte of I/O.
enum ImportReader {
    /// What a `.goodnotes` file is to the system: the type `project.yml`
    /// imports, and whatever the GoodNotes on this iPad calls its own.
    static let goodNotes = UTType.types(tag: goodNotesExtension, tagClass: .filenameExtension, conformingTo: nil)
    private static let goodNotesExtension = "goodnotes"

    /// What New's Import picks and Home takes from another app's drag: the
    /// files that each become a notebook. GoodNotes' backup is not among them
    /// (`Docs/Contract.md`, *GoodNotes' backup comes in as one folder*).
    static let notebooks: [UTType] = [.pdf, EditorViewModel.spud] + office + goodNotes

    /// The font files Add font file takes, and the app opens.
    static let fonts = ["public.truetype-ttf-font", "public.opentype-font", "public.truetype-collection-font"].compactMap { UTType($0) }

    static func isFont(_ url: URL) -> Bool {
        ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased())
    }

    static func isGoodNotes(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == goodNotesExtension
    }

    /// PowerPoint's files, the shows and templates that are decks by another
    /// name among them, and Word's, with its templates and rich text.
    static let office = OfficeProgram.allCases.flatMap(extensions).flatMap { UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil) }

    private static func extensions(of program: OfficeProgram) -> [String] {
        switch program {
        case .powerPoint: ["pptx", "ppsx", "potx", "pptm", "ppsm", "potm", "ppt", "pps", "pot"]
        case .word: ["docx", "dotx", "docm", "dotm", "doc", "dot", "rtf"]
        }
    }

    /// The program of Office's a file is one of, by its name.
    static func program(of url: URL) -> OfficeProgram? {
        OfficeProgram.allCases.first { extensions(of: $0).contains(url.pathExtension.lowercased()) }
    }

    static func isPDF(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    static func isSpud(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == SpudFile.fileExtension
    }

    /// GoodNotes' backup is a zip, and so is one a person made of the
    /// notebooks themselves.
    static func isBackup(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "zip"
    }

    /// The files let go of here by another app. The system takes its own back
    /// as soon as it has handed one over, so each is copied, and the copy goes
    /// once it is read (`letGo`). Nil for one that didn't come. All are asked
    /// for at once, which is only allowed while they are being let go of.
    @MainActor static func copies(of dropped: [NSItemProvider]) -> [AsyncStream<URL?>] {
        dropped.map { item in
            AsyncStream { copy in
                guard let type = item.registeredTypeIdentifiers.first(where: { id in notebooks.contains { UTType(id)?.conforms(to: $0) == true } }) else {
                    return copy.finish()
                }
                item.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                    copy.yield(url.flatMap(Self.copy))
                    copy.finish()
                }
            }
        }
    }

    private static let dropped = URL.temporaryDirectory.appending(path: "Dropped", directoryHint: .isDirectory)

    private static func copy(_ url: URL) -> URL? {
        let own = dropped.appending(path: UUID().uuidString, directoryHint: .isDirectory), copy = own.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch { return nil }
    }

    /// `url` is read, or is not going to be. What another app shares to this one
    /// is a copy the system leaves in our own Inbox, and what it drops here is
    /// one we made: nothing else would take either away.
    static func letGo(of url: URL) {
        let own = url.deletingLastPathComponent()
        if own.deletingLastPathComponent().standardizedFileURL == dropped.standardizedFileURL {
            try? FileManager.default.removeItem(at: own)
        } else if isInInbox(url) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A backup, open to be read a part at a time: it can be bigger than the
    /// iPad's memory. The file is held open, and a copy another app left is
    /// deleted, once nothing reads it anymore.
    static func open(backup url: URL) throws -> ByteSource {
        let file = try OpenFile(url)
        return ByteSource(count: file.count) { offset, length in file.read(offset, length) }
    }

    /// Whether the iPad has room for another `bytes`.
    static func hasRoom(for bytes: Int) -> Bool {
        let room = try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        return room.map { $0 > Int64(bytes) } ?? true
    }

    private final class OpenFile: Sendable {
        let count: Int
        private let url: URL
        private let isScoped: Bool
        private let handle: FileHandle

        init(_ url: URL) throws {
            self.url = url
            let scoped = url.startAccessingSecurityScopedResource()
            do {
                handle = try FileHandle(forReadingFrom: url)
                count = Int(try handle.seekToEnd())
            } catch {
                if scoped { url.stopAccessingSecurityScopedResource() }
                throw error
            }
            isScoped = scoped
        }

        /// By its place rather than the handle's, so two reads never mix.
        func read(_ offset: Int, _ length: Int) -> Data? {
            var data = Data(count: length)
            let isWhole = data.withUnsafeMutableBytes { bytes in
                var done = 0
                while done < length {
                    let got = pread(handle.fileDescriptor, bytes.baseAddress! + done, length - done, off_t(offset + done))
                    if got < 0, errno == EINTR { continue }
                    guard got > 0 else { return false }
                    done += got
                }
                return true
            }
            return isWhole ? data : nil
        }

        deinit {
            try? handle.close()
            ImportReader.letGo(of: url)
            if isScoped { url.stopAccessingSecurityScopedResource() }
        }
    }

    static func read(url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Mapped where the volume allows it, so a 256 MB PDF is not 256 MB of
        // heap on its way to the store; the mapping outlives the scope.
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        letGo(of: url)
        return data
    }

    /// A font file's bytes, in memory: one the app then keeps may not change
    /// under it. One too large to be a font is not read.
    static func read(font url: URL) throws -> Data {
        let file = try OpenFile(url)
        guard file.count <= FontFile.limit else { throw FontFault.tooBig }
        guard let data = file.read(0, file.count) else { throw CocoaError(.fileReadUnknown) }
        return data
    }

    private static func isInInbox(_ url: URL) -> Bool {
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
        return url.resolvingSymlinksInPath().deletingLastPathComponent().path == inbox.resolvingSymlinksInPath().path
    }
}
