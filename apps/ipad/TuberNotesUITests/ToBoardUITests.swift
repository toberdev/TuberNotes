import UIKit
import XCTest

/// A notebook made into a whiteboard by touch: from its own menu on Home and
/// from the menu in the editor, every button of the dialog, and the board that
/// comes of it.
@MainActor
final class ToBoardUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate"] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func expectDialog(_ message: String) {
        XCTAssertTrue(button("Make whiteboard").waitForExistence(timeout: 30), message)
        for name in ["Row", "Grid", "Column", "Cancel", "Make whiteboard"] {
            XCTAssertTrue(button(name).exists && button(name).isHittable, name)
            XCTAssertGreaterThanOrEqual(button(name).frame.height, name == "Row" || name == "Grid" || name == "Column" ? 28 : 44, name)
        }
    }

    func testEveryButtonOfTheDialog() {
        launch("-TNToBoard", "ask")
        expectDialog("the dialog never came up")
        XCTAssertTrue(app.staticTexts["The 7 pages go on one board. Your notebook stays as it is."].exists)
        XCTAssertTrue(button("Grid").isSelected, "seven pages are laid in a grid to begin with")
        for name in ["Row", "Column", "Grid", "Row"] {
            button(name).tap()
            XCTAssertTrue(button(name).isSelected, name)
        }
        button("Cancel").tap()
        XCTAssertTrue(button("Make whiteboard").waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Cell biology whiteboard"].exists, "cancelled, and made one")
    }

    func testFromHomeAndFromTheNotebook() {
        launch("-TNToBoard", "ask")
        expectDialog("the dialog never came up")
        button("Cancel").tap()
        XCTAssertTrue(button("Make whiteboard").waitForNonExistence(timeout: 5))

        // From the notebook's own menu.
        let actions = button("Actions for Cell biology")
        for _ in 0..<4 where !(actions.exists && actions.isHittable) { app.swipeUp() }
        XCTAssertTrue(actions.waitForExistence(timeout: 30))
        actions.tap()
        XCTAssertTrue(button("Make whiteboard").waitForExistence(timeout: 10))
        button("Make whiteboard").tap()
        expectDialog("its menu on Home doesn't open it")
        button("Row").tap()
        button("Make whiteboard").tap()
        XCTAssertTrue(button("Zoom to 100%").waitForExistence(timeout: 60), "the whiteboard didn't open")
        button("Fit").tap()
        button("Zoom to 100%").tap()
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "A notebook as a whiteboard"
        picture.lifetime = .keepAlways
        add(picture)
        // A page there is taken up by its paper.
        button("Fit").tap()
        button("Lasso").tap()
    }

    func testFromTheEditor() {
        launch("-TNToBoard", "ask", "-TNEditor")
        expectDialog("the dialog never came up over the notebook")
        button("Make whiteboard").tap()
        XCTAssertTrue(button("Zoom to 100%").waitForExistence(timeout: 60), "the whiteboard didn't open")
    }

    func testMadeByLaunch() {
        launch("-TNToBoard", "column")
        XCTAssertTrue(button("Zoom to 100%").waitForExistence(timeout: 60))
    }
}
