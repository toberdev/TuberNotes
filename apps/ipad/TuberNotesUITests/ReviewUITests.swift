import UIKit
import XCTest

/// Flashcards by touch: every button of Review and of what opens from it, a
/// card made from what is selected and from tape, and cards the assistant
/// made.
@MainActor
final class ReviewUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication()
    }

    private func launch(_ shot: String, _ arguments: String...) {
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSeed", "-TNTheme", "slate", "-TNReview", shot] + arguments
        app.launch()
    }

    private func button(_ name: String) -> XCUIElement { app.buttons[name].firstMatch }
    private func starting(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", words)).firstMatch
    }

    private func expect(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 40), message, file: file, line: line)
        XCTAssertTrue(element.isHittable, "\(message): it can't be reached", file: file, line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, message, file: file, line: line)
    }

    private func picture(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    func testASitting() {
        launch("question")
        for answer in ["Again, ", "Hard, ", "Good, ", "Easy, "] {
            expect(button("Show answer"), "no question came up before \(answer)")
            button("Show answer").tap()
            expect(starting(answer), answer)
            starting(answer).tap()
        }
        expect(button("Undo last answer"), "an answer can be undone")
        button("Undo last answer").tap()
        expect(starting("Easy, "), "the last card came back with its answer")
        picture("Review")
        starting("Good, ").tap()
        expect(button("Show answer"), "the next question")
    }

    func testACardsOwnMenu() {
        launch("answer")
        expect(button("Card options"), "Review never came up")
        button("Card options").tap()
        for row in ["Edit", "Pause", "Go to page", "All cards", "Delete"] { XCTAssertTrue(button(row).waitForExistence(timeout: 5), row) }
        button("Edit").tap()
        expect(button("Save"), "Edit opens the card")
        expect(button("Swap question and answer"), "Swap")
        button("Swap question and answer").tap()
        app.textFields["Answer"].firstMatch.tap()
        app.typeText("in the matrix")
        button("Save").tap()
        XCTAssertTrue(button("Save").waitForNonExistence(timeout: 10))

        button("Card options").tap()
        button("All cards").tap()
        expect(button("Done"), "its cards")
        picture("A deck's cards")
        button("Done").tap()
        XCTAssertTrue(button("Done").waitForNonExistence(timeout: 10))

        button("Card options").tap()
        button("Pause").tap()
        expect(button("Card options"), "the next card")
        button("Card options").tap()
        button("Delete").tap()
        XCTAssertTrue(app.staticTexts["Delete this card?"].waitForExistence(timeout: 5))
        app.buttons.matching(identifier: "Delete").allElementsBoundByIndex.last?.tap()
        expect(button("Card options"), "the card after it")
        button("Card options").tap()
        button("Go to page").tap()
        XCTAssertTrue(button("Undo").waitForExistence(timeout: 30), "its page never opened")
    }

    func testBesideTheCard() {
        launch("side")
        expect(starting("Remind me"), "what is beside the card")
        XCTAssertTrue(starting("Today, ").exists, "the days to come")
        picture("Beside the card")
        starting("Remind me").tap()
        XCTAssertTrue(app.switches["Remind me"].waitForExistence(timeout: 5))
    }

    func testDone() {
        launch("done")
        XCTAssertTrue(app.staticTexts["Done for today"].firstMatch.waitForExistence(timeout: 40))
        expect(button("All cards"), "all its cards, with none due")
    }

    func testMadeFromTheNotebook() {
        launch("make")
        expect(button("Save card"), "the card never came up over the notebook")
        picture("A new card")
        button("Save card").tap()
        XCTAssertTrue(button("Save card").waitForNonExistence(timeout: 10))
    }

    func testMadeFromTape() {
        launch("makeTape")
        expect(button("Save card"), "the card never came up over the notebook")
        XCTAssertFalse(button("Swap question and answer").exists, "what tape hides is the answer")
        picture("A card from tape")
        button("Cancel").tap()
        XCTAssertTrue(button("Save card").waitForNonExistence(timeout: 10))
    }

    func testByTheAssistant() {
        launch("written")
        expect(button("Make cards"), "it never asked which page")
        button("Next page").tap()
        button("Previous page").tap()
        button("Make cards").tap()
        expect(button("Save 4 cards"), "nothing was made")
        starting("What comes after prophase?").tap()
        expect(button("Save 3 cards"), "one can be left out")
        picture("Cards from a page")
        button("Save 3 cards").tap()
        XCTAssertTrue(button("Save 3 cards").waitForNonExistence(timeout: 10))
    }
}
