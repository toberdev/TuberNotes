import XCTest

/// The keys, which only a UI test can press, over notebooks written by
/// `FindShots`: ⌘F at home, a page opened where the words are, then ⌘F in the
/// notebook.
///
/// No more than that, because a caret blinks and XCTest gives each step
/// beside one a minute to stop. What the panel does is `NotebookFindTests`'.
@MainActor
final class FindUITests: XCTestCase {
    func testTheKeysThatFind() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNSearch", "", "-TNTheme", "slate", "-TNLibraryView", "tabs"]
        app.launch()
        // Its cover, which is a button named for it.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Problem map'")).firstMatch.waitForExistence(timeout: 60))
        // Both notebooks the seed leaves open are in before anything is typed.
        XCTAssertTrue(app.buttons["Close Homework"].waitForExistence(timeout: 30))

        // The first key a test sends only has the menu built: a person's ⌘
        // is down before the letter is.
        let field = app.searchFields.firstMatch
        app.typeKey("f", modifierFlags: .command)
        if !field.waitForExistence(timeout: 5) { app.typeKey("f", modifierFlags: .command) }
        XCTAssertTrue(field.waitForExistence(timeout: 30), "⌘F brings out the search field")
        // It is there before it takes typing, and says what was typed a moment
        // after it was.
        XCTAssertTrue(app.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch.waitForExistence(timeout: 30), "it takes the typing")
        app.typeText("converge")
        let typed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'converge'"), object: field)
        XCTAssertEqual(XCTWaiter().wait(for: [typed], timeout: 20), .completed, "and the typing goes into it, not \(field.value ?? "")")
        let result = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Calculus II · page 3'")).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 180), "pages are read while the search is out, and join it")
        result.tap()

        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 30), "the notebook is open")
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5), "and the keyboard stays behind")
        app.typeKey("f", modifierFlags: .command)
        XCTAssertTrue(app.textFields["Find in notebook"].waitForExistence(timeout: 30), "⌘F opens Find")
    }
}
