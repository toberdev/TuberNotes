import XCTest

@MainActor
final class LibrarySidebarUITests: XCTestCase {
    func testAnEmptyFolderCanBeSelectedAndLeft() {
        continueAfterFailure = false
        let app = XCUIApplication()
        // A library of its own: in one every run adds a folder to, the new one
        // ends below the screen, where the list has no cell for it.
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNLibraryView", "sidebar"]
        app.launch()

        let newButton = app.buttons["New"].firstMatch
        XCTAssertTrue(newButton.waitForExistence(timeout: 30))
        newButton.tap()
        app.buttons["Folder"].tap()
        // The sheet opens on its name, ready to type.
        let field = app.textFields["Name"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        let name = "Folder \(UUID().uuidString.prefix(8))"
        field.typeText(name)
        app.buttons["Create"].tap()

        let folder = app.cells.containing(.staticText, identifier: name).firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 30))
        folder.staticTexts[name].tap()
        let empty = app.staticTexts["This folder is empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 30))

        app.buttons["Documents"].firstMatch.tap()
        XCTAssertTrue(empty.waitForNonExistence(timeout: 30))
    }
}
