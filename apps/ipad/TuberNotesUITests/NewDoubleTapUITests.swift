import XCTest

/// New's taps, delivered by the system as a person's finger would: the
/// first opens the menu at once, a second close behind it makes a quick
/// note, and a slow second only puts the menu away.
@MainActor
final class NewDoubleTapUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
        XCTAssertTrue(newButton.waitForExistence(timeout: 30), "Home never showed New")
    }

    private var newButton: XCUIElement { app.buttons["New"].firstMatch }
    private var quickNoteTile: XCUIElement { app.buttons["Quick note"].firstMatch }
    private var editor: XCUIElement { app.buttons["Fountain pen"].firstMatch }

    func testDoubleTapMakesAQuickNote() {
        choose("Quick note")
        doubleTapNew(for: editor)
        XCTAssertTrue(editor.waitForExistence(timeout: 30), "a double tap on New opened no quick note")
        XCTAssertFalse(quickNoteTile.exists, "New's menu stayed out over the quick note")
    }

    func testDoubleTapOpensAWhiteboardsSetupWhenItIsSetTo() {
        choose("Whiteboard")
        doubleTapNew(for: app.staticTexts["New whiteboard"])
        XCTAssertTrue(app.staticTexts["New whiteboard"].waitForExistence(timeout: 30), "a double tap on New opened no whiteboard's setup")
        XCTAssertFalse(editor.exists, "a double tap on New made a quick note as well")
        choose("Quick note")
    }

    /// Five times at most, while it has only opened the menu or put it away: on
    /// a busy Mac the second tap can come too late to be a double tap's.
    private func doubleTapNew(for made: XCUIElement) {
        for _ in 0..<5 {
            newButton.doubleTap()
            if made.waitForExistence(timeout: 8) { return }
            if quickNoteTile.exists {
                newButton.tap()
                _ = quickNoteTile.waitForNonExistence(timeout: 5)
            }
        }
    }

    /// Settings' Double-tap New, whatever a run cut short left it on, and
    /// back at Home.
    private func choose(_ new: String) {
        app.terminate()
        app.launchArguments = ["-TNSheet", "settings", "-TNSettingsPage", "home"]
        app.launch()
        let row = app.buttons["Double-tap New"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30), "Settings never showed Double-tap New")
        if row.value as? String != new {
            row.tap()
            app.buttons[new].firstMatch.tap()
            let isChosen = expectation(for: NSPredicate(format: "value == %@", new), evaluatedWith: row)
            wait(for: [isChosen], timeout: 10)
        }
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(newButton.waitForExistence(timeout: 30))
        app.launchArguments = []
    }

    func testSlowSecondTapOnlyPutsTheMenuAway() {
        newButton.tap()
        XCTAssertTrue(quickNoteTile.waitForExistence(timeout: 30), "the first tap did not put the menu out")
        Thread.sleep(forTimeInterval: 0.8)
        newButton.tap()
        XCTAssertTrue(quickNoteTile.waitForNonExistence(timeout: 2), "a slow second tap left the menu out")
        XCTAssertFalse(editor.exists, "a slow second tap made a notebook")
        newButton.tap()
        XCTAssertTrue(quickNoteTile.waitForExistence(timeout: 30), "the menu did not come out again")
    }
}
