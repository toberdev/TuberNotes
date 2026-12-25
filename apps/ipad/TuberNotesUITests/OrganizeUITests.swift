import UIKit
import XCTest

/// Side tabs, by touch, on a notebook of made-up lectures.
@MainActor
final class OrganizeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ shot: String) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNOrganize", shot]
        app.launch()
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    // MARK: Side tabs

    func testATabGoesToItsPageAndIsChangedFromItsCard() {
        for turned in [false, true] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            launch("tabs,1")
            let lectures = app.buttons["Lectures"], labs = app.buttons["Labs"]
            XCTAssertTrue(lectures.waitForExistence(timeout: 90), "the tabs never showed")
            waitFor("it opens in the first section") { lectures.isSelected && !labs.isSelected }
            XCTAssertGreaterThanOrEqual(labs.frame.height, 43.5)
            XCTAssertLessThanOrEqual(labs.frame.maxX, app.frame.maxX)
            labs.tap()
            waitFor("a tap goes there") { labs.isSelected && !lectures.isSelected }

            labs.tap()
            let field = app.textFields["Side tab name"]
            XCTAssertTrue(field.waitForExistence(timeout: 10), "a tap on the one being read opens its card")
            field.tap()
            field.typeText(" and reports")
            waitFor("the tab says it as it is typed") { app.buttons["Labs and reports"].exists }
            app.buttons["Delete side tab"].tap()
            let sure = app.alerts.buttons["Delete"]
            XCTAssertTrue(sure.waitForExistence(timeout: 10), "it asks first")
            sure.tap()
            waitFor("it is gone") { !app.buttons["Labs and reports"].exists }
            XCTAssertTrue(lectures.exists)
        }
    }

    func testTheMenuMakesTheFirst() {
        launch("newTab,2")
        let field = app.textFields["Side tab name"]
        XCTAssertTrue(field.waitForExistence(timeout: 90), "the menu never opened on it")
        let add = app.buttons["Add to page 2"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), "the page it was opened on is in sight")
        XCTAssertFalse(add.isEnabled, "not with no name")
        field.tap()
        field.typeText("Lectures")
        add.tap()
        waitFor("it stands at the page") { app.buttons["Lectures"].exists && app.buttons["Lectures"].isSelected }
    }

    // MARK: Tags

    func testATagShowsEveryPlaceThatHasItAndGoesThere() {
        launch("tags,3")
        let tag = app.buttons["Tag, exam 2"]
        XCTAssertTrue(tag.waitForExistence(timeout: 90), "the page's tags never showed")
        XCTAssertTrue(app.buttons["Tag, ask in office hours"].exists)
        XCTAssertLessThanOrEqual(tag.frame.maxX, app.frame.maxX)
        tag.tap()
        let there = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Calculus II, page 7'")).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 20), "its card never showed")
        XCTAssertGreaterThanOrEqual(there.frame.height, 43.5)
        there.tap()
        waitFor("that page has the one tag") { !there.exists && tag.exists && !self.app.buttons["Tag, ask in office hours"].exists }
    }

    func testATagIsRenamedAndDeletedEverywhereFromItsCard() {
        launch("tagCard,3")
        let edit = app.buttons["Edit tag"]
        XCTAssertTrue(edit.waitForExistence(timeout: 90), "its card never showed")
        edit.tap()
        let field = app.textFields["Tag name"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(" and 3\n")
        waitFor("the label says it") { self.app.buttons["Tag, ask in office hours and 3"].exists }
        app.buttons["Delete tag"].tap()
        let sure = app.alerts.buttons["Delete"]
        XCTAssertTrue(sure.waitForExistence(timeout: 10))
        sure.tap()
        waitFor("it is off the page") { !self.app.buttons["Tag, ask in office hours and 3"].exists && self.app.buttons["Tag, exam 2"].exists }
    }

    func testTheMenuPutsOneOnAndTakesItOff() {
        launch("tagMenu,1")
        let field = app.textFields["Tag"]
        XCTAssertTrue(field.waitForExistence(timeout: 90), "the menu never opened on it")
        app.buttons["redo"].tap()
        waitFor("it is on") { self.app.buttons["redo"].isSelected }
        app.buttons["redo"].tap()
        waitFor("and off") { !self.app.buttons["redo"].isSelected }
        field.tap()
        field.typeText("read again\n")
        waitFor("a new one is on the page") { self.app.buttons["read again"].isSelected }
    }

    func testTheLibrarysSearchFindsATag() {
        launch("tagSearch")
        let there = app.buttons.matching(NSPredicate(format: "label ENDSWITH 'Physics lab, page 1'")).firstMatch
        XCTAssertTrue(there.waitForExistence(timeout: 90), "the tag's places never showed")
        there.tap()
        XCTAssertTrue(app.buttons["Tag, exam 2"].waitForExistence(timeout: 30), "it goes there")
    }

    // MARK: Tasks

    func testATaskTickedOnHomeIsTickedOnItsPageAndATapGoesThere() {
        for turned in [false, true] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            launch("homeTasks")
            let typed = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'bring a calculator'")).firstMatch
            XCTAssertTrue(typed.waitForExistence(timeout: 120), "the list never showed")
            XCTAssertGreaterThanOrEqual(typed.frame.height, 43.5)
            XCTAssertLessThanOrEqual(typed.frame.maxX, app.frame.maxX)
            XCTAssertEqual(typed.value as? String, "To do")
            // Its circle, at the row's left end.
            typed.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5)).withOffset(CGVector(dx: 26, dy: 0)).tap()
            waitFor("it is ticked where it is") { typed.value as? String == "Done" }
            app.buttons["View options"].tap()
            app.buttons["Done"].tap()
            waitFor("it is among the done") { typed.exists && typed.value as? String == "Done" }
            app.buttons["View options"].tap()
            app.buttons["Due"].tap()
            waitFor("which has no day") { !typed.exists }
            let written = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Handwritten task, due Today'")).firstMatch
            XCTAssertTrue(written.waitForExistence(timeout: 20))
            written.tap()
            waitFor("its page is there") { self.app.buttons["Exam prep"].isSelected && !written.isHittable }
        }
    }

    func testTheLassosMenuMakesTicksAndRemovesATask() {
        launch("taskLasso")
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 120), "its toolbar never showed")
        more.tap()
        app.buttons["Mark as done"].tap()
        more.tap()
        let undone = app.buttons["Mark as not done"]
        XCTAssertTrue(undone.waitForExistence(timeout: 10), "the menu says what it is now")
        app.buttons["Remove task"].tap()
        more.tap()
        XCTAssertTrue(app.buttons["Make task"].waitForExistence(timeout: 10))
        app.buttons["Make task"].tap()
        more.tap()
        XCTAssertTrue(app.buttons["Remove task"].waitForExistence(timeout: 10))
    }

    func testTheCalendarGivesADayAndTakesItAway() {
        launch("taskDay")
        let none = app.buttons["No day"]
        XCTAssertTrue(none.waitForExistence(timeout: 120), "the calendar never showed")
        none.tap()
        waitFor("it has none to take away") { !none.exists }
    }
}
