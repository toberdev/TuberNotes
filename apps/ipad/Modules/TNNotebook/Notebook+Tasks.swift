import TNModel

/// Tasks ticked on their page (`Docs/Contract.md`, *A task is writing with a
/// circle beside it*). The rest of what is done to one is done to a selection
/// (`Notebook+Selection.swift`).
extension Notebook {
    /// A handwritten task ticked, or not again, as one step: one on a sticky
    /// note that is folded is ticked there.
    package func toggleTick(on page: PageID, task: TaskID) {
        guard !isReading, case .ready(var content) = states[page], content.textEditing == nil else { return }
        if content.ink.strokes.contains(where: { $0.id == task.circle }) {
            let before = content.revision, ink = content.ink.ticking(task, !content.ink.isDone(task))
            restore(ink, on: page, in: &content)
            content.setInk(ink)
            recordEdit(on: page, from: before, to: content.revision)
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
        } else if let position = content.layers.firstIndex(where: { $0.sticky?.tucked.strokes.contains { $0.id == task.circle } ?? false }),
                  let note = content.layers[position].sticky {
            let tucked = note.tucked.ticking(task, !note.tucked.isDone(task))
            content.replaceLayer(at: position, with: content.layers[position].with(note.with(tucked: tucked)))
            commitLayerEdit(content, on: page)
        }
    }

    /// The same from the list of every task, whose page may not be one the
    /// notebook holds: it is read first. False when the task is not there to
    /// be ticked, and true for one that is so already.
    package func tick(_ task: ListedTask.ID, _ isDone: Bool, on page: PageID) async -> Bool {
        guard !isReading, index.record(of: page) != nil, await takeUp(page), !isReading, let was = isTicked(task, on: page) else { return false }
        guard was != isDone else { return true }
        if let ply = ply(of: task, on: page) {
            tick(task, isDone, on: ply, of: page)
        } else {
            switch task {
            case .written(let task): toggleTick(on: page, task: task)
            case .typed(let layer, let cell, let paragraph): toggleTick(on: page, layer: layer, cell: cell, paragraph: paragraph)
            }
        }
        return isTicked(task, on: page) == isDone
    }

    private func isTicked(_ task: ListedTask.ID, on page: PageID) -> Bool? {
        guard let content = states[page]?.content else { return nil }
        return ListedTask.all(in: content.revision, on: page, isBoard: isWhiteboard).first { $0.id == task }?.isDone
    }

    /// The ply a task is on, when it is another than the one written on.
    private func ply(of task: ListedTask.ID, on page: PageID) -> PlyID? {
        guard let revision = states[page]?.content?.revision, revision.plies != nil else { return nil }
        return revision.everyPly.first { ply, content in
            ply.id != revision.writtenOn && ListedTask.all(in: content.ink, content.layers, on: page).contains { $0.id == task }
        }?.ply.id
    }

    private func tick(_ task: ListedTask.ID, _ isDone: Bool, on ply: PlyID, of page: PageID) {
        guard let content = states[page]?.content, content.textEditing == nil,
              content.revision.everyPly.contains(where: { $0.ply.id == ply && $0.ply.takesWriting }) else { return }
        change(content.revision.changing(ply) { on in
            let layers = on.layers.map { layer in
                switch task {
                case .written(let task):
                    layer.sticky.map { layer.with($0.with(tucked: $0.tucked.ticking(task, isDone))) } ?? layer
                case .typed(let id, let cell, let paragraph):
                    layer.id == id && !layer.locked ? layer.rewording(in: cell) { $0.ticking(paragraph) } ?? layer : layer
                }
            }
            return PlyContent(ink: task.written.map { on.ink.ticking($0, isDone) } ?? on.ink, layers: layers)
        }, on: page)
    }

    /// The tasks on the pages held now, which are as the person left them,
    /// saved or not.
    package var heldTasks: [PageID: [ListedTask]] {
        var found: [PageID: [ListedTask]] = [:]
        for record in index.pages {
            if case .ready(let content)? = states[record.id] { found[record.id] = ListedTask.all(in: content.revision, on: record.id, isBoard: isWhiteboard) }
        }
        return found
    }
}
