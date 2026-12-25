import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNNotebook
import TNRender

/// A text box's words as RTF, set as a page of `appearance` shows them, and
/// how much room they take up, in points; the number is how many points one
/// of the RTF's is. Nil when they can't be written.
package typealias RichTextWriter = @Sendable (_ text: TextLayer, _ appearance: PageAppearance, _ scale: Double) -> (rtf: Data, size: CGSize)?

/// The pages of a notebook of ours, or a whiteboard's boards, written one
/// after another into a GoodNotes file: `GoodNotesPages` the other way round
/// (`Docs/GoodNotes.md`, *What each of ours becomes*). A picture, a PDF or a
/// paper more than one page uses is in the file once.
struct GoodNotesPageExport {
    /// Why a notebook is not in the export: a page, from 1, that doesn't
    /// read, or names something that isn't here. A page with a hole in it is
    /// no page to hand anyone (`Docs/Contract.md`, *Rendering*).
    struct Fault: Error { let page: Int }

    let writer: GoodNotesWriter
    let notebook: any PackageStoring
    let index: NotebookIndex
    let richText: RichTextWriter
    /// What was on the pages and is not in the file.
    private(set) var lost: Set<GoodNotesExport.Loss> = []

    private let renderer: Renderer
    /// PDFs that pages are written on.
    private var documents: [AssetRef: GoodNotesWriter.Document] = [:]
    /// The PDFs made for every other kind of paper, a page each.
    private var papers: [PaperKey: GoodNotesWriter.Document] = [:]
    private var pictures: [PicturePart: String] = [:]

    /// A picture in the file: a page of a PDF, or a photo as it is cropped.
    private struct PicturePart: Hashable {
        let place: PDFPlace
        let crop: ImageCrop?
    }

    private struct PaperKey: Hashable {
        let paper: Paper
        let width: Double, height: Double
        let rotation: PageRotation?
    }

    init(_ index: NotebookIndex, of notebook: any PackageStoring, to writer: GoodNotesWriter, richText: @escaping RichTextWriter) {
        self.index = index
        self.notebook = notebook
        self.writer = writer
        self.richText = richText
        renderer = Renderer(assets: notebook)
    }

    /// The pages in order, then the rest of the file. False when the task was
    /// cancelled first.
    mutating func write() async throws -> Bool {
        var cover: Data?
        for (number, record) in index.pages.enumerated() {
            if Task.isCancelled { return false }
            guard let bytes = try? await notebook.loadPage(record.id), case .ready(let content) = await Notebook.decode(bytes) else { throw Fault(page: number + 1) }
            // GoodNotes has layers of its own, and how it files them isn't known.
            let shown = content.revision.flat
            if number == 0 { cover = await thumbnail(of: record, content.revision) }
            try await add(record, number: number + 1, layers: shown.layers, ink: shown.ink)
        }
        try writer.finish(thumbnail: cover)
        return true
    }

    private func thumbnail(of record: PageRecord, _ content: PageRevision) async -> Data? {
        let key = ThumbnailKey(page: record.id, version: 0, appearance: .light)
        let image = if let ground = record.boardGround {
            await renderer.boardThumbnail(key, at: .home, ground: ground, layers: content.layers, ink: content.ink)
        } else {
            await renderer.thumbnail(key, geometry: record.geometry, paper: record.paper, layers: content.layers, ink: content.ink, beside: content.beside)
        }
        return image.flatMap(ImageImport.jpeg)
    }

    private mutating func add(_ record: PageRecord, number: Int, layers: [Layer], ink: Ink) async throws {
        // A note folded up is open there, or what is on it would be lost.
        var layers = layers, ink = ink
        for (index, layer) in layers.enumerated() {
            if let open = layer.folded(false, ink) { (layers[index], ink) = open }
        }
        let shown = record.geometry, isBoard = shown.isBoard
        // What is on a turned page GoodNotes keeps as it lay before, and turns
        // all of it. Our words stay upright on one, so a page with words on it
        // goes out as a page of the shape it has now.
        let hasWords = layers.contains { layer in
            switch layer.payload {
            case .text, .link: true
            // A note, a shape and a table turn with their page, words and all.
            case .image, .pdf, .note, .tape, .sticky, .shape, .arrow, .leaf, .table: false
            }
        }
        let turn = hasWords ? nil : shown.rotation
        let geometry = turn == nil ? shown : shown.upright
        // The board's own marks go on GoodNotes', so one that came from there
        // is lined up as it was.
        let move: PageSpaceTransform = if let ground = shown.isBoard ? record.boardGround : nil {
            .translation(x: GoodNotesWriter.boardMiddle - ground.origin.x, y: GoodNotesWriter.boardMiddle - ground.origin.y)
        } else {
            turn.map { $0.inverse.transform(width: shown.width, height: shown.height) } ?? .identity
        }
        let paper = isBoard ? nil : try await paper(record.paper, geometry, page: number)
        let appearance = PageAppearance.light.page(record.paper)

        let stack = PageStack(layers)
        var items: [GoodNotesFile.Item] = []
        for layer in stack.beneath { items += try await item(layer, moved: move, appearance, page: number) }
        for (part, group) in zip(ink.parted(at: stack.raised.map(\.raised)), stack.raised.map(\.layers) + [[]]) {
            // A page lays its fills beneath its highlighters, and those beneath
            // its other ink.
            for fill in part.strokes where fill.isFill { items += try area(fill, color: appearance.draws(fill.pen), moved: move, page: number) }
            let strokes = part.strokes.filter(\.pen.kind.isHighlighter) + part.strokes.filter { !$0.pen.kind.isHighlighter && !$0.isFill }
            for stroke in strokes { items += GoodNotesFile.Item.strokes(stroke, color: appearance.draws(stroke.pen), moved: move.affine) }
            for layer in group { items += try await item(layer, moved: move, appearance, page: number) }
        }
        try writer.add(GoodNotesWriter.Page(
            size: isBoard ? nil : CGSize(width: geometry.width, height: geometry.height), paper: paper,
            ground: record.boardGround.map { GoodNotesFile.Board.Ground($0.kind) }, quarterTurns: (turn?.rawValue ?? 0) / 90,
            isBookmarked: !isBoard && index.bookmarks.contains { $0.page == record.id }, items: items
        ))
    }

    // MARK: Paper

    /// Every paper GoodNotes has is a page of a PDF.
    private mutating func paper(_ paper: Paper, _ geometry: PageGeometry, page: Int) async throws -> (attachment: String, page: Int) {
        if case .pdf(let asset, let index) = paper, geometry.rotation == nil {
            if documents[asset] == nil {
                let data = try await read(asset, page: page)
                guard let count = PDFSource(data: data)?.pageCount else { throw Fault(page: page) }
                documents[asset] = try writer.attach(data, pageCount: count)
            }
            guard let made = documents[asset]?.page(index) else { throw Fault(page: page) }
            return made
        }
        let key = PaperKey(paper: paper, width: geometry.width, height: geometry.height, rotation: geometry.rotation)
        if let known = papers[key]?.page(0) { return known }
        let sheet: Data?
        if case .image(let asset) = paper {
            let picture = try await read(asset, page: page)
            sheet = autoreleasepool { ImageImport.sheet(of: picture, geometry: geometry) }
        } else {
            sheet = await renderer.pdf(pageCount: 1) { _ in (geometry, paper, [], Ink(), .none) }
        }
        guard let sheet else { throw Fault(page: page) }
        let made = try writer.attach(sheet, pageCount: 1)
        papers[key] = made
        guard let first = made.page(0) else { throw Fault(page: page) }
        return first
    }

    private func read(_ asset: AssetRef, page: Int) async throws -> Data {
        do { return try await notebook.readAsset(asset) } catch { throw Fault(page: page) }
    }

    // MARK: Fills

    /// An area painted one color, as a picture of it: GoodNotes fills only a
    /// shape that was drawn and held. The picture is a page of a PDF, so its
    /// edge is as sharp as the ink's.
    private func area(_ fill: InkStroke, color: RGBA8, moved move: PageSpaceTransform, page: Int) throws -> [GoodNotesFile.Item] {
        var affine = move.affine
        // Nothing, when an eraser took all of it.
        guard let path = fill.outline.copy(using: &affine), !path.isEmpty else { return [] }
        guard let sheet = ImageImport.sheet(of: path, filled: color) else { throw Fault(page: page) }
        return [.image(try writer.attach(sheet), in: (path.boundingBoxOfPath, 0))]
    }

    // MARK: Layers

    /// What `layer` becomes: one thing, or nothing for one GoodNotes has no
    /// place for.
    private mutating func item(_ layer: Layer, moved move: PageSpaceTransform, _ appearance: PageAppearance, page: Int) async throws -> [GoodNotesFile.Item] {
        switch layer.payload {
        case .image(let image): return [try await picture(layer, image.asset, at: 0, moved: move, page: page)]
        case .pdf(let pdf): return [try await picture(layer, pdf.asset, at: pdf.sourcePageIndex, moved: move, page: page)]
        case .text(let text): return [try words(text, moved: move, appearance, page: page)]
        case .link(let link):
            lost.insert(.pageLinks)
            // Which page it goes to, in words: how GoodNotes keeps a link to a
            // page isn't known.
            let style = TextStyle(font: .system, size: 13, bold: false, italic: false, underline: true, color: TextStyle.linkBlue)
            let label = TextRun(string: link.target.words(in: index, names: [:]), style: style)
            return [try words(TextLayer(rect: link.rect, runs: [label], alignment: .center), moved: move, appearance, page: page)]
        case .tape(let tape):
            // As a picture that covers the same: how GoodNotes keeps a strip
            // is known well enough to read and not to write.
            let outline = TapeLook.outline(of: layer.placement.concatenating(move))
            guard let sheet = ImageImport.sheet(of: outline, filled: tape.color) else { throw Fault(page: page) }
            return [.image(try writer.attach(sheet), in: (outline.boundingBoxOfPath, 0))]
        case .sticky(let note):
            let placed = layer.placement.concatenating(move), words = note.text
            // Its words with it, when they lie as no text box of GoodNotes'
            // can: turned, or drawn larger or smaller.
            let isPlain = abs(placed.b) + abs(placed.c) < 1e-6 && abs(placed.a - note.width) + abs(placed.d - note.height) < 1e-6
            if words != nil, !isPlain { return [try await sheet(of: layer, placed: placed, page: page)] }
            var affine = CGAffineTransform(scaleX: 1 / note.width, y: 1 / note.height).concatenating(placed.affine)
            let outline = StickyLook.outline(width: note.width, height: note.height)
            guard let outline = outline.copy(using: &affine), let sheet = ImageImport.sheet(of: outline, filled: note.color) else { throw Fault(page: page) }
            let paper = GoodNotesFile.Item.image(try writer.attach(sheet), in: (outline.boundingBoxOfPath, 0))
            guard let words else { return [paper] }
            let rect = words.rect
            return [paper, try self.words(
                words.with(rect: PageRect(x: placed.tx + rect.x, y: placed.ty + rect.y, width: rect.width, height: rect.height)), moved: .identity, appearance, page: page
            )]
        case .shape(let shape):
            // How GoodNotes keeps a shape of its own is known well enough to
            // read and not to write, so it goes as a picture, with its words
            // in a text box when they lie as one can.
            let placed = layer.withTransform(layer.transform.concatenating(move)), toPage = placed.shapeToPage
            let isPlain = abs(toPage.b) + abs(toPage.c) < 1e-6 && abs(toPage.a - 1) + abs(toPage.d - 1) < 1e-6
            guard let text = shape.text, isPlain else { return [try await sheet(drawing: placed, page: page)] }
            let rect = text.rect, box = PageRect(x: rect.x + toPage.tx, y: rect.y + toPage.ty, width: rect.width, height: rect.height)
            return [
                try await sheet(drawing: placed.with(shape.with(text: .some(nil))), page: page), try words(text.with(rect: box), moved: .identity, appearance, page: page),
            ]
        case .arrow(let arrow):
            return [try await sheet(drawing: layer.with(arrow.moved(by: move)), page: page)]
        case .leaf:
            return [try await sheet(of: layer, placed: layer.placement.concatenating(move), page: page)]
        case .table(let table):
            // It has none of its own: a picture of the lines and the colors,
            // with each cell's words in a text box over it when they lie as
            // one can.
            let placed = layer.withTransform(layer.transform.concatenating(move)), toPage = placed.transform
            let isPlain = abs(toPage.b) + abs(toPage.c) < 1e-6 && abs(toPage.a - 1) + abs(toPage.d - 1) < 1e-6
            guard table.isTyped, isPlain else { return [try await sheet(drawing: placed, page: page)] }
            return [try await sheet(drawing: placed.with(table.with(rows: table.rows.map { $0.with(words: [:]) })), page: page)] + (try placed.passages.map { words, toPage, _ in
                let rect = words.rect
                return try self.words(
                    words.with(rect: PageRect(x: rect.x + toPage.tx, y: rect.y + toPage.ty, width: rect.width, height: rect.height)), moved: .identity, appearance, page: page
                )
            })
        case .note:
            lost.insert(.notes)
            return []
        }
    }

    private func words(_ text: TextLayer, moved move: PageSpaceTransform, _ appearance: PageAppearance, page: Int) throws -> GoodNotesFile.Item {
        guard let (rtf, size) = richText(text, appearance, GoodNotesWriter.pointsPerUnit) else { throw Fault(page: page) }
        // One as wide as its words may be wider or narrower now, in another
        // font, and stays where the side they are set against was.
        let spare = text.rect.width - size.width
        let left = switch text.alignment {
        case .leading: 0.0
        case .center: spare / 2
        case .trailing: spare
        }
        let corner = move.apply(x: text.rect.x + left, y: text.rect.y)
        return .words(rtf, in: CGRect(origin: CGPoint(x: corner.x, y: corner.y), size: size))
    }

    private mutating func picture(_ layer: Layer, _ asset: AssetRef, at index: Int, moved move: PageSpaceTransform, page: Int) async throws -> GoodNotesFile.Item {
        let placed = layer.transform.concatenating(move)
        if let frame = GoodNotesFile.Item.frame(of: placed) {
            let photo: ImageLayer? = if case .image(let image) = layer.payload { image } else { nil }
            return .image(try await attachment(asset, at: index, of: photo, page: page), in: frame)
        }
        return try await sheet(of: layer, placed: placed, page: page)
    }

    /// Something slanted or mirrored: a page of its own as large as what it
    /// covers, with the thing on it as it lies.
    private func sheet(of layer: Layer, placed: PageSpaceTransform, page: Int) async throws -> GoodNotesFile.Item {
        let covers = CGRect(x: 0, y: 0, width: 1, height: 1).applying(placed.affine)
        let alone = Layer(id: layer.id, transform: placed.concatenating(.translation(x: -covers.minX, y: -covers.minY)), payload: layer.payload, raised: layer.raised)
        let geometry = PageGeometry(width: covers.width, height: covers.height)
        guard let sheet = await renderer.pdf(pageCount: 1, page: { _ in (geometry, nil, [alone], Ink(), .none) }) else { throw Fault(page: page) }
        return .image(try writer.attach(sheet), in: (covers, 0))
    }

    /// A shape or an arrow, on a page of its own as large as all it draws.
    private func sheet(drawing layer: Layer, page: Int) async throws -> GoodNotesFile.Item {
        let covers = Renderer.reach(of: layer), geometry = PageGeometry(width: covers.width, height: covers.height)
        guard let alone = layer.moved(by: .translation(x: -covers.minX, y: -covers.minY)),
              let sheet = await renderer.pdf(pageCount: 1, page: { _ in (geometry, nil, [alone], Ink(), .none) }) else { throw Fault(page: page) }
        return .image(try writer.attach(sheet), in: (covers, 0))
    }

    /// A picture GoodNotes shows: a JPEG, a PNG, or a PDF of one page. A
    /// cropped photo goes as GoodNotes keeps one, already cut.
    private mutating func attachment(_ asset: AssetRef, at index: Int, of photo: ImageLayer?, page: Int) async throws -> String {
        let place = PicturePart(place: PDFPlace(asset: asset, page: index), crop: photo?.crop)
        if let known = pictures[place] { return known }
        let data = try await read(asset, page: page)
        let shown: Data?
        if asset.format == .pdf {
            let source = PDFSource(data: data)
            shown = source?.pageCount == 1 && index == 0 ? data : source?.single(page: index)?.data
        } else {
            shown = autoreleasepool { ImageImport.portable(data, of: photo) }
        }
        guard let shown else { throw Fault(page: page) }
        let made = try writer.attach(shown)
        pictures[place] = made
        return made
    }
}

extension GoodNotesFile.Board.Ground {
    init(_ kind: BoardGround.Kind) {
        self = switch kind {
        case .blank: .blank
        case .dotted: .dotted
        case .grid: .grid
        }
    }

    var kind: BoardGround.Kind {
        switch self {
        case .blank: .blank
        case .dotted: .dotted
        case .grid: .grid
        }
    }
}
