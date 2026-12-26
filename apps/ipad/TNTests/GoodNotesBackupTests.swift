import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
import TNModel

@Suite("GoodNotes: a backup of everything")
@MainActor
struct GoodNotesBackupTests {
    private func makeLibrary() throws -> (Scratch, Library) {
        let scratch = try Scratch("goodnotes-backup")
        return (scratch, Library(store: try LibraryStore(base: scratch.root)))
    }

    /// A notebook that calls itself something other than its file does.
    private var notebook: Data {
        GoodNotesFixture(pages: [GoodNotesFixture.Page(order: "a", elements: [
            GoodNotesFixture.stroke(from: (110, 110), [(control: (220.0, 110.0), end: (330.0, 110.0))], depth: 1),
        ])]).data
    }

    private func zip(_ files: [(name: String, data: Data)]) throws -> Data { try #require(ZipArchive.stored(files)) }

    private static let meta = Data(#"""
    {"compatibilityVersion": 1, "items": [
        {"path": "School", "color": "blue", "symbol": "none"},
        {"path": "School/Biology", "color": "green", "symbol": "beaker"},
        {"path": "School/Art", "color": "#6F44A3", "symbol": "none"}
    ]}
    """#.utf8)

    @Test("Every notebook is in the folder it was in, by its file's name, and a folder looks as it did")
    func wholeBackup() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([
            (".goodnotesmeta", Self.meta), ("School/Biology/Cells.goodnotes", notebook), ("School/Biology/Énergie, part 2.goodnotes", notebook),
            ("School/Art/Cells.goodnotes", notebook), ("Loose.goodnotes", notebook),
            // What a Mac adds to a zip it makes, and a file that is no notebook.
            ("__MACOSX/School/._Cells.goodnotes", Data([0])), ("School/._Cells.goodnotes", Data([0])), ("Read me.txt", Data([0])),
        ])))
        var seen: [GoodNotesBackupProgress] = []
        let made = try await library.importGoodNotesBackup(backup, named: "Backup 2026", in: "") { seen.append($0) }
        #expect(made.made == 4 && made.refused.isEmpty && made.alreadyIn == 0 && !made.wasStopped)
        let tree = try await library.store.listTree(under: "")
        #expect(Set(tree.map(\.relativePath)) == [
            "Backup 2026", "Backup 2026/Loose.tubernotes", "Backup 2026/School", "Backup 2026/School/Biology", "Backup 2026/School/Art",
            "Backup 2026/School/Biology/Cells.tubernotes", "Backup 2026/School/Biology/Énergie, part 2.tubernotes",
            "Backup 2026/School/Art/Cells.tubernotes",
        ])
        let looks = Dictionary(uniqueKeysWithValues: tree.compactMap { item in item.decoration.map { (item.name, $0) } })
        #expect(looks["School"] == .plain, "blue is what GoodNotes gives a folder nobody chose for")
        #expect(looks["Biology"] == FolderDecoration(color: .green, symbol: FolderSymbol(rawValue: "beaker")))
        #expect(looks["Art"] == FolderDecoration(color: .purple, symbol: .folder))
        #expect(seen.map(\.fraction) == seen.map(\.fraction).sorted() && seen.allSatisfy { $0.count == 4 && (0...1).contains($0.fraction) })
    }

    @Test("A notebook that does not read stops none of the others, and the same backup again brings only what is missing")
    func goesOn() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let broken = try GoodNotesBackup(ByteSource(zip([("A/One.goodnotes", notebook), ("A/Two.goodnotes", Data("no".utf8)), ("A/Three.goodnotes", notebook)])))
        let first = try await library.importGoodNotesBackup(broken, named: "Backup", in: "") { _ in }
        #expect(first.made == 2)
        #expect(first.refused.map(\.name) == ["Two"] && first.refused.first?.error == .goodNotes(.notGoodNotes))

        let whole = try GoodNotesBackup(ByteSource(zip([("A/One.goodnotes", notebook), ("A/Two.goodnotes", notebook), ("A/Three.goodnotes", notebook)])))
        let two = try #require(whole.notebooks.first { $0.name == "Two" }).byteCount
        #expect(await library.bytesToImport(whole, named: "Backup", in: "") == two && two > 0)
        #expect(await library.bytesToImport(whole, named: "Another", in: "") == whole.byteCount)
        let again = try await library.importGoodNotesBackup(whole, named: "Backup", in: "") { _ in }
        #expect(again.made == 1 && again.alreadyIn == 2)
        #expect(again.folder.relativePath == "Backup")
        #expect(try await library.store.listTree(under: "Backup/A").map(\.name).sorted() == ["One", "Three", "Two"])
    }

    /// A whiteboard with writing along GoodNotes' rows, `lines` of it on each
    /// board.
    private func whiteboard(_ lines: [Int], width: Double = 4) -> Data {
        GoodNotesFixture(pages: lines.enumerated().map { number, count in
            GoodNotesFixture.Page(order: "a\(number)", size: nil, elements: (0..<count).map { row in
                let y = 250_000 + 25 * Double(row) + Double(7 * number), x = 250_010 + 40 * Double(row % 3)
                return GoodNotesFixture.stroke(from: (x, y), [(control: (x + 100, y), end: (x + 200, y + 3))], width: width, depth: UInt64(row + 1))
            })
        }).data
    }

    /// The whiteboard at `path` as an import left it before a board kept
    /// GoodNotes' grid: blank, and saying nothing of where its marks are.
    @discardableResult
    private func age(_ path: String, in library: Library, to grounds: [BoardGround.Kind]) async throws -> (id: NotebookID, boards: [BoardRecord]) {
        let space = library.store.space
        let id = try #require(try await library.store.listTree(under: "").first { $0.relativePath == path }?.notebookID)
        let index = try await space.loadWhiteboard(id)
        let old = Swift.zip(index.boards, grounds).map { BoardRecord(id: $0.id, ground: BoardGround($1), name: $0.name) }
        #expect(try await space.saveWhiteboard(index.with(boards: old), tiles: []).refusals.isEmpty)
        return (id, index.boards)
    }

    @Test("The same backup again puts GoodNotes' grid behind a whiteboard that came in without it, and touches nothing else on it")
    func linesUp() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([("Board.goodnotes", whiteboard([12, 5, 0])), ("Cells.goodnotes", notebook)]))), path = "Backup/Board.tubernotes"
        #expect(try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }.made == 2)
        // Dots were put back by hand on the second since.
        let (id, wanted) = try await age(path, in: library, to: [.blank, .dotted, .blank])
        let space = library.store.space, before = try await space.nodes(under: id)
        let again = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        #expect(again.made == 0 && again.alreadyIn == 2 && again.linedUp == 3 && again.findings.differing.isEmpty)
        let now = try await space.loadWhiteboard(id).boards
        #expect(now.map(\.ground) == wanted.map(\.ground) && now.allSatisfy { $0.ground.kind == .dotted })
        #expect(now.map(\.ground.marks?.spacing) == Array(repeating: GoodNotesFile.Board.spacing, count: 3))
        let after = try await space.nodes(under: id)
        let kept = before.filter { $0.kind != "board" }
        #expect(!kept.isEmpty && after.filter { $0.kind != "board" } == kept)
        // And once it is so, there is nothing more to do.
        #expect(try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }.linedUp == 0)
    }

    @Test("Whatever was done to a board since, its marks go under the writing it came with, where most of that is now, but for a grid, which was picked, and writing that was all resized")
    func linesUpWhatWasWrittenOn() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([("Board.goodnotes", whiteboard([12, 9, 5, 7, 0, 0]))]))), path = "Backup/Board.tubernotes"
        _ = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        let (id, wanted) = try await age(path, in: library, to: [.dotted, .blank, .dotted, .grid, .blank, .dotted])
        guard case .opened(let open) = await library.checkout(path) else { Issue.record("it doesn't open"); return }
        open.windowChanged(to: open.pageIDs)
        try await waitUntil { open.pageIDs.allSatisfy { open.state(of: $0)?.content != nil } }
        func change(_ board: Int, _ change: ([InkStroke]) throws -> [InkStroke]) throws {
            let ink = try #require(open.state(of: open.pageIDs[board])?.content?.ink)
            open.inkChanged(on: open.pageIDs[board], Ink(strokes: try change(ink.strokes)))
        }
        func move(_ strokes: some Sequence<InkStroke>, by affine: CGAffineTransform) throws -> [InkStroke] {
            try strokes.map { try #require($0.transformed(by: affine)) }
        }
        func mine() -> [InkStroke] { (0..<30).map { TestInk.stroke([CGPoint(x: 0, y: 18 * Double($0)), CGPoint(x: 60, y: 18 * Double($0))]) } }
        // Written on, and most of it rubbed out.
        try change(0) { $0.prefix(3) + mine() }
        // Most of it moved, onto dots of ours.
        try change(1) { Array($0.prefix(2)) + (try move($0.dropFirst(2), by: CGAffineTransform(translationX: 3, y: 5))) }
        try change(2) { try move($0, by: CGAffineTransform(scaleX: 2, y: 2)) }
        // Two boards nothing was written on in GoodNotes, written on here.
        try change(4) { _ in mine() }
        try change(5) { _ in mine() }
        #expect(await open.close() == .clean)
        library.release(path)
        let before = try await library.store.space.nodes(under: id).filter { $0.kind != "board" }

        let again = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        #expect(again.linedUp == 3)
        #expect(again.findings.differing.map(\.differences) == [[ImportDifference(.unaligned, 1, on: wanted[2].id.page)]])
        let origin = wanted[1].ground.origin, spacing = GoodNotesFile.Board.spacing
        let moved = try #require(BoardGround.Marks(spacing: spacing, origin: CGPoint(x: origin.x + 3, y: origin.y + 5)))
        let now = try await library.store.space.loadWhiteboard(id).boards.map(\.ground)
        #expect(now == [wanted[0].ground, BoardGround(.dotted, marks: moved), .dotted, .grid, wanted[4].ground, .dotted])
        #expect(try await library.store.space.nodes(under: id).filter { $0.kind != "board" } == before)
    }

    @Test("An open whiteboard takes its grid from its notebook, and one open to read only keeps what it has")
    func linesUpAnOpenOne() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([("Board.goodnotes", whiteboard([12]))]))), path = "Backup/Board.tubernotes"
        _ = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        let (id, wanted) = try await age(path, in: library, to: [.blank])
        guard case .opened(let open) = await library.checkout(path) else { Issue.record("it doesn't open"); return }
        open.setReading(true)
        let left = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        #expect(left.linedUp == 0 && left.findings.differing.map(\.differences) == [[ImportDifference(.unaligned, 1, on: wanted[0].id.page)]])
        #expect(open.descriptors.map(\.board) == [.blank])
        open.setReading(false)
        #expect(try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }.linedUp == 1)
        #expect(open.descriptors.map(\.board) == [wanted[0].ground] && library.importDifferences.count == 0)
        #expect(await open.close() == .clean)
        library.release(path)
        #expect(try await library.store.space.loadWhiteboard(id).boards.map(\.ground) == [wanted[0].ground])
    }

    /// A notebook with `count` of a pencil's lines on its second page, which
    /// come in without their grain.
    private func pencilled(_ count: Int) -> Data {
        GoodNotesFixture(pages: [.init(order: "a"), .init(order: "b", elements: (0..<count).map { row in
            GoodNotesFixture.pencil(from: (110, 110 + 20 * Double(row)), to: (330, 110 + 20 * Double(row)), width: 4, depth: UInt64(row + 1))
        })]).data
    }

    /// One with a dashed line, which an import from before there were dashed
    /// lines here brought in solid.
    private func dashed(_ count: Int) -> Data {
        GoodNotesFixture(pages: [.init(order: "a"), .init(order: "b", elements: (0..<count).map { row in
            GoodNotesFixture.stroke(from: (110, 110 + 20 * Double(row)), [(control: (220.0, 110.0), end: (330.0, 110.0))], depth: UInt64(row + 1), dashes: [10, 14])
        })]).data
    }

    @Test("What came in differently and what was refused is on a list that outlives the app, under the name and folder a notebook has now")
    func listed() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let files = [("A/One.goodnotes", pencilled(2)), ("A/Two.goodnotes", Data("no".utf8)), ("Three.goodnotes", pencilled(1)), ("Four.goodnotes", notebook)]
        let made = try await library.importGoodNotesBackup(try GoodNotesBackup(ByteSource(zip(files))), named: "Backup", in: "") { _ in }
        #expect(made.made == 3 && made.findings.looked.count == 3)
        #expect(library.importDifferences.count == 3)
        _ = try await library.rename(at: "Backup/A/One.tubernotes", to: "Uno")
        _ = try await library.move(at: "Backup/Three.tubernotes", toFolder: "")

        // The next launch.
        let next = Library(store: try LibraryStore(base: scratch.root)), list = next.importDifferences
        #expect(list.count == 0)
        await list.refresh()
        #expect(Set(list.listed.map(\.item.relativePath)) == ["Backup/A/Uno.tubernotes", "Three.tubernotes"])
        let one = try #require(list.listed.first { $0.item.name == "Uno" })
        let pages = try await next.store.notebookStore(at: one.item.relativePath).load().index.pageIDs
        #expect(one.notebook.differences == [ImportDifference(.pencil, 2, on: pages[1])])
        #expect(list.refusals.map(\.name) == ["Two"] && list.refusals.map(\.folder) == ["Backup/A"])
        #expect(list.refusals.first?.reason == "\(LibraryError.goodNotes(.notGoodNotes))")

        // In the trash it is off the list, and back on it when it is back.
        let gone = try await next.trash(at: "Three.tubernotes")
        await list.refresh()
        #expect(list.listed.map(\.item.name) == ["Uno"])
        _ = try await next.store.recover(gone)
        await list.refresh()
        #expect(list.listed.count == 2)

        // A file that comes in after all was not refused any more, and what
        // was taken off stays off when the same backup is imported again.
        await list.remove(notebook: one.id)
        let whole = files.map { $0.0 == "A/Two.goodnotes" ? ($0.0, notebook) : $0 }
        let again = try await next.importGoodNotesBackup(try GoodNotesBackup(ByteSource(zip(whole))), named: "Backup", in: "") { _ in }
        #expect(again.findings.looked.count == 3, "Two came in, and One and Three are not where they were")
        #expect(list.refusals.isEmpty && !list.listed.contains { $0.id == one.id })
        await list.removeAll()
        #expect(list.count == 0)
        let last = Library(store: try LibraryStore(base: scratch.root))
        await last.importDifferences.refresh()
        #expect(last.importDifferences.count == 0)
    }

    @Test("Notebooks an import brought in before there was a list are looked at when the same backup is imported again, and once")
    func looksBack() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([("One.goodnotes", dashed(3)), ("Two.goodnotes", notebook)])))
        _ = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        try await library.store.space.setLocalValue(nil, for: ImportDifferences.key)
        let next = Library(store: try LibraryStore(base: scratch.root))
        let one = try #require(try await next.store.list(folder: "Backup").first { $0.name == "One" }?.notebookID)
        let before = try await next.store.space.nodes(under: one)
        let again = try await next.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        #expect(again.made == 0 && again.findings.looked.count == 2)
        #expect(next.importDifferences.listed.map(\.id) == [one] && next.importDifferences.listed.first?.notebook.differences.map(\.count) == [3])
        #expect(try await next.store.space.nodes(under: one) == before)
        #expect(try await next.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }.findings == ImportFindings())
    }

    @Test("The same backup again brings the recordings an import before them left out, once, and not one that was deleted")
    func bringsRecordings() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let space = library.store.space
        func lecture(_ starts: [Double]) -> Data {
            var fixture = GoodNotesFixture(pages: [.init(order: "a", elements: [
                GoodNotesFixture.stroke(id: "S", from: (110, 110), [(control: (220.0, 110.0), end: (330.0, 110.0))], depth: 1, dashes: [10, 14]),
                GoodNotesFixture.pencil(from: (110, 150), to: (330, 150), width: 4, depth: 2),
            ])])
            fixture.attachments = ["one": GoodNotesFixture.audio(1), "two": GoodNotesFixture.audio(2)]
            fixture.extraEvents = Swift.zip(starts, ["one", "two"]).map { GoodNotesFixture.recording(attachment: $1, began: $0, drawn: [("S", 3)]) }
            return fixture.data
        }
        func backup(_ starts: [Double]) throws -> GoodNotesBackup {
            try GoodNotesBackup(ByteSource(zip([("Listed.goodnotes", lecture(starts)), ("Off.goodnotes", lecture(starts)), ("Plain.goodnotes", notebook)])))
        }
        // As a build that left them out had it, and its list.
        _ = try await library.importGoodNotesBackup(backup([]), named: "Backup", in: "") { _ in }
        let items = try await library.store.list(folder: "Backup")
        let ids = try ["Listed", "Off", "Plain"].map { name in try #require(items.first { $0.name == name }?.notebookID) }
        await library.importDifferences.remove(notebook: ids[1])
        let list = try #require(await space.localValue(ImportDifferences.key))
        var kept = try #require(try JSONSerialization.jsonObject(with: list) as? [String: Any])
        #expect(kept.removeValue(forKey: "heard") != nil)
        try await space.setLocalValue(JSONSerialization.data(withJSONObject: kept), for: ImportDifferences.key)

        let next = Library(store: try LibraryStore(base: scratch.root)), now = next.store.space
        let again = try await next.importGoodNotesBackup(backup([1_789_000_000_000, 1_789_000_900_000]), named: "Backup", in: "") { _ in }
        #expect(again.made == 0 && again.recordings == 4 && again.findings.looked.count == 3 && again.refused.isEmpty)
        for id in ids.prefix(2) {
            let held = try await now.recordings(of: id)
            #expect(held.recordings.map(\.stretches[0].start) == [1_789_000_000_000, 1_789_000_900_000] && held.faults.isEmpty)
            #expect(try await now.readAsset(held.recordings[1].audio, of: id) == GoodNotesFixture.audio(2))
        }
        #expect(try await now.recordings(of: ids[2]).recordings.isEmpty)
        #expect(next.importDifferences.listed.map(\.id) == [ids[0]], "what was taken off stays off")
        #expect(next.importDifferences.listed.first?.notebook.differences.map(\.kind) == [.dashes, .pencil])
        #expect(try await next.importGoodNotesBackup(backup([1_789_000_000_000, 1_789_000_900_000]), named: "Backup", in: "") { _ in }.findings == ImportFindings())

        // One deleted since, and the list lost.
        let gone = try await now.recordings(of: ids[0]).recordings[0].id
        try await now.delete(gone, in: ids[0])
        try await now.setLocalValue(nil, for: ImportDifferences.key)
        let last = Library(store: try LibraryStore(base: scratch.root))
        #expect(try await last.importGoodNotesBackup(backup([1_789_000_000_000, 1_789_000_900_000]), named: "Backup", in: "") { _ in }.recordings == 0)
        #expect(try await last.store.space.recordings(of: ids[0]).recordings.count == 1)
    }

    @Test("Stopped, it keeps what is in")
    func stopped() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip((1...3).map { ("\($0).goodnotes", notebook) })))
        var task: Task<GoodNotesBackupImport, any Error>?
        task = Task { @MainActor in
            try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { if $0.done == 1 { task?.cancel() } }
        }
        let made = try #require(try await task?.value)
        #expect(made.wasStopped && made.made == 1)
        #expect(try await library.store.list(folder: "Backup").map(\.name) == ["1"])
    }

    @Test("A name that would climb out of its folder, or that the library refuses, is made one it takes")
    func names() async throws {
        let (scratch, library) = try makeLibrary()
        defer { withExtendedLifetime(scratch) {} }
        let backup = try GoodNotesBackup(ByteSource(zip([("../../Up.goodnotes", notebook), ("/Abs/ .goodnotes", notebook)])))
        let made = try await library.importGoodNotesBackup(backup, named: "Backup", in: "") { _ in }
        #expect(made.refused.isEmpty)
        #expect(try await library.store.listTree(under: "").allSatisfy { $0.relativePath.hasPrefix("Backup") })
    }

    @Test("A zip with no notebook in it, and what is no zip, are refused for what they are")
    func refusals() throws {
        #expect(throws: GoodNotesFault.notBackup) { try GoodNotesBackup(ByteSource(try zip([("Read me.txt", Data([0]))]))) }
        #expect(throws: GoodNotesFault.notBackup) { try GoodNotesBackup(ByteSource(Data("%PDF".utf8))) }
        #expect(throws: GoodNotesFault.notBackup) { try GoodNotesBackup(ByteSource(Data())) }
        // One notebook is a zip too, but not one of notebooks.
        #expect(throws: GoodNotesFault.notBackup) { try GoodNotesBackup(ByteSource(notebook)) }
    }

    /// `data` as a zip over 4 GB writes it: its sizes, its places and its
    /// count in the 64-bit fields, and the 32-bit ones full.
    private func wide(_ files: [(name: String, data: Data)]) -> Data {
        func bytes(_ numbers: any FixedWidthInteger...) -> Data {
            numbers.reduce(into: Data()) { data, number in
                func add(_ number: some FixedWidthInteger) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
                add(number)
            }
        }
        var archive = Data(), directory = Data()
        for file in files {
            let name = Data(file.name.utf8), size = UInt64(file.data.count), at = UInt64(archive.count)
            let facts = bytes(UInt16(45), UInt16(1 << 11), UInt16(0), UInt16(0), UInt16(0), ZipArchive.checksum(file.data), UInt32.max, UInt32.max, UInt16(name.count))
            archive += bytes(UInt32(0x0403_4B50)) + facts + bytes(UInt16(20)) + name + bytes(UInt16(1), UInt16(16), size, size) + file.data
            directory += bytes(UInt32(0x0201_4B50), UInt16(45)) + facts
                + bytes(UInt16(33), UInt16(0), UInt16(0), UInt16(0), UInt32(0), UInt32.max) + name
                // A field of another kind first, which is passed over.
                + bytes(UInt16(0x5455), UInt16(1), UInt8(0)) + bytes(UInt16(1), UInt16(24), size, size, at)
        }
        let start = UInt64(archive.count), end = start + UInt64(directory.count), count = UInt64(files.count)
        return archive + directory
            + bytes(UInt32(0x0606_4B50), UInt64(44), UInt16(45), UInt16(45), UInt32(0), UInt32(0), count, count, UInt64(directory.count), start)
            + bytes(UInt32(0x0706_4B50), UInt32(0), end, UInt32(1))
            + bytes(UInt32(0x0605_4B50), UInt16(0), UInt16(0), UInt16.max, UInt16.max, UInt32.max, UInt32.max, UInt16(0))
    }

    @Test("A zip over 4 GB reads by its 64-bit fields, and damage to one is refused")
    func bigZip() throws {
        let one = notebook
        let data = wide([("A/One.goodnotes", one), ("Two.goodnotes", Data("second".utf8))])
        let backup = try GoodNotesBackup(ByteSource(data))
        #expect(backup.notebooks.map(\.name) == ["One", "Two"])
        #expect(try backup.read(backup.notebooks[0]) == one)
        #expect(try backup.read(backup.notebooks[1]) == Data("second".utf8))
        // Any byte wrong, anywhere past the files: refused or read, never a trap.
        for at in (data.count - 400)..<data.count {
            for value in [0, 0x7F, 0xFF] as [UInt8] {
                var damaged = data
                damaged[at] = value
                if let read = try? GoodNotesBackup(ByteSource(damaged)) { for one in read.notebooks { _ = try? read.read(one) } }
            }
        }
    }
}
