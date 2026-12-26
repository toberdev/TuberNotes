import XCTest

/// A width of the bar drawn dashed or dotted, by touch: a tap on the width in
/// hand opens its size and its line (`Docs/Contract.md`, *The three pens are
/// one pen*).
@MainActor
final class LineStyleUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNEditor", "-TNTheme", "slate"]
        app.launch()
        XCTAssertTrue(button("Medium").waitForExistence(timeout: 60), "the editor never opened")
        // The notebook flies open.
        try await Task.sleep(for: .seconds(1.5))
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func shoot(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testAWidthIsMadeDottedThenDashedThenSolid() {
        button("Thick").tap()
        button("Thick").tap()
        XCTAssertTrue(button("Dotted").waitForExistence(timeout: 10), "the line is not under the thickness")
        XCTAssertTrue(button("Solid").isSelected)
        shoot("thickness")
        button("Dotted").tap()
        XCTAssertTrue(button("Thick, dotted").waitForExistence(timeout: 10))
        XCTAssertTrue(button("Dotted").isSelected && !button("Solid").isSelected)
        shoot("dotted")
        button("Dashed").tap()
        XCTAssertTrue(button("Thick, dashed").waitForExistence(timeout: 10))

        // Off the menu it stays, and the others are solid.
        let page = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        page.tap()
        XCTAssertTrue(button("Dashed").waitForNonExistence(timeout: 10))
        XCTAssertTrue(button("Medium").exists && button("Thin").exists)
        shoot("dashed")
        // The pen's menu draws a line of it.
        button("Fountain pen").tap()
        XCTAssertTrue(button("Ball pen").waitForExistence(timeout: 10))
        shoot("pen")
        page.tap()
        XCTAssertTrue(button("Ball pen").waitForNonExistence(timeout: 10))
        button("Thick, dashed").tap()
        button("Solid").tap()
        XCTAssertTrue(button("Thick").waitForExistence(timeout: 10))
    }
}
