import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

private extension SpaceStore {
    func kinds(under page: PageID) throws -> [String?] { try space.tree(page.raw, includingDead: true).map(\.kind) }
}

/// A page's plies, which a person knows as its layers (`Docs/Contract.md`, *A
/// page can be in plies*): what each change does with what is on them, what
/// the notebook does with one, what is kept, and who sees which.
@Suite("Plies")
@MainActor
struct PlyTests {
    private static let page = PageID()

    nonisolated static func line(_ y: Double, from x: Double = 100, to end: Double = 300, at time: Int64 = 1_000, width: CGFloat = 3) -> InkStroke {
        TestInk.line(from: CGPoint(x: x, y: y), to: CGPoint(x: end, y: y), width: width).renewed(at: time)
    }

    private static func strip(_ x: Double, _ y: Double, raised: Int64? = nil) -> Layer {
        Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 80, height: 28)), payload: .tape(TapeLayer(color: TapeLayer.colors[0])), raised: raised)
    }

    private static func note(_ x: Double, _ y: Double, raised: Int64 = 5_000) -> Layer {
        Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: 120, height: 90)), payload: .sticky(StickyNote(width: 120, height: 90, color: StickyNote.colors[0])), raised: raised)
    }

    /// The page with `strokes` written on whichever ply is written on.
    private static func writing(_ strokes: [InkStroke], on page: PageRevision) -> PageRevision {
        PageRevision(ink: Ink(strokes: page.ink.strokes + strokes), layers: page.layers, plies: page.plies)
    }

    /// A stroke by where it is, since one moved to another ply is a new one.
    private static func places(_ ink: Ink) -> Set<CGFloat> { Set(ink.strokes.map { $0.pagePoints[0].y }) }

    private static func ids(_ page: PageRevision) -> [Set<StrokeID>] { page.everyContent.map { Set($0.ink.strokes.map(\.id)) } }

    // MARK: The model

    @Test("A page has none until a second is added, which goes over it and is written on; hiding or locking that writes on the nearest above, or else beneath")
    func whichIsWrittenOn() throws {
        let one = Self.line(100), bare = PageRevision(ink: Ink(strokes: [one]), layers: [])
        #expect(bare.everyPly.isEmpty && bare.beside == .none && bare.read == bare.content && bare.flat == bare.content)
        var page = try #require(bare.editing(.add, on: Self.page))
        #expect(page.everyPly.map(\.ply.name) == ["Layer 1", "Layer 2"] && page.everyPly[0].ply.id == PlyID(ownOf: Self.page))
        #expect(page.writtenOn == page.everyPly[1].ply.id && page.ink.strokes.isEmpty && page.beside.below.map(\.content.ink.strokes) == [[one]])
        page = try #require(page.editing(.add, on: Self.page))
        let ids = page.everyPly.map(\.ply.id)
        #expect(page.everyPly.map(\.ply.name) == ["Layer 1", "Layer 2", "Layer 3"])
        page = try #require(page.writing(on: ids[1])?.editing(.lock(ids[1], true), on: Self.page))
        #expect(page.writtenOn == ids[2], "the one above")
        page = try #require(page.editing(.hide(ids[2], true), on: Self.page))
        #expect(page.writtenOn == ids[0], "none above, so the nearest beneath that can be")
        #expect(page.writing(on: ids[1]) == nil && page.writing(on: ids[2]) == nil)
        // None left: a new one for what is written next, and nobody is told
        // of it until there is something on it.
        page = try #require(page.editing(.lock(ids[0], true), on: Self.page))
        #expect(page.writtenOn == nil && page.everyPly.count == 3 && page.ink.strokes.isEmpty)
        let two = Self.line(200), written = Self.writing([two], on: page)
        #expect(written.everyPly.count == 4 && written.everyPly[3].ply.name == "Layer 4" && written.writtenOn == written.everyPly[3].ply.id)
        #expect(Self.ids(written) == [[one.id], [], [], [two.id]])
        // And one that is unlocked again is the one, with the spare gone.
        page = try #require(page.editing(.lock(ids[1], false), on: Self.page))
        #expect(page.writtenOn == ids[1] && page.everyPly.map(\.ply.id) == ids)
    }

    @Test("A name of nothing, a ply that isn't there, one seen through past ninety, the last one deleted and what is already so change nothing")
    func whatIsRefused() throws {
        let bare = PageRevision(ink: Ink(strokes: [Self.line(100)]), layers: []), own = PlyID(ownOf: Self.page)
        #expect(bare.editing(.delete(own), on: Self.page) == nil && bare.editing(.name(own, "  "), on: Self.page) == nil)
        #expect(bare.editing(.hide(PlyID(), true), on: Self.page) == nil && bare.editing(.hide(own, false), on: Self.page) == nil)
        #expect(bare.editing(.seeThrough(own, 91), on: Self.page) == nil && bare.editing(.move(own, to: 1), on: Self.page) == nil)
        #expect(bare.moving(.region([bare.ink.strokes[0].id], []), to: own) == nil)
        // The page itself can be named, hidden, locked and seen through alone.
        let named = try #require(bare.editing(.name(own, " Drawing "), on: Self.page))
        #expect(named.everyPly.map(\.ply.name) == ["Drawing"] && named.ink == bare.ink)
        #expect(try #require(named.editing(.name(own, String(repeating: "a", count: 300)), on: Self.page)).everyPly[0].ply.name.count == Ply.longestName)
        #expect(try #require(bare.editing(.hide(own, true), on: Self.page)).beside == Beside(below: [], above: [], opacity: 1), "hidden, it is in no picture")
    }

    @Test("Five thousand changes at random leave one ply written on that can be, every stroke where it was put, and the plies in the order they were given")
    func anything() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<25 {
            var page = PageRevision(ink: Ink(), layers: []), order: [PlyID] = [], on: [PlyID: Set<CGFloat>] = [:]
            let own = PlyID(ownOf: Self.page)
            for step in 0..<200 {
                let every = page.everyPly, any = every.randomElement(using: &random)?.ply.id ?? own
                switch Int.random(in: 0..<16, using: &random) {
                case 0, 1, 2, 3, 4:
                    let stroke = Self.line(Double(10 + 3 * step), at: Int64(step))
                    let was = page.writtenOn
                    page = Self.writing([stroke], on: page)
                    if page.plies == nil {
                        on[own, default: []].insert(stroke.pagePoints[0].y)
                        continue
                    }
                    let to = try #require(page.writtenOn)
                    if was == nil { order.append(to) }
                    on[to, default: []].insert(stroke.pagePoints[0].y)
                case 5, 6:
                    if let next = page.writing(on: any) { page = next; #expect(page.writtenOn == any) }
                case 7, 8:
                    guard page.plies != nil, let from = page.writtenOn, let next = page.moving(.region(Set(page.ink.strokes.prefix(2).map(\.id)), []), to: any) else { continue }
                    let gone = Self.places(Ink(strokes: Array(page.ink.strokes.prefix(2))))
                    on[from]?.subtract(gone)
                    on[any, default: []].formUnion(gone)
                    page = next
                    #expect(page.writtenOn == from)
                default:
                    let edit: PlyEdit = switch Int.random(in: 0..<8, using: &random) {
                    case 0, 1: .add
                    case 2: .name(any, "N\(step)")
                    case 3: .hide(any, Bool.random(using: &random))
                    case 4: .lock(any, Bool.random(using: &random))
                    case 5: .seeThrough(any, Int.random(in: -5...100, using: &random))
                    case 6: .move(any, to: Int.random(in: -1...5, using: &random))
                    default: .delete(any)
                    }
                    guard let next = page.editing(edit, on: Self.page) else { continue }
                    if order.isEmpty { order = [own] }
                    switch edit {
                    case .add: order.insert(try #require(next.writtenOn), at: page.writtenOn.flatMap(order.firstIndex).map { $0 + 1 } ?? order.count)
                    case .move(let id, let to): order.insert(order.remove(at: try #require(order.firstIndex(of: id))), at: to)
                    case .delete(let id):
                        order.removeAll { $0 == id }
                        on[id] = nil
                    default: break
                    }
                    page = next
                }
                guard page.plies != nil else { continue }
                let now = page.everyPly
                try #require(now.map(\.ply.id) == order, "after \(step)")
                for (ply, content) in now { #expect(Self.places(content.ink) == on[ply.id] ?? []) }
                #expect(now.allSatisfy { $0.ply.fault == nil } && !now.isEmpty)
                if let written = page.writtenOn { #expect(now.first { $0.ply.id == written }!.ply.takesWriting) } else { #expect(!now.contains { $0.ply.takesWriting } && page.content.isEmpty) }
                #expect(Set(page.read.ink.strokes.map(\.id)) == now.filter { !$0.ply.isHidden }.reduce(into: Set()) { $0.formUnion($1.content.ink.strokes.map(\.id)) })
                #expect(page.mapping { $0 } == page)
            }
        }
    }

    @Test("Moved to another ply, a strip and a note go with what is written on the note, over what is there and as they lay; a stroke on a note that stays is let go of")
    func movingToAnother() throws {
        let strip = Self.strip(50, 50), note = Self.note(300, 300), stays = Self.note(50, 500)
        func on(_ note: Layer, at time: Int64) throws -> InkStroke {
            let place = note.placement.affine
            let paper = try #require(note.paper(of: nil))
            return try #require(Self.line(0, at: time).transformed(by: CGAffineTransform(translationX: place.tx - 80, y: place.ty + 40))?.held(by: paper))
        }
        let written = try on(note, at: 6_000), left = try on(stays, at: 6_001), loose = Self.line(150, at: 900)
        var page = PageRevision(ink: Ink(), layers: [Self.strip(0, 0)])
        page = try #require(page.editing(.add, on: Self.page))
        let ids = page.everyPly.map(\.ply.id)
        page = PageRevision(ink: Ink(strokes: [loose, written, left]), layers: [strip, note, stays], plies: page.plies)
        let moved = try #require(page.moving(.region([left.id], [strip.id, note.id]), to: ids[0]))
        #expect(moved.writtenOn == ids[1] && moved.ink.strokes.map(\.id) == [loose.id] && moved.layers == [stays])
        let there = moved.everyPly[0].content
        #expect(there.layers.map(\.id) == page.everyPly[0].content.layers.map(\.id) + [strip.id, note.id])
        #expect(there.ink.strokes.count == 2 && there.ink.strokes.contains { $0.hold?.layer == note.id && $0.samples == written.samples })
        #expect(there.ink.strokes.contains { $0.hold == nil && $0.samples == left.samples })
        // One that is hidden or locked takes nothing.
        let locked = try #require(page.editing(.lock(ids[0], true), on: Self.page))
        #expect(locked.moving(.layer(strip.id), to: ids[0]) == nil)
    }

    // MARK: The notebook

    private func ready(_ name: String, _ strokes: [InkStroke] = [], layers: [Layer] = []) async throws -> (Scratch, Notebook, PageID) {
        let (scratch, notebook, page) = try await readyPage(name)
        if !layers.isEmpty { try notebook.insertLayers(layers, on: page) }
        if !strokes.isEmpty { notebook.inkChanged(on: page, Ink(strokes: strokes)) }
        return (scratch, notebook, page)
    }

    private func content(_ notebook: Notebook, _ page: PageID) throws -> PageContent { try #require(notebook.state(of: page)?.content) }

    private func write(_ strokes: InkStroke..., in notebook: Notebook, _ page: PageID) throws {
        notebook.inkChanged(on: page, Ink(strokes: try content(notebook, page).ink.strokes + strokes))
    }

    private func reopened(_ notebook: Notebook, _ scratch: Scratch, _ page: PageID) async throws -> PageRevision {
        #expect(await notebook.close() == .clean)
        return try await read(scratch, page)
    }

    private func read(_ scratch: Scratch, _ page: PageID) async throws -> PageRevision {
        guard case .ready(let content) = await Notebook.decode(try await NotebookStore.at(scratch.notebookURL).loadPage(page)) else { throw FormatFault.invalidWrite("does not read") }
        return content.revision
    }

    /// All that is kept of a page: not which ply is written on, nor how a
    /// save lists its strokes.
    private func kept(_ page: PageRevision) -> [[String]] {
        func said(_ content: PlyContent) -> [String] { content.layers.map { "\($0)" } + content.ink.strokes.map { "\($0.id) \($0.transform) \(String(describing: $0.hold))" }.sorted() }
        return page.plies == nil ? [said(page.content)] : page.everyPly.map { ["\($0.ply)"] + said($0.content) }
    }

    @Test("A page nobody gave one is written as it always was: no ply is under it, whatever is done to it")
    func aPageWithNone() async throws {
        let (scratch, notebook, page) = try await ready("ply-none", [Self.line(100)], layers: [Self.note(200, 200)])
        #expect(notebook.plies(on: page) == Notebook.Plies(all: [Ply(id: PlyID(ownOf: page), name: "Layer 1")], writtenOn: PlyID(ownOf: page)))
        await notebook.flush()
        let bytes = try await NotebookStore.at(scratch.notebookURL).loadPage(page)
        #expect(bytes.plies.isEmpty && notebook.state(of: page)?.content?.plies == nil)
        let space = try SpaceStore(base: scratch.root)
        #expect(try await space.kinds(under: page).contains("ply") == false)
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("What is written goes on the one that is written on, and all of it is saved and read back: the page's own first, what is hidden and locked and seen through, and a note with its ink on another")
    func saving() async throws {
        let first = Self.line(100), strip = Self.strip(20, 20)
        let (scratch, notebook, page) = try await ready("ply-save", [first], layers: [strip])
        try notebook.editPlies(.add, on: page)
        let added = try #require(notebook.plies(on: page)?.writtenOn)
        try write(Self.line(200, at: 2_000), in: notebook, page)
        let note = Self.note(300, 300)
        try notebook.insertLayers([note], on: page)
        let paper = try #require(note.paper(of: nil))
        try write(try #require(Self.line(340, from: 310, to: 380, at: 7_000).held(by: paper)), in: notebook, page)
        try notebook.editPlies(.name(added, "Labels"), on: page)
        try notebook.editPlies(.seeThrough(added, 40), on: page)
        await notebook.flush()
        let filed = kept(try await read(scratch, page)), held = kept(try content(notebook, page).revision)
        for (one, other) in zip(filed.joined(), held.joined()) where one != other { Issue.record("read \(one)\nheld \(other)") }
        #expect(filed.map(\.count) == held.map(\.count))
        try notebook.editPlies(.hide(PlyID(ownOf: page), true), on: page)
        try notebook.editPlies(.lock(added, true), on: page)
        #expect(notebook.plies(on: page)?.writtenOn == nil)
        await notebook.flush()
        #expect(try await read(scratch, page).everyPly.count == 2, "nothing is kept of the one that waits")
        try write(Self.line(300, at: 9_000), in: notebook, page)
        #expect(notebook.nextUndo == .strokes(1))
        let whole = try content(notebook, page).revision, again = try await reopened(notebook, scratch, page)
        #expect(kept(again) == kept(whole))
        #expect(again.everyPly.map(\.ply.name) == ["Layer 1", "Labels", "Layer 3"] && again.everyPly.map(\.ply.seenThrough) == [0, 40, 0])
        #expect(again.everyPly.map(\.content.ink.strokes.count) == [1, 2, 1] && again.everyPly.map(\.content.layers.count) == [1, 1, 0])
        #expect(again.writtenOn == again.everyPly[2].ply.id, "the topmost that can be")
        withExtendedLifetime(scratch) {}
    }

    @Test("Three hundred changes at random: every one is one step, undo goes back through all of them to the page as it was and redo to the end, and what is saved between is what is there")
    func undoing() async throws {
        let (scratch, notebook, page) = try await ready("ply-undo", [Self.line(50)], layers: [Self.strip(300, 40)])
        await notebook.flush()
        var random = SystemRandomNumberGenerator(), seen = [kept(try content(notebook, page).revision)]
        for step in 0..<90 {
            let plies = try #require(notebook.plies(on: page)), any = plies.all.randomElement(using: &random)!.id
            let before = try content(notebook, page).revision
            switch Int.random(in: 0..<14, using: &random) {
            case 0, 1, 2: try write(Self.line(Double(step * 7), at: Int64(10_000 + step)), in: notebook, page)
            case 3: try notebook.insertLayers([Self.strip(Double(step), 200, raised: Bool.random(using: &random) ? Int64(20_000 + step) : nil)], on: page)
            case 4: _ = try notebook.move(.region(Set(before.ink.strokes.map(\.id)), before.layers.map(\.id)), to: any, on: page)
            case 5: _ = try notebook.write(on: any, of: page)
            case 6, 7: try notebook.editPlies(.add, on: page)
            case 8: try notebook.editPlies(.hide(any, Bool.random(using: &random)), on: page)
            case 9: try notebook.editPlies(.lock(any, Bool.random(using: &random)), on: page)
            case 10: try notebook.editPlies(.seeThrough(any, Int.random(in: 0...90, using: &random)), on: page)
            case 11: try notebook.editPlies(.move(any, to: Int.random(in: 0..<plies.all.count, using: &random)), on: page)
            case 12: try notebook.editPlies(.delete(any), on: page)
            default: try notebook.rotatePage(page, by: .clockwise)
            }
            let now = kept(try content(notebook, page).revision)
            if now != seen.last { seen.append(now) }
            if step.isMultiple(of: 9) {
                await notebook.flush()
                #expect(kept(try await read(scratch, page)) == now, "after \(step)")
            }
        }
        // Hiding one to write on it, or rotating, can come to the same page.
        for was in seen.dropLast().reversed() {
            while notebook.canUndo, kept(try content(notebook, page).revision) != was { _ = notebook.undo() }
            try #require(kept(try content(notebook, page).revision) == was)
        }
        await notebook.flush()
        #expect(kept(try await read(scratch, page)) == seen[0])
        while notebook.canRedo { _ = notebook.redo() }
        #expect(kept(try content(notebook, page).revision) == seen.last)
        #expect(kept(try await reopened(notebook, scratch, page)) == seen.last)
        withExtendedLifetime(scratch) {}
    }

    @Test("Choosing one to write on is no edit and is remembered while the notebook is open; a hidden one is shown for it, a locked one is not taken")
    func choosing() async throws {
        let (scratch, notebook, page) = try await ready("ply-choose", [Self.line(50)])
        notebook.appendPage(after: page)
        let other = notebook.pageIDs[1]
        try notebook.editPlies(.add, on: page)
        try write(Self.line(90), in: notebook, page)
        await notebook.flush()
        let ids = try #require(notebook.plies(on: page)).all.map(\.id), version = notebook.contentVersion(of: page), undo = notebook.nextUndo
        #expect(try notebook.write(on: ids[0], of: page))
        let isDirty = try content(notebook, page).isDirty
        #expect(notebook.contentVersion(of: page) == version && notebook.nextUndo == undo && !isDirty)
        #expect(notebook.plies(on: page)?.writtenOn == ids[0])
        // The page leaves memory and is read again.
        notebook.windowChanged(to: [other])
        notebook.retired(page, finalInk: nil)
        notebook.prune()
        #expect(notebook.state(of: page)?.content == nil)
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        #expect(notebook.plies(on: page)?.writtenOn == ids[0])
        try notebook.editPlies(.hide(ids[1], true), on: page)
        #expect(try notebook.write(on: ids[1], of: page))
        #expect(notebook.plies(on: page)?.writtenOn == ids[1] && notebook.plies(on: page)?.all[1].isHidden == false && notebook.nextUndo == .showedPly)
        try notebook.editPlies(.lock(ids[0], true), on: page)
        let isTaken = try notebook.write(on: ids[0], of: page)
        #expect(!isTaken)
        #expect(notebook.plies(on: page)?.writtenOn == ids[1])
        withExtendedLifetime(scratch) {}
    }

    @Test("Undo says what it took back of the layers")
    func undoSays() async throws {
        let (scratch, notebook, page) = try await ready("ply-says", [Self.line(50)])
        try notebook.editPlies(.add, on: page)
        #expect(notebook.nextUndo == .addedPly)
        try write(Self.line(90), in: notebook, page)
        #expect(notebook.nextUndo == .strokes(1))
        let ids = try #require(notebook.plies(on: page)).all.map(\.id), written = try content(notebook, page).ink.strokes[0].id
        #expect(try notebook.move(.region([written], []), to: ids[0], on: page))
        #expect(notebook.nextUndo == .movedToPly)
        #expect(try content(notebook, page).ink.strokes.isEmpty)
        try notebook.editPlies(.hide(ids[0], true), on: page)
        #expect(notebook.nextUndo == .hidPly)
        try notebook.editPlies(.delete(ids[0]), on: page)
        #expect(notebook.nextUndo == .deletedPly)
        #expect(try content(notebook, page).revision.isEmpty)
        #expect(notebook.undo() == page && notebook.undo() == page && notebook.undo() == page)
        #expect(try content(notebook, page).ink.strokes.map(\.id) == [written], "and the one it was on is written on again")
        withExtendedLifetime(scratch) {}
    }

    @Test("Clear page and Delete items take what is on the one written on and nothing of another")
    func clearing() async throws {
        let (scratch, notebook, page) = try await ready("ply-clear", [Self.line(50), Self.line(70)], layers: [Self.strip(200, 200)])
        try notebook.editPlies(.add, on: page)
        #expect(notebook.itemCounts(on: page).isEmpty)
        try write(Self.line(90), in: notebook, page)
        #expect(notebook.itemCounts(on: page).values.reduce(0, +) == 1)
        try notebook.deleteItems(Set(PageItemKind.allCases), on: page)
        let left = try content(notebook, page).revision
        #expect(left.everyPly.map(\.content.ink.strokes.count) == [2, 0])
        withExtendedLifetime(scratch) {}
    }

    // MARK: Copies

    @Test("A page duplicated, one copied and pasted, and a notebook in a file have every ply as it is, each an identity of its own, the lowest the page's")
    func copies() async throws {
        let (scratch, notebook, page) = try await ready("ply-copies", [Self.line(50)], layers: [Self.note(300, 300)])
        try notebook.editPlies(.add, on: page)
        try write(Self.line(90), in: notebook, page)
        try notebook.editPlies(.add, on: page)
        try write(Self.line(120), in: notebook, page)
        let ids = try #require(notebook.plies(on: page)).all.map(\.id)
        try notebook.editPlies(.hide(ids[2], true), on: page)
        try notebook.editPlies(.seeThrough(ids[1], 30), on: page)
        let whole = try content(notebook, page).revision
        func isCopy(_ copy: PageRevision, of page: PageID, _ what: Comment) {
            #expect(copy.everyPly.map(\.ply.name) == whole.everyPly.map(\.ply.name) && copy.everyPly.map(\.ply.isHidden) == [false, false, true] && copy.everyPly.map(\.ply.seenThrough) == [0, 30, 0], what)
            #expect(copy.everyPly.map(\.content.ink.strokes.count) == [1, 1, 1] && copy.everyPly.map(\.content.layers.count) == [1, 0, 0], what)
            #expect(copy.everyPly.first?.ply.id == PlyID(ownOf: page) && Set(copy.everyPly.map(\.ply.id)).isDisjoint(with: ids), what)
        }
        let twin = try await notebook.duplicatePage(page)
        await notebook.flush()
        isCopy(try await read(scratch, twin), of: twin, "duplicated")

        let record = try #require(notebook.index.record(of: page))
        let copied = CopiedPage(source: notebook.notebookID, geometry: record.geometry, paper: record.paper, content: whole, assets: [:])
        let (away, other, first) = try await readyPage("ply-copies-there")
        let pasted = try await other.pastePage(try CopiedPage(try copied.data()), after: first)
        await other.flush()
        isCopy(try await read(away, pasted), of: pasted, "pasted")
        #expect(other.undo() != nil && !other.pageIDs.contains(pasted) && other.redo() != nil)
        await other.flush()
        isCopy(try await read(away, pasted), of: pasted, "and again")

        let data = try #require(try await notebook.store.spud(named: "Heart")), library = Library(store: try LibraryStore(base: away.root.appendingPathComponent("L")))
        let item = try #require(try await library.importSpud(data, named: "", in: "") { _, _ in })
        let store = try await library.store.notebookStore(at: item.relativePath), brought = try await store.load().index.pages[0].id
        guard case .ready(let content) = await Notebook.decode(try await store.loadPage(brought)) else { Issue.record("does not read"); return }
        isCopy(content.revision, of: brought, "from a file")
        withExtendedLifetime((scratch, away)) {}
    }

    // MARK: Tasks

    @Test("A task is on one ply and goes to another whole; Home's list has those in sight, with a locked one's as locked, and ticks one where it lies as one step; a copy of the page has them all")
    func tasks() async throws {
        let (scratch, notebook, page) = try await readyPage("ply-tasks")
        func made(_ y: Double) throws -> TaskID {
            let words = PageTaskTests.line(2, at: 200, y)
            notebook.inkChanged(on: page, Ink(strokes: try content(notebook, page).ink.strokes + words))
            let before = Set(try content(notebook, page).ink.tasks.map(\.id))
            guard case .accepted = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { throw CancellationError() }
            return try #require(content(notebook, page).ink.tasks.first { !before.contains($0.id) }).id
        }
        func listed() throws -> [ListedTask] { try #require(notebook.heldTasks[page]) }
        func kept() async throws -> [ListedTask] {
            await notebook.flush()
            return try await NotebookStore.at(scratch.notebookURL).space.listedTasks(of: notebook.notebookID)[page] ?? []
        }
        let low = try made(200)
        try notebook.editPlies(.add, on: page)
        let list = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 100, y: 500, width: 200, height: 40), runs: [TextRun(string: "eggs", style: .body)], alignment: .leading, paragraphs: [.todo]
        )))
        try notebook.insertLayer(list, on: page)
        try notebook.editPlies(.add, on: page)
        let top = try made(350), ids = try #require(notebook.plies(on: page)).all.map(\.id)
        #expect(try listed().map(\.id) == [.written(low), .written(top), .typed(list.id, 0)])
        #expect(try await kept() == listed())

        // Ticked from the list, on whichever it is.
        for task in try listed() { #expect(await notebook.tick(task.id, true, on: page)) }
        #expect(try listed().count { $0.isDone } == 3 && notebook.plies(on: page)?.writtenOn == ids[2])
        #expect(try await kept() == listed())
        _ = notebook.undo()
        #expect(try listed().map(\.isDone) == [true, true, false], "the last of the three")
        _ = notebook.undo()
        #expect(notebook.nextUndo == .task, "one on another ply than the one written on")
        _ = notebook.undo()
        #expect(try listed().allSatisfy { !$0.isDone })

        // Hidden, it is not listed; locked, it can't be ticked.
        try notebook.editPlies(.hide(ids[1], true), on: page)
        try notebook.editPlies(.lock(ids[0], true), on: page)
        #expect(try listed().map(\.id) == [.written(low), .written(top)] && listed().map(\.isLocked) == [true, false])
        #expect(try await kept() == listed())
        let missed = await notebook.tick(.written(low), true, on: page), gone = await notebook.tick(.typed(list.id, 0), true, on: page)
        #expect(!missed && !gone && notebook.plies(on: page)?.writtenOn == ids[2])
        try notebook.editPlies(.lock(ids[0], false), on: page)
        try notebook.editPlies(.hide(ids[1], false), on: page)

        // To another, with its circle, its check and its day.
        let day = try #require(TaskDay("2026-12-24")), whole = CanvasSelection.strokes(Set(try content(notebook, page).ink.strokes(of: top).map(\.id)))
        guard case .accepted(let dated) = notebook.editSelection(on: page, whole, edit: .due(day)),
              case .accepted(let ticked) = notebook.editSelection(on: page, dated, edit: .tick(true)) else { Issue.record("refused"); return }
        #expect(try notebook.move(ticked, to: ids[0], on: page))
        #expect(try content(notebook, page).ink.isEmpty)
        let under = try #require(try content(notebook, page).revision.everyPly.first?.content.ink), moved = try #require(under.tasks.first { $0.due == day })
        #expect(under.tasks.count == 2 && under.isDone(moved.id) && moved.words.count == 2 && under.strokes.contains { $0.id == moved.id.circle })
        #expect(try await kept() == listed())

        // Seen through, it is flattened a task still.
        try notebook.editPlies(.seeThrough(ids[0], 40), on: page)
        let flat = try content(notebook, page).revision.flat.ink
        #expect(flat.tasks.count == 2 && Ink(strokes: flat.strokes).marked(flat.tasks) == flat)

        let twin = try await notebook.duplicatePage(page)
        notebook.windowChanged(to: notebook.pageIDs)
        try await waitUntil { notebook.state(of: twin)?.content != nil }
        await notebook.flush()
        let copied = try await NotebookStore.at(scratch.notebookURL).space.listedTasks(of: notebook.notebookID)[twin] ?? []
        #expect(try copied.map(\.isDone) == listed().map(\.isDone) && copied.map(\.due) == listed().map(\.due) && copied.count == 3)
        #expect(try Set(copied.map(\.id)).isDisjoint(with: listed().map(\.id)))
        let data = try #require(try await notebook.store.spud(named: "Tasks")), library = Library(store: try LibraryStore(base: scratch.root.appendingPathComponent("L")))
        let item = try #require(try await library.importSpud(data, named: "", in: "") { _, _ in })
        let store = try await library.store.notebookStore(at: item.relativePath), brought = try await store.load().index
        let there = try await store.space.listedTasks(of: brought.notebookID)
        #expect(there.count == 2 && there.values.allSatisfy { $0.count == 3 && $0.count { $0.isDone } == 1 })
        withExtendedLifetime(scratch) {}
    }

    // MARK: Two iPads

    @Test("Two iPads that each give a page its first have both; a name on one and an eye on the other are both kept; what one writes on a ply the other deletes is there with it, and nothing else of it")
    func twoiPads() async throws {
        let cloud = FakeCloud(), a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createNotebook(named: "Tests", in: "")
        let path = "Tests.tubernotes"
        func open<T>(_ iPad: FakeiPad, _ work: @MainActor (Notebook, PageID) async throws -> T) async throws -> T {
            let notebook = try await Notebook.open(store: iPad.library.notebookStore(at: path), schedule: fast), page = notebook.pageIDs[0]
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            let result = try await work(notebook, page)
            #expect(await notebook.close() == .clean)
            return result
        }
        func sync() async throws {
            for _ in 0..<2 {
                try await a.sync()
                try await b.sync()
            }
        }
        func met() async throws -> PageRevision {
            let one = try await open(a) { try self.content($0, $1).revision }, other = try await open(b) { try self.content($0, $1).revision }
            #expect(kept(one) == kept(other))
            return one
        }
        try await open(a) { notebook, page in notebook.inkChanged(on: page, Ink(strokes: [Self.line(50)])) }
        try await sync()
        for (iPad, y) in [(a, 100.0), (b, 200)] {
            try await open(iPad) { notebook, page in
                try notebook.editPlies(.add, on: page)
                try self.write(Self.line(y), in: notebook, page)
            }
        }
        try await sync()
        var both = try await met()
        #expect(both.everyPly.count == 3 && both.everyPly.map(\.content.ink.strokes.count) == [1, 1, 1])
        let ids = both.everyPly.map(\.ply.id)
        try await open(a) { notebook, page in
            try notebook.editPlies(.name(ids[1], "Labels"), on: page)
            try notebook.editPlies(.hide(ids[2], true), on: page)
        }
        try await open(b) { notebook, page in
            try notebook.editPlies(.seeThrough(ids[1], 50), on: page)
            try notebook.editPlies(.lock(ids[2], true), on: page)
        }
        try await sync()
        both = try await met()
        #expect(both.everyPly.map(\.ply) == [Ply(id: ids[0], name: "Layer 1"), Ply(id: ids[1], name: "Labels", seenThrough: 50), Ply(id: ids[2], name: both.everyPly[2].ply.name, isHidden: true, isLocked: true)])
        // One deletes the page's own and a second; the other writes on both.
        try await open(a) { notebook, page in
            try notebook.editPlies(.delete(ids[0]), on: page)
            try notebook.editPlies(.delete(ids[1]), on: page)
        }
        try await open(b) { notebook, page in
            #expect(try notebook.write(on: ids[1], of: page))
            try self.write(Self.line(300), in: notebook, page)
            #expect(try notebook.write(on: ids[0], of: page))
            try self.write(Self.line(400), in: notebook, page)
        }
        try await sync()
        both = try await met()
        #expect(Set(both.everyPly.map(\.ply.id)) == Set(ids) && both.everyPly.allSatisfy { $0.content.ink.strokes.count == 1 })
        // Written on from there, each is saved as itself.
        try await open(a) { notebook, page in
            #expect(try notebook.write(on: ids[1], of: page))
            try self.write(Self.line(500), in: notebook, page)
        }
        try await sync()
        both = try await met()
        #expect(both.everyPly.first { $0.ply.id == ids[1] }?.content.ink.strokes.count == 2)
        withExtendedLifetime((a, b)) {}
    }

    // MARK: What shows

    private static let small = PageGeometry(width: 200, height: 200)

    /// A band across the page at `y`, 20 points tall.
    private static func band(_ y: Double, from x: Double = 20, to end: Double = 180) -> InkStroke {
        TestInk.stroke(TestInk.polyline([CGPoint(x: x, y: y), CGPoint(x: end, y: y)]), width: 20)
    }

    private func page(_ own: [InkStroke], _ over: [InkStroke], _ edits: (([PlyID]) -> [PlyEdit])? = nil) throws -> PageRevision {
        var page = PageRevision(ink: Ink(strokes: own), layers: [])
        page = Self.writing(over, on: try #require(page.editing(.add, on: Self.page)))
        let ids = page.everyPly.map(\.ply.id)
        for edit in edits?(ids) ?? [] { page = try #require(page.editing(edit, on: Self.page)) }
        return page
    }

    @Test("In a picture a hidden one is not there, and one seen through is drawn whole and then thinned, no darker where it crosses itself")
    func pictures() async throws {
        let renderer = Renderer(assets: NoAssets())
        func drawn(_ page: PageRevision) async throws -> CGImage {
            try #require(await renderer.thumbnail(
                ThumbnailKey(page: PageID(), version: 0, appearance: .light), geometry: Self.small, paper: .drawn(.blank), layers: page.layers, ink: page.ink, beside: page.beside
            ))
        }
        func shade(_ image: CGImage, _ x: Double, _ y: Double) -> Int {
            let scale = Double(image.width) / 200
            return Int(pixel(image, x: Int(x * scale), y: Int(y * scale)).r)
        }
        let across = [Self.band(50)], cross = [Self.band(150), TestInk.stroke(TestInk.polyline([CGPoint(x: 100, y: 110), CGPoint(x: 100, y: 190)]), width: 20)]
        var image = try await drawn(try page(across, cross))
        #expect(shade(image, 100, 50) < 40 && shade(image, 60, 150) < 40 && shade(image, 100, 150) < 40 && shade(image, 60, 100) > 250)
        image = try await drawn(try page(across, cross) { [.hide($0[0], true)] })
        #expect(shade(image, 100, 50) > 250 && shade(image, 60, 150) < 40)
        // Whichever is written on, the picture is one.
        for isWritten in [true, false] {
            var see = try page(across, cross) { [.seeThrough($0[1], 60)] }
            if !isWritten { see = try #require(see.writing(on: see.everyPly[0].ply.id)) }
            image = try await drawn(see)
            #expect(abs(shade(image, 60, 150) - 153) < 12 && abs(shade(image, 60, 150) - shade(image, 100, 150)) < 6, "\(shade(image, 60, 150)) \(shade(image, 100, 150))")
            #expect(shade(image, 100, 50) < 40)
        }
    }

    @Test("The screen's picture of a page with none has nothing over it, and one in plies has those beneath with the paper and those above on nothing")
    func theScreensPicture() async throws {
        let renderer = Renderer(assets: NoAssets()), geometry = Self.small
        func composite(_ page: PageRevision) async throws -> Composite {
            try #require(await renderer.composite(geometry: geometry, paper: .drawn(.blank), layers: page.layers, beside: page.beside, scale: 1, appearance: .light))
        }
        let bare = try await composite(PageRevision(ink: Ink(strokes: [Self.band(50)]), layers: []))
        #expect(bare.over == nil && bare.opacity == 1 && bare.raised.isEmpty)
        var page = try page([Self.band(50)], [Self.band(150)])
        var made = try await composite(page)
        #expect(made.over == nil && made.opacity == 1 && pixel(made.image, x: 100, y: 50).r < 40 && pixel(made.image, x: 100, y: 150).r > 250, "the canvas draws the ink of the one written on")
        let again = try await composite(page)
        #expect(again.image !== made.image, "told from the last by being another")
        page = try #require(page.writing(on: page.everyPly[0].ply.id)?.editing(.seeThrough(page.everyPly[0].ply.id, 50), on: Self.page))
        made = try await composite(page)
        let over = try #require(made.over)
        #expect(made.opacity == 0.5 && pixel(over, x: 100, y: 150).a > 250 && pixel(over, x: 100, y: 50).a == 0 && pixel(made.image, x: 100, y: 150).r > 250)
    }

    @Test("The paper under a page in plies is the paper of a page with none, dots and rules and all, by day and by night", arguments: [DrawnPaper.dotted, .lined], [PageAppearance.light, .dark])
    func thePaper(pattern: DrawnPaper, appearance: PageAppearance) async throws {
        let renderer = Renderer(assets: NoAssets())
        func composite(_ page: PageRevision) async throws -> CGImage {
            try #require(await renderer.composite(
                geometry: Self.small, paper: .drawn(PageTemplate(pattern)), layers: page.layers, beside: page.beside, scale: 2, appearance: appearance
            )).image
        }
        let bare = try await composite(PageRevision(ink: Ink(), layers: [])), inPlies = try await composite(try page([Self.band(20)], []))
        var marked = false
        for y in stride(from: 100, to: 400, by: 1) {
            for x in 0..<120 {
                let paper = pixel(bare, x: x, y: y), there = pixel(inPlies, x: x, y: y)
                try #require(paper == there, "\(x), \(y)")
                if paper != pixel(bare, x: 1, y: 101) { marked = true }
            }
        }
        #expect(marked && pixel(inPlies, x: 200, y: 40) != pixel(bare, x: 200, y: 40))
    }

    @Test("Search, a PDF and what a page is read as have what is seen of every ply, and a hidden one's words are nowhere")
    func readers() async throws {
        let (scratch, notebook, page) = try await ready("ply-read", layers: [textLayer("beneath", rect: PageRect(x: 40, y: 40, width: 300, height: 60))])
        try notebook.editPlies(.add, on: page)
        try notebook.insertLayers([textLayer("above", rect: PageRect(x: 40, y: 140, width: 300, height: 60))], on: page)
        try notebook.editPlies(.add, on: page)
        try notebook.insertLayers([textLayer("secret", rect: PageRect(x: 40, y: 240, width: 300, height: 60))], on: page)
        try notebook.editPlies(.hide(try #require(notebook.plies(on: page)).all[2].id, true), on: page)
        let revision = try content(notebook, page).revision
        let words = revision.read.layers.compactMap { if case .text(let text) = $0.payload { text.string } else { nil } }
        #expect(words == ["beneath", "above"])
        let data = try #require(await notebook.renderer.pdf(pageCount: 1) { _ in (.letter, .drawn(.blank), revision.layers, revision.ink, revision.beside) })
        let text = try #require(PDFDocument(data: data)?.string)
        #expect(text.contains("beneath") && text.contains("above") && !text.contains("secret"))
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Going to another ply, the canvas is told what stays of the one left until the picture has it, and draws none of it twice")
    func crossing() throws {
        let one = Self.line(50), two = Self.line(90), bare = PageRevision(ink: Ink(strokes: [one]), layers: [])
        let added = Self.writing([two], on: try #require(bare.editing(.add, on: Self.page))), own = PlyID(ownOf: Self.page)
        var crossing = PlyCrossing(to: added, over: .none)
        #expect(crossing.drawn(added.ink).strokes.map(\.id) == [one.id, two.id], "the picture has neither yet")
        crossing = PlyCrossing(to: added, over: added.beside)
        #expect(crossing.drawn(added.ink).strokes.map(\.id) == [two.id])
        let back = try #require(added.writing(on: own))
        crossing = PlyCrossing(to: back, over: added.beside)
        #expect(crossing.drawn(back.ink).strokes.map(\.id) == [two.id], "what is written on now is in the picture still")
        crossing = PlyCrossing(to: added, over: added.beside)
        #expect(crossing.drawn(added.ink).strokes.map(\.id) == [two.id], "there and back before a picture came")
    }
}
