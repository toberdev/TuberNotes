import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// The canvas runtime, hosted.
///
/// What these can prove in a simulator is arithmetic, the diff, and the
/// reports. What they cannot prove is ink: there is no Apple Pencil here, so
/// stroke feel, the backdrop's registration under a pinch, and the undo
/// gesture's route through the responder chain are all a device's verdict and
/// are recorded as such in the code.
@Suite("Canvas runtime")
@MainActor
final class TNCanvasRuntimeTests: HostingSuite {
    // MARK: - Arithmetic

    @Test("A slot is one viewport wide, and every offset is slot width times index")
    func slotArithmetic() {
        let layout = SlotLayout(slot: CGSize(width: 800, height: 1000), pageCount: 6)

        #expect(layout.contentSize == CGSize(width: 4800, height: 1000))
        #expect(layout.frame(at: 2) == CGRect(x: 1600, y: 0, width: 800, height: 1000))
        #expect(layout.offset(at: 4) == CGPoint(x: 3200, y: 0))

        // A page varies inside its slot; the slot does not. US Letter in this
        // viewport is taller than it is wide, so the height is what fits.
        let fitted = PageFit.rect(.letter, in: layout.slot)
        #expect(abs(fitted.height - 1000) < 1e-6)
        #expect(fitted.width < 800)
        #expect(abs(PageFit.scale(.letter, in: layout.slot) - 1000 / 792) < 1e-9)

        // The append gesture, at the fraction the device measured.
        #expect(!layout.isPast(.end, at: CGPoint(x: 4000, y: 0)))
        #expect(!layout.isPast(.end, at: CGPoint(x: 4100, y: 0)))
        #expect(layout.isPast(.end, at: CGPoint(x: 4121, y: 0)))
    }

    @Test("A page fills the slot on the edge that binds and is centred on the other, whichever way round each is")
    func pageFitCentresOnTheFreeEdge() {
        // Both cases fit by the same ratio, 1032 over 842, so both have the
        // same free-edge length.
        let shortEdge: CGFloat = 595 * 1032 / 842

        let landscapeInPortrait = PageFit.rect(PageGeometry(width: 842, height: 595), in: CGSize(width: 1032, height: 1376))
        #expect(abs(landscapeInPortrait.width - 1032) < 1e-6)
        #expect(abs(landscapeInPortrait.height - shortEdge) < 1e-6)
        #expect(landscapeInPortrait.origin.x == 0)
        // The origin is rounded, so the centre is the nearest whole point.
        #expect(abs(landscapeInPortrait.origin.y - ((1376 - shortEdge) / 2).rounded()) < 1e-6)

        let portraitInLandscape = PageFit.rect(PageGeometry(width: 595, height: 842), in: CGSize(width: 1376, height: 1032))
        #expect(abs(portraitInLandscape.height - 1032) < 1e-6)
        #expect(abs(portraitInLandscape.width - shortEdge) < 1e-6)
        #expect(portraitInLandscape.origin.y == 0)
        #expect(abs(portraitInLandscape.origin.x - ((1376 - shortEdge) / 2).rounded()) < 1e-6)
    }

    @Test("The window is derived from the offset, rounded and clamped")
    func windowDerivation() {
        let layout = SlotLayout(slot: CGSize(width: 800, height: 1000), pageCount: 6)

        #expect(layout.settledIndex(at: .zero) == 0)
        #expect(layout.settledIndex(at: CGPoint(x: 2399, y: 0)) == 3)
        #expect(layout.settledIndex(at: CGPoint(x: 2401, y: 0)) == 3)
        // A rubber-banded offset is past the last slot and still describes the
        // last page.
        #expect(layout.settledIndex(at: CGPoint(x: 5200, y: 0)) == 5)
        #expect(layout.settledIndex(at: CGPoint(x: -300, y: 0)) == 0)

        #expect(layout.liveWindow(around: 3) == 2...4)
        #expect(layout.decodedWindow(around: 3) == 1...5)
        // Clamped at both ends rather than wrapped or short.
        #expect(layout.liveWindow(around: 0) == 0...1)
        #expect(layout.decodedWindow(around: 0) == 0...2)
        #expect(layout.liveWindow(around: 5) == 4...5)
        #expect(layout.decodedWindow(around: 5) == 3...5)

        let empty = SlotLayout(slot: .zero, pageCount: 0)
        #expect(empty.settledIndex(at: .zero) == nil)
        #expect(empty.liveWindow(around: 0) == nil)
        #expect(empty.window(focus: 0, previous: nil, travel: 0) == nil)
    }

    @Test("The window holds the focus, its neighbours and the page past the next live, reaches four ahead the way the pages move and two behind, and lists them nearest first")
    func windowAroundTheFocus() {
        let layout = SlotLayout(slot: CGSize(width: 800, height: 1000), pageCount: 20)

        // Before the pages have moved: two either side, and live the page
        // past the next, forward.
        let still = layout.window(focus: 10, previous: 10, travel: 0)
        #expect(still?.live == [10, 11, 9, 12])
        #expect(still?.decoded == [10, 11, 9, 12, 8])

        // Moving forward, under a finger that has just passed the middle:
        // the page left stays live with its neighbour behind it.
        let forward = layout.window(focus: 11, previous: 10, travel: 1)
        #expect(Set(forward?.live ?? []) == Set(9...13))
        #expect(forward?.decoded == [11, 12, 10, 13, 9, 14, 15])

        let back = layout.window(focus: 9, previous: 10, travel: -1)
        #expect(Set(back?.live ?? []) == Set(7...11))
        #expect(back?.decoded == [9, 8, 10, 7, 11, 6, 5])

        // A jump keeps the page it leaves, alone, until the slide lands.
        let jump = layout.window(focus: 3, previous: 17, travel: -1)
        #expect(Set(jump?.live ?? []) == [1, 2, 3, 4, 17])
        #expect(Set(jump?.decoded ?? []) == Set(0...5).union([17]))

        // Clamped at both ends.
        #expect(layout.window(focus: 19, previous: 19, travel: 1)?.decoded == [19, 18, 17])
        #expect(layout.window(focus: 0, previous: 0, travel: -1)?.decoded == [0, 1, 2])
    }

    @Test("One slot per page, and the run is as wide as the pages it holds")
    func contentSizeCoversEveryPage() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        runtime.setPages(descriptors(4), seq: StructureSeq(1), answering: nil)

        #expect(runtime.scrollView.isPagingEnabled)
        #expect(runtime.scrollView.contentSize.width == runtime.scrollView.bounds.width * 4)
        #expect(runtime.scrollView.contentSize.height == runtime.scrollView.bounds.height)

        _ = runtime.retireAll()
    }

    @Test("The page turn is a finger's: the Pencil never reaches the paging pan")
    func pencilCannotTurnThePage() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let allowed = runtime.scrollView.panGestureRecognizer.allowedTouchTypes.map { UITouch.TouchType(rawValue: $0.intValue)! }

        #expect(!allowed.contains(.pencil))
        #expect(allowed.contains(.direct))
        #expect(allowed.contains(.indirectPointer))

        _ = runtime.retireAll()
    }

    // MARK: - The diff

    @Test("A page that leaves the list hands its ink over first")
    func setPagesRetiresDepartedPages() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for (index, page) in pages.enumerated() {
            runtime.installContent(
                .editable(
                    id: page.id,
                    ink: strokeDrawing(strokes: index + 1),
                    layers: [],
                    composite: nil,
                    inkSeq: InkSeq(UInt64(index + 1))
                )
            )
        }

        // Page 0 is current, so pages 0 and 1 are live, and page 2, the page
        // past the next. A placeholder that leaves reports no ink: the turn
        // back below says so.
        #expect(runtime.canvases.count == 3)
        reporter.retired.removeAll()

        runtime.setPages([pages[0]], seq: StructureSeq(2), answering: nil)

        // Both departures report, each with its own ink.
        #expect(Set(reporter.retired.map(\.page)) == [pages[1].id, pages[2].id])
        #expect(Dictionary(uniqueKeysWithValues: reporter.retired.map { ($0.page, $0.finalInk?.strokes.count) }) == [pages[1].id: 2, pages[2].id: 3])
        #expect(runtime.canvases.keys.map { $0 } == [pages[0].id])

        // The survivor keeps the canvas it had.
        #expect(runtime.canvases[pages[0].id] != nil)
        _ = runtime.retireAll()
    }

    @Test("When the page read goes with some before it, the one after it is read")
    func severalPagesGoAtOnce() {
        let runtime = hosted(RecordingReporter())
        let pages = descriptors(6)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        settle(runtime, at: 3)
        #expect(runtime.currentPageID == pages[3].id)
        runtime.setPages([pages[2], pages[4], pages[5]], seq: StructureSeq(2), answering: nil)
        #expect(runtime.currentPageID == pages[4].id)
        runtime.setPages([pages[2]], seq: StructureSeq(3), answering: nil)
        #expect(runtime.currentPageID == pages[2].id, "and at the end, the one before")
        _ = runtime.retireAll()
    }

    @Test("The page is the scroll view's zoomed content: page points, scaled by the zoom, where the scroll view shows it, over the ink's surface")
    func thePageFollowsTheScrollView() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        let zoom = canvas.scrollView.zoomScale
        #expect(canvas.scrollView.backgroundColor == .clear)
        let page = canvas.pageView
        #expect(page.bounds.size == CGSize(width: 612, height: 792))
        #expect(abs(page.frame.width - 612 * zoom) < 1e-6)
        #expect(abs(page.frame.height - 792 * zoom) < 1e-6)
        // The content's origin is where the scroll view shows it, which is
        // the negated offset; the inset only says where it may rest.
        let origin = canvas.view.convert(CGPoint.zero, from: page)
        #expect(abs(origin.x + canvas.scrollView.contentOffset.x) < 1e-6, "\(origin)")
        #expect(abs(origin.y + canvas.scrollView.contentOffset.y) < 1e-6, "\(origin)")
        #expect(origin.y > 0, "centred below the top, not at it: \(origin)")
        #expect(canvas.view.subviews.firstIndex(of: canvas.surface)! < canvas.view.subviews.firstIndex(of: canvas.scrollView)!)
        #expect(canvas.surface.frame == canvas.view.bounds, "the surface is the viewport, not the page")

        canvas.scrollView.zoomScale = zoom * 2
        canvas.scrollView.contentOffset = CGPoint(x: 40, y: 60)
        #expect(abs(page.frame.width - 612 * zoom * 2) < 1e-6)
        let moved = canvas.view.convert(CGPoint.zero, from: page)
        #expect(abs(moved.x + 40) < 1e-6 && abs(moved.y + 60) < 1e-6, "\(moved)")
        // A Pencil sample measured in the page view is in page points.
        #expect(abs(canvas.pageView.convert(CGPoint(x: 612, y: 792), to: canvas.scrollView).x - 612 * zoom * 2) < 1e-6)
        _ = runtime.retireAll()
    }

    @Test("An animated zoom is drawn as it animates: mid-spring the surface is between the two zooms, and at rest on the model's")
    func theSurfaceFollowsAnAnimatedZoom() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        // Something on the screen to animate from: a presentation layer
        // exists only once a frame has been committed.
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(50))
        let fit = canvas.scrollView.zoomScale
        #expect(canvas.shown.zoom == fit)

        // The same animation a pinch released past a limit springs back in.
        canvas.scrollView.setZoomScale(fit * 3, animated: true)
        #expect(canvas.scrollView.zoomScale == fit * 3, "the model jumps to the end at once")

        // Partway through, the surface shows a zoom between the two, and so
        // does the screen.
        var between = false
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while clock.now < deadline, canvas.pageView.layer.animationKeys()?.isEmpty == false {
            try await Task.sleep(for: .milliseconds(16))
            if canvas.shown.zoom > fit * 1.05, canvas.shown.zoom < fit * 2.95 { between = true }
        }
        #expect(between, "the surface was never told a zoom between \(fit) and \(fit * 3)")

        // At rest it is the model's place exactly.
        try await waitUntil { abs(canvas.shown.zoom - fit * 3) < 1e-9 }
        let origin = canvas.surface.convert(CGPoint.zero, from: canvas.pageView)
        #expect(canvas.shown.origin == origin)
        _ = runtime.retireAll()
    }

    @Test("The page's margins follow the zoom: at fit they centre it, and zoomed past the viewport there are none to pan onto")
    func theMarginsFollowTheZoom() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        canvas.setRoomPastEnd(false)
        let fit = canvas.scrollView.zoomScale
        let bounds = canvas.scrollView.bounds.size
        // Letter in this portrait viewport fits by width: margins above and below.
        #expect(canvas.scrollView.contentInset.top > 1)

        // A pinch's zoom, with no layout pass after it.
        canvas.scrollView.zoomScale = fit * 2
        #expect(canvas.scrollView.contentSize.height > bounds.height)
        #expect(canvas.scrollView.contentInset == .zero, "zoomed past the viewport, the page keeps no margin: \(canvas.scrollView.contentInset)")

        canvas.scrollView.zoomScale = fit
        let vertical = (bounds.height - canvas.scrollView.contentSize.height) / 2
        #expect(abs(canvas.scrollView.contentInset.top - vertical) < 1e-6)
        #expect(abs(canvas.scrollView.contentInset.bottom - vertical) < 1e-6)
        _ = runtime.retireAll()
    }

    // MARK: - The chrome over the page

    @Test("The chrome's insets take room from the fit and the centring, never more than their share")
    func pageFitKeepsClearOfTheChrome() {
        let slot = CGSize(width: 820, height: 1180)
        let insets = UIEdgeInsets(top: 88, left: 0, bottom: 20, right: 0)
        let clear = PageFit.clear(slot, insets: insets)
        #expect(clear == CGRect(x: 0, y: 88, width: 820, height: 1072))

        // Letter in what is left is still bound by its width, and centred in
        // the clear area rather than the slot.
        let fitted = PageFit.rect(.letter, in: slot, insets: insets)
        #expect(abs(fitted.width - 820) < 1e-6)
        #expect(abs(fitted.midY - clear.midY) <= 0.5)
        #expect(fitted.minY >= 88)

        // A sidebar on the leading side moves the page over and shrinks it.
        let beside = PageFit.rect(.letter, in: slot, insets: UIEdgeInsets(top: 88, left: 300, bottom: 20, right: 8))
        #expect(beside.minX >= 300)
        #expect(beside.maxX <= 812 + 0.5)

        // Insets past their share of a narrow window are scaled down together
        // to it, so a page always keeps a quarter of the slot.
        let narrow = PageFit.clear(CGSize(width: 320, height: 1180), insets: UIEdgeInsets(top: 0, left: 300, bottom: 0, right: 100))
        #expect(abs(narrow.width - 80) < 1e-6)
        #expect(abs(narrow.minX - 180) < 1e-6)
    }

    @Test("Told the chrome's insets, a page fits clear of them and can still be scrolled under them, and nothing clips")
    func thePageScrollsUnderTheChrome() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        canvas.setRoomPastEnd(false)
        let openFit = canvas.scrollView.zoomScale

        let insets = UIEdgeInsets(top: 100, left: 0, bottom: 20, right: 0)
        runtime.setChromeInsets(insets)
        canvas.view.layoutIfNeeded()
        let fit = canvas.scrollView.zoomScale
        #expect(canvas.chromeInsets == insets)
        #expect(abs(canvas.scrollView.minimumZoomScale - fit) < 1e-9)
        #expect(fit <= openFit)

        // At the fit the page rests below the chrome: its top is at or under
        // the inset, in the viewport's points.
        let top = canvas.pageView.convert(CGPoint.zero, to: canvas.view).y
        #expect(top >= 100 - 0.5, "the page's top is at \(top), under the chrome")

        // Zoomed in, the page's edges may be scrolled clear of the chrome and
        // no further: the insets are the chrome's alone.
        canvas.scrollView.zoomScale = fit * 2
        #expect(abs(canvas.scrollView.contentInset.top - 100) < 1e-6)
        #expect(abs(canvas.scrollView.contentInset.bottom - 20) < 1e-6)

        // The scroll views still run to every edge: the chrome is placement,
        // never a band the page cannot pass under.
        #expect(canvas.scrollView.frame == canvas.view.bounds)
        #expect(runtime.scrollView.frame == runtime.view.bounds)
        _ = runtime.retireAll()
    }

    @Test("A canvas built after the insets were told takes them")
    func aLaterCanvasTakesTheInsets() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let insets = UIEdgeInsets(top: 60, left: 280, bottom: 20, right: 8)
        runtime.setChromeInsets(insets)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        #expect(canvas.chromeInsets == insets)
        let leading = canvas.pageView.convert(CGPoint.zero, to: canvas.view).x
        #expect(leading >= 280 - 0.5)
        _ = runtime.retireAll()
    }

    @Test("A pull past the last page shows how far it has to go, and reads armed exactly when letting go adds a page")
    func thePullSaysWhatLettingGoDoes() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let width = runtime.scrollView.bounds.width
        let indicator = runtime.pullIndicator

        // On the last page, at rest: nothing shows.
        runtime.scrollView.contentOffset = CGPoint(x: width, y: 0)
        #expect(runtime.pull == nil)
        #expect(indicator.alpha == 0)

        // Part of the way: growing, not yet armed, and saying to pull.
        runtime.scrollView.contentOffset = CGPoint(x: width * 1.1, y: 0)
        #expect(try abs(#require(runtime.pull).points - width * 0.1) < 1e-6)
        #expect(!indicator.isArmed)
        #expect(indicator.progress > 0.5 && indicator.progress < 1)
        #expect(indicator.alpha > 0)

        // Past the release: armed, from the same predicate the release asks.
        let past = width * 1.2
        runtime.scrollView.contentOffset = CGPoint(x: past, y: 0)
        #expect(indicator.isArmed == runtime.currentLayout.isPast(.end, at: CGPoint(x: past, y: 0)))
        #expect(indicator.isArmed)
        #expect(indicator.progress == 1)

        // Back on the page, it goes.
        runtime.scrollView.contentOffset = CGPoint(x: width, y: 0)
        #expect(!indicator.isArmed)
        #expect(indicator.alpha == 0)
    }

    @Test("A page deleted mid-stroke reports nothing until the stroke ends, then retires once with the final ink")
    func departedPageMidStrokeReportsOnlyOnRetire() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        penDown(on: canvas)

        runtime.setPages([pages[1]], seq: StructureSeq(2), answering: nil)
        #expect(reporter.retired.isEmpty, "the retire waits for the stroke")
        #expect(runtime.canvases[pages[0].id] == nil, "the canvas is out of the list while it waits")

        penMoves(on: canvas, through: [CGPoint(x: 200, y: 300)])
        #expect(reporter.inkChanges.isEmpty)
        // The stroke's report, for a page the notebook has already dropped:
        // forwarding it would trap there.
        penUp(on: canvas)

        #expect(reporter.inkChanges.isEmpty, "no ink report ever leaves a retiring canvas")
        #expect(reporter.retired.map(\.page) == [pages[0].id])
        #expect(reporter.retired.first?.finalInk?.strokes.count == 1, "the stroke went with the page it belonged to")
        _ = runtime.retireAll()
    }

    @Test("Retiring a live page delivers the drawing it was holding")
    func installThenRetireDeliversTheDrawing() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.installContent(
            .editable(id: pages[0].id, ink: strokeDrawing(strokes: 3), layers: [], composite: nil, inkSeq: InkSeq(1))
        )
        #expect(runtime.canvases[pages[0].id] != nil)

        #expect(runtime.retire(pages[0].id) == .retired)

        #expect(reporter.retired.count == 1)
        #expect(reporter.retired.first?.page == pages[0].id)
        #expect(reporter.retired.first?.finalInk?.strokes.count == 3)
        // The canvas is gone and the slot is a placeholder again.
        #expect(runtime.canvases.isEmpty)

        // Retiring again reports nothing: custody was handed over once.
        #expect(runtime.retire(pages[0].id) == .retired)
        #expect(reporter.retired.count == 1)
    }

    @Test("A refused page is a placeholder and never an editable canvas")
    func placeholderSnapshotNeverBuildsACanvas() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)

        runtime.installContent(.placeholder(id: pages[0].id, faults: [.missingInk]))
        runtime.installContent(.placeholder(id: pages[1].id, faults: [.paperAssetMissing("moleskine.heic")]))

        // Both are inside the live window, and neither may take ink: an
        // editable canvas over bytes the notebook refused is ink written onto a
        // page that cannot save it.
        #expect(runtime.canvases.isEmpty)
        #expect(reporter.inkChanges.isEmpty)
    }

    // MARK: - Turning the page

    /// Six pages, or `count`, page `i` installed holding `i + 1` strokes, on
    /// page 0: the live window and the decoded window are pages 0 to 2.
    private func sixInstalledPages(_ reporter: RecordingReporter, count: Int = 6) -> (PagedCanvasController, [PageID]) {
        let runtime = hosted(reporter)
        let pages = descriptors(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for (index, page) in pages.enumerated() {
            runtime.installContent(
                .editable(id: page.id, ink: strokeDrawing(strokes: index + 1), layers: [], composite: nil, inkSeq: InkSeq(UInt64(index + 1)))
            )
        }
        return (runtime, pages.map(\.id))
    }

    private func finalStrokeCounts(_ reporter: RecordingReporter) -> [PageID: Int?] {
        Dictionary(reporter.retired.map { ($0.page, $0.finalInk?.strokes.count) }, uniquingKeysWith: { first, _ in first })
    }

    @Test("A turn retires the canvases that leave the live window, each with its own ink, and builds the ones that enter")
    func aTurnRetiresWhatLeavesAndBuildsWhatEnters() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        #expect(Set(runtime.canvases.keys) == [ids[0], ids[1], ids[2]])
        #expect(reporter.retired.isEmpty)

        settle(runtime, at: 3)

        #expect(runtime.currentPageID == ids[3])
        #expect(finalStrokeCounts(reporter) == [ids[0]: 1, ids[1]: 2])
        #expect(Set(runtime.canvases.keys) == Set(ids[2...5]))
        for index in 2...5 {
            #expect(runtime.canvases[ids[index]]?.ink.strokes.count == index + 1)
        }
        #expect(reporter.windows.last.map(Set.init) == Set(ids[1...5]))
        _ = runtime.retireAll()
    }

    @Test("Turning back retires each page that leaves once, a canvas with its ink and an outer-ring placeholder with none, and rebuilds the near ones from their snapshots")
    func aTurnBackRebuildsFromTheSnapshots() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter, count: 8)
        settle(runtime, at: 3)
        reporter.retired.removeAll()

        settle(runtime, at: 0)

        // Pages 7 and 8 were only ever in the outer ring: they had no canvas
        // to retire, and they report after every canvas does.
        #expect(finalStrokeCounts(reporter) == [ids[2]: 3, ids[3]: 4, ids[4]: 5, ids[5]: 6, ids[6]: nil, ids[7]: nil])
        #expect(reporter.retired.count == 6)
        #expect(Set(reporter.retired.suffix(2).map(\.page)) == [ids[6], ids[7]])
        #expect(reporter.sequence.suffix(2) == ["retired", "windowChanged"], "reported before the window, whose handler prunes")
        #expect(Set(runtime.canvases.keys) == [ids[0], ids[1]])
        #expect(runtime.canvases[ids[0]]?.ink.strokes.count == 1)
        #expect(runtime.canvases[ids[1]]?.ink.strokes.count == 2)
        #expect(reporter.windows.last.map(Set.init) == Set(ids[0...2]))
        _ = runtime.retireAll()
    }

    @Test("A page that leaves the live window and comes back is rebuilt holding the ink it left with")
    func aReturningPageCarriesTheInkItLeftWith() async throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        let canvas = try #require(runtime.canvases[ids[1]])

        commitStroke(on: canvas)
        #expect(reporter.inkChanges.count == 1)
        #expect(reporter.inkChanges.first?.ink.strokes.count == 3)

        settle(runtime, at: 3)
        #expect(finalStrokeCounts(reporter)[ids[1]] == 3)

        settle(runtime, at: 0)
        let rebuilt = try #require(runtime.canvases[ids[1]])
        #expect(rebuilt !== canvas)
        #expect(rebuilt.ink.strokes.count == 3, "the ink it left with, not the two strokes its install described")
        _ = runtime.retireAll()
    }

    @Test("Outside the live window and inside the decoded one, a slot is a placeholder, and a refused page's says why")
    func theDecodedWindowHoldsPlaceholders() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        runtime.installContent(.placeholder(id: ids[5], faults: [.missingInk]))

        settle(runtime, at: 3)

        #expect(Set(runtime.placeholders.keys) == [ids[1], ids[5]])
        #expect(runtime.placeholders[ids[5]]?.text == PlaceholderCopy.text(for: .missingInk))
        #expect(runtime.canvases[ids[5]] == nil)
        _ = runtime.retireAll()
    }

    @Test("The decoded window is reported once per change, nearest the page first, and a settle that changes nothing reports nothing")
    func theWindowIsReportedOncePerChange() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        #expect(reporter.windows == [Array(ids[0...2])])

        settle(runtime, at: 3)
        settle(runtime, at: 5)
        settle(runtime, at: 4)
        settle(runtime, at: 4)

        // Forward to page 4 reaches the end; at the end, two behind; a turn
        // back to page 5 reaches four the way it went, back to page 1.
        #expect(reporter.windows.map(Set.init) == [Set(ids[0...2]), Set(ids[1...5]), Set(ids[3...5]), Set(ids[0...5])])
        #expect(reporter.windows[1] == [ids[3], ids[4], ids[2], ids[5], ids[1]], "nearest first, and ahead before behind")
        #expect(reporter.becameCurrent == [ids[3], ids[5], ids[4]])
        _ = runtime.retireAll()
    }

    @Test("An unloaded page waits: no canvas and a waiting placeholder until a new install")
    func unloadForgetsTheSnapshot() throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        settle(runtime, at: 5)

        runtime.unload(ids[0])
        settle(runtime, at: 0)

        #expect(runtime.canvases[ids[0]] == nil)
        #expect(runtime.placeholders[ids[0]]?.text == PlaceholderCopy.waiting)
        #expect(runtime.canvases[ids[1]] != nil, "a page the notebook kept is rebuilt from its snapshot")

        runtime.installContent(.editable(id: ids[0], ink: strokeDrawing(strokes: 2), layers: [], composite: nil, inkSeq: InkSeq(9)))
        let canvas = try #require(runtime.canvases[ids[0]])
        #expect(canvas.inkSeq == InkSeq(9))
        _ = runtime.retireAll()
    }

    // MARK: - Pages in motion

    @Test("A zoomed drag can leave the page only if it starts at an edge and points outward")
    func zoomedDragLeavesAtTheEdge() {
        let range: ClosedRange<CGFloat> = 20...100
        #expect(!CanvasRoom.canLeavePage(from: 70, toward: 10, within: range))
        #expect(!CanvasRoom.canLeavePage(from: 100, toward: -10, within: range))
        #expect(CanvasRoom.canLeavePage(from: 100, toward: 10, within: range))
        #expect(CanvasRoom.canLeavePage(from: 20, toward: -10, within: range))
    }

    @Test("Room past the end gives a zoomed page space below the last line")
    func zoomedPageCanPanItsBottomToTheMiddle() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        defer { _ = runtime.retireAll() }
        let canvas = try #require(runtime.canvases[pages[0].id])
        canvas.view.layoutIfNeeded()
        let scroll = canvas.scrollView
        let zoom = scroll.minimumZoomScale * 2
        scroll.zoomScale = zoom
        #expect(scroll.contentInset.bottom == scroll.bounds.height / 2)
        canvas.setRoomPastEnd(false)
        #expect(scroll.contentInset.bottom == 0)
        #expect(scroll.zoomScale == zoom)
    }

    @Test("A very short continuous page uses a short drawable and fits inside it")
    func shortContinuousPageUsesAShortDrawable() {
        let viewport = CGRect(x: 0, y: 60, width: 1000, height: 800)
        let page = PageGeometry(width: PageBounds.maxEdge, height: 140)
        let strip = StripLayout(
            viewport: viewport.size, insets: .zero, geometries: [page, page, page],
            direction: .vertical, ceiling: 10
        )
        let frame = strip.surfaceFrame(at: 1, zoom: 1, in: viewport)
        #expect(frame.width == viewport.width)
        #expect(frame.height < viewport.height / 4)
        #expect(frame.contains(strip.rect(at: 1, zoom: 1)))
    }

    @Test("The four scrolling modes land on the same page along their own axis", arguments: PageScrolling.allCases)
    func aTurnInEachScrollingMode(_ scrolling: PageScrolling) {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        defer { _ = runtime.retireAll() }
        let environment = CanvasEnvironment(
            tool: testEnvironment.tool, theme: testEnvironment.theme,
            appearance: testEnvironment.appearance, scrolling: scrolling
        )
        runtime.apply(environment)
        #expect(runtime.currentPageID == ids[0])
        #expect(reporter.becameCurrent.isEmpty)

        let scroll = runtime.scrollView
        #expect(scroll.isPagingEnabled == !scrolling.isContinuous)
        let start = runtime.restingOffset(at: 0)
        let next = runtime.restingOffset(at: 1)
        #expect(scrolling.direction.along(next) > scrolling.direction.along(start))
        #expect(scrolling.direction.across(next) == scrolling.direction.across(start))
        runtime.scrollViewWillBeginDragging(scroll)
        scroll.contentOffset = next
        runtime.scrollViewDidScroll(scroll)
        runtime.scrollViewDidEndDragging(scroll, willDecelerate: false)
        #expect(runtime.currentPageID == ids[1])
        #expect(reporter.becameCurrent == [ids[1]])

        runtime.apply(testEnvironment)
        #expect(runtime.currentPageID == ids[1])
        #expect(reporter.becameCurrent == [ids[1]])
    }

    @Test("Under a finger the page nearest the middle is named as the drag begins and as each passes it, and the pages are at rest after, back where they began")
    func aFingerNamesThePageNearestTheMiddle() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        let width = runtime.scrollView.bounds.width
        let scroll = runtime.scrollView

        runtime.scrollViewWillBeginDragging(scroll)
        #expect(reporter.turning == [ids[0]], "named as the drag begins, before anything has moved")

        scroll.contentOffset = CGPoint(x: width * 0.3, y: 0)
        runtime.scrollViewDidScroll(scroll)
        #expect(reporter.turning == [ids[0]], "a frame that passes nobody says nothing")

        scroll.contentOffset = CGPoint(x: width * 0.6, y: 0)
        runtime.scrollViewDidScroll(scroll)
        scroll.contentOffset = CGPoint(x: width * 0.7, y: 0)
        runtime.scrollViewDidScroll(scroll)
        #expect(reporter.turning == [ids[0], ids[1]], "once per page passed, not per frame")

        // Brought back, and let go where it began: a turn that came back.
        scroll.contentOffset = CGPoint(x: width * 0.2, y: 0)
        runtime.scrollViewDidScroll(scroll)
        scroll.contentOffset = .zero
        runtime.scrollViewDidEndDragging(scroll, willDecelerate: false)

        #expect(reporter.turning == [ids[0], ids[1], ids[0], nil])
        #expect(reporter.becameCurrent.isEmpty, "back where it began is no new page")
        _ = runtime.retireAll()
    }

    @Test("A turn that lands somewhere new is reported before the pages are said to be at rest, and a frame with no finger on them names nothing")
    func aTurnThatLandsIsReportedBeforeTheRest() {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)
        let width = runtime.scrollView.bounds.width
        let scroll = runtime.scrollView

        // A layout pass or a restated offset moves the view with no finger
        // on it: no turn.
        scroll.contentOffset = CGPoint(x: width * 0.7, y: 0)
        runtime.scrollViewDidScroll(scroll)
        scroll.contentOffset = .zero
        runtime.scrollViewDidScroll(scroll)
        #expect(reporter.turning.isEmpty)

        runtime.scrollViewWillBeginDragging(scroll)
        scroll.contentOffset = CGPoint(x: width * 0.8, y: 0)
        runtime.scrollViewDidScroll(scroll)
        runtime.scrollViewDidEndDragging(scroll, willDecelerate: true)
        scroll.contentOffset = CGPoint(x: width, y: 0)
        runtime.scrollViewDidScroll(scroll)
        runtime.scrollViewDidEndDecelerating(scroll)

        #expect(reporter.turning == [ids[0], ids[1], nil])
        #expect(reporter.becameCurrent == [ids[1]])
        #expect(reporter.turns == ["turning", "turning", "current", "rest"])

        // At rest, a frame is no turn.
        runtime.scrollViewDidScroll(scroll)
        #expect(reporter.turning.count == 3)
        _ = runtime.retireAll()
    }

    @Test("A jump names the page it slides to as it begins, follows no frame of the slide, and is at rest once it lands")
    func aJumpNamesWhereItGoes() async throws {
        let reporter = RecordingReporter()
        let (runtime, ids) = sixInstalledPages(reporter)

        // Page 5 is outside both windows, so it has no canvas to wait for.
        runtime.scroll(to: ids[5])
        #expect(reporter.turning == [ids[5]])

        try await waitUntil { runtime.currentPageID == ids[5] }
        await hop()
        #expect(reporter.turning == [ids[5], nil], "the pages it passed are not named")
        #expect(reporter.turns == ["turning", "current", "rest"])

        // A jump to the page already in front moves nothing and names nothing.
        runtime.scroll(to: ids[5])
        #expect(reporter.turning == [ids[5], nil])
        _ = runtime.retireAll()
    }

    @Test("A torn-down runtime says nothing of the pages moving")
    func aTornDownRuntimeNamesNoTurn() {
        let reporter = RecordingReporter()
        let (runtime, _) = sixInstalledPages(reporter)
        _ = runtime.retireAll()

        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
        #expect(reporter.turning.isEmpty)
    }

    // MARK: - The end boundary

    @Test("A pull past the last page asks for one, and the answer slides on to it from where the pull left the view")
    func endBoundaryIsAnsweredBySetPages() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        var pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)

        // Sitting on the last page, the way a turn leaves you.
        let width = runtime.scrollView.bounds.width
        runtime.scrollView.contentOffset = CGPoint(x: width, y: 0)
        runtime.scrollViewDidEndDecelerating(runtime.scrollView)
        reporter.becameCurrent.removeAll()

        // The notebook appends inside the report's handler, which is the
        // synchronous answer the seam allows: it finishes its own change and
        // pushes the new list back down before returning.
        reporter.onBoundary = { seq in
            pages.append(PageDescriptor(id: PageID(), geometry: .letter))
            runtime.setPages(pages, seq: StructureSeq(2), answering: seq)
        }

        // A drag that ends 20% of a slot past the last page: past the 15% the
        // device measured, and nothing an ordinary turn's overshoot reaches.
        runtime.scrollView.contentOffset = CGPoint(x: width * 1.2, y: 0)
        runtime.scrollViewDidEndDragging(runtime.scrollView, willDecelerate: false)

        #expect(reporter.boundaries == [.end])
        // No cut to the new page: the view is where the pull left it, and the
        // new page is already built beside it.
        #expect(runtime.scrollView.contentOffset.x == width * 1.2)
        #expect(runtime.currentPageID == pages[1].id)
        #expect(runtime.canvases[pages[2].id] != nil || runtime.placeholders[pages[2].id] != nil)
        #expect(reporter.becameCurrent.isEmpty)

        // The slide starts a turn later, and passes between the two.
        var between = false
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while clock.now < deadline, runtime.currentPageID != pages[2].id {
            try await Task.sleep(for: .milliseconds(16))
            let x = runtime.scrollView.contentOffset.x
            if x > width * 1.25, x < width * 1.95 { between = true }
        }
        #expect(between, "the view never passed between the pull and the new page")

        // The appended page is a turn, reported once, where turns are.
        #expect(runtime.currentPageID == pages[2].id)
        #expect(runtime.scrollView.contentOffset.x == width * 2)
        #expect(reporter.becameCurrent == [pages[2].id])

        _ = runtime.retireAll()
    }

    @Test("A pull past the first page asks for one before it, and the answer slides back to it from where the pull left the view", arguments: PageScrolling.allCases)
    func startBoundaryIsAnsweredBySetPages(scrolling: PageScrolling) async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter, scrolling: scrolling)
        var pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let first = pages[0].id
        let direction = scrolling.direction
        let scroll = runtime.scrollView
        let length = direction.along(scroll.bounds.size)
        let rest = runtime.restingOffset(at: 0)
        reporter.becameCurrent.removeAll()

        let added = PageDescriptor(id: PageID(), geometry: .letter)
        reporter.onBoundary = { seq in
            pages.insert(added, at: 0)
            runtime.setPages(pages, seq: StructureSeq(2), answering: seq)
        }
        scroll.contentOffset = direction.point(along: direction.along(rest) - length * 0.2, across: direction.across(rest))
        #expect(runtime.pull?.end == .start)
        #expect(runtime.pullIndicator.isArmed)
        runtime.scrollViewDidEndDragging(scroll, willDecelerate: false)

        #expect(reporter.boundaries == [.start])
        // Every page moved along by one, and the view with them: the page
        // that was first is as far down the screen as the pull left it.
        let left = direction.along(scroll.contentOffset)
        #expect(abs(direction.along(runtime.restingOffset(at: 1)) - left - length * 0.2) < 1)
        #expect(runtime.currentPageID == first)
        #expect(reporter.becameCurrent.isEmpty)

        try await waitUntil { runtime.currentPageID == added.id }
        #expect(runtime.isResting(at: runtime.restingOffset(at: 0)))
        #expect(reporter.becameCurrent == [added.id])
        _ = runtime.retireAll()
    }

    @Test("A page added and scrolled to in one turn is slid on only once its canvas has drawn, so its slot never comes on bare")
    func aNewPageSlidesOnOnlyOnceDrawn() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        var pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        installBlank(pages[1].id, on: runtime)
        try await waitUntil { runtime.canvases[pages[0].id]?.surface.hasDrawn == true }

        // Insert's Add page: a page after the current one, its content, and
        // the scroll to it, all in one turn, as the editor does them.
        let added = PageDescriptor(id: PageID(), geometry: .letter)
        pages.insert(added, at: 1)
        runtime.setPages(pages, seq: StructureSeq(2), answering: nil)
        installBlank(added.id, on: runtime)
        let canvas = try #require(runtime.canvases[added.id])
        #expect(!canvas.surface.hasDrawn, "built this turn, not drawn yet")
        runtime.scroll(to: added.id)

        // Until its first frame is on the screen, the view does not move.
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(2)
        while clock.now < deadline, runtime.currentPageID != added.id {
            if !canvas.surface.hasDrawn {
                #expect(runtime.scrollView.contentOffset.x == 0, "slid before the page had drawn")
            }
            try await Task.sleep(for: .milliseconds(4))
        }
        #expect(canvas.surface.hasDrawn)
        #expect(runtime.currentPageID == added.id)
        #expect(reporter.becameCurrent == [added.id])
        _ = runtime.retireAll()
    }

    // MARK: - Teardown

    @Test("After retireAll nothing scrolls, and no canvas is built: not for an install, a turn, or a stroke's end")
    func aTornDownRuntimeBuildsNothing() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages {
            installBlank(page.id, on: runtime)
        }
        let (a, b) = (pages[0].id, pages[1].id)
        let canvas = try #require(runtime.canvases[a])
        penDown(on: canvas)

        #expect(runtime.retireAll() == [a], "a stroke on screen is waited for")
        #expect(Set(runtime.canvases.keys) == [a])

        runtime.installContent(.editable(id: b, ink: Ink(), layers: [], composite: nil, inkSeq: InkSeq(2)))
        penUp(on: canvas)

        #expect(runtime.canvases.isEmpty, "the stroke's end rebuilt nothing")
        #expect(reporter.retired.filter { $0.page == a }.map { $0.finalInk?.strokes.count } == [1])
        #expect(!runtime.scrollView.isScrollEnabled)

        let offset = runtime.scrollView.contentOffset
        runtime.scroll(to: b)
        // Longer than the animated turn a live runtime would run and settle.
        try await Task.sleep(for: .seconds(1))
        #expect(runtime.scrollView.contentOffset == offset, "a turn asked for does not scroll it")
        #expect(reporter.becameCurrent.isEmpty)

        settle(runtime, at: 1)
        #expect(runtime.canvases.isEmpty, "a turn builds nothing either")
    }

    @Test("A torn-down runtime does not scroll to a page asked for before its first layout, whether asked before the teardown or after")
    func aTornDownRuntimeKeepsNoScrollForItsFirstLayout() {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: pages[2].id)
        _ = runtime.retireAll()
        runtime.scroll(to: pages[1].id)

        host(runtime)

        #expect(runtime.scrollView.contentOffset.x == 0)
        #expect(reporter.becameCurrent.isEmpty)
    }

    @Test("Close does not wait on a use nothing can touch: one still drawing outside the window ends in the teardown")
    func retireAllEndsAToolUseOutsideTheWindow() throws {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let window = host(runtime)
        let pages = descriptors(2)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages {
            installBlank(page.id, on: runtime)
        }
        let canvas = try #require(runtime.canvases[pages[0].id])
        penDown(on: canvas)

        // In one turn: the window door's hop has not run yet.
        window.rootViewController = UIViewController()
        #expect(runtime.retireAll().isEmpty)
        #expect(runtime.canvases.isEmpty)
        #expect(reporter.retired.filter { $0.page == pages[0].id }.count == 1)
    }

    // MARK: - The tool

    @Test("The tool reaches every live canvas, and every canvas built after it")
    func applyReachesLiveAndLaterCanvases() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)

        // A pen no other test in this suite uses, so the assertion cannot
        // pass on a default somebody else set.
        let tool = CanvasTool.pen(InkEngine.defaults(.brush, color: RGBA8(red: 0xC4, green: 0x29, blue: 0x29, alpha: 0xFF)).width(mm: 1.7))
        runtime.apply(CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light))

        let live = try #require(runtime.canvases[pages[0].id])
        #expect(live.tool == tool)

        // The runtime keeps the tool, so a canvas that did not exist when
        // `apply` ran opens holding it. Without that, a page turn would draw
        // with whatever the canvas starts with.
        installBlank(pages[1].id, on: runtime)
        #expect(runtime.canvases.count == 2)
        for canvas in runtime.canvases.values {
            #expect(canvas.tool == tool)
        }

        _ = runtime.retireAll()
    }

    // MARK: - The undo filter

    @Test("Every view under every live canvas finds the runtime's one undo filter on the responder chain")
    func everyCanvasViewAnswersWithTheFilter() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages.prefix(2) {
            installBlank(page.id, on: runtime)
        }
        runtime.view.layoutIfNeeded()
        #expect(runtime.canvases.count == 2)

        let filter = try #require(runtime.undoManager as? FilteringUndoManager)
        #expect(filter.levelsOfUndo == 1)
        func subtree(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(subtree) }
        for canvas in runtime.canvases.values {
            let views = subtree(canvas.view)
            #expect(views.count > 1, "the canvas's own views are walked, not only its root")
            for view in views {
                #expect(view.undoManager === filter, "\(type(of: view)) answers with another manager")
            }
        }
        _ = runtime.retireAll()
    }

    @Test("The filter runs nothing it is handed, answers what it was told, and every way in to undo only reports")
    func theUndoFilterOnlyReports() {
        let reporter = RecordingReporter()
        let filter = FilteringUndoManager(reporter: reporter)
        filter.setAvailability(canUndo: true, canRedo: false)
        let restorer = Restorer()

        filter.beginUndoGrouping()
        filter.registerUndo(withTarget: restorer, selector: #selector(Restorer.restore(_:)), object: NSObject())
        filter.registerUndo(withTarget: restorer) { _ in Issue.record("a closure registration ran") }
        filter.endUndoGrouping()
        #expect(filter.canUndo && !filter.canRedo, "the told answer, not the stack's")

        // An invocation slips past the overrides; one level means the next
        // group lets go of it.
        weak var slipped: NSObject?
        autoreleasepool {
            let argument = NSObject()
            slipped = argument
            filter.beginUndoGrouping()
            (filter.prepare(withInvocationTarget: restorer) as AnyObject).restore(argument)
            filter.endUndoGrouping()
        }
        #expect(slipped != nil, "the stack holds the invocation it was handed")
        autoreleasepool {
            filter.beginUndoGrouping()
            (filter.prepare(withInvocationTarget: restorer) as AnyObject).restore(NSObject())
            filter.endUndoGrouping()
        }
        #expect(slipped == nil, "one level: the second group pushed the first out")

        filter.undo()
        filter.undoNestedGroup()
        filter.redo()
        #expect(reporter.undoRequests == 2 && reporter.redoRequests == 1)
        #expect(restorer.restored == 0)
    }

    @Test("A scroll asked for before the first layout lands when the layout arrives, and reports the turn once")
    func scrollBeforeTheFirstLayoutIsKept() {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: pages[2].id)
        #expect(reporter.becameCurrent.isEmpty, "there is no viewport yet, so nothing has settled anywhere")

        host(runtime)

        #expect(runtime.currentPageID == pages[2].id)
        #expect(runtime.scrollView.contentOffset == runtime.currentLayout.offset(at: 2))
        #expect(reporter.becameCurrent == [pages[2].id])

        _ = runtime.retireAll()
    }

    @Test("A scroll waiting for a layout is dropped when its page leaves the list")
    func scrollBeforeTheFirstLayoutFollowsItsPage() {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: pages[2].id)
        runtime.setPages(Array(pages.prefix(2)), seq: StructureSeq(2), answering: nil)

        host(runtime)

        #expect(runtime.currentPageID == pages[0].id)
        #expect(runtime.scrollView.contentOffset.x == 0)
        #expect(reporter.becameCurrent.isEmpty)

        _ = runtime.retireAll()
    }

    // MARK: - The theme

    @Test("The theme reaches the ground, every canvas, every placeholder, a selection frame, and canvases built later")
    func theThemeReachesEverySurface() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(3)
        let image = imageLayer(x: 100, y: 200)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for (index, page) in pages.enumerated() {
            installBlank(page.id, on: runtime, layers: index == 2 ? [image] : [])
        }
        // On the last page, the first is in the outer ring, a placeholder.
        settle(runtime, at: 2)
        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: .macaron, appearance: .light))
        let canvas = try #require(runtime.canvases[pages[2].id])
        canvas.tapped(at: centre(of: image))
        let selection = try #require(selectionFrame(on: canvas))
        let placeholder = try #require(runtime.placeholders[pages[0].id])
        let ground = try #require(runtime.view.backgroundColor)
        let dark = Theme.macaronDark
        let edge = MacaronPage.outline(dark).cgColor
        let drawnEdge = PageCanvasController.premultiplied(MacaronPage.outline(dark))
        #expect(canvas.surface.renderer.pageOutline != drawnEdge, "the two themes draw the page edge differently")

        runtime.apply(CanvasEnvironment(tool: .lasso(.freehand), theme: dark, appearance: .light))

        #expect(runtime.view.backgroundColor !== ground)
        #expect(canvas.surface.renderer.pageOutline == drawnEdge)
        #expect(placeholder.layer.borderColor == edge)
        #expect(selectionFrame(on: canvas) === selection)
        #expect(selection.theme == dark)

        settle(runtime, at: 0)
        let built = try #require(runtime.canvases[pages[0].id])
        #expect(built.surface.renderer.pageOutline == drawnEdge)
        _ = runtime.retireAll()
    }

    @Test("The canvas is light under a dark window, because the paper is white in every theme")
    func canvasIsLightUnderADarkWindow() throws {
        let reporter = RecordingReporter()
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        let window = host(runtime)
        window.overrideUserInterfaceStyle = .dark
        window.layoutIfNeeded()
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        runtime.view.layoutIfNeeded()

        #expect(window.traitCollection.userInterfaceStyle == .dark)
        // The text and the frames over the paper read the trait.
        #expect(canvas.pageView.traitCollection.userInterfaceStyle == .light)
        _ = runtime.retireAll()
    }
}

/// An undo target that counts what ran.
final class Restorer: NSObject {
    var restored = 0
    @objc func restore(_ value: AnyObject) { restored += 1 }
}
