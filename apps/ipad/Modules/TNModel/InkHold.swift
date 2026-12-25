import CoreGraphics
import Foundation
import TNCore

/// What a stroke is on, and where (`Docs/Contract.md`, *A sticky note holds
/// what is written on it*, *A table holds what is in its cells*). The page's
/// ink is kept as any other ink is, in the page's own coordinates; a held
/// stroke has this beside its transform, which is worked out from it
/// (`Ink.settled(on:)`).
package struct InkHold: Sendable, Equatable {
    package let layer: LayerID
    /// The cell it is in, on a table.
    package let cell: TableCell?
    /// From the stroke's own coordinates to the note's paper or the cell: what
    /// is kept.
    package let place: StrokeTransform
    /// When the layer was raised, which is where in the page's order its ink
    /// is, whenever it was written.
    package let raised: Int64

    package var holder: InkHolder { InkHolder(layer: layer, cell: cell) }
}

/// Something ink is filed under: a sticky note, or a cell of a table.
package struct InkHolder: Hashable, Sendable, CustomStringConvertible {
    package let layer: LayerID
    package let cell: TableCell?

    package init(layer: LayerID, cell: TableCell? = nil) {
        self.layer = layer
        self.cell = cell
    }

    /// The identity of the object the ink is under (`Docs/Format.md`).
    package var raw: UUID { cell?.raw ?? layer.raw }
    package var description: String { cell.map { "\($0) of \(layer)" } ?? layer.description }
}

/// What holds ink, where it is on the page now: a point of it is in its own
/// points, from its top left corner.
package struct InkPaper: Sendable {
    package let holder: InkHolder
    package let toPage: CGAffineTransform
    package let raised: Int64
}

/// Everything on a page that holds ink, to look one up by what a stroke says
/// it is on.
private struct InkPapers {
    private let notes: [LayerID: InkPaper]
    private let tables: [LayerID: TablePlaces]

    init(_ layers: [Layer]) {
        notes = Dictionary(uniqueKeysWithValues: layers.lazy.compactMap { layer in layer.paper.map { (layer.id, $0) } })
        tables = Dictionary(uniqueKeysWithValues: layers.lazy.compactMap { layer in TablePlaces(layer).map { (layer.id, $0) } })
    }

    subscript(_ hold: InkHold) -> InkPaper? {
        guard let cell = hold.cell else { return notes[hold.layer] }
        return tables[hold.layer]?.paper(of: cell)
    }
}

extension Layer {
    /// Whether ink can be on it: a sticky note, or a table.
    package var holdsInk: Bool { sticky != nil || table != nil }

    /// An open sticky note's paper.
    package var paper: InkPaper? {
        guard let note = sticky, !note.isFolded else { return nil }
        return InkPaper(holder: InkHolder(layer: id), toPage: paperToPage, raised: raised ?? 0)
    }

    /// Everything typed on it that is in sight, and where a point of each is on
    /// the page: `words`, or the words of each of a table's cells.
    package var passages: [(text: TextLayer, toPage: CGAffineTransform, cell: TableCell?)] {
        guard let places = TablePlaces(self) else { return words.map { [($0.text, $0.toPage, nil)] } ?? [] }
        return places.table.rows.indices.flatMap { row in
            places.table.rows[row].words.isEmpty ? [] : places.table.columns.indices.compactMap { column in
                places.table.text(row, column).map { ($0, places.toPage(row, column), places.table.cell(row, column)) }
            }
        }
    }

    /// The words at a point of the page: a cell's, or all it has.
    package func passage(at point: CGPoint) -> (text: TextLayer, toPage: CGAffineTransform, cell: TableCell?)? {
        guard let places = TablePlaces(self) else { return passages.first }
        guard let cell = places.cell(at: point), let at = places.at(cell) else { return nil }
        return places.table.text(at.row, at.column).map { ($0, places.toPage(at.row, at.column), cell) }
    }

    /// The layer with the words it has, or those in `cell`, as `change` leaves
    /// them. Nil when there are none, and when that changes nothing.
    package func rewording(in cell: TableCell? = nil, _ change: (TextLayer) -> TextLayer?) -> Layer? {
        let next: Layer?
        if let table, let cell {
            guard let row = table.index(of: cell.row), let column = table.index(of: cell.column), let text = table.text(row, column) else { return nil }
            next = change(text).flatMap { table.holding(CellWords($0), in: cell) }.map { with($0) }
        } else {
            guard let text = words?.text, let changed = change(text) else { return nil }
            next = switch payload {
            case .text: Layer(id: id, transform: transform, payload: .text(changed), locked: locked, raised: raised)
            case .sticky(let note): with(note.with(text: changed))
            case .shape: holding(changed)
            case .arrow(let arrow): with(arrow.holding(changed))
            case .image, .pdf, .link, .note, .tape, .leaf, .table: nil
            }
        }
        return next == self ? nil : next
    }

    /// The part of it a stroke says it is on: `cell` of a table, or a note's
    /// paper for none.
    package func paper(of cell: TableCell?) -> InkPaper? { cell.map { TablePlaces(self)?.paper(of: $0) } ?? paper }
}

extension InkStroke {
    /// Its place in the page's order (`PageStack`): when it was made, or for
    /// ink on a note or in a table that one's own.
    package var order: Int64 { hold?.raised ?? created }

    /// On `paper`, as it lies on the page now. Nil past what a stroke's whole
    /// numbers hold.
    package func held(by paper: InkPaper) -> InkStroke? {
        let place = transform.affine.concatenating(paper.toPage.inverted())
        guard let place = StrokeTransform(place), StrokeTransform(place.affine.concatenating(paper.toPage)) != nil else { return nil }
        return on(paper, at: place)
    }

    /// On an open note, as it lies on the page now.
    package func held(by note: Layer) -> InkStroke? { note.paper.flatMap(held) }

    /// Read from under `paper`, where it is kept with its place on it.
    package func placed(on paper: InkPaper) -> InkStroke { on(paper, at: transform) }

    /// Where what it is on has it now.
    fileprivate func following(_ paper: InkPaper) -> InkStroke {
        guard let hold else { return self }
        return on(paper, at: hold.place)
    }

    private func on(_ paper: InkPaper, at place: StrokeTransform) -> InkStroke {
        let hold = InkHold(layer: paper.holder.layer, cell: paper.holder.cell, place: place, raised: paper.raised)
        let transform = StrokeTransform(place.affine.concatenating(paper.toPage)) ?? transform
        return hold == self.hold && transform == self.transform ? self : with(transform: transform, hold: hold)
    }

    /// As it is filed under what holds it: with its place there for its
    /// transform. A stroke of the page's own is filed as it is.
    package var filed: InkStroke { hold.map { with(transform: $0.place, hold: nil) } ?? self }

    /// The page's own, where it lies.
    package var released: InkStroke { hold == nil ? self : with(transform: transform, hold: nil) }
}

extension Ink {
    /// The strokes oldest first, which is how a page's ink is kept. Two of one
    /// time are in the order they are met, but for a task's circle and its
    /// check, which are as old as its last word: they come after it.
    package var inOrder: Ink {
        func isBefore(_ a: InkStroke, _ b: InkStroke) -> Bool? {
            if a.created != b.created { return a.created < b.created }
            switch (a.isTaskMark, b.isTaskMark) {
            case (false, false): return nil
            case (true, true):
                let (one, other) = (a.task!, b.task!)
                return one.id == other.id ? (one.part == other.part ? nil : one.part == .circle) : one.id.raw.uuidString < other.id.raw.uuidString
            case (let isMark, _): return !isMark
            }
        }
        guard zip(strokes, strokes.dropFirst()).contains(where: { isBefore($0, $1) == false }) else { return self }
        return Ink(strokes: strokes.enumerated().sorted { isBefore($0.element, $1.element) ?? ($0.offset < $1.offset) }.map(\.element))
    }

    /// The ink as an edit leaves it among `layers`: what is on a note or in a
    /// cell where that is, and every task whole.
    package func settled(on layers: [Layer]) -> Ink { following(layers).tasksSettled }

    /// The ink with what is on a note or in a cell where that is now. A stroke
    /// whose note is not on the page, or is folded, or whose cell is gone, is
    /// the page's own.
    func following(_ layers: [Layer]) -> Ink {
        guard strokes.contains(where: { $0.hold != nil }) else { return self }
        let papers = InkPapers(layers)
        return Ink(strokes: strokes.map { stroke in
            guard let hold = stroke.hold else { return stroke }
            return papers[hold].map(stroke.following) ?? stroke.released
        })
    }

    /// The strokes named, which a hand has put where they are, off what they
    /// were on and on what they are on now: the open note their middle is on,
    /// all of them or none, and otherwise each in the cell it is in.
    package func settling(_ ids: Set<StrokeID>, on layers: [Layer]) -> Ink {
        guard !ids.isEmpty, layers.contains(where: \.holdsInk) || strokes.contains(where: { $0.hold != nil }) else { return self }
        let moved = strokes.filter { ids.contains($0.id) }
        let box = moved.reduce(CGRect.null) { $0.union($1.bounds) }
        guard !box.isNull else { return self }
        let onNote = layers.note(taking: moved, at: CGPoint(x: box.midX, y: box.midY)).flatMap { note in
            let held = moved.compactMap { $0.held(by: note) }
            return held.count == moved.count ? held : nil
        }
        let tables = layers.contains { $0.table != nil }
        let held = onNote ?? moved.map { stroke in tables ? layers.cell(taking: stroke).flatMap(stroke.held) ?? stroke.released : stroke.released }
        var next = held[...]
        return Ink(strokes: strokes.map { ids.contains($0.id) ? next.removeFirst() : $0 })
    }

    /// A page's own ink, and what is on each of its notes and in each cell of
    /// its tables: how a save files it. Every note is named, those with
    /// nothing on them too, and every cell with something in it.
    package func filed(among layers: [Layer]) -> (own: Ink, held: [InkHolder: Ink]) {
        let holding = layers.filter(\.holdsInk)
        guard !holding.isEmpty else { return (self, [:]) }
        var held = Dictionary(uniqueKeysWithValues: holding.compactMap { layer in layer.sticky.map { (InkHolder(layer: layer.id), $0.tucked) } })
        let papers = InkPapers(holding)
        var own: [InkStroke] = []
        for stroke in strokes {
            if let hold = stroke.hold, papers[hold] != nil || held[hold.holder] != nil { held[hold.holder, default: Ink()].strokes.append(stroke.filed) } else { own.append(stroke) }
        }
        return (Ink(strokes: own), held)
    }

    /// `filed(among:)` the other way: a page's ink and its layers, from what
    /// is filed under each and the tasks written down beside it.
    package static func gathered(own: Ink, held: [InkHolder: Ink], _ layers: [Layer], tasks: [PageTask] = []) -> (ink: Ink, layers: [Layer]) {
        guard !held.isEmpty else { return (own.inOrder.marked(tasks), layers) }
        var strokes = own.strokes
        let layers = layers.map { layer in
            if let places = TablePlaces(layer) {
                for cell in places.cells {
                    guard let ink = held[InkHolder(layer: layer.id, cell: cell)], let paper = places.paper(of: cell) else { continue }
                    strokes += ink.strokes.map { $0.placed(on: paper) }
                }
                return layer
            }
            guard let note = layer.sticky, let ink = held[InkHolder(layer: layer.id)], !ink.isEmpty else { return layer }
            guard let paper = layer.paper else { return layer.with(note.with(tucked: ink.marked(tasks))) }
            strokes += ink.strokes.map { $0.placed(on: paper) }
            return layer
        }
        return (Ink(strokes: strokes).inOrder.marked(tasks), layers)
    }

    /// The tasks in a page's ink and in what is tucked away on its notes.
    package func tasks(among layers: [Layer]) -> [PageTask] {
        layers.reduce(tasks) { found, layer in found + (layer.sticky?.tucked.tasks ?? []) }
    }

    /// The strokes `selection` takes: those it names, and what is on the
    /// notes and in the tables it does.
    package func taken(by selection: CanvasSelection) -> Ink {
        let named = selection.strokeIDs, layers = Set(selection.layerIDs)
        return Ink(strokes: strokes.filter { stroke in named.contains(stroke.id) || (stroke.hold.map { layers.contains($0.layer) } ?? false) })
    }

    /// The ink of a copy, its strokes new and at the times they had, on the
    /// copies of what they are on, and its tasks tasks of its own: `copies`,
    /// each the copy of the layer beside it in `originals`.
    package func copied(from originals: [Layer] = [], onto copies: [Layer] = []) -> Ink {
        TNPrecondition.require(originals.count == copies.count, "\(copies.count) copies of \(originals.count) layers")
        var papers: [InkHolder: InkPaper] = [:]
        for (original, copy) in zip(originals, copies) {
            if let paper = copy.paper {
                papers[InkHolder(layer: original.id)] = paper
            } else if let from = TablePlaces(original), let to = TablePlaces(copy) {
                for (cell, copy) in zip(from.cells, to.cells) { papers[InkHolder(layer: original.id, cell: cell)] = to.paper(of: copy) }
            }
        }
        return Ink(strokes: tasksParted.strokes.map { stroke in
            let copy = stroke.renewed(at: stroke.created)
            guard let hold = stroke.hold else { return copy }
            return papers[hold.holder].map { copy.filed.placed(on: $0) } ?? copy.released
        }).tasksSettled
    }

    /// A page's ink carried by a change of the whole page, among the layers
    /// as they are after it: what is on a note or in a table goes where that
    /// went. Nil past what a stroke's whole numbers hold.
    package func moved(by move: PageSpaceTransform, among layers: [Layer]) -> Ink? {
        let moved = strokes.compactMap { $0.hold == nil ? $0.transformed(by: move.affine) : $0 }
        return moved.count == strokes.count ? Ink(strokes: moved).settled(on: layers) : nil
    }

    /// What is written on a note whose paper was made longer or shorter: where
    /// it was on the page, whichever side was pulled.
    package func staying(on note: Layer, from before: Layer) -> Ink {
        let (was, now) = (before.paperToPage, note.paperToPage)
        let moved = max(abs(was.a - now.a), abs(was.b - now.b), abs(was.c - now.c), abs(was.d - now.d), abs(was.tx - now.tx), abs(was.ty - now.ty))
        guard moved > 1e-6 else { return self }
        return Ink(strokes: strokes.map { $0.hold?.layer == note.id ? $0.held(by: note) ?? $0 : $0 })
    }
}

extension [Layer] {
    /// Every note and every cell among them, by the identity its ink is filed
    /// under.
    package var holders: [UUID: InkHolder] {
        var holders: [UUID: InkHolder] = [:]
        for layer in self where layer.holdsInk {
            if let places = TablePlaces(layer) {
                for cell in places.cells { holders[cell.raw] = InkHolder(layer: layer.id, cell: cell) }
            } else {
                holders[layer.id.raw] = InkHolder(layer: layer.id)
            }
        }
        return holders
    }

    /// `stroke` on what it was written on: the note it began on, or the cell
    /// most of it is in, whichever is on top there. `point` is where it began,
    /// or where a fill was tapped.
    package func landing(_ stroke: InkStroke, from point: CGPoint) -> InkStroke {
        guard let top = lastIndex(where: { $0.holdsInk && $0.takes(stroke, from: point) }) else { return stroke }
        guard !isCovered(top, [stroke], at: point) else { return stroke }
        let paper = self[top].paper ?? self[top].paper(taking: stroke, from: point)
        return paper.flatMap(stroke.held) ?? stroke
    }

    /// The open note that takes `strokes` where they are, `point` being where
    /// they begin or their middle: the topmost there. Nil when something
    /// lying over it covers any of them, which would put it out of sight.
    package func note(taking strokes: [InkStroke], at point: CGPoint) -> Layer? {
        let there = PagePoint(x: point.x, y: point.y)
        guard let position = lastIndex(where: { $0.paper != nil && $0.transform.contains(there) }) else { return nil }
        return isCovered(position, strokes, at: point) ? nil : self[position]
    }

    /// The cell `stroke` is in where it lies now, of the topmost table there.
    fileprivate func cell(taking stroke: InkStroke) -> InkPaper? {
        let middle = CGPoint(x: stroke.bounds.midX, y: stroke.bounds.midY)
        for position in indices.reversed() where self[position].table != nil {
            guard let paper = self[position].paper(taking: stroke, from: middle) else { continue }
            return isCovered(position, [stroke], at: middle) ? nil : paper
        }
        return nil
    }

    /// Whether something lying over the layer at `position` covers any of
    /// `strokes`, or `point`.
    private func isCovered(_ position: Int, _ strokes: [InkStroke], at point: CGPoint) -> Bool {
        let there = PagePoint(x: point.x, y: point.y)
        return self[(position + 1)...].contains { layer in
            switch layer.payload {
            case .image, .pdf, .tape, .sticky, .shape, .leaf, .table: break
            case .link, .text, .note, .arrow: return false
            }
            let placement = layer.placement, box = CGRect(x: 0, y: 0, width: 1, height: 1).applying(placement.affine)
            return placement.contains(there) || strokes.contains { stroke in
                box.intersects(stroke.bounds) && (stroke.pagePoints + (stroke.outerRing ?? [])).contains { placement.contains(PagePoint(x: $0.x, y: $0.y)) }
            }
        }
    }
}

private extension Layer {
    func takes(_ stroke: InkStroke, from point: CGPoint) -> Bool {
        paper != nil ? transform.contains(PagePoint(x: point.x, y: point.y)) : paper(taking: stroke, from: point) != nil
    }

    /// The cell of the table that takes `stroke`.
    func paper(taking stroke: InkStroke, from point: CGPoint) -> InkPaper? {
        guard let places = TablePlaces(self), stroke.bounds.union(CGRect(origin: point, size: .zero)).intersects(places.bounds) else { return nil }
        return places.cell(taking: stroke, from: point).flatMap(places.paper)
    }
}
