import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("Board export") @MainActor
struct BoardExportTests {
    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
    }

    private static let pen = InkKind.fountain.pen(InkPreset(.fountain, color: .black, width: .thick))

    private func line(_ from: CGPoint, _ to: CGPoint, samples: Int = 50) -> InkStroke {
        .drawn(Self.pen, through: (0..<samples).map { n in
            let t = Double(n) / Double(samples - 1)
            return CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
        })
    }

    private func renderer() throws -> (Scratch, Renderer) {
        let scratch = try Scratch("board-export")
        return (scratch, Renderer(assets: NoAssets()))
    }

    /// Whether the page is dark at a point of the board it shows.
    private func isDark(_ data: Data, page: Int = 0, at point: CGPoint, of part: CGRect) throws -> Bool {
        let pdf = try #require(PDFDocument(data: data)?.page(at: page))
        let size = pdf.bounds(for: .mediaBox).size
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.translateBy(x: 0, y: size.height)
            context.cgContext.scaleBy(x: 1, y: -1)
            pdf.draw(with: .mediaBox, to: context.cgContext)
        }.cgImage!
        let scale = size.width / part.width
        return luminance(of: image, x: Int((point.x - part.minX) * scale), y: Int((point.y - part.minY) * scale)) < 120
    }

    @Test("Each style puts the ink where it is, on a page of its bounds and a margin", arguments: BoardExportStyle.allCases)
    func inkIsWhereItIs(style: BoardExportStyle) async throws {
        let (_, renderer) = try renderer()
        let ink = Ink(strokes: [line(CGPoint(x: -400, y: 900), CGPoint(x: -100, y: 900))])
        let sheet = BoardSheet(ground: .dotted, layers: [], ink: ink, camera: .home)
        #expect(sheet.part.contains(ink.bounds.insetBy(dx: -35, dy: -35)) && sheet.part.width < 400)
        let data = try #require(await renderer.boardPDF(count: 1, style: style) { _ in sheet })
        #expect(try isDark(data, at: CGPoint(x: -250, y: 900), of: sheet.part))
        #expect(try !isDark(data, at: CGPoint(x: -250, y: 880), of: sheet.part))
    }

    @Test("A page is no longer than a reader opens, and its picture no larger than the cap, which says its dpi")
    func aLargeBoardIsCapped() throws {
        let ink = Ink(strokes: [line(CGPoint(x: -30_000, y: 0), CGPoint(x: 30_000, y: 100))])
        let sheet = BoardSheet(ground: nil, layers: [], ink: ink, camera: .home)
        #expect(sheet.page.width == 14_400)
        #expect(sheet.pixels(.image300)!.width <= 8_192 && sheet.dpi(.image300) == 41 && sheet.dpi(.vector) == nil)
        let small = BoardSheet(ground: nil, layers: [], ink: Ink(strokes: [line(.zero, CGPoint(x: 400, y: 300))]), camera: .home)
        #expect(small.dpi(.image300) == 300 && small.page == small.part.size)
        #expect(BoardSheet(ground: nil, layers: [], ink: Ink(), camera: .home).part == Renderer.cover(at: .home))
    }

    @Test("Dots are one cell the reader repeats, where the canvas has them")
    func dotsAreAPattern() async throws {
        let (_, renderer) = try renderer()
        func sheet(_ side: Double, _ ground: BoardGround) -> BoardSheet {
            BoardSheet(ground: ground, layers: [], ink: Ink(strokes: [line(.zero, CGPoint(x: side, y: side))]), camera: .home)
        }
        let small = sheet(400, .dotted), large = sheet(10_000, .dotted), blank = sheet(10_000, .blank)
        let one = try #require(await renderer.boardPDF(count: 1, style: .vector) { _ in small })
        let dotted = try #require(await renderer.boardPDF(count: 1, style: .vector) { _ in large })
        let bare = try #require(await renderer.boardPDF(count: 1, style: .vector) { _ in blank })
        #expect(dotted.count < bare.count + 4_000)
        // At four pixels a point, a dot's middle is its own colour.
        let page = try #require(PDFDocument(data: one)?.page(at: 0)), spacing = try #require(BoardGround.dotted.pattern.standardSpacing)
        let picture = page.thumbnail(of: CGSize(width: small.part.width * 4, height: small.part.height * 4), for: .mediaBox).cgImage!
        func light(_ x: Double, _ y: Double) -> Int {
            let scale = Double(picture.width) / small.part.width
            return luminance(of: picture, x: Int((x - small.part.minX) * scale), y: Int((y - small.part.minY) * scale))
        }
        #expect(light(spacing * 10, spacing * 3) < light(spacing * 10.5, spacing * 3.5) - 10)
    }

    @Test("Marks of a board's own are where it says, in a file, a picture and a cover", arguments: [BoardGround.Kind.dotted, .grid])
    func marksOfItsOwn(kind: BoardGround.Kind) async throws {
        let (_, renderer) = try renderer(), spacing = 150.0 / 11
        let marks = try #require(BoardGround.Marks(spacing: spacing, origin: CGPoint(x: 5, y: 9)))
        let sheet = BoardSheet(ground: BoardGround(kind, marks: marks), layers: [], ink: Ink(strokes: [line(.zero, CGPoint(x: 400, y: 300))]), camera: .home)
        let file = try #require(await renderer.boardPDF(count: 1, style: .vector) { _ in sheet })
        let page = try #require(PDFDocument(data: file)?.page(at: 0))
        let pictures = [
            page.thumbnail(of: CGSize(width: sheet.part.width * 4, height: sheet.part.height * 4), for: .mediaBox).cgImage!,
            try #require(await renderer.picture(
                of: sheet.part, ground: sheet.ground, layers: [], ink: Ink(), width: Int(sheet.part.width * 4), height: Int(sheet.part.height * 4), appearance: .light
            )),
        ]
        for picture in pictures {
            func light(_ x: Double, _ y: Double) -> Int {
                let scale = Double(picture.width) / sheet.part.width
                return luminance(of: picture, x: Int((x - sheet.part.minX) * scale), y: Int((y - sheet.part.minY) * scale))
            }
            for step in [12.0, 21] {
                #expect(light(5 + spacing * step, 9 + spacing * 3) < light(5 + spacing * (step + 0.5), 9 + spacing * 3.5) - 10)
            }
            #expect(light(DrawnPaper.dotted.standardSpacing! * 12, 54) > light(5 + spacing * 12, 9 + spacing * 3) + 10, "nor where another board has them")
        }
    }

    @Test("The lines a file gets cover what the canvas's do", arguments: InkKind.allCases)
    func leanLinesAreTheSame(kind: InkKind) throws {
        let pen = kind.pen(InkPreset(kind, color: .black, width: .thick))
        let strokes: [InkStroke] = [
            .drawn(pen, through: (0..<90).map { CGPoint(x: Double($0) * 2, y: 40 + sin(Double($0) / 4) * 30) }),
            // Tight turns, a corner, a loop, and a dot.
            .drawn(pen, through: (0..<60).map { CGPoint(x: 100 + cos(Double($0) / 2) * 3, y: 100 + sin(Double($0) / 2) * 3) }),
            .drawn(pen, through: [CGPoint(x: 20, y: 100), CGPoint(x: 60, y: 100), CGPoint(x: 21, y: 102)]),
            .drawn(pen, through: (0..<40).map { CGPoint(x: 150 + cos(Double($0) / 6) * 20, y: 140 + sin(Double($0) / 6) * 20) }),
        ]
        let size = CGSize(width: 200, height: 180)
        func picture(_ paths: (InkStroke) -> [CGPath]) -> [UInt8] {
            let context = CGContext(data: nil, width: Int(size.width * 4), height: Int(size.height * 4), bitsPerComponent: 8, bytesPerRow: Int(size.width * 4),
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            context.scaleBy(x: 4, y: 4)
            context.setFillColor(gray: 1, alpha: 1)
            for path in strokes.flatMap(paths) {
                context.addPath(path)
                context.fillPath(using: .winding)
            }
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: Int(size.width * size.height) * 16))
        }
        let whole = picture(\.outlineParts), lean = picture(\.leanOutlineParts)
        let far = zip(whole, lean).count { abs(Int($0) - Int($1)) > 100 }
        #expect(whole.contains(255) && far == 0, "\(far) pixels differ")
    }

    @Test("A board with 300 strokes costs what the doc comment says")
    func aBoardCostsWhatTheDocCommentSays() async throws {
        let (_, renderer) = try renderer()
        let ink = Ink(strokes: (0..<300).map { n in
            let y = Double(n) * 12
            return .drawn(Self.pen, through: (0..<50).map { CGPoint(x: Double($0) * 6, y: y + sin(Double($0) / 3) * 5) })
        })
        let sheet = BoardSheet(ground: .blank, layers: [], ink: ink, camera: .home)
        let data = try #require(await renderer.boardPDF(count: 1, style: .vector) { _ in sheet })
        #expect(data.count < 600 * 1024, "one board is \(data.count) bytes")
    }

    @Test("A whiteboard goes out a page a board, a selection on a page of its own, and a picture that will not draw refuses it")
    func aWhiteboardGoesOut() async throws {
        let open = try await OpenBoard.new("board-export-editor", boards: 2)
        try await open.load(open.notebook.pageIDs)
        let notebook = open.notebook
        let strokes = [line(CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0)), line(CGPoint(x: 0, y: 2_000), CGPoint(x: 100, y: 2_000))]
        notebook.inkChanged(on: open.board, Ink(strokes: strokes))
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: RecordingSurface()),
            palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron
        )
        func export(_ pages: [Int], _ selection: CanvasSelection? = nil) async throws -> PDFDocument? {
            editor.export(EditorViewModel.ExportRequest(format: .pdf, pages: pages, name: "Map", selection: selection))
            try await waitUntil { editor.exportProgress == nil }
            return editor.exportedFiles.first.flatMap { PDFDocument(data: $0.data) }
        }
        let number = try #require(notebook.pageIDs.firstIndex(of: open.board)) + 1
        let all = try #require(try await export([1, 2]))
        #expect(all.pageCount == 2 && all.page(at: number - 1)!.bounds(for: .mediaBox).height > 2_000)
        let one = try #require(try await export([number], .strokes([strokes[1].id])))
        #expect(one.page(at: 0)!.bounds(for: .mediaBox).height < 100)
        let dpi = try #require(await editor.boardExportDPI(of: [number], selection: nil)[.image300])
        #expect(dpi > 270 && dpi < 300)

        // The picture is gone from under its layer.
        let layer = Layer(id: LayerID(), transform: PageSpaceTransform(a: 100, b: 0, c: 0, d: 100, tx: 0, ty: 0),
                          payload: .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: PixelSize(width: 10, height: 10))))
        let sheet = BoardSheet(ground: nil, layers: [layer], ink: Ink(), camera: .home)
        #expect(await notebook.renderer.boardPDF(count: 1, style: .vector) { _ in sheet } == nil)
    }
}
