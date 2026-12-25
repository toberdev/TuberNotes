import Foundation
import TNAssistant
import TNEditor
import TNModel

/// What the assistant can do in one tab: every tool, how far each may
/// reach, what it needs the person's word for, and the pictures and places
/// the conversation has been given, by number. The tab holds it, beside its
/// conversation (`Docs/Contract.md`, *The assistant*).
@MainActor
final class NotebookToolbox: AskToolbox {
    private weak var editor: EditorViewModel?
    let notebook: NotebookID
    /// The tab's name, which a rename changes.
    private let name: @MainActor () -> String
    private let reader: LibraryReader
    private let preferences: AskPreferences
    private let memory: MemoryBook
    private let history: ChatHistory
    private let web: WebLookup
    /// Takes the person to a source.
    private let show: @MainActor (AskSource) -> Void

    /// The chat, which its memories name, and whether it is a temporary one,
    /// which keeps none.
    var chat = UUID()
    var isTemporary = false

    /// Every picture the conversation was sent, in order: number n is at
    /// n − 1, so a box in one maps to its page.
    private(set) var frames: [NoteFrame] = []
    /// Every place it was given, in order, the same way.
    private(set) var sources: [AskSource] = []
    /// The open notebook's pages the model has seen whole: the picture it
    /// saw last, and the page's version then.
    private var seen: [PageID: (picture: Int, version: UInt64)] = [:]

    init(
        editor: EditorViewModel, notebook: NotebookID, name: @escaping @MainActor () -> String, reader: LibraryReader,
        preferences: AskPreferences, memory: MemoryBook, history: ChatHistory, web: WebLookup, open: @escaping @MainActor (AskSource) -> Void
    ) {
        self.editor = editor
        self.notebook = notebook
        self.name = name
        self.reader = reader
        self.preferences = preferences
        self.memory = memory
        self.history = history
        self.web = web
        self.show = open
    }

    /// A conversation from its start, or a kept one, whose places keep their
    /// numbers.
    func startOver(chat: UUID, sources: [AskSource] = [], links: [AskLink] = []) {
        found = links.filter { $0.number > AskLink.foundBase }.sorted { $0.number < $1.number }
        known = Set(links.map(\.url))
        self.chat = chat
        frames = []
        seen = [:]
        self.sources = []
        for source in sources.sorted(by: { $0.number < $1.number }) where source.number == self.sources.count + 1 {
            self.sources.append(source)
        }
    }

    /// The provider the chat is asked of, which the tab sets as it sends.
    var asker: ProviderID = .claude
    /// The web pages the app's own search gave, by number.
    private var found: [AskLink] = []
    /// Every web address the chat has come across: found, or in the person's
    /// words or notes. No other is read, so nothing a page says can send the
    /// model to an address made up to carry something away.
    private var known: Set<URL> = []

    /// The person's own words, and any address in them.
    func heard(_ words: String) { known.formUnion(WebText.addresses(in: words)) }

    private var remembers: Bool { preferences.remembers && !isTemporary }

    // MARK: What a question carries

    /// The number the next picture has, once `frame` is kept. `version` is
    /// the page's from before it was drawn, for a picture of the whole of a
    /// page of the open notebook: a stroke that lands while it is drawn makes
    /// the picture an old one, never the other way about.
    func number(_ frame: NoteFrame, version: UInt64? = nil) -> Int {
        frames.append(frame)
        if let version { seen[frame.page] = (frames.count, version) }
        return frames.count
    }

    /// Whether the model is given a picture with the conversation so far,
    /// which the tab answers from its session.
    var holds: (Int) -> Bool = { _ in false }

    /// Whether the model has `page` just as it is now.
    private func hasCurrent(_ page: PageID, in editor: EditorViewModel) -> Bool {
        guard let last = seen[page] else { return false }
        return last.version == editor.version(of: page) && holds(last.picture)
    }

    /// The page on screen, when a question has to carry it: the model has not
    /// got it as it is now, and the person lets it look past what they
    /// attach. So it never answers from a page it hasn't seen, or from an old
    /// look at one, and is never sent the same thing twice.
    func pageToSend() -> EditorViewModel.AskablePage? {
        guard reach != .attached, !preferences.isKeptOut(notebook), let editor, let page = editor.askablePage(),
              !hasCurrent(page.id, in: editor)
        else { return nil }
        return page
    }

    func context(isFirst: Bool) -> String? {
        var lines = ["Today is \(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))."]
        if let editor, let page = editor.askablePage() {
            lines.append("They are in the notebook “\(name())”, on page \(page.number) of \(editor.pageCount).")
            if let last = seen[page.id], hasCurrent(page.id, in: editor) {
                lines.append("Picture \(last.picture) is that page as it is now.")
            }
        }
        let allowed = switch reach {
        case .attached: "They let you see only what they attach."
        case .notebook: "They let you look through this notebook and no other."
        case .library: "They let you look through their library."
        }
        lines.append(allowed)
        if isFirst, remembers, let brief = memory.brief() { lines.append(brief) }
        return lines.joined(separator: "\n")
    }

    /// How far the tools go now. A notebook kept out is not looked through
    /// from inside it either.
    private var reach: AskReach { preferences.record.reach }

    // MARK: The tools

    func tools(standingInFor missing: Set<HostedTool>) -> [ToolDefinition] {
        let offered = AskTool.allCases.filter { tool in tool.standsInFor.map(missing.contains) ?? true }
        return [AssistantPrompt.placeNote] + offered.map(\.definition) + AskCard.tools
    }

    var hosted: Set<HostedTool> { preferences.hosted }

    func step(for call: ToolCall) -> AskStep {
        func step(_ kind: AskStep.Kind, _ doing: String, _ did: String) -> AskStep { AskStep(id: call.id, kind: kind, doing: doing, did: did) }
        func text(_ key: String) -> String { call.input[key]?.string ?? "" }
        let named = text("notebook").isEmpty ? name() : text("notebook")
        switch AskTool(rawValue: call.name) {
        case .look:
            let page = call.input["page"]?.int ?? 0
            return step(.look, "Looking at \(named), page \(page)", "Looked at \(named), page \(page)")
        case .read:
            let from = call.input["from"]?.int ?? 0, to = call.input["to"]?.int ?? 0
            let pages = from == to ? "page \(from)" : "pages \(from) to \(to)"
            return step(.read, "Reading \(named), \(pages)", "Read \(named), \(pages)")
        case .search:
            let place = text("notebook").isEmpty ? (reach == .library ? "the library" : "this notebook") : named
            return step(.search, "Searching \(place) for “\(text("query"))”", "Searched \(place) for “\(text("query"))”")
        case .list: return step(.search, "Going through your notebooks", "Went through your notebooks")
        case .show: return step(.look, "Opening the page", "Opened the page")
        case .addText: return step(.write, "Writing on page \(call.input["page"]?.int ?? 0)", "Wrote on page \(call.input["page"]?.int ?? 0)")
        case .addPage: return step(.write, "Adding a page", "Added a page")
        case .remember: return step(.remember, "Remembering", "Remembered: \(text("text"))")
        case .forget: return step(.remember, "Forgetting", "Forgot: \(text("text"))")
        case .searchChats: return step(.search, "Looking through earlier chats", "Looked through earlier chats for “\(text("query"))”")
        case .searchWeb: return step(.web, "Searching the web for “\(text("query"))”", "Searched the web for “\(text("query"))”")
        case .readWebPage:
            let site = URL(string: text("url")).map { AskLink(number: 0, title: "", url: $0).site } ?? "a web page"
            return step(.web, "Reading \(site)", "Read \(site)")
        case .runScript: return step(.code, "Running code", "Ran code")
        case nil:
            if call.name == AssistantPrompt.noteTool { return step(.note, "Writing a note", "Wrote a note") }
            return step(.card, "Making a card", "Made a card")
        }
    }

    func permission(for call: ToolCall) -> ToolPermission {
        func ask(_ ability: AskAbility, _ proposal: @autoclosure () -> AskProposal, off: String) -> ToolPermission {
            switch preferences.permission(ability) {
            case .always: .allowed
            case .ask: .ask(proposal())
            case .off: .refused("The person has turned \(off) off.")
            }
        }
        switch AskTool(rawValue: call.name) {
        // Before the person is asked for what can't be done.
        case .addText where editor?.isReading == true, .addPage where editor?.isReading == true:
            return .refused(words(for: .openToRead))
        case .addText:
            return ask(.text, AskProposal(title: "Write this on page \(call.input["page"]?.int ?? 0)?", detail: call.input["text"]?.string ?? ""), off: "writing on pages")
        case .addPage:
            return ask(.pages, AskProposal(title: "Add a page after page \(call.input["after"]?.int ?? 0)?", detail: call.input["text"]?.string ?? ""), off: "adding pages")
        case .remember where !remembers:
            return .refused("Memory is off for this chat.")
        case .searchWeb where !hosted.contains(.web), .readWebPage where !hosted.contains(.web):
            return .refused("The person has turned the web off.")
        case .runScript where !hosted.contains(.code):
            return .refused("The person has turned running code off.")
        case .look, .read, .search, .list:
            return reach == .attached ? .refused("The person lets you see only what they attach. Ask them to attach it, or to let you look further.") : .allowed
        default:
            guard call.name == AssistantPrompt.noteTool else { return .allowed }
            guard editor?.isReading != true else { return .refused(words(for: .openToRead)) }
            return ask(.notes, AskProposal(title: "Write a note beside your work?", detail: AssistantPrompt.note(call).text), off: "notes")
        }
    }

    /// An answer's calls in order, but for its notes, which go on their
    /// pages together so one undo takes them away.
    func run(_ calls: [ToolCall]) async -> [ToolOutcome] {
        let noteCalls = calls.filter { $0.name == AssistantPrompt.noteTool }
        var placed: [String: ToolOutcome] = [:]
        if !noteCalls.isEmpty, let editor {
            let notes = noteCalls.map(AssistantPrompt.note)
            for (note, outcome) in zip(notes, await AskTab.place(notes, frames: frames, on: editor)) {
                let isError = if case .refused = outcome { true } else { false }
                placed[note.id] = ToolOutcome(
                    ToolResult(id: note.id, text: outcome.result, isError: isError), note: AskNote(request: note, outcome: outcome)
                )
            }
        }
        var outcomes: [ToolOutcome] = []
        for call in calls {
            if let note = placed[call.id] {
                outcomes.append(note)
            } else if Task.isCancelled {
                outcomes.append(.refused(call, "This was stopped."))
            } else {
                outcomes.append(await run(call))
            }
        }
        return outcomes
    }

    private func run(_ call: ToolCall) async -> ToolOutcome {
        func text(_ key: String) -> String { (call.input[key]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func done(_ words: String) -> ToolOutcome { ToolOutcome(ToolResult(id: call.id, text: words)) }
        guard let tool = AskTool(rawValue: call.name) else { return card(call) }
        switch tool {
        case .look: return await look(call, in: text("notebook"))
        case .read: return await read(call, in: text("notebook"))
        case .search: return await search(call, for: text("query"), in: text("notebook"))
        case .list: return await list(call)
        case .show:
            guard let number = call.input["source"]?.int, sources.indices.contains(number - 1) else { return .refused(call, "There is no source with that number.") }
            let source = sources[number - 1]
            show(source)
            return ToolOutcome(ToolResult(id: call.id, text: "Opened."), did: "Opened \(source.name), page \(source.pageNumber)", sources: [source])
        case .addText:
            guard let editor else { return .refused(call, "The notebook is closed.") }
            guard !text("text").isEmpty else { return .refused(call, "There is nothing to write.") }
            guard let page = call.input["page"]?.int.flatMap(editor.askablePage(number:)) else { return .refused(call, noSuchPage(in: editor)) }
            return switch await editor.write(text("text"), on: page.id) {
            case .success: done("Written on page \(page.number), under what was there.")
            case .failure(let refusal): .refused(call, words(for: refusal))
            }
        case .addPage:
            guard let editor else { return .refused(call, "The notebook is closed.") }
            guard let page = call.input["after"]?.int.flatMap(editor.askablePage(number:)) else { return .refused(call, noSuchPage(in: editor)) }
            switch await editor.addPage(after: page.id, holding: text("text")) {
            case .success(let number): return ToolOutcome(ToolResult(id: call.id, text: "Added as page \(number)."), did: "Added page \(number)")
            case .failure(.noRoom): return .refused(call, "The page was added, but the text is too long for it. Nothing was written. Write a shorter one with add_text.")
            case .failure(let refusal): return .refused(call, words(for: refusal))
            }
        case .searchWeb: return await searchWeb(call, for: text("query"))
        case .readWebPage: return await readWebPage(call, at: text("url"))
        case .runScript: return await runScript(call, text("code"))
        case .remember:
            guard let topic = Memory.Topic(rawValue: text("topic")) else { return .refused(call, "That is not one of the topics.") }
            switch memory.remember(text("text"), topic: topic, until: MemoryBook.day(from: text("until")), chat: chat) {
            case .success(let memory): return ToolOutcome(ToolResult(id: call.id, text: "Remembered."), remembered: memory.id)
            case .failure(let refusal): return .refused(call, refusal.reason)
            }
        case .forget:
            guard let known = memory.memory(saying: text("text")) else { return .refused(call, "Nothing like that is remembered.") }
            memory.forget(known.id)
            return ToolOutcome(ToolResult(id: call.id, text: "Forgotten."), did: "Forgot: \(known.text)")
        case .searchChats:
            guard !isTemporary else { return .refused(call, "This is a temporary chat, apart from the others.") }
            let found = await history.search(text("query")).filter { $0.entry.id != chat }
            guard !found.isEmpty else { return done("No earlier chat says that.") }
            return done(found.map { "“\($0.entry.title)”, \($0.entry.updated.formatted(.dateTime.month(.wide).day().year())): \($0.passage)" }.joined(separator: "\n\n"))
        }
    }

    // MARK: The web

    private func searchWeb(_ call: ToolCall, for query: String) async -> ToolOutcome {
        guard !query.isEmpty else { return .refused(call, "There is nothing to look for.") }
        let papers = call.input["papers"]?.bool ?? false
        guard let findings = await web.search(query, papers: papers, for: asker, usingExa: preferences.usesExa) else {
            return .refused(call, "The web can't be searched just now. Answer without it, and say so.")
        }
        let links = findings.results.map(link)
        var words = zip(findings.results, links).map { result, link in
            "[\(link.number)] “\(result.title)” \(result.url.absoluteString)" + (result.passage.isEmpty ? "" : "\n\(result.passage)")
        }
        if !findings.notes.isEmpty { words.insert(findings.notes, at: 0) }
        if words.isEmpty { words.append("Nothing found.") }
        return ToolOutcome(
            ToolResult(id: call.id, text: words.joined(separator: "\n\n")),
            did: "Searched \(findings.through) for “\(query)”", links: links
        )
    }

    private func readWebPage(_ call: ToolCall, at address: String) async -> ToolOutcome {
        guard let url = URL(string: address), known.contains(url) else {
            return .refused(call, "Only a page you found, or one the person or their notes link to, can be read.")
        }
        guard let page = await web.read(url, usingExa: preferences.usesExa) else { return .refused(call, "That page couldn't be read.") }
        let link = link(WebResult(title: page.title, url: url, passage: ""))
        return ToolOutcome(ToolResult(id: call.id, text: "[\(link.number)] “\(page.title)”\n\(page.text)"), links: [link])
    }

    /// A page's number: its own when it was given before, or the next.
    private func link(_ result: WebResult) -> AskLink {
        if let given = found.first(where: { $0.url == result.url }) { return given }
        let link = AskLink(number: (found.last?.number ?? AskLink.foundBase) + 1, title: result.title, url: result.url)
        found.append(link)
        known.insert(result.url)
        return link
    }

    private func runScript(_ call: ToolCall, _ code: String) async -> ToolOutcome {
        guard !code.isEmpty else { return .refused(call, "There is no program to run.") }
        return switch await ScriptRunner.run(code) {
        case .output(let said): ToolOutcome(ToolResult(id: call.id, text: said.isEmpty ? "It ran, and said nothing. console.log what you want to see." : said))
        case .failed(let why): .refused(call, why)
        }
    }

    private func card(_ call: ToolCall) -> ToolOutcome {
        switch AskCard.make(from: call) {
        case .success(let card):
            ToolOutcome(ToolResult(id: call.id, text: "Shown to the person."), did: "Made “\(card.title)”", card: card)
        case .failure(let refusal):
            .refused(call, refusal.reason)
        }
    }

    // MARK: Looking

    private func look(_ call: ToolCall, in named: String) async -> ToolOutcome {
        guard let entry = await resolve(named) else { return .refused(call, noSuchNotebook(named)) }
        guard let number = call.input["page"]?.int, (1...max(entry.pageCount, 1)).contains(number) else {
            return .refused(call, "“\(entry.name)” has \(entry.pageCount) pages.")
        }
        let version = entry.id == notebook ? editor?.askablePage(number: number).flatMap { editor?.version(of: $0.id) } : nil
        guard let limits, let picture = await reader.picture(of: entry.id, page: number, region: nil, in: limits, for: notebook) else {
            return .refused(call, "Page \(number) of “\(entry.name)” couldn't be read.")
        }
        let source = source(notebook: entry.id, name: entry.name, page: picture.page, number: number)
        let frame = NoteFrame(
            page: picture.page, pageNumber: number, pageSize: (picture.geometry.width, picture.geometry.height),
            origin: picture.origin, scale: picture.scale, pixels: (picture.width, picture.height)
        )
        // A note goes only on the open notebook's pages: a box in another's
        // picture is on a page the editor does not have, and is refused.
        let image = AskImage(
            png: picture.png, width: picture.width, height: picture.height,
            title: "page \(number) of “\(entry.name)”", number: self.number(frame, version: version)
        )
        let words = (AssistantPrompt.pictures([image]) ?? "") + " It is source [\(source.number)]."
        return ToolOutcome(ToolResult(id: call.id, text: words, images: [image]), sources: [source])
    }

    /// The most pages one call reads.
    private static let mostPages = 10
    /// The most of them that goes back, in characters: a dense textbook's
    /// ten pages.
    private static let mostCharacters = 40_000

    private func read(_ call: ToolCall, in named: String) async -> ToolOutcome {
        guard let entry = await resolve(named) else { return .refused(call, noSuchNotebook(named)) }
        guard let from = call.input["from"]?.int, let to = call.input["to"]?.int, from >= 1, to >= from, to <= entry.pageCount else {
            return .refused(call, "“\(entry.name)” has \(entry.pageCount) pages; give a first and a last page inside that.")
        }
        guard to - from < Self.mostPages else { return .refused(call, "That is more than \(Self.mostPages) pages. Read fewer at a time.") }
        do {
            let pages = try await reader.text(of: entry.id, pages: from...to, for: notebook)
            let given = pages.map { source(notebook: entry.id, name: entry.name, page: $0.page, number: $0.number) }
            let words = zip(pages, given).map { page, source in
                "Source [\(source.number)], “\(entry.name)” page \(page.number):\n\(page.text.isEmpty ? "(no words on this page)" : page.text)"
            }.joined(separator: "\n\n")
            heard(words)
            guard words.count <= Self.mostCharacters else { return .refused(call, "Those pages hold too much to read at once. Read fewer at a time.") }
            return ToolOutcome(ToolResult(id: call.id, text: words), sources: given)
        } catch {
            return .refused(call, "\(error)")
        }
    }

    private func search(_ call: ToolCall, for query: String, in named: String) async -> ToolOutcome {
        guard !query.isEmpty else { return .refused(call, "There is nothing to look for.") }
        let places: [LibraryReader.Entry]
        if named.isEmpty {
            places = await visible()
        } else {
            guard let entry = await resolve(named) else { return .refused(call, noSuchNotebook(named)) }
            places = [entry]
        }
        let result = await reader.search(query, in: places.map(\.id), for: notebook)
        let given = result.hits.map { source(notebook: $0.notebook, name: $0.name, page: $0.page, number: $0.number, region: $0.region) }
        var words = zip(result.hits, given).map { hit, source in "Source [\(source.number)], “\(hit.name)” page \(hit.number): \(hit.passage)" }
        if words.isEmpty { words.append("Nothing found for “\(query)”.") }
        if !result.isComplete { words.append("Some pages couldn't be searched in time or at all, so there may be more. Say so if it matters; don't repeat the search.") }
        return ToolOutcome(ToolResult(id: call.id, text: words.joined(separator: "\n\n")), sources: given)
    }

    private func list(_ call: ToolCall) async -> ToolOutcome {
        let places = await visible()
        let lines = places.map { entry in
            "“\(entry.name)”" + (entry.folder.isEmpty ? "" : " in \(entry.folder)") + ", \(entry.pageCount) \(entry.pageCount == 1 ? "page" : "pages"), changed \(entry.modified.formatted(.dateTime.month(.abbreviated).day().year()))"
                + (entry.id == notebook ? " (open)" : "")
        }
        return ToolOutcome(ToolResult(id: call.id, text: lines.isEmpty ? "There are no notebooks you may look in." : lines.joined(separator: "\n")))
    }

    // MARK: What it may see

    /// The notebooks in reach: every one or the open one, less those kept
    /// out.
    private func visible() async -> [LibraryReader.Entry] {
        await reader.notebooks(for: notebook).filter { entry in
            guard !preferences.isKeptOut(entry.id) else { return false }
            return switch reach {
            case .attached: false
            case .notebook: entry.id == notebook
            case .library: true
            }
        }
    }

    /// The notebook in reach a model means by `named`: the open one for
    /// nothing, or the one with that name, alone or behind its folder.
    private func resolve(_ named: String) async -> LibraryReader.Entry? {
        let places = await visible()
        let wanted = named.trimmingCharacters(in: CharacterSet(charactersIn: "“”\"' "))
        if wanted.isEmpty { return places.first { $0.id == notebook } }
        func isSame(_ name: String) -> Bool { name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if isSame(name()), let open = places.first(where: { $0.id == notebook }) { return open }
        return places.first { isSame($0.name) } ?? places.first { isSame("\($0.folder)/\($0.name)") }
    }

    private func noSuchNotebook(_ named: String) -> String {
        named.isEmpty ? "The person keeps this notebook out of reach." : "There is no notebook called “\(named)” that you may look in. list_notebooks gives their names."
    }

    private func noSuchPage(in editor: EditorViewModel) -> String { "This notebook has \(editor.pageCount) pages." }

    private func words(for refusal: EditorViewModel.WriteRefusal) -> String {
        switch refusal {
        case .noPage: "There is no such page."
        case .noRoom: "There is no room left on that page for it. Add a page instead."
        case .notReady: "The page couldn't be written on just then."
        case .openToRead: "The person has this notebook open to read only, so nothing can be written in it. They leave that with Edit, at the foot of the page. Answer in the chat instead."
        }
    }

    /// The sizes the asked provider reads a picture at, which the tab sets
    /// as it sends.
    var limits: ImageLimits?

    /// A place's number: its own when it was given before, or the next.
    private func source(notebook: NotebookID, name: String, page: PageID, number: Int, region: PageRect? = nil) -> AskSource {
        if let known = sources.first(where: { $0.page == page && $0.region == region }) { return known }
        let source = AskSource(number: sources.count + 1, notebook: notebook, name: name, page: page, pageNumber: number, region: region)
        sources.append(source)
        return source
    }
}
