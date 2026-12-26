import Foundation
import Testing
import UniformTypeIdentifiers
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TuberNotes

@Suite("Import reader")
@MainActor
struct ImportReaderTests {
    /// A temporary file has no security scope to end, so this shows the read
    /// is mapped and outlives the function that ends the scope; a picked
    /// document's real scope is a device check.
    @Test("A picked file is read mapped, and its bytes outlive the read")
    func importReadIsMapped() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tn-import-\(UUID().uuidString).pdf")
        let bytes = Data((0..<(1024 * 1024)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let read = try ImportReader.read(url: url)
        #expect(read.withUnsafeBytes { malloc_zone_from_ptr($0.baseAddress) } == nil, "the picked file was copied into the heap")
        #expect(read == bytes)
    }

    @Test("A copy the system left in our Inbox is taken away once it is read, and a file anywhere else is left alone")
    func inboxIsEmptied() throws {
        let inbox = URL.documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory)
        let madeInbox = !FileManager.default.fileExists(atPath: inbox.path)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { if madeInbox { try? FileManager.default.removeItem(at: inbox) } }
        let bytes = Data("a notebook".utf8)
        for (directory, stays) in [(inbox, false), (FileManager.default.temporaryDirectory, true)] {
            let url = directory.appendingPathComponent("tn-import-\(UUID().uuidString).goodnotes")
            try bytes.write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            #expect(try ImportReader.read(url: url) == bytes)
            #expect(FileManager.default.fileExists(atPath: url.path) == stays)
        }
    }

    /// The type is GoodNotes' own, and an iPad without GoodNotes knows it
    /// because `project.yml` imports it.
    @Test("The system knows a GoodNotes notebook by its extension")
    func goodNotesType() {
        #expect(ImportReader.goodNotes.map(\.identifier).contains("com.goodnotesapp.goodnotes.v5"))
        #expect(ImportReader.isGoodNotes(URL(fileURLWithPath: "/Notes.GoodNotes")))
        #expect(!ImportReader.isGoodNotes(URL(fileURLWithPath: "/Notes.pdf")))
    }

    @Test("The system knows the app's own file by its extension, as data and not as a zip")
    func spudType() throws {
        let type = try #require(UTType(filenameExtension: "spud"))
        #expect(type == EditorViewModel.spud && type.identifier == "com.tubernotes.spud")
        #expect(type.isDeclared && type.preferredFilenameExtension == EditorViewModel.ExportFormat.spud.fileExtension)
        #expect(type.conforms(to: .data) && type.conforms(to: .compositeContent) && !type.conforms(to: .zip))
        #expect(ImportReader.isSpud(URL(fileURLWithPath: "/Biology.SPUD")) && !ImportReader.isSpud(URL(fileURLWithPath: "/Biology.goodnotes")))
    }

    private func item(_ name: String, _ kind: ItemKind = .notebook) -> LibraryItem {
        LibraryItem(
            id: kind.fileName(for: name), name: name, kind: kind, notebookID: kind == .notebook ? NotebookID() : nil, folderID: nil,
            decoration: nil, fault: nil, createdAt: Date(), modifiedAt: Date(), mark: 0
        )
    }

    @Test("An import that isn't just what GoodNotes had says what is different, and one that is says nothing")
    func whatAnImportSays() throws {
        let item = item("Biology")
        #expect(Workspace.note(on: GoodNotesImport(item: item, differences: [])) == nil)
        #expect(Workspace.note(on: GoodNotesImport(item: item, differences: [ImportDifference(.dashes, 2)])) == "In Biology, 2 dashed lines came in solid.")
        #expect(Workspace.note(on: GoodNotesImport(item: item, differences: [ImportDifference(.pictures), ImportDifference(.dashes, 2)]))
            == "Biology came in with 2 differences from GoodNotes.")

        var backup = GoodNotesBackupImport(folder: self.item("Backup", .folder))
        backup.made = 470
        #expect(Workspace.note(on: backup) == "470 notebooks imported into Backup.")
        backup.made = 0
        backup.alreadyIn = 470
        backup.linedUp = 5
        backup.recordings = 141
        backup.findings.differing = (0..<4).map { _ in .init(id: NotebookID(), differences: [ImportDifference(.recordings)]) }
        #expect(Workspace.note(on: backup) == "0 notebooks imported into Backup. 470 notebooks were already there. "
            + "5 boards are lined up as in GoodNotes now. 141 recordings were added to notebooks already there. 4 notebooks came in differently.")
    }

    @Test("Every way to be different has words for one and for several, and none of them says the same as another")
    func everyDifferenceHasWords() {
        for onBoards in [false, true] {
            for count in [1, 2, 1_200] {
                let said = ImportDifference.Kind.allCases.map { ImportDifference($0, count).words(onBoards: onBoards) }
                #expect(Set(said).count == said.count)
                #expect(said.allSatisfy { $0.hasPrefix(count == 1_200 ? "1,200 " : "\(count) ") && !$0.hasSuffix(".") })
            }
        }
    }
}
