import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// Tasks made of what is written (`Docs/Contract.md`, *A task is writing with
/// a circle beside it*): the circle and the check, what every edit leaves of
/// them, and what is kept.
@Suite("Tasks")
@MainActor
struct PageTaskTests {
    /// A line of made-up words, each one stroke of ups and downs `letter` tall.
    static func line(_ count: Int, at x: Double, _ y: Double, letter: Double = 10, from time: Int64 = 1_000, color: RGBA8 = .black) -> [InkStroke] {
        (0..<count).map { n in
            let left = x + Double(n) * 5 * letter
            let points = (0...8).map { CGPoint(x: left + Double($0) * letter * 0.45, y: $0.isMultiple(of: 2) ? y - letter : y) }
            let drawn = InkStroke.drawn(TestInk.pen(width: 1.5, color: color), through: TestInk.polyline(points, spacing: 1.5, cusps: 2))
            return drawn.renewed(at: time + Int64(n))
        }
    }

    private static func note(_ x: Double, _ y: Double, width: Double = 260, height: Double = 160, raised: Int64 = 500) -> Layer {
        Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
            payload: .sticky(StickyNote(width: width, height: height, color: StickyNote.colors[0])), raised: raised
        )
    }

    /// The page's ink with one task of `words`, and which it is.
    private static func made(_ strokes: [InkStroke], of words: [InkStroke]? = nil, _ layers: [Layer] = [], on page: PageGeometry = .letter) throws -> (ink: Ink, task: TaskID) {
        let made = try #require(Ink(strokes: strokes).makingTasks([(words ?? strokes).map(\.id)], on: page, layers))
        return (made.ink, try #require(made.made.first))
    }

    private static func circle(_ task: TaskID, in ink: Ink) -> InkStroke? { ink.strokes.first { $0.id == task.circle && $0.task?.part == .circle } }
    private static func middle(_ stroke: InkStroke) -> CGPoint { CGPoint(x: stroke.transform.affine.tx, y: stroke.transform.affine.ty) }

    private func notebook(_ name: String, pages: Int = 1, _ ink: Ink, _ layers: [Layer] = []) async throws -> (Scratch, Notebook, PageID) {
        let scratch = try Scratch(name)
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: pages))
        let notebook = try await Notebook.open(store: store, schedule: fast), page = notebook.pageIDs[0]
        notebook.windowChanged(to: notebook.pageIDs)
        try await waitUntil { notebook.pageIDs.allSatisfy { notebook.state(of: $0)?.content != nil } }
        for layer in layers { try notebook.insertLayer(layer, on: page) }
        if !ink.isEmpty { notebook.inkChanged(on: page, ink) }
        return (scratch, notebook, page)
    }

    /// What is on `page` once it has been saved and read again.
    private func onDisk(_ scratch: Scratch, _ page: PageID) async throws -> PageContent {
        guard case .ready(let content) = await Notebook.decode(try await NotebookStore.at(scratch.notebookURL).loadPage(page)) else { throw CancellationError() }
        return content
    }

    // MARK: The mark

    @Test("Its names come from its words whatever order they are in, and the two strokes it is marked with are the same whoever makes them")
    func names() throws {
        let ids = (1...3).map { StrokeID(UUID(uuidString: "00000000-0000-4000-8000-00000000000\($0)")!) }, task = TaskID(of: ids)
        #expect(task == TaskID(of: ids.reversed()) && task != TaskID(of: ids.dropLast()))
        #expect(Set([task.raw, task.circle.raw, task.check.raw]).count == 3 && task.raw.uuid.6 >> 4 == 8)
        // Every iPad has to come to these, whatever build it runs.
        #expect([task.raw, task.circle.raw, task.check.raw].map(\.uuidString) == Self.frozen, "\([task.raw, task.circle.raw, task.check.raw].map(\.uuidString))")
        let words = Self.line(3, at: 200, 300), one = try Self.made(words), other = try Self.made(words)
        #expect(one.ink == other.ink && one.task == other.task)
        // The record is of nothing that moves: made after the words were put
        // elsewhere, only where it lies differs.
        let moved = words.map { $0.transformed(by: CGAffineTransform(translationX: 40, y: 90))! }
        let elsewhere = try Self.made(moved)
        let there = try #require(Self.circle(elsewhere.task, in: elsewhere.ink)), here = try #require(Self.circle(one.task, in: one.ink))
        #expect(there.id == here.id && there.samples == here.samples && there.pen == here.pen && there.created == here.created && there.brushVersion == here.brushVersion)
        #expect(InkEngine.decode(InkEngine.encode(Ink(strokes: [here, TaskLook.check(over: here, of: one.task)]))).map(\.strokes.count) == .success(2))
        #expect(TaskLook.isMark(here) && !words.contains(where: TaskLook.isMark))
    }

    static let frozen = ["5942CD67-49A0-899F-9F99-9CF76A71D801", "58C14F4E-5C82-8D72-B615-1730C196ECFA", "9F966955-C76C-8EF4-AF7D-230F33F495CC"]

    @Test("The circle stands before the first line, as tall as a line and a half of small letters, clear of a bullet and of the page's edge, and in the ink of the words")
    func whereTheCircleIs() throws {
        let red = RGBA8(red: 0xC4, green: 0x24, blue: 0x1D, alpha: 0xFF)
        // Letters 10 points tall and drawn 1.5 wide: 11.5, and half as much again.
        let words = Self.line(3, at: 200, 300, color: red) + Self.line(2, at: 200, 330, from: 2_000, color: red)
        let one = try Self.made(words), circle = try #require(Self.circle(one.task, in: one.ink)), at = Self.middle(circle)
        #expect(circle.bounds.maxX < 200 && circle.bounds.maxX > 180 && abs(at.y - 295) < 1.5 && abs(circle.bounds.height - 17.25) < 1.5, "\(circle.bounds)")
        #expect(circle.pen.color == red && circle.isFill && circle.task?.part == .circle)
        #expect(one.ink.strokes.map(\.id) == words.map(\.id) + [circle.id], "after its words, whose places in the order are theirs")
        // A bullet where it would be.
        let bullet = TestInk.line(from: CGPoint(x: 186, y: 294), to: CGPoint(x: 189, y: 296)).renewed(at: 900)
        let past = try Self.made([bullet] + words, of: words)
        #expect(try #require(Self.circle(past.task, in: past.ink)).bounds.maxX < bullet.bounds.minX)
        // Writing that begins at the page's edge has it after.
        let edge = Self.line(2, at: 6, 300), beside = try Self.made(edge)
        #expect(try #require(Self.circle(beside.task, in: beside.ink)).bounds.minX > edge[1].bounds.maxX)
        // A drawing has one too, no larger than a finger needs.
        let drawing = [TestInk.line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 400, y: 500))], drawn = try Self.made(drawing)
        #expect(try #require(Self.circle(drawn.task, in: drawn.ink)).bounds.height <= 24.5)
        // Nothing written, nothing to do.
        let highlight = TestInk.line(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 200, y: 100), kind: .highlighter)
        #expect(Ink(strokes: [highlight, circle]).makingTasks([[highlight.id, circle.id]], on: .letter, []) == nil)
    }

    @Test("One of each line has a circle by each, and writing already partly a task's makes one of all of it, with its day")
    func manyAndJoined() throws {
        let lines = (0..<3).flatMap { Self.line(3, at: 120, 200 + Double($0) * 40, from: 1_000 + Int64($0) * 100) }, ink = Ink(strokes: lines)
        let groups = ink.writtenLines(among: Set(lines.map(\.id)))
        #expect(groups.map(\.count) == [3, 3, 3])
        let made = try #require(ink.makingTasks(groups, on: .letter, []))
        #expect(made.made.count == 3 && made.ink.tasks.count == 3)
        #expect(made.made.map { Self.middle(Self.circle($0, in: made.ink)!).y.rounded() } == [195, 235, 275])
        let day = try #require(TaskDay("2026-12-24"))
        let dated = made.ink.giving(day, to: [made.made[1]]).ticking(made.made[1], true)
        let joined = try #require(dated.makingTasks([Array(lines[0..<4].map(\.id))], on: .letter, []))
        #expect(joined.ink.tasks.count == 2 && joined.ink.tasks.first { $0.id == joined.made[0] }?.words.count == 6)
        #expect(joined.ink.tasks.first { $0.id == joined.made[0] }?.due == day && !joined.ink.isDone(joined.made[0]))
        #expect(joined.ink.strokes.count { $0.isTaskMark } == 2)
    }

    @Test("Days are days of the calendar, said by how near they are")
    func days() throws {
        for bad in ["2026-02-29", "2026-13-01", "26-01-01", "2026-1-1", "", "2026-12-24T10", "٢٠٢٦-١٢-٢٤"] { #expect(TaskDay(bad) == nil) }
        let today = try #require(TaskDay("2026-12-23"))
        #expect(today.description == "2026-12-23" && today.adding(days: 9).description == "2027-01-01" && today.adding(days: 9).days(since: today) == 9)
        #expect(try JSONDecoder().decode([TaskDay].self, from: JSONEncoder().encode([today])) == [today])
        #expect([0, 1, -1].map { today.adding(days: $0).words(from: today) } == ["Today", "Tomorrow", "Yesterday"])
        #expect(today.adding(days: 3).words(from: today) == today.adding(days: 3).date.formatted(.dateTime.weekday(.wide)))
        #expect(!today.adding(days: 7).words(from: today).contains("2026") && today.adding(days: 40).words(from: today).contains("2027"))
        // A Wednesday's next week is the Monday; so are a Sunday's and a
        // Monday's.
        #expect(today.nextWeek.description == "2026-12-28" && today.adding(days: 4).nextWeek.description == "2026-12-28")
        #expect(today.nextWeek.nextWeek.description == "2027-01-04")
        let clock = TaskDay(DateComponents(calendar: .current, year: 2026, month: 12, day: 23, hour: 23, minute: 59).date!)
        #expect(clock == today)
    }

    // MARK: What an edit leaves

    @Test("A loop takes the circle with all of its words, some of them alone, and the whole of it by its circle; a tap's reach finds the nearest circle")
    func whatALoopTakes() throws {
        let words = Self.line(3, at: 200, 300), other = Self.line(2, at: 200, 400, from: 3_000)
        let one = try Self.made(words + other, of: words), ink = one.ink.ticking(one.task, true), all = Set(words.map(\.id)), marks: Set = [one.task.circle, one.task.check]
        #expect(ink.takingTasksWhole(all) == all.union(marks))
        #expect(ink.takingTasksWhole([words[0].id]) == [words[0].id] && ink.takingTasksWhole([words[0].id, one.task.circle]) == [words[0].id])
        #expect(ink.takingTasksWhole([one.task.circle]) == all.union(marks) && ink.takingTasksWhole([one.task.check]) == all.union(marks))
        #expect(ink.takingTasksWhole([other[0].id, one.task.circle]) == [other[0].id], "a circle among other writing is not asked for")
        #expect(ink.takingTasksWhole([]) == [] && Ink(strokes: other).takingTasksWhole([other[0].id]) == [other[0].id])
        let at = Self.middle(try #require(Self.circle(one.task, in: ink)))
        #expect(ink.task(at: CGPoint(x: at.x - 20, y: at.y), within: 22) == one.task && ink.task(at: CGPoint(x: at.x - 24, y: at.y), within: 22) == nil)
    }

    @Test("The circle goes with the last of its words, is whole again after a graze, and is taken by an eraser over its middle")
    func erased() throws {
        let words = Self.line(3, at: 200, 300), one = try Self.made(words), ink = one.ink.ticking(one.task, true)
        let two = Ink(strokes: ink.strokes.filter { $0.id != words[0].id }).tasksSettled
        #expect(two.tasks.map(\.words.count) == [2] && two.isDone(one.task) && two.tasks[0].id == one.task)
        #expect(Ink(strokes: ink.strokes.filter { stroke in !words.contains { $0.id == stroke.id } }).tasksSettled.isEmpty)
        let circle = try #require(Self.circle(one.task, in: ink)), at = Self.middle(circle)
        func erasing(_ id: StrokeID, at x: Double) -> Ink {
            Ink(strokes: ink.strokes.map { $0.id == id ? TestInk.erased($0, along: [CGPoint(x: x, y: at.y - 30), CGPoint(x: x, y: at.y + 30)], radius: 2) : $0 })
        }
        #expect(erasing(circle.id, at: circle.bounds.minX).tasksSettled == ink && erasing(one.task.check, at: circle.bounds.minX).tasksSettled == ink)
        let gone = erasing(circle.id, at: at.x).tasksSettled
        #expect(gone.strokes.map(\.id) == words.map(\.id) && gone.strokes.allSatisfy { $0.task == nil })
        // The check alone, by the eraser that takes whole strokes.
        let unticked = Ink(strokes: ink.strokes.filter { $0.id != one.task.check }).tasksSettled
        #expect(!unticked.isDone(one.task) && unticked.tasks.count == 1)
        #expect(Ink(strokes: words).tasksSettled == Ink(strokes: words))
    }

    @Test("A copy is a task of its own, ticked as the first was and with its day; words copied without the circle are writing")
    func copies() throws {
        let words = Self.line(3, at: 200, 300), one = try Self.made(words), day = TaskDay("2026-12-24")
        let ink = one.ink.giving(day, to: [one.task]).ticking(one.task, true)
        let copy = ink.copied(), task = try #require(copy.tasks.first)
        #expect(copy.tasks.count == 1 && task.id != one.task && task.due == day && copy.isDone(task.id) && task.id == TaskID(of: task.words.map(StrokeID.init)))
        #expect(Self.circle(task.id, in: copy) != nil && Set(copy.strokes.map(\.id)).isDisjoint(with: ink.strokes.map(\.id)))
        let both = PageStack.adding(ink, [], to: ink, [])
        #expect(both.ink.tasks.count == 2 && both.strokes.count == 5 && both.strokes.isSubset(of: both.ink.strokes.map(\.id)))
        #expect(both.ink.tasks.allSatisfy { both.ink.isDone($0.id) })
        let bare = PageStack.adding(Ink(strokes: words.map { $0.with(task: TaskMark(id: one.task, part: .word)) }), [], to: ink, [])
        #expect(bare.ink.tasks.map(\.id) == [one.task])
    }

    // MARK: On a page

    @Test("Made, ticked, dated and unmade in the notebook, each is one step to undo, and is on disk as it is on the page")
    func inTheNotebook() async throws {
        let words = Self.line(3, at: 200, 300), (scratch, notebook, page) = try await notebook("tasks-notebook", Ink(strokes: words))
        func ink() -> Ink { notebook.state(of: page)!.content!.ink }
        let picked = CanvasSelection.strokes(Set(words.map(\.id)))
        guard case .accepted(let made) = notebook.editSelection(on: page, picked, edit: .makeTask(eachLine: false)) else { Issue.record("it is refused"); return }
        let task = try #require(ink().tasks.first?.id)
        #expect(made.strokeIDs == picked.strokeIDs.union([task.circle]))
        notebook.toggleTick(on: page, task: task)
        #expect(ink().isDone(task) && ink().strokes.last?.id == task.check)
        let day = TaskDay("2026-12-24")
        #expect(notebook.editSelection(on: page, made, edit: .due(day)) == .accepted(made))
        await notebook.flush()
        let held = try await onDisk(scratch, page)
        #expect(held.ink == ink() && held.ink.tasks == [PageTask(id: task, words: words.map(\.id.raw), due: day)] && held.ink.isDone(task))
        // Nothing changed is nothing written.
        #expect(notebook.editSelection(on: page, made, edit: .due(day)) == .accepted(made) && !notebook.isDirty)
        // Moved, all of it goes; some of it, that alone.
        let all = CanvasSelection.strokes(Set(ink().strokes.map(\.id))), move = PageSpaceTransform(CGAffineTransform(translationX: 0, y: 50))
        _ = notebook.editSelection(on: page, all, edit: .transform(move))
        #expect(Self.middle(ink().strokes.last!).y == Self.middle(Self.circle(task, in: ink())!).y && ink().tasks.count == 1)
        guard case .accepted(let bare) = notebook.editSelection(on: page, all, edit: .unmakeTask) else { Issue.record("it is refused"); return }
        #expect(bare.strokeIDs == picked.strokeIDs && ink().tasks.isEmpty && ink().strokes.count == 3)
        await notebook.flush()
        #expect(try await onDisk(scratch, page).ink == ink())
        for step in ["unmade", "moved", "dated", "ticked", "made"] { #expect(notebook.undo() == page, "\(step)") }
        #expect(ink().strokes == words)
        for _ in 0..<5 { _ = notebook.redo() }
        #expect(ink().tasks.isEmpty && notebook.undo() == page && ink().tasks.first?.due == day && ink().isDone(task))
        await notebook.flush()
        #expect(try await onDisk(scratch, page).ink == ink(), "strokes that came back are the ones that went")
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Colored, sent to the back or copied, every stroke of it is another and it is a task still, and what is selected after is what is there")
    func remade() async throws {
        let words = Self.line(3, at: 200, 300), (scratch, notebook, page) = try await notebook("tasks-remade", Ink(strokes: words + Self.line(2, at: 200, 500, from: 9_000)))
        func ink() -> Ink { notebook.state(of: page)!.content!.ink }
        guard case .accepted(var picked) = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        guard case .accepted(let ticked) = notebook.editSelection(on: page, picked, edit: .tick(true)) else { Issue.record("refused"); return }
        #expect(ticked.strokeIDs.count == 5)
        picked = ticked
        let red = RGBA8(red: 0xC4, green: 0x24, blue: 0x1D, alpha: 0xFF)
        for edit in [SelectionEdit.recolor(red), .bringToFront, .sendToBack, .duplicate(PageSpaceTransform(CGAffineTransform(translationX: 0, y: 30))), .tick(false), .tick(true)] {
            guard case .accepted(let next) = notebook.editSelection(on: page, picked, edit: edit) else { Issue.record("\(edit) is refused"); return }
            let there = Set(ink().strokes.map(\.id))
            #expect(next.strokeIDs.isSubset(of: there) && ink().tasks(among: next.strokeIDs).count == 1, "\(edit)")
            #expect(ink().tasks.allSatisfy { Self.circle($0.id, in: ink()) != nil } && ink() == ink().tasksSettled && ink() == ink().inOrder)
            picked = next
        }
        #expect(ink().tasks.count == 2 && Self.circle(ink().tasks(among: picked.strokeIDs).first!, in: ink())?.pen.color == red)
        // A word of it carried away is still of it, and typed or written over
        // it is a task or a row.
        let task = ink().tasks(among: picked.strokeIDs).first!, one = StrokeID(ink().tasks.first { $0.id == task }!.words[0])
        _ = notebook.editSelection(on: page, .strokes([one]), edit: .transform(PageSpaceTransform(CGAffineTransform(translationX: 100, y: 100))))
        #expect(ink().tasks.first { $0.id == task }?.words.count == 3)
        await notebook.flush()
        #expect(try await onDisk(scratch, page).ink == ink())
        withExtendedLifetime(scratch) {}
    }

    @Test("On a sticky note it goes with the note, folds up in it, is ticked there, and its words taken off the note are writing")
    func onANote() async throws {
        let note = Self.note(150, 250), words = Self.line(2, at: 220, 330), (scratch, notebook, page) = try await notebook("tasks-note", Ink(), [note])
        func content() -> PageContent { notebook.state(of: page)!.content! }
        let held = content().layers.first { $0.id == note.id }!
        notebook.inkChanged(on: page, Ink(strokes: words.map { $0.held(by: held)! }))
        guard case .accepted(let picked) = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        let task = try #require(content().ink.tasks.first?.id)
        #expect(Self.circle(task, in: content().ink)?.hold?.layer == note.id)
        let listed = ListedTask.all(in: content().ink, content().layers, on: page)
        _ = notebook.foldSticky(note.id, on: page, true)
        #expect(content().ink.isEmpty && content().ink.tasks(among: content().layers).map(\.id) == [task])
        let folded = ListedTask.all(in: content().ink, content().layers, on: page)
        #expect(folded.map(\.id) == listed.map(\.id) && abs(folded[0].top - listed[0].top) < 0.1)
        notebook.toggleTick(on: page, task: task)
        await notebook.flush()
        let read = try await onDisk(scratch, page)
        #expect(ListedTask.all(in: read.ink, read.layers, on: page).map(\.isDone) == [true])
        // The list by itself says the same.
        let store = NotebookStore.at(scratch.notebookURL), saved = try await store.space.listedTasks(of: notebook.notebookID)[page] ?? []
        #expect(saved.map(\.id) == folded.map(\.id) && saved.map(\.isDone) == [true] && abs(saved[0].top - folded[0].top) < 0.1)
        _ = notebook.foldSticky(note.id, on: page, false)
        #expect(content().ink.isDone(task) && content().ink.strokes.count == 4)
        // A copy of the note has a task of its own.
        guard case .accepted(let twin) = notebook.editSelection(on: page, .layer(note.id), edit: .duplicate(PageSpaceTransform(CGAffineTransform(translationX: 20, y: 200)))) else { Issue.record("refused"); return }
        #expect(content().ink.tasks.count == 2 && content().ink.tasks.allSatisfy { content().ink.isDone($0.id) } && twin.layerIDs.count == 1)
        // Off the note, all of it is a task still; some of it is not.
        _ = notebook.editSelection(on: page, .strokes(picked.strokeIDs.union([task.check])), edit: .transform(PageSpaceTransform(CGAffineTransform(translationX: 0, y: -200))))
        #expect(content().ink.strokes(of: task).count == 4 && content().ink.strokes(of: task).allSatisfy { $0.hold == nil })
        withExtendedLifetime(scratch) {}
    }

    @Test("Typed words are made a checklist, in whichever thing they are typed on, and a row of one is ticked there")
    func typed() async throws {
        func text(_ string: String, _ mode: TextMode = .free, _ kinds: [TextParagraph] = []) -> TextLayer {
            TextLayer(rect: PageRect(x: 100, y: 100, width: 300, height: 60), runs: [TextRun(string: string, style: .body)], alignment: .leading, mode: mode, paragraphs: kinds)
        }
        let list = try #require(text("milk\n\neggs", .free, [.title, .body, .body]).asChecklist)
        #expect(list.paragraphs == [.title, .body, .todo] && list.checklist.map(\.words) == ["eggs"] && list.asChecklist == nil)
        #expect(text("", .free).asChecklist == nil)
        let marked = try #require(text("# Shop\nmilk\n- **eggs**\n\n- [x] tea", .markdown).asChecklist)
        #expect(marked.string == "# Shop\n- [ ] milk\n- [ ] **eggs**\n\n- [x] tea" && marked.checklist.map(\.words) == ["milk", "eggs", "tea"])
        #expect(marked.checklist.map(\.isDone) == [false, false, true] && marked.checklist.map(\.paragraph) == [1, 2, 4])

        let box = Layer(id: LayerID(), transform: .identity, payload: .text(text("call the lab\nbook a room")))
        let sticky = Self.note(100, 400).with(StickyNote(width: 260, height: 60, color: StickyNote.colors[0], text: TextLayer(
            rect: StickyNote.column(on: 260), runs: [TextRun(string: "one\ntwo\nthree\nfour", style: .body)], alignment: .leading
        )))
        let (scratch, notebook, page) = try await notebook("tasks-typed", Ink(), [box, sticky])
        func layer(_ id: LayerID) -> Layer { notebook.state(of: page)!.content!.layers.first { $0.id == id }! }
        #expect(notebook.editSelection(on: page, .layer(box.id), edit: .makeTask(eachLine: false)) == .accepted(.layer(box.id)))
        #expect(layer(box.id).typedText?.checklist.map(\.words) == ["call the lab", "book a room"])
        guard case .refused = notebook.editSelection(on: page, .layer(box.id), edit: .makeTask(eachLine: false)) else { Issue.record("it is one already"); return }
        _ = notebook.editSelection(on: page, .layer(sticky.id), edit: .makeTask(eachLine: true))
        #expect(layer(sticky.id).sticky!.height > 60 && layer(sticky.id).typedText?.checklist.count == 4)
        notebook.toggleTick(on: page, layer: sticky.id, paragraph: 2)
        notebook.toggleTick(on: page, layer: box.id, paragraph: 0)
        #expect(ListedTask.all(in: Ink(), notebook.state(of: page)!.content!.layers, on: page).filter(\.isDone).map(\.words) == [
            .typed("call the lab", in: box.id, paragraph: 0), .typed("three", in: sticky.id, paragraph: 2),
        ])
        _ = notebook.undo()
        #expect(layer(box.id).typedText?.checklist.map(\.isDone) == [false, false])
        await notebook.flush()
        let store = NotebookStore.at(scratch.notebookURL)
        #expect(try await store.space.listedTasks(of: notebook.notebookID)[page] == ListedTask.all(in: Ink(), notebook.state(of: page)!.content!.layers, on: page))
        withExtendedLifetime(scratch) {}
    }

    @Test("What is folded up in a note is saved as it changes, with nothing else written since: a task ticked in it, a copy of it, and the note deleted")
    func foldedAndSaved() async throws {
        let note = Self.note(150, 250), words = Self.line(2, at: 220, 330), (scratch, notebook, page) = try await notebook("tasks-folded", Ink(), [note])
        func content() -> PageContent { notebook.state(of: page)!.content! }
        let held = content().layers[0]
        notebook.inkChanged(on: page, Ink(strokes: words.map { $0.held(by: held)! }))
        guard case .accepted = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        let task = try #require(content().ink.tasks.first?.id), store = NotebookStore.at(scratch.notebookURL)
        _ = notebook.foldSticky(note.id, on: page, true)
        await notebook.flush()
        func check(_ what: Comment, tasks: Int, done: Int) async throws {
            await notebook.flush()
            let read = try await onDisk(scratch, page), saved = try await store.space.listedTasks(of: notebook.notebookID)[page] ?? []
            #expect(read.layers == content().layers && read.ink == content().ink, what)
            #expect(saved == ListedTask.all(in: content().ink, content().layers, on: page) && saved.count == tasks && saved.count { $0.isDone } == done, what)
        }
        notebook.toggleTick(on: page, task: task)
        try await check("ticked", tasks: 1, done: 1)
        guard case .accepted = notebook.editSelection(on: page, .layer(note.id), edit: .duplicate(PageSpaceTransform(CGAffineTransform(translationX: 20, y: 200)))) else { Issue.record("refused"); return }
        try await check("copied", tasks: 2, done: 2)
        #expect(notebook.deleteLayer(note.id, on: page) == .accepted)
        try await check("deleted", tasks: 1, done: 1)
        _ = notebook.undo()
        try await check("and back", tasks: 2, done: 2)
        withExtendedLifetime(scratch) {}
    }

    @Test("In a table a task is in one cell: its circle is there with its words, goes where their column goes and with their row, and the list has it and a checklist typed in another")
    func inATable() async throws {
        let empty = TableTests.table(100, 300, rows: 3, columns: 3, width: 160, height: 60), last = try #require(empty.table).cell(2, 0)
        let list = TextLayer(rect: PageRect(x: 0, y: 0, width: 100, height: 20), runs: [TextRun(string: "eggs\nmilk", style: .body)], alignment: .leading, paragraphs: [.todo, .todo])
        let table = empty.with(try #require(empty.table?.holding(CellWords(list), in: last)))
        let (scratch, notebook, page) = try await notebook("tasks-table", Ink(), [table])
        func content() -> PageContent { notebook.state(of: page)!.content! }
        func places() throws -> TablePlaces { try #require(TablePlaces(content().layers[0])) }
        let cell = try places().table.cell(1, 1), corner = CGPoint.zero.applying(try places().toPage(1, 1))
        let paper = try #require(try places().paper(of: cell))
        let held = Self.line(1, at: corner.x + 60, corner.y + 40).compactMap { $0.held(by: paper) }
        #expect(held.count == 1)
        let beside = Self.line(1, at: corner.x + 60 - 160, corner.y + 40, from: 2_000), other = try #require(try places().paper(of: try places().table.cell(1, 0)))
        notebook.inkChanged(on: page, Ink(strokes: held + beside.compactMap { $0.held(by: other) }))
        // Both cells' lassoed: it is made of what is in the first's.
        guard case .accepted = notebook.editSelection(on: page, .strokes(Set(content().ink.strokes.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("no task"); return }
        let task = try #require(content().ink.tasks.first), circle = try #require(Self.circle(task.id, in: content().ink))
        #expect(task.words == held.map(\.id.raw) && circle.hold?.cell == cell && content().ink.strokes.first { $0.id == beside[0].id }?.task == nil)
        let gap = held[0].bounds.minX - Self.middle(circle).x
        #expect(notebook.editTable(table.id, on: page, .move(.column(cell.column), to: 2)) == .accepted)
        let moved = try #require(Self.circle(task.id, in: content().ink)), words = try #require(content().ink.strokes.first { $0.id == held[0].id })
        let went = words.bounds.minX - held[0].bounds.minX, between = words.bounds.minX - Self.middle(moved).x
        #expect(abs(went - 160) < 0.1 && abs(between - gap) < 0.1 && moved.task != nil)

        // Ticked from the list as the page has it, and what is typed too.
        let listed = ListedTask.all(in: content().ink, content().layers, on: page)
        #expect(listed.map(\.id) == [.written(task.id), .typed(table.id, cell: last, 0), .typed(table.id, cell: last, 1)])
        #expect(listed[2].region(in: content().ink, content().layers).map { $0.y > 420 && $0.y < 480 } == true)
        for row in listed { #expect(await notebook.tick(row.id, true, on: page)) }
        let ticked = ListedTask.all(in: content().ink, content().layers, on: page)
        #expect(ticked.count { $0.isDone } == 3)
        await notebook.flush()
        let store = NotebookStore.at(scratch.notebookURL), kept = try await store.space.listedTasks(of: notebook.notebookID)
        #expect(kept[page] == ticked)
        let read = try await onDisk(scratch, page)
        #expect(read.ink == content().ink && read.layers == content().layers)

        #expect(notebook.editTable(table.id, on: page, .delete(.row(cell.row))) == .accepted)
        #expect(content().ink.isEmpty)
        #expect( ListedTask.all(in: content().ink, content().layers, on: page).map(\.id) == Array(ticked.dropFirst().map(\.id)))
        await notebook.flush()
        let left = try await store.space.listedTasks(of: notebook.notebookID)
        #expect(left[page]?.count == 2)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Copies and files

    @Test("A page's copy, a page pasted elsewhere, a duplicated notebook and a file each have tasks of their own, and the clipboard brings them", arguments: [false, true])
    func copiedElsewhere(onNote: Bool) async throws {
        let words = Self.line(3, at: 220, 330), note = Self.note(150, 250), day = TaskDay("2026-12-24")
        let scratch = try Scratch("tasks-copies-\(onNote)"), library = Library(store: try LibraryStore(base: scratch.root))
        let item = try await library.store.createNotebook(named: "Notes", in: "")
        guard case .opened(let notebook) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        if onNote { try notebook.insertLayer(note, on: page) }
        let held = notebook.state(of: page)!.content!.layers.first
        notebook.inkChanged(on: page, Ink(strokes: held.map { note in words.map { $0.held(by: note)! } } ?? words))
        guard case .accepted(let picked) = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        _ = notebook.editSelection(on: page, picked, edit: .due(day))
        _ = notebook.editSelection(on: page, picked, edit: .tick(true))
        if onNote { _ = notebook.foldSticky(note.id, on: page, true) }
        let first = try #require(ListedTask.all(in: notebook.state(of: page)!.content!.ink, notebook.state(of: page)!.content!.layers, on: page).first)
        func check(_ found: [ListedTask], _ what: String) {
            #expect(found.count == 1 && found[0].isDone && found[0].due == day && found[0].id != first.id && abs(found[0].top - first.top) < 0.2, "\(what)")
        }
        let copy = try await notebook.duplicatePage(page)
        #expect(await notebook.close() == .clean)
        library.release(item.relativePath)
        let space = library.store.space, saved = try await space.listedTasks(of: notebook.notebookID)
        #expect(saved[page]?.map(\.id) == [first.id] && saved.count == 2)
        check(saved[copy] ?? [], "a page's copy")
        let twin = try await library.duplicateNotebook(at: item.relativePath)
        for found in try await space.listedTasks(of: twin.notebookID!).values { check(found, "a notebook's copy") }
        let data = try #require(try await SpudFile.data(of: notebook.notebookID, named: "Notes", from: space))
        let other = try Scratch("tasks-copies-there-\(onNote)"), there = Library(store: try LibraryStore(base: other.root))
        let opened = try #require(try await there.importSpud(data, named: "", in: "") { _, _ in })
        let files = try await there.store.space.listedTasks(of: opened.notebookID!)
        #expect(files.count == 2 && files.values.allSatisfy { $0.count == 1 && $0[0].isDone && $0[0].due == day })
        // In the trash they are nobody's to do.
        guard case .opened(let again) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        try again.movePageToTrash(copy)
        #expect(await again.close() == .clean)
        library.release(item.relativePath)
        #expect(try await Set(space.listedTasks(of: notebook.notebookID).keys) == [page])
        withExtendedLifetime((scratch, other)) {}
    }

    @Test("Copied and pasted in the editor, by strokes alone or with a picture beside them, it is a task there, and so is one saved as an element")
    func clipboard() async throws {
        let words = Self.line(3, at: 220, 330), box = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 100, y: 500, width: 200, height: 30), runs: [TextRun(string: "beside", style: .body)], alignment: .leading
        )))
        let (scratch, notebook, page) = try await notebook("tasks-clipboard", Ink(strokes: words), [box])
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pasteboard: board)
        func ink() -> Ink { notebook.state(of: page)!.content!.ink }
        guard case .accepted(let picked) = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        _ = notebook.editSelection(on: page, picked, edit: .due(TaskDay("2026-12-24")))
        editor.copy(picked, on: page)
        editor.paste(on: page, at: PagePoint(x: 300, y: 600))
        #expect(ink().tasks.count == 2 && ink().tasks.allSatisfy { $0.due == TaskDay("2026-12-24") && Self.circle($0.id, in: ink()) != nil })
        editor.copy(.region(picked.strokeIDs, [box.id]), on: page)
        editor.paste(on: page, at: PagePoint(x: 300, y: 650))
        try await waitUntil { ink().tasks.count == 3 }
        // The words alone are writing.
        editor.copy(.strokes(Set(words.map(\.id))), on: page)
        editor.paste(on: page, at: PagePoint(x: 300, y: 100))
        #expect(ink().tasks.count == 3 && ink().strokes.count == 15 && ink() == ink().tasksSettled)
        let drawing = try #require(ElementDrawing(ink().taken(by: picked), [], from: notebook.notebookID, scale: 0.5))
        #expect(drawing.ink.tasks.count == 1)
        let elements = try Scratch("tasks-element"), library = try LibraryStore(base: elements.root)
        try await library.saveElement(drawing, named: "", assets: [:])
        let read = try #require(try await library.elements().first).drawing.ink
        #expect(read.tasks.count == 1 && read.tasks[0].due == TaskDay("2026-12-24") && read == drawing.ink)
        withExtendedLifetime((scratch, elements)) {}
    }

    // MARK: Two iPads

    @Test("One made of the same words on two iPads is one; one's day, the other's tick and a third's move all stay; and one taken off is off though it was ticked elsewhere")
    func merged() async throws {
        let here = try Scratch("tasks-here"), there = try Scratch("tasks-there")
        let a = try SpaceStore(base: here.root), b = try SpaceStore(base: there.root), root = await a.root
        try await b.join(root)
        let index = Fixture.index(pages: 1), page = index.pageIDs[0], id = index.notebookID
        func trade() async throws {
            for (from, to) in [(a, b), (b, a)] {
                for scope in [root, id.raw] {
                    var packs: [Data] = []
                    try await from.seal(scope, limit: 1 << 20, repackAt: .max)
                    for pack in try await from.packs(of: scope) { packs.append(try await from.pack(pack, of: scope)) }
                    _ = try await to.ingest(packs)
                }
            }
        }
        /// One edit of the page in a notebook opened for it and closed.
        func edit(_ space: SpaceStore, _ work: (Notebook) -> Void) async throws {
            let notebook = try await Notebook.open(store: NotebookStore(space: space, notebookID: id), schedule: fast)
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            work(notebook)
            #expect(await notebook.close() == .clean)
        }
        func ink(_ space: SpaceStore) async throws -> Ink {
            guard case .ready(let content) = await Notebook.decode(try await NotebookStore(space: space, notebookID: id).loadPage(page)) else { throw CancellationError() }
            return content.ink
        }
        let words = Self.line(3, at: 200, 300), other = Self.line(2, at: 200, 400, from: 5_000), task = TaskID(of: words.map(\.id)), second = TaskID(of: other.map(\.id))
        try await a.createNotebook(index)
        try await edit(a) { $0.inkChanged(on: page, Ink(strokes: words + other)) }
        try await trade()
        let picked = CanvasSelection.strokes(Set(words.map(\.id)))
        for space in [a, b] { try await edit(space) { _ = $0.editSelection(on: page, picked, edit: .makeTask(eachLine: false)) } }
        try await edit(b) { _ = $0.editSelection(on: page, .strokes(Set(other.map(\.id))), edit: .makeTask(eachLine: false)) }
        try await trade()
        for space in [a, b] {
            let ink = try await ink(space)
            #expect(Set(ink.tasks.map(\.id)) == [task, second] && ink.strokes.count == 7)
        }
        let day = TaskDay("2026-12-24")
        try await edit(a) { _ = $0.editSelection(on: page, .strokes([words[0].id]), edit: .due(day)); $0.toggleTick(on: page, task: second) }
        try await edit(b) { $0.toggleTick(on: page, task: task); _ = $0.editSelection(on: page, .strokes([other[0].id, second.circle]), edit: .unmakeTask) }
        try await trade()
        for space in [a, b] {
            let ink = try await ink(space), listed = try await space.listedTasks(of: id)[page]
            #expect(ink.tasks.map(\.id) == [task] && ink.tasks[0].due == day && ink.isDone(task))
            #expect(ink.strokes.count == 7 && !ink.strokes.contains { $0.id == second.check }, "a check with no task under it")
            #expect(listed?.map(\.id) == [.written(task)] && listed?[0].isDone == true && listed?[0].due == day)
        }
        let (one, two) = (try await ink(a), try await ink(b))
        #expect(one == two)
        withExtendedLifetime((here, there)) {}
    }

    @Test("What a build can't read of a task is passed over and left as it is held, and a task whose words are gone is none")
    func unreadable() async throws {
        let words = Self.line(2, at: 200, 300), (scratch, notebook, page) = try await notebook("tasks-odd", Ink(strokes: words)), id = notebook.notebookID
        _ = notebook.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false))
        let task = try #require(notebook.state(of: page)?.content?.ink.tasks.first?.id)
        #expect(await notebook.close() == .clean)
        let store = NotebookStore.at(scratch.notebookURL), odd = UUID().uuidString.lowercased()
        let raw = try Space(at: scratch.notebookURL.appendingPathComponent("Library.tnspace"))
        try raw.commit(scope: id.raw) { sets throws(SpaceFault) in
            sets.set(page.raw, "task/\(odd)", Data([1, 2, 3]))
            sets.set(page.raw, "due/\(task.raw.uuidString.lowercased())", Data("someday".utf8))
        }
        let content = try await onDisk(scratch, page)
        #expect(content.ink.tasks == [PageTask(id: task, words: words.map(\.id.raw))])
        #expect(try await store.space.listedTasks(of: id)[page]?.count == 1)
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        again.inkChanged(on: page, Ink())
        #expect(await again.close() == .clean)
        let node = try #require(try raw.tree(id.raw, includingDead: true).first { $0.id == page.raw })
        #expect(node.fields["task/\(odd)"] == Data([1, 2, 3]) && node.fields.keys.filter { $0.hasPrefix("task/") }.count == 1)
        let left = try await store.space.listedTasks(of: id)
        #expect(left.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    // MARK: From the list of them all

    @Test("Ticked from off the page it is ticked on it, loaded or not, once, in the history, and not where it isn't")
    func fromOffThePage() async throws {
        let words = Self.line(3, at: 200, 300), (scratch, first, page) = try await notebook("tasks-off", pages: 3, Ink(strokes: words))
        _ = first.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false))
        let task = try #require(first.state(of: page)?.content?.ink.tasks.first?.id)
        #expect(await first.close() == .clean)
        let notebook = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        #expect(notebook.state(of: page)?.content == nil)
        #expect(await notebook.tick(.written(task), true, on: page))
        #expect(notebook.state(of: page)?.content?.ink.isDone(task) == true && notebook.canUndo && notebook.heldTasks[page]?.first?.isDone == true)
        #expect(await notebook.tick(.written(task), true, on: page), "it is so already")
        #expect(await notebook.tick(.written(TaskID()), true, on: page) == false)
        #expect(await notebook.tick(.typed(LayerID(), 0), true, on: page) == false)
        #expect(await notebook.tick(.written(task), true, on: PageID()) == false)
        await notebook.flush()
        #expect(try await onDisk(scratch, page).ink.isDone(task))
        _ = notebook.undo()
        #expect(notebook.heldTasks[page]?.first?.isDone == false)
        notebook.setReading(true)
        #expect(await notebook.tick(.written(task), true, on: page) == false)
        notebook.setReading(false)
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("On a board one is made as large as its writing and lies over two tiles, is copied, listed and goes in a file")
    func boards() async throws {
        let scratch = try Scratch("tasks-board"), library = Library(store: try LibraryStore(base: scratch.root))
        let item = try await library.store.createWhiteboard(named: "Map", in: "")
        guard case .opened(let board) = await library.checkout(item.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        let page = board.pageIDs[0], edge = BoardGrid.tileEdge
        board.windowChanged(to: [page])
        try await waitUntil { board.state(of: page)?.content != nil }
        let words = Self.line(6, at: edge - 700, 300, letter: 40)
        board.inkChanged(on: page, Ink(strokes: words))
        guard case .accepted = board.editSelection(on: page, .strokes(Set(words.map(\.id))), edit: .makeTask(eachLine: false)) else { Issue.record("refused"); return }
        let task = try #require(board.state(of: page)?.content?.ink.tasks.first?.id)
        #expect(Self.circle(task, in: board.state(of: page)!.content!.ink)!.bounds.height > 60)
        #expect(Set(words.map { BoardGrid.home(of: $0) }).count > 1, "it lies over two tiles")
        #expect(await board.close() == .clean)
        library.release(item.relativePath)
        let space = library.store.space
        #expect(try await space.listedTasks(of: item.notebookID!)[page]?.map(\.id) == [.written(task)])
        let copy = try await library.duplicateNotebook(at: item.relativePath), listed = try await space.listedTasks(of: copy.notebookID!)
        #expect(listed.count == 1 && listed.values.first?.count == 1 && listed.values.first?[0].id != .written(task))
        guard case .opened(let twin) = await library.checkout(copy.relativePath, schedule: fast) else { Issue.record("it does not open"); return }
        twin.windowChanged(to: twin.pageIDs)
        try await waitUntil { twin.state(of: twin.pageIDs[0])?.content != nil }
        #expect(twin.state(of: twin.pageIDs[0])?.content?.ink.tasks.first?.words.count == 6 && twin.state(of: twin.pageIDs[0])?.content?.ink.strokes.count == 7)
        #expect(await twin.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Abuse

    @Test("Whatever is done to a page with tasks, every one is whole, what is selected is there, and what is saved is what is held", arguments: 1...4 as ClosedRange<UInt64>)
    func abuse(_ seed: UInt64) async throws {
        let note = Self.note(320, 420), lines = (0..<6).flatMap { Self.line(3, at: 120, 120 + Double($0) * 50, from: 1_000 + Int64($0) * 100) }
        let box = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 80, y: 620, width: 220, height: 60), runs: [TextRun(string: "one\ntwo", style: .body)], alignment: .leading
        )))
        let (scratch, notebook, page) = try await notebook("tasks-abuse-\(seed)", Ink(strokes: lines), [note, box])
        var random = SeededRandom(seed: seed)
        for step in 0..<90 {
            let content = notebook.state(of: page)!.content!, ink = content.ink
            var picked = Set(ink.strokes.filter { _ in Int.random(in: 0..<4, using: &random) == 0 }.map(\.id))
            if let task = ink.tasks.randomElement(using: &random), Bool.random(using: &random) { picked = Set(ink.strokes(of: task.id).map(\.id)) }
            if Bool.random(using: &random) { picked = ink.takingTasksWhole(picked) }
            let layers = content.layers.filter { _ in Int.random(in: 0..<5, using: &random) == 0 }.map(\.id)
            let selection = CanvasSelection.region(picked, layers), move = CGAffineTransform(translationX: .random(in: -60...60, using: &random), y: .random(in: -60...60, using: &random))
            let edit: SelectionEdit
            switch Int.random(in: 0..<18, using: &random) {
            case 0, 1: edit = .makeTask(eachLine: false)
            case 2: edit = .makeTask(eachLine: true)
            case 3, 4: edit = .tick(Bool.random(using: &random))
            case 5: edit = .due([nil, TaskDay("2026-12-24"), TaskDay("2027-01-02")].randomElement(using: &random)!)
            case 6: edit = .unmakeTask
            case 7: edit = .transform(PageSpaceTransform(move))
            case 8: edit = .recolor([RGBA8.black, RGBA8(red: 200, green: 30, blue: 30, alpha: 255)].randomElement(using: &random)!)
            case 9: edit = ink.strokes.count < 90 ? .duplicate(PageSpaceTransform(move)) : .delete
            case 10: edit = Int.random(in: 0..<3, using: &random) == 0 && ink.strokes.count > 12 ? .delete : .bringToFront
            case 11: edit = .sendToBack
            case 12:
                _ = notebook.foldSticky(note.id, on: page, Bool.random(using: &random))
                continue
            case 13:
                if let task = ink.tasks(among: content.layers).randomElement(using: &random) { notebook.toggleTick(on: page, task: task.id) }
                continue
            case 14, 15:
                _ = Bool.random(using: &random) ? notebook.undo() : notebook.redo()
                continue
            case 16:
                // An eraser, over whatever it meets.
                let x = Double.random(in: 80...400, using: &random), y = Double.random(in: 80...500, using: &random)
                notebook.inkChanged(on: page, Ink(strokes: ink.strokes.compactMap { stroke in
                    guard stroke.bounds.insetBy(dx: -6, dy: -6).contains(CGPoint(x: x, y: y)) else { return stroke }
                    return Bool.random(using: &random) ? nil : TestInk.erased(stroke, along: [CGPoint(x: x - 20, y: y), CGPoint(x: x + 20, y: y)], radius: 4)
                }))
                continue
            default:
                await notebook.flush()
                continue
            }
            if case .accepted(let next) = notebook.editSelection(on: page, selection, edit: edit) {
                let after = notebook.state(of: page)!.content!
                let there = Set(after.ink.strokes.map(\.id)).union(after.layers.flatMap { $0.sticky?.tucked.strokes.map(\.id) ?? [] })
                if case .delete = edit {} else {
                    #expect(next.strokeIDs.isSubset(of: there), "step \(step): \(edit)")
                    #expect(Set(next.layerIDs).isSubset(of: after.layers.map(\.id)))
                }
            }
            let after = notebook.state(of: page)!.content!
            for ink in [after.ink] + after.layers.compactMap({ $0.sticky?.tucked }) {
                #expect(ink == ink.tasksSettled && ink == ink.inOrder && Set(ink.strokes.map(\.id)).count == ink.strokes.count, "step \(step): \(edit)")
                let tasks = Set(ink.tasks.map(\.id))
                #expect(ink.strokes.allSatisfy { $0.task.map { tasks.contains($0.id) } ?? !TaskLook.isMark($0) }, "step \(step): \(edit)")
            }
        }
        await notebook.flush()
        #expect(!notebook.isDirty)
        let held = notebook.state(of: page)!.content!, read = try await onDisk(scratch, page)
        #expect(held.ink == read.ink, "seed \(seed)")
        #expect(held.layers == read.layers, "seed \(seed)")
        let listed = try await NotebookStore.at(scratch.notebookURL).space.listedTasks(of: notebook.notebookID)[page] ?? []
        let shown = ListedTask.all(in: held.ink, held.layers, on: page)
        #expect(Set(listed.map(\.id)) == Set(shown.map(\.id)) && Dictionary(uniqueKeysWithValues: listed.map { ($0.id, $0.isDone) }) == Dictionary(uniqueKeysWithValues: shown.map { ($0.id, $0.isDone) }), "seed \(seed)")
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }
}
