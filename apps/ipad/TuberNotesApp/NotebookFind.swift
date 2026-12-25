import Foundation
import Observation
import TNEditor
import TNLibrary
import TNModel
import TNRender

/// Find, in the notebook in front: what is looked for, the places it is, and
/// the one being shown. One for the window, since one panel is up at a time;
/// it stays with the notebook it was opened in and goes with it.
///
/// The words are the index's, the same the library's search looks through.
/// What was written since the notebook opened is read first, so Find never
/// misses the page just written, and pages read while it is up join the rest
/// where they belong without moving the one being shown.
@MainActor @Observable
final class NotebookFind {
    /// The notebook it is up over, or nil while it is put away.
    private(set) var notebook: NotebookID?
    var text = "" { didSet { if text != oldValue { look() } } }
    private(set) var matches: [PageMatch] = []
    /// Which of `matches` was gone to last.
    private(set) var current: Int?
    /// How many of the notebook's pages have not been read, so were not
    /// looked at.
    private(set) var unread = 0
    /// Whether `matches` answers what is typed, with every page read so far
    /// looked at.
    private(set) var isDone = false
    /// Too little is typed to look for.
    var isEmpty: Bool { FindQuery(text) == nil }
    /// Asks the field for the keyboard, counted up: ⌘F with the panel up.
    private(set) var asks = 0

    @ObservationIgnored private let reader: LibraryReader
    @ObservationIgnored private let ahead: ReadAhead
    @ObservationIgnored private var place: LibraryReader.Place?
    @ObservationIgnored private weak var editor: EditorViewModel?
    @ObservationIgnored private var asked: FindQuery?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var going: Task<Void, Never>?

    private static let pause: Duration = .milliseconds(150)

    init(reader: LibraryReader, ahead: ReadAhead) {
        self.reader = reader
        self.ahead = ahead
    }

    /// Up over `place`, open in `editor`, with what was last looked for in it.
    func open(_ place: LibraryReader.Place, in editor: EditorViewModel) {
        asks += 1
        guard notebook != place.id else { return }
        if self.place?.id != place.id { text = "" }
        notebook = place.id
        self.place = place
        self.editor = editor
        asked = nil
        look()
    }

    /// Put away. What was looked for is kept for the next time in this
    /// notebook.
    func close() {
        notebook = nil
        looking?.cancel()
        going?.cancel()
        looking = nil
        asked = nil
        matches = []
        current = nil
        unread = 0
        isDone = false
    }

    func next() { step(1) }
    func previous() { step(-1) }
    /// The place being shown, shown again.
    func again() {
        guard !matches.isEmpty else { return }
        go(to: current ?? nearest())
    }

    private func step(_ way: Int) {
        guard !matches.isEmpty else { return }
        go(to: current.map { ($0 + way + matches.count) % matches.count } ?? nearest())
    }

    /// The first place on the page in front or after it, and the first of
    /// all past the last.
    private func nearest() -> Int {
        let page = (editor?.currentPageIndex ?? 0) + 1
        return matches.firstIndex { $0.number >= page } ?? 0
    }

    private func go(to index: Int) {
        guard let place else { return }
        current = index
        let match = matches[index]
        going?.cancel()
        going = Task { [reader, weak editor] in
            let regions = await reader.regions(of: match, in: place)
            guard !Task.isCancelled else { return }
            editor?.show(regions, on: match.page)
        }
    }

    // MARK: Looking

    private func look() {
        guard notebook != nil, let place else { return }
        let query = FindQuery(text)
        guard query != asked else { return }
        asked = query
        looking?.cancel()
        going?.cancel()
        guard let query else {
            matches = []
            current = nil
            unread = 0
            isDone = false
            return
        }
        isDone = false
        looking = Task {
            try? await Task.sleep(for: Self.pause)
            guard !Task.isCancelled else { return }
            await run(query, in: place)
        }
    }

    private func run(_ query: FindQuery, in place: LibraryReader.Place) async {
        guard let first = await reader.find(query, in: place, .places), !Task.isCancelled else { return }
        take(first, isFirst: true)
        await reader.readChanges(in: place)
        guard !Task.isCancelled, let changed = await reader.find(query, in: place, .places), !Task.isCancelled else { return }
        take(changed)
        isDone = true
        if current == nil, !matches.isEmpty { go(to: nearest()) }
        // And the pages read from here on, while it is up.
        var seen = ahead.reads[place.id]
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let reads = ahead.reads[place.id]
            guard reads != seen, !Task.isCancelled else { continue }
            seen = reads
            guard let more = await reader.find(query, in: place, .places), !Task.isCancelled else { return }
            take(more)
        }
    }

    /// `found` in place of what there was. The place being shown stays the
    /// one being shown, wherever it now is among them.
    private func take(_ found: NotebookMatches, isFirst: Bool = false) {
        let shown = isFirst ? nil : current.map { matches[$0].id }
        matches = found.matches
        unread = found.unread
        current = shown.flatMap { id in matches.firstIndex { $0.id == id } }
        if isFirst, !matches.isEmpty { go(to: nearest()) }
    }
}
