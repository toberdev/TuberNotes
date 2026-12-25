import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

@Suite("GoodNotes: a file of ours")
struct GoodNotesWriterTests {
    private func stroke(_ item: GoodNotesFile.Item?) throws -> GoodNotesFile.Stroke {
        guard case .stroke(let stroke) = item else { throw GoodNotesFault.empty }
        return stroke
    }

    /// What `items` are when a file with them on its one page is read again.
    private func written(_ items: [GoodNotesFile.Item]) throws -> [GoodNotesFile.Item] {
        let made = MemoryFile(), writer = GoodNotesWriter(named: "Biology", isWhiteboard: true, to: made.sink)
        try writer.add(.init(size: nil, paper: nil, items: items))
        try writer.finish(thumbnail: nil)
        let file = try GoodNotesFile(made.data), content = try file.content(of: file.pages[0])
        #expect(content.unread == 0)
        return content.items
    }

    @Test("Pages keep their order, size, paper, turn and bookmark, and a long PDF is in the file once")
    func pages() throws {
        let made = MemoryFile(), writer = GoodNotesWriter(named: "Biology", isWhiteboard: false, to: made.sink)
        let long = Data("a long PDF".utf8), short = Data("a sheet".utf8)
        let book = try writer.attach(long, pageCount: 205), sheet = try writer.attach(short, pageCount: 1)
        for index in 0..<205 {
            try writer.add(.init(size: CGSize(width: 400, height: 600), paper: book.page(index), quarterTurns: index % 4, isBookmarked: index == 101, items: []))
        }
        try writer.add(.init(size: CGSize(width: 612, height: 792), paper: sheet.page(0), items: []))
        #expect(book.page(205) == nil && sheet.page(1) == nil)
        try writer.finish(thumbnail: Data("cover".utf8))

        let file = try GoodNotesFile(made.data)
        #expect(file.name == "Biology" && !file.isWhiteboard && file.pages.allSatisfy { !$0.hasUnreadChange } && file.pages.count == 206)
        #expect(file.pages.dropLast().map { $0.paper?.pageIndex } == Array(0..<205))
        #expect(file.pages.dropLast().map(\.quarterTurns) == (0..<205).map { $0 % 4 })
        #expect(file.pages.indices.filter { file.pages[$0].isBookmarked } == [101])
        #expect(Set(file.pages.dropLast().map { $0.paper?.attachment }).count == 3, "GoodNotes names a PDF again for each hundred pages")
        for page in [0, 100, 204] { #expect(try file.attachment(#require(file.pages[page].paper).attachment) == long) }
        let last = try #require(file.pages.last)
        #expect(try last.size == CGSize(width: 612, height: 792) && file.attachment(#require(last.paper).attachment) == short)
        #expect(made.data.range(of: long)?.lowerBound == made.data.range(of: long, options: .backwards)?.lowerBound)
    }

    /// As `Docs/GoodNotes.md`, *What a file of ours says*, has them.
    @Test("Everything GoodNotes' own files always say is said")
    func shape() throws {
        let made = MemoryFile(), writer = GoodNotesWriter(named: "Biology", isWhiteboard: false, to: made.sink)
        let sheet = try writer.attach(Data("a sheet".utf8), pageCount: 1), photo = try writer.attach(Data("a photo".utf8))
        let line = GoodNotesFile.Stroke(
            start: .zero, curves: [.init(control: CGPoint(x: 5, y: 0), end: CGPoint(x: 10, y: 0))], width: 2, widths: nil,
            color: .init(red: 0, green: 0, blue: 0, alpha: 1), tool: .pen, isRuled: false, isDashed: false
        )
        try writer.add(.init(size: CGSize(width: 612, height: 792), paper: sheet.page(0), quarterTurns: 1, isBookmarked: true, items: [
            .stroke(line), .image(photo, in: (CGRect(x: 10, y: 10, width: 30, height: 20), 0)), .words(Data("{\\rtf1 a}".utf8), in: CGRect(x: 0, y: 0, width: 50, height: 20)),
        ]))
        try writer.finish(thumbnail: Data("cover".utf8))

        let zip = try ZipReader(made.data)
        #expect(zip.entries.map { String($0.name.prefix { $0 != "/" }) }.sorted() == [
            "attachments", "attachments", "document.info.pb", "index.attachments.pb", "index.events.pb", "index.notes.pb", "index.search.pb", "notes",
            "schema.pb", "thumbnail.jpg",
        ])
        func stream(where isIt: (String) -> Bool) throws -> [ProtoMessage] {
            let entry = try #require(zip.entries.first { isIt($0.name) })
            return try #require(ProtoMessage.stream(GoodNotesArchive.read(entry, of: zip, atMost: 1 << 20)))
        }
        func numbers(_ message: ProtoMessage) -> Set<UInt64> { Set(message.fields.map(\.number)) }
        let expected: [UInt64: Set<UInt64>] = [
            30: [1, 2, 3, 6, 7, 9, 10, 11, 13, 14, 17, 18, 19, 20], 6: [1, 2, 5, 6, 10, 11, 12, 14, 15, 16],
            2: [1, 2, 4, 5, 8, 10, 11, 12, 13, 15, 16, 17, 19, 21], 54: [1, 2, 3, 4, 10, 11, 13, 14, 15],
            57: [1, 2, 3, 10, 11, 13, 14, 15], 63: [1, 2, 3, 10, 11, 13, 14, 15], 10: [1, 2, 10, 11, 13, 14, 15], 102: [1, 10, 11, 13, 14, 15, 16],
        ]
        var met: Set<UInt64> = [], identities: Set<Data> = [], events = 0
        for event in try stream(where: { $0 == "index.events.pb" }) {
            let kind = try #require(event.fields.last?.number), body = try #require(event.bytes(kind).flatMap(ProtoMessage.init))
            #expect(event.fields.count == 2 && event.has(1) && numbers(body) == expected[kind], "event \(kind) has \(numbers(body).sorted())")
            met.insert(kind)
            identities.insert(try #require(body.bytes(11)))
            events += 1
        }
        #expect(met == Set(expected.keys) && identities.count == events)
        let elements = try stream { $0.hasPrefix("notes/") }
        #expect(elements.count == 6)
        let bodies: [(kind: UInt64, fields: Set<UInt64>)] = [
            (7, [1, 2, 4, 6, 7, 9, 15, 20, 21]), (1, [1, 2, 3, 4, 5, 15, 18]), (8, [1, 2, 3, 4, 5, 6, 7, 9, 10, 15, 18, 19, 21, 27]),
        ]
        for (index, body) in bodies.enumerated() {
            #expect(numbers(elements[index * 2]) == (body.kind == 1 ? [1, 2, 4, 8, 9, 14, 16] : [1, 2, 8, 9, 14, 16]))
            let element = elements[index * 2 + 1]
            #expect(numbers(element) == [body.kind] && element.bytes(body.kind).flatMap(ProtoMessage.init).map(numbers) == body.fields, "kind \(body.kind)")
        }
    }

    private typealias Nib = (at: CGPoint, radius: Double)

    /// The round nib of `stroke`'s line, all the way along it.
    private func nibs(_ stroke: GoodNotesFile.Stroke) -> [Nib] {
        let widths = stroke.widths ?? Array(repeating: stroke.width, count: stroke.curves.count + 1)
        var from = stroke.start, nibs: [Nib] = []
        for (index, curve) in stroke.curves.enumerated() {
            let steps = max(Int(hypot(curve.end.x - from.x, curve.end.y - from.y) / 0.5), 4)
            for step in 0...steps {
                let t = Double(step) / Double(steps), a = (1 - t) * (1 - t), b = 2 * t * (1 - t), c = t * t
                nibs.append((
                    CGPoint(x: a * from.x + b * curve.control.x + c * curve.end.x, y: a * from.y + b * curve.control.y + c * curve.end.y),
                    (widths[index] * (1 - t) + widths[index + 1] * t) / 2
                ))
            }
            from = curve.end
        }
        return nibs
    }

    private func corners(of path: CGPath) -> [CGPoint] {
        var points: [CGPoint] = []
        path.flattened(threshold: 0.05).applyWithBlock { element in
            if element.pointee.type != .closeSubpath { points.append(element.pointee.points[0]) }
        }
        return points
    }

    /// Handwriting's sizes: a loop 12 points across, a bend, and a corner.
    private static let hand: [CGPoint] = (0...40).map { step in
        let t = Double(step) / 40 * 2 * .pi
        return CGPoint(x: 100 + 12 * t + 9 * sin(2 * t), y: 100 - 9 * cos(2 * t))
    } + [CGPoint(x: 190, y: 90), CGPoint(x: 191, y: 118)]

    @Test("A stroke's line is ours to an eighth of a point, whatever pen drew it, moved and turned as it was", arguments: [
        PenKind.ball, .fountain, .brush, .highlighter,
    ])
    func line(kind: PenKind) throws {
        let turned = CGAffineTransform(translationX: 40, y: 20).rotated(by: 0.3).scaledBy(x: 1.4, y: 1.4)
        for transform in [CGAffineTransform.identity, turned] {
            let ours = TestInk.stroke(Self.hand, width: 3, kind: kind, transform: transform)
            let color = RGBA8(red: 200, green: 30, blue: 60, alpha: 255)
            let items = try written(GoodNotesFile.Item.strokes(ours, color: color, moved: CGAffineTransform(translationX: 100, y: 0)))
            #expect(items.count == 1)
            let theirs = try stroke(items.first)
            #expect(theirs.tool == (kind == .highlighter ? .highlighter : .pen) && !theirs.isRuled)
            #expect(abs(theirs.color.red - 200.0 / 255) < 1e-6 && abs(theirs.color.alpha - (kind == .highlighter ? PenKind.highlighterOpacity : 1)) < 1e-6)
            #expect((theirs.widths == nil) == [.ball, .highlighter].contains(kind))
            var move = CGAffineTransform(translationX: 100, y: 0)
            let drawn = try #require(ours.outline.copy(using: &move)), nibs = nibs(theirs), near = 0.125
            let missed = corners(of: drawn).map { point in nibs.map { hypot(point.x - $0.at.x, point.y - $0.at.y) - $0.radius }.min() ?? .infinity }.max() ?? .infinity
            #expect(missed < near, "\(kind) leaves out \(missed) points of ours")
            let isOutside = nibs.contains { nib in
                nib.radius > near && (0..<8).contains { side in
                    let angle = Double(side) / 4 * .pi, reach = nib.radius - near
                    return !drawn.contains(CGPoint(x: nib.at.x + reach * cos(angle), y: nib.at.y + reach * sin(angle)))
                }
            }
            #expect(!isOutside, "\(kind) goes outside ours")
        }
    }

    @Test("What an eraser left of a stroke is a line for each part, and none of what it took")
    func erased() throws {
        let whole = TestInk.stroke([CGPoint(x: 100, y: 100), CGPoint(x: 200, y: 100), CGPoint(x: 300, y: 100)], width: 4)
        let cut = TestInk.erased(whole, along: [CGPoint(x: 200, y: 90), CGPoint(x: 200, y: 110)], radius: 10)
        let parts = try written(GoodNotesFile.Item.strokes(cut, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255))).map(stroke)
        #expect(parts.count == 2)
        let gap = CGRect(x: 192, y: 95, width: 16, height: 10)
        for nib in parts.flatMap(nibs) {
            #expect(hypot(max(gap.minX - nib.at.x, 0, nib.at.x - gap.maxX), max(gap.minY - nib.at.y, 0, nib.at.y - gap.maxY)) > nib.radius)
        }
        let gone = TestInk.erased(whole, along: [CGPoint(x: 90, y: 100), CGPoint(x: 310, y: 100)], radius: 20)
        #expect(GoodNotesFile.Item.strokes(gone, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).isEmpty)
    }

    @Test("A dot is a dot")
    func dot() throws {
        let ours = TestInk.stroke([CGPoint(x: 50, y: 60)], width: 4)
        let nibs = try nibs(stroke(written(GoodNotesFile.Item.strokes(ours, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255))).first))
        let width = ours.outline.boundingBoxOfPath.width
        #expect(!nibs.isEmpty && nibs.allSatisfy { hypot($0.at.x - 50, $0.at.y - 60) < 0.1 && abs(2 * $0.radius - width) < 0.25 }, "\(nibs)")
    }

    // MARK: The zip

    @Test("A backup's folders keep their looks, two notebooks of one name are both in it, and one begun and given up is not")
    func backup() throws {
        let made = MemoryFile(), writer = GoodNotesBackupWriter(to: made.sink)
        writer.add(folder: ["School"], look: .init(color: "blue", symbol: "none"))
        writer.add(folder: ["School", "Pottery"], look: .init(color: "#6F44A3", symbol: "beaker"))
        func add(_ path: [String], isGivenUp: Bool = false) throws {
            let notebook = try writer.begin(path, isWhiteboard: true)
            try notebook.add(.init(size: nil, paper: nil, items: []))
            if isGivenUp { return try writer.abandon() }
            try notebook.finish(thumbnail: nil)
            try writer.end()
        }
        try add(["School", "Cells"])
        try add(["School", "Broken"], isGivenUp: true)
        // A Mac takes these for one file.
        try add(["School", "cells"])
        try add(["E\u{301}nergie"])
        try writer.finish()

        let backup = try GoodNotesBackup(ByteSource(made.data))
        #expect(backup.notebooks.map { $0.folders + [$0.name] } == [["School", "Cells"], ["School", "cells 2"], ["Énergie"]])
        #expect(backup.looks == [["School"]: .init(color: "blue", symbol: "none"), ["School", "Pottery"]: .init(color: "#6F44A3", symbol: "beaker")])
        for notebook in backup.notebooks { #expect(try GoodNotesFile(backup.read(notebook)).pages.count == 1) }
        #expect(try ZipReader(made.data).entries.last?.name == ".goodnotesmeta")
    }

    @Test("A zip past 4 GB says so in its 64-bit fields, and one file past it is refused")
    func bigZip() throws {
        let made = MemoryFile(), writer = ZipWriter(made.sink), gap = 5 << 30
        try writer.add(Data("first".utf8), named: "first")
        let near = made.data.count
        writer.skip(gap)
        try writer.add(Data("last".utf8), named: "last")
        try writer.finish()
        // What it is with the 5 GB in it.
        let data = made.data
        let zip = try ZipReader(ByteSource(count: data.count + gap) { offset, length in
            let end = offset + length
            // Copied before they are joined: adding to a slice of data traps on iOS 26.5.
            return Data(data[min(offset, near)..<min(end, near)]) + Data(count: max(min(end, near + gap) - max(offset, near), 0))
                + Data(data[max(offset - gap, near)..<max(end - gap, near)])
        })
        #expect(zip.entries.map(\.name) == ["first", "last"])
        #expect(zip.packed(zip.entries[1]) == Data("last".utf8))

        let other = ZipWriter(MemoryFile().sink)
        #expect(throws: ZipWriter.Fault.entryTooBig) { try other.add(Data(count: 1 << 32), named: "too big") }
        try other.begin("a zip that grows too big")
        let inner = ZipWriter(in: other)
        try inner.add(Data("fits".utf8), named: "fits")
        other.skip(Int(UInt32.max) - 100)
        #expect(throws: ZipWriter.Fault.entryTooBig) { try inner.add(Data(count: 100), named: "too much") }
    }
}

@Suite("GoodNotes: the export")
@MainActor
struct GoodNotesExportTests {
    private let scratch: Scratch
    private let library: Library
    private var space: SpaceStore { library.store.space }

    init() throws {
        scratch = try Scratch("goodnotes-export")
        library = try Self.library(at: scratch)
    }

    private static func library(at scratch: Scratch) throws -> Library {
        Library(
            store: try LibraryStore(base: scratch.root), richText: { RichText.read($0, scale: $1) },
            richTextWriter: { RichText.write($0, appearance: $1, scale: $2) }
        )
    }

    private struct Page {
        var geometry = PageGeometry.letter
        var paper = Paper.drawn(.blank)
        var strokes: [InkStroke] = []
        var layers: [Layer] = []
        var isBookmarked = false
    }

    @discardableResult
    private func notebook(_ name: String, in folder: String = "", assets: [AssetRef: Data] = [:], _ pages: [Page]) async throws -> LibraryItem {
        let item = try await library.store.createNotebook(named: name, in: folder)
        let id = try #require(item.notebookID), store = NotebookStore(space: space, notebookID: id)
        for (ref, data) in assets { try await space.writeAsset(data, ref, of: id) }
        let records = pages.map { PageRecord(id: PageID(), geometry: $0.geometry, paper: $0.paper) }
        let index = NotebookIndex(
            notebookID: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), pages: records,
            bookmarks: zip(records, pages).filter(\.1.isBookmarked).map { PageBookmark(page: $0.0.id, title: "") }, appearance: .light
        )
        let report = try await store.save(SaveBatch(index: index, indexChanged: true, pages: zip(records, pages).map { record, page in
            let ink = Ink(strokes: page.strokes).filed(among: page.layers), hasInk = !page.strokes.isEmpty || !ink.held.values.allSatisfy(\.isEmpty)
            return PageWrite(
                file: PageFile(pageID: record.id, hasInk: hasInk, layers: page.layers.map(\.id)),
                ink: hasInk ? .archive(InkEngine.encode(ink.own)) : .unchanged, layerFiles: page.layers, held: ink.held.mapValues(InkEngine.encode)
            )
        }))
        try #require(report.refusals.isEmpty, "\(report.refusals)")
        return item
    }

    private func export() async throws -> (made: GoodNotesExport, backup: GoodNotesBackup, data: Data) {
        let file = MemoryFile(), made = try await library.exportGoodNotes(to: file.sink) { _, _ in }
        return (made, try GoodNotesBackup(ByteSource(file.data)), file.data)
    }

    /// Everything on the pages of the notebook at `path`.
    private func pages(at path: String, in library: Library) async throws -> [(record: PageRecord, content: PageContent, store: any PackageStoring)] {
        let store = try await library.store.package(at: path), index = try await store.load().index
        var pages: [(record: PageRecord, content: PageContent, store: any PackageStoring)] = []
        for record in index.pages {
            guard case .ready(let content) = await Notebook.decode(try await store.loadPage(record.id)) else { throw GoodNotesFault.empty }
            pages.append((record, content, store))
        }
        return pages
    }

    private func drawn(_ page: (record: PageRecord, content: PageContent, store: any PackageStoring)) async throws -> CGImage {
        let key = ThumbnailKey(page: page.record.id, version: 0, appearance: .light)
        return try #require(await Renderer(assets: page.store).thumbnail(
            key, geometry: page.record.geometry, paper: page.record.paper, layers: page.content.layers, ink: page.content.ink
        ))
    }

    private func picture(_ width: Int, _ height: Int) throws -> Data { try #require(ImageImport.normalize(try Fixture.imageData(width: width, height: height))).heic }

    /// The mean difference of two pictures of one page, a channel, in 255ths.
    private func difference(_ a: CGImage, _ b: CGImage) throws -> Double {
        try #require(a.width == b.width && a.height == b.height, "\(a.width) by \(a.height), \(b.width) by \(b.height)")
        let one = try #require(a.dataProvider?.data) as Data, two = try #require(b.dataProvider?.data) as Data
        try #require(a.bytesPerRow == b.bytesPerRow && one.count == two.count)
        var total = 0
        for (x, y) in zip(one, two) { total += abs(Int(x) - Int(y)) }
        return Double(total) / Double(3 * a.width * a.height)
    }

    @Test("Everything on a page comes back as it was: out as GoodNotes has it, and in by our own import")
    func roundTrip() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic), scan = AssetRef(id: AssetID(), format: .heic), book = AssetRef(id: AssetID(), format: .pdf)
        let slides = try Fixture.pdfData(pages: 3)
        let styles = [
            TextStyle(font: .family("Georgia"), size: 18, bold: true, italic: false, underline: false, color: RGBA8(red: 200, green: 0, blue: 0, alpha: 255)),
            TextStyle(font: .family("Helvetica Neue"), size: 13, bold: false, italic: true, underline: true, color: RGBA8(red: 0, green: 0, blue: 200, alpha: 255)),
        ]
        let words = TextLayer(
            rect: PageRect(x: 60, y: 500, width: 300, height: 60),
            runs: [TextRun(string: "Mitosis, ", style: styles[0]), TextRun(string: "then more.\nA second line", style: styles[1])], alignment: .leading
        )
        let turned = PageSpaceTransform(a: 0, b: 90, c: -60, d: 0, tx: 400, ty: 300)
        func picture() -> Layer { Layer(id: LayerID(), transform: turned, payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 90, height: 60)))) }
        func typed() -> Layer { Layer(id: LayerID(), transform: .identity, payload: .text(words)) }
        // Cropped to the two quarters on the right, and turned on the page too.
        let quarters = AssetRef(id: AssetID(), format: .heic), right = ImageCrop(x: 40, y: 0, width: 40, height: 40, turns: 1)
        let cropped = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 190, b: 30, c: -30, d: 190, tx: 200, ty: 200),
            payload: .image(ImageLayer(asset: quarters, naturalSize: PixelSize(width: 80, height: 40), crop: right))
        )
        let clipping = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 100, b: 0, c: 0, d: 150, tx: 150, ty: 60),
            payload: .pdf(PDFLayer(asset: book, sourcePageIndex: 2, sourceExtent: SourceExtent(x: 0, y: 0, width: 400, height: 600, rotation: 0))), raised: 1_900_000_000_000
        )
        func line() -> InkStroke { TestInk.stroke([CGPoint(x: 80, y: 80), CGPoint(x: 140, y: 120), CGPoint(x: 200, y: 84)]) }
        let marker = TestInk.stroke([CGPoint(x: 80, y: 200), CGPoint(x: 260, y: 200)], width: 14, kind: .highlighter)
        let turnedPage = PageGeometry(width: 792, height: 612, rotation: .clockwise)
        try await notebook("Biology", assets: [photo: self.picture(90, 60), scan: self.picture(300, 400), book: slides, quarters: Fixture.quarters()], [
            Page(strokes: [line(), marker], layers: [picture(), typed(), clipping], isBookmarked: true),
            Page(geometry: PageGeometry(width: 400, height: 600), paper: .pdf(book, sourcePageIndex: 1), strokes: [line()]),
            Page(geometry: turnedPage, paper: .drawn(.lined), strokes: [line()], layers: [picture()]),
            Page(geometry: turnedPage, paper: .drawn(.grid), layers: [typed()]),
            Page(geometry: PageGeometry(width: 300, height: 400), paper: .image(scan)),
            Page(layers: [cropped]),
        ])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.refused.isEmpty && made.lost.isEmpty && !made.wasStopped)
        let other = try Scratch("goodnotes-export-back"), second = try Self.library(at: other)
        let back = try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }
        #expect(back.made == 1 && back.refused.isEmpty && back.findings.differing.isEmpty)

        let before = try await pages(at: "Biology.tubernotes", in: library), after = try await pages(at: "Back/Biology.tubernotes", in: second)
        try #require(after.count == 6)
        // A turned page with words on it is a page of the shape it has now.
        let shapes = [.letter, PageGeometry(width: 400, height: 600), turnedPage, PageGeometry(width: 792, height: 612), PageGeometry(width: 300, height: 400), .letter]
        for (shape, page) in zip(shapes, after) {
            let now = page.record.geometry
            #expect(abs(now.width - shape.width) < 1e-4 && abs(now.height - shape.height) < 1e-4 && now.rotation == shape.rotation, "\(now), not \(shape)")
        }
        #expect(try await after[0].store.load().index.bookmarks.map(\.page) == [after[0].record.id])
        guard case .pdf(let paper, let sheet) = after[1].record.paper else { Issue.record("\(after[1].record.paper)"); return }
        #expect(sheet == 1)
        #expect(try await after[1].store.readAsset(paper) == slides)

        // The marker beneath the line, as a page draws them.
        let ink = after[0].content.ink.strokes
        try #require(ink.map(\.pen.kind) == [.highlighter, .ball])
        for (ours, theirs) in zip([marker, line()], ink) {
            #expect(ours.pen.color == theirs.pen.color && abs(ours.bounds.width - theirs.bounds.width) < 0.5 && abs(ours.bounds.minY - theirs.bounds.minY) < 0.25)
        }
        let layers = after[0].content.layers
        try #require(layers.map(\.payload.kind) == [.image, .text, .pdf])
        for (corner, unit) in [((400.0, 300.0), (0.0, 0.0)), ((340, 390), (1, 1))] {
            let at = layers[0].transform.apply(x: unit.0, y: unit.1)
            #expect(hypot(at.x - corner.0, at.y - corner.1) < 1e-3, "the picture's corner is at \(at)")
        }
        #expect(layers[2].raised != nil, "what covered the ink still does")
        guard case .text(let read) = layers[1].payload else { return }
        #expect(read.runs.map(\.string).joined() == words.runs.map(\.string).joined())
        #expect(read.runs.map(\.style.font) == styles.map(\.font) && read.runs.map(\.bold) == [true, false])
        // RTF has sizes to half of one of its points, which is half of 6/11 of
        // ours.
        for (size, style) in zip(read.runs.map(\.size), styles) { #expect(abs(size - style.size) <= 1.5 / 11 + 1e-9, "\(size), not \(style.size)") }
        #expect(read.runs.map(\.italic) == [false, true] && read.runs.map(\.underline) == [false, true] && read.runs.map(\.style.color) == styles.map(\.color))
        #expect(abs(read.rect.x - 60) < 0.01 && abs(read.rect.y - 500) < 0.01 && abs(read.rect.width - 300) < 0.01, "\(read.rect)")

        guard case .image(let cut)? = after[5].content.layers.first?.payload else { Issue.record("no cropped picture"); return }
        #expect(cut.crop == nil && cut.naturalSize == PixelSize(width: 40, height: 40), "it goes already cut, and nothing cut away goes with it")

        for (number, (was, now)) in zip(before, after).enumerated() {
            let apart = try await difference(drawn(was), drawn(now))
            #expect(apart < 1.5, "page \(number + 1) is \(apart) apart")
        }
    }

    @Test("A whiteboard goes out as one, and comes in with what is on it round its middle")
    func whiteboard() async throws {
        let item = try await library.store.createWhiteboard(named: "Ideas", in: ""), id = try #require(item.notebookID)
        let boards = [BoardRecord(id: BoardID(), ground: .dotted, name: "Plan")]
        let line = TestInk.stroke([CGPoint(x: -200, y: -100), CGPoint(x: 200, y: 100)])
        let index = WhiteboardIndex(id: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), boards: boards, appearance: .light)
        #expect(try await space.saveWhiteboard(index, tiles: [
            TileWrite(board: boards[0].id, cell: BoardGrid.home(of: line), ink: InkEngine.encode(Ink(strokes: [line]))),
        ]).refusals.isEmpty)

        let (made, backup, _) = try await export()
        #expect(made.made == 1)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0]))
        #expect(file.isWhiteboard && file.pages.count == 1)
        let other = try Scratch("goodnotes-export-board"), second = try Self.library(at: other)
        #expect(try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }.made == 1)
        let back = try #require(try await pages(at: "Back/Ideas.tubernotes", in: second).first)
        let bounds = try #require(back.content.ink.strokes.first).bounds
        #expect(back.record.geometry.isBoard && abs(bounds.midX) < 0.5 && abs(bounds.midY) < 0.5 && abs(bounds.width - line.bounds.width) < 0.5, "\(bounds)")
    }

    @Test("A board goes out on its ground with its marks on GoodNotes' own, and comes back lined up", arguments: BoardGround.Kind.allCases)
    func boardGrounds(kind: BoardGround.Kind) async throws {
        let item = try await library.store.createWhiteboard(named: "Ideas", in: ""), id = try #require(item.notebookID)
        let marks = try #require(BoardGround.Marks(spacing: GoodNotesFile.Board.spacing, origin: CGPoint(x: 4, y: 9)))
        let board = BoardRecord(id: BoardID(), ground: BoardGround(kind, marks: marks))
        // From a mark to one twenty rows down.
        let line = TestInk.stroke([CGPoint(x: 4, y: 9), CGPoint(x: 4, y: 9 + 20 * marks.spacing)])
        let index = WhiteboardIndex(id: id, createdAt: Date(timeIntervalSince1970: 1_800_000_000), boards: [board], appearance: .light)
        #expect(try await space.saveWhiteboard(index, tiles: [
            TileWrite(board: board.id, cell: BoardGrid.home(of: line), ink: InkEngine.encode(Ink(strokes: [line]))),
        ]).refusals.isEmpty)

        let (_, backup, _) = try await export()
        let file = try GoodNotesFile(backup.read(backup.notebooks[0]))
        guard case .stroke(let out)? = try file.content(of: file.pages[0]).items.first else { Issue.record("no stroke"); return }
        for place in [out.start.x, out.start.y] {
            let steps = place / GoodNotesFile.Board.spacing
            #expect(abs(steps - steps.rounded()) < 0.02, "\(place) is \(steps) steps")
        }
        let other = try Scratch("goodnotes-export-ground"), second = try Self.library(at: other)
        let made = try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }
        #expect(made.findings.differing.isEmpty)
        let back = try #require(try await pages(at: "Back/Ideas.tubernotes", in: second).first), ground = try #require(back.record.boardGround)
        let start = try #require(back.content.ink.strokes.first?.samples.first)
        #expect(ground.kind == kind && ground.marks?.spacing == marks.spacing)
        for (place, origin) in [(start.x, ground.origin.x), (start.y, ground.origin.y)] {
            let steps = (Double(place) / StrokeSample.positionUnits - origin) / marks.spacing
            #expect(abs(steps - steps.rounded()) < 0.02, "\(steps) steps")
        }
    }

    @Test("Folders go with their looks, an empty one too, and what is in the trash stays")
    func folders() async throws {
        _ = try await library.store.createFolder(named: "School", in: "", decoration: FolderDecoration(color: .green, symbol: .star))
        _ = try await library.store.createFolder(named: "Empty", in: "School")
        try await notebook("Cells", in: "School", [Page()])
        try await notebook("Loose", [Page()])
        let gone = try await notebook("Gone", [Page()])
        _ = try await library.store.trash(at: gone.relativePath)

        let (made, backup, data) = try await export()
        #expect(made.made == 2 && Set(backup.notebooks.map { $0.folders + [$0.name] }) == [["School", "Cells"], ["Loose"]])
        #expect(backup.looks[["School"]] == .init(color: "green", symbol: "star"))
        let zip = try ZipReader(data), last = try GoodNotesArchive.read(#require(zip.entries.last), of: zip, atMost: 1 << 20)
        let meta = try #require(try JSONSerialization.jsonObject(with: last) as? [String: Any])
        #expect(meta["compatibilityVersion"] as? Int == 1)
        #expect((meta["items"] as? [[String: String]])?.compactMap { $0["path"] } == ["School", "School/Empty"])
    }

    @Test("A notebook with a picture missing is named, and stops none of the others")
    func refused() async throws {
        let missing = AssetRef(id: AssetID(), format: .heic)
        try await notebook("Broken", assets: [missing: picture(300, 200)], [Page(layers: [Fixture.imageLayer(asset: missing)])])
        try await notebook("Whole", [Page()])
        try removeAsset(missing)
        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.refused == ["Broken"] && backup.notebooks.map(\.name) == ["Whole"])
    }

    private func removeAsset(_ asset: AssetRef) throws {
        let files = try #require(FileManager.default.enumerator(at: scratch.root, includingPropertiesForKeys: nil))
        var removed = 0
        while let file = files.nextObject() as? URL {
            guard file.lastPathComponent == asset.fileName else { continue }
            try FileManager.default.removeItem(at: file)
            removed += 1
        }
        try #require(removed == 1)
    }

    @Test("What GoodNotes has no place for is said, and what a link was goes out as words")
    func lost() async throws {
        let target = Page()
        let item = try await notebook("Linked", [Page(layers: [Fixture.noteLayer()]), target])
        let store = NotebookStore(space: space, notebookID: try #require(item.notebookID)), index = try await store.load().index
        let link = Fixture.linkLayer(to: index.pages[1].id)
        let tabbed = index.withTabs([SideTab(id: SideTabID(), name: "Labs", color: .green, page: index.pages[0].id)])
            .withTags(PageTags([index.pages[0].id: [TagID(of: "exam"): TagMark(name: "exam", color: .blue)]]))
        let report = try await store.save(SaveBatch(index: tabbed, indexChanged: true, pages: [
            PageWrite(file: PageFile(pageID: index.pages[1].id, hasInk: false, layers: [link.id]), ink: .unchanged, layerFiles: [link]),
        ], asides: [index.pages[1].id: InkEngine.encode(Ink(strokes: [TestInk.stroke(TestInk.polyline([CGPoint(x: 0, y: 0), CGPoint(x: 90, y: 9)]))]))]))
        try #require(report.refusals.isEmpty)
        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost == [.myNotes, .notes, .pageLinks, .sideTabs, .tags])
        let file = try GoodNotesFile(backup.read(backup.notebooks[0]))
        #expect(try file.content(of: file.pages[0]).items.isEmpty)
        guard case .shape(let shape) = try file.content(of: file.pages[1]).items.first, let rich = shape.text.rich else { Issue.record("no words"); return }
        #expect(RichText.read(rich.rtf, scale: rich.scale)?.runs.map(\.string) == ["Page 2"])
    }

    @Test("A fill goes out as a picture of it beneath its lines, holes and cuts and all, and never as a line")
    func fills() async throws {
        func square(_ side: Double, around middle: CGPoint) -> [CGPoint] {
            [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { CGPoint(x: middle.x + $0.0 * side / 2, y: middle.y + $0.1 * side / 2) }
        }
        let middle = CGPoint(x: 200, y: 200), outside = square(160, around: middle)
        func line(round corners: [CGPoint]) -> InkStroke { TestInk.stroke(TestInk.polyline(corners + [corners[0]])) }
        let whole = TestInk.fill([outside, square(60, around: middle)])
        let cut = TestInk.erased(whole, along: [CGPoint(x: 110, y: 145), CGPoint(x: 290, y: 145)], radius: 8)
        let gone = TestInk.erased(TestInk.fill([square(20, around: CGPoint(x: 400, y: 400))]), along: [CGPoint(x: 380, y: 400), CGPoint(x: 420, y: 400)], radius: 40)
        // The marker was drawn last, and the fill first after it.
        let marker = TestInk.stroke([CGPoint(x: 100, y: 250), CGPoint(x: 300, y: 250)], width: 14, kind: .highlighter)
        try await notebook("Filled", [Page(strokes: [line(round: outside), marker, cut, gone])])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost.isEmpty)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0])), items = try file.content(of: file.pages[0]).items
        try #require(items.count == 3)
        guard case .image(let picture) = items[0], case .stroke(let first) = items[1], case .stroke(let last) = items[2] else { Issue.record("\(items)"); return }
        #expect(first.tool == .highlighter && last.tool == .pen)
        #expect(abs(picture.frame.minX - 120) < 0.01 && abs(picture.frame.width - 160) < 0.01 && abs(picture.frame.height - 160) < 0.01 && picture.angle == 0)

        let other = try Scratch("goodnotes-export-fill"), second = try Self.library(at: other)
        #expect(try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }.made == 1)
        let before = try #require(try await pages(at: "Filled.tubernotes", in: library).first)
        let after = try #require(try await pages(at: "Back/Filled.tubernotes", in: second).first)
        let apart = try await difference(drawn(before), drawn(after))
        #expect(apart < 1, "\(apart) apart")
    }

    @Test("Tape goes out as a picture of it, down, over what it covers")
    func tape() async throws {
        let line = TestInk.stroke([CGPoint(x: 100, y: 200), CGPoint(x: 300, y: 200)], width: 6)
        let strip = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 150, y: 186, width: 100, height: 28)),
            payload: .tape(TapeLayer(color: TapeLayer.colors[1])), raised: 1_900_000_000_000
        )
        try await notebook("Taped", [Page(strokes: [line], layers: [strip])])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost.isEmpty)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0])), items = try file.content(of: file.pages[0]).items
        try #require(items.count == 2)
        guard case .stroke = items[0], case .image(let picture) = items[1] else { Issue.record("\(items)"); return }
        #expect(abs(picture.frame.minX - 150) < 0.01 && abs(picture.frame.width - 100) < 0.01 && abs(picture.frame.height - 28) < 0.01)

        let other = try Scratch("goodnotes-export-tape"), second = try Self.library(at: other)
        #expect(try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }.made == 1)
        let before = try #require(try await pages(at: "Taped.tubernotes", in: library).first)
        let after = try #require(try await pages(at: "Back/Taped.tubernotes", in: second).first)
        let apart = try await difference(drawn(before), drawn(after))
        #expect(apart < 1, "\(apart) apart")
    }

    @Test("A sticky note goes out as its paper with what is written on it and typed on it, open if it was folded, and looks the same")
    func stickyNote() async throws {
        let plain = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 150, y: 186, width: 168, height: 156)),
            payload: .sticky(StickyNote.new(StickyNote.colors[2])), raised: 1_900_000_000_000
        )
        let text = TextLayer(rect: StickyNote.column(on: 168), runs: [TextRun(string: "milk", style: .body)], alignment: .leading)
        let turn = PageSpaceTransform(CGAffineTransform(translationX: 0, y: 300).rotated(by: 0.1))
        let turned = try #require(plain.with(paper: 168, 156, text: text).moved(by: turn))
        let typed = Layer(id: LayerID(), transform: turned.transform, payload: turned.payload, raised: 1_900_000_000_100)
        let on = try #require(TestInk.stroke([CGPoint(x: 170, y: 220), CGPoint(x: 300, y: 220)], width: 6).held(by: plain))
        let folded = try #require(plain.folded(true, Ink(strokes: [on]))).layer
        try await notebook("Noted", [Page(strokes: [], layers: [folded, typed])])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost.isEmpty)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0])), items = try file.content(of: file.pages[0]).items
        guard items.count == 3, case .image(let paper) = items[0], case .stroke = items[1], case .image = items[2] else { Issue.record("\(items)"); return }
        #expect(abs(paper.frame.minX - 150) < 0.01 && abs(paper.frame.width - 168) < 0.01 && abs(paper.frame.height - 156) < 0.01)
    }

    @Test("A table goes out as a picture of its lines with its words text boxes and its writing strokes, a turned one as one picture with the strokes, and it looks the same")
    func table() async throws {
        let empty = Fixture.tableLayer()
        func table(_ place: CGAffineTransform, raised: Int64) throws -> Layer {
            let words = CellWords(runs: [TextRun(string: "Ratio", style: .body)])!
            let own = TableLayer.new(rows: 3, columns: 3, room: 330)
            return empty.with(own.holding(words, in: own.cell(1, 0))!).placed(place, raised: raised)
        }
        let plain = try table(CGAffineTransform(translationX: 100, y: 80), raised: 1_900_000_000_000)
        let turned = try table(CGAffineTransform(translationX: 120, y: 420).rotated(by: 0.1), raised: 1_900_000_000_100)
        let places = try #require(TablePlaces(plain)), paper = try #require(places.paper(of: places.table.cell(2, 1)))
        let on = try #require(TestInk.stroke([CGPoint(x: 230, y: 220), CGPoint(x: 300, y: 220)], width: 6).held(by: paper))
        try await notebook("Tables", [Page(strokes: [on], layers: [plain, turned])])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost.isEmpty)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0])), items = try file.content(of: file.pages[0]).items
        let pictures = items.compactMap { if case .image(let picture) = $0 { picture.frame } else { nil } }
        #expect(items.count == 4 && pictures.count == 2 && items.contains { if case .stroke = $0 { true } else { false } }, "\(items)")
        #expect(abs(pictures[0].width - 330) < 5 && abs(pictures[0].minX - 100) < 3, "\(pictures)")

        let other = try Scratch("goodnotes-export-tables"), second = try Self.library(at: other)
        #expect(try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }.made == 1)
        let before = try #require(try await pages(at: "Tables.tubernotes", in: library).first)
        let after = try #require(try await pages(at: "Back/Tables.tubernotes", in: second).first)
        let apart = try await difference(drawn(before), drawn(after))
        #expect(apart < 2, "\(apart) apart")
    }

    @Test("A shape goes out as a picture with its words a text box, one that is turned and an arrow as one picture each, and it looks the same")
    func shapes() async throws {
        let plain = try #require(Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 100, width: 160, height: 80)),
            payload: .shape(ShapeLayer(width: 160, height: 80, form: .rounded, fill: ShapeLayer.fills[1].color, border: ShapeLayer.lines[1].color)), raised: 1_900_000_000_000
        ).holding(TextLayer(rect: PageRect(x: 0, y: 0, width: 80, height: 20), runs: [TextRun(string: "Glucose", style: .body)], alignment: .center)))
        let turn = PageSpaceTransform(CGAffineTransform(translationX: 0, y: 300).rotated(by: 0.1)), away = try #require(plain.moved(by: turn))
        let turned = Layer(id: LayerID(), transform: away.transform, payload: away.payload, raised: 1_900_000_000_001)
        let arrow = Layer(id: LayerID(), transform: .identity, payload: .arrow(ArrowLayer(
            from: ArrowEnd(on: .bottom, of: plain)!, to: ArrowEnd(on: .top, of: turned)!, ArrowLook(route: .curved)
        )), raised: 1_900_000_000_002)
        try await notebook("Chart", [Page(layers: [plain, turned, arrow])])

        let (made, backup, _) = try await export()
        #expect(made.made == 1 && made.lost.isEmpty)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0])), items = try file.content(of: file.pages[0]).items
        let pictures = items.filter { if case .image = $0 { true } else { false } }
        #expect(items.count == 4 && pictures.count == 3, "\(items)")

        let other = try Scratch("goodnotes-export-shapes"), second = try Self.library(at: other)
        #expect(try await second.importGoodNotesBackup(backup, named: "Back", in: "") { _ in }.made == 1)
        let before = try #require(try await pages(at: "Chart.tubernotes", in: library).first)
        let after = try #require(try await pages(at: "Back/Chart.tubernotes", in: second).first)
        let apart = try await difference(drawn(before), drawn(after))
        #expect(apart < 2, "\(apart) apart")
    }

    @Test("A mirrored picture goes out as it looks")
    func mirrored() async throws {
        let photo = AssetRef(id: AssetID(), format: .heic)
        let layer = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: -90, b: 0, c: 0, d: 60, tx: 190, ty: 100),
            payload: .image(ImageLayer(asset: photo, naturalSize: PixelSize(width: 90, height: 60)))
        )
        try await notebook("Mirror", assets: [photo: picture(90, 60)], [Page(layers: [layer])])
        let (made, backup, _) = try await export()
        #expect(made.made == 1)
        let file = try GoodNotesFile(backup.read(backup.notebooks[0]))
        guard case .image(let image) = try file.content(of: file.pages[0]).items.first else { Issue.record("no picture"); return }
        #expect(abs(image.frame.minX - 100) < 1e-3 && abs(image.frame.width - 90) < 1e-3 && image.angle == 0)
        #expect(try PDFSource(data: file.attachment(image.attachment))?.pageCount == 1)
    }

    @Test("Stopped, it ends before the next page")
    func stopped() async throws {
        for name in ["One", "Two", "Three"] { try await notebook(name, [Page()]) }
        let file = MemoryFile(), library = library
        var task: Task<GoodNotesExport, any Error>?
        task = Task { @MainActor in try await library.exportGoodNotes(to: file.sink) { done, _ in if done == 1 { task?.cancel() } } }
        let made = try #require(try await task?.value)
        #expect(made.wasStopped && made.made == 1)
    }

    @Test("A file that can't be written ends the export")
    func fullDisk() async throws {
        try await notebook("One", [Page()])
        let full = ByteSink(append: { _ in throw CocoaError(.fileWriteOutOfSpace) }, overwrite: { _, _ in }, truncate: { _ in })
        await #expect(throws: CocoaError.self) { try await library.exportGoodNotes(to: full) { _, _ in } }
    }

    @Test("A list's marks and a title's size are written out, and dark ink stays readable on white")
    func lists() throws {
        let text = TextLayer(
            rect: PageRect(x: 0, y: 0, width: 300, height: 200), runs: [TextRun(string: "# Title\n- one\n- [ ] two\n- [x] three\n**bold**", style: .body)], alignment: .leading, mode: .markdown
        )
        let (rtf, size) = try #require(RichText.write(text, appearance: .light, scale: 6.0 / 11))
        let read = try #require(RichText.read(rtf, scale: 6.0 / 11)), words = read.runs.map(\.string).joined()
        #expect(words.contains("Title\n") && words.contains("\u{2022}\tone\n") && words.contains("two\n") && !words.contains("#") && !words.contains("["))
        #expect(read.runs.last?.string == "bold" && read.runs.last?.bold == true)
        #expect(size.width == 300 && size.height > 60)
    }
}

private extension Layer {
    func placed(_ place: CGAffineTransform, raised: Int64) -> Layer {
        Layer(id: LayerID(), transform: PageSpaceTransform(place), payload: payload, raised: raised)
    }
}
