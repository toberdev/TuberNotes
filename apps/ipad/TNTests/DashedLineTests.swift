import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel

/// A dashed and a dotted line: what is drawn is its dashes, and what the pen
/// did is still one line.
@Suite("Ink: dashed and dotted lines")
struct DashedLineTests {
    private static let path = TestInk.polyline([CGPoint(x: 50, y: 100), CGPoint(x: 350, y: 100)])

    private static func pen(_ line: LineLook, _ kind: PenKind = .ball, width: CGFloat = 4) -> Pen {
        var pen = TestInk.pen(kind, width: width)
        pen.line = line
        return pen
    }

    private static func stroke(_ line: LineLook, _ kind: PenKind = .ball) -> InkStroke { .drawn(pen(line, kind), through: path) }

    private static func sweep(at x: Double, radius: Double = 1) -> EraserSweep {
        EraserSweep(from: CGPoint(x: x, y: 100), to: CGPoint(x: x, y: 100), radius: radius)
    }

    @Test("Dashes are three widths long and four apart, dots two apart, and there is no ink between them")
    func spacing() throws {
        let dashed = Self.stroke(.dashed).drawn.pieces, dotted = Self.stroke(.dotted).drawn.pieces
        #expect(Self.stroke(.solid).drawn.pieces.count == 1)
        #expect(dashed.count == 11 && dotted.count == 38)
        for (n, dash) in dashed.dropLast().enumerated() {
            #expect(abs(Double(dash[0].x) - (50 + 28 * Double(n))) < 0.05 && abs(Double(dash.last!.x) - (62 + 28 * Double(n))) < 0.05)
        }
        for (n, dot) in dotted.enumerated() { #expect(dot.count == 1 && abs(Double(dot[0].x) - (50 + 8 * Double(n))) < 0.05) }
        #expect(Self.stroke(.dashed).touches(Self.sweep(at: 56)) && !Self.stroke(.dashed).touches(Self.sweep(at: 70)))
        #expect(!Self.stroke(.dashed).outline.contains(CGPoint(x: 70, y: 100)) && Self.stroke(.dashed).outline.contains(CGPoint(x: 56, y: 100)))
    }

    @Test("It is one line to what reads writing, erased or not, and keeps its line through every edit and its bytes")
    func oneLine() throws {
        for line in [LineLook.dashed, .dotted] {
            let stroke = Self.stroke(line)
            #expect(stroke.pageLines.count == 1 && stroke.pageLines == Self.stroke(.solid).pageLines)
            let cut = TestInk.erased(stroke, along: [CGPoint(x: 200, y: 90), CGPoint(x: 200, y: 110)], radius: 10)
            #expect(cut.pageLines.count == 2 && cut.pen.line == line)
            #expect(cut.drawn.pieces.count < stroke.drawn.pieces.count)
            // What is left stays where it was.
            #expect(cut.drawn.pieces.first == stroke.drawn.pieces.first && cut.drawn.pieces.last == stroke.drawn.pieces.last)
            #expect(try Ink(data: InkEngine.encode(Ink(strokes: [cut]))).strokes == [cut])
        }
    }

    @Test("GoodNotes gets a line of one width as its own dashes and dots, and a fountain pen's as its pieces", arguments: [LineLook.dashed, .dotted])
    func toGoodNotes(line: LineLook) throws {
        func items(_ stroke: InkStroke) -> [GoodNotesFile.Stroke] {
            GoodNotesFile.Item.strokes(stroke, color: stroke.pen.color).compactMap { if case .stroke(let stroke) = $0 { stroke } else { nil } }
        }
        for kind in [PenKind.ball, .highlighter] {
            let sent = items(Self.stroke(line, kind))
            #expect(sent.count == 1 && sent[0].line == line)
            #expect(StrokePoints(StrokePoints.packed(sent[0]))?.line == line)
            #expect(items(Self.stroke(.solid, kind)).map(\.line) == [.solid])
        }
        let pieces = items(Self.stroke(line, .fountain))
        #expect(pieces.count == Self.stroke(line, .fountain).drawn.pieces.count && pieces.allSatisfy { $0.line == .solid })
    }

    @MainActor
    @Test("A width of the bar made dashed is dashed for every pen, and picked by its line as by its size")
    func onTheBar() throws {
        let store = MemoryPaletteStore(), palette = ToolPalette(store: store)
        func pen(_ kind: InkKind) throws -> Pen {
            guard case .ink(let kind, let preset) = palette.tool(for: kind) else { throw GoodNotesFault.notGoodNotes }
            return kind.pen(preset)
        }
        palette.setLine(.dotted, on: .medium, in: .pen)
        #expect(try [InkKind.fountain, .ball, .brush].map { try pen($0).line } == [.dotted, .dotted, .dotted])
        #expect(try pen(.highlighter).line == .solid && palette.widths.highlighterLines == ToolWidths.solid)
        #expect(palette.widths.width(of: palette.tool(for: .ball)) == .medium)
        // The same size and another line is another width.
        palette.resize(.thick, in: .pen, to: palette.widths.size(.medium, in: .pen))
        #expect(palette.widths.width(of: palette.tool(for: .ball)) == .medium)

        // It is there at the next launch, and a record of solid lines is what
        // it was before there were others.
        #expect(ToolPalette(store: store).widths.penLines == [.solid, .dotted, .solid])
        palette.setLine(.solid, on: .medium, in: .pen)
        let written = String(decoding: try JSONEncoder().encode(try #require(store.stored)), as: UTF8.self)
        #expect(!written.contains("Lines") && !written.contains("look"))
    }
}
