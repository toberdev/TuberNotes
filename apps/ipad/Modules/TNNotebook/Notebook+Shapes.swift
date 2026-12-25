import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel

/// Shapes and arrows (`Docs/Contract.md`, *A shape is a thing with words in it*
/// and *An arrow stays on what it points at*). Every edit of a page's layers
/// ends in `commitLayerEdit`, which puts the arrows' ends where their shapes
/// are.
extension Notebook {
    /// A new shape above everything on `page`, about `point`, or in the clear
    /// place nearest the middle of `shown`, the part of the page on the screen.
    package func addShape(_ form: ShapeForm, _ look: ShapeLook, on page: PageID, at point: PagePoint? = nil, shown: PageRect?) throws(FormatFault) -> LayerID {
        let size = form.size, shape = ShapeLayer(width: size.width, height: size.height, form: form, fill: look.fill, border: look.border, line: look.line)
        return try add(on: page, width: shape.width, height: shape.height, at: point, shown: shown) { rect, _ in
            Layer(id: LayerID(), transform: .unitSquare(to: rect), payload: .shape(shape), raised: 0)
        }
    }

    /// A new arrow with nothing at either end, placed the same way.
    package func addArrow(_ look: ArrowLook, on page: PageID, at point: PagePoint? = nil, shown: PageRect?) throws(FormatFault) -> LayerID {
        try add(on: page, width: ArrowLayer.newLength, height: 24, at: point, shown: shown) { rect, scale in
            let y = rect.y + rect.height / 2, arrow = ArrowLayer(
                from: ArrowEnd(at: PagePoint(x: rect.x, y: y)), to: ArrowEnd(at: PagePoint(x: rect.x + rect.width, y: y)), look, scale: scale
            )
            return Layer(id: LayerID(), transform: .identity, payload: .arrow(arrow), raised: 0)
        }
    }

    private func add(
        on page: PageID, width: Double, height: Double, at point: PagePoint?, shown: PageRect?, _ make: (PageRect, Double) -> Layer
    ) throws(FormatFault) -> LayerID {
        try requireWriting()
        guard case .ready(var content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        // A board has no size of its own, so there it is as large on the
        // screen as it is on a page.
        let scale = record.geometry.isBoard ? 1 / camera(of: page).zoom : 1
        let origin = placeForNew(width: width * scale, height: height * scale, on: record, holding: content, at: point, shown: shown)
        let layer = make(PageRect(x: origin.x, y: origin.y, width: width * scale, height: height * scale), scale)
        do { _ = try layer.validated() } catch { throw .invalidWrite("the shape is invalid: \(error)") }
        try requirePlace(for: [layer], on: page)
        content.addOnTop(layer)
        commitLayerEdit(content, on: page)
        return layer.id
    }

    /// An arrow as a hand drew it, or one end of one where a hand let it go.
    /// Nil when the page cannot take it.
    package func draw(_ drawing: ArrowDrawing, on page: PageID) -> LayerID? {
        guard !isReading, case .ready(var content) = states[page], content.textEditing == nil else { return nil }
        let layer: Layer
        switch drawing {
        case .new(let arrow):
            layer = Layer(id: LayerID(), transform: .identity, payload: .arrow(arrow), raised: 0)
        case .end(let id, let which, let end):
            guard let held = content.layers.first(where: { $0.id == id }), !held.locked, let arrow = held.arrow else { return nil }
            layer = held.with(arrow.with(end, at: which))
        }
        guard (try? layer.validated()) != nil, canHold([], [layer], on: page) else { return nil }
        if let position = content.layers.firstIndex(where: { $0.id == layer.id }) {
            content.replaceLayer(at: position, with: layer)
        } else {
            content.addOnTop(layer)
        }
        commitLayerEdit(content, on: page)
        return layer.id
    }

    /// The fill, the border or the arrow's way, from the card. One step each.
    @discardableResult
    package func restyle(_ layerID: LayerID, on page: PageID, _ change: ShapeChange) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page], content.textEditing == nil else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        let layer = content.layers[position]
        guard !layer.locked else { return .refused(reason: "layer \(layerID) is locked") }
        guard let next = layer.changed(change) else { return .refused(reason: "layer \(layerID) has no such style") }
        content.replaceLayer(at: position, with: next)
        commitLayerEdit(content, on: page)
        return .accepted
    }
}
