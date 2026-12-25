import CoreGraphics
import Foundation
import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// `Docs/Contract.md`, *A crop keeps the whole photo*.
@Suite("A photo's crop: where it leaves the photo")
struct ImageCropGeometryTests {
    private let page = PageGeometry(width: 600, height: 800)

    private func photo(_ transform: PageSpaceTransform, size: PixelSize = PixelSize(width: 80, height: 40), crop: ImageCrop? = nil) -> Layer {
        Layer(id: LayerID(), transform: transform, payload: .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: size, crop: crop)))
    }

    /// Where the photo's own pixel at `point` is on the page.
    private func place(_ point: CGPoint, _ layer: Layer) throws -> CGPoint {
        guard case .image(let image) = layer.payload else { throw CocoaError(.coderInvalidValue) }
        return point.applying(image.shown.toShown).applying(layer.transform.affine)
    }

    private func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1e-6 }

    /// Straight, turned by hand, on its side, and stretched.
    private let lies: [PageSpaceTransform] = [
        PageSpaceTransform(a: 160, b: 0, c: 0, d: 80, tx: 200, ty: 300), PageSpaceTransform(a: 120, b: 50, c: -25, d: 60, tx: 200, ty: 300),
        PageSpaceTransform(a: 0, b: 160, c: -80, d: 0, tx: 300, ty: 300), PageSpaceTransform(a: 160, b: 0, c: 0, d: 200, tx: 100, ty: 300),
    ]

    @Test("What is still seen stays where it was, whichever way the photo lies, and so it does cropped again, wider")
    func staysPut() throws {
        for lie in lies {
            for turns in 0...3 {
                let first = photo(lie, crop: turns == 0 ? nil : ImageCrop(x: 0, y: 0, width: 80, height: 40, turns: turns))
                let small = try #require(first.cropped(to: ImageCrop(x: 20, y: 10, width: 30, height: 20, turns: turns), on: page))
                let wide = try #require(small.cropped(to: ImageCrop(x: 5, y: 0, width: 70, height: 40, turns: turns), on: page))
                let back = try #require(wide.cropped(to: first.payload.crop, on: page))
                for pixel in [CGPoint(x: 20, y: 10), CGPoint(x: 50, y: 30), CGPoint(x: 33, y: 12)] {
                    let at = try place(pixel, first)
                    for layer in [small, wide, back] { #expect(near(try place(pixel, layer), at), "\(lie), \(turns)") }
                }
                #expect(back.payload == first.payload && back.id == first.id)
                #expect(abs(small.placement.unitExtents.width * small.placement.unitExtents.height - lie.determinant * 30 * 20 / (80 * 40)) < 1e-6)
            }
        }
    }

    @Test("A turn goes round the middle of what is kept, as large as it was, with the clock")
    func turns() throws {
        for lie in lies {
            let first = photo(lie), kept = ImageCrop(x: 20, y: 0, width: 40, height: 20, turns: 0)
            let middle = CGPoint(x: 40, y: 10), corner = CGPoint(x: 20, y: 0)
            let level = try #require(first.cropped(to: kept, on: page))
            for turns in 1...3 {
                let turned = try #require(first.cropped(to: ImageCrop(x: 20, y: 0, width: 40, height: 20, turns: turns), on: page))
                #expect(near(try place(middle, turned), try place(middle, first)))
                // On the screen the photo's top left goes to the top right.
                #expect(near(corner.applying(kept.toShown), .zero))
                let seen = corner.applying(ImageCrop(x: 20, y: 0, width: 40, height: 20, turns: turns).toShown)
                #expect(near(seen, [CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)][turns - 1]))
                let was = level.placement.unitExtents, now = turned.placement.unitExtents
                let sides = turns == 2 ? (was.width, was.height) : (was.height, was.width)
                #expect(abs(now.width - sides.0) < 1e-6 && abs(now.height - sides.1) < 1e-6, "\(lie), \(turns)")
            }
        }
    }

    @Test("Turned past the page's edges, a photo is made to fit and moved in; on a board it is left as it is")
    func turnedOntoThePage() throws {
        // As wide as the page and an eighth as tall, near its foot.
        let wide = photo(PageSpaceTransform(a: 600, b: 0, c: 0, d: 75, tx: 0, ty: 700), size: PixelSize(width: 800, height: 100))
        let up = ImageCrop(x: 0, y: 0, width: 800, height: 100, turns: 3)
        let onPage = try #require(wide.cropped(to: up, on: page)).pageBox
        #expect(onPage.width == 75 && onPage.height == 600 && onPage.maxY <= 800.001 && onPage.minY > 0)
        let short = try #require(wide.cropped(to: up, on: PageGeometry(width: 600, height: 300))).pageBox
        #expect(abs(short.height - 300) < 1e-6 && abs(short.width - 37.5) < 1e-6 && abs(short.minY) < 1e-6)
        let onBoard = try #require(wide.cropped(to: up, on: .board)).pageBox
        #expect(abs(onBoard.midY - 737.5) < 1e-6 && abs(onBoard.height - 600) < 1e-6)
        // A crop without a turn is left where it is, off the page or not.
        let off = photo(PageSpaceTransform(a: 160, b: 0, c: 0, d: 80, tx: 560, ty: 300))
        #expect(try #require(off.cropped(to: ImageCrop(x: 40, y: 0, width: 40, height: 40, turns: 0), on: page)).transform.tx == 640)
    }

    @Test("One pixel of the smallest photo and a sliver of the longest crop, and nothing outside the photo does")
    func extremes() throws {
        let dot = photo(PageSpaceTransform(a: 4, b: 0, c: 0, d: 4, tx: 10, ty: 10), size: PixelSize(width: 2, height: 2))
        #expect(try #require(dot.cropped(to: ImageCrop(x: 1, y: 1, width: 1, height: 1, turns: 2), on: page)).validated().placement.unitExtents.width == 2)
        let strip = photo(PageSpaceTransform(a: 5, b: 0, c: 0, d: 700, tx: 10, ty: 10), size: PixelSize(width: 100, height: 14_000))
        #expect(try #require(strip.cropped(to: ImageCrop(x: 0, y: 13_999, width: 100, height: 1, turns: 0), on: page)).validated().placement.unitExtents.height == 0.05)
        for crop in [
            ImageCrop(x: -1, y: 0, width: 10, height: 10, turns: 0), ImageCrop(x: 75, y: 0, width: 10, height: 10, turns: 0), ImageCrop(x: 0, y: 0, width: 0, height: 10, turns: 0),
            ImageCrop(x: 0, y: 0, width: 10, height: 10, turns: 4), ImageCrop(x: .max, y: 0, width: .max, height: 10, turns: 0),
        ] {
            #expect(photo(lies[0]).cropped(to: crop, on: page) == nil, "\(crop)")
            let bad = photo(lies[0], crop: crop)
            #expect(LayerFile.decode(try LayerFile.encode(bad), expecting: bad.id) == .failure(.invalidCrop(bad.id)))
        }
        #expect(Fixture.tapeLayer().cropped(to: nil, on: page) == nil)
    }

    @Test("All of the photo the way it came is no crop: none is kept, and one written out is refused")
    func wholeIsNoCrop() throws {
        let whole = ImageCrop.whole(PixelSize(width: 80, height: 40))
        let cropped = photo(lies[1], crop: ImageCrop(x: 0, y: 0, width: 80, height: 40, turns: 2))
        #expect(try #require(cropped.cropped(to: whole, on: page)).payload.crop == nil)
        #expect(try jsonObject(try LayerFile.encode(photo(lies[0]))).description.contains("crop") == false)
        let spelled = photo(lies[0], crop: whole)
        #expect(LayerFile.decode(try LayerFile.encode(spelled), expecting: spelled.id) == .failure(.invalidCrop(spelled.id)))
    }
}

private extension LayerPayload {
    var crop: ImageCrop? { if case .image(let image) = self { image.crop } else { nil } }
}

private extension Layer {
    var pageBox: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1).applying(placement.affine) }
}

@Suite("A photo's crop: what is drawn, kept and sent")
@MainActor
struct ImageCropTests {
    private let asset = AssetRef(id: AssetID(), format: .heic)
    /// The two quarters on the right of `Fixture.quarters`, turned once: the
    /// yellow at the left and the green at the right.
    private let right = ImageCrop(x: 40, y: 0, width: 40, height: 40, turns: 1)

    private enum Color: Equatable { case red, green, blue, yellow, white, other }
    private func color(_ image: CGImage, _ x: Double, _ y: Double) throws -> Color {
        let context = try #require(Renderer.bitmap(width: image.width, height: image.height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let p = pixel(try #require(context.makeImage()), x: Int(x * Double(image.width)), y: Int(y * Double(image.height)))
        return switch (p.r > 128, p.g > 128, p.b > 128) {
        case (true, false, false): .red
        case (false, true, false): .green
        case (false, false, true): .blue
        case (true, true, false): .yellow
        case (true, true, true): .white
        default: .other
        }
    }

    private func decoded(_ data: Data) throws -> CGImage {
        try #require(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
    }

    private func pageWithPhoto(_ name: String) async throws -> (scratch: Scratch, notebook: Notebook, editor: EditorViewModel, surface: RecordingSurface, board: UIPasteboard, photo: Layer) {
        let scratch = try Scratch(name), notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast), page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let surface = RecordingSurface(), binding = EditorBinding(notebook: notebook, surface: surface), board = UIPasteboard.withUniqueName()
        surface.reporter = binding
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pasteboard: board)
        let photo = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 160, b: 0, c: 0, d: 80, tx: 200, ty: 300),
            payload: .image(ImageLayer(asset: asset, naturalSize: PixelSize(width: 80, height: 40)))
        )
        try await notebook.addLayer(photo, assetData: try Fixture.quarters(), on: page)
        return (scratch, notebook, editor, surface, board, photo)
    }

    private func layer(_ notebook: Notebook, _ index: Int = 0) throws -> Layer {
        try #require(notebook.state(of: notebook.pageIDs[0])?.content?.layers[index])
    }

    @Test("A crop from the toolbar is one step, says where the photo is then, keeps the photo's file, and gives back what was cut")
    func oneStep() async throws {
        let desk = try await pageWithPhoto("crop-step"), notebook = desk.notebook, editor = desk.editor, page = notebook.pageIDs[0]
        let zoomed = CGAffineTransform(a: 320, b: 0, c: 0, d: 160, tx: 40, ty: 90)
        desk.surface.reporter?.imageCropRequested(on: page, layer: desk.photo.id, placement: zoomed)
        let request = try #require(editor.cropRequest)
        #expect(editor.isPhotoLifted && request.pageShape == 612.0 / 792)
        #expect(try #require(await editor.photo(for: request)).width == 80)
        desk.surface.reporter?.imageBackgroundRemovalRequested(on: page, layer: desk.photo.id, placement: zoomed)
        #expect(editor.imageBackgroundRequest == nil, "one at a time")
        let after = try #require(await editor.crop(request, to: right))
        // Twice the page's points, from where the photo's right half was, and
        // turned about its middle, which is square.
        #expect(abs(after.a - 160) < 1e-6 && abs(after.d - 160) < 1e-6 && abs(after.tx - 200) < 1e-6 && abs(after.ty - 90) < 1e-6)
        #expect(try layer(notebook).payload.asset == asset)
        editor.dismissCrop()
        #expect(!editor.isPhotoLifted)

        desk.surface.reporter?.imageCropRequested(on: page, layer: desk.photo.id, placement: .identity)
        let again = try #require(editor.cropRequest)
        #expect(again.image.crop == right)
        #expect(await editor.crop(again, to: right) == .identity)
        editor.dismissCrop()
        editor.undo()
        #expect(try layer(notebook) == desk.photo, "the same crop again was no step")
        #expect(!editor.canUndo || notebook.state(of: page)?.content?.layers.isEmpty == false)
        editor.redo()
        desk.surface.reporter?.imageCropRequested(on: page, layer: desk.photo.id, placement: .identity)
        #expect(await editor.crop(try #require(editor.cropRequest), to: nil) != nil)
        let whole = try layer(notebook)
        #expect(whole.payload == desk.photo.payload, "all of it")
        #expect(abs(whole.transform.tx - 200) < 1e-9 && abs(whole.transform.a - 160) < 1e-9 && abs(whole.transform.d - 80) < 1e-9, "where it was")
        // Of a photo that is no longer as it was, nothing.
        #expect(await editor.crop(again, to: right) == nil)
        _ = await notebook.close()
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("A locked photo and one in a notebook open to read are not cropped")
    func refused() async throws {
        let desk = try await pageWithPhoto("crop-refused"), notebook = desk.notebook, page = notebook.pageIDs[0]
        guard case .image(let image) = desk.photo.payload else { return }
        #expect(notebook.setLayerLock(desk.photo.id, on: page, locked: true) == .accepted)
        desk.surface.reporter?.imageCropRequested(on: page, layer: desk.photo.id, placement: .identity)
        #expect(desk.editor.cropRequest == nil)
        await #expect(throws: FormatFault.self) { try await notebook.cropPhoto(desk.photo.id, on: page, to: right, original: image) }
        #expect(notebook.setLayerLock(desk.photo.id, on: page, locked: false) == .accepted)
        await notebook.flush()
        notebook.setReading(true)
        await #expect(throws: FormatFault.self) { try await notebook.cropPhoto(desk.photo.id, on: page, to: right, original: image) }
        #expect(try layer(notebook) == desk.photo)
        _ = await notebook.close()
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("Every picture of the page draws what is seen and nothing that was cut away")
    func drawn() async throws {
        struct OneAsset: AssetReading {
            let data: Data
            func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { data }
        }
        let renderer = Renderer(assets: OneAsset(data: try Fixture.quarters())), page = PageGeometry(width: 200, height: 200)
        let photo = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 100, b: 0, c: 0, d: 100, tx: 50, ty: 50),
            payload: .image(ImageLayer(asset: asset, naturalSize: PixelSize(width: 80, height: 40), crop: right))
        )
        let screen = try #require(await renderer.composite(geometry: page, paper: .drawn(.blank), layers: [photo], scale: 2, appearance: .light)).image
        let made = try #require(await renderer.pdf(pageCount: 1) { _ in (page, .drawn(.blank), [photo], Ink(), .none) })
        let provider = try #require(CGDataProvider(data: made as CFData)), pdf = try #require(CGPDFDocument(provider))
        let part = try #require(await renderer.picture(
            of: CGRect(x: 0, y: 0, width: 200, height: 200), ground: .blank, layers: [photo], ink: Ink(), width: 400, height: 400, appearance: .light
        ))
        for picture in [screen, try rasterized(try #require(pdf.page(at: 1)), scale: 2), part] {
            #expect(try color(picture, 0.3, 0.5) == .yellow)
            #expect(try color(picture, 0.7, 0.5) == .green)
            #expect(try color(picture, 0.1, 0.5) == .white)
        }
        let images = RendererExportTests().xobjects(of: try #require(pdf.page(at: 1))).filter { $0.subtype == "Image" }
        #expect(images.allSatisfy { $0.width == 40 && $0.height == 40 }, "a PDF holds only what is seen: \(images)")
        let moving = try #require(await renderer.movingLayers([photo.id], geometry: page, paper: .drawn(.blank), layers: [photo], scale: 2, appearance: .light, notes: 1)?.first)
        #expect(try color(moving.image, 0.2, 0.5) == .yellow && moving.image.width == 40)
    }

    @Test("Another app is given what is seen, at the photo's own pixels; TuberNotes is given the whole photo, in this notebook and another")
    func copied() async throws {
        let desk = try await pageWithPhoto("crop-copy"), other = try await pageWithPhoto("crop-paste"), page = desk.notebook.pageIDs[0]
        defer { for board in [desk.board, other.board] { UIPasteboard.remove(withName: board.name) } }
        guard case .image(let image) = desk.photo.payload else { return }
        try await desk.notebook.cropPhoto(desk.photo.id, on: page, to: right, original: image)
        desk.editor.binding.copyRequested(on: page, .layer(desk.photo.id))
        try await waitUntil { desk.board.contains(pasteboardTypes: [Clipboard.selectionType]) }
        let sent = try decoded(try #require(desk.board.data(forPasteboardType: UTType.heic.identifier)))
        #expect(sent.width == 40 && sent.height == 40)
        #expect(try color(sent, 0.2, 0.5) == .yellow && color(sent, 0.8, 0.5) == .green)

        other.board.setItems(desk.board.items, options: [:])
        for (editor, notebook) in [(desk.editor, desk.notebook), (other.editor, other.notebook)] {
            editor.binding.pasteRequested(on: notebook.pageIDs[0], at: PagePoint(x: 300, y: 600))
            try await waitUntil { notebook.state(of: notebook.pageIDs[0])?.content?.layers.count == 2 }
            guard case .image(let pasted) = try layer(notebook, 1).payload else { Issue.record("no photo"); continue }
            #expect(pasted.crop == right && pasted.naturalSize == PixelSize(width: 80, height: 40))
            #expect(try decoded(try await notebook.store.readAsset(pasted.asset)).width == 80)
        }
        // A copy of the page keeps it too.
        let copy = try await desk.notebook.duplicatePage(page)
        desk.notebook.windowChanged(to: [page, copy])
        try await waitUntil { desk.notebook.state(of: copy)?.content != nil }
        #expect(desk.notebook.state(of: copy)?.content?.layers.first?.payload.crop == right)
        for desk in [desk, other] {
            _ = await desk.notebook.close()
            withExtendedLifetime(desk.scratch) {}
        }
    }

    @Test("A background taken off is taken off the whole photo, and the crop stays")
    func cutoutKeepsTheCrop() async throws {
        let desk = try await pageWithPhoto("crop-cutout"), page = desk.notebook.pageIDs[0]
        guard case .image(let image) = desk.photo.payload else { return }
        try await desk.notebook.cropPhoto(desk.photo.id, on: page, to: right, original: image)
        let (cropped, data) = try await desk.notebook.imageForBackgroundRemoval(on: page, layer: desk.photo.id)
        try await desk.notebook.applyImageBackgroundRemoval(data, to: desk.photo.id, on: page, original: cropped)
        let after = try layer(desk.notebook)
        #expect(after.payload.crop == right && after.payload.asset != asset)
        _ = await desk.notebook.close()
        withExtendedLifetime(desk.scratch) {}
    }

    @Test("Cropping a photo has its page read again, and a page whose photo has no crop reads as it did before there were any")
    func readAgain() {
        let record = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank)), whole = Fixture.imageLayer(asset: asset)
        let some = Fixture.croppedLayer(asset: asset).withTransform(whole.transform)
        func words(_ layer: Layer) -> UInt64 { PlyContent(layers: [layer]).words(on: record, readBy: "a") }
        #expect(words(whole) != words(some))
    }
}
