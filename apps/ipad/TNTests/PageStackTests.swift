import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// Strokes at the times given, so a test says where each is in the order.
private func ink(at times: Int64...) -> Ink {
    Ink(strokes: times.enumerated().map { n, time in
        TestInk.stroke([CGPoint(x: 20, y: 20 + 20 * Double(n)), CGPoint(x: 200, y: 20 + 20 * Double(n))]).renewed(at: time)
    })
}

/// The whole order of a page, bottom to top, by identity.
private func order(_ ink: Ink, _ layers: [Layer]) -> [UUID] {
    let stack = PageStack(layers)
    var ids = stack.beneath.map(\.id.raw)
    for (n, part) in ink.parted(at: stack.raised.map(\.raised)).enumerated() {
        ids += part.strokes.map(\.id.raw)
        if n < stack.raised.count { ids += stack.raised[n].layers.map(\.id.raw) }
    }
    return ids
}

private let now = Date(timeIntervalSince1970: 1_000)
private let nowMS: Int64 = 1_000_000

@Suite("Page order: layers and ink share one")
struct PageStackTests {
    @Test("A layer brought to the front is above the ink there is, and beneath what is written after")
    func frontIsAboveTheInk() throws {
        let page = ink(at: 10, 20), image = Fixture.imageLayer(), text = Fixture.textLayer()
        let moved = try #require(PageStack.bringToFront([], [image.id], ink: page, layers: [image, text], now: now))
        #expect(moved.ink == page, "no stroke changes when only layers move")
        #expect(moved.layers.map(\.id) == [text.id, image.id])
        #expect(moved.layers[1].raised == nowMS)
        #expect(order(moved.ink, moved.layers) == [text.id.raw] + page.strokes.map(\.id.raw) + [image.id.raw])

        let next = PageStack.time(above: moved.ink, moved.layers, now: now)
        #expect(next > nowMS, "a stroke in the very same millisecond is still later")
        let later = InkStroke(id: StrokeID(), pen: page.strokes[0].pen, brushVersion: page.strokes[0].brushVersion, created: next,
                              transform: .identity, samples: page.strokes[0].samples, mask: page.strokes[0].mask)
        #expect(order(Ink(strokes: moved.ink.strokes + [later]), moved.layers).last == later.id.raw)
    }

    @Test("A clock behind the page's newest ink still puts a layer on top")
    func aClockBehindStillFronts() throws {
        let page = ink(at: nowMS + 5_000), image = Fixture.imageLayer()
        let moved = try #require(PageStack.bringToFront([], [image.id], ink: page, layers: [image], now: now))
        #expect(order(moved.ink, moved.layers).last == image.id.raw)
    }

    @Test("Front on what is in front, and Back on what is at the back, change nothing")
    func aReorderThatMovesNothingIsNone() throws {
        let page = ink(at: 10, 20), image = Fixture.imageLayer(), text = Fixture.textLayer()
        #expect(PageStack.bringToFront([page.strokes[1].id], [], ink: page, layers: [image]) == nil)
        #expect(PageStack.sendToBack([], [image.id], ink: page, layers: [image, text]) == nil)
        let up = try #require(PageStack.bringToFront([], [image.id], ink: page, layers: [image, text], now: now))
        #expect(PageStack.bringToFront([], [image.id], ink: up.ink, layers: up.layers) == nil)
        #expect(PageStack.sendToBack([page.strokes[0].id], [text.id], ink: up.ink, layers: up.layers) == nil)
    }

    @Test("Over nothing but layers, Front orders them and raises none")
    func frontWithoutInkRaisesNothing() throws {
        let image = Fixture.imageLayer(), text = Fixture.textLayer()
        let moved = try #require(PageStack.bringToFront([], [image.id], ink: Ink(), layers: [image, text], now: now))
        #expect(moved.layers == [text, image])
    }

    @Test("A second layer brought to the front goes over the first, and is drawn as one with it when no ink lies between")
    func frontAgainJoinsTheTop() throws {
        let page = ink(at: 10), image = Fixture.imageLayer(), text = Fixture.textLayer()
        let first = try #require(PageStack.bringToFront([], [image.id], ink: page, layers: [image, text], now: now))
        let second = try #require(PageStack.bringToFront([], [text.id], ink: first.ink, layers: first.layers, now: now.addingTimeInterval(9)))
        #expect(second.layers.map(\.id) == [image.id, text.id])
        #expect(PageStack(second.layers).raised.count == 1)
        // Ink on the first keeps the two apart.
        let written = Ink(strokes: page.strokes + ink(at: nowMS + 1).strokes)
        let over = try #require(PageStack.bringToFront([], [text.id], ink: written, layers: first.layers, now: now.addingTimeInterval(9)))
        #expect(order(over.ink, over.layers) == [page.strokes[0].id.raw, image.id.raw, written.strokes[1].id.raw, text.id.raw])
    }

    @Test("Back puts a raised layer beneath the ink and every other layer")
    func backIsBeneathTheInk() throws {
        let page = ink(at: 10, 20), image = Fixture.imageLayer(), text = Fixture.textLayer()
        let up = try #require(PageStack.bringToFront([], [image.id], ink: page, layers: [image, text], now: now))
        let down = try #require(PageStack.sendToBack([], [image.id], ink: up.ink, layers: up.layers, now: now))
        #expect(down.layers == [image, text])
        #expect(down.ink == page)
    }

    @Test("Ink goes to the front over a raised layer, and to the back beneath every layer")
    func inkMovesToo() throws {
        let page = ink(at: 10, 20, 30), image = Fixture.imageLayer().withRaised(25), text = Fixture.textLayer()
        let layers = [text, image], lowest = page.strokes[0]
        let up = try #require(PageStack.bringToFront([lowest.id], [], ink: page, layers: layers, now: now))
        #expect(up.layers == layers)
        #expect(up.strokes.count == 1 && !up.strokes.contains(lowest.id), "its record is written once, so it is a new stroke")
        #expect(order(up.ink, up.layers) == [text.id.raw, page.strokes[1].id.raw, image.id.raw, page.strokes[2].id.raw, up.strokes.first!.raw])
        #expect(up.ink.strokes.last?.samples == lowest.samples)

        let down = try #require(PageStack.sendToBack([page.strokes[2].id], [], ink: page, layers: layers, now: now))
        #expect(order(down.ink, down.layers)
            == [down.strokes.first!.raw, text.id.raw, page.strokes[0].id.raw, page.strokes[1].id.raw, image.id.raw])
    }

    @Test("A mixed selection keeps its own order, at the front and at the back")
    func aMixedSelectionKeepsItsOrder() throws {
        // Bottom to top: under, s0, image, s1, text, s2.
        let page = ink(at: 10, 20, 30)
        let under = Fixture.imageLayer(), image = Fixture.imageLayer().withRaised(15), text = Fixture.textLayer().withRaised(25)
        let layers = [under, image, text]
        let chosen = Set([page.strokes[0].id, page.strokes[1].id])
        func named(_ result: PageStack.Result) -> [String] {
            let kept = [under.id.raw: "under", image.id.raw: "image", text.id.raw: "text", page.strokes[2].id.raw: "s2"]
            let moved = result.ink.strokes.filter { result.strokes.contains($0.id) }.sorted { $0.bounds.minY < $1.bounds.minY }
            return order(result.ink, result.layers).map { id in kept[id] ?? (id == moved[0].id.raw ? "s0" : "s1") }
        }
        let up = try #require(PageStack.bringToFront(chosen, [image.id], ink: page, layers: layers, now: now))
        #expect(named(up) == ["under", "text", "s2", "s0", "image", "s1"])
        let down = try #require(PageStack.sendToBack(chosen, [image.id], ink: page, layers: layers, now: now))
        #expect(named(down) == ["s0", "image", "s1", "under", "text", "s2"])
    }

    @Test("Copies go on top in their own order, and a copy of a layer beneath the ink stays beneath it")
    func copiesGoOnTop() {
        let page = ink(at: 10, 30), image = Fixture.imageLayer().withRaised(20), text = Fixture.textLayer()
        let copiedInk = Ink(strokes: page.strokes.map { $0.renewed(at: $0.created) })
        let copies = [text.copied(), image.copied()]
        let added = PageStack.adding(copiedInk, copies, to: page, [text, image], now: now)
        let new = added.ink.strokes.suffix(2).map(\.id.raw)
        #expect(order(added.ink, added.layers)
            == [text.id.raw, copies[0].id.raw, page.strokes[0].id.raw, image.id.raw, page.strokes[1].id.raw, new[0], copies[1].id.raw, new[1]])
        #expect(Set(new) == Set(added.strokes.map(\.raw)))
    }

    @Test("Strokes put down together, or sent to the front or the back together, each have a time of their own")
    func notTwoAtOnce() throws {
        let page = ink(at: 10, 20, 30, 40, 50), some = Set(page.strokes[1...3].map(\.id))
        let copies = Ink(strokes: page.strokes.map { $0.renewed(at: 7) })
        let added = PageStack.adding(copies, [], to: page, [], now: now)
        let up = try #require(PageStack.bringToFront(some, [], ink: page, layers: [], now: now))
        let down = try #require(PageStack.sendToBack(some, [], ink: page, layers: [], now: now))
        for (ink, count) in [(added.ink, 10), (up.ink, 5), (down.ink, 5)] {
            let times = ink.strokes.map(\.created)
            #expect(times.count == count && zip(times, times.dropFirst()).allSatisfy { $0 < $1 }, "\(times)")
        }
        #expect(added.ink.strokes.suffix(5).map(\.bounds) == page.strokes.map(\.bounds))
        #expect(down.ink.strokes.prefix(3).map(\.bounds) == page.strokes[1...3].map(\.bounds))
    }
}

@Suite("Notebook: Front and Back through the ink")
@MainActor
struct NotebookPageOrderTests {
    private func ready(_ name: String) async throws -> (Notebook, PageID, Scratch) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (notebook, page, scratch)
    }

    @Test("An image goes above the ink, one undo puts everything back, and the order is there when the page is read again")
    func frontIsKept() async throws {
        let (notebook, page, scratch) = try await ready("nb-front")
        let image = Fixture.imageLayer(), text = textLayer("Under")
        try await notebook.addLayer(image, assetData: try Fixture.imageData(width: 30, height: 20), on: page)
        try notebook.insertLayer(text, on: page)
        let ink = TestInk.drawing(strokes: 2)
        notebook.inkChanged(on: page, ink)
        #expect(notebook.editSelection(on: page, .layer(image.id), edit: .bringToFront) == .accepted(.layer(image.id)))
        let front = try #require(notebook.state(of: page)?.content)
        #expect(order(front.ink, front.layers) == [text.id.raw] + ink.strokes.map(\.id.raw) + [image.id.raw])
        #expect(front.pendingLayerFiles.contains(image.id))
        try await waitUntil { notebook.state(of: page)?.content?.composite?.raised.count == 1 }

        // Again is nothing, so the one undo is of the first.
        #expect(notebook.editSelection(on: page, .layer(image.id), edit: .bringToFront) == .accepted(.layer(image.id)))
        await notebook.flush()
        #expect(notebook.lastSaveError == nil)
        let saved = try await notebook.store.loadPage(page)
        #expect(saved.layers == front.layers)

        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.layers == [image, text])
        #expect(notebook.state(of: page)?.content?.ink == ink)
        await notebook.flush()
        #expect(try await notebook.store.loadPage(page).layers == [image, text])
        #expect(notebook.redo() == page)
        #expect(notebook.state(of: page)?.content?.layers == front.layers)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Ink sent to the back is beneath every layer, one undo brings it up, and it is there when the notebook opens again")
    func inkSentBackIsKept() async throws {
        let (notebook, page, scratch) = try await ready("nb-ink-back")
        let text = textLayer("Over")
        try notebook.insertLayer(text, on: page)
        let ink = TestInk.drawing(strokes: 3)
        notebook.inkChanged(on: page, ink)
        let top = ink.strokes[2]
        let outcome = notebook.editSelection(on: page, .strokes([top.id]), edit: .sendToBack)
        guard case .accepted(.strokes(let moved)) = outcome, let sunk = moved.first else { Issue.record("\(outcome)"); return }
        let back = try #require(notebook.state(of: page)?.content)
        #expect(order(back.ink, back.layers) == [sunk.raw, text.id.raw, ink.strokes[0].id.raw, ink.strokes[1].id.raw])
        await notebook.flush()
        #expect(notebook.lastSaveError == nil)
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.ink == ink)
        #expect(notebook.state(of: page)?.content?.layers == [text])
        #expect(notebook.redo() == page)
        #expect(await notebook.close() == .clean)

        let reopened = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        reopened.windowChanged(to: [page])
        try await waitUntil { reopened.state(of: page)?.content != nil }
        let read = try #require(reopened.state(of: page)?.content)
        #expect(read.ink == back.ink, "in the order it was left in")
        #expect(read.layers == back.layers)
        _ = await reopened.close()
    }

    @Test("What is added after goes beneath the ink, and every edit of a raised layer leaves it raised")
    func editsKeepTheOrder() async throws {
        let (notebook, page, scratch) = try await ready("nb-raised-edits")
        let raised = textLayer("Raised", rect: PageRect(x: 40, y: 40, width: 200, height: 60))
        try notebook.insertLayer(raised, on: page)
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let chosen = SelectionEditOutcome.accepted(.layer(raised.id))
        #expect(notebook.editSelection(on: page, .layer(raised.id), edit: .bringToFront) == chosen)
        let time = try #require(notebook.state(of: page)?.content?.layers[0].raised)
        func kept() -> Int64? { notebook.state(of: page)?.content?.layers.last { $0.id == raised.id }?.raised }

        let after = textLayer("After")
        try notebook.insertLayer(after, on: page)
        #expect(notebook.state(of: page)?.content?.layers.map(\.id) == [after.id, raised.id])
        #expect(notebook.moveRectLayer(on: page, layer: raised.id, to: PagePoint(x: 80, y: 90)) == .accepted)
        #expect(kept() == time)
        #expect(notebook.setLayerLock(raised.id, on: page, locked: true) == .accepted)
        #expect(notebook.setLayerLock(raised.id, on: page, locked: false) == .accepted)
        #expect(kept() == time)
        _ = notebook.editSelection(on: page, .layer(raised.id), edit: .recolor(RGBA8(red: 200, green: 0, blue: 0, alpha: 255)))
        #expect(notebook.editSelection(on: page, .layer(raised.id), edit: .transform(.translation(x: 5, y: 5))) == chosen)
        #expect(kept() == time)
        notebook.beginTextEditing(on: page, layer: raised.id)
        notebook.endTextEditing(on: page, layer: raised.id, TextLayer(
            rect: PageRect(x: 40, y: 40, width: 200, height: 60), runs: [TextRun(string: "Typed", style: .body)], alignment: .leading))
        #expect(kept() == time)

        let copy = try await notebook.duplicatePage(page)
        notebook.windowChanged(to: [page, copy])
        try await waitUntil { notebook.state(of: copy)?.content != nil }
        let copied = try #require(notebook.state(of: copy)?.content)
        #expect(copied.layers.map(\.raised) == [nil, time])
        #expect(copied.ink.strokes.map(\.created) == notebook.state(of: page)?.content?.ink.strokes.map(\.created))
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A cutout and a kept note stay where the image and the note were raised to")
    func replacedLayersStayRaised() async throws {
        let (notebook, page, scratch) = try await ready("nb-raised-replaced")
        try await notebook.importImage(try Fixture.imageData(width: 40, height: 30), on: page)
        let note = Fixture.noteLayer()
        try notebook.insertLayer(note, on: page)
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let image = try #require(notebook.state(of: page)?.content?.layers.first)
        let both = CanvasSelection.region([], [image.id, note.id])
        #expect(notebook.editSelection(on: page, both, edit: .bringToFront) == .accepted(both))
        let time = try #require(notebook.state(of: page)?.content?.layers.first?.raised)

        let (original, data) = try await notebook.imageForBackgroundRemoval(on: page, layer: image.id)
        try await notebook.applyImageBackgroundRemoval(data, to: image.id, on: page, original: original)
        #expect(notebook.keepNote(note.id, on: page, style: .body) == .accepted)
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.map(\.payload.kind) == [.image, .text])
        #expect(layers[0].payload.asset != image.payload.asset)
        #expect(layers.map(\.raised) == [time, time])
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }
}

/// One opaque red picture, whatever is asked for.
private struct RedPicture: AssetReading {
    let data: Data
    init() throws { data = try Fixture.imageData(width: 40, height: 40) }
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { data }
}

/// A page with black ink from one side to the other: one line across a
/// raised red picture that is older than it, and one that is newer.
@Suite("Renderer: layers between the ink")
struct RaisedLayerRenderTests {
    private let blank = Paper.drawn(.blank)
    private let picture = Layer(
        id: LayerID(), transform: .placing(sourceWidth: 100, sourceHeight: 100, at: (100, 100), scale: 1),
        payload: .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: PixelSize(width: 40, height: 40))), raised: 20
    )

    private func page(_ kind: PenKind = .ball) -> Ink {
        Ink(strokes: [(130.0, 10), (170.0, 30)].map { y, time in
            TestInk.stroke([CGPoint(x: 50, y: y), CGPoint(x: 150, y: y), CGPoint(x: 250, y: y)], width: 6, kind: kind).renewed(at: Int64(time))
        })
    }

    private enum Look: Equatable { case paper, ink, picture, other }
    private func look(_ image: CGImage, _ x: Double, _ y: Double, scale: Double) -> Look {
        let p = pixel(image, x: Int(x * scale), y: Int(y * scale))
        return switch (p.r, p.g, p.b) {
        case (250..., 250..., 250...): .paper
        case (..<60, ..<60, ..<60): .ink
        case (200..., 50..<110, 20..<90): .picture
        default: .other
        }
    }

    private func expectOrder(_ image: CGImage, scale: Double, _ where: String) {
        #expect(look(image, 70, 130, scale: scale) == .ink, "\(`where`): the older line, beside the picture")
        #expect(look(image, 150, 130, scale: scale) == .picture, "\(`where`): the picture covers the older line")
        #expect(look(image, 150, 170, scale: scale) == .ink, "\(`where`): the newer line is on the picture")
        #expect(look(image, 150, 150, scale: scale) == .picture, "\(`where`)")
        #expect(look(image, 300, 300, scale: scale) == .paper, "\(`where`)")
    }

    @Test("A thumbnail, a picture of the page and of part of it, and a PDF all draw a layer between the ink older and newer than it")
    func everyPictureKeepsTheOrder() async throws {
        let renderer = Renderer(assets: try RedPicture()), letter = PageGeometry.letter
        let key = ThumbnailKey(page: PageID(), version: 1, appearance: .light)
        let thumbnail = try #require(await renderer.thumbnail(key, geometry: letter, paper: blank, layers: [picture], ink: page()))
        expectOrder(thumbnail, scale: Double(thumbnail.height) / letter.height, "thumbnail")

        let flat = try redrawn(png: try #require(await renderer.flattened(geometry: letter, paper: blank, layers: [picture], ink: page(), as: "public.png" as CFString)))
        expectOrder(flat, scale: Double(flat.height) / letter.height, "flattened")

        let region = PageRect(x: 50, y: 50, width: 300, height: 300)
        let part = try redrawn(png: try #require(await renderer.snapshot(
            geometry: letter, paper: blank, layers: [picture], ink: page(), region: region, width: 600, height: 600)))
        #expect(look(part, 100, 80, scale: 2) == .picture)
        #expect(look(part, 100, 120, scale: 2) == .ink)
        #expect(look(part, 20, 80, scale: 2) == .ink)

        let pdf = try #require(await renderer.pdf(pageCount: 1) { _ in (letter, self.blank, [self.picture], self.page(), .none) })
        let document = try #require(CGDataProvider(data: pdf as CFData).flatMap(CGPDFDocument.init))
        expectOrder(try rasterized(try #require(document.page(at: 1)), scale: 2), scale: 2, "PDF")
    }

    @Test("A composite keeps what is beneath the ink in its picture and gives a raised layer one of its own, where it lies")
    func theCompositeParts() async throws {
        let renderer = Renderer(assets: try RedPicture())
        let below = picture.copied().withRaised(nil).moved(by: .translation(x: 200, y: 200))!
        let composite = try #require(await renderer.composite(geometry: .letter, paper: blank, layers: [below, picture], scale: 2, appearance: .light))
        #expect(look(composite.image, 350, 350, scale: 2) == .picture)
        #expect(look(composite.image, 150, 150, scale: 2) == .paper, "the raised one is not in it")
        let raised = try #require(composite.raised.first)
        #expect(composite.raised.count == 1 && raised.raised == 20)
        #expect(raised.rect.x <= 100 && raised.rect.x > 90 && raised.rect.x + raised.rect.width >= 200 && raised.rect.width < 120)
        #expect(raised.image.width == Int(raised.rect.width * 2), "at the composite's own scale")
        #expect(look(raised.image, 150 - raised.rect.x, 150 - raised.rect.y, scale: 2) == .picture)
        #expect(pixel(raised.image, x: 0, y: 0).a == 0, "on nothing")
        #expect(composite.base == composite)

        let plain = try #require(await renderer.composite(geometry: .letter, paper: blank, layers: [below], scale: 2, appearance: .light))
        #expect(plain.raised.isEmpty, "a page with nothing raised is one picture")
    }

    @Test("Layers raised together are one picture, and one all off the page still has its place")
    func groupsShareAPicture() async throws {
        let renderer = Renderer(assets: try RedPicture())
        let beside = picture.copied().moved(by: .translation(x: 150, y: 0))!
        let gone = picture.copied().moved(by: .translation(x: -900, y: 0))!.withRaised(40)
        let composite = try #require(await renderer.composite(geometry: .letter, paper: blank, layers: [picture, beside, gone], scale: 1, appearance: .light))
        #expect(composite.raised.map(\.raised) == [20, 40])
        #expect(composite.raised[0].rect.width > 250)
        #expect(pixel(composite.raised[1].image, x: 0, y: 0).a == 0)
    }

    @Test("A detail has the raised layers again at its own scale, no wider than the view, and none where the view has none")
    func theDetailParts() async throws {
        let renderer = Renderer(assets: try RedPicture())
        let view = PageView(rect: PageRect(x: 120, y: 120, width: 100, height: 60), scale: 8)
        let detail = try #require(await renderer.detail(geometry: .letter, paper: blank, layers: [picture], view: view, appearance: .light))
        #expect(look(detail.image, 10, 10, scale: 8) == .paper)
        let raised = try #require(detail.raised.first)
        #expect(raised.raised == 20)
        #expect(raised.rect.x == 120 && raised.rect.y == 120 && raised.rect.height == 60 && raised.rect.width < 90)
        #expect(raised.image.height == 480)
        #expect(look(raised.image, 10, 10, scale: 8) == .picture)

        let away = PageView(rect: PageRect(x: 300, y: 300, width: 100, height: 60), scale: 8)
        let empty = try #require(await renderer.detail(geometry: .letter, paper: blank, layers: [picture], view: away, appearance: .light))
        #expect(empty.raised.isEmpty)
    }

    @Test("The preview of a moving raised image has only the layers raised with it on either side")
    func thePreviewKeepsToItsGroup() async throws {
        let renderer = Renderer(assets: try RedPicture())
        let ground = picture.copied().withRaised(nil), other = picture.copied().withRaised(40)
        let alone = try #require(await renderer.movingLayers(
            [picture.id], geometry: .letter, paper: blank, layers: [ground, picture, other], scale: 1, appearance: .light, notes: 1)?.only)
        #expect(alone.raised == 20 && alone.below == nil && alone.above == nil)

        let under = picture.copied(), over = picture.copied()
        let among = try #require(await renderer.movingLayers(
            [picture.id], geometry: .letter, paper: blank, layers: [ground, under, picture, over, other], scale: 1, appearance: .light, notes: 1)?.only)
        let below = try #require(among.below), above = try #require(among.above)
        #expect(pixel(below, x: 5, y: 5).a == 0 && look(below, 150, 150, scale: 1) == .picture, "on nothing: the paper is not in it")
        #expect(pixel(above, x: 5, y: 5).a == 0 && look(above, 150, 150, scale: 1) == .picture)

        let beneath = try #require(await renderer.movingLayers(
            [ground.id], geometry: .letter, paper: blank, layers: [ground, picture], scale: 1, appearance: .light, notes: 1)?.only)
        #expect(beneath.raised == nil && beneath.above == nil)
        #expect(look(try #require(beneath.below), 150, 150, scale: 1) == .paper, "a raised layer is not above it in the page's picture")
    }

    @Test("Layers moving together are one image a picture, all they reach, with nothing else in it")
    func aSelectionMovesAsOneImageAPicture() async throws {
        let renderer = Renderer(assets: try RedPicture())
        let left = picture.copied().withRaised(nil), right = picture.copied().withRaised(nil).moved(by: .translation(x: 150, y: 0))!
        let still = picture.copied().withRaised(nil).moved(by: .translation(x: 0, y: 300))!
        let parts = try #require(await renderer.movingLayers(
            [left.id, right.id, picture.id], geometry: .letter, paper: blank, layers: [left, still, right, picture], scale: 1, appearance: .light, notes: 1))
        #expect(parts.map(\.raised) == [nil, 20])
        let both = parts[0]
        #expect(both.rest.tx <= 100 && both.rest.a >= 250 && both.rest.a < 270, "off to both edges")
        #expect(look(both.image, 150 - both.rest.tx, 150 - both.rest.ty, scale: 1) == .picture)
        #expect(pixel(both.image, x: Int(225 - both.rest.tx), y: 50).a == 0, "on nothing between them")
        let below = try #require(both.below)
        #expect(look(below, 150, 150, scale: 1) == .paper && look(below, 150, 450, scale: 1) == .picture)
        #expect(parts[1].rest == picture.placement && parts[1].below == nil && parts[1].above == nil, "an image alone is itself")
        #expect(await renderer.movingLayers([], geometry: .letter, paper: blank, layers: [picture], scale: 1, appearance: .light, notes: 1)?.isEmpty == true)
    }

    @Test("Highlights beneath a raised layer are hidden by it, and those above it show on it")
    func highlightsKeepTheOrder() async throws {
        let renderer = Renderer(assets: try RedPicture()), letter = PageGeometry.letter
        let flat = try redrawn(png: try #require(await renderer.flattened(
            geometry: letter, paper: blank, layers: [picture], ink: page(.highlighter), as: "public.png" as CFString)))
        let scale = Double(flat.height) / letter.height
        #expect(look(flat, 150, 130, scale: scale) == .picture)
        #expect(look(flat, 150, 170, scale: scale) != .picture, "translucent over the picture")
        let onPaper = pixel(flat, x: Int(70 * scale), y: Int(130 * scale)), newer = pixel(flat, x: Int(70 * scale), y: Int(170 * scale))
        #expect(onPaper == newer, "each at the highlighter's one opacity")
        #expect(onPaper.r < 250)
    }
}

private extension Array {
    var only: Element? { count == 1 ? self[0] : nil }
}
