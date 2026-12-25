import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
import UIKit

/// A table of 30 rows and 8 columns with writing in every cell, against the
/// same strokes on a page with none: a frame of the canvas, a stroke landing,
/// the page's picture, and the page opened. Every line it prints starts
/// `TABLE`.
///
/// Wall-clock, so it runs only when `TN_BENCHMARKS` is set, alone, on an idle
/// machine, as `PageArrivalBenchmarkTests` says.
@Suite("Table benchmark", .serialized, .enabled(if: ProcessInfo.processInfo.environment["TN_BENCHMARKS"] != nil, "A wall-clock benchmark, run only by the TuberNotesBenchmarks scheme"))
@MainActor
final class TableBenchmarkTests: HostingSuite {
    private static let table = Layer(id: LayerID(), transform: .translation(x: 34, y: 30), payload: .table(TableLayer(
        columns: (0..<8).map { _ in TableLayer.Column(width: 68) }, rows: (0..<30).map { _ in TableLayer.Row(height: 24) }, hasHeader: true
    )), raised: 5_000)

    /// Four joined-up words in every cell: 960 strokes.
    private static let written: Ink = {
        let places = TablePlaces(table)!
        var strokes: [InkStroke] = []
        for row in 0..<30 {
            for column in 0..<8 {
                let toPage = places.toPage(row, column)
                for word in 0..<4 {
                    let points = (0..<34).map { n -> CGPoint in
                        let t = Double(n) / 33
                        return CGPoint(x: 5 + 15 * Double(word) + t * 12, y: 12 + sin(t * 14 + Double(row + column)) * 5).applying(toPage)
                    }
                    strokes.append(InkStroke.drawn(testPen, through: points).renewed(at: 6_000 + Int64(strokes.count)))
                }
            }
        }
        return Ink(strokes: strokes)
    }()

    private struct Case {
        let name: String
        let layers: [Layer]
        let ink: Ink
    }

    private static let cases = [
        Case(name: "page", layers: [], ink: written),
        Case(name: "table", layers: [table], ink: written.settling(Set(written.strokes.map(\.id)), on: [table])),
    ]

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

    @Test("A table full of ink draws, takes a stroke and opens as a page of the same ink does")
    func full() async throws {
        #expect(Self.cases[1].ink.strokes.allSatisfy { $0.hold?.cell != nil })
        var found: [String: [Double]] = [:]
        for turn in 0..<2 {
            for one in Self.cases {
                let renderer = Renderer(assets: TableNoAssets())
                let whole = try #require(await renderer.composite(geometry: .letter, paper: .drawn(.lined), layers: one.layers, scale: 2, appearance: .light))
                let glass = InkRenderer()
                glass.setPage(CGRect(x: 0, y: 0, width: 612, height: 792), paper: SIMD4(1, 1, 1, 1), outline: .zero, radius: 0, lineWidth: 0)
                glass.setBackdrop(whole.image, raised: whole.raised)
                glass.setInk(one.ink)
                var step = 0.0
                // Metal hands back a command buffer that holds its frame, 32 MB of
                // it, until a pool drains, and none does in a loop that never waits.
                func frame() {
                    autoreleasepool {
                        step += 1
                        glass.setViewport(size: CGSize(width: 834, height: 1194), pixels: (1668, 2388), zoom: 1.4 + step.truncatingRemainder(dividingBy: 7) * 0.01, offset: CGPoint(x: 0, y: step.truncatingRemainder(dividingBy: 40)))
                        _ = glass.pixels()
                    }
                }
                for _ in 0..<10 { frame() }
                let scrolled = await middle(120) { frame() }

                let reporter = RecordingReporter(), (runtime, page, canvas) = try livePage(reporter, layers: one.layers)
                runtime.restoreInk(on: page, one.ink, seq: InkSeq(2))
                var y = 40.0
                let landed = await middle(40) {
                    autoreleasepool { commitStroke(on: canvas, from: CGPoint(x: 50, y: y), to: CGPoint(x: 90, y: y + 2)) }
                    y += 12
                }
                #expect(canvas.ink.strokes.last?.hold?.cell != nil || one.layers.isEmpty)
                _ = runtime.retireAll()

                let picture = try await middle(12) {
                    _ = try #require(await renderer.snapshot(geometry: .letter, paper: .drawn(.lined), layers: one.layers, ink: one.ink, region: nil, width: 1224, height: 1584))
                }

                let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                defer { try? FileManager.default.removeItem(at: folder) }
                let made = try await Notebook.create(at: folder, schedule: fast), first = made.pageIDs[0]
                made.windowChanged(to: [first])
                try await waitUntil { made.state(of: first)?.content != nil }
                try made.insertLayers(one.layers, on: first)
                made.inkChanged(on: first, one.ink)
                #expect(await made.close() == .clean)
                let opened = try await middle(12) { _ = try await made.store.loadPage(first) }
                if turn == 1 { found[one.name] = [scrolled, landed, picture, opened] }
            }
        }
        for (n, what) in ["a frame scrolled", "a stroke put down", "the page's picture", "the page read"].enumerated() {
            print(String(format: "TABLE %@: page %.2f ms, table %.2f ms", what, found["page"]![n], found["table"]![n]))
        }
        for n in 0..<4 { #expect(found["table"]![n] < found["page"]![n] * 1.6 + 1) }
    }
}

private struct TableNoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("none") }
}
