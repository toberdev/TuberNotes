import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// A page whose words can be read, as its notebook has it now.
package struct ReadablePage: Sendable {
    package let record: PageRecord
    /// The open notebook's content version of the page: 0 for one that is
    /// as it was saved, which every page of a closed notebook is.
    package let version: UInt64

    package init(record: PageRecord, version: UInt64) {
        self.record = record
        self.version = version
    }
}

/// A notebook as its words are read from it: a closed one from what is
/// saved, an open one from its editor, so the ink not saved yet is read too.
package struct ReadableNotebook: Sendable {
    package let id: NotebookID
    /// Which opening of the notebook this is, for a page's version to be a
    /// version of; nil for a closed one.
    let session: UUID?
    let assets: any AssetReading
    /// The reader's own renderer, so a page is never drawn to be read on the
    /// one the canvas is waiting on. One for the notebook, so a PDF or a
    /// photo its pages share is decoded once.
    let renderer: Renderer
    package let pages: @Sendable () async throws -> [ReadablePage]
    package let content: @Sendable (PageID) async -> PageRevision?

    package init(
        id: NotebookID, session: UUID?, assets: any AssetReading,
        pages: @escaping @Sendable () async throws -> [ReadablePage],
        content: @escaping @Sendable (PageID) async -> PageRevision?
    ) {
        self.id = id
        self.session = session
        self.assets = assets
        renderer = Renderer(assets: assets)
        self.pages = pages
        self.content = content
    }

    /// A page as a PNG of `width` by `height` pixels, or the part of it in
    /// `region` (`Renderer.snapshot`). Nil when the page does not read.
    package func picture(of page: PageRecord, region: PageRect?, width: Int, height: Int) async -> Data? {
        guard let content = await content(page.id) else { return nil }
        if let ground = page.boardGround {
            guard let part = region ?? Renderer.occupied(content.layers, content.ink) else { return nil }
            return await renderer.boardSnapshot(of: part, ground: ground, layers: content.layers, ink: content.ink, width: width, height: height)
        }
        return await renderer.snapshot(
            geometry: page.geometry, paper: page.paper, layers: content.layers, ink: content.ink, beside: content.beside,
            region: region, width: width, height: height
        )
    }

    /// The part of a board that has something on it (`Renderer.occupied`): nil
    /// when nothing has, and when it does not read.
    package func occupied(of board: PageID) async -> PageRect? {
        await content(board).flatMap { Renderer.occupied($0.layers, $0.ink) }
    }

    /// A closed notebook or whiteboard, read without a checkout: nothing
    /// here writes it.
    package static func closed(_ id: NotebookID, isBoard: Bool = false, in space: SpaceStore) -> ReadableNotebook {
        let store: any PackageStoring = isBoard ? WhiteboardPackage(space: space, whiteboardID: id) : NotebookStore(space: space, notebookID: id)
        return ReadableNotebook(
            id: id, session: nil, assets: store,
            pages: { try await store.load().index.pages.map { ReadablePage(record: $0, version: 0) } },
            content: { page in
                guard let bytes = try? await store.loadPage(page), !Task.isCancelled,
                      case .ready(let content) = await Notebook.decode(bytes)
                else { return nil }
                return content.revision
            }
        )
    }
}

/// The words on the library's pages, read once and kept, so that a page is
/// read again only when it is not the page that was read.
///
/// Every request goes page by page and stops between two when its task is
/// cancelled. The space's actor is asked for one page at a time, so a save
/// waits for at most that.
///
/// Both searches are over the one index: the assistant's, which ranks
/// (`search`), and the person's, which finds what they typed (`find`).
///
/// Cache: the words of the notebooks read or searched, by notebook, over the
/// space's own values for this device, and the same words folded to be
/// scanned. Owner: this actor. Bound: `bound` bytes and `foldedBound`,
/// letting go of the least lately used, though never of the one in use.
/// Evictor: `trim`, after each write and each notebook folded, and `purge()`
/// on memory pressure from the app.
package actor PageIndex {
    package static let bound = 24 * 1024 * 1024
    /// Sixty textbooks, or some thousands of notebooks.
    package static let foldedBound = 48 * 1024 * 1024
    /// The fewest pages read between two writes of what was read. A
    /// notebook's words are one value, written whole, so a long one is
    /// written less often: when it has grown by an eighth.
    static let pagesPerWrite = 16

    /// One page's words, and what they were read from.
    private struct Words {
        /// `PageRevision.words(on:)` of the page they were read from.
        let revision: UInt64
        /// The notebook's `LastSave.mark` when the page was last seen to match,
        /// or nil for words read from edits not saved.
        var saved: Int64?
        let lines: [PageLine]
        /// The version of an open notebook's page last seen to match. In
        /// memory: a version is one opening's.
        var checked: Version?
    }

    private struct Version: Equatable {
        let session: UUID
        let number: UInt64
    }

    private struct Held {
        var pages: [PageID: Words] {
            didSet {
                change = UUID()
                counted = nil
            }
        }
        /// Another one whenever its pages are not what they were.
        private(set) var change = UUID()
        var isUnwritten = false
        private var counted: Int?

        init(pages: [PageID: Words]) { self.pages = pages }

        /// Counted once for the pages it has: every search asks it of every
        /// notebook held.
        mutating func bytes() -> Int {
            if let counted { return counted }
            let bytes = pages.values.reduce(0) { sum, page in
                page.lines.reduce(sum + 64) { sum, line in
                    line.others.reduce(sum + line.text.utf8.count + 88 + line.words.count * 16) { $0 + $1.utf8.count + 16 }
                }
            }
            counted = bytes
            return bytes
        }
    }

    /// A notebook's words as `find` scans them, and what they were made of.
    private struct Folded {
        let text: FoldedText
        let order: [ReadablePage]
        /// The `LastSave.mark` the pages were the pages of.
        let saved: Int64?
        let session: UUID?
        /// The held words' `change`, and nil once they have been let go,
        /// which changes none.
        var change: UUID?
        let unread: Int
    }

    private let space: SpaceStore
    private var reader: PageReader
    private var held: [NotebookID: Held] = [:]
    private var folded: [NotebookID: Folded] = [:]
    private var foldedLately: [NotebookID] = []
    /// The notebooks held, the one used last at the end.
    private var used: [NotebookID] = []

    package init(space: SpaceStore, reader: PageReader) {
        self.space = space
        self.reader = reader
    }

    /// Lets go of every word it holds that is written.
    package func purge() {
        for (id, words) in held where !words.isUnwritten { forget(id) }
        folded = [:]
        foldedLately = []
    }

    /// Reads with `reader` from now on. One that would read a page otherwise
    /// has every page to read again, and until each is, what was read before
    /// is what it says.
    package func read(with reader: PageReader) {
        guard reader.signature != self.reader.signature else { return }
        self.reader = reader
        for id in held.keys {
            for page in held[id]!.pages.keys {
                held[id]!.pages[page]!.saved = nil
                held[id]!.pages[page]!.checked = nil
            }
        }
        folded = [:]
        foldedLately = []
    }

    // MARK: Reading

    /// The words on one page, read now unless they already were.
    package func lines(on page: ReadablePage, of notebook: ReadableNotebook) async throws -> [PageLine] {
        let lines = try await words(on: page, of: notebook, saved: await saved(notebook)).lines
        await write(notebook.id)
        return lines
    }

    /// Reads every page of `notebook` whose words are not already here, of
    /// those `isWanted` says, and calls `rest` before each. False when any
    /// were left unread: the time ran out, the task was cancelled, or a page
    /// does not read.
    @discardableResult
    package func read(
        _ notebook: ReadableNotebook, until deadline: ContinuousClock.Instant? = nil,
        where isWanted: @Sendable (ReadablePage) -> Bool = { _ in true },
        resting rest: @Sendable () async throws -> Void = {}
    ) async -> Bool {
        guard let pages = try? await notebook.pages() else { return false }
        let saved = await saved(notebook)
        await hold(notebook.id)
        var isWhole = true
        var unwritten = 0
        for page in pages where isWanted(page) && current(page, of: notebook, saved: saved) == nil {
            if let deadline, deadline <= .now { isWhole = false; break }
            do {
                try await rest()
                _ = try await words(on: page, of: notebook, saved: saved)
            } catch {
                isWhole = false
                if Task.isCancelled { break }
                continue
            }
            unwritten += 1
            if unwritten >= max(Self.pagesPerWrite, (held[notebook.id]?.pages.count ?? 0) / 8) {
                await write(notebook.id)
                unwritten = 0
            }
        }
        // A page the notebook no longer has.
        let kept = Set(pages.map(\.record.id))
        if let gone = held[notebook.id]?.pages.keys.filter({ !kept.contains($0) }), !gone.isEmpty {
            for page in gone { held[notebook.id]?.pages[page] = nil }
            held[notebook.id]?.isUnwritten = true
        }
        await write(notebook.id)
        return isWhole
    }

    /// The passages in `notebooks` that answer `query`, best first, from the
    /// words already here and from as many more pages as `budget` is time to
    /// read. The notebooks with least to read go first, so one new textbook
    /// does not spend the time every other needs. A page that changed and
    /// was not reached is searched as it was read before. `isComplete` is
    /// false when any page was not read, or was read before it changed.
    package func search(
        _ query: String, in notebooks: [ReadableNotebook], within budget: Duration = .seconds(6)
    ) async -> (hits: [PageSearch.Hit], isComplete: Bool) {
        let deadline = ContinuousClock.now + budget
        var isComplete = true
        var found: [(notebook: ReadableNotebook, pages: [ReadablePage], missing: Int)] = []
        for notebook in notebooks {
            guard !Task.isCancelled, let pages = try? await notebook.pages() else { isComplete = false; continue }
            let saved = await saved(notebook)
            await hold(notebook.id)
            found.append((notebook, pages, pages.count { current($0, of: notebook, saved: saved) == nil }))
        }
        for (notebook, _, missing) in found.sorted(by: { $0.missing < $1.missing }) where missing > 0 {
            if await !read(notebook, until: deadline) { isComplete = false }
        }
        var searched: [PageSearch.Page] = []
        for (notebook, pages, _) in found {
            await hold(notebook.id)
            for (index, page) in pages.enumerated() {
                guard let words = held[notebook.id]?.pages[page.record.id] else { continue }
                searched.append(PageSearch.Page(notebook: notebook.id, page: page.record.id, number: index + 1, lines: words.lines))
            }
        }
        trim()
        return (await PageSearch.hits(for: query, in: searched), isComplete)
    }

    /// How many pages the notebook has, and how many of them are read. Nil
    /// for one that does not read.
    package func count(of notebook: ReadableNotebook) async -> (pages: Int, read: Int)? {
        guard let folded = await fold(notebook) else { return nil }
        return (folded.order.count, folded.order.count - folded.unread)
    }

    /// The words already read on each page of `notebook`, in order, as they
    /// were read last. A page nobody has read is not among them, and none is
    /// read for this. Nil for a notebook that does not read.
    package func wordsRead(in notebook: ReadableNotebook) async -> [(page: PageID, number: Int, lines: [String])]? {
        guard let pages = try? await notebook.pages() else { return nil }
        await hold(notebook.id)
        let words = held[notebook.id]?.pages ?? [:]
        trim()
        return pages.enumerated().compactMap { offset, page in
            words[page.record.id].map { (page.record.id, offset + 1, $0.lines.map(\.text)) }
        }
    }

    // MARK: Finding

    /// How much of a notebook `find` gives.
    package enum Extent: Sendable {
        /// Every place, one after another, for going through them.
        case places
        /// Each page once for each kind of writing, by the first place on
        /// it, and at most so many pages of a kind.
        case pages(most: Int)
    }

    /// Where `query` is in the words already read. It reads no page: what is
    /// unread is counted, for the caller to say. Nil for a notebook that
    /// does not read, and once the task is cancelled.
    package func find(_ query: FindQuery, in notebook: ReadableNotebook, _ extent: Extent) async -> NotebookMatches? {
        guard let folded = await fold(notebook), !Task.isCancelled else { return nil }
        let hits = folded.text.hits(for: query)
        var found = NotebookMatches(notebook: notebook.id, matches: [], pages: [:], unread: folded.unread)
        var shown: [(hit: FoldedText.Hit, count: Int)] = []
        switch extent {
        case .places:
            shown = hits.map { ($0, 1) }
            for (kind, hits) in Dictionary(grouping: hits, by: \.kind) { found.pages[kind] = Set(hits.map(\.page)).count }
        case .pages(let most):
            var row: [SIMD2<Int>: Int] = [:]
            for hit in hits {
                let key = SIMD2(hit.page, PageLine.Kind.allCases.firstIndex(of: hit.kind)!)
                if let n = row[key] {
                    if n >= 0 {
                        shown[n].count += 1
                        shown[n].hit.join(hit)
                    }
                    continue
                }
                found.pages[hit.kind, default: 0] += 1
                let isShown = found.pages[hit.kind]! <= most
                row[key] = isShown ? shown.count : -1
                if isShown { shown.append((hit, 1)) }
            }
        }
        guard !shown.isEmpty else { return found }
        await hold(notebook.id)
        trim()
        guard let words = held[notebook.id] else { return nil }
        found.matches = shown.compactMap { hit, count in
            let page = folded.order[hit.page].record.id
            // Words read again since they were folded are found next time.
            guard let lines = words.pages[page]?.lines, words.change == folded.change || folded.text.fits(hit, lines) else { return nil }
            let parts = folded.text.parts(of: hit, in: lines)
            return parts.isEmpty ? nil : PageMatch(notebook: notebook.id, page: page, number: hit.page + 1, parts: parts, count: count)
        }
        return found
    }

    /// Where `match` is on its page, from the page itself for a PDF's words,
    /// whose places on a line are not kept.
    package func regions(of match: PageMatch, in notebook: ReadableNotebook) async -> [PageRect] {
        guard match.kind == .pdf, let page = try? await notebook.pages().first(where: { $0.record.id == match.page })?.record,
              case .pdf(let asset, let index) = page.paper
        else { return match.regions }
        var regions: [PageRect] = []
        for part in match.parts where part.line.words.isEmpty {
            for (words, estimate) in zip(part.words, part.regions) {
                let place = await reader.place(of: words, in: part.line, ofPage: index, asset: asset, assets: notebook.assets, filling: page.geometry)
                regions.append(place.map { PageRect(x: $0.lowerBound, y: estimate.y, width: max(1, $0.upperBound - $0.lowerBound), height: estimate.height) } ?? estimate)
            }
        }
        return regions.isEmpty ? match.regions : regions
    }

    /// The first line on a page that says something, from the words already
    /// read; nil for one with none, or that nobody has read.
    package func heading(of page: PageID, in notebook: NotebookID) async -> String? {
        await hold(notebook)
        defer { trim() }
        return held[notebook]?.pages[page]?.lines.filter { $0.text.count(where: \.isLetter) > 1 }.min { $0.region.y < $1.region.y }?.text
    }

    /// The page `match` is on, small, and a board as much of it as is round
    /// the match.
    package func thumbnail(of match: PageMatch, in notebook: ReadableNotebook, appearance: PageAppearance) async -> CGImage? {
        guard let (page, content) = await page(of: match, in: notebook) else { return nil }
        return await notebook.renderer.smallPicture(of: page, layers: content.layers, ink: content.ink, beside: content.beside, around: match.regions[0], appearance: appearance)
    }

    /// The writing on the line `match` is on, on nothing.
    package func writing(of match: PageMatch, in notebook: ReadableNotebook, scale: CGFloat, appearance: PageAppearance) async -> (image: CGImage, region: PageRect)? {
        guard match.kind == .handwriting, let (_, content) = await page(of: match, in: notebook) else { return nil }
        return Renderer.writing(in: content.read.ink, on: match.parts[0].line.region, scale: scale, appearance: appearance)
    }

    private func page(of match: PageMatch, in notebook: ReadableNotebook) async -> (PageRecord, PageRevision)? {
        guard let page = try? await notebook.pages().first(where: { $0.record.id == match.page })?.record,
              !Task.isCancelled, let content = await notebook.content(page.id), !Task.isCancelled
        else { return nil }
        return (page, content)
    }

    /// The notebook's words as they are now, folded unless they already are.
    private func fold(_ notebook: ReadableNotebook) async -> Folded? {
        let id = notebook.id
        foldedLately.removeAll { $0 == id }
        foldedLately.append(id)
        let saved = await saved(notebook)
        // A closed notebook is what was saved, so with no save since, and
        // nothing read since, its words are these.
        if notebook.session == nil, let folded = folded[id], folded.session == nil, saved != nil, folded.saved == saved, isCurrent(folded, id) { return folded }
        guard let pages = try? await notebook.pages(), !Task.isCancelled else { return nil }
        if let folded = folded[id], folded.session == notebook.session, isCurrent(folded, id), folded.saved == saved,
           folded.order.elementsEqual(pages, by: { $0.record.id == $1.record.id && $0.version == $1.version }) { return folded }
        await hold(id)
        guard let words = held[id] else { return nil }
        let made = Folded(
            text: FoldedText(pages.map { words.pages[$0.record.id]?.lines ?? [] }), order: pages, saved: saved, session: notebook.session,
            change: words.change, unread: pages.count { current($0, of: notebook, saved: saved) == nil }
        )
        folded[id] = made
        trim()
        return made
    }

    private func isCurrent(_ folded: Folded, _ notebook: NotebookID) -> Bool {
        held[notebook].map { $0.change == folded.change } ?? true
    }

    // MARK: One page

    private func saved(_ notebook: ReadableNotebook) async -> Int64? {
        try? await space.lastSave(of: notebook.id).map { Int64(bitPattern: $0.mark) }
    }

    /// The page's words if they are known to be its words with no look at
    /// the page itself: the notebook has not been saved or the page changed
    /// since they were seen to match.
    private func current(_ page: ReadablePage, of notebook: ReadableNotebook, saved: Int64?) -> Words? {
        guard let words = held[notebook.id]?.pages[page.record.id] else { return nil }
        if page.version == 0, let saved, words.saved == saved { return words }
        if let session = notebook.session, words.checked == Version(session: session, number: page.version) { return words }
        return nil
    }

    private func words(on page: ReadablePage, of notebook: ReadableNotebook, saved: Int64?) async throws -> Words {
        await hold(notebook.id)
        if let words = current(page, of: notebook, saved: saved) { return words }
        // What is hidden is not found, and what is seen is, whichever ply it is on.
        guard let content = await notebook.content(page.record.id)?.read else {
            try Task.checkCancellation()
            throw PageReadingFault.unreadable
        }
        let record = page.record
        let reader = reader
        let revision = content.words(on: record, readBy: reader.signature)
        let mark = page.version == 0 ? saved : nil
        let checked = notebook.session.map { Version(session: $0, number: page.version) }
        // Asked again after the wait: the held words may have been let go.
        await hold(notebook.id)
        if var words = held[notebook.id]?.pages[record.id], words.revision == revision {
            words.saved = mark
            words.checked = checked
            keep(words, for: record.id, of: notebook.id)
            return words
        }
        let lines = try await reader.lines(
            geometry: record.geometry, paper: record.paper, layers: content.layers, ink: content.ink,
            assets: notebook.assets, renderer: notebook.renderer
        )
        try Task.checkCancellation()
        // As they are written, so a page answers the same before a launch
        // and after one.
        var words = Words(revision: revision, saved: mark, lines: lines.compactMap(\.whole), checked: checked)
        await hold(notebook.id)
        // The person's languages changed meanwhile, so it is read again.
        if reader.signature != self.reader.signature {
            words.saved = nil
            words.checked = nil
        }
        keep(words, for: record.id, of: notebook.id)
        return words
    }

    // MARK: What is held

    private func keep(_ words: Words, for page: PageID, of notebook: NotebookID) {
        held[notebook, default: Held(pages: [:])].pages[page] = words
        held[notebook]?.isUnwritten = true
    }

    /// The notebook's words in memory, from the space the first time. A
    /// value that does not read is no words, and every page is read again.
    private func hold(_ notebook: NotebookID) async {
        used.removeAll { $0 == notebook }
        used.append(notebook)
        guard held[notebook] == nil else { return }
        let data = await space.localValue(SpaceStore.AskKey.pages(notebook))
        let pages = data.flatMap { Self.decode($0, for: reader.signature) }
        if data != nil, pages == nil { TNLog.event(.library, "the words of \(notebook) don't read; its pages are read again") }
        // Another request may have read it, or a page, meanwhile.
        if held[notebook] == nil {
            held[notebook] = Held(pages: pages ?? [:])
            // The words let go of and these are the same ones.
            if folded[notebook]?.change == nil { folded[notebook]?.change = held[notebook]?.change }
        }
    }

    private func write(_ notebook: NotebookID) async {
        guard let words = held[notebook], words.isUnwritten else { return }
        held[notebook]?.isUnwritten = false
        do {
            try await space.setPageWords(try Self.encode(words.pages, by: reader.signature), of: notebook)
        } catch {
            // Read again at the next launch, which is all it costs.
            TNLog.event(.library, "the words of \(notebook) weren't kept: \(error)")
        }
        trim()
    }

    private func trim() {
        var bytes = held.keys.reduce(0) { $0 + held[$1]!.bytes() }
        for id in used.dropLast() where bytes > Self.bound {
            guard held[id]?.isUnwritten == false else { continue }
            bytes -= held[id]!.bytes()
            forget(id)
        }
        var size = folded.values.reduce(0) { $0 + $1.text.size }
        for id in foldedLately.dropLast() where size > Self.foldedBound {
            size -= folded.removeValue(forKey: id)?.text.size ?? 0
            foldedLately.removeAll { $0 == id }
        }
    }

    private func forget(_ notebook: NotebookID) {
        if folded[notebook]?.change == held[notebook]?.change { folded[notebook]?.change = nil } else { folded[notebook] = nil }
        held[notebook] = nil
        used.removeAll { $0 == notebook }
    }

    // MARK: As kept (`Docs/Format.md`, *What the app's objects are*)

    private struct File: Codable {
        struct Page: Codable {
            let id: PageID
            let revision: String
            let saved: Int64?
            let text: String
            let boxes: [Int]
            /// One letter a line: its kind.
            let kinds: String
            /// For each line, where each of its words starts and how wide it
            /// is, in turn; empty for a line that does not say.
            let words: [[Int]]
            /// For each line, the other ways it may read.
            let others: [[String]]
        }
        /// What the pages were read by (`PageReader.signature`).
        let reader: String
        let pages: [Page]
    }

    private static let kinds: [(PageLine.Kind, Character)] = [(.handwriting, "h"), (.typed, "t"), (.pdf, "p"), (.picture, "i")]

    private static func encode(_ pages: [PageID: Words], by reader: String) throws(FormatFault) -> Data {
        try Codecs.encode(File(reader: reader, pages: pages.map { id, words in
            File.Page(
                id: id, revision: String(words.revision, radix: 16), saved: words.saved,
                text: words.lines.map(\.text).joined(separator: "\n"),
                boxes: words.lines.flatMap { [Int($0.region.x), Int($0.region.y), Int($0.region.width), Int($0.region.height)] },
                kinds: String(words.lines.map { line in kinds.first { $0.0 == line.kind }!.1 }),
                words: words.lines.map { $0.words.flatMap { [Int($0.lowerBound), Int($0.upperBound - $0.lowerBound)] } },
                others: words.lines.map(\.others)
            )
        }.sorted { $0.id.description < $1.id.description }))
    }

    /// Nil for a value that is not this. A cache, so a key it does not know
    /// is no reason to refuse it: it is written whole at the next page read.
    /// Words another reader read are here to be found, and read again.
    private static func decode(_ data: Data, for reader: String) -> [PageID: Words]? {
        guard let file = try? Codecs.decode(File.self, from: data) else { return nil }
        var pages: [PageID: Words] = [:]
        for page in file.pages {
            let texts = page.text.isEmpty ? [] : page.text.split(separator: "\n", omittingEmptySubsequences: false)
            let letters = page.kinds.compactMap { letter in kinds.first { $0.1 == letter }?.0 }
            guard let revision = UInt64(page.revision, radix: 16), page.boxes.count == texts.count * 4, letters.count == texts.count,
                  page.words.count == texts.count, page.others.count == texts.count, page.words.allSatisfy({ $0.count.isMultiple(of: 2) })
            else { return nil }
            pages[page.id] = Words(revision: revision, saved: file.reader == reader ? page.saved : nil, lines: texts.enumerated().map { n, text in
                let words = page.words[n]
                return PageLine(
                    text: String(text),
                    region: PageRect(
                        x: Double(page.boxes[n * 4]), y: Double(page.boxes[n * 4 + 1]),
                        width: Double(page.boxes[n * 4 + 2]), height: Double(page.boxes[n * 4 + 3])
                    ),
                    kind: letters[n],
                    words: stride(from: 0, to: words.count, by: 2).map { Double(words[$0])...Double(words[$0] + max(0, words[$0 + 1])) },
                    others: page.others[n]
                )
            }, checked: nil)
        }
        return pages
    }
}

extension PageLine {
    /// The line as it is kept: on one line, its box in whole points, rounded
    /// out. Nil for one with no words, or no place on any page.
    var whole: PageLine? {
        func flat(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let text = flat(text)
        let edges = [region.x, region.y, region.x + region.width, region.y + region.height]
        guard !text.isEmpty, edges.allSatisfy({ $0.isFinite && abs($0) < 1_000_000 }) else { return nil }
        let x = edges[0].rounded(.down), y = edges[1].rounded(.down)
        let isPlaced = words.allSatisfy { $0.lowerBound.isFinite && $0.upperBound.isFinite && abs($0.lowerBound) < 1_000_000 && abs($0.upperBound) < 1_000_000 }
        return PageLine(
            text: text,
            region: PageRect(x: x, y: y, width: max(1, edges[2].rounded(.up) - x), height: max(1, edges[3].rounded(.up) - y)),
            kind: kind, words: isPlaced ? words.map { $0.lowerBound.rounded(.down)...$0.upperBound.rounded(.up) } : [],
            others: others.map(flat).filter { !$0.isEmpty }
        )
    }
}

extension PlyContent {
    /// A digest of everything on the page its words are read from, and
    /// nothing else: a note the assistant wrote, or a page ruled another
    /// way, is the same words. The same for a page in custody and for that
    /// page saved and read back, in this launch and in any other, which a
    /// `Hasher` is not.
    ///
    /// A stroke counts by its identity, its transform and its mask: its
    /// samples never change under one identity (`Docs/Format.md`). The order
    /// of the strokes does not count, since a save may list them in another,
    /// and nor does a fill, which says nothing.
    func words(on record: PageRecord, readBy reader: String) -> UInt64 {
        var digest = Digest()
        digest.add(reader)
        digest.add(record.geometry.width)
        digest.add(record.geometry.height)
        switch record.paper {
        case .drawn: digest.add(0 as UInt64)
        case .image(let asset): digest.add(asset)
        case .pdf(let asset, let index):
            digest.add(asset)
            digest.add(UInt64(index))
        }
        for layer in layers {
            switch layer.payload {
            case .text(let text):
                digest.add(1 as UInt64)
                for edge in [text.rect.x, text.rect.y, text.rect.width, text.rect.height] { digest.add(edge) }
                for run in text.runs {
                    digest.add(run.string)
                    digest.add(run.size)
                }
            case .image(let image):
                digest.add(image.asset)
                digest.add(layer.transform)
                if let crop = image.crop { for part in [crop.x, crop.y, crop.width, crop.height, crop.turns] { digest.add(UInt64(part)) } }
            case .pdf(let pdf):
                digest.add(pdf.asset)
                digest.add(UInt64(pdf.sourcePageIndex))
                digest.add(layer.transform)
            case .sticky(let note):
                digest.add(2 as UInt64)
                digest.add(layer.transform)
                for run in note.text?.runs ?? [] {
                    digest.add(run.string)
                    digest.add(run.size)
                }
                // Ink on an open note is among the page's, below.
                digest.add(note.tucked.strokes.lazy.filter { !$0.isFill }.reduce(UInt64(0)) { $0 &+ Digest(of: $1).value })
            case .shape, .arrow:
                guard let words = layer.words else { break }
                digest.add(3 as UInt64)
                digest.add(PageSpaceTransform(words.toPage))
                for run in words.text.runs {
                    digest.add(run.string)
                    digest.add(run.size)
                }
            case .leaf(let leaf):
                guard let artwork = leaf.paper.artwork else { break }
                digest.add(artwork.asset)
                digest.add(UInt64(artwork.sourcePageIndex ?? 0))
                digest.add(layer.transform)
            case .table(let table):
                digest.add(4 as UInt64)
                digest.add(layer.transform)
                for column in table.columns { digest.add(column.width) }
                for (row, held) in table.rows.enumerated() {
                    digest.add(held.height)
                    for (column, place) in table.columns.enumerated() {
                        guard let words = held.words[place.id] else { continue }
                        digest.add(UInt64(row) << 32 | UInt64(column))
                        for run in words.runs {
                            digest.add(run.string)
                            digest.add(run.size)
                        }
                    }
                }
            case .link, .note, .tape: break
            }
        }
        digest.add(ink.strokes.lazy.filter { !$0.isFill }.reduce(UInt64(0)) { $0 &+ Digest(of: $1).value })
        return digest.value
    }
}

/// Sixty-four bits over what it is given in turn: a change of page, not an
/// adversary, is what it has to notice.
private struct Digest {
    private(set) var value: UInt64 = 0xCBF2_9CE4_8422_2325

    init() {}

    init(of stroke: InkStroke) {
        add(stroke.id.raw)
        let transform = stroke.transform
        for part in [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty] { add(UInt64(bitPattern: Int64(part))) }
        for area in stroke.mask {
            add(UInt64(area.radius) << 32 | UInt64(area.kind.rawValue))
            for place in area.places { add(UInt64(UInt32(bitPattern: place.x)) << 32 | UInt64(UInt32(bitPattern: place.y))) }
        }
    }

    mutating func add(_ word: UInt64) {
        value = (value ^ word) &* 0x9E37_79B9_7F4A_7C15
        value ^= value >> 32
    }

    mutating func add(_ number: Double) { add(number.bitPattern) }

    mutating func add(_ id: UUID) {
        withUnsafeBytes(of: id.uuid) { bytes in
            add(UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 0, as: UInt64.self)))
            add(UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: 8, as: UInt64.self)))
        }
    }

    mutating func add(_ asset: AssetRef) { add(asset.id.raw) }

    mutating func add(_ text: String) {
        for byte in text.utf8 { add(UInt64(byte)) }
        add(UInt64(text.utf8.count))
    }

    mutating func add(_ transform: PageSpaceTransform) {
        for part in [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty] { add(part) }
    }
}
