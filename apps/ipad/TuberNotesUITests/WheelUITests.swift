import XCTest

/// The wheel, driven by a finger as a tip: in the simulator a finger is the
/// Pencil, so one held still on the page opens it, leans into it and lifts.
/// The app is told the Pencil is a USB-C one, whose tip opens the wheel.
@MainActor
final class WheelUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNEditor", "-TNPencil", "usbC"]
        app.launch()
        XCTAssertTrue(pen.waitForExistence(timeout: 30), "the editor never opened")
        // The notebook flies open.
        try await Task.sleep(for: .seconds(1.5))
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private var pen: XCUIElement { app.buttons["Fountain pen"].firstMatch }
    private var wheel: XCUIElement { app.otherElements["Tool wheel"].firstMatch }
    private var undo: XCUIElement { app.buttons["Undo"].firstMatch }

    private func bar(_ tool: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", tool)).allElementsBoundByIndex.first { !wheel.exists || !wheel.frame.contains($0.frame) } ?? app.buttons[tool].firstMatch
    }

    private func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    private func away(_ from: XCUICoordinate, _ angle: Double, _ distance: Double) -> XCUICoordinate {
        from.withOffset(CGVector(dx: distance * cos(angle * .pi / 180), dy: distance * sin(angle * .pi / 180)))
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testHeldStillItStaysUpAndATapPicks() {
        let tip = point(0.5, 0.6)
        tip.press(forDuration: 0.7)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30), "the wheel did not come up")
        XCTAssertFalse(undo.isEnabled, "the dot the tip laid down stayed")
        shot("standing")
        wheel.buttons["Eraser"].tap()
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 2))
        XCTAssertTrue(app.buttons["Eraser"].firstMatch.isSelected, "the eraser did not come into the hand")
    }

    func testALeanPicks() {
        let tip = point(0.5, 0.6)
        tip.press(forDuration: 0.45, thenDragTo: away(tip, 211, 90), withVelocity: .fast, thenHoldForDuration: 0)
        XCTAssertTrue(app.buttons["Highlighter"].firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["Highlighter"].firstMatch.isSelected, "the lean took up nothing")
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 2))
        XCTAssertFalse(undo.isEnabled, "the lean was drawn")
        shot("leaned")
    }

    func testWritingBesideItIsWriting() {
        let tip = point(0.5, 0.6)
        tip.press(forDuration: 0.7)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30))
        let start = point(0.7, 0.75)
        start.press(forDuration: 0.02, thenDragTo: away(start, 0, 120))
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 2), "writing did not put the wheel away")
        XCTAssertTrue(undo.isEnabled, "the stroke was not kept")

        // And where the tip was, which is in the middle of it.
        undo.tap()
        XCTAssertFalse(undo.isEnabled)
        tip.press(forDuration: 0.7)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30))
        tip.press(forDuration: 0.02, thenDragTo: away(tip, 300, 200))
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 2))
        XCTAssertTrue(undo.isEnabled, "the stroke from the middle was not kept")
        XCTAssertTrue(pen.isSelected, "a stroke through the wheel picked from it")
    }

    func testWritingIsNeverTheWheel() {
        for row in 0..<6 {
            let start = point(0.2, 0.4 + Double(row) * 0.06)
            start.press(forDuration: 0, thenDragTo: away(start, 5, 300), withVelocity: .slow, thenHoldForDuration: 0.6)
            XCTAssertFalse(wheel.exists, "a hold at a stroke's end opened the wheel")
        }
        XCTAssertTrue(undo.isEnabled)
    }

    func testCornersBarsAndTurning() {
        for (name, x, y) in [("top-left", 0.03, 0.14), ("top-right", 0.97, 0.14), ("bottom-left", 0.03, 0.97), ("bottom-right", 0.97, 0.97)] {
            point(x, y).press(forDuration: 0.7)
            XCTAssertTrue(wheel.waitForExistence(timeout: 30), name)
            let window = app.windows.firstMatch.frame
            for button in wheel.buttons.allElementsBoundByIndex { XCTAssertTrue(window.contains(button.frame), "\(button.label) is cut off \(name)") }
            shot(name)
            // Twice in a row, somewhere else.
            point(0.5, 0.5).press(forDuration: 0.7)
            XCTAssertTrue(wheel.waitForExistence(timeout: 30), "again after \(name)")
            XCUIDevice.shared.orientation = .landscapeLeft
            XCTAssertTrue(wheel.waitForNonExistence(timeout: 4), "turning the iPad left the wheel where it was")
            XCUIDevice.shared.orientation = .portrait
            Thread.sleep(forTimeInterval: 1)
        }
    }

    func testChangingToolElsewherePutsItAway() {
        point(0.5, 0.6).press(forDuration: 0.7)
        XCTAssertTrue(wheel.waitForExistence(timeout: 30))
        app.typeKey("l", modifierFlags: [])
        XCTAssertTrue(wheel.waitForNonExistence(timeout: 2), "the wheel stayed up with another tool in hand")
    }
}
