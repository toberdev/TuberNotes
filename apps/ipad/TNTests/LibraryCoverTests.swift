import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("Library covers: the first page, rendered small, keyed by the package's time")
@MainActor
struct LibraryCoverTests {
    func makeLibrary(_ name: String) throws -> (Scratch, Library) {
        let scratch = try Scratch(name)
        return (scratch, Library(store: try LibraryStore(base: scratch.root)))
    }

    func listed(_ library: Library, _ path: String) async throws -> TNLibrary.LibraryItem {
        try #require(try await library.store.list(folder: "").first { $0.relativePath == path })
    }

    @Test("A closed notebook's cover is thumbnail-sized, cached on the second ask, and gone after a purge")
    func closedCover() async throws {
        let (scratch, library) = try makeLibrary("cover-closed")
        defer { withExtendedLifetime(scratch) {} }
        let item = try await library.store.createNotebook(named: "Plain", in: "")
        let cover = try #require(await library.cover(of: item, setting: .matchApp, themeIsDark: false))
        let (width, height) = Renderer.thumbnailPixels(for: .letter)
        #expect(cover.width == width && cover.height == height)
        let again = try #require(await library.cover(of: item, setting: .matchApp, themeIsDark: false))
        #expect(again === cover)
        library.purge()
        let rebuilt = try #require(await library.cover(of: item, setting: .matchApp, themeIsDark: false))
        #expect(rebuilt !== cover)
        #expect(await library.cover(of: try await library.store.createFolder(named: "F", in: ""), setting: .matchApp, themeIsDark: false) == nil)
    }

    @Test("One in the trash keeps its cover, and not that of another that has its old place since; a locked one has none")
    func inTheTrash() async throws {
        let (scratch, library) = try makeLibrary("cover-trash")
        defer { withExtendedLifetime(scratch) {} }
        _ = try await library.store.createNotebook(named: "Untitled", in: "", geometry: .letter, paper: PageTemplate(.blank, color: .dark))
        let entry = try await library.trash(at: "Untitled.tubernotes")
        let after = try await library.store.createNotebook(named: "Untitled", in: "")
        let new = try #require(await library.cover(of: after, setting: .matchApp, themeIsDark: false))
        let trashed = try #require(try await library.store.listTrash().first)
        #expect(trashed.item == entry.item)
        let old = try #require(await library.cover(of: trashed.item, setting: .matchApp, themeIsDark: false))
        #expect(luminance(of: old, x: old.width / 2, y: old.height / 2) < luminance(of: new, x: new.width / 2, y: new.height / 2))

        try await library.setLocked(try #require(trashed.notebookID), true)
        #expect(await library.cover(of: try #require(try await library.store.listTrash().first).item, setting: .matchApp, themeIsDark: false) == nil)
    }

    @Test("A save moves the version, and the new cover carries the stroke")
    func saveMovesTheCover() async throws {
        let (scratch, library) = try makeLibrary("cover-save")
        defer { withExtendedLifetime(scratch) {} }
        let created = try await library.store.createNotebook(named: "Inked", in: "")
        let blank = try #require(await library.cover(of: created, setting: .matchApp, themeIsDark: false))
        let source = try await library.store.coverSource(of: try #require(created.notebookID))
        #expect(source.version == created.mark)

        guard case .opened(let notebook) = await library.checkout(created.relativePath, schedule: fast) else { Issue.record("open failed"); return }
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let open = try #require(await library.cover(of: created, setting: .matchApp, themeIsDark: false))
        #expect(open === (await notebook.thumbnail(of: page)))
        #expect(await notebook.close() == .clean)
        library.release(created.relativePath)

        let saved = try await listed(library, created.relativePath)
        #expect(saved.modifiedAt > created.modifiedAt)
        let inked = try #require(await library.cover(of: saved, setting: .matchApp, themeIsDark: false))
        #expect(inked !== blank)
        let scale = Double(Renderer.thumbnailPixels(for: .letter).height) / PageGeometry.letter.height
        let onStroke = luminance(of: inked, x: Int(40 * scale), y: Int(10 * scale))
        let offStroke = luminance(of: inked, x: inked.width / 2, y: inked.height / 2)
        #expect(onStroke < offStroke)
        #expect(luminance(of: blank, x: Int(40 * scale), y: Int(10 * scale)) == offStroke)
    }
}
