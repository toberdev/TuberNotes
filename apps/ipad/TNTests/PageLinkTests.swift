import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
import CoreText

@Suite("Links to pages: what they say, and how large they are")
struct PageLinkTests {
    private static let old = PageRect(x: 48, y: 48, width: 160, height: 44)

    private func link(_ target: LinkTarget = .internalPage(PageID()), in rect: PageRect = old, saying words: String) -> Layer {
        Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: rect, target: target, label: LinkLabel(words, on: .letter))))
    }

    @Test("A link from before is drawn small in the rect it has, and nothing in its file changes")
    func oldOnes() throws {
        let target = LinkTarget.internalPage(PageID())
        let before = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: Self.old, target: target)))
        let bytes = try LayerFile.encode(before)
        let read = try LayerFile.decode(bytes, expecting: before.id).get()
        #expect(read == before)
        let named = [read].naming(on: .letter) { _ in "Page 12" }[0]
        #expect(try LayerFile.encode(named) == bytes, "what it says is never written")
        guard case .link(let shown) = named.payload else { return }
        #expect(shown.shown.height == 22 && shown.shown.x == 48 && shown.shown.y == 59 && shown.rect == Self.old)
        #expect((60...90).contains(shown.shown.width), "as wide as its words: \(shown.shown.width)")
        #expect(named.placement == .unitSquare(to: shown.shown), "framed as it is seen")
    }

    /// Whether all of what `link` says is there to read.
    private func isWhole(_ link: LinkLayer) throws -> Bool {
        let whole = LinkLayer(rect: PageRect(x: 0, y: 0, width: 4_000, height: 44), target: link.target, label: link.label)
        return try CTLineGetGlyphCount(#require(Renderer.linkWords(link, appearance: .light))) == CTLineGetGlyphCount(#require(Renderer.linkWords(whole, appearance: .light)))
    }

    @Test("A label is as wide as its words, past the end of a short rect, to half the page, and never off it")
    func sizes() throws {
        func made(_ words: String, in rect: PageRect = Self.old) -> LinkLayer {
            LinkLayer(rect: rect, target: .internalPage(PageID()), label: LinkLabel(words, on: .letter))
        }
        // Whole at every size a link is drawn at.
        for words in ["Lecture", "Page 1", "Page 128", "Biology", "WWWW", "ill", "\u{6709}\u{673A}\u{5316}\u{5B66}", "Missing page"] {
            for height in [22.0, 44, 60, 88, 200] {
                let link = made(words, in: PageRect(x: 10, y: 10, width: height, height: height))
                #expect(try link.shown.width >= 305 || isWhole(link), "\(words) at \(height)")
            }
        }
        let long = made("Organic chemistry, second semester, lecture notes and problem sets")
        #expect(long.shown.width == 306 && long.rect.width == 160)
        #expect(try !isWhole(long))
        #expect(try isWhole(made("Organic chemistry, second semester")))
        for words in ["Page 1", "Page 128", "Project map"] {
            #expect(try isWhole(LinkLayer(rect: Self.old, target: .internalPage(PageID()), label: LinkLabel(words, on: .board))), "\(words) on a board")
        }
        #expect(made("Organic chemistry, second semester").shown.width > 200, "past the end of the rect it has")

        // Back from the page's edge, and where it is seen is where it is.
        let edge = made("Organic chemistry, second semester", in: PageRect(x: 440, y: 48, width: 160, height: 44))
        #expect(edge.shown.x < 440 && abs(edge.shown.x + edge.shown.width - 612) < 1e-9)
        let layer = Layer(id: LayerID(), transform: .identity, payload: .link(edge))
        #expect(layer.placement == .unitSquare(to: edge.shown))
        let along = try #require(layer.moved(by: .translation(x: -100, y: 0)))
        #expect(abs(along.placement.tx - (edge.shown.x - 100)) < 1e-9, "moved from where it is seen")

        let short = made("Page 1"), large = made("Page 1", in: PageRect(x: 0, y: 0, width: 320, height: 88))
        #expect(large.shown.height == 44 && abs(large.shown.width - 2 * short.shown.width) < 1e-9)
        let moved = short.moved(showing: PagePoint(x: 200, y: 300))
        #expect(moved.shown.x == 200 && abs(moved.shown.y - 300) < 1e-9 && moved.rect.height == 44)
        let carried = try #require(link(saying: "Page 1").moved(by: PageSpaceTransform(CGAffineTransform(scaleX: 2, y: 2))))
        #expect(abs(carried.placement.a - short.shown.width * 2) < 1e-9)

        // A board has no edge near, and half a page is as long as one gets.
        let board = LinkLayer(rect: Self.old, target: .internalPage(PageID()), label: LinkLabel(String(repeating: "Lecture ", count: 20), on: .board))
        #expect(board.shown.width == 22 * LinkLook.longest)
    }

    @MainActor
    @Test("A new link has the whole of a name, beside the page's edge too, and so has one from before with a rect too short for it")
    func whole() async throws {
        let open = try await Open("link-whole"), notebook = open.notebook, page = notebook.pageIDs[0], other = NotebookID(), name = "Organic chemistry, second semester"
        notebook.name(notebooks: [other: name])
        await open.editor.addLink(to: .externalPage(notebook: other, page: PageID()))
        let target = LinkTarget.externalPage(notebook: other, page: PageID())
        try notebook.addLinkLayer(on: page, rect: PageRect(x: 560, y: 600, width: 160, height: 44), target: target)
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 2)
        for layer in notebook.shown(layers, on: page) {
            guard case .link(let link) = layer.payload else { return }
            #expect(try link.label.words == name && isWhole(link))
            #expect(link.shown.x >= 0 && link.shown.x + link.shown.width <= 612)
        }
        // Moved with others it goes as far as they do, and is kept without
        // its words.
        let was = try #require(notebook.shown(layers, on: page).last)
        #expect(notebook.editSelection(on: page, .layer(was.id), edit: .transform(.translation(x: -60, y: 20))) == .accepted(.layer(was.id)))
        let after = try #require(notebook.state(of: page)?.content?.layers), now = try #require(notebook.shown(after, on: page).last)
        #expect(abs(now.placement.tx - was.placement.tx + 60) < 1e-9 && abs(now.placement.ty - was.placement.ty - 20) < 1e-9)
        #expect(after.last == after.last?.unnamed)
        _ = await open.editor.close()
    }

    @Test("On the page only a wash and thin lines are over what is there")
    func readable() async throws {
        let scratch = try Scratch("link-drawn")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let geometry = PageGeometry.letter
        let paper = Paper.drawn(.blank), layer = link(saying: "Page 12")
        for appearance in PageAppearance.allCases {
            let with = await notebook.renderer.composite(geometry: geometry, paper: paper, layers: [layer], scale: 2, appearance: appearance)
            let without = await notebook.renderer.composite(geometry: geometry, paper: paper, layers: [], scale: 2, appearance: appearance)
            let picture = try #require(with), bare = try #require(without)
            let across = 94...300, down = 116...164
            func pixels(_ image: CGImage) -> [UInt8] { Array(image.dataProvider!.data! as Data) }
            let drawn = pixels(picture.image), empty = pixels(bare.image), row = picture.image.bytesPerRow
            var touched = 0, strong = 0, outside = 0
            for y in 0..<picture.image.height {
                for x in 0..<picture.image.width {
                    let at = y * row + x * 4
                    var far = 0
                    for part in 0..<4 { far = max(far, abs(Int(drawn[at + part]) - Int(empty[at + part]))) }
                    guard far > 2 else { continue }
                    touched += 1
                    if far > 60 { strong += 1 }
                    if !across.contains(x) || !down.contains(y) { outside += 1 }
                }
            }
            #expect(touched > 1_000 && outside == 0, "\(appearance): \(touched) drawn, \(outside) outside the label")
            #expect(strong * 4 < touched, "\(appearance): \(strong) of \(touched) hide what is under them")
        }
    }

    @MainActor
    private struct Open {
        let scratch: Scratch
        let notebook: Notebook
        let binding: EditorBinding
        let editor: EditorViewModel
        let surface: RecordingSurface

        init(_ name: String) async throws {
            scratch = try Scratch(name)
            notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
            surface = RecordingSurface()
            binding = EditorBinding(notebook: notebook, surface: surface)
            editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
            let page = notebook.pageIDs[0], notebook = notebook
            binding.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
        }

        /// What the links on `page` say, as it was last drawn.
        func said(on page: PageID) -> [String] {
            notebook.shown(notebook.state(of: page)?.content?.layers ?? [], on: page).compactMap { if case .link(let link) = $0.payload { link.label.words } else { nil } }
        }
    }

    @MainActor
    @Test("A link says its page's number as the pages move, and that the page was deleted, and each time is drawn again")
    func numbers() async throws {
        let open = try await Open("link-numbers"), notebook = open.notebook, editor = open.editor, first = notebook.pageIDs[0]
        editor.addPage(after: notebook.pageIDs.last!)
        editor.addPage(after: notebook.pageIDs.last!)
        let pages = notebook.pageIDs
        #expect(pages.count == 3 && pages[0] == first)
        open.binding.pageBecameCurrent(first)
        await editor.addLink(to: .internalPage(pages[2]))
        #expect(open.said(on: first) == ["Page 3"])
        func drawings() -> UInt64 { notebook.state(of: first)?.content?.renderGeneration ?? 0 }

        var last = drawings()
        func moved(_ words: String, _ what: Comment) {
            #expect(open.said(on: first) == [words], what)
            #expect(drawings() > last, what)
            last = drawings()
        }
        editor.movePage(pages[2], before: pages[1])
        moved("Page 2", "moved")
        editor.movePageToTrash(pages[2])
        moved("Deleted page", "in the trash")
        editor.undo()
        moved("Page 2", "and back")
        let settled = drawings()
        editor.movePage(pages[1], before: pages[1])
        open.binding.drain()
        #expect(drawings() == settled, "nothing moved, nothing drawn")
        _ = await editor.close()
    }

    @MainActor
    @Test("A link to another notebook says its name, a new one when it is renamed, and nothing is written for it")
    func names() async throws {
        let open = try await Open("link-names"), notebook = open.notebook, page = notebook.pageIDs[0], other = NotebookID()
        await open.editor.addLink(to: .externalPage(notebook: other, page: PageID()))
        #expect(open.said(on: page) == ["Another notebook"])
        let version = notebook.contentVersion(of: page), drawn = notebook.state(of: page)?.content?.renderGeneration
        notebook.name(notebooks: [other: "Biology"])
        #expect(open.said(on: page) == ["Biology"])
        #expect(notebook.contentVersion(of: page) == version && notebook.state(of: page)?.content?.renderGeneration != drawn)
        let again = notebook.state(of: page)?.content?.renderGeneration
        notebook.name(notebooks: [other: "Biology", NotebookID(): "Chemistry"])
        #expect(notebook.state(of: page)?.content?.renderGeneration == again, "one no link goes to draws nothing")
        #expect(await notebook.revision(of: page)?.layers.first.map(\.placement) == notebook.shown(notebook.state(of: page)!.content!.layers, on: page).first?.placement)
        _ = await open.editor.close()
    }

    @MainActor
    @Test("A new link goes where the page is clear, beneath the ink, and is selected; a drag puts it where it was let go")
    func placed() async throws {
        let open = try await Open("link-placed"), notebook = open.notebook, page = notebook.pageIDs[0]
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 3))
        await open.editor.addLink(to: .internalPage(page))
        let content = try #require(notebook.state(of: page)?.content), layer = try #require(content.layers.first)
        #expect(layer.raised == nil)
        let label = try #require(notebook.shown(content.layers, on: page).first).placement
        let place = CGRect(x: label.tx, y: label.ty, width: label.a, height: label.d)
        #expect(!content.ink.strokes.contains { $0.bounds.intersects(place) })
        #expect(open.surface.inserted == [layer.id])
        #expect(notebook.moveRectLayer(on: page, layer: layer.id, to: PagePoint(x: 100, y: 200)) == .accepted)
        let moved = try #require(notebook.state(of: page)?.content?.layers.first).placement
        #expect(moved.tx == 100 && abs(moved.ty - 200) < 1e-9)
        _ = await open.editor.close()
    }
}
