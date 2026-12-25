import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import TNFormat
@testable import TNModel
@testable import TNRender

/// A PDF written out by hand, for what no writer would make: outlines that
/// loop, places that are not there, links to what may not be opened.
struct RawPDF {
    /// By object number. 1 is the catalog, 2 the page tree, and page `n`,
    /// from 0, is object `10 + n`.
    private var objects: [Int: String] = [:]

    init(pages: Int, catalog: String = "", each: String = "/MediaBox [0 0 400 600]", _ own: [Int: String] = [:], _ more: [Int: String] = [:]) {
        objects[1] = "<< /Type /Catalog /Pages 2 0 R \(catalog) >>"
        objects[2] = "<< /Type /Pages /Count \(pages) /Kids [\((0..<pages).map { "\(10 + $0) 0 R" }.joined(separator: " "))] >>"
        for page in 0..<pages { objects[10 + page] = "<< /Type /Page /Parent 2 0 R \(each) \(own[page] ?? "") >>" }
        objects.merge(more) { $1 }
    }

    var data: Data {
        var text = "%PDF-1.7\n", places: [Int: Int] = [:]
        for (number, body) in objects.sorted(by: { $0.key < $1.key }) {
            places[number] = text.utf8.count
            text += "\(number) 0 obj\n\(body)\nendobj\n"
        }
        let start = text.utf8.count
        text += "xref\n0 1\n0000000000 65535 f \n"
        for (number, place) in places.sorted(by: { $0.key < $1.key }) { text += "\(number) 1\n\(String(format: "%010d", place)) 00000 n \n" }
        text += "trailer\n<< /Root 1 0 R /Size \((objects.keys.max() ?? 0) + 1) >>\nstartxref\n\(start)\n%%EOF"
        return Data(text.utf8)
    }

    /// An outline of `titles` in a row, each going where `goes` says, from
    /// object 1000 on, whose root is 999.
    static func outline(_ entries: [(title: String, goes: String)]) -> [Int: String] {
        var objects = [999: "<< /Type /Outlines /First 1000 0 R /Last \(999 + entries.count) 0 R >>"]
        for (index, entry) in entries.enumerated() {
            let next = index + 1 < entries.count ? "/Next \(1001 + index) 0 R" : ""
            objects[1000 + index] = "<< /Title \(entry.title) /Parent 999 0 R \(entry.goes) \(next) >>"
        }
        return objects
    }
}

@Suite("PDF guide: a PDF's outline and links")
struct PDFGuideTests {
    private let asset = AssetRef(id: AssetID(), format: .pdf)

    private func outline(_ pdf: Data) async -> [PDFOutlineEntry] { await PDFGuide().outline(of: asset) { pdf } }

    private func links(_ pdf: Data, page: Int = 0) async -> [PDFLink] {
        await PDFGuide().links(of: asset, on: [page]) { pdf }[PDFPlace(asset: asset, page: page)] ?? []
    }

    private func entry(_ title: String, _ depth: Int, _ page: Int?) -> PDFOutlineEntry { PDFOutlineEntry(title: title, depth: depth, page: page) }

    // MARK: The outline

    @Test("Titles, depths and pages come out in reading order, by any of the ways a PDF names a page")
    func outlineIsRead() async {
        let pdf = RawPDF(pages: 5, catalog: "/Outlines 999 0 R /Dests << /old [12 0 R /Fit] >> /Names << /Dests 900 0 R >>", [:], [
            999: "<< /First 1000 0 R >>",
            1000: "<< /Title (Limits) /Dest [10 0 R /XYZ 0 600 0] /First 1001 0 R /Next 1003 0 R >>",
            1001: "<< /Title (One side) /A << /S /GoTo /D [11 0 R /Fit] >> /Next 1002 0 R >>",
            1002: "<< /Title (Old name) /Dest /old >>",
            1003: "<< /Title (New name) /Dest (new) /Next 1004 0 R >>",
            1004: "<< /Title (By number) /Dest [4 /Fit] >>",
            900: "<< /Kids [901 0 R] >>",
            901: "<< /Limits [(a) (z)] /Names [(new) << /D [13 0 R /Fit] >>] >>",
        ]).data
        #expect(await outline(pdf) == [
            entry("Limits", 0, 0), entry("One side", 1, 1), entry("Old name", 1, 2), entry("New name", 0, 3), entry("By number", 0, 4),
        ])
    }

    @Test("What another program wrote reads the same")
    func outlineFromPDFKit() async throws {
        #expect(await outline(try Fixture.guidePDF()) == [entry("Chapter 1", 0, 0), entry("Section 1.1", 1, 1), entry("Chapter 2", 0, 2)])
    }

    @Test("An entry that goes nowhere the PDF has, or out of it, has no page")
    func noDestination() async {
        let pdf = RawPDF(pages: 2, catalog: "/Outlines 999 0 R", [:], RawPDF.outline([
            ("(Nothing)", ""), ("(Too far)", "/Dest [9 /Fit]"), ("(Before)", "/Dest [-1 /Fit]"), ("(No such name)", "/Dest (nowhere)"),
            ("(Not a page)", "/Dest [2 0 R /Fit]"), ("(Another file)", "/A << /S /GoToR /F (b.pdf) /D [0 /Fit] >>"),
            ("(A script)", "/A << /S /JavaScript /JS (app.alert\\(1\\)) >>"), ("(A program)", "/A << /S /Launch /F (a.exe) >>"), ("(Empty)", "/Dest []"),
        ])).data
        let read = await outline(pdf)
        #expect(read.count == 9 && read.allSatisfy { $0.page == nil })
    }

    @Test("Titles are one line, in any alphabet and either encoding, with nothing that turns the words after them round")
    func titles() async {
        let hebrew = "FEFF" + "שלום 2".utf16.map { String(format: "%04X", $0) }.joined()
        let persian = "FEFF" + "می\u{200C}خواهم".utf16.map { String(format: "%04X", $0) }.joined()
        let turned = "FEFF" + "\u{202E}Turned\u{2028}round".utf16.map { String(format: "%04X", $0) }.joined()
        let pdf = RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], RawPDF.outline([
            ("<\(hebrew)>", ""), ("<\(persian)>", ""), ("<\(turned)>", ""), ("(  Two\\n lines\\t )", ""), ("()", "/Dest [0 /Fit]"),
            ("(\(String(repeating: "a", count: 900)))", ""),
        ])).data
        let read = await outline(pdf).map(\.title)
        #expect(read.dropLast() == ["שלום 2", "می\u{200C}خواهم", "Turned round", "Two lines", ""])
        #expect(read.last?.count == PDFGuide.longestTitle + 1)
    }

    @Test("An outline that loops, by its next or by its first, ends where it comes round")
    func loops() async {
        let next = RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], [
            999: "<< /First 1000 0 R >>", 1000: "<< /Title (A) /Next 1001 0 R >>", 1001: "<< /Title (B) /Next 1000 0 R /First 1000 0 R >>",
        ]).data
        #expect(await outline(next).map(\.title) == ["A", "B"])
        let own = RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], [999: "<< /First 1000 0 R >>", 1000: "<< /Title (A) /First 1000 0 R /Next 1000 0 R >>"]).data
        #expect(await outline(own).map(\.title) == ["A"])
        let root = RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], [999: "<< /First 999 0 R /Title (R) >>"]).data
        #expect(await outline(root).isEmpty)
        let names = RawPDF(pages: 1, catalog: "/Outlines 999 0 R /Names << /Dests 900 0 R >>", [:], [
            999: "<< /First 1000 0 R >>", 1000: "<< /Title (A) /Dest (x) >>", 900: "<< /Kids [900 0 R 900 0 R] >>",
        ]).data
        #expect(await outline(names) == [entry("A", 0, nil)])
    }

    @Test("One absurdly deep is cut at the deepest a person could follow, and one of thousands is read whole up to the most")
    func deepAndLong() async {
        var deep = [999: "<< /First 1000 0 R >>"]
        for step in 0..<5_000 { deep[1000 + step] = "<< /Title (\(step)) /First \(1001 + step) 0 R >>" }
        let read = await outline(RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], deep).data)
        #expect(read.map(\.depth) == Array(0..<PDFGuide.deepestEntry))
        let long = RawPDF.outline((0..<PDFGuide.mostEntries + 50).map { ("(\($0))", "/Dest [\($0 % 3) /Fit]") })
        let start = Date()
        let all = await outline(RawPDF(pages: 3, catalog: "/Outlines 999 0 R", [:], long).data)
        #expect(all.count == PDFGuide.mostEntries && all[7] == entry("7", 0, 1))
        #expect(-start.timeIntervalSinceNow < 10, "twenty thousand entries took \(-start.timeIntervalSinceNow) s")
    }

    @Test("No outline, one that is not a dictionary, a file cut short and one that is no PDF have none")
    func none() async throws {
        #expect(await outline(try Fixture.pdfData(pages: 2)).isEmpty)
        #expect(await outline(RawPDF(pages: 1, catalog: "/Outlines (x)").data).isEmpty)
        #expect(await outline(RawPDF(pages: 1, catalog: "/Outlines 999 0 R", [:], [999: "<< /First (x) >>"]).data).isEmpty)
        #expect(await outline(Data("not a PDF".utf8)).isEmpty)
        let whole = RawPDF(pages: 3, catalog: "/Outlines 999 0 R", [:], RawPDF.outline([("(A)", "/Dest [0 /Fit]"), ("(B)", "")])).data
        for length in stride(from: 0, to: whole.count, by: 40) { _ = await outline(whole.prefix(length)) }
        #expect(await PDFGuide().outline(of: asset) { nil }.isEmpty, "its bytes do not read")
    }

    // MARK: Links

    private func annotated(_ marks: String, page: String = "/MediaBox [0 0 400 600]", catalog: String = "") -> Data {
        RawPDF(pages: 3, catalog: catalog, each: page, [0: "/Annots [\(marks)]"]).data
    }

    private func isNear(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 1e-6 && abs(a.minY - b.minY) < 1e-6 && abs(a.width - b.width) < 1e-6 && abs(a.height - b.height) < 1e-6
    }

    @Test("A web page, an email and a page of the same PDF are links, each where it is with y down")
    func linksAreRead() async throws {
        let read = await links(annotated("""
            << /Subtype /Link /Rect [40 540 140 570] /A << /S /URI /URI (https://example.com/a?b=c) >> >>
            << /Subtype /Link /Rect [40 480 140 510] /A << /S /URI /URI (mailto:ada@example.com) >> >>
            << /Subtype /Link /Rect [40 0 140 30] /Dest [12 0 R /Fit] >>
            << /Subtype /Link /Rect [40 60 140 90] /A << /S /GoTo /D [11 0 R /Fit] >> >>
            """))
        try #require(read.count == 4)
        #expect(read[0].target == WebAddress("https://example.com/a?b=c").map(PageLinkTarget.address))
        #expect(isNear(read[0].areas[0], CGRect(x: 0.1, y: 0.05, width: 0.25, height: 0.05)))
        #expect(read[1].target == WebAddress("mailto:ada@example.com").map(PageLinkTarget.address))
        #expect(read[2].target == .pdf(PDFPlace(asset: asset, page: 2)) && read[3].target == .pdf(PDFPlace(asset: asset, page: 1)))
        #expect(isNear(read[2].areas[0], CGRect(x: 0.1, y: 0.95, width: 0.25, height: 0.05)))
        #expect(await links(annotated(""), page: 1).isEmpty)
    }

    @Test("Nothing that may not be opened is a link", arguments: [
        "/A << /S /URI /URI (javascript:alert\\(1\\)) >>", "/A << /S /URI /URI (file:///etc/hosts) >>", "/A << /S /URI /URI (tel:+15550100) >>",
        "/A << /S /URI /URI (shortcuts://run) >>", "/A << /S /URI /URI (example.com) >>", "/A << /S /URI /URI (https:///nohost) >>",
        "/A << /S /Launch /F (a.exe) >>", "/A << /S /JavaScript /JS (x) >>", "/A << /S /GoToR /F (b.pdf) /D [0 /Fit] >>", "/A << /S /Named /N /NextPage >>",
        "/A << /S /SubmitForm /F (https://example.com) >>", "/Dest [9 /Fit]", "",
    ])
    func refused(goes: String) async {
        #expect(await links(annotated("<< /Subtype /Link /Rect [40 540 140 570] \(goes) >>")).isEmpty)
    }

    @Test("A hidden link, one with no area, one off the page and a mark of another kind are none")
    func noArea() async {
        let goes = "/A << /S /URI /URI (https://example.com) >>"
        #expect(await links(annotated("""
            << /Subtype /Link /F 2 /Rect [40 540 140 570] \(goes) >> << /Subtype /Link /Rect [40 540 40 540] \(goes) >> << /Subtype /Link \(goes) >>
            << /Subtype /Link /Rect [900 540 990 570] \(goes) >> << /Subtype /Text /Rect [40 540 140 570] \(goes) >> (x) 5
            """)).isEmpty)
    }

    @Test("A link broken over two lines is where its words are, when the PDF says, and its box when it says so wrongly")
    func quads() async throws {
        let goes = "/A << /S /URI /URI (https://example.com) >>"
        let read = await links(annotated("""
            << /Subtype /Link /Rect [40 480 360 540] /QuadPoints [200 540 360 540 200 510 360 510 40 510 120 510 40 480 120 480] \(goes) >>
            << /Subtype /Link /Rect [40 300 140 330] /QuadPoints [0 600 400 600 0 0 400 0] \(goes) >>
            """))
        try #require(read.count == 2 && read[0].areas.count == 2)
        #expect(isNear(read[0].areas[0], CGRect(x: 0.5, y: 0.1, width: 0.4, height: 0.05)) && isNear(read[0].areas[1], CGRect(x: 0.1, y: 0.15, width: 0.2, height: 0.05)))
        #expect(read[1].areas.count == 1 && isNear(read[1].areas[0], CGRect(x: 0.1, y: 0.45, width: 0.25, height: 0.05)))
    }

    @Test("On a page the PDF turns and crops, a link is where the page is drawn with it", arguments: [0, 90, 180, 270])
    func turnedAndCropped(rotation: Int) async throws {
        // The crop leaves 200 by 300 of the page, from 100 along and 150 up.
        // The link is its lower left quarter, in the PDF's own space.
        let read = await links(annotated(
            "<< /Subtype /Link /Rect [100 150 200 300] /A << /S /URI /URI (https://example.com) >> >>",
            page: "/MediaBox [0 0 400 600] /CropBox [100 150 300 450] /Rotate \(rotation)"
        ))
        let area = try #require(read.first?.areas.first)
        let corner: CGPoint = switch rotation {
        case 90: CGPoint(x: 0, y: 0)
        case 180: CGPoint(x: 0.5, y: 0)
        case 270: CGPoint(x: 0.5, y: 0.5)
        default: CGPoint(x: 0, y: 0.5)
        }
        #expect(isNear(area, CGRect(origin: corner, size: CGSize(width: 0.5, height: 0.5))), "at \(rotation): \(area)")
    }

    @Test("A place on the page as it is displayed goes back to the PDF's own space")
    func placeGoesBack() throws {
        for rotation in [0, 90, 180, 270] {
            let pdf = RawPDF(pages: 1, each: "/MediaBox [0 0 400 600] /CropBox [100 150 300 450] /Rotate \(rotation)").data
            let page = try #require(PDFSource(data: pdf)?.page(at: 0))
            let own = CGRect(x: 120, y: 200, width: 60, height: 20)
            let shown = try #require(PDFSource.region(of: own, on: page, filling: PageGeometry(width: 1, height: 1)))
            let back = try #require(PDFSource.place(of: CGRect(x: shown.x, y: shown.y, width: shown.width, height: shown.height), on: page))
            #expect(isNear(back, own), "at \(rotation): \(back)")
        }
    }
}

extension Fixture {
    /// Three pages as another program writes them, with an outline, a web
    /// link on the first page and a link from it to the third.
    static func guidePDF() throws -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 600)
        let context = try #require(CGDataConsumer(data: output).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        for page in 0..<3 {
            context.beginPage(mediaBox: &box)
            if page == 0 {
                context.setURL(URL(string: "https://example.com")! as CFURL, for: CGRect(x: 40, y: 540, width: 100, height: 30))
            }
            context.endPage()
        }
        context.closePDF()
        // CoreGraphics takes an outline and writes none. PDFKit writes one
        // for a document it put together itself.
        let read = try #require(PDFDocument(data: output as Data)), document = PDFDocument(), root = PDFOutline()
        for page in 0..<3 { document.insert(try #require(read.page(at: page)), at: page) }
        func add(_ title: String, _ page: Int, under parent: PDFOutline) throws -> PDFOutline {
            let entry = PDFOutline()
            entry.label = title
            entry.destination = PDFDestination(page: try #require(document.page(at: page)), at: CGPoint(x: 0, y: 600))
            parent.insertChild(entry, at: parent.numberOfChildren)
            return entry
        }
        let jump = PDFAnnotation(bounds: CGRect(x: 40, y: 480, width: 100, height: 30), forType: .link, withProperties: nil)
        jump.destination = PDFDestination(page: try #require(document.page(at: 2)), at: CGPoint(x: 0, y: 600))
        document.page(at: 0)?.addAnnotation(jump)
        _ = try add("Section 1.1", 1, under: add("Chapter 1", 0, under: root))
        _ = try add("Chapter 2", 2, under: root)
        document.outlineRoot = root
        return try #require(document.dataRepresentation())
    }
}
