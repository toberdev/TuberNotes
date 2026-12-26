import XCTest

/// The pages sidebar as a person uses it: a page picked up and put down
/// somewhere else, and several of them picked and put in the trash.
@MainActor
final class PagesUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNTheme", "slate", "-TNSmokeNotebook"]
        app.launch()
        XCTAssertTrue(app.buttons["Pages"].waitForExistence(timeout: 30))
        // The notebook is still flying open as its buttons are first there.
        app.buttons["Pages"].touch(in: app)
        for number in 2...4 {
            XCTAssertTrue(app.buttons["Add page"].waitForExistence(timeout: 30))
            app.buttons["Add page"].touch(in: app)
            XCTAssertTrue(page(number).waitForExistence(timeout: 30))
        }
        page(1).touch(in: app)
        ringed([1], "the one being read")
    }

    private func page(_ number: Int) -> XCUIElement { app.buttons["Page \(number)"].firstMatch }

    /// Which pages have a ring: the one being read, which goes where its page
    /// goes, or the picked ones.
    private func ringed(_ numbers: [Int], of count: Int = 4, _ said: String, line: UInt = #line) {
        /// All of them in one look: one at a time, a page can go in between.
        func now() -> [Int: Bool] {
            var found: [Int: Bool] = [:]
            func look(_ at: XCUIElementSnapshot) {
                if [.button, .popUpButton].contains(at.elementType), let number = Int(at.label.dropFirst(5)), at.label.hasPrefix("Page ") { found[number] = at.isSelected || found[number] == true }
                at.children.forEach(look)
            }
            if let shown = try? app.snapshot() { look(shown) }
            return found
        }
        let wanted = Dictionary(uniqueKeysWithValues: (1...count).map { ($0, numbers.contains($0)) })
        let until = Date().addingTimeInterval(10)
        var current = now()
        while current != wanted, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            current = now()
        }
        XCTAssertEqual(current, wanted, said, line: line)
    }

    private func carry(_ from: Int, to: XCUIElement) {
        page(from).press(forDuration: 0.55, thenDragTo: to, withVelocity: 300, thenHoldForDuration: 0.8)
    }

    func testCarryAPage() {
        carry(1, to: page(2))
        ringed([2], "onto the next")
        carry(4, to: page(1))
        ringed([3], "one put before it")
        carry(3, to: page(4))
        ringed([4], "to the end")
        carry(4, to: app.windows.firstMatch)
        ringed([4], "let go somewhere else")
        app.buttons["Undo"].firstMatch.tap()
        ringed([3], "undone")
        carry(3, to: page(1))
        ringed([1], "to the front")
    }

    /// The page's own menu, on one far enough from the page being read that
    /// the notebook does not hold it.
    func testRotateFromItsMenu() {
        let was = page(4).frame
        page(4).press(forDuration: 1)
        app.buttons["Rotate"].firstMatch.tap()
        XCTAssertTrue(app.buttons["90° clockwise"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["90° clockwise"].firstMatch.tap()
        ringed([4], "gone to")
        let until = Date().addingTimeInterval(10)
        while page(4).frame.height >= was.height, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertLessThan(page(4).frame.height, was.height, "and lies on its side")
    }

    /// All of the pages in view, and the iPad turned both ways: nothing of the
    /// editor is off the screen.
    func testTurnedWithAllThePagesInView() {
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        app.buttons["All pages"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5))
        for turned in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = turned
            let isUpright = turned == .portrait
            let until = Date().addingTimeInterval(10)
            func fits() -> Bool {
                let screen = app.windows.firstMatch.frame
                return (screen.height > screen.width) == isUpright
                    && ["Home", "Pages", "Undo", "Ask", "Close pages"].allSatisfy { screen.contains(app.buttons[$0].firstMatch.frame) }
            }
            while !fits(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
            XCTAssertTrue(fits(), isUpright ? "upright" : "on its side")
        }
    }

    func testSeveralAtOnce() {
        app.buttons["All pages"].touch(in: app)
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 30))
        app.buttons["Select"].firstMatch.touch(in: app)
        page(1).touch(in: app)
        page(3).touch(in: app)
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 30))
        ringed([1, 3], "picked")
        carry(3, to: page(4))
        ringed([3, 4], "carried together")
        app.buttons["Duplicate"].firstMatch.tap()
        ringed([5], of: 6, "copies after the last of them, and the first of those read")
        app.buttons["Undo"].firstMatch.tap()
        ringed([4], "both copies gone")
        app.buttons["Select"].firstMatch.touch(in: app)
        page(3).touch(in: app)
        page(4).touch(in: app)
        XCTAssertTrue(app.staticTexts["2 selected"].waitForExistence(timeout: 30))
        app.buttons["Move to Trash"].firstMatch.tap()
        ringed([2], of: 2, "both in the trash, and the one before them read")
        app.buttons["Undo"].firstMatch.tap()
        ringed([3], "and back, the first of them read")
    }
}
