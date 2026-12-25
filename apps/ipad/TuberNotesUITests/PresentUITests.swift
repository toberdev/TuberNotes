import UIKit
import XCTest

/// Presenting by touch: every control beside and under the page, the laser on
/// the bar, and the way to it and out of it.
@MainActor
final class PresentUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ shot: String, turned: Bool, _ arguments: String...) {
        XCUIDevice.shared.orientation = turned ? .landscapeLeft : .portrait
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNPresent", shot] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func choice(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch }

    private func expect(_ element: XCUIElement, _ message: String, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), message, line: line)
        // It moves into place.
        waitFor("\(message): it can't be reached", line: line) { element.frame.width > 0 && self.app.frame.contains(element.frame) && element.isHittable }
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, message, line: line)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(element.frame), "\(message): it is cut off, \(element.frame) in \(app.frame)", line: line)
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        var isSo = condition()
        while !isSo, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            isSo = condition()
        }
        XCTAssertTrue(isSo, message, line: line)
    }

    private let notes = "My notes, only on this iPad"

    func testBesideTheWidePage() {
        launch("page", turned: true)
        let stop = button("Stop presenting"), next = button("Next page"), back = button("Previous page"), mine = button("My notes")
        expect(stop, "Stop is in sight")
        for name in ["Everything", "Only the page", "Whole page"] { expect(choice(name), name) }
        XCTAssertFalse(back.isEnabled, "the first page has none before it")
        next.tap()
        waitFor("the page is turned") { self.app.staticTexts["Page 2 of 3"].exists && back.isEnabled }
        next.tap()
        waitFor("the last has none after it") { !next.isEnabled }
        back.tap()
        waitFor("and back") { self.app.staticTexts["Page 2 of 3"].exists }

        XCTAssertTrue(app.staticTexts[notes].exists)
        button("Fold My notes away").tap()
        waitFor("they fold away") { !self.app.staticTexts[self.notes].exists }
        mine.tap()
        waitFor("and come back") { self.app.staticTexts[self.notes].exists }

        choice("Whole page").tap()
        waitFor("the whole page") { self.choice("Whole page").isSelected && !self.choice("Only the page").isSelected }
        choice("Everything").tap()
        waitFor("everything, and My notes are put away for it") { self.choice("Everything").isSelected && !self.app.staticTexts[self.notes].exists && !mine.isEnabled }
        choice("Only the page").tap()
        waitFor("and are back after") { self.app.staticTexts[self.notes].exists }

        button("Time presenting").tap()
        // A row of the system's menu, as tall as the system has it.
        waitFor("the time can begin again") { self.button("Start the time again").isHittable }
        button("Start the time again").tap()
        waitFor("and counts from nothing") { !self.button("Start the time again").exists && stop.isHittable }

        stop.tap()
        waitFor("it ends with one tap") { !stop.exists && !self.app.staticTexts[self.notes].exists && !self.button("Laser").exists }
    }

    func testUnderTheUprightPage() {
        launch("page", turned: false)
        expect(button("Stop presenting"), "Stop is in sight")
        for name in ["Previous page", "Next page", "On the screen", "My notes", "Time presenting"] { expect(button(name), name) }
        button("On the screen").tap()
        expect(choice("Whole page"), "the choices come up")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        choice("Whole page").tap()
        waitFor("one is chosen") { self.choice("Whole page").isSelected }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        waitFor("and they go") { !self.choice("Whole page").exists }
        button("My notes").tap()
        waitFor("My notes fold away") { !self.app.staticTexts[self.notes].exists }
        button("Stop presenting").tap()
        waitFor("it ends") { !self.button("Stop presenting").exists }
    }

    func testTheLaser() {
        launch("page", turned: false)
        let laser = button("Laser")
        expect(laser, "it is on the bar while presenting")
        laser.tap()
        waitFor("it is in the hand") { laser.isSelected }
        for color in ["Red laser", "Green laser", "Blue laser"] {
            expect(button(color), color)
            button(color).tap()
            waitFor(color) { self.button(color).isSelected }
        }
        let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
        page.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.35)))
        XCTAssertFalse(button("Undo").isEnabled, "it wrote nothing")
        button("Eraser").tap()
        waitFor("another tool puts it down") { !laser.isSelected && !self.button("Red laser").exists }
        app.typeKey("d", modifierFlags: [])
        waitFor("its key takes it up") { laser.isSelected }
    }

    func testAwayFromThePage() {
        launch("away", turned: false)
        let stop = button("Stop presenting"), back = app.buttons.matching(NSPredicate(format: "label == 'Presenting' OR label == 'The screen is black'")).firstMatch
        expect(stop, "Stop is over Home")
        expect(back, "and so is the way back")
        back.tap()
        waitFor("the page is there") { self.button("Next page").exists }
        app.typeKey("p", [.command, .option]) { !stop.exists }
        waitFor("its key ends it") { !stop.exists }
        app.typeKey("p", [.command, .option]) { stop.exists }
        waitFor("and begins it") { stop.exists }
    }

    func testFromTheMenuOfThePage() {
        launch("page", turned: false)
        XCTAssertTrue(button("Stop presenting").waitForExistence(timeout: 60))
        button("Stop presenting").tap()
        waitFor("it ends") { !self.button("Stop presenting").exists }
        // Its tab: Home, behind, has its cover.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let tab = app.buttons.matching(NSPredicate(format: "label == 'Tides'")).allElementsBoundByIndex.first { $0.frame.midY < 80 }
        XCTAssertNotNil(tab, "its tab")
        tab?.tap()
        let present = button("Present")
        XCTAssertTrue(present.waitForExistence(timeout: 30))
        for _ in 0..<4 where !present.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertEqual(present.value as? String, "My notes", "it says this page has some")
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        present.tap()
        waitFor("it begins") { self.button("Stop presenting").exists }
    }

    func testMyNotesAreCoveredWhileTheScreenIsRecorded() {
        launch("captured", turned: true)
        let show = button("Show them anyway")
        expect(show, "they are covered")
        show.tap()
        waitFor("and shown when their owner says so") { !show.exists && self.app.staticTexts[self.notes].exists }
    }
}
