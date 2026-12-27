import XCTest

/// Home by touch, on the seeded library: what a hold, a drag and Select do, and
/// the files other apps give it. Files itself can't be driven, so `-TNImport`
/// hands them over as opening them there would.
@MainActor
final class HomeUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNTheme", "slate"] + arguments
        app.launch()
    }

    private func see(_ words: String, _ seconds: TimeInterval = 20, line: UInt = #line) {
        XCTAssertTrue(name(words).waitForExistence(timeout: seconds), "\"\(words)\" never showed", line: line)
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(20)
        var isSo = condition()
        while !isSo, Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            isSo = condition()
        }
        XCTAssertTrue(isSo, message, line: line)
    }

    /// An item's name, which is the button that opens it, or anything said.
    private func name(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND elementType IN %@", text, [XCUIElement.ElementType.staticText.rawValue, XCUIElement.ElementType.button.rawValue])).firstMatch
    }

    /// It can be touched where it is. What is still flying in can be off the
    /// screen, and XCTest fails a test that asks whether such a thing can be.
    private func isInReach(_ thing: XCUIElement) -> Bool {
        guard let frame = (try? thing.snapshot())?.frame, !frame.isEmpty else { return false }
        return app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) && thing.isHittable
    }

    /// Lifts `thing`, takes it over `place`, stays there and lets go.
    private func drag(_ thing: XCUIElement, over place: XCUIElement, for seconds: TimeInterval = 0.4) {
        // Home may still be arriving.
        waitFor("both can be touched") { isInReach(thing) && isInReach(place) }
        thing.press(forDuration: 0.6, thenDragTo: place, withVelocity: 300, thenHoldForDuration: seconds)
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // MARK: Folders

    /// The turns are the app's own to make: a finger here waits for each to end.
    func testAFolderTurnedRoundOnTheWayIsWhereItWasLeft() {
        launch(
            "-TNSeed", "-TNMany", "60", "-TNLibraryView", "tabs", "-TNHomeTour",
            "open:Biology,90,back,90,open:Biology,60,back,40,open:Biology,900,open:Lectures,100,back,60,back,700,go:Physics,80,go:Chemistry,60,go:Biology/Quizzes,50,documents"
        )
        see("The tour is over", 300)
        waitFor("Documents is in front with nothing over it") { self.isInReach(self.name("Biology")) && self.isInReach(self.name("Chemistry")) }
        attach("Documents again")

        // The second tap opens nothing that came up under the finger, and
        // unloads nothing.
        name("Biology").doubleTap()
        waitFor("the folder is open, with what is in it") { self.isInReach(self.name("Lectures")) && self.name("Biology 1").exists && !self.name("Chemistry").exists }
        attach("Biology")
        name("Lectures").doubleTap()
        waitFor("and one in it") { self.name("Lectures 1").exists && !self.name("Quizzes").exists }
        back(to: "Biology").tap()
        waitFor("Back is Biology") { self.isInReach(self.name("Quizzes")) && !self.name("Lectures 1").exists }
        back(to: "Documents").tap()
        waitFor("and Documents") { self.isInReach(self.name("Chemistry")) && !self.name("Quizzes").exists }
    }

    /// The bar's first button by that name: the collections beside it have one
    /// called Documents too.
    private func back(to place: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", place)).allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX } ?? app.buttons[place]
    }

    // MARK: Dragging

    func testADropSaysWhereItWentAndUndoTakesItBack() {
        launch("-TNSeed", "-TNLibraryView", "sidebar")
        see("Reading", 90)
        // The one saved last comes first, and which that is depends on how the
        // launch went, so its name may be under the edge.
        if !isInReach(name("Reading")) { app.swipeUp(velocity: .slow) }
        drag(name("Reading"), over: app.cells.containing(.staticText, identifier: "Red").firstMatch)
        see("Moved to Red")
        attach("Moved")
        app.buttons["Undo"].tap()
        waitFor("it is back") { self.name("Reading").exists && !self.name("Moved to Red").exists }

        drag(name("Reading"), over: app.cells.containing(.staticText, identifier: "Trash").firstMatch)
        see("Moved to Trash")
        // It is up for six seconds.
        app.typeKey("z", .command, every: 1) { !self.name("Moved to Trash").exists }
        waitFor("Command Z is that Undo") { self.name("Reading").exists && !self.name("Moved to Trash").exists }
    }

    func testAFolderOpensUnderADragThatIsHeldOverIt() {
        launch("-TNSeed", "-TNLibraryView", "tabs")
        see("Lecture", 90)
        drag(name("Reading"), over: name("Pink"), for: 2.5)
        // It is dropped on what is in the folder by then, which is nothing.
        see("Moved to Pink")
        XCTAssertTrue(app.buttons["Documents"].firstMatch.exists)
        waitFor("the folder is on the screen with it") { self.name("Reading").exists && !self.name("Journal").exists }
        attach("In the folder")
    }

    func testADragHeldAtTheFootScrollsAndCalledOffLeavesNothing() {
        launch("-TNSeed", "-TNLibraryView", "tabs", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL")
        see("Reading", 90)
        waitFor("Home has arrived") { self.isInReach(self.name("Reading")) }
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        let last = app.buttons["Actions for Homework"].firstMatch
        XCTAssertFalse(isInReach(last), "it starts below the foot")
        // Over no folder, which are all at the top: it is let go of where it was.
        let foot = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.93))
        name("Reading").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: XCUIApplication.pickUp, thenDragTo: foot, withVelocity: 500, thenHoldForDuration: 6)
        waitFor("the listing went on to its end") { isInReach(last) }
        attach("At the end")
        XCTAssertFalse(app.buttons["Undo"].exists, "nothing was moved")
    }

    // MARK: Several at once

    func testAHoldOnOneOfSeveralIsOnAllOfThem() {
        launch("-TNSeed", "-TNLibraryView", "tabs")
        see("Lecture", 90)
        app.buttons["Select"].tap()
        name("Reading").tap()
        name("Journal").tap()
        name("Journal").press(forDuration: 1)
        XCTAssertTrue(app.buttons["Move to Trash"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Rename"].exists, "which is of one")
        attach("The menu of two")
        app.buttons.matching(identifier: "Move to Trash").allElementsBoundByIndex.first { $0.isHittable }?.tap()
        see("Moved 2 items to Trash")
        app.buttons["Undo"].tap()
        waitFor("both are back") { self.name("Reading").exists && self.name("Journal").exists }

        app.buttons["Select"].tap()
        // The simulator loses a key now and then.
        for _ in 0..<4 where !name("13 selected").exists {
            app.typeKey("a", modifierFlags: .command)
            _ = name("13 selected").waitForExistence(timeout: 5)
        }
        see("13 selected")
    }

    func testTheTrashGivesSeveralBack() {
        launch("-TNSeed", "-TNLibraryView", "tabs")
        see("Lecture", 90)
        app.buttons["Select"].tap()
        name("Reading").tap()
        app.buttons["Move to Trash"].tap()
        see("Moved to Trash")
        app.buttons["Trash"].firstMatch.tap()
        see("Old notes")
        name("Old notes").tap()
        XCTAssertTrue(app.buttons["Restore"].waitForExistence(timeout: 10), "a tap opens its menu")
        attach("The menu of a row")
        app.buttons["Restore"].tap()
        see("Restored to Documents")
        app.buttons["Select"].tap()
        app.buttons["Select all"].tap()
        see("1 selected")
        app.buttons["Restore"].tap()
        see("Trash is empty")
    }

    // MARK: Files in and out

    func testSeveralFilesComeInOneAfterAnother() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try (1...4).map { week in
            let file = folder.appending(path: "Week \(week).rtf")
            try Data(#"{\rtf1\ansi {\fonttbl\f0 Helvetica;}\f0\fs48 Potatoes grow under the ground\par}"#.utf8).write(to: file)
            return file.path
        }
        launch("-TNLibraryView", "tabs", "-TNImport", files.joined(separator: ":"))
        // Whichever it is on by the time it is looked for.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' of 4'")).firstMatch.waitForExistence(timeout: 90))
        attach("Coming in")
        see("Imported 4 notebooks to Documents", 90)
        for week in 1...4 { XCTAssertTrue(name("Week \(week)").exists) }
    }

    func testShareMakesAPDFForTheSystemsSheet() {
        launch("-TNSeed", "-TNLibraryView", "tabs")
        see("Lecture", 90)
        // Not one that is open: the dock has those by name too.
        name("Reading").press(forDuration: 1)
        app.buttons["Share"].tap()
        // The system's, which says what it has.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Reading' AND label CONTAINS[c] 'PDF'")).firstMatch
            .waitForExistence(timeout: 60), "the share sheet never came")
        attach("Shared")
    }
}
