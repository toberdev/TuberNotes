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
    /// Which notebook each of them is of, in the same order.
    private var owners: [NotebookID] = []
    /// Every place it was given, in order, the same way.
    private(set) var sources: [AskSource] = []
    /// The open notebook's pages the model has seen whole: the picture it
    /// saw last, and the page's version then.
    private var seen: [PageID: (picture: Int, version: UInt64)] = [:]
    /// The part of each board it saw last as it was on the screen, the same way.
    private var seenParts: [PageID: (picture: Int, version: UInt64, part: PageRect)] = [:]
    /// The boards a question would have shown, but for there being nothing on
    /// them, until the question says so.
    private var empty: [EditorViewModel.AskablePage] = []
    /// The whiteboards among what was last listed, for a step's own words.
    private var whiteboards: Set<String> = []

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
        owners = []
        seen = [:]
        seenParts = [:]
        empty = []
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
    /// the picture an old one, never the other way about. `onScreen` is the
    /// part of a board a picture is of, when it is what the screen showed.
    func number(_ frame: NoteFrame, of owner: NotebookID? = nil, version: UInt64? = nil, onScreen part: PageRect? = nil) -> Int {
        frames.append(frame)
        owners.append(owner ?? notebook)
        if let version, let part {
            seenParts[frame.page] = (frames.count, version, part)
        } else if let version {
            seen[frame.page] = (frames.count, version)
        }
        return frames.count
    }

    /// A question is about to be drawn, and has found no board empty yet.
    func startQuestion() { empty = [] }

    /// `board` has nothing on it to draw, and the question says so.
    func foundEmpty(_ board: EditorViewModel.AskablePage) {
        if !empty.contains(where: { $0.id == board.id }) { empty.append(board) }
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

    /// A picture of a board with fewer pixels a point than this has writing
    /// too small to read.
    static let leastScale = 1.0
    /// How much larger the part on the screen has to be drawn to be worth a
    /// picture of its own.
    private static let worthwhile = 1.25

    /// The part of the board on the screen, when a question has to carry that
    /// too: all of the board is too much to read in one picture, the part shows
    /// it larger, and the model has not got it as it is now.
    func partToSend(in limits: ImageLimits) async -> (page: EditorViewModel.AskablePage, part: PageRect)? {
        guard reach != .attached, !preferences.isKeptOut(notebook), let editor, let page = editor.askablePage(), page.isBoard,
              let all = await editor.occupied(of: page.id), let part = editor.partOnScreen(of: page.id), part.intersects(all)
        else { return nil }
        func scale(_ part: PageRect) -> Double { Double(limits.largest(forRegionWidth: part.width, height: part.height).width) / part.width }
        guard scale(all) < Self.leastScale, scale(part) >= scale(all) * Self.worthwhile else { return nil }
        if let last = seenParts[page.id], last.part == part, last.version == editor.version(of: page.id), holds(last.picture) { return nil }
        return (page, part)
    }

    private var isWhiteboard: Bool { editor?.isWhiteboard == true }
    /// "page", or "board" where the open one is a whiteboard.
    private var word: String { isWhiteboard ? "board" : "page" }

    func context(isFirst: Bool) -> String? {
        var lines = ["Today is \(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))."]
        if let editor, let page = editor.askablePage() {
            lines.append("They are in the \(isWhiteboard ? "whiteboard" : "notebook") “\(name())”, on \(page.place) of \(editor.pageCount)\(page.name.map { ", called “\($0)”" } ?? "").")
            if let last = seen[page.id], hasCurrent(page.id, in: editor) {
                lines.append("Picture \(last.picture) is \(page.isBoard ? "all that is on that board" : "that page") as it is now.")
            }
            if let last = seenParts[page.id], last.version == editor.version(of: page.id), holds(last.picture),
               last.part == editor.partOnScreen(of: page.id) {
                lines.append("Picture \(last.picture) is the part of it on their screen.")
            }
        }
        lines += empty.map { "There is nothing on \($0.called) yet." }
        empty = []
        let allowed = switch reach {
        case .attached: "They let you see only what they attach."
        case .notebook: "They let you look through this \(isWhiteboard ? "whiteboard" : "notebook") and no other."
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
        // Of one that is not open, as far as it is known yet; what a step did
        // says it for certain.
        let word = text("notebook").isEmpty || text("notebook") == name() ? self.word : whiteboards.contains(named) ? "board" : "page"
        switch AskTool(rawValue: call.name) {
        case .look:
            let page = call.input["page"]?.int ?? 0
            return step(.look, "Looking at \(named), \(word) \(page)", "Looked at \(named), \(word) \(page)")
        case .lookCloser: return step(.look, "Looking closer", "Looked closer")
        case .read:
            let from = call.input["from"]?.int ?? 0, to = call.input["to"]?.int ?? 0
            let pages = from == to ? "\(word) \(from)" : "\(word)s \(from) to \(to)"
            return step(.read, "Reading \(named), \(pages)", "Read \(named), \(pages)")
        case .search:
            let place = text("notebook").isEmpty ? (reach == .library ? "the library" : isWhiteboard ? "this whiteboard" : "this notebook") : named
            return step(.search, "Searching \(place) for “\(text("query"))”", "Searched \(place) for “\(text("query"))”")
        case .list: return step(.search, "Going through your notebooks", "Went through your notebooks")
        case .show: return step(.look, "Opening it", "Opened it")
        case .addText: return step(.write, "Writing on \(word) \(call.input["page"]?.int ?? 0)", "Wrote on \(word) \(call.input["page"]?.int ?? 0)")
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
        case .addPage where isWhiteboard:
            return .refused(Self.noNewBoard)
        case .addText:
            return ask(.text, AskProposal(title: "Write this on \(word) \(call.input["page"]?.int ?? 0)?", detail: call.input["text"]?.string ?? ""), off: "writing on pages")
        case .addPage:
            return ask(.pages, AskProposal(title: "Add a page after page \(call.input["after"]?.int ?? 0)?", detail: call.input["text"]?.string ?? ""), off: "adding pages")
        case .remember where !remembers:
            return .refused("Memory is off for this chat.")
        case .searchWeb where !hosted.contains(.web), .readWebPage where !hosted.contains(.web):
            return .refused("The person has turned the web off.")
        case .runScript where !hosted.contains(.code):
            return .refused("The person has turned running code off.")
        case .look, .lookCloser, .read, .search, .list:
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
                let told = if case .placed(_, _, let number) = outcome { "Placed on \(word) \(number)." } else { outcome.result }
                placed[note.id] = ToolOutcome(
                    ToolResult(id: note.id, text: told, isError: isError), note: AskNote(request: note, outcome: outcome)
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
        case .lookCloser: return await lookCloser(call)
        case .read: return await read(call, in: text("notebook"))
        case .search: return await search(call, for: text("query"), in: text("notebook"))
        case .list: return await list(call)
        case .show:
            guard let number = call.input["source"]?.int, sources.indices.contains(number - 1) else { return .refused(call, "There is no source with that number.") }
            let source = sources[number - 1]
            show(source)
            return ToolOutcome(ToolResult(id: call.id, text: "Opened."), did: "Opened \(source.name), \(source.isBoard ? "board" : "page") \(source.pageNumber)", sources: [source])
        case .addText:
            guard let editor else { return .refused(call, "The notebook is closed.") }
            guard !text("text").isEmpty else { return .refused(call, "There is nothing to write.") }
            guard let page = call.input["page"]?.int.flatMap(editor.askablePage(number:)) else { return .refused(call, noSuchPage(in: editor)) }
            return switch await editor.write(text("text"), on: page.id) {
            case .success: done("Written on \(page.place), under what was there.")
            case .failure(let refusal): .refused(call, words(for: refusal))
            }
        case .addPage:
            guard let editor else { return .refused(call, "The notebook is closed.") }
            guard !editor.isWhiteboard else { return .refused(call, Self.noNewBoard) }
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
            return .refused(call, "“\(entry.name)” has \(entry.count).")
        }
        let version = entry.id == notebook ? editor?.askablePage(number: number).flatMap { editor?.version(of: $0.id) } : nil
        guard let limits, let picture = await reader.picture(of: entry.id, page: number, region: nil, in: limits, for: notebook) else {
            if entry.isBoard, await reader.isEmpty(board: number, of: entry.id, for: notebook) {
                return ToolOutcome(ToolResult(id: call.id, text: "There is nothing on board \(number) of “\(entry.name)” yet."))
            }
            return .refused(call, "\(entry.isBoard ? "Board" : "Page") \(number) of “\(entry.name)” couldn't be read.")
        }
        let source = source(notebook: entry.id, name: entry.name, page: picture.page, number: number, isBoard: entry.isBoard)
        let frame = Self.frame(of: picture, number)
        // A note goes only on the open notebook's pages: a box in another's
        // picture is on a page the editor does not have, and is refused.
        let image = AskImage(
            png: picture.png, width: picture.width, height: picture.height,
            title: "\(entry.isBoard ? "all that is on " : "")\(entry.word) \(number) of “\(entry.name)”", number: self.number(frame, of: entry.id, version: version)
        )
        let words = (AssistantPrompt.pictures([image]) ?? "") + " It is source [\(source.number)]."
        return ToolOutcome(ToolResult(id: call.id, text: words, images: [image]), did: "Looked at \(entry.name), \(entry.word) \(number)", sources: [source])
    }

    private static func frame(of picture: LibraryReader.Picture, _ number: Int) -> NoteFrame {
        NoteFrame(
            page: picture.page, pageNumber: number, pageSize: picture.geometry.isBoard ? nil : (picture.geometry.width, picture.geometry.height),
            origin: picture.origin, scale: picture.scale, pixels: (picture.width, picture.height)
        )
    }

    /// A box in a picture it was given, drawn larger, from the page as it is
    /// now.
    private func lookCloser(_ call: ToolCall) async -> ToolOutcome {
        guard let number = call.input["image"]?.int, frames.indices.contains(number - 1) else {
            return .refused(call, "There is no picture with that number; this chat has \(frames.count).")
        }
        let seen = frames[number - 1], owner = owners[number - 1], part: PageRect
        switch seen.part(in: call.input["box"]?.array?.compactMap(\.number) ?? [], ofPicture: number) {
        case .success(let found): part = found
        case .failure(let refusal): return .refused(call, "Not drawn: \(refusal.reason).")
        }
        guard let entry = await visible().first(where: { $0.id == owner }) else { return .refused(call, "What that picture is of is out of your reach now.") }
        let place = "\(seen.place) of “\(entry.name)”"
        guard let limits, let picture = await reader.picture(of: owner, page: seen.pageNumber, region: part, in: limits, for: notebook) else {
            return .refused(call, "That part of \(place) couldn't be read.")
        }
        guard picture.page == seen.page else { return .refused(call, "That picture is of a \(entry.word) that has moved. Look at it again.") }
        guard picture.scale > seen.scale * 1.05 else { return .refused(call, "Picture \(number) shows that as large as it can be drawn.") }
        let source = source(notebook: entry.id, name: entry.name, page: picture.page, number: seen.pageNumber, isBoard: entry.isBoard)
        let image = AskImage(
            png: picture.png, width: picture.width, height: picture.height, title: "part of \(place)",
            number: self.number(Self.frame(of: picture, seen.pageNumber), of: owner)
        )
        let words = (AssistantPrompt.pictures([image]) ?? "") + " It is source [\(source.number)]."
        return ToolOutcome(
            ToolResult(id: call.id, text: words, images: [image]), did: "Looked closer at \(entry.name), \(entry.word) \(seen.pageNumber)", sources: [source]
        )
    }

    /// The most pages one call reads.
    private static let mostPages = 10
    /// The most of them that goes back, in characters: a dense textbook's
    /// ten pages.
    private static let mostCharacters = 40_000

    private func read(_ call: ToolCall, in named: String) async -> ToolOutcome {
        guard let entry = await resolve(named) else { return .refused(call, noSuchNotebook(named)) }
        guard let from = call.input["from"]?.int, let to = call.input["to"]?.int, from >= 1, to >= from, to <= entry.pageCount else {
            return .refused(call, "“\(entry.name)” has \(entry.count); give a first and a last one inside that.")
        }
        guard to - from < Self.mostPages else { return .refused(call, "That is more than \(Self.mostPages) \(entry.word)s. Read fewer at a time.") }
        do {
            let pages = try await reader.text(of: entry.id, pages: from...to, for: notebook)
            let given = pages.map { source(notebook: entry.id, name: entry.name, page: $0.page, number: $0.number, isBoard: entry.isBoard) }
            let words = zip(pages, given).map { page, source in
                "Source [\(source.number)], “\(entry.name)” \(entry.word) \(page.number):\n\(page.text.isEmpty ? "(no words on this \(entry.word))" : page.text)"
            }.joined(separator: "\n\n")
            heard(words)
            guard words.count <= Self.mostCharacters else { return .refused(call, "Those \(entry.word)s hold too much to read at once. Read fewer at a time.") }
            let span = from == to ? "\(entry.word) \(from)" : "\(entry.word)s \(from) to \(to)"
            return ToolOutcome(ToolResult(id: call.id, text: words), did: "Read \(entry.name), \(span)", sources: given)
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
        let boards = Set(places.lazy.filter(\.isBoard).map(\.id))
        let given = result.hits.map {
            source(notebook: $0.notebook, name: $0.name, page: $0.page, number: $0.number, region: $0.region, isBoard: boards.contains($0.notebook))
        }
        var words = zip(result.hits, given).map { hit, source in
            "Source [\(source.number)], “\(hit.name)” \(source.isBoard ? "board" : "page") \(hit.number): \(hit.passage)"
        }
        if words.isEmpty { words.append("Nothing found for “\(query)”.") }
        if !result.isComplete { words.append("Some pages couldn't be searched in time or at all, so there may be more. Say so if it matters; don't repeat the search.") }
        return ToolOutcome(ToolResult(id: call.id, text: words.joined(separator: "\n\n")), sources: given)
    }

    private func list(_ call: ToolCall) async -> ToolOutcome {
        let places = await visible()
        let lines = places.map { entry in
            "“\(entry.name)”" + (entry.isBoard ? " (whiteboard)" : "") + (entry.folder.isEmpty ? "" : " in \(entry.folder)") + ", \(entry.count), changed \(entry.modified.formatted(.dateTime.month(.abbreviated).day().year()))"
                + (entry.id == notebook ? " (open)" : "")
        }
        return ToolOutcome(ToolResult(id: call.id, text: lines.isEmpty ? "There are no notebooks you may look in." : lines.joined(separator: "\n")))
    }

    // MARK: What it may see

    /// The notebooks in reach: every one or the open one, less those kept
    /// out.
    private func visible() async -> [LibraryReader.Entry] {
        let entries = await reader.notebooks(for: notebook).filter { entry in
            guard !preferences.isKeptOut(entry.id) else { return false }
            return switch reach {
            case .attached: false
            case .notebook: entry.id == notebook
            case .library: true
            }
        }
        whiteboards = Set(entries.lazy.filter(\.isBoard).map(\.name))
        return entries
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
        named.isEmpty ? "The person keeps this \(isWhiteboard ? "whiteboard" : "notebook") out of reach." : "There is no notebook or whiteboard called “\(named)” that you may look in. list_notebooks gives their names."
    }

    private func noSuchPage(in editor: EditorViewModel) -> String {
        "This \(isWhiteboard ? "whiteboard" : "notebook") has \(editor.pageCount) \(word)\(editor.pageCount == 1 ? "" : "s")."
    }

    private static let noNewBoard = "This is a whiteboard, which has no pages, and you can't add a board to it. Write on a board that is there with add_text, or answer in the chat."

    private func words(for refusal: EditorViewModel.WriteRefusal) -> String {
        switch refusal {
        case .noPage: "There is no such \(word)."
        case .noRoom: isWhiteboard ? "There is no room left under what is on that board." : "There is no room left on that page for it. Add a page instead."
        case .notReady: "The \(word) couldn't be written on just then."
        case .openToRead: "The person has this notebook open to read only, so nothing can be written in it. They leave that with Edit, at the foot of the page. Answer in the chat instead."
        }
    }

    /// The sizes the asked provider reads a picture at, which the tab sets
    /// as it sends.
    var limits: ImageLimits?

    /// A place's number: its own when it was given before, or the next.
    private func source(notebook: NotebookID, name: String, page: PageID, number: Int, region: PageRect? = nil, isBoard: Bool = false) -> AskSource {
        if let known = sources.first(where: { $0.page == page && $0.region == region }) { return known }
        let source = AskSource(number: sources.count + 1, notebook: notebook, name: name, page: page, pageNumber: number, region: region, isBoard: isBoard)
        sources.append(source)
        return source
    }
}
