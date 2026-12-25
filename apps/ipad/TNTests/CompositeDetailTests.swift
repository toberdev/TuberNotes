import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

/// The composite's detail: the part of a page in view drawn again at the
/// screen's pixels, so typed text is as sharp as the ink at every zoom
/// (`Docs/Contract.md`, *Rendering*).
@Suite("Composite detail: typed text at the screen's pixels")
@MainActor
struct CompositeDetailTests {
    @Test("A detail is drawn at the scale asked, over the rect asked, in whole pixels")
    func theDetailFollowsTheScale() async throws {
        let renderer = Renderer(assets: NoAssets())
        let view = PageView(rect: PageRect(x: 72, y: 200, width: 300, height: 200), scale: 6)
        let detail = try #require(await renderer.detail(
            geometry: .letter, paper: .drawn(.blank), layers: [textLayer("sharp")], view: view, appearance: .light
        ))
        #expect(detail.image.width == 1800 && detail.image.height == 1200)
        #expect(detail.view == view)
    }

    @Test("A detail's long edge stops at the cap however deep the zoom, and it says the scale it drew at")
    func theDetailIsCapped() async throws {
        let renderer = Renderer(assets: NoAssets())
        // The whole of a Letter page at the deepest zoom: 20 pixels a point.
        let view = PageView(rect: PageRect(x: 0, y: 0, width: 612, height: 792), scale: 20)
        let detail = try #require(await renderer.detail(
            geometry: .letter, paper: .drawn(.blank), layers: [], view: view, appearance: .light
        ))
        #expect(CGFloat(detail.image.height) == Renderer.maximumDetailLongEdgePixels)
        #expect(detail.view.scale == Double(Renderer.maximumDetailLongEdgePixels) / 792)
        #expect(Renderer.detailScale(for: view) * 792 <= Renderer.maximumDetailLongEdgePixels)
    }

    @Test("A text box in a detail is drawn where the composite draws it, not shifted by the rect")
    func theDetailIsInPlace() async throws {
        let renderer = Renderer(assets: NoAssets())
        let layer = textLayer("M", rect: PageRect(x: 100, y: 100, width: 100, height: 60), size: 40)
        let composite = try #require(await renderer.composite(geometry: .letter, paper: .drawn(.blank), layers: [layer], scale: 2, appearance: .light))
        let view = PageView(rect: PageRect(x: 50, y: 50, width: 200, height: 200), scale: 2)
        let detail = try #require(await renderer.detail(geometry: .letter, paper: .drawn(.blank), layers: [layer], view: view, appearance: .light))
        // The same 200 by 200 points, cut from the composite, at the same scale.
        let cut = try #require(composite.image.cropping(to: CGRect(x: 100, y: 100, width: 400, height: 400)))
        #expect(Self.ink(of: cut) > 0)
        #expect(abs(Self.ink(of: cut) - Self.ink(of: detail.image)) < Self.ink(of: cut) / 50, "the detail's text is where the composite's is")
    }

    @Test("A settled view is drawn and sent with the page's composite, and with every composite after, until it is given up")
    func theNotebookSendsTheDetail() async throws {
        let scratch = try Scratch("nb-detail")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content?.composite != nil }
        _ = notebook.drainChanges()

        let view = PageView(rect: PageRect(x: 0, y: 0, width: 300, height: 400), scale: 6)
        notebook.viewSettled(on: page, view)
        var sent: Composite?
        try await waitUntil {
            for change in notebook.drainChanges() {
                if case .compositeUpdated(page, let composite, _, _) = change { sent = composite }
            }
            return sent != nil
        }
        #expect(sent?.detail?.view == view)
        #expect(sent?.image === notebook.state(of: page)?.content?.composite?.image, "the detail rides over the kept composite")
        #expect(notebook.state(of: page)?.content?.composite?.detail == nil, "the notebook keeps the page alone")

        // A layer added: its composite comes with a detail that has it.
        try notebook.insertLayer(textLayer("new"), on: page)
        sent = nil
        try await waitUntil {
            for change in notebook.drainChanges() {
                if case .compositeUpdated(page, let composite, let layers, _) = change, layers.count == 1 { sent = composite }
            }
            return sent != nil
        }
        #expect(sent?.detail?.view == view)

        // Given up: the next composite comes alone.
        notebook.viewSettled(on: page, nil)
        try notebook.insertLayer(textLayer("more"), on: page)
        sent = nil
        try await waitUntil {
            for change in notebook.drainChanges() {
                if case .compositeUpdated(page, let composite, let layers, _) = change, layers.count == 2 { sent = composite }
            }
            return sent != nil
        }
        #expect(sent?.detail == nil)
    }

    @Test("The zoom window's part comes beside the page's own, each without the other, and with every composite until it is given up")
    func theZoomWindowsPart() async throws {
        let scratch = try Scratch("nb-close-up")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content?.composite != nil }
        _ = notebook.drainChanges()
        func next(layers count: Int = 0) async throws -> Composite {
            var sent: Composite?
            try await waitUntil {
                for change in notebook.drainChanges() {
                    if case .compositeUpdated(page, let composite, let layers, _) = change, layers.count == count { sent = composite }
                }
                return sent != nil
            }
            return try #require(sent)
        }

        let part = PageView(rect: PageRect(x: 60, y: 80, width: 200, height: 40), scale: 12)
        notebook.closeUpSettled(on: page, part)
        let near = try await next()
        #expect(near.closeUp?.view == part && near.detail == nil)
        #expect(near.image === notebook.state(of: page)?.content?.composite?.image)
        let view = PageView(rect: PageRect(x: 0, y: 0, width: 300, height: 400), scale: 6)
        notebook.viewSettled(on: page, view)
        let own = try await next()
        #expect(own.detail?.view == view && own.closeUp == nil, "the canvas keeps the one it has")

        try notebook.insertLayer(textLayer("new"), on: page)
        let both = try await next(layers: 1)
        #expect(both.detail?.view == view && both.closeUp?.view == part)
        notebook.closeUpSettled(on: page, nil)
        try notebook.insertLayer(textLayer("more"), on: page)
        let after = try await next(layers: 2)
        #expect(after.detail?.view == view && after.closeUp == nil)
    }

    /// How much is drawn darker than the paper, summed over the picture.
    private static func ink(of image: CGImage) -> Int {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var total = 0
        for i in stride(from: 0, to: pixels.count, by: 4) { total += 255 - Int(pixels[i]) }
        return total
    }
}
