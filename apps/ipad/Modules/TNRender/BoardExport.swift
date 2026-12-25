import CoreGraphics
import Foundation
import TNModel

/// What a board's PDF is made of (`Docs/Contract.md`, *A board is exported as
/// a PDF*).
package enum BoardExportStyle: String, Codable, Sendable, CaseIterable {
    /// Lines, sharp at any zoom.
    case vector
    /// One picture a page, at so many dots an inch.
    case image150, image300

    package var dpi: Int? {
        switch self {
        case .vector: nil
        case .image150: 150
        case .image300: 300
        }
    }
}

/// A page of a board's export: a part of the board, and what is on it.
package struct BoardSheet: Sendable {
    package let part: CGRect
    /// Nil is an export that leaves the background out.
    package let ground: BoardGround?
    package let layers: [Layer]
    package let ink: Ink

    /// Half an inch round what is on it.
    static let margin: CGFloat = 36
    /// The longest page a PDF reader has to open.
    static let maximumEdge: CGFloat = 14_400
    /// A square picture at this is 256 MB while it is drawn.
    static let maximumPixels: CGFloat = 8_192

    /// All of `layers` and `ink`, or, with none, what a cover shows from
    /// `camera`.
    package init(ground: BoardGround?, layers: [Layer], ink: Ink, camera: BoardCamera) {
        self.ground = ground
        self.layers = layers.filter { $0.payload.kind != .note }
        self.ink = ink
        let all = self.layers.reduce(ink.bounds) { $0.union(Renderer.reach(of: $1)) }
        part = all.isNull ? Renderer.cover(at: camera) : all.insetBy(dx: -Self.margin, dy: -Self.margin).integral
    }

    /// The page, in points: the part's own size, unless no reader would
    /// have to open one so long.
    var page: CGSize {
        let scale = min(1, Self.maximumEdge / max(part.width, part.height))
        return CGSize(width: part.width * scale, height: part.height * scale)
    }

    /// The page's picture, in pixels, or nil for lines.
    func pixels(_ style: BoardExportStyle) -> (width: Int, height: Int)? {
        guard let dpi = style.dpi else { return nil }
        let scale = min(CGFloat(dpi) / 72, Self.maximumPixels / max(page.width, page.height))
        return (max(1, Int((page.width * scale).rounded(.down))), max(1, Int((page.height * scale).rounded(.down))))
    }

    /// The dots an inch `style` comes to on this page.
    package func dpi(_ style: BoardExportStyle) -> Int? {
        guard let dpi = style.dpi else { return nil }
        return Int(min(CGFloat(dpi), Self.maximumPixels / max(page.width, page.height) * 72).rounded())
    }
}

extension Renderer {
    /// One PDF of `count` boards, a page each, asked for in turn, with
    /// `pdf`'s refusals: a board that cannot be given, a picture on one that
    /// did not draw, or a cancellation between boards, returns nil. Always
    /// as by day.
    ///
    /// Measured, as lines: a board with 300 strokes of 50 samples is 336 KB.
    /// `BoardExportTests.aBoardCostsWhatTheDocCommentSays` holds the number.
    package func boardPDF(count: Int, style: BoardExportStyle, board: @MainActor (Int) async -> BoardSheet?) async -> Data? {
        let output = NSMutableData()
        // The document's own box; each page names its own.
        var documentBox = CGRect(x: 0, y: 0, width: PageGeometry.letter.width, height: PageGeometry.letter.height)
        guard count > 0, let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &documentBox, nil) else { return nil }
        for index in 0..<count {
            guard !Task.isCancelled, let sheet = await board(index) else { return nil }
            var picture: CGImage?
            if let pixels = sheet.pixels(style) {
                guard let bitmap = Self.bitmap(width: pixels.width, height: pixels.height),
                      await draw(sheet, on: CGSize(width: pixels.width, height: pixels.height), asLines: false, in: bitmap),
                      let made = bitmap.makeImage() else { return nil }
                picture = made
            }
            if Task.isCancelled { return nil }
            var box = CGRect(origin: .zero, size: sheet.page)
            context.beginPage(mediaBox: &box)
            var drewAll = true
            if let picture {
                context.draw(picture, in: box)
            } else {
                drewAll = await draw(sheet, on: sheet.page, asLines: true, in: context)
            }
            context.endPage()
            guard drewAll else { return nil }
        }
        if Task.isCancelled { return nil }
        context.closePDF()
        return output as Data
    }

    /// `sheet` onto a page or a bitmap of `size`, y up: the ground, then the
    /// layers and the ink, each in its place among them. The ink goes in as
    /// it is and not as a raster of its own, which would be a second bitmap
    /// as large as the page's.
    private func draw(_ sheet: BoardSheet, on size: CGSize, asLines: Bool, in context: CGContext) async -> Bool {
        let part = sheet.part, scale = size.width / part.width
        let toPage = CGAffineTransform(a: scale, b: 0, c: 0, d: -scale, tx: -part.minX * scale, ty: size.height + part.minY * scale)
        context.concatenate(toPage)
        if let ground = sheet.ground {
            context.setFillColor(Self.cgColor(PageAppearance.light.fill(.color(.white))))
            context.fill(part)
            if asLines, ground.kind == .dotted {
                PaperRenderer.drawDots(ground, part: part, toPage: toPage, in: context)
            } else {
                PaperRenderer.draw(ground, part: part, appearance: .light, scale: scale, in: context)
            }
        }
        let stack = PageStack(sheet.layers)
        var parts = sheet.ink.parted(at: stack.raised.map(\.raised))[...]
        var drewAll = await drawLayers(stack.beneath, appearance: .light, notes: 0, in: context)
        InkDrawing.draw(parts.removeFirst(), appearance: .light, lean: asLines, in: context)
        for (group, ink) in zip(stack.raised, parts) {
            if await !drawLayers(group.layers, appearance: .light, notes: 0, in: context) { drewAll = false }
            InkDrawing.draw(ink, appearance: .light, lean: asLines, in: context)
        }
        return drewAll
    }
}

extension PaperRenderer {
    /// A dotted ground as one cell the reader repeats: a board 10,000 points
    /// square has 170,000 dots, too many to write one by one.
    fileprivate static func drawDots(_ ground: BoardGround, part: CGRect, toPage: CGAffineTransform, in context: CGContext) {
        guard let spacing = ground.spacing, let patterned = CGColorSpace(patternBaseSpace: nil) else { return }
        // A reader lays the cells out from where the ground counts its marks,
        // so each dot is where the canvas has it.
        var callbacks = CGPatternCallbacks(version: 0, drawPattern: { _, context in
            let radius = Metrics.dotRadius
            context.setFillColor(Renderer.cgColor(PageAppearance.light.markColor(of: .dotted)))
            context.fillEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        }, releaseInfo: nil)
        guard let pattern = CGPattern(
            info: nil, bounds: CGRect(x: -spacing / 2, y: -spacing / 2, width: spacing, height: spacing),
            matrix: toPage.translatedBy(x: ground.origin.x, y: ground.origin.y),
            xStep: spacing, yStep: spacing, tiling: .constantSpacing, isColored: true, callbacks: &callbacks
        ) else { return }
        var alpha: CGFloat = 1
        context.saveGState()
        context.setFillColorSpace(patterned)
        context.setFillPattern(pattern, colorComponents: &alpha)
        context.fill(part)
        context.restoreGState()
    }
}
