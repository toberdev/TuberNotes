import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Synchronization
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNRender
@testable import TNNotebook

/// A scratch directory per test, deleted when the value goes away.
final class Scratch: Sendable {
    let root: URL

    init(_ name: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("tn-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Where the space a test's notebook lives in is kept.
    var notebookURL: URL { root.appendingPathComponent("Space", isDirectory: true) }

    /// Where the assets of the notebook made at `notebookURL` are kept.
    var assetsURL: URL {
        let store = NotebookStore.at(notebookURL)
        return store.space.assetsDirectory(of: store.notebookID)
    }
}

extension Ink {
    /// Each stroke's pen and samples, in order: what two drawings of the
    /// same lines share, though each stroke has its own identity and time.
    var shape: [[StrokeSample]] { strokes.map(\.samples) }
    var pens: [Pen] { strokes.map(\.pen) }
}

/// The notebooks tests made, by the directory of the space each lives in,
/// so a test that reopens the notebook at a URL reaches it through the one
/// actor that holds its space while anything still holds that actor, as the
/// app holds one per library, and through a fresh one when nothing does.
private let testSpaces = Mutex<[String: (space: WeakSpace, notebook: NotebookID)]>([:])

private final class WeakSpace: @unchecked Sendable {
    weak var space: SpaceStore?
    init(_ space: SpaceStore) { self.space = space }
}

extension NotebookStore {
    /// A space of its own at `root`, holding one new notebook.
    static func create(at root: URL, index: NotebookIndex, fileSystem: any PackageFileSystem = PosixFileSystem()) async throws(FormatFault) -> NotebookStore {
        let space = try SpaceStore(base: root, fileSystem: fileSystem)
        let store = try await create(in: space, index: index)
        testSpaces.withLock { $0[root.standardizedFileURL.path] = (WeakSpace(space), index.notebookID) }
        return store
    }

    /// The notebook a test made at `root`.
    static func at(_ root: URL) -> NotebookStore {
        let key = root.standardizedFileURL.path
        return testSpaces.withLock { held in
            guard let entry = held[key] else { preconditionFailure("no notebook was made at \(key)") }
            if let space = entry.space.space { return NotebookStore(space: space, notebookID: entry.notebook) }
            guard let space = try? SpaceStore(base: root) else { preconditionFailure("the space at \(key) does not open") }
            held[key] = (WeakSpace(space), entry.notebook)
            return NotebookStore(space: space, notebookID: entry.notebook)
        }
    }

    /// Where this notebook's asset `ref` is kept.
    func assetURL(_ ref: AssetRef) -> URL { space.assetURL(ref, of: notebookID) }

    /// The patches this notebook's scope holds, every writer's together.
    func patches() async throws -> UInt64 {
        try await space.patches(of: notebookID)
    }
}

extension SpaceStore {
    func patches(of notebook: NotebookID) throws -> UInt64 {
        try space.version(scope: notebook.raw).values.reduce(0, +)
    }

    func setLocalForTest(_ key: String, _ value: Data) throws {
        try space.setLocal(key, value)
    }

    /// Any sets at all in a document's scope, past what the store writes.
    func commitForTest(_ scope: NotebookID, _ build: @Sendable (inout SpaceSets) throws(SpaceFault) -> Void) throws {
        try space.commit(scope: scope.raw, build)
    }

    /// A layer under `page` whose record does not read, so the page loads
    /// refused and the rest of the notebook opens.
    func breakPage(_ page: PageID, of notebook: NotebookID) throws {
        let layer = LayerID()
        try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
            sets.kind(layer.raw, SpaceStore.Kind.layer)
            sets.place(layer.raw, under: page.raw, at: Data([1]))
            sets.set(layer.raw, SpaceStore.Field.layer, Data("{".utf8))
        }
    }

    /// `ink` on `page`, committed behind its notebook's back, as a save from
    /// elsewhere lands.
    func overwriteInk(_ ink: Ink, on page: PageID, of notebook: NotebookID) throws {
        try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
            try sets.putInk(ink, on: page)
            sets.set(page.raw, SpaceStore.Field.inked, Data([1]))
        }
    }
}

enum Fixture {
    static func archive(_ seed: UInt8, count: Int = 2048) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: Int($0) &* 7 &+ Int(seed)) })
    }

    static func index(
        pages: Int, notebookID: NotebookID = NotebookID(), bookmarks: [PageBookmark] = []
    ) -> NotebookIndex {
        NotebookIndex(
            notebookID: notebookID,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            pages: (0..<pages).map { _ in PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.lined)) },
            bookmarks: bookmarks
        )
    }

    /// A PDF of `pages` pages, each `width` by `height` points.
    static func pdfData(pages: Int, width: Double = 400, height: Double = 600) throws -> Data {
        let output = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: output))
        var box = CGRect(x: 0, y: 0, width: width, height: height)
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        for page in 0..<pages {
            context.beginPage(mediaBox: &box)
            context.setFillColor(CGColor(srgbRed: 0.2 + 0.1 * Double(page), green: 0.4, blue: 0.6, alpha: 1))
            context.fill(CGRect(x: 20, y: 20, width: width - 40, height: height - 40))
            context.endPage()
        }
        context.closePDF()
        return output as Data
    }

    /// A PDF of blank pages the shapes `pdfData` cannot make: one page per
    /// size, a size of zero being a page with an empty box, each turned by
    /// `rotation` degrees and cropped to `cropBox` when one is given.
    /// CoreGraphics writes the pages, because PDFKit will not write an empty
    /// media box; PDFKit turns and crops them, because CoreGraphics cannot
    /// write a rotation.
    static func shapedPDF(sizes: [CGSize], rotation: Int = 0, cropBox: CGRect? = nil) throws -> Data {
        let output = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: output))
        let context = try #require(CGContext(consumer: consumer, mediaBox: nil, nil))
        for size in sizes {
            var box = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &box)
            context.endPage()
        }
        context.closePDF()
        guard rotation != 0 || cropBox != nil else { return output as Data }
        let document = try #require(PDFDocument(data: output as Data))
        for index in 0..<document.pageCount {
            let page = try #require(document.page(at: index))
            page.rotation = rotation
            if let cropBox { page.setBounds(cropBox, for: .cropBox) }
        }
        return try #require(document.dataRepresentation())
    }

    /// A PNG of the given pixel size, for the image-import path to normalize.
    static func imageData(width: Int, height: Int) throws -> Data {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.9, green: 0.3, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    /// A photo of ours, 80 by 40, its quarters red, green, blue and yellow
    /// from the top left, across and then down.
    static func quarters() throws -> Data {
        let context = try #require(Renderer.bitmap(width: 80, height: 40))
        // The bitmap's own rows run up.
        for (x, y, color) in [(0, 20, (1.0, 0.0, 0.0)), (40, 20, (0, 1, 0)), (0, 0, (0, 0, 1)), (40, 0, (1, 1, 0))] {
            context.setFillColor(CGColor(srgbRed: color.0, green: color.1, blue: color.2, alpha: 1))
            context.fill(CGRect(x: x, y: y, width: 40, height: 20))
        }
        let image = try #require(context.makeImage())
        return try #require(Renderer.encode(image, as: "public.heic" as CFString))
    }

    static func imageLayer(asset: AssetRef = AssetRef(id: AssetID(), format: .heic)) -> Layer {
        Layer(
            id: LayerID(),
            transform: .placing(sourceWidth: 300, sourceHeight: 200, at: (10, 20), scale: 1),
            payload: .image(ImageLayer(asset: asset, naturalSize: PixelSize(width: 300, height: 200)))
        )
    }

    /// The same photo with its middle seen, turned once.
    static func croppedLayer(asset: AssetRef = AssetRef(id: AssetID(), format: .heic)) -> Layer {
        Layer(
            id: LayerID(),
            transform: .placing(sourceWidth: 100, sourceHeight: 200, at: (10, 20), scale: 1),
            payload: .image(ImageLayer(
                asset: asset, naturalSize: PixelSize(width: 300, height: 200), crop: ImageCrop(x: 50, y: 40, width: 200, height: 100, turns: 1)
            ))
        )
    }

    static func pdfLayer(asset: AssetRef = AssetRef(id: AssetID(), format: .pdf)) -> Layer {
        Layer(
            id: LayerID(),
            transform: .placing(sourceWidth: 612, sourceHeight: 792, at: (0, 0), scale: 1),
            payload: .pdf(PDFLayer(asset: asset, sourcePageIndex: 0, sourceExtent: SourceExtent(x: 0, y: 0, width: 612, height: 792, rotation: 0)))
        )
    }

    static func textLayer() -> Layer {
        Layer(
            id: LayerID(),
            transform: .identity,
            payload: .text(TextLayer(
                rect: PageRect(x: 30, y: 30, width: 300, height: 80),
                runs: [
                    TextRun(string: "Hello, ", style: .body),
                    TextRun(string: "world", style: .body.with(bold: true, color: RGBA8(red: 0x19, green: 0x71, blue: 0xC2, alpha: 0xFF))),
                ],
                alignment: .leading))
        )
    }

    /// A strip of tape, laid a little askew.
    static func tapeLayer() -> Layer {
        Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 180, b: 12, c: -2, d: 28, tx: 90, ty: 200),
            payload: .tape(TapeLayer(color: TapeLayer.colors[1]))
        )
    }

    /// A sticky note with everything it may say, typed on and folded up.
    static func stickyLayer() -> Layer {
        Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 168, b: 8, c: -7, d: 156, tx: 300, ty: 90),
            payload: .sticky(StickyNote(width: 168, height: 156, color: StickyNote.colors[1], text: TextLayer(
                rect: StickyNote.column(on: 168), runs: [TextRun(string: "exam likes this", style: .body)], alignment: .leading
            ), isFolded: true)),
            raised: 1_800_000_000_123
        )
    }

    /// A table with everything it may say, turned a little.
    static func tableLayer() -> Layer {
        let columns = [
            TableLayer.Column(width: 120), TableLayer.Column(width: 90, alignment: .center, color: TableLook.colors[3].color), TableLayer.Column(width: 60, alignment: .trailing),
        ]
        func words(_ string: String, _ paragraphs: [TextParagraph] = []) -> CellWords { CellWords(runs: [TextRun(string: string, style: .body)], paragraphs: paragraphs)! }
        return Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 0.99, b: 0.05, c: -0.05, d: 0.99, tx: 80, ty: 120),
            payload: .table(TableLayer(columns: columns, rows: [
                TableLayer.Row(height: 44, words: [columns[0].id: words("Test"), columns[1].id: words("Use it when")]),
                TableLayer.Row(height: 80, color: TableLook.colors[1].color, words: [columns[2].id: words("try this\nfirst", [.body, .todo])]),
            ], hasHeader: true)),
            raised: 1_800_000_000_123
        )
    }

    /// A shape with everything it may say, turned a little.
    static func shapeLayer() -> Layer {
        Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 160, b: 8, c: -5, d: 100, tx: 80, ty: 400),
            payload: .shape(ShapeLayer(
                width: 160, height: 100, form: .oval, fill: ShapeLayer.fills[1].color, border: ShapeLayer.lines[1].color, line: .dashed, text: TextLayer(
                    rect: PageRect(x: 28, y: 39, width: 104, height: 22), runs: [TextRun(string: "Pyruvate", style: .body)], alignment: .center
                )
            ))
        )
    }

    /// An arrow from `shape`'s right side to nothing.
    static func arrowLayer(on shape: Layer) -> Layer {
        Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(
            from: ArrowEnd(on: .right, of: shape)!, to: ArrowEnd(at: PagePoint(x: 400, y: 600)), ArrowLook(route: .stepped)
        )))
    }

    /// An arrow with everything it may say, on a shape at both ends.
    static func arrowLayer() -> Layer {
        func end(_ x: Double, _ side: ShapeSide, _ way: Double) -> ArrowEnd { ArrowEnd(at: PagePoint(x: x, y: 420), hold: .init(layer: LayerID(), side: side, way: way)) }
        return Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(
            from: end(100, .right, 0), to: end(300, .left, 180), route: .curved, isTwoHeaded: true, color: ShapeLayer.lines[2].color, line: .dotted, scale: 1.5,
            text: TextLayer(rect: PageRect(x: -40, y: -9, width: 80, height: 18), runs: [TextRun(string: "no oxygen", style: .body)], alignment: .center)
        )))
    }

    /// A page lying on a board, turned a quarter, on `paper`.
    static func leafLayer(_ paper: PageTemplate) -> Layer {
        Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 0, b: 612, c: -792, d: 0, tx: 1_000, ty: -300),
            payload: .leaf(PageLeaf(width: 612, height: 792, paper: paper))
        )
    }

    /// One of the assistant's notes: a label beside the ink it names.
    static func noteLayer() -> Layer {
        Layer(
            id: LayerID(),
            transform: .identity,
            payload: .note(NoteLayer(
                rect: PageRect(x: 320, y: 100, width: 140, height: 16),
                anchor: PageRect(x: 72, y: 96, width: 240, height: 28),
                text: "add the limits: from 1 to ∞"
            ))
        )
    }

    static func linkLayer(to page: PageID) -> Layer {
        Layer(
            id: LayerID(),
            transform: .identity,
            payload: .link(LinkLayer(rect: PageRect(x: 40, y: 40, width: 160, height: 44), target: .internalPage(page)))
        )
    }

    /// A three-page notebook: page 0 with ink, page 1 with an image layer and
    /// ink, page 2 blank. Returns the store and the index it committed.
    static func populated(at url: URL) async throws -> (NotebookStore, NotebookIndex, Layer) {
        let index = index(pages: 3)
        let store = try await NotebookStore.create(at: url, index: index)
        let layer = imageLayer()
        try await store.writeAsset(archive(9, count: 512), layer.payload.asset!)
        let ids = index.pageIDs
        let batch = SaveBatch(index: index, indexChanged: false, pages: [
            PageWrite(file: PageFile(pageID: ids[0], hasInk: true, layers: []), ink: .archive(TestInk.drawing(strokes: 2).dataRepresentation()), layerFiles: []),
            PageWrite(file: PageFile(pageID: ids[1], hasInk: true, layers: [layer.id]), ink: .archive(TestInk.drawing(strokes: 3, seed: 1).dataRepresentation()), layerFiles: [layer]),
        ])
        let report = try await store.save(batch)
        try #require(report.refusals.isEmpty)
        return (store, index, layer)
    }
}

/// The mean of one pixel's three channels: 255 is white paper, a stroke is dark.
func luminance(of image: CGImage, x: Int, y: Int) -> Int {
    let data = image.dataProvider!.data! as Data
    let offset = y * image.bytesPerRow + x * 4
    return (Int(data[offset]) + Int(data[offset + 1]) + Int(data[offset + 2])) / 3
}

/// An exported page drawn back into a bitmap, white ground, `scale`
/// pixels per point. A CGImage's first row is the top of the page.
func rasterized(_ page: CGPDFPage, scale: Double) throws -> CGImage {
    let box = page.getBoxRect(.mediaBox)
    let context = try #require(CGContext(
        data: nil, width: Int(box.width * scale), height: Int(box.height * scale),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale))
    context.scaleBy(x: scale, y: scale)
    context.drawPDFPage(page)
    return try #require(context.makeImage())
}

/// A PNG drawn into the four-byte layout `luminance(of:x:y:)` reads,
/// whatever layout the file decodes to.
func redrawn(png data: Data) throws -> CGImage {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    let context = try #require(CGContext(
        data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return try #require(context.makeImage())
}

func jsonObject(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

func jsonData(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

/// The key set of every object in a JSON tree, by where it sits: keys
/// joined by `.`, `[]` for an array's elements, and `(name)` after an object
/// that names its own `kind` or `scope`, because that name decides its keys.
/// The paths the key-set pins are written at. An object whose keys are all
/// identities is a map, whose keys no pin can name: it is `{}` in the path,
/// and has no pin of its own.
func keySets(of node: Any, at path: String) -> [(path: String, keys: Set<String>)] {
    switch node {
    case let map as [String: Any] where !map.isEmpty && map.keys.allSatisfy { UUID.canonical($0) != nil }:
        return map.values.flatMap { keySets(of: $0, at: "\(path){}") }
    case let object as [String: Any]:
        let here = ((object["kind"] ?? object["scope"]) as? String).map { "\(path)(\($0))" } ?? path
        return [(here, Set(object.keys))] + object.flatMap { keySets(of: $0.value, at: "\(here).\($0.key)") }
    case let array as [Any]:
        return array.flatMap { keySets(of: $0, at: "\(path)[]") }
    default:
        return []
    }
}

extension Notebook {
    /// A new one-page notebook, committed and open. The app creates through
    /// `LibraryStore.createNotebook`; this is the tests' shorter way.
    static func create(at root: URL, geometry: PageGeometry = .letter, schedule: SaveSchedule) async throws(FormatFault) -> Notebook {
        let index = NotebookIndex.new(notebookID: NotebookID(), firstPage: PageID(), createdAt: Date(), geometry: geometry, paper: .blank)
        return try await open(store: try await NotebookStore.create(at: root, index: index), schedule: schedule)
    }
}
