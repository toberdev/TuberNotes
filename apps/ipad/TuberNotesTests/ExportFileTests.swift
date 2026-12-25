import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TuberNotes

@Suite("The library's export")
@MainActor
struct ExportFileTests {
    @Test("The file is written in parts, mended where it needs to be, and gone when nobody wants it")
    func file() throws {
        var file: ExportFile? = try ExportFile(named: "TuberNotes.goodnotes.zip")
        let url = try #require(file?.url), writer = GoodNotesBackupWriter(to: try #require(file?.sink))
        for (name, isGivenUp) in [("One", false), ("Two", true), ("Three", false)] {
            let notebook = try writer.begin([name], isWhiteboard: true)
            try notebook.add(.init(size: nil, paper: nil, items: []))
            if isGivenUp { try writer.abandon(); continue }
            try notebook.finish(thumbnail: nil)
            try writer.end()
        }
        try writer.finish()
        #expect(url.lastPathComponent == "TuberNotes.goodnotes.zip")
        let data = try Data(contentsOf: url)
        #expect(file?.byteCount == data.count)
        let backup = try GoodNotesBackup(ByteSource(data))
        #expect(backup.notebooks.map(\.name) == ["One", "Three"])
        for notebook in backup.notebooks { #expect(try GoodNotesFile(backup.read(notebook)).pages.count == 1) }
        file?.discard()
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))

        // One stopped halfway goes with whatever was making it.
        file = try ExportFile(named: "TuberNotes.goodnotes.zip")
        let other = try #require(file?.url)
        #expect(FileManager.default.fileExists(atPath: other.path))
        file = nil
        #expect(!FileManager.default.fileExists(atPath: other.deletingLastPathComponent().path))
    }

    @Test("An iPad with no room left is told from any other fault")
    func fullDisk() {
        #expect(ExportFile.isFull(CocoaError(.fileWriteOutOfSpace)) && ExportFile.isFull(POSIXError(.ENOSPC)))
        #expect(ExportFile.isFull(NSError(domain: NSCocoaErrorDomain, code: 512, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)])))
        #expect(!ExportFile.isFull(CocoaError(.fileWriteNoPermission)) && !ExportFile.isFull(POSIXError(.EIO)))
    }

    @Test("What was made is counted, and what is not in it is named")
    func words() {
        var made = GoodNotesExport(made: 12)
        #expect(Workspace.title(of: made) == "12 notebooks exported" && Workspace.note(on: made) == nil)
        made.lost = [.pageLinks, .recordings, .notes]
        #expect(Workspace.note(on: made) == "Recordings, assistant notes, and links to pages aren't in the file.")
        made.lost = [.sideTabs, .tags]
        #expect(Workspace.note(on: made) == "Side tabs and tags aren't in the file.")
        made.lost = []
        made.refused = ["A", "B", "C", "D", "E"]
        #expect(Workspace.note(on: made) == "Couldn't export A, B, C, and 2 more.")
        #expect(Workspace.title(of: GoodNotesExport(made: 1)) == "1 notebook exported")
        #expect(Workspace.title(of: GoodNotesExport()) == "There are no notebooks to export.")
    }
}
