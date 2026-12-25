import Foundation

/// How long something may take. GitHub's Macs are shared, and take two or
/// three times as long as one with nothing else to do, so there
/// (`TN_SHARED_MAC`) it is four times as long: something become ten times
/// slower is still found.
func budget(_ time: Duration) -> Duration {
    ProcessInfo.processInfo.environment["TN_SHARED_MAC"] == nil ? time : time * 4
}
