import Foundation
import TNCore
@testable import TNFormat
import TNModel
import Testing

/// What a rotated page and a page in the trash are in the space
/// (`Docs/Format.md`), and the index's own arithmetic for both.
@Suite("Rotated pages and the page trash, in the space")
struct PageTrashFormatTests {
    private let day = Date(timeIntervalSince1970: 1_800_100_000)

    // MARK: Rotation

    @Test("A rotated page's record says so, an unrotated one has no key for it, and any other angle refuses the record")
    func rotationRoundTrips() throws {
        for rotation in PageRotation.allCases {
            let geometry = PageGeometry.letter.rotated(by: rotation)
            let record = PageRecord(id: PageID(), geometry: geometry, paper: .drawn(.lined))
            let bytes = try Codecs.encode(record)
            #expect(try Codecs.decodeStrict(PageRecord.self, from: bytes) == record)
            #expect(record.geometry == geometry)
            var object = try jsonObject(bytes)
            #expect(object["rotation"] as? Int == rotation.rawValue)
            for wrong in [0, 45, 360, -90] {
                object["rotation"] = wrong
                let refused = try jsonData(object)
                #expect(throws: FormatFault.self) { try Codecs.decodeStrict(PageRecord.self, from: refused) }
            }
        }
        let plain = try jsonObject(try Codecs.encode(PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.lined))))
        #expect(Set(plain.keys) == ["id", "width", "height", "paper"])
    }

    @Test("Quarter turns add up, four come round to upright, and the upright size is the one the page started with")
    func rotationsAddUp() {
        let start = PageGeometry(width: 612, height: 792)
        var page = start
        for expected in [PageRotation.clockwise, .half, .counterclockwise, nil] {
            page = page.rotated(by: .clockwise)
            #expect(page.rotation == expected)
            #expect(page.upright == start)
            #expect((page.width, page.height) == (expected?.swapsEdges == true ? (792, 612) : (612, 792)))
        }
        #expect(page == start)
        for turn in PageRotation.allCases {
            #expect(start.rotated(by: turn).rotated(by: turn.inverse) == start)
        }
    }

    @Test("A rotation takes the page's corners to the rotated page's, clockwise as it is seen")
    func rotationMovesCorners() {
        let (w, h) = (612.0, 792.0)
        let topLeft = { (turn: PageRotation) in turn.transform(width: w, height: h).apply(x: 0, y: 0) }
        #expect(topLeft(.clockwise) == (h, 0), "the top left goes to the top right")
        #expect(topLeft(.half) == (w, h))
        #expect(topLeft(.counterclockwise) == (0, w), "the top left goes to the bottom left")
        for turn in PageRotation.allCases {
            let there = turn.transform(width: w, height: h).affine
            let back = turn.inverse.transform(width: turn.swapsEdges ? h : w, height: turn.swapsEdges ? w : h).affine
            #expect(there.concatenating(back).isIdentity)
        }
    }

    // MARK: The index

    @Test("Pages moved to the trash in any order and restored in any order come back in the order they had")
    func restoringPutsPagesBack() throws {
        let index = Fixture.index(pages: 4)
        let ids = index.pageIDs
        for gone in [[1], [0], [3], [0, 1], [1, 0], [1, 2, 3], [3, 2, 1], [2, 0, 1], [0, 1, 2], [1, 3, 0]] {
            let trashed = gone.reduce(index) { $0.trashing(ids[$1], at: day) }
            #expect(trashed.pageIDs == ids.enumerated().filter { !gone.contains($0.offset) }.map(\.element))
            #expect(throws: Never.self) { try trashed.validated() }
            for back in [gone, gone.reversed(), gone.sorted()] {
                #expect(back.reduce(trashed) { $0.restoring(ids[$1]) } == index, "\(gone) back as \(back)")
            }
        }
    }

    @Test("A page restored after the page it followed moved follows it to its new place, and one whose page is gone goes to the end")
    func restoringAfterAMove() {
        let index = Fixture.index(pages: 4)
        let ids = index.pageIDs
        let trashed = index.trashing(ids[1], at: day)
        let moved = trashed.withPages([trashed.pages[1], trashed.pages[0], trashed.pages[2]])
        #expect(moved.restoring(ids[1]).pageIDs == [ids[2], ids[0], ids[1], ids[3]])
        let without = trashed.withPages(Array(trashed.pages.dropFirst()))
        #expect(without.restoring(ids[1]).pageIDs == [ids[2], ids[3], ids[1]])
    }

    @Test("A page in the list and in the trash at once refuses the notebook")
    func aPageInBothRefuses() {
        let index = Fixture.index(pages: 2)
        let both = index.trashing(index.pageIDs[1], at: day).withPages(index.pages)
        #expect(throws: NotebookIndexFault.duplicatePageID(index.pageIDs[1])) { try both.validated() }
    }

    // MARK: The space

    @Test("A page in the trash reads back with its bookmark, ink and layers, takes a write, and comes back whole")
    func trashSavesAndRestores() async throws {
        let scratch = try Scratch("trash-restore")
        let (store, plain, layer) = try await Fixture.populated(at: scratch.notebookURL)
        let page = plain.pageIDs[1]
        let index = plain.withBookmarks([PageBookmark(page: page, title: "Kept")])
        _ = try await store.save(SaveBatch(index: index, indexChanged: true, pages: []))

        let trashed = index.trashing(page, at: day)
        let report = try await store.save(SaveBatch(index: trashed, indexChanged: true, pages: []))
        #expect(report.indexWritten && report.omitted.isEmpty)
        let loaded = try await store.load()
        #expect(loaded.index == trashed)
        let held = try await store.loadPage(page)
        #expect(held.layers == [layer] && held.faults.isEmpty)
        #expect(try Ink(data: try #require(held.inkArchive)).shape == TestInk.drawing(strokes: 3, seed: 1).shape)

        // Ink the canvas reported last is saved after the page went.
        let write = PageWrite(
            file: PageFile(pageID: page, hasInk: true, layers: []), ink: .archive(TestInk.drawing(strokes: 5, seed: 2).dataRepresentation()), layerFiles: [])
        #expect(try await store.save(SaveBatch(index: trashed, indexChanged: false, pages: [write])).refusals.isEmpty)

        let patches = try await store.patches()
        _ = try await store.save(SaveBatch(index: trashed, indexChanged: true, pages: []))
        #expect(try await store.patches() == patches, "the same trash again sets nothing")

        _ = try await store.save(SaveBatch(index: index, indexChanged: true, pages: []))
        #expect(try await store.load().index == index)
        let back = try await store.loadPage(page)
        #expect(back.layers.isEmpty && back.faults.isEmpty)
        #expect(try Ink(data: try #require(back.inkArchive)).shape == TestInk.drawing(strokes: 5, seed: 2).shape)
    }

    @Test("A page moved to the trash before it was ever saved is there when the notebook opens")
    func anUnsavedPageInTheTrash() async throws {
        let scratch = try Scratch("trash-unsaved")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let new = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.grid))
        let intended = index.withPages(index.pages + [new]).trashing(new.id, at: day)
        _ = try await store.save(SaveBatch(index: intended, indexChanged: true, pages: [
            PageWrite(file: PageFile(pageID: new.id, hasInk: true, layers: []), ink: .archive(TestInk.drawing(strokes: 2).dataRepresentation()), layerFiles: []),
        ]))
        #expect(try await store.load().index == intended)
        #expect(try Ink(data: try #require(try await store.loadPage(new.id).inkArchive)).shape == TestInk.drawing(strokes: 2).shape)
    }

    @Test("A page that is only dead is not in the trash, and a page that leaves the trash without coming back is not either")
    func aDeadPageIsNotInTheTrash() async throws {
        let scratch = try Scratch("trash-dead")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let (first, second) = (index.pageIDs[0], index.pageIDs[1])
        let kept = index.withPages(index.pages.filter { $0.id != first })
        _ = try await store.save(SaveBatch(index: kept, indexChanged: true, pages: []))
        #expect(try await store.load().index == kept)
        #expect(try await store.loadPage(first).faults == [.missingPageFile])

        _ = try await store.save(SaveBatch(index: kept.trashing(second, at: day), indexChanged: true, pages: []))
        let neither = kept.withPages(kept.pages.filter { $0.id != second })
        _ = try await store.save(SaveBatch(index: neither, indexChanged: true, pages: []))
        #expect(try await store.load().index == neither)
    }

    @Test("A rotated page saves and loads rotated")
    func rotationSaves() async throws {
        let scratch = try Scratch("rotation-save")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let record = index.pages[0]
        let rotated = index.withPages([record.with(paper: record.paper, geometry: record.geometry.rotated(by: .counterclockwise))] + index.pages.dropFirst())
        _ = try await store.save(SaveBatch(index: rotated, indexChanged: true, pages: []))
        #expect(try await store.load().index == rotated)
    }
}
