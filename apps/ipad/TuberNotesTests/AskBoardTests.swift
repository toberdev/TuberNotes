import Foundation
import Synchronization
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The assistant on a whiteboard, over a real library in a directory of its
/// own: what a question about a board carries, and what each tool does with
/// one, open and closed.
@Suite("Ask: whiteboards", .serialized)
@MainActor
struct AskBoardTests {
    private final class PreferenceStore: AskPreferencesStore {
        func load() -> AskPreferencesRecord? { nil }
        func save(_ record: AskPreferencesRecord) {}
    }

    private struct PaletteStore: ToolPaletteStore {
        func load() -> ToolPaletteRecord? { nil }
        func save(_ record: ToolPaletteRecord) {}
    }

    private actor Archive: AskArchive {
        func chats() -> [AskChatEntry] { [] }
        func chat(_ id: UUID) -> AskChat? { nil }
        func save(_ chat: AskChat) {}
        func removeChat(_ id: UUID) {}
        func memories() -> [Memory] { [] }
        func save(_ memories: [Memory]) {}
    }

    /// A library with the whiteboard Map open, two boards of which the second
    /// has nothing on it, and the whiteboard Ideas closed.
    @MainActor
    private final class Desk {
        let bench: LibraryBench
        let preferences = AskPreferences(store: PreferenceStore())
        let editor: EditorViewModel
        let notebook: Notebook
        let ideas: NotebookID
        let provider = ScriptedProvider { _ in ScriptedProvider.words("ok", every: .zero) }
        let session: AskSession
        let toolbox: NotebookToolbox
        let tab: AskTab
        var opened: [AskSource] = []

        init() async throws {
            bench = try LibraryBench()
            let closed = try await Self.make("Ideas", words: "Glucose becomes pyruvate", in: bench.library)
            ideas = closed.notebookID
            _ = await closed.close()
            bench.library.release("Ideas.tubernotes")
            notebook = try await Self.make("Map", words: "Osmosis", in: bench.library)
            _ = notebook.addBoard(after: notebook.pageIDs[0])
            editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: PaletteStore()), theme: .slate, pages: .matchApp) { _ in }
            editor.canvasHost.view.frame = CGRect(x: 0, y: 0, width: 1_000, height: 800)
            bench.editors[notebook.notebookID] = editor
            session = AskSession(model: .claudeOpus, providers: [.claude: provider], keys: MemoryKeyStore([.claude: "k"]), publishInterval: .zero)
            toolbox = NotebookToolbox(
                editor: editor, notebook: notebook.notebookID, name: { "Map" }, reader: bench.reader, preferences: preferences,
                memory: MemoryBook(archive: Archive()), history: ChatHistory(archive: Archive()),
                web: WebLookup(transport: OfflineTransport(), providers: [:], access: AssistantAccess(keys: MemoryKeyStore())), open: { _ in }
            )
            toolbox.limits = .claudeHighResolution
            tab = AskTab(session: session, toolbox: toolbox, services: AskServices(
                preferences: preferences, archive: Archive(), reader: bench.reader, providers: [:], access: AssistantAccess(keys: MemoryKeyStore()),
                transport: OfflineTransport()
            ))
        }

        static func text(_ words: String, x: Double, y: Double) -> Layer {
            let runs = [TextRun(string: words, style: .body)]
            return Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: PageRect(x: x, y: y, width: 400, height: 40), runs: runs, alignment: .leading)))
        }

        private static func make(_ name: String, words: String, in library: Library) async throws -> Notebook {
            _ = try await library.store.createWhiteboard(named: name, in: "", ground: .dotted)
            guard case .opened(let notebook) = await library.checkout("\(name).tubernotes") else { throw Missing() }
            let board = notebook.pageIDs[0]
            notebook.windowChanged(to: [board])
            try await waitUntil { notebook.state(of: board)?.content != nil }
            try notebook.insertLayers([text(words, x: -300, y: -200)], on: board)
            return notebook
        }

        struct Missing: Error {}

        func call(_ tool: AskTool, _ input: [String: JSONValue]) async -> ToolOutcome {
            await toolbox.run([ToolCall(id: "c", name: tool.rawValue, input: .object(input))])[0]
        }

        /// What a question carried: its pictures, and what the app said.
        func ask(_ question: String) async throws -> (images: [AskImage], context: String) {
            tab.draft = question
            tab.send(on: editor)
            try await waitUntil { !self.session.isAnswering }
            guard case .question(_, let images, let context)? = provider.requests.last?.turns.last else { throw Missing() }
            return (images, context ?? "")
        }

        func close() async { _ = await editor.close() }
    }

    @Test("A question has all that is on the board as it is now, once, and says which board it is")
    func theBoardGoesAlong() async throws {
        let desk = try await Desk()
        desk.editor.nameBoard(desk.editor.currentPageID, "Cells")
        let first = try await desk.ask("What is this?")
        #expect(first.images.map(\.title) == ["all that is on board 1 (“Cells”)"])
        #expect(first.context.contains("They are in the whiteboard “Map”, on board 1 of 2, called “Cells”."))
        let frame = try #require(desk.toolbox.frames.first)
        #expect(frame.isBoard && frame.origin.x < -300 && frame.origin.y < -200, "from the corner of what is there")
        let again = try await desk.ask("And why?")
        #expect(again.images.isEmpty && again.context.contains("Picture 1 is all that is on that board as it is now."))
        #expect(await desk.call(.addText, ["page": .number(1), "text": .string("One more line")]).result.text == "Written on board 1, under what was there.")
        #expect(try await desk.ask("Now?").images.map(\.number) == [2], "it has changed")
        desk.preferences.reach = .attached
        desk.tab.startOver()
        #expect(try await desk.ask("Only what I attach").images.isEmpty)
        desk.tab.attached = [0]
        #expect(try await desk.ask("This").images.map(\.title) == ["all that is on board 1 (“Cells”)"])
        #expect(desk.session.turns.last?.attachments.map(\.title) == ["Board 1"])
        await desk.close()
    }

    @Test("A board too big to read in one picture brings the part on the screen, again only when that part or the board has changed")
    func aBigBoard() async throws {
        let desk = try await Desk(), board = desk.editor.currentPageID
        try desk.notebook.insertLayers([Desk.text("Far away", x: 20_000, y: 9_000)], on: board)
        let first = try await desk.ask("What is here?")
        #expect(first.images.map(\.title) == ["all that is on board 1", "the part of board 1 on their screen"])
        #expect(desk.toolbox.frames[0].scale < 1 && desk.toolbox.frames[1].scale > 1)
        let again = try await desk.ask("And?")
        #expect(again.images.isEmpty && again.context.contains("Picture 2 is the part of it on their screen."))
        desk.notebook.cameraSettled(on: board, BoardCamera(centre: CGPoint(x: 20_000, y: 9_000), zoom: 1))
        #expect(try await desk.ask("And here?").images.map(\.number) == [3], "only the part")
        desk.notebook.cameraSettled(on: board, BoardCamera(centre: CGPoint(x: -20_000, y: 9_000), zoom: 1))
        #expect(try await desk.ask("Here?").images.isEmpty, "there is nothing here to see")
        await desk.close()
    }

    @Test("A board with nothing on it sends no picture and is said to be empty, asked about or looked at")
    func anEmptyBoard() async throws {
        let desk = try await Desk()
        desk.tab.attached = [1]
        let asked = try await desk.ask("What about this?")
        #expect(asked.images.map(\.title) == ["all that is on board 1"] && asked.context.contains("There is nothing on board 2 yet."))
        #expect(try await desk.ask("And?").context.contains("nothing on board") == false, "said once")
        let look = await desk.call(.look, ["notebook": .string(""), "page": .number(2)])
        #expect(!look.result.isError && look.result.images.isEmpty && look.result.text == "There is nothing on board 2 of “Map” yet.")
        await desk.close()
    }

    @Test("Whiteboards are listed, searched, read and looked at, open or closed, and called what they are")
    func theLibrary() async throws {
        let desk = try await Desk()
        let list = await desk.call(.list, [:]).result.text
        #expect(list.contains("“Ideas” (whiteboard), 1 board,") && list.contains("“Map” (whiteboard), 2 boards,"))
        let found = await desk.call(.search, ["query": .string("pyruvate"), "notebook": .string("")])
        #expect(found.result.text.contains("Source [1], “Ideas” board 1: Glucose becomes pyruvate"))
        #expect(found.sources.first?.isBoard == true && found.sources.first?.title == "Ideas, board 1")
        let read = await desk.call(.read, ["notebook": .string(""), "from": .number(1), "to": .number(1)])
        #expect(read.result.text.contains("“Map” board 1:\nOsmosis") && read.did == "Read Map, board 1")
        let look = await desk.call(.look, ["notebook": .string("Ideas"), "page": .number(1)])
        #expect(look.result.images.first?.title == "all that is on board 1 of “Ideas”" && look.did == "Looked at Ideas, board 1")
        #expect(await desk.call(.look, ["notebook": .string("Ideas"), "page": .number(4)]).result.text == "“Ideas” has 1 board.")
        desk.preferences.keepOut(desk.ideas, true)
        #expect(await desk.call(.list, [:]).result.text.contains("Ideas") == false)
        #expect(await desk.call(.look, ["notebook": .string("Ideas"), "page": .number(1)]).result.isError)
        await desk.close()
    }

    @Test("A box in a picture is drawn larger, no further than looking goes, and a box or a picture that is not there is refused")
    func lookingCloser() async throws {
        let desk = try await Desk(), board = desk.editor.currentPageID
        try desk.notebook.insertLayers([Desk.text("Far away", x: 20_000, y: 9_000)], on: board)
        _ = await desk.call(.look, ["notebook": .string(""), "page": .number(1)])
        func closer(_ image: Double, _ box: [Double]) async -> ToolOutcome {
            await desk.call(.lookCloser, ["image": .number(image), "box": .array(box.map(JSONValue.number))])
        }
        let part = await closer(1, [0, 0, 100, 60])
        #expect(part.result.images.first?.title == "part of board 1 of “Map”" && part.result.images.first?.number == 2)
        #expect(desk.toolbox.frames[1].scale > desk.toolbox.frames[0].scale && desk.toolbox.frames[1].origin == desk.toolbox.frames[0].origin)
        #expect(await closer(7, [0, 0, 10, 10]).result.isError)
        #expect(await closer(1, [0, 0, 10]).result.isError)
        #expect(await closer(1, [-5, 0, 10, 10]).result.isError)
        _ = await desk.call(.look, ["notebook": .string("Ideas"), "page": .number(1)])
        #expect(desk.toolbox.frames[2].scale == ImageLimits.regionScale)
        #expect(await closer(3, [0, 0, 100, 60]).result.text.contains("as large as it can be drawn"))
        desk.preferences.keepOut(desk.ideas, true)
        #expect(await closer(3, [0, 0, 100, 60]).result.text.contains("out of your reach"))
        desk.preferences.reach = .attached
        let call = ToolCall(id: "c", name: AskTool.lookCloser.rawValue, input: .object([:]))
        if case .refused = desk.toolbox.permission(for: call) {} else { Issue.record("it may still look") }
        await desk.close()
    }

    @Test("A note goes beside what it is about on a board, and a page is not added to one")
    func notesAndPages() async throws {
        let desk = try await Desk()
        _ = await desk.call(.look, ["notebook": .string(""), "page": .number(1)])
        let size = desk.toolbox.frames[0].pixels
        let note = ToolCall(id: "n", name: AssistantPrompt.noteTool, input: .object([
            "image": .number(1), "text": .string("Which way?"),
            "box": .array([0, 0, size.width, size.height].map { .number(Double($0)) }),
        ]))
        let placed = await desk.toolbox.run([note])[0]
        #expect(placed.result.text == "Placed on board 1.")
        #expect(desk.notebook.notes(on: desk.notebook.pageIDs[0])?.count == 1)
        let page = ToolCall(id: "p", name: AskTool.addPage.rawValue, input: .object(["after": .number(1), "text": .string("x")]))
        guard case .refused(let words) = desk.toolbox.permission(for: page) else { Issue.record("it asks first"); return }
        let ran = await desk.toolbox.run([page])[0]
        #expect(ran.result.isError && ran.result.text == words && desk.notebook.pageIDs.count == 2)
        await desk.close()
    }

    @Test("A place in a chat kept before whiteboards could be asked about is a page's")
    func keptPlaces() throws {
        let board = AskSource(number: 1, notebook: NotebookID(), name: "Map", page: PageID(), pageNumber: 2, isBoard: true)
        #expect(try JSONDecoder().decode(AskSource.self, from: JSONEncoder().encode(board)) == board)
        let page = AskSource(number: 1, notebook: NotebookID(), name: "Notes", page: PageID(), pageNumber: 2)
        let kept = try JSONEncoder().encode(page)
        #expect(!String(decoding: kept, as: UTF8.self).contains("board"))
        #expect(try JSONDecoder().decode(AskSource.self, from: kept).title == "Notes, p. 2")
    }
}
