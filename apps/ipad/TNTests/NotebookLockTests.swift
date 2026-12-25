import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNSync

/// What the library keeps of a lock, and the one place that answers whether a
/// notebook may be shown.
@Suite("Locked notebooks") @MainActor
struct NotebookLockTests {
    private final class Clock {
        var now = ContinuousClock.now
        func pass(_ time: Duration) { now += time }
    }

    private let scratch: Scratch
    private let clock = Clock()
    private let library: Library
    private var store: LibraryStore { library.store }
    private var locks: NotebookLocks { library.locks }

    init() throws {
        scratch = try Scratch("locks")
        let clock = clock
        library = Library(store: try LibraryStore(base: scratch.root), locks: NotebookLocks(now: { clock.now }))
    }

    private func notebook(_ name: String, in folder: String = "", locked: Bool = false) async throws -> (path: String, id: NotebookID) {
        let item = try await store.createNotebook(named: name, in: folder), id = try #require(item.notebookID)
        if locked { try await library.setLocked(id, true) }
        try await library.refreshIdentities()
        return (item.relativePath, id)
    }

    private func isListedLocked(_ id: NotebookID) async throws -> Bool? { try await store.listTree(under: "").first { $0.notebookID == id }?.isLocked }

    // MARK: Kept

    @Test("A lock stays on through a rename, a move, a star, the trash and back, and a launch; taken off, it is gone from all of them")
    func stays() async throws {
        let (path, id) = try await notebook("Journal", locked: true)
        #expect(try await isListedLocked(id) == true)
        _ = try await store.createFolder(named: "Private", in: "")
        let renamed = try await library.rename(at: path, to: "Diary")
        let moved = try await library.move(at: renamed.relativePath, toFolder: "Private")
        #expect(renamed.isLocked && moved.isLocked)
        try await store.setFavorite(try #require(moved.identity), true)
        let entry = try await library.trash(at: "Private")
        #expect(entry.locked == [id], "the folder holds it")
        #expect(try await store.listTrash().map(\.locked) == [[id]])
        _ = try await store.recover(entry)
        let again = try LibraryStore(base: scratch.root)
        let tree = try await again.listTree(under: "")
        #expect(tree.filter(\.isLocked).map(\.name) == ["Diary"])
        try await library.setLocked(id, false)
        #expect(try await store.listTree(under: "").allSatisfy { !$0.isLocked } && locks.mayShow(id))
    }

    @Test("What is made of a locked notebook is locked: a copy of it, and a whiteboard; what is made of another is not")
    func inherited() async throws {
        let shut = try await notebook("Journal", locked: true), plain = try await notebook("Biology")
        let copies = [try await store.duplicateNotebook(at: shut.path), try await store.duplicateNotebook(at: plain.path)]
        #expect(copies.map(\.isLocked) == [true, false])
        for (source, isLocked) in [(shut.id, true), (plain.id, false)] {
            let made = try await library.makeWhiteboard(from: source, laidOut: .row, named: "Board", in: "") { _, _ in }
            #expect(made?.isLocked == isLocked)
        }
        try await library.refreshIdentities()
        #expect(try await store.listTree(under: "").allSatisfy { locks.mayShow($0) != $0.isLocked })
    }

    @Test("One that is not there takes no lock, a folder has none, and whatever the field holds is a lock")
    func edges() async throws {
        let (path, id) = try await notebook("Journal")
        await #expect(throws: LibraryError.self) { try await store.setLocked(NotebookID(), true) }
        let folder = try await store.createFolder(named: "Folder", in: "")
        #expect(!folder.isLocked && locks.mayShow(folder) && !locks.hides(folder))
        try await store.setLocked(id, true)
        try await store.space.sayLocked(Data("later".utf8))
        #expect(try await isListedLocked(id) == true)
        #expect(try await store.lock(at: path).isLocked)
        try await library.refreshIdentities()
        #expect(!locks.mayShow(id))
    }

    @Test("Two iPads that change a lock while apart agree on the later change, whatever else of the notebook each changed")
    func twoIPads() async throws {
        let cloud = FakeCloud()
        let a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        let id = try #require(try await a.library.createNotebook(named: "Journal", in: "").notebookID)
        func settle() async throws { for _ in 0..<2 { try await a.sync(); try await b.sync() } }
        func locked() async throws -> [Bool] {
            [try await a.library.listTree(under: "").contains(where: \.isLocked), try await b.library.listTree(under: "").contains(where: \.isLocked)]
        }
        try await settle()
        // A lock on one, a new name and a stroke on the other: all three stay.
        try await a.library.setLocked(id, true)
        _ = try await b.library.rename(at: "Journal.tubernotes", to: "Diary")
        let stroke = try await b.draw(in: "Diary.tubernotes")
        try await settle()
        #expect(try await locked() == [true, true])
        #expect(try await a.names == ["Diary.tubernotes"])
        #expect(try await a.strokes(in: "Diary.tubernotes").contains(stroke))
        // Off on one, on again on the other after: the later one holds.
        try await a.library.setLocked(id, false)
        try await b.library.setLocked(id, false)
        try await b.library.setLocked(id, true)
        try await settle()
        let ends = try await locked()
        #expect(ends[0] == ends[1])
        try await a.library.setLocked(id, false)
        try await settle()
        #expect(try await locked() == [false, false])
    }

    @Test("A backup keeps a lock and all that is behind it, and a new iPad has both; the folder of PDFs has none of a locked notebook, and loses the one it had")
    func backedUp() async throws {
        let cloud = FakeCloud(), a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", FakeCloud(), now: { Date() })
        _ = b
        let id = try #require(try await a.library.createNotebook(named: "Journal", in: "").notebookID)
        _ = try await a.library.createNotebook(named: "Biology", in: "")
        let stroke = try await a.draw(in: "Journal.tubernotes")
        let render: @Sendable (NotebookID) async -> Data? = { Data($0.description.utf8) }
        func copies() -> [String] { cloud.paths.filter { $0.hasPrefix("PDF/") } }
        try await a.engine.writeCopies(render)
        #expect(copies() == ["PDF/Biology.pdf", "PDF/Journal.pdf"])
        try await a.library.setLocked(id, true)
        try await a.engine.writeCopies(render)
        #expect(copies() == ["PDF/Biology.pdf"])
        try await a.backUp()
        let new = try await FakeiPad("New", cloud)
        _ = try await new.engine.restore(a.library.space.writer)
        #expect(try await new.library.listTree(under: "").filter(\.isLocked).map(\.name) == ["Journal"])
        #expect(try await new.strokes(in: "Journal.tubernotes").contains(stroke), "it is hidden, and all there")
    }

    @Test("A GoodNotes file of the library leaves locked notebooks out and says how many, unless their owner put them in")
    func goodNotes() async throws {
        _ = try await notebook("Journal", locked: true)
        _ = try await notebook("Biology")
        for (withLocked, names, left) in [(false, ["Biology"], 1), (true, ["Biology", "Journal"], 0)] {
            let file = MemoryFile()
            let made = try await library.exportGoodNotes(to: file.sink, withLocked: withLocked) { done, of in #expect(done <= of && of == names.count) }
            let backup = try GoodNotesBackup(ByteSource(file.data))
            #expect(backup.notebooks.map(\.name).sorted() == names && made.locked == left)
        }
    }

    // MARK: May it be shown?

    @Test("What the library has not said is not shown, and neither is an item with no identity")
    func failsClosed() async throws {
        let fresh = NotebookLocks(), id = NotebookID()
        #expect(!fresh.mayShow(id) && !fresh.isOpen(id) && !fresh.mayRead(id) && fresh.isLocked(id) && !fresh.hasLocked)
        fresh.open(id)
        #expect(!fresh.isOpen(id), "nothing is opened that is not known to be locked")
        let (path, known) = try await notebook("Biology")
        #expect(locks.mayShow(known))
        var item = try #require(try await store.listTree(under: "").first { $0.relativePath == path })
        #expect(locks.mayShow(item))
        item.isLocked = true
        #expect(!locks.mayShow(item), "the item itself says so, and is the later word")
    }

    @Test("Open or not, a locked notebook is shown nowhere else; open, it is read from inside it alone")
    func inItAndNowhereElse() async throws {
        let shut = try await notebook("Journal", locked: true), other = try await notebook("Taxes", locked: true), plain = try await notebook("Biology")
        #expect(!locks.isOpen(shut.id) && locks.isOpen(plain.id))
        locks.open(shut.id)
        locks.come(to: shut.id)
        #expect(locks.isOpen(shut.id) && !locks.mayShow(shut.id))
        #expect(locks.mayRead(shut.id, from: shut.id) && !locks.mayRead(shut.id, from: plain.id) && !locks.mayRead(shut.id, from: nil))
        #expect(!locks.mayRead(other.id, from: shut.id) && locks.mayRead(plain.id, from: shut.id))
        locks.lock(shut.id)
        #expect(!locks.mayRead(shut.id, from: shut.id))
    }

    @Test("Those who keep something of a notebook are told when it is locked, and when it may be shown again, and of nothing else")
    func told() async throws {
        let (_, id) = try await notebook("Journal"), other = try await notebook("Biology")
        var heard: [Set<NotebookID>] = [], opened: [Set<NotebookID>] = []
        locks.onChange { heard.append($0) }
        locks.onOpening { opened.append($0) }
        try await library.setLocked(id, true)
        try await library.refreshIdentities()
        locks.open(id)
        locks.lock(id)
        locks.lock(id)
        #expect(heard == [[id]] && opened == [[id], [id]])
        try await library.setLocked(id, false)
        #expect(heard == [[id], [id]] && locks.mayShow(id) && locks.mayShow(other.id))
        // From another iPad: the library says so, and nobody here did.
        try await store.setLocked(other.id, true)
        try await library.refreshIdentities()
        #expect(heard.last == [other.id])
    }

    @Test("A reading of the library that began before a lock was put on does not take it off, and one that began after counts")
    func staleReading() async throws {
        let (_, id) = try await notebook("Journal")
        let before = locks.mark, stale = [id: false]
        try await library.setLocked(id, true)
        locks.learn(stale, isAll: true, since: before)
        #expect(!locks.mayShow(id))
        locks.learn(stale, isAll: true, since: locks.mark)
        #expect(locks.mayShow(id))
    }

    @Test("A lock that can't be saved is said, and is not on")
    func refused() async throws {
        let (path, id) = try await notebook("Journal")
        try await store.deletePermanently(try await store.trash(at: path))
        await #expect(throws: LibraryError.self) { try await library.setLocked(id, true) }
        #expect(!locks.isLocked(id), "one still open in a tab goes on as it was")
    }

    // MARK: Locking again

    @Test("Left, a notebook stays open as long as was chosen and no longer", arguments: LockAgain.allCases)
    func again(choice: LockAgain) async throws {
        let (_, id) = try await notebook("Journal", locked: true)
        locks.choose(choice)
        func enter() { locks.open(id); locks.come(to: id) }
        for leave in [{ self.locks.come(to: nil) }, { self.locks.come(to: NotebookID()) }, { self.locks.windowCame(toFront: false) }] {
            enter()
            #expect(locks.isOpen(id))
            leave()
            #expect(locks.isOpen(id) == (choice != .atOnce))
            if let wait = choice.wait, wait > .zero {
                clock.pass(wait - .seconds(1))
                #expect(locks.isOpen(id))
                clock.pass(.seconds(1))
            } else {
                clock.pass(.seconds(86_400))
            }
            locks.windowCame(toFront: true)
            locks.come(to: nil)
            locks.come(to: id)
            #expect(locks.isOpen(id) == (choice == .untilClosed), "coming back does not open what had run out")
            locks.lock(id)
        }
    }

    @Test("In front of a person it is never covered by the clock alone: it is due once nothing has been done in it, and any use puts that off")
    func due() async throws {
        let (_, id) = try await notebook("Journal", locked: true)
        locks.open(id)
        locks.come(to: id)
        for _ in 0..<4 {
            clock.pass(.seconds(299))
            #expect(!locks.isDue(id) && locks.isOpen(id))
            locks.used(id)
        }
        clock.pass(.seconds(301))
        #expect(locks.isDue(id) && locks.isOpen(id), "said, and left to whoever knows there is no stroke under way")
        locks.settle()
        #expect(locks.isOpen(id))
        for choice in [LockAgain.atOnce, .untilClosed] {
            locks.choose(choice)
            clock.pass(.seconds(9_000))
            #expect(!locks.isDue(id) && locks.isOpen(id), "\(choice) has nothing to do with sitting still")
        }
    }

    @Test("Locked from inside, it stays open until it is left; unlocked and gone from the library, an open one is not covered")
    func fromInside() async throws {
        let (path, id) = try await notebook("Journal")
        locks.choose(.atOnce)
        locks.come(to: id)
        try await library.setLocked(id, true)
        #expect(locks.isOpen(id) && !locks.mayShow(id))
        locks.come(to: nil)
        #expect(!locks.isOpen(id))
        let other = try await notebook("Biology")
        locks.come(to: other.id)
        try await store.deletePermanently(try await store.trash(at: path))
        try await store.deletePermanently(try await store.trash(at: other.path))
        try await library.refreshIdentities()
        #expect(locks.isOpen(other.id) && !locks.isOpen(id) && !locks.hasLocked)
    }

    @Test("A longer time chosen after it ran out opens nothing, and what goes on once the app is left holds nothing open")
    func longerAfterwards() async throws {
        let (_, id) = try await notebook("Journal", locked: true)
        locks.open(id)
        locks.come(to: id)
        locks.windowCame(toFront: false)
        clock.pass(.seconds(200))
        locks.used(id)
        clock.pass(.seconds(101))
        #expect(!locks.isOpen(id))
        locks.choose(.untilClosed)
        #expect(!locks.isOpen(id))
        locks.windowCame(toFront: true)
        #expect(!locks.isOpen(id))
    }

    @Test("Opened and never come to, it is not left open")
    func neverCame() async throws {
        let (_, id) = try await notebook("Journal", locked: true)
        locks.choose(.atOnce)
        locks.open(id)
        clock.pass(.seconds(60))
        #expect(locks.isOpen(id), "a slow open is not a wrong one")
        locks.gaveUp(id)
        #expect(!locks.isOpen(id))
        locks.open(id)
        locks.windowCame(toFront: false)
        #expect(!locks.isOpen(id))
    }

    @Test("In two windows each has its own in front: one stays open while the other is left, and when its window is left or closes it locks again as it was chosen to")
    func twoWindows() async throws {
        let one = try await notebook("Journal", locked: true).id, two = try await notebook("Taxes", locked: true).id, left = UUID(), right = UUID()
        locks.come(to: nil, in: left)
        locks.come(to: nil, in: right)
        locks.choose(.atOnce)
        for (id, window) in [(one, left), (two, right)] {
            locks.open(id)
            locks.come(to: id, in: window)
        }
        #expect(locks.isOpen(one) && locks.isOpen(two) && locks.inFront == [one, two])
        locks.come(to: nil, in: left)
        #expect(!locks.isOpen(one) && locks.isOpen(two))
        locks.windowCame(toFront: false, right)
        #expect(!locks.isOpen(two), "its window went from the screen, though the other is still there")
        locks.windowCame(toFront: true, right)
        #expect(!locks.isOpen(two))
        // Moved from one window to the other, it is never out of front.
        locks.open(one)
        locks.come(to: one, in: left)
        locks.open(one)
        locks.come(to: one, in: right)
        locks.come(to: nil, in: left)
        #expect(locks.isOpen(one))
        locks.leave(right)
        #expect(!locks.isOpen(one) && locks.inFront.isEmpty)
        // Each is due by what is done in it alone.
        locks.choose(.fiveMinutes)
        for (id, window) in [(one, left), (two, right)] {
            locks.open(id)
            locks.come(to: id, in: window)
        }
        clock.pass(.seconds(200))
        locks.used(one)
        clock.pass(.seconds(200))
        #expect(!locks.isDue(one) && locks.isDue(two))
    }

    @Test("Whatever is pressed, in any order and at any time, nothing of a locked notebook shows outside it, and it is open only to who opened it and not for longer than was chosen", arguments: 0..<6)
    func abuse(seed: UInt64) async throws {
        var dice = SeededRandom(seed: seed + 3)
        let ids = (0..<5).map { _ in NotebookID() }
        var library = Dictionary(uniqueKeysWithValues: ids.map { ($0, false) })
        locks.learn(library, isAll: true, since: locks.mark)
        /// What the owner opened, and when it was last in use.
        var opened: [NotebookID: ContinuousClock.Instant] = [:], front: NotebookID?, isAppInFront = true, awaited: NotebookID?
        func touch() { if let front, isAppInFront, opened[front] != nil { opened[front] = clock.now } }
        func leave() { if let front, opened[front] != nil, isAppInFront { opened[front] = clock.now } }
        for step in 0..<1_500 {
            let id = ids.randomElement(using: &dice)!
            switch Int.random(in: 0..<14, using: &dice) {
            case 0, 1:
                locks.set(id, true)
                if library[id] == false, front == id { opened[id] = clock.now }
                library[id] = true
            case 2:
                locks.set(id, false)
                (library[id], opened[id]) = (false, nil)
            case 3, 4:
                locks.open(id)
                if library[id] == true { (opened[id], awaited) = (clock.now, id) }
            case 5, 6, 7:
                let next = Bool.random(using: &dice) ? id : nil
                if next != front { leave() }
                locks.come(to: next)
                if next != front, let next, let since = opened[next], isAppInFront, next == awaited || locks.again.wait.map({ since.duration(to: clock.now) < $0 }) ?? true {
                    opened[next] = clock.now
                }
                // One that is on its way is, until something else is come to.
                if next != front || next == awaited { awaited = nil }
                front = next
            case 8:
                if isAppInFront { leave() }
                isAppInFront.toggle()
                locks.windowCame(toFront: isAppInFront)
                if !isAppInFront { awaited = nil }
                // Back in time, it goes on from there.
                if isAppInFront, let front, let since = opened[front], locks.again.wait.map({ since.duration(to: clock.now) < $0 }) ?? true { opened[front] = clock.now }
            case 9:
                if let front { locks.used(front) }
                touch()
            case 10:
                clock.pass(.seconds([1, 60, 299, 300, 900, 4_000].randomElement(using: &dice)!))
            case 11:
                locks.choose(LockAgain.allCases.randomElement(using: &dice)!)
            case 12:
                locks.lock(id)
                opened[id] = nil
            default:
                locks.settle()
            }
            for id in ids {
                #expect(locks.mayShow(id) == (library[id] == false), "step \(step)")
                #expect(!locks.mayRead(id, from: nil) || locks.mayShow(id), "step \(step)")
                guard library[id] == true else {
                    #expect(locks.isOpen(id), "step \(step)")
                    continue
                }
                guard locks.isOpen(id) else { continue }
                let since = try #require(opened[id], "step \(step): open to nobody")
                let isHeld = isAppInFront && (front == id || awaited == id)
                #expect(isHeld || locks.again.wait.map { since.duration(to: clock.now) < $0 } ?? true, "step \(step): open for too long")
            }
        }
    }

    // MARK: Cards

    private func cards(in notebooks: [NotebookID]) async throws -> CardDesk {
        for id in notebooks { for n in 0..<3 { try await store.keep(CardDeskTests.card(n), in: id) } }
        let desk = CardDesk(store: store, locks: locks)
        await desk.reload()
        return desk
    }

    @Test("A locked notebook's cards count for nothing and are by name alone, until its owner sits with them; locked again, they are off the screen")
    func review() async throws {
        let shut = try await notebook("Journal", locked: true), plain = try await notebook("Biology")
        let desk = try await cards(in: [shut.id, plain.id])
        #expect(desk.decks.map(\.id) == [plain.id] && desk.locked.map(\.name) == ["Journal"])
        #expect(desk.dueToday == 3 && desk.forecast(days: 3).map(\.count) == [3, 0, 0] && desk.hasCards)
        var sat = 0
        desk.onSit = { sat += 1 }
        locks.open(shut.id)
        await desk.reload()
        #expect(desk.decks.count == 2 && desk.locked.isEmpty)
        desk.sit(with: shut.id)
        locks.come(to: shut.id)
        #expect(desk.sitting?.deck == shut.id && sat == 1)
        #expect(desk.dueToday == 3 && desk.forecast(days: 3).map(\.count) == [3, 0, 0], "open, and still in no figure")
        desk.showAnswer()
        desk.answer(.good)
        locks.lock(shut.id)
        desk.putAway([shut.id])
        #expect(desk.sitting == nil && desk.decks.map(\.id) == [plain.id] && desk.locked.map(\.id) == [shut.id] && sat == 2)
        await desk.settled()
        #expect(try await store.cards(of: shut.id).reduce(0) { $0 + $1.reviews.count } == 1, "the answer given is kept")
    }

    @Test("With nothing but locked decks, Review is still there, and says nothing of what is due")
    func onlyLocked() async throws {
        let shut = try await notebook("Journal", locked: true)
        let desk = try await cards(in: [shut.id])
        #expect(desk.hasCards && desk.decks.isEmpty && desk.dueToday == 0 && desk.forecast(days: 14).allSatisfy { $0.count == 0 })
        desk.sit(with: shut.id)
        #expect(desk.sitting?.card == nil)
    }
}

private extension SpaceStore {
    /// Writes `value` over every lock there is, as a later build might.
    func sayLocked(_ value: Data) throws {
        let locked = try space.tree(root).filter { $0.fields[LibraryField.locked] != nil }
        _ = try space.commit(scope: root) { sets in for node in locked { sets.set(node.id, LibraryField.locked, value) } }
    }
}
