import XCTest

extension XCUIApplication {
    /// Types a key with modifiers until `happened`, five times at most and
    /// `wait` apart. On a Mac with no time to spare a test's key can come
    /// without its modifiers: the app is sent the key alone, and no Shift or
    /// Command before it, as a keyboard would send. It is typed again only
    /// while nothing has come of it, so a shortcut that does nothing still
    /// fails.
    @MainActor
    func typeKey(_ key: String, _ modifiers: XCUIElement.KeyModifierFlags, every wait: TimeInterval = 4, until happened: () -> Bool) {
        for _ in 0..<5 {
            typeKey(key, modifierFlags: modifiers)
            let end = Date().addingTimeInterval(wait)
            while Date() < end {
                if happened() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
        }
    }
}
