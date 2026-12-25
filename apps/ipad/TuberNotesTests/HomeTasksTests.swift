import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// The library's tasks on Home (`Docs/Contract.md`, *Tasks are on Home once
/// there is one*): which there are, what each filter shows, and ticks that are
/// on the page.
@Suite("Tasks on Home")
@MainActor
struct HomeTasksTests {
    private static let today = TaskDay("2026-12-23")!

    private static func list(_ words: [String], done: Set<Int> = [], locked: Bool = false, y: Double = 100) -> Layer {
        Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 40, y: y, width: 400, height: 80), runs: [TextRun(string: words.joined(separator: "\n"), style: .body)], alignment: .leading,
            paragraphs: words.indices.map { done.contains($0) ? .done : .todo }
        )), locked: locked)
    }

    /// Writes `line` on the first page of `item` and makes it a task.
    static func write(_ line: String, in library: Library, _ path: String, page: Int = 0, due: TaskDay? = nil, isDone: Bool = false) async throws -> TaskID {
        guard case .opened(let notebook) = await library.checkout(path) else { throw LibraryError.itemNotFound(path) }
        var dice = HandwrittenSamples.Dice(UInt64(line.count))
        let words = HandwrittenSamples.write(line, at: CGPoint(x: 100, y: 300), dice: &dice), sheet = notebook.pageIDs[page]
        notebook.windowChanged(to: [sheet])
        try await waitUntil { notebook.state(of: sheet)?.content != nil }
        notebook.inkChanged(on: sheet, Ink(strokes: (notebook.state(of: sheet)?.content?.ink.strokes ?? []) + words))
        guard case .accepted(let made) = notebook.editSelection(on: sheet, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { throw CancellationError() }
        if let due { _ = notebook.editSelection(on: sheet, made, edit: .due(due)) }
        if isDone { _ = notebook.editSelection(on: sheet, made, edit: .tick(true)) }
        #expect(await notebook.close() == .clean)
        library.release(path)
        return TaskID(of: words.map(\.id))
    }

    /// Three notebooks with tasks and one without, and the list of them.
    private func bench() async throws -> (LibraryBench, HomeTasks, ticks: () -> [Bool]) {
        let bench = try LibraryBench()
        _ = try await bench.add("None", [[]])
        _ = try await bench.add("Shopping", [[Self.list(["milk", "eggs", "bread"], done: [1])], [Self.list(["later"]), Self.list(["kept"], locked: true, y: 400)]])
        _ = try await bench.add("Lab", [[], []])
        _ = try await Self.write("order the parts", in: bench.library, "Lab.tubernotes", due: Self.today)
        _ = try await Self.write("ask", in: bench.library, "Lab.tubernotes", page: 1, due: Self.today.adding(days: 5), isDone: true)
        let asked = Asked()
        let tasks = HomeTasks(reader: bench.reader, hadAny: { false }, remember: { asked.any.append($0) }, perform: { [library = bench.library] task, isDone in
            asked.ticks.append(isDone)
            guard !asked.refuses, case .opened(let notebook) = await library.checkout(task.place.path) else { return .refused }
            let ticked = await notebook.tick(task.task.id, isDone, on: task.task.page)
            _ = await notebook.close()
            library.release(task.place.path)
            return ticked ? .made : .refused
        })
        self.asked.value = asked
        return (bench, tasks, { asked.ticks })
    }

    private final class Asked { var ticks: [Bool] = [], any: [Bool] = [], refuses = false }
    private final class Box { var value: Asked? }
    private let asked = Box()

    private func words(_ sections: [HomeTasks.Section]) -> [String: [String]] {
        Dictionary(uniqueKeysWithValues: sections.map { section in
            (section.title, section.tasks.map { if case .typed(let words, _, _, _) = $0.task.words { words } else { "written \($0.whereItIs)" } })
        })
    }

    @Test("Every task by its notebook, the one changed last first, in the order of its pages; none that is in the trash; an open notebook's as it is now")
    func whichThereAre() async throws {
        let (bench, tasks, _) = try await bench()
        #expect(!tasks.hasAny && !tasks.isRead)
        tasks.reload()
        await tasks.settle()
        #expect(tasks.isRead && tasks.hasAny && asked.value?.any == [true])
        #expect(tasks.groups.map(\.place.name) == ["Lab", "Shopping"] && tasks.toDoCount == 5)
        let sections = tasks.sections(on: Self.today)
        #expect(sections.map(\.title) == ["Lab", "Shopping"])
        #expect(words(sections) == ["Lab": ["written Page 1"], "Shopping": ["milk", "bread", "later", "kept"]])
        #expect(sections[1].tasks.map(\.number) == [1, 1, 2, 2] && sections[1].tasks.map(\.task.isLocked) == [false, false, false, true])

        let (editor, notebook) = try await bench.open("Shopping.tubernotes"), page = notebook.pageIDs[0]
        notebook.bookmark(notebook.pageIDs[0], titled: "The list")
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let layer = notebook.state(of: page)!.content!.layers[0].id
        notebook.toggleTick(on: page, layer: layer, paragraph: 0)
        tasks.reload()
        await tasks.settle()
        let open = tasks.sections(on: Self.today).first { $0.title == "Shopping" }!
        #expect(open.tasks.count == 3 && open.tasks[0].whereItIs == "The list, page 1", "not saved yet")
        try notebook.movePageToTrash(notebook.pageIDs[1])
        tasks.reload()
        await tasks.settle()
        #expect(tasks.sections(on: Self.today).first { $0.title == "Shopping" }?.tasks.count == 1)
        #expect(await editor.close() == .clean)
        bench.editors = [:]
        bench.library.release("Shopping.tubernotes")
        _ = try await bench.library.trash(at: "Shopping.tubernotes")
        _ = try await bench.library.trash(at: "Lab.tubernotes")
        tasks.reload()
        await tasks.settle()
        #expect(tasks.groups.isEmpty && !tasks.hasAny && asked.value?.any.last == false && tasks.emptyWords == "No tasks")
    }

    @Test("To do, due and done, and one notebook alone; what is due comes by its day")
    func filters() async throws {
        let (bench, tasks, _) = try await bench()
        for (n, days) in [-3, 1, 1, 30].enumerated() { _ = try await Self.write("task \(n)", in: bench.library, "None.tubernotes", due: Self.today.adding(days: days)) }
        tasks.reload()
        await tasks.settle()
        tasks.filter = .due
        var sections = tasks.sections(on: Self.today)
        #expect(sections.map(\.title) == ["Overdue", "Today", "Tomorrow", "Later"] && sections.map(\.tasks.count) == [1, 1, 2, 1])
        #expect(sections.map(\.isByDay) == [true, true, true, true])
        tasks.filter = .done
        sections = tasks.sections(on: Self.today)
        #expect(Set(sections.map(\.title)) == ["Lab", "Shopping"] && words(sections)["Shopping"] == ["eggs"])
        tasks.notebook = tasks.groups.first { $0.place.name == "None" }?.id
        #expect(tasks.sections(on: Self.today).isEmpty && tasks.emptyWords == "Nothing done yet")
        tasks.filter = .toDo
        #expect(tasks.sections(on: Self.today).map(\.title) == ["None"])
        // The notebook goes, and so does the choice of it.
        _ = try await bench.library.trash(at: "None.tubernotes")
        tasks.reload()
        await tasks.settle()
        #expect(tasks.notebook == nil && tasks.sections(on: Self.today).count == 2)
    }

    @Test("A tick is shown at once and stays in its row until the list is left, is made on the page, and one that can't be made is taken back")
    func ticking() async throws {
        let (bench, tasks, ticks) = try await bench(), space = bench.library.store.space
        tasks.reload()
        await tasks.settle()
        let all = tasks.sections(on: Self.today).flatMap(\.tasks), one = all.first { $0.task.id.written != nil }!, milk = all.first { $0.task.id.written == nil }!
        tasks.tick(one)
        tasks.tick(milk)
        #expect(tasks.isDone(one) && tasks.isDone(milk) && tasks.toDoCount == 3)
        #expect(tasks.sections(on: Self.today).flatMap(\.tasks).count == all.count, "and still where they were")
        await tasks.settle()
        await tasks.settle()
        #expect(ticks() == [true, true])
        #expect(tasks.sections(on: Self.today).flatMap(\.tasks).first { $0.id == one.id }.map(tasks.isDone) == true)
        #expect(try await space.listedTasks(of: one.place.id)[one.task.page]?.first { $0.id == one.task.id }?.isDone == true)
        #expect(try await space.listedTasks(of: milk.place.id)[milk.task.page]?.map(\.isDone) == [true, true, false])
        // Tapped three times before the first could be made: the last is what
        // counts.
        let again = tasks.sections(on: Self.today).flatMap(\.tasks).first { $0.id == milk.id }!
        for _ in 0..<3 { tasks.tick(again) }
        #expect(!tasks.isDone(again))
        await tasks.settle()
        await tasks.settle()
        #expect(try await space.listedTasks(of: milk.place.id)[milk.task.page]?.map(\.isDone) == [false, true, false])
        tasks.leaveTicked()
        #expect(!tasks.sections(on: Self.today).flatMap(\.tasks).contains { $0.id == one.id })
        asked.value?.refuses = true
        tasks.tick(milk)
        #expect(tasks.isDone(milk))
        await tasks.settle()
        #expect(!tasks.isDone(milk))
        let locked = all.first(where: \.task.isLocked)!
        tasks.tick(locked)
        #expect(!tasks.isDone(locked))
    }

    @Test("The handwriting is drawn on one line at the size of the row, a page's at once, in light and dark")
    func handwriting() async throws {
        let (bench, tasks, _) = try await bench()
        tasks.reload()
        await tasks.settle()
        let one = try #require(tasks.groups.flatMap(\.tasks).first { $0.task.id.written != nil })
        for isDark in [false, true] {
            let drawn = try #require(await tasks.writing(of: one, isDark: isDark, density: 2))
            #expect(drawn.size.height <= HomeTasks.tallest && drawn.size.width > 60 && drawn.size.width < 400, "\(drawn.size)")
            #expect(abs(CGFloat(drawn.image.width) - drawn.size.width * 2) <= 2)
            let again = await tasks.writing(of: one, isDark: isDark, density: 2)
            #expect(again?.image === drawn.image, "drawn once")
        }
        let place = await bench.reader.region(of: one)
        #expect(place.map { $0.width > 100 && $0.x < 100 } == true, "with its circle")
        let typed = try #require(tasks.groups.flatMap(\.tasks).first { $0.task.id.written == nil })
        let row = await bench.reader.region(of: typed)
        #expect(row.map { $0.height > 8 && $0.height < 40 && $0.y >= 100 } == true)
    }

    @Test("Whatever is tapped in the list while notebooks are opened, written in and closed, every tick left is the last one made", arguments: 1...4 as ClosedRange<UInt64>)
    func abuse(_ seed: UInt64) async throws {
        let workspace = Workspace(), store = workspace.library.store, name = "Tasks \(UUID().uuidString.prefix(6))"
        var paths: [String] = []
        for n in 0..<2 {
            let made = try await store.createNotebook(named: "\(name) \(n)", in: "")
            paths.append(made.relativePath)
            for line in ["call the lab", "ask", "read it again"] { _ = try await Self.write(line, in: workspace.library, made.relativePath) }
        }
        let tasks = workspace.tasks
        await workspace.refreshIdentities()
        await tasks.settle()
        var dice = SeededDice(seed)
        var wanted: [HomeTask.ID: Bool] = [:]
        for _ in 0..<40 {
            let mine = tasks.groups.filter { $0.place.name.hasPrefix(name) }.flatMap(\.tasks)
            #expect(mine.count == 6)
            switch Int.random(in: 0..<9, using: &dice) {
            case 0...3:
                let one = mine.randomElement(using: &dice)!
                tasks.tick(one)
                wanted[one.id] = tasks.isDone(one)
            case 4: tasks.filter = HomeTasks.Filter.allCases.randomElement(using: &dice)!
            case 5: tasks.reload()
            case 6: await workspace.open(path: paths.randomElement(using: &dice)!, name: name)
            case 7: await workspace.open(mine.randomElement(using: &dice)!)
            default: if let tab = workspace.tabs.filter({ $0.name.hasPrefix(name) }).randomElement(using: &dice) { await workspace.close(tabID: tab.id) }
            }
            if Bool.random(using: &dice) { await tasks.settle() }
        }
        await tasks.settle()
        await tasks.settle()
        #expect(workspace.banner == nil, "\(workspace.banner ?? "")")
        for tab in workspace.tabs where tab.name.hasPrefix(name) { await workspace.close(tabID: tab.id) }
        for group in tasks.groups where group.place.name.hasPrefix(name) {
            let saved = try await store.space.listedTasks(of: group.id).values.flatMap(\.self)
            for task in group.tasks where wanted[task.id] != nil {
                #expect(saved.first { $0.id == task.task.id }?.isDone == wanted[task.id])
                #expect(tasks.isDone(task) == wanted[task.id])
            }
        }
        for path in paths { _ = try await workspace.library.trash(at: path) }
    }
}

private struct SeededDice: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
