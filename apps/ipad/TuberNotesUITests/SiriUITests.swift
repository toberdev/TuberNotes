import UIKit
import XCTest

/// Siri's cards, pressed, and the shortcut Start class. Siri itself can't be
/// asked anything by a test: the cards are shown over the app instead.
@MainActor
final class SiriUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ shot: String, _ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNSiri", shot]
        app.launch()
    }

    private func press(_ button: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(button.waitForExistence(timeout: 90), line: line)
        XCTAssertTrue(button.isHittable, line: line)
        XCTAssertGreaterThanOrEqual(button.frame.height, 43.5, line: line)
        button.tap()
    }

    func testANewNotebookIsOpenedFromItsCard() {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            launch("made", orientation)
            XCTAssertTrue(app.staticTexts["Lab 6"].firstMatch.waitForExistence(timeout: 90))
            press(app.buttons["Open"].firstMatch)
            XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 30), "it is open")
        }
    }

    func testAPageInAnAnswerIsOpened() {
        launch("wrote", .portrait)
        press(app.buttons.matching(NSPredicate(format: "label CONTAINS ', page '")).firstMatch)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 30), "its notebook is open")
    }

    func testStartClassLeavesADatedPageAtTheEnd() {
        launch("startClass", .landscapeLeft)
        XCTAssertTrue(app.buttons["Undo"].firstMatch.waitForExistence(timeout: 90))
        let undo = app.buttons["Undo"].firstMatch, until = Date().addingTimeInterval(60)
        while !undo.isEnabled, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        XCTAssertTrue(undo.isEnabled, "the date can be undone")
        // The microphone is asked for last. Left there, it would lie over the
        // next test too.
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let no = home.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if no.waitForExistence(timeout: 20) { no.tap() }
    }
}
