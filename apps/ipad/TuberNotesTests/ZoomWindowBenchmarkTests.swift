import Foundation
import QuartzCore
import Synchronization
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What the zoom window costs a stroke: the main thread's part of each batch
/// of Pencil samples and the GPU's part of each frame, over a page with
/// thousands of strokes, with the window away, up, and written in. It runs
/// only when the runner's environment asks for it (`TEST_RUNNER_TN_BENCH=1`):
/// a simulator's GPU is the Mac's, so the numbers say how the three compare.
@Suite("Zoom window benchmark: a stroke over a dense page", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil), .serialized)
@MainActor
final class ZoomWindowBenchmarkTests: HostingSuite {
    private final class Frames: Sendable {
        let seconds = Mutex<(page: [Double], window: [Double])>(([], []))
        func take() -> (page: [Double], window: [Double]) {
            seconds.withLock { held in
                defer { held = ([], []) }
                return held
            }
        }
    }

    /// Forty lines of small writing, 4,000 strokes.
    private static let ink = Ink(strokes: (0..<4000).map { index in
        let letter = Double(index % 100), foot = 30 + Double(index / 100) * 18
        return InkStroke.drawn(testPen, through: (0..<14).map { step -> CGPoint in
            let along = Double(step)
            return CGPoint(x: 40 + letter * 5.3 + along * 0.3, y: foot + sin(along * 1.3 + letter) * 4)
        })
    })

    private static func say(_ name: String, _ seconds: [Double]) -> String {
        guard !seconds.isEmpty else { return "\(name) none" }
        let sorted = seconds.sorted()
        func ms(_ share: Double) -> String { String(format: "%.3f", sorted[min(sorted.count - 1, Int(Double(sorted.count) * share))] * 1000) }
        return "\(name) \(ms(0.5)) / \(ms(0.95)) / \(ms(1)) ms (\(sorted.count))"
    }

    @Test("Away, up, and written in")
    func strokes() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let page = PageDescriptor(id: PageID(), geometry: .letter, writing: WritingLines(first: 30, spacing: 18, left: 40, right: 580))
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        runtime.installContent(.editable(id: page.id, ink: Self.ink, layers: [], composite: nil, inkSeq: InkSeq(1)))
        runtime.setZoomWindowPlace(ZoomWindowPlace.rect(in: runtime.view.bounds.size, left: 16, right: 16, margin: 20))
        let canvas = try #require(runtime.canvases[page.id]), frames = Frames()
        canvas.surface.renderer.timeFrames { view, time in
            frames.seconds.withLock { if view == .closeUp { $0.window.append(time) } else { $0.page.append(time) } }
        }
        try await Task.sleep(for: .seconds(1))

        func environment(_ out: Bool) -> CanvasEnvironment {
            CanvasEnvironment(tool: .pen(testPen), theme: .macaron, appearance: .light, zoomWindow: out ? ZoomWindowSetup() : nil)
        }
        /// Three seconds of writing, two samples and two foretold every 8 ms.
        func write(inWindow: Bool) async throws -> String {
            _ = frames.take()
            let rect = inWindow ? try #require(runtime.zoomWindow?.frame).rect : CGRect(x: 60, y: 60, width: 140, height: 36)
            func point(_ n: Int) -> CGPoint {
                CGPoint(x: rect.minX + rect.width * (0.05 + 0.6 * Double(n) / 800), y: rect.midY + sin(Double(n) / 6) * rect.height * 0.2)
            }
            var main: [Double] = []
            canvas.pencilLands(inZoomWindow: inWindow)
            canvas.received(.began, real: [penSample(point(0))], pencil: true)
            for step in 1..<375 {
                let from = CACurrentMediaTime()
                canvas.received(
                    .moved, real: [penSample(point(step * 2 - 1), t: Double(step * 2 - 1) / 240), penSample(point(step * 2), t: Double(step * 2) / 240)],
                    predicted: [penSample(point(step * 2 + 1), t: Double(step * 2 + 1) / 240), penSample(point(step * 2 + 2), t: Double(step * 2 + 2) / 240)],
                    pencil: true
                )
                main.append(CACurrentMediaTime() - from)
                try await Task.sleep(for: .milliseconds(8))
            }
            canvas.received(.ended, real: [], pencil: true)
            canvas.pencilLeft()
            let gpu = frames.take()
            return [Self.say("main", main), Self.say("GPU page", gpu.page), Self.say("GPU window", gpu.window)].joined(separator: ", ")
        }

        print("ZOOM-BENCH median / 95% / most")
        print("ZOOM-BENCH away, on the page:", try await write(inWindow: false))
        runtime.apply(environment(true))
        try await Task.sleep(for: .seconds(1))
        print("ZOOM-BENCH up, on the page:", try await write(inWindow: false))
        print("ZOOM-BENCH up, in the window:", try await write(inWindow: true))

        // Going along the line: what is drawn changes on every frame.
        _ = frames.take()
        let window = try #require(runtime.zoomWindow)
        window.perform(.follow)
        for step in 0..<12 {
            window.perform(step.isMultiple(of: 4) ? .down : .right)
            try await Task.sleep(for: .milliseconds(400))
        }
        let moving = frames.take()
        print("ZOOM-BENCH going along:", [Self.say("GPU page", moving.page), Self.say("GPU window", moving.window)].joined(separator: ", "))
        runtime.apply(environment(false))
        try await Task.sleep(for: .seconds(1))
        print("ZOOM-BENCH away again, on the page:", try await write(inWindow: false))
        #expect(!canvas.surface.renderer.holdsCloseUp)
        _ = runtime.retireAll()
    }
}
