import Foundation
import TNModel

/// The widgets at one moment: what the app left, with what was ticked since
/// drawn over it.
struct GlanceMoment: Equatable, Sendable {
    let date: Date
    /// Nil until the app has left something.
    var glance: Glance?
    var ticks: [GlanceTick] = []

    /// How long a task that was just ticked stays, so a slip can be put right
    /// and the rows don't move from under a finger.
    static let lingers: TimeInterval = 5

    var today: TaskDay { TaskDay(date) }

    private func tick(on task: Glance.Task) -> GlanceTick? { ticks.last { $0.task == task.id } }
    func isDone(_ task: Glance.Task) -> Bool { tick(on: task)?.isDone ?? false }

    /// The tasks there are to do, and those ticked a moment ago.
    var tasks: [Glance.Task] {
        (glance?.tasks ?? []).filter { task in
            guard let tick = tick(on: task), tick.isDone else { return true }
            return date < tick.made.addingTimeInterval(Self.lingers)
        }
    }

    /// How many there are to do.
    var toDo: Int { (glance?.toDo ?? 0) - (glance?.tasks ?? []).count { isDone($0) } }

    var due: Int { glance?.dueCount(on: date) ?? 0 }

    /// The moments from `now` at which a widget looks different by itself: as
    /// what was ticked leaves it, at each midnight, by which a due day is
    /// called something else, and at each hour cards come due.
    static func ahead(from now: Date, _ glance: Glance?, _ ticks: [GlanceTick], in calendar: Calendar = .current) -> [GlanceMoment] {
        var dates: Set<Date> = [now]
        if let last = ticks.filter(\.isDone).map({ $0.made.addingTimeInterval(lingers) }).max(), last > now { dates.insert(last) }
        for day in 1...Glance.days {
            if let midnight = calendar.date(byAdding: .day, value: day, to: calendar.startOfDay(for: now)) { dates.insert(midnight) }
        }
        for due in glance?.due ?? [] where due.count > 0 {
            let start = due.day.start(in: calendar)
            if start > now { dates.insert(start) }
        }
        return dates.sorted().map { GlanceMoment(date: $0, glance: glance, ticks: ticks) }
    }
}
