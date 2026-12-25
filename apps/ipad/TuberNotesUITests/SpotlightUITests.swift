import UIKit
import XCTest

/// Settings' switch for Spotlight, pressed.
@MainActor
final class SpotlightUITests: XCTestCase {
    func testTheSwitchIsPressedAndRemembered() {
        continueAfterFailure = false
        let app = XCUIApplication(), library = UUID().uuidString
        func open() -> XCUIElement {
            app.launchArguments = ["-TNTestLibrary", library, "-TNSpotlight", "-TNSheet", "settings", "-TNSettingsPage", "search"]
            app.launch()
            let row = app.switches["Show in Spotlight"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 90))
            XCTAssertTrue(row.isHittable)
            return row
        }
        func press(_ row: XCUIElement, _ value: String) {
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
            let until = Date().addingTimeInterval(20)
            while row.value as? String != value, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
            XCTAssertEqual(row.value as? String, value)
        }
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let row = open()
            XCTAssertEqual(row.value as? String, "1", "on until it is turned off")
            press(row, "0")
            app.terminate()
            let again = open()
            XCTAssertEqual(again.value as? String, "0", "remembered")
            press(again, "1")
            app.terminate()
        }
        XCUIDevice.shared.orientation = .portrait
    }
}
