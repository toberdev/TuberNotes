import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// Flashcards: a selection, or a strip of tape and what is round it, on its
/// way to being one. The page is only read.
extension EditorViewModel {
    /// Make a card, asked of the chrome and not of the selection's own menu.
    package func makeCardOfSelection() { binding.surface.requestCard(on: currentPageID) }

    package func duplicateSelection() { binding.surface.requestDuplicate(on: currentPageID) }

    func draftCard(_ selection: CanvasSelection, on page: PageID) {
        // What a strip hides can be on another ply than it is.
        guard let content = notebook.state(of: page)?.content?.revision.read else { return }
        let ids = Set(selection.layerIDs), chosen = content.layers.filter { ids.contains($0.id) && $0.payload.kind != .note }
        let ink = content.ink.taken(by: selection)
        guard ink.isEmpty, !chosen.isEmpty, chosen.allSatisfy({ $0.tape != nil }) else {
            propose(cardOf: ink, chosen, on: page)
            return
        }
        let round = CardDraft.round(chosen, content.ink, content.layers)
        guard hidesNothing(chosen, round.ink, round.layers), let record = notebook.index.record(of: page), record.paper.asset != nil else {
            propose(cardOf: round.ink, round.layers, on: page)
            return
        }
        // Print under the tape is the paper's, which no card can take off the
        // page: a picture of it can be.
        let version = notebook.pageIDs
        Task {
            let print = await picture(ofPrintUnder: chosen, on: record.paper, geometry: record.geometry)
            guard !notebook.isClosed, notebook.pageIDs == version else { return }
            propose(cardOf: round.ink, (print?.layers ?? []) + round.layers, on: page, files: print?.files ?? [:])
        }
    }

    private func propose(cardOf ink: Ink, _ layers: [Layer], on page: PageID, files: [AssetRef: Data] = [:]) {
        guard let drawing = ElementDrawing(ink, layers, from: notebook.notebookID, scale: notebook.scaleOfElement(from: page)),
              let draft = CardDraft(drawing, from: notebook.notebookID, page: page, files: files)
        else {
            lastContentError = .invalidWrite("that can't be made into a card")
            return
        }
        cardDraft = draft
    }

    /// Whether nothing drawn or put on the page is under any of `strips`.
    private func hidesNothing(_ strips: [Layer], _ ink: Ink, _ layers: [Layer]) -> Bool {
        let own = Set(strips.map(\.id)), boxes = strips.map { ElementDrawing.box(round: Ink(), [$0]).insetBy(dx: 1, dy: 1) }
        func isUnder(_ box: CGRect) -> Bool { boxes.contains { $0.intersects(box) } }
        return !ink.strokes.contains { isUnder($0.bounds) }
            && !layers.contains { !own.contains($0.id) && isUnder(ElementDrawing.box(round: Ink(), [$0])) }
    }

    /// The part of the paper round `strips` as a photo, and over it the part
    /// they hide, which is the answer: one picture, seen twice.
    private func picture(ofPrintUnder strips: [Layer], on paper: Paper, geometry: PageGeometry) async -> (layers: [Layer], files: [AssetRef: Data])? {
        let hidden = strips.map { ElementDrawing.box(round: Ink(), [$0]) }.reduce(CGRect.null) { $0.union($1) }
        let page = CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height), room = max(hidden.height * 1.2, 28)
        let shown = hidden.insetBy(dx: -page.width, dy: -room).intersection(page), under = hidden.intersection(page)
        guard shown.width > 1, shown.height > 1, under.width > 1, under.height > 1 else { return nil }
        let scale = min(3, 2_400 / max(shown.width, shown.height))
        let size = PixelSize(width: Int((shown.width * scale).rounded()), height: Int((shown.height * scale).rounded()))
        guard let png = await notebook.renderer.snapshot(
            geometry: geometry, paper: paper, layers: [], ink: Ink(),
            region: PageRect(x: shown.minX, y: shown.minY, width: shown.width, height: shown.height), width: size.width, height: size.height
        ), let made = await Self.photo(png) else { return nil }
        let asset = AssetRef(id: AssetID(), format: .heic)
        let pixels = CGRect(
            x: (under.minX - shown.minX) / shown.width * CGFloat(made.size.width), y: (under.minY - shown.minY) / shown.height * CGFloat(made.size.height),
            width: under.width / shown.width * CGFloat(made.size.width), height: under.height / shown.height * CGFloat(made.size.height)
        ).integral.intersection(CGRect(x: 0, y: 0, width: made.size.width, height: made.size.height))
        let crop = ImageCrop(x: Int(pixels.minX), y: Int(pixels.minY), width: Int(pixels.width), height: Int(pixels.height), turns: 0)
        func layer(_ image: ImageLayer, _ at: CGRect) -> Layer {
            Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: at.minX, y: at.minY, width: at.width, height: at.height)), payload: .image(image))
        }
        return (
            [layer(ImageLayer(asset: asset, naturalSize: made.size), shown), layer(ImageLayer(asset: asset, naturalSize: made.size).with(crop: crop), under)],
            [asset: made.heic]
        )
    }

    @concurrent
    private nonisolated static func photo(_ png: Data) async -> ImageImport.Normalized? { ImageImport.normalize(png) }

    package func madeCard(near place: CGRect) { say(.madeCard, at: place) }

    #if DEBUG
    /// A card of all the ink on the page being read, or, with a strip of tape
    /// laid over the end of its first line, one of that strip.
    package func poseCard(underTape: Bool) {
        let page = currentPageID
        guard let content = notebook.state(of: page)?.content else { return }
        guard underTape, let lines = HandwrittenLines(content.ink.strokes.map(WritingMark.init)), let words = lines.lines.first?.words.sorted(by: { $0.box.minX < $1.box.minX }) else {
            draftCard(.region(Set(content.ink.strokes.map(\.id)), content.layers.map(\.id)), on: page)
            return
        }
        let box = words.suffix(max(words.count / 2, 1)).map(\.box).reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -6, dy: -5)
        let strip = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: box.minX, y: box.minY, width: box.width, height: box.height)),
            payload: .tape(TapeLayer(color: TapeLayer.papers[0].color))
        )
        try? notebook.insertLayer(strip, on: page)
        guard let now = notebook.state(of: page)?.content?.layers.last(where: { $0.tape != nil }) else { return }
        draftCard(.layer(now.id), on: page)
    }
    #endif
}
