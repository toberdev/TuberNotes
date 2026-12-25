import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
import UIKit

/// A page of dense writing by itself, against the same page with other plies:
/// beneath it, hidden, above it, and itself seen through. A frame of a stroke
/// under the Pencil, a frame scrolled, a stroke put down and the screen's
/// picture. Every line it prints starts `PLIES`.
///
/// Wall-clock, so it runs only when `TN_BENCHMARKS` is set, alone, on an idle
/// machine, as `PageArrivalBenchmarkTests` says.
@Suite("Ply benchmark", .serialized, .enabled(if: ProcessInfo.processInfo.environment["TN_BENCHMARKS"] != nil, "A wall-clock benchmark, run only by the TuberNotesBenchmarks scheme"))
@MainActor
final class PlyBenchmarkTests: HostingSuite {
    /// Thirty lines of joined-up words: 960 strokes, moved by `offset` so that
    /// one ply's lie beside another's.
    private static func written(_ offset: Double = 0, at time: Int64 = 6_000) -> Ink {
        var strokes: [InkStroke] = []
        for row in 0..<30 {
            for word in 0..<32 {
                let points = (0..<34).map { n -> CGPoint in
                    let t = Double(n) / 33
                    return CGPoint(x: 40 + 16.6 * Double(word) + t * 12 + offset, y: 42 + 24 * Double(row) + sin(t * 14 + Double(row + word)) * 5 + offset)
                }
                strokes.append(InkStroke.drawn(testPen, through: points).renewed(at: time + Int64(strokes.count)))
            }
        }
        return Ink(strokes: strokes)
    }

    private struct Case {
        let name: String
        let page: PageRevision
    }

    private static let cases: [Case] = {
        let own = written(), others = [2.0: written(2, at: 8_000), 4.0: written(4, at: 10_000), 6.0: written(6, at: 12_000)]
        func ply(_ name: String, _ offset: Double, hidden: Bool = false, through: Int = 0) -> (ply: Ply, content: PlyContent) {
            (Ply(id: PlyID(), name: name, isHidden: hidden, seenThrough: through), PlyContent(ink: others[offset]!))
        }
        func page(_ plies: [(ply: Ply, content: PlyContent)], _ at: Int, through: Int = 0) -> Case {
            var plies = plies
            let ply = Ply(id: PlyID(), name: "Own", seenThrough: through)
            plies.insert((ply, PlyContent(ink: own)), at: at)
            return Case(name: "", page: PageRevision(plies, chosen: ply.id))
        }
        return [
            Case(name: "alone", page: PageRevision(ink: own, layers: [])),
            // The very same, to say how far two of one thing come apart.
            Case(name: "again alone", page: PageRevision(ink: own, layers: [])),
            Case(name: "3 beneath", page: page([ply("a", 2), ply("b", 4), ply("c", 6)], 3).page),
            Case(name: "3 hidden", page: page([ply("a", 2, hidden: true), ply("b", 4, hidden: true), ply("c", 6, hidden: true)], 1).page),
            Case(name: "1 above", page: page([ply("a", 2)], 0).page),
            Case(name: "3 above", page: page([ply("a", 2), ply("b", 4), ply("c", 6)], 0).page),
            Case(name: "seen through", page: page([], 0, through: 40).page),
            Case(name: "all", page: page([ply("a", 2, through: 30), ply("b", 4), ply("c", 6, hidden: true)], 1, through: 40).page),
        ]
    }()

    /// What the system charges this process for, and the most it has yet.
    private static func sayMemory(_ when: String) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return }
        print("PLIES memory \(when): \(info.phys_footprint >> 20) MB, at most \(info.ledger_phys_footprint_peak >> 20) MB")
    }

    /// The middle of `count` times, in milliseconds.
    private func middle(_ count: Int, _ work: () async throws -> Void) async rethrows -> Double {
        var times: [Double] = []
        for _ in 0..<count {
            let start = ContinuousClock.now
            try await work()
            times.append((ContinuousClock.now - start) / .milliseconds(1))
        }
        return times.sorted()[count / 2]
    }

    @Test("A stroke under the Pencil costs what it does on a page with no plies, whatever is beneath it or hidden, and one laid picture more where some are above or it is seen through")
    func plies() async throws {
        var found = Dictionary(uniqueKeysWithValues: Self.cases.map { ($0.name, Array(repeating: Double.infinity, count: 5)) })
        func keep(_ time: Double, _ n: Int, of one: Case) { found[one.name]![n] = min(found[one.name]![n], time) }
        // The pictures first, and nothing else until they are drawn: seconds of
        // drawing leave the processor slower for the frames after them.
        var glasses: [(one: Case, glass: InkRenderer)] = []
        // Metal hands back a command buffer that holds its frame, 32 MB of it,
        // until a pool drains, and none does in a loop that never waits.
        func frame(_ glass: InkRenderer, _ change: () -> Void = {}) {
            autoreleasepool {
                change()
                _ = glass.pixels()
            }
        }
        let size = CGSize(width: 834, height: 1194)
        for one in Self.cases {
            let beside = one.page.beside
            var drawn: Composite?
            // A renderer keeps the picture of what is beneath: a new one has it
            // to draw.
            keep(await middle(5) {
                drawn = await Renderer(assets: PlyNoAssets()).composite(geometry: .letter, paper: .drawn(.lined), layers: [], beside: beside, scale: 2, appearance: .light)
            }, 3, of: one)
            // And with one of them thinner, as a slider has it at each step.
            let kept = Renderer(assets: PlyNoAssets())
            var part = 1.0
            func thinner() async {
                let below = beside.below.enumerated().map { Beside.Shown(content: $1.content, opacity: $0 == 0 ? part : $1.opacity) }
                _ = await kept.composite(
                    geometry: .letter, paper: .drawn(.lined), layers: [], beside: Beside(below: below, above: beside.above, opacity: beside.opacity), scale: 2, appearance: .light
                )
                part -= 0.05
            }
            await thinner()
            keep(await middle(9) { await thinner() }, 4, of: one)
            let whole = try #require(drawn), glass = InkRenderer()
            glass.setPage(CGRect(x: 0, y: 0, width: 612, height: 792), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
            glass.setBackdrop(whole.image, raised: whole.raised, over: whole.over, opacity: whole.opacity)
            glass.setInk(one.page.ink)
            glass.setViewport(size: size, pixels: (1668, 2388), zoom: 1.36, offset: .zero)
            for _ in 0..<5 { frame(glass) }
            Self.sayMemory("pictured \(one.name)")
            glasses.append((one, glass))
        }
        try await Task.sleep(for: .seconds(2))

        // A stroke's worth of each a turn, in another order each time, so that
        // what else the machine is doing falls on them alike.
        var turns: [[String: [Double]]] = [], dice = ZoomDice(state: 7)
        for turn in 0..<25 {
            var these: [String: [Double]] = [:]
            for (one, glass) in glasses.shuffled(using: &dice) {
                frame(glass) { glass.setViewport(size: size, pixels: (1668, 2388), zoom: 1.36, offset: .zero) }
                glass.begin(LiveStroke(pen: testPen))
                var n = 0
                let live = await middle(40) {
                    let k = Double(n), y = 300 + 20 * sin(k / 4)
                    let samples = (0..<4).map { (s: Int) -> PenSample in
                        let part = Double(s)
                        return penSample(CGPoint(x: 60 + 10 * k + 2.5 * part, y: y), t: 0.016 * k + 0.004 * part)
                    }
                    frame(glass) { glass.add(samples) }
                    n += 1
                }
                glass.cancel()
                n = 0
                let scrolled = await middle(20) {
                    n += 1
                    frame(glass) { glass.setViewport(size: size, pixels: (1668, 2388), zoom: 1.4 + Double(n % 7) * 0.01, offset: CGPoint(x: 0, y: Double(n))) }
                }
                these[one.name] = [live, scrolled]
            }
            turns.append(these)
            if turn.isMultiple(of: 8) { Self.sayMemory("after turn \(turn)") }
        }
        glasses = []
        for one in Self.cases {
            for n in 0..<2 { found[one.name]![n] = turns.map { $0[one.name]![n] }.sorted()[turns.count / 2] }
        }
        /// How much more than the page alone, in the same turn.
        func more(_ name: String, _ n: Int) -> Double { turns.map { $0[name]![n] - $0["alone"]![n] }.sorted()[turns.count / 2] }

        for turn in 0..<4 {
            for one in Self.cases.shuffled(using: &dice) {
                // A host of its own, since one keeps its windows to its end, and a
                // moment for the last one's to go.
                try await Task.sleep(for: .milliseconds(100))
                let host = HostingSuite(), reporter = RecordingReporter(), (runtime, page, canvas) = try host.livePage(reporter, layers: [])
                runtime.restoreInk(on: page, one.page.ink, seq: InkSeq(2))
                canvas.setLayers([], beside: one.page.beside)
                var y = 40.0
                keep(await middle(40) {
                    autoreleasepool { commitStroke(on: canvas, from: CGPoint(x: 50, y: y), to: CGPoint(x: 90, y: y + 2)) }
                    y += 12
                }, 2, of: one)
                _ = runtime.retireAll()
            }
            Self.sayMemory("after the strokes of turn \(turn)")
        }
        for (n, what) in ["a frame of a stroke", "a frame scrolled", "a stroke put down", "the screen's picture", "and again, one thinner"].enumerated() {
            print("PLIES \(what): " + Self.cases.map { String(format: "%@ %.2f", $0.name, found[$0.name]![n]) }.joined(separator: ", ") + " ms")
        }
        for (n, what) in ["a frame of a stroke", "a frame scrolled"].enumerated() {
            print("PLIES \(what), more than alone in its turn: " + Self.cases.dropFirst().map { String(format: "%@ %+.2f", $0.name, more($0.name, n)) }.joined(separator: ", ") + " ms")
        }
        for name in ["3 beneath", "3 hidden"] {
            for n in 0..<3 { #expect(found[name]![n] < found["alone"]![n] * 1.25 + 0.5, "\(name), \(n)") }
        }
        for one in Self.cases { #expect(found[one.name]![0] < found["alone"]![0] * 2 + 1, "\(one.name)") }
        #expect(found["3 hidden"]![3] < found["alone"]![3] * 1.5 + 2, "what is hidden is not drawn")
    }
}

private struct PlyNoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("none") }
}
