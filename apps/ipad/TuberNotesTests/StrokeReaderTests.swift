import CoreGraphics
import Foundation
import PencilKit
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

@Suite("The stroke reader: our ink as PencilKit's, and what comes back", .serialized)
struct StrokeReaderTests {
    private func stroke(_ points: [CGPoint], transform: StrokeTransform = .identity) -> InkStroke {
        var pen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255))
        pen.stabilization = 0
        let samples = points.enumerated().map { n, point in
            StrokeSample(t: UInt32(n * 40), x: Int32(point.x * 1024), y: Int32(point.y * 1024), force: 32768, altitude: 16384, azimuth: 0, roll: 0)
        }
        return InkStroke(id: StrokeID(), pen: pen, brushVersion: InkEngine.brushVersion, created: 5_000, transform: transform, samples: samples, mask: [])
    }

    private let across = (0...20).map { CGPoint(x: 100 + Double($0) * 5, y: 300) }

    @Test("A stroke is where it was drawn and when, and moved, grown and scaled with its transform")
    func conversion() throws {
        guard #available(iOS 27, *) else { return }
        let drawing = StrokeReader.drawing(of: Ink(strokes: [stroke(across)]), scale: 2)
        let path = try #require(drawing.strokes.first?.path)
        #expect(drawing.strokes.count == 1 && path.count == 21)
        #expect(path[0].location == CGPoint(x: 200, y: 600) && path[20].location == CGPoint(x: 400, y: 600))
        #expect(abs(path[20].timeOffset - 0.08) < 0.0001 && path.creationDate == Date(timeIntervalSince1970: 5))

        let moved = stroke(across, transform: try #require(StrokeTransform(CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: -100, ty: 10))))
        let there = try #require(StrokeReader.drawing(of: Ink(strokes: [moved]), scale: 1).strokes.first?.path)
        #expect(there[0].location == CGPoint(x: 100, y: 610) && there[20].location == CGPoint(x: 300, y: 610))
    }

    @Test("What an eraser took is not read: a stroke cut in two is two, and one cut away is none")
    func erasing() throws {
        guard #available(iOS 27, *) else { return }
        func erased(_ x: ClosedRange<Double>) -> Ink {
            let places = stride(from: x.lowerBound, through: x.upperBound, by: 2).map { EraseArea.Place(x: Int32($0 * 1024), y: 300 * 1024) }
            return Ink(strokes: [stroke(across).erasing(EraseArea(radius: 8 * 1024, places: places, kind: .standard), replacingLast: false)])
        }
        let cut = StrokeReader.drawing(of: erased(148...152), scale: 1).strokes
        #expect(cut.count == 2)
        #expect(cut.allSatisfy { stroke in stroke.path.allSatisfy { abs($0.location.x - 150) > 6 } })
        #expect(StrokeReader.drawing(of: erased(90...210), scale: 1).strokes.isEmpty)
    }

    @Test("Writing is made the size the reader reads best, whatever size it was written at")
    func scale() throws {
        let small = HandwrittenSamples.page(["the quick brown fox"], by: .small), large = try small.strokes.map { stroke in
            try #require(stroke.transformed(by: CGAffineTransform(scaleX: 12, y: 12)))
        }
        let a = StrokeReader.scale(for: small), b = StrokeReader.scale(for: Ink(strokes: large))
        #expect(a > 2 && b < 1 && abs(a / b - 12) < 0.5)
        #expect(StrokeReader.scale(for: Ink()) == 1)
    }

    @Test("Readings of one line are one line, its best first, and a word found inside another line is no line")
    func grouping() {
        let ids = (0..<8).map { _ in UUID() }
        func found(_ order: Int, _ text: String, _ strokes: Range<Int>, y: Double = 0) -> StrokeReader.Found {
            StrokeReader.Found(order: order, text: text, bounds: CGRect(x: Double(strokes.lowerBound) * 10, y: y, width: Double(strokes.count) * 10, height: 10), strokes: Set(ids[strokes]))
        }
        let groups = StrokeReader.grouped([
            found(1, "Ask Pray", 0..<4), found(2, "Ask Priya", 0..<4), found(3, "Ask", 0..<1), found(4, "f \\left( x \\right) = 2", 4..<8, y: 30),
        ])
        #expect(groups.map(\.text) == ["Ask Pray", "fx=2"] && groups[0].others == ["Ask Priya"])
        #expect(!groups[0].isFormula && groups[1].isFormula)
        let words = StrokeReader.words(of: groups[0], among: ["Ask": [found(0, "Ask", 0..<1)], "Pray": [found(0, "Pray", 1..<4)]])
        #expect(words == [0...10, 10...40])
        #expect(StrokeReader.words(of: groups[0], among: ["Ask": [found(0, "Ask", 0..<1)]]).isEmpty, "one word with no place, and none has")
    }

    @Test("A person whose languages it doesn't know has no stroke reader")
    func languages() {
        #expect(StrokeReader(languages: [Locale.Language(identifier: "tlh")]) == nil)
        guard #available(iOS 27, *) else { return }
        #expect(StrokeReader(languages: [Locale.Language(identifier: "en-GB")])?.knowsEveryLanguage == true)
        #expect(StrokeReader(languages: [Locale.Language(identifier: "en"), Locale.Language(identifier: "tlh")])?.knowsEveryLanguage == false)
    }

    @Test("Handwriting is read, whole and where it is, by PageReader as the app builds it")
    func reading() async throws {
        guard #available(iOS 27, *) else { return }
        let languages = [Locale.Language(identifier: "en")]
        let reader = PageReader(recognizer: TextRecognizer(languages: languages), pdf: PDFWords(), strokes: StrokeReader(languages: languages), languages: languages)
        let ink = HandwrittenSamples.page(["the ratio test converges", "ask about the lab report"], by: .joined, seed: 3)
        struct NoAssets: AssetReading {
            func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
        }
        let lines = try await reader.lines(
            geometry: .letter, paper: .drawn(.lined), layers: [], ink: ink, assets: NoAssets(), renderer: Renderer(assets: NoAssets())
        )
        #expect(lines.map { $0.text.lowercased() } == ["the ratio test converges", "ask about the lab report"])
        for line in lines {
            #expect(line.kind == .handwriting && ink.bounds.insetBy(dx: -4, dy: -4).contains(line.region.rect), "\(line.region)")
        }
    }
}
