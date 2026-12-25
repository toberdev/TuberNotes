import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// The links in a PDF under a finger: where they are on a page however it
/// is turned, what covers them, and what never opens one.
@Suite("Canvas runtime: links in a PDF")
@MainActor
final class TNCanvasLinkTests: HostingSuite {
    private let asset = AssetRef(id: AssetID(), format: .pdf)
    private let site = PageLinkTarget.address(WebAddress("https://example.com")!)
    private var place: PDFPlace { PDFPlace(asset: asset, page: 0) }

    /// A link over the second quarter along and the first tenth down.
    private var link: PDFLink { PDFLink(areas: [CGRect(x: 0.25, y: 0.1, width: 0.25, height: 0.1)], target: site) }

    /// A page of `geometry` whose paper is the PDF page the link is on.
    private func live(_ reporter: RecordingReporter, geometry: PageGeometry = .letter, layers: [Layer] = [], tool: CanvasTool = .pen(testPen)) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let runtime = hosted(reporter), page = PageDescriptor(id: PageID(), geometry: geometry)
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        installBlank(page.id, on: runtime, layers: layers)
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))
        runtime.setLinks(PageLinks(paper: place, links: [place: [link]]), on: page.id)
        return (runtime, page.id, try #require(runtime.canvases[page.id]))
    }

    /// The middle of the link on a letter page.
    private let onLink = CGPoint(x: 612 * 0.375, y: 792 * 0.15)

    @Test("A finger's tap reports the link it is on, with a pen or an eraser, once; the Pencil's is a dot")
    func taps() throws {
        for tool in [CanvasTool.pen(testPen), .eraser(CanvasEraser(.stroke, diameter: 30))] {
            let reporter = RecordingReporter()
            let (runtime, page, canvas) = try live(reporter, tool: tool)
            canvas.tapped(at: onLink)
            canvas.tapped(at: CGPoint(x: 500, y: 700), withFinger: true)
            #expect(reporter.touches.isEmpty)
            canvas.tapped(at: onLink, withFinger: true)
            canvas.doubleTapped(at: onLink)
            #expect(reporter.touches.map(\.touch) == [.tap] && reporter.touches[0].page == page && reporter.touches[0].link.target == site)
            #expect(reporter.textBoxRequests.isEmpty, "the second tap of two opens no text")
            _ = runtime.retireAll()
        }
    }

    @Test("Its frame is the window's, over the words it is on")
    func frameInWindow() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try live(reporter)
        canvas.tapped(at: onLink, withFinger: true)
        let own = CGRect(x: 612 * 0.25, y: 792 * 0.1, width: 612 * 0.25, height: 792 * 0.1)
        let frame = try #require(reporter.touches.first?.link.frame), there = canvas.pageView.convert(own, to: nil)
        #expect(abs(frame.minX - there.minX) < 0.5 && abs(frame.maxY - there.maxY) < 0.5, "\(frame) for \(there)")
        _ = runtime.retireAll()
    }

    @Test("On a page turned round, the link is under the finger where the paper has it", arguments: PageRotation.allCases)
    func turned(rotation: PageRotation) throws {
        let reporter = RecordingReporter(), upright = PageGeometry.letter
        let geometry = upright.rotated(by: rotation)
        let (runtime, _, canvas) = try live(reporter, geometry: geometry)
        let at = geometry.paperPlacement.apply(x: 0.375, y: 0.15), wrong = geometry.paperPlacement.apply(x: 0.75, y: 0.85)
        canvas.tapped(at: CGPoint(x: wrong.x, y: wrong.y), withFinger: true)
        #expect(reporter.touches.isEmpty)
        canvas.tapped(at: CGPoint(x: at.x, y: at.y), withFinger: true)
        #expect(reporter.touches.count == 1, "\(rotation) at \(at)")
        _ = runtime.retireAll()
    }

    @Test("A PDF page put on the page as a clipping has its links where it lies, turned and made smaller")
    func clipping() throws {
        let reporter = RecordingReporter()
        let placement = PageSpaceTransform(a: 0, b: 200, c: -300, d: 0, tx: 400, ty: 100)
        let own = Layer(id: LayerID(), transform: placement, payload: .pdf(PDFLayer(asset: asset, sourcePageIndex: 0, sourceExtent: SourceExtent(x: 0, y: 0, width: 612, height: 792, rotation: 0))))
        let (runtime, page, canvas) = try live(reporter, layers: [own])
        // The paper is plain: only the clipping has links.
        runtime.setLinks(PageLinks(paper: nil, links: [place: [link]]), on: page)
        let at = own.placement.apply(x: 0.375, y: 0.15)
        canvas.tapped(at: CGPoint(x: at.x, y: at.y), withFinger: true)
        #expect(reporter.touches.count == 1)
        canvas.tapped(at: onLink, withFinger: true)
        #expect(reporter.touches.count == 1, "the paper's place for it is not the clipping's")
        _ = runtime.retireAll()
    }

    @Test("What lies over a link hides it, and a link layer over it goes where it goes")
    func covered() throws {
        let reporter = RecordingReporter(), box = textLayer("over", x: 140, y: 60, width: 200, height: 120)
        let (runtime, _, canvas) = try live(reporter, layers: [box])
        canvas.tapped(at: onLink, withFinger: true)
        canvas.pressImage(at: onLink)
        #expect(reporter.touches.isEmpty)
        _ = runtime.retireAll()
        let other = RecordingReporter(), layer = linkLayer(x: onLink.x - 10, y: onLink.y - 20)
        let (second, _, page) = try live(other, layers: [layer])
        page.tapped(at: onLink, withFinger: true)
        #expect(other.touches.isEmpty && other.links.map(\.layer) == [layer.id])
        _ = second.retireAll()
    }

    @Test("The text tool types over one, and the lasso opens it on bare paper alone")
    func otherTools() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try live(reporter, tool: .text(.body, .leading))
        canvas.tapped(at: onLink, withFinger: true)
        #expect(reporter.touches.isEmpty && reporter.textBoxRequests.count == 1)
        _ = runtime.retireAll()
        let other = RecordingReporter()
        let (second, _, page) = try live(other, layers: [imageLayer(x: 100, y: 400)], tool: .lasso(.freehand))
        page.tapped(at: CGPoint(x: 120, y: 420), withFinger: true)
        page.tapped(at: onLink, withFinger: true)
        #expect(other.touches.isEmpty, "a tap with something selected puts it down")
        page.tapped(at: onLink)
        #expect(other.touches.isEmpty)
        page.tapped(at: onLink, withFinger: true)
        #expect(other.touches.map(\.touch) == [.tap])
        _ = second.retireAll()
    }

    @Test("A press held shows a link, unless something that can be picked up is over it")
    func held() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try live(reporter)
        canvas.pressImage(at: CGPoint(x: 500, y: 700))
        #expect(reporter.touches.isEmpty)
        canvas.pressImage(at: onLink)
        #expect(reporter.touches.map(\.touch) == [.hold])
        _ = runtime.retireAll()
    }

    @Test("A hand resting while the Pencil writes, or just after, opens nothing")
    func palm() async throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try live(reporter)
        canvas.received(.began, real: [penSample(CGPoint(x: 100, y: 500))], pencil: true)
        canvas.tapped(at: onLink, withFinger: true)
        canvas.received(.moved, real: [penSample(CGPoint(x: 200, y: 500), t: 0.01)], pencil: true)
        canvas.received(.ended, real: [penSample(CGPoint(x: 300, y: 500), t: 0.02)], pencil: true)
        canvas.tapped(at: onLink, withFinger: true)
        canvas.pressImage(at: onLink)
        #expect(reporter.touches.isEmpty)
        canvas.fingerLanded = CACurrentMediaTime()
        try await Task.sleep(for: .milliseconds(600))
        canvas.tapped(at: onLink, withFinger: true)
        canvas.pressImage(at: onLink)
        #expect(reporter.touches.isEmpty, "it came down then, and only lifts now")
        canvas.fingerLanded = CACurrentMediaTime()
        canvas.tapped(at: onLink, withFinger: true)
        #expect(reporter.touches.count == 1)
        _ = runtime.retireAll()
    }

    @Test("A fingertip a little off a link is on it, by as much on the glass at any zoom")
    func reach() throws {
        let reporter = RecordingReporter()
        let (runtime, _, canvas) = try live(reporter)
        let zoom = canvas.scrollView.zoomScale, below = 792 * 0.2
        canvas.tapped(at: CGPoint(x: onLink.x, y: below + 12 / zoom), withFinger: true)
        #expect(reporter.touches.isEmpty)
        canvas.tapped(at: CGPoint(x: onLink.x, y: below + 6 / zoom), withFinger: true)
        #expect(reporter.touches.count == 1)
        _ = runtime.retireAll()
    }

    @Test("A canvas built later has its page's links, and one whose page is gone has none")
    func keptForLater() throws {
        let reporter = RecordingReporter(), runtime = hosted(reporter), pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.apply(testEnvironment)
        runtime.setLinks(PageLinks(paper: place, links: [place: [link]]), on: pages[1].id)
        #expect(runtime.links.isEmpty, "a page with no content is told nothing")
        installBlank(pages[0].id, on: runtime)
        installBlank(pages[1].id, on: runtime)
        runtime.setLinks(PageLinks(paper: place, links: [place: [link]]), on: pages[1].id)
        settle(runtime, at: 1)
        #expect(runtime.canvases[pages[1].id]?.pdfLink(at: onLink)?.target == site)
        _ = runtime.retireAll()
    }

    // MARK: Typed

    @Test("The text a press on linked words picks up offers to open, copy and edit the link, and any other word does not")
    func typedMenu() throws {
        let reporter = RecordingReporter(), style = TextStyle.body.linked("https://example.com/a")
        let words = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 100, y: 200, width: 300, height: 24),
            runs: [TextRun(string: "Read ", style: .body), TextRun(string: "this page", style: style)], alignment: .leading
        )))
        let (runtime, _, canvas) = try live(reporter, layers: [words])
        canvas.pressImage(at: CGPoint(x: 160, y: 210))
        let titles = selectionFrame(on: canvas)?.menuActions().map(\.title) ?? []
        #expect(titles.prefix(3) == ["Open example.com", "Copy link", "Edit link"], "\(titles)")
        #expect(reporter.touches.isEmpty, "the menu asks first")
        canvas.pressImage(at: CGPoint(x: 105, y: 210))
        #expect(selectionFrame(on: canvas)?.menuActions().contains { $0.title.hasPrefix("Open") } == false)
        _ = runtime.retireAll()
    }

    @Test("Link in the bar asks beside the words, changes what was selected when it was pressed, and one undo takes it back")
    func barAsks() throws {
        let reporter = RecordingReporter(), words = textLayer("read this page", x: 100, y: 200)
        guard case .text(let text) = words.payload else { return }
        let (runtime, page, canvas) = try live(reporter, layers: [words], tool: .text(.body, .leading))
        canvas.tapped(at: CGPoint(x: 110, y: 210), withFinger: true)
        runtime.beginTextEditing(on: page, TextEditStart(layer: words.id, text: text))
        let view = try #require(canvas.overlayView.subviews.compactMap { $0 as? TextEditingView }.first)
        let bar = try #require(view.inputAccessoryView as? TextBar), button = try #require(bar.button(.link))
        view.selectedRange = NSRange(location: 5, length: 9)
        view.delegate?.textViewDidChangeSelection?(view)
        #expect(button.isEnabled && !button.isSelected)
        button.sendActions(for: .primaryActionTriggered)
        let asked = try #require(reporter.addressing)
        #expect(asked.held == nil && !asked.frame.isEmpty)
        view.selectedRange = NSRange(location: 0, length: 0)
        RunLoop.main.run(until: Date())
        asked.choose("https://example.com")
        RunLoop.main.run(until: Date())
        #expect(TextRun.merging(view.committedLayer.runs).map(\.link) == [nil, "https://example.com"])
        #expect(button.isSelected)
        asked.end()
        #expect(view.selectedRange == NSRange(location: 5, length: 9))
        // The caret in the link is about the whole of it.
        view.selectedRange = NSRange(location: 8, length: 0)
        button.sendActions(for: .primaryActionTriggered)
        #expect(reporter.addressing?.held == "https://example.com")
        reporter.addressing?.choose(nil)
        #expect(view.committedLayer.runs.allSatisfy { $0.link == nil })
        RunLoop.main.run(until: Date())
        view.undoManager?.undo()
        #expect(TextRun.merging(view.committedLayer.runs).map(\.link) == [nil, "https://example.com"])
        _ = runtime.retireAll()
        asked.choose("https://example.org")
        asked.end()
    }

    @Test("A link to a page, picked up with the lasso, has Edit link in its toolbar, and a picture has not")
    func editsAPageLink() throws {
        let reporter = RecordingReporter()
        let layer = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: PageRect(x: 300, y: 500, width: 160, height: 44), target: .internalPage(PageID()))))
        let picture = Layer(
            id: LayerID(), transform: PageSpaceTransform.placing(sourceWidth: 100, sourceHeight: 100, at: (100, 500), scale: 1),
            payload: .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: PixelSize(width: 100, height: 100)))
        )
        let (runtime, page, canvas) = try live(reporter, layers: [layer, picture], tool: .lasso(.freehand))
        func names() -> [String?] { (canvas.selectionBar?.buttons ?? []).map { $0.accessibilityLabel } }
        canvas.tapped(at: CGPoint(x: 150, y: 550))
        #expect(!names().contains("Edit link"))
        canvas.tapped(at: CGPoint(x: 320, y: 520))
        #expect(names().first == "Edit link", "\(names())")
        canvas.performSelectionAction(.editLink)
        #expect(reporter.linkTargetRequests.map(\.layer) == [layer.id] && reporter.linkTargetRequests.first?.page == page)
        #expect(canvas.selectionBar == nil && canvas.selection == nil, "out of the way of what comes up")

        canvas.finishLasso(.rectangle, through: [CGPoint(x: 280, y: 480), CGPoint(x: 480, y: 560)])
        #expect(names().first == "Edit link", "a loop round it is the same: \(names())")
        canvas.performSelectionAction(.editLink)
        #expect(reporter.linkTargetRequests.map(\.layer) == [layer.id, layer.id] && canvas.selection == nil)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 90, y: 480), CGPoint(x: 480, y: 620)])
        #expect(!names().contains("Edit link"), "with a picture, which has no address")
        _ = runtime.retireAll()
    }
}
