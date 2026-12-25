import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// A renderer over no assets: drawn paper and typed text need none.
private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

/// A PNG redrawn into known RGBA, so its pixels read the same however the
/// encoder laid them out.
private func decoded(_ png: Data?) throws -> CGImage {
    let data = try #require(png)
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return try #require(context.makeImage())
}

/// How many pixels in the rows `y` and columns `x` are ink-dark.
private func dark(in image: CGImage, x: Range<Int>, y: Range<Int>) -> Int {
    var count = 0
    for row in y {
        for column in x where pixel(image, x: column, y: row).r < 128 { count += 1 }
    }
    return count
}

@Suite("Ask about a selection")
struct SelectionAskTests {
    @Test("A selection's picture is drawn from the region's corner, at the scale its width gives")
    func aRegionIsDrawnFromItsCorner() async throws {
        let renderer = Renderer(assets: NoAssets())
        let layers = [textLayer("M", rect: PageRect(x: 300, y: 400, width: 60, height: 60), size: 40)]
        func picture(_ region: PageRect) async throws -> CGImage {
            try decoded(await renderer.snapshot(
                geometry: .letter, paper: .drawn(.blank), layers: layers, ink: Ink(), region: region, width: 400, height: 320
            ))
        }
        let around = try await picture(PageRect(x: 290, y: 390, width: 100, height: 80))
        #expect(around.width == 400 && around.height == 320)
        // The M lies in (300...360, 400...460) on the page: 40 pixels in, at 4 a point.
        #expect(dark(in: around, x: 40..<280, y: 40..<280) > 100, "the selection's ink is in the picture")
        #expect(dark(in: around, x: 0..<36, y: 0..<320) == 0, "and the page left of it is paper")
        let elsewhere = try await picture(PageRect(x: 0, y: 0, width: 100, height: 80))
        #expect(dark(in: elsewhere, x: 0..<400, y: 0..<320) == 0, "a region with no ink is paper")
    }

    @Test("A selection's picture is drawn at four pixels a point, or smaller where a page's limits are tighter")
    func aRegionsSize() {
        let limits = ImageLimits.claudeHighResolution
        let small = limits.largest(forRegionWidth: 300, height: 50)
        #expect(small.width == 1200 && small.height == 200)
        let large = limits.largest(forRegionWidth: 600, height: 780)
        let page = limits.largest(forPageWidth: 600, height: 780)
        #expect(large.width == page.width && large.height == page.height)
        #expect(Double(large.width) < 600 * ImageLimits.regionScale)
    }

    @Test("A selection's Ask reaches a little past its frame, within the page, and a second Ask is a new one")
    @MainActor
    func aSelectionsAsk() async throws {
        let scratch = try Scratch("selection-ask")
        let book = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let binding = EditorBinding(notebook: book, surface: RecordingSurface())
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let page = try #require(book.pageIDs.first)
        let frame = CGRect(x: 100, y: 200, width: 50, height: 20)
        binding.askRequested(on: page, about: PageRect(x: 10, y: 100, width: 200, height: 40), at: frame)
        let asked = try #require(editor.selectionAsk)
        #expect(asked.page.id == page && asked.page.number == 1)
        #expect(asked.region == PageRect(x: 0, y: 76, width: 234, height: 88), "24 points round, cut at the page's left edge")
        #expect(asked.frame == frame)
        binding.askRequested(on: page, about: PageRect(x: 10, y: 100, width: 200, height: 40), at: frame)
        #expect(editor.selectionAsk?.serial == asked.serial + 1)
        editor.dismissSelectionAsk()
        #expect(editor.selectionAsk == nil)
        #expect(book.state(of: page)?.content?.isDirty != true, "an Ask changes nothing on the page")
    }
}
