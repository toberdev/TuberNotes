import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

/// What paint bucket's fills are to everything that holds, draws and changes
/// ink. Where an area begins and ends is the engine's, and tested there
/// (`crates/tubercore/src/fill.rs`).
@Suite("Fills")
@MainActor
struct FillTests {
    static let blue = RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF)
    static let gold = RGBA8(red: 0xF2, green: 0xC2, blue: 0x00, alpha: 0xFF)

    private static func ring(_ middle: CGPoint, _ radius: Double, at time: Int64 = 1000, _ kind: PenKind = .ball) -> InkStroke {
        TestInk.stroke((0...72).map { step in
            let angle = Double(step) / 72 * 2 * .pi
            return CGPoint(x: middle.x + radius * cos(angle), y: middle.y + radius * sin(angle))
        }, kind: kind).renewed(at: time)
    }

    /// The ink after a tap at `point`, and the fill it made.
    private static func filled(_ ink: Ink, at point: CGPoint, _ color: RGBA8 = blue, among times: [Int64] = []) throws -> (ink: Ink, fill: InkStroke) {
        guard case .area(let outline, let part) = ink.fillArea(at: point, zoom: 1, among: times) else {
            Issue.record("nothing to fill at \(point)")
            throw CancellationError()
        }
        return ink.adding(fill: color, outline: outline, part: part, among: times, above: PageStack.time(above: ink, []))
    }

    private static let middle = CGPoint(x: 200, y: 200)

    @Test("A tap in a circle is a stroke of the page's ink that keeps, moves, erases and reads back as one")
    func aFillIsInk() throws {
        let circle = Self.ring(Self.middle, 60)
        let (ink, fill) = try Self.filled(Ink(strokes: [circle]), at: Self.middle)
        #expect(ink.strokes.map(\.id) == [circle.id, fill.id] && fill.isFill && fill.isVisible)
        #expect(fill.hasColor(at: Self.middle) && fill.hasColor(at: CGPoint(x: 258, y: 200)) && !fill.hasColor(at: CGPoint(x: 263, y: 200)))
        #expect(abs(fill.bounds.width - 120) < 2, "to the middle of the line round it")

        let back = try Ink(data: InkEngine.encode(ink))
        #expect(back == ink && back.strokes[1].drawn.area == fill.drawn.area)

        let moved = try #require(fill.transformed(by: CGAffineTransform(translationX: 100, y: 0).scaledBy(x: 0.5, y: 0.5)))
        #expect(moved.id == fill.id && moved.hasColor(at: CGPoint(x: 200, y: 100)) && !moved.hasColor(at: CGPoint(x: 200, y: 200)))
        #expect(fill.recolored(Self.gold).pen == .fill(Self.gold))

        let cut = TestInk.erased(fill, along: [CGPoint(x: 200, y: 100), CGPoint(x: 200, y: 300)], radius: 10)
        #expect(!cut.hasColor(at: Self.middle) && cut.hasColor(at: CGPoint(x: 230, y: 200)) && cut.isVisible)
        #expect(!cut.outline.contains(Self.middle) && cut.outline.contains(CGPoint(x: 230, y: 200)))
        let gone = TestInk.erased(fill, along: [CGPoint(x: 199, y: 200), CGPoint(x: 201, y: 200)], radius: 80)
        #expect(!gone.isVisible && gone.bounds.isNull)
    }

    @Test("A tap on nothing closed, in the paper round a drawing or on an empty page finds nothing")
    func nothingToFill() {
        let circle = Ink(strokes: [Self.ring(Self.middle, 60)])
        #expect(circle.fillArea(at: CGPoint(x: 320, y: 320), zoom: 1, among: []) == .nothing)
        #expect(Ink().fillArea(at: Self.middle, zoom: 1, among: []) == .nothing)
        #expect(Ink(strokes: [Self.ring(Self.middle, 60, .highlighter)]).fillArea(at: Self.middle, zoom: 1, among: []) == .nothing, "a highlight closes nothing")
        let open = Ink(strokes: [TestInk.stroke([CGPoint(x: 100, y: 100), CGPoint(x: 100, y: 300), CGPoint(x: 300, y: 300)])])
        #expect(open.fillArea(at: CGPoint(x: 150, y: 250), zoom: 1, among: []) == .nothing)
    }

    @Test("A tap on color says which fill it is, and one in a hole fills the hole and leaves the fill round it")
    func tappedAgain() throws {
        let rings = Ink(strokes: [Self.ring(Self.middle, 80), Self.ring(Self.middle, 30)])
        let (ink, outer) = try Self.filled(rings, at: CGPoint(x: 255, y: 200))
        #expect(!outer.hasColor(at: Self.middle))
        #expect(ink.fillArea(at: CGPoint(x: 145, y: 200), zoom: 1, among: []) == .fill(outer.id))
        let (both, inner) = try Self.filled(ink, at: Self.middle, Self.gold)
        #expect(both.strokes.count == 4 && inner.hasColor(at: Self.middle) && !inner.hasColor(at: CGPoint(x: 255, y: 200)))
    }

    @Test("A fill lies with its lines: beneath a picture raised since they were drawn, and above one raised before")
    func theOrder() throws {
        let ink = Ink(strokes: [Self.ring(Self.middle, 60, at: 1000)])
        #expect(try Self.filled(ink, at: Self.middle, among: [5000]).fill.created == 4999)
        let above = try Self.filled(ink, at: Self.middle, among: [500]).fill
        #expect(above.created > 5000)
        let later = Ink(strokes: [Self.ring(CGPoint(x: 400, y: 200), 20, at: 900), Self.ring(Self.middle, 60, at: 1000), Self.ring(CGPoint(x: 400, y: 400), 20, at: 6000)])
        let (next, fill) = try Self.filled(later, at: Self.middle, among: [5000])
        #expect(next.strokes[2].id == fill.id && next.strokes.map(\.created) == [900, 1000, 4999, 6000], "in the ink's own order")
    }

    // MARK: Drawing

    @Test("A page is drawn with its fills under every line and highlight, and in their night twins on dark paper", arguments: [PageAppearance.light, .dark])
    func drawn(_ appearance: PageAppearance) throws {
        let (ink, _) = try Self.filled(Ink(strokes: [Self.ring(Self.middle, 60)]), at: Self.middle)
        let mark = InkStroke.drawn(InkEngine.defaults(.highlighter, color: Self.gold).width(mm: 6), through: [CGPoint(x: 160, y: 220), CGPoint(x: 240, y: 220)])
        let image = try #require(Self.image(Ink(strokes: ink.strokes + [mark]), appearance))
        func at(_ x: Double, _ y: Double) -> RGBA8 {
            let p = pixel(image, x: Int(x * 2), y: Int(y * 2))
            return RGBA8(red: p.r, green: p.g, blue: p.b, alpha: p.a)
        }
        let color = appearance.draws(.fill(Self.blue))
        #expect(at(200, 180) == color)
        #expect(at(260, 200) == appearance.draws(TestInk.pen()), "the line is over the fill")
        #expect(at(200, 220) != color, "and so is a highlight")
        #expect(at(300, 200).alpha == 0)
        #expect((color == Self.blue) == (appearance == .light))
    }

    static func image(_ ink: Ink, _ appearance: PageAppearance = .light, scale: Double = 2) -> CGImage? {
        guard let context = Renderer.bitmap(width: Int(400 * scale), height: Int(400 * scale)) else { return nil }
        context.translateBy(x: 0, y: 400 * scale)
        context.scaleBy(x: scale, y: -scale)
        InkDrawing.draw(ink, appearance: appearance, in: context)
        return context.makeImage()
    }

    @Test("An exported PDF, a picture of the page and a thumbnail have the color to the line, and what the reader is given has none")
    func everyWayOut() async throws {
        let (ink, _) = try Self.filled(Ink(strokes: [Self.ring(Self.middle, 60)]), at: Self.middle)
        let renderer = Renderer(assets: NoAssets())
        func check(_ image: CGImage, _ what: String) {
            let scale = Double(image.width) / 612
            let inside = pixel(image, x: Int(200 * scale), y: Int(200 * scale))
            #expect(abs(Int(inside.r) - 0x1D) < 6 && abs(Int(inside.g) - 0x6F) < 6 && abs(Int(inside.b) - 0xB8) < 6, "\(what): \(inside)")
            // Out to the line and through it: nothing lighter than the fill
            // before the line, and no color after it.
            var line = false
            for x in Int(200 * scale)..<Int(280 * scale) {
                let p = pixel(image, x: x, y: Int(200 * scale))
                if p.b < 60 { line = true }
                if !line { #expect(p.r < 0x1D + 12, "\(what): paper at \(x)") }
            }
            let outside = pixel(image, x: Int(290 * scale), y: Int(200 * scale))
            #expect(line && outside.r == 255 && outside.b == 255, "\(what)")
        }
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in (.letter, .drawn(.blank), [], ink, .none) })
        let provider = try #require(CGDataProvider(data: data as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        check(try rasterized(page, scale: 3), "an exported PDF")
        let png = try #require(await renderer.flattened(geometry: .letter, paper: .drawn(.blank), layers: [], ink: ink, as: "public.png" as CFString))
        let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let context = try #require(Renderer.bitmap(width: decoded.width, height: decoded.height))
        context.draw(decoded, in: CGRect(x: 0, y: 0, width: decoded.width, height: decoded.height))
        check(try #require(context.makeImage()), "a picture")
        let small = try #require(await renderer.thumbnail(ThumbnailKey(page: PageID(), version: 1, appearance: .light), geometry: .letter, paper: .drawn(.blank), layers: [], ink: ink))
        let scale = Double(small.width) / 612, inside = pixel(small, x: Int(200 * scale), y: Int(200 * scale))
        #expect(inside.b > 150 && inside.r < 60)
    }

    // MARK: The notebook

    private func opened(_ name: String) async throws -> (Scratch, Notebook, PageID) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (scratch, notebook, page)
    }

    @Test("One tap is one undo, which says so, and the fill is there when the notebook is opened again")
    func oneUndo() async throws {
        let (scratch, notebook, page) = try await opened("fill-undo")
        let circle = Ink(strokes: [Self.ring(Self.middle, 60)])
        notebook.inkChanged(on: page, circle)
        let (ink, _) = try Self.filled(circle, at: Self.middle)
        notebook.inkChanged(on: page, ink, gestures: .builtIn)
        #expect(notebook.nextUndo == .fill)
        notebook.undo()
        #expect(notebook.state(of: page)?.content?.ink == circle)
        notebook.redo()
        #expect(notebook.state(of: page)?.content?.ink == ink)
        #expect(await notebook.close() == .clean)
        let again = try await Notebook.open(store: notebook.store, schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        #expect(again.state(of: page)?.content?.ink == ink)
        _ = await again.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A fill put beneath a scribble-like stroke is no gesture, whichever stroke is last")
    func aFillIsNoGesture() async throws {
        let (scratch, notebook, page) = try await opened("fill-gesture")
        let words = TestInk.line(from: CGPoint(x: 160, y: 200), to: CGPoint(x: 240, y: 200)).renewed(at: 900)
        let zigzag = TestInk.zigzag(over: CGRect(x: 150, y: 185, width: 100, height: 30), turns: 8).renewed(at: 6000)
        let before = Ink(strokes: [words, Self.ring(Self.middle, 90, at: 1000), zigzag])
        notebook.inkChanged(on: page, before)
        let (ink, fill) = try Self.filled(before, at: CGPoint(x: 200, y: 250), among: [5000])
        #expect(ink.strokes.last?.id == zigzag.id && ink.strokes.contains { $0.id == fill.id })
        notebook.inkChanged(on: page, ink, gestures: .builtIn)
        #expect(notebook.state(of: page)?.content?.ink == ink, "nothing was scratched out")
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A scribble over a filled shape takes the color with the shape, and one over a word on it leaves the color")
    func scribbles() throws {
        let circle = Self.ring(Self.middle, 40)
        let (ink, fill) = try Self.filled(Ink(strokes: [circle]), at: Self.middle)
        func taken(_ strokes: [InkStroke], by scribble: InkStroke) -> Set<StrokeID> {
            let all = strokes + [scribble]
            let reading = ScribbleReading.measure(stroke: all.count - 1, in: all, takingShapesAndHighlights: true)
            return Set((reading.hits ?? []).map { all[$0].id })
        }
        #expect(taken(ink.strokes, by: TestInk.zigzag(over: CGRect(x: 145, y: 145, width: 110, height: 110), turns: 10)) == [circle.id, fill.id])
        let word = TestInk.line(from: CGPoint(x: 185, y: 200), to: CGPoint(x: 215, y: 200))
        #expect(taken(ink.strokes + [word], by: TestInk.zigzag(over: CGRect(x: 180, y: 190, width: 40, height: 20), turns: 8)) == [word.id])
    }

    @Test("A fill goes with the lines that close it, and stays while others still close half of it")
    func goingWith() throws {
        let left = TestInk.stroke((0...36).map { let a = Double.pi * (0.5 + Double($0) / 36); return CGPoint(x: 200 + 60 * cos(a), y: 200 + 60 * sin(a)) })
        let right = TestInk.stroke((0...36).map { let a = Double.pi * (1.5 + Double($0) / 36); return CGPoint(x: 200 + 60 * cos(a), y: 200 + 60 * sin(a)) })
        let word = TestInk.line(from: CGPoint(x: 180, y: 200), to: CGPoint(x: 220, y: 200))
        let (ink, fill) = try Self.filled(Ink(strokes: [left, right, word]), at: CGPoint(x: 200, y: 230))
        #expect(ink.fills(goingWith: [word]).isEmpty)
        #expect(ink.fills(goingWith: [left, right]) == [fill.id])
        #expect(ink.fills(goingWith: []).isEmpty)
    }

    @Test("A reader is given no fill, a filled page is no page to read again, and Delete items names fills apart")
    func notWriting() throws {
        let circle = Ink(strokes: [Self.ring(Self.middle, 60)])
        let (ink, fill) = try Self.filled(circle, at: Self.middle)
        let record = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank))
        #expect(PlyContent(ink: ink).words(on: record, readBy: "a") == PlyContent(ink: circle).words(on: record, readBy: "a"))
        #expect(PageItemKind(of: fill) == .fill && PageItemKind(of: ink.strokes[0]) == .pen)
    }

    // MARK: The tool

    @Test("Paint bucket keeps a color of its own, starts in the toolbar's second color, and is what no tab opens on")
    func thePalette() async throws {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        let scratch = try Scratch("fill-tool")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: palette, theme: .slate, pages: .matchApp) { _ in }
        editor.selectBucket()
        #expect(editor.tool == .bucket(.cobaltBlue) && editor.penIsBucket)
        #expect(editor.tool.canvasTool == .bucket(ToolColor.cobaltBlue.rgba) && editor.tool.canvasTool.marks)
        #expect(!editor.tool.takesWidth && editor.heldWidth == nil)
        editor.setColor(ToolColor(rgba: Self.gold))
        #expect(editor.penTool.color == .black, "the pen's color is not the bucket's")
        #expect(palette.lastKind == .ink(.fountain))
        editor.selectEraser()
        #expect(editor.penIsBucket, "the pen's button takes it up again")
        editor.takeLastTool()
        #expect(editor.tool == .bucket(ToolColor(rgba: Self.gold)))
        editor.select(.ink(.brush))
        #expect(!editor.penIsBucket)
        editor.perform(.toggle(.bucket, .lasso), system: .ignore, setup: .test)
        #expect(editor.tool == .bucket(ToolColor(rgba: Self.gold)))
        let data = try JSONEncoder().encode(palette.carried)
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: data).bucket == ToolColor(rgba: Self.gold))
        var older = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["bucket"] = nil
        #expect(try JSONDecoder().decode(ToolPaletteRecord.self, from: JSONSerialization.data(withJSONObject: older)).bucket == nil)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    // MARK: What a tap costs

    @Test("A tap on a full page and on one of 5,000 strokes is answered in good time")
    func times() throws {
        for (count, limit) in [(600, 1.0), (5_000, 3.0)] {
            var strokes: [InkStroke] = []
            let columns = 40, rows = (count + columns - 1) / columns
            for n in 0..<count {
                let at = CGPoint(x: 20 + 14 * Double(n % columns), y: 20 + 740 / Double(rows) * Double(n / columns))
                strokes.append(TestInk.stroke((0...14).map { let a = Double($0) / 14 * 2 * .pi; return CGPoint(x: at.x + 4 * cos(a), y: at.y + 2.6 * sin(a)) }, width: 0.8))
            }
            strokes.append(TestInk.stroke(TestInk.polyline([CGPoint(x: 8, y: 8), CGPoint(x: 600, y: 8), CGPoint(x: 600, y: 784), CGPoint(x: 8, y: 784), CGPoint(x: 8, y: 8)])))
            let ink = Ink(strokes: strokes)
            strokes.forEach { _ = $0.drawn }
            for (name, point) in [("a letter", CGPoint(x: 20 + 14 * 20, y: 20 + 740 / Double(rows) * 7)), ("the page round them", CGPoint(x: 588, y: 400)), ("outside the frame", CGPoint(x: 611, y: 400))] {
                // The thread's own time, which a busy machine does not add to.
                var answer = FillAnswer.nothing, took = Double.infinity
                for _ in 0..<5 {
                    let started = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    answer = ink.fillArea(at: point, zoom: 1, among: [])
                    took = min(took, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - started) / 1e9)
                }
                print(String(format: "FILL %d strokes, %@: %.1f ms", count, name, took * 1000))
                #expect(took < limit)
                #expect((answer == .nothing) == (name == "outside the frame"))
            }
        }
    }
}
