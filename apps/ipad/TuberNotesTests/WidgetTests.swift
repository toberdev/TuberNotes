import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// A folder standing in for the app group's, taken away after.
private func withStore(isolation: isolated (any Actor)? = #isolation, _ body: (GlanceStore) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "glance-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    try await body(GlanceStore(folder: folder))
}

private extension GlanceStore {
    /// Every file in it that is not a picture, as text.
    func everythingWritten() throws -> [String] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        return files.filter { $0.pathExtension != "png" }.compactMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}

private func handwritten(_ page: PageID = PageID()) -> GlanceTaskID { GlanceTaskID(page: page, task: .written(TaskID(raw: UUID()))) }

private func task(_ id: GlanceTaskID = handwritten(), in notebook: NotebookID = NotebookID(), words: String? = "milk", due: TaskDay? = nil) -> Glance.Task {
    Glance.Task(id: id, notebook: notebook, name: "Shopping", words: words, writing: nil, due: due, isLocked: false)
}

private func tick(_ task: Glance.Task, _ isDone: Bool = true, at date: Date = .now) -> GlanceTick {
    GlanceTick(task: task.id, notebook: task.notebook, said: task.words.map { WordsMark($0).value }, isDone: isDone, made: date)
}

/// What the app and its widgets leave each other (`Docs/Contract.md`, *Outside
/// the app*).
@Suite("The widgets' files")
struct GlanceStoreTests {
    @Test("What is written is read; nothing is read where nothing was, of another shape, or of garbage")
    func snapshot() async throws {
        try await withStore { store in
            #expect(store.load() == nil && store.ticks().isEmpty)
            var glance = Glance()
            glance.notebooks = [Glance.Notebook(id: NotebookID(), name: "Biology", cover: Glance.Picture(light: "a.png", dark: "b.png", width: 10, height: 12))]
            glance.due = [Glance.Due(day: StudyDay(.now), count: 3)]
            glance.tasks = [task(due: TaskDay(.now)), task(GlanceTaskID(page: PageID(), task: .typed(LayerID(), 4)))]
            glance.toDo = 9
            try store.save(glance)
            #expect(store.load() == glance)
            glance.edition = 99
            try store.save(glance)
            #expect(store.load() == nil)
        }
    }

    @Test("Pictures stay as long as something names them")
    func pictures() async throws {
        try await withStore { store in
            for name in ["a", "b", "c"] { try store.keep(Data(name.utf8), as: name) }
            #expect(store.hasPicture("b") && store.picture("b") == Data("b".utf8) && store.picture("z") == nil)
            store.clearPictures(but: ["b", "z"])
            #expect(!store.hasPicture("a") && store.hasPicture("b") && !store.hasPicture("c"))
        }
    }

    @Test("The last tap on a task is the one that counts, and one made while the app takes the one before it is still there")
    func taps() async throws {
        try await withStore { store in
            let one = task(), two = task(), start = Date(timeIntervalSince1970: 1_000_000)
            try store.put(tick(one, true, at: start))
            try store.put(tick(two, true, at: start.addingTimeInterval(1)))
            try store.put(tick(one, false, at: start.addingTimeInterval(2)))
            let read = store.ticks()
            #expect(read.map(\.tick) == [tick(two, true, at: start.addingTimeInterval(1)), tick(one, false, at: start.addingTimeInterval(2))])
            // Tapped again before the app is done with what it read.
            try store.put(tick(one, true, at: start.addingTimeInterval(3)))
            read.forEach(store.drop)
            #expect(store.ticks().map(\.tick) == [tick(one, true, at: start.addingTimeInterval(3))])
            store.ticks().forEach(store.drop)
            #expect(store.ticks().isEmpty)
        }
    }

    @Test("However widget and app take turns, no task's last tap is lost", arguments: 0..<6)
    func abuse(seed: UInt64) async throws {
        try await withStore { store in
            var dice = HandwrittenSamples.Dice(seed &+ 41)
            let tasks = (0..<5).map { _ in task() }
            var last: [GlanceTaskID: Bool] = [:], page: [GlanceTaskID: Bool] = [:], inHand: [GlanceStore.Kept] = []
            var clock = Date(timeIntervalSince1970: 2_000_000)
            for _ in 0..<400 {
                clock += 0.25
                switch Int.random(in: 0..<10, using: &dice) {
                case 0..<6:
                    let task = tasks.randomElement(using: &dice)!, isDone = Bool.random(using: &dice)
                    try store.put(tick(task, isDone, at: clock))
                    last[task.id] = isDone
                case 6, 7: inHand = store.ticks()
                case 8:
                    for one in inHand {
                        page[one.tick.task] = one.tick.isDone
                        store.drop(one)
                    }
                    inHand = []
                // The app is ended with some in hand, which are read again.
                default: inHand = []
                }
            }
            for one in store.ticks() {
                page[one.tick.task] = one.tick.isDone
                store.drop(one)
            }
            #expect(page == last && store.ticks().isEmpty)
        }
    }

    @Test("A task's name for a file and an intent is read back, and nothing else is")
    func keys() {
        for id in [handwritten(), GlanceTaskID(page: PageID(), task: .typed(LayerID(), 0)), GlanceTaskID(page: PageID(), task: .typed(LayerID(), 31)), GlanceTaskID(page: PageID(), task: .typed(LayerID(), cell: TableCell(row: TableRowID(raw: UUID()), column: TableColumnID(raw: UUID())), 2))] {
            #expect(GlanceTaskID(key: id.key) == id)
            #expect(GlanceTaskID(page: id.page, task: id.task) == id)
        }
        for key in ["", "_", "__", "a_b_c", "\(UUID())_\(UUID())_-1", "\(UUID())_\(UUID())_x", "\(UUID())_\(UUID())", "\(UUID())_\(UUID())_1_2"] {
            #expect(GlanceTaskID(key: key) == nil, "\(key)")
        }
    }

    @Test("A widget's address is read back as where it goes, and no other address is one")
    func links() throws {
        let notebook = NotebookID()
        for link in [GlanceLink.notebook(notebook), .task(handwritten(), in: notebook), .task(GlanceTaskID(page: PageID(), task: .typed(LayerID(), 2)), in: notebook), .tasks, .review, .quickNote] {
            #expect(GlanceLink(link.url) == link)
        }
        for other in ["https://example.com/quick-note", "file:///a.spud", "tubernotes-widget://", "tubernotes-widget://notebook/x", "tubernotes-widget://task/\(UUID())", "tubernotes-widget://delete/\(UUID())"] {
            #expect(GlanceLink(try #require(URL(string: other))) == nil, "\(other)")
        }
    }
}

@Suite("What a widget says as time goes by")
struct GlanceMomentTests {
    private static let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_798_000_000))!

    @Test("A ticked task stays a moment, then leaves; taken back, it stays; and the figure follows")
    func ticked() {
        let one = task(), two = task(), now = Self.noon
        var glance = Glance()
        (glance.tasks, glance.toDo) = ([one, two], 7)
        func moment(_ after: TimeInterval, _ ticks: [GlanceTick]) -> GlanceMoment { GlanceMoment(date: now + after, glance: glance, ticks: ticks) }
        #expect(moment(0, []).tasks == [one, two] && moment(0, []).toDo == 7)
        let done = [tick(one, at: now)]
        #expect(moment(1, done).tasks == [one, two] && moment(1, done).isDone(one) && !moment(1, done).isDone(two) && moment(1, done).toDo == 6)
        #expect(moment(GlanceMoment.lingers, done).tasks == [two])
        #expect(moment(60, [tick(one, false, at: now + 2)]).tasks == [one, two] && moment(60, [tick(one, false, at: now + 2)]).toDo == 7)
        // Drawn again just as the last of them is to leave, and at each midnight.
        let ahead = GlanceMoment.ahead(from: now, glance, done)
        #expect(ahead.first?.date == now && ahead[1].date == now + GlanceMoment.lingers)
        #expect(ahead.dropFirst(2).allSatisfy { Calendar.current.startOfDay(for: $0.date) == $0.date } && ahead.count == 2 + Glance.days)
        #expect(GlanceMoment.ahead(from: now, nil, []).count == 1 + Glance.days)
    }

    @Test("Cards come due with their days and wait until they are reviewed")
    func due() {
        let today = StudyDay(Self.noon)
        var glance = Glance()
        glance.hasCards = true
        glance.due = [3, 0, 2].enumerated().map { Glance.Due(day: today.adding($0), count: $1) }
        #expect((0..<4).map { glance.dueCount(on: Self.noon + TimeInterval($0) * 86_400) } == [3, 3, 5, 5])
        #expect(glance.dueCount(on: Self.noon - 86_400) == 0)
        let ahead = GlanceMoment.ahead(from: Self.noon, glance, []).map(\.due)
        #expect(ahead == ahead.sorted() && ahead.last == 5)
    }

    @Test("Without a notebook, nothing of it is left and the rest is as it was")
    func without() {
        let kept = NotebookID(), gone = NotebookID()
        var glance = Glance()
        let picture = Glance.Picture(light: "l", dark: "d", width: 1, height: 1)
        glance.notebooks = [Glance.Notebook(id: gone, name: "Journal", cover: picture), Glance.Notebook(id: kept, name: "Biology", cover: nil)]
        (glance.tasks, glance.toDo) = ([task(in: gone), task(in: kept)], 5)
        let left = glance.without([gone])
        #expect(left.mentioned == [kept] && left.pictures.isEmpty && left.toDo == 4 && left.tasks.count == 1)
        #expect(glance.without([]) == glance)
    }
}

/// The app's side: what it leaves, what it takes back, and the ticks it makes.
@Suite("The app and its widgets", .serialized)
@MainActor
struct WidgetDeskTests {
    private final class Told { var count = 0 }
    private struct Bench { let workspace: Workspace, folder: String, store: GlanceStore, told: Told }

    private func withBench(_ body: (Bench) async throws -> Void) async throws {
        try await withStore { store in
            let workspace = Workspace(), told = Told()
            workspace.widgets.use(store) { told.count += 1 }
            workspace.lockDesk.use(ScriptedOwner())
            #expect(await workspace.whenReady())
            let folder = try await workspace.library.store.createFolder(named: "Widgets \(UUID().uuidString.prefix(6))", in: "").relativePath
            var failure: (any Error)?
            do { try await body(Bench(workspace: workspace, folder: folder, store: store, told: told)) } catch { failure = error }
            await workspace.widgets.settle()
            for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
            try? await workspace.library.store.deletePermanently(try await workspace.library.store.trash(at: folder))
            if let failure { throw failure }
        }
    }

    private struct Made { let path: String, id: NotebookID, page: PageID }

    /// A notebook with a checklist of `lines` on its page.
    private func notebook(_ name: String, _ lines: [String] = [], in bench: Bench) async throws -> Made {
        let library = bench.workspace.library
        let item = try await library.store.createNotebook(named: name, in: bench.folder), id = try #require(item.notebookID)
        let page = try #require(try await library.store.package(at: item.relativePath).load().index.pageIDs.first)
        await bench.workspace.refreshIdentities()
        if !lines.isEmpty { try await write(lines, on: Made(path: item.relativePath, id: id, page: page), in: bench) }
        return Made(path: item.relativePath, id: id, page: page)
    }

    private func write(_ lines: [String], done: Set<Int> = [], on made: Made, in bench: Bench) async throws {
        guard case .opened(let notebook) = await bench.workspace.library.checkout(made.path) else { throw LibraryError.itemNotFound(made.path) }
        notebook.windowChanged(to: [made.page])
        try await waitUntil { notebook.state(of: made.page)?.content != nil }
        for layer in notebook.state(of: made.page)?.content?.layers ?? [] { _ = notebook.deleteLayer(layer.id, on: made.page) }
        try notebook.insertLayer(Layer(id: Self.layer(of: made), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 40, y: 40, width: 400, height: 200), runs: [TextRun(string: lines.joined(separator: "\n"), style: .body)], alignment: .leading,
            paragraphs: lines.indices.map { done.contains($0) ? .done : .todo }
        ))), on: made.page)
        let closed = await notebook.close()
        #expect(closed == .clean, "\(closed)")
        bench.workspace.library.release(made.path)
        await bench.workspace.refreshIdentities()
    }

    /// The same layer each time, as it is when words are changed in place.
    private static func layer(of made: Made) -> LayerID {
        var bytes = made.page.raw.uuid
        bytes.15 ^= 1
        return LayerID(raw: UUID(uuid: bytes))
    }

    private func done(on made: Made, in bench: Bench) async throws -> [Bool] {
        let place = try #require(await bench.workspace.reader.places().first { $0.id == made.id })
        return try #require(await bench.workspace.reader.tasks(in: place)).map(\.task.isDone)
    }

    private func tasks(of made: Made, in bench: Bench) -> [Glance.Task] { bench.store.load()?.tasks.filter { $0.notebook == made.id } ?? [] }

    /// The app is left and come back to, as the scene says it.
    private func leave(_ bench: Bench) async {
        for tab in bench.workspace.tabs { await tab.editor.flush() }
        bench.workspace.widgets.left()
        await bench.workspace.widgets.settle()
    }

    private func comeBack(_ bench: Bench) async {
        bench.workspace.widgets.came()
        await bench.workspace.widgets.settle()
    }

    @Test("It leaves the notebooks written in last, with their covers, and the first tasks to do, in handwriting for day and night, what is due first; and says so once")
    func leaves() async throws {
        try await withBench { bench in
            let shopping = try await notebook("Shopping", ["milk", "eggs"], in: bench), lab = try await notebook("Lab", in: bench)
            let written = try await HomeTasksTests.write("order the parts", in: bench.workspace.library, lab.path, due: TaskDay(.now))
            await bench.workspace.refreshIdentities()
            await leave(bench)
            let glance = try #require(bench.store.load())
            #expect(glance.notebooks.count <= Glance.mostNotebooks && glance.notebooks.prefix(2).map(\.id) == [lab.id, shopping.id])
            #expect(glance.notebooks[0].name == "Lab")
            let own = glance.tasks.filter { [lab.id, shopping.id].contains($0.notebook) }
            #expect(own.map(\.words) == [nil, "milk", "eggs"] && own[0].id.task == .written(written) && own[0].due == TaskDay(.now))
            #expect(glance.toDo >= 3)
            let pictures = glance.notebooks.prefix(2).compactMap(\.cover).flatMap(\.names) + (own[0].writing?.names ?? [])
            #expect(pictures.count == 6)
            for name in pictures { #expect(bench.store.picture(name).flatMap(UIImage.init(data:)) != nil, "\(name)") }
            #expect(bench.told.count == 1)
            // Nothing changed: nothing is written, nobody is told.
            await leave(bench)
            #expect(bench.told.count == 1)
            // One is trashed: it and its pictures are gone.
            _ = try await bench.workspace.library.trash(at: lab.path)
            await leave(bench)
            #expect(bench.store.load()?.mentioned.contains(lab.id) == false && bench.told.count == 2)
            for name in pictures where name.contains(lab.id.raw.uuidString) { #expect(!bench.store.hasPicture(name)) }
        }
    }

    @Test("A lock takes a notebook out at once, with its pictures, and one that is open again is still in none; the lock off, it is back")
    func locked() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["ring them"], in: bench), other = try await notebook("Biology", ["revise"], in: bench)
            let line = ElementDrawing(ink: strokeDrawing(strokes: 1), layers: [])
            try await bench.workspace.library.store.keep(Flashcard(question: line, answer: line, page: nil, made: 1), in: journal.id)
            await bench.workspace.cards.reload()
            await leave(bench)
            let before = try #require(bench.store.load())
            #expect(before.mentioned.isSuperset(of: [journal.id, other.id]))
            let pictures = try #require(before.notebooks.first { $0.id == journal.id }?.cover?.names)
            let due = before.dueCount(on: .now)
            #expect(due >= 1)

            try await bench.workspace.library.setLocked(journal.id, true)
            try await waitUntil { bench.store.load()?.mentioned.contains(journal.id) == false && !pictures.contains(where: bench.store.hasPicture) }
            #expect(bench.store.load()?.mentioned.contains(other.id) == true)
            try await waitUntil { bench.told.count == 2 }

            // Open to its owner, it is shown in its tab and nowhere else.
            _ = try #require(await bench.workspace.open(path: journal.path, name: "Journal"))
            await leave(bench)
            #expect(bench.workspace.library.locks.isOpen(journal.id) && bench.store.load()?.mentioned.contains(journal.id) == false)
            #expect(try #require(bench.store.load()).dueCount(on: .now) == due - 1)

            try await bench.workspace.library.setLocked(journal.id, false)
            await leave(bench)
            #expect(bench.store.load()?.mentioned.contains(journal.id) == true)
        }
    }

    @Test("Locked with nobody there to take it out, on another iPad or as the app was ended, it goes as the app opens")
    func lockedElsewhere() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["ring them"], in: bench)
            await leave(bench)
            let before = try #require(bench.store.load()), pictures = try #require(before.notebooks.first { $0.id == journal.id }?.cover?.names)
            #expect(before.mentioned.contains(journal.id))
            bench.workspace.widgets.useNone()
            try await bench.workspace.library.setLocked(journal.id, true)
            #expect(bench.store.load() == before)
            let opened = Workspace()
            opened.widgets.use(bench.store) {}
            #expect(await opened.whenReady())
            try await waitUntil { bench.store.load()?.mentioned.contains(journal.id) == false && !pictures.contains(where: bench.store.hasPicture) }
        }
    }

    @Test("Locked while the snapshot is being drawn, it is not in it")
    func lockedMeanwhile() async throws {
        try await withBench { bench in
            let journal = try await notebook("Journal", ["ring them"], in: bench)
            for hops in [0, 3, 12, 40] {
                try await bench.workspace.library.setLocked(journal.id, false)
                bench.workspace.widgets.left()
                for _ in 0..<hops { await hop() }
                try await bench.workspace.library.setLocked(journal.id, true)
                await bench.workspace.widgets.settle()
                try await waitUntil { bench.store.load()?.mentioned.contains(journal.id) != true }
                for _ in 0..<20 { await hop() }
                #expect(bench.store.load()?.mentioned.contains(journal.id) != true, "after \(hops)")
            }
        }
    }

    @Test("A tick made on a widget is on its page once the app is back, and its file is gone only then; one taken back is no change")
    func ticks() async throws {
        try await withBench { bench in
            let shopping = try await notebook("Shopping", ["milk", "eggs", "bread"], in: bench)
            await leave(bench)
            let rows = tasks(of: shopping, in: bench)
            #expect(rows.map(\.words) == ["milk", "eggs", "bread"])
            try bench.store.put(tick(rows[1]))
            try bench.store.put(tick(rows[2]))
            try bench.store.put(tick(rows[2], false))
            await comeBack(bench)
            #expect(try await done(on: shopping, in: bench) == [false, true, false])
            #expect(bench.store.ticks().isEmpty && tasks(of: shopping, in: bench).map(\.words) == ["milk", "bread"], "off the widget before its file is")
            #expect(bench.workspace.banner == nil && bench.workspace.tabs.isEmpty)
        }
    }

    @Test("On an open page a tick is drawn at once and its file waits until the page is saved; unticked there meanwhile, it stays unticked")
    func openPage() async throws {
        try await withBench { bench in
            let shopping = try await notebook("Shopping", ["milk", "eggs"], in: bench)
            await leave(bench)
            let rows = tasks(of: shopping, in: bench)
            let editor = try #require(await bench.workspace.open(path: shopping.path, name: "Shopping"))
            try await waitUntil { editor.notebook.state(of: shopping.page)?.content != nil }
            rows.forEach { try? bench.store.put(tick($0)) }
            await comeBack(bench)
            #expect(try await done(on: shopping, in: bench) == [true, true] && bench.store.ticks().count == 2)
            // Changed their mind about one, on the page.
            let place = try #require(await bench.workspace.reader.places().first { $0.id == shopping.id })
            let milk = try #require(await bench.workspace.reader.tasks(in: place)?.first)
            #expect(await editor.tick(milk.task, false))
            await leave(bench)
            #expect(bench.store.ticks().isEmpty)
            #expect(try await done(on: shopping, in: bench) == [false, true])
            #expect(tasks(of: shopping, in: bench).map(\.words) == ["milk"])
        }
    }

    @Test("What can't be ticked yet waits: a locked notebook, one in the trash; and is ticked once it can be")
    func waits() async throws {
        try await withBench { bench in
            let journal = try await notebook("Kept from others", ["ring them"], in: bench), old = try await notebook("Old", ["tidy"], in: bench)
            await leave(bench)
            let rows = [tasks(of: journal, in: bench), tasks(of: old, in: bench)].compactMap(\.first)
            #expect(rows.count == 2)
            rows.forEach { try? bench.store.put(tick($0)) }
            try await bench.workspace.library.setLocked(journal.id, true)
            let entry = try await bench.workspace.library.trash(at: old.path)
            await bench.workspace.refreshIdentities()
            for _ in 0..<2 { await comeBack(bench) }
            #expect(bench.store.ticks().count == 2 && bench.workspace.banner == nil, "nothing is said of what a lock hides")
            let written = try bench.store.everythingWritten().filter { $0.contains("ring them") || $0.contains("Kept from") }
            #expect(written.isEmpty, "nor written down where the widgets read: \(written.map { $0.prefix(400) })")
            try await bench.workspace.library.setLocked(journal.id, false)
            _ = try await bench.workspace.library.store.recover(entry)
            await bench.workspace.refreshIdentities()
            await comeBack(bench)
            #expect(try await done(on: journal, in: bench) == [true])
            #expect(try await done(on: old, in: bench) == [true])
            #expect(bench.store.ticks().isEmpty)
        }
    }

    @Test("What can never be ticked is said and given up: a line that says something else now, one that is gone, a notebook open to read only or deleted for good")
    func said() async throws {
        try await withBench { bench in
            let shopping = try await notebook("Shopping", ["milk", "eggs"], in: bench)
            @MainActor func tapped() async throws -> Glance.Task {
                bench.workspace.banner = nil
                await leave(bench)
                let row = try #require(tasks(of: shopping, in: bench).last)
                try bench.store.put(tick(row))
                return row
            }
            _ = try await tapped()
            try await write(["milk", "call the bank"], on: shopping, in: bench)
            await comeBack(bench)
            #expect(try await done(on: shopping, in: bench) == [false, false], "another task was not ticked in its place")
            #expect(bench.store.ticks().isEmpty && bench.workspace.banner == "A task you ticked on a widget has changed in Shopping since, so it isn't ticked.")

            _ = try await tapped()
            try await write(["milk"], on: shopping, in: bench)
            await comeBack(bench)
            #expect(bench.store.ticks().isEmpty && bench.workspace.banner?.contains("has changed in Shopping") == true)

            _ = try await tapped()
            let editor = try #require(await bench.workspace.open(path: shopping.path, name: "Shopping"))
            try await waitUntil { editor.notebook.state(of: shopping.page)?.content != nil }
            editor.setReading(true)
            await comeBack(bench)
            #expect(bench.store.ticks().isEmpty && bench.workspace.banner == "Shopping is open to read only, so its tasks can't be ticked.")
            editor.setReading(false)
            await bench.workspace.close(tabID: shopping.id)

            _ = try await tapped()
            try await bench.workspace.library.store.deletePermanently(try await bench.workspace.library.trash(at: shopping.path))
            await bench.workspace.refreshIdentities()
            await comeBack(bench)
            #expect(bench.store.ticks().isEmpty && bench.workspace.banner == "A task you ticked on a widget is in a notebook that's no longer in your library.")
        }
    }

    @Test("Come back before the snapshot is drawn, and it is given up; leaving again leaves it whole")
    func givenUp() async throws {
        try await withBench { bench in
            let shopping = try await notebook("Shopping", ["milk"], in: bench)
            for hops in [0, 2, 8, 30, 90] {
                bench.workspace.widgets.left()
                for _ in 0..<hops { await hop() }
                bench.workspace.widgets.came()
                await bench.workspace.widgets.settle()
            }
            await leave(bench)
            let glance = try #require(bench.store.load())
            #expect(glance.mentioned.contains(shopping.id))
            #expect(glance.pictures.allSatisfy(bench.store.hasPicture), "none is named that isn't there")
        }
    }

    @Test("Each tap goes where it says: a notebook, a task's page, Tasks, Review, and a new note at the top of the library")
    func taps() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, shopping = try await notebook("Shopping", ["milk"], in: bench)
            await leave(bench)
            let row = try #require(tasks(of: shopping, in: bench).first)
            workspace.isSettingsShown = true
            await workspace.open(.notebook(shopping.id))
            #expect(workspace.activeTabID == shopping.id && !workspace.isSettingsShown)
            await workspace.open(.tasks)
            #expect(workspace.activeTabID == nil && workspace.browser.section == .tasks)
            await workspace.open(.task(row.id, in: shopping.id))
            #expect(workspace.activeTabID == shopping.id && workspace.activeTab?.editor.currentPageID == shopping.page && workspace.banner == nil)
            await workspace.open(.notebook(NotebookID()))
            #expect(workspace.banner == "That notebook is no longer in your library." && workspace.activeTabID == shopping.id)
            workspace.banner = nil
            workspace.browser.enter(try #require(try await workspace.library.tree().first { $0.relativePath == bench.folder }))
            await workspace.open(.quickNote)
            let made = try #require(workspace.activeTab)
            #expect(made.id != shopping.id && LibraryPath.parent(of: made.path) == "")
            await workspace.close(tabID: made.id)
            try await workspace.library.store.deletePermanently(try await workspace.library.trash(at: made.path))
            workspace.browser.section = .documents
        }
    }

    @Test("Ticks, taps on the page, locks, comings and goings in any order lose none: at the end each task is as it was last tapped", arguments: 0..<3)
    func abuse(seed: UInt64) async throws {
        try await withBench { bench in
            var dice = HandwrittenSamples.Dice(seed &+ 7)
            let books = [try await notebook("One", ["a", "b", "c"], in: bench), try await notebook("Two", ["d", "e"], in: bench)]
            await leave(bench)
            let rows = books.flatMap { tasks(of: $0, in: bench) }
            #expect(rows.count == 5)
            var last = [Bool](repeating: false, count: 5)
            for _ in 0..<40 {
                switch Int.random(in: 0..<8, using: &dice) {
                case 0..<4:
                    let n = Int.random(in: 0..<5, using: &dice)
                    last[n].toggle()
                    try bench.store.put(tick(rows[n], last[n]))
                case 4: await comeBack(bench)
                case 5: await leave(bench)
                case 6:
                    let book = books.randomElement(using: &dice)!
                    try await bench.workspace.library.setLocked(book.id, Bool.random(using: &dice))
                default:
                    if let tab = bench.workspace.tabs.first { await bench.workspace.close(tabID: tab.id) } else {
                        let book = books.randomElement(using: &dice)!
                        _ = await bench.workspace.open(path: book.path, name: "Book")
                    }
                }
            }
            for book in books { try await bench.workspace.library.setLocked(book.id, false) }
            await comeBack(bench)
            await leave(bench)
            #expect(bench.store.ticks().isEmpty)
            #expect(try await done(on: books[0], in: bench) + done(on: books[1], in: bench) == last)
        }
    }
}

/// Every widget at the sizes it has on an iPad.
@Suite("How the widgets are laid out", .serialized)
@MainActor
struct WidgetFaceTests {
    private static func picture(_ size: CGSize) -> Data {
        UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.black.setFill()
            context.fill(CGRect(x: 10, y: 10, width: size.width - 20, height: 6))
        }
    }

    private static let glance: Glance = {
        var glance = Glance()
        let cover = Glance.Picture(light: "cover", dark: "cover", width: 320, height: 414), line = Glance.Picture(light: "line", dark: "line", width: 520, height: 30)
        glance.notebooks = ["Cell biology", "A notebook with rather a long name", "Calculus II", "Journal", "Lab", "Physics", "Essay", "Travel"].map { Glance.Notebook(id: NotebookID(), name: $0, cover: cover) }
        glance.hasCards = true
        glance.due = [Glance.Due(day: StudyDay(.now), count: 1_204)]
        let today = TaskDay(.now)
        glance.tasks = (0..<12).map { n in
            Glance.Task(
                id: handwritten(), notebook: NotebookID(), name: "Calculus II", words: n.isMultiple(of: 3) ? "Send the lab report to everyone in the group \(n)" : nil, writing: line,
                due: n.isMultiple(of: 2) ? today.adding(days: n * 3 - 1) : nil, isLocked: false
            )
        }
        glance.toDo = 27
        return glance
    }()

    private static let faces: [(name: String, shapes: [WidgetShape])] = [
        ("jump back in", [.small, .medium, .large, .extraLarge, .tall]), ("quick note", [.small, .circular]),
        ("review", [.small, .circular, .rectangular, .inline]), ("tasks", [.medium, .large, .circular, .rectangular]),
    ]

    @ViewBuilder private static func face(_ name: String, _ shape: WidgetShape, _ moment: GlanceMoment) -> some View {
        switch name {
        case "jump back in": JumpBackFace(moment: moment, shape: shape)
        case "quick note": QuickNoteFace(shape: shape)
        case "review": ReviewFace(moment: moment, shape: shape)
        default:
            TasksFace(moment: moment, shape: shape) { _, isDone in
                Button {} label: { WidgetTaskCircle(isDone: isDone).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
    }

    @Test("Nothing is cut off, lies over another or is under a finger's width, on any iPad, by day, by night, in one tint, with words of any size, full or empty", arguments: WidgetSizes.allCases)
    func fits(on screen: WidgetSizes) async throws {
        let cover = Self.picture(CGSize(width: 320, height: 414)), line = Self.picture(CGSize(width: 1040, height: 60))
        let pictures = GlancePictures { $0 == "cover" ? cover : line }
        let workspace = Workspace()
        for (name, shapes) in Self.faces {
            for shape in shapes {
                for (type, glance, scheme, isTinted) in [
                    (DynamicTypeSize.large, Self.glance as Glance?, ColorScheme.light, false), (.accessibility5, Self.glance, .dark, false), (.xSmall, Self.glance, .dark, true), (.accessibility5, Glance(), .light, false), (.large, nil, .light, true),
                ] {
                    let moment = GlanceMoment(date: .now, glance: glance)
                    let size = screen[shape], room = CGSize(width: 860, height: 860)
                    let laid = try LaidOutScreen(
                        Self.face(name, shape, moment).environment(\.glancePictures, pictures).environment(\.isWidgetTinted, isTinted).environment(\.colorScheme, scheme)
                            .frame(width: size.width, height: size.height).frame(maxWidth: .infinity, maxHeight: .infinity),
                        in: workspace, size: room, typeSize: type
                    )
                    defer { laid.close() }
                    // One on the Lock Screen is as small as it is, and a tap as a whole.
                    var faults = try await laid.faults { _ in [.circular, .rectangular, .inline].contains(shape) }
                    let edge = CGRect(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2, width: size.width, height: size.height).insetBy(dx: -0.6, dy: -0.6)
                    faults += try await laid.elements().filter { !edge.contains($0.frame) }.map { "out of the widget: \($0.label.prefix(40)) at \($0.frame.offsetBy(dx: -edge.minX, dy: -edge.minY).integral)" }
                    #expect(faults.isEmpty, "\(name) \(shape) on \(screen), \(type), \(glance.map { $0.notebooks.isEmpty ? "empty" : "full" } ?? "new"): \(faults.joined(separator: "; "))")
                }
            }
        }
    }

    @Test("A wide widget has three tasks and a large one as many as fit under its name, each with a circle to tick and a way to its page")
    func rows() async throws {
        let workspace = Workspace()
        for (shape, count) in [(WidgetShape.medium, 3), (.large, 6)] {
            let laid = try LaidOutScreen(Self.face("tasks", shape, GlanceMoment(date: .now, glance: Self.glance)), in: workspace, size: WidgetSizes.eleven[shape])
            defer { laid.close() }
            let rows = try await laid.elements().filter { $0.label.contains("Calculus II") }
            #expect(rows.count == 2 * count, "\(shape): \(rows.map(\.label))")
        }
    }

    @Test("With no app group the app has no widgets, says nothing of them, and leaving it and coming back is nothing")
    func none() async throws {
        let desk = WidgetDesk(store: nil) { Issue.record("nobody is there to be told") }
        #expect(!desk.hasWidgets)
        desk.left()
        desk.came()
        await desk.refresh()
        await desk.putAway([NotebookID()])
        await desk.settle()
    }
}
