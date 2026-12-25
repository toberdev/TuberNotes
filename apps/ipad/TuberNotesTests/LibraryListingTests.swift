import SwiftUI
import Testing
import UIKit
@testable import TuberNotes

/// What Home's listing works out for itself: how many covers a row holds,
/// which decides whether Jump back in would only repeat them, and the
/// words its dates are given in.
@Suite("Home: the listing")
@MainActor
struct LibraryListingTests {
    /// The tops of the cells a grid laid out, by index.
    @MainActor
    private final class Tops {
        var byIndex: [Int: CGFloat] = [:]
    }

    @Test(
        "One row of covers is as many as the grid lays side by side, either side of each step",
        // Each step is n covers of 160 and the 24 between them.
        arguments: [150, 343, 345, 527, 529, 711, 713, 1071, 1073] as [CGFloat]
    )
    func coversPerRowIsTheGrids(width: CGFloat) async throws {
        let tops = Tops()
        let grid = LazyVGrid(columns: LibraryView.columns, spacing: 24) {
            ForEach(0..<16, id: \.self) { index in
                Color.gray
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { tops.byIndex[index] = $0 }
            }
        }
        .frame(width: width)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1200, height: 3000)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: grid)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        let expected = LibraryView.coversPerRow(across: width)
        let deadline = ContinuousClock.now + .seconds(3)
        while tops.byIndex.count < expected + 1, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let first = try #require(tops.byIndex.values.min())
        let inFirstRow = tops.byIndex.values.count { abs($0 - first) < 0.5 }
        #expect(inFirstRow == expected)
    }

    private static let utc = TimeZone(identifier: "UTC")!

    private static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar
    }

    private let dates = LibraryDates(locale: Locale(identifier: "en_US"), calendar: Self.gregorian)

    @Test("Today and yesterday go by name and to the minute")
    func todayAndYesterday() throws {
        let now = Date.now
        let yesterday = try #require(Self.gregorian.date(byAdding: .day, value: -1, to: now))
        #expect(dates.listed(now).hasPrefix("Today at "))
        #expect(dates.listed(yesterday).hasPrefix("Yesterday at "))
    }

    @Test("Earlier this year goes by its day, and an earlier year with the year")
    func earlierDays() throws {
        let calendar = Self.gregorian
        let year = calendar.component(.year, from: .now)
        let lastYear = try #require(calendar.date(from: DateComponents(year: year - 1, month: 3, day: 7, hour: 9)))
        #expect(dates.listed(lastYear) == "Mar 7, \(year - 1)")
        // A day of this year before yesterday, which the first days of
        // January do not have.
        let early = try (1...3).map { day in
            try #require(calendar.date(from: DateComponents(year: year, month: 1, day: day, hour: 9)))
        }
        if let thisYear = early.first(where: { !calendar.isDateInToday($0) && !calendar.isDateInYesterday($0) && $0 < .now }) {
            let day = calendar.component(.day, from: thisYear)
            #expect(dates.listed(thisYear) == "Jan \(day)")
        }
    }

    @Test("The exact date is the day and the minute")
    func exactDate() throws {
        let date = try #require(Self.gregorian.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 15, minute: 1)))
        // The locale puts a narrow space before PM.
        #expect(dates.exact(date).replacingOccurrences(of: "\u{202F}", with: " ") == "Dec 18, 2026 at 3:01 PM")
    }
}
