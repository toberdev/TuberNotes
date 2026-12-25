import CoreGraphics
import Foundation

/// A task as Home lists it: one made of handwriting, or a row of a typed
/// checklist, which is the same thing to a person (`Docs/Contract.md`, *A task
/// is writing with a circle beside it*).
package struct ListedTask: Sendable, Equatable, Identifiable {
    package enum Words: Sendable, Hashable {
        case written(PageTask)
        case typed(String, in: LayerID, cell: TableCell? = nil, paragraph: Int)
    }

    /// Which it is on its page, whatever is done to the rest of it.
    package enum ID: Hashable, Sendable {
        case written(TaskID)
        case typed(LayerID, cell: TableCell? = nil, Int)

        /// The handwritten one it is, if it is one.
        package var written: TaskID? { if case .written(let task) = self { task } else { nil } }
    }

    package let page: PageID
    package let words: Words
    package let isDone: Bool
    /// In a text box or on a ply that is locked, where it can't be ticked.
    package let isLocked: Bool
    /// How far down the page it begins.
    package let top: Double

    package init(page: PageID, words: Words, isDone: Bool, isLocked: Bool = false, top: Double) {
        self.page = page
        self.words = words
        self.isDone = isDone
        self.isLocked = isLocked
        self.top = top
    }

    package var id: ID {
        switch words {
        case .written(let task): .written(task.id)
        case .typed(_, let layer, let cell, let paragraph): .typed(layer, cell: cell, paragraph)
        }
    }

    private func locked(_ isLocked: Bool) -> ListedTask {
        isLocked ? ListedTask(page: page, words: words, isDone: isDone, isLocked: true, top: top) : self
    }

    package var due: TaskDay? { if case .written(let task) = words { task.due } else { nil } }

    /// Those on every ply of a page that is in sight.
    package static func all(in page: PageRevision, on id: PageID, isBoard: Bool = false) -> [ListedTask] {
        guard page.plies != nil else { return all(in: page.ink, page.layers, on: id, isBoard: isBoard) }
        return page.everyPly.filter { !$0.ply.isHidden }.flatMap { ply, content in
            all(in: content.ink, content.layers, on: id).map { $0.locked(ply.isLocked) }
        }.inPageOrder
    }

    /// The tasks on a page or a board, from the top of it down. Nothing is
    /// typed on a board, so a checklist there came from a page and is none of
    /// its own.
    package static func all(in ink: Ink, _ layers: [Layer], on page: PageID, isBoard: Bool = false) -> [ListedTask] {
        var found = written(in: ink, on: page) { Double($0.transform.affine.ty) }
        for note in layers {
            guard let tucked = note.sticky?.tucked, !tucked.isEmpty else { continue }
            found += written(in: tucked, on: page) { $0.transform.affine.concatenating(note.paperToPage).ty }
        }
        if !isBoard { for layer in layers { found += typed(in: layer, on: page) } }
        return found.inPageOrder
    }

    private static func written(in ink: Ink, on page: PageID, _ top: (InkStroke) -> Double) -> [ListedTask] {
        ink.tasks.compactMap { task in
            ink.strokes.first { $0.id == task.id.circle }.map { ListedTask(page: page, words: .written(task), isDone: ink.isDone(task.id), top: top($0)) }
        }
    }

    /// The rows of the checklists typed in `layer`, or in the cells of one that
    /// is a table.
    package static func typed(in layer: Layer, on page: PageID, isLocked: Bool = false) -> [ListedTask] {
        func rows(_ text: TextLayer, _ cell: TableCell?, _ top: Double) -> [ListedTask] {
            text.checklist.map { row in
                ListedTask(page: page, words: .typed(row.words, in: layer.id, cell: cell, paragraph: row.paragraph), isDone: row.isDone, isLocked: isLocked || layer.locked, top: top)
            }
        }
        if layer.table != nil { return layer.passages.flatMap { rows($0.text, $0.cell, $0.toPage.ty) } }
        return layer.typedText.map { rows($0, nil, layer.placement.ty) } ?? []
    }
}

extension ListedTask {
    /// Where it is on its page, to be gone to; nil for one that is not there
    /// now. One folded up in a sticky note is where the note is.
    package func region(in ink: Ink, _ layers: [Layer]) -> PageRect? {
        func box(of layer: Layer) -> CGRect { CGRect(x: 0, y: 0, width: 1, height: 1).applying(layer.placement.affine) }
        let found: CGRect? = switch words {
        case .written(let task):
            if ink.strokes.contains(where: { $0.id == task.id.circle }) {
                ink.strokes(of: task.id).reduce(CGRect.null) { $0.union($1.bounds) }
            } else {
                layers.first { $0.sticky?.tucked.strokes.contains { $0.id == task.id.circle } ?? false }.map(box)
            }
        case .typed(_, let id, let cell, let paragraph):
            layers.first { $0.id == id }.flatMap { layer in
                guard let words = layer.passages.first(where: { $0.cell == cell }) else { return box(of: layer) }
                return TextTypesetting.rect(ofParagraph: paragraph, in: words.text)?.applying(words.toPage)
            }
        }
        return found.flatMap { $0.isNull ? nil : PageRect(x: $0.minX, y: $0.minY, width: max($0.width, 1), height: max($0.height, 1)) }
    }
}

extension [ListedTask] {
    /// Down the page, and the rows of one text in their own order.
    package var inPageOrder: [ListedTask] {
        sorted { a, b in
            guard a.top == b.top else { return a.top < b.top }
            return switch (a.id, b.id) {
            case (.typed(let one, let cell, let row), .typed(let other, let beside, let next)):
                (one.raw.uuidString, cell?.raw.uuidString ?? "", row) < (other.raw.uuidString, beside?.raw.uuidString ?? "", next)
            case (.written(let one), .written(let other)): one.raw.uuidString < other.raw.uuidString
            case (.written, .typed): true
            case (.typed, .written): false
            }
        }
    }
}

extension Layer {
    /// The words typed on it, in sight or folded away.
    package var typedText: TextLayer? {
        switch payload {
        case .text(let text): text
        case .sticky(let note): note.text
        case .shape(let shape): shape.text
        case .arrow(let arrow): arrow.text
        case .image, .pdf, .link, .note, .tape, .leaf, .table: nil
        }
    }

    /// The same with `text` for the words typed on it.
    package func typing(_ text: TextLayer) -> Layer {
        switch payload {
        case .text: Layer(id: id, transform: transform, payload: .text(text), locked: locked, raised: raised)
        case .sticky(let note): with(note.with(text: .some(text)))
        case .shape(let shape): with(shape.with(text: .some(text)))
        case .arrow(let arrow): with(arrow.with(text: .some(text)))
        case .image, .pdf, .link, .note, .tape, .leaf, .table: self
        }
    }
}

extension TextLayer {
    /// The rows of the checklists in it that say anything.
    package var checklist: [(paragraph: Int, words: String, isDone: Bool)] {
        let whole = string as NSString
        return TextTypesetting.paragraphRanges(of: whole).enumerated().compactMap { n, range in
            var line = whole.substring(with: range)
            let kind: TextParagraph
            if mode == .markdown {
                kind = MarkdownText.parse(line).kind
                line = MarkdownText.words(of: line)
            } else {
                kind = paragraphs.indices.contains(n) ? paragraphs[n] : .body
            }
            guard TextTypesetting.isTick(kind) else { return nil }
            let words = line.trimmingCharacters(in: .whitespacesAndNewlines)
            return words.isEmpty ? nil : (n, words, kind == .done)
        }
    }
}
