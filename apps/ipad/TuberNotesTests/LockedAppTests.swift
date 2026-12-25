import Foundation
import SwiftUI
import Testing
@testable import TNAssistant
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Locked notebooks in the app: who is asked and when, what is on no screen
/// while one is locked, and the ink that is there afterwards.
@Suite("Locked notebooks in the app", .serialized)
@MainActor
struct LockedAppTests {
    /// The iPad's owner, as far as the app can tell.
    private let owner = ScriptedOwner()

    /// A workspace with a folder of its own in it, taken away after.
    private func withWorkspace(_ body: (Workspace, String) async throws -> Void) async throws {
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        let workspace = Workspace(), store = workspace.library.store
        workspace.lockDesk.use(owner)
        let folder = try await store.createFolder(named: "Locks \(UUID().uuidString.prefix(6))", in: "")
        var failure: (any Error)?
        do { try await body(workspace, folder.relativePath) } catch { failure = error }
        workspace.lockDesk.finish(.no)
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await store.deletePermanently(try await store.trash(at: folder.relativePath))
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        if let failure { throw failure }
    }

    private final class Heard: @unchecked Sendable { var isSo = false }

    private struct Made { let path: String, id: NotebookID, name: String }

    private func notebook(_ name: String, in workspace: Workspace, _ folder: String, locked: Bool = false) async throws -> Made {
        let item = try await workspace.library.store.createNotebook(named: name, in: folder), id = try #require(item.notebookID)
        _ = try await workspace.library.tree()
        if locked { try await workspace.library.setLocked(id, true) }
        return Made(path: item.relativePath, id: id, name: name)
    }

    private func open(_ made: Made, in workspace: Workspace) async throws -> EditorViewModel {
        let editor = try #require(await workspace.open(path: made.path, name: made.name))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        return editor
    }

    private func strokes(on made: Made, in workspace: Workspace) async throws -> Int {
        let store = try await workspace.library.store.package(at: made.path), index = try await store.load().index
        guard case .ready(let content) = await Notebook.decode(try await store.loadPage(index.pageIDs[0])) else { return -1 }
        return content.ink.strokes.count
    }

    // MARK: Who is asked

    @Test("The system asks first, and the app's own window comes only when that was put away or failed, and says what went wrong")
    func asking() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), desk = workspace.lockDesk
            // Let in at once: no window at all.
            #expect(await workspace.open(path: journal.path, name: journal.name) != nil && desk.window == nil && owner.asked == ["Open Journal"])
            await workspace.close(tabID: journal.id)
            workspace.library.locks.lock(journal.id)

            owner.answers = [.canceled, .failed, .owner]
            // What the window shows it by hears that it has come.
            let heard = Heard()
            withObservationTracking { _ = desk.window(in: workspace) } onChange: { heard.isSo = true }
            let opening = Task { await workspace.open(path: journal.path, name: journal.name) }
            try await waitUntil { desk.window != nil }
            #expect(heard.isSo && desk.window(in: workspace) != nil)
            #expect(workspace.tabs.isEmpty && desk.window?.fault == .canceled)
            var face = LockFace(try #require(desk.window).request, after: desk.window?.fault, owner: desk.kind)
            #expect(face.title == "Journal is locked" && face.words == "Look at your iPad to open it.")
            #expect(face.choices.map(\.title) == ["Use Face ID", "Use passcode", "Cancel"] && face.hasAgain)
            // Another tap elsewhere meanwhile is no second question.
            #expect(await workspace.open(path: journal.path, name: journal.name) == nil)
            desk.answer(by: .any)
            try await waitUntil { desk.window?.fault == .failed }
            face = LockFace(try #require(desk.window).request, after: desk.window?.fault, owner: desk.kind)
            #expect(face.words == "Face ID didn't recognize you. Try again, or enter your passcode to open it.")
            desk.answer(by: .passcode)
            #expect(await opening.value != nil && desk.window == nil && workspace.activeTabID == journal.id)
        }
    }

    @Test("Canceled, nothing has opened and nothing has changed", arguments: [OwnerKind.face(isOff: false), .touch(isOff: false), .passcode, .none, .face(isOff: true)])
    func canceled(kind: OwnerKind) async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), desk = workspace.lockDesk
            owner.kind = kind
            owner.answers = [kind == .none ? .noPasscode : .canceled]
            let trashed = try await notebook("Old", in: workspace, folder, locked: true)
            let entry = try await workspace.library.trash(at: trashed.path)
            let acts: [(String, () -> Void)] = [
                ("open", { Task { await workspace.open(path: journal.path, name: journal.name) } }),
                ("take off", { workspace.toggleLock(of: journal.id, named: journal.name) }),
                ("delete", { workspace.deleteForGood([entry]) }),
                ("longer", { Task { await desk.choose(.untilClosed) } }),
                ("board", { Task { await workspace.askForWhiteboard(from: journal.id, at: journal.path, named: journal.name) } }),
                ("share", { workspace.share([journal.path]) }),
            ]
            for (name, act) in acts {
                act()
                try await waitUntil { desk.window != nil }
                let face = LockFace(try #require(desk.window).request, after: desk.window?.fault, owner: desk.kind)
                #expect(face.choices.last?.act == .cancel, "\(name)")
                if kind == .none { #expect(face.choices.map(\.title) == ["OK"] && face.words.contains("no passcode"), "\(name)") }
                desk.finish(.no)
                try await waitUntil { desk.window == nil }
                for _ in 0..<20 { await hop() }
                #expect(workspace.tabs.isEmpty && workspace.boardRequest == nil && desk.locks.again == .fiveMinutes, "\(name)")
                #expect(workspace.shared == nil && workspace.importing == nil, "\(name)")
                #expect(desk.locks.isLocked(journal.id) && !desk.locks.isOpen(journal.id), "\(name)")
                #expect(try await workspace.library.store.listTrash().contains { $0.notebookID == trashed.id }, "\(name)")
            }
            owner.kind = .passcode
            owner.answers = [.owner]
            workspace.deleteForGood([entry])
            try await waitUntil { !workspace.browser.trash.contains { $0.notebookID == trashed.id } }
            for _ in 0..<200 where try await workspace.library.store.listTrash().contains(where: { $0.notebookID == trashed.id }) { try await Task.sleep(for: .milliseconds(10)) }
            #expect(try await !workspace.library.store.listTrash().contains { $0.notebookID == trashed.id })
        }
    }

    @Test("Putting a lock on asks nobody, says what it does and does not do, and can't be done without a passcode; taking it off asks")
    func onAndOff() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder), desk = workspace.lockDesk
            @MainActor func locked() async throws -> Bool { try await workspace.library.store.lock(at: journal.path).isLocked }
            owner.kind = .none
            workspace.toggleLock(of: journal.id, named: journal.name)
            try await waitUntil { desk.window != nil }
            #expect(LockFace(try #require(desk.window).request, after: desk.window?.fault, owner: desk.kind).title == "Set a passcode first")
            desk.finish(.no)
            owner.kind = .face(isOff: false)
            try await waitUntil { desk.window == nil }
            for _ in 0..<20 { await hop() }
            workspace.toggleLock(of: journal.id, named: journal.name)
            try await waitUntil { desk.window != nil }
            let face = LockFace(try #require(desk.window).request, after: nil, owner: desk.kind)
            #expect(face.title == "Lock Journal?" && face.choices.map(\.title) == ["Lock", "Cancel"] && face.hasAgain)
            #expect(face.words == "A lock keeps people who use this iPad out of it, but exports and backups of it aren't locked.")
            desk.draft = .atOnce
            desk.answer(by: .any)
            try await waitUntil { desk.locks.isLocked(journal.id) }
            for _ in 0..<200 where try await !locked() { try await Task.sleep(for: .milliseconds(10)) }
            #expect(try await locked() && owner.asked.isEmpty && desk.locks.again == .atOnce && !desk.locks.isOpen(journal.id))
            #expect(Workspace().lockDesk.locks.again == .atOnce, "remembered")
            workspace.toggleLock(of: journal.id, named: journal.name)
            try await waitUntil { !desk.locks.isLocked(journal.id) }
            #expect(owner.asked == ["Remove the lock from Journal"])
            #expect(try await !locked())
        }
    }

    @Test("A longer time is the owner's to choose once something is locked, wherever it is chosen; a shorter one is anyone's")
    func howLong() async throws {
        try await withWorkspace { workspace, folder in
            let desk = workspace.lockDesk, hadLocked = desk.locks.hasLocked
            if !hadLocked {
                await desk.choose(.untilClosed)
                #expect(owner.asked.isEmpty && desk.locks.again == .untilClosed, "nothing is kept open longer by it")
            }
            _ = try await notebook("Journal", in: workspace, folder, locked: true)
            await desk.choose(.atOnce)
            #expect(owner.asked.isEmpty && desk.locks.again == .atOnce)
            await desk.choose(.fifteenMinutes)
            #expect(owner.asked == ["Keep locked notebooks open longer"] && desk.locks.again == .fifteenMinutes)
            // The window that puts another lock on is no way round it.
            let other = try await notebook("Taxes", in: workspace, folder)
            owner.answers = [.failed]
            workspace.toggleLock(of: other.id, named: other.name)
            try await waitUntil { desk.window != nil }
            desk.draft = .untilClosed
            desk.answer(by: .any)
            try await waitUntil { desk.window?.fault == .failed }
            desk.finish(.no)
            for _ in 0..<20 { await hop() }
            #expect(desk.locks.again == .fifteenMinutes && !desk.locks.isLocked(other.id))
        }
    }

    // MARK: Nowhere else

    @Test("Of a locked notebook, open or not, nothing is in a cover, a search, the tasks, the tags, a link's pages, Review or what the assistant reads; unlocked, all of it is")
    func nowhere() async throws {
        try await withWorkspace { workspace, folder in
            let word = "zebrafish\(UUID().uuidString.prefix(5))".lowercased(), journal = try await notebook("Journal", in: workspace, folder), other = try await notebook("Biology", in: workspace, folder)
            let text = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: 40, y: 40, width: 400, height: 60), runs: [TextRun(string: "\(word)\nring them", style: .body)], alignment: .leading, paragraphs: [.body, .todo]
            )))
            let page = try #require(try await workspace.library.store.package(at: journal.path).load().index.pageIDs.first)
            let store = try await workspace.library.store.package(at: journal.path)
            let tag = try #require(await workspace.tags.tag(named: "secret \(word)"))
            let editor = try await open(journal, in: workspace)
            try editor.notebook.insertLayer(text, on: page)
            editor.put(tag)
            await editor.flush()
            _ = store
            try await workspace.library.store.keep(Flashcard(question: ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), answer: ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), page: page, made: 1), in: journal.id)
            workspace.showLibrary()

            /// Where anything of it is.
            @MainActor func seen() async throws -> [String] {
                var places: [String] = []
                let tree = try await workspace.library.store.listTree(under: ""), item = try #require(tree.first { $0.notebookID == journal.id })
                if await workspace.library.cover(of: item, setting: .matchApp, themeIsDark: false) != nil { places.append("cover") }
                workspace.search.look(for: word)
                try await waitUntil { workspace.search.isDone }
                if !workspace.search.rows.isEmpty { places.append("search") }
                if !workspace.search.tags.isEmpty { places.append("tag search") }
                workspace.search.look(for: "")
                workspace.tasks.reload()
                await workspace.tasks.settle()
                if workspace.tasks.groups.contains(where: { $0.id == journal.id }) { places.append("tasks") }
                await workspace.app.findTagsBehindLocks()
                if workspace.tagsOffered(in: other.id).contains(where: { $0.key == tag.key }) { places.append("tags") }
                if await !workspace.reader.places(of: tag, in: workspace.tags.tags, for: other.id).isEmpty { places.append("tag places") }
                await workspace.cards.reload()
                if workspace.cards.dueToday > 0 || (workspace.activeTabID == nil && workspace.cards.deck(journal.id) != nil) { places.append("review") }
                if await workspace.reader.notebooks(for: other.id).contains(where: { $0.id == journal.id }) { places.append("the assistant's list") }
                if (try? await workspace.reader.text(of: journal.id, pages: 1...1, for: other.id)) != nil { places.append("the assistant") }
                if await workspace.reader.picture(of: journal.id, page: 1, region: nil, in: ProviderID.claude.imageLimits, for: other.id) != nil { places.append("the assistant's pictures") }
                if await workspace.reader.places().contains(where: { $0.id == journal.id }) { places.append("places") }
                return places
            }
            let everywhere = ["cover", "search", "tag search", "tasks", "tags", "tag places", "review", "the assistant's list", "the assistant", "the assistant's pictures", "places"]
            #expect(try await seen() == everywhere)
            try await workspace.library.setLocked(journal.id, true)
            #expect(try await seen() == [])
            // Open in its tab, it is in it and still nowhere else.
            workspace.library.locks.open(journal.id)
            workspace.activeTabID = journal.id
            #expect(workspace.library.locks.isOpen(journal.id))
            #expect(try await seen() == [])
            #expect(workspace.cards.deck(journal.id)?.cards.count == 1, "its cards are there for who is in it")
            #expect(try await workspace.reader.text(of: journal.id, pages: 1...1, for: journal.id).first?.lines.map(\.text).joined(separator: " ").contains(word) == true)
            #expect(await workspace.reader.places(of: tag, in: workspace.tags.tags, for: journal.id).count == 1)
            // Left and not locked again yet, its cards go with it.
            workspace.showLibrary()
            #expect(workspace.library.locks.isOpen(journal.id) && workspace.cards.deck(journal.id) == nil && workspace.cards.locked.map(\.id).contains(journal.id))
            #expect(try await seen() == [])
            try await workspace.library.setLocked(journal.id, false)
            #expect(try await seen() == everywhere)
            _ = await workspace.tags.delete(tag)
        }
    }

    @Test("A locked deck is gone through once its owner has agreed, from Home and from over another notebook; locked again, Review goes on without it")
    func review() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), other = try await notebook("Biology", in: workspace, folder)
            let line = ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), cards = workspace.cards, desk = workspace.lockDesk
            for id in [journal.id, other.id] { try await workspace.library.store.keep(Flashcard(question: line, answer: line, page: nil, made: 1), in: id) }
            await cards.reload()
            owner.answers = [.canceled]
            workspace.openReview(journal.id)
            try await waitUntil { desk.window != nil }
            desk.finish(.no)
            for _ in 0..<20 { await hop() }
            #expect(cards.sitting == nil && cards.locked.map(\.id).contains(journal.id) && workspace.browser.section != .review)
            owner.answers = [.owner]
            for isOverAnother in [false, true] {
                if isOverAnother { _ = try await open(other, in: workspace) }
                workspace.openReview(journal.id)
                try await waitUntil { cards.sitting?.deck == journal.id && workspace.activeTabID == nil }
                for _ in 0..<20 { await hop() }
                #expect(workspace.browser.section == .review && cards.sitting?.card != nil && workspace.library.locks.inFront == [journal.id])
                #expect(cards.dueToday == cards.decks.filter { $0.id != journal.id }.reduce(0) { $0 + cards.dueToday(in: $1.id) }, "it is in no figure")
                await desk.lockNow(journal.id)
                #expect(cards.deck(journal.id) == nil && cards.sitting != nil && cards.sitting?.deck != journal.id)
            }
            cards.rise()
            workspace.browser.section = .documents
        }
    }

    @Test("What was already on a screen when it locked is off it at once: the search, the tasks, the picture it flew into, the deck")
    func putAway() async throws {
        try await withWorkspace { workspace, folder in
            let word = "quagga\(UUID().uuidString.prefix(5))".lowercased(), journal = try await notebook("Journal", in: workspace, folder)
            let page = try #require(try await workspace.library.store.package(at: journal.path).load().index.pageIDs.first)
            let editor = try await open(journal, in: workspace)
            try editor.notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: 40, y: 40, width: 400, height: 30), runs: [TextRun(string: word, style: .body)], alignment: .leading, paragraphs: [.todo]
            ))), on: page)
            await editor.flush()
            workspace.showLibrary()
            workspace.search.look(for: word)
            workspace.tasks.reload()
            await workspace.tasks.settle()
            try await waitUntil { workspace.search.isDone && !workspace.search.rows.isEmpty }
            #expect(workspace.tasks.groups.contains { $0.id == journal.id })
            try await workspace.library.setLocked(journal.id, true)
            // In the same turn, before anything is read again.
            #expect(workspace.search.rows.isEmpty && !workspace.tasks.groups.contains { $0.id == journal.id })
            workspace.search.look(for: "")
        }
    }

    @Test("Chats in a locked notebook aren't kept, one from before is hidden while it is locked, and the menu bar's list has names only")
    func chats() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true)
            _ = try await open(journal, in: workspace)
            #expect(workspace.activeTab?.ask.isTemporary == true)
            try await workspace.library.setLocked(journal.id, false)
            #expect(workspace.activeTab?.ask.isTemporary == false)
            try await workspace.library.setLocked(journal.id, true)
            #expect(workspace.activeTab?.ask.isTemporary == true)
            #expect(workspace.ask.history.mayShow(journal.id) == false)
        }
    }

    // MARK: Ink

    @Test("The time never runs out on a stroke: what is on the pages is saved, then the cover comes; opened again, all of it is there")
    func timeRunsOut() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), desk = workspace.lockDesk, locks = workspace.library.locks
            await desk.choose(.atOnce)
            let editor = try await open(journal, in: workspace)
            editor.binding.inkChanged(on: editor.currentPageID, strokeDrawing(strokes: 4))
            await desk.lockNow(journal.id)
            #expect(!locks.isOpen(journal.id) && workspace.activeTabID == journal.id)
            #expect(try await strokes(on: journal, in: workspace) == 4, "saved before it was covered")
            #expect(workspace.moment(for: .home).isShut)
            // Refused, the cover says so and stays.
            owner.answers = [.failed, .owner]
            await desk.openFront()
            #expect(!locks.isOpen(journal.id) && desk.refused?.notebook == journal.id && desk.refused?.fault == .failed)
            await desk.openFront(by: .passcode)
            #expect(locks.isOpen(journal.id) && desk.refused == nil)
            #expect(editor.notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count == 4)
            // Left: at once.
            workspace.showLibrary()
            #expect(!locks.isOpen(journal.id))
        }
    }

    @Test("Under a stroke the time runs out on nothing; five minutes after the last thing done in it, it is saved and covered; opened again it is as it was left")
    func underHand() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), desk = workspace.lockDesk, locks = workspace.library.locks
            let editor = try await open(journal, in: workspace), page = editor.currentPageID
            let screen = try LaidOutScreen(RootView(), in: workspace, size: CGSize(width: 834, height: 1194))
            defer { screen.close() }
            let runtime = try #require(editor.canvasHost as? PagedCanvasController)
            try await waitUntil { runtime.canvases[page] != nil }
            editor.select(.ink(.ball))
            let canvas = try #require(runtime.canvases[page])
            await desk.look()
            penDown(on: canvas, at: CGPoint(x: 100, y: 100))
            penMoves(on: canvas, through: [CGPoint(x: 140, y: 110), CGPoint(x: 180, y: 130)])
            #expect(editor.isUnderHand)
            for _ in 0..<3 {
                locks.pass(.seconds(301))
                await desk.look()
                #expect(locks.isOpen(journal.id) && editor.isUnderHand)
            }
            penUp(on: canvas, at: CGPoint(x: 200, y: 140), t: 1)
            try await waitUntil { editor.notebook.state(of: page)?.content?.ink.strokes.count == 1 }
            locks.pass(.seconds(301))
            await desk.look()
            #expect(locks.isOpen(journal.id), "a stroke since the last look is use")
            locks.pass(.seconds(299))
            await desk.look()
            #expect(locks.isOpen(journal.id))
            locks.pass(.seconds(2))
            await desk.look()
            #expect(!locks.isOpen(journal.id) && workspace.activeTabID == journal.id)
            #expect(try await strokes(on: journal, in: workspace) == 1)
            // The editor is off the screen, and its canvas is kept.
            try await Task.sleep(for: .milliseconds(600))
            await desk.openFront()
            try await waitUntil { runtime.canvases[page]?.ink.strokes.count == 1 }
            #expect(locks.isOpen(journal.id) && editor.notebook.state(of: page)?.content?.ink.strokes.count == 1)
        }
    }

    @Test("Another app, Home or another tab locks it when that is what was chosen, the app only going inactive doesn't, and coming back asks once")
    func leaving() async throws {
        try await withWorkspace { workspace, folder in
            let journal = try await notebook("Journal", in: workspace, folder, locked: true), plain = try await notebook("Biology", in: workspace, folder)
            let locks = workspace.library.locks
            await workspace.lockDesk.choose(.atOnce)
            _ = try await open(plain, in: workspace)
            _ = try await open(journal, in: workspace)
            workspace.scenePhaseChanged(.inactive)
            workspace.scenePhaseChanged(.active)
            #expect(locks.isOpen(journal.id) && workspace.hidesInSwitcher)
            let before = owner.asked.count
            owner.answers = [.canceled]
            workspace.scenePhaseChanged(.inactive)
            workspace.scenePhaseChanged(.background)
            #expect(!locks.isOpen(journal.id))
            workspace.scenePhaseChanged(.inactive)
            workspace.scenePhaseChanged(.active)
            try await waitUntil { workspace.lockDesk.refused != nil }
            #expect(owner.asked.count == before + 1 && !locks.isOpen(journal.id))
            // Closing another tab does not bring it to the front to be asked for.
            workspace.activeTabID = plain.id
            await workspace.close(tabID: plain.id)
            #expect(workspace.activeTabID == nil && owner.asked.count == before + 1)
        }
    }

    @Test("Pressed at random while it is written in, nothing written is lost and nothing shows that is locked", arguments: 0..<3)
    func abuse(seed: UInt64) async throws {
        try await withWorkspace { workspace, folder in
            struct Dice: RandomNumberGenerator {
                var state: UInt64
                mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
            }
            var dice = Dice(state: (seed + 5) &* 0x9E37_79B9_7F4A_7C15), written: [NotebookID: Int] = [:]
            let desk = workspace.lockDesk, locks = workspace.library.locks
            var all: [Made] = []
            for name in ["One", "Two", "Three"] { all.append(try await notebook(name, in: workspace, folder, locked: name != "Three")) }
            for step in 0..<160 {
                let one = all.randomElement(using: &dice)!
                owner.answers = [[.owner, .owner, .canceled, .failed, .interrupted].randomElement(using: &dice)!]
                switch Int.random(in: 0..<14, using: &dice) {
                case 0...2:
                    var isDone = false
                    Task {
                        await workspace.open(path: one.path, name: one.name)
                        isDone = true
                    }
                    try await waitUntil {
                        if desk.window != nil { desk.finish(.no) }
                        return isDone
                    }
                case 3...6:
                    guard let tab = workspace.activeTab, locks.isOpen(tab.id) else { break }
                    let editor = tab.editor
                    try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
                    // By way of the notebook, which tells the canvas: the
                    // canvas's own word on its ink is the last at a close.
                    await editor.placeElement(ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), assets: [:])
                    written[tab.id, default: 0] += 1
                    #expect(editor.notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count == written[tab.id], "step \(step), of \(tab.name)")
                case 7: workspace.showLibrary()
                case 8: if let front = workspace.activeTabID { workspace.lockNow(front) }
                case 9:
                    let wasLocked = locks.isLocked(one.id)
                    workspace.toggleLock(of: one.id, named: one.name)
                    for _ in 0..<100 where desk.window == nil && locks.isLocked(one.id) == wasLocked { try await Task.sleep(for: .milliseconds(1)) }
                    // Lock, or another try.
                    if desk.window != nil { desk.answer(by: .any) }
                    for _ in 0..<10 { await hop() }
                case 10:
                    workspace.scenePhaseChanged(.background)
                    workspace.scenePhaseChanged(.active)
                case 11: await desk.look()
                case 12: if workspace.tabs.contains(where: { $0.id == one.id }) { await workspace.close(tabID: one.id) }
                default: await desk.openFront()
                }
                if desk.window != nil, Bool.random(using: &dice) { desk.finish(.no) }
                for made in all { #expect(locks.mayShow(made.id) == !locks.isLocked(made.id), "step \(step)") }
                if let front = workspace.activeTabID { #expect(workspace.moment(for: .home).isShut == !locks.isOpen(front), "step \(step)") }
            }
            desk.finish(.no)
            for _ in 0..<50 { await hop() }
            for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
            for made in all {
                let kept = try await strokes(on: made, in: workspace), drawn = written[made.id] ?? 0
                #expect(kept == drawn, "\(made.name)")
            }
        }
    }
}
