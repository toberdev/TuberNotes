import XCTest

extension XCUIApplication {
    /// Opens Insert, by where its button is. An open notebook is modal, so that
    /// VoiceOver keeps out of the library beneath it, and a tap on the button
    /// itself can take that for an alert: what it does to be rid of one loses
    /// the tap.
    @MainActor
    func openInsert(line: UInt = #line) {
        let insert = buttons["Insert"].firstMatch
        XCTAssertTrue(insert.waitForExistence(timeout: 60), "Insert", line: line)
        insert.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
