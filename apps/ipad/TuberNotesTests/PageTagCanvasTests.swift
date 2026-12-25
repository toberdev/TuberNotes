import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// Where a page's tags stand and which touches are theirs (`Docs/Contract.md`,
/// *Tags stand at the foot of the page's edge*).
@Suite("Tags on the canvas")
@MainActor
final class PageTagCanvasTests: HostingSuite {
    private let reporter = RecordingReporter()
    private var runtimes: [PagedCanvasController] = []

    isolated deinit {
        for runtime in runtimes { _ = runtime.retireAll() }
    }

    private nonisolated static let sizes = [CGSize(width: 834, height: 1210), CGSize(width: 1210, height: 834), CGSize(width: 390, height: 1210), CGSize(width: 507, height: 834), CGSize(width: 1376, height: 1032)]
    private static let words = ["exam 2", "ask in office hours", "a", "the longest a tag can be made"]

    private func tags(_ count: Int) -> [NoteTag] {
        (0..<count).map { n in
            let name = count > Self.words.count ? "\(Self.words[n % 4]) \(n)" : Self.words[n % 4]
            return NoteTag(id: TagID(of: name), name: name, color: LabelColor.all[n % LabelColor.all.count])
        }
    }

    /// A notebook of four letter pages, the first with `count` tags, and side
    /// tabs if it is to have some.
    private func notebook(_ size: CGSize, tags count: Int, tabs: Bool, scrolling: PageScrolling = .builtIn) throws -> (PagedCanvasController, CanvasSideTabs, [NoteTag]) {
        let runtime = hosted(reporter, scrolling: scrolling)
        runtimes.append(runtime)
        runtime.view.window?.frame = CGRect(origin: .zero, size: size)
        let pages = descriptors(4), tags = tags(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages.prefix(2) { installBlank(page.id, on: runtime) }
        if tabs {
            runtime.setSideTabs([0, 2].map { first in
                NotebookSection(tab: SideTab(id: SideTabID(), name: first == 0 ? "Lectures" : "Labs", color: .blue, page: pages[first].id), first: first, last: first + 1)
            })
        }
        runtime.setPageTags([pages[0].id: tags])
        runtime.setChromeInsets(UIEdgeInsets(top: 74, left: 0, bottom: 20, right: SideTabColumn.reserve), toolbar: UIEdgeInsets(top: 0, left: 0, bottom: 0, right: SideTabColumn.reserve))
        runtime.view.layoutIfNeeded()
        return (runtime, try #require(runtime.sideTabs), tags)
    }

    @Test("At every size of window and of text they are beside the page and never on it, on the screen, apart from the side tabs and each other, and 44 points to a finger", arguments: sizes)
    func besideThePage(_ size: CGSize) throws {
        for (count, tabs) in [(1, false), (3, true), (4, false), (30, true), (30, false)] {
            for text in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
                let (runtime, edge, tags) = try notebook(size, tags: count, tabs: tabs)
                runtime.view.window?.traitOverrides.preferredContentSizeCategory = text
                runtime.view.window?.layoutIfNeeded()
                let layout = try #require(edge.tags.shown), room = try #require(runtime.sideTabRoom)
                let paper = PageFit.rect(.letter, in: size, insets: UIEdgeInsets(top: 74, left: 0, bottom: 20, right: SideTabColumn.reserve))
                #expect(!layout.frames.isEmpty && layout.frames.count + layout.more - (layout.more > 0 ? 1 : 0) == count)
                #expect(count < 30 || layout.more > 0)
                #expect(count > 1 || layout.more == 0)
                var last = tabs ? edge.view.shown!.room.foot : room.top
                for (index, frame) in layout.frames.enumerated() {
                    #expect(frame.minX >= paper.maxX + 4 && frame.maxX <= size.width && frame.maxY <= size.height - 20 + 0.5, "\(frame) beside \(paper) in \(size)")
                    #expect(frame.minY >= last - 0.5 && frame.width >= 14 && frame.height >= 24)
                    last = frame.maxY
                    // A finger has it 44 points down, and as far across as
                    // the column goes.
                    for dy in [-21, 0, 21] as [CGFloat] {
                        #expect(layout.label(at: CGPoint(x: frame.midX, y: frame.midY + dy), byFinger: true) == index, "\(index) at \(dy) in \(size)")
                    }
                    #expect(layout.label(at: CGPoint(x: paper.midX, y: frame.midY), byFinger: true) == nil)
                    // Its words are inside it.
                    let view = edge.tags.subviews[index], label = try #require(view.subviews.first as? UILabel)
                    #expect(view.frame == frame && view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(label.frame), "\(label.frame) in \(view.bounds)")
                    #expect(label.font.lineHeight <= min(frame.width, frame.height) + 0.5)
                }
                if tabs {
                    #expect(edge.view.shown!.room.foot - room.top >= (room.foot - room.top) * 0.45, "the side tabs keep half")
                }
                if layout.more > 0 {
                    let rest = layout.frames[layout.frames.count - 1]
                    #expect(edge.item(at: CGPoint(x: rest.midX, y: rest.midY), byFinger: true) == .tag(nil, rest))
                }
                #expect(edge.item(at: CGPoint(x: layout.frames[0].midX, y: layout.frames[0].midY), byFinger: true) == .tag(tags[0].id, layout.frames[0]))
            }
        }
    }

    @Test("They are the page's that is being read: another page's come as it does, a page with none has none, and a notebook with no tag or side tab has nothing there")
    func thePageBeingRead() throws {
        let (runtime, edge, tags) = try notebook(CGSize(width: 1210, height: 834), tags: 2, tabs: true)
        #expect(edge.tags.tags == tags && edge.tags.subviews.map(\.accessibilityLabel) == ["Tag, exam 2", "Tag, ask in office hours"])
        let shared = edge.view.shown!.room.foot
        settle(runtime, at: 1)
        #expect(edge.tags.tags.isEmpty && edge.tags.subviews.isEmpty && edge.view.shown!.room.foot > shared, "the side tabs have the whole edge")
        settle(runtime, at: 0)
        #expect(edge.tags.tags == tags)
        runtime.setSideTabs([])
        #expect(runtime.sideTabs != nil && edge.tags.shown?.frames.count == 2)
        runtime.setPageTags([:])
        #expect(runtime.sideTabs == nil && edge.tags.superview == nil && edge.view.superview == nil)
    }

    @Test("A page zoomed in lies over them, and a label the page covers takes no touch")
    func zoomedIn() throws {
        let (runtime, edge, tags) = try notebook(CGSize(width: 1210, height: 834), tags: 1, tabs: false)
        let canvas = try #require(runtime.canvases[runtime.currentPageID!]), frame = try #require(edge.tags.frame(of: tags[0].id)), at = CGPoint(x: frame.midX, y: frame.midY)
        #expect(edge.item(at: at, byFinger: true) != nil && edge.item(at: at, byFinger: false) != nil)
        canvas.scrollView.setZoomScale(canvas.scrollView.maximumZoomScale, animated: false)
        canvas.scrollViewDidZoom(canvas.scrollView)
        #expect(edge.item(at: at, byFinger: true) == nil && edge.tags.frame(of: tags[0].id) == frame)
        canvas.scrollView.setZoomScale(canvas.scrollView.minimumZoomScale, animated: false)
        canvas.scrollViewDidZoom(canvas.scrollView)
        #expect(edge.item(at: at, byFinger: true) != nil)
    }

    @Test("Touched, one says which it is and where, and the label of the rest says none")
    func touched() throws {
        let (runtime, edge, tags) = try notebook(CGSize(width: 834, height: 1210), tags: 30, tabs: true)
        _ = edge.tags.subviews[0].accessibilityActivate()
        _ = edge.tags.subviews.last?.accessibilityActivate()
        #expect(reporter.tags.map(\.tag) == [tags[0].id, nil])
        #expect(reporter.tags.map(\.frame) == [edge.tags.shown!.frames.first!, edge.tags.shown!.frames.last!])
        #expect(edge.tags.subviews.last?.accessibilityLabel == "\(edge.tags.shown!.more) more tags")
        withExtendedLifetime(runtime) {}
    }

    @Test("In a strip that runs on sideways they stand over the window's end")
    func strips() throws {
        for direction in [PageScrolling.Direction.vertical, .horizontal] {
            let (runtime, edge, _) = try notebook(CGSize(width: 1210, height: 834), tags: 3, tabs: false, scrolling: PageScrolling(direction: direction, turning: .continuous))
            let order = runtime.view.subviews, layout = try #require(edge.tags.shown)
            #expect((order.firstIndex(of: edge.tags)! > order.firstIndex(of: runtime.scrollView)!) == (direction == .horizontal))
            #expect(layout.frames.allSatisfy { $0.maxX <= 1210 } && (direction == .vertical || layout.style == .narrow))
        }
    }
}
