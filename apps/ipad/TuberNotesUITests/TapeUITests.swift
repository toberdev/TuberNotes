import UIKit
import XCTest

/// Tape from the toolbar's edit mode to the page, by touch, which the
/// simulator takes for the Pencil. What it covers is drawn by script.
@MainActor
final class TapeUITests: XCTestCase {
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

    /// How red a place on the screen is, and how blue, of 255.
    private func color(_ place: CGPoint) -> (red: Int, blue: Int) {
        guard let image = app.screenshot().image.cgImage else { return (0, 0) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let size = CGSize(width: image.width, height: image.height)
        context?.draw(image, in: CGRect(x: -place.x * size.width, y: -(1 - place.y) * size.height, width: size.width, height: size.height))
        return (Int(pixel[0]), Int(pixel[2]))
    }

    private func isYellow(_ place: CGPoint) -> Bool {
        let here = color(place)
        return here.red > 200 && here.blue < 120
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    private func at(_ place: CGPoint) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: place.x, dy: place.y)) }

    /// Bare corners of the second and third strips, clear of the ink under them.
    private let second = CGPoint(x: 0.27, y: 0.336), third = CGPoint(x: 0.36, y: 0.414), open = CGPoint(x: 0.5, y: 0.8)

    func testAStripIsLiftedAndEveryAnswerShownAndCovered() {
        launch("-TNInkTools", "tape", "-TNPlaced", "tape")
        let show = app.buttons["Show all answers"], cover = app.buttons["Cover all answers"]
        XCTAssertTrue(show.waitForExistence(timeout: 60), "the strips were never laid")
        waitFor("two strips are down") { isYellow(second) && isYellow(third) }
        XCTAssertGreaterThanOrEqual(show.frame.height, 44)

        at(second).tap()
        waitFor("a tap lifts one") { !isYellow(second) }
        XCTAssertTrue(isYellow(third), "and only that one")
        at(second).tap()
        waitFor("and another puts it back") { isYellow(second) }

        show.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 30))
        waitFor("every one is lifted") { !isYellow(second) && !isYellow(third) }
        cover.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 30))
        waitFor("and every one is back") { isYellow(second) && isYellow(third) }

        // As quickly as a hand can.
        for _ in 0..<5 { at(second).tap() }
        waitFor("five taps leave it lifted") { !isYellow(second) }
        at(second).tap()

        // One more, on open paper, in another color, undone and redone.
        app.buttons["Blue"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Blue"].firstMatch.isSelected)
        at(open).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: 0.7, y: 0.8)))
        let laid = CGPoint(x: 0.6, y: 0.8)
        waitFor("a drag lays one") { color(laid).blue > 200 && color(laid).red < 160 }
        app.buttons["Undo"].firstMatch.tap()
        waitFor("one undo takes it") { color(laid).red > 200 }
        app.buttons["Redo"].firstMatch.tap()
        waitFor("and a redo puts it back") { color(laid).red < 160 }

        // Another tool puts the button away, and the strips stay as they are.
        app.buttons["Eraser"].firstMatch.tap()
        XCTAssertTrue(show.waitForNonExistence(timeout: 5))
        XCTAssertTrue(isYellow(third))
        app.buttons["Tape"].firstMatch.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 30))
        app.buttons["Tape"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Tape"].firstMatch.isSelected, "tapped in hand, it stays in hand and opens nothing")
    }

    /// Read only is for going over answers, so tape works there and nothing
    /// else does.
    func testAnswersInANotebookOpenToRead() {
        launch("-TNInkTools", "tape")
        // The page has the tools' row too, and is a little further up. Bare
        // corners again: the ink under a strip is red, which isn't yellow, but
        // its edge on the strip can be.
        let second = CGPoint(x: 0.27, y: 0.29), third = CGPoint(x: 0.36, y: 0.3675)
        let show = app.buttons["Show all answers"], cover = app.buttons["Cover all answers"]
        XCTAssertTrue(show.waitForExistence(timeout: 60), "the strips were never laid")
        app.buttons["Smoke"].firstMatch.tap()
        let readOnly = app.descendants(matching: .any)["Read only"].firstMatch
        XCTAssertTrue(readOnly.waitForExistence(timeout: 30))
        readOnly.tap()
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(edit.waitForExistence(timeout: 30))
        if !edit.isHittable { at(CGPoint(x: 0.5, y: 0.75)).tap() }
        XCTAssertTrue(show.waitForExistence(timeout: 30))
        XCTAssertLessThan(show.frame.maxY, edit.frame.minY, "above the sign, not over it")
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "Answers while reading"
        picture.lifetime = .keepAlways
        add(picture)

        waitFor("two strips are down") { isYellow(second) && isYellow(third) }
        at(second).tap()
        waitFor("a tap lifts one") { !isYellow(second) && isYellow(third) }
        at(second).tap()
        waitFor("and another puts it back") { isYellow(second) }
        show.tap()
        XCTAssertTrue(cover.waitForExistence(timeout: 30))
        waitFor("every one is lifted") { !isYellow(second) && !isYellow(third) }
        cover.tap()
        waitFor("and every one is back") { isYellow(second) && isYellow(third) }
        // A drag lays none.
        at(open).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: 0.7, y: 0.8)))
        XCTAssertFalse(isYellow(CGPoint(x: 0.6, y: 0.8)))
    }

    func testTheLassosBarOnAStrip() {
        launch("-TNInkTools", "tapeSelected", "-TNPlaced", "tape")
        let show = app.buttons["Show"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 60), "the strip was never picked")
        for name in ["Yellow", "Blue", "Red", "Show", "Duplicate", "Delete", "More"] {
            let button = app.buttons[name].firstMatch
            XCTAssertTrue(button.exists, name)
            XCTAssertGreaterThanOrEqual(min(button.frame.width, button.frame.height), 44, name)
        }
        app.buttons["Blue"].firstMatch.tap()
        waitFor("the strip is blue") { color(second).blue > 200 && color(second).red < 160 }
        XCTAssertTrue(app.buttons["Blue"].firstMatch.isSelected)
        show.tap()
        XCTAssertTrue(app.buttons["Hide"].firstMatch.waitForExistence(timeout: 30))
        waitFor("it is lifted") { color(second).red > 200 }
        app.buttons["Hide"].firstMatch.tap()
        XCTAssertTrue(show.waitForExistence(timeout: 30))
        app.buttons["Duplicate"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Blue"].firstMatch.waitForExistence(timeout: 30), "the copy has the bar")
        app.buttons["More"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Send to back"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Lock"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Duplicate"].firstMatch.waitForNonExistence(timeout: 5))
        app.buttons["Undo"].firstMatch.tap()
        app.buttons["Undo"].firstMatch.tap()
        at(second).tap()
        XCTAssertTrue(app.buttons["Delete"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Delete"].firstMatch.tap()
        waitFor("it is gone") { color(second).red > 200 }
    }

    func testItComesOutOfTheTrayBesideTheHighlighter() {
        launch("-TNArrange")
        let tape = app.buttons["Tape"].firstMatch
        XCTAssertTrue(tape.waitForExistence(timeout: 60), "it waits in the tray")
        tape.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForNonExistence(timeout: 5))
        let highlighter = app.buttons["Highlighter"].firstMatch.frame
        XCTAssertTrue(tape.exists && abs(tape.frame.midY - highlighter.midY) < 1 && tape.frame.minX > highlighter.midX)
        tape.tap()
        XCTAssertTrue(tape.isSelected)
        XCTAssertTrue(app.buttons["Yellow"].firstMatch.waitForExistence(timeout: 30) && app.buttons["Red"].firstMatch.exists)
        XCTAssertFalse(app.buttons["Cobalt blue"].firstMatch.exists, "its own three, and not the toolbar's")
        XCTAssertTrue(app.buttons["Colors"].firstMatch.exists, "and the way to every other")
        XCTAssertFalse(app.buttons["Show all answers"].exists, "nothing is hidden on this page")
    }
}
