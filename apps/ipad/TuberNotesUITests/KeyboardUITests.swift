import XCTest

/// The shortcuts, delivered by the system as a keyboard would. Delete and
/// Escape are not here: a test's key press of either never reaches the app,
/// with a modifier or without, so the canvas's own suite asks what they do.
@MainActor
final class KeyboardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNEditor", "-TNTheme", "slate"]
        app.launch()
        XCTAssertTrue(tool("Fountain pen").waitForExistence(timeout: 60), "the seeded notebook never opened")
        // The first keys a run types can be lost while its keyboard joins.
        for (key, name) in [("h", "Highlighter"), ("p", "Fountain pen")] {
            for _ in 0..<5 where !tool(name).isSelected {
                app.typeKey(key, modifierFlags: [])
                _ = await XCTWaiter.fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tool(name))], timeout: 3)
            }
        }
    }

    private func tool(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func waitUntil(_ element: XCUIElement, _ condition: String, _ message: String, line: UInt = #line) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 10), .completed, message, line: line)
    }

    private func press(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags = []) {
        app.typeKey(key, modifierFlags: modifiers)
    }

    /// Tab, with `modifiers`, until `name` is in front: on a Mac with no time to
    /// spare a typed key can be lost, or come twice, which with two tabs is
    /// back where it began.
    private func step(_ modifiers: XCUIElement.KeyModifierFlags, to name: String, _ message: String, line: UInt = #line) {
        let tab = app.buttons[name].firstMatch
        for _ in 0..<3 where !tab.isSelected {
            press("\t", modifiers)
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: tab)
            _ = XCTWaiter.wait(for: [done], timeout: 5)
        }
        XCTAssertTrue(tab.isSelected, message, line: line)
    }

    private func insertTheDate() {
        app.openInsert()
        let date = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Date and time'")).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 30))
        date.tap()
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 30), "the date is selected")
    }

    func testALetterTakesATool() {
        for (key, name) in [("h", "Highlighter"), ("e", "Eraser"), ("l", "Lasso"), ("t", "Text"), ("p", "Fountain pen"), ("q", "Text"), ("q", "Fountain pen")] {
            press(key)
            waitUntil(tool(name), "isSelected == true", "\(key) did not take \(name)")
        }
    }

    func testTheTabsAndHome() {
        waitUntil(app.buttons["Homework"].firstMatch, "isSelected == true", "Homework is in front")
        step(.control, to: "Lecture", "the next tab, round the end")
        step([.control, .shift], to: "Homework", "and back")
        press("w", .command)
        // Home is behind the notebook, with the same name on it further down.
        let named = app.buttons.matching(NSPredicate(format: "label == 'Homework'"))
        let closed = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in MainActor.assumeIsolated { !named.allElementsBoundByIndex.contains { $0.frame.midY < 80 } } }, object: nil
        )
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 10), .completed, "Close tab")
        XCTAssertEqual(app.state, .runningForeground, "a tab closed and not the window")
        press("l", [.command, .shift])
        XCTAssertTrue(app.buttons["New"].waitForExistence(timeout: 30), "Home")
        press("n", .command)
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 30), "a notebook to name")
    }

    func testThePage() {
        insertTheDate()
        press("z", .command)
        XCTAssertTrue(app.buttons["Duplicate"].waitForNonExistence(timeout: 10), "one undo takes the date off")
        // Return as a line break: `XCUIKeyboardKey.return` is another key.
        press("\n", .command)
        // Go to page is off until there is a second page, and the page's number
        // may have faded before a slow machine looks.
        let number = app.textFields.firstMatch
        for _ in 0..<4 where !number.exists {
            press("g", [.command, .option])
            _ = number.waitForExistence(timeout: 30)
        }
        XCTAssertTrue(number.exists, "a second page, and Go to page")
        // A letter typed into a field is the field's.
        press("h")
        XCTAssertFalse(tool("Highlighter").isSelected)
    }

    func testAPageAddedIsWhatUndoTakes() {
        insertTheDate()
        press("\n", .command)
        // The notebook's menu has Go to page while there is more than one.
        let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Go to page'")).firstMatch
        func hasTwoPages() -> Bool {
            app.buttons["Homework"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Move to Trash"].waitForExistence(timeout: 30), "the notebook's menu")
            let has = second.exists
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
            XCTAssertTrue(app.buttons["Move to Trash"].waitForNonExistence(timeout: 10))
            return has
        }
        XCTAssertTrue(hasTwoPages())
        press("z", .command)
        XCTAssertFalse(hasTwoPages(), "the page went, and not the date on the one before it")
        press("z", [.command, .shift])
        XCTAssertTrue(hasTwoPages(), "and it can come back")
    }

    /// Its menu would stand for the next page, and a second tap take that.
    func testMovingAPageToTheTrashClosesTheMenu() {
        let undo = app.buttons["Undo"].firstMatch
        for _ in 0..<3 where !undo.isEnabled {
            press("\n", .command)
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: undo)
            _ = XCTWaiter.wait(for: [done], timeout: 5)
        }
        XCTAssertTrue(undo.isEnabled, "a page was added")
        app.buttons["Homework"].firstMatch.tap()
        let trash = app.buttons["Move to Trash"]
        XCTAssertTrue(trash.waitForExistence(timeout: 30))
        trash.tap()
        XCTAssertTrue(trash.waitForNonExistence(timeout: 10), "the menu stayed up")
        app.buttons["Homework"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pages in Trash'")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(trash.isEnabled, "one page is left")
    }

    /// The date is selected as it lands.
    func testTheArrowsMoveWhatIsSelected() {
        insertTheDate()
        let selection = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Selection' OR label == 'Lasso selection'")).firstMatch
        XCTAssertTrue(selection.waitForExistence(timeout: 10))
        func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
            let until = Date().addingTimeInterval(10)
            while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
            XCTAssertTrue(condition(), message, line: line)
        }
        let start = selection.frame
        // A typed key can be lost, or come twice.
        for _ in 0..<5 { app.typeKey(.rightArrow, modifierFlags: .shift) }
        waitFor("it went right and nowhere else") { selection.frame.minX > start.minX + 15 && abs(selection.frame.minY - start.minY) < 1 }
        press("z", .command)
        waitFor("one undo takes all of it back") { abs(selection.frame.minX - start.minX) < 1 }
        press("d", .command)
        waitFor("a copy, beside it") { selection.exists && abs(selection.frame.minY - start.minY) > 2 }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        waitFor("let go of") { !selection.exists }
        press("a", .command)
        waitFor("both") { selection.exists && selection.frame.height > start.height + 2 }
    }

    func testTypingKeepsItsLetters() {
        press("t")
        waitUntil(tool("Text"), "isSelected == true", "the text tool")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.6)).tap()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "a box to type in")
        press("p")
        press("e")
        XCTAssertEqual((app.textViews.firstMatch.value as? String)?.lowercased(), "pe")
        XCTAssertTrue(tool("Text").isSelected, "and take no tool")
        app.typeKey(.pageDown, modifierFlags: [])
        press("0", .command)
        XCTAssertTrue(tool("Text").isSelected)
        XCTAssertTrue(app.textViews.firstMatch.exists, "the box stays open")
    }

    /// The menu bar is the system's, over the app: the rows are its buttons.
    func testTheMenuBar() {
        let bar = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func choose(_ menu: String, _ row: String, line: UInt = #line) {
            if !bar.buttons[menu].firstMatch.exists {
                app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 4, dy: 15)).tap()
            }
            // Where a tap there doesn't bring it down, a pull does.
            if !bar.buttons["Tools"].firstMatch.waitForExistence(timeout: 3), !bar.buttons[menu].firstMatch.exists {
                let top = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width / 4, dy: 1))
                top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 90)))
            }
            // With no room for every menu the last ones are behind a button
            // that has no name, after Tools.
            if !bar.buttons[menu].firstMatch.waitForExistence(timeout: 5) {
                bar.buttons["Tools"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: 20, dy: 0)).tap()
            }
            XCTAssertTrue(bar.buttons[menu].firstMatch.waitForExistence(timeout: 30), "no \(menu) menu", line: line)
            // What kind of thing the system calls a row differs by version,
            // and its key can be part of its name.
            let choice = bar.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", row, row + ",")).firstMatch
            // A tap while the bar is still coming in opens nothing.
            for _ in 0..<4 where !choice.exists {
                bar.buttons[menu].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                _ = choice.waitForExistence(timeout: 30)
            }
            if !choice.exists { print("the menu bar is", bar.debugDescription, app.debugDescription) }
            XCTAssertTrue(choice.exists, "no \(row) in \(menu)", line: line)
            XCTAssertTrue(choice.isEnabled, "\(row) is dimmed", line: line)
            choice.tap()
        }
        choose("Tools", "Highlighter")
        waitUntil(tool("Highlighter"), "isSelected == true", "the highlighter")
        choose("Page", "Add page")
        // Dimmed with one page.
        choose("Page", "Previous page")
        choose("View", "Bookmarks")
        XCTAssertTrue(app.staticTexts["No bookmarks"].waitForExistence(timeout: 30), "the bookmarks")
        choose("Insert", "Date and time")
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 30), "the date is selected")
        choose("Edit", "Undo")
        XCTAssertTrue(app.buttons["Duplicate"].waitForNonExistence(timeout: 10), "and one undo takes it off")
        choose("Window", "Lecture")
        waitUntil(app.buttons["Lecture"].firstMatch, "isSelected == true", "the other notebook")
        choose("TuberNotes", "Settings")
        XCTAssertTrue(app.staticTexts["Pencil & gestures"].waitForExistence(timeout: 30), "the app's own Settings")
    }
}
