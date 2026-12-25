import AppIntents
import SwiftUI
import TNEditor
import TNLibrary
import TNModel

// What a person asks Siri for, or puts one after another in a shortcut
// (`Docs/Contract.md`, *Outside the app*). Each is a call or two of the
// workspace's own, and returns once what it does is done and on the screen.

struct OpenNotebook: OpenIntent {
    static let title: LocalizedStringResource = "Open notebook"
    static let description = IntentDescription("Opens a notebook or a whiteboard where you left it.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Notebook", requestValueDialog: "Which notebook?") var target: NotebookEntity

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$target)") }

    init() {}
    init(_ notebook: NotebookEntity) { target = notebook }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> {
        .result(value: NotebookEntity(try await Workspace.forIntents().bring(NotebookID(raw: target.id))))
    }
}

struct NewNotebook: AppIntent {
    static let title: LocalizedStringResource = "New notebook"
    static let description = IntentDescription("Makes a notebook like the last one you made.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Name") var name: String?
    @Parameter(title: "Folder") var folder: FolderEntity?
    @Parameter(title: "Open it", default: false) var opens: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Make a notebook called \(\.$name) in \(\.$folder)") { \.$opens }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> & ProvidesDialog & ShowsSnippetView {
        let workspace = try await Workspace.forIntents()
        let made = try await workspace.makeNotebook(named: name ?? "", in: folder.map { FolderID(raw: $0.id) })
        let notebook = NotebookEntity(made)
        if opens {
            try await continueInForeground(alwaysConfirm: false)
            try await workspace.bring(made.id)
        }
        return .result(value: notebook, dialog: "Done. \(made.name) is in \(made.folder.isEmpty ? "your library" : made.folder).", view: MadeNotebookCard(notebook: notebook))
    }
}

struct QuickNote: AppIntent {
    static let title: LocalizedStringResource = "Quick note"
    static let description = IntentDescription("Opens a new notebook to write in.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> {
        .result(value: NotebookEntity(try await Workspace.forIntents().startQuickNote()))
    }
}

struct AddPage: AppIntent {
    static let title: LocalizedStringResource = "Add page"
    static let description = IntentDescription("Adds a page to a notebook, or to the one that's open, and goes to it.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    /// The paper of the page that is open, where none is chosen.
    @Parameter(title: "Paper") var paper: PaperChoice?
    @Parameter(title: "Where", default: .last) var place: PlaceChoice
    @Parameter(title: "Notebook") var notebook: NotebookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Add a \(\.$paper) page \(\.$place)") { \.$notebook }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> {
        let place: EditorViewModel.NewPagePlace = switch place {
        case .last: .last
        case .after: .after
        case .before: .before
        }
        return .result(value: NotebookEntity(try await Workspace.forIntents().addPage(place, on: paper?.paper, to: notebook.map { NotebookID(raw: $0.id) })))
    }
}

struct StampDate: AppIntent {
    static let title: LocalizedStringResource = "Stamp the date"
    static let description = IntentDescription("Writes today's date on the page that's open.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    /// As it was last written from Insert, where none is chosen.
    @Parameter(title: "Date") var stamp: StampChoice?
    @Parameter(title: "Notebook") var notebook: NotebookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Stamp the date") {
            \.$stamp
            \.$notebook
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> {
        .result(value: NotebookEntity(try await Workspace.forIntents().stampDate(stamp?.stamp, in: notebook.map { NotebookID(raw: $0.id) })))
    }
}

struct StartRecording: AppIntent {
    static let title: LocalizedStringResource = "Start recording"
    static let description = IntentDescription("Records what's said into a notebook, or into the one that's open.")
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Notebook") var notebook: NotebookEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Start recording") { \.$notebook }
    }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<NotebookEntity> {
        .result(value: NotebookEntity(try await Workspace.forIntents().startRecording(in: notebook.map { NotebookID(raw: $0.id) })))
    }
}

struct WhatDidIWrite: AppIntent {
    static let title: LocalizedStringResource = "What did I write about"
    static let description = IntentDescription("Finds the pages that mention something, and says what the latest one says.")
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    @Parameter(title: "Topic", requestValueDialog: "What about?") var topic: String

    static var parameterSummary: some ParameterSummary { Summary("What did I write about \(\.$topic)?") }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        let found = try await Workspace.forIntents().written(about: topic)
        return .result(value: found.answer, dialog: "\(found.answer)", view: WrittenAboutCard(found: found))
    }
}

/// A page in an answer, tapped. It is no use to a shortcut.
struct OpenFoundPage: AppIntent {
    static let title: LocalizedStringResource = "Open page"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "Notebook") var notebook: String
    @Parameter(title: "Page") var page: String

    init() {}
    init(_ found: WrittenAbout.Page) {
        notebook = found.notebook.raw.uuidString
        page = found.page.raw.uuidString
    }

    @MainActor func perform() async throws -> some IntentResult {
        guard let notebook = UUID(uuidString: notebook), let page = UUID(uuidString: page) else { throw NotDone("That page is no longer there.") }
        try await Workspace.forIntents().bring(NotebookID(raw: notebook), at: PageID(raw: page))
        return .result()
    }
}
