import UIKit
import XCTest

/// More than one window by touch and by key: the rows that open one, what comes up
/// in it, and that a notebook asked for twice is where it was. Without
/// `Windowed Apps` a new window takes the whole screen from the last one, so what
/// can be touched is the new one's.
@MainActor
final class WindowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNOneWindow"] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    /// One of them that can be touched: the window behind has its own.
    private func reachable(_ name: String) -> XCUIElement? { app.buttons.matching(identifier: name).allElementsBoundByIndex.first { app.frame.intersects($0.frame) && !$0.frame.isEmpty && $0.isHittable } }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(60)
        var isSo = condition()
        while !isSo, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            isSo = condition()
        }
        XCTAssertTrue(isSo, message, line: line)
    }

    /// Brings the menu of `element` up by a hold and presses `row` in it.
    private func hold(_ element: XCUIElement, _ row: String, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 90), "\(element)", line: line)
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
        let choice = button(row)
        XCTAssertTrue(choice.waitForExistence(timeout: 20), row, line: line)
        XCTAssertTrue(app.frame.insetBy(dx: -1, dy: -1).contains(choice.frame), "\(row) is cut off", line: line)
        choice.tap()
    }

    func testATabGoesToAWindowOfItsOwn() {
        launch("-TNEditor", "-TNWindows", "kept")
        let lecture = button("Lecture")
        XCTAssertTrue(lecture.waitForExistence(timeout: 90))
        lecture.press(forDuration: 1)
        for row in ["Open in new window", "Close", "Customize toolbar"] { XCTAssertTrue(button(row).waitForExistence(timeout: 20), row) }
        button("Open in new window").tap()
        waitFor("it is in front in a window without the other") { self.reachable("Lecture") != nil && self.reachable("Homework") == nil }
        // It is written in as before: its tools are there.
        waitFor("with its bar") { self.reachable("Undo") != nil || self.reachable("More") != nil }
        // Asked for from Home there, the other is where it was, and comes up.
        reachable("Home")?.tap()
        waitFor("Home") { self.app.staticTexts["Homework"].exists }
    }

    func testANotebookOpensFromHome() {
        launch("-TNWindows", "kept")
        let cell = button("Lecture")
        hold(cell, "Open in new window")
        waitFor("it opens there") { self.reachable("Home") != nil }
    }

    func testByKey() {
        launch("-TNEditor", "-TNWindows", "kept")
        XCTAssertTrue(button("Lecture").waitForExistence(timeout: 90))
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeKey("n", modifierFlags: [.command, .option])
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        // One typed as the app comes up can be lost.
        if reachable("Undo") != nil { app.typeKey("n", modifierFlags: [.command, .option]) }
        waitFor("a window at Home") { self.app.staticTexts["Homework"].exists && self.reachable("Undo") == nil }
    }

    func testTwoAsLaunched() {
        launch("-TNEditor", "-TNWindows", "two")
        waitFor("Lecture has a window of its own") { self.reachable("Lecture") != nil && self.reachable("Homework") == nil }
    }
}
