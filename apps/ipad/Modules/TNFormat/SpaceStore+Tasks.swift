import CoreGraphics
import Foundation
import TNModel

/// The tasks on a page or a board: two fields of the page's own for each, so
/// that a task made, one taken off and a day given on two iPads at once are
/// all kept (`Docs/Format.md`, *What the app's objects are*). The strokes they
/// are made of are ink like any other.
extension SpaceStore {
    private static func field(of task: TaskID) -> String { Field.task + task.raw.uuidString.lowercased() }
    private static func dueField(of task: TaskID) -> String { Field.due + task.raw.uuidString.lowercased() }

    /// The tasks `node`, a page or a board, says it has. One that does not
    /// read is passed over, and left as it is held.
    static func tasks(on node: SpaceNode) -> [PageTask] {
        node.fields.compactMap { field, value -> PageTask? in
            guard field.hasPrefix(Field.task), let id = UUID(uuidString: String(field.dropFirst(Field.task.count))).map(TaskID.init(raw:)),
                  Self.field(of: id) == field, !value.isEmpty, value.count.isMultiple(of: 16) else { return nil }
            let words = stride(from: value.startIndex, to: value.endIndex, by: 16).compactMap { UUID(sixteen: Data(value[$0..<$0 + 16])) }
            return PageTask(id: id, words: words, due: node.fields[dueField(of: id)].flatMap { TaskDay(String(decoding: $0, as: UTF8.self)) })
        }.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    /// The sets that make the tasks on `page` `tasks`, a field for each thing
    /// that changed.
    static func taskSets(_ tasks: [PageTask], on page: UUID, held: SpaceNode?, into sets: inout SpaceSets) {
        let there = Dictionary(uniqueKeysWithValues: (held.map(Self.tasks(on:)) ?? []).map { ($0.id, $0) })
        for task in tasks {
            if there[task.id]?.words != task.words { sets.set(page, field(of: task.id), task.words.reduce(into: Data()) { $0 += $1.sixteen }) }
            // A day a task that is gone had is no day of one made again of the
            // same words.
            let day = task.due.map { Data($0.description.utf8) }
            if held?.fields[dueField(of: task.id)] != day { sets.set(page, dueField(of: task.id), day) }
        }
        let wanted = Set(tasks.map(\.id))
        for id in there.keys.sorted(by: { $0.raw.uuidString < $1.raw.uuidString }) where !wanted.contains(id) {
            sets.set(page, field(of: id), nil)
            if held?.fields[dueField(of: id)] != nil { sets.set(page, dueField(of: id), nil) }
        }
    }

    /// Every task in `document` as it was last saved, by the page it is on, but
    /// for the pages in its trash. No page's ink is read: a task's place and
    /// whether it is done are asked of its circle and its check alone.
    package func listedTasks(of document: NotebookID) throws(FormatFault) -> [PageID: [ListedTask]] {
        let whole: [SpaceNode], plies: [UUID: SpaceNode]
        var placed: [SpaceNode]
        do {
            whole = try space.tree(document.raw, depth: 1)
            placed = try space.placedBelow(document.raw, Kind.layer)
            plies = Dictionary(uniqueKeysWithValues: try space.placedBelow(document.raw, Kind.ply).map { ($0.id, $0) })
            for page in Set(plies.values.compactMap(\.parent)) { placed += try space.placedBelow(page, Kind.layer) }
        } catch {
            throw .space(error)
        }
        /// The page what is under `id` is on, and whether that is hidden or
        /// locked: a page's own ply has nothing under it but its name.
        func home(_ id: UUID) -> (page: PageID, isHidden: Bool, isLocked: Bool) {
            let ply = plies[id] ?? plies[PlyID(ownOf: PageID(raw: id)).raw]
            return (PageID(raw: ply?.parent ?? id), ply?.fields[Field.hidden] != nil, ply?.fields[Field.locked] != nil)
        }
        let isBoards = whole.first?.kind == Kind.whiteboard
        var found: [PageID: [ListedTask]] = [:]
        // From a point of what holds ink to the page's, and what that is on, by
        // what the ink is under.
        var papers: [UUID: (toPage: CGAffineTransform, under: UUID)] = [:]
        for node in placed {
            guard let body = node.fields[Field.layer], let under = node.parent, Self.mayHaveChecklist(body) || Self.holdsInk(body),
                  case .success(let layer)? = try? self.layer(LayerID(raw: node.id), body) else { continue }
            if layer.sticky != nil { papers[node.id] = (layer.paperToPage, under) }
            for (id, holder) in layer.table == nil ? [:] : [layer].holders { papers[id] = layer.paper(of: holder.cell).map { ($0.toPage, under) } }
            let home = home(under)
            if !isBoards, !home.isHidden { found[home.page, default: []] += ListedTask.typed(in: layer, on: home.page, isLocked: home.isLocked) }
        }
        do {
            let listed = whole.dropFirst().filter { $0.kind == Kind.page || $0.kind == Kind.board }
                .map { (page: PageID(raw: $0.id), tasks: Self.tasks(on: $0)) }
            let there = try space.living(listed.flatMap(\.tasks).flatMap { [$0.id.circle, $0.id.check] + $0.words.map(StrokeID.init) })
            for (page, tasks) in listed {
                for task in tasks {
                    guard let circle = there[task.id.circle], task.words.contains(where: { there[StrokeID($0)] != nil }) else { continue }
                    let paper = papers[circle.under], home = home(paper?.under ?? circle.under)
                    guard !home.isHidden else { continue }
                    let top = circle.transform.affine.concatenating(paper?.toPage ?? .identity).ty
                    found[page, default: []].append(ListedTask(page: page, words: .written(task), isDone: there[task.id.check] != nil, isLocked: home.isLocked, top: top))
                }
            }
            return found.compactMapValues { $0.isEmpty ? nil : $0.inPageOrder }
        } catch {
            throw .space(error)
        }
    }

    /// Whether the library had a task when they were last listed, so that the
    /// place for them is there before they have been. This device's alone.
    package var hadTasks: Bool { localValue(Self.hadTasksKey) != nil }
    package func setHadTasks(_ hadTasks: Bool) throws(FormatFault) {
        if hadTasks != self.hadTasks { try setLocalValue(hadTasks ? Data("true".utf8) : nil, for: Self.hadTasksKey) }
    }
    private static let hadTasksKey = "tasks"

    /// Whether a layer's bytes could have a checklist in them: most text has
    /// none, and is not read to find that out.
    /// Whether they are a sticky note's or a table's.
    private static func holdsInk(_ body: Data) -> Bool { ["\"sticky\"", "\"table\""].contains { body.range(of: Data($0.utf8)) != nil } }
    private static func mayHaveChecklist(_ body: Data) -> Bool {
        [#""todo""#, #""done""#, "[ ] ", "[x] ", "[X] "].contains { body.range(of: Data($0.utf8)) != nil }
    }
}
