import XCTest

/// Touches by where things are.
///
/// An open notebook is modal, so that VoiceOver keeps out of the library
/// beneath it, and XCTest takes it for an alert in the way of whatever is
/// tapped in it. What it does about one takes two or three seconds, more on a
/// busy Mac, and by then what was to be tapped can have gone or moved. A touch
/// on the app itself, at a place in it, is made at once.
extension XCUIApplication {
    /// How long a finger stays on what it is to carry before it sets off. Half
    /// a second picks a thing up, and what is picked up is what the finger is
    /// over when the app gets to it: on a busy Mac one that set off at once
    /// took the next thing along, or none.
    static let pickUp: TimeInterval = 1.2

    @MainActor
    func place(_ point: CGPoint) -> XCUICoordinate {
        coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
    }
}

extension XCUIElement {
    /// Where this is once it stands still on the screen, or nil if it doesn't
    /// within `seconds`. What is flying in is there from its first frame, and a
    /// tap on it then lands where it isn't. Still is for most of a second: a
    /// busy Mac can leave a flight standing in the air for a few frames.
    @MainActor
    func frameAtRest(in app: XCUIApplication, within seconds: TimeInterval = 30) -> CGRect? {
        let until = Date().addingTimeInterval(seconds)
        var last: CGRect?, since = Date()
        while Date() < until {
            let now = (try? snapshot())?.frame
            if now != last { (last, since) = (now, Date()) }
            if let now, !now.isEmpty, app.frame.contains(CGPoint(x: now.midX, y: now.midY)), Date().timeIntervalSince(since) > 0.8 { return now }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return nil
    }

    /// A tap on its middle, once it stands still.
    @MainActor
    func touch(in app: XCUIApplication, within seconds: TimeInterval = 30, line: UInt = #line) {
        guard let frame = frameAtRest(in: app, within: seconds) else { return XCTFail("\(self) never stood still on the screen", line: line) }
        app.place(CGPoint(x: frame.midX, y: frame.midY)).tap()
    }
}
