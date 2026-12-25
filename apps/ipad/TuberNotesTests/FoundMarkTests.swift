import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes
import UIKit

/// Where a search opened a page, marked for a moment: no part of the page.
@Suite("Canvas: the mark on what a search found", .serialized)
@MainActor
final class FoundMarkTests: HostingSuite {
    private let words = CGRect(x: 300, y: 640, width: 80, height: 18)

    /// One page on the screen, drawn, with the pen in hand.
    private func drawnPage(_ reporter: RecordingReporter) async throws -> (PagedCanvasController, PageID, PageCanvasController) {
        let live = try livePage(reporter, layers: [], tool: testEnvironment.tool)
        try await waitUntil { live.2.surface.hasDrawn }
        return live
    }

    @Test("It is over the words, under no touch, and gone at the Pencil's first touch, which writes as ever")
    func thePencil() async throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try await drawnPage(reporter)
        runtime.mark([words], on: page)
        let mark = try #require(canvas.foundMark)
        #expect(mark.frame.contains(words) && mark.superview === canvas.overlayView)
        #expect(!mark.isUserInteractionEnabled && mark.accessibilityElementsHidden)
        #expect(canvas.overlayView.hitTest(CGPoint(x: words.midX, y: words.midY), with: nil) !== mark)
        #expect(reporter.inkChanges.isEmpty && reporter.sequence.allSatisfy { !$0.hasPrefix("layer") })
        penDown(on: canvas, at: CGPoint(x: words.midX, y: words.midY))
        #expect(canvas.foundMark == nil, "gone as the Pencil lands")
        penMoves(on: canvas, through: [CGPoint(x: 350, y: 660), CGPoint(x: 380, y: 670)])
        penUp(on: canvas, at: CGPoint(x: 400, y: 680))
        #expect(reporter.inkChanges.last?.ink.strokes.count == 1, "and the stroke is a stroke")
        _ = runtime.retireAll()
    }

    @Test("A tap, a pan, a pinch, another tool and another mark each take it away")
    func otherTouches() async throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try await drawnPage(reporter)
        func isGone(after act: () -> Void) throws {
            runtime.mark([words], on: page)
            try #require(canvas.foundMark != nil)
            act()
            #expect(canvas.foundMark == nil)
        }
        try isGone { canvas.tapped(at: CGPoint(x: 10, y: 10), withFinger: true) }
        try isGone { canvas.scrollViewWillBeginDragging(canvas.scrollView) }
        try isGone { canvas.scrollViewWillBeginZooming(canvas.scrollView, with: nil) }
        try isGone { runtime.scrollViewWillBeginDragging(runtime.scrollView) }
        try isGone { canvas.apply(tool: .lasso(.freehand)) }
        runtime.mark([words], on: page)
        let first = canvas.foundMark
        runtime.mark([words.offsetBy(dx: 0, dy: -200)], on: page)
        #expect(canvas.foundMark != nil && canvas.foundMark !== first)
        _ = runtime.retireAll()
    }

    @Test("A page laid out at another size drops it at once, one already leaving too")
    func rotation() async throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try await drawnPage(reporter)
        runtime.mark([words], on: page)
        runtime.mark([words.offsetBy(dx: 0, dy: -200)], on: page)
        try #require(canvas.overlayView.subviews.count { $0 is FoundMark } == 2, "the first is on its way out")
        let size = runtime.view.bounds.size
        runtime.view.frame.size = CGSize(width: size.height, height: size.width)
        runtime.view.layoutIfNeeded()
        #expect(canvas.foundMark == nil && !canvas.overlayView.subviews.contains { $0 is FoundMark })
        _ = runtime.retireAll()
    }

    @Test("It leaves by itself")
    func leaving() async throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try await drawnPage(reporter)
        runtime.mark([words], on: page)
        #expect(canvas.foundMark != nil)
        try await waitUntil(.seconds(8)) { canvas.foundMark == nil }
        _ = runtime.retireAll()
    }

    @Test("Another page is turned to first and marked when it is drawn, and a finger on the pages calls it off")
    func anotherPage() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(6)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        runtime.mark([words], on: pages[4].id)
        #expect(runtime.canvases.values.allSatisfy { $0.foundMark == nil }, "not on a page that is not there yet")
        for page in pages.dropFirst() { installBlank(page.id, on: runtime) }
        try await waitUntil { runtime.canvases[pages[4].id]?.foundMark != nil }
        #expect(runtime.currentPageID == pages[4].id)

        runtime.mark([words], on: pages[0].id)
        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        settle(runtime, at: 4)
        try await Task.sleep(for: .milliseconds(300))
        #expect(runtime.canvases.values.allSatisfy { $0.foundMark == nil })
        _ = runtime.retireAll()
    }

    @Test("Zoomed in, the page moves to have it in sight, clear of the bars, at the zoom it had")
    func inSight() async throws {
        let reporter = RecordingReporter()
        let (runtime, page, canvas) = try await drawnPage(reporter)
        runtime.setChromeInsets(UIEdgeInsets(top: 90, left: 0, bottom: 20, right: 0), toolbar: .zero)
        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale * 3, animated: false)
        canvas.scrollView.contentOffset = .zero
        let zoom = canvas.zoomScale
        runtime.mark([words], on: page)
        canvas.view.layoutIfNeeded()
        let shown = canvas.pageView.convert(words, to: canvas.view)
        #expect(canvas.zoomScale == zoom)
        #expect(shown.minY >= 90 && shown.maxY <= canvas.view.bounds.maxY - 20 && shown.minX >= 0 && shown.maxX <= canvas.view.bounds.maxX, "\(shown)")
        #expect(canvas.foundMark == nil, "not while the page is on its way")
        try await waitUntil { canvas.foundMark != nil }
        _ = runtime.retireAll()
    }

    @Test("In a continuous strip it is brought into sight, however far down its page it is")
    func inAStrip() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter, scrolling: PageScrolling(direction: .vertical, turning: .continuous))
        let pages = descriptors(5)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        let low = CGRect(x: 300, y: 740, width: 80, height: 18)
        runtime.mark([low], on: pages[2].id)
        // Not on the way there: the page is on the screen before it is in
        // place, and a page of it may draw its first frame then.
        try await waitUntil {
            runtime.showPendingMark()
            return runtime.canvases[pages[2].id]?.foundMark != nil
        }
        let canvas = try #require(runtime.canvases[pages[2].id])
        let shown = canvas.pageView.convert(low, to: runtime.view)
        #expect(runtime.view.bounds.contains(shown), "\(shown)")
        _ = runtime.retireAll()
    }

    @Test("A slide that ends after its notebook has closed turns no page")
    func closedOnTheWay() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter, scrolling: PageScrolling(direction: .vertical, turning: .continuous))
        let pages = descriptors(5)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        runtime.mark([words], on: pages[2].id)
        _ = runtime.retireAll()
        let turned = reporter.becameCurrent
        runtime.scrollView.setContentOffset(runtime.restingOffset(at: 2), animated: false)
        runtime.scrollViewDidEndScrollingAnimation(runtime.scrollView)
        #expect(reporter.becameCurrent == turned)
    }

    @Test("On a board it is looked at, wherever it is, near enough to read")
    func onABoard() async throws {
        let reporter = RecordingReporter()
        let board = PageDescriptor(id: PageID(), geometry: .board, board: .dotted)
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        runtime.setPages([board], seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: board.id)
        host(runtime)
        installBlank(board.id, on: runtime)
        runtime.view.layoutIfNeeded()
        let canvas = try #require(runtime.canvases[board.id])
        try await waitUntil { canvas.surface.hasDrawn }
        let far = CGRect(x: 21_000, y: -9_000, width: 30, height: 5)
        runtime.mark([far], on: board.id)
        canvas.view.layoutIfNeeded()
        let shown = canvas.pageView.convert(far, to: canvas.view)
        #expect(canvas.view.bounds.contains(shown) && shown.height >= 17, "\(shown)")
        try await waitUntil { canvas.foundMark != nil }
        _ = runtime.retireAll()
    }

    @Test("It is nowhere in the notebook: nothing to save, nothing to undo, nothing in a picture or an export")
    func noPartOfThePage() async throws {
        func export(_ editor: EditorViewModel) async throws -> Data {
            editor.export(EditorViewModel.ExportRequest(format: .image, pages: [1], name: "Notes"))
            try await waitUntil { !editor.exportedFiles.isEmpty }
            defer { editor.clearExport() }
            return editor.exportedFiles[0].data
        }
        let bench = try LibraryBench()
        _ = try await bench.add("Notes", [[textLayer("it converges", x: 40, y: 40)], []])
        let (editor, notebook) = try await bench.open("Notes.tubernotes")
        let page = notebook.pageIDs[0]
        guard let runtime = editor.canvasHost as? PagedCanvasController else { Issue.record("the canvas is another"); return }
        host(runtime)
        try await waitUntil { notebook.state(of: page)?.content != nil && runtime.canvases[page]?.surface.hasDrawn == true }
        let before = try #require(await editor.picture(of: page, region: nil, width: 400, height: 518))
        let exported = try await export(editor)
        let changes = (editor.canUndo, notebook.dirtyPageCount)
        #expect(editor.show([PageRect(x: 40, y: 40, width: 90, height: 20)], on: page))
        try await waitUntil { runtime.canvases[page]?.foundMark != nil }
        #expect(await editor.picture(of: page, region: nil, width: 400, height: 518) == before)
        #expect(try await export(editor) == exported)
        #expect(changes == (editor.canUndo, notebook.dirtyPageCount) && notebook.dirtyPageCount == 0 && !editor.canUndo)
        #expect(!editor.show([PageRect(x: 0, y: 0, width: 9, height: 9)], on: PageID()), "a page it has not is not gone to")
        #expect(await editor.close() == .clean)
    }
}
