import XCTest

/// The open notebooks' tabs by touch: put in order, renamed and closed.
@MainActor
final class TabUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNTheme", "slate", "-TNSeed", "-TNEditor", "-TNWindows", "kept"]
        app.launch()
        waitFor("open") { names == ["Lecture", "Homework"] }
        app.buttons["Home"].firstMatch.touch(in: app)
        // The notebook is an alert to XCTest while it lies over Home.
        waitFor("Home is up") { !app.alerts.firstMatch.exists }
        app.buttons["Reading"].firstMatch.touch(in: app)
        waitFor("one more from Home") { names == ["Lecture", "Homework", "Reading"] }
        // The first key a run types can be lost while its keyboard joins.
        app.typeKey("0", modifierFlags: .command)
    }

    /// The tabs' names as they stand, in one look. Home is behind the notebook,
    /// with the same names on it further down.
    private var names: [String] {
        var found: [(CGFloat, String)] = []
        func look(_ at: XCUIElementSnapshot) {
            if [.button, .popUpButton].contains(at.elementType), at.frame.midY < 80, known.contains(at.label), !found.contains(where: { $0.1 == at.label }) {
                found.append((at.frame.minX, at.label))
            }
            at.children.forEach(look)
        }
        if let shown = try? app.snapshot() { look(shown) }
        return found.sorted { $0.0 < $1.0 }.map(\.1)
    }

    private let known: Set<String> = ["Lecture", "Homework", "Homework 2", "Reading"]

    private func tab(_ name: String, line: UInt = #line) throws -> XCUIElement {
        let all = app.buttons.matching(NSPredicate(format: "label == %@", name))
        return try XCTUnwrap((0..<all.count).map { all.element(boundBy: $0) }.first { $0.frame.midY < 80 }, name, line: line)
    }

    private func waitFor(_ said: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(20)
        var isSo = condition()
        while !isSo, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            isSo = condition()
        }
        XCTAssertTrue(isSo, said, line: line)
    }

    func testOrder() throws {
        try tab("Reading").press(forDuration: 0.55, thenDragTo: tab("Lecture"), withVelocity: 200, thenHoldForDuration: 0.8)
        waitFor("carried to the front") { names == ["Reading", "Lecture", "Homework"] }
    }

    /// The name is not the cross, and the cross goes straight to the next one.
    func testTapsOnTheOneInFront() throws {
        try tab("Reading").tap()
        XCTAssertTrue(app.staticTexts["Rename"].firstMatch.waitForExistence(timeout: 5) || app.buttons["Rename"].firstMatch.exists, "its menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
        // A tap while it goes is the menu's still.
        waitFor("its menu is away") { !app.staticTexts["Rename"].firstMatch.exists && !app.buttons["Rename"].firstMatch.exists }
        waitFor("none of them closed") { names == ["Lecture", "Homework", "Reading"] }
        try tab("Reading").coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -22, dy: 0)).tap()
        waitFor("closed by its cross") { names == ["Lecture", "Homework"] }
    }

    func testRenameAndClose() throws {
        // As it comes in, a key it is sent can be lost.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        app.typeKey("w", modifierFlags: .command)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        if names.count == 3 { app.typeKey("w", modifierFlags: .command) }
        waitFor("closed by its key") { names == ["Lecture", "Homework"] }
        try tab("Homework").press(forDuration: 0.9)
        app.buttons["Rename"].firstMatch.touch(in: app)
        let name = app.textFields["Name"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "it asks for the new name")
        // The old name is chosen, to be typed over.
        name.typeText("Homework 2")
        app.alerts.buttons["Rename"].tap()
        waitFor("renamed where it is") { names == ["Lecture", "Homework 2"] }
        try tab("Homework 2").press(forDuration: 0.9)
        app.buttons["Close others"].firstMatch.touch(in: app)
        waitFor("the others closed") { names == ["Homework 2"] }
    }
}
