import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel

extension Notebook {
    // MARK: Paste

    /// Where a paste puts something `width` by `height` on a page: centred on
    /// `point`, then moved inside the page along an edge it fits, and centred
    /// on the page along an edge it is too big for. A placement the contract
    /// names (*Paste places what the pasteboard holds*), not a repair: the
    /// point is the middle of what is on screen, and the page is where a
    /// paste goes.
    package static func pasteOrigin(width: Double, height: Double, centredOn point: PagePoint, in geometry: PageGeometry) -> PagePoint {
        func along(_ centre: Double, size: Double, from low: Double, to high: Double) -> Double {
            guard size <= high - low else { return (low + high - size) / 2 }
            return min(max(centre - size / 2, low), high - size)
        }
        let page = geometry.rect
        return PagePoint(
            x: along(point.x, size: width, from: page.minX, to: page.maxX),
            y: along(point.y, size: height, from: page.minY, to: page.maxY)
        )
    }

    /// The middle of a clear place on a page for something `width` by
    /// `height`, `gap` from everything in `taken` and from the page's edges:
    /// under all of it, from its left edge, as the next thing written would
    /// be; or, with no room there, the first place from the top that is clear;
    /// or, with none, the one that covers the least. Nil on a page with
    /// nothing on it, where anywhere is clear, and for something the page is
    /// too small for.
    package static func clearPlace(width: Double, height: Double, in geometry: PageGeometry, avoiding taken: [PageRect], gap: Double = 18) -> PagePoint? {
        let furthest = (x: geometry.width - gap - width, y: geometry.height - gap - height)
        guard let first = taken.first, furthest.x >= gap, furthest.y >= gap else { return nil }
        func middle(_ x: Double, _ y: Double) -> PagePoint { PagePoint(x: x + width / 2, y: y + height / 2) }
        let left = taken.reduce(first.x) { min($0, $1.x) }
        let foot = taken.reduce(first.y) { max($0, $1.y + $1.height) }
        // A mark in the margin does not set where the writing starts.
        let x = left > gap && left < furthest.x ? left : furthest.x / 2 + gap / 2
        if foot + gap <= furthest.y { return middle(x, max(gap, foot + gap)) }

        // The page in squares, each counted taken when a rect or its gap
        // reaches it, and summed from the corner, so a place is asked about
        // in one step however much is written on the page.
        let cell = 12.0
        let columns = Int((geometry.width / cell).rounded(.up)), rows = Int((geometry.height / cell).rounded(.up))
        func cells(_ from: Double, _ to: Double, of count: Int) -> Range<Int> {
            let low = min(max(0, Int((from / cell).rounded(.down))), count)
            return low..<min(max(low, Int((to / cell).rounded(.up))), count)
        }
        var sums = [Int](repeating: 0, count: (columns + 1) * (rows + 1))
        func at(_ column: Int, _ row: Int) -> Int { row * (columns + 1) + column }
        for rect in taken {
            for row in cells(rect.y - gap, rect.y + rect.height + gap, of: rows) {
                for column in cells(rect.x - gap, rect.x + rect.width + gap, of: columns) { sums[at(column + 1, row + 1)] = 1 }
            }
        }
        for row in 1...rows {
            for column in 1...columns {
                sums[at(column, row)] += sums[at(column - 1, row)] + sums[at(column, row - 1)] - sums[at(column - 1, row - 1)]
            }
        }
        var best: (covered: Int, place: PagePoint)?
        for y in stride(from: gap, through: furthest.y, by: cell) {
            for x in stride(from: gap, through: furthest.x, by: cell) {
                let across = cells(x, x + width, of: columns), down = cells(y, y + height, of: rows)
                let covered = sums[at(across.upperBound, down.upperBound)] - sums[at(across.lowerBound, down.upperBound)]
                    - sums[at(across.upperBound, down.lowerBound)] + sums[at(across.lowerBound, down.lowerBound)]
                if covered == 0 { return middle(x, y) }
                if best.map({ covered < $0.covered }) ?? true { best = (covered, middle(x, y)) }
            }
        }
        return best?.place
    }

    /// Strokes from the pasteboard onto `page`, above everything on it, as
    /// one step: each a new stroke with a new identity, the whole moved so
    /// its ink is centred on `point` (`pasteOrigin`). The copy belongs to no page, so
    /// nothing it carries names a stroke the notebook holds. Pushed to the
    /// canvas as a restore, the shape a gesture's edit takes. Refused when
    /// the page is not ready, a text box is open on it, or the copy has no
    /// ink left to show.
    package func pasteStrokes(_ copied: Ink, on page: PageID, centredOn point: PagePoint) throws(FormatFault) {
        try requireWriting()
        guard case .ready(var content) = states[page], let record = index.record(of: page) else {
            throw .invalidWrite("page \(page) is not ready")
        }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let bounds = copied.bounds
        guard !copied.isEmpty, !bounds.isNull else { throw .invalidWrite("the copied strokes have no ink") }
        let origin = Self.pasteOrigin(width: Double(bounds.width), height: Double(bounds.height), centredOn: point, in: record.geometry)
        let move = CGAffineTransform(translationX: origin.x - Double(bounds.minX), y: origin.y - Double(bounds.minY))
        let pasted = copied.strokes.map { stroke -> InkStroke in
            // A move within one page edge, or one board's, always fits the
            // transform's whole numbers.
            guard let moved = stroke.transformed(by: move) else {
                TNPrecondition.fail("a pasted stroke moved by \(move) has no transform")
            }
            return moved
        }
        guard canHold(pasted, on: page) else { throw .invalidWrite("the copied strokes go past the edge of the board") }
        let captured = content.revision
        let added = PageStack.adding(Ink(strokes: pasted), [], to: content.ink, content.layers)
        let ink = added.ink.settling(added.strokes, on: content.layers)
        restore(ink, on: page, in: &content)
        content.setInk(ink)
        recordEdit(on: page, from: captured, to: content.revision)
        states[page] = .ready(content)
        bumpContentVersion(of: page)
        markDirty()
    }

    /// Text from the pasteboard onto `page` as a text box, as one step: the
    /// words with their ends trimmed, in `style`, as wide as a new box and
    /// as tall as the words set at that width, centred on `point`
    /// (`pasteOrigin`). Refused, with nothing inserted, when nothing is left
    /// after the trim, and as any insert is refused (`insertLayer`).
    package func pasteText(_ string: String, style: TextStyle, alignment: TextAlignment, on page: PageID, centredOn point: PagePoint) throws(FormatFault) {
        try requireWriting()
        try requireTyping(on: page)
        guard let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not in the notebook") }
        let words = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { throw .invalidWrite("the text to paste is empty") }
        let runs = [TextRun(string: words, style: style)]
        let width = TextLayer.newBox.width
        let height = max(Double(TextTypesetting.size(of: runs, width: CGFloat(width)).height), TextTypesetting.lineHeight(of: style))
        let origin = Self.pasteOrigin(width: width, height: height, centredOn: point, in: record.geometry)
        let box = PageRect(x: origin.x, y: origin.y, width: width, height: height)
        let layer = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: box, runs: runs, alignment: alignment)))
        try insertLayer(layer, on: page)
    }
}

extension Notebook {
    /// A selection copied in TuberNotes, strokes and layers together, onto
    /// `page` as one step: each stroke and layer under a new identity, the
    /// whole moved so it is centred on `point` (`pasteOrigin`). A layer
    /// copied from this notebook names the asset it named, which is never
    /// rewritten; one from another notebook has its asset's bytes written
    /// here first, under a new identity, from `assets`, keyed by the file
    /// name the copy named. Strokes are pushed as a restore and layers by
    /// their composite. Refused, with nothing written that a layer names,
    /// when the page is not ready, a text box is open on it, a layer is
    /// invalid or an asset is missing. Answers what it is on the page.
    @discardableResult
    package func pasteSelection(
        _ copied: Ink, layers copiedLayers: [Layer], assets: [String: Data], from source: NotebookID,
        on page: PageID, centredOn point: PagePoint, canCommit: @MainActor () -> Bool
    ) async throws(FormatFault) -> CanvasSelection {
        try requireWriting()
        guard case .ready(let before) = states[page], let record = index.record(of: page) else {
            throw .invalidWrite("page \(page) is not ready")
        }
        guard before.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let bounds = ElementDrawing.box(round: copied, copiedLayers)
        guard !bounds.isNull else { throw .invalidWrite("the copy has nothing to show") }
        let origin = Self.pasteOrigin(width: Double(bounds.width), height: Double(bounds.height), centredOn: point, in: record.geometry)
        let shift = CGAffineTransform(translationX: origin.x - Double(bounds.minX), y: origin.y - Double(bounds.minY))
        // What is on a copied note is put where the note's copy is, below.
        let loose = try copied.strokes.filter { $0.hold == nil }.map { stroke throws(FormatFault) -> InkStroke in
            guard let moved = stroke.transformed(by: shift) else { throw .invalidWrite("a copied stroke cannot be moved there") }
            return moved
        }
        guard canHold(loose, on: page) else { throw .invalidWrite("the copy goes past the edge of the board") }
        var layers: [Layer] = []
        var writes: [(Data, AssetRef)] = []
        var copiedAssets: [AssetRef: AssetRef] = [:]
        var copies: [LayerID: Layer] = [:]
        for layer in copiedLayers {
            var payload = layer.copied().payload
            if let asset = layer.payload.asset, source != notebookID {
                guard let bytes = assets[asset.fileName] else { throw .invalidWrite("the copy is missing the picture \(asset.fileName)") }
                let fresh = copiedAssets[asset] ?? AssetRef(id: AssetID(), format: asset.format)
                if copiedAssets.updateValue(fresh, forKey: asset) == nil { writes.append((bytes, fresh)) }
                payload = payload.naming(fresh)
            }
            if source != notebookID, case .link(let link) = payload, case .internalPage(let pageID) = link.target {
                payload = .link(LinkLayer(rect: link.rect, target: .externalPage(notebook: source, page: pageID)))
            }
            guard let moved = Layer(id: LayerID(), transform: layer.transform, payload: payload, raised: layer.raised).moved(by: PageSpaceTransform(shift)) else {
                throw .invalidWrite("a copied layer cannot be placed there")
            }
            layers.append(moved)
            copies[layer.id] = moved
        }
        layers = layers.map { $0.joined(to: copies.mapValues(\.id)) }
        let strokes = loose + Ink(strokes: copied.strokes.filter { $0.hold != nil }).copied(from: copiedLayers, onto: layers).strokes
        try requirePlace(for: layers, on: page)
        for (bytes, ref) in writes { try await writeAsset(bytes, ref) }
        try requireWriting()
        guard canCommit() else { throw .invalidWrite("the page is busy") }
        guard case .ready(var content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let captured = content.revision
        let added = PageStack.adding(Ink(strokes: strokes), layers, to: content.ink, content.layers)
        if !strokes.isEmpty {
            let ink = added.ink.settling(added.strokes, on: added.layers.filter { layer in !layers.contains { $0.id == layer.id } })
            restore(ink, on: page, in: &content)
            content.setInk(ink)
        }
        content.restack(added.layers)
        recordEdit(on: page, from: captured, to: content.revision)
        states[page] = .ready(content)
        bumpContentVersion(of: page)
        markDirty()
        if !layers.isEmpty { rerenderComposite(of: page) }
        // One thing with nothing loose beside it is that thing, as a tap has it.
        return loose.isEmpty && layers.count == 1 ? .layer(layers[0].id) : .region(added.strokes, layers.map(\.id))
    }
}
