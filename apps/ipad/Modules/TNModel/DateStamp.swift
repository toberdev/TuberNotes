import Foundation

/// The ways Insert writes the date and the time. What comes out is words, and
/// nothing on the page remembers that they were a date.
package enum DateStamp: String, Sendable, Codable, CaseIterable {
    /// The day with its weekday, and the time.
    case dayAndTime
    /// The day in full.
    case day
    /// 2026-12-22, wherever the iPad is: it sorts, and reads one way.
    case numeric
    case time

    /// `date` in the words, the order and the clock of `locale`, in
    /// `calendar` and its time zone. `numeric` is the same everywhere: the
    /// Gregorian year, month and day.
    package func words(for date: Date, locale: Locale = .current, calendar: Calendar = .current) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        return switch self {
        case .dayAndTime: date.formatted(style.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
        case .day: date.formatted(style.month(.wide).day().year())
        case .numeric: date.formatted(Date.ISO8601FormatStyle(timeZone: calendar.timeZone).year().month().day())
        case .time: date.formatted(style.hour().minute())
        }
    }
}
