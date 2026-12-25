import XCTest

/// A Word file opened from another app, and where one is picked in an open
/// notebook. The file is rich text, which Word reads and writes and a test can
/// write by hand.
@MainActor
final class WordUITests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appending(path: "Soil.rtf")
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        try Data(#"{\rtf1\ansi\paperw12240\paperh15840 {\fonttbl\f0 Helvetica;}\f0\fs48 Potatoes grow under the ground\page Beetles eat the leaves\par}"#.utf8).write(to: file)
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNTheme", "slate", "-TNImport", file.path]
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: file) }

    func testAFileFromAnotherAppOpensAsANotebookOfItsPages() {
        app.launch()
        XCTAssertTrue(app.buttons["Soil"].waitForExistence(timeout: 90), "it opens, named for the file")
        app.buttons["Pages"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Page 2"].waitForExistence(timeout: 30), "with its two pages")
        XCTAssertFalse(app.buttons["Page 3"].exists)
        attach("A Word file")

        app.openInsert()
        XCTAssertTrue(app.buttons["PDF, Word or PowerPoint"].waitForExistence(timeout: 20))
        attach("Insert")
        app.buttons["PDF, Word or PowerPoint"].tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 30), "the system's file picker is up")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
