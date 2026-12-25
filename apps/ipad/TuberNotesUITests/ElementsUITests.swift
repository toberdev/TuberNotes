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

    /// By where it is: with the iPad on its side a tile is said not to be
    /// touchable.
    private func middle(of name: String) -> XCUICoordinate { tile(name).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)) }

    /// Again, three times at most, while nothing has come of it: on a busy Mac
    /// the finger can be gone before the tile is in it.
    private func carry(_ name: String, to other: String) {
        let was = order()
        for _ in 0..<3 {
            middle(of: name).press(forDuration: 0.6, thenDragTo: middle(of: other), withVelocity: 200, thenHoldForDuration: 0.8)
            let until = Date().addingTimeInterval(5)
            while Date() < until {
                if order() != was { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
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
            middle(of: first).press(forDuration: 0.6, thenDragTo: page, withVelocity: 300, thenHoldForDuration: 0.5)
            XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 10), "on the page, and selected")
            expect([second, first, last], "and nothing moved")
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
