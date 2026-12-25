import Foundation
import TNEditor
import TNLibrary
import TNModel

/// Why something asked for from outside wasn't done, in a sentence.
struct NotDone: Error, Equatable {
    let words: String
    init(_ words: String) { self.words = words }
}

/// A notebook or a whiteboard as somebody outside the app knows it. A locked
/// one has no name there, whether or not its owner has it open.
struct OutsideNotebook: Equatable, Sendable {
    let id: NotebookID
    let name: String
    /// The folder it is in, empty at the top of the library.
    let folder: String
    var isLocked = false

    /// It in a sentence.
    var called: String { isLocked ? "That notebook" : name }
}

struct OutsideFolder: Equatable, Sendable {
    let id: FolderID
    let name: String
    /// The folder it is in, empty at the top of the library.
    let parent: String
}

/// The pages that mention something, the latest first.
struct WrittenAbout: Equatable, Sendable {
    struct Page: Equatable, Sendable {
        let notebook: NotebookID
        let page: PageID
        /// `Cell biology, page 4`.
        let title: String
        /// The line it is on.
        let words: String
    }

    let topic: String
    let pages: [Page]
    /// Pages nobody has read yet, which may mention it too.
    let unread: Int

    var answer: String {
        let rest = ReadAhead.note(unread: unread).map { " \($0)." } ?? ""
        guard let latest = pages.first else { return "Nothing on your pages mentions \(topic).\(rest)" }
        return pages.count == 1
            ? "1 page mentions \(topic). \(latest.title), says: “\(latest.words)”\(rest)"
            : "\(pages.count.formatted()) pages mention \(topic). The latest, \(latest.title), says: “\(latest.words)”\(rest)"
    }
}

/// What Siri and a shortcut ask for (`Docs/Contract.md`, *Outside the app*). Each
/// is what a tap does, returns once it is done and on the screen, and says in a
/// sentence why it wasn't.
extension Workspace {
    // MARK: Names

    /// Every notebook and whiteboard that may be offered by name, the one
    /// changed last first: none that is locked.
    func notebooksOutside(matching words: String? = nil) async -> [OutsideNotebook] {
        let all = await reader.places().map { OutsideNotebook(id: $0.id, name: $0.name, folder: LibraryStore.displayName(ofPath: LibraryPath.parent(of: $0.path))) }
        return Self.found(words, in: all, \.name)
    }

    /// One that was picked before. A locked one has no name, and one that is
    /// gone is still that one: whoever opens it is told so.
    func notebookOutside(_ id: NotebookID) -> OutsideNotebook {
        guard case .live(let path) = library.identities.resolve(id) else { return OutsideNotebook(id: id, name: "Missing notebook", folder: "") }
        if library.locks.isLocked(id) { return OutsideNotebook(id: id, name: "Locked notebook", folder: "", isLocked: true) }
        return OutsideNotebook(id: id, name: LibraryStore.displayName(ofPath: path), folder: LibraryStore.displayName(ofPath: LibraryPath.parent(of: path)))
    }

    func foldersOutside(matching words: String? = nil) async -> [OutsideFolder] {
        let all = ((try? await library.tree()) ?? []).compactMap { item in
            item.folderID.map { OutsideFolder(id: $0, name: item.name, parent: LibraryStore.displayName(ofPath: item.parentPath)) }
        }
        return Self.found(words, in: all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }, \.name)
    }

    /// Those called just that first, then those that start with it, then those
    /// that have it in them.
    private static func found<Item>(_ words: String?, in all: [Item], _ name: (Item) -> String) -> [Item] {
        guard let words = words?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return all }
        func rank(_ item: Item) -> Int? {
            let name = name(item), options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            if name.compare(words, options: options) == .orderedSame { return 0 }
            guard let range = name.range(of: words, options: options) else { return nil }
            return range.lowerBound == name.startIndex ? 1 : 2
        }
        let ranked = all.compactMap { item in rank(item).map { (item, $0) } }
        return [0, 1, 2].flatMap { n in ranked.filter { $0.1 == n }.map(\.0) }
    }

    // MARK: In front

    /// `notebook` in front, or the one that is, with its page read and on the
    /// screen: what a shortcut's next step writes on. Its owner is asked for a
    /// locked one.
    @discardableResult
    func bring(_ notebook: NotebookID?, at page: PageID? = nil) async throws(NotDone) -> OutsideNotebook {
        let (editor, brought) = try await front(notebook)
        if let page, !editor.scroll(to: page) { throw NotDone("That page is no longer in \(brought.isLocked ? "that notebook" : brought.name).") }
        await settled(editor)
        return brought
    }

    private func front(_ notebook: NotebookID?) async throws(NotDone) -> (EditorViewModel, OutsideNotebook) {
        guard await whenReady() else { throw NotDone("Your library couldn't be read. Open TuberNotes and try again.") }
        guard let id = notebook ?? activeTabID ?? app.windows.lazy.filter({ $0.phase != .background }).compactMap(\.activeTabID).first else { throw NotDone("No notebook is open. Open one first, or choose one in the shortcut.") }
        isSettingsShown = false
        _ = hushed(about: id)
        guard let editor = await self.open(id) else {
            let why = hushed(about: id)
            if case .live = library.identities.resolve(id), library.locks.isLocked(id) { throw NotDone(why == nil ? "That notebook is locked, so it didn't open." : "That notebook is locked, and it couldn't be opened.") }
            throw NotDone(why ?? "That notebook couldn't be opened. Try again.")
        }
        return (editor, notebookOutside(id))
    }

    /// What was said of `notebook`, here or in the window that has it, and no
    /// longer is: Siri says it, so the app needn't.
    private func hushed(about notebook: NotebookID) -> String? {
        let windows = [self, app.window(holding: notebook), app.front].compactMap(\.self), said = windows.lazy.compactMap(\.banner).first
        for window in windows { window.banner = nil }
        return said
    }

    /// Waits until the page is on the screen, where it is only once it has been
    /// read, as long as somebody would.
    @discardableResult
    private func settled(_ editor: EditorViewModel) async -> Bool {
        for _ in 0..<200 {
            if editor.partShown != nil { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// The same, for something that is to change it.
    private func writable(_ notebook: NotebookID?, else boards: String) async throws(NotDone) -> (EditorViewModel, OutsideNotebook) {
        let (editor, brought) = try await front(notebook)
        if editor.isReading { throw NotDone("\(brought.called) is open to read only. Turn that off to change it.") }
        if editor.isWhiteboard { throw NotDone("\(brought.called) is a whiteboard, \(boards)") }
        guard await settled(editor) else { throw NotDone("\(brought.called) didn't open in time. Try again.") }
        return (editor, brought)
    }

    // MARK: Doing

    /// A notebook like the last one made, in `folder` or at the top of the
    /// library. It isn't opened. `words` are typed on its first page.
    func makeNotebook(named name: String, in folder: FolderID?, saying words: String? = nil, isFavorite: Bool = false) async throws(NotDone) -> OutsideNotebook {
        guard await whenReady() else { throw NotDone("Your library couldn't be read. Open TuberNotes and try again.") }
        let words = words?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard words.count <= Self.mostWords, words.count(where: \.isNewline) <= Self.mostLines else {
            throw NotDone("That's too much to type on one page. Make the notebook first, then paste it.")
        }
        var place = ""
        if let folder {
            guard let found = ((try? await library.tree()) ?? []).first(where: { $0.folderID == folder }) else { throw NotDone("That folder is no longer in your library.") }
            place = found.relativePath
        }
        var made: LibraryItem?, areTyped = true
        await changingLibrary { [browser] in
            made = await browser.createNotebookWithLastSetup(named: name, in: place)
            guard let made else { return }
            if isFavorite, let identity = made.identity { try? await library.store.setFavorite(identity, true) }
            if !words.isEmpty { areTyped = await type(words, at: made.relativePath) }
        }
        guard let made, let id = made.notebookID else {
            let why = browser.refusal
            browser.refusal = nil
            throw NotDone(why ?? "The notebook couldn't be made. Try again.")
        }
        guard areTyped else { throw NotDone("\(made.name) is in your library, but the words couldn't be typed in it.") }
        return OutsideNotebook(id: id, name: made.name, folder: LibraryStore.displayName(ofPath: place))
    }

    /// What fits on the smallest page there is.
    private static let mostWords = 600
    private static let mostLines = 12

    /// Types on the first page of a notebook that is not open, as the text tool
    /// would.
    private func type(_ words: String, at path: String) async -> Bool {
        guard case .opened(let notebook) = await library.checkout(path) else { return false }
        let page = notebook.currentPageID
        notebook.windowChanged(to: [page])
        for _ in 0..<200 where notebook.state(of: page)?.content == nil { try? await Task.sleep(for: .milliseconds(10)) }
        let isTyped = (try? notebook.insertWords(words, typing: palette.typing, on: page, shown: nil)) != nil
        guard await notebook.close() == .clean else {
            await library.discard(path)
            return false
        }
        library.release(path)
        cloud.notebookClosed()
        return isTyped
    }

    func startQuickNote() async throws(NotDone) -> OutsideNotebook {
        try await bring(try await makeNotebook(named: "", in: nil).id)
    }

    /// `paper` nil is that of the page that is open.
    func addPage(_ place: EditorViewModel.NewPagePlace, on paper: DrawnPaper?, to notebook: NotebookID?) async throws(NotDone) -> OutsideNotebook {
        let (editor, brought) = try await writable(notebook, else: "and those have no pages to add.")
        let before = Set(editor.navigatorPages.map(\.id))
        await editor.addPage(place, template: paper.map { PageTemplate($0) } ?? editor.currentTemplate ?? .blank)
        guard editor.lastContentError == nil, let added = editor.navigatorPages.map(\.id).first(where: { !before.contains($0) }) else {
            editor.clearContentError()
            throw NotDone("The page couldn't be added. Try again.")
        }
        for _ in 0..<100 where editor.currentPageID != added { try? await Task.sleep(for: .milliseconds(50)) }
        await settled(editor)
        return brought
    }

    /// `stamp` nil is as it was last written.
    func stampDate(_ stamp: DateStamp?, in notebook: NotebookID?) async throws(NotDone) -> OutsideNotebook {
        let (editor, brought) = try await writable(notebook, else: "and the date goes on a page.")
        editor.insertDate(stamp ?? dateStamp)
        if editor.lastContentError != nil {
            editor.clearContentError()
            throw NotDone("The date couldn't be written. Try again.")
        }
        return brought
    }

    /// One already going in that notebook goes on.
    func startRecording(in notebook: NotebookID?) async throws(NotDone) -> OutsideNotebook {
        let (_, brought) = try await front(notebook)
        if let session = recordings.recorder.session {
            guard session.document == brought.id else { throw NotDone("Something is already being recorded in another notebook. Stop that first.") }
            return brought
        }
        guard await recordings.record(in: brought.id) else {
            throw NotDone(hushed(about: brought.id) ?? "Couldn't start recording. Try again.")
        }
        return brought
    }

    // MARK: Asking

    /// Where `topic` is on the pages already read, as the person's own search
    /// finds it. Nothing is read for it, and no locked notebook is looked in.
    func written(about topic: String) async throws(NotDone) -> WrittenAbout {
        guard await whenReady() else { throw NotDone("Your library couldn't be read. Open TuberNotes and try again.") }
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let query = FindQuery(topic) else { throw NotDone("That's too short to look for. Try a longer word.") }
        var pages: [WrittenAbout.Page] = [], unread = 0
        // The notebook changed last first, and its last page before the others.
        for place in await reader.places() {
            guard let found = await reader.find(query, in: place, .pages(most: .max)) else { continue }
            unread += found.unread
            var seen: Set<PageID> = []
            for match in found.matches.sorted(by: { $0.number > $1.number }) where seen.insert(match.page).inserted {
                pages.append(WrittenAbout.Page(
                    notebook: place.id, page: match.page, title: "\(place.name), \(place.isBoard ? "board" : "page") \(match.number.formatted())",
                    words: match.parts.map(\.line.text).joined(separator: " ")
                ))
            }
        }
        // One that was locked while this was looked for.
        return WrittenAbout(topic: topic, pages: pages.filter { library.locks.mayShow($0.notebook) }, unread: unread)
    }
}
