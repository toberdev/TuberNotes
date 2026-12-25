import CoreGraphics
import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNRender

@Suite("PowerPoint: the deck as this app reads it")
struct SlideDeckTests {
    private static func words(_ text: String) -> DeckFixture.Slide {
        DeckFixture.Slide(DeckFixture.box(DeckFixture.run(text), at: DeckFixture.place(40, 40, 400, 60)))
    }

    private func fault(_ data: Data) -> OfficeFault.Reason? {
        do throws(OfficeFault) {
            _ = try SlideDeck(data)
            return nil
        } catch {
            #expect(error.program == .powerPoint)
            return error.reason
        }
    }

    // MARK: Which slides

    @Test("The slides are the deck's list of them, in its order and not in the files', without the hidden ones")
    func order() throws {
        var hidden = Self.words("two")
        hidden.isHidden = true
        let fixture = DeckFixture(Self.words("one"), hidden, Self.words("three"))
        let deck = try SlideDeck(fixture.data)
        #expect(deck.slides == [.init(number: 1, part: fixture.part(0)), .init(number: 3, part: fixture.part(2))])
        #expect(deck.hiddenCount == 1 && deck.drawingCount == 2)
        #expect(try parts(of: deck.drawing(0))[fixture.part(0)]?.contains("one") == true)
        #expect(try parts(of: deck.drawing(1))[fixture.part(2)]?.contains("three") == true)
    }

    @Test("Each slide is a deck of its own, with what it needs of the file and nothing else")
    func alone() throws {
        var first = Self.words("one"), second = Self.words("two")
        first.relations = [
            ("rId5", "image", "../media/a.png", false), ("rId6", "video", "../media/film.mp4", false),
            ("rId7", "notesSlide", "../notesSlides/notesSlide1.xml", false), ("rId8", "hyperlink", "https://example.com", true),
        ]
        second.relations = [("rId5", "image", "/ppt/media/b.png", false)]
        var fixture = DeckFixture(first, second)
        fixture.parts = [
            "ppt/media/a.png": Data("picture a".utf8), "ppt/media/b.png": Data("picture b".utf8), "ppt/media/film.mp4": Data("film".utf8),
            "ppt/notesSlides/notesSlide1.xml": Data("<p:notes/>".utf8), "docProps/app.xml": Data("<a/>".utf8),
        ]
        let deck = try SlideDeck(fixture.data), always: Set = [
            "[Content_Types].xml", "_rels/.rels", "ppt/presentation.xml", "ppt/_rels/presentation.xml.rels", "ppt/theme/theme1.xml",
            "ppt/slideMasters/slideMaster1.xml", "ppt/slideMasters/_rels/slideMaster1.xml.rels",
            "ppt/slideLayouts/slideLayout1.xml", "ppt/slideLayouts/_rels/slideLayout1.xml.rels",
        ]
        let one = try parts(of: deck.drawing(0)), two = try parts(of: deck.drawing(1))
        #expect(Set(one.keys) == always.union([fixture.part(0), "ppt/slides/_rels/slide2.xml.rels", "ppt/media/a.png"]))
        #expect(Set(two.keys) == always.union([fixture.part(1), "ppt/slides/_rels/slide1.xml.rels", "ppt/media/b.png"]))
        #expect(one["ppt/media/a.png"] == "picture a")
        // The list has the one slide in it.
        #expect(try #require(one["ppt/presentation.xml"]).contains(#"<p:sldIdLst><p:sldId id="256" r:id="rId10"/></p:sldIdLst>"#))
        #expect(try #require(two["ppt/presentation.xml"]).contains(#"<p:sldIdLst><p:sldId id="257" r:id="rId11"/></p:sldIdLst>"#))
    }

    @Test("A big picture is not copied on its way out")
    func picturesAreTheFilesOwnBytes() throws {
        var slide = Self.words("one")
        slide.relations = [("rId5", "image", "../media/a.png", false)]
        var fixture = DeckFixture(slide)
        fixture.parts["ppt/media/a.png"] = Data(repeating: 7, count: 100_000)
        let data = fixture.data, pieces = try SlideDeck(data).drawing(0)
        let piece = try #require(pieces.first { $0.count == 100_000 })
        let isInside = data.withUnsafeBytes { whole in piece.withUnsafeBytes { whole.baseAddress! < $0.baseAddress! && $0.baseAddress! < whole.baseAddress! + whole.count } }
        #expect(isInside)
    }

    @Test("A link to another slide becomes an address this app knows the slide by, and one to a slide that is hidden goes nowhere")
    func links() throws {
        var first = DeckFixture.Slide(DeckFixture.box(
            DeckFixture.run("next", inside: #"<a:hlinkClick r:id="rId5" action="ppaction://hlinksldjump"/>"#), at: DeckFixture.place(40, 40, 400, 60)
        ))
        first.relations = [("rId5", "slide", "slide1.xml", false), ("rId6", "slide", "slide2.xml", false), ("rId7", "slide", "slide9.xml", false)]
        var hidden = Self.words("two")
        hidden.isHidden = true
        let fixture = DeckFixture(first, hidden, Self.words("three")), deck = try SlideDeck(fixture.data)
        let drawn = try parts(of: deck.drawing(0)), relations = try #require(drawn["ppt/slides/_rels/slide3.xml.rels"])
        #expect(relations.contains(#"<Relationship Id="rId5" Type="\#(DeckFixture.office)/hyperlink" Target="slide:3" TargetMode="External"/>"#))
        #expect(relations.contains(#"Target="slide:2""#) && relations.contains(#"Target="slide:0""#))
        #expect(!relations.contains("/slide\"") && drawn[fixture.part(0)]?.contains("ppaction") == false)
        #expect(deck.slide(at: "slide:3") == 1 && deck.slide(at: "slide:1") == 0)
        #expect(deck.slide(at: "slide:2") == nil && deck.slide(at: "slide:0") == nil && deck.slide(at: "https://example.com") == nil)
    }

    // MARK: What the system would get wrong

    @Test("Mathematical letters are ordinary ones, wherever they are, and nothing else is changed")
    func mathLetters() throws {
        var fixture = DeckFixture(Self.words("TNF-\u{1D6FC} and \u{1D404}=mc² ℏ 😀"))
        let layout = "ppt/slideLayouts/slideLayout1.xml"
        let written = try #require(fixture.files.first { $0.name == layout }).data
        fixture.parts[layout] = Data(String(decoding: written, as: UTF8.self).replacing("Blank", with: "\u{1D539}lank").utf8)
        let drawn = try parts(of: SlideDeck(fixture.data).drawing(0))
        #expect(drawn[fixture.part(0)]?.contains("<a:t>TNF-α and E=mc² ℏ 😀</a:t>") == true)
        #expect(drawn[layout]?.contains(#"name="Blank""#) == true)
        #expect(SlideMarkup.plainLetters("ordinary") == "ordinary")
    }

    @Test("Words that are raised, shrunk to fit or turned are marked, in tables too, and others are left as they are")
    func marks() {
        func mark(_ text: String) -> String { SlideMarkup.open + text + SlideMarkup.close }
        func marked(_ shape: String) -> String { SlideMarkup.marked("<a>" + shape + "</a>") }
        let place = DeckFixture.place(0, 0, 10, 10), plain = DeckFixture.box(DeckFixture.run("x"), DeckFixture.run("0", #" baseline="0""#), at: place)
        #expect(marked(plain) == "<a>\(plain)</a>")
        #expect(marked(DeckFixture.box(DeckFixture.run("x"), DeckFixture.run("2", #" baseline="30000""#), at: place)).contains("<a:t>x</a:t>"))
        #expect(marked(DeckFixture.box(DeckFixture.run("x"), DeckFixture.run("2", #" baseline="30000""#), at: place)).contains("<a:t>\(mark("b30000,0"))2</a:t>"))
        #expect(marked("<a:tc>" + DeckFixture.run("2", #" baseline="-25000""#) + "</a:tc>").contains("<a:t>\(mark("b-25000,0"))2</a:t>"))
        let shrunk = #"<a:bodyPr><a:normAutofit fontScale="62500" lnSpcReduction="20000"/></a:bodyPr>"#
        #expect(marked(DeckFixture.box(DeckFixture.run("x"), DeckFixture.run("y"), at: place, body: shrunk)).contains("<a:t>\(mark("f62500,20000"))x</a:t>"))
        #expect(!marked(DeckFixture.box(DeckFixture.run("x"), at: place, body: "<a:bodyPr><a:normAutofit/></a:bodyPr>")).contains(SlideMarkup.open))
        #expect(marked(DeckFixture.box(DeckFixture.run("x"), at: DeckFixture.place(0, 0, 9, 9, #" rot="5400000""#))).contains("<a:t>\(mark("r5400000,0"))x</a:t>"))
        #expect(marked(DeckFixture.box(DeckFixture.run("x"), at: place, body: #"<a:bodyPr vert="vert270"/>"#)).contains("<a:t>\(mark("r0,16200000"))x</a:t>"))
    }

    @Test("A turned picture has a mark in front of it, and a shape flipped once is turned the other way")
    func turnedAndFlipped() {
        func marked(_ shape: String) -> String { SlideMarkup.marked("<a>" + shape + "</a>") }
        let turned = DeckFixture.picture("rId5", at: DeckFixture.place(0, 0, 9, 9, #" rot="5400000" flipH="1""#))
        let made = marked(turned)
        #expect(made.hasSuffix("</p:sp>\(turned)</a>") && made.contains("<a:t>\(SlideMarkup.open)p5400000,1\(SlideMarkup.close)</a:t>"))
        let straight = DeckFixture.picture("rId5", at: DeckFixture.place(0, 0, 9, 9))
        #expect(marked(straight) == "<a>\(straight)</a>")
        for (says, now) in [(#" flipH="1" rot="60000""#, #"rot="-60000""#), (#" rot="60000" flipV="1""#, #"rot="-60000""#), (#" flipH="1" flipV="1" rot="60000""#, #"rot="60000""#)] {
            #expect(marked(DeckFixture.box(at: DeckFixture.place(0, 0, 9, 9, says))).contains(now), "\(says)")
        }
    }

    // MARK: What isn't a deck

    @Test("What only calls itself a deck is refused, by what is wrong with it")
    func refusals() throws {
        #expect(fault(Data()) == .notOne)
        #expect(fault(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 400)) == .notOne, "a picture")
        #expect(fault(try #require(ZipArchive.stored([(name: "a.txt", data: Data("a".utf8))]))) == .notOne, "another zip")
        var word = DeckFixture(Self.words("one"))
        word.root = "p:document"
        #expect(fault(word.data) == .notOne, "a Word document")
        #expect(fault(DeckFixture(Self.words("one")).data.dropLast(40)) == .damaged, "cut short")
        #expect(fault(DeckFixture().data) == .empty)
        var hidden = Self.words("one")
        hidden.isHidden = true
        #expect(fault(DeckFixture(hidden).data) == .empty, "all hidden")
        // A section lists slides of its own, by the same name.
        var sections = DeckFixture()
        let list = try #require(sections.files.first { $0.name == "ppt/presentation.xml" }).data
        sections.parts["ppt/presentation.xml"] = Data(String(decoding: list, as: UTF8.self).replacing("<p:sldSz", with: "<p:sldIdLst/><p:sldSz").replacing(
            "</p:presentation>", with: "<p:extLst><p:ext><p14:sldIdLst xmlns:p14=\"a\"><p14:sldId id=\"256\"/></p14:sldIdLst></p:ext></p:extLst></p:presentation>"
        ).utf8)
        #expect(fault(sections.data) == .empty, "a section left without slides")
        var broken = DeckFixture(Self.words("one"), Self.words("two"))
        broken.missing = [broken.part(1)]
        #expect(fault(broken.data) == .damaged, "a slide that isn't there")
        broken.missing = []
        broken.parts["ppt/presentation.xml"] = Data("<p:presentation".utf8)
        #expect(fault(broken.data) == .damaged, "XML that isn't")
    }

    @Test("A deck with a password says so, of either kind, and an old one without is taken whole")
    func oldDecks() throws {
        func old(_ name: String, _ more: [UInt8] = []) -> Data {
            Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 504) + name.data(using: .utf16LittleEndian)! + Data(more) + Data(count: 64)
        }
        #expect(fault(old("EncryptedPackage")) == .locked)
        #expect(fault(old("PowerPoint Document", [0x14, 0, 0, 0, 0xDF, 0xC4, 0xD1, 0xF3])) == .locked)
        #expect(fault(old("WordDocument")) == .notOne)
        let data = old("PowerPoint Document", [0x14, 0, 0, 0, 0x5F, 0xC0, 0x91, 0xE3]), deck = try SlideDeck(data)
        #expect(deck.slides == nil && deck.drawingCount == 1 && deck.slide(at: "slide:1") == nil)
        #expect(deck.mimeType == "application/vnd.ms-powerpoint")
        #expect(try deck.drawing(0) == [data])
    }

    /// Its directory says how big each entry is unpacked, and that is what is
    /// believed: an entry that is bigger than it says is damaged.
    @Test("A deck that would unpack to more than it may is refused before anything is unpacked")
    func bombs() throws {
        func bomb(_ name: String, says size: Int, count: Int = 1) throws -> Data {
            var entries = DeckFixture(Self.words("one")).files.map {
                ZipArchive.Packed(name: $0.name, method: 0, checksum: ZipArchive.checksum($0.data), bytes: $0.data, size: $0.data.count)
            }
            entries.removeAll { $0.name == name }
            for index in 0..<count { entries.append(.init(name: count == 1 ? name : "\(name)\(index)", method: 8, checksum: 0, bytes: Data([3, 0]), size: size)) }
            return try #require(ZipArchive.pieces(entries, modified: Date())).reduce(Data(), +)
        }
        #expect(fault(try bomb("ppt/media/a", says: 1 << 30, count: 3)) == .tooBig, "a few big pictures")
        #expect(fault(try bomb("ppt/presentation.xml", says: 100 << 20)) == .tooBig, "a big list of slides")
        #expect(fault(try bomb("ppt/presentation.xml", says: 1000)) == .damaged, "less in it than it says")
    }
}

@Suite("PowerPoint: the slides as one PDF")
struct PDFBinderTests {
    /// Memory to write a file into, with room for only so much.
    private final class Room: Sendable {
        let written = Mutex(Data())
        let most: Int
        init(_ most: Int = .max) { self.most = most }
        var sink: ByteSink {
            ByteSink(append: { data in
                try self.written.withLock {
                    guard $0.count + data.count <= self.most else { throw CocoaError(.fileWriteOutOfSpace) }
                    $0.append(data)
                }
            }, overwrite: { _, _ in }, truncate: { _ in })
        }
    }

    private static let link = "/Annots [<< /Type /Annot /Subtype /Link /Rect [10 20 110 60] /A << /S /URI /URI ("

    private func page(_ address: String? = nil, size: (Int, Int) = (400, 300)) -> Data {
        RawPDF(pages: 1, each: "/MediaBox [0 0 \(size.0) \(size.1)]", address.map { [0: Self.link + "\($0)) >> >>]"] } ?? [:]).data
    }

    @Test("Pages come out in order at their own sizes, with their links: one to the web, and one to another slide's page")
    func pagesAndLinks() async throws {
        let room = Room(), binder = try #require(PDFBinder(to: room.sink, pageCount: 3))
        let goes: @Sendable (String) -> Int? = { $0 == "slide:7" ? 2 : $0 == "slide:9" ? 5 : nil }
        #expect(try await binder.add(page("slide:7"), page: goes))
        #expect(try await binder.add(page("https://example.com/cells", size: (300, 500)), page: goes))
        // One to a page that isn't there, which goes nowhere.
        #expect(try await binder.add(page("slide:9"), page: goes))
        #expect(try await !binder.add(Data("no PDF".utf8), page: goes))
        #expect(try await !binder.add(RawPDF(pages: 2).data, page: goes))
        try await binder.finish()
        let pdf = room.written.withLock { $0 }, asset = AssetRef(id: AssetID(), format: .pdf), source = try #require(PDFSource(data: pdf))
        #expect(try source.records(on: asset).map { [$0.width, $0.height] } == [[400, 300], [300, 500], [400, 300]])
        let links = await PDFGuide().links(of: asset, on: [0, 1, 2]) { pdf }
        let first = try #require(links[PDFPlace(asset: asset, page: 0)]?.first)
        #expect(first.target == .pdf(PDFPlace(asset: asset, page: 2)))
        // Its place on the page as a share of it, from the top.
        let area = try #require(first.areas.first), expected = CGRect(x: 10.0 / 400, y: 240.0 / 300, width: 100.0 / 400, height: 40.0 / 300)
        #expect(abs(area.minX - expected.minX) + abs(area.minY - expected.minY) + abs(area.width - expected.width) + abs(area.height - expected.height) < 0.001)
        #expect(links[PDFPlace(asset: asset, page: 1)]?.map(\.target) == [.address(try #require(WebAddress("https://example.com/cells")))])
        #expect(links[PDFPlace(asset: asset, page: 2)]?.isEmpty != false)
    }

    @Test("A full disk stops it, by the page that would not fit")
    func fullDisk() async throws {
        let room = Room(64), binder = try #require(PDFBinder(to: room.sink, pageCount: 1))
        await #expect(throws: CocoaError(.fileWriteOutOfSpace)) {
            _ = try await binder.add(page(), page: { _ in nil })
            try await binder.finish()
        }
    }

    @Test("The pictures a page draws are counted, inside its drawings and patterns too, and each once")
    func pictures() {
        let picture = "<< /Type /XObject /Subtype /Image /Width 1 /Height 1 /BitsPerComponent 8 /ColorSpace /DeviceGray /Length 1 >>\nstream\n0\nendstream"
        let form = "<< /Type /XObject /Subtype /Form /BBox [0 0 9 9] /Resources << /XObject << /B 21 0 R >> >> /Length 0 >>\nstream\n\nendstream"
        let pattern = "<< /PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 9 9] /XStep 9 /YStep 9 /Resources << /XObject << /C 22 0 R >> >> /Length 0 >>\nstream\n\nendstream"
        let pdf = RawPDF(pages: 1, [0: "/Resources << /XObject << /A 20 0 R /F 23 0 R >> /Pattern << /P 24 0 R >> >>"], [20: picture, 21: picture, 22: picture, 23: form, 24: pattern])
        #expect(PDFBinder.pictureCount(in: pdf.data) == 3)
        #expect(PDFBinder.pictureCount(in: page()) == 0 && PDFBinder.pictureCount(in: Data()) == 0)
    }

    @Test("A PDF becomes a notebook of its pages, and one that is refused leaves nothing behind")
    @MainActor func notebook() async throws {
        let scratch = try Scratch("slides"), library = Library(store: try LibraryStore(base: scratch.root))
        defer { withExtendedLifetime(scratch) {} }
        let assets = library.store.space.assetsDirectory(of: NotebookID()).deletingLastPathComponent()
        func kept() -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: assets.path)) ?? [] }
        await #expect(throws: LibraryError.self) { try await library.importPDF(Data("no PDF".utf8), named: "Cells", in: "") }
        await #expect(throws: LibraryError.self) { try await library.importPDF(page(size: (72, 72)), named: "Cells", in: "") }
        await #expect(throws: LibraryError.self) { try await library.importPDF(page(), named: "Cells", in: "Nowhere") }
        #expect(kept().isEmpty)
        #expect(try await library.store.list(folder: "").isEmpty)

        let item = try await library.importPDF(RawPDF(pages: 3).data, named: "Cells", in: ""), id = try #require(item.notebookID)
        #expect(item.name == "Cells")
        let index = try await library.store.space.load(id).index
        #expect(index.pages.count == 3 && kept().count == 1)
        #expect(index.pages.map { if case .pdf(_, let page) = $0.paper { page } else { -1 } } == [0, 1, 2])
    }
}
