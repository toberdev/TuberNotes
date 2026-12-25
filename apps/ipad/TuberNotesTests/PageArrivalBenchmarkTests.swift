import CoreGraphics
import CoreText
import Darwin
import Foundation
import Testing
@testable import TNCanvas
@testable import TNCore
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

/// How a page arrives on the screen, measured on a notebook the size of a
/// term's notes: 300 pages of dense handwriting and a 100-page lecture PDF.
///
/// Each scenario drives the production notebook, binding and runtime in a
/// window, frame by frame at 60 a second, the way a finger would: opening on
/// a page, turning page by page, swiping on before each turn lands, jumping
/// from the navigator, and swiping through the whole notebook. At every
/// frame it notes which slots are on the screen and whether each shows a
/// canvas that has drawn; anything else (a canvas not drawn yet, a
/// placeholder, bare ground) is a page seen loading. Beside that it reads
/// the steps `PageSteps` times, and how late each frame woke, which is the
/// main thread held by work a frame waited on.
///
/// Wall-clock, so it runs only when `TN_BENCHMARKS` is set, alone, on an
/// idle machine:
///
/// ```
/// xcodebuild test -project TuberNotes.xcodeproj -scheme TuberNotesBenchmarks \
///   -only-testing:TuberNotesTests/PageArrivalBenchmarkTests \
///   -destination "platform=iOS Simulator,name=$(< Tools/pinned-simulator)"
/// ```
///
/// Every line it prints starts `ARRIVAL`. The simulator is not an iPad: the
/// numbers compare one build with another, and the iPad's are the ones that
/// say how it feels.
@Suite(
    "Page arrival",
    .serialized,
    .enabled(
        if: ProcessInfo.processInfo.environment["TN_BENCHMARKS"] != nil,
        "A wall-clock benchmark, run only by the TuberNotesBenchmarks scheme"
    )
)
@MainActor
final class PageArrivalBenchmarkTests: HostingSuite {
    static let inkedPages = 300
    static let strokesPerPage = 384
    static let pdfPages = 100
    static let frame = Duration.microseconds(16_667)

    // MARK: The notebook

    struct Fixture {
        let directory: URL
        let store: NotebookStore
        let inked: [PageID]
        let pdf: [PageID]
        var all: [PageID] { inked + pdf }
    }

    private static var fixture: Fixture?

    /// Built once a run: each page's ink is new strokes, so no two pages
    /// share an identity, and the PDF goes in after the last inked page.
    static func large() async throws -> Fixture {
        if let fixture { return fixture }
        let started = ContinuousClock.now
        let directory = FileManager.default.temporaryDirectory.appending(path: "arrival-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let notebook = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        // The page a notebook opens with is not loaded: the window loads it.
        notebook.windowChanged(to: [notebook.pageIDs[0]])
        try await waitUntil { notebook.state(of: notebook.pageIDs[0])?.content != nil }
        var pages: [PageID] = []
        var random = SplitMix(seed: 19)
        for n in 0..<inkedPages {
            // Each page is written as it is made: a page left blank and
            // retired would be pruned before its ink came.
            let page = n == 0 ? notebook.pageIDs[0] : notebook.appendPage(after: pages[n - 1])
            pages.append(page)
            notebook.inkChanged(on: page, handwriting(strokes: strokesPerPage, random: &random))
            notebook.retired(page, finalInk: nil)
            // One save a page, so each page's strokes are one patch, as a
            // page pasted or imported whole is: the read the space does for
            // a page is the one its own patches cost.
            notebook.windowChanged(to: [])
            await notebook.flush()
            notebook.prune()
            _ = notebook.drainChanges()
        }
        notebook.pageBecameCurrent(pages[pages.count - 1])
        let pdf = try await notebook.importPDF(lecture(pages: pdfPages))
        _ = notebook.drainChanges()
        #expect(await notebook.close() == .clean)
        let store = try #require(notebook.store as? NotebookStore)
        let built = Fixture(directory: directory, store: store, inked: pages, pdf: pdf)
        fixture = built
        print("ARRIVAL fixture pages=\(built.all.count) strokesPerPage=\(strokesPerPage) built in \(ms(ContinuousClock.now - started)) ms")
        return built
    }

    /// Lines of words, each word one stroke a little over a centimetre
    /// wide that wanders up and down the way a joined hand does.
    static func handwriting(strokes: Int, random: inout SplitMix) -> Ink {
        var made: [InkStroke] = []
        var x = 48.0, y = 64.0
        while made.count < strokes {
            let width = 26 + random.unit() * 34
            if x + width > 570 { x = 48; y += 22 }
            if y > 760 { y = 64 }
            let count = 28 + Int(random.unit() * 16)
            let phase = random.unit() * 6
            let points = (0..<count).map { i -> CGPoint in
                let t = Double(i) / Double(count - 1)
                return CGPoint(x: x + t * width, y: y + sin(t * 14 + phase) * 5 + (random.unit() - 0.5) * 2)
            }
            made.append(InkStroke.drawn(testPen, through: points))
            x += width + 8 + random.unit() * 6
        }
        return Ink(strokes: made)
    }

    /// A lecture's slides: a title, body text, boxes and a chart on each.
    static func lecture(pages: Int) -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 792, height: 612)
        let consumer = CGDataConsumer(data: output)!
        let context = CGContext(consumer: consumer, mediaBox: &box, nil)!
        for n in 0..<pages {
            context.beginPage(mediaBox: &box)
            context.setFillColor(CGColor(srgbRed: 0.93, green: 0.95, blue: 0.98, alpha: 1))
            context.fill(CGRect(x: 0, y: 532, width: 792, height: 80))
            draw("Lecture \(n / 10 + 1), slide \(n % 10 + 1): the cell and its membranes", size: 26, at: CGPoint(x: 40, y: 560), in: context)
            for line in 0..<12 {
                draw("• Point \(line + 1): proteins fold in the ER and travel through the Golgi in vesicles", size: 15, at: CGPoint(x: 52, y: 490 - CGFloat(line) * 26), in: context)
            }
            context.setStrokeColor(CGColor(srgbRed: 0.2, green: 0.3, blue: 0.6, alpha: 1))
            context.setLineWidth(2)
            for bar in 0..<8 {
                let height = CGFloat(30 + (n * 7 + bar * 13) % 120)
                context.setFillColor(CGColor(srgbRed: 0.3, green: 0.5, blue: 0.8, alpha: 0.8))
                context.fill(CGRect(x: 520 + CGFloat(bar) * 30, y: 60, width: 20, height: height))
            }
            context.stroke(CGRect(x: 510, y: 50, width: 250, height: 200))
            context.endPage()
        }
        context.closePDF()
        return output as Data
    }

    private static func draw(_ string: String, size: CGFloat, at point: CGPoint, in context: CGContext) {
        let font = CTFontCreateWithName("Helvetica" as CFString, size, nil)
        let attributed = NSAttributedString(string: string, attributes: [.init(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(attributed)
        context.textPosition = point
        CTLineDraw(line, context)
    }

    // MARK: The editor

    @MainActor
    struct Editor {
        let notebook: Notebook
        let binding: EditorBinding
        let runtime: PagedCanvasController
        let window: UIWindow

        func close() async {
            _ = binding.retireAll()
            binding.drain()
            _ = await notebook.close()
            window.rootViewController = nil
        }
    }

    /// The notebook opened on `page` as the app opens one, and the time
    /// from the open to that page drawn.
    func open(_ fixture: Fixture, on page: PageID) async throws -> (Editor, opened: Double, drawn: Double?) {
        try await fixture.store.writeView(ViewState(currentPageID: page))
        PageSteps.reset()
        let started = ContinuousClock.now
        let notebook = try await Notebook.open(store: fixture.store, schedule: fast)
        let opened = Self.ms(ContinuousClock.now - started)
        let binding = EditorBinding(notebook: notebook, environment: testEnvironment, onLinkActivated: { _ in })
        let runtime = binding.host as! PagedCanvasController
        let window = host(runtime)
        let editor = Editor(notebook: notebook, binding: binding, runtime: runtime, window: window)
        var drawn: Double?
        while ContinuousClock.now - started < .seconds(5) {
            if runtime.canvases[page]?.surface.hasDrawn == true {
                drawn = Self.ms(ContinuousClock.now - started)
                break
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        return (editor, opened, drawn)
    }

    // MARK: Watching the screen

    /// What every frame showed, and how late each woke.
    final class Watch {
        var frames = 0
        var framesShowingLoading = 0
        var pagesSeenLoading: Set<PageID> = []
        var lateFrames = 0
        var latest = 0.0
        var peakReadyPages = 0
        var peakCompositeBytes = 0
        var peakFootprint: UInt64 = 0
    }

    /// One frame: which slots are on the screen and whether each has drawn.
    func look(_ editor: Editor, into watch: Watch) {
        let runtime = editor.runtime
        let layout = runtime.currentLayout
        guard !layout.isEmpty else { return }
        watch.frames += 1
        let x = runtime.scrollView.contentOffset.x, width = layout.slot.width
        let first = max(0, Int(((x + 0.5) / width).rounded(.down)))
        let last = min(layout.pageCount - 1, Int(((x + width - 0.5) / width).rounded(.up)) - 1)
        var loading = false
        if first <= last {
            for index in first...last {
                let page = editor.notebook.pageIDs[index]
                let refused = runtime.snapshots[page].map { !$0.isEditable } == true
                if runtime.canvases[page]?.surface.hasDrawn != true, !refused {
                    loading = true
                    watch.pagesSeenLoading.insert(page)
                }
            }
        }
        if loading { watch.framesShowingLoading += 1 }
    }

    func weigh(_ editor: Editor, into watch: Watch) {
        var ready = 0, bytes = 0
        for state in editor.notebook.states.values {
            guard case .ready(let content) = state else { continue }
            ready += 1
            if let image = content.composite?.image { bytes += image.bytesPerRow * image.height }
        }
        watch.peakReadyPages = max(watch.peakReadyPages, ready)
        watch.peakCompositeBytes = max(watch.peakCompositeBytes, bytes)
        watch.peakFootprint = max(watch.peakFootprint, footprint())
    }

    /// Runs `frames` frames at 60 a second, `move` placing the pages for
    /// each, and notes how late each frame woke.
    func run(_ editor: Editor, frames: Int, watch: Watch, move: (Int) -> Void) async throws {
        let clock = ContinuousClock()
        var due = clock.now
        for n in 0..<frames {
            due = due.advanced(by: Self.frame)
            try await clock.sleep(until: due)
            let late = Self.ms(clock.now - due)
            if late > 8 { watch.lateFrames += 1 }
            watch.latest = max(watch.latest, late)
            move(n)
            look(editor, into: watch)
            if n % 10 == 0 { weigh(editor, into: watch) }
        }
    }

    /// Work the main thread does between frames, a turn landing or a jump
    /// asked for, timed as the frame it holds up.
    func timed(_ watch: Watch, _ work: () -> Void) {
        let clock = ContinuousClock()
        let started = clock.now
        work()
        let took = Self.ms(clock.now - started)
        if took > 8 { watch.lateFrames += 1 }
        watch.latest = max(watch.latest, took)
    }

    /// A finger turn from where the pages rest to `index`, in `frames`
    /// frames, easing out as a released page does.
    func turn(_ editor: Editor, to index: Int, frames: Int = 15, watch: Watch) async throws {
        let runtime = editor.runtime
        let from = runtime.scrollView.contentOffset.x
        let to = runtime.currentLayout.offset(at: index).x
        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        try await run(editor, frames: frames, watch: watch) { n in
            let t = Double(n + 1) / Double(frames)
            let eased = 1 - pow(1 - t, 3)
            runtime.scrollView.setContentOffset(CGPoint(x: from + (to - from) * eased, y: 0), animated: false)
        }
        timed(watch) { runtime.scrollViewDidEndDecelerating(runtime.scrollView) }
    }

    /// Pauses `frames` frames with the pages at rest, still watching.
    func rest(_ editor: Editor, frames: Int, watch: Watch) async throws {
        try await run(editor, frames: frames, watch: watch) { _ in }
    }

    // MARK: Scenarios

    @Test("Opening a notebook on its last page, and on a PDF page")
    func opening() async throws {
        let fixture = try await Self.large()
        for (name, page) in [("last inked page", fixture.inked.last!), ("PDF page 50", fixture.pdf[50]), ("first page", fixture.inked[0])] {
            let (editor, opened, drawn) = try await open(fixture, on: page)
            let neighbours = editor.runtime.canvases.values.filter { $0.surface.hasDrawn }.count
            Self.report("open \(name)", ["indexRead": opened, "pageDrawn": drawn ?? -1, "drawnCanvases": Double(neighbours)])
            await editor.close()
        }
    }

    @Test("Turning page by page, at a reader's pace and briskly")
    func turning() async throws {
        let fixture = try await Self.large()
        for (name, pause, start) in [("ink, reading", 30, 40), ("ink, brisk", 4, 80), ("pdf, brisk", 4, Self.inkedPages + 10)] {
            let (editor, _, _) = try await open(fixture, on: fixture.all[start])
            try await rest(editor, frames: 30, watch: Watch())
            PageSteps.reset()
            let watch = Watch()
            for step in 1...30 {
                try await turn(editor, to: start + step, watch: watch)
                try await rest(editor, frames: pause, watch: watch)
            }
            Self.report("turn \(name)", watch)
            await editor.close()
        }
    }

    @Test("Swiping on before each turn lands, six pages a second")
    func swiping() async throws {
        let fixture = try await Self.large()
        for (name, start) in [("ink", 120), ("pdf", Self.inkedPages + 40)] {
            let (editor, _, _) = try await open(fixture, on: fixture.all[start])
            try await rest(editor, frames: 30, watch: Watch())
            PageSteps.reset()
            let watch = Watch()
            let runtime = editor.runtime
            let width = runtime.currentLayout.slot.width
            let from = runtime.scrollView.contentOffset.x
            runtime.scrollViewWillBeginDragging(runtime.scrollView)
            let pages = 30, perPage = 10
            try await run(editor, frames: pages * perPage, watch: watch) { n in
                runtime.scrollView.setContentOffset(CGPoint(x: from + width * Double(n + 1) / Double(perPage), y: 0), animated: false)
            }
            timed(watch) { runtime.scrollViewDidEndDecelerating(runtime.scrollView) }
            try await rest(editor, frames: 30, watch: watch)
            Self.report("swipe \(name)", watch)
            await editor.close()
        }
    }

    @Test("Jumping from the navigator to pages far away")
    func jumping() async throws {
        let fixture = try await Self.large()
        let (editor, _, _) = try await open(fixture, on: fixture.all[0])
        try await rest(editor, frames: 30, watch: Watch())
        PageSteps.reset()
        let watch = Watch()
        var random = SplitMix(seed: 7)
        var settled: [Double] = []
        for _ in 0..<12 {
            let index = Int(random.unit() * Double(fixture.all.count - 1))
            let page = editor.notebook.pageIDs[index]
            let clock = ContinuousClock()
            let started = clock.now
            timed(watch) { editor.runtime.scroll(to: page) }
            var drawnAt: Double?
            try await run(editor, frames: 90, watch: watch) { _ in
                if drawnAt == nil, editor.runtime.currentPageID == page, editor.runtime.canvases[page]?.surface.hasDrawn == true {
                    drawnAt = Self.ms(clock.now - started)
                }
            }
            settled.append(drawnAt ?? -1)
        }
        Self.report("jump", watch, extra: ["drawnMedian": Self.median(settled), "drawnWorst": settled.max() ?? -1])
        await editor.close()
    }

    @Test("Swiping through the whole notebook keeps memory bounded")
    func flingingThroughEverything() async throws {
        let fixture = try await Self.large()
        let (editor, _, _) = try await open(fixture, on: fixture.all[0])
        try await rest(editor, frames: 30, watch: Watch())
        PageSteps.reset()
        let watch = Watch()
        let runtime = editor.runtime
        let width = runtime.currentLayout.slot.width
        runtime.scrollViewWillBeginDragging(runtime.scrollView)
        let perPage = 6
        try await run(editor, frames: (fixture.all.count - 1) * perPage, watch: watch) { n in
            runtime.scrollView.setContentOffset(CGPoint(x: width * Double(n + 1) / Double(perPage), y: 0), animated: false)
        }
        timed(watch) { runtime.scrollViewDidEndDecelerating(runtime.scrollView) }
        try await rest(editor, frames: 60, watch: watch)
        weigh(editor, into: watch)
        Self.report("fling all", watch, extra: [
            "budgetMB": Double(editor.notebook.pageCacheBudget >> 20),
            "headroomMB": Double(MemoryHeadroom.available() >> 20),
            "snapshots": Double(runtime.snapshots.count),
            "canvases": Double(runtime.canvases.count),
        ])
        await editor.close()
    }

    // MARK: Reporting

    static func report(_ name: String, _ values: [String: Double]) {
        let fields = values.sorted { $0.key < $1.key }.map { "\($0.key)=\(String(format: "%.1f", $0.value))" }
        print("ARRIVAL \(name) " + fields.joined(separator: " "))
        steps(name)
    }

    static func report(_ name: String, _ watch: Watch, extra: [String: Double] = [:]) {
        var values: [String: Double] = [
            "frames": Double(watch.frames),
            "framesShowingLoading": Double(watch.framesShowingLoading),
            "pagesSeenLoading": Double(watch.pagesSeenLoading.count),
            "lateFrames": Double(watch.lateFrames),
            "latestFrameMs": watch.latest,
            "peakReadyPages": Double(watch.peakReadyPages),
            "peakCompositeMB": Double(watch.peakCompositeBytes) / 1_048_576,
            "peakFootprintMB": Double(watch.peakFootprint) / 1_048_576,
        ]
        values.merge(extra) { $1 }
        report(name, values)
    }

    /// The steps timed since the last reset: count, median, 95th
    /// percentile and worst, in milliseconds.
    static func steps(_ name: String) {
        let taken = PageSteps.taken()
        for step in PageSteps.Step.allCases {
            guard let values = taken[step], !values.isEmpty else { continue }
            let sorted = values.map { $0 * 1000 }.sorted()
            let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
            print("ARRIVAL \(name) step=\(step.rawValue) n=\(sorted.count) median=\(String(format: "%.1f", median(sorted))) p95=\(String(format: "%.1f", p95)) worst=\(String(format: "%.1f", sorted.last!))")
        }
    }

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return -1 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    static func ms(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) * 1e-15
    }

    /// What the system charges the process for: its physical footprint.
    func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}

/// A seeded generator, so every run writes the same notebook.
struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
