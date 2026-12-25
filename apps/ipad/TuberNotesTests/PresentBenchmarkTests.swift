import Foundation
import QuartzCore
import Synchronization
import Testing
@testable import TNCanvas
@testable import TNModel
import UIKit

/// What an audience costs a stroke: the main thread's part of each batch of
/// Pencil samples, how long each of the page's own frames waits and draws, and
/// the GPU's part of them, over a page with thousands of strokes, alone, with
/// the small picture beside it, and with a screen of 2560 pixels as well. It
/// runs only when asked (`TEST_RUNNER_TN_BENCH=1`): a simulator's GPU is the
/// Mac's, so the numbers say how the three compare.
@Suite("Presenting benchmark: a stroke over a dense page", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil), .serialized)
@MainActor
final class PresentBenchmarkTests: HostingSuite {
    private final class Frames: Sendable {
        private let held = Mutex<(page: [Double], audience: [Double])>(([], []))
        func add(_ time: Double, _ view: InkGlass.Purpose) {
            held.withLock { if view == .audience { $0.audience.append(time) } else { $0.page.append(time) } }
        }
        func take() -> (page: [Double], audience: [Double]) {
            held.withLock { all in
                defer { all = ([], []) }
                return all
            }
        }
    }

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

    @Test("Alone, beside a small picture, and on a screen as well")
    func strokes() async throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter), page = descriptors(1)[0]
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        let paper = UIGraphicsImageRenderer(size: CGSize(width: 612, height: 792)).image {
            UIColor.white.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 612, height: 792))
        }
        runtime.installContent(.editable(id: page.id, ink: Self.ink, layers: [], composite: Composite(image: paper.cgImage!), inkSeq: InkSeq(1)))
        let canvas = try #require(runtime.canvases[page.id]), frames = Frames()
        canvas.surface.renderer.timeFrames { frames.add($1, $0) }
        try await Task.sleep(for: .seconds(1))

        /// Three seconds of writing, two samples and two foretold every 8 ms.
        func write() async throws -> String {
            _ = frames.take()
            func point(_ n: Int) -> CGPoint { CGPoint(x: 60 + 400 * Double(n) / 800, y: 80 + sin(Double(n) / 6) * 7) }
            var main: [Double] = []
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
            return [Self.say("main", main), Self.say("GPU page", gpu.page), Self.say("GPU audience", gpu.audience)].joined(separator: ", ")
        }
        func environment(_ audience: AudienceSetup?, _ tool: CanvasTool = .pen(testPen)) -> CanvasEnvironment {
            CanvasEnvironment(tool: tool, theme: .macaron, appearance: .light, audience: audience)
        }

        print("PRESENT-BENCH median / 95% / most")
        print("PRESENT-BENCH alone:", try await write())
        let window = try #require(runtime.view.window)
        let small = runtime.audienceView(frames: 30) as! AudienceView, screen = runtime.audienceView(frames: 60) as! AudienceView
        small.frame = CGRect(x: 40, y: 900, width: 288, height: 162)
        screen.frame = CGRect(x: 0, y: 500, width: 2560 / window.screen.scale, height: 1440 / window.screen.scale)
        window.addSubview(small)
        runtime.apply(environment(AudienceSetup(showsWholePage: false, isBlank: false)))
        try await waitUntil { small.page != nil }
        print("PRESENT-BENCH a small picture:", try await write())
        window.addSubview(screen)
        try await waitUntil { screen.page != nil }
        print("PRESENT-BENCH and a screen:", try await write())
        runtime.apply(environment(nil))
        try await Task.sleep(for: .seconds(1))
        print("PRESENT-BENCH alone again:", try await write())
        #expect(canvas.surface.renderer.audienceCount == 0)
        _ = runtime.retireAll()
    }
}
