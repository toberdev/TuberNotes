import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel

/// Tables (`Docs/Contract.md`, *A table holds what is in its cells*).
extension Notebook {
    /// A new table with nothing in it, above everything on `page`: in the clear
    /// place nearest the middle of `shown`, the part of the page on the screen.
    package func addTable(rows: Int, columns: Int, on page: PageID, at point: PagePoint? = nil, shown: PageRect?) throws(FormatFault) -> LayerID {
        try requireWriting()
        guard (1...TableLayer.mostRows).contains(rows), (1...TableLayer.mostColumns).contains(columns) else {
            throw .invalidWrite("a table of \(rows) rows and \(columns) columns")
        }
        guard case .ready(var content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let isBoard = record.geometry.isBoard, scale = isBoard ? 1 / camera(of: page).zoom : 1
        let room = isBoard ? TableLayer.columnWidth * Double(columns) : record.geometry.width - 2 * TableLook.pageMargin
        let table = TableLayer.new(rows: rows, columns: columns, room: room)
        let origin = placeForNew(width: table.width * scale, height: table.height * scale, on: record, holding: content, at: point, shown: shown)
        let layer = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: scale, b: 0, c: 0, d: scale, tx: origin.x, ty: origin.y), payload: .table(table), raised: 0
        )
        do { _ = try layer.validated() } catch { throw .invalidWrite("the table is invalid: \(error)") }
        try requirePlace(for: [layer], on: page)
        content.addOnTop(layer)
        commitLayerEdit(content, on: page)
        return layer.id
    }

    /// One change of a table's rows or columns, with what is in them, as one
    /// step.
    @discardableResult
    package func editTable(_ layerID: LayerID, on page: PageID, _ edit: TableEdit) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page], content.textEditing == nil, let geometry = index.record(of: page)?.geometry else {
            return .refused(reason: "page is not ready")
        }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        guard let edited = content.layers[position].edited(edit, content.ink, on: geometry) else {
            return .refused(reason: "table \(layerID) is locked, or that changes nothing of it")
        }
        if edited.ink != content.ink { content.setInk(edited.ink) }
        if let layer = edited.layer {
            guard canHold([], [layer], on: page) else { return .refused(reason: "table \(layerID) would leave the board") }
            content.replaceLayer(at: position, with: layer)
        } else {
            content.removeLayer(at: position)
        }
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// The rows `written` came to the foot of made taller, as part of the edit
    /// that wrote it. Answers whether any was.
    @discardableResult
    package func makeRoom(for written: Set<StrokeID>, in layerID: LayerID, on page: PageID) -> Bool {
        guard !isReading, case .ready(var content) = states[page], content.textEditing == nil,
              let position = content.layers.firstIndex(where: { $0.id == layerID }),
              let taller = content.layers[position].makingRoom(for: written, content.ink) else { return false }
        let was = content.revision
        content.replaceLayer(at: position, with: taller)
        commitLayerEdit(content, on: page, recording: false)
        guard let now = states[page]?.content?.revision else { return true }
        if !history.extend(page, from: was, to: now) { recordEdit(on: page, from: was, to: now) }
        return true
    }
}
