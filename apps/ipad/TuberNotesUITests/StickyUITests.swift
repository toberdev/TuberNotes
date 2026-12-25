import UIKit
import XCTest

/// Sticky notes by touch, which the simulator takes for the Pencil: out of
/// Insert, every button of a note's toolbar, and typing on one.
@MainActor
final class StickyUITests: XCTestCase {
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

    private func color(_ place: CGPoint) -> (red: Int, green: Int, blue: Int) {
        guard let image = app.screenshot().image.cgImage else { return (0, 0, 0) }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let size = CGSize(width: image.width, height: image.height)
        context?.draw(image, in: CGRect(x: -place.x * size.width, y: -(1 - place.y) * size.height, width: size.width, height: size.height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    private func isYellow(_ place: CGPoint) -> Bool {
        let here = color(place)
        return here.red > 240 && here.blue < 170
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    private func at(_ place: CGPoint) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: place.x, dy: place.y)) }
    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    /// A paper on the note's own toolbar: the one at the top has a green too.
    private func paper(_ name: String) -> XCUIElement {
        let row = button("Yellow").frame.midY, named = app.buttons.matching(identifier: name)
        return (0..<named.count).map(named.element(boundBy:)).first { abs($0.frame.midY - row) < 10 } ?? named.firstMatch
    }

    /// A yellow note, out of Elements in Insert, and the panel put away again.
    private func putOneOn() {
        app.openInsert()
        for name in ["Elements", "Sticky notes", "Yellow sticky note"] {
            XCTAssertTrue(button(name).waitForExistence(timeout: 30), name)
            button(name).tap()
        }
        XCTAssertTrue(button("Fold").waitForExistence(timeout: 30), "a new note is picked up")
        button("Close").tap()
        XCTAssertTrue(button("Yellow sticky note").waitForNonExistence(timeout: 5))
        // The page comes back down over where the panel was.
        var last = CGRect.null
        waitFor("the note is at rest") {
            defer { last = button("Yellow").frame }
            return button("Yellow").frame == last
        }
    }

    func testOutOfInsertAndThroughItsToolbar() {
        launch()
        putOneOn()
        let names = ["Yellow", "Green", "Blue", "Pink", "Purple", "Type", "Fold", "Lock", "Delete", "More"]
        XCTAssertTrue(button("Fold").waitForExistence(timeout: 30), "a new note is picked up")
        for name in names {
            let here = button(name)
            XCTAssertTrue(here.exists, name)
            XCTAssertGreaterThanOrEqual(min(here.frame.width, here.frame.height), 44, name)
        }
        XCTAssertTrue(button("Yellow").isSelected)
        // It is in the middle of what is seen of the page, which was clear.
        let bar = button("Yellow").frame, window = app.windows.firstMatch.frame
        let middle = CGPoint(x: 0.5, y: (bar.midY - 150) / window.height)
        waitFor("the note is there") { isYellow(middle) }

        // As quickly as a hand can, and the last one stays.
        for paper in ["Green", "Blue", "Pink", "Purple", "Blue"].map(paper) { paper.tap() }
        waitFor("it is blue") { color(middle).blue > 230 && color(middle).red < 210 }
        XCTAssertTrue(button("Blue").isSelected)
        button("Yellow").tap()
        waitFor("and yellow") { isYellow(middle) }

        // Folded it is a strip, and a tap opens it.
        button("Fold").tap()
        waitFor("the paper is gone") { !isYellow(middle) }
        XCTAssertFalse(button("Fold").exists)

        button("Undo").tap()
        waitFor("an undo opens it") { isYellow(middle) }
        button("Redo").tap()
        waitFor("and a redo folds it") { !isYellow(middle) }
        // With the lasso, since here a touch is the Pencil too, and with a pen
        // its tap is a dot.
        button("Lasso").tap()
        at(CGPoint(x: 0.5, y: (bar.midY - 276) / window.height)).tap()
        waitFor("a tap opens it") { isYellow(middle) }

        // Typed on, in its own column, and it stays the note it was.
        at(middle).tap()
        XCTAssertTrue(button("Type").waitForExistence(timeout: 30))
        button("Type").tap()
        let words = app.textViews.firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 30))
        words.typeText("ask how it knows which sugar")
        XCTAssertEqual(words.value as? String, "ask how it knows which sugar")
        at(CGPoint(x: 0.1, y: 0.25)).tap()
        XCTAssertTrue(words.waitForNonExistence(timeout: 5))

        // Locked it only unlocks; then its other rows.
        at(middle).tap()
        XCTAssertTrue(button("Lock").waitForExistence(timeout: 30))
        button("Lock").tap()
        XCTAssertTrue(button("Fold").waitForNonExistence(timeout: 5))
        at(middle).press(forDuration: 1)
        let unlock = app.descendants(matching: .any)["Unlock"].firstMatch
        XCTAssertTrue(unlock.waitForExistence(timeout: 30))
        XCTAssertFalse(button("Fold").exists || button("Type").exists)
        unlock.tap()
        XCTAssertTrue(button("More").waitForExistence(timeout: 30))
        button("More").tap()
        XCTAssertTrue(button("Send to back").waitForExistence(timeout: 30))
        button("Duplicate").tap()
        XCTAssertTrue(button("Delete").waitForExistence(timeout: 30), "the copy is picked up")
        button("Delete").tap()
        waitFor("the copy is gone and the note is not") { isYellow(middle) && !button("Delete").exists }
        at(middle).tap()
        XCTAssertTrue(button("Delete").waitForExistence(timeout: 30))
        button("Delete").tap()
        waitFor("it is gone") { !isYellow(middle) }
    }

    func testWrittenOnAndMoved() {
        launch("-TNInkTools", "stickySelected")
        XCTAssertTrue(button("Fold").waitForExistence(timeout: 60), "the note was never picked up")
        XCTAssertTrue(button("Green").isSelected)
        // What is on it goes along: ink where it went, none where it was.
        let ink = CGPoint(x: 0.6, y: 0.492)
        func isInked(_ place: CGPoint) -> Bool {
            (-6...6).contains { color(CGPoint(x: place.x, y: place.y + Double($0) * 0.001)).green < 90 }
        }
        XCTAssertTrue(isInked(ink))
        at(CGPoint(x: 0.7, y: 0.6)).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: 0.4, y: 0.6)))
        waitFor("the ink went with it") { isInked(CGPoint(x: 0.35, y: 0.492)) && !isInked(CGPoint(x: 0.75, y: 0.492)) }
        button("Undo").tap()
        waitFor("one undo brings both back") { isInked(CGPoint(x: 0.75, y: 0.492)) }
    }

    func testOnAWhiteboard() {
        launch("-TNWhiteboard")
        putOneOn()
        XCTAssertTrue(button("Fold").waitForExistence(timeout: 30))
        XCTAssertFalse(button("Type").exists, "nothing is typed on a board yet")
        let bar = button("Yellow").frame, window = app.windows.firstMatch.frame
        let middle = CGPoint(x: 0.5, y: (bar.midY - 150) / window.height)
        waitFor("the note is there") { isYellow(middle) }
        // Put down, or a touch moves it, and written on.
        button("Lasso").tap()
        at(CGPoint(x: 0.8, y: 0.2)).tap()
        XCTAssertTrue(button("Fold").waitForNonExistence(timeout: 5))
        button("Fountain pen").tap()
        at(CGPoint(x: 0.48, y: middle.y)).press(forDuration: 0.05, thenDragTo: at(CGPoint(x: 0.6, y: middle.y)))
        button("Lasso").tap()
        at(CGPoint(x: 0.5, y: middle.y + 0.03)).tap()
        XCTAssertTrue(button("Fold").waitForExistence(timeout: 30))
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "A sticky note on a whiteboard"
        picture.lifetime = .keepAlways
        add(picture)
        button("Fold").tap()
        waitFor("folded, with what is written on it") { color(middle).red > 240 && color(middle).blue > 230 }
        button("Undo").tap()
        waitFor("and open, written on") { isYellow(CGPoint(x: middle.x, y: middle.y + 0.03)) && !isYellow(middle) }
    }
}
