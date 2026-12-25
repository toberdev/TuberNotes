/// What a `-TNOrganize` shot opens, and on which page, from 1.
struct OrganizeShot: Equatable {
    enum Shown: String {
        /// The page with its side tabs, the card off the one it is in, the
        /// document menu's list of them, and a new one being made there.
        case tabs, tabCard, tabList, newTab
        /// The page with its tags and no side tabs, the card off its first
        /// tag, the document menu's Tags, and the library's search for one.
        case tags, tagCard, tagMenu, tagSearch
        /// A page of tasks; the first of them lassoed; the calendar up for it;
        /// and Home's list of them all, to do and due.
        case tasks, taskLasso, taskDay, homeTasks, homeTasksDue

        var hasTasks: Bool { [.tasks, .taskLasso, .taskDay, .homeTasks, .homeTasksDue].contains(self) }
    }

    let shown: Shown
    let page: Int?

    /// Home's list and its search are of the library.
    var opensEditor: Bool { ![.homeTasks, .homeTasksDue, .tagSearch].contains(shown) }

    init?(_ words: String) {
        let parts = words.split(separator: ",").map(String.init)
        guard let first = parts.first, let shown = Shown(rawValue: first) else { return nil }
        self.shown = shown
        page = parts.count > 1 ? Int(parts[1]) : nil
    }

    /// The page of the document menu it is of.
    var menu: DocumentMenu.Start? {
        switch shown {
        case .tabList, .newTab: .sideTabs
        case .tagMenu: .tags
        case .tabs, .tabCard, .tags, .tagCard, .tagSearch, .tasks, .taskLasso, .taskDay, .homeTasks, .homeTasksDue: nil
        }
    }
}

#if DEBUG
import CoreGraphics
import Foundation
import TNEditor
import TNLibrary
import TNModel
import TNNotebook

/// The notebook the pictures of side tabs, tags and tasks are taken of: made-up
/// lectures, in made-up handwriting.
@MainActor
enum OrganizeShots {
    static let name = "Calculus II"

    /// Each section, and the first line of each of its pages.
    private static let sections: [(tab: String, color: LabelColor, pages: [String])] = [
        ("Lectures", .blue, ["Lecture 7: partial fractions", "Lecture 8: improper integrals", "Lecture 9: convergence tests"]),
        ("Homework", .yellow, ["Homework 3", "Homework 4, problem 3"]),
        ("Labs", .green, ["Lab 2: Simpson's rule"]),
        ("Exam prep", .red, ["What the exam covers", "Old exam, question 5"]),
    ]
    /// The tags of the pages that have some, by their first lines.
    private static let tagged = [
        "Lecture 9: convergence tests": ["exam 2", "ask in office hours"], "Homework 4, problem 3": ["exam 2", "ask in office hours"],
        "What the exam covers": ["exam 2"], "Lab 2: Simpson's rule": ["redo"],
    ]
    /// The page of tasks, each with how many days from today it is due and
    /// whether it is done.
    private static let toDo: [(line: String, due: Int?, isDone: Bool)] = [
        ("redo problem 3", 0, false), ("ask about the ratio test", 1, false), ("read section 11.2", nil, true), ("print the formula sheet", nil, false),
    ]
    private static let notes = ["bounded and increasing", "so it converges", "", "compare it with 1 over x"]

    static func seed(into library: Library, page: @MainActor (_ path: String, _ work: WritingShots.Work) async throws -> Void) async throws {
        let store = library.store
        guard try await !store.list(folder: "").contains(where: { $0.name == name }) else { return }
        let made = try await store.createNotebook(named: name, in: "")
        // `newTab` is the first one's: a notebook with none. `tags` is one
        // with tags alone.
        let shown = LaunchScene.current.organize?.shown
        let hasTabs = shown != .newTab && shown != .tags
        let shelf = TagShelf(store: store)
        var tags: [String: NoteTag] = [:]
        for (_, words) in tagged { for word in words where tags[word] == nil { tags[word] = await shelf.tag(named: word) } }
        try await page(made.relativePath) { notebook, first in
            var last = first, seed: UInt64 = 3
            for section in sections {
                for (offset, title) in section.pages.enumerated() {
                    last = try await notebook.addPage(at: .after(last), geometry: .letter, paper: .drawn(PageTemplate(.lined)))
                    notebook.windowChanged(to: [last])
                    while notebook.state(of: last)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
                    let words = HandwrittenSamples.messy([title, ""] + notes, by: .everyday, mess: .usual, seed: seed, at: CGPoint(x: 80, y: 120), gap: 24 / 9)
                    notebook.inkChanged(on: last, Ink(strokes: words.map(\.stroke)))
                    if offset == 0, hasTabs { notebook.addSideTab(named: section.tab, color: section.color, at: last) }
                    for word in tagged[title] ?? [] { if let tag = tags[word] { notebook.put(tag, on: last) } }
                    seed += 1
                }
            }
            notebook.deletePage(first)
            guard shown?.hasTasks == true else { return }
            last = try await notebook.addPage(at: .after(last), geometry: .letter, paper: .drawn(PageTemplate(.lined)))
            try await write(toDo, on: last, of: notebook, at: CGPoint(x: 110, y: 130), seed: seed)
            let words = ["bring a calculator", "sharpen two pencils", "find the room"]
            try notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
                rect: PageRect(x: 110, y: 420, width: 320, height: 90), runs: [TextRun(string: words.joined(separator: "\n"), style: .body)], alignment: .leading,
                paragraphs: [.todo, .done, .todo]
            ))), on: last)
        }
        let lab = try await store.createNotebook(named: "Physics lab", in: "")
        try await page(lab.relativePath) { notebook, first in
            notebook.inkChanged(on: first, Ink(strokes: HandwrittenSamples.messy(["Pendulum"], by: .everyday, mess: .usual, seed: 40, at: CGPoint(x: 80, y: 120), gap: 24 / 9).map(\.stroke)))
            if let tag = tags["exam 2"] { notebook.put(tag, on: first) }
            if shown?.hasTasks == true { try await write([("write up the pendulum lab", -1, false), ("return the stopwatch", 6, false)], on: first, of: notebook, at: CGPoint(x: 110, y: 260), seed: 41) }
        }
    }

    /// `lines` in handwriting on a page, each a task.
    private static func write(_ lines: [(line: String, due: Int?, isDone: Bool)], on page: PageID, of notebook: Notebook, at origin: CGPoint, seed: UInt64) async throws {
        notebook.windowChanged(to: [page])
        while notebook.state(of: page)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
        let words = HandwrittenSamples.messy(lines.map(\.line), by: .everyday, mess: .usual, seed: seed, at: origin, gap: 36 / 9)
        notebook.inkChanged(on: page, Ink(strokes: (notebook.state(of: page)?.content?.ink.strokes ?? []) + words.map(\.stroke)))
        for (n, line) in lines.enumerated() {
            let strokes = Set(words.filter { $0.line == n }.map(\.stroke.id))
            guard case .accepted(let made) = notebook.editSelection(on: page, .strokes(strokes), edit: .makeTask(eachLine: false)) else { continue }
            if let due = line.due { _ = notebook.editSelection(on: page, made, edit: .due(TaskDay(Date()).adding(days: due))) }
            if line.isDone { _ = notebook.editSelection(on: page, made, edit: .tick(true)) }
        }
    }

    static func stage(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.organize,
              let made = try? await workspace.library.store.list(folder: "").first(where: { $0.name == name }) else { return }
        await workspace.tags.reload()
        guard shot.shown != .tagSearch else {
            workspace.browser.searchText = "exam"
            return
        }
        guard shot.shown != .homeTasks, shot.shown != .homeTasksDue else {
            workspace.tasks.filter = shot.shown == .homeTasksDue ? .due : .toDo
            workspace.browser.section = .tasks
            return workspace.tasks.reload()
        }
        await workspace.open(path: made.relativePath, name: made.name)
        guard let editor = workspace.activeTab?.editor else { return }
        try? await Task.sleep(for: .seconds(1))
        let page = (shot.page ?? (shot.shown.hasTasks ? editor.navigatorPages.count : 3)) - 1
        if editor.navigatorPages.indices.contains(page) { _ = editor.scroll(to: editor.navigatorPages[page].id) }
        if shot.shown == .tagCard {
            try? await Task.sleep(for: .seconds(1.5))
            editor.poseTag()
        }
        if shot.shown == .taskLasso || shot.shown == .taskDay {
            try? await Task.sleep(for: .seconds(1.5))
            editor.selectLasso()
            editor.poseTask(datesIt: shot.shown == .taskDay)
        }
        guard shot.shown == .tabCard, let section = editor.sections.section(at: page) else { return }
        try? await Task.sleep(for: .seconds(1.5))
        editor.poseSideTab(section.id)
    }
}
#endif
