import Foundation
import TNModel

/// What the widgets show, as the app last left it for them (`Docs/Contract.md`,
/// *Outside the app*). It is what is on them and no more: a widget opens
/// neither the library nor a page.
struct Glance: Codable, Equatable, Sendable {
    /// The shape of it. One of another shape is as good as none, and the app
    /// writes its own once it is next left.
    static let edition = 1
    /// The most of each a widget has room for, on the largest of them.
    static let mostNotebooks = 8
    static let mostTasks = 12
    /// How many days ahead it knows what comes due.
    static let days = 14

    var edition = Glance.edition
    /// The one written in last first.
    var notebooks: [Notebook] = []
    /// Whether there are cards at all, and how many come due on each of the days
    /// ahead, from the day this was written.
    var hasCards = false
    var due: [Due] = []
    /// The first there are to do, and how many in all.
    var tasks: [Task] = []
    var toDo = 0

    /// A drawing, for a light and for a dark background, by its files' names,
    /// and how large it is in points.
    struct Picture: Codable, Hashable, Sendable {
        var light: String
        var dark: String
        var width: Double
        var height: Double

        var names: [String] { [light, dark] }
        func name(isDark: Bool) -> String { isDark ? dark : light }
    }

    struct Notebook: Codable, Equatable, Identifiable, Sendable {
        let id: NotebookID
        let name: String
        let cover: Picture?
    }

    struct Due: Codable, Equatable, Sendable {
        let day: StudyDay
        let count: Int
    }

    struct Task: Codable, Equatable, Identifiable, Sendable {
        let id: GlanceTaskID
        let notebook: NotebookID
        /// The notebook's name, for VoiceOver.
        let name: String
        /// What it says, when it was typed.
        let words: String?
        /// Its handwriting, when it was written.
        let writing: Picture?
        let due: TaskDay?
        /// It can't be ticked where it is.
        let isLocked: Bool
    }

    /// Every picture it names.
    var pictures: Set<String> { Set(notebooks.flatMap { $0.cover?.names ?? [] } + tasks.flatMap { $0.writing?.names ?? [] }) }

    /// Every notebook it has something of.
    var mentioned: Set<NotebookID> { Set(notebooks.map(\.id) + tasks.map(\.notebook)) }

    /// How many cards wait on `date`: what came due before it is still there
    /// until it is reviewed.
    func dueCount(on date: Date) -> Int {
        let day = StudyDay(date)
        return due.reduce(0) { $1.day <= day ? $0 + $1.count : $0 }
    }

    /// Without what is of `notebooks`. How many tasks there are to do in all is
    /// less by those it had, the most it can know.
    func without(_ notebooks: Set<NotebookID>) -> Glance {
        var left = self
        left.notebooks.removeAll { notebooks.contains($0.id) }
        left.tasks.removeAll { notebooks.contains($0.notebook) }
        left.toDo -= tasks.count - left.tasks.count
        return left
    }
}

/// Which task it is, on which page: the handwritten one it is, or a typed
/// checklist's line.
struct GlanceTaskID: Codable, Hashable, Sendable {
    let page: PageID
    let mark: UUID
    /// Which paragraph of the text box `mark` is. Nil for a handwritten one.
    let line: Int?
    /// The row and the column of the cell it is typed in, where `mark` is a
    /// table.
    private(set) var row: UUID?
    private(set) var column: UUID?

    init(page: PageID, task: ListedTask.ID) {
        self.page = page
        switch task {
        case .written(let task): (mark, line) = (task.raw, nil)
        case .typed(let layer, let cell, let paragraph): (mark, line, row, column) = (layer.raw, paragraph, cell?.row.raw, cell?.column.raw)
        }
    }

    private var cell: TableCell? {
        guard let row, let column else { return nil }
        return TableCell(row: TableRowID(raw: row), column: TableColumnID(raw: column))
    }

    var task: ListedTask.ID { line.map { .typed(LayerID(raw: mark), cell: cell, $0) } ?? .written(TaskID(raw: mark)) }

    /// It as one word, for a file's name and an intent's parameter.
    var key: String { ([page.raw.uuidString, mark.uuidString, line.map(String.init) ?? "w"] + [row, column].compactMap { $0?.uuidString }).joined(separator: "_") }

    init?(key: String) {
        var parts = key.split(separator: "_", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 5, parts[2] != "w" {
            guard let row = UUID(uuidString: parts[3]), let column = UUID(uuidString: parts[4]) else { return nil }
            (self.row, self.column) = (row, column)
            parts.removeLast(2)
        }
        guard parts.count == 3, let page = UUID(uuidString: parts[0]), let mark = UUID(uuidString: parts[1]) else { return nil }
        let line = Int(parts[2])
        guard parts[2] == "w" || (line ?? -1) >= 0 else { return nil }
        self.page = PageID(raw: page)
        self.mark = mark
        self.line = line
    }
}

/// A tap on a task on a widget: to be made on its page by the app.
struct GlanceTick: Codable, Hashable, Sendable {
    let task: GlanceTaskID
    let notebook: NotebookID
    /// What a typed line said, as a number (`WordsMark`): it is known only by
    /// where it is, and may be another by the time the app has this. Its words
    /// are not written down, for the notebook may lock before then.
    let said: UInt64?
    let isDone: Bool
    let made: Date
}

/// Words as a number, the same in every launch and either program: FNV-1a, 64
/// bits. It tells whether they changed without keeping them.
struct WordsMark {
    private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325

    init() {}
    init(_ words: String) { add(words.utf8) }

    /// Each piece is ended, so where one stops counts too.
    mutating func add(_ bytes: some Sequence<UInt8>) {
        for byte in bytes { value = (value ^ UInt64(byte)) &* 0x100_0000_01B3 }
        value = (value ^ 0xFF) &* 0x100_0000_01B3
    }
}

/// Where a tap on a widget goes. No scheme is registered for it: the system
/// hands a widget's address to its own app, and nothing else can.
enum GlanceLink: Equatable {
    case notebook(NotebookID)
    case task(GlanceTaskID, in: NotebookID)
    case tasks, review, quickNote

    private static let scheme = "tubernotes-widget"

    var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        switch self {
        case .notebook(let id): (parts.host, parts.path) = ("notebook", "/\(id.raw.uuidString)")
        case .task(let task, let notebook): (parts.host, parts.path) = ("task", "/\(notebook.raw.uuidString)/\(task.key)")
        case .tasks: parts.host = "tasks"
        case .review: parts.host = "review"
        case .quickNote: parts.host = "quick-note"
        }
        return parts.url!
    }

    init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let path = url.pathComponents.dropFirst()
        func notebook() -> NotebookID? { path.first.flatMap(UUID.init(uuidString:)).map(NotebookID.init(raw:)) }
        switch url.host() {
        case "notebook":
            guard let notebook = notebook() else { return nil }
            self = .notebook(notebook)
        case "task":
            guard let notebook = notebook(), path.count == 2, let task = path.last.flatMap(GlanceTaskID.init(key:)) else { return nil }
            self = .task(task, in: notebook)
        case "tasks": self = .tasks
        case "review": self = .review
        case "quick-note": self = .quickNote
        default: return nil
        }
    }
}
