import CoreGraphics
import Foundation
import TNAssistant
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNRender

/// The library as the assistant's tools read it: which notebooks there are,
/// the words on their pages, where words are, and what a page looks like. A
/// notebook open in a tab is read from its editor, so ink not saved yet is
/// there, and any other is read from the space with no checkout. It reads
/// what it is asked to: how far the assistant may look, and what the person
/// keeps from it, is the toolbox's to hold.
///
/// Of a locked notebook it reads nothing, nor says that there is one, but to
/// someone inside it while it is open: `asker`, the notebook they are in
/// (`Docs/Contract.md`, *Locked notebooks*).
@MainActor
final class LibraryReader {
    /// A notebook or a whiteboard in the library and not in the trash.
    struct Entry: Sendable, Equatable, Identifiable {
        let id: NotebookID
        let name: String
        /// The path of the folder it is in; empty at the top.
        let folder: String
        /// Its pages, or its boards.
        let pageCount: Int
        let modified: Date
        let isBoard: Bool

        /// "page", or "board" in a whiteboard.
        var word: String { isBoard ? "board" : "page" }
        /// "1 page", "3 boards".
        var count: String { "\(pageCount) \(word)\(pageCount == 1 ? "" : "s")" }
    }

    typealias Line = PageLine

    /// One page's words, in reading order.
    struct PageText: Sendable, Equatable {
        let page: PageID
        /// From 1, as the person counts.
        let number: Int
        let lines: [Line]

        var text: String { lines.map(\.text).joined(separator: "\n") }
    }

    /// A few lines that answer a search, and the part of the page they are on.
    struct Hit: Sendable, Equatable {
        let notebook: NotebookID
        let name: String
        let page: PageID
        let number: Int
        let passage: String
        let region: PageRect
    }

    struct SearchResult: Sendable, Equatable {
        /// Best first.
        let hits: [Hit]
        /// False when some page was not read in time, or does not read, so
        /// what is not here may still be somewhere.
        let isComplete: Bool
    }

    /// A page, or part of one, drawn for a model to look at, and how its
    /// pixels map to the page.
    struct Picture: Sendable {
        let png: Data
        let width: Int
        let height: Int
        let page: PageID
        let geometry: PageGeometry
        let origin: PagePoint
        /// Pixels a point.
        let scale: Double
    }

    /// Why nothing was read, in words the model is told.
    enum Fault: Error, Equatable, CustomStringConvertible {
        case noNotebook
        case noPage(notebook: String, count: Int, asked: ClosedRange<Int>, isBoard: Bool = false)
        case unreadableNotebook(String)
        case unreadablePage(notebook: String, number: Int, isBoard: Bool = false)

        var description: String {
            switch self {
            case .noNotebook: "That notebook isn't in the library."
            case .noPage(let name, let count, let asked, let isBoard):
                "\(name) has \(count) \(isBoard ? "board" : "page")\(count == 1 ? "" : "s"), so there is no \(isBoard ? "board" : "page") \(asked.lowerBound)."
            case .unreadableNotebook(let name): "\(name) can't be read."
            case .unreadablePage(let name, let number, let isBoard): "\(isBoard ? "Board" : "Page") \(number) of \(name) can't be read."
            }
        }
    }

    private let library: Library
    private let editor: @MainActor (NotebookID) -> EditorViewModel?
    private let index: PageIndex
    private var reader: PageReader
    /// How many pages each closed notebook has, as of the save it was
    /// counted at. Owner: this object. Bound: one number a notebook in the
    /// library. Evictor: `notebooks()`, for each one it no longer finds.
    private var counted: [NotebookID: (mark: UInt64, pages: Int)] = [:]
    /// Each closed notebook's index as of the save it was read at, with no
    /// pages in one that has no tags. Owner: this object. Bound: one index a
    /// notebook in the library. Evictor: `tagged`, for each one it no longer
    /// finds.
    private var tagIndexes: [NotebookID: (mark: UInt64, index: NotebookIndex)] = [:]
    /// Each closed notebook's tasks as of the save they were read at. Owner:
    /// this object. Bound: a line or so for each task in the library. Evictor:
    /// `tasks`, for each notebook it no longer finds.
    private var taskLists: [NotebookID: (mark: UInt64, tasks: [HomeTask])] = [:]

    /// `editor` gives the editor of a notebook open in a tab, and nil for
    /// any other. `reader` is another way to read a page, for a test.
    init(
        library: Library, reader: PageReader? = nil, languages: [Locale.Language] = ReadingOptions().readLanguages,
        editor: @escaping @MainActor (NotebookID) -> EditorViewModel?
    ) {
        self.library = library
        self.editor = editor
        let reader = reader ?? Self.pageReader(for: languages)
        self.reader = reader
        index = PageIndex(space: library.store.space, reader: reader)
    }

    /// What reads a page for a person who writes `languages`.
    private static func pageReader(for languages: [Locale.Language]) -> PageReader {
        PageReader(recognizer: TextRecognizer(languages: languages), pdf: PDFWords(), strokes: StrokeReader(languages: languages), languages: languages)
    }

    /// Reads `languages` from now on. Every page read in others is read
    /// again, and found by what it said until then.
    func read(in languages: [Locale.Language]) async {
        reader = Self.pageReader(for: languages)
        await index.read(with: reader)
    }

    /// What `ink` says, a selection's, a line at a time; nil when it does not
    /// read.
    func lines(writtenIn ink: Ink, onBoard isBoard: Bool) async -> [WrittenLine]? {
        try? await reader.lines(writtenIn: ink, onBoard: isBoard)
    }

    /// What is typed and written in a table, a row after another; nil when it
    /// does not read.
    func words(of table: Layer, _ ink: Ink) async -> [[String]]? { try? await reader.words(of: table, ink) }

    // MARK: Which notebooks

    /// Every notebook and whiteboard, in the library's order.
    func notebooks(for asker: NotebookID? = nil) async -> [Entry] {
        var entries: [Entry] = []
        for (id, item) in await items(for: asker) {
            let isBoard = item.document == .whiteboard
            if let editor = editor(id) {
                entries.append(Entry(id: id, name: item.name, folder: item.parentPath, pageCount: editor.pageCount, modified: item.modifiedAt, isBoard: isBoard))
                continue
            }
            if counted[id]?.mark != item.mark {
                // One that does not read has no pages to offer.
                let pages = try? await ReadableNotebook.closed(id, isBoard: isBoard, in: library.store.space).pages().count
                counted[id] = (item.mark, pages ?? 0)
            }
            entries.append(Entry(
                id: id, name: item.name, folder: item.parentPath, pageCount: counted[id]?.pages ?? 0, modified: item.modifiedAt, isBoard: isBoard
            ))
        }
        let present = Set(entries.map(\.id))
        counted = counted.filter { present.contains($0.key) }
        return entries
    }

    /// The live notebooks and whiteboards, in the library's order. Two entries
    /// that name one notebook are the first of them.
    private func items(for asker: NotebookID?) async -> [(id: NotebookID, item: TNLibrary.LibraryItem)] {
        var seen: Set<NotebookID> = []
        return ((try? await library.tree()) ?? []).compactMap { item in
            guard let id = item.notebookID, library.locks.mayRead(id, from: asker), seen.insert(id).inserted else { return nil }
            return (id, item)
        }
    }

    private func named(_ notebook: NotebookID, for asker: NotebookID?) async throws(Fault) -> (name: String, isBoard: Bool) {
        guard let found = await items(for: asker).first(where: { $0.id == notebook }) else { throw .noNotebook }
        return (found.item.name, found.item.document == .whiteboard)
    }

    // MARK: Words

    /// The words on `pages`, counted from 1, as far as the notebook goes.
    /// Each is read if it was not already. Throws a `Fault` for a range that
    /// starts past the last page, and for a page that does not read.
    func text(of notebook: NotebookID, pages: ClosedRange<Int>, for asker: NotebookID? = nil) async throws -> [PageText] {
        let (name, isBoard) = try await named(notebook, for: asker)
        // What is typed so far is what the person means by the page, as it
        // is for a picture of it.
        editor(notebook)?.commitTextEditing()
        let source = readable(notebook, isBoard: isBoard, for: asker)
        guard let all = try? await source.pages() else { throw Fault.unreadableNotebook(name) }
        guard pages.lowerBound >= 1, pages.lowerBound <= all.count else {
            throw Fault.noPage(notebook: name, count: all.count, asked: pages, isBoard: isBoard)
        }
        var texts: [PageText] = []
        for number in pages.lowerBound...min(pages.upperBound, all.count) {
            let page = all[number - 1]
            do {
                texts.append(PageText(page: page.record.id, number: number, lines: try await index.lines(on: page, of: source)))
            } catch {
                try Task.checkCancellation()
                throw Fault.unreadablePage(notebook: name, number: number, isBoard: isBoard)
            }
        }
        return texts
    }

    /// The passages in `notebooks` with the words of `query`. A notebook not
    /// in the library, or in the trash, is not searched. Pages not read yet
    /// are read for up to six seconds.
    func search(_ query: String, in notebooks: [NotebookID], for asker: NotebookID? = nil) async -> SearchResult {
        let items = Dictionary(await items(for: asker).map { ($0.id, $0.item) }, uniquingKeysWith: { first, _ in first })
        let found = await index.search(query, in: notebooks.compactMap { id in items[id].map { readable(id, isBoard: $0.document == .whiteboard, for: asker) } })
        return SearchResult(
            hits: found.hits.map { hit in
                Hit(
                    notebook: hit.notebook, name: items[hit.notebook]?.name ?? "", page: hit.page, number: hit.number,
                    passage: hit.passage, region: hit.region
                )
            },
            isComplete: found.isComplete
        )
    }

    // MARK: The person's own search

    /// A notebook or a whiteboard a person's search looks in.
    struct Place: Sendable, Equatable, Identifiable {
        let id: NotebookID
        let name: String
        let path: String
        let isBoard: Bool
        let modified: Date
        /// `LibraryItem.mark`.
        let mark: UInt64
        /// Looked in by someone who is in it, and so read while it is locked
        /// and open.
        var isAskers = false
    }

    /// Everything in the library a person's search covers, the one changed
    /// last first: every notebook and whiteboard not in the trash, and one
    /// kept from the assistant too, since that is about the assistant.
    func places(for asker: NotebookID? = nil) async -> [Place] {
        var seen: Set<NotebookID> = []
        return ((try? await library.tree()) ?? []).compactMap { item in
            guard let id = item.notebookID, library.locks.mayRead(id, from: asker), seen.insert(id).inserted else { return nil }
            return Place(
                id: id, name: item.name, path: item.relativePath, isBoard: item.document == .whiteboard, modified: item.modifiedAt, mark: item.mark, isAskers: id == asker
            )
        }.sorted { ($1.modified, $0.name) < ($0.modified, $1.name) }
    }

    /// Where `query` is on the pages of `place` already read.
    func find(_ query: FindQuery, in place: Place, _ extent: PageIndex.Extent) async -> NotebookMatches? {
        await index.find(query, in: readable(place), extent)
    }

    /// Reads the pages of an open notebook changed since it was opened and
    /// not read since, so that what was just written is found. Nothing for
    /// a closed one.
    func readChanges(in place: Place) async {
        guard editor(place.id) != nil else { return }
        await index.read(readable(place), where: { $0.version != 0 })
    }

    /// Where `match` is on its page, exactly.
    func regions(of match: PageMatch, in place: Place) async -> [PageRect] {
        await index.regions(of: match, in: readable(place))
    }

    // MARK: Tags

    /// Everywhere `tag` is, the page changed last first: every page of every
    /// notebook and board not in the trash, by what the library calls its
    /// tags. One tagged page is found by its notebook's index alone, which is
    /// read again only when the notebook was saved since.
    func places(of tag: NoteTag, in tags: LibraryTags, for asker: NotebookID? = nil) async -> [TagPlace] {
        await tagged(in: tags, for: asker)[tag.key] ?? []
    }

    /// The keys of the tags that are on pages of locked notebooks and nowhere
    /// else, which are no more to be offered elsewhere than the pages are.
    func tagsBehindLocks(in tags: LibraryTags) async -> Set<String> {
        guard library.locks.hasLocked, !tags.all.isEmpty else { return [] }
        var behind: Set<String> = []
        for item in (try? await library.tree()) ?? [] {
            guard let id = item.notebookID, library.locks.isLocked(id) else { continue }
            var index = editor(id)?.index
            if index == nil {
                let space = library.store.space
                let store: any PackageStoring = item.document == .whiteboard ? WhiteboardPackage(space: space, whiteboardID: id) : NotebookStore(space: space, notebookID: id)
                index = try? await store.load().index
            }
            guard let index else { continue }
            behind.formUnion(index.pages.flatMap { tags.tags(for: index.tags[$0.id]).map(\.key) })
        }
        guard !behind.isEmpty else { return [] }
        return behind.subtracting(await tagged(in: tags).keys)
    }

    /// Every tag's places, by the tag's key.
    func tagged(in tags: LibraryTags, for asker: NotebookID? = nil) async -> [String: [TagPlace]] {
        let places = await places(for: asker)
        var found: [String: [TagPlace]] = [:]
        for place in places {
            guard !Task.isCancelled else { return [:] }
            let index: NotebookIndex
            if let editor = editor(place.id) {
                index = editor.index
            } else if let held = tagIndexes[place.id], held.mark == place.mark {
                index = held.index
            } else {
                let space = library.store.space
                let store: any PackageStoring = place.isBoard ? WhiteboardPackage(space: space, whiteboardID: place.id) : NotebookStore(space: space, notebookID: place.id)
                guard let read = try? await store.load().index else { continue }
                // Only one with tags is worth keeping whole.
                index = read.tags.pages.isEmpty ? read.withPages([]) : read
                tagIndexes[place.id] = (place.mark, index)
            }
            guard !index.tags.pages.isEmpty else { continue }
            for (offset, page) in index.pages.enumerated() {
                let own = tags.tags(for: index.tags[page.id])
                guard !own.isEmpty else { continue }
                let title = index.bookmarks.first { $0.page == page.id }?.title ?? ""
                let line = title.isEmpty ? await self.index.heading(of: page.id, in: place.id) : title
                let made = TagPlace(
                    document: place, page: page.id, order: offset + 1, title: line ?? place.name,
                    isPDF: page.paper.asset?.format == .pdf
                )
                for tag in own { found[tag.key, default: []].append(made) }
            }
        }
        let present = Set(places.map(\.id))
        tagIndexes = tagIndexes.filter { present.contains($0.key) }
        return found
    }

    // MARK: Tasks

    /// Every task on a page or a board outside the trash, a notebook at a
    /// time, the one changed last first, and each in the order of its pages.
    /// A notebook is read again only when it was saved since; an open one is
    /// as it is on screen.
    func tasks() async -> [HomeTasks.Group] {
        let places = await places()
        var groups: [HomeTasks.Group] = []
        for place in places {
            guard !Task.isCancelled else { return [] }
            if let tasks = await tasks(in: place), !tasks.isEmpty { groups.append(HomeTasks.Group(place: place, tasks: tasks)) }
        }
        let present = Set(places.map(\.id))
        taskLists = taskLists.filter { present.contains($0.key) }
        return groups
    }

    /// Those of one notebook, and nil when it does not read.
    func tasks(in place: Place) async -> [HomeTask]? {
        let editor = editor(place.id), space = library.store.space
        if editor == nil, let held = taskLists[place.id], held.mark == place.mark { return held.tasks }
        guard var found = try? await space.listedTasks(of: place.id) else { return nil }
        let index: NotebookIndex
        if let editor {
            found = editor.listedTasks(saved: found)
            index = editor.index
        } else if found.isEmpty {
            taskLists[place.id] = (place.mark, [])
            return []
        } else {
            let store: any PackageStoring = place.isBoard ? WhiteboardPackage(space: space, whiteboardID: place.id) : NotebookStore(space: space, notebookID: place.id)
            guard let read = try? await store.load().index else { return nil }
            index = read
        }
        let tasks = Self.tasks(found, in: place, index)
        if editor == nil { taskLists[place.id] = (place.mark, tasks) }
        return tasks
    }

    private static func tasks(_ found: [PageID: [ListedTask]], in place: Place, _ index: NotebookIndex) -> [HomeTask] {
        let sections = index.sections
        return index.pages.enumerated().flatMap { offset, page -> [HomeTask] in
            guard let own = found[page.id] else { return [] }
            let name = index.bookmarks.first { $0.page == page.id }?.title ?? sections.last { $0.first <= offset && offset <= $0.last }?.tab.name
            return own.map { HomeTask(place: place, task: $0, number: offset + 1, part: name.flatMap { $0.isEmpty ? nil : $0 }) }
        }
    }

    /// The writing of a task made of handwriting, on one line and nothing
    /// behind it.
    func writing(of tasks: [HomeTask], letter: CGFloat, tallest: CGFloat, widest: CGFloat, density: CGFloat, appearance: PageAppearance) async -> [HomeTask.ID: TaskWriting] {
        guard let first = tasks.first, let page = await readable(first.place).content(first.task.page)?.read else { return [:] }
        return await Task.detached(priority: .userInitiated) {
            var drawn: [HomeTask.ID: TaskWriting] = [:]
            for one in tasks {
                guard !Task.isCancelled, case .written(let task) = one.task.words else { continue }
                let ink = [page.ink] + page.layers.compactMap { $0.sticky?.tucked }
                let words = ink.lazy.map { $0.strokes(of: task.id).filter { $0.task?.part == .word } }.first { !$0.isEmpty } ?? []
                guard let picture = Renderer.writing(of: words, letter: letter, tallest: tallest, widest: widest, density: density, appearance: appearance) else { continue }
                drawn[one.id] = TaskWriting(image: picture.image, size: picture.size)
            }
            return drawn
        }.value
    }

    /// Where a task is on its page now.
    func region(of task: HomeTask) async -> PageRect? {
        guard let page = await readable(task.place).content(task.task.page)?.read else { return nil }
        return task.task.region(in: page.ink, page.layers)
    }

    /// How many pages `place` has and how many of them are read.
    /// What is already read on its pages (`PageIndex.wordsRead`).
    func wordsRead(in place: Place) async -> [(page: PageID, number: Int, lines: [String])]? { await index.wordsRead(in: readable(place)) }

    func count(of place: Place) async -> (pages: Int, read: Int)? { await index.count(of: readable(place)) }

    /// Reads the pages of `place` not read yet, asking `rest` before each,
    /// and stops when it throws or the task is cancelled. False when any
    /// were left.
    func readAhead(in place: Place, resting rest: @escaping @Sendable () async throws -> Void) async -> Bool {
        await index.read(readable(place), resting: rest)
    }

    /// The page `match` is on, small.
    func thumbnail(of match: PageMatch, in place: Place, appearance: PageAppearance) async -> CGImage? {
        await index.thumbnail(of: match, in: readable(place), appearance: appearance)
    }

    /// The person's own writing on the line `match` is on, `scale` pixels a
    /// point, and what part of the page it shows. Nil for a line that is not
    /// handwriting.
    func writing(of match: PageMatch, in place: Place, scale: CGFloat, appearance: PageAppearance) async -> (image: CGImage, region: PageRect)? {
        await index.writing(of: match, in: readable(place), scale: scale, appearance: appearance)
    }

    /// Lets go of the words held in memory, for a memory warning. They are
    /// on disk.
    func purge() async { await index.purge() }

    private func readable(_ place: Place) -> ReadableNotebook { readable(place.id, isBoard: place.isBoard, for: place.isAskers ? place.id : nil) }

    /// One that may not be read reads as one with no pages.
    private func readable(_ notebook: NotebookID, isBoard: Bool = false, for asker: NotebookID?) -> ReadableNotebook {
        guard library.locks.mayRead(notebook, from: asker) else {
            return ReadableNotebook(id: notebook, session: nil, assets: NotebookStore(space: library.store.space, notebookID: notebook), pages: { [] }, content: { _ in nil })
        }
        guard let editor = editor(notebook) else { return .closed(notebook, isBoard: isBoard, in: library.store.space) }
        return ReadableNotebook(
            id: notebook, session: editor.session, assets: editor.readableAssets,
            pages: { await editor.readablePages.map { ReadablePage(record: $0.record, version: $0.version) } },
            content: { await editor.content(of: $0) }
        )
    }

    // MARK: Pictures

    /// Whether board `number` of a whiteboard reads and has nothing on it.
    func isEmpty(board number: Int, of whiteboard: NotebookID, for asker: NotebookID? = nil) async -> Bool {
        let source = readable(whiteboard, isBoard: true, for: asker)
        guard let pages = try? await source.pages(), pages.indices.contains(number - 1), await source.content(pages[number - 1].record.id) != nil else { return false }
        return await source.occupied(of: pages[number - 1].record.id) == nil
    }

    /// Page `number`, from 1, or the part of it in `region`, at the size a
    /// provider with `limits` reads as it is: the size a question's own
    /// picture has (`AskTab.Picture.frame`). A region is taken as far as the
    /// page goes. All of a board is what is on it. Nil for no such notebook or
    /// page, a region off the page, a board with nothing on it, and a page
    /// that does not read.
    func picture(of notebook: NotebookID, page number: Int, region: PageRect?, in limits: ImageLimits, for asker: NotebookID? = nil) async -> Picture? {
        guard let isBoard = (try? await named(notebook, for: asker))?.isBoard else { return nil }
        let source = readable(notebook, isBoard: isBoard, for: asker)
        guard let pages = try? await source.pages(), pages.indices.contains(number - 1) else { return nil }
        let record = pages[number - 1].record
        let geometry = record.geometry
        var part: PageRect?
        if let region {
            guard let onPage = region.within(geometry) else { return nil }
            part = onPage
        } else if geometry.isBoard {
            guard let occupied = await source.occupied(of: record.id) else { return nil }
            part = occupied
        }
        let size = part.map { limits.largest(forRegionWidth: $0.width, height: $0.height) }
            ?? limits.largest(forPageWidth: geometry.width, height: geometry.height)
        let png: Data?
        if let editor = editor(notebook) {
            png = await editor.picture(of: record.id, region: part, width: size.width, height: size.height)
        } else {
            png = await source.picture(of: record, region: part, width: size.width, height: size.height)
        }
        guard let png else { return nil }
        return Picture(
            png: png, width: size.width, height: size.height, page: record.id, geometry: geometry,
            origin: PagePoint(x: part?.x ?? 0, y: part?.y ?? 0), scale: Double(size.width) / (part?.width ?? geometry.width)
        )
    }
}

/// A page a tag is on.
struct TagPlace: Sendable, Equatable, Identifiable {
    let document: LibraryReader.Place
    let page: PageID
    /// Its number, from 1.
    let order: Int
    /// What it is called: its bookmark or its board's name, the first line on
    /// it, or its notebook's name.
    let title: String
    let isPDF: Bool

    var id: PageID { page }
    var number: String { "\(document.isBoard ? "board" : "page") \(order.formatted())" }
    var symbol: Icon { document.isBoard ? .whiteboard : isPDF ? .pdf : .page }
}

extension PageRect {
    /// As much of the rect as is on a page or a board of `geometry`, or nil
    /// for none.
    fileprivate func within(_ geometry: PageGeometry) -> PageRect? {
        guard isValid else { return nil }
        let edge = geometry.rect, left = max(edge.minX, x), top = max(edge.minY, y)
        let part = PageRect(x: left, y: top, width: min(edge.maxX, x + width) - left, height: min(edge.maxY, y + height) - top)
        return part.isValid ? part : nil
    }
}
