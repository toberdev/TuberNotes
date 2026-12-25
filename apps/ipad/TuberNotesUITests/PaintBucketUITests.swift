import UIKit
import XCTest

/// Paint bucket from the pen's menu to the page, by touch, which the simulator
/// takes for the Pencil. What is filled is drawn by script: a finger that
/// draws here also turns the page.
@MainActor
final class PaintBucketUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        // The places below are an upright iPad's, and one test's turn of it
        // is still there for the next.
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNEditor", "-TNInkTools", "drawAndHold", "-TNTheme", "slate"]
        app.launch()
        XCTAssertTrue(app.buttons["Ball pen"].firstMatch.waitForExistence(timeout: 60), "the shapes were never drawn")
    }

    /// Two circles drawn on the page and the paper between them.
    private let left = CGPoint(x: 0.277, y: 0.697), right = CGPoint(x: 0.704, y: 0.697), between = CGPoint(x: 0.49, y: 0.697)

    /// How much more blue than red there is at a place on the screen, of 255.
    private func blueness(_ place: CGPoint) -> Int {
        guard let image = app.screenshot().image.cgImage else { return 0 }
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        let size = CGSize(width: image.width, height: image.height)
        context?.draw(image, in: CGRect(x: -place.x * size.width, y: -(1 - place.y) * size.height, width: size.width, height: size.height))
        return Int(pixel[2]) - Int(pixel[0])
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    private func tap(_ place: CGPoint) { app.coordinate(withNormalizedOffset: CGVector(dx: place.x, dy: place.y)).tap() }

    func testCirclesAreFilledAndAFillUndone() {
        let bucket = app.buttons["Paint bucket"].firstMatch
        waitFor("the circles are drawn") { app.buttons["Undo"].firstMatch.isEnabled }
        // The pen in hand, tapped, opens its menu, and paint bucket is in it.
        app.buttons["Ball pen"].firstMatch.tap()
        XCTAssertTrue(bucket.waitForExistence(timeout: 30), "paint bucket in the pen's menu")
        bucket.tap()
        // A touch on the page puts the menu away, and is the page's too, as a
        // stroke is with a pen: here on open paper, which fills nothing.
        tap(between)
        XCTAssertTrue(app.buttons["Brush pen"].firstMatch.waitForNonExistence(timeout: 10), "the menu is away")
        XCTAssertTrue(bucket.isSelected, "the pen's button shows it and has it in hand")
        XCTAssertLessThan(blueness(left), 20)

        tap(left)
        waitFor("the circle fills with the second swatch, blue") { blueness(left) > 80 }
        XCTAssertLessThan(blueness(between), 20, "and the paper beside it doesn't")
        tap(right)
        waitFor("and so does the other") { blueness(right) > 80 }
        tap(between)

        app.buttons["Undo"].firstMatch.tap()
        waitFor("one undo takes the last fill, since the tap on open paper made nothing") { blueness(right) < 20 }
        XCTAssertGreaterThan(blueness(left), 80)
        app.buttons["Redo"].firstMatch.tap()
        waitFor("and a redo puts it back") { blueness(right) > 80 }

        // The eraser, then the pen's button, which has paint bucket again.
        app.buttons["Eraser"].firstMatch.tap()
        waitFor("the eraser is in hand") { !bucket.isSelected }
        bucket.tap()
        waitFor("the pen's button takes up paint bucket again") { bucket.isSelected }
    }
}
