import XCTest

/// The Pencil & gestures page, pressed: every choice of every gesture, the
/// wheel set out on the wheel, and the page in each of its shapes.
@MainActor
final class GestureSettingsUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    private func open(_ orientation: UIDeviceOrientation = .landscapeLeft, _ arguments: [String] = [], library: UUID = UUID(), pencil: String = "pro") {
        XCUIDevice.shared.orientation = orientation
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", library.uuidString, "-TNSheet", "settings", "-TNSettingsPage", "pencil", "-TNPencil", pencil] + arguments
        app.launch()
        XCTAssertTrue(row("Hold the tip still").waitForExistence(timeout: 30))
        // Every one of these leaves its settings as they come.
        if app.buttons["Reset gestures"].firstMatch.exists { reset() }
    }

    private func row(_ gesture: String) -> XCUIElement { app.buttons[gesture].firstMatch }

    /// A tile, which is the last thing on the page with its name.
    private func tile(_ name: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.last ?? app.buttons[name].firstMatch
    }

    private func place(_ lean: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", lean + ":")).firstMatch
    }

    private func reset() {
        app.buttons["Reset gestures"].firstMatch.tap()
        let sure = app.buttons["Reset"].firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 30))
        sure.tap()
        XCTAssertTrue(sure.waitForNonExistence(timeout: 3))
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testTheWheelIsSetOutOnTheWheel() {
        open()
        row("Squeeze").tap()
        XCTAssertTrue(place("Lean up").waitForExistence(timeout: 30))
        XCTAssertEqual(place("Lean up").label, "Lean up: Eraser")
        place("Lean up").tap()
        XCTAssertTrue(app.staticTexts["Lean up"].waitForExistence(timeout: 30))
        shot("wheel-place")
        // One that is elsewhere changes places with what was here.
        tile("Lasso").tap()
        XCTAssertEqual(place("Lean up").label, "Lean up: Lasso")
        XCTAssertEqual(place("Lean right").label, "Lean right: Eraser")
        // Another place without putting the first away, and paint bucket on it.
        place("Lean down").tap()
        XCTAssertTrue(app.staticTexts["Lean down"].waitForExistence(timeout: 30))
        tile("Paint bucket").tap()
        XCTAssertEqual(place("Lean down").label, "Lean down: Paint bucket")
        shot("wheel-bucket")
        app.buttons.matching(identifier: "Done").allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(tile("Two tools").waitForExistence(timeout: 30))
        // The other hand has it the other way round.
        app.buttons["Left"].firstMatch.tap()
        XCTAssertTrue(place("Lean left").waitForExistence(timeout: 30))
        XCTAssertEqual(place("Lean left").label, "Lean left: Eraser")
        shot("wheel-left")
        app.buttons["Right"].firstMatch.tap()
        reset()
        XCTAssertEqual(place("Lean up").label, "Lean up: Eraser")
    }

    func testEveryChoiceOfEveryGesture() {
        open()
        // The three share their tiles, so one is pressed through all of them.
        let all = ["Eraser and back", "Last tool", "Two tools", "One tool", "Next color", "Next width", "Colors", "Undo", "Redo", "Tool settings", "Nothing", "Wheel"]
        for (gesture, choices) in [("Squeeze", all), ("Double tap", ["Wheel", "Nothing"]), ("Hold the tip still", ["Wheel", "Undo"])] {
            row(gesture).tap()
            for choice in choices {
                XCTAssertTrue(tile(choice).waitForExistence(timeout: 30), "\(gesture): \(choice)")
                tile(choice).tap()
                // Found again: what was on the page before may still be fading.
                XCTAssertTrue(tile(choice).isSelected, "\(gesture): \(choice)")
                let says = choice == "Nothing" ? "Off" : choice == "One tool" ? "Fountain pen" : choice == "Two tools" ? "Fountain pen, eraser" : choice
                XCTAssertEqual(row(gesture).value as? String, says)
            }
        }
        for (gesture, choices) in [
            ("Squeeze and write", ["Box lasso", "Highlighter", "Eraser", "Nothing", "Lasso"]),
            ("Two-finger tap", ["Redo", "Edit menu", "Fit page", "Nothing", "Undo"]),
            ("Three-finger tap", ["Undo", "Redo", "Fit page", "Nothing", "Edit menu"]),
            ("Double tap with a finger", ["Fit page", "Nothing", "Type here"]),
        ] {
            row(gesture).tap()
            XCTAssertTrue(app.staticTexts[gesture].waitForExistence(timeout: 30))
            for choice in choices {
                tile(choice).tap()
                XCTAssertEqual(row(gesture).value as? String, choice == "Nothing" ? "Off" : choice, gesture)
            }
        }
        reset()
        XCTAssertEqual(row("Double tap").value as? String, "Eraser and back")
        XCTAssertEqual(row("Hold the tip still").value as? String, "Off")
    }

    func testSwitches() {
        open()
        for (gesture, title, on) in [("Scribble", "Scribble to erase", "Erase"), ("Circle", "Circle to select", "Select"), ("Draw and hold", "Draw and hold", "Perfect shape")] {
            row(gesture).tap()
            let control = app.switches[title].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 30))
            XCTAssertEqual(row(gesture).value as? String, on)
            control.switches.firstMatch.tap()
            XCTAssertEqual(row(gesture).value as? String, "Off")
            control.switches.firstMatch.tap()
            XCTAssertEqual(row(gesture).value as? String, on)
        }
        for shape in ["Lines", "Curves", "Boxes", "Ovals", "Polygons"] {
            XCTAssertTrue(tile(shape).isSelected)
            tile(shape).tap()
            XCTAssertFalse(tile(shape).isSelected)
        }
        app.buttons["0.75 s"].firstMatch.tap()
        XCTAssertTrue(app.buttons["0.75 s"].firstMatch.isSelected)

        // The iPad's own setting, and back to choosing.
        row("Double tap").tap()
        let own = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Use the iPad")).firstMatch
        XCTAssertTrue(own.waitForExistence(timeout: 30))
        own.switches.firstMatch.tap()
        XCTAssertEqual(row("Double tap").value as? String, "iPad setting")
        shot("ipad-setting")
        tile("Undo").tap()
        XCTAssertEqual(row("Double tap").value as? String, "Undo")
        reset()
    }

    func testOnlyWhatThePencilCanDo() {
        open()
        XCTAssertTrue(row("Squeeze and write").exists)
        row("Squeeze").tap()
        app.buttons["2nd gen"].firstMatch.tap()
        XCTAssertTrue(row("Squeeze").waitForNonExistence(timeout: 3))
        XCTAssertFalse(row("Squeeze and write").exists)
        XCTAssertTrue(app.staticTexts.matching(identifier: "Double tap").firstMatch.exists, "the first it can do is shown in its place")
        XCTAssertEqual(row("Hold the tip still").value as? String, "Wheel", "with no squeeze the tip opens it")
        app.buttons["USB-C"].firstMatch.tap()
        XCTAssertTrue(row("Double tap").waitForNonExistence(timeout: 3) || row("Double tap").value as? String == "Type here")
        shot("usb-c")
        app.buttons["Pro"].firstMatch.tap()
        XCTAssertTrue(row("Squeeze").waitForExistence(timeout: 30))
        XCTAssertEqual(row("Hold the tip still").value as? String, "Off")
    }

    func testTurningTheiPadKeepsTheGestureInFront() {
        open(.portrait)
        row("Two-finger tap").tap()
        XCTAssertTrue(tile("Fit page").waitForExistence(timeout: 30), "a page of its own")
        XCTAssertFalse(row("Circle").isHittable)
        shot("portrait-page")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(row("Circle").waitForExistence(timeout: 30), "beside the list")
        XCTAssertTrue(row("Two-finger tap").isSelected)
        XCTAssertTrue(tile("Fit page").exists)
        Thread.sleep(forTimeInterval: 0.6)
        shot("turned-wide")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(tile("Fit page").waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 0.6)
        shot("turned-back")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(row("Circle").waitForExistence(timeout: 30))
        // With the sidebar away there is room for both in portrait too.
        app.buttons["Hide sidebar"].firstMatch.tap()
        XCTAssertTrue(tile("Fit page").waitForExistence(timeout: 30))
        Thread.sleep(forTimeInterval: 0.6)
        shot("portrait-both")
    }
}
