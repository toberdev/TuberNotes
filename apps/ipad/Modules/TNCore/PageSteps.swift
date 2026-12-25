import Foundation
import os

/// The steps that bring a page into view, timed: read from the space,
/// decoded by the ink engine, its composite rendered, its canvas built (the
/// kept ink on the GPU and the backdrop as a texture), and its first frame
/// on the screen. Each is a signpost interval under the subsystem's `pages`
/// category, so Instruments' Points of Interest shows them on a device, and
/// under `TN_TRACE` each is mirrored to stderr with its duration, which is
/// what `Tools/device` captures.
///
/// Once per page per step, never per frame or per Pencil sample: a page
/// arrives a few times a second at the most.
package enum PageSteps {
    package enum Step: String, CaseIterable, Sendable {
        /// The page's bytes from the space.
        case read
        /// The ink archive through the engine.
        case decode
        /// Every stroke's shape, by the engine, off the main thread.
        case shape
        /// Paper and layers to one bitmap.
        case composite
        /// From the window asking for a page to the notebook holding it.
        case load
        /// A canvas built: the controller, its kept ink and its backdrop.
        case build
        /// The kept ink's curves and buffers, inside `build`.
        case ink
        /// The backdrop's texture, inside `build`.
        case backdrop
        /// From a canvas built to its first frame on the screen.
        case firstFrame
        /// How long a page was in view and not yet drawn.
        case shownWaiting
    }

    private static let signposter = OSSignposter(subsystem: "com.tubernotes.v2", category: "pages")

    /// One step under way.
    package struct Interval: Sendable {
        fileprivate let step: Step
        fileprivate let state: OSSignpostIntervalState
        fileprivate let start: ContinuousClock.Instant
    }

    package static func begin(_ step: Step) -> Interval {
        let id = signposter.makeSignpostID()
        let state: OSSignpostIntervalState
        // A signpost's name is a static string, so each step spells its own.
        switch step {
        case .read: state = signposter.beginInterval("read", id: id)
        case .decode: state = signposter.beginInterval("decode", id: id)
        case .shape: state = signposter.beginInterval("shape", id: id)
        case .composite: state = signposter.beginInterval("composite", id: id)
        case .load: state = signposter.beginInterval("load", id: id)
        case .build: state = signposter.beginInterval("build", id: id)
        case .ink: state = signposter.beginInterval("ink", id: id)
        case .backdrop: state = signposter.beginInterval("backdrop", id: id)
        case .firstFrame: state = signposter.beginInterval("firstFrame", id: id)
        case .shownWaiting: state = signposter.beginInterval("shownWaiting", id: id)
        }
        return Interval(step: step, state: state, start: .now)
    }

    /// Ends the interval and returns how long it took, in seconds.
    @discardableResult
    package static func end(_ interval: Interval) -> Double {
        switch interval.step {
        case .read: signposter.endInterval("read", interval.state)
        case .decode: signposter.endInterval("decode", interval.state)
        case .shape: signposter.endInterval("shape", interval.state)
        case .composite: signposter.endInterval("composite", interval.state)
        case .load: signposter.endInterval("load", interval.state)
        case .build: signposter.endInterval("build", interval.state)
        case .ink: signposter.endInterval("ink", interval.state)
        case .backdrop: signposter.endInterval("backdrop", interval.state)
        case .firstFrame: signposter.endInterval("firstFrame", interval.state)
        case .shownWaiting: signposter.endInterval("shownWaiting", interval.state)
        }
        let elapsed = ContinuousClock.now - interval.start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        TNLog.event(.pages, "\(interval.step.rawValue) \(String(format: "%.2f", seconds * 1000)) ms")
        #if DEBUG
        readings.withLock { $0[interval.step, default: []].append(seconds) }
        #endif
        return seconds
    }

    #if DEBUG
    /// Every duration ended since the last `reset`, by step, for the
    /// benchmark that reads them. Not in the build people hold.
    private static let readings = OSAllocatedUnfairLock<[Step: [Double]]>(initialState: [:])

    package static func taken() -> [Step: [Double]] { readings.withLock { $0 } }

    package static func reset() { readings.withLock { $0.removeAll() } }
    #endif
}
