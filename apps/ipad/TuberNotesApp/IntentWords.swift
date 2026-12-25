import AppIntents
import TNLibrary
import TNModel

/// Siri says it, and a shortcut shows it where it stopped.
extension NotDone: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "\(words)" }
}

extension AppDesk {
    /// A notebook or a folder came, went, was renamed or locked: Siri is told
    /// which names it can be asked for.
    func namesChanged() {
        guard Self.ofTheApp === self else { return }
        TuberNotesShortcuts.updateAppShortcutParameters()
    }
}

extension Workspace {
    /// The window an intent works in: the one in front, or the one the app
    /// launches with, which for an intent may be on no screen.
    static func forIntents() async throws(NotDone) -> Workspace {
        guard let app = AppDesk.ofTheApp, await app.whenReady(), let window = app.front else {
            throw NotDone("Your library couldn't be read. Open TuberNotes and try again.")
        }
        return window
    }
}

// MARK: - Notebooks

/// A notebook or a whiteboard, picked in a shortcut or said to Siri by name.
struct NotebookEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Notebook", numericFormat: "\(placeholder: .int) notebooks")
    static let defaultQuery = NotebookQuery()

    let id: UUID
    @Property(title: "Name") var name: String
    @Property(title: "Folder") var folder: String

    var displayRepresentation: DisplayRepresentation {
        folder.isEmpty ? DisplayRepresentation(title: "\(name)") : DisplayRepresentation(title: "\(name)", subtitle: "\(folder)")
    }

    init(_ notebook: OutsideNotebook) {
        id = notebook.id.raw
        name = notebook.name
        folder = notebook.folder
    }
}

struct NotebookQuery: EntityStringQuery {
    /// One picked before it was locked is still there, without its name: a
    /// shortcut that opens it asks its owner.
    @MainActor func entities(for identifiers: [UUID]) async throws -> [NotebookEntity] {
        let workspace = try await Workspace.forIntents()
        return identifiers.map { NotebookEntity(workspace.notebookOutside(NotebookID(raw: $0))) }
    }

    @MainActor func entities(matching string: String) async throws -> [NotebookEntity] {
        try await Workspace.forIntents().notebooksOutside(matching: string).map(NotebookEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [NotebookEntity] {
        try await Workspace.forIntents().notebooksOutside().map(NotebookEntity.init)
    }
}

// MARK: - Folders

struct FolderEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Folder", numericFormat: "\(placeholder: .int) folders")
    static let defaultQuery = FolderQuery()

    let id: UUID
    @Property(title: "Name") var name: String
    @Property(title: "Folder") var parent: String

    var displayRepresentation: DisplayRepresentation {
        parent.isEmpty ? DisplayRepresentation(title: "\(name)") : DisplayRepresentation(title: "\(name)", subtitle: "\(parent)")
    }

    init(_ folder: OutsideFolder) {
        id = folder.id.raw
        name = folder.name
        parent = folder.parent
    }
}

struct FolderQuery: EntityStringQuery {
    @MainActor func entities(for identifiers: [UUID]) async throws -> [FolderEntity] {
        let all = try await Workspace.forIntents().foldersOutside()
        return identifiers.compactMap { id in all.first { $0.id.raw == id }.map(FolderEntity.init) }
    }

    @MainActor func entities(matching string: String) async throws -> [FolderEntity] {
        try await Workspace.forIntents().foldersOutside(matching: string).map(FolderEntity.init)
    }

    @MainActor func suggestedEntities() async throws -> [FolderEntity] {
        try await Workspace.forIntents().foldersOutside().map(FolderEntity.init)
    }
}

// MARK: - Choices

/// The paper of a new page, by the names Add page has.
enum PaperChoice: String, AppEnum {
    case blank, lined, grid, dotted

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Paper")
    static let caseDisplayRepresentations: [PaperChoice: DisplayRepresentation] = [
        .blank: "Blank", .lined: "Lined", .grid: "Grid", .dotted: "Dotted",
    ]

    var paper: DrawnPaper {
        switch self {
        case .blank: .blank
        case .lined: .lined
        case .grid: .grid
        case .dotted: .dotted
        }
    }
}

enum PlaceChoice: String, AppEnum {
    case last, after, before

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Where")
    static let caseDisplayRepresentations: [PlaceChoice: DisplayRepresentation] = [
        .last: "At the end", .after: "After this page", .before: "Before this page",
    ]
}

/// How the date is written, as Insert has it.
enum StampChoice: String, AppEnum {
    case dayAndTime, day, numeric, time

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Date")
    static let caseDisplayRepresentations: [StampChoice: DisplayRepresentation] = [
        .dayAndTime: "Day and time", .day: "Day", .numeric: "Numbers", .time: "Time",
    ]

    var stamp: DateStamp {
        switch self {
        case .dayAndTime: .dayAndTime
        case .day: .day
        case .numeric: .numeric
        case .time: .time
        }
    }
}
