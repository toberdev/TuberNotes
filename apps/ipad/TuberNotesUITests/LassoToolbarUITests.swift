import XCTest

@MainActor
final class LassoToolbarUITests: XCTestCase {
    func testTheLassosToolbarInLightAndDark() {
        continueAfterFailure = false
        let originalOrientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = originalOrientation }
        for (theme, orientation) in [("slate", UIDeviceOrientation.portrait), ("slateDark", .landscapeLeft)] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNInkTools", "rectangle", "-TNTheme", theme
            ]
            app.launch()
            XCUIDevice.shared.orientation = orientation

            let selection = app.buttons["Lasso selection"]
            XCTAssertTrue(selection.waitForExistence(timeout: 30))
            let duplicate = app.buttons["Duplicate"]
            XCTAssertTrue(duplicate.waitForExistence(timeout: 30), "The lift brings the toolbar")
            XCTAssertTrue(app.buttons["More"].exists)
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = "Lasso toolbar \(theme)"
            screenshot.lifetime = .keepAlways
            add(screenshot)

            // Color stays up while colors are tried, and the selection with it.
            app.buttons["Color"].firstMatch.tap()
            let menu = app.buttons["Keep on the page"]
            XCTAssertTrue(menu.waitForExistence(timeout: 30))
            app.buttons["Purple"].firstMatch.tap()
            XCTAssertTrue(menu.exists)
            let colors = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            colors.name = "Lasso colors \(theme)"
            colors.lifetime = .keepAlways
            add(colors)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
            XCTAssertTrue(menu.waitForNonExistence(timeout: 3))
            XCTAssertTrue(selection.exists)

            duplicate.tap()
            XCTAssertTrue(selection.exists)
            XCTAssertTrue(duplicate.waitForExistence(timeout: 30), "The copies come with the toolbar")

            app.buttons["Resize"].tap()
            XCTAssertTrue(app.buttons["Copy"].waitForExistence(timeout: 30))
            XCTAssertFalse(selection.exists)
            let resizing = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            resizing.name = "Lasso resizing \(theme)"
            resizing.lifetime = .keepAlways
            add(resizing)
            app.terminate()
        }
    }
}
