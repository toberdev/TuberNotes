import Foundation
import TNCore
import TNFormat
import TNModel

extension Notebook {
    // MARK: The assistant's notes

    /// Several layers beneath the ink as one step: one entry from the page
    /// before the first to the page after the last, so one undo takes them
    /// all. What an answer's notes land by. Refused whole, and nothing
    /// inserted, when the page is not ready, a text box is open on it, or
    /// any layer is invalid.
    package func insertLayers(_ layers: [Layer], on page: PageID) throws(FormatFault) {
        try requireWriting()
        guard case .ready(var content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        guard !layers.isEmpty else { return }
        try requirePlace(for: layers, on: page)
        for layer in layers {
            do { _ = try layer.validated() } catch { throw .invalidWrite("layer invalid: \(error)") }
            content.addLayer(layer)
        }
        commitLayerEdit(content, on: page)
    }

    /// The notes in sight on `page`, bottom to top, or nil when it is not
    /// ready.
    package func notes(on page: PageID) -> [Layer]? {
        states[page]?.content.map { $0.revision.beside.layers(around: $0.layers).filter(\.isNote) }
    }

    /// Every note on `page` taken away, as one step, whichever ply it is on
    /// that is in sight and not locked. The count taken; none is no edit and
    /// records nothing.
    @discardableResult
    package func clearNotes(on page: PageID) -> Int {
        guard case .ready(var content) = states[page] else { return 0 }
        let before = content.everyLayer.count(where: \.isNote)
        guard before > 0, content.textEditing == nil else { return 0 }
        content.changeSeen { on in PlyContent(ink: on.ink, layers: on.layers.filter { !$0.isNote }) }
        let count = before - content.everyLayer.count(where: \.isNote)
        guard count > 0 else { return 0 }
        commitLayerEdit(content, on: page)
        return count
    }

    /// Notes made the person's: each a text box in `style` where its label
    /// was, in its place in the stack, sized to the text it now holds. One
    /// step for all of them, and the notes are gone. A text box is the
    /// person's like any, so it is no longer the assistant's and no longer
    /// violet. Refused whole when the page is not ready, a box is open, or
    /// any of them is not a note the page holds.
    package func keepNotes(_ layerIDs: [LayerID], on page: PageID, style: TextStyle) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard content.textEditing == nil else { return .refused(reason: "page \(page) has a text box open") }
        guard !layerIDs.isEmpty else { return .accepted }
        var kept: [LayerID: Layer] = [:]
        for layer in content.everyLayer {
            guard layerIDs.contains(layer.id), case .note(let note) = layer.payload else { continue }
            let runs = [TextRun(string: note.text, style: style)]
            let size = TextTypesetting.size(of: runs, width: CGFloat(NoteLayer.maximumWidth))
            let box = PageRect(x: note.rect.x, y: note.rect.y, width: Double(size.width) + Self.keptSlack, height: Double(size.height))
            let words = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(rect: box, runs: runs, alignment: .leading)), raised: layer.raised)
            do { kept[layer.id] = try words.validated() } catch { return .refused(reason: "\(error)") }
        }
        content.changeSeen { on in PlyContent(ink: on.ink, layers: on.layers.map { kept[$0.id] ?? $0 }) }
        let left = Set(content.everyLayer.map(\.id))
        if let missed = layerIDs.first(where: { kept[$0] == nil || left.contains($0) }) { return .refused(reason: "no note \(missed) on page \(page) to keep") }
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// One note kept, through the same step.
    package func keepNote(_ layerID: LayerID, on page: PageID, style: TextStyle) -> TransformOutcome {
        keepNotes([layerID], on: page, style: style)
    }

    /// A kept note's box is its text's width and this much more, so the text
    /// view, which wraps at the box's edge, does not wrap a line the renderer
    /// set on one.
    static let keptSlack: Double = 4

    /// How the screen draws every note: 1 shown, 0 hidden, between them
    /// dimmed. Every ready page is drawn again; a page that loads later is
    /// drawn with it from the start.
    package func setNoteOpacity(_ opacity: Double) {
        TNPrecondition.require(opacity >= 0 && opacity <= 1, "a note opacity is between 0 and 1: \(opacity)")
        guard opacity != noteOpacity else { return }
        noteOpacity = opacity
        for page in index.pageIDs where states[page]?.content?.everyLayer.contains(where: \.isNote) == true {
            rerenderComposite(of: page)
        }
    }

    /// Where the page has content a note can be about, in page space: each
    /// stroke's bounds and each layer's that is not a note, and the labels of
    /// the notes it already holds. From custody when the page is ready, and
    /// from its files otherwise. Nil when the page cannot be read.
    package func noteGround(of page: PageID) async -> (content: [PageRect], labels: [PageRect])? {
        guard let revision = await revision(of: page) else { return nil }
        let there = revision.read
        var content = there.ink.strokes.map { PageRect(of: $0.bounds) }
        var labels: [PageRect] = []
        for layer in there.layers {
            if case .note(let note) = layer.payload {
                labels.append(note.rect)
            } else {
                content.append(PageRect(enclosing: layer.placement))
            }
        }
        return (content.filter(\.isValid), labels)
    }
}

extension PageRect {
    /// A CoreGraphics rect as a page rect.
    init(of rect: CGRect) {
        self.init(x: Double(rect.minX), y: Double(rect.minY), width: Double(rect.width), height: Double(rect.height))
    }

    /// The upright box around where `placement` puts the unit square.
    init(enclosing placement: PageSpaceTransform) {
        let corners = [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)].map { placement.apply(x: $0.0, y: $0.1) }
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let minX = xs.min() ?? 0, minY = ys.min() ?? 0
        self.init(x: minX, y: minY, width: (xs.max() ?? 0) - minX, height: (ys.max() ?? 0) - minY)
    }
}
