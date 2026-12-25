import Observation
import SwiftUI
import TNLibrary
import TNModel
import UIKit
import UserNotifications

/// When this iPad reminds a person to review: minutes past midnight, and
/// whether it does.
struct ReminderRecord: Codable, Equatable {
    var isOn = false
    var minutes = 8 * 60

    var isValid: Bool { (0..<24 * 60).contains(minutes) }
}

/// One day's reminder: at when, and how many cards will be due by then if
/// none are reviewed before.
struct ReminderNotice: Equatable {
    let time: DateComponents
    let count: Int

    /// How many days ahead are planned: a person who has not opened the app
    /// for longer than this is not told any more.
    static let days = 14

    /// The days to come with something due, each at the hour set. `forecast`
    /// is how many fall due on each day, today first.
    static func planned(_ forecast: [Int], at minutes: Int, from now: Date, in calendar: Calendar = .current) -> [ReminderNotice] {
        var due = 0
        return forecast.prefix(days).enumerated().compactMap { offset, count in
            due += count
            guard due > 0, let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { return nil }
            var time = calendar.dateComponents([.year, .month, .day], from: day)
            time.hour = minutes / 60
            time.minute = minutes % 60
            // Today's hour may have gone by.
            guard let at = calendar.date(from: time), at > now else { return nil }
            return ReminderNotice(time: time, count: due)
        }
    }

    var words: String { count == 1 ? "1 card is ready to review." : "\(count) cards are ready to review." }
}

/// The reminder to review, by the iPad's own notifications and from this iPad
/// alone. Nothing is asked for until a person turns it on.
@MainActor @Observable
final class StudyReminder: NSObject {
    private(set) var isOn: Bool
    private(set) var minutes: Int
    /// Whether the iPad was told not to let the app send any.
    private(set) var isRefused = false

    @ObservationIgnored private let store = PreferenceDefaults<ReminderRecord>(key: "tn.reminder", .standard)
    @ObservationIgnored private let center: UNUserNotificationCenter?
    @ObservationIgnored private let forecast: @MainActor () -> [Int]
    @ObservationIgnored private let open: @MainActor () -> Void
    @ObservationIgnored private var planning: Task<Void, Never>?
    /// Whether there may be some waiting to be sent.
    @ObservationIgnored private var wasPlanned = true

    private nonisolated static let name = "tn.review."
    static let settings = URL(string: UIApplication.openNotificationSettingsURLString)

    /// `sends` is false in tests, which plan and send nothing.
    init(sends: Bool, forecast: @escaping @MainActor () -> [Int], open: @escaping @MainActor () -> Void) {
        let center: UNUserNotificationCenter? = sends ? .current() : nil
        let record = store.load().flatMap { $0.isValid ? $0 : nil } ?? ReminderRecord()
        isOn = record.isOn
        minutes = record.minutes
        self.center = center
        self.forecast = forecast
        self.open = open
        super.init()
        center?.delegate = self
    }

    var time: Date { Self.time(at: minutes) }

    /// What it does, or why it can't.
    var words: String {
        isRefused ? "TuberNotes can't send notifications. Allow them in Settings to be reminded." : "Once a day, on this iPad, when cards are due."
    }

    /// That hour today, on a day the clocks change too.
    private static func time(at minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
    }

    static func words(for minutes: Int) -> String {
        time(at: minutes).formatted(date: .omitted, time: .shortened)
    }

    func turn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        keep()
        guard isOn, let center else { return plan() }
        Task {
            let isAllowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            isRefused = !isAllowed
            plan()
        }
    }

    func set(_ time: Date) {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
        minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        keep()
        plan()
    }

    private func keep() { store.save(ReminderRecord(isOn: isOn, minutes: minutes)) }

    /// Puts the days ahead in place of those planned before, as every review
    /// and every new card makes them something else.
    func plan() {
        guard let center, isOn || wasPlanned else { return }
        wasPlanned = isOn
        planning?.cancel()
        planning = Task {
            // A sitting's answers come one after another, and are planned once.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let waiting = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.name) }
            center.removePendingNotificationRequests(withIdentifiers: waiting)
            guard isOn else { return }
            isRefused = await center.notificationSettings().authorizationStatus == .denied
            guard !isRefused else { return }
            for (day, notice) in ReminderNotice.planned(forecast(), at: minutes, from: .now).enumerated() {
                let content = UNMutableNotificationContent()
                content.title = "Time to review"
                content.body = notice.words
                content.sound = .default
                try? await center.add(UNNotificationRequest(
                    identifier: "\(Self.name)\(day)", content: content, trigger: UNCalendarNotificationTrigger(dateMatching: notice.time, repeats: false)
                ))
            }
        }
    }
}

extension StudyReminder: UNUserNotificationCenterDelegate {
    /// Nothing comes up over a page being written on: with the app in front it
    /// waits in Notification Center.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier.hasPrefix(Self.name) else { return }
        await opened()
    }

    private func opened() { open() }
}
