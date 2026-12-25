import CoreGraphics
import TNModel

extension Notebook {
    /// Resolve the selection against the notebook's current revision. A
    /// stale selection or an invalid transform leaves that revision intact.
    package func editSelection(on page: PageID, _ selection: CanvasSelection, edit: SelectionEdit) -> SelectionEditOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page], content.textEditing == nil else {
            return .refused(reason: "the page is busy")
        }
        let layerIDs = Set(selection.layerIDs)
        let before = content.revision
        let named = content.ink.strokes.filter { selection.strokeIDs.contains($0.id) }
        let layers = content.layers.filter { layerIDs.contains($0.id) }
        guard named.count == selection.strokeIDs.count, layers.count == layerIDs.count, layers.allSatisfy({ !$0.locked }) else {
            return .refused(reason: "the selection changed")
        }
        // What is on a note in the selection goes with the note.
        let strokes = named.filter { stroke in !(stroke.hold.map { layerIDs.contains($0.layer) } ?? false) }
        let ids = Set(strokes.map(\.id))
        let beside = { (layers: [Layer]) in layers.filter { !layerIDs.contains($0.id) } }
        var ink = content.ink
        var resultingSelection = selection
        switch edit {
        case .transform(let move), .nudge(let move):
            let movedInk = strokes.compactMap { $0.transformed(by: move.affine) }
            // A link from where it is seen, which is on the page.
            let movedLayers = self.named(layers, on: page).compactMap { $0.moved(by: move)?.unnamed }
            guard movedInk.count == strokes.count, movedLayers.count == layers.count, canHold(movedInk, movedLayers, on: page) else {
                return .refused(reason: "the selection cannot move there")
            }
            let inkByID = Dictionary(uniqueKeysWithValues: movedInk.map { ($0.id, $0) })
            ink.strokes = ink.strokes.map { inkByID[$0.id] ?? $0 }
            let layersByID = Dictionary(uniqueKeysWithValues: movedLayers.map { ($0.id, $0) })
            for i in content.layers.indices {
                if let moved = layersByID[content.layers[i].id] { content.replaceLayer(at: i, with: moved) }
            }
            ink = ink.settled(on: content.layers).settling(ids, on: beside(content.layers))
            // Paper put down on something covers it. Left beneath the ink, a
            // page would have another's writing across it.
            if content.layers.isCovering(with: layerIDs, from: before.layers, ink, besides: ids),
               let raised = PageStack.bringToFront(ids, layerIDs, ink: ink, layers: content.layers) {
                ink = raised.ink
                content.restack(raised.layers)
                resultingSelection = .region(raised.strokes, selection.layerIDs)
            }
        case .carry(let groups):
            let byID = Dictionary(uniqueKeysWithValues: strokes.map { ($0.id, $0) })
            var carried: [StrokeID: InkStroke] = [:]
            for group in groups {
                for id in group.strokes { carried[id] = byID[id]?.carried(by: group.move, on: content.layers) }
            }
            guard carried.count == groups.reduce(0, { $0 + $1.strokes.count }), canHold(Array(carried.values), on: page) else {
                return .refused(reason: "the writing cannot go there")
            }
            ink.strokes = ink.strokes.map { carried[$0.id] ?? $0 }
            resultingSelection = .region(Set(ids.map { carried[$0]?.id ?? $0 }), selection.layerIDs)
        case .type(let text, let note, let writing):
            guard !writing.isEmpty, ids.isSuperset(of: writing), !text.runs.isEmpty else { return .refused(reason: "the words cannot go there") }
            let gone = Set(writing)
            ink.strokes.removeAll { gone.contains($0.id) }
            if let note {
                guard let position = content.layers.firstIndex(where: { $0.id == note }), !content.layers[position].locked,
                      let typed = Self.typed(text, on: content.layers[position], over: strokes.filter { gone.contains($0.id) }) else {
                    return .refused(reason: "the words cannot go on the note")
                }
                content.replaceLayer(at: position, with: typed)
                ink = ink.settled(on: content.layers)
                resultingSelection = .layer(note)
            } else {
                let typed = Layer(id: LayerID(), transform: .identity, payload: .text(text))
                guard (try? typed.validated()) != nil, (try? requireTyping(on: page)) != nil else {
                    return .refused(reason: "the words cannot go there")
                }
                // Over a picture that was raised, where the writing was.
                let box = CGRect(x: text.rect.x, y: text.rect.y, width: text.rect.width, height: text.rect.height)
                let isOver = content.layers.contains { $0.raised != nil && CGRect(x: 0, y: 0, width: 1, height: 1).applying($0.placement.affine).intersects(box) }
                if isOver { content.addOnTop(typed) } else { content.addLayer(typed) }
                resultingSelection = .layer(typed.id)
            }
        case .write(var made, let writing):
            let gone = Set(writing), written = strokes.filter { gone.contains($0.id) }
            guard let last = ink.strokes.lastIndex(where: { gone.contains($0.id) }), written.count == gone.count else {
                return .refused(reason: "the selection changed")
            }
            if let hold = written[0].hold, written.allSatisfy({ $0.hold?.holder == hold.holder }), let paper = content.layers.first(where: { $0.id == hold.layer })?.paper(of: hold.cell) {
                guard let held = made.held(by: paper) else { return .refused(reason: "it cannot go on the note") }
                made = held
            }
            // What a task says, said again, is still the task.
            if let task = written[0].task, task.part == .word, written.allSatisfy({ $0.task?.id == task.id && $0.task?.part == .word }) {
                made = made.with(task: task)
            }
            guard canHold([made], on: page) else { return .refused(reason: "it cannot go there") }
            ink.strokes.insert(made, at: last + 1)
            ink.strokes.removeAll { gone.contains($0.id) }
            resultingSelection = .region([made.id], [])
        case .recolor(let color, let highlights):
            var recolored: Set<StrokeID> = []
            ink.strokes = ink.strokes.map { stroke in
                guard ids.contains(stroke.id) else { return stroke }
                let color = stroke.pen.kind.isHighlighter ? highlights ?? color : color
                let next = stroke.pen.color == color ? stroke : stroke.recolored(color)
                recolored.insert(next.id)
                return next
            }
            resultingSelection = .region(recolored, selection.layerIDs)
            for i in content.layers.indices where layerIDs.contains(content.layers[i].id) {
                let layer = content.layers[i]
                let paper = if case .layer = selection { layer.onPaper(color) } else { nil as Layer? }
                if let colored = layer.recolored(color) ?? paper { content.replaceLayer(at: i, with: colored) }
            }
        case .duplicate(let offset):
            let copies = layers.map { ($0.id, $0.copied()) }, ids = Dictionary(uniqueKeysWithValues: copies.map { ($0.0, $0.1.id) })
            let copiedLayers = copies.compactMap { $0.1.joined(to: ids).moved(by: offset) }
            let copiedInk = strokes.compactMap { $0.transformed(by: offset.affine) }
            guard copiedInk.count == strokes.count, copiedLayers.count == layers.count, canHold(copiedInk, copiedLayers, on: page) else {
                return .refused(reason: "the duplicate cannot fit there")
            }
            let onNotes = Ink(strokes: content.ink.strokes.filter { stroke in stroke.hold.map { layerIDs.contains($0.layer) } ?? false })
                .copied(from: layers, onto: copiedLayers)
            let added = PageStack.adding(Ink(strokes: copiedInk + onNotes.strokes), copiedLayers, to: content.ink, content.layers)
            ink = added.ink.settling(added.strokes, on: added.layers.filter { layer in !copiedLayers.contains { $0.id == layer.id } })
            content.restack(added.layers)
            // The copies are what the person goes on to move.
            resultingSelection = if case .layer = selection {
                .layer(copiedLayers[0].id)
            } else {
                .region(added.strokes, copiedLayers.map(\.id))
            }
        case .delete:
            for i in content.layers.indices.reversed() where layerIDs.contains(content.layers[i].id) {
                content.removeLayer(at: i)
            }
            ink = Ink(strokes: content.ink.strokes.filter { !ids.contains($0.id) })
        case .bringToFront, .sendToBack:
            let moved = if case .bringToFront = edit {
                PageStack.bringToFront(ids, layerIDs, ink: content.ink, layers: content.layers)
            } else {
                PageStack.sendToBack(ids, layerIDs, ink: content.ink, layers: content.layers)
            }
            guard let moved else { return .accepted(selection) }
            ink = moved.ink
            content.restack(moved.layers)
            resultingSelection = switch selection {
            case .layer: selection
            case .strokes: .strokes(moved.strokes)
            case .region: .region(moved.strokes, selection.layerIDs)
            }
        case .toShape:
            let scale = index.record(of: page)?.geometry.isBoard == true ? 1 / camera(of: page).zoom : 1
            guard layers.isEmpty, strokes.count == 1, let shape = strokes[0].asShape(scale: scale), (try? shape.validated()) != nil,
                  canHold([], [shape], on: page) else { return .refused(reason: "it was not drawn as a shape") }
            ink = Ink(strokes: content.ink.strokes.filter { !ids.contains($0.id) })
            content.addOnTop(shape)
            resultingSelection = .layer(shape.id)
        case .makeTask(let eachLine):
            guard let geometry = index.record(of: page)?.geometry else { return .refused(reason: "the page is gone") }
            let made = ink.makingTasks(eachLine ? ink.writtenLines(among: ids) : [Array(ids)], on: geometry, content.layers)
            var isChecklist = false
            for i in content.layers.indices where !geometry.isBoard && layerIDs.contains(content.layers[i].id) {
                guard let list = content.layers[i].typedText?.asChecklist, let typed = Self.retyped(content.layers[i], list) else { continue }
                content.replaceLayer(at: i, with: typed)
                isChecklist = true
            }
            guard made != nil || isChecklist else { return .refused(reason: "there is nothing written in it") }
            if let made {
                ink = made.ink
                if case .layer = selection {} else {
                    // With what it was joined to, whose own circle is gone.
                    let taken = ids.union(made.made.flatMap { task in made.ink.strokes(of: task).map(\.id) })
                    resultingSelection = .region(taken.intersection(made.ink.strokes.map(\.id)), selection.layerIDs)
                }
            }
        case .tick(let isDone):
            let tasks = ink.tasks(among: ids)
            ink = tasks.reduce(ink) { $0.ticking($1, isDone) }
            let checks = Set(tasks.map(\.check))
            let marks = isDone ? ids.union(checks) : ids.subtracting(checks)
            if marks != ids { resultingSelection = .region(marks, selection.layerIDs) }
        case .due(let day):
            ink = ink.giving(day, to: ink.tasks(among: ids))
        case .unmakeTask:
            let tasks = ink.tasks(among: ids)
            ink = ink.unmaking(tasks)
            resultingSelection = .region(ids.subtracting(tasks.flatMap { [$0.circle, $0.check] }), selection.layerIDs)
        }
        // Every task is whole again, whatever was done to some of it.
        let settled = ink.settlingTasks()
        if settled.ink != ink {
            ink = settled.ink
            let strokes = Set(resultingSelection.strokeIDs.map { settled.renamed[$0] ?? $0 }).intersection(ink.strokes.lazy.map(\.id))
            resultingSelection = switch resultingSelection {
            case .layer: resultingSelection
            case .strokes: .strokes(strokes)
            case .region(_, let layers): .region(strokes, layers)
            }
        }
        let layersChanged = before.layers != content.layers
        if ink != content.ink {
            if !layersChanged { restore(ink, on: page, in: &content) }
            content.setInk(ink)
        }
        guard before != content.revision else { return .accepted(resultingSelection) }
        if layersChanged {
            commitLayerEdit(content, on: page, recording: false)
        } else {
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
        }
        let after = states[page]?.content?.revision ?? content.revision
        let isNudge = if case .nudge = edit { true } else { false }
        // The same things, nudged on from where the last nudge left them.
        let goesOn = isNudge && nudged.map { $0.selection == selection && $0.revision == before } ?? false
        if !goesOn || !history.extend(page, from: before, to: after) { recordEdit(on: page, from: before, to: after) }
        nudged = isNudge ? (resultingSelection, after) : nil
        return .accepted(resultingSelection)
    }

    /// `layer` with `text` on it, under what is typed there already, in place
    /// of the writing `over`: on a note, or in the one cell all of that is in.
    private static func typed(_ text: TextLayer, on layer: Layer, over writing: [InkStroke]) -> Layer? {
        if let note = layer.sticky { return note.isFolded ? nil : fitting(layer, note.text?.followed(by: text) ?? text) }
        guard let table = layer.table, let cell = writing.first?.hold?.cell, writing.allSatisfy({ $0.hold?.cell == cell }),
              let at = TablePlaces(layer)?.at(cell) else { return nil }
        let words = table.text(at.row, at.column)?.followed(by: text) ?? text
        return table.holding(CellWords(words), in: cell).flatMap { try? layer.with($0).validated() }
    }
}
