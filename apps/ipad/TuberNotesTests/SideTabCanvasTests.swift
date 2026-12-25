import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// Where side tabs stand and which touches are theirs (`Docs/Contract.md`,
/// *Side tabs lie under the page's edge*).
@Suite("Side tabs on the canvas")
@MainActor
final class SideTabCanvasTests: HostingSuite {
    private let reporter = RecordingReporter()
    /// Every one a test made. Each page hands its ink over before it goes,
    /// whether or not the test got to its end.
    private var runtimes: [PagedCanvasController] = []

    isolated deinit {
        for runtime in runtimes { _ = runtime.retireAll() }
    }

    /// A touch where a test says it is.
    private final class StandInTouch: UITouch {
        let point: CGPoint, kind: UITouch.TouchType, radius: CGFloat
        private weak var canvas: UIView?
        init(_ point: CGPoint, _ kind: UITouch.TouchType = .direct, radius: CGFloat = 8, on canvas: UIView) {
            (self.point, self.kind, self.radius, self.canvas) = (point, kind, radius, canvas)
            super.init()
        }
        override var type: UITouch.TouchType { kind }
        override var majorRadius: CGFloat { radius }
        override var view: UIView? { canvas }
        override func location(in view: UIView?) -> CGPoint { canvas?.convert(point, to: view) ?? point }
    }

    private static let names = ["Lectures", "Homework", "Labs", "Exam prep"]

    private func sections(_ firsts: [Int], of pages: Int, names: [String] = names) -> [NotebookSection] {
        firsts.enumerated().map { n, first in
            NotebookSection(
                tab: SideTab(id: SideTabID(), name: names[n % names.count], color: LabelColor.all[n % LabelColor.all.count], page: PageID()),
                first: first, last: (n + 1 < firsts.count ? firsts[n + 1] : pages) - 1
            )
        }
    }

    /// A notebook of eight letter pages in a window of `size`, with the
    /// app's bars over it and the tabs' own column kept.
    private func notebook(_ size: CGSize, scrolling: PageScrolling = .builtIn, right: CGFloat = 0, tabs: [NotebookSection]? = nil) throws -> (PagedCanvasController, SideTabsView, [NotebookSection]) {
        let runtime = hosted(reporter, scrolling: scrolling)
        runtimes.append(runtime)
        runtime.view.window?.frame = CGRect(origin: .zero, size: size)
        let pages = descriptors(8), shown = tabs ?? sections([0, 3, 5, 6], of: 8)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages.prefix(2) { installBlank(page.id, on: runtime) }
        runtime.setSideTabs(shown)
        runtime.setChromeInsets(UIEdgeInsets(top: 74, left: 0, bottom: 20, right: right + SideTabColumn.reserve), toolbar: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: SideTabColumn.reserve))
        runtime.view.layoutIfNeeded()
        return (runtime, try #require(runtime.sideTabs?.view), shown)
    }

    private nonisolated static let sizes = [CGSize(width: 834, height: 1210), CGSize(width: 1210, height: 834), CGSize(width: 390, height: 1210), CGSize(width: 507, height: 834), CGSize(width: 1376, height: 1032)]

    // MARK: Where they stand

    @Test("At every size of window they are beside the page and never on it, on the screen, apart from each other, and 44 points to a finger", arguments: sizes)
    func besideThePage(_ size: CGSize) throws {
        for right in [0, 340] as [CGFloat] where size.width - right > 380 {
            let (runtime, view, shown) = try notebook(size, right: right)
            let layout = try #require(view.shown), room = layout.room
            let page = try #require(runtime.canvases[runtime.currentPageID!]?.view)
            let paper = PageFit.rect(.letter, in: size, insets: UIEdgeInsets(top: 74, left: 0, bottom: 20, right: right + SideTabColumn.reserve))
            #expect(page.window != nil && abs(room.edge - paper.maxX) < 0.5)
            #expect((layout.style == .wide) == (room.limit - room.edge >= SideTabLayout.leastWide + SideTabLayout.lead))
            var last = -CGFloat.infinity
            for section in shown {
                let seen = try #require(view.seen(section.id))
                #expect(seen.minX >= paper.maxX - 0.5 && seen.maxX <= size.width - right, "\(seen) beside \(paper) in \(size)")
                #expect(seen.width >= 14 && seen.height >= SideTabLayout.touch && seen.minY > last)
                last = seen.maxY
                // A fingertip half off it still has it, and the middle of the
                // page never does.
                for dx in [-14, 0, 14] as [CGFloat] where layout.overflow == 0 {
                    #expect(view.tab(at: CGPoint(x: seen.midX + dx, y: seen.midY), byFinger: true) == section.id)
                }
                #expect(view.tab(at: CGPoint(x: paper.midX, y: seen.midY), byFinger: true) == nil)
            }
            print("TN_MEASURE side tabs: \(size) less \(right): \(layout.style), \(layout.frames.map(\.width)) by \(layout.frames.map(\.height))")
        }
    }

    @Test("The one the reader is in is longer than the rest and in its whole color, and the next is as pages go by")
    func theCurrentOne() throws {
        let (runtime, view, shown) = try notebook(CGSize(width: 1210, height: 834))
        func widths() -> [CGFloat] { shown.compactMap { view.seen($0.id)?.width } }
        #expect(view.current == 0 && widths()[0] == widths()[1] + SideTabLayout.lead)
        let colors = view.subviews.map(\.backgroundColor)
        settle(runtime, at: 4)
        #expect(view.current == 1 && widths()[1] == widths()[0] + SideTabLayout.lead)
        #expect(view.subviews[0].backgroundColor != colors[0])
        #expect(view.subviews.map(\.accessibilityTraits).map { $0.contains(.selected) } == [false, true, false, false])
        runtime.setSideTabs([])
        #expect(runtime.sideTabs == nil && view.superview == nil, "a notebook with none has nothing there")
    }

    @Test("More than there is room for scroll, the one the reader is in always whole and in sight, at every place in the list")
    func manyOfThem() throws {
        let long = ["A name too long to be read across", "Labs"]
        for count in [24, 60] {
            for size in [CGSize(width: 1210, height: 834), CGSize(width: 390, height: 1210)] {
                let (_, view, shown) = try notebook(size, tabs: sections(Array(repeating: 0, count: count), of: 8, names: long))
                let layout = try #require(view.shown)
                #expect(layout.overflow > 0 && layout.frames.allSatisfy { $0.width - layout.tuck <= SideTabLayout.mostWide + SideTabLayout.lead && $0.height <= SideTabLayout.mostLong })
                for index in 0..<count {
                    for from in [0, layout.overflow / 2, layout.overflow, -400, 9_000] as [CGFloat] {
                        let offset = layout.offset(showing: index, from: from), frame = layout.frame(at: index, scrolledTo: offset)
                        #expect(offset >= 0 && offset <= layout.overflow && frame.minY >= layout.room.top - 0.5 && frame.maxY <= layout.room.foot + 0.5)
                    }
                }
                view.scroll(to: 1e6)
                #expect(view.offset == layout.overflow && view.tab(at: CGPoint(x: view.seen(shown[count - 1].id)!.midX, y: view.seen(shown[count - 1].id)!.midY), byFinger: true) == shown[count - 1].id)
                #expect(view.tab(at: CGPoint(x: size.width - 20, y: 10), byFinger: true) == nil, "none is touched where it has scrolled out of sight")
            }
        }
    }

    @Test("The names are larger with the largest text, and still inside their tabs")
    func largestText() throws {
        for size in Self.sizes {
            let (runtime, view, _) = try notebook(size)
            runtime.view.window?.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
            runtime.view.window?.layoutIfNeeded()
            for tab in view.subviews {
                let label = try #require(tab.subviews.first as? UILabel)
                #expect(tab.bounds.insetBy(dx: -0.5, dy: -0.5).contains(label.frame), "\(label.frame) in \(tab.bounds)")
                #expect(label.font.lineHeight <= min(label.bounds.height, 26))
            }
        }
    }

    // MARK: Zoomed, turned and scrolled

    @Test("A page zoomed in lies over them, and then none takes a touch; back at the fit they are where they were")
    func zoomedIn() throws {
        let (runtime, view, shown) = try notebook(CGSize(width: 1210, height: 834))
        let tabs = try #require(runtime.sideTabs), canvas = try #require(runtime.canvases[runtime.currentPageID!])
        let seen = try #require(view.seen(shown[1].id)), at = CGPoint(x: seen.midX, y: seen.midY)
        #expect(tabs.tab(at: at, byFinger: true) == shown[1].id)
        canvas.scrollView.setZoomScale(canvas.scrollView.maximumZoomScale, animated: false)
        canvas.scrollViewDidZoom(canvas.scrollView)
        #expect(tabs.tab(at: at, byFinger: true) == nil && tabs.tab(at: at, byFinger: false) == nil)
        #expect(view.seen(shown[1].id) == seen, "it is the page that moved")
        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale, animated: false)
        canvas.scrollViewDidZoom(canvas.scrollView)
        #expect(tabs.tab(at: at, byFinger: true) == shown[1].id)
    }

    @Test("They lie under the pages, but over the end of a strip that runs on sideways, and go while that is zoomed in")
    func strips() throws {
        for direction in [PageScrolling.Direction.vertical, .horizontal] {
            let (runtime, view, _) = try notebook(CGSize(width: 1210, height: 834), scrolling: PageScrolling(direction: direction, turning: .continuous))
            let order = runtime.view.subviews, isOver = direction == .horizontal
            let (tabs, pages) = (try #require(order.firstIndex(of: view)), try #require(order.firstIndex(of: runtime.scrollView)))
            #expect((tabs > pages) == isOver && view.shown?.room.isOver == isOver && view.alpha == 1)
            guard isOver else { continue }
            runtime.scrollView.setZoomScale(runtime.scrollView.minimumZoomScale * 2, animated: false)
            runtime.scrollViewDidZoom(runtime.scrollView)
            #expect(view.alpha == 0)
            #expect(runtime.sideTabs?.tab(at: CGPoint(x: view.seen(view.sections[0].id)!.midX, y: view.seen(view.sections[0].id)!.midY), byFinger: true) == nil)
        }
    }

    // MARK: Whose touch it is

    @Test("A finger has them, the Pencil has one only where it is seen, and a palm, a writing Pencil's hand and a touch on the page have none")
    func whoseTouch() throws {
        let (runtime, view, shown) = try notebook(CGSize(width: 1210, height: 834))
        let tabs = try #require(runtime.sideTabs), canvas = try #require(runtime.canvases[runtime.currentPageID!])
        let seen = try #require(view.seen(shown[1].id)), on = CGPoint(x: seen.midX, y: seen.midY)
        func takes(_ point: CGPoint, _ kind: UITouch.TouchType = .direct, radius: CGFloat = 8) -> Bool {
            let touch = StandInTouch(point, kind, radius: radius, on: runtime.scrollView)
            let its = tabs.takes(touch)
            // What is a tab's is not the page's, and the other way about.
            for recognizer in canvas.scrollView.gestureRecognizers ?? [] where recognizer.delegate === canvas {
                #expect(!its || !canvas.gestureRecognizer(recognizer, shouldReceive: touch))
            }
            return its
        }
        #expect(takes(on) && takes(on, .pencil))
        #expect(!takes(on, radius: 60), "a palm")
        #expect(!takes(CGPoint(x: seen.minX - 1, y: seen.midY), .pencil), "the Pencil on the paper writes")
        #expect(!takes(CGPoint(x: seen.midX, y: seen.maxY + 3), .pencil))
        #expect(!takes(CGPoint(x: 600, y: seen.midY)) && !takes(CGPoint(x: 600, y: seen.midY), .pencil))
        penDown(on: canvas)
        #expect(!takes(on), "the hand of a Pencil that is writing")
        penUp(on: canvas)
    }

    @Test("Anywhere it is touched and whatever is going on, a tab is reported by where it is seen, and the ink is untouched")
    func anywhere() throws {
        for size in Self.sizes {
            let (runtime, view, _) = try notebook(size)
            let tabs = try #require(runtime.sideTabs)
            for x in stride(from: 0, through: size.width, by: 37) {
                for y in stride(from: 0, through: size.height, by: 41) {
                    let point = CGPoint(x: x, y: y)
                    guard let tab = tabs.tab(at: point, byFinger: true) else { continue }
                    let seen = try #require(view.seen(tab))
                    #expect(seen.insetBy(dx: -SideTabLayout.touch, dy: -SideTabLayout.gap).contains(point))
                }
            }
            #expect(reporter.inkChanges.isEmpty)
        }
    }
}
