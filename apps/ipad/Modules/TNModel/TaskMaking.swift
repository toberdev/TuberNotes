import CoreGraphics
import Foundation

/// Making a task of writing on a page, and what a person does with one.
extension Ink {
    /// The page's ink with each of `groups` a task, and which they are; nil
    /// when none of them has any writing in it. Writing that is of a task
    /// already brings the rest of it along, and its day, and the two are one
    /// from then on. Of writing partly on a sticky note or in several cells,
    /// what is where the first of it is.
    package func makingTasks(_ groups: [[StrokeID]], on page: PageGeometry, _ layers: [Layer]) -> (ink: Ink, made: [TaskID])? {
        var next = self, made: [TaskID] = []
        for group in groups {
            guard let one = next.makingTask(of: Set(group), on: page, layers) else { continue }
            next = one.ink
            made.append(one.made)
        }
        return made.isEmpty ? nil : (next, made)
    }

    private func makingTask(of ids: Set<StrokeID>, on page: PageGeometry, _ layers: [Layer]) -> (ink: Ink, made: TaskID)? {
        let joined = Set(strokes.lazy.filter { ids.contains($0.id) }.compactMap { $0.task?.id })
        var words = strokes.filter { stroke in
            !stroke.isFill && stroke.isVisible && (ids.contains(stroke.id) || stroke.task.map { joined.contains($0.id) } ?? false)
        }
        guard let first = words.first(where: \.writes) else { return nil }
        words.removeAll { $0.hold?.holder != first.hold?.holder }
        let due = strokes.compactMap { $0.task.flatMap { joined.contains($0.id) ? $0.due : nil } }.min()
        let mine = Set(words.map(\.id)), rest = strokes.filter { !mine.contains($0.id) && !($0.task.map { joined.contains($0.id) } ?? false && $0.isTaskMark) }
        guard let place = TaskPlace(beside: words, among: rest, on: page).transform else { return nil }
        let id = TaskID(of: words.map(\.id))
        var circle = TaskLook.circle(of: id, words, transform: place, hold: nil, due: due)
        if let hold = first.hold {
            guard let held = layers.first(where: { $0.id == hold.layer }).flatMap({ $0.paper(of: hold.cell) }).flatMap(circle.held) else { return nil }
            circle = held
        }
        var next: [InkStroke] = [], last = 0
        for stroke in strokes {
            if mine.contains(stroke.id) {
                next.append(stroke.with(task: TaskMark(id: id, part: .word)))
                last = next.count
            } else if !(stroke.task.map { joined.contains($0.id) } ?? false) {
                next.append(stroke)
            } else if !stroke.isTaskMark {
                next.append(stroke.with(task: nil))
            }
        }
        next.insert(circle, at: last)
        return (Ink(strokes: next).inOrder, id)
    }

    /// Ticked, or not again.
    package func ticking(_ task: TaskID, _ isDone: Bool) -> Ink {
        guard self.isDone(task) != isDone, let at = strokes.firstIndex(where: { $0.id == task.circle && $0.task?.id == task }) else { return self }
        var next = strokes
        if isDone { next.insert(TaskLook.check(over: strokes[at], of: task), at: at + 1) } else { next.removeAll { $0.id == task.check } }
        return Ink(strokes: next).inOrder
    }

    package func giving(_ day: TaskDay?, to tasks: Set<TaskID>) -> Ink {
        Ink(strokes: strokes.map { stroke in
            guard let mark = stroke.task, mark.part == .circle, tasks.contains(mark.id), mark.due != day else { return stroke }
            return stroke.with(task: TaskMark(id: mark.id, part: .circle, due: day))
        })
    }

    /// Writing like any other again, with no circle.
    package func unmaking(_ tasks: Set<TaskID>) -> Ink {
        Ink(strokes: strokes.compactMap { stroke in
            guard let mark = stroke.task, tasks.contains(mark.id) else { return stroke }
            return mark.part == .word ? stroke.with(task: nil) : nil
        })
    }

    /// The writing with nothing in it a task.
    package var withoutTasks: Ink { unmaking(Set(strokes.lazy.compactMap { $0.task?.id })) }

    /// What a loop that caught `caught` takes: with all of a task's words,
    /// its circle; with some of them, those alone; and with the circle and
    /// nothing else, the task.
    package func takingTasksWhole(_ caught: Set<StrokeID>) -> Set<StrokeID> {
        var groups: [TaskID: (marks: [StrokeID], words: [StrokeID])] = [:]
        for stroke in strokes where stroke.task != nil && stroke.isVisible {
            let mark = stroke.task!
            if mark.part == .word { groups[mark.id, default: ([], [])].words.append(stroke.id) } else { groups[mark.id, default: ([], [])].marks.append(stroke.id) }
        }
        guard !groups.isEmpty else { return caught }
        let marks = Set(groups.values.lazy.flatMap(\.marks)), isMarksAlone = caught.isSubset(of: marks)
        var taken = caught
        for group in groups.values {
            if caught.isSuperset(of: group.words) || isMarksAlone && !caught.isDisjoint(with: group.marks) {
                taken.formUnion(group.marks)
                taken.formUnion(group.words)
            } else {
                taken.subtract(group.marks)
            }
        }
        return taken
    }

    /// The task whose circle is within `reach` of `point`, the nearest one.
    package func task(at point: CGPoint, within reach: Double) -> TaskID? {
        var nearest: (task: TaskID, distance: Double)?
        for stroke in strokes {
            guard let mark = stroke.task, mark.part == .circle else { continue }
            let transform = stroke.transform.affine, middle = CGPoint(x: transform.tx, y: transform.ty)
            let distance = hypot(point.x - middle.x, point.y - middle.y), radius = TaskLook.side / 2 * InkStroke.scale(of: transform)
            guard distance <= max(reach, radius), distance < nearest?.distance ?? .infinity else { continue }
            nearest = (mark.id, Double(distance))
        }
        return nearest?.task
    }

    /// Whether any of `ids` is writing that is of no task yet.
    package func canMakeTask(of ids: Set<StrokeID>) -> Bool { strokes.contains { ids.contains($0.id) && $0.task == nil && $0.writes } }

    /// The tasks whose words or circle are among `ids`.
    package func tasks(among ids: Set<StrokeID>) -> Set<TaskID> { Set(strokes.lazy.filter { ids.contains($0.id) }.compactMap { $0.task?.id }) }

    /// The writing among `ids` a line at a time, for a task of each: what is on
    /// no line goes with the nearest. One line for writing with no lines.
    package func writtenLines(among ids: Set<StrokeID>) -> [[StrokeID]] {
        let writing = strokes.filter { ids.contains($0.id) && !$0.isFill && $0.isVisible }
        guard let found = HandwrittenLines(writing.map(WritingMark.init)), found.lines.count > 1 else { return writing.isEmpty ? [] : [writing.map(\.id)] }
        var lines = found.lines.map { $0.words.flatMap(\.marks) }
        for mark in found.alone {
            let box = writing[mark].bounds
            let nearest = found.lines.indices.min { abs(found.lines[$0].foot - box.midY) < abs(found.lines[$1].foot - box.midY) }!
            lines[nearest].append(mark)
        }
        return lines.map { $0.sorted().map { writing[$0].id } }
    }
}

extension Layer {
    /// The same of what is folded away in it.
    package var withoutTasks: Layer {
        guard let note = sticky, !note.tucked.tasks.isEmpty else { return self }
        return with(note.with(tucked: note.tucked.withoutTasks))
    }
}

extension [InkStroke] {
    /// A task's writing as a list shows it: on one line, each it was written
    /// on after the one before, and upright however the sticky note it is on
    /// lies. With the height of its small letters.
    package var onOneLine: (strokes: [InkStroke], letter: Double) {
        let own = map(\.filed), groups = Ink(strokes: own).writtenLines(among: Set(own.map(\.id)))
        let byID = Dictionary(uniqueKeysWithValues: own.map { ($0.id, $0) })
        let whole = own.reduce(CGRect.null) { $0.union($1.bounds) }
        var placed: [InkStroke] = [], letter = 0.0, end: Double?
        for group in groups {
            let strokes = group.compactMap { byID[$0] }, box = strokes.reduce(CGRect.null) { $0.union($1.bounds) }
            guard !box.isNull else { continue }
            let line = HandwrittenLines(strokes.map(WritingMark.init)), first = line?.lines.first
            let height = first?.height ?? box.height, foot = first.map { $0.foot(at: box.midX) } ?? box.maxY
            letter = Swift.max(letter, height)
            let isBackward = line?.runsLeft ?? false
            let x = end.map { isBackward ? $0 - box.maxX : $0 - box.minX } ?? 0
            let move = CGAffineTransform(translationX: x, y: -foot)
            placed += strokes.compactMap { $0.transformed(by: move) }
            end = isBackward ? box.minX + x - 1.6 * height : box.maxX + x + 1.6 * height
        }
        return (placed, letter > 0 ? letter : Swift.max(whole.isNull ? 1 : whole.height, 1))
    }
}

/// Where a task's circle goes: before the first line of its words, as tall as
/// a line of small letters and a half more, clear of what is written there.
struct TaskPlace {
    let middle: CGPoint
    let side: Double

    init(beside words: [InkStroke], among others: [InkStroke], on page: PageGeometry) {
        let bounds = words.reduce(CGRect.null) { $0.union($1.bounds) }
        let least = page.isBoard ? 0 : 12.0
        let line: CGRect, runsLeft: Bool
        if let found = HandwrittenLines(words.map(WritingMark.init)), let first = found.lines.first {
            runsLeft = found.runsLeft
            let edge = runsLeft ? first.right : first.left
            side = max(least, 1.9 * first.height)
            line = CGRect(x: first.left, y: first.foot(at: edge) - first.height / 2, width: first.right - first.left, height: 0)
        } else {
            runsLeft = false
            side = min(max(least, bounds.height), page.isBoard ? .infinity : 24)
            line = CGRect(x: bounds.minX, y: bounds.minY + side / 2, width: bounds.width, height: 0)
        }
        let side = side, gap = side / 2, half = side / 2, y = line.minY
        let rect = page.rect
        let room = (from: rect.minX + 2 + half, to: rect.maxX - 2 - half)
        // Past a number or a bullet that was not among the words, and not past
        // another column.
        let near = others.map(\.bounds).filter { !$0.isNull && $0.minY < y + half && $0.maxY > y - half }
        func clear(from start: Double, going way: Double) -> Double? {
            var x = start
            for _ in 0...near.count {
                guard x >= room.from, x <= room.to, abs(x - start) <= 4 * side else { return nil }
                let place = CGRect(x: x - half, y: y - half, width: side, height: side)
                guard let blocked = near.first(where: { $0.intersects(place) }) else { return x }
                x = way < 0 ? blocked.minX - gap - half : blocked.maxX + gap + half
            }
            return nil
        }
        let before = line.minX - gap - half, after = line.maxX + gap + half
        let first = runsLeft ? (after, 1.0) : (before, -1.0), second = runsLeft ? (before, -1.0) : (after, 1.0)
        let x = clear(from: first.0, going: first.1) ?? clear(from: second.0, going: second.1) ?? min(max(first.0, room.from), room.to)
        middle = CGPoint(x: x, y: min(max(y, rect.minY + 2 + half), rect.maxY - 2 - half))
    }

    var transform: StrokeTransform? {
        let scale = side / TaskLook.side
        return StrokeTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: middle.x, ty: middle.y))
    }
}
