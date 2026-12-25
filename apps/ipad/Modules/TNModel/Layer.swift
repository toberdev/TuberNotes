import Foundation

/// A static layer of a page. The set of kinds is closed in code
/// and on disk: a layer file naming any other kind is unreadable, and the
/// page carrying it is a placeholder.
package enum LayerKind: String, Codable, Sendable, CaseIterable {
    case image, pdf, link, text, note, tape, sticky, shape, arrow, leaf, table
}

package enum AssetFormat: String, Codable, Sendable, CaseIterable {
    case heic, pdf
    /// A recording's audio. No layer and no paper names one.
    case m4a
}

/// An asset named by its file name, `<AssetID>.<format>`, which is the only
/// statement of the asset's format anywhere in the package.
package struct AssetRef: Hashable, Sendable, Codable {
    package let id: AssetID
    package let format: AssetFormat

    package init(id: AssetID, format: AssetFormat) {
        self.id = id
        self.format = format
    }

    package var fileName: String { "\(id.raw.uuidString).\(format.rawValue)" }

    package init?(fileName: String) {
        let parts = fileName.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let uuid = UUID.canonical(parts[0]),
              let format = AssetFormat(rawValue: parts[1])
        else { return nil }
        self.init(id: AssetID(raw: uuid), format: format)
    }

    package init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let name = try container.decode(String.self)
        guard let ref = AssetRef(fileName: name) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "asset name is not <UUID>.<heic|pdf|m4a>: \(name)"
            )
        }
        self = ref
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(fileName)
    }
}

package struct PixelSize: Codable, Sendable, Equatable {
    package let width: Int
    package let height: Int
    package init(width: Int, height: Int) { self.width = width; self.height = height }
    package var isValid: Bool {
        width > 0 && height > 0 && width <= AssetBounds.maxPixelEdge && height <= AssetBounds.maxPixelEdge
    }
}

package enum AssetBounds {
    package static let maxBytes: Int = 256 * 1024 * 1024
    package static let maxPixelEdge: Int = 16384
}

package struct PageRect: Codable, Sendable, Equatable {
    package let x: Double
    package let y: Double
    package let width: Double
    package let height: Double
    package init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    package var isValid: Bool {
        x.isFinite && y.isFinite && width.isFinite && height.isFinite && width > 0 && height > 0
    }

    package init(_ rect: CGRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    package var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// The same size at `origin`.
    package func moved(to origin: PagePoint) -> PageRect {
        PageRect(x: origin.x, y: origin.y, width: width, height: height)
    }
}

package struct ImageLayer: Codable, Sendable, Equatable {
    package let asset: AssetRef
    /// The whole photo's, cropped or not.
    package let naturalSize: PixelSize
    /// Nil while all of the photo is seen, the way it came.
    package let crop: ImageCrop?
    package init(asset: AssetRef, naturalSize: PixelSize, crop: ImageCrop? = nil) {
        self.asset = asset
        self.naturalSize = naturalSize
        self.crop = crop
    }
}

/// The displayed source rectangle of a PDF page at import, post-rotation.
/// The render path re-derives it and refuses the layer on disagreement, so
/// a change of box policy can never move a worksheet under committed ink.
package struct SourceExtent: Codable, Sendable, Equatable {
    package let x: Double
    package let y: Double
    package let width: Double
    package let height: Double
    /// Degrees, one of 0, 90, 180, 270.
    package let rotation: Int
    package init(x: Double, y: Double, width: Double, height: Double, rotation: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height; self.rotation = rotation
    }
    package var isValid: Bool {
        PageRect(x: x, y: y, width: width, height: height).isValid && [0, 90, 180, 270].contains(rotation)
    }
}

package struct PDFLayer: Codable, Sendable, Equatable {
    package let asset: AssetRef
    package let sourcePageIndex: Int
    package let sourceExtent: SourceExtent
    package init(asset: AssetRef, sourcePageIndex: Int, sourceExtent: SourceExtent) {
        self.asset = asset
        self.sourcePageIndex = sourcePageIndex
        self.sourceExtent = sourceExtent
    }
}

/// A link target: page-relative inside the notebook so Duplicate keeps it
/// internal, or absolute across notebooks.
package enum LinkTarget: Sendable, Equatable {
    case internalPage(PageID)
    case externalPage(notebook: NotebookID, page: PageID)
}

extension LinkTarget: Codable {
    private enum CodingKeys: String, CodingKey { case scope, pageID, notebookID }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let scope = try container.decode(String.self, forKey: .scope)
        let page = try container.decode(PageID.self, forKey: .pageID)
        switch scope {
        case "internal":
            guard !container.contains(.notebookID) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .notebookID, in: container,
                    debugDescription: "an internal link target carries no notebookID"
                )
            }
            self = .internalPage(page)
        case "external":
            self = .externalPage(notebook: try container.decode(NotebookID.self, forKey: .notebookID), page: page)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .scope, in: container, debugDescription: "unknown link scope \(scope)"
            )
        }
    }

    package func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .internalPage(let page):
            try container.encode("internal", forKey: .scope)
            try container.encode(page, forKey: .pageID)
        case .externalPage(let notebook, let page):
            try container.encode("external", forKey: .scope)
            try container.encode(notebook, forKey: .notebookID)
            try container.encode(page, forKey: .pageID)
        }
    }
}

package struct LinkLayer: Codable, Sendable, Equatable {
    private enum CodingKeys: String, CodingKey { case rect, target }

    package let rect: PageRect
    package let target: LinkTarget
    /// What it says, where its page is now. The open notebook's and never the
    /// page's: set on the layers that are drawn (`[Layer].naming`), and never
    /// written or read with one.
    package let label: LinkLabel

    package init(rect: PageRect, target: LinkTarget, label: LinkLabel = .unnamed) {
        self.rect = rect
        self.target = target
        self.label = label
    }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(rect: try values.decode(PageRect.self, forKey: .rect), target: try values.decode(LinkTarget.self, forKey: .target))
    }
}

/// One run of a text box: a string with its own style. Rich text as our
/// own JSON, never an archived attributed string, so the bytes stay
/// readable and the style vocabulary is ours to extend by version bump. A
/// run naming a face that is not a `TextFont` is refused.
package struct TextRun: Codable, Sendable, Equatable {
    package let string: String
    package let font: String
    package let size: Double
    package let bold: Bool
    package let italic: Bool
    package let underline: Bool
    /// `#RRGGBBAA`.
    package let color: String
    /// The color behind the words, written as `color` is, and the address
    /// they open: each absent from a run that has none, so one from before
    /// them is the bytes it was.
    package let highlight: String?
    package let link: String?
    /// The largest point size a valid run carries.
    package static let maximumSize: Double = 1024
    /// The longest address one does.
    package static let maximumLink = 2048

    package init(string: String, font: String, size: Double, bold: Bool, italic: Bool, underline: Bool, color: String, highlight: String? = nil, link: String? = nil) {
        self.string = string
        self.font = font
        self.size = size
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.color = color
        self.highlight = highlight
        self.link = link
    }

    package var isValid: Bool {
        size.isFinite && size > 0 && size <= Self.maximumSize && TextFont(rawValue: font) != nil && RGBA8(hex: color) != nil
            && highlight.map { RGBA8(hex: $0) != nil } ?? true && link.map { Self.address($0) != nil } ?? true
    }

    /// `link` as what words may open: a web page or an email. Nothing else,
    /// since a file from anywhere can hold one and a tap follows it.
    package static func address(_ link: String) -> URL? {
        guard link.utf16.count <= maximumLink, let url = URL(string: link), let scheme = url.scheme?.lowercased() else { return nil }
        return ["http", "https", "mailto"].contains(scheme) ? url : nil
    }
}

package enum TextAlignment: String, Codable, Sendable, CaseIterable {
    case leading, center, trailing
}

/// How a text layer is typed and set.
package enum TextMode: String, Codable, Sendable, CaseIterable {
    /// Styled text placed wherever it was tapped.
    case free
    /// The page's own column of text, between its margins. What is typed
    /// moves the ink below it.
    case page
    /// Markdown. The runs hold what was typed, marks included, each in the
    /// font, size and color it was given; the marks are read when it is drawn.
    case markdown
}

/// What one paragraph is. Its size and weight are its runs' own; a list
/// item's mark is drawn beside it and is never part of the words.
package enum TextParagraph: String, Codable, Sendable, CaseIterable {
    case body, title, heading, small, bullet, todo, done, quote
}

/// A text box: a page-space rect, runs, alignment. The transform is
/// identity, as for a link; the rect is the placement.
package struct TextLayer: Sendable, Equatable {
    package let rect: PageRect
    package let runs: [TextRun]
    package let alignment: TextAlignment
    package let mode: TextMode
    /// One for each paragraph of the runs, or empty when every one is body
    /// text. Markdown's are read from its marks, so it holds none.
    package let paragraphs: [TextParagraph]
    /// The paper's line spacing the text was begun on: each line is a whole
    /// number of these tall, so the words sit on the rules. Nil, and each
    /// line is as tall as its font.
    package let spacing: Double?
    /// Whether the rect follows the words' own width, up to the page's
    /// margin, because no one has set one by dragging a side.
    package let hugs: Bool
    /// A new text box's frame at the page origin; `moved(to:)` places it.
    package static let newBox = PageRect(x: 0, y: 0, width: 240, height: 96)

    package init(
        rect: PageRect, runs: [TextRun], alignment: TextAlignment, mode: TextMode = .free,
        paragraphs: [TextParagraph] = [], spacing: Double? = nil, hugs: Bool = false
    ) {
        self.rect = rect
        self.runs = runs
        self.alignment = alignment
        self.mode = mode
        self.paragraphs = paragraphs.allSatisfy { $0 == .body } ? [] : paragraphs
        self.spacing = spacing
        self.hugs = hugs
    }

    /// This text with the named parts changed and every other kept.
    package func with(rect: PageRect? = nil, runs: [TextRun]? = nil, mode: TextMode? = nil) -> TextLayer {
        TextLayer(
            rect: rect ?? self.rect, runs: runs ?? self.runs, alignment: alignment, mode: mode ?? self.mode,
            paragraphs: paragraphs, spacing: spacing, hugs: hugs
        )
    }

    package var string: String { runs.map(\.string).joined() }

    /// How many paragraphs a string is set as: one more than its line ends,
    /// so a string that ends in one has an empty last paragraph.
    package static func paragraphCount(of string: String) -> Int {
        1 + string.utf16.count { $0 == 0x0A }
    }

    package var isValid: Bool {
        rect.isValid && runs.allSatisfy(\.isValid)
            && (paragraphs.isEmpty || (mode != .markdown && paragraphs.count == Self.paragraphCount(of: string)))
            && spacing.map { PageTemplate.spacings.contains($0) } ?? true
    }
}

/// `mode`, `paragraphs`, `spacing` and `hugs` are each absent when they say
/// what their absence says, so a text box from before them is written as it
/// was, and there is one way to write each.
extension TextLayer: Codable {
    private enum Key: String, CodingKey { case rect, runs, alignment, mode, paragraphs, spacing, hugs }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        let mode = try values.decodeIfPresent(TextMode.self, forKey: .mode)
        let paragraphs = try values.decodeIfPresent([TextParagraph].self, forKey: .paragraphs)
        let hugs = try values.decodeIfPresent(Bool.self, forKey: .hugs)
        guard mode != .free, hugs != false, paragraphs?.contains(where: { $0 != .body }) ?? true else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "a text key spells out what its absence says"))
        }
        self.init(
            rect: try values.decode(PageRect.self, forKey: .rect),
            runs: try values.decode([TextRun].self, forKey: .runs),
            alignment: try values.decode(TextAlignment.self, forKey: .alignment),
            mode: mode ?? .free, paragraphs: paragraphs ?? [],
            spacing: try values.decodeIfPresent(Double.self, forKey: .spacing), hugs: hugs ?? false
        )
    }

    package func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: Key.self)
        try values.encode(rect, forKey: .rect)
        try values.encode(runs, forKey: .runs)
        try values.encode(alignment, forKey: .alignment)
        if mode != .free { try values.encode(mode, forKey: .mode) }
        if !paragraphs.isEmpty { try values.encode(paragraphs, forKey: .paragraphs) }
        try values.encodeIfPresent(spacing, forKey: .spacing)
        if hugs { try values.encode(true, forKey: .hugs) }
    }
}

/// A note the assistant wrote: a label at `rect`, about the ink inside
/// `anchor`, which the label is drawn beside and the anchor underlined. Both
/// rects are page space and the transform is identity, as for a text box.
/// The person's ink is never part of it: a note is a layer of its own, and
/// keeping one makes it a text box.
package struct NoteLayer: Codable, Sendable, Equatable {
    package let rect: PageRect
    package let anchor: PageRect
    package let text: String

    /// The violet every note is drawn in, and nothing else in the app is.
    package static let color = RGBA8(red: 0x6E, green: 0x56, blue: 0xCF, alpha: 0xFF)
    /// What a label is set in: the system face at 13 points, in the violet.
    package static let style = TextStyle(font: .system, size: 13, bold: false, italic: false, underline: false, color: color)
    /// The mark that opens every label, drawn and never stored.
    package static let mark = "\u{2726} "
    /// The widest a label is set before it wraps.
    package static let maximumWidth: Double = 280

    package init(rect: PageRect, anchor: PageRect, text: String) {
        self.rect = rect
        self.anchor = anchor
        self.text = text
    }

    /// The label as the renderer draws it and as its size is measured: the
    /// mark, then the text, in the note's style.
    package var runs: [TextRun] { [TextRun(string: Self.mark + text, style: Self.style)] }

    package var isValid: Bool {
        rect.isValid && anchor.isValid && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

package enum LayerPayload: Sendable, Equatable {
    case image(ImageLayer)
    case pdf(PDFLayer)
    case link(LinkLayer)
    case text(TextLayer)
    case note(NoteLayer)
    case tape(TapeLayer)
    case sticky(StickyNote)
    case shape(ShapeLayer)
    case arrow(ArrowLayer)
    case leaf(PageLeaf)
    case table(TableLayer)

    package var kind: LayerKind {
        switch self {
        case .image: .image
        case .pdf: .pdf
        case .link: .link
        case .text: .text
        case .note: .note
        case .tape: .tape
        case .sticky: .sticky
        case .shape: .shape
        case .arrow: .arrow
        case .leaf: .leaf
        case .table: .table
        }
    }

    package var asset: AssetRef? {
        switch self {
        case .image(let image): image.asset
        case .pdf(let pdf): pdf.asset
        case .leaf(let leaf): leaf.paper.artwork?.asset
        case .link, .text, .note, .tape, .sticky, .shape, .arrow, .table: nil
        }
    }
}

/// One static layer: identity, placement, a kind-specific payload, and
/// whether it is locked.
///
/// A locked layer still renders and exports; what it refuses is a transform,
/// a move, a delete and a text session, at the notebook, and the runtime
/// shows it without handles. The flag is durable and undoable like the
/// placement, because a lock the user set is part of the page and a reopen
/// must not quietly drop it.
package struct Layer: Sendable, Equatable, Identifiable {
    package let id: LayerID
    package let transform: PageSpaceTransform
    package let payload: LayerPayload
    package let locked: Bool
    /// When the layer was brought above the ink there was, in milliseconds
    /// since 1970, as a stroke's `created` is; nil beneath all of it
    /// (`PageStack`).
    package let raised: Int64?

    package init(id: LayerID, transform: PageSpaceTransform, payload: LayerPayload, locked: Bool = false, raised: Int64? = nil) {
        self.id = id
        self.transform = transform
        self.payload = payload
        self.locked = locked
        self.raised = raised
    }

    /// Every rule a layer's own bytes can violate, checked in one place.
    package func validated() throws(LayerFault) -> Layer {
        guard transform.isValid else { throw .invalidTransform(id) }
        guard raised.map(PageStack.times.contains) ?? true else { throw .invalidRaised(id) }
        switch payload {
        case .image(let image):
            guard image.naturalSize.isValid else { throw .invalidNaturalSize(id) }
            guard image.crop?.isValid(in: image.naturalSize) ?? true else { throw .invalidCrop(id) }
        case .pdf(let pdf):
            guard pdf.sourcePageIndex >= 0 else { throw .negativeSourcePageIndex(id) }
            guard pdf.sourceExtent.isValid else { throw .invalidSourceExtent(id) }
        case .link(let link):
            guard transform.isIdentity else { throw .linkTransformNotIdentity(id) }
            guard link.rect.isValid else { throw .invalidLinkRect(id) }
        case .text(let text):
            guard transform.isIdentity else { throw .textTransformNotIdentity(id) }
            guard text.isValid else { throw .invalidText(id) }
        case .note(let note):
            guard transform.isIdentity, note.isValid else { throw .invalidNote(id) }
        case .tape(let tape):
            guard tape.isValid else { throw .invalidTape(id) }
        case .sticky(let note):
            // One beneath all the ink would have its own ink over whatever
            // lies on it, so a note always has a place among it.
            guard note.isValid, raised != nil else { throw .invalidSticky(id) }
        case .shape(let shape):
            guard shape.isValid else { throw .invalidShape(id) }
        case .arrow(let arrow):
            guard transform.isIdentity, arrow.isValid else { throw .invalidArrow(id) }
        case .leaf(let leaf):
            guard leaf.isValid else { throw .invalidLeaf(id) }
        case .table(let table):
            // As a note's, its ink has a place among the page's.
            guard table.isValid, raised != nil else { throw .invalidTable(id) }
        }
        return self
    }

    /// Whether this is one of the assistant's notes, which only the screen
    /// draws: an export, a thumbnail, a flatten and a question leave them out.
    package var isNote: Bool { payload.kind == .note }

    /// The rect a link, a text box or a note is placed by, and nil for an
    /// image, a PDF clipping, a strip of tape, a sticky note, a shape, a page or a
    /// table, which the transform places, and an arrow, whose ends do. The selection
    /// frame only moves a layer with a rect; a text box's size changes only
    /// in its text session. A note's rect is its label: a move takes the
    /// label and leaves the anchor on the ink it names. What is seen of a link
    /// is less than its rect (`LinkLayer.shown`).
    package var rect: PageRect? {
        switch payload {
        case .link(let link): link.rect
        case .text(let text): text.rect
        case .note(let note): note.rect
        case .image, .pdf, .tape, .sticky, .shape, .arrow, .leaf, .table: nil
        }
    }

    /// Where the layer's unit square lands on the page, whichever of the two
    /// places it: what the canvas hit-tests and frames, for every kind. A
    /// folded sticky note's is its strip, a link's the label it says, a table's
    /// all its rows and columns, and an arrow's the box round it, most of which is not the arrow
    /// (`isTouched`).
    package var placement: PageSpaceTransform {
        if let note = sticky, note.isFolded { return .unitSquare(to: Self.strip(of: note, at: transform)) }
        if case .link(let link) = payload { return .unitSquare(to: link.shown) }
        if let arrow { return .unitSquare(to: PageRect(arrow.bounds)) }
        if let tablePlacement { return tablePlacement }
        return rect.map(PageSpaceTransform.unitSquare(to:)) ?? transform
    }

    package func withTransform(_ transform: PageSpaceTransform) -> Layer {
        Layer(id: id, transform: transform, payload: payload, locked: locked, raised: raised)
    }

    package func withLock(_ locked: Bool) -> Layer {
        Layer(id: id, transform: transform, payload: payload, locked: locked, raised: raised)
    }

    package func withRaised(_ raised: Int64?) -> Layer {
        Layer(id: id, transform: transform, payload: payload, locked: locked, raised: raised)
    }
}

/// Why a layer was refused. Every case names its layer; the page carrying
/// one is a placeholder.
package enum LayerFault: Error, Sendable, Equatable {
    case fileMissing(LayerID)
    case fileUnreadable(LayerID, String)
    case idMismatch(expected: LayerID, found: LayerID)
    case invalidTransform(LayerID)
    case invalidRaised(LayerID)
    case invalidNaturalSize(LayerID)
    case invalidCrop(LayerID)
    case negativeSourcePageIndex(LayerID)
    case invalidSourceExtent(LayerID)
    case linkTransformNotIdentity(LayerID)
    case invalidLinkRect(LayerID)
    case danglingAsset(LayerID, AssetRef)
    case sourceExtentDisagrees(LayerID)
    case textTransformNotIdentity(LayerID)
    case invalidText(LayerID)
    case invalidNote(LayerID)
    case invalidTape(LayerID)
    case invalidSticky(LayerID)
    case invalidShape(LayerID)
    case invalidArrow(LayerID)
    case invalidLeaf(LayerID)
    case invalidTable(LayerID)

    package var layerID: LayerID {
        switch self {
        case .fileMissing(let id), .fileUnreadable(let id, _),
             .invalidTransform(let id), .invalidRaised(let id), .invalidNaturalSize(let id), .invalidCrop(let id), .negativeSourcePageIndex(let id),
             .invalidSourceExtent(let id), .linkTransformNotIdentity(let id), .invalidLinkRect(let id),
             .danglingAsset(let id, _), .sourceExtentDisagrees(let id), .textTransformNotIdentity(let id),
             .invalidText(let id), .invalidNote(let id), .invalidTape(let id), .invalidSticky(let id), .invalidShape(let id), .invalidArrow(let id),
             .invalidLeaf(let id), .invalidTable(let id):
            id
        case .idMismatch(let expected, _):
            expected
        }
    }
}
