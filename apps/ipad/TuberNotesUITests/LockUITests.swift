import UIKit
import XCTest

/// Locked notebooks by touch: every button of the lock's windows, of the cover
/// over a notebook, and of the menus that lock one. A script answers in place
/// of Face ID, which a simulator has nobody for.
@MainActor
final class LockUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ shot: String, owner: String, _ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNLock", shot, "-TNOwner", owner] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func words(_ start: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
    private var journal: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Journal'")).firstMatch }

    private func expect(_ element: XCUIElement, _ message: String, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), message, line: line)
        // It is there from the first frame of what it comes in with.
        waitFor("\(message): it can't be reached", line: line) { element.frame.width > 0 && app.frame.intersects(element.frame) && element.isHittable }
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, message, line: line)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(element.frame), "\(message): it is cut off", line: line)
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    /// A window's buttons are said to be where they end up from its first
    /// frame, and a tap there before they are misses.
    private func arrive() { RunLoop.current.run(until: Date().addingTimeInterval(1)) }

    private func choose(_ row: String, of cover: XCUIElement) {
        guard let frame = cover.frameAtRest(in: app) else { return XCTFail("nothing to hold for \(row)") }
        app.place(CGPoint(x: frame.midX, y: frame.midY)).press(forDuration: 1)
        // The system's own menu, whose rows are 38 points tall on iPadOS 26.
        XCTAssertTrue(button(row).waitForExistence(timeout: 30), "\(row) in the notebook's menu")
        arrive()
        button(row).tap()
    }

    func testACanceledOneIsAskedAgainFromTheWindowAndOpens() {
        for turned in [false, true] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            launch("home", owner: "canceledOnce")
            expect(journal, "it is on Home by its name")
            XCTAssertFalse(app.staticTexts["Nobody reads this"].exists)
            journal.tap()
            XCTAssertTrue(words("Journal is locked").waitForExistence(timeout: 20), "the window comes once the system's question was put away")
            for name in ["Use Face ID", "Use passcode", "Cancel"] { expect(button(name), name) }
            button("Cancel").tap()
            waitFor("it goes and nothing opened") { !self.button("Use passcode").exists && self.journal.isHittable }
            journal.tap()
            waitFor("and now it opens") { self.button("Undo").exists }
        }
    }

    func testAWrongFaceSaysSo() {
        launch("ask", owner: "failed")
        XCTAssertTrue(words("Face ID didn't recognize you.").waitForExistence(timeout: 90))
        button("Use passcode").tap()
        waitFor("still asked") { self.button("Use passcode").isEnabled && self.words("Journal is locked").exists }
        button("Cancel").tap()
        waitFor("Home is there") { self.journal.isHittable }
    }

    func testLockingOneFromItsMenu() {
        launch("home", owner: "yes")
        // On a small screen it is below what Home shows. How many say they are
        // locked tells whether it is.
        let lecture = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lecture'")).firstMatch, locked = app.staticTexts.matching(NSPredicate(format: "label == 'Locked'"))
        XCTAssertTrue(journal.waitForExistence(timeout: 90))
        // By its frame: whether it can be hit is a failure of its own while it
        // is still below the screen.
        XCTAssertNotNil(journal.frameAtRest(in: app), "Home has arrived")
        func isInSight() -> Bool { lecture.exists && !lecture.frame.isEmpty && app.frame.insetBy(dx: 0, dy: 80).contains(lecture.frame) }
        for _ in 0..<4 where !isInSight() { app.swipeUp() }
        XCTAssertTrue(isInSight(), "a notebook with no lock")
        let before = locked.count
        choose("Lock", of: lecture)
        XCTAssertTrue(words("Lock Lecture?").waitForExistence(timeout: 10))
        XCTAssertTrue(words("A lock keeps people who use this iPad out of it, but exports and backups of it aren't locked.").exists)
        let again = button("Lock again")
        expect(again, "how long it stays open")
        again.tap()
        for row in ["At once", "After 5 minutes", "After 15 minutes", "When the app closes"] { XCTAssertTrue(button(row).waitForExistence(timeout: 5), row) }
        button("At once").tap()
        waitFor("it says so") { again.value as? String == "At once" }
        button("Lock").tap()
        waitFor("Home says it is locked") { locked.count > before }
        choose("Remove lock", of: lecture)
        waitFor("and that it isn't") { locked.count == before }
    }

    func testTheCoverOverAnOpenNotebook() {
        for turned in [false, true] {
            XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
            launch("cover", owner: "canceledOnce")
            XCTAssertTrue(words("Journal is locked").waitForExistence(timeout: 120), "the cover never came")
            waitFor("nothing of the editor is left") { !self.button("Undo").exists }
            for name in ["Use Face ID", "Use passcode", "Home"] { expect(button(name), name) }
            button("Use Face ID").tap()
            waitFor("it stays, canceled") { self.button("Use Face ID").isEnabled }
            button("Use passcode").tap()
            waitFor("it opens") { self.button("Undo").exists && !self.words("Journal is locked").exists }
        }
    }

    func testHomeIsTheWayOutOfTheCover() {
        launch("cover", owner: "canceled")
        // Another notebook opens first, with a Home of its own.
        XCTAssertTrue(words("Journal is locked").waitForExistence(timeout: 120), "the cover never came")
        expect(button("Home"), "the way out")
        button("Home").tap()
        waitFor("Home is there, with a lock on it") { self.journal.isHittable && !self.button("Use passcode").exists }
    }

    func testTheOtherWindows() {
        for (shot, title, rows) in [
            ("delete", "Journal is locked", ["Use Face ID", "Use passcode", "Cancel"]),
            ("export", "2 notebooks are locked", ["Use Face ID", "Use passcode", "Leave them out", "Cancel"]),
        ] {
            launch(shot, owner: "canceled")
            XCTAssertTrue(words(title).waitForExistence(timeout: 90), shot)
            for row in rows { expect(button(row), "\(shot): \(row)") }
            button("Cancel").tap()
            waitFor("it goes") { !self.button("Use passcode").exists }
        }
        launch("turnOn", owner: "none")
        XCTAssertTrue(words("Set a passcode first").waitForExistence(timeout: 90))
        arrive()
        button("OK").tap()
        waitFor("it goes") { !self.words("Set a passcode first").exists }
    }

    /// OK tapped as the window is still coming in may miss it, on its way up,
    /// and never leaves it stuck.
    func testATapAsItComesInNeverLeavesItStuck() {
        for round in 0..<2 {
            launch("turnOn", owner: "none")
            XCTAssertTrue(button("OK").waitForExistence(timeout: 90))
            button("OK").tap()
            if button("OK").waitForNonExistence(timeout: 3) { continue }
            button("OK").tap()
            XCTAssertTrue(button("OK").waitForNonExistence(timeout: 5), "round \(round): it is stuck, whatever is tapped")
        }
    }

    func testSettingsAndReview() {
        launch("home", owner: "yes", "-TNSheet", "settings", "-TNSettingsPage", "home")
        let again = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lock again'")).firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 90), "the row is there once something is locked")
        if !again.isHittable { app.swipeUp() }
        again.tap()
        button("After 15 minutes").tap()
        waitFor("the owner agreed to longer") { again.label.contains("After 15 minutes") || again.value as? String == "After 15 minutes" }

        launch("home", owner: "yes", "-TNReview", "side")
        let deck = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Journal'")).firstMatch
        XCTAssertTrue(deck.waitForExistence(timeout: 120), "its deck, by name")
        deck.tap()
        waitFor("its question, once its owner has agreed") { self.button("Show answer").exists }
    }
}
