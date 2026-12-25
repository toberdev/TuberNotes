import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNRender

/// A renderer over no assets: drawn paper and ink need none.
private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

/// Assets from memory, every read counted. A held reader keeps each read
/// waiting until the test releases it, so renders can all be asked for
/// before the first read lands.
private actor CountingAssets: AssetReading {
    private let files: [AssetRef: Data]
    private(set) var reads = 0
    private var held: Bool
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ files: [AssetRef: Data], held: Bool = false) {
        self.files = files
        self.held = held
    }

    func release() {
        held = false
        for waiter in waiting { waiter.resume() }
        waiting.removeAll()
    }

    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data {
        reads += 1
        if held { await withCheckedContinuation { waiting.append($0) } }
        guard let data = files[ref] else { throw .invalidWrite("no asset \(ref.fileName)") }
        return data
    }
}

@Suite("Renderer: thumbnails and the bounded caches")
struct RendererTests {
    private let letter = PageGeometry.letter
    private let landscape = PageGeometry(width: 792, height: 612)

    @Test("A thumbnail's long edge is exactly the constant, portrait and landscape")
    func longEdgeIsExact() async throws {
        let renderer = Renderer(assets: NoAssets())
        let long = Renderer.thumbnailLongEdgePixels
        let portrait = try #require(await renderer.thumbnail(ThumbnailKey(page: PageID(), version: 1, appearance: .light), geometry: letter, paper: .drawn(.blank), layers: [], ink: Ink()))
        #expect(portrait.height == long && portrait.width == 371)
        let wide = try #require(await renderer.thumbnail(ThumbnailKey(page: PageID(), version: 1, appearance: .light), geometry: landscape, paper: .drawn(.blank), layers: [], ink: Ink()))
        #expect(wide.width == long && wide.height == 371)
        #expect(Renderer.thumbnailPixels(for: letter) == (371, 480))
    }

    @Test("A stroke is dark at the stroke and the paper is white away from it")
    func inkLandsWhereDrawn() async throws {
        let renderer = Renderer(assets: NoAssets())
        let image = try #require(await renderer.thumbnail(
            ThumbnailKey(page: PageID(), version: 1, appearance: .light), geometry: letter, paper: .drawn(.blank), layers: [], ink: TestInk.drawing(strokes: 1)))
        // The fixture stroke runs from x 10 to 70 at y 10, in page points.
        let scale = Double(image.height) / letter.height
        #expect(luminance(of: image, x: Int(40 * scale), y: Int(10 * scale)) < 128)
        #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) == 255)
    }

    @Test("A cached thumbnail hits on its key and misses on another version")
    func cacheHitsOnKey() async throws {
        let renderer = Renderer(assets: NoAssets())
        let page = PageID()
        let key = ThumbnailKey(page: page, version: 3, appearance: .light)
        #expect(await renderer.cachedThumbnail(key) == nil)
        let rendered = try #require(await renderer.thumbnail(key, geometry: letter, paper: .drawn(.blank), layers: [], ink: Ink()))
        #expect(await renderer.cachedThumbnail(key) === rendered)
        #expect(await renderer.cachedThumbnail(ThumbnailKey(page: page, version: 4, appearance: .light)) == nil)
        await renderer.purge()
        #expect(await renderer.cachedThumbnail(key) == nil)
    }

    @Test("A cancelled render caches nothing")
    func cancelledRenderCachesNothing() async throws {
        let renderer = Renderer(assets: NoAssets())
        let key = ThumbnailKey(page: PageID(), version: 1, appearance: .light)
        let geometry = letter
        let task = Task { await renderer.thumbnail(key, geometry: geometry, paper: .drawn(.blank), layers: [], ink: Ink()) }
        task.cancel()
        #expect(await task.value == nil)
        #expect(await renderer.cachedThumbnail(key) == nil)
    }

    @Test("Eviction is oldest first, to the byte bound; a replaced key becomes newest")
    func boundedCacheEvictsOldest() {
        var cache = BoundedCache<String, Int>(bound: 10, cost: { $0 })
        cache.insert(4, for: "a")
        cache.insert(4, for: "b")
        cache.insert(4, for: "c")
        #expect(cache["a"] == nil && cache["b"] == 4 && cache["c"] == 4)
        #expect(cache.bytes == 8)
        cache.insert(2, for: "b")
        #expect(cache.bytes == 6)
        cache.insert(4, for: "d")
        #expect(cache["c"] == 4, "exactly at the bound is not over it")
        cache.insert(1, for: "e")
        #expect(cache["c"] == nil, "b was refreshed, so c is the oldest")
        #expect(cache["b"] == 2 && cache["d"] == 4 && cache["e"] == 1)
        #expect(cache.bytes == 7, "eviction stops once under the bound")
        cache.removeAll()
        #expect(cache.bytes == 0 && cache["b"] == nil && cache["d"] == nil && cache["e"] == nil)
    }

    @Test("A value larger than the bound is not kept, and evicts nothing for it")
    func anOversizeEntryDoesNotFlushTheCache() {
        var cache = BoundedCache<String, Int>(bound: 10, cost: { $0 })
        cache.insert(4, for: "a")
        cache.insert(4, for: "b")
        cache.insert(11, for: "big")
        #expect(cache["big"] == nil)
        #expect(cache["a"] == 4 && cache["b"] == 4 && cache.bytes == 8)
        cache.insert(11, for: "a")
        #expect(cache["a"] == nil, "a key never answers with the value an oversize insert replaced")
        #expect(cache["b"] == 4 && cache.bytes == 4)
    }

    @Test("Five composites of one PDF page at once read the PDF once")
    func concurrentCompositesReadAnAssetOnce() async throws {
        let pdf = AssetRef(id: AssetID(), format: .pdf)
        let assets = CountingAssets([pdf: try Fixture.pdfData(pages: 1)], held: true)
        let renderer = Renderer(assets: assets)
        let geometry = PageGeometry(width: 400, height: 600)
        let composites = (0..<5).map { _ in
            Task { await renderer.composite(geometry: geometry, paper: .pdf(pdf, sourcePageIndex: 0), layers: [], scale: 1, appearance: .light) }
        }
        while await assets.reads == 0 { try await Task.sleep(for: .milliseconds(5)) }
        // The first read is held open; the other four have this long to open
        // their own, which is what they did before the in-flight record.
        try await Task.sleep(for: .milliseconds(200))
        await assets.release()
        for composite in composites { #expect(await composite.value != nil) }
        #expect(await assets.reads == 1)
    }

    @Test("The store takes a 200 MiB asset and refuses 257 MiB, naming the limit in megabytes")
    func assetBoundIs256MB() async throws {
        let mebibyte = 1024 * 1024
        #expect(AssetBounds.maxBytes == 256 * mebibyte)
        let scratch = try Scratch("asset-bound")
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: 1))
        let accepted = AssetRef(id: AssetID(), format: .pdf)
        try await store.writeAsset(Data(count: 200 * mebibyte), accepted)
        #expect(try await store.readAsset(accepted).count == 200 * mebibyte)
        let refused = AssetRef(id: AssetID(), format: .pdf)
        do {
            try await store.writeAsset(Data(count: 257 * mebibyte), refused)
            Issue.record("a 257 MiB asset was accepted")
        } catch {
            #expect("\(error)".contains("256 MB"), "\(error)")
        }
        #expect(try !PosixFileSystem().exists(store.assetURL(refused)))
    }
}

/// A gate for the export tests: the source closure stops at a page and the
/// test decides when it may go on.
private actor Reached {
    private(set) var index = -1
    private var open = false
    func mark(_ index: Int) { self.index = index }
    func release() { open = true }
    func isOpen() -> Bool { open }
}

@Suite("Renderer: export")
struct RendererExportTests {
    private let letter = PageGeometry.letter
    private let landscape = PageGeometry(width: 792, height: 612)

    private func document(_ data: Data) throws -> CGPDFDocument {
        try #require(CGDataProvider(data: data as CFData).flatMap(CGPDFDocument.init))
    }

    /// Every XObject in a page's resources, by `Subtype` and pixel size:
    /// `Form` is a vector drawing, `Image` is pixels. Empty means the page
    /// is paths and text alone.
    func xobjects(of page: CGPDFPage) -> [(subtype: String, width: Int, height: Int)] {
        final class Found { var all: [(subtype: String, width: Int, height: Int)] = [] }
        guard let dictionary = page.dictionary else { return [] }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources else { return [] }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xobjects else { return [] }
        let found = Found()
        CGPDFDictionaryApplyFunction(xobjects, { _, object, info in
            guard let info else { return }
            let found = Unmanaged<Found>.fromOpaque(info).takeUnretainedValue()
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let streamDictionary = CGPDFStreamGetDictionary(stream) else { return }
            var subtype: UnsafePointer<Int8>?
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            _ = CGPDFDictionaryGetInteger(streamDictionary, "Width", &width)
            _ = CGPDFDictionaryGetInteger(streamDictionary, "Height", &height)
            if CGPDFDictionaryGetName(streamDictionary, "Subtype", &subtype), let subtype {
                found.all.append((String(cString: subtype), width, height))
            }
        }, Unmanaged.passUnretained(found).toOpaque())
        return found.all
    }

    private func xobjectSubtypes(of page: CGPDFPage) -> [String] { xobjects(of: page).map(\.subtype) }

    @Test("Two pages are two PDF pages, each with its own geometry as its media box")
    func pagesCarryTheirGeometry() async throws {
        let renderer = Renderer(assets: NoAssets())
        let geometries = [letter, landscape]
        let data = try #require(await renderer.pdf(pageCount: 2) { index in
            (geometries[index], .drawn(.lined), [], Ink(), .none)
        })
        let document = try document(data)
        #expect(document.numberOfPages == 2)
        for (index, geometry) in geometries.enumerated() {
            let box = try #require(document.page(at: index + 1)).getBoxRect(.mediaBox)
            #expect(box.width == geometry.width && box.height == geometry.height)
        }
    }

    @Test("Text exports as text, not as a picture of text")
    func textIsVector() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(.blank), [Fixture.textLayer()], Ink(), .none)
        })
        let page = try #require(PDFDocument(data: data)?.page(at: 0))
        let text = page.string ?? ""
        #expect(text.contains("Hello"), "the fixture's first run, extracted from the PDF: \(text)")
        #expect(text.contains("world"), "the fixture's second run, extracted from the PDF: \(text)")
    }

    @Test("A stroke is dark at the stroke and the paper is white away from it")
    func inkLandsWhereDrawn() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(.blank), [], TestInk.drawing(strokes: 1), .none)
        })
        let page = try #require(try document(data).page(at: 1))
        let scale = 2.0
        let image = try rasterized(page, scale: scale)
        // The fixture stroke runs from x 10 to 70 at y 10, in page points from
        // the top; a CGImage's first row is the top of the page.
        #expect(luminance(of: image, x: Int(40 * scale), y: Int(10 * scale)) < 128)
        #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) == 255)
        #expect(xobjectSubtypes(of: page) == ["Image"], "the ink, and only the ink, is pixels")
    }

    @Test("A page on dark paper is a dark page in the PDF, with its ink light and still the only pixels")
    func darkPaperExportsDark() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(PageTemplate(.blank, color: .dark)), [], TestInk.drawing(strokes: 1), .none)
        })
        let page = try #require(try document(data).page(at: 1))
        let image = try rasterized(page, scale: 2)
        #expect(luminance(of: image, x: 80, y: 20) > 200)
        #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) < 40)
        #expect(xobjectSubtypes(of: page) == ["Image"])
    }

    @Test("A precise cut takes the line only inside the eraser's outline; Standard takes its whole width")
    func aPreciseCutFollowsTheOutline() {
        // A line along y 50, three points wide, and a dab at (100, 45) five
        // points across either side: its edge reaches the line's middle.
        let line = TestInk.line(from: CGPoint(x: 10, y: 50), to: CGPoint(x: 190, y: 50))
        let dab = [CGPoint(x: 100, y: 45), CGPoint(x: 100, y: 45)]
        let precise = TestInk.erased(line, along: dab, radius: 5, kind: .precise)
        let standard = TestInk.erased(line, along: dab, radius: 5, kind: .standard)

        let carved = precise.outline
        #expect(!carved.contains(CGPoint(x: 100, y: 49.4)), "inside the outline, the ink is gone")
        #expect(carved.contains(CGPoint(x: 100, y: 50.6)), "just past the outline, the line is whole")
        #expect(carved.contains(CGPoint(x: 96, y: 50)) && carved.contains(CGPoint(x: 104, y: 50)), "either side of the dab")
        #expect(precise.drawn.pieces.count == 1, "a shave does not cut the line in two")

        let taken = standard.outline
        #expect(!taken.contains(CGPoint(x: 100, y: 50.6)), "Standard takes the line's whole width where it touches")
        #expect(standard.drawn.pieces.count == 2)
        #expect(taken.contains(CGPoint(x: 80, y: 50)) && taken.contains(CGPoint(x: 120, y: 50)))
    }

    /// A scribble `points` long, back and forth over 150 by 40 points.
    private func scribble(_ points: Int) -> InkStroke {
        let pen = Pen(kind: .highlighter, color: RGBA8(red: 255, green: 220, blue: 0, alpha: 255), widthMicrometres: 5000, tipSharpness: 0, pressureSensitivity: 0, tipFlatness: 0, stabilization: 0)
        return .drawn(pen, through: (0..<points).map { n in
            let turn = Double(n) * 0.11
            return CGPoint(x: 100 + 75 * sin(turn * 0.31) + 8 * sin(turn), y: 100 + 20 * cos(turn))
        })
    }

    @Test("A long stroke filled in parts is the stroke filled whole")
    func partsAreTheWhole() throws {
        let stroke = scribble(300)
        #expect(stroke.outlineParts.count > 1)
        func fill(_ paths: [CGPath]) throws -> [UInt8] {
            var pixels = [UInt8](repeating: 0, count: 400 * 400)
            try pixels.withUnsafeMutableBytes { bytes in
                let context = try #require(CGContext(
                    data: bytes.baseAddress, width: 400, height: 400, bitsPerComponent: 8, bytesPerRow: 400,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
                ))
                context.scaleBy(x: 2, y: 2)
                context.setFillColor(gray: 1, alpha: 1)
                for path in paths {
                    context.addPath(path)
                    context.fillPath(using: .winding)
                }
            }
            return pixels
        }
        let whole = try fill([stroke.outline]), parts = try fill(stroke.outlineParts)
        // Outside is the same, and inside: only the softened edge differs,
        // where Core Graphics adds up what overlaps on it a little
        // differently, by less than half a percent of the ink.
        #expect(whole.contains(255) && whole.contains(0))
        #expect(zip(whole, parts).allSatisfy { whole, parts in whole > 0 || parts <= 2 })
        // A pixel that two parts each cover by half, side by side, takes three
        // quarters of the ink (191), and where the edges fall is chance: moved
        // by an eighth of a pixel, brush version 3 left one at 199 as well.
        #expect(zip(whole, parts).allSatisfy { whole, parts in whole < 255 || parts > 190 })
        #expect(zip(whole, parts).count { whole, parts in whole == 255 && parts <= 220 } <= 4)
        let apart = zip(whole, parts).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        #expect(Double(apart) < 0.005 * Double(whole.reduce(0) { $0 + Int($1) }))
    }

    /// Filled whole, this one took a minute and a half.
    @Test("A highlighter scribbled over one spot for 4,000 points draws in no time", .timeLimit(.minutes(1)))
    func aLongScribbleIsQuick() async throws {
        let started = ContinuousClock.now
        #expect(InkDrawing.rasterize(Ink(strokes: [scribble(4000)]), in: CGRect(x: 0, y: 0, width: 612, height: 792), scale: 1, appearance: .light) != nil)
        #expect(ContinuousClock.now - started < .seconds(10))
    }

    @Test("A lined page with no ink and no layers carries no pixels at all")
    func drawnPaperIsPaths() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(.lined), [], Ink(), .none)
        })
        let page = try #require(try document(data).page(at: 1))
        #expect(xobjectSubtypes(of: page).isEmpty)
    }

    /// `drawPDFPage` into a PDF context inlines the source page's marks
    /// rather than wrapping them in a form, so the proof that the paper
    /// survived is two halves: its marks are on the page, and there is no
    /// `Image` among the page's XObjects.
    @Test("An imported PDF page stays vector when it is exported again")
    func pdfPaperStaysVector() async throws {
        let scratch = try Scratch("render-export-pdf-paper")
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: 1))
        let asset = AssetRef(id: AssetID(), format: .pdf)
        try await store.writeAsset(try Fixture.pdfData(pages: 1), asset)
        let renderer = Renderer(assets: store)
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .pdf(asset, sourcePageIndex: 0), [], Ink(), .none)
        })
        let page = try #require(try document(data).page(at: 1))
        #expect(!xobjectSubtypes(of: page).contains("Image"), "the imported page was rasterized: \(xobjectSubtypes(of: page))")
        // The fixture fills all but a 20-point margin of its own page with
        // one colour, and the paper fills the page rectangle exactly.
        let image = try rasterized(page, scale: 1)
        #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) < 200, "the imported page's marks are on the exported page")
        withExtendedLifetime(scratch) {}
    }

    /// The export is where the decode shows: a PDF context embeds an image
    /// at the pixels it was drawn from.
    @Test("A 6000 by 4000 photo is read once over two renders and decoded at no more than the long-edge cap")
    func aLargePhotoDecodesAtRenderSizeOnce() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic)
        let heic = try #require(ImageImport.normalize(try Fixture.imageData(width: 6000, height: 4000))).heic
        let assets = CountingAssets([photo: heic])
        let renderer = Renderer(assets: assets)
        let layer = Layer(
            id: LayerID(),
            transform: .placing(sourceWidth: 6000, sourceHeight: 4000, at: (0, 0), scale: 0.1),
            payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 6000, height: 4000))))
        #expect(await renderer.composite(geometry: letter, paper: .drawn(.blank), layers: [layer], scale: 2, appearance: .light) != nil)
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(.blank), [layer], Ink(), .none)
        })
        #expect(await assets.reads == 1, "a full decode is 96 MB, past the cache's bound, and is read again")
        let images = xobjects(of: try #require(try document(data).page(at: 1))).filter { $0.subtype == "Image" }
        #expect(images.count == 1)
        #expect(images.allSatisfy { max($0.width, $0.height) <= Int(Renderer.maximumLongEdgePixels) }, "\(images)")
    }

    @Test("A page the source cannot give refuses the whole export")
    func aMissingPageRefuses() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = await renderer.pdf(pageCount: 3) { index in
            index == 1 ? nil : (self.letter, .drawn(.blank), [], Ink(), .none)
        }
        #expect(data == nil, "an export with a hole in it is worse than no export")
    }

    @Test("A cancel between pages returns nothing")
    func cancelBetweenPagesReturnsNil() async throws {
        let renderer = Renderer(assets: NoAssets())
        let reached = Reached()
        let geometry = letter
        let task = Task {
            await renderer.pdf(pageCount: 2) { index in
                await reached.mark(index)
                if index == 0 {
                    while await !reached.isOpen() { try? await Task.sleep(for: .milliseconds(5)) }
                }
                return (geometry, .drawn(.blank), [], Ink(), .none)
            }
        }
        while await reached.index != 0 { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await reached.release()
        #expect(await task.value == nil)
    }

    @Test("One page as a PNG carries the ink")
    func pageAsPNG() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.flattened(
            geometry: letter, paper: .drawn(.blank), layers: [], ink: TestInk.drawing(strokes: 1), as: "public.png" as CFString))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == "public.png")
        let flat = try redrawn(png: data)
        let scale = Double(flat.height) / letter.height
        #expect(luminance(of: flat, x: Int(40 * scale), y: Int(10 * scale)) < 128)
    }

    @Test("Without its paper, a raised image still covers the ink older than it and lies under the ink since, and the rest is clear")
    func theOrderHoldsWithoutPaper() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic)
        let heic = try #require(ImageImport.normalize(try Fixture.imageData(width: 40, height: 40))).heic
        let renderer = Renderer(assets: CountingAssets([photo: heic]))
        // Two lines across the image, one made before it was raised and one
        // after, each running past its right edge.
        func line(_ y: Double, _ created: Int64) -> InkStroke {
            TestInk.line(from: CGPoint(x: 110, y: y), to: CGPoint(x: 290, y: y)).renewed(at: created)
        }
        let layer = Layer(
            id: LayerID(), transform: .placing(sourceWidth: 40, sourceHeight: 40, at: (100, 100), scale: 2.5),
            payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 40, height: 40)))
        ).withRaised(1_000)
        let ink = Ink(strokes: [line(130, 500), line(170, 1_500)])
        for paper in [Paper.drawn(.blank), nil] {
            let png = try #require(await renderer.flattened(geometry: letter, paper: paper, layers: [layer], ink: ink, as: "public.png" as CFString))
            let picture = try redrawn(png: png)
            let pdf = try #require(await renderer.pdf(pageCount: 1) { _ in (self.letter, paper, [layer], ink, .none) })
            let page = try rasterized(try #require(try document(pdf).page(at: 1)), scale: 2)
            for image in [picture, page] {
                let scale = Double(image.width) / letter.width
                func light(_ x: Double, _ y: Double) -> Int { luminance(of: image, x: Int(x * scale), y: Int(y * scale)) }
                let bare = light(150, 150)
                #expect(abs(light(150, 130) - bare) < 12, "the image covers the older line")
                #expect(light(150, 170) < bare - 40, "the newer line is on the image")
                #expect(light(250, 130) < 128 && light(250, 170) < 128, "both show past its edge")
            }
            let data = picture.dataProvider!.data! as Data
            let corner = data[(picture.height - 20) * picture.bytesPerRow + 20 * 4 + 3]
            #expect(corner == (paper == nil ? 0 : 255), "clear where nothing was put")
        }
    }

    @Test("A page whose paper or layer asset does not draw refuses the export, and the screen still draws what it can")
    func pdfRefusesAMissingAsset() async throws {
        let renderer = Renderer(assets: NoAssets())
        let worksheet = Paper.pdf(AssetRef(id: AssetID(), format: .pdf), sourcePageIndex: 0)
        let paper = await renderer.pdf(pageCount: 1) { _ in (self.letter, worksheet, [], TestInk.drawing(strokes: 1), .none) }
        #expect(paper == nil, "a worksheet whose PDF is missing is not ink on blank paper")
        let layer = await renderer.pdf(pageCount: 1) { _ in (self.letter, .drawn(.blank), [Fixture.imageLayer()], Ink(), .none) }
        #expect(layer == nil, "nor is a page whose photo is missing")
        #expect(await renderer.flattened(geometry: letter, paper: worksheet, layers: [], ink: Ink(), as: "public.png" as CFString) == nil)
        #expect(await renderer.composite(geometry: letter, paper: worksheet, layers: [Fixture.imageLayer()], scale: 1, appearance: .light) != nil, "a composite for the screen draws what it can")
    }

    /// The number in `pdf`'s doc comment. A page is mostly transparent ink
    /// over a Flate-compressed image stream, so it is far smaller than the
    /// 24 MB raster it was drawn from; if this fails, the doc comment and
    /// the arithmetic behind "two hundred pages fit in memory" are both
    /// wrong.
    @Test("One Letter page of a few hundred strokes is a small number of kilobytes")
    func aPageCostsWhatTheDocCommentSays() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.pdf(pageCount: 1) { _ in
            (self.letter, .drawn(.lined), [], TestInk.drawing(strokes: 300), .none)
        })
        #expect(data.count < 400 * 1024, "one page is \(data.count) bytes")
    }
}
