import XCTest

/// What a person saved, in the Elements panel, by touch: put in another order,
/// and dragged onto the page.
@MainActor
final class ElementsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func tile(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    /// The three of them as they are read, whether they stand in rows or in
    /// one. One still in the hand is not among them.
    private func order() -> [String] {
        ["Axes", "Signature", "Glycolysis"].filter { tile($0).exists }.sorted {
            let one = tile($0).frame, other = tile($1).frame
            return abs(one.minY - other.minY) > 20 ? one.minY < other.minY : one.minX < other.minX
        }
    }

    private func expect(_ names: [String], _ said: String, line: UInt = #line) {
        let until = Date().addingTimeInterval(10)
        while order() != names, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertEqual(order(), names, said, line: line)
    }

    /// By where it is, once it stands still there.
    private func middle(of name: String, line: UInt = #line) -> XCUICoordinate {
        guard let frame = tile(name).frameAtRest(in: app) else {
            XCTFail("\(name) never stood still on the screen", line: line)
            return app.place(.zero)
        }
        return app.place(CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.3))
    }

    /// Slowly: held this long a tile has its menu up, and it is the finger
    /// moving on that picks it up instead, which a busy Mac sees late. Again,
    /// three times at most, while nothing has come of it: iPadOS calls a drag
    /// off when the app takes over a quarter of a second to answer the finger
    /// lifting, and everything is then as it was.
    private func carry(_ name: String, to place: () -> XCUICoordinate, until came: () -> Bool) {
        for _ in 0..<3 {
            middle(of: name).press(forDuration: XCUIApplication.pickUp, thenDragTo: place(), withVelocity: 100, thenHoldForDuration: 2)
            let until = Date().addingTimeInterval(8)
            while Date() < until {
                if came() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
            if app.buttons["Rename"].firstMatch.exists { app.place(CGPoint(x: 20, y: app.frame.midY)).tap() }
        }
    }

    private func carry(_ name: String, to other: String) {
        let was = order()
        // One in the hand is not among them.
        carry(name, to: { middle(of: other) }) {
            let now = order()
            return now.count == was.count && now != was
        }
    }

    /// Beside the page in a grid, and under it in a row.
    func testCarryAnElement() {
        continueAfterFailure = false
        for turn in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = turn
            app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNTheme", "slate", "-TNInkTools", "elements"]
            app.launch()
            XCTAssertTrue(tile("Glycolysis").waitForExistence(timeout: 60))
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            let was = order(), first = was[0], second = was[1], last = was[2]
            carry(first, to: second)
            expect([second, first, last], "onto the next")
            carry(second, to: last)
            expect([first, last, second], "to the end")
            carry(second, to: first)
            expect([second, first, last], "to the front")

            // On the page it is still put there, and the order stays.
            let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45))
            carry(first, to: { page }) { app.buttons["Duplicate"].exists }
            XCTAssertTrue(app.buttons["Duplicate"].exists, "on the page, and selected")
            expect([second, first, last], "and nothing moved")
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
