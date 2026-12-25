import CoreGraphics
import TNFormat
import TNModel

/// The boards of a whiteboard that came in before a board kept GoodNotes'
/// grid, set beside the file they came from. A board is the one in the file
/// whose strokes it has, known by where each began, to the last bit, when that
/// import made it: a stroke keeps that whatever is done to it after. So its
/// marks can lie under the writing again without a stroke being touched, and
/// whatever was written since (`Docs/Contract.md`, *GoodNotes' backup comes in
/// as one folder*).
struct GoodNotesBoards {
    /// Where a stroke was begun, in the whole numbers it is kept in.
    private struct Start: Hashable {
        let x: Int32, y: Int32
    }

    /// How far writing was moved since, in the same.
    private struct Move: Hashable {
        let x: Int32, y: Int32
    }

    private struct Bare {
        let id: BoardID
        /// Which of the whiteboard's boards it is.
        let place: Int
        let kind: BoardGround.Kind
        let strokes: [Start: StrokeTransform]
    }

    private var bare: [Bare] = []
    /// The grounds found, by the board of ours each goes behind.
    private(set) var grounds: [BoardID: BoardGround] = [:]
    /// The boards whose writing was all turned or resized since, which no
    /// marks fit.
    private(set) var unlined: [BoardID] = []

    var isEmpty: Bool { bare.isEmpty && grounds.isEmpty && unlined.isEmpty }

    /// Of `boards`, those an import may have left without its marks: blank, or
    /// on dots somebody put back, where every board has them. A grid is a
    /// person's own choice.
    init(_ boards: [PageRecord], in space: SpaceStore) async {
        for (place, record) in boards.enumerated() {
            guard let ground = record.boardGround, ground.marks == nil, ground.kind != .grid else { continue }
            let id = BoardID(page: record.id)
            guard let read = try? await space.loadBoard(id), read.refused == nil else { continue }
            bare.append(Bare(id: id, place: place, kind: ground.kind, strokes: Self.strokes(read.tiles.values.flatMap(\.self))))
        }
    }

    /// The board that `page` came in as gets its ground. `place` is which of
    /// the file's boards it is, when the whiteboard has as many still.
    mutating func lineUp(with page: GoodNotesPage, at place: Int?) {
        guard let ground = page.record.boardGround, let marks = ground.marks, !bare.isEmpty else { return }
        let theirs = Self.strokes(page.ink.strokes)
        guard !theirs.isEmpty else {
            // Nothing was written on it in GoodNotes. What was written here on
            // dots of ours stays on them.
            if let at = bare.firstIndex(where: { $0.place == place && ($0.kind == .blank || $0.strokes.isEmpty) }) {
                lay(ground, marks, behind: bare.remove(at: at))
            }
            return
        }
        let kept = bare.map { board in theirs.keys.compactMap { board.strokes[$0] } }
        guard let at = kept.indices.max(by: { kept[$0].count < kept[$1].count }), kept[at].count >= min(3, (theirs.count + 1) / 2) else { return }
        let board = bare.remove(at: at)
        // The marks go where most of the writing was moved.
        let moves = Dictionary(grouping: kept[at].compactMap(Self.move), by: \.self)
        guard let move = moves.max(by: { $0.value.count < $1.value.count })?.key,
              let moved = BoardGround.Marks(
                  spacing: marks.spacing,
                  origin: CGPoint(x: ground.origin.x + Double(move.x) / StrokeSample.positionUnits, y: ground.origin.y + Double(move.y) / StrokeSample.positionUnits)
              ) else { return unlined.append(board.id) }
        lay(ground, moved, behind: board)
    }

    private mutating func lay(_ ground: BoardGround, _ marks: BoardGround.Marks, behind board: Bare) {
        grounds[board.id] = BoardGround(board.kind == .blank ? ground.kind : board.kind, marks: marks)
    }

    /// None that is on a sticky note, which is moved with its note.
    private static func strokes(_ strokes: [InkStroke]) -> [Start: StrokeTransform] {
        Dictionary(strokes.compactMap { stroke in
            guard stroke.hold == nil, let first = stroke.samples.first else { return nil }
            return (Start(x: first.x, y: first.y), stroke.transform)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Nil for one that was turned or resized.
    private static func move(_ transform: StrokeTransform) -> Move? {
        let still = StrokeTransform.identity
        guard (transform.a, transform.b, transform.c, transform.d) == (still.a, still.b, still.c, still.d) else { return nil }
        return Move(x: transform.tx, y: transform.ty)
    }
}
