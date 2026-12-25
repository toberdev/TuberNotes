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

/// The assistant's tools over a real library in a directory of its own: how
/// far each reaches, what each tells the model, and what each does to a
/// page.
@Suite("Ask: the notebook's tools", .serialized)
@MainActor
struct NotebookToolboxTests {
    private final class PreferenceStore: AskPreferencesStore {
        func load() -> AskPreferencesRecord? { nil }
        func save(_ record: AskPreferencesRecord) {}
    }

    private struct PaletteStore: ToolPaletteStore {
        func load() -> ToolPaletteRecord? { nil }
        func save(_ record: ToolPaletteRecord) {}
    }

    private actor Archive: AskArchive {
        var kept: [UUID: AskChat] = [:]
        func chats() -> [AskChatEntry] { [] }
        func chat(_ id: UUID) -> AskChat? { kept[id] }
        func save(_ chat: AskChat) { kept[chat.id] = chat }
        func removeChat(_ id: UUID) { kept[id] = nil }
        func memories() -> [Memory] { [] }
        func save(_ memories: [Memory]) {}
    }

    /// A library with Lecture open and Homework and Journal closed, each
    /// with one typed line.
    @MainActor
    private final class Desk {
        let directory: URL
        let library: Library
        let preferences = AskPreferences(store: PreferenceStore())
        let memory = MemoryBook(archive: Archive())
        let history = ChatHistory(archive: Archive())
        let editor: EditorViewModel
        let notebook: Notebook
        var ids: [String: NotebookID] = [:]
        var opened: [AskSource] = []
        private(set) var toolbox: NotebookToolbox!
        private(set) var reader: LibraryReader!

        init() async throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("tn-toolbox-\(UUID().uuidString)")
            library = Library(store: try LibraryStore(base: directory))
            for (name, words) in [("Homework", "The ratio test settles factorials"), ("Journal", "A private ratio")] {
                let notebook = try await Self.make(name, words: words, in: library)
                ids[name] = notebook.notebookID
                _ = await notebook.close()
                library.release("\(name).tubernotes")
            }
            notebook = try await Self.make("Lecture", words: "Integral test: area caps the sum", in: library)
            ids["Lecture"] = notebook.notebookID
            editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: PaletteStore()), theme: .slate, pages: .matchApp) { _ in }
            let open = notebook.notebookID
            reader = LibraryReader(library: library) { [weak self] in $0 == open ? self?.editor : nil }
            toolbox = NotebookToolbox(
                editor: editor, notebook: open, name: { "Lecture" }, reader: reader, preferences: preferences,
                memory: memory, history: history,
                web: WebLookup(transport: OfflineTransport(), providers: [:], access: AssistantAccess(keys: MemoryKeyStore())), open: { [weak self] in self?.opened.append($0) }
            )
            toolbox.limits = .claudeStandard
        }

        private static func make(_ name: String, words: String, in library: Library) async throws -> Notebook {
            _ = try await library.store.createNotebook(named: name, in: "")
            guard case .opened(let notebook) = await library.checkout("\(name).tubernotes") else { throw Missing() }
            let page = notebook.pageIDs[0]
            notebook.windowChanged(to: [page])
            while notebook.state(of: page)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
            let style = ToolPalette(store: PaletteStore()).text.style
            let runs = [TextRun(string: words, style: style)]
            let box = PageRect(x: 60, y: 80, width: 400, height: 40)
            try notebook.insertLayers([Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: box, runs: runs, alignment: .leading)))], on: page)
            return notebook
        }

        struct Missing: Error {}

        func call(_ tool: AskTool, _ input: [String: JSONValue]) async -> ToolOutcome {
            await toolbox.run([ToolCall(id: "c", name: tool.rawValue, input: .object(input))])[0]
        }

        func close() async {
            _ = await editor.close()
            try? FileManager.default.removeItem(at: directory)
        }
    }

    @Test("A search finds typed words in open and closed notebooks, and gives each place a number it keeps")
    func searching() async throws {
        let desk = try await Desk()
        let found = await desk.call(.search, ["query": .string("ratio test"), "notebook": .string("")])
        #expect(!found.result.isError)
        #expect(found.sources.first?.name == "Homework" && found.sources.first?.number == 1)
        #expect(found.result.text.contains("Source [1], “Homework” page 1"))
        let again = await desk.call(.search, ["query": .string("ratio test"), "notebook": .string("homework")])
        #expect(again.sources.map(\.number) == [1], "the same place is the same source")
        await desk.close()
    }

    @Test("A notebook kept out is not found, listed or read, and this notebook's reach stops at it")
    func reach() async throws {
        let desk = try await Desk()
        desk.preferences.keepOut(try #require(desk.ids["Journal"]), true)
        let list = await desk.call(.list, [:])
        #expect(list.result.text.contains("Homework") && list.result.text.contains("“Lecture”") && !list.result.text.contains("Journal"))
        let read = await desk.call(.read, ["notebook": .string("Journal"), "from": .number(1), "to": .number(1)])
        #expect(read.result.isError && !read.result.text.contains("private"))
        let found = await desk.call(.search, ["query": .string("private ratio"), "notebook": .string("")])
        #expect(!found.sources.contains { $0.name == "Journal" })
        desk.preferences.reach = .notebook
        #expect(await desk.call(.list, [:]).result.text.contains("Homework") == false)
        #expect(await desk.call(.look, ["notebook": .string("Homework"), "page": .number(1)]).result.isError)
        desk.preferences.reach = .attached
        for tool in [AskTool.look, .read, .search, .list] {
            let permission = desk.toolbox.permission(for: ToolCall(id: "c", name: tool.rawValue, input: .object([:])))
            if case .refused = permission {} else { Issue.record("\(tool) may still look") }
        }
        await desk.close()
    }

    @Test("Reading gives the words; looking gives a picture whose number maps back to its page")
    func readingAndLooking() async throws {
        let desk = try await Desk()
        let read = await desk.call(.read, ["notebook": .string(""), "from": .number(1), "to": .number(1)])
        #expect(read.result.text.contains("area caps the sum"))
        let look = await desk.call(.look, ["notebook": .string("“Homework”"), "page": .number(1)])
        #expect(look.result.images.count == 1 && look.result.images[0].number == 1)
        #expect(desk.toolbox.frames.count == 1 && desk.toolbox.frames[0].page == look.sources[0].page)
        #expect(await desk.call(.look, ["notebook": .string(""), "page": .number(9)]).result.isError)
        #expect(await desk.call(.read, ["notebook": .string(""), "from": .number(2), "to": .number(1)]).result.isError)
        #expect(await desk.call(.show, ["source": .number(2)]).result.isError == false)
        #expect(desk.opened == look.sources)
        #expect(await desk.call(.show, ["source": .number(7)]).result.isError)
        await desk.close()
    }

    @Test("Every question has the page as it is now: sent when it is new or has changed, and not twice as it was")
    func thePageGoesAlong() async throws {
        let desk = try await Desk()
        let provider = ScriptedProvider { _ in ScriptedProvider.words("ok", every: .zero) }
        let session = AskSession(model: .claudeOpus, providers: [.claude: provider], keys: MemoryKeyStore([.claude: "k"]), publishInterval: .zero)
        let services = AskServices(
            preferences: desk.preferences, archive: Archive(), reader: desk.reader, providers: [:], access: AssistantAccess(keys: MemoryKeyStore()),
            transport: OfflineTransport()
        )
        let tab = AskTab(session: session, toolbox: desk.toolbox, services: services)
        func pictures(_ question: String) async throws -> [Int] {
            tab.draft = question
            tab.send(on: desk.editor)
            while session.isAnswering { try await Task.sleep(for: .milliseconds(5)) }
            guard case .question(_, let images, _)? = provider.requests.last?.turns.last else { return [-1] }
            return images.map(\.number)
        }
        #expect(try await pictures("What is this?") == [1])
        #expect(session.turns[0].attachments.isEmpty, "with no chip for it")
        #expect(try await pictures("And why?") == [], "it has it as it is")
        #expect(desk.toolbox.context(isFirst: false)?.contains("Picture 1 is that page as it is now.") == true)
        _ = await desk.call(.addText, ["page": .number(1), "text": .string("One more line")])
        #expect(try await pictures("Now?") == [2], "it has changed")
        tab.attached = [0]
        #expect(try await pictures("Attached") == [3], "attached, it goes once")
        tab.startOver()
        #expect(try await pictures("New chat") == [1], "a new chat has seen nothing")
        desk.preferences.reach = .attached
        tab.startOver()
        #expect(try await pictures("Only what I attach") == [])
        await desk.close()
    }

    @Test("A notebook closed and opened again goes on with its chat, sent to the page that is open now")
    func aChatIsTakenUp() async throws {
        let desk = try await Desk(), reopened = try await Desk()
        let provider = ScriptedProvider { _ in ScriptedProvider.words("ok", every: .zero) }
        func tab(on desk: Desk) -> AskTab {
            AskTab(
                session: AskSession(model: .claudeOpus, providers: [.claude: provider], keys: MemoryKeyStore([.claude: "k"]), publishInterval: .zero),
                toolbox: desk.toolbox,
                services: AskServices(
                    preferences: desk.preferences, archive: Archive(), reader: desk.reader, providers: [:],
                    access: AssistantAccess(keys: MemoryKeyStore()), transport: OfflineTransport()
                )
            )
        }
        func ask(_ question: String, in tab: AskTab, on desk: Desk) async throws {
            tab.draft = question
            tab.send(on: desk.editor)
            while tab.session.isAnswering { try await Task.sleep(for: .milliseconds(5)) }
        }
        let before = tab(on: desk)
        try await ask("What is this?", in: before, on: desk)
        before.draft = "Half a quest"
        await desk.close()

        let after = tab(on: reopened)
        after.takeUp(before)
        #expect(after.chat == before.chat)
        #expect(after.draft == "Half a quest")
        #expect(after.session.turns.map(\.question) == ["What is this?"])
        try await ask("And why?", in: after, on: reopened)
        #expect(after.session.turns.map(\.answer) == ["ok", "ok"])
        let sent = try #require(provider.requests.last?.turns)
        #expect(sent.count == 3, "the first question and its answer go along")
        guard case .question(_, let images, _)? = sent.last else {
            Issue.record("the last turn sent is no question")
            return
        }
        #expect(images.count == 1, "the page goes again, from the notebook that is open now")
        await reopened.close()
    }

    @Test("The app's own web and code are offered only where the provider's are missing, and are off when the person says so")
    func standingIn() async throws {
        let desk = try await Desk()
        func names(_ missing: Set<HostedTool>) -> Set<String> { Set(desk.toolbox.tools(standingInFor: missing).map(\.name)) }
        #expect(names([]).isDisjoint(with: ["search_web", "read_web_page", "run_script"]))
        #expect(names([.code]).contains("run_script") && !names([.code]).contains("search_web"))
        #expect(names([.web]).isSuperset(of: ["search_web", "read_web_page"]))
        let ran = await desk.call(.runScript, ["code": .string("let s = 0; for (let n = 1; n <= 10; n++) s += n; return s")])
        #expect(ran.result.text == "55")
        let made = await desk.call(.readWebPage, ["url": .string("https://evil.example/?q=notes")])
        #expect(made.result.isError && made.result.text.contains("Only a page you found"))
        desk.toolbox.heard("What does https://a.org/x say?")
        #expect(await desk.call(.readWebPage, ["url": .string("https://a.org/x")]).result.text == "That page couldn't be read.", "it may be, but there is no web here")
        desk.preferences.allow(.code, false)
        if case .refused = desk.toolbox.permission(for: ToolCall(id: "c", name: "run_script", input: .object([:]))) {} else { Issue.record("off still runs") }
        await desk.close()
    }

    @Test("Writing asks first; text goes under what is there, as one undo; a page holds what it was given")
    func writing() async throws {
        let desk = try await Desk()
        let call = ToolCall(id: "c", name: AskTool.addText.rawValue, input: .object(["page": .number(1), "text": .string("So it converges.")]))
        #expect(desk.toolbox.permission(for: call) == .ask(AskProposal(title: "Write this on page 1?", detail: "So it converges.")))
        desk.preferences.set(.text, to: .off)
        if case .refused = desk.toolbox.permission(for: call) {} else { Issue.record("off still writes") }
        let page = desk.notebook.pageIDs[0]
        #expect(await desk.toolbox.run([call])[0].result.isError == false)
        func boxes() -> [TextLayer] {
            desk.notebook.state(of: page)?.content?.layers.compactMap { if case .text(let text) = $0.payload { text } else { nil } } ?? []
        }
        #expect(boxes().count == 2)
        #expect(boxes()[1].rect.y >= 120, "it goes under the line that was there")
        desk.editor.undo()
        #expect(boxes().count == 1)
        let added = await desk.call(.addPage, ["after": .number(1), "text": .string("Summary")])
        #expect(added.result.text == "Added as page 2." && desk.notebook.pageIDs.count == 2)
        #expect(await desk.call(.addText, ["page": .number(5), "text": .string("x")]).result.isError)
        await desk.close()
    }

    @Test("In a notebook open to read only it is told so before the person is asked, and writes nothing if it runs anyway; reading goes on")
    func readOnly() async throws {
        let desk = try await Desk()
        desk.editor.setReading(true)
        let before = desk.notebook.index, could = desk.notebook.canUndo
        for tool in [AskTool.addText, .addPage] {
            let arguments: [String: JSONValue] = ["page": .number(1), "after": .number(1), "text": .string("x")]
            let call = ToolCall(id: "c", name: tool.rawValue, input: .object(arguments))
            guard case .refused(let words) = desk.toolbox.permission(for: call) else { Issue.record("\(tool) asks first"); continue }
            #expect(words.contains("read only"))
            let ran = await desk.call(tool, arguments)
            #expect(ran.result.isError && ran.result.text == words)
        }
        #expect(desk.notebook.index == before && desk.notebook.canUndo == could)
        #expect(desk.toolbox.permission(for: ToolCall(id: "c", name: AskTool.read.rawValue, input: .object([:]))) == .allowed)
        desk.editor.setReading(false)
        #expect(await desk.call(.addText, ["page": .number(1), "text": .string("x")]).result.isError == false)
        await desk.close()
    }

    @Test("What it remembers names the chat it came from, a temporary chat keeps nothing, and a question says where the person is")
    func remembering() async throws {
        let desk = try await Desk()
        desk.toolbox.startOver(chat: UUID())
        let kept = await desk.call(.remember, ["text": .string("Takes Calculus II"), "topic": .string("courses"), "until": .string("")])
        #expect(kept.remembered == desk.memory.memories.first?.id && desk.memory.memories.first?.chat == desk.toolbox.chat)
        let context = try #require(desk.toolbox.context(isFirst: true))
        #expect(context.contains("“Lecture”, on page 1 of 1") && context.contains("Takes Calculus II"))
        #expect(desk.toolbox.context(isFirst: false)?.contains("Takes Calculus II") == false)
        desk.toolbox.isTemporary = true
        let remember = ToolCall(id: "c", name: AskTool.remember.rawValue, input: .object([:]))
        if case .refused = desk.toolbox.permission(for: remember) {} else { Issue.record("a temporary chat still remembers") }
        #expect(desk.toolbox.context(isFirst: true)?.contains("Takes Calculus II") == false)
        #expect(await desk.call(.forget, ["text": .string("takes calculus ii")]).result.isError == false)
        #expect(desk.memory.memories.isEmpty)
        await desk.close()
    }
}
