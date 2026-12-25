import CoreGraphics
import Foundation
import TNCore

/// One board of a whiteboard. `CodingKeyRepresentable` so a map keyed by
/// boards is a JSON object keyed by their identities.
package struct BoardID: BrandedID, CodingKeyRepresentable {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }

    package var codingKey: any CodingKey { raw.uuidString.codingKey }
    package init?(codingKey: some CodingKey) {
        guard let raw = UUID.canonical(codingKey.stringValue) else { return nil }
        self.init(raw: raw)
    }
}

/// A board on the seam, in the notebook and on the undo stack is a page, and
/// this is the one way between the two names (`Docs/Contract.md`, *A board is
/// held as a page with no edges*).
extension BoardID {
    package init(page: PageID) { self.init(raw: page.raw) }
    package var page: PageID { PageID(raw: raw) }
}

/// What is drawn behind a board, without end: its kind, and where its marks
/// are when that isn't where every board of ours has them (`Docs/Contract.md`,
/// *A board from GoodNotes keeps its grid*).
package struct BoardGround: Sendable, Hashable, CaseIterable {
    package enum Kind: String, Sendable, CaseIterable {
        case blank, dotted, grid

        /// The paper it is drawn like.
        package var pattern: DrawnPaper {
            switch self {
            case .blank: .blank
            case .dotted: .dotted
            case .grid: .grid
            }
        }
    }

    /// How far apart the marks are, and which point they are counted from: the
    /// one nearest the board's middle to its right and below, as every step
    /// from it is the same.
    package struct Marks: Sendable, Hashable {
        package let spacing: Double
        package let x: Double
        package let y: Double

        /// Nil for a spacing no paper has. `origin` may be any of the points.
        package init?(spacing: Double, origin: CGPoint) {
            guard PageTemplate.spacings.contains(spacing), origin.x.isFinite, origin.y.isFinite else { return nil }
            func within(_ value: Double) -> Double {
                let rest = value.truncatingRemainder(dividingBy: spacing), up = rest < 0 ? rest + spacing : rest
                return up < spacing ? up : 0
            }
            self.init(spacing: spacing, x: within(origin.x), y: within(origin.y))
        }

        /// As it was written: nil for anything `init(spacing:origin:)` does
        /// not make.
        fileprivate init?(spacing: Double, x: Double, y: Double) {
            guard PageTemplate.spacings.contains(spacing), (0..<spacing).contains(x), (0..<spacing).contains(y) else { return nil }
            self.spacing = spacing
            self.x = x
            self.y = y
        }
    }

    package let kind: Kind
    /// Nil is the paper's own spacing, from the board's middle. A blank ground
    /// may say it too, for the one picked after it.
    package let marks: Marks?

    package init(_ kind: Kind, marks: Marks? = nil) {
        self.kind = kind
        self.marks = marks
    }

    package static let blank = BoardGround(.blank)
    package static let dotted = BoardGround(.dotted)
    package static let grid = BoardGround(.grid)
    package static let allCases = Kind.allCases.map { BoardGround($0) }

    package var pattern: DrawnPaper { kind.pattern }
    /// Points between marks; nil where there are none.
    package var spacing: Double? { pattern.standardSpacing.map { marks?.spacing ?? $0 } }
    /// A point there is a mark at.
    package var origin: CGPoint { marks.map { CGPoint(x: $0.x, y: $0.y) } ?? .zero }

    /// Another kind, its marks where these are.
    package func with(_ kind: Kind) -> BoardGround { BoardGround(kind, marks: marks) }
}

/// Kinds are closed on disk, as a paper's are, and are written in a drawn
/// paper's shape, `{ "kind": "dotted" }`: one this build does not write is
/// refused by its name. `spacing` and `origin` are there together or not at
/// all.
extension BoardGround: Codable {
    private enum CodingKeys: String, CodingKey { case kind, spacing, origin }
    private struct Origin: Codable { let x: Double, y: Double }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .kind)
        guard let kind = Kind(rawValue: name) else {
            throw DecodingError.dataCorruptedError(
                forKey: .kind, in: container, debugDescription: "board ground \(name) is not one this build writes"
            )
        }
        guard container.contains(.spacing) || container.contains(.origin) else { self.init(kind); return }
        let spacing = try container.decode(Double.self, forKey: .spacing), origin = try container.decode(Origin.self, forKey: .origin)
        guard let marks = Marks(spacing: spacing, x: origin.x, y: origin.y) else {
            throw DecodingError.dataCorruptedError(
                forKey: .spacing, in: container, debugDescription: "no board has marks \(spacing) apart from \(origin.x), \(origin.y)"
            )
        }
        self.init(kind, marks: marks)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind.rawValue, forKey: .kind)
        guard let marks else { return }
        try container.encode(marks.spacing, forKey: .spacing)
        try container.encode(Origin(x: marks.x, y: marks.y), forKey: .origin)
    }
}

/// One board's record in its whiteboard: who it is and what it is drawn on.
package struct BoardRecord: Codable, Sendable, Equatable, Identifiable {
    package let id: BoardID
    package let ground: BoardGround
    /// What its person called it, or nil. Not in the record's JSON, which a
    /// build before names reads strictly, but beside it
    /// (`Docs/Format.md`, *What the app's objects are*).
    package var name: String?

    /// The ground is written under the key a page's paper is.
    private enum CodingKeys: String, CodingKey { case id, ground = "paper" }

    package init(id: BoardID, ground: BoardGround = .blank, name: String? = nil) {
        self.id = id
        self.ground = ground
        self.name = name
    }
}

/// A board's record as the notebook holds it: a page's, over all of the
/// board, on the paper its ground is drawn like.
extension BoardRecord {
    package var page: PageRecord {
        PageRecord(id: id.page, ground: ground)
    }

    package init(page: PageRecord, name: String? = nil) {
        guard let ground = page.boardGround else {
            TNPrecondition.fail("page \(page.id) is no board: \(page.width) by \(page.height) on \(page.paper)")
        }
        self.init(id: BoardID(page: page.id), ground: ground, name: name)
    }
}

/// What an identity names in the space: the kind of its root object, which
/// is the one thing that says a whiteboard from a notebook.
package enum DocumentKind: String, Sendable {
    case notebook, whiteboard
}

/// A whiteboard but for what is on its boards: who it is, when it was made,
/// and its boards in order. `NotebookIndex` is a notebook's.
package struct WhiteboardIndex: Sendable, Equatable {
    package let id: NotebookID
    package let createdAt: Date
    package let boards: [BoardRecord]
    /// Which tags are on which board, by the page it is held as.
    package let tags: PageTags
    /// The whiteboard's own appearance, as a notebook has one; `nil` follows
    /// the pages' setting.
    package let appearance: PageAppearance?

    package init(id: NotebookID, createdAt: Date, boards: [BoardRecord], tags: PageTags = PageTags(), appearance: PageAppearance? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.boards = boards
        self.tags = tags
        self.appearance = appearance
    }

    /// A new whiteboard: one board, blank unless told otherwise.
    package static func new(id: NotebookID, firstBoard: BoardID, createdAt: Date, ground: BoardGround = .blank) -> WhiteboardIndex {
        WhiteboardIndex(id: id, createdAt: createdAt, boards: [BoardRecord(id: firstBoard, ground: ground)])
    }

    package func with(boards: [BoardRecord]) -> WhiteboardIndex {
        WhiteboardIndex(id: id, createdAt: createdAt, boards: boards, tags: tags, appearance: appearance)
    }

    /// The whiteboard's own rules, refused by name.
    package func validated() throws(WhiteboardIndexFault) -> WhiteboardIndex {
        guard !boards.isEmpty else { throw .noBoards }
        var seen = Set<BoardID>()
        for board in boards {
            guard seen.insert(board.id).inserted else { throw .duplicateBoardID(board.id) }
        }
        return self
    }
}

/// A whiteboard's index as the notebook that has it open holds it, and back.
/// A board's name is held as a page's bookmark is, by the title.
extension WhiteboardIndex {
    package var notebook: NotebookIndex {
        NotebookIndex(
            notebookID: id, createdAt: createdAt, pages: boards.map(\.page),
            bookmarks: boards.compactMap { board in board.name.map { PageBookmark(page: board.id.page, title: $0) } },
            tags: tags, appearance: appearance, kind: .whiteboard
        )
    }

    package init(_ index: NotebookIndex) {
        TNPrecondition.require(index.kind == .whiteboard, "\(index.notebookID) is a notebook, not a whiteboard")
        let names = Dictionary(uniqueKeysWithValues: index.bookmarks.map { ($0.page, $0.title) })
        self.init(
            id: index.notebookID, createdAt: index.createdAt,
            boards: index.pages.map { BoardRecord(page: $0, name: names[$0.id]) }, tags: index.tags, appearance: index.appearance
        )
    }
}

package enum WhiteboardIndexFault: Error, Sendable, Equatable {
    case noBoards
    case duplicateBoardID(BoardID)
}

/// Where a board was last looked at: the point of it in the middle of the
/// screen, and the zoom, 1 being a point of the board to a point of the
/// screen. The most and the least a canvas zooms are its own to hold.
package struct BoardCamera: Sendable, Equatable {
    package let centre: CGPoint
    package let zoom: Double

    /// A board nobody has looked at.
    package static let home = BoardCamera(centre: .zero, zoom: 1)
    /// The farthest out a board is shown: 10%.
    package static let minimumZoom: Double = 0.1

    package init(centre: CGPoint, zoom: Double) {
        TNPrecondition.require(Self.isValid(centre: centre, zoom: zoom), "no camera looks at \(centre) at \(zoom)")
        self.centre = centre
        self.zoom = zoom
    }

    private static func isValid(centre: CGPoint, zoom: Double) -> Bool {
        BoardExtent.contains(centre) && zoom.isFinite && zoom > 0
    }
}

extension BoardCamera: Codable {
    private enum CodingKeys: String, CodingKey { case centre, zoom }
    private struct Centre: Codable { let x: Double, y: Double }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let centre = try container.decode(Centre.self, forKey: .centre)
        let point = CGPoint(x: centre.x, y: centre.y)
        let zoom = try container.decode(Double.self, forKey: .zoom)
        guard Self.isValid(centre: point, zoom: zoom) else {
            throw DecodingError.dataCorruptedError(
                forKey: .centre, in: container, debugDescription: "no camera looks at \(point) at \(zoom)"
            )
        }
        self.init(centre: point, zoom: zoom)
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Centre(x: centre.x, y: centre.y), forKey: .centre)
        try container.encode(zoom, forKey: .zoom)
    }
}

/// This device's view of a whiteboard: the board showing, and where each
/// board looked at was left. Disposable: missing or unreadable is the first
/// board at `BoardCamera.home`, and a board with no camera is at it too.
package struct WhiteboardViewState: Codable, Sendable, Equatable {
    package let board: BoardID
    package let cameras: [BoardID: BoardCamera]

    package init(board: BoardID, cameras: [BoardID: BoardCamera] = [:]) {
        self.board = board
        self.cameras = cameras
    }
}
