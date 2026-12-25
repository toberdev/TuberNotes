import CoreGraphics
import Foundation
import TNCore

/// A task's identity. It comes from the strokes the task was made of and is
/// never minted, and so do the identities of the two strokes that are its
/// mark, so that two iPads that make one task of the same writing, or tick
/// it, write the same thing (`Docs/Contract.md`, *A task is writing with a
/// circle beside it*).
package struct TaskID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }

    package init(of words: some Sequence<StrokeID>) {
        raw = .named("tubernotes task", words.map(\.raw).sorted { $0.uuidString < $1.uuidString })
    }

    /// The circle beside the words.
    package var circle: StrokeID { StrokeID(.named("tubernotes task circle", [raw])) }
    /// The check over it, which is there while the task is done.
    package var check: StrokeID { StrokeID(.named("tubernotes task check", [raw])) }
}

extension UUID {
    /// The one identity that comes of `what` and `ids`: FNV-1a, 128 bits,
    /// over both.
    static func named(_ what: String, _ ids: [UUID] = []) -> UUID {
        var hash: UInt128 = 0x6c62_272e_07bb_0142_62b8_2175_6295_c58d
        func add(_ bytes: some Sequence<UInt8>) {
            for byte in bytes { hash = (hash ^ UInt128(byte)) &* 0x0000_0000_0100_0000_0000_0000_0000_013B }
        }
        add(what.utf8)
        for id in ids { withUnsafeBytes(of: id.uuid) { add($0) } }
        var bytes = (0..<16).map { UInt8(truncatingIfNeeded: hash >> UInt128(120 - 8 * $0)) }
        // An identity a rule of our own made: version 8, variant 1.
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

/// The day a task is due: a day on the calendar and no moment, so it is the
/// same day wherever the iPad is.
package struct TaskDay: Hashable, Comparable, Sendable, Codable, CustomStringConvertible {
    package let year: Int
    package let month: Int
    package let day: Int

    /// Nil for a day the calendar does not have.
    package init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), day >= 1 else { return nil }
        let first = DateComponents(calendar: Self.calendar, year: year, month: month, day: 1)
        guard let start = first.date, let days = Self.calendar.range(of: .day, in: .month, for: start), days.contains(day) else { return nil }
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` is on where this iPad is.
    package init(_ date: Date) {
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: date)
        year = parts.year!
        month = parts.month!
        day = parts.day!
    }

    /// Of the form `2026-12-24`, which is how it is written down.
    package init?(_ string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2], parts.joined().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        self.init(year: Int(parts[0])!, month: Int(parts[1])!, day: Int(parts[2])!)
    }

    package var description: String {
        func padded(_ number: Int, _ count: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(0, count - digits.count)) + digits
        }
        return "\(padded(year, 4))-\(padded(month, 2))-\(padded(day, 2))"
    }

    private static let calendar = Calendar(identifier: .gregorian)

    /// Its noon here, for a date picker and to be named by.
    package var date: Date { DateComponents(calendar: Self.calendar, year: year, month: month, day: day, hour: 12).date! }

    /// The Monday after it.
    package var nextWeek: TaskDay {
        // Sunday is 1.
        let ahead = (9 - Self.calendar.component(.weekday, from: date)) % 7
        return adding(days: ahead == 0 ? 7 : ahead)
    }

    /// As it is said on `today`: by how near it is, then by its name, then by
    /// its date.
    package func words(from today: TaskDay) -> String {
        switch days(since: today) {
        case 0: "Today"
        case 1: "Tomorrow"
        case -1: "Yesterday"
        case 2...6: date.formatted(.dateTime.weekday(.wide))
        default: year == today.year ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
        }
    }

    package func adding(days: Int) -> TaskDay { TaskDay(Self.calendar.date(byAdding: .day, value: days, to: date)!) }
    package func days(since other: TaskDay) -> Int { Self.calendar.dateComponents([.day], from: other.date, to: date).day! }

    package static func < (a: TaskDay, b: TaskDay) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    package init(from decoder: Decoder) throws {
        let string = try decoder.singleValueContainer().decode(String.self)
        guard let day = TaskDay(string) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no day: \(string)"))
        }
        self = day
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// What a stroke is of a task. A page's ink has it beside each stroke, and
/// every edit that keeps a stroke's identity keeps it.
package struct TaskMark: Sendable, Equatable {
    package enum Part: Sendable, Equatable {
        case word, circle, check
    }

    package let id: TaskID
    package let part: Part
    /// The circle's to hold.
    package let due: TaskDay?

    package init(id: TaskID, part: Part, due: TaskDay? = nil) {
        self.id = id
        self.part = part
        self.due = due
    }
}

/// A task as it is written down: which strokes are its words, and when it is
/// due. Whether it is done is whether its check is on the page.
package struct PageTask: Sendable, Hashable, Codable, Identifiable {
    package let id: TaskID
    /// In one order, whatever order they were written in.
    package let words: [UUID]
    package let due: TaskDay?

    package init(id: TaskID, words: some Sequence<UUID>, due: TaskDay? = nil) {
        self.id = id
        self.words = words.sorted { $0.uuidString < $1.uuidString }
        self.due = due
    }
}

/// The two strokes beside a task's words. Each is a fill like any other to
/// everything a page does with ink, 16 points across about the middle of it
/// and put in its place by its transform alone: its record is the same on
/// every iPad that makes it, and a record is written once.
package enum TaskLook {
    /// Across, in a stroke's own points.
    package static let side = 16.0
    /// The blue a typed checklist is ticked with.
    package static let done = RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0xFF)

    // These are written on people's pages, under identities that come from the
    // task alone: to change a number is to change a stroke that is there. A new
    // look needs new names for the two (`TaskID.circle`, `TaskID.check`).

    private static let outside: [(Int32, Int32)] = [
        (8192, 0), (8122, 1069), (7913, 2120), (7568, 3135), (7094, 4096), (6499, 4987), (5793, 5793), (4987, 6499), (4096, 7094),
        (3135, 7568), (2120, 7913), (1069, 8122), (0, 8192), (-1069, 8122), (-2120, 7913), (-3135, 7568), (-4096, 7094), (-4987, 6499),
        (-5793, 5793), (-6499, 4987), (-7094, 4096), (-7568, 3135), (-7913, 2120), (-8122, 1069), (-8192, 0), (-8122, -1069),
        (-7913, -2120), (-7568, -3135), (-7094, -4096), (-6499, -4987), (-5793, -5793), (-4987, -6499), (-4096, -7094), (-3135, -7568),
        (-2120, -7913), (-1069, -8122), (0, -8192), (1069, -8122), (2120, -7913), (3135, -7568), (4096, -7094), (4987, -6499),
        (5793, -5793), (6499, -4987), (7094, -4096), (7568, -3135), (7913, -2120), (8122, -1069),
    ]
    private static let inside: [(Int32, Int32)] = [
        (7066, 0), (7005, 922), (6825, 1829), (6528, 2704), (6119, 3533), (5606, 4301), (4996, 4996), (4301, 5606), (3533, 6119),
        (2704, 6528), (1829, 6825), (922, 7005), (0, 7066), (-922, 7005), (-1829, 6825), (-2704, 6528), (-3533, 6119), (-4301, 5606),
        (-4996, 4996), (-5606, 4301), (-6119, 3533), (-6528, 2704), (-6825, 1829), (-7005, 922), (-7066, 0), (-7005, -922), (-6825, -1829),
        (-6528, -2704), (-6119, -3533), (-5606, -4301), (-4996, -4996), (-4301, -5606), (-3533, -6119), (-2704, -6528), (-1829, -6825),
        (-922, -7005), (0, -7066), (922, -7005), (1829, -6825), (2704, -6528), (3533, -6119), (4301, -5606), (4996, -4996), (5606, -4301),
        (6119, -3533), (6528, -2704), (6825, -1829), (7005, -922),
    ]
    private static let disc: [(Int32, Int32)] = [
        (8448, 0), (8376, 1103), (8160, 2187), (7805, 3233), (7316, 4224), (6702, 5143), (5974, 5974), (5143, 6702), (4224, 7316),
        (3233, 7805), (2187, 8160), (1103, 8376), (0, 8448), (-1103, 8376), (-2187, 8160), (-3233, 7805), (-4224, 7316), (-5143, 6702),
        (-5974, 5974), (-6702, 5143), (-7316, 4224), (-7805, 3233), (-8160, 2187), (-8376, 1103), (-8448, 0), (-8376, -1103),
        (-8160, -2187), (-7805, -3233), (-7316, -4224), (-6702, -5143), (-5974, -5974), (-5143, -6702), (-4224, -7316), (-3233, -7805),
        (-2187, -8160), (-1103, -8376), (0, -8448), (1103, -8376), (2187, -8160), (3233, -7805), (4224, -7316), (5143, -6702),
        (5974, -5974), (6702, -5143), (7316, -4224), (7805, -3233), (8160, -2187), (8376, -1103),
    ]
    private static let tick: [(Int32, Int32)] = [
        (-233, 1860), (4247, -3486), (4552, -3732), (4927, -3841), (5316, -3799), (5660, -3611), (5905, -3306), (6015, -2930),
        (5972, -2541), (5784, -2198), (602, 3988), (277, 4243), (-123, 4346), (-531, 4279), (-876, 4053), (-3719, 1211), (-3936, 885),
        (-4012, 502), (-3936, 118), (-3719, -208), (-3393, -425), (-3009, -502), (-2625, -425), (-2300, -208),
    ]

    private static func outline(_ rings: [[(Int32, Int32)]]) -> [StrokeSample] {
        rings.enumerated().flatMap { ring, points in
            points.map { StrokeSample(t: UInt32(ring), x: $0.0, y: $0.1, force: 0, altitude: 0, azimuth: 0, roll: 0) }
        }
    }

    package static let circle = outline([outside, inside])
    package static let check = outline([disc, tick])

    /// Whether `stroke` is one of the two, whatever task it is of.
    package static func isMark(_ stroke: InkStroke) -> Bool {
        stroke.isFill && (stroke.samples.count == circle.count && stroke.samples == circle || stroke.samples.count == check.count && stroke.samples == check)
    }

    /// The circle of the task `id`, `words` being all it is made of: in the
    /// color most of them are in, and as old as the last of them, so that what
    /// was put over the words is over it.
    static func circle(of id: TaskID, _ words: [InkStroke], transform: StrokeTransform, hold: InkHold?, due: TaskDay?) -> InkStroke {
        // Of what a stroke keeps for good and nothing that moves with it.
        var samples: [RGBA8: Int] = [:]
        for word in words { samples[word.pen.color, default: 0] += word.pen.kind.isHighlighter ? 0 : word.samples.count }
        let color = samples.max { ($0.value, $1.key.hex) < ($1.value, $0.key.hex) }!.key
        return InkStroke(
            id: id.circle, pen: .fill(color),
            brushVersion: words.map(\.brushVersion).max()!, created: words.map(\.created).max()!,
            transform: transform, samples: circle, mask: [], hold: hold, task: TaskMark(id: id, part: .circle, due: due)
        )
    }

    /// The check over `circle`, and as old: it comes after it in the ink.
    static func check(over circle: InkStroke, of id: TaskID) -> InkStroke {
        InkStroke(
            id: id.check, pen: .fill(done), brushVersion: circle.brushVersion, created: circle.created,
            transform: circle.transform, samples: check, mask: [], hold: circle.hold, task: TaskMark(id: id, part: .check)
        )
    }

    /// `mark` as it was before an eraser grazed it.
    static func unerased(_ mark: InkStroke) -> InkStroke {
        InkStroke(
            id: mark.id, pen: mark.pen, brushVersion: mark.brushVersion, created: mark.created, transform: mark.transform, samples: mark.samples, mask: [],
            hold: mark.hold, task: mark.task
        )
    }
}

extension InkStroke {
    /// What it is of a task and no more: nil for a stroke that is of none.
    package var isTaskMark: Bool { task.map { $0.part != .word } ?? false }
}

extension Ink {
    /// The tasks in it, each with the strokes that are its own, by identity.
    private struct Group {
        var circle: InkStroke?
        var check: InkStroke?
        var words: [InkStroke] = []

        /// Those beside the circle: on the page with it, on one note, or in
        /// one cell.
        var own: [InkStroke] { words.filter { $0.hold?.holder == circle?.hold?.holder } }
        /// Whether it is a task still. An eraser over the middle of the circle
        /// took it, and one that took all the writing took what there was
        /// to do.
        var stands: Bool { circle.map { !$0.isErasedInTheMiddle } ?? false && own.contains(where: \.writes) }
    }

    private var taskGroups: [TaskID: Group] {
        var groups: [TaskID: Group] = [:]
        for stroke in strokes {
            guard let mark = stroke.task else { continue }
            switch mark.part {
            case .word: groups[mark.id, default: Group()].words.append(stroke)
            case .circle: groups[mark.id, default: Group()].circle = stroke
            case .check: groups[mark.id, default: Group()].check = stroke
            }
        }
        return groups
    }

    /// The tasks as they are written down. Asked of ink that is settled.
    package var tasks: [PageTask] {
        guard strokes.contains(where: { $0.task != nil }) else { return [] }
        return taskGroups.compactMap { id, group in
            group.circle.map { PageTask(id: id, words: group.words.map(\.id.raw), due: $0.task?.due) }
        }.sorted { $0.id.raw.uuidString < $1.id.raw.uuidString }
    }

    package func isDone(_ task: TaskID) -> Bool { strokes.contains { $0.id == task.check && $0.task?.id == task } }

    /// The strokes of `task`, its circle and its check among them.
    package func strokes(of task: TaskID) -> [InkStroke] { strokes.filter { $0.task?.id == task } }

    /// The ink with every task in it whole, after a hand has been at it:
    /// a circle that lost its words goes, and words that lost their circle are
    /// writing like any other; a circle or a check an eraser grazed is as it
    /// was; the check is where the circle is. Words that are not where the
    /// circle is, on another note, in another cell or off either, are no part
    /// of the task. A task
    /// whose circle is another stroke now, since it was given another color or
    /// another place in the order, is made again of the words it has.
    package var tasksSettled: Ink { settlingTasks().ink }

    /// The same, and what each stroke that is another now is.
    package func settlingTasks() -> (ink: Ink, renamed: [StrokeID: StrokeID]) {
        guard strokes.contains(where: { $0.task != nil }) else { return (self, [:]) }
        let groups = taskGroups
        var changed: [StrokeID: InkStroke?] = [:]
        for (id, group) in groups {
            guard group.stands, let circle = group.circle, let due = circle.task.map(\.due) else {
                for word in group.words { changed[word.id] = word.with(task: nil) }
                for mark in [group.circle, group.check].compactMap(\.self) { changed[mark.id] = .some(nil) }
                continue
            }
            let own = group.own
            for word in group.words where word.hold?.holder != circle.hold?.holder { changed[word.id] = word.with(task: nil) }
            var now = (id: id, circle: circle)
            if circle.id != id.circle || group.check.map({ $0.id != id.check }) ?? false {
                now.id = TaskID(of: own.map(\.id))
                now.circle = TaskLook.circle(of: now.id, own, transform: circle.transform, hold: circle.hold, due: due)
                changed[circle.id] = now.circle
                for word in own { changed[word.id] = word.with(task: TaskMark(id: now.id, part: .word)) }
            } else if !circle.mask.isEmpty {
                now.circle = TaskLook.unerased(circle)
                changed[circle.id] = now.circle
            }
            guard let check = group.check else { continue }
            let over = TaskLook.check(over: now.circle, of: now.id)
            if over != check { changed[check.id] = over }
        }
        var next = strokes.compactMap { stroke in changed[stroke.id] ?? stroke }
        next = Ink(strokes: next).inOrder.strokes
        guard next != strokes else { return (self, [:]) }
        let renamed = changed.compactMap { was, now in now.flatMap { $0.id == was ? nil : (was, $0.id) } }
        return (Ink(strokes: next), Dictionary(uniqueKeysWithValues: renamed))
    }

    /// The ink of a copy: its tasks are other tasks than those they were
    /// copied from, whether or not the strokes have identities of their own
    /// yet.
    package var tasksParted: Ink {
        guard strokes.contains(where: { $0.task != nil }) else { return self }
        var parted: [TaskID: TaskID] = [:]
        return Ink(strokes: strokes.map { stroke in
            guard let mark = stroke.task else { return stroke }
            let id = parted[mark.id] ?? TaskID()
            parted[mark.id] = id
            return stroke.with(task: TaskMark(id: id, part: mark.part, due: mark.due))
        })
    }

    /// Ink as it was read, with the tasks written down beside it. A stroke is
    /// of one task, the first of two that name it. What is left of one that
    /// another iPad took off goes: a check with no task under it.
    package func marked(_ tasks: [PageTask]) -> Ink {
        guard !tasks.isEmpty || strokes.contains(where: TaskLook.isMark) else { return self }
        var marks: [StrokeID: TaskMark] = [:]
        for task in tasks.sorted(by: { $0.id.raw.uuidString < $1.id.raw.uuidString }) {
            for word in task.words where marks[StrokeID(word)] == nil { marks[StrokeID(word)] = TaskMark(id: task.id, part: .word) }
            marks[task.id.circle] = TaskMark(id: task.id, part: .circle, due: task.due)
            marks[task.id.check] = TaskMark(id: task.id, part: .check)
        }
        return Ink(strokes: strokes.compactMap { stroke in
            if let mark = marks[stroke.id] { return stroke.with(task: mark) }
            return TaskLook.isMark(stroke) ? nil : stroke
        }).tasksSettled
    }
}

private extension InkStroke {
    /// Whether an eraser has been over the middle of it.
    var isErasedInTheMiddle: Bool {
        mask.contains { area in
            let reach = Double(area.radius), places = area.places.map { CGPoint(x: Double($0.x), y: Double($0.y)) }
            return zip(places, places.dropFirst() + places.suffix(1)).contains { from, to in
                let along = CGVector(dx: to.x - from.x, dy: to.y - from.y), length = along.dx * along.dx + along.dy * along.dy
                let t = length == 0 ? 0 : min(max(-(from.x * along.dx + from.y * along.dy) / length, 0), 1)
                return hypot(from.x + t * along.dx, from.y + t * along.dy) <= reach
            }
        }
    }
}
