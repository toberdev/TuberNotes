import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel

/// The space through its Swift face: what `Docs/Format.md` promises, held
/// to from the side the app will use. The Rust core's own tests
/// (`cargo test` in crates/tubercore) prove the merge; these prove the
/// boundary carries it.
@Suite("Space: the patch log through Swift")
struct SpaceTests {
    private func notebook(in space: Space) throws -> (notebook: UUID, page: PageID) {
        let notebook = Space.mint(), page = PageID()
        try space.commit(scope: notebook) { sets throws(SpaceFault) in
            sets.kind(notebook, "notebook")
            sets.set(notebook, "title", Data("Physics".utf8))
            sets.kind(page.raw, "page")
            sets.place(page.raw, under: notebook, at: Data([0x80]))
        }
        return (notebook, page)
    }

    private func save(_ ink: Ink, on page: PageID, scope: UUID, in space: Space) throws -> UInt64? {
        try space.commit(scope: scope) { sets throws(SpaceFault) in try sets.putInk(ink, on: page) }
    }

    @Test("Ink saved reads back equal, and saving it again commits nothing")
    func inkRoundTrips() throws {
        let space = try Space(at: nil)
        let (scope, page) = try notebook(in: space)
        let a = TestInk.stroke([CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 40), CGPoint(x: 200, y: 30)])
        let b = TestInk.stroke([CGPoint(x: 20, y: 80), CGPoint(x: 200, y: 90)], kind: .highlighter)
        let first = Ink(strokes: [a, b])
        #expect(try save(first, on: page, scope: scope, in: space) == 2)
        #expect(try space.ink(of: page) == first)
        #expect(try save(first, on: page, scope: scope, in: space) == nil, "nothing changed, so no patch")

        let erased = TestInk.erased(b, along: [CGPoint(x: 90, y: 85), CGPoint(x: 110, y: 85)], radius: 6)
        let moved = try #require(a.transformed(by: CGAffineTransform(translationX: 30, y: 12)))
        let second = Ink(strokes: [moved, erased])
        #expect(try save(second, on: page, scope: scope, in: space) == 3)
        #expect(try space.ink(of: page) == second)

        // Undo is a value: the page goes back by alive and transform alone.
        #expect(try save(first, on: page, scope: scope, in: space) == 4)
        #expect(try space.ink(of: page) == first)
        #expect(try save(Ink(), on: page, scope: scope, in: space) == 5)
        #expect(try space.ink(of: page).isEmpty)
    }

    @Test("A save is later than the one before it when the clock was set back; a patch at the last one's time is no change")
    func aSaveIsAlwaysLater() throws {
        let space = try Space(at: nil)
        let (scope, page) = try notebook(in: space)
        let ahead = Date(timeIntervalSinceNow: 3600)
        try space.commit(scope: scope, at: ahead) { sets throws(SpaceFault) in sets.set(scope, "title", Data("Ahead".utf8)) }
        let before = try #require(try space.lastSave(in: scope))
        _ = try save(TestInk.drawing(strokes: 1), on: page, scope: scope, in: space)
        let after = try #require(try space.lastSave(in: scope))
        #expect(after.time > before.time && after.mark > before.mark)
        try space.commit(scope: scope, at: after.time) { sets throws(SpaceFault) in sets.set(scope, "title", Data("No change".utf8)) }
        #expect(try space.lastSave(in: scope) == after)
    }

    @Test("A precise cut and a standard area along the same line read back as what they are")
    func aPreciseCutRoundTrips() throws {
        let space = try Space(at: nil)
        let (scope, page) = try notebook(in: space)
        let line = TestInk.line(from: CGPoint(x: 20, y: 50), to: CGPoint(x: 220, y: 50), width: 8)
        let along = [CGPoint(x: 120, y: 30), CGPoint(x: 120, y: 70)]
        let both = TestInk.erased(TestInk.erased(line, along: along, radius: 4, kind: .precise), along: along, radius: 4, kind: .standard)
        #expect(both.mask.map(\.kind) == [.precise, .standard])
        #expect(try save(Ink(strokes: [both]), on: page, scope: scope, in: space) == 2)
        let read = try #require(try space.ink(of: page).strokes.first)
        #expect(read == both, "the same areas, each of its own kind, in order")
        #expect(read.drawn.cuts != nil, "the cut still carves")
    }

    @Test("A stroke's record never changes under its identity")
    func aRecordIsSetOnce() throws {
        let space = try Space(at: nil)
        let (scope, page) = try notebook(in: space)
        let drawn = TestInk.stroke([CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 40)])
        _ = try save(Ink(strokes: [drawn]), on: page, scope: scope, in: space)
        let other = InkStroke(
            id: drawn.id, pen: drawn.pen, brushVersion: drawn.brushVersion, created: drawn.created,
            transform: drawn.transform, samples: Array(drawn.samples.dropLast()), mask: drawn.mask
        )
        #expect(throws: SpaceFault.changed) { try save(Ink(strokes: [other]), on: page, scope: scope, in: space) }
    }

    @Test("Two spaces that trade packs converge, and a pack held twice changes nothing")
    func packsConverge() throws {
        let a = try Space(at: nil), b = try Space(at: nil)
        let (scope, page) = try notebook(in: a)
        let drawn = TestInk.stroke([CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 40), CGPoint(x: 220, y: 20)])
        _ = try save(Ink(strokes: [drawn]), on: page, scope: scope, in: a)
        #expect(try b.ingest(a.seal(scope: scope, first: 1, count: 2)) == 2)
        #expect(try b.ink(of: page) == a.ink(of: page))

        // At once: a erases one end, b the other, and b retitles.
        let fromA = TestInk.erased(drawn, along: [CGPoint(x: 30, y: 22)], radius: 5)
        let fromB = TestInk.erased(drawn, along: [CGPoint(x: 210, y: 22)], radius: 5)
        _ = try save(Ink(strokes: [fromA]), on: page, scope: scope, in: a)
        _ = try save(Ink(strokes: [fromB]), on: page, scope: scope, in: b)
        try b.commit(scope: scope) { sets throws(SpaceFault) in sets.set(scope, "title", Data("Mechanics".utf8)) }
        let packA = try a.seal(scope: scope, first: 3, count: 1)
        let packB = try b.seal(scope: scope, first: 1, count: 2)
        #expect(try a.ingest(packB) == 2)
        #expect(try b.ingest(packA) == 1)
        #expect(try a.ingest(packB) == 0)
        let merged = try a.ink(of: page)
        #expect(try b.ink(of: page) == merged)
        #expect(merged.strokes.first?.mask.count == 2, "neither erase is lost")
        #expect(try a.field("title", of: scope) == Data("Mechanics".utf8))
        #expect(try a.tree(scope) == b.tree(scope))
        #expect(try a.version(scope: scope) == b.version(scope: scope))
        #expect(try a.version(scope: scope) == [a.writer: 3, b.writer: 2])
    }

    @Test("A pack with any byte changed is refused whole")
    func aTamperedPackIsRefused() throws {
        let a = try Space(at: nil), b = try Space(at: nil)
        let (scope, _) = try notebook(in: a)
        var pack = try a.seal(scope: scope, first: 1, count: 1)
        pack[pack.count / 2] ^= 0x01
        #expect(throws: SpaceFault.self) { try b.ingest(pack) }
        #expect(try b.tree(scope).isEmpty)
    }

    @Test("The tree lists pages by position, and a reorder moves as few as it can")
    func treeAndReorder() throws {
        let space = try Space(at: nil)
        let (scope, first) = try notebook(in: space)
        let pages = [first.raw] + (0..<4).map { _ in Space.mint() }
        try space.commit(scope: scope) { sets throws(SpaceFault) in
            for page in pages.dropFirst() { sets.kind(page, "page") }
            try sets.reorder(pages, under: scope)
        }
        var tree = try space.tree(scope)
        #expect(tree.map(\.id) == [scope] + pages)
        #expect(tree.first?.fields["title"] == Data("Physics".utf8))
        #expect(tree.dropFirst().allSatisfy { $0.depth == 1 && $0.parent == scope && $0.kind == "page" })

        let moved = [pages[0], pages[3], pages[1], pages[2], pages[4]]
        let number = try space.commit(scope: scope) { sets throws(SpaceFault) in try sets.reorder(moved, under: scope) }
        #expect(number != nil)
        tree = try space.tree(scope)
        #expect(tree.map(\.id) == [scope] + moved)

        // Deleting is alive, and undoing it brings the page back in place.
        try space.commit(scope: scope) { sets throws(SpaceFault) in sets.alive(pages[3], false) }
        #expect(try space.tree(scope).map(\.id) == [scope, pages[0], pages[1], pages[2], pages[4]])
        #expect(try space.tree(scope, includingDead: true).count == 6)
        try space.commit(scope: scope) { sets throws(SpaceFault) in sets.alive(pages[3], true) }
        #expect(try space.tree(scope).map(\.id) == [scope] + moved)
    }

    @Test("A space on disk opens again as it was left, writer, root and local values included")
    func onDisk() throws {
        let scratch = try Scratch("space")
        let url = scratch.root.appendingPathComponent("Library.tnspace")
        let drawn = TestInk.stroke([CGPoint(x: 20, y: 20), CGPoint(x: 120, y: 40)])
        let asset = Space.mint()
        let (writer, root, scope, page): (UUID, UUID, UUID, PageID) = try {
            let space = try Space(at: url)
            let (scope, page) = try notebook(in: space)
            _ = try save(Ink(strokes: [drawn]), on: page, scope: scope, in: space)
            try space.setLocal("currentPage", Data(page.raw.uuidString.utf8))
            try space.putBlob(asset, Data("photo".utf8))
            return (space.writer, space.root, scope, page)
        }()
        let space = try Space(at: url)
        #expect(space.writer == writer && space.root == root)
        #expect(try space.ink(of: page) == Ink(strokes: [drawn]))
        #expect(try space.local("currentPage") == Data(page.raw.uuidString.utf8))
        #expect(try space.blob(asset) == Data("photo".utf8))
        #expect(try space.blob(Space.mint()) == nil)
        #expect(try space.version(scope: scope) == [writer: 2])
    }

    @Test("A core field the merge cannot read is refused before anything is written")
    func badCoreFieldsAreRefused() throws {
        let space = try Space(at: nil)
        let object = Space.mint()
        #expect(throws: SpaceFault.field) {
            try space.commit(scope: object) { sets throws(SpaceFault) in sets.set(object, "alive", Data([2])) }
        }
        #expect(throws: SpaceFault.field) {
            try space.commit(scope: object) { sets throws(SpaceFault) in sets.place(object, under: Space.mint(), at: Data([0x40, 0])) }
        }
        #expect(try space.version(scope: object).isEmpty)
    }
}
