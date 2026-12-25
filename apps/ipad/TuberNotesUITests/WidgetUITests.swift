import UIKit
import XCTest

/// The widgets by touch: on a real Home Screen, put there the way Settings says,
/// and a task ticked on one that is ticked in the app.
@MainActor
final class WidgetUITests: XCTestCase {
    private var app: XCUIApplication!
    private let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ library: String, _ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", library, "-TNSeed", "-TNTheme", "slate"] + arguments
        app.launch()
    }

    private func waitFor(_ message: String, for time: TimeInterval = 60, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(time)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    func testEveryWidgetIsDrawnAtEachShape() {
        for shot in ["home", "night", "tinted", "lock", "empty"] {
            launch(UUID().uuidString, "-TNWidgets", shot)
            let quick = app.buttons["Quick note"].firstMatch
            XCTAssertTrue(quick.waitForExistence(timeout: 90), shot)
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = "widgets-\(shot)"
            picture.lifetime = .keepAlways
            add(picture)
        }
    }

    func testSettingsSaysHowOneIsAdded() {
        // A test's library has widgets only with their screen, behind this one.
        launch(UUID().uuidString, "-TNWidgets", "home", "-TNSheet", "settings", "-TNSettingsPage", "home")
        // The seed ends on Review, which puts away what was up before it.
        XCTAssertTrue(app.buttons["Show answer"].firstMatch.waitForExistence(timeout: 90))
        app.buttons["Settings"].firstMatch.tap()
        let page = app.staticTexts["Home"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 30))
        page.tap()
        let line = app.staticTexts["To add a widget, touch and hold your Home Screen, tap Edit, then Add Widget."].firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 60))
        // Asked where it is, since one below the screen has no point to be tapped at.
        func isSeen() -> Bool { line.exists && app.frame.contains(line.frame) }
        // A little at a time, so that it isn't gone past.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)), to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.45))
        for _ in 0..<12 where !isSeen() { from.press(forDuration: 0.05, thenDragTo: to) }
        XCTAssertTrue(isSeen())
    }

    /// The Home Screen is the system's, and its words may change with it.
    func testATaskTickedOnTheHomeScreenIsTickedInTheApp() throws {
        let library = UUID().uuidString
        launch(library, "-TNWidgets", "home")
        XCTAssertTrue(app.buttons["Quick note"].firstMatch.waitForExistence(timeout: 90))
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(home.wait(for: .runningForeground, timeout: 20))

        // As the line in Settings says it.
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        let edit = home.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 20))
        edit.tap()
        let add = home.buttons["Add Widget"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        let search = home.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("TuberNotes")
        let found = home.cells["TuberNotes"].firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 20))
        found.tap()
        for _ in 0..<12 where !home.staticTexts["Tasks"].firstMatch.isHittable { home.swipeLeft() }
        home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget'")).firstMatch.tap()
        home.buttons["Done"].firstMatch.tap()

        let circles = home.switches.matching(NSPredicate(format: "label CONTAINS 'task, ' OR label CONTAINS ', due '"))
        waitFor("a task with its circle is on the Home Screen") { circles.count > 0 }
        let first = circles.firstMatch, name = first.label, count = circles.count
        first.tap()
        waitFor("it goes from the widget once ticked", for: 30) { !home.switches[name].exists || circles.count < count }
        // Back in the app the tick is made, and what the app leaves next has the
        // task only if it was not.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        XCUIDevice.shared.press(.home)
        RunLoop.current.run(until: Date().addingTimeInterval(8))
        XCTAssertFalse(home.switches[name].exists, "it was ticked on its page")
    }
}
