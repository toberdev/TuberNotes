import CoreGraphics
import Foundation
import QuartzCore
import Testing
@testable import TNCanvas
@testable import TNModel

/// What one erase drag costs on a page dense with scribbles, measured where
/// the Pencil's samples arrive: the canvas's own entry points, on the main
/// thread, the mask and the renderer's rebuild included. Off unless the
/// runner's environment asks for it (`TEST_RUNNER_TN_BENCH=1`), because a
/// simulator's numbers are not an iPad's and the suite has no time to spare;
@Suite("Eraser benchmark: a drag over a dense page", .enabled(if: ProcessInfo.processInfo.environment["TN_BENCH"] != nil))
@MainActor
final class EraserBenchmarkTests: HostingSuite {
    /// A Letter page of handwriting-sized scribbles, 36 rows of 10, each a
    /// run of loops 50 points long, so every move of a drag across the page
    /// lands on ink.
    private static func densePage() -> Ink {
        var strokes: [InkStroke] = []
        for row in 0..<36 {
            for column in 0..<10 {
                let x0 = 20 + Double(column) * 58, y0 = 30 + Double(row) * 20
                let points = stride(from: 0.0, through: 1, by: 1.0 / 120).map { u -> CGPoint in
                    let turn = u * 2 * .pi * 7
                    return CGPoint(x: x0 + u * 50 + 4 * cos(turn), y: y0 + 7 * sin(turn))
                }
                strokes.append(InkStroke.drawn(testPen, through: points))
            }
        }
        return Ink(strokes: strokes)
    }

    private struct Run: CustomStringConvertible {
        let kind: CanvasEraser.Kind
        let strokes: Int
        let knots: Int
        let moves: [Double]
        let lift: Double
        let erased: Int

        private func quantile(_ q: Double) -> Double {
            let sorted = moves.sorted()
            return sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))]
        }

        var description: String {
            String(
                format: "%@: %d strokes, %d curve points; %d moves, median %.2f ms, p95 %.2f ms, worst %.2f ms; lift %.2f ms; %d strokes erased",
                "\(kind)", strokes, knots, moves.count, quantile(0.5) * 1000, quantile(0.95) * 1000, (moves.max() ?? 0) * 1000, lift * 1000, erased
            )
        }
    }

    /// One drag with `kind`, `diameter` across on the glass, down and back
    /// across the page in a zigzag, `steps` samples a leg: 190 is a sample
    /// every three points, 48 one every twelve, a fast hand.
    private func drag(_ kind: CanvasEraser.Kind, diameter: Double = 14, steps: Int = 190) throws -> Run {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        runtime.apply(CanvasEnvironment(tool: .eraser(CanvasEraser(kind, diameter: diameter)), theme: .macaron, appearance: .light))
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        let ink = Self.densePage()
        runtime.restoreInk(on: pages[0].id, ink, seq: InkSeq(2))
        defer { _ = runtime.retireAll() }

        var path: [CGPoint] = []
        for leg in 0..<4 {
            let y0 = 40 + Double(leg) * 180
            for step in 0..<steps {
                let u = Double(step) / Double(steps - 1)
                let x = leg.isMultiple(of: 2) ? 20 + u * 570 : 590 - u * 570
                path.append(CGPoint(x: x, y: y0 + u * 160))
            }
        }
        penDown(on: canvas, at: path[0])
        var moves: [Double] = []
        for (i, point) in path.dropFirst().enumerated() {
            let start = CACurrentMediaTime()
            canvas.toolMoved([penSample(point, t: 0.01 + Double(i) * 0.004)])
            moves.append(CACurrentMediaTime() - start)
        }
        let start = CACurrentMediaTime()
        penUp(on: canvas, at: path[path.count - 1], t: 0.01 + Double(path.count) * 0.004)
        let lift = CACurrentMediaTime() - start
        let after = reporter.inkChanges.last?.ink ?? ink
        let changed = after.strokes.filter { $0.mask.isEmpty == false }.count + (ink.strokes.count - after.strokes.count)
        return Run(
            kind: kind,
            strokes: ink.strokes.count,
            knots: ink.strokes.reduce(0) { $0 + $1.drawn.pieces.reduce(0) { $0 + $1.count } },
            moves: moves,
            lift: lift,
            erased: changed
        )
    }

    @Test("The renderer taking the dense page again, and one stroke's mask")
    func theParts() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        let canvas = try #require(runtime.canvases[pages[0].id])
        defer { _ = runtime.retireAll() }
        var ink = Self.densePage()
        canvas.surface.renderer.setInk(ink)
        var times: [Double] = []
        for i in 0..<40 {
            // One stroke changed each time, as an erase move changes one.
            let index = i % ink.strokes.count
            let area = EraseArea(radius: 7 * 1024, places: [EraseArea.Place(x: Int32(40 * 1024), y: Int32(40 * 1024))], kind: .precise)
            ink.strokes[index] = ink.strokes[index].erasing(area, replacingLast: false)
            let start = CACurrentMediaTime()
            canvas.surface.renderer.setInk(ink)
            times.append(CACurrentMediaTime() - start)
        }
        print("ERASER BENCHMARK setInk: median \(times.sorted()[times.count / 2] * 1000) ms")
        let stroke = Self.densePage().strokes[0]
        var masks: [Double] = []
        for i in 0..<40 {
            let area = EraseArea(radius: 7 * 1024, places: (0...i).map { EraseArea.Place(x: Int32((20 + Double($0)) * 1024), y: Int32(30 * 1024)) }, kind: .precise)
            let start = CACurrentMediaTime()
            _ = stroke.erasing(area, replacingLast: false).drawn
            masks.append(CACurrentMediaTime() - start)
        }
        print("ERASER BENCHMARK one stroke's mask: median \(masks.sorted()[masks.count / 2] * 1000) ms")
    }

    @Test("Precision, Standard and Stroke over 360 scribbles")
    func dragAcrossADensePage() throws {
        for kind in [CanvasEraser.Kind.precision, .standard, .stroke] {
            let run = try drag(kind)
            print("ERASER BENCHMARK \(run)")
            #expect(run.erased > 0)
        }
    }

    @Test("The middle and largest sizes, slow and fast, over 360 scribbles")
    func largeErasers() throws {
        // The bar's middle seed and the slider's most (`EraserMode.sizes`).
        for diameter in [60.0, 120] {
            for steps in [190, 48] {
                for kind in [CanvasEraser.Kind.precision, .standard, .stroke] {
                    let run = try drag(kind, diameter: diameter, steps: steps)
                    print("ERASER BENCHMARK \(Int(diameter)) pt, \(steps) a leg: \(run)")
                    #expect(run.erased > 0)
                }
            }
        }
    }
}
