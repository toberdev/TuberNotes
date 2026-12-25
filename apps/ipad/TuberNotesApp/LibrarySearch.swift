import Foundation
import Observation
import TNLibrary
import TNModel
import TNRender

/// What the library's search field has found on the pages. Titles are the
/// browser's and come first; this is what is written.
///
/// What is found is added after what was there and never put before it, so a
/// row does not move from under a finger: the notebooks are looked in from
/// the one changed last, and a page read while the search is out comes at
/// the end. The words are the index's, looked through off the main actor.
@MainActor @Observable
final class LibrarySearch {
    /// One page it was found on.
    struct Result: Identifiable, Equatable {
        let match: PageMatch
        let place: LibraryReader.Place
        /// A page is found once for each kind of writing on it.
        struct ID: Hashable { let page: PageID, kind: PageLine.Kind }
        var id: ID { ID(page: match.page, kind: match.kind) }
    }

    /// The pages of one notebook past the first few, for one kind.
    struct More: Identifiable, Equatable {
        let place: LibraryReader.Place
        let kind: PageLine.Kind
        let pages: Int
        struct ID: Hashable { let notebook: NotebookID, kind: PageLine.Kind }
        var id: ID { ID(notebook: place.id, kind: kind) }
    }

    enum Row: Identifiable, Equatable {
        case result(Result)
        case more(More)
        enum ID: Hashable { case result(Result.ID), more(More.ID) }
        var id: ID {
            switch self {
            case .result(let result): .result(result.id)
            case .more(let more): .more(more.id)
            }
        }
        var kind: PageLine.Kind {
            switch self {
            case .result(let result): result.match.kind
            case .more(let more): more.kind
            }
        }
    }

    /// How many pages of one notebook are shown, of each kind, until the
    /// rest are asked for. A textbook with the word on every page would
    /// bury every notebook after it.
    static let pagesShown = 4
    /// How long the typing rests before the pages are looked through.
    private static let pause: Duration = .milliseconds(120)
    /// How often rows are added while they are being found.
    private static let beat: Duration = .milliseconds(150)

    /// The tags with it in their names, and where each is. They come with
    /// the first of the rows and none is added after, since they are over
    /// them.
    private(set) var tags: [FoundTag] = []
    struct FoundTag: Identifiable, Equatable {
        let tag: NoteTag
        let places: [TagPlace]
        var id: TagID { tag.id }
    }

    private(set) var rows: [Row] = []
    /// How many pages have it, in each kind of writing.
    private(set) var counts: [PageLine.Kind: Int] = [:]
    /// The one kind shown, or nil for everything.
    var kind: PageLine.Kind?
    /// How many pages the search could not look at, because nobody has read
    /// them yet.
    private(set) var unread = 0
    /// Every page read so far has been looked at.
    private(set) var isDone = false
    /// What `rows` answers, and nil for a search too short to be made.
    private(set) var query: FindQuery?

    @ObservationIgnored private let reader: LibraryReader
    @ObservationIgnored private let ahead: ReadAhead
    @ObservationIgnored private let tagsNow: @MainActor () -> LibraryTags
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var asked: FindQuery?
    @ObservationIgnored private var text = ""
    @ObservationIgnored private var expanded: Set<More.ID> = []
    /// Whether a notebook is over the library, where nobody sees a row come.
    @ObservationIgnored private let isCovered: @MainActor () -> Bool

    init(
        reader: LibraryReader, ahead: ReadAhead, tags: @escaping @MainActor () -> LibraryTags = { LibraryTags() },
        isCovered: @escaping @MainActor () -> Bool = { false }
    ) {
        self.reader = reader
        self.ahead = ahead
        tagsNow = tags
        self.isCovered = isCovered
    }

    /// The rows of the kind chosen, in the order they were found.
    var shown: [Row] { kind.map { kind in rows.filter { $0.kind == kind } } ?? rows }
    /// The kinds there are to choose from, when there is a choice.
    var kinds: [PageLine.Kind] {
        let found = PageLine.Kind.allCases.filter { counts[$0, default: 0] > 0 }
        return found.count > 1 ? found : []
    }

    /// Looks for `text`. What was found for the last one stays until the
    /// first of this one is in, so typing does not blink.
    func look(for text: String) {
        let query = FindQuery(text)
        // The same words with a space after them are the same search, and
        // it goes on.
        guard query != asked else { return }
        self.text = text
        asked = query
        looking?.cancel()
        looking = nil
        guard let query else { return clear() }
        isDone = false
        looking = Task {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            await run(query, tagged: text)
        }
    }

    /// `notebooks` are locked: what was found in one goes at once, and the
    /// search is made again without it.
    func putAway(_ notebooks: Set<NotebookID>) {
        let has = tags.contains { $0.places.contains { notebooks.contains($0.document.id) } } || rows.contains { row in
            switch row {
            case .result(let result): notebooks.contains(result.place.id)
            case .more(let more): notebooks.contains(more.place.id)
            }
        }
        // One still looking may be about to find some.
        guard has || (asked != nil && !isDone) else { return }
        looking?.cancel()
        clear()
        asked = nil
        look(for: text)
    }

    private func clear() {
        rows = []
        tags = []
        counts = [:]
        unread = 0
        kind = nil
        query = nil
        expanded = []
        isDone = false
    }

    private func run(_ query: FindQuery, tagged text: String) async {
        let tags = await tags(named: text)
        guard !Task.isCancelled else { return }
        var found: [Row] = [], pages: [PageLine.Kind: Int] = [:], unread: [NotebookID: Int] = [:]
        var isFirst = true
        func show() {
            if isFirst {
                self.query = query
                self.tags = tags
                expanded = []
                rows = found
                isFirst = false
            } else {
                rows += found
            }
            found = []
            counts = pages
            if let kind, counts[kind, default: 0] == 0 { self.kind = nil }
            self.unread = unread.values.reduce(0, +)
        }
        let start = ahead.reads
        let places = await reader.places()
        var shown = ContinuousClock.now
        for place in places {
            guard let matches = await reader.find(query, in: place, .pages(most: Self.pagesShown)) else { continue }
            guard !Task.isCancelled else { return }
            unread[place.id] = matches.unread
            pages.merge(matches.pages, uniquingKeysWith: +)
            found += rows(of: matches, in: place)
            if !found.isEmpty, shown.duration(to: .now) > Self.beat {
                show()
                shown = .now
            }
        }
        guard !Task.isCancelled else { return }
        show()
        // What was written since its page was read.
        for place in places where unread[place.id, default: 0] > 0 {
            await reader.readChanges(in: place)
            guard !Task.isCancelled else { return }
            await add(query, in: place, to: &unread)
        }
        isDone = true
        // And what is read from here on, for as long as the search is out.
        var seen = start
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if isCovered() { continue }
            let reads = ahead.reads
            for place in places where reads[place.id] != seen[place.id] {
                guard !Task.isCancelled else { return }
                await add(query, in: place, to: &unread)
            }
            seen = reads
        }
    }

    /// The tags with `text` in their names that are on a page, those it
    /// starts first.
    private func tags(named text: String) async -> [FoundTag] {
        guard let key = TagName.clean(text).map(TagName.key) else { return [] }
        let library = tagsNow(), named = library.all.filter { $0.key.contains(key) }
        guard !named.isEmpty else { return [] }
        let places = await reader.tagged(in: library)
        return (named.filter { $0.key.hasPrefix(key) } + named.filter { !$0.key.hasPrefix(key) }).compactMap { tag in
            places[tag.key].map { FoundTag(tag: tag, places: $0) }
        }
    }

    private func rows(of matches: NotebookMatches, in place: LibraryReader.Place) -> [Row] {
        var rows = matches.matches.map { Row.result(Result(match: $0, place: place)) }
        for kind in PageLine.Kind.allCases {
            let hidden = matches.pages[kind, default: 0] - matches.matches.count { $0.kind == kind }
            if hidden > 0 { rows.append(.more(More(place: place, kind: kind, pages: hidden))) }
        }
        return rows
    }

    /// The pages of `place` that have it now and did not, after the rest.
    private func add(_ query: FindQuery, in place: LibraryReader.Place, to unread: inout [NotebookID: Int]) async {
        guard let matches = await reader.find(query, in: place, .pages(most: .max)), !Task.isCancelled else { return }
        unread[place.id] = matches.unread
        self.unread = unread.values.reduce(0, +)
        var known: Set<Result.ID> = [], shown: [PageLine.Kind: Int] = [:], hidden: [PageLine.Kind: Int] = [:]
        for row in rows {
            switch row {
            case .result(let result) where result.place.id == place.id:
                known.insert(result.id)
                shown[result.match.kind, default: 0] += 1
            case .more(let more) where more.place.id == place.id: hidden[more.kind] = more.pages
            default: break
            }
        }
        for kind in PageLine.Kind.allCases {
            let all = matches.matches.filter { $0.kind == kind }
            let new = all.filter { !known.contains(Result.ID(page: $0.page, kind: kind)) }
            let had = shown[kind, default: 0] + hidden[kind, default: 0]
            guard all.count > had else { continue }
            counts[kind, default: 0] += all.count - had
            if hidden[kind] != nil, let n = rows.firstIndex(where: { $0.id == .more(More.ID(notebook: place.id, kind: kind)) }) {
                rows[n] = .more(More(place: place, kind: kind, pages: all.count - shown[kind, default: 0]))
            } else {
                let room = expanded.contains(More.ID(notebook: place.id, kind: kind)) ? Int.max : max(0, Self.pagesShown - shown[kind, default: 0])
                rows += new.prefix(room).map { .result(Result(match: $0, place: place)) }
                if new.count > room { rows.append(.more(More(place: place, kind: kind, pages: new.count - room))) }
            }
        }
    }

    /// The rest of a notebook's pages, where the row that offered them was.
    func expand(_ more: More) async {
        guard let query, let matches = await reader.find(query, in: more.place, .pages(most: .max)), query == self.query,
              let n = rows.firstIndex(where: { $0.id == .more(more.id) })
        else { return }
        expanded.insert(more.id)
        let known = Set(rows.compactMap { row in if case .result(let result) = row { result.id } else { nil } })
        rows.replaceSubrange(n...n, with: matches.matches.filter { $0.kind == more.kind && !known.contains(Result.ID(page: $0.page, kind: $0.kind)) }.map {
            .result(Result(match: $0, place: more.place))
        })
    }
}
