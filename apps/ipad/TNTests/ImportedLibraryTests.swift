import CoreGraphics
import Foundation
import SQLite3
import Testing
@testable import TNFormat
@testable import TNLibrary
import TNModel

/// A library with a GoodNotes backup in it, as the last build at schema 8
/// left one (`Fixtures/Imported/v8`), and the backup it was made of. A board
/// said nothing then of where its marks are, so all came in blank. That build
/// (7b1c401f) imported `Backup.zip`, and then, on the whiteboard's boards:
///
/// 1. nothing;
/// 2. dots put back by hand, and a line written on them;
/// 3. a grid picked;
/// 4. all of the writing moved 3 points right and 5 down.
enum Imported {
    static let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Imported", isDirectory: true)
    static let backup = directory.appendingPathComponent("Backup.zip")
    static let name = "GoodNotes"
    static let board = "GoodNotes/Maps/Board.tubernotes"
    static let cells = "GoodNotes/Cells.tubernotes"
    /// How many strokes the backup has on each board.
    static let strokes = [12, 9, 7, 5]
}

@Suite("GoodNotes: a library that was imported at schema 8")
@MainActor
struct ImportedLibraryTests {
    @Test("It opens as it was, and the same backup lines up the boards with no ground of their own choosing, and moves nothing")
    func fromEight() async throws {
        let scratch = try Scratch("imported-8")
        defer { withExtendedLifetime(scratch) {} }
        try FileManager.default.copyItem(
            at: Imported.directory.appendingPathComponent("v8/Library.tnspace"), to: scratch.root.appendingPathComponent("Library.tnspace")
        )
        #expect(try schema(of: scratch) == 8)
        let library = Library(store: try LibraryStore(base: scratch.root)), space = library.store.space
        #expect(try schema(of: scratch) == 10)
        let tree = try await library.store.listTree(under: "")
        #expect(Set(tree.map(\.relativePath)) == ["GoodNotes", "GoodNotes/Maps", Imported.board, Imported.cells])
        let id = try #require(tree.first { $0.relativePath == Imported.board }?.notebookID)
        let grounds = try await space.loadWhiteboard(id).boards.map(\.ground)
        #expect(grounds == [.blank, .dotted, .grid, .blank])
        let before = try await space.nodes(under: id)
        for (board, count) in zip(try await space.loadWhiteboard(id).boards, [12, 10, 7, 5]) {
            let read = try await space.loadBoard(board.id)
            #expect(read.refused == nil && read.tiles.values.reduce(0) { $0 + $1.count } == count)
        }

        let backup = try GoodNotesBackup(ByteSource(Data(contentsOf: Imported.backup)))
        let made = try await library.importGoodNotesBackup(backup, named: Imported.name, in: "") { _ in }
        #expect(made.made == 0 && made.alreadyIn == 2 && made.linedUp == 3)
        // The other notebook has two dashed lines, and nothing said so then.
        #expect(made.findings.differing.map(\.differences).map { $0.map(\.kind) } == [[.dashes]] && made.findings.looked.count == 2)

        // Where a build that keeps the grid puts it.
        let fresh = Library(store: try LibraryStore(base: scratch.root.appendingPathComponent("fresh")))
        _ = try await fresh.importGoodNotesBackup(backup, named: Imported.name, in: "") { _ in }
        let freshID = try #require(try await fresh.store.listTree(under: "").first { $0.relativePath == Imported.board }?.notebookID)
        let wanted = try await fresh.store.space.loadWhiteboard(freshID).boards.map(\.ground)
        let now = try await space.loadWhiteboard(id).boards.map(\.ground)
        #expect(now.prefix(3) == [wanted[0], wanted[1], .grid])
        let origin = wanted[3].origin, moved = BoardGround.Marks(spacing: GoodNotesFile.Board.spacing, origin: CGPoint(x: origin.x + 3, y: origin.y + 5))
        #expect(now[3] == BoardGround(.dotted, marks: moved))
        #expect(try await space.nodes(under: id).filter { $0.kind != "board" } == before.filter { $0.kind != "board" })
    }

    /// The number in the library's file, read past the app.
    private func schema(of scratch: Scratch) throws -> Int32 {
        var handle: OpaquePointer?, statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(handle)
        }
        #expect(sqlite3_open(scratch.root.appendingPathComponent("Library.tnspace").path, &handle) == SQLITE_OK)
        #expect(sqlite3_prepare_v2(handle, "SELECT value FROM meta WHERE key = 'schema'", -1, &statement, nil) == SQLITE_OK)
        #expect(sqlite3_step(statement) == SQLITE_ROW)
        return sqlite3_column_int(statement, 0)
    }

    /// The backup above, once: the library at 8 was made of the bytes that are
    /// checked in.
    @Test("Writes the backup", .enabled(if: ProcessInfo.processInfo.environment["TN_WRITE_IMPORTED"] != nil, "Rewrites a checked-in file, so it runs only on purpose"))
    func write() throws {
        let board = GoodNotesFixture(pages: Imported.strokes.enumerated().map { number, count in
            GoodNotesFixture.Page(order: "a\(number)", size: nil, elements: (0..<count).map { row in
                let y = 250_000 + 25 * Double(row) + Double(7 * number), x = 250_010 + 40 * Double(row % 3)
                return GoodNotesFixture.stroke(from: (x, y), [(control: (x + 100, y), end: (x + 200, y + 3))], width: 4, depth: UInt64(row + 1))
            })
        })
        let cells = GoodNotesFixture(pages: [.init(order: "a", elements: (0..<2).map { row in
            GoodNotesFixture.stroke(from: (110, 110 + 50 * Double(row)), [(control: (220.0, 110.0), end: (330.0, 110.0))], depth: UInt64(row + 1), dashes: [10, 14])
        })])
        let backup = try #require(ZipArchive.stored([("Maps/Board.goodnotes", board.data), ("Cells.goodnotes", cells.data)]))
        try FileManager.default.createDirectory(at: Imported.directory, withIntermediateDirectories: true)
        try backup.write(to: Imported.backup)
    }
}
