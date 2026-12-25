import UIKit
import XCTest

/// A planner's pages by touch: the calendars' panel, asking and refused, each
/// of its switches and buttons, the dated templates and the date they are of,
/// and leaving the events out of an export. The calendars are made up: the
/// system's own question is not a test's to answer.
@MainActor
final class CalendarUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(_ shot: String, _ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNTheme", "slate", "-TNCalendar", shot,
                               // Which calendars show is remembered on the iPad: as it comes, whatever the last test chose.
                               "-tn.calendars", "none"] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func toggle(_ name: String) -> XCUIElement { app.switches[name].firstMatch }
    /// The system's own switch, which is at the row's end.
    private func flip(_ name: String) { toggle(name).coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }

    private func expect(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 40), message, file: file, line: line)
        // There as its panel begins to come up, and to be touched once it has.
        let until = Date().addingTimeInterval(10)
        while !element.isHittable, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(element.isHittable, "\(message): it can't be reached", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, message, file: file, line: line)
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testThePanel() {
        launch("panel")
        for name in ["Classes", "Labs", "Personal", "Study group"] {
            expect(toggle(name), name)
            XCTAssertEqual(toggle(name).value as? String, "1", name)
        }
        XCTAssertEqual(toggle("Holidays").value as? String, "0")
        flip("Holidays")
        flip("Classes")
        XCTAssertEqual(toggle("Holidays").value as? String, "1")
        XCTAssertEqual(toggle("Classes").value as? String, "0")
        picture("Calendars")
        expect(button("Go to today"), "today's page is here")
        button("Go to today").tap()
        expect(button("Add an account"), "Add an account")
        button("Add an account").tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 20), "it opens Settings")
        app.activate()
        expect(button("Close"), "the panel is still there")
        button("Close").tap()
        XCTAssertTrue(button("Go to today").waitForNonExistence(timeout: 10))
    }

    func testTurningThemOn() {
        launch("ask")
        expect(toggle("Show my calendars"), "one switch")
        picture("Before asking")
        flip("Show my calendars")
        expect(toggle("Classes"), "and then the calendars")
    }

    func testRefused() {
        launch("refused")
        expect(button("Open Settings"), "the way to allow it")
        XCTAssertFalse(toggle("Show my calendars").exists)
        picture("Refused")
        button("Open Settings").tap()
        XCTAssertTrue(XCUIApplication(bundleIdentifier: "com.apple.Preferences").wait(for: .runningForeground, timeout: 20))
    }

    func testThePagesMenuHasThemOnAPlannerAlone() {
        launch("week")
        // Home has a Planner too, its cover, until the notebook has opened.
        expect(button("Undo"), "the notebook is open")
        let name = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Planner' AND selected == true")).firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 40))
        name.tap()
        expect(button("Calendars"), "on a page with a date")
        button("Calendars").tap()
        expect(toggle("Classes"), "the panel")
        XCUIDevice.shared.orientation = .landscapeLeft
        expect(toggle("Classes"), "the panel on its side")
        picture("Calendars in landscape")
        XCUIDevice.shared.orientation = .portrait
    }

    func testADatedTemplate() {
        launch("templates")
        let week = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Calendar week, '")).firstMatch
        XCTAssertTrue(week.waitForExistence(timeout: 40))
        XCTAssertTrue(app.datePickers.firstMatch.exists, "its date can be changed")
        picture("Dated planners")
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Calendar day, '")).firstMatch
        day.tap()
        expect(button("Add after"), "Add")
        button("Add after").tap()
        XCTAssertTrue(button("Add after").waitForNonExistence(timeout: 10))
        picture("A day")
    }

    func testAnExportWithoutThem() {
        launch("week", "-TNSheet", "export")
        expect(button("Export all pages"), "the export panel")
        button("Export all pages").tap()
        let events = app.switches["Include calendar events"].firstMatch
        XCTAssertTrue(events.waitForExistence(timeout: 40), "they can be left out")
        // The system's own switch, which is at the row's end.
        events.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(events.value as? String, "0")
        picture("Export")
    }
}
