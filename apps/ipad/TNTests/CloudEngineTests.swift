import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNSync

@Suite("Backup and sync")
struct CloudEngineTests {
    private let cloud = FakeCloud()

    // MARK: Backup

    @Test("A backup restored on a new iPad has the folders, notebooks, ink, pictures, stars and trash")
    func restoresEverything() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createFolder(named: "School", in: "")
        let notes = try await a.library.createNotebook(named: "Notes", in: "School")
        let stroke = try await a.draw(in: notes.relativePath)
        let picture = Data((0..<5000).map { UInt8($0 & 255) })
        let asset = AssetRef(id: AssetID(), format: .heic)
        try await a.library.space.writeAsset(picture, asset, of: notes.notebookID!)
        try await a.library.setFavorite(notes.identity!, true)
        _ = try await a.library.createNotebook(named: "Old", in: "")
        _ = try await a.library.trash(at: "Old.tubernotes")
        a.settings["tn.theme"] = "\"slate\""
        a.settings.mine.withLock { $0["tn.editorChrome"] = Data("1".utf8) }
        try await a.backUp()

        let b = try await FakeiPad("B", cloud)
        b.settings["tn.theme"] = "\"macaron\""
        let backups = try await b.engine.backups()
        #expect(backups.map(\.name) == ["A"] && backups[0].documents == 2 && !backups[0].isThisDevice)
        let restored = try await b.engine.restore(backups[0].id)
        #expect(try await b.names == ["School", "School/Notes.tubernotes"])
        #expect(try await b.strokes(in: "School/Notes.tubernotes") == [stroke])
        #expect(try await b.library.space.readAsset(asset, of: notes.notebookID!) == picture)
        #expect(try await b.library.favorites() == [notes.identity!])
        #expect(try await b.library.listTrash().map(\.name) == ["Old"])
        #expect(b.settings["tn.theme"] == "\"slate\"")
        #expect(restored.ownSettings["tn.editorChrome"] == Data("1".utf8))
        #expect(restored.report.incomplete.isEmpty)
    }

    @Test("A restore joins what the iPad already has, and a name both use is kept twice")
    func restoresBesideWhatIsThere() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        let theirs = try await a.draw(in: "Notes.tubernotes")
        try await a.backUp()
        let b = try await FakeiPad("B", cloud)
        _ = try await b.library.createNotebook(named: "Notes", in: "")
        let own = try await b.draw(in: "Notes.tubernotes")
        _ = try await b.engine.restore(a.library.space.writer)
        #expect(try await b.names == ["Notes (1).tubernotes", "Notes.tubernotes"])
        let both = try await b.strokes(in: "Notes.tubernotes").union(try await b.strokes(in: "Notes (1).tubernotes"))
        #expect(both == [theirs, own])
    }

    @Test("A second backup sends only what changed, and one with no changes sends nothing")
    func sendsOnlyChanges() async throws {
        let a = try await FakeiPad("A", cloud)
        for name in ["One", "Two", "Three"] { _ = try await a.library.createNotebook(named: name, in: "") }
        try await a.backUp()
        cloud.forgetTraffic()
        try await a.backUp()
        #expect(cloud.writes.isEmpty)
        try await a.draw(in: "Two.tubernotes")
        try await a.backUp()
        #expect(cloud.writes.count == 2, "one pack and the list: \(cloud.writes)")
    }

    @Test("A backup cut off at any write leaves the one before it whole, and the next finishes it", arguments: 0..<6)
    func survivesBeingCutOff(after writes: Int) async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        let first = try await a.draw(in: "Notes.tubernotes")
        try await a.backUp()
        let second = try await a.draw(in: "Notes.tubernotes")
        for name in ["B", "C", "D"] { _ = try await a.library.createNotebook(named: name, in: "") }
        cloud.cut(after: writes)
        let finished = (try? await a.backUp()) != nil
        cloud.cut(after: nil)

        let early = try await FakeiPad("early", cloud)
        _ = try await early.engine.restore(a.library.space.writer)
        #expect(try await early.strokes(in: "Notes.tubernotes") == (finished ? [first, second] : [first]))

        try await a.backUp()
        let late = try await FakeiPad("late", cloud)
        _ = try await late.engine.restore(a.library.space.writer)
        #expect(try await late.strokes(in: "Notes.tubernotes") == [first, second])
        #expect(try await late.names == ["B.tubernotes", "C.tubernotes", "D.tubernotes", "Notes.tubernotes"])
    }

    @Test("Many small saves become few files, and the old ones go")
    func packsAreGathered() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        var drawn = Set<StrokeID>()
        for _ in 0..<CloudEngine.repackAt + 3 {
            drawn.insert(try await a.draw(in: "Notes.tubernotes"))
            try await a.backUp()
        }
        #expect(cloud.paths.filter { $0.hasPrefix("Notes/") }.count < 10, "\(cloud.paths)")
        let b = try await FakeiPad("B", cloud)
        _ = try await b.engine.restore(a.library.space.writer)
        #expect(try await b.strokes(in: "Notes.tubernotes") == drawn)
    }

    @Test("A notebook deleted for good can be brought back for 30 days, then its files go")
    func deletedIsKeptForAWhile() async throws {
        let clock = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
        let a = try await FakeiPad("A", cloud, now: { clock.withLock { $0 } })
        let made = try await a.library.createNotebook(named: "Notes", in: "")
        let stroke = try await a.draw(in: "Notes.tubernotes")
        try await a.backUp()
        _ = try await a.library.trash(at: "Notes.tubernotes")
        try await a.library.emptyTrash()
        try await a.backUp()
        let deleted = try await a.engine.backups()[0].deleted
        #expect(deleted.map(\.name) == ["Notes"])
        _ = try await a.engine.restore(deleted: made.notebookID!)
        #expect(try await a.strokes(in: "Notes.tubernotes") == [stroke])
        // It is a notebook like any other again.
        let later = try await a.draw(in: "Notes.tubernotes")
        try await a.backUp()
        #expect(try await a.engine.backups()[0].deleted.isEmpty)
        #expect(try await a.strokes(in: "Notes.tubernotes") == [stroke, later])

        _ = try await a.library.trash(at: "Notes.tubernotes")
        try await a.library.emptyTrash()
        try await a.backUp()
        clock.withLock { $0 += CloudEngine.keptFor + 60 }
        try await a.backUp()
        #expect(try await a.engine.backups()[0].deleted.isEmpty)
        let id = made.notebookID!.raw.uuidString
        #expect(!cloud.paths.contains { $0.contains(id) }, "\(cloud.paths)")
    }

    @Test("A file changed in the folder is refused, and the other notebooks still come back")
    func damageStaysWhereItIs() async throws {
        let a = try await FakeiPad("A", cloud)
        let bad = try await a.library.createNotebook(named: "Bad", in: "")
        _ = try await a.library.createNotebook(named: "Good", in: "")
        try await a.draw(in: "Good.tubernotes")
        try await a.backUp()
        let path = try #require(cloud.paths.first { $0.hasPrefix("Notes/") && $0.contains(bad.notebookID!.raw.uuidString) })
        var bytes = try #require(cloud.bytes(path))
        bytes[bytes.count / 2] ^= 1
        cloud.put(bytes, at: path)
        let b = try await FakeiPad("B", cloud)
        let restored = try await b.engine.restore(a.library.space.writer)
        #expect(restored.report.incomplete == [bad.notebookID!])
        #expect(try await b.strokes(in: "Good.tubernotes").count == 1)
    }

    // MARK: PDF copies

    @Test("Each notebook has a PDF under its own folders, which follows it and leaves with it")
    func pdfCopies() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createFolder(named: "Maths: 1/2".replacingOccurrences(of: "/", with: "-"), in: "")
        _ = try await a.library.createNotebook(named: "Notes?", in: "Maths: 1-2")
        _ = try await a.library.createNotebook(named: "Loose", in: "")
        func copies() -> [String] { cloud.paths.filter { $0.hasPrefix("PDF/") } }
        let render: @Sendable (NotebookID) async -> Data? = { Data($0.description.utf8) }
        try await a.engine.writeCopies(render)
        #expect(copies() == ["PDF/Loose.pdf", "PDF/Maths- 1-2/Notes-.pdf"])
        cloud.forgetTraffic()
        try await a.engine.writeCopies(render)
        #expect(cloud.writes.isEmpty)
        _ = try await a.library.rename(at: "Loose.tubernotes", to: "Tight")
        _ = try await a.library.trash(at: "Maths: 1-2/Notes?.tubernotes")
        try await a.engine.writeCopies(render)
        #expect(copies() == ["PDF/Tight.pdf"])
        // One that does not draw keeps the copy it had.
        try await a.draw(in: "Tight.tubernotes")
        try await a.engine.writeCopies { _ in nil }
        #expect(copies() == ["PDF/Tight.pdf"])
        _ = try await a.engine.encrypt(passphrase: "correct horse battery", rounds: 1000)
        cloud.forgetTraffic()
        try await a.engine.writeCopies(render)
        #expect(cloud.writes.isEmpty, "a PDF went to an encrypted folder")
        _ = try await a.engine.run(syncs: false)
        #expect(copies().isEmpty, "a PDF stayed readable in an encrypted folder")
    }

    @Test("Two names a service would take for one get two files")
    func copiesNeverMeet() {
        var taken = Set<String>()
        #expect(CloudEngine.path(for: "a?.tubernotes", taken: &taken) == "PDF/a-.pdf")
        #expect(CloudEngine.path(for: "A*.tubernotes", taken: &taken) == "PDF/A- (1).pdf")
        #expect(CloudEngine.path(for: "End. .tubernotes", taken: &taken) == "PDF/End. .pdf")
    }

    // MARK: Whose library it is

    @Test("An iPad set up from another's own backup writes under a name of its own")
    func aCopiedLibraryRenews() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.draw(in: "Notes.tubernotes")
        let b = try await FakeiPad("B", cloud, copying: a)
        #expect(await a.library.space.writer == b.library.space.writer)
        let fromA = try await a.draw(in: "Notes.tubernotes")
        let fromB = try await b.draw(in: "Notes.tubernotes")
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        #expect(await a.library.space.writer != b.library.space.writer)
        let strokes = try await a.strokes(in: "Notes.tubernotes")
        #expect(strokes.count == 3 && strokes.isSuperset(of: [fromA, fromB]))
        #expect(try await b.strokes(in: "Notes.tubernotes") == strokes)
    }

    @Test("An iPad put back to an earlier day gives nothing in the folder a second meaning")
    func aLibraryPutBackRenews() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.sync()
        // The same iPad, keychain and all, with its files as they were.
        let back = try await FakeiPad("A", cloud, copying: a)
        back.secrets.take(from: a.secrets)
        let lost = try await a.draw(in: "Notes.tubernotes")
        try await a.sync()
        let since = try await back.draw(in: "Notes.tubernotes")
        try await back.sync()
        #expect(try await back.strokes(in: "Notes.tubernotes") == [lost, since])
    }

    @Test("A locked keychain stops a copied library from writing at all")
    func aLockedKeychainWaits() async throws {
        let a = try await FakeiPad("A", cloud)
        let b = try await FakeiPad("B", cloud, copying: a)
        b.secrets.isLocked.withLock { $0 = true }
        await #expect(throws: CloudFault.keychain) { try await b.sync() }
        #expect(await a.library.space.writer == b.library.space.writer)
        #expect(cloud.paths.isEmpty)
    }

    // MARK: Sync

    @Test("Two iPads that each had a library end up with both, and one set of settings")
    func twoLibrariesBecomeOne() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        for (iPad, name) in [(a, "From A"), (b, "From B")] {
            _ = try await iPad.library.createFolder(named: "Shared", in: "")
            _ = try await iPad.library.createNotebook(named: name, in: "Shared")
        }
        a.settings["tn.theme"] = "\"slate\""
        b.settings["tn.theme"] = "\"macaron\""
        for _ in 0..<3 {
            try await a.sync()
            try await b.sync()
        }
        let names = try await a.names
        let theirs = try await b.names
        #expect(names.count == 4 && names == theirs, "\(names)")
        #expect(await a.library.space.root == b.library.space.root)
        #expect(a.settings["tn.theme"] == b.settings["tn.theme"])
        b.settings["tn.theme"] = "\"dusk\""
        try await b.sync()
        try await a.sync()
        #expect(a.settings["tn.theme"] == "\"dusk\"")
    }

    @Test("Two iPads that wrote on one whiteboard end up with both, in one tile and in others")
    func whiteboards() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createWhiteboard(named: "Ideas", in: "")
        let path = "Ideas.tubernotes"
        var drawn: Set<StrokeID> = [try await a.drawOnBoard(in: path, at: 10)]
        try await a.sync()
        try await b.sync()
        #expect(try await b.boardStrokes(in: path) == drawn)
        // Each writes in a tile neither has yet, and in the one both have.
        for x in [20, 5000] as [CGFloat] {
            drawn.insert(try await a.drawOnBoard(in: path, at: x))
            drawn.insert(try await b.drawOnBoard(in: path, at: x + 5))
        }
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        #expect(try await a.boardStrokes(in: path) == drawn)
        #expect(try await b.boardStrokes(in: path) == drawn)
    }

    @Test("Saved templates and what they print go along, and a deleted one goes everywhere")
    func savedTemplates() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        func artwork() throws -> (paper: PageTemplate, asset: TemplateAsset) {
            let ref = AssetRef(id: AssetID(), format: .pdf)
            return (PageTemplate(.grid, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0)), TemplateAsset(ref: ref, data: try Fixture.pdfData(pages: 1)))
        }
        let one = try artwork(), two = try artwork()
        let saved = try await a.library.saveTemplate(one.paper, named: "Planner", size: .letter, asset: one.asset)
        try await b.library.saveTemplate(two.paper, named: "Lab", size: .letter, asset: two.asset)
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        for iPad in [a, b] {
            #expect(Set(try await iPad.library.templates().map(\.name)) == ["Planner", "Lab"])
            #expect(try await iPad.library.templateAssets.readAsset(one.asset.ref) == one.asset.data)
            #expect(try await iPad.library.templateAssets.readAsset(two.asset.ref) == two.asset.data)
        }

        // A backup alone brings them to a new iPad.
        let c = try await FakeiPad("C", cloud)
        _ = try await c.engine.restore(a.library.space.writer)
        #expect(Set(try await c.library.templates().map(\.name)) == ["Planner", "Lab"])
        #expect(try await c.library.templateAssets.readAsset(one.asset.ref) == one.asset.data)

        try await a.library.deleteTemplate(saved.id)
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        for iPad in [a, b] {
            #expect(try await iPad.library.templates().map(\.name) == ["Lab"])
            #expect(try await iPad.library.space.assets(of: iPad.library.space.root) == [two.asset.ref])
        }
        #expect(!cloud.paths.contains { $0.contains(one.asset.ref.fileName) })
        #expect(cloud.paths.contains { $0.contains(two.asset.ref.fileName) })
    }

    @Test("Cards made and reviewed on two iPads apart are one deck, each answer in it and each iPad at the same schedule; they come back from a backup, and go with their notebook")
    func flashcards() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        let id = try #require(try await a.library.createNotebook(named: "Biology", in: "").notebookID)
        func together() async throws {
            for _ in 0..<2 {
                try await a.sync()
                try await b.sync()
            }
        }
        func card(_ made: Int64) -> Flashcard {
            let line = Ink(strokes: [TestInk.line(from: CGPoint(x: 0, y: 4), to: CGPoint(x: 60, y: 4), width: 2)])
            return Flashcard(question: ElementDrawing(ink: line, layers: []), answer: ElementDrawing(ink: line, layers: []), page: nil, made: made)
        }
        try await together()
        // Neither has seen the other's: two decks begun apart are one.
        let one = card(1), two = card(2)
        try await a.library.keep(one, in: id)
        try await b.library.keep(two, in: id)
        try await together()
        for iPad in [a, b] { #expect(try await iPad.library.cards(of: id).map(\.id) == [one.id, two.id]) }

        // Reviewed on a train, on both.
        let start = Date(timeIntervalSince1970: 1_798_000_000), day = 86_400.0
        let there = [CardReview(.good, at: start), CardReview(.good, at: start + 3 * day)], here = [CardReview(.again, at: start + 5 * day), CardReview(.good, at: start + 5 * day + 700)]
        for review in there { try await a.library.answer(one.id, review, in: id) }
        for review in here { try await b.library.answer(one.id, review, in: id) }
        try await b.library.pause(two.id, true, in: id)
        try await together()
        for iPad in [a, b] {
            let held = try await iPad.library.cards(of: id)
            #expect(held[0].standing == CardStanding(there + here) && held[0].reviews.count == 4 && held[1].isPaused)
        }
        // Changed on one while it is answered on the other: both stand.
        let changed = Flashcard(id: one.id, question: two.question, answer: ElementDrawing(ink: Ink(), layers: [textLayer("two")]), page: nil, made: one.made)
        try await a.library.keep(changed, in: id)
        try await b.library.answer(one.id, CardReview(.easy, at: start + 9 * day), in: id)
        try await together()
        for iPad in [a, b] {
            let held = try #require(try await iPad.library.cards(of: id).first)
            #expect(held.reviews.count == 5 && held.answer.words == "two" && held.standing == CardStanding(held.reviews))
        }
        // Deleted on one while it is answered on the other: it is gone.
        try await a.library.delete(one.id, in: id)
        try await b.library.answer(one.id, CardReview(.easy, at: start + 10 * day), in: id)
        try await together()
        for iPad in [a, b] { #expect(try await iPad.library.cards(of: id).map(\.id) == [two.id]) }

        let c = try await FakeiPad("C", cloud)
        _ = try await c.engine.restore(a.library.space.writer)
        #expect(try await c.library.cards(of: id).map(\.id) == [two.id])
        let path = try #require(try await a.library.list(folder: "").first { $0.notebookID == id }).relativePath
        try await a.library.deletePermanently(try await a.library.trash(at: path))
        try await together()
        for iPad in [a, b] { #expect(try await iPad.library.cards(of: id).isEmpty) }
    }

    @Test("Saved elements reach another iPad in the order they were put in and with their photos, come back from a backup, and take their photos when they go")
    func savedElements() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        func clipping() throws -> (drawing: ElementDrawing, ref: AssetRef, data: Data) {
            let ref = AssetRef(id: AssetID(), format: .pdf)
            let layer = Layer(
                id: LayerID(), transform: .unitSquare(to: PageRect(x: 0, y: 0, width: 60, height: 80)),
                payload: .pdf(PDFLayer(asset: ref, sourcePageIndex: 0, sourceExtent: SourceExtent(x: 0, y: 0, width: 612, height: 792, rotation: 0)))
            )
            let ink = Ink(strokes: [TestInk.line(from: CGPoint(x: 0, y: 90), to: CGPoint(x: 60, y: 90), width: 2)])
            return (ElementDrawing(ink: ink, layers: [layer]), ref, try Fixture.pdfData(pages: 1))
        }
        let one = try clipping(), two = try clipping()
        let axes = try await a.library.saveElement(one.drawing, named: "Axes", assets: [one.ref.fileName: one.data])
        let cell = try await a.library.saveElement(two.drawing, named: "Cell", assets: [two.ref.fileName: two.data])
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        try await b.library.moveElement(axes.id, before: cell.id)
        try await b.library.renameElement(cell.id, to: "Animal cell")
        for _ in 0..<2 {
            try await b.sync()
            try await a.sync()
        }
        for iPad in [a, b] {
            let held = try await iPad.library.elements()
            #expect(held.map(\.name) == ["Axes", "Animal cell"])
            #expect(held.map(\.drawing) == [axes.drawing, cell.drawing])
            #expect(try await iPad.library.assets(of: one.drawing) == [one.ref.fileName: one.data])
        }

        let c = try await FakeiPad("C", cloud)
        _ = try await c.engine.restore(a.library.space.writer)
        #expect(try await c.library.elements().map(\.name) == ["Axes", "Animal cell"])
        #expect(try await c.library.assets(of: two.drawing) == [two.ref.fileName: two.data])

        try await b.library.deleteElement(axes.id)
        for _ in 0..<2 {
            try await b.sync()
            try await a.sync()
        }
        for iPad in [a, b] {
            #expect(try await iPad.library.elements().map(\.name) == ["Animal cell"])
            #expect(try await iPad.library.space.assets(of: iPad.library.space.root) == [two.ref])
        }
        #expect(!cloud.paths.contains { $0.contains(one.ref.fileName) } && cloud.paths.contains { $0.contains(two.ref.fileName) })
    }

    @Test("A setting a later app wrote is left alone, not written over")
    func anUnreadableSettingIsKept() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        for iPad in [a, b] { iPad.settings["tn.pencil"] = "1" }
        try await a.sync()
        try await b.sync()
        b.settings.unreadable.withLock { $0 = ["tn.pencil"] }
        a.settings["tn.pencil"] = "{\"later\":1}"
        try await a.sync()
        try await b.sync()
        try await b.sync()
        try await a.sync()
        #expect(b.settings["tn.pencil"] == "1" && a.settings["tn.pencil"] == "{\"later\":1}")
    }

    @Test("A change waits while the notebook is open, and comes in once it is closed")
    func anOpenNotebookIsLeftAlone() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        let made = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.sync()
        try await b.sync()
        let stroke = try await a.draw(in: "Notes.tubernotes")
        try await a.sync()
        b.gate.open.withLock { $0 = [made.notebookID!] }
        #expect(try await b.sync().waiting == [made.notebookID!])
        #expect(try await b.strokes(in: "Notes.tubernotes").isEmpty)
        b.gate.open.withLock { $0 = [] }
        #expect(try await b.sync().waiting.isEmpty)
        #expect(try await b.strokes(in: "Notes.tubernotes") == [stroke])
    }

    @Test("Deleted for good on one iPad is gone from the other, unless it drew there since")
    func deletionTravels() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        for name in ["Done", "Busy"] { _ = try await a.library.createNotebook(named: name, in: "") }
        try await a.sync()
        try await b.sync()
        for name in ["Done", "Busy"] { _ = try await a.library.trash(at: "\(name).tubernotes") }
        try await a.library.emptyTrash()
        let stroke = try await b.draw(in: "Busy.tubernotes")
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        try await a.sync()
        for iPad in [a, b] {
            #expect(try await iPad.names.isEmpty)
            #expect(try await iPad.library.listTrash().map(\.name) == ["Busy"], "\(iPad.library.base)")
        }
        let entry = try await a.library.listTrash()[0]
        _ = try await a.library.recover(entry)
        #expect(try await a.strokes(in: "Busy.tubernotes") == [stroke])
    }

    @Test("Two moves that put folders inside each other lose neither, and what goes into a deleted folder comes back out")
    func treesThatCannotBeAreMended() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        for name in ["One", "Two", "Bin"] { _ = try await a.library.createFolder(named: name, in: "") }
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.sync()
        try await b.sync()
        _ = try await a.library.move(at: "One", toFolder: "Two")
        _ = try await a.library.trash(at: "Bin")
        try await a.library.emptyTrash()
        _ = try await b.library.move(at: "Two", toFolder: "One")
        _ = try await b.library.move(at: "Notes.tubernotes", toFolder: "Bin")
        for _ in 0..<3 {
            try await a.sync()
            try await b.sync()
        }
        let names = try await a.names
        let theirs = try await b.names
        #expect(names == theirs)
        #expect(names.contains("Notes.tubernotes") && names.count == 3, "\(names)")
    }

    @Test("Three iPads that sync in any order, over a network that drops, agree", arguments: 0..<8)
    func anyOrderConverges(seed: Int) async throws {
        var random = SeededRandom(seed: UInt64(seed) + 1)
        let iPads = [try await FakeiPad("A", cloud), try await FakeiPad("B", cloud), try await FakeiPad("C", cloud)]
        var drawn = 0
        for step in 0..<24 {
            let iPad = iPads[Int.random(in: 0..<3, using: &random)]
            let paths = try await iPad.names
            switch Int.random(in: 0..<5, using: &random) {
            case 0: _ = try await iPad.library.createNotebook(named: "N\(step % 3)", in: "")
            case 1, 2:
                if let path = paths.randomElement(using: &random) {
                    try await iPad.draw(in: path)
                    drawn += 1
                }
            default:
                cloud.cut(after: Int.random(in: 0..<3, using: &random) == 0 ? Int.random(in: 0..<5, using: &random) : nil)
                _ = try? await iPad.sync()
                cloud.cut(after: nil)
            }
        }
        for _ in 0..<3 { for iPad in iPads { try await iPad.sync() } }
        let names = try await iPads[0].names
        var strokes = 0
        for name in names { strokes += try await iPads[0].strokes(in: name).count }
        #expect(strokes == drawn, "a stroke was lost")
        for iPad in iPads.dropFirst() {
            #expect(try await iPad.names == names)
            for name in names { #expect(try await iPad.strokes(in: name) == iPads[0].strokes(in: name)) }
        }
        cloud.forgetTraffic()
        for iPad in iPads { try await iPad.sync() }
        #expect(cloud.writes.isEmpty, "iPads that agree still send: \(cloud.writes)")
    }

    // MARK: Encryption

    @Test("An encrypted folder holds nothing readable, and opens with the passphrase or the recovery key")
    func encryptedFolder() async throws {
        let a = try await FakeiPad("Secret iPad", cloud)
        _ = try await a.library.createNotebook(named: "Diary entry", in: "")
        let stroke = try await a.draw(in: "Diary entry.tubernotes")
        let recovery = try await a.engine.encrypt(passphrase: "correct horse battery", rounds: 1000)
        try await a.backUp()
        for path in cloud.paths where path != "TuberNotes.json" {
            let bytes = try #require(cloud.bytes(path))
            #expect(CloudKey.isSealed(bytes), "\(path) is in the clear")
            #expect(bytes.range(of: Data("Diary".utf8)) == nil && bytes.range(of: Data("Secret".utf8)) == nil)
        }
        let b = try await FakeiPad("B", cloud)
        #expect(try await b.engine.isLocked())
        await #expect(throws: CloudFault.locked) { try await b.backUp() }
        await #expect(throws: CloudFault.locked, "an iPad without the key threw it away") { try await b.engine.stopEncrypting() }
        await #expect(throws: CloudFault.wrongPassphrase) { try await b.engine.unlock(passphrase: "wrong horse battery") }
        try await b.engine.unlock(passphrase: "correct horse battery")
        _ = try await b.engine.restore(a.library.space.writer)
        #expect(try await b.strokes(in: "Diary entry.tubernotes") == [stroke])

        try await a.engine.changePassphrase(to: "another long passphrase")
        let c = try await FakeiPad("C", cloud)
        await #expect(throws: CloudFault.wrongPassphrase) { try await c.engine.unlock(passphrase: "correct horse battery") }
        let typed = try #require(RecoveryKey(recovery.text.lowercased().replacingOccurrences(of: "-", with: " ")))
        try await c.engine.unlock(recovery: typed)
        _ = try await c.engine.restore(a.library.space.writer)
        #expect(try await c.strokes(in: "Diary entry.tubernotes") == [stroke])
    }

    @Test("Turning encryption on replaces what was there in the clear, another iPad's and the deleted too")
    func encryptingLater() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        let gone = try await a.library.createNotebook(named: "Gone", in: "")
        for _ in 0..<2 {
            try await a.sync()
            try await b.sync()
        }
        let stroke = try await b.draw(in: "Notes.tubernotes")
        try await b.sync()
        _ = try await a.library.trash(at: "Gone.tubernotes")
        try await a.library.emptyTrash()
        try await a.sync()
        _ = try await a.engine.encrypt(passphrase: "correct horse battery", rounds: 1000)
        try await a.sync()
        for path in cloud.paths where path != "TuberNotes.json" {
            #expect(CloudKey.isSealed(try #require(cloud.bytes(path))), "\(path) is in the clear")
        }
        _ = try await a.engine.restore(deleted: gone.notebookID!)
        await #expect(throws: CloudFault.locked) { try await b.sync() }
        try await b.engine.unlock(passphrase: "correct horse battery")
        try await b.sync()
        #expect(try await b.strokes(in: "Notes.tubernotes") == [stroke])
    }

    @Test("A backup another iPad left in the clear is listed as that, and can be deleted")
    func leftInTheClear() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        _ = try await b.library.createNotebook(named: "Other", in: "")
        try await a.backUp()
        try await b.backUp()
        _ = try await a.engine.encrypt(passphrase: "correct horse battery", rounds: 1000)
        try await a.backUp()
        let listed = try await a.engine.backups()
        #expect(Set(listed.filter(\.isInClear).map(\.name)) == ["B"])
        #expect(Set(listed.filter { !$0.isInClear }.map(\.name)) == ["A"])
        let found = listed.first { $0.isInClear }
        let left = try #require(found)
        await #expect(throws: (any Error).self) { _ = try await a.engine.restore(left.id) }
        try await a.engine.removeBackup(left.id)
        for path in cloud.paths where path != "TuberNotes.json" {
            #expect(CloudKey.isSealed(try #require(cloud.bytes(path))), "\(path) is in the clear")
        }
    }

    @Test("A folder that says encryption is off is not believed until the person agrees")
    func downgradeIsRefused() async throws {
        let a = try await FakeiPad("A", cloud)
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        _ = try await a.engine.encrypt(passphrase: "correct horse battery", rounds: 1000)
        try await a.backUp()
        let about = cloud.bytes("TuberNotes.json")
        cloud.put(Data(#"{"format":1}"#.utf8), at: "TuberNotes.json")
        try await a.draw(in: "Notes.tubernotes")
        await #expect(throws: CloudFault.encryptionTurnedOff) { try await a.backUp() }
        try await a.engine.restoreEncryption()
        try await a.backUp()
        // Deleted altogether, it comes back as this iPad knows it.
        cloud.put(nil, at: "TuberNotes.json")
        try await a.backUp()
        #expect(cloud.bytes("TuberNotes.json") == about)
        try await a.engine.stopEncrypting()
        try await a.backUp()
        #expect(cloud.paths.allSatisfy { !CloudKey.isSealed(cloud.bytes($0) ?? Data()) })
    }

    @Test("A sealed file handed back under another's name is refused")
    func sealsAreBoundToTheirPath() throws {
        let key = CloudKey()
        let sealed = try key.seal(Data("ink".utf8), for: "Notes/one")
        #expect(try key.open(sealed, for: "Notes/one") == Data("ink".utf8))
        #expect(throws: CloudFault.damaged("Notes/two")) { try key.open(sealed, for: "Notes/two") }
        #expect(throws: CloudFault.damaged("Notes/one")) { try CloudKey().open(sealed, for: "Notes/one") }
        #expect(CloudKey(stored: key.stored) == key)
    }

    @Test("Another iPad on a later library version stops a sync before anything of it comes in, and not a backup")
    func aLaterLibraryIsLeftAlone() async throws {
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await b.library.createNotebook(named: "Later", in: "")
        try await b.sync()
        let path = CloudPath.head(await b.library.space.writer)
        let written = try #require(cloud.bytes(path))
        var head = try JSONSerialization.jsonObject(with: written) as? [String: Any] ?? [:]
        #expect(head["format"] as? Int == SpaceStore.schema)
        head["format"] = SpaceStore.schema + 1
        let later = try JSONSerialization.data(withJSONObject: head)
        cloud.put(later, at: path)
        await #expect(throws: CloudFault.newerApp) { try await a.sync() }
        await #expect(throws: CloudFault.newerApp) { _ = try await a.engine.restore(b.library.space.writer) }
        #expect(try await a.library.space.libraryDocuments().isEmpty)
        _ = try await a.library.createNotebook(named: "Mine", in: "")
        try await a.backUp()
        #expect(cloud.bytes(CloudPath.head(await a.library.space.writer)) != nil)
        #expect(cloud.bytes(path) == later)
    }

    @Test("A notebook the library does not name yet, as one an import is still writing, is not sent")
    func halfMadeNotebooksStay() async throws {
        let a = try await FakeiPad("A", cloud)
        let made = try await a.library.createNotebook(named: "Whole", in: "")
        let loose = NotebookID()
        try await a.library.space.createNotebook(.new(notebookID: loose, firstPage: PageID(), createdAt: Date(), geometry: .letter, paper: .blank))
        try await a.backUp()
        #expect(!cloud.paths.contains { $0.contains(loose.raw.uuidString) })
        #expect(cloud.paths.contains { $0.contains(made.notebookID!.raw.uuidString) })
        try await a.library.abandon(loose)
        try await a.backUp()
        let path = CloudPath.head(await a.library.space.writer)
        let head = try CloudCoding.decode(DeviceHead.self, cloud.bytes(path) ?? Data(), from: path)
        #expect(head.kept.isEmpty, "a stopped import was recorded as a deletion")
    }

    @Test("A folder a later app wrote is left alone")
    func aLaterFolderIsLeftAlone() async throws {
        let a = try await FakeiPad("A", cloud)
        cloud.put(Data(#"{"format":2,"more":true}"#.utf8), at: "TuberNotes.json")
        await #expect(throws: CloudFault.newerApp) { try await a.backUp() }
        #expect(cloud.paths == ["TuberNotes.json"])
    }
}

/// The same choices on every run.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
