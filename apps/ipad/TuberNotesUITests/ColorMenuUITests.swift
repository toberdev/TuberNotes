import XCTest

/// The palettes by touch: a color taken, carried to the toolbar and off it,
/// made, undone, and kept on the page (`Docs/Contract.md`, *The palettes are
/// the person's, and every tool draws from them*).
@MainActor
final class ColorMenuUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNEditor", "-TNTheme", "slate"]
        app.launch()
        XCTAssertTrue(colors.waitForExistence(timeout: 60), "the editor never opened")
        // The notebook flies open.
        try await Task.sleep(for: .seconds(1.5))
    }

    private var colors: XCUIElement { app.buttons["Colors"].firstMatch }
    private var maker: XCUIElement { app.buttons["Back"].firstMatch }
    private var isMenuUp: Bool { app.buttons["Keep on the page"].firstMatch.exists }
    private func inMenu(_ name: String, of palette: String = "Everyday") -> XCUIElement { app.otherElements[palette].firstMatch.buttons[name].firstMatch }
    /// One on the toolbar, which is level with the palette button, as it is
    /// now. Not the element: one found by its place among the others is another
    /// when they move, or none.
    private func onBar(_ name: String) -> XCUIElementSnapshot? {
        guard let bar = try? colors.snapshot().frame.midY else { return nil }
        return app.buttons.matching(NSPredicate(format: "label == %@", name)).allElementsBoundByIndex.lazy
            .compactMap { try? $0.snapshot() }.first { abs($0.frame.midY - bar) < 4 }
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(20)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    private func open() {
        colors.tap()
        waitFor("the menu is up") { isMenuUp && inMenu("Purple").isHittable }
    }

    /// Held a moment and carried, as a finger does.
    private func carry(_ from: XCUIElement, to: XCUICoordinate) {
        carry(from.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)), to: to)
    }

    private func carry(_ from: XCUICoordinate, to: XCUICoordinate) {
        from.press(forDuration: 0.4, thenDragTo: to, withVelocity: 500, thenHoldForDuration: 0.3)
    }

    private func middle(of frame: CGRect) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY))
    }

    private func tapOnBar(_ name: String) {
        guard let color = onBar(name) else { return XCTFail("\(name) is not on the toolbar") }
        middle(of: color.frame).tap()
    }

    /// The notice's own Undo, which is below the notebook's in the top bar.
    private func undoOnTheNotice() {
        app.buttons.matching(NSPredicate(format: "label == 'Undo'")).allElementsBoundByIndex.max { $0.frame.maxY < $1.frame.maxY }?.tap()
    }

    func testATapTakesAColorThatIsNotOnTheToolbar() {
        XCTAssertNil(onBar("Purple"))
        open()
        inMenu("Purple").tap()
        waitFor("the menu goes, and the color stands on the bar") { !isMenuUp && onBar("Purple")?.isSelected == true }
        tapOnBar("Red")
        waitFor("until another is taken") { onBar("Purple") == nil && onBar("Red")?.isSelected == true }
        // The one in hand opens the menu.
        tapOnBar("Red")
        waitFor("the menu is up") { isMenuUp }
    }

    func testAColorIsCarriedOntoTheToolbarAlongItAndOff() throws {
        open()
        carry(inMenu("Purple"), to: middle(of: try XCTUnwrap(onBar("Black")).frame))
        waitFor("it is first on the toolbar, and in its palette still") {
            guard let purple = onBar("Purple"), let black = onBar("Black") else { return false }
            return purple.frame.midX < black.frame.midX && inMenu("Purple").exists
        }
        colors.tap()
        waitFor("the menu is away") { !isMenuUp }

        carry(middle(of: try XCTUnwrap(onBar("Purple")).frame), to: middle(of: try XCTUnwrap(onBar("Green")).frame))
        waitFor("along the bar") { (onBar("Purple")?.frame.midX ?? 0) > (onBar("Green")?.frame.midX ?? .infinity) }
        XCTAssertFalse(app.staticTexts["Off the toolbar"].firstMatch.exists, "moving one is nothing to say")

        carry(middle(of: try XCTUnwrap(onBar("Purple")).frame), to: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)))
        waitFor("off it onto the page, it is gone from the bar") { onBar("Purple") == nil }
        XCTAssertTrue(app.staticTexts["Off the toolbar"].firstMatch.waitForExistence(timeout: 5))
        undoOnTheNotice()
        waitFor("and put back from the notice on the page") { onBar("Purple") != nil }
        open()
        XCTAssertTrue(inMenu("Purple").exists, "and in its palette still")
    }

    func testAColorDroppedOnThePageIsRemovedAndUndone() {
        open()
        carry(inMenu("Orange"), to: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        waitFor("it is removed") { !inMenu("Orange").exists }
        XCTAssertTrue(app.staticTexts["Color removed"].firstMatch.exists && isMenuUp)
        undoOnTheNotice()
        waitFor("and put back") { inMenu("Orange").exists }
    }

    func testAPaletteIsMadeNamedFilledAndPutOnTheToolbar() {
        open()
        app.buttons["Empty"].firstMatch.tap()
        waitFor("the maker is in the menu's place") { maker.exists && app.buttons["Purple, medium"].firstMatch.isHittable }
        app.buttons["Purple, medium"].firstMatch.tap()
        app.buttons["Add"].firstMatch.tap()
        waitFor("once") { app.buttons["Added"].firstMatch.exists }
        app.buttons["Teal, dark"].firstMatch.tap()
        app.buttons["Add"].firstMatch.tap()
        // A light one says so, and is added all the same.
        app.buttons["Yellow, light"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Hard to read on this paper"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Use darker"].firstMatch.tap()
        waitFor("and has a way out") { !app.staticTexts["Hard to read on this paper"].firstMatch.exists }
        app.buttons["Yellow, light"].firstMatch.tap()
        app.buttons["Add"].firstMatch.tap()
        maker.tap()
        waitFor("back at the palettes") { isMenuUp }

        let palette = app.otherElements["My palette"].firstMatch
        XCTAssertEqual(palette.buttons.count, 5, "three colors, the plus and Put on toolbar")
        let name = palette.textFields["Palette name"].firstMatch
        name.tap()
        name.press(forDuration: 1.2)
        if app.menuItems["Select All"].firstMatch.waitForExistence(timeout: 3) { app.menuItems["Select All"].firstMatch.tap() }
        name.typeText("Lecture\n")
        waitFor("named") { app.otherElements["Lecture"].firstMatch.exists || name.value as? String == "My paletteLecture" }
        let put = app.buttons.matching(NSPredicate(format: "label == 'Put on toolbar'")).allElementsBoundByIndex.last
        put?.tap()
        waitFor("on the toolbar in one") { onBar("Black") == nil }
    }

    func testAPaletteStaysOnThePageAndGoes() {
        open()
        app.buttons["Keep on the page"].firstMatch.tap()
        let box = app.otherElements["Colors on the page"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10))
        waitFor("the menu is away") { !isMenuUp }
        box.buttons["Brown"].firstMatch.tap()
        waitFor("a tap takes the color") { onBar("Brown")?.isSelected == true }
        // The eraser gives way to the pen.
        app.buttons["Eraser"].firstMatch.tap()
        box.buttons["Pink"].firstMatch.tap()
        waitFor("the pen has it") { onBar("Pink")?.isSelected == true }
        let before = box.frame
        box.buttons["Everyday"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5)))
        waitFor("it is moved by its name") { box.frame.minX < before.minX - 100 }
        box.buttons["Put away"].firstMatch.tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 5))
    }
}
