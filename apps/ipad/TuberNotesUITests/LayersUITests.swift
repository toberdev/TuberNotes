import UIKit
import XCTest

/// Layers by touch: out of the page's menu, each button of the panel and of
/// what is off a layer's dots, and a selection moved to another.
@MainActor
final class LayersUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(_ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNTheme", "slate"] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }

    private func press(_ name: String, line: UInt = #line) {
        let here = button(name)
        XCTAssertTrue(here.waitForExistence(timeout: 30), name, line: line)
        here.tap()
    }

    private func waitFor(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
        let until = Date().addingTimeInterval(30)
        while !condition(), Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.2)) }
        XCTAssertTrue(condition(), message, line: line)
    }

    private func says(_ layer: String) -> String { button(layer).value as? String ?? "" }

    func testEveryButton() {
        launch("-TNInkTools", "layers")
        for name in ["Add a layer", "Close", "Hide Labels", "Labels", "More for Labels", "Hide Outline", "Outline", "More for Outline", "Color"] {
            let here = button(name)
            XCTAssertTrue(here.waitForExistence(timeout: 60), name)
            XCTAssertGreaterThanOrEqual(min(here.frame.width, here.frame.height), 43.9, name)
        }
        XCTAssertEqual([says("Labels"), says("Outline"), says("Color")], ["You're writing here", "Locked", "40% see-through"])

        // Which is written on, by its name.
        press("Color")
        waitFor("written on") { says("Color").hasPrefix("You're writing here") && says("Labels").isEmpty }
        press("Labels")
        waitFor("and back") { button("Labels").isSelected }

        // The eye, and an undo of it.
        press("Hide Labels")
        waitFor("hidden, and the nearest that can be is written on") { says("Labels") == "Hidden" && says("Color").hasPrefix("You're writing here") }
        press("Labels")
        waitFor("shown by writing on it") { says("Labels") == "You're writing here" }
        button("Undo").tap()
        waitFor("hidden again") { says("Labels") == "Hidden" }
        press("Show Labels")

        // A new one, and all that is off its dots.
        press("Add a layer")
        waitFor("over the one written on") { button("Layer 4").exists && button("Layer 4").isSelected }
        press("More for Layer 4")
        press("Move down")
        press("Move up")
        let slider = app.sliders["See-through"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 30))
        slider.adjust(toNormalizedSliderPosition: 0.5)
        let locked = app.switches["Locked"].firstMatch
        locked.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        locked.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        press("Rename")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "its name is asked once its card has gone")
        field.typeText(" notes")
        app.alerts.buttons["Rename"].tap()
        waitFor("its new name") { button("Layer 4 notes").exists && says("Layer 4 notes").contains("see-through") }
        press("More for Layer 4 notes")
        press("Delete layer")
        XCTAssertTrue(button("Layer 4 notes").waitForNonExistence(timeout: 30))
        // A locked one's name has what unlocks it.
        press("Outline")
        XCTAssertTrue(button("Delete layer").waitForExistence(timeout: 30))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap()
        press("Close")
        XCTAssertTrue(button("Add a layer").waitForNonExistence(timeout: 30))
        XCTAssertTrue(app.state == .runningForeground)
    }

    /// Of three, topmost first: onto the next, to the bottom and to the top,
    /// each one undo.
    func testCarryALayer() {
        launch("-TNInkTools", "layers")
        XCTAssertTrue(button("Labels").waitForExistence(timeout: 60))
        /// One still in the hand is not in the list.
        func order() -> [String] {
            ["Labels", "Outline", "Color"].filter { button($0).exists }.sorted { button($0).frame.minY < button($1).frame.minY }
        }
        func carry(_ name: String, to other: String) {
            button(name).press(forDuration: 0.6, thenDragTo: button(other), withVelocity: 200, thenHoldForDuration: 0.8)
        }
        XCTAssertEqual(order(), ["Labels", "Outline", "Color"])
        carry("Labels", to: "Outline")
        waitFor("onto the next") { order() == ["Outline", "Labels", "Color"] }
        carry("Outline", to: "Color")
        waitFor("to the bottom") { order() == ["Labels", "Color", "Outline"] }
        carry("Outline", to: "Labels")
        waitFor("to the top") { order() == ["Outline", "Labels", "Color"] }
        button("Undo").tap()
        waitFor("undone") { order() == ["Labels", "Color", "Outline"] }
        // Let go over the page, nothing moves.
        let page = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4))
        button("Labels").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.6, thenDragTo: page, withVelocity: 300, thenHoldForDuration: 0.5)
        waitFor("let go elsewhere") { order() == ["Labels", "Color", "Outline"] }
    }

    func testOutOfTheMenuOnANewPage() {
        launch("-TNPagesPanel")
        press("Layers")
        XCTAssertTrue(button("Layer 1").waitForExistence(timeout: 30))
        XCTAssertEqual(says("Layer 1"), "You're writing here")
        press("More for Layer 1")
        XCTAssertFalse(button("Delete layer").isEnabled, "the last one stays")
    }

    func testMoveToLayer() {
        launch("-TNInkTools", "layers")
        XCTAssertTrue(button("Labels").waitForExistence(timeout: 60))
        press("Close")
        press("Lasso")
        let page = app.windows.firstMatch
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.44)).press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.62)))
        press("More")
        press("Move to layer")
        // Its row says it is locked after its name.
        let outline = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Outline'")).firstMatch
        XCTAssertTrue(outline.waitForExistence(timeout: 30))
        XCTAssertFalse(outline.isEnabled, "locked")
        press("Color")
        XCTAssertTrue(button("More").waitForNonExistence(timeout: 30), "what was selected is on another layer")
    }

    func testPictures() {
        for (shot, name) in [("layers", "Add a layer"), ("layersCard", "Delete layer"), ("layersNone", "Add a layer")] {
            launch("-TNInkTools", shot)
            XCTAssertTrue(button(name).waitForExistence(timeout: 60), shot)
            let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            picture.name = shot
            picture.lifetime = .keepAlways
            add(picture)
        }
    }
}
