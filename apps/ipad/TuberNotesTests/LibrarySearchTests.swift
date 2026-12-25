import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes

private func text(_ words: String, y: Double = 40) -> Layer {
    Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
        rect: PageRect(x: 40, y: y, width: 400, height: 30), runs: [TextRun(string: words, style: .body)], alignment: .leading
    )))
}

/// What reading ahead asks of the iPad, as a test sets it.
@MainActor private final class Conditions {
    var now = ReadingConditions()
}

extension LibraryBench {
    /// Reading ahead over the bench, quick to begin.
    fileprivate func ahead(_ options: ReadingOptions = ReadingOptions(), _ conditions: Conditions = Conditions(), front: NotebookID? = nil) -> ReadAhead {
        ReadAhead(
            reader: reader, options: options, restingTime: .milliseconds(60), lookingTime: .milliseconds(150),
            conditions: { conditions.now }, editors: { [weak self] in [front.flatMap { self?.editors[$0] }].compactMap(\.self) }
        )
    }
}

extension LibrarySearch {
    fileprivate var results: [Result] { rows.compactMap { row in if case .result(let result) = row { result } else { nil } } }

    fileprivate func find(_ text: String) async throws {
        look(for: text)
        try await waitUntil { self.isDone && self.query == FindQuery(text) }
    }
}

@Suite("The library's search: what is written, under the titles", .serialized)
@MainActor
struct LibrarySearchTests {
    @Test("A tag with it in its name is found with every page that has it, those it starts first, and one no page has is not")
    func tags() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Notes", [[text("It converges")], [], []])
        let shelf = TagShelf(store: bench.library.store)
        let late = try #require(await shelf.tag(named: "late exam")), exam = try #require(await shelf.tag(named: "exam 2"))
        _ = await shelf.tag(named: "example")
        let store = NotebookStore(space: bench.library.store.space, notebookID: id), index = try await store.load().index
        let marks = PageTags([index.pageIDs[1]: [exam.id: exam.mark, late.id: late.mark], index.pageIDs[2]: [exam.id: exam.mark]])
        _ = try await store.save(SaveBatch(index: index.withTags(marks), indexChanged: true, pages: []))
        for place in await bench.reader.places() { _ = await bench.reader.readAhead(in: place) {} }
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead(), tags: { shelf.tags })
        try await search.find("#exam")
        #expect(search.tags.map(\.tag.name) == ["exam 2", "late exam"] && search.tags.map { $0.places.map(\.order) } == [[2, 3], [2]])
        #expect(search.rows.isEmpty)
        try await search.find("converges")
        #expect(search.tags.isEmpty && search.rows.count == 1)
        search.look(for: "")
        #expect(search.tags.isEmpty)
    }

    @Test("Every notebook and whiteboard is looked in, the newest first, and nothing in the trash is found")
    func places() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Old", [[text("It converges")]])
        _ = try await bench.library.store.createFolder(named: "Math", in: "")
        let new = try await bench.add("New", in: "Math", [[text("nothing")], [text("Where it converges")]])
        _ = try await bench.add("Gone", [[text("This converges too")]])
        _ = try await bench.library.trash(at: "Gone.tubernotes")
        let board = try await bench.library.store.createWhiteboard(named: "Map", in: "", ground: .dotted)
        guard case .opened(let notebook) = await bench.library.checkout(board.relativePath) else { throw LibraryError.itemNotFound(board.relativePath) }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, HandwrittenSamples.page(["on the board"], at: CGPoint(x: 4_000, y: -9_000)))
        #expect(await notebook.close() == .clean)
        bench.library.release(board.relativePath)

        for place in await bench.reader.places() { _ = await bench.reader.readAhead(in: place) {} }
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead())
        try await search.find("CONVERGE")
        #expect(search.results.map(\.place.name) == ["New", "Old"] && search.results.map(\.match.number) == [2, 1])
        #expect(search.results[0].place.id == new && search.results[0].match.kind == .typed)
        #expect(search.unread == 0 && search.kinds.isEmpty && search.counts == [.typed: 2], "one kind is no choice")
        // The recognizer reads "stroke" off any ink.
        try await search.find("stroke")
        #expect(search.results.map(\.place.name) == ["Map"] && search.results[0].place.isBoard)
        // The assistant's search leaves boards out; this one is the person's.
        #expect(await bench.reader.notebooks().map(\.name).sorted() == ["New", "Old"])
        search.look(for: "")
        #expect(search.rows.isEmpty && search.query == nil)
    }

    @Test("Ink written a moment ago in an open notebook is found, before any save of it")
    func unsavedInk() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Open", [[text("Osmosis")], []])
        let (editor, notebook) = try await bench.open("Open.tubernotes")
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead())
        try await search.find("stroke")
        #expect(search.rows.isEmpty)
        let page = notebook.pageIDs[0]
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try LibraryBench.write(on: page, of: notebook, in: editor)
        search.look(for: "")
        try await search.find("stroke")
        #expect(search.results.map(\.place.id) == [id] && search.results.first?.match.kind == .handwriting)
        #expect(notebook.dirtyPageCount == 1 && search.unread == 1, "the other page is not read for it, and is said to be unread")
        #expect(await editor.close() == .clean)
    }

    @Test("Typing on drops the search before it, and a space after the words is the same search")
    func typing() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Notes", [[text("chain rule")], [text("chair")]])
        for place in await bench.reader.places() { _ = await bench.reader.readAhead(in: place) {} }
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead())
        for typed in ["c", "ch", "cha", "chai", "chain"] { search.look(for: typed) }
        try await waitUntil { search.isDone }
        #expect(search.query == FindQuery("chain") && search.results.map(\.match.number) == [1])
        search.look(for: "chain ")
        #expect(search.isDone, "nothing starts over")
        search.look(for: "zebra")
        #expect(search.results.count == 1, "what was found stays until there is something else to show")
        try await waitUntil { search.isDone }
        #expect(search.rows.isEmpty)
    }

    @Test("What is read while a search is out is added after what was found, and moves none of it")
    func additions() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Unread", [[text("a series converges")]])
        let read = try await bench.add("Read", [[text("it converges")], [text("it converges again")]])
        let places = await bench.reader.places()
        _ = await bench.reader.readAhead(in: try #require(places.first { $0.id == read })) {}
        let ahead = bench.ahead(), search = LibrarySearch(reader: bench.reader, ahead: ahead)
        try await search.find("converges")
        let before = search.rows
        #expect(search.results.map(\.place.name) == ["Read", "Read"] && search.unread == 1)
        ahead.start()
        try await waitUntil { search.results.count == 3 }
        #expect(Array(search.rows.prefix(2)) == before && search.results[2].place.name == "Unread")
        #expect(search.unread == 0 && search.counts == [.typed: 3])
        ahead.stop()
    }

    @Test("A book with the words on every page shows a few, and the rest where they were asked for")
    func expanding() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("After", [[text("one enzyme")]])
        _ = try await bench.add("Book", (1...9).map { [text("enzyme \($0)")] })
        for place in await bench.reader.places() { _ = await bench.reader.readAhead(in: place) {} }
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead())
        try await search.find("enzyme")
        #expect(search.rows.count == LibrarySearch.pagesShown + 2 && search.counts == [.typed: 10])
        guard case .more(let more) = search.rows[LibrarySearch.pagesShown] else { Issue.record("no way to the rest"); return }
        #expect(more.pages == 9 - LibrarySearch.pagesShown)
        await search.expand(more)
        #expect(search.results.map(\.match.number) == Array(1...9) + [1] && search.rows.count == 10)
    }

    @Test("The kinds are offered when there are two, and one chosen shows only its own")
    func kinds() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Both", [[text("a stroke of luck")]])
        let (editor, notebook) = try await bench.open("Both.tubernotes")
        let page = notebook.pageIDs[0]
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try LibraryBench.write(on: page, of: notebook, in: editor)
        let search = LibrarySearch(reader: bench.reader, ahead: bench.ahead())
        try await search.find("stroke")
        #expect(search.kinds == [.handwriting, .typed] && search.shown.count == 2)
        search.kind = .typed
        #expect(search.shown.map(\.kind) == [.typed])
        try await search.find("stroke of")
        #expect(search.shown.map(\.kind) == [.typed] && search.kinds.isEmpty)
        #expect(await editor.close() == .clean)
    }

    @Test("A long passage starts near what was found in it, and one broken over two lines is whole")
    func passages() {
        let words = "The order of its terms can then be changed at will and the sum converges"
        let at = words.distance(from: words.startIndex, to: words.range(of: "converges")!.lowerBound)
        let passage = FoundPassage(words, [at..<at + 9])
        #expect(passage.text.hasPrefix("… ") && passage.text.count < words.count)
        #expect(passage.ranges.map { String(Array(passage.text)[$0]) } == ["converges"])
        #expect(FoundPassage("it converges", [3..<12]).text == "it converges")
    }
}

@Suite("Reading ahead: the library's pages, while nobody is writing", .serialized)
@MainActor
struct ReadAheadTests {
    @Test("Every page is read once, and counted, and the reads are kept")
    func reading() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Notes", [[text("one")], [text("two")]])
        _ = try await bench.add("More", [[text("three")]])
        let ahead = bench.ahead()
        ahead.start()
        try await waitUntil { ahead.isCounted && ahead.readPages == 3 }
        #expect(ahead.pages == 3 && ahead.wait == nil && ahead.reads.count == 2)
        #expect(await bench.library.store.space.localValue(SpaceStore.AskKey.pages(id)) != nil)
        ahead.stop()
        // The next launch counts them as read, and reads nothing.
        let again = LibraryReader(library: bench.library, reader: PageReader(recognizer: bench.recognizer, pdf: PDFWords())) { _ in nil }
        for place in await again.places() { #expect(await again.count(of: place).map { $0.pages == $0.read } == true) }
    }

    @Test("Nothing is read while strokes land, and a page is once they have stopped")
    func givingWay() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Front", [[text("Osmosis")], [text("Diffusion")]])
        let (editor, notebook) = try await bench.open("Front.tubernotes")
        let page = notebook.pageIDs[0]
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try LibraryBench.write(on: page, of: notebook, in: editor)
        let ahead = bench.ahead(front: id)
        ahead.start()
        for _ in 1...20 {
            try LibraryBench.write(on: page, of: notebook, in: editor)
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(bench.recognizer.reads == 0, "nothing is read while strokes land")
        try await waitUntil { bench.recognizer.reads == 1 && ahead.readPages == 2 }
        ahead.stop()
        try LibraryBench.write(on: page, of: notebook, in: editor)
        try await Task.sleep(for: .milliseconds(300))
        #expect(bench.recognizer.reads == 1, "stopped is stopped")
        #expect(await editor.close() == .clean)
    }

    @Test("Low power, heat and the background keep it from reading, and it says which")
    func waiting() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Notes", [[text("one")]])
        let conditions = Conditions(), ahead = bench.ahead(ReadingOptions(), conditions)
        conditions.now.isLowPower = true
        ahead.start()
        try await waitUntil { ahead.wait == .lowPower }
        #expect(ahead.readPages == 0)
        conditions.now = ReadingConditions(isHot: true)
        try await waitUntil { ahead.wait == .heat }
        conditions.now = ReadingConditions(isActive: false)
        try await waitUntil { ahead.wait == nil }
        #expect(ahead.readPages == 0)
        conditions.now = ReadingConditions()
        try await waitUntil { ahead.readPages == 1 }
        ahead.stop()
    }

    @Test("With older notebooks left for the charger, a new one is read on the battery and an old one waits for it")
    func charging() async throws {
        let bench = try LibraryBench()
        _ = try await bench.add("Notes", [[text("one")]])
        let place = try #require(await bench.reader.places().first)
        #expect(place.modified.timeIntervalSinceNow > -ReadAhead.recent)
        let conditions = Conditions()
        conditions.now.isCharging = false
        let ahead = bench.ahead(ReadingOptions(oldOnlyWhileCharging: true), conditions)
        #expect(!ahead.isWaitingForCharger(place))
        let old = LibraryReader.Place(id: place.id, name: place.name, path: place.path, isBoard: false, modified: .now - 30 * 24 * 60 * 60, mark: place.mark)
        #expect(ahead.isWaitingForCharger(old))
        conditions.now.isCharging = true
        #expect(!ahead.isWaitingForCharger(old))
        conditions.now.isCharging = false
        ahead.options = ReadingOptions()
        #expect(!ahead.isWaitingForCharger(old))
    }

    @Test("The iPad's languages are used where none are chosen, each once, and other languages read every page again")
    func languages() async throws {
        #expect(ReadingOptions(languages: ["es-MX", "es-ES", "en"]).readLanguages.map(\.written) == ["es", "en"])
        #expect(!ReadingOptions().readLanguages.isEmpty)
        let bench = try LibraryBench()
        let id = try await bench.add("Notes", [[text("uno")]])
        let place = try #require(await bench.reader.places().first)
        _ = await bench.reader.readAhead(in: place) {}
        #expect(await bench.reader.count(of: place)?.read == 1)
        await bench.reader.read(in: [Locale.Language(identifier: "es")])
        #expect(await bench.reader.count(of: place)?.read == 0)
        let query = try #require(FindQuery("uno"))
        #expect(await bench.reader.find(query, in: place, .places)?.matches.map(\.notebook) == [id], "found by what it said until it is read again")
    }
}

@Suite("Find in the open notebook", .serialized)
@MainActor
struct NotebookFindTests {
    @Test("It goes to the first place from the page in front, on and round, and back")
    func stepping() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Notes", [[text("enzyme one")], [text("nothing")], [text("enzyme two"), text("enzyme three", y: 200)]])
        let (editor, notebook) = try await bench.open("Notes.tubernotes")
        let place = try #require(await bench.reader.places().first { $0.id == id })
        _ = await bench.reader.readAhead(in: place) {}
        editor.scroll(to: notebook.pageIDs[1])
        let find = NotebookFind(reader: bench.reader, ahead: bench.ahead(front: id))
        find.open(place, in: editor)
        #expect(find.notebook == id && find.isEmpty && find.asks == 1)
        find.text = "enzyme"
        try await waitUntil { find.isDone && find.current != nil }
        #expect(find.matches.map(\.number) == [1, 3, 3] && find.unread == 0)
        let first = try #require(find.current)
        #expect(first == (editor.currentPageIndex == 0 ? 0 : 1))
        find.next()
        #expect(find.current == (first + 1) % 3)
        find.previous()
        find.previous()
        #expect(find.current == (first + 2) % 3)
        find.text = "nowhere"
        try await waitUntil { find.isDone && find.matches.isEmpty }
        #expect(find.current == nil)
        find.next()
        #expect(find.current == nil)
        find.close()
        #expect(find.notebook == nil && find.matches.isEmpty)
        find.open(place, in: editor)
        #expect(find.text == "nowhere", "what was looked for is there the next time")
        find.close()
        #expect(await editor.close() == .clean)
    }

    @Test("Ink not saved yet is found")
    func unsaved() async throws {
        let bench = try LibraryBench()
        let id = try await bench.add("Notes", [[], []])
        let (editor, notebook) = try await bench.open("Notes.tubernotes")
        let page = notebook.pageIDs[0]
        try await waitUntil { notebook.state(of: page)?.content != nil }
        try LibraryBench.write(on: page, of: notebook, in: editor)
        let place = try #require(await bench.reader.places().first { $0.id == id })
        let find = NotebookFind(reader: bench.reader, ahead: bench.ahead(front: id))
        find.open(place, in: editor)
        find.text = "stroke"
        try await waitUntil { find.isDone }
        #expect(find.matches.map(\.page) == [page] && notebook.dirtyPageCount == 1)
        find.close()
        #expect(await editor.close() == .clean)
    }
}

/// How long a search of a large library takes, and how long typing waits for
/// it. `TN_BENCH=1` runs it; the numbers are printed.
@Suite("Library search benchmark", .serialized, .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil))
@MainActor
struct LibrarySearchBenchmark {
    @Test("Three hundred notebooks, from a cold start and as a word is typed")
    func large() async throws {
        let bench = try LibraryBench()
        let words = ["series", "converges", "matrix", "enzyme", "ratio", "limit", "phase", "tensor", "graph", "proof", "energy", "sample"]
        for n in 0..<300 {
            _ = try await bench.add("Notebook \(n)", (0..<8).map { page in
                (0..<6).map { line in
                    text((0..<8).map { words[(n * 7 + page * 5 + line * 3 + $0 * $0) % words.count] + ($0 == 7 ? " \(n)" : "") }.joined(separator: " "), y: 40 + Double(line) * 40)
                }
            })
        }
        let clock = ContinuousClock(), space = bench.library.store.space
        for place in await bench.reader.places() { _ = await bench.reader.readAhead(in: place) {} }

        // The next launch: nothing in memory.
        let reader = LibraryReader(library: Library(store: bench.library.store), reader: PageReader(recognizer: bench.recognizer, pdf: PDFWords())) { _ in nil }
        _ = space
        let ahead = ReadAhead(reader: reader, conditions: { ReadingConditions(isActive: false) }, editors: { [] })
        let search = LibrarySearch(reader: reader, ahead: ahead)
        var longest = Duration.zero, last = clock.now
        let ticking = Task { @MainActor in
            while !Task.isCancelled {
                last = clock.now
                try? await Task.sleep(for: .milliseconds(4))
                longest = max(longest, last.duration(to: clock.now))
            }
        }
        for typed in ["co", "con", "conv", "converges", "matrix", "proof 17", "nothing"] {
            longest = .zero
            let start = clock.now
            var first: Duration?
            search.look(for: typed)
            while !(search.isDone && search.query == FindQuery(typed)) {
                if first == nil, search.query == FindQuery(typed) { first = start.duration(to: clock.now) }
                try await Task.sleep(for: .milliseconds(2))
            }
            print("SEARCH \"\(typed)\": first rows \(first ?? start.duration(to: clock.now)), done \(start.duration(to: clock.now)), \(search.counts.values.reduce(0, +)) pages, main actor held at most \(longest)")
        }
        ticking.cancel()
    }
}
