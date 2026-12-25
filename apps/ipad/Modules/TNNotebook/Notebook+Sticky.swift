import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender

/// Sticky notes (`Docs/Contract.md`, *A sticky note holds what is written on
/// it*).
extension Notebook {
    /// A new note in `color`, above everything on `page`: in the clear place
    /// nearest the middle of `shown`, the part of the page on the screen, or
    /// in the middle of it when nothing there is clear.
    package func addSticky(_ color: RGBA8, on page: PageID, at point: PagePoint? = nil, shown: PageRect?) throws(FormatFault) -> LayerID {
        try requireWriting()
        guard case .ready(var content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let note = StickyNote.new(color)
        // A board has no size of its own, so there it is as large on the
        // screen as it is on a page.
        let scale = record.geometry.isBoard ? 1 / camera(of: page).zoom : 1
        let width = note.width * scale, height = note.height * scale
        let origin = placeForNew(width: width, height: height, on: record, holding: content, at: point, shown: shown)
        let layer = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: origin.x, y: origin.y, width: width, height: height)), payload: .sticky(note), raised: 0
        )
        do { _ = try layer.validated() } catch { throw .invalidWrite("the note is invalid: \(error)") }
        try requirePlace(for: [layer], on: page)
        content.addOnTop(layer)
        commitLayerEdit(content, on: page)
        return layer.id
    }

    /// The corner of the place in `room` for something `width` by `height`
    /// that is `gap` from everything in `taken` and nearest `middle`. Nil when
    /// there is none.
    static func nearestClear(
        width: Double, height: Double, to middle: PagePoint, in room: CGRect, avoiding taken: [PageRect], gap: Double
    ) -> PagePoint? {
        guard !room.isNull, Double(room.width) >= width, Double(room.height) >= height else { return nil }
        let near = taken.filter { $0.x < room.maxX && $0.x + $0.width > room.minX && $0.y < room.maxY && $0.y + $0.height > room.minY }
        let step = max(Double(room.width), Double(room.height)) / 48
        let aim = (x: middle.x - width / 2, y: middle.y - height / 2)
        // Every place a step apart, the aim itself among them.
        func steps(_ aim: Double, _ low: Double, _ high: Double) -> [Double] {
            let first = min(max(aim, low), high)
            return Array(stride(from: first, through: low, by: -step)) + stride(from: first + step, through: high, by: step)
        }
        var places: [(x: Double, y: Double, far: Double)] = []
        for y in steps(aim.y, room.minY, Double(room.maxY) - height) {
            for x in steps(aim.x, room.minX, Double(room.maxX) - width) { places.append((x, y, hypot(x - aim.x, y - aim.y))) }
        }
        places.sort { $0.far < $1.far }
        let place = places.first { place in
            !near.contains { rect in
                rect.x < place.x + width + gap && rect.x + rect.width + gap > place.x && rect.y < place.y + height + gap && rect.y + rect.height + gap > place.y
            }
        }
        return place.map { PagePoint(x: $0.x, y: $0.y) }
    }

    /// Folds a note up with what is on it, or opens it, as one step. A locked
    /// note stays as it is, but for one that is folded, which opens.
    @discardableResult
    package func foldSticky(_ layerID: LayerID, on page: PageID, _ isFolded: Bool) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page], content.textEditing == nil else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        guard !isFolded || !content.layers[position].locked else { return .refused(reason: "layer \(layerID) is locked") }
        guard let folded = content.layers[position].folded(isFolded, content.ink) else { return .refused(reason: "layer \(layerID) is no note to fold") }
        content.replaceLayer(at: position, with: folded.layer)
        if folded.ink != content.ink { content.setInk(folded.ink) }
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// The note where its frame was pulled to, its words set to its new
    /// width, and as tall as they need at the least.
    func pulled(_ note: Layer, to placement: PageSpaceTransform) -> Layer? {
        guard let next = note.stretched(to: placement), let sticky = next.sticky else { return nil }
        guard let text = sticky.text, sticky.width != note.sticky?.width || sticky.height != note.sticky?.height else { return next }
        return Self.fitting(next, text)
    }

    /// The open session's note, its shape or its cell's row, `distance` taller: its words have no room left.
    func grow(_ position: Int, in content: PageContent, on page: PageID, by distance: Double) {
        guard distance > 0 else { return }
        var content = content
        if let shape = content.layers[position].shape {
            let height = min(shape.height + distance, ShapeLayer.sides.upperBound)
            let taller = CGAffineTransform(scaleX: 1, y: height / shape.height).concatenating(content.layers[position].transform.affine)
            content.replaceLayer(at: position, with: content.layers[position].with(shape.with(height: height), at: PageSpaceTransform(taller)))
            commitLayerEdit(content, on: page, recording: false)
            return
        }
        if let table = content.layers[position].table {
            guard let cell = content.textEditing?.cell, let at = table.index(of: cell.row) else { return }
            var rows = table.rows
            rows[at] = rows[at].with(height: min(rows[at].height + distance, TableLayer.heights.upperBound))
            content.replaceLayer(at: position, with: content.layers[position].with(table.with(rows: rows)))
            commitLayerEdit(content, on: page, recording: false)
            return
        }
        guard let note = content.layers[position].sticky else { return }
        let height = min(note.height + distance, StickyNote.sides.upperBound)
        content.replaceLayer(at: position, with: content.layers[position].with(paper: note.width, height, text: note.text))
        commitLayerEdit(content, on: page, recording: false)
    }

    /// The note with `text` on it, and taller if it has no room for that.
    static func fitting(_ note: Layer, _ text: TextLayer) -> Layer? {
        guard let sticky = note.sticky else { return nil }
        let set = fitted(text.with(rect: StickyNote.column(on: sticky.width)))
        let height = min(max(sticky.height, set.rect.height + 2 * StickyNote.margin), StickyNote.sides.upperBound)
        return try? note.with(paper: sticky.width, height, text: set).validated()
    }

    /// `layer` with `text` in place of the words typed on it, and as tall as
    /// they come to.
    static func retyped(_ layer: Layer, _ text: TextLayer) -> Layer? {
        let typed = layer.sticky != nil ? fitting(layer, text) : layer.typing(layer.payload.kind == .text && text.mode != .page ? fitted(text) : text)
        return try? typed?.validated()
    }
}
