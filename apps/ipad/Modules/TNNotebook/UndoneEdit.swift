import TNModel

/// What one undo takes back, as a person would call it. Read off the entry's
/// two revisions, so nothing is recorded to say it.
package enum UndoneEdit: Equatable, Sendable {
    /// Strokes drawn or pasted.
    case strokes(Int)
    /// An area paint bucket filled.
    case fill
    /// Writing made a task or writing again, or a task ticked or not.
    case task
    /// Strokes rubbed out, or deleted.
    case erasing
    /// One thing put on the page.
    case added(LayerKind)
    /// Several things put on the page at once.
    case items(Int)
    case deleting
    /// Words changed in a text box that was already there.
    case typing
    case move
    /// A row or a column put in a table, or taken out of one.
    case addedRow, addedColumn, deletedRow, deletedColumn
    /// Done to a ply as a whole, or a selection moved to another.
    case addedPly, deletedPly, hidPly, showedPly, movedToPly
    case rotatedPage, trashedPage, restoredPage, pastedPage, duplicatedPage, movedPage
    case trashedPages, movedPages, pastedPages, duplicatedPages
    /// Pages put in, or a board.
    case addedPages(Int)
    case addedBoard, duplicatedBoard, deletedBoard
    /// Something in My notes.
    case aside
    /// Anything else: a color, a size, an order, a lock, a shape a stroke
    /// became.
    case change

    package init(_ entry: HistoryEntry) {
        switch entry.step {
        case .rotated: self = .rotatedPage
        case .trashed: self = .trashedPage
        case .restored: self = .restoredPage
        case .putIn(let pages):
            let isBoard = pages.pages[0].record.geometry.isBoard, isOne = pages.pages.count == 1
            self = switch pages.how {
            case .added: isBoard ? .addedBoard : .addedPages(pages.pages.count)
            case .duplicated: isBoard ? .duplicatedBoard : isOne ? .duplicatedPage : .duplicatedPages
            case .pasted: isOne ? .pastedPage : .pastedPages
            }
        case .takenOut: self = .deletedBoard
        case .trashedTogether: self = .trashedPages
        case .moved(let pages, _, _): self = pages.count == 1 ? .movedPage : .movedPages
        case .aside: self = .aside
        case nil: self = Self.between(entry.before, entry.after)
        }
    }

    /// What was done to the page's plies, or nil when it was done to what is on
    /// the one written on, which is any other edit.
    private static func ofPlies(_ before: PageRevision, _ after: PageRevision) -> UndoneEdit? {
        guard before.plies != after.plies else { return nil }
        let had = before.everyPly, has = after.everyPly
        // One made because no other could be written on came of the writing.
        if before.plies != nil, before.writtenOn == nil, before.plies?.active == after.plies?.active { return nil }
        if max(had.count, 1) != max(has.count, 1) { return had.count < has.count ? .addedPly : .deletedPly }
        let changed = zip(had, has).filter { $0.ply != $1.ply }
        if changed.count == 1, changed[0].0.ply.id == changed[0].1.ply.id, changed[0].0.ply.isHidden != changed[0].1.ply.isHidden {
            return changed[0].1.ply.isHidden ? .hidPly : .showedPly
        }
        // A task ticked from Home, on one that is not written on.
        let touched = changed.isEmpty ? zip(had, has).filter { $0.content != $1.content } : []
        if touched.count == 1 { return between(PageRevision(ink: touched[0].0.content.ink, layers: touched[0].0.content.layers), PageRevision(ink: touched[0].1.content.ink, layers: touched[0].1.content.layers)) }
        let old = before.everyContent, new = after.everyContent
        func count(_ all: [PlyContent]) -> Int { all.reduce(0) { $0 + $1.ink.strokes.count + $1.layers.count } }
        return changed.isEmpty && old.count > 1 && count(old) == count(new) ? .movedToPly : .change
    }

    private static func between(_ before: PageRevision, _ after: PageRevision) -> UndoneEdit {
        if let edit = ofPlies(before, after) { return edit }
        // A task's circle comes and goes with its words.
        let marksBefore = Set(before.ink.strokes.lazy.filter(\.isTaskMark).map(\.id)), marksAfter = Set(after.ink.strokes.lazy.filter(\.isTaskMark).map(\.id))
        let had = Set(before.ink.strokes.map(\.id)).subtracting(marksBefore), has = Set(after.ink.strokes.map(\.id)).subtracting(marksAfter)
        let there = Set(before.layers.map(\.id))
        // What comes with a note that was not there is part of it.
        let drawn = after.ink.strokes.count { stroke in !had.contains(stroke.id) && !stroke.isTaskMark && stroke.hold.map { there.contains($0.layer) } ?? true }, erased = had.subtracting(has).count
        let old = Dictionary(before.layers.map { ($0.id, $0) }) { first, _ in first }
        let new = Dictionary(after.layers.map { ($0.id, $0) }) { first, _ in first }
        let added = after.layers.filter { old[$0.id] == nil }
        let removed = before.layers.contains { new[$0.id] == nil }
        var changed = after.layers.filter { layer in old[layer.id].map { $0 != layer } ?? false }
        if changed.count == 1, !removed, added.isEmpty, drawn == 0, let now = changed[0].table, let was = old[changed[0].id]?.table {
            if now.rows.count != was.rows.count { return now.rows.count > was.rows.count ? .addedRow : .deletedRow }
            if now.columns.count != was.columns.count { return now.columns.count > was.columns.count ? .addedColumn : .deletedColumn }
        }
        // A row that made room for what was written in it came of the writing.
        if drawn > 0 { changed.removeAll { layer in old[layer.id].map(layer.isTaller) ?? false } }

        if removed { return added.isEmpty && drawn == 0 ? .deleting : .change }
        if let first = added.first {
            guard erased == 0, changed.isEmpty else { return .change }
            return added.count + drawn == 1 ? .added(first.payload.kind) : .items(added.count + drawn)
        }
        if erased > 0 {
            // The part an eraser leaves is a stroke of its own, and a color or
            // an order is as many new ones as there were.
            return changed.isEmpty && drawn != erased ? .erasing : .change
        }
        if drawn == 1, changed.isEmpty, after.ink.strokes.contains(where: { $0.isFill && !$0.isTaskMark && !had.contains($0.id) }) { return .fill }
        if drawn > 0 { return changed.isEmpty ? .strokes(drawn) : .change }
        if changed.isEmpty, marksBefore != marksAfter { return .task }
        if changed.count == 1, let layer = changed.first, let was = old[layer.id],
           let now = layer.typed, let then = was.typed, now != then {
            return .typing
        }
        return Self.isMove(before, after, old, changed) ? .move : .change
    }

    /// Whether everything that changed was carried somewhere else, at the size
    /// it was.
    private static func isMove(_ before: PageRevision, _ after: PageRevision, _ old: [LayerID: Layer], _ changed: [Layer]) -> Bool {
        let strokes = Dictionary(before.ink.strokes.map { ($0.id, $0) }) { first, _ in first }
        let movedInk = after.ink.strokes.filter { stroke in strokes[stroke.id].map { $0.transform != stroke.transform } ?? false }
        // An arrow goes after the shape it is on, and is another shape there.
        let changed = changed.filter { $0.arrow?.held.isEmpty ?? true }
        guard !movedInk.isEmpty || !changed.isEmpty else { return false }
        return movedInk.allSatisfy { stroke in
            guard let was = strokes[stroke.id] else { return false }
            return stroke.transform.a == was.transform.a && stroke.transform.b == was.transform.b
                && stroke.transform.c == was.transform.c && stroke.transform.d == was.transform.d
        } && changed.allSatisfy { layer in
            guard let was = old[layer.id], was.locked == layer.locked else { return false }
            return layer.placement != was.placement && layer.placement.hasShape(of: was.placement)
        }
    }
}

private extension Layer {
    /// Whether it is the table `was`, but for how tall its rows are.
    func isTaller(than was: Layer) -> Bool {
        guard let table, let held = was.table, table.rows.count == held.rows.count else { return false }
        return with(table.with(rows: zip(table.rows, held.rows).map { $0.with(height: $1.height) })) == was
    }

    /// The words on it; nil for a layer that takes none.
    var typed: String? {
        switch payload {
        case .text(let text): text.string
        case .sticky(let note): note.text?.string ?? ""
        case .shape(let shape): shape.text?.string ?? ""
        case .arrow(let arrow): arrow.text?.string ?? ""
        case .table(let table): table.typed ?? ""
        case .image, .pdf, .link, .note, .tape, .leaf: nil
        }
    }
}

private extension PageSpaceTransform {
    /// The same but for where it puts things.
    func hasShape(of other: PageSpaceTransform) -> Bool {
        let near = 1e-6
        return abs(a - other.a) < near && abs(b - other.b) < near && abs(c - other.c) < near && abs(d - other.d) < near
    }
}
