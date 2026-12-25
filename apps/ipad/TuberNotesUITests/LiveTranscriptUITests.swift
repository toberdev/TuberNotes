import XCTest

@MainActor
final class LiveTranscriptUITests: XCTestCase {
    func testReadingBackWhileItRecords() throws {
        continueAfterFailure = false
        // Heard in place of the microphone: silence, long enough to scroll in.
        let sound = FileManager.default.temporaryDirectory.appending(path: "silence.wav")
        try Self.silence(seconds: 170).write(to: sound)
        defer { try? FileManager.default.removeItem(at: sound) }
        let app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNRecording", sound.path]
        app.launch()

        func line(_ number: Int) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Problem \(number) is on")).firstMatch
        }
        XCTAssertTrue(line(35).waitForExistence(timeout: 120), "The words go past the pane's foot")
        let latest = app.buttons["Go to the latest words"]
        XCTAssertFalse(latest.exists, "It keeps to the newest by itself")

        let pane = line(35).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: -300))
        pane.press(forDuration: 0.05, thenDragTo: pane.withOffset(CGVector(dx: 0, dy: 260)))
        XCTAssertTrue(latest.waitForExistence(timeout: 30), "Reading back has a way to return")
        let still = line(20)
        XCTAssertTrue(still.waitForExistence(timeout: 30))
        sleep(1)
        let before = still.frame
        sleep(5)
        XCTAssertEqual(still.frame.minY, before.minY, accuracy: 1, "New words don't move what is being read")
        XCTAssertTrue(latest.exists)
        attach("Reading back")

        latest.tap()
        XCTAssertTrue(latest.waitForNonExistence(timeout: 5), "The button goes at the newest words")
        sleep(5)
        XCTAssertFalse(latest.exists, "And it keeps to them again")
        attach("Following")
    }

    /// Out of its own menu, as a file another app can keep.
    func testARecordingsAudioIsShared() throws {
        continueAfterFailure = false
        let sound = FileManager.default.temporaryDirectory.appending(path: "short.wav")
        try Self.silence(seconds: 3).write(to: sound)
        defer { try? FileManager.default.removeItem(at: sound) }
        let app = XCUIApplication()
        app.launchArguments = ["-TNTestLibrary", UUID().uuidString, "-TNSmokeNotebook", "-TNRecording", sound.path, "-TNRecorded"]
        app.launch()
        // The toolbar has a More of its own, put away.
        func more() -> XCUIElement? { app.buttons.matching(identifier: "More").allElementsBoundByIndex.first { $0.isHittable && $0.frame.maxX < 320 } }
        let until = Date().addingTimeInterval(60)
        while more() == nil, Date() < until { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        try XCTUnwrap(more(), "it is over, and opened").tap()
        let share = app.buttons["Share"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        attach("Its menu")
        share.tap()
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), "the system has a file to keep")
        attach("Shared")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 16-bit mono at 16 kHz.
    private static func silence(seconds: Int) -> Data {
        var data = Data("RIFF".utf8)
        func add(_ number: some FixedWidthInteger) { withUnsafeBytes(of: number.littleEndian) { data.append(contentsOf: $0) } }
        let size = UInt32(seconds * 32_000)
        add(36 + size)
        data.append(Data("WAVEfmt ".utf8))
        add(UInt32(16))
        for field in [1, 1] as [UInt16] { add(field) }
        for rate in [16_000, 32_000] as [UInt32] { add(rate) }
        for field in [2, 16] as [UInt16] { add(field) }
        data.append(Data("data".utf8))
        add(size)
        return data + Data(count: Int(size))
    }
}
