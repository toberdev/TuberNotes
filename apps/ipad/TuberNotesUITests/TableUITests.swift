import UIKit
import XCTest

/// Tables by touch, which the simulator takes for the Pencil: out of Insert,
/// every button of a table's, a column's and a row's toolbar, and typing from
/// cell to cell.
@MainActor
final class TableUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNTheme", "slate"] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func press(_ name: String, line: UInt = #line) {
        let here = button(name)
        XCTAssertTrue(here.waitForExistence(timeout: 30), name, line: line)
        here.tap()
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    /// How many rows and columns the table that is picked up has, by its grips.
    private var rows: Int { (1...12).prefix { button("Row \($0)").exists }.count }
    private var columns: Int { (1...12).prefix { button("Column \($0)").exists }.count }

    /// A table of four rows and three columns out of Insert's squares.
    private func putOneOn() {
        app.openInsert()
        press("Table")
        let squares = app.descendants(matching: .any)["Table size"].firstMatch
        XCTAssertTrue(squares.waitForExistence(timeout: 30))
        let from = squares.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.05))
        from.press(forDuration: 0.1, thenDragTo: squares.coordinate(withNormalizedOffset: CGVector(dx: 2.5 / 6, dy: 3.5 / 8)))
        XCTAssertTrue(button("Header row").waitForExistence(timeout: 30), "a new table is picked up")
        XCTAssertEqual([rows, columns], [4, 3])
    }

    func testOutOfInsertAndThroughItsToolbars() {
        launch()
        putOneOn()
        for name in ["Header row", "Add a column", "Duplicate", "Lock", "Delete", "More", "Column 1", "Row 4", "Add a row"] {
            let here = button(name)
            XCTAssertTrue(here.exists, name)
            XCTAssertGreaterThanOrEqual(min(here.frame.width, here.frame.height), 43.9, name)
        }
        XCTAssertTrue(button("Header row").isSelected)
        press("Header row")
        waitFor("no header now") { !button("Header row").isSelected }
        press("Header row")
        press("Add a column")
        waitFor("a fourth column") { columns == 4 }
        button("Undo").tap()
        waitFor("and an undo") { columns == 3 }
        for count in 5...7 {
            press("Add a row")
            waitFor("row \(count)") { rows == count }
        }

        // A column's.
        press("Column 2")
        for name in ["Add a column before", "Add a column after", "Alignment", "Color", "Fit the width", "Delete column", "More"] { XCTAssertTrue(button(name).waitForExistence(timeout: 30), name) }
        press("Add a column before")
        waitFor("one before") { columns == 4 }
        press("Add a column after")
        waitFor("one after") { columns == 5 }
        press("Alignment")
        press("Center")
        press("Color")
        press("Yellow")
        press("Fit the width")
        press("Delete column")
        waitFor("one fewer, and the table's own toolbar") { columns == 4 && button("Header row").exists }

        // A row's.
        press("Row 2")
        for name in ["Add a row above", "Add a row below", "Color", "Fit the height", "Delete row", "More"] { XCTAssertTrue(button(name).waitForExistence(timeout: 30), name) }
        press("Add a row above")
        waitFor("one above") { rows == 8 }
        press("Add a row below")
        waitFor("one below") { rows == 9 }
        press("Color")
        press("Blue")
        press("More")
        press("Move down")
        XCTAssertTrue(button("Delete row").waitForExistence(timeout: 30), "it is picked still where it went")
        press("Delete row")
        waitFor("one fewer") { rows == 8 }

        // The table's own again.
        press("Duplicate")
        XCTAssertTrue(button("Header row").waitForExistence(timeout: 30), "the copy is picked up")
        press("Delete")
        XCTAssertTrue(button("Header row").waitForNonExistence(timeout: 30))
        XCTAssertTrue(app.state == .runningForeground)
    }

    func testTypedFromCellToCell() {
        let words = app.textViews.firstMatch
        var isLast: Bool { (words.value as? String)?.hasPrefix("large") == true }
        // It is the last cell: back from it is another, with its own words,
        // and a tab from there comes to it again. A tab that lost its Shift on
        // the way (`typeKey(_:_:every:until:)`) is out of the table, which is
        // to begin again, and a capital says when Shift has come with a key.
        for _ in 0..<4 {
            launch("-TNInkTools", "tableTyping")
            XCTAssertTrue(words.waitForExistence(timeout: 60), "no cell was typed in")
            words.typeText("large")
            XCTAssertEqual(words.value as? String, "large")
            app.typeKey("a", .shift, every: 1) { (words.value as? String)?.hasSuffix("A") == true }
            app.typeKey(.tab, modifierFlags: .shift)
            RunLoop.current.run(until: Date().addingTimeInterval(2))
            if words.exists { break }
        }
        waitFor("the cell before") { words.exists && !isLast }
        app.typeKey(.tab, modifierFlags: [])
        waitFor("and the last again") { words.exists && isLast }
        app.typeKey(.tab, modifierFlags: [])
        XCTAssertTrue(words.waitForNonExistence(timeout: 30), "past the last there is nothing to type in")
    }

    func testPartsBySketch() {
        for (shot, name) in [("tableSelected", "Header row"), ("tableColumn", "Delete column"), ("tableRow", "Delete row")] {
            launch("-TNInkTools", shot)
            XCTAssertTrue(button(name).waitForExistence(timeout: 60), shot)
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = shot
            picture.lifetime = .keepAlways
            add(picture)
        }
    }

    func testOnAWhiteboard() {
        launch("-TNWhiteboard")
        putOneOn()
        press("Column 1")
        XCTAssertTrue(button("Delete column").waitForExistence(timeout: 30))
        XCTAssertFalse(button("Alignment").exists, "nothing is typed on a board yet")
        press("Delete column")
        waitFor("one fewer") { columns == 2 }
    }
}
