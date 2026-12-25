import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes

/// Where a tag is, across the library, and what the field in the document
/// menu offers.
@Suite("Tags: every place that has one")
@MainActor
struct TagPlaceTests {
    private func tag(_ name: String, _ color: LabelColor = .blue) -> NoteTag { NoteTag(id: TagID(of: name), name: name, color: color) }

    @Test("Every page of every notebook and board that has it, by its own number, the notebook changed last first; none in the trash; an open notebook's as it is now")
    func everywhere() async throws {
        let bench = try LibraryBench(), exam = tag("exam"), lab = tag("lab", .green), space = bench.library.store.space
        let old = try await bench.add("Old", [[], [], []]), new = try await bench.add("New", [[], []]), gone = try await bench.add("Gone", [[]])
        for (id, marks) in [(old, [(0, exam), (2, exam), (2, lab)]), (new, [(1, exam)]), (gone, [(0, exam)])] {
            let store = NotebookStore(space: space, notebookID: id)
            var index = try await store.load().index
            for (page, tag) in marks { index = index.withTags(index.tags.putting([tag.id: tag.mark], on: index.pageIDs[page])) }
            if id == old { index = index.withBookmarks([PageBookmark(page: index.pageIDs[2], title: "Review")]) }
            _ = try await store.save(SaveBatch(index: index, indexChanged: true, pages: []))
        }
        _ = try await bench.library.trash(at: "Gone.tubernotes")
        let library = LibraryTags([exam.id: exam.mark, lab.id: lab.mark])
        func shown(_ tag: NoteTag) async -> [String] { await bench.reader.places(of: tag, in: library).map { "\($0.document.name) \($0.order) \($0.title)" } }
        #expect(Set(await shown(exam)) == ["Old 1 Old", "Old 3 Review", "New 2 New"])
        #expect(await shown(lab) == ["Old 3 Review"])
        #expect(await shown(tag("quiz")).isEmpty)

        let (editor, _) = try await bench.open("New.tubernotes")
        editor.put(lab)
        #expect(Set(await shown(lab)) == ["Old 3 Review", "New 1 New"], "not saved yet")
        // Renamed, both are found by the new name, and as one.
        let renamed = LibraryTags([exam.id: TagMark(name: "Lab", color: .red), lab.id: lab.mark])
        #expect(await bench.reader.places(of: renamed.all[0], in: renamed).count == 4)
        // Deleted, it is nowhere.
        #expect(await bench.reader.tagged(in: LibraryTags([exam.id: nil, lab.id: nil])).isEmpty)
        #expect(await editor.close() == .clean)
    }

    @Test("What is typed finds the tags that have it, the page's own first, whatever its capitals and #")
    func offered() {
        let page = [tag("exam 2")], library = ["ask", "exam", "exam 2", "lab"].map { tag($0) }
        #expect(TagPicker.offered("", on: page, of: library).map(\.name) == ["exam 2", "ask", "exam", "lab"])
        #expect(TagPicker.offered("#EX", on: page, of: library).map(\.name) == ["exam 2", "exam"])
        #expect(TagPicker.offered("zebra", on: page, of: library).isEmpty)
        #expect(TagPicker.offered("  ", on: [], of: library).count == 4)
    }
}
