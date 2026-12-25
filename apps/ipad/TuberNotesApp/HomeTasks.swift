import CoreGraphics
import Foundation
import Observation
import TNLibrary
import TNModel
import TNRender

/// A task on a page of the library, as Home lists it.
struct HomeTask: Identifiable, Equatable, Sendable {
    let place: LibraryReader.Place
    let task: ListedTask
    /// Its page's number, from 1.
    let number: Int
    /// What that part of the notebook is called: the page's bookmark, the side
    /// tab it is under, or the board.
    let part: String?

    struct ID: Hashable, Sendable { let page: PageID, task: ListedTask.ID }
    var id: ID { ID(page: task.page, task: task.id) }

    var whereItIs: String {
        let page = "\(place.isBoard ? "board" : "page") \(number.formatted())"
        return part.map { "\($0), \(page)" } ?? page.prefix(1).uppercased() + page.dropFirst()
    }
}

/// A task's handwriting, drawn, and how large it is in points.
struct TaskWriting: Sendable {
    let image: CGImage
    let size: CGSize
}

/// What came of a tick on its way to a page.
enum TickOutcome {
    case made
    /// It can't be made, and the person was told why.
    case refused
    /// It could not be made just now.
    case notNow
}

/// The library's tasks, for Home (`Docs/Contract.md`, *Tasks are on Home once
/// there is one*). They are read off the pages and nothing is kept of them
/// here: a tick is made on the page, and shown before it has been.
@MainActor @Observable
final class HomeTasks {
    /// A notebook's or a board's.
    struct Group: Identifiable, Equatable, Sendable {
        let place: LibraryReader.Place
        let tasks: [HomeTask]
        var id: NotebookID { place.id }
    }

    enum Filter: CaseIterable {
        case toDo, due, done

        var title: String {
            switch self {
            case .toDo: "To do"
            case .due: "Due"
            case .done: "Done"
            }
        }
    }

    /// Rows under one heading: a notebook's, or, of the tasks that are due,
    /// those that are about as near.
    struct Section: Identifiable, Equatable {
        let title: String
        let tasks: [HomeTask]
        /// The rows say which notebook they are of.
        let isByDay: Bool
        let id: String
    }

    /// Every one there is, done or not.
    private(set) var groups: [Group] = []
    private(set) var isRead = false
    /// Whether there is a task in the library: what was found last time, until
    /// they have been read.
    private(set) var hasAny = false

    var filter = Filter.toDo { didSet { if filter != oldValue { leaveTicked() } } }
    /// The one notebook they are of, or nil for all of them.
    var notebook: NotebookID?

    /// What was ticked here and how, which is how it is drawn until the page
    /// it is on has been read again.
    private var ticks: [HomeTask.ID: Bool] = [:]
    /// What was ticked since the list was put together, or taken back. It
    /// stays where it is, so a slip can be put right and no row moves from
    /// under a finger.
    private var kept: Set<HomeTask.ID> = []

    @ObservationIgnored private let reader: LibraryReader
    @ObservationIgnored private let hadAny: @MainActor () async -> Bool
    @ObservationIgnored private let remember: @MainActor (Bool) async -> Void
    /// Makes the tick on the page.
    @ObservationIgnored private let perform: @MainActor (HomeTask, Bool) async -> TickOutcome
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readsAgain = false
    /// The ticks on their way to the pages, one after another.
    @ObservationIgnored private var ticking: Task<Void, Never>?

    /// Cache: the rows' handwriting, drawn. Owner: this object. Bound:
    /// `writingBound` bytes. Evictor: `BoundedCache.insert`, on insert, and
    /// `purge()` on memory pressure from the app.
    @ObservationIgnored private var written = BoundedCache<WritingKey, TaskWriting>(bound: 24 * 1024 * 1024, cost: { $0.image.bytesPerRow * $0.image.height })
    @ObservationIgnored private var drawing: [DrawingKey: Task<[HomeTask.ID: TaskWriting], Never>] = [:]
    private struct WritingKey: Hashable { let task: HomeTask.ID, words: ListedTask.Words, mark: UInt64, isDark: Bool, density: CGFloat }
    private struct DrawingKey: Hashable { let page: PageID, mark: UInt64, isDark: Bool, density: CGFloat }

    init(
        reader: LibraryReader, hadAny: @escaping @MainActor () async -> Bool, remember: @escaping @MainActor (Bool) async -> Void,
        perform: @escaping @MainActor (HomeTask, Bool) async -> TickOutcome
    ) {
        self.reader = reader
        self.hadAny = hadAny
        self.remember = remember
        self.perform = perform
    }

    // MARK: Reading them

    /// Reads them again: at launch, as the library comes back on screen, and
    /// after anything that may have changed one. A second ask while they are
    /// being read has them read once more.
    func reload() {
        readsAgain = true
        guard reading == nil else { return }
        reading = Task { [weak self] in
            while let self, readsAgain {
                readsAgain = false
                await read()
            }
            self?.reading = nil
        }
    }

    /// Locks came or went. Read again if they have been read at all.
    func locksChanged() { if isRead || reading != nil { reload() } }

    /// `notebooks` are locked: their tasks go at once, before they are read
    /// again, and the drawings of their handwriting with them.
    func putAway(_ notebooks: Set<NotebookID>) {
        guard groups.contains(where: { notebooks.contains($0.id) }) else { return }
        groups.removeAll { notebooks.contains($0.id) }
        if let notebook, notebooks.contains(notebook) { self.notebook = nil }
        purge()
    }

    /// Waits for every tick to be on its page, for a notebook that is to be
    /// opened or closed.
    func settleTicks() async { await ticking?.value }

    /// Waits for the list to be as the pages are.
    func settle() async {
        while ticking != nil || reading != nil {
            await ticking?.value
            await reading?.value
            await Task.yield()
        }
    }

    private func read() async {
        if !isRead, !hasAny, await hadAny(), !isRead { hasAny = true }
        await ticking?.value
        let found = await reader.tasks()
        // One ticked meanwhile is read once more, after it is on its page.
        guard ticking == nil else {
            readsAgain = true
            return
        }
        ticks = [:]
        if found != groups { groups = found }
        isRead = true
        let any = !found.isEmpty
        if hasAny != any { hasAny = any }
        if let notebook, !found.contains(where: { $0.id == notebook }) { self.notebook = nil }
        await remember(any)
    }

    // MARK: What is listed

    func isDone(_ task: HomeTask) -> Bool { ticks[task.id] ?? task.task.isDone }

    /// How many there are to do.
    var toDoCount: Int { groups.reduce(0) { $0 + $1.tasks.count { !isDone($0) } } }

    private func isListed(_ task: HomeTask) -> Bool {
        if kept.contains(task.id) { return filter != .due || task.task.due != nil }
        return switch filter {
        case .toDo: !isDone(task)
        case .due: !isDone(task) && task.task.due != nil
        case .done: isDone(task)
        }
    }

    /// What the list shows, on `today`.
    func sections(on today: TaskDay) -> [Section] {
        let shown = groups.filter { notebook == nil || $0.id == notebook }.map { ($0.place, $0.tasks.filter(isListed)) }
        guard filter == .due else {
            return shown.compactMap { place, tasks in
                tasks.isEmpty ? nil : Section(title: place.name, tasks: tasks, isByDay: false, id: place.id.raw.uuidString)
            }
        }
        // The nearest first, and of one day as they are in the library.
        let due = shown.flatMap(\.1).enumerated().sorted { ($0.element.task.due!, $0.offset) < ($1.element.task.due!, $1.offset) }.map(\.element)
        let near = [("Overdue", Int.min...(-1)), ("Today", 0...0), ("Tomorrow", 1...1), ("In the next week", 2...7), ("Later", 8...Int.max)]
        return near.compactMap { title, days in
            let tasks = due.filter { days.contains($0.task.due!.days(since: today)) }
            return tasks.isEmpty ? nil : Section(title: title, tasks: tasks, isByDay: true, id: title)
        }
    }

    /// What it says with nothing in it.
    var emptyWords: String {
        if groups.isEmpty { return "No tasks" }
        return switch filter {
        case .toDo: "Nothing to do"
        case .due: "Nothing is due"
        case .done: "Nothing done yet"
        }
    }

    // MARK: Ticking

    /// Ticked, or taken back: at once here, and on its page as soon as that
    /// can be. One that can't be made is shown as it was.
    func tick(_ task: HomeTask) {
        guard !task.task.isLocked else { return }
        let isDone = !isDone(task), id = task.id
        ticks[id] = isDone
        kept.insert(id)
        queue { [weak self] in
            // Tapped again since: the last tap is the one that counts.
            if let self, ticks[id] == isDone, await perform(task, isDone) != .made {
                ticks[id] = nil
                kept.remove(id)
            }
        }
    }

    /// One ticked on a widget, made on its page after those ticked here. The
    /// list has nothing to keep of it, since no finger is on its row, and
    /// whoever asks reads it again if it is on the screen.
    func make(_ task: HomeTask, _ isDone: Bool) async -> TickOutcome {
        var outcome = TickOutcome.notNow
        await queue(thenReads: false) { [weak self] in
            if let self { outcome = await perform(task, isDone) }
        }.value
        return outcome
    }

    /// Has `work` done after all that is on its way, and the list read again
    /// once there is no more.
    @discardableResult
    private func queue(thenReads: Bool = true, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let last = ticking
        let mine = Task {
            await last?.value
            await work()
        }
        ticking = mine
        Task { [weak self] in
            await mine.value
            guard let self, ticking == mine else { return }
            ticking = nil
            // One ticked here before it did not have the last word.
            if thenReads || !ticks.isEmpty { reload() }
        }
        return mine
    }

    /// The list is put together anew: what was ticked in it leaves it.
    func leaveTicked() { kept = [] }

    // MARK: Their handwriting

    static let letter: CGFloat = 10
    static let tallest: CGFloat = 40
    private static let widest: CGFloat = 900

    /// The words of a task as they were written. Those of one page are drawn
    /// at once, since the page is read for the first of them.
    func writing(of task: HomeTask, isDark: Bool, density: CGFloat) async -> TaskWriting? {
        let key = WritingKey(task: task.id, words: task.task.words, mark: task.place.mark, isDark: isDark, density: density)
        if let drawn = written[key] { return drawn }
        let page = DrawingKey(page: task.task.page, mark: task.place.mark, isDark: isDark, density: density)
        let tasks = groups.first { $0.id == task.place.id }?.tasks.filter { $0.task.page == task.task.page } ?? [task]
        let work = drawing[page] ?? Task { [reader] in
            await reader.writing(of: tasks, letter: Self.letter, tallest: Self.tallest, widest: Self.widest, density: density, appearance: isDark ? .dark : .light)
        }
        drawing[page] = work
        let drawn = await work.value
        if drawing.removeValue(forKey: page) != nil {
            for one in tasks {
                guard let writing = drawn[one.id] else { continue }
                written.insert(writing, for: WritingKey(task: one.id, words: one.task.words, mark: one.place.mark, isDark: isDark, density: density))
            }
        }
        return drawn[task.id]
    }

    func purge() { written.removeAll() }
}
