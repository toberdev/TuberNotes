import AppIntents
import Foundation
import TNLibrary
import TNModel

// A new notebook in the words Apple Intelligence has for a note, from iPadOS
// 27: "start a note in Biology called Lab 6" is understood as it is said, with
// no phrase of the app's own. Siri alone uses these. A shortcut has New notebook
// (`IntentActions.swift`), and both are made the same way.
// They are not in the SDK of an Xcode before 27.

#if compiler(>=6.4)
@available(iOS 27, *)
@AppEntity(schema: .notes.account)
struct SiriAccount {
    static let defaultQuery = SiriAccountQuery()

    let id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    /// The library is all on this iPad, so there are none.
    struct SiriAccountQuery: EntityQuery {
        func entities(for identifiers: [String]) async throws -> [SiriAccount] { [] }
    }
}

@available(iOS 27, *)
@AppEntity(schema: .notes.folder)
struct SiriFolder {
    static let defaultQuery = SiriFolderQuery()

    let id: UUID
    var name: String
    var parentFolder: SiriFolder?
    var account: SiriAccount?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ folder: OutsideFolder) {
        id = folder.id.raw
        name = folder.name
        parentFolder = nil
        account = nil
    }

    struct SiriFolderQuery: EntityStringQuery {
        @MainActor func entities(for identifiers: [UUID]) async throws -> [SiriFolder] {
            let all = await (try Workspace.forIntents()).foldersOutside()
            return identifiers.compactMap { id in all.first { $0.id.raw == id }.map(SiriFolder.init) }
        }

        @MainActor func entities(matching string: String) async throws -> [SiriFolder] {
            await (try Workspace.forIntents()).foldersOutside(matching: string).map(SiriFolder.init)
        }

        @MainActor func suggestedEntities() async throws -> [SiriFolder] {
            await (try Workspace.forIntents()).foldersOutside().map(SiriFolder.init)
        }
    }
}

@available(iOS 27, *)
@AppEntity(schema: .notes.note)
struct SiriNote {
    static let defaultQuery = SiriNoteQuery()

    let id: UUID
    var name: AttributedString
    /// What is written in it is ink, which What did I write about answers from.
    var content: AttributedString?
    var attachments: [IntentFile]
    var isPinned: Bool
    var creationDate: Date?
    var modificationDate: Date?
    var folder: SiriFolder?

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(String(name.characters))") }

    init(_ notebook: OutsideNotebook, isPinned: Bool = false, in folder: SiriFolder? = nil) {
        id = notebook.id.raw
        name = AttributedString(notebook.name)
        content = nil
        attachments = []
        self.isPinned = isPinned
        creationDate = nil
        modificationDate = nil
        self.folder = folder
    }

    struct SiriNoteQuery: EntityStringQuery {
        @MainActor func entities(for identifiers: [UUID]) async throws -> [SiriNote] {
            let workspace = try await Workspace.forIntents()
            return identifiers.map { SiriNote(workspace.notebookOutside(NotebookID(raw: $0))) }
        }

        @MainActor func entities(matching string: String) async throws -> [SiriNote] {
            await (try Workspace.forIntents()).notebooksOutside(matching: string).map { SiriNote($0) }
        }
    }
}

@available(iOS 27, *)
@AppIntent(schema: .notes.createNote)
struct SiriNewNote {
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

    var name: AttributedString
    var content: AttributedString?
    var attachments: [IntentFile]
    var isPinned: Bool
    var folder: SiriFolder?

    @MainActor func perform() async throws -> some ReturnsValue<SiriNote> {
        let workspace = try await Workspace.forIntents()
        // Said before anything is made, so there is no notebook without them.
        guard attachments.isEmpty else { throw NotDone("Files can't go in a new notebook from here. Open it, then add them from Insert.") }
        let made = try await workspace.makeNotebook(
            named: String(name.characters), in: folder.map { FolderID(raw: $0.id) }, saying: content.map { String($0.characters) }, isFavorite: isPinned
        )
        return .result(value: SiriNote(made, isPinned: isPinned, in: folder))
    }
}
#endif
