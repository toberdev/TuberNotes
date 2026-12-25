import Foundation
import Testing
@testable import TNCanvas
@testable import TNCore
@testable import TNModel
import UIKit

/// The zoom window over a hosted runtime, driven through the entry points
/// the Pencil, a finger and its bar have.
@Suite("The zoom window over pages", .serialized)
@MainActor
final class ZoomWindowCanvasTests: HostingSuite {
    private static let lines = WritingLines(first: 80, spacing: 24, left: 60, right: 580)

    private func environment(
        _ tool: CanvasTool = .pen(testPen), out: ZoomWindowSetup? = ZoomWindowSetup(), scrolling: PageScrolling = .builtIn, reading: Bool = false
    ) -> CanvasEnvironment {
        CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light, scrolling: scrolling, isReading: reading, zoomWindow: out)
    }

    private func ruled(_ count: Int) -> [PageDescriptor] {
        (0..<count).map { _ in PageDescriptor(id: PageID(), geometry: .letter, writing: Self.lines) }
    }

    private func pages(
        _ reporter: RecordingReporter, _ count: Int = 1, tool: CanvasTool = .pen(testPen), setup: ZoomWindowSetup = ZoomWindowSetup(),
        scrolling: PageScrolling = .builtIn, descriptors: [PageDescriptor]? = nil
    ) throws -> (PagedCanvasController, [PageDescriptor], CanvasZoomWindow) {
        let runtime = hosted(reporter, scrolling: scrolling)
        let pages = descriptors ?? ruled(count)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: runtime.view.bounds.size, left: 16, right: 16, margin: 20))
        runtime.apply(environment(tool, out: setup, scrolling: scrolling))
        runtime.view.layoutIfNeeded()
        return (runtime, pages, try #require(runtime.zoomWindow))
    }

    /// One use of the tool in hand in the window, through `points` of the
    /// page.
    private func write(_ canvas: PageCanvasController, _ points: [CGPoint]) {
        canvas.pencilLands(inZoomWindow: true)
        canvas.received(.began, real: [penSample(points[0])], pencil: true)
        for (index, point) in points.enumerated().dropFirst() {
            canvas.received(.moved, real: [penSample(point, t: Double(index) / 120)], pencil: true)
        }
        canvas.received(.ended, real: [], pencil: true)
        canvas.pencilLeft()
    }

    /// A short word over `share` of the window's width.
    private func word(at share: CGFloat, in frame: CGRect) -> [CGPoint] {
        (0..<12).map { CGPoint(x: frame.minX + frame.width * share + CGFloat($0) * 0.4, y: frame.midY + CGFloat($0 % 2) * 4) }
    }

    @Test("Up, it shows the current page enlarged under one frame there; away, nothing of it is left")
    func comesAndGoes() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame)
        #expect(window.isOut && window.page == pages[0].id)
        #expect(canvas.zoomFrame.map { abs($0.frame.minX - frame.rect.minX) + abs($0.frame.maxY - frame.rect.maxY) < 0.01 } == true)
        let shown = try #require(canvas.closeUp)
        #expect(shown.seen == frame.rect)
        #expect(shown.zoom > canvas.zoomScale * 2, "larger than the page")
        #expect(window.view.frame.minY > runtime.view.bounds.midY)

        runtime.apply(environment(out: nil))
        #expect(!window.isOut)
        try await waitUntil { window.view.superview == nil }
        #expect(canvas.closeUp == nil && canvas.zoomFrame == nil && !canvas.surface.renderer.holdsCloseUp)
        #expect(canvas.footRoom == 0 && canvas.scrollView.contentInset.bottom < 100)
        #expect(reporter.closeUps.last?.1 == nil)
        _ = runtime.retireAll()
    }

    @Test("A page nobody opened one over has none of it")
    func notOpened() {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter), pages = ruled(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        runtime.setZoomWindowPlace(CGRect(x: 16, y: 800, width: 700, height: 300))
        #expect(runtime.zoomWindow == nil)
        #expect(runtime.canvases[pages[0].id]?.footRoom == 0)
        _ = runtime.retireAll()
    }

    @Test("What is written in it is one stroke of the page at the page's size, reported once as any other")
    func writes() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame).rect
        write(canvas, word(at: 0.2, in: frame))
        #expect(reporter.inkChanges.count == 1)
        let stroke = try #require(reporter.inkChanges.last?.ink.strokes.first)
        #expect(stroke.pen == testPen, "as thick as the pen is on the page")
        #expect(frame.insetBy(dx: -2, dy: -2).contains(stroke.bounds))
        // On the page itself a stroke still works, and moves nothing.
        canvas.pencilLands(inZoomWindow: false)
        commitStroke(on: canvas)
        #expect(reporter.inkChanges.count == 2)
        #expect(window.frame?.rect == frame)
        _ = runtime.retireAll()
    }

    @Test("Ink is drawn in the window where it is on the page, enlarged")
    func drawsInBoth() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame).rect
        runtime.view.layoutIfNeeded()
        let shown = try #require(canvas.closeUp)
        shown.layoutIfNeeded()
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        write(canvas, (0..<10).map { CGPoint(x: middle.x - 5 + CGFloat($0), y: middle.y) })
        func dark(_ glass: InkGlass?) -> CGPoint? {
            let picture = canvas.surface.renderer.pixels(of: glass)
            var sum = CGPoint.zero, count = 0.0
            for y in 0..<picture.height {
                for x in 0..<picture.width {
                    let at = (y * picture.width + x) * 4
                    guard picture.bytes[at] < 80, picture.bytes[at + 1] < 80, picture.bytes[at + 2] < 80, picture.bytes[at + 3] > 200 else { continue }
                    sum.x += CGFloat(x)
                    sum.y += CGFloat(y)
                    count += 1
                }
            }
            return count > 0 ? CGPoint(x: sum.x / count, y: sum.y / count) : nil
        }
        let scale = shown.traitCollection.displayScale
        let inWindow = try #require(dark(shown.surface.glass))
        #expect(abs(inWindow.x / scale - shown.bounds.midX) < 8)
        #expect(abs(inWindow.y / scale - shown.bounds.midY) < 8)
        let onPage = try #require(dark(nil)), place = canvas.surface.convert(middle, from: canvas.pageView)
        #expect(abs(onPage.x / scale - place.x) < 3 && abs(onPage.y / scale - place.y) < 3)
        _ = runtime.retireAll()
    }

    @Test("Writing in the shade makes it go on along the line, once the Pencil has been away a while and not before")
    func goesOn() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), start = try #require(window.frame)
        write(canvas, word(at: 0.4, in: start.rect))
        try await Task.sleep(for: .milliseconds(700))
        #expect(window.frame == start, "not in the shade")

        // A word that reaches the shade, its letters a fifth of a second
        // apart.
        for share in [0.78, 0.84, 0.9] {
            write(canvas, word(at: share, in: start.rect))
            #expect(window.frame == start)
            try await Task.sleep(for: .milliseconds(200))
            #expect(window.frame == start, "between the strokes of a word")
        }
        // And never under a Pencil that is down.
        canvas.pencilLands(inZoomWindow: true)
        canvas.received(.began, real: [penSample(CGPoint(x: start.rect.midX, y: start.rect.midY))], pencil: true)
        try await Task.sleep(for: .milliseconds(700))
        #expect(window.frame == start)
        canvas.received(.ended, real: [], pencil: true)
        canvas.pencilLeft()
        try await waitUntil { window.frame != start }
        let next = try #require(window.frame)
        #expect(abs(next.rect.minX - start.rect.minX - start.rect.width * 0.75) < 0.01)
        #expect(next.rect.minY == start.rect.minY && next.lineStart == start.lineStart)
        #expect(reporter.inkChanges.last?.ink.strokes.count == 5, "every stroke is on the page")
        _ = runtime.retireAll()
    }

    @Test("At the end of the line it goes to the next, where this one began")
    func goesDown() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), start = try #require(window.frame)
        for _ in 0..<12 { if window.frame?.rect.maxX != CGFloat(Self.lines.right) { window.perform(.right) } }
        let end = try #require(window.frame)
        #expect(end.rect.maxX == 580 && end.rect.minY == start.rect.minY)
        write(canvas, word(at: 0.9, in: end.rect))
        try await waitUntil { window.frame != end }
        #expect(window.frame?.rect.minX == start.rect.minX)
        #expect(window.frame.map { abs($0.rect.minY - start.rect.minY - 24) < 0.01 } == true)
        _ = runtime.retireAll()
    }

    @Test("Taken back before it goes, erased, rubbed out by a highlighter or told to stay, it stays")
    func staysPut() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), start = try #require(window.frame)
        write(canvas, word(at: 0.9, in: start.rect))
        runtime.installContent(.editable(id: pages[0].id, ink: Ink(), layers: [], composite: nil, inkSeq: InkSeq(5)))
        try await Task.sleep(for: .milliseconds(700))
        #expect(window.frame == start, "the stroke was undone")

        let marker = InkEngine.defaults(.highlighter, color: RGBA8(red: 255, green: 220, blue: 0, alpha: 255))
        runtime.apply(environment(.pen(marker)))
        write(canvas, word(at: 0.9, in: start.rect))
        try await Task.sleep(for: .milliseconds(700))
        #expect(window.frame == start, "a highlighter goes back over what is written")

        runtime.apply(environment())
        window.perform(.follow)
        #expect(!window.view.follows)
        write(canvas, word(at: 0.9, in: start.rect))
        try await Task.sleep(for: .milliseconds(700))
        #expect(window.frame == start)
        window.perform(.follow)
        write(canvas, word(at: 0.92, in: start.rect))
        try await waitUntil { window.frame != start }
        _ = runtime.retireAll()
    }

    @Test("A Pencil that comes back just as it goes is still writing there, and one that comes later finds it arrived")
    func thePencilComesBack() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), start = try #require(window.frame)
        write(canvas, word(at: 0.9, in: start.rect))
        window.goOn()
        #expect(window.frame != start)
        canvas.pencilLands(inZoomWindow: true)
        #expect(window.frame == start && canvas.closeUp?.seen == start.rect)
        canvas.received(.began, real: [penSample(CGPoint(x: start.rect.midX, y: start.rect.midY))], pencil: true)
        canvas.received(.ended, real: [], pencil: true)
        canvas.pencilLeft()

        write(canvas, word(at: 0.9, in: start.rect))
        window.goOn()
        let next = try #require(window.frame)
        try await Task.sleep(for: .milliseconds(170))
        canvas.pencilLands(inZoomWindow: true)
        #expect(window.frame == next && canvas.closeUp?.seen == next.rect, "at once, under the first point")
        canvas.received(.began, real: [penSample(CGPoint(x: next.rect.midX, y: next.rect.midY))], pencil: true)
        canvas.received(.ended, real: [], pencil: true)
        canvas.pencilLeft()
        _ = runtime.retireAll()
    }

    @Test("Put away or made another size while it is written in, the stroke is kept as far as it got, and nothing after it is read")
    func goesFromUnderThePencil() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id])
        for step in 1...2 {
            let points = word(at: 0.3, in: try #require(window.frame).rect)
            canvas.pencilLands(inZoomWindow: true)
            canvas.received(.began, real: [penSample(points[0])], pencil: true)
            for (index, point) in points.enumerated().dropFirst() { canvas.received(.moved, real: [penSample(point, t: Double(index) / 120)], pencil: true) }
            #expect(canvas.isToolInUse)
            if step == 1 {
                runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: runtime.view.bounds.size, left: 16, right: 260, margin: 20))
            } else {
                runtime.apply(environment(out: nil))
            }
            #expect(!canvas.isToolInUse)
            #expect(reporter.inkChanges.last?.ink.strokes.count == step)
        }
        _ = runtime.retireAll()
    }

    // MARK: Turned, and made another size

    /// 11-inch in both its ways and a narrow window of it, with the bars over
    /// the page as the app has them: the toolbar is on a second line where
    /// the first has no room for it.
    private static let lying = CGSize(width: 1210, height: 834), standing = CGSize(width: 834, height: 1210), narrow = CGSize(width: 390, height: 1210)

    /// The canvas laid out and the app telling it of its bars and the zoom
    /// window's place, one after the other in either order.
    private func turn(_ runtime: PagedCanvasController, to size: CGSize, toldFirst: Bool) {
        let layOut = {
            runtime.view.window?.frame.size = size
            runtime.view.window?.layoutIfNeeded()
        }
        if !toldFirst { layOut() }
        runtime.setChromeInsets(UIEdgeInsets(top: size.width < 1000 ? 144 : 92, left: 0, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: size.width < 1000 ? 52 : 0, left: 0, bottom: 0, right: 0))
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: size, left: 16, right: 16, margin: 20))
        if toldFirst { layOut() }
    }

    /// By a finger, onto line `line` of the page in front.
    private func drag(_ window: CanvasZoomWindow, toLine line: Int, on runtime: PagedCanvasController) throws {
        let page = try #require(window.page), place = try #require(runtime.placeOnGlass(of: page)), frame = try #require(window.frame).rect
        let y = Self.lines.first + Double(line) * Self.lines.spacing - frame.height * ZoomPaper.lineAt
        let from = CGPoint(x: place.origin.x + frame.midX * place.zoom, y: place.origin.y + frame.midY * place.zoom)
        window.land(7, at: from, time: 0)
        window.move(7, to: CGPoint(x: from.x + 12, y: from.y + (y - frame.minY) * place.zoom))
        window.lift(7, at: from)
    }

    /// The page at its fit is at its rest, or up from it by what shows the
    /// whole frame and no more.
    private func isAtItsPlace(_ canvas: PageCanvasController, _ window: CanvasZoomWindow, _ said: Comment) throws {
        let view = canvas.scrollView, frame = try #require(window.frame).rect
        #expect(CanvasRoom.isAtFit(zoom: view.zoomScale, fit: view.minimumZoomScale), said)
        let area = CanvasRoom.open(view.bounds.size, insets: canvas.chromeInsets, foot: canvas.footRoom)
        let up = view.contentOffset.y + view.contentInset.top, at = canvas.pageView.convert(frame, to: canvas.view)
        #expect(at.minY >= area.minY - 1 && at.maxY <= area.maxY + 1, said)
        #expect(canvas.view.convert(at, to: window.view.superview).maxY < window.view.center.y - window.view.bounds.height / 2, said)
        #expect(abs(up - max(0, at.maxY + up - area.maxY)) < 1, said)
        #expect(abs(view.contentOffset.x + view.contentInset.left) < 1, said)
    }

    @Test("Turned, or made narrow and wide again, a page at its fit goes back to its rest, or only as far up from it as shows the whole frame", arguments: [0, 1, 2, 14, 29], [false, true])
    func turns(line: Int, toldFirst: Bool) throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 3)
        settle(runtime, at: 1)
        #expect(window.page == pages[1].id)
        let canvas = try #require(runtime.canvases[pages[1].id])
        for from in [Self.lying, Self.standing, Self.narrow] {
            turn(runtime, to: from, toldFirst: toldFirst)
            try drag(window, toLine: line, on: runtime)
            for to in [Self.standing, Self.lying, Self.narrow, Self.standing, Self.narrow, Self.lying, from] where to != runtime.view.bounds.size {
                turn(runtime, to: to, toldFirst: toldFirst)
                try isAtItsPlace(canvas, window, "line \(line), from \(from) to \(to)")
                // The pages beside it, which have no frame, are at their rest.
                for other in [pages[0], pages[2]] {
                    guard let view = runtime.canvases[other.id]?.scrollView else { continue }
                    #expect(abs(view.contentOffset.y + view.contentInset.top) < 1, "beside, from \(from) to \(to)")
                }
            }
        }
        runtime.apply(environment(out: nil))
        #expect(abs(canvas.scrollView.contentOffset.y + canvas.scrollView.contentInset.top) < 1, "back at its rest once the window goes")
        _ = runtime.retireAll()
    }

    @Test("In a strip and on a zoomed page the frame is clear of the bars and the window after a turn too", arguments: [
        PageScrolling.builtIn, PageScrolling(direction: .vertical, turning: .continuous),
    ], [false, true])
    func turnsZoomedAndInAStrip(_ scrolling: PageScrolling, toldFirst: Bool) async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 3, scrolling: scrolling)
        turn(runtime, to: Self.lying, toldFirst: toldFirst)
        for (line, zoom) in [(2, 1.0), (14, 1), (29, 1), (2, 2), (14, 2), (29, 2)] {
            let first = try #require(runtime.canvases[pages[0].id]), view = scrolling.isContinuous ? runtime.scrollView : first.scrollView
            view.zoomScale = view.minimumZoomScale * zoom
            try drag(window, toLine: line, on: runtime)
            let page = try #require(window.page)
            for to in [Self.standing, Self.lying, Self.narrow, Self.lying] {
                turn(runtime, to: to, toldFirst: toldFirst)
                #expect(window.page == page, "line \(line) at \(zoom), to \(to)")
                let canvas = try #require(runtime.canvases[page]), foot = window.view.center.y - window.view.bounds.height / 2
                func at() -> CGRect {
                    guard let place = runtime.placeOnGlass(of: page), let frame = window.frame?.rect else { return .null }
                    return CGRect(x: 0, y: place.origin.y + frame.minY * place.zoom, width: 1, height: frame.height * place.zoom)
                }
                try? await waitUntil(.seconds(5)) { at().minY >= canvas.chromeInsets.top - 1 && at().maxY <= foot }
                #expect(at().minY >= canvas.chromeInsets.top - 1 && at().maxY <= foot, "line \(line) at \(zoom), to \(to): \(at())")
            }
        }
        _ = runtime.retireAll()
    }

    @Test("Opened on a page scrolled under the bars, and under a toolbar that takes a second line, the whole frame is clear of them")
    func clearOfTheBars() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter), page = ruled(1)[0], line = 80 + 24.0 * 12
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        let word = InkStroke.drawn(testPen, through: (0..<8).map { CGPoint(x: 100 + Double($0) * 4, y: line - Double($0 % 2) * 6) })
        runtime.installContent(.editable(id: page.id, ink: Ink(strokes: [word]), layers: [], composite: nil, inkSeq: InkSeq(1)))
        turn(runtime, to: Self.lying, toldFirst: false)
        let canvas = try #require(runtime.canvases[page.id]), view = canvas.scrollView
        view.zoomScale = view.minimumZoomScale * 2
        // The word just under the bars, and the top of its frame behind them.
        view.contentOffset.y = canvas.pageView.convert(CGPoint(x: 0, y: line - 8), to: view).y - 92
        runtime.apply(environment())
        let window = try #require(runtime.zoomWindow), frame = try #require(window.frame).rect
        #expect(abs(frame.minY + frame.height * ZoomPaper.lineAt - line) < 0.01)
        func top() -> CGFloat { canvas.pageView.convert(frame, to: runtime.view).minY }
        #expect(abs(top() - 92) < 1, "no further than it takes")
        runtime.setChromeInsets(UIEdgeInsets(top: 144, left: 0, bottom: 20, right: 0), toolbar: UIEdgeInsets(top: 52, left: 0, bottom: 0, right: 0))
        #expect(abs(top() - 144) < 1)
        _ = runtime.retireAll()
    }

    @Test("The keyboard lifts the page over the window, and as it goes the page is back at its rest", arguments: [2, 29])
    func afterTheKeyboard(line: Int) throws {
        let reporter = RecordingReporter(), low = textLayer("low on the page", x: 100, y: 700)
        let runtime = hosted(reporter), page = ruled(1)[0], text = CanvasTool.text(.body, .leading)
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        installBlank(page.id, on: runtime, layers: [low])
        turn(runtime, to: Self.standing, toldFirst: false)
        runtime.apply(environment(text))
        let canvas = try #require(runtime.canvases[page.id]), window = try #require(runtime.zoomWindow), screen = try #require(canvas.view.window?.windowScene?.screen).bounds
        try drag(window, toLine: line, on: runtime)
        turn(runtime, to: Self.lying, toldFirst: false)
        turn(runtime, to: Self.standing, toldFirst: false)
        let before = canvas.scrollView.contentOffset
        guard case .text(let box) = low.payload else { return }
        canvas.tapped(at: CGPoint(x: box.rect.x + 5, y: box.rect.y + 5))
        runtime.beginTextEditing(on: page.id, TextEditStart(layer: low.id, text: box))
        for frame in [CGRect(x: 0, y: screen.maxY - 500, width: screen.width, height: 500), nil] {
            NotificationCenter.default.post(name: frame == nil ? UIResponder.keyboardWillHideNotification : UIResponder.keyboardWillChangeFrameNotification, object: nil, userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame ?? .zero),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0.25), UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: 7),
            ])
            if frame != nil, line == 2 { #expect(canvas.scrollView.contentOffset.y > before.y + 1, "lifted") }
        }
        try isAtItsPlace(canvas, window, "line \(line)")
        #expect(abs(canvas.scrollView.contentOffset.y - before.y) < 1)
        canvas.commitTextEditing()
        _ = runtime.retireAll()
    }

    @Test("Opened over the last line on the page, the page comes up from under it, and goes back when it closes")
    func opensOverTheLastLine() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter), page = ruled(1)[0], foot = 80 + 24.0 * 29
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        let words = (0..<3).map { word in
            InkStroke.drawn(testPen, through: (0..<8).map { CGPoint(x: 100 + Double(word) * 60 + Double($0) * 4, y: foot - Double($0 % 2) * 6) })
        }
        runtime.installContent(.editable(id: page.id, ink: Ink(strokes: words), layers: [], composite: nil, inkSeq: InkSeq(1)))
        runtime.view.layoutIfNeeded()
        let canvas = try #require(runtime.canvases[page.id]), before = canvas.scrollView.contentOffset
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: runtime.view.bounds.size, left: 16, right: 16, margin: 20))
        runtime.apply(environment())
        let window = try #require(runtime.zoomWindow), frame = try #require(window.frame).rect
        #expect(abs(frame.minY + frame.height * ZoomPaper.lineAt - foot) < 0.01, "on the line last written")
        let shown = canvas.pageView.convert(frame, to: runtime.view), top = window.view.center.y - window.view.bounds.height / 2
        #expect(canvas.scrollView.contentOffset.y > before.y, "\(shown) over \(top)")
        #expect(shown.maxY < top)
        runtime.apply(environment(out: nil))
        #expect(canvas.scrollView.contentOffset == before)
        _ = runtime.retireAll()
    }

    @Test("From right to left it starts at the right, is shaded at the left and goes on that way")
    func rightToLeft() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, setup: ZoomWindowSetup(isRightToLeft: true))
        let canvas = try #require(runtime.canvases[pages[0].id]), start = try #require(window.frame)
        #expect(start.rect.maxX == 580)
        #expect(window.view.shade.frame.minX == 0)
        write(canvas, word(at: 0.08, in: start.rect))
        try await waitUntil { window.frame != start }
        #expect(window.frame.map { $0.rect.minX < start.rect.minX } == true)
        #expect(window.view.buttons[.right]?.isEnabled == true, "back")
        _ = runtime.retireAll()
    }

    @Test("The bar: the arrows go where they point and dim at the ends, and undo, thickness and close ask the app")
    func bar() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let start = try #require(window.frame)
        window.perform(.right)
        #expect(window.frame.map { $0.rect.minX > start.rect.minX } == true)
        window.perform(.left)
        #expect(window.frame?.rect == start.rect)
        window.perform(.down)
        #expect(window.frame.map { abs($0.rect.minY - start.rect.minY - 24) < 0.01 && $0.rect.minX == start.rect.minX } == true)
        // To the edge of the page, which is before the line begins.
        while window.view.buttons[.left]?.isEnabled == true { window.perform(.left) }
        #expect(window.frame?.rect.minX == 0)

        #expect(window.view.buttons[.undo]?.isEnabled == false)
        runtime.setUndoAvailability(canUndo: true, canRedo: false)
        #expect(window.view.buttons[.undo]?.isEnabled == true)
        window.perform(.undo)
        #expect(reporter.undoRequests == 1)
        window.perform(.widths)
        #expect(reporter.zoomWindowWidths.count == 1)
        #expect(reporter.zoomWindowWidths.last.map { window.view.frame.contains($0) } == true)
        runtime.apply(environment(.lasso(.freehand)))
        #expect(window.view.buttons[.widths]?.isEnabled == false, "a lasso has no thickness")
        window.perform(.close)
        #expect(reporter.zoomWindowsPutAway == 1)
        _ = pages
        _ = runtime.retireAll()
    }

    @Test("Every button of the bar is 44 points to press, inside the window, and none is over another", arguments: [
        CGSize(width: 1194, height: 834), CGSize(width: 834, height: 1194), CGSize(width: 520, height: 900), CGSize(width: 340, height: 900),
    ], [WritingHand.right, .left])
    func buttons(_ size: CGSize, _ hand: WritingHand) throws {
        let reporter = RecordingReporter()
        let (runtime, _, window) = try pages(reporter, setup: ZoomWindowSetup(hand: hand))
        runtime.view.window?.frame.size = size
        runtime.view.window?.layoutIfNeeded()
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: size, left: 16, right: 16, margin: 20))
        window.view.layoutIfNeeded()
        let shown = window.view.buttons.filter { !$0.value.isHidden }
        #expect(shown.count >= 6)
        for (action, button) in shown {
            #expect(button.frame.width >= 44 && button.frame.height >= 44, "\(action)")
            #expect(window.view.bounds.contains(button.convert(button.bounds, to: window.view)), "\(action)")
            for (other, next) in shown where other != action { #expect(button.frame.intersection(next.frame).width < 0.5, "\(action) and \(other)") }
        }
        let left = try #require(window.view.buttons[.left]).frame, right = try #require(window.view.buttons[.right]).frame
        #expect(left.minX < right.minX)
        #expect(hand == .right ? left.maxX < window.view.bounds.midX : left.minX > window.view.bounds.midX)
        #expect(runtime.zoomWindowPlace == window.view.frame)
        _ = runtime.retireAll()
    }

    @Test("A finger drags the frame and sizes it by its corner; the Pencil writes through it, and a tap is the page's")
    func fingersOnTheFrame() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let start = try #require(window.frame), place = try #require(runtime.placeOnGlass(of: pages[0].id))
        func glass(_ point: CGPoint) -> CGPoint { CGPoint(x: place.origin.x + point.x * place.zoom, y: place.origin.y + point.y * place.zoom) }
        let middle = glass(CGPoint(x: start.rect.midX, y: start.rect.midY))
        window.land(1, at: middle, time: 0)
        window.move(1, to: CGPoint(x: middle.x + 4, y: middle.y))
        #expect(window.frame == start, "no further than a tap wanders")
        window.move(1, to: CGPoint(x: middle.x + 60, y: middle.y + 100))
        let dragged = try #require(window.frame)
        #expect(abs(dragged.rect.minX - start.rect.minX - 60 / place.zoom) < 0.01)
        #expect(abs(dragged.rect.minY - start.rect.minY - 100 / place.zoom) < 0.01)
        window.lift(1, at: nil)
        // Onto a line, or where it was let go between two.
        #expect(window.frame.map { abs($0.rect.minY - dragged.rect.minY) <= 24 * 0.3 } == true)

        let now = try #require(window.frame), corner = glass(CGPoint(x: now.rect.maxX, y: now.rect.maxY))
        window.land(2, at: CGPoint(x: corner.x + 15, y: corner.y + 15), time: 1)
        window.move(2, to: CGPoint(x: corner.x + 75, y: corner.y + 30))
        let sized = try #require(window.frame)
        #expect(sized.rect.width > now.rect.width + 20)
        #expect(sized.rect.minX == now.rect.minX && sized.rect.minY == now.rect.minY)
        #expect(abs(sized.rect.width / sized.rect.height - now.rect.width / now.rect.height) < 0.01)
        window.lift(2, at: nil)
        // Away from it, the page is the page's.
        window.land(3, at: glass(CGPoint(x: start.rect.midX, y: 700)), time: 2)
        window.move(3, to: .zero)
        #expect(window.frame == sized || window.frame?.rect.size == sized.rect.size)
        _ = runtime.retireAll()
    }

    @Test("A lasso drawn in the window selects there, with its frame and toolbar in the window, and closing puts it down")
    func lassoInTheWindow() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame).rect
        write(canvas, word(at: 0.4, in: frame))
        runtime.apply(environment(.lasso(.freehand)))
        let ink = try #require(canvas.ink.strokes.first).bounds.insetBy(dx: -4, dy: -4)
        let loop = (0...24).map { step -> CGPoint in
            let turn = Double(step) / 24 * 2 * .pi
            return CGPoint(x: ink.midX + cos(turn) * ink.width, y: ink.midY + sin(turn) * ink.height)
        }
        write(canvas, loop)
        let shown = try #require(canvas.closeUp)
        #expect(!shown.overlay.subviews.isEmpty, "its frame is in the window")
        let bar = try #require(canvas.selectionBar)
        #expect(bar.isDescendant(of: shown))
        #expect(canvas.overlayView.subviews.allSatisfy { $0 is ZoomFrameView || $0 is InkSurfaceView }, "and none on the page")
        runtime.apply(environment(.lasso(.freehand), out: nil))
        window.view.layer.removeAllAnimations()
        canvas.closeCloseUp()
        #expect(canvas.selectionBar == nil)
        _ = runtime.retireAll()
    }

    @Test("Writing chosen for a lasso in the window has it selected on the page instead, where it stays as the window goes")
    func writingInTheWindow() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id])
        write(canvas, word(at: 0.4, in: try #require(window.frame).rect))
        runtime.apply(environment(.lasso(.freehand)))
        canvas.pencilLands(inZoomWindow: true)
        canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id)))
        let shown = try #require(canvas.closeUp), bar = try #require(canvas.selectionBar)
        #expect(bar.isDescendant(of: shown))
        canvas.performSelectionAction(.writing)
        #expect(reporter.writingRequests.map(\.strokeIDs) == [Set(canvas.ink.strokes.map(\.id))])
        let now = try #require(canvas.selectionBar)
        #expect(!now.isDescendant(of: shown) && now.isDescendant(of: canvas.view))
        runtime.apply(environment(.lasso(.freehand), out: nil))
        canvas.closeCloseUp()
        guard case .strokes = canvas.phase else { Issue.record("put down with the window"); return }
        #expect(canvas.selectionBar != nil)
        _ = runtime.retireAll()
    }

    @Test("A shape selected in the window has its dots there, and an arrow drawn from one is drawn in both and let go at the window's size")
    func arrowInTheWindow() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, tool: .lasso(.freehand))
        let canvas = try #require(runtime.canvases[pages[0].id]), seen = try #require(window.frame).rect
        func box(_ left: CGFloat, _ width: CGFloat) -> Layer {
            let rect = PageRect(x: seen.minX + seen.width * left, y: seen.minY + seen.height * 0.3, width: seen.width * width, height: seen.height * 0.4)
            let shape = ShapeLayer(width: rect.width, height: rect.height, form: .rectangle, fill: ShapeLayer.fills[0].color, border: ShapeLayer.lines[0].color)
            return Layer(id: LayerID(), transform: .unitSquare(to: rect), payload: .shape(shape), raised: 5_000)
        }
        let a = box(0.1, 0.2), b = box(0.7, 0.2)
        canvas.setLayers([a, b])
        let shown = try #require(canvas.closeUp), zoom = shown.zoom
        #expect(zoom > canvas.zoomScale * 2)

        /// From the dot on the right of the first to `gap` points of the
        /// window short of the second.
        func pull(short gap: CGFloat, lets: Bool = true) throws {
            canvas.pencilLands(inZoomWindow: true)
            canvas.tapped(at: centre(of: a))
            canvas.pencilLeft()
            let held = try #require(shown.overlay.subviews.compactMap { $0 as? LayerSelectionView }.first, "its frame is in the window")
            #expect(selectionFrame(on: canvas) == nil && canvas.selectionBar?.isDescendant(of: shown) == true)
            held.layoutIfNeeded()
            let y = centre(of: a).y, from = CGPoint(x: a.placement.tx + a.placement.a + 2 / zoom, y: y), to = CGPoint(x: b.placement.tx - gap / zoom, y: y)
            held.beginDrag(at: held.convert(from, from: shown.overlay), toward: CGPoint(x: to.x - from.x, y: 0))
            held.continueDrag(to: held.convert(to, from: shown.overlay), by: CGPoint(x: (to.x - from.x), y: 0))
            if lets { held.endDrag() }
        }
        func lines(_ view: UIView) -> Int { view.layer.sublayers?.filter { ($0 as? CAShapeLayer)?.lineWidth == CGFloat(ShapeLayer.weight) }.count ?? 0 }

        let before = (lines(canvas.overlayView), lines(shown.overlay))
        try pull(short: 12, lets: false)
        #expect(lines(canvas.overlayView) > before.0 && lines(shown.overlay) > before.1)
        try #require(shown.overlay.subviews.compactMap { $0 as? LayerSelectionView }.first).endDrag()
        guard case .new(let joined)? = reporter.arrows.last else { Issue.record("none was drawn"); return }
        #expect(joined.from.hold?.layer == a.id && joined.to.hold?.layer == b.id)
        #expect(reporter.styled.compactMap { $0 }.allSatisfy { !$0.isLow }, "its card is over the window, not under the bars")

        // No nearer on the page than one that joins there.
        canvas.setLayers([a, b])
        try pull(short: 40)
        guard case .new(let loose)? = reporter.arrows.last, reporter.arrows.count == 2 else { Issue.record("no second one was drawn"); return }
        #expect(loose.to.hold == nil && 40 / zoom * canvas.zoomScale < 18)

        // A stroke held into a shape there is as it is on the page: ink.
        #expect(reporter.inkChanges.isEmpty)
        runtime.apply(environment(.lasso(.freehand), out: nil))
        canvas.closeCloseUp()
        #expect(canvas.selection == nil && lines(canvas.overlayView) == before.0)
        _ = runtime.retireAll()
    }

    @Test("The eraser takes in the window what it is over there")
    func erases() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame).rect
        write(canvas, word(at: 0.2, in: frame))
        write(canvas, word(at: 0.6, in: frame))
        #expect(canvas.ink.strokes.count == 2)
        runtime.apply(environment(.eraser(CanvasEraser(.stroke, diameter: 8))))
        write(canvas, word(at: 0.6, in: frame))
        #expect(canvas.ink.strokes.count == 1)
        #expect(canvas.ink.strokes.first.map { $0.bounds.maxX < frame.midX } == true)
        #expect(window.frame?.rect == frame)
        _ = runtime.retireAll()
    }

    @Test("A page turned to is the one it shows, and turned back to, it is where it was", arguments: [
        PageScrolling.builtIn, PageScrolling(direction: .vertical, turning: .continuous),
    ])
    func pagesTurn(_ scrolling: PageScrolling) throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 3, scrolling: scrolling)
        window.perform(.down)
        window.perform(.right)
        let there = try #require(window.frame)
        settle(runtime, at: 1)
        #expect(window.page == pages[1].id)
        #expect(runtime.canvases[pages[0].id].map { $0.closeUp == nil && $0.zoomFrame == nil } ?? true)
        #expect(runtime.canvases[pages[1].id]?.closeUp === window.closeUp)
        settle(runtime, at: 0)
        #expect(window.page == pages[0].id && window.frame?.rect == there.rect)
        _ = runtime.retireAll()
    }

    @Test("Down from the last line goes to the next page's first, and past the last page adds one only as a pull does")
    func pastThePage() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 2)
        var count = 0
        while window.page == pages[0].id, count < 60 {
            window.perform(.down)
            count += 1
            if runtime.isMovingPages || count > 25 { settle(runtime, at: 1) }
        }
        #expect(window.page == pages[1].id)
        #expect(window.frame.map { $0.rect.minY < 100 && $0.rect.minX == 60 } == true)
        for _ in 0..<40 { window.perform(.down) }
        #expect(reporter.boundaries == [.end], "asked for one page, once")
        _ = runtime.retireAll()
    }

    @Test("A page deleted, turned or made another size under it leaves it on a page that is there")
    func pagesChange() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 2)
        for _ in 0..<20 { window.perform(.down) }
        let turned = PageDescriptor(id: pages[0].id, geometry: PageGeometry.letter.rotated(by: .clockwise))
        runtime.setPages([turned, pages[1]], seq: StructureSeq(2), answering: nil)
        let frame = try #require(window.frame)
        #expect(CGRect(x: 0, y: 0, width: 792, height: 612).insetBy(dx: -0.01, dy: -0.01).contains(frame.rect))
        #expect(runtime.canvases[pages[0].id]?.closeUp?.overlay.bounds.size == CGSize(width: 792, height: 612))
        runtime.setPages([pages[1]], seq: StructureSeq(3), answering: nil)
        #expect(window.page == pages[1].id && window.closeUp != nil && window.isOut)
        _ = runtime.retireAll()
    }

    @Test("A board has it, with no line to end and the page's own pan left alone")
    func board() throws {
        let reporter = RecordingReporter()
        let boards = [PageDescriptor(id: PageID(), geometry: .board, board: .dotted)]
        let runtime = PagedCanvasController(reporter: reporter, environment: testEnvironment)
        runtime.setPages(boards, seq: StructureSeq(1), answering: nil)
        runtime.scroll(to: boards[0].id)
        host(runtime)
        installBlank(boards[0].id, on: runtime)
        runtime.view.layoutIfNeeded()
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: runtime.view.bounds.size, left: 16, right: 16, margin: 20))
        runtime.apply(environment())
        let window = try #require(runtime.zoomWindow), canvas = try #require(runtime.canvases[boards[0].id])
        let start = try #require(window.frame)
        #expect(runtime.shownPage(boards[0].id).contains(CGPoint(x: start.rect.midX, y: start.rect.midY)), "where the board is being looked at")
        write(canvas, word(at: 0.3, in: start.rect))
        #expect(reporter.inkChanges.last?.ink.strokes.count == 1)
        for _ in 0..<30 { window.perform(.right) }
        #expect(window.frame.map { $0.rect.minY == start.rect.minY && $0.rect.minX > start.rect.minX + 1000 } == true)
        window.perform(.down)
        #expect(window.frame?.rect.minX == start.rect.minX)
        #expect(reporter.closeUps.isEmpty, "nothing on a board is drawn for it")
        _ = runtime.retireAll()
    }

    @Test("The frame is brought clear of the window, and the page may be scrolled clear of it at its fit", arguments: [
        PageScrolling.builtIn, PageScrolling(direction: .vertical, turning: .continuous),
    ])
    func staysInSight(_ scrolling: PageScrolling) async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, 2, scrolling: scrolling)
        for step in 0..<27 {
            window.perform(.down)
            try await waitUntil(.seconds(5)) {
                guard let frame = window.frame, let place = runtime.placeOnGlass(of: pages[0].id) else { return false }
                return place.origin.y + frame.rect.maxY * place.zoom <= window.view.frame.minY
            }
            #expect(window.page == pages[0].id, "line \(step)")
        }
        _ = runtime.retireAll()
    }

    @Test("A ruler over the window: a line begun at its edge runs along it at the window's size")
    func ruler() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        var environment = environment()
        environment = CanvasEnvironment(
            tool: environment.tool, theme: environment.theme, appearance: environment.appearance, isRulerOut: true, zoomWindow: ZoomWindowSetup()
        )
        runtime.apply(environment)
        let ruler = try #require(runtime.ruler), canvas = try #require(runtime.canvases[pages[0].id])
        ruler.turn(to: 0)
        let content = window.view.convert(window.view.content.frame, to: runtime.view)
        ruler.land(1, at: ruler.ruler.middle)
        ruler.move(1, to: CGPoint(x: ruler.ruler.middle.x, y: ruler.ruler.middle.y + 20))
        ruler.follow()
        ruler.move(1, to: CGPoint(x: content.midX, y: content.midY))
        ruler.follow()
        ruler.lift(1)
        let place = try #require(window.placeOnGlass), edge = ruler.ruler.measuredMiddle
        let start = CGPoint(x: (edge.x - place.origin.x) / place.zoom, y: (edge.y - place.origin.y) / place.zoom)
        #expect(window.frame?.rect.contains(start) == true)
        write(canvas, (0..<20).map { CGPoint(x: start.x + Double($0), y: start.y + sin(Double($0)) * 3) })
        let stroke = try #require(reporter.inkChanges.last?.ink.strokes.first)
        let heights = stroke.samples.map(\.point.y)
        #expect((heights.max() ?? 0) - (heights.min() ?? 0) < 0.02)
        #expect(runtime.view.subviews.firstIndex(of: ruler.view)! > runtime.view.subviews.firstIndex(of: window.view)!)
        _ = runtime.retireAll()
    }

    @Test("What it shows is asked for at its own pixels, and what comes is drawn there without the page being drawn again")
    func asksForItsOwnPixels() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let page = pages[0].id, canvas = try #require(runtime.canvases[page])
        let base = try #require(picture(612, 792))
        runtime.updateComposite(on: page, Composite(image: base), layers: [])
        window.perform(.right)
        let asked = try #require(reporter.closeUps.last?.1), frame = try #require(window.frame).rect
        let part = CGRect(x: asked.rect.x, y: asked.rect.y, width: asked.rect.width, height: asked.rect.height)
        #expect(part.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        #expect(asked.scale > 2 * Double(canvas.zoomScale))
        _ = runtime.retireAll()
    }

    @Test("What is written in it over an open sticky note is held by the note, as on the page, and what is begun beside the note is the page's")
    func writesOnANote() throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter)
        let canvas = try #require(runtime.canvases[pages[0].id]), frame = try #require(window.frame).rect
        let paper = Layer(
            id: LayerID(),
            transform: .unitSquare(to: PageRect(x: frame.minX + frame.width * 0.3, y: frame.minY - 40, width: 200, height: 160)),
            payload: .sticky(StickyNote(width: 200, height: 160, color: StickyNote.colors[0])), raised: 5_000
        )
        canvas.setLayers([paper])
        write(canvas, word(at: 0.4, in: frame))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.layer } == [paper.id])
        write(canvas, word(at: 0.05, in: frame))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.layer } == [paper.id, nil])
        // The same place on the page gives the same answer.
        commitStroke(on: canvas, from: CGPoint(x: paper.placement.apply(x: 0.5, y: 0.5).x, y: frame.midY), to: CGPoint(x: frame.maxX, y: frame.midY))
        #expect(reporter.inkChanges.last?.ink.strokes.last?.hold?.layer == paper.id)
        _ = runtime.retireAll()
    }

    @Test("Tape laid in it is a strip of the page, seen in both as it is laid, and it leaves the frame where it is")
    func laysTape() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages, window) = try pages(reporter, tool: .tape(StickyNote.colors[0]))
        let canvas = try #require(runtime.canvases[pages[0].id]), before = try #require(window.frame), frame = before.rect
        let shown = try #require(canvas.closeUp)
        let from = CGPoint(x: frame.minX + frame.width * 0.5, y: frame.midY), to = CGPoint(x: frame.minX + frame.width * 0.95, y: frame.midY)
        let (onPage, inWindow) = (canvas.overlayView.subviews.count, shown.overlay.subviews.count)
        canvas.pencilLands(inZoomWindow: true)
        canvas.received(.began, real: [penSample(from)], pencil: true)
        canvas.received(.moved, real: [penSample(to, t: 0.1)], pencil: true)
        #expect(canvas.overlayView.subviews.count == onPage + 1 && shown.overlay.subviews.count == inWindow + 1)
        canvas.received(.ended, real: [], pencil: true)
        canvas.pencilLeft()
        let laid = try #require(reporter.tapesLaid.last?.rect)
        #expect(laid.x <= from.x + 1 && laid.x + laid.width >= to.x - 1)
        try await Task.sleep(for: .seconds(0.7))
        #expect(window.frame == before, "only writing moves it along")
        _ = runtime.retireAll()
    }

    @Test("Whatever is done to it, in whatever order, the frame stays on its page, one page has it, and every stroke is there", arguments: [
        PageScrolling.builtIn, PageScrolling(direction: .vertical, turning: .continuous),
    ])
    func anything(_ scrolling: PageScrolling) async throws {
        let reporter = RecordingReporter()
        var dice = ZoomDice(state: 11)
        var (runtime, pages, window) = try pages(reporter, 4, scrolling: scrolling)
        var isOut = true, structure: UInt64 = 1, strokes = 0
        let sizes = [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820), CGSize(width: 390, height: 844), CGSize(width: 600, height: 230)]
        for step in 0..<400 {
            let canvas = window.page.flatMap { runtime.canvases[$0] }
            switch Int.random(in: 0..<14, using: &dice) {
            case 0:
                isOut.toggle()
                runtime.apply(environment(out: isOut ? ZoomWindowSetup(isRightToLeft: .random(using: &dice), hand: .right) : nil, scrolling: scrolling))
            case 1, 2, 3:
                guard isOut, let canvas, let frame = window.frame, canvas.closeUp != nil else { continue }
                write(canvas, word(at: .random(in: 0...0.95, using: &dice), in: frame.rect))
                strokes += 1
            case 4: window.goOn()
            case 5: window.perform([.left, .right, .down].randomElement(using: &dice)!)
            case 6: window.perform([.down, .follow, .undo, .widths].randomElement(using: &dice)!)
            case 7: settle(runtime, at: .random(in: 0..<pages.count, using: &dice))
            case 8:
                guard let size = sizes.randomElement(using: &dice) else { continue }
                runtime.view.window?.frame.size = size
                runtime.view.window?.layoutIfNeeded()
                runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: size, left: 16, right: 16, margin: 20))
            case 9:
                guard let page = window.page, let frame = window.frame, let place = runtime.placeOnGlass(of: page) else { continue }
                let corner = Bool.random(using: &dice)
                let from = CGPoint(
                    x: place.origin.x + (corner ? frame.rect.maxX : frame.rect.midX) * place.zoom, y: place.origin.y + (corner ? frame.rect.maxY : frame.rect.midY) * place.zoom
                )
                window.land(step, at: from, time: 0)
                window.move(step, to: CGPoint(x: from.x + .random(in: -500...500, using: &dice), y: from.y + .random(in: -500...500, using: &dice)))
                window.lift(step, at: Bool.random(using: &dice) ? from : nil)
            case 10:
                structure += 1
                let at = Int.random(in: 0..<pages.count, using: &dice), turn = Bool.random(using: &dice)
                if turn {
                    pages[at] = PageDescriptor(id: pages[at].id, geometry: pages[at].geometry.rotated(by: .clockwise))
                } else if pages.count > 2 {
                    pages.remove(at: at)
                }
                pages.append(contentsOf: ruled(pages.count < 4 ? 1 : 0))
                runtime.setPages(pages, seq: StructureSeq(structure), answering: nil)
                for page in pages where runtime.canvases[page.id] == nil { installBlank(page.id, on: runtime) }
            case 11: if let canvas { commitStroke(on: canvas) }
            case 12: runtime.apply(environment([CanvasTool.lasso(.freehand), .pen(testPen), .eraser(CanvasEraser(.stroke, diameter: 6)), .tape(StickyNote.colors[0])].randomElement(using: &dice)!, out: isOut ? ZoomWindowSetup() : nil, scrolling: scrolling))
            default: await hop()
            }
            window = try #require(runtime.zoomWindow)
            #expect(window.isOut == (isOut && runtime.zoomWindowPlace != nil), "step \(step)")
            #expect(runtime.canvases.values.filter { $0.closeUp != nil }.count <= 1, "step \(step)")
            guard window.isOut, let page = window.page, let frame = window.frame else { continue }
            let sheet = try #require(runtime.descriptor(of: page), "step \(step): a page that has gone").geometry.rect
            #expect(sheet.insetBy(dx: -0.01, dy: -0.01).contains(frame.rect), "step \(step): \(frame.rect) on \(sheet)")
            #expect(runtime.canvases[page]?.closeUp === window.closeUp, "step \(step)")
        }
        #expect(strokes > 20)
        runtime.apply(environment(out: nil, scrolling: scrolling))
        try await waitUntil { runtime.canvases.values.allSatisfy { $0.closeUp == nil && $0.zoomFrame == nil } }
        _ = runtime.retireAll()
    }

    private func picture(_ width: Int, _ height: Int) -> CGImage? {
        CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )?.makeImage()
    }
}
