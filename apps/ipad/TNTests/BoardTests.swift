import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNModel

/// A stroke whose first sample is at `x`, `y` in 1/1024 point, the unit a
/// stroke keeps its places in, so an edge is an edge and not near one.
private func stroke(x: Int32, y: Int32, transform: StrokeTransform = .identity) -> InkStroke {
    let samples = [(x, y), (x &+ 40_000, y &- 9_000)].enumerated().map { n, place in
        StrokeSample(t: UInt32(n) * 80, x: place.0, y: place.1, force: 30_000, altitude: 9_000, azimuth: 0, roll: 0)
    }
    return InkStroke(id: StrokeID(), pen: TestInk.pen(), brushVersion: InkEngine.brushVersion, created: 0, transform: transform, samples: samples, mask: [])
}

/// The cells that say a point is theirs, asked of every column and row there
/// is by the rule as it is written: the top and left edges are a cell's, and
/// the bottom and right ones only where the board ends.
private func owners(of point: CGPoint) -> [TileCell] {
    func holding(_ place: Double) -> [Int32] {
        BoardGrid.cells.filter { cell in
            let low = Double(cell) * BoardGrid.tileEdge
            return place >= low && (place < low + BoardGrid.tileEdge || (cell == BoardGrid.cells.upperBound && place == BoardExtent.halfEdge))
        }
    }
    return holding(point.x).flatMap { column in holding(point.y).map { TileCell(column: column, row: $0) } }
}

/// The same numbers on every run, so a failure is found again.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("A board's grid: every stroke has one home")
struct BoardGridTests {
    private static let extent = Int32(BoardExtent.halfEdge * StrokeSample.positionUnits)
    private static let edge = Int32(BoardGrid.tileEdge * StrokeSample.positionUnits)

    @Test("The cells cover the board and no more")
    func cellsCoverTheBoard() {
        #expect(Double(BoardGrid.cells.lowerBound) * BoardGrid.tileEdge == -BoardExtent.halfEdge)
        #expect(Double(BoardGrid.cells.upperBound + 1) * BoardGrid.tileEdge == BoardExtent.halfEdge)
        #expect(BoardGrid.rect(of: TileCell(column: -1, row: 2)) == CGRect(x: -1_024, y: 2_048, width: 1_024, height: 1_024))
    }

    @Test("A stroke anywhere on the board has exactly one home, the cell its first sample is in")
    func oneHomeAnywhere() {
        var random = Seeded(state: 1)
        for _ in 0..<4_000 {
            let place = (Int32.random(in: -Self.extent...Self.extent, using: &random), Int32.random(in: -Self.extent...Self.extent, using: &random))
            let stroke = stroke(x: place.0, y: place.1)
            #expect(owners(of: stroke.samples[0].point) == [BoardGrid.home(of: stroke)], "at \(place)")
        }
    }

    @Test("A stroke on an edge, a hair before it, or a hair past it has exactly one home")
    func oneHomeOnEveryEdge() {
        for cell in BoardGrid.cells {
            let edge = cell * Self.edge
            for (nudge, home) in [(Int32(-1), cell - 1), (0, cell), (1, cell)] where BoardGrid.cells.contains(home) {
                let across = BoardGrid.home(of: stroke(x: edge + nudge, y: -5))
                let down = BoardGrid.home(of: stroke(x: 5, y: edge + nudge))
                #expect(across == TileCell(column: home, row: -1))
                #expect(down == TileCell(column: 0, row: home))
                #expect(owners(of: CGPoint(x: Double(edge + nudge) / 1_024, y: -5.0 / 1_024)) == [across])
            }
        }
    }

    @Test("The board's own corners are in the cells at them")
    func theBoardsCorners() {
        let e = Self.extent
        for (x, y, column, row) in [(-e, -e, -64, -64), (e, -e, 63, -64), (-e, e, -64, 63), (e, e, 63, 63)] as [(Int32, Int32, Int32, Int32)] {
            let home = BoardGrid.home(of: stroke(x: x, y: y))
            #expect(home == TileCell(column: column, row: row))
            #expect(owners(of: CGPoint(x: Double(x) / 1_024, y: Double(y) / 1_024)) == [home])
        }
        #expect(!BoardExtent.contains(CGPoint(x: BoardExtent.halfEdge + 1.0 / 1_024, y: 0)))
        #expect(!BoardExtent.contains(CGPoint(x: 0, y: Double.nan)))
    }

    @Test("A moved, turned or scaled stroke is at home where the move put it, and an erased one stays")
    func aMoveTakesAStrokeHome() throws {
        var random = Seeded(state: 2)
        for _ in 0..<1_000 {
            let inner = Self.extent / 8
            let drawn = stroke(x: .random(in: -inner...inner, using: &random), y: .random(in: -inner...inner, using: &random))
            let move = CGAffineTransform(translationX: .random(in: -20_000...20_000, using: &random), y: .random(in: -20_000...20_000, using: &random))
                .rotated(by: .random(in: 0...(2 * .pi), using: &random)).scaledBy(x: 1.5, y: 1.5)
            let moved = try #require(drawn.transformed(by: move))
            #expect(owners(of: moved.samples[0].point.applying(moved.transform.affine)) == [BoardGrid.home(of: moved)])
        }
        let line = TestInk.line(from: CGPoint(x: 1_000, y: 100), to: CGPoint(x: 1_100, y: 100))
        #expect(BoardGrid.home(of: line) == TileCell(column: 0, row: 0))
        #expect(BoardGrid.home(of: try #require(line.transformed(by: .init(translationX: 24, y: -101)))) == TileCell(column: 1, row: -1))
        let erased = TestInk.erased(line, along: [CGPoint(x: 990, y: 100), CGPoint(x: 1_030, y: 100)], radius: 6)
        #expect(erased != line)
        #expect(BoardGrid.home(of: erased) == TileCell(column: 0, row: 0), "the part left is all in the next cell, and it stays")
    }

    @Test("A tile is named by its board and its cell, and by no other pair")
    func aTilesIdentityIsDerived() throws {
        // The core's own test holds these two, so a tile made by either
        // names the same one for good.
        let board = BoardID(raw: UUID(uuid: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15)))
        #expect(TileID(of: TileCell(column: 0, row: 0), on: board).description == "2DD48C96-A33B-FA8E-0F23-509997572C88")
        #expect(TileID(of: TileCell(column: -64, row: 63), on: board).description == "960EEA06-0C34-0276-15AA-59720D2657B8")
        let cells = BoardGrid.cells.flatMap { column in BoardGrid.cells.map { TileCell(column: column, row: $0) } }
        let tiles = Set([board, BoardID()].flatMap { board in cells.map { TileID(of: $0, on: board) } })
        #expect(cells.count == 16_384 && tiles.count == 2 * 16_384)
    }
}

@Suite("A whiteboard's values refuse what no board is")
struct WhiteboardValueTests {
    private func refusal<T: Decodable>(_ type: T.Type, _ json: String) -> String? {
        do {
            _ = try JSONDecoder().decode(type, from: Data(json.utf8))
            return nil
        } catch DecodingError.dataCorrupted(let context) {
            return context.debugDescription
        } catch {
            return "\(error)"
        }
    }

    @Test("A cell off the grid, a ground this build does not write, and a camera off the board are refused")
    func refusedByName() throws {
        #expect(refusal(TileCell.self, #"{"column": -64, "row": 63}"#) == nil)
        for cell in [#"{"column": 64, "row": 0}"#, #"{"column": 0, "row": -65}"#] {
            #expect(refusal(TileCell.self, cell)?.contains("no cell of a board") == true)
        }
        #expect(refusal(BoardGround.self, #"{"kind": "lined"}"#) == "board ground lined is not one this build writes")
        #expect(refusal(BoardGround.self, #"{"kind": "blank", "spacing": 5, "origin": {"x": 4.5, "y": 0}}"#) == nil)
        for marks in [#""spacing": 4, "origin": {"x": 0, "y": 0}"#, #""spacing": 20, "origin": {"x": 20, "y": 0}"#, #""spacing": 20, "origin": {"x": 0, "y": -1}"#] {
            #expect(refusal(BoardGround.self, #"{"kind": "dotted", \#(marks)}"#)?.contains("no board has marks") == true)
        }
        #expect(refusal(BoardGround.self, #"{"kind": "dotted", "spacing": 20}"#) != nil)
        #expect(refusal(BoardCamera.self, #"{"centre": {"x": 65536, "y": -65536}, "zoom": 0.1}"#) == nil)
        for camera in [#"{"centre": {"x": 65537, "y": 0}, "zoom": 1}"#, #"{"centre": {"x": 0, "y": 0}, "zoom": 0}"#] {
            #expect(refusal(BoardCamera.self, camera)?.contains("no camera looks at") == true)
        }
    }

    @Test("A ground's marks are counted from the point nearest the middle, whichever one is given, and another kind keeps them")
    func marksHaveOneOrigin() throws {
        let spacing = 150.0 / 11
        for steps in [-1_000.0, -1, 0, 1, 4_096] {
            let marks = try #require(BoardGround.Marks(spacing: spacing, origin: CGPoint(x: 4 + steps * spacing, y: 12 - steps * spacing)))
            #expect(abs(marks.x - 4) < 1e-6 && abs(marks.y - 12) < 1e-6)
            let ground = BoardGround(.blank, marks: marks), kept = ground.with(.dotted)
            #expect(try JSONDecoder().decode(BoardGround.self, from: JSONEncoder().encode(kept)) == kept)
            #expect(ground.spacing == nil && kept.spacing == spacing && kept.origin == CGPoint(x: marks.x, y: marks.y))
        }
        #expect(BoardGround.dotted.spacing == DrawnPaper.dotted.standardSpacing && BoardGround.dotted.origin == .zero)
        #expect(BoardGround.Marks(spacing: 73, origin: .zero) == nil && BoardGround.Marks(spacing: 18, origin: CGPoint(x: Double.nan, y: 0)) == nil)
        #expect(BoardGround.Marks(spacing: 18, origin: CGPoint(x: -1e-20, y: 0))?.x == 0)
    }

    @Test("A whiteboard has a board, and none of them twice")
    func validatedByName() throws {
        let new = WhiteboardIndex.new(id: NotebookID(), firstBoard: BoardID(), createdAt: Date(timeIntervalSince1970: 0))
        #expect(try new.validated().boards.map(\.ground) == [.blank])
        #expect(throws: WhiteboardIndexFault.noBoards) { try new.with(boards: []).validated() }
        #expect(throws: WhiteboardIndexFault.duplicateBoardID(new.boards[0].id)) { try new.with(boards: new.boards + new.boards).validated() }
    }
}
