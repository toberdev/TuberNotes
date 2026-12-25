import Foundation
import PDFKit
import SwiftUI
import Testing
import UIKit
import WebKit
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes

/// The system's drawing of a document, which is iPadOS's own and can change
/// with it, on the pages this app makes of it.
@Suite("Word: the system's drawing of a document, on pages", .serialized)
@MainActor
struct WordPrinterTests {
    private typealias Word = WordFixture

    /// `width` by `height`, its left half red and its right half blue.
    private static func picture(_ width: Int = 200, _ height: Int = 100) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: { $0.scale = 1; return $0 }(UIGraphicsImageRendererFormat())).pngData { context in
            for (color, x) in [(UIColor.red, 0), (.blue, width / 2)] {
                color.setFill()
                context.fill(CGRect(x: x, y: 0, width: width / 2, height: height))
            }
        }
    }

    private func data(_ file: Data) async throws -> Data {
        let made = try ExportFile(named: "Pages.pdf")
        try await OfficePrinter.print(.document(try WordDocument(file)), to: made.sink) { _, _ in }
        return try Data(contentsOf: made.url)
    }

    private func print(_ fixture: Word) async throws -> PDFDocument { try #require(PDFDocument(data: try await data(fixture.data))) }

    /// A page's words, each run of spaces and ends of lines one space.
    private func words(_ pdf: PDFDocument, _ page: Int) -> String { (pdf.page(at: page)?.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// Where some words are on their page, from its top left.
    /// The first there are, or the first on the page `number`.
    private func place(_ text: String, in pdf: PDFDocument, on number: Int? = nil) throws -> CGRect {
        let all = pdf.findString(text), only = number.flatMap { pdf.page(at: $0) }
        let found = try #require(all.first { only == nil || $0.pages.first === only }, "\(text) isn't there"), page = try #require(found.pages.first)
        let area = found.bounds(for: page)
        return CGRect(x: area.minX, y: page.bounds(for: .mediaBox).height - area.maxY, width: area.width, height: area.height)
    }

    /// The color of `page` at a point of it, from its top left.
    private func color(_ page: PDFPage?, _ x: Double, _ y: Double) throws -> [Double] {
        let page = try #require(page), box = page.bounds(for: .mediaBox), pixel = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
        defer { pixel.deallocate() }
        let context = CGContext(
            data: pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        context.translateBy(x: -x, y: -(box.height - y))
        page.draw(with: .mediaBox, to: context)
        return (0..<3).map { (Double(pixel[$0]) / 255 * 10).rounded() / 10 }
    }

    private var views: Int {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.reduce(0) { $0 + $1.subviews.filter { $0 is WKWebView }.count }
    }

    private static func filler(_ count: Int, _ sentences: Int = 4) -> [String] {
        (0..<count).map { Word.paragraph("\($0). " + String(repeating: Word.sentence, count: sentences), says: #"<w:spacing w:after="160"/>"#) }
    }

    // MARK: Pages

    @Test("A page ends where the document says, each on the paper of its section, with its words in order")
    func breaks() async throws {
        var fixture = Word(
            Word.paragraph("First", Word.pageBreak, "second"), Word.paragraph("Third", says: "<w:pageBreakBefore/>"), Word.paragraph("still third", says: Word.section()),
            Word.paragraph("Wide", says: Word.section(width: 792, height: 612, margin: 36)), Word.paragraph("goes on")
        )
        fixture.section = Word.section(#"<w:type w:val="continuous"/>"#)
        let data = try await data(fixture.data), pdf = try #require(PDFDocument(data: data))
        #expect((0..<pdf.pageCount).map { words(pdf, $0) } == ["First", "second", "Third still third", "Wide goes on"])
        #expect((0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.bounds(for: .mediaBox).size } == [CGSize(width: 612, height: 792), CGSize(width: 612, height: 792), CGSize(width: 612, height: 792), CGSize(width: 792, height: 612)])
        let first = try place("First", in: pdf), wide = try place("Wide", in: pdf)
        #expect(abs(first.minX - 72) < 1.5 && abs(first.minY - 72) < 4, "\(first)")
        #expect(abs(wide.minX - 36) < 1.5 && abs(wide.minY - 36) < 4, "\(wide)")
        #expect(views == 0, "the page the document was open in is still there")
    }

    @Test("What a page has no room for goes on to the next, every word of it once and none across a margin")
    func flowing() async throws {
        var fixture = Word()
        fixture.body = Self.filler(30)
        let pdf = try await print(fixture)
        #expect(pdf.pageCount == 4)
        let all = (0..<pdf.pageCount).map { words(pdf, $0) }.joined(separator: " ")
        #expect(all == (0..<30).map { "\($0). " + Array(repeating: Word.sentence.trimmingCharacters(in: .whitespaces), count: 4).joined(separator: " ") }.joined(separator: " "))
        for index in 0..<pdf.pageCount {
            let page = try #require(pdf.page(at: index)), whole = try #require(page.selection(for: page.bounds(for: .mediaBox))).bounds(for: page)
            #expect(whole.minX > 71 && whole.maxX < 541 && whole.minY > 70 && whole.maxY < 722, "\(index) \(whole)")
        }
    }

    @Test("Where Word had a page end, one ends, and a page a line longer here is drawn a little smaller and not split")
    func savedBreaks() async throws {
        var fixture = Word(Word.paragraph("Short page"), Word.paragraph(Word.savedBreak, "Word had this on the next"))
        fixture.pageCount = 2
        let short = try await print(fixture)
        #expect((0..<short.pageCount).map { words(short, $0) } == ["Short page", "Word had this on the next"])

        // Twelve of these are a page and a bit.
        fixture.body = Self.filler(12) + [Word.paragraph(Word.savedBreak, "Next page")]
        let full = try await print(fixture)
        #expect(full.pageCount == 2 && words(full, 1) == "Next page" && words(full, 0).hasPrefix("0. ") && words(full, 0).contains("11. "))

        // Without Word's word for it, they are two.
        fixture.body = Self.filler(12) + [Word.paragraph("After")]
        fixture.pageCount = nil
        let free = try await print(fixture)
        #expect(free.pageCount == 2 && words(free, 1).hasSuffix("After") && words(free, 1) != "After")
        let small = try place("0. Potatoes grow", in: full).width / place("0. Potatoes grow", in: free).width
        #expect(small > WordPage.leastScale - 0.01 && small < 0.99, "\(small)")
    }

    @Test("Every page has its header and its footer, the first and the even ones their own, with its own number and how many there are")
    func headers() async throws {
        var fixture = Word()
        fixture.body = Self.filler(30)
        fixture.section = Word.section(
            #"<w:headerReference w:type="default" r:id="h1"/><w:headerReference w:type="first" r:id="h2"/><w:headerReference w:type="even" r:id="h3"/><w:footerReference w:type="default" r:id="f1"/>"#,
            after: "<w:titlePg/>"
        )
        fixture.settings = "<w:evenAndOddHeaders/>"
        fixture.relations = [("h1", "header", "header1.xml", false), ("h2", "header", "header2.xml", false), ("h3", "header", "header3.xml", false), ("f1", "footer", "footer1.xml", false)]
        for (index, name) in ["Odd head", "First head", "Even head"].enumerated() { fixture.parts["word/header\(index + 1).xml"] = Word.part("w:hdr", Word.paragraph(name)) }
        fixture.parts["word/footer1.xml"] = Word.part("w:ftr", Word.paragraph("Page ", Word.field("PAGE", "77"), " of ", Word.field("NUMPAGES", "88"), says: #"<w:jc w:val="center"/>"#))
        let pdf = try await print(fixture), heads = ["First head", "Even head", "Odd head", "Even head"]
        #expect(pdf.pageCount == 4)
        for index in 0..<pdf.pageCount {
            let text = words(pdf, index)
            #expect(["First head", "Even head", "Odd head"].filter(text.contains) == [heads[index]], "page \(index + 1)")
            #expect(text.contains("Page \(index + 1) of 4") == (index == 2), "only the ones that have that footer")
        }
        let head = try place("First head", in: pdf), foot = try place("Page 3 of 4", in: pdf)
        #expect(head.minY > 30 && head.maxY < 60 && foot.maxY > 730 && foot.maxY < 760 && abs(foot.midX - 306) < 3, "\(head) \(foot)")
    }

    @Test("Columns are filled one after another, and what comes after them is under both")
    func columns() async throws {
        var fixture = Word(Word.paragraph("Title", says: Word.section()))
        fixture.body += Self.filler(6, 1) + [Word.paragraph("end", says: Word.section(#"<w:type w:val="continuous"/>"#, columns: 2)), Word.paragraph("Under both")]
        fixture.section = Word.section(#"<w:type w:val="continuous"/>"#)
        let pdf = try await print(fixture)
        #expect(pdf.pageCount == 1)
        let first = try place("0. Potatoes", in: pdf), last = try place("5. Potatoes", in: pdf), under = try place("Under both", in: pdf)
        #expect(abs(first.minX - 72) < 2 && last.minX > 320 && under.minX < 80 && under.minY > last.maxY, "\(first) \(last) \(under)")
    }

    @Test("Footnotes are at the foot of the page their number is on")
    func notes() async throws {
        var fixture = Word()
        fixture.body = Self.filler(14)
        for (index, id) in [(0, 1), (12, 2)] { fixture.body[index] = Word.paragraph("Here", #"<w:r><w:rPr><w:vertAlign w:val="superscript"/></w:rPr><w:footnoteReference w:id="\#(id)"/></w:r>"#) }
        fixture.relations = [("n1", "footnotes", "footnotes.xml", false)]
        fixture.parts["word/footnotes.xml"] = Word.part("w:footnotes", (1...2).map { #"<w:footnote w:id="\#($0)">\#(Word.paragraph("<w:r><w:footnoteRef/></w:r>", " Note number \($0)"))</w:footnote>"# }.joined())
        let pdf = try await print(fixture)
        #expect(pdf.pageCount == 2 && words(pdf, 0).hasSuffix("1 Note number 1") && words(pdf, 1).hasSuffix("2 Note number 2"))
        #expect(try place("Note number 1", in: pdf).maxY > 700)
    }

    // MARK: What is on them

    @Test("A table keeps its columns, goes on over a page between its rows and has its head on both")
    func tables() async throws {
        let head = Word.row(Word.cell("Name", width: 100), Word.cell("What it is", width: 300), says: "<w:tblHeader/>")
        let rows = (0..<40).map { Word.row(Word.cell("row\($0)x", width: 100), Word.cell("line one", "line two", width: 300)) }
        let down = Word.table([
            Word.row(Word.cell("both rows", says: #"<w:vMerge w:val="restart"/><w:shd w:val="clear" w:fill="FFFF00"/>"#), Word.cell("above")), Word.row(Word.cell("", says: "<w:vMerge/>"), Word.cell("below")),
        ], columns: [100, 100], says: #"<w:jc w:val="center"/>"#)
        var fixture = Word(Word.table([head] + rows, columns: [100, 300]))
        fixture.body += [Word.paragraph("between", says: "<w:pageBreakBefore/>"), down]
        let pdf = try await print(fixture)
        #expect(pdf.pageCount == 3)
        // Its words are read out a column at a time.
        for page in 0..<2 { #expect(try place("Name", in: pdf, on: page).maxY < 90 && place("What it is", in: pdf, on: page).minX > 172) }
        let all = (0..<2).flatMap { words(pdf, $0).split(separator: " ") }
        #expect(all.filter { $0.hasPrefix("row") } == (0..<40).map { "row\($0)x" } && all.count { $0 == "two" } == 40)
        for index in 0..<40 {
            let row = try place("row\(index)x", in: pdf)
            #expect(row.minY >= 72 && row.maxY < 720 && row.maxX < 172, "\(index): \(row)")
        }
        let merged = try place("both rows", in: pdf), second = try place("below", in: pdf), page = pdf.page(at: 2)
        #expect(abs(merged.minX - 212) < 3 && abs(second.minX - 312) < 3, "\(merged) \(second)")
        #expect(try color(page, 230, second.midY) == [1, 1, 0], "the cell goes down over the second row")
    }

    @Test("Pictures stand where they lie on the page, cut and turned as in Word, and words go round one that they go round")
    func pictures() async throws {
        var fixture = Word(
            Word.paragraph(Word.anchored(Word.picture("p1", 200, 100), 200, 100, x: 268, y: 0, wrap: "Square"), String(repeating: Word.sentence, count: 4)),
            Word.paragraph(Word.anchored(Word.picture("p1", 200, 100, turned: #" rot="5400000""#), 200, 100, x: 100, y: 400, across: "page", down: "page"), "turned"),
            Word.paragraph(Word.anchored(Word.picture("p1", 100, 100, crop: #"<a:srcRect r="50000"/>"#), 100, 100, x: 400, y: 400, across: "page", down: "page"), "cut"),
            Word.paragraph(Word.inline(Word.picture("p1", 100, 50, turned: #" flipH="1""#), 100, 50)),
            Word.paragraph(Word.anchored(Word.shape(150, 60, Word.paragraph("In a box"), fill: "FFFF00"), 150, 60, x: 300, y: 600, across: "page", down: "page", isShape: true), "beside")
        )
        fixture.relations = [("p1", "image", "media/a.png", false)]
        fixture.parts["word/media/a.png"] = Self.picture()
        let pdf = try await print(fixture), page = pdf.page(at: 0)
        #expect(pdf.pageCount == 1)
        #expect(try color(page, 350, 120) == [1, 0, 0] && color(page, 530, 120) == [0, 0, 1], "beside the words")
        let first = try #require(page?.selection(for: CGRect(x: 72, y: 792 - 170, width: 468, height: 90))).bounds(for: page!)
        #expect(first.maxX < 345, "the words go round it: \(first)")
        #expect(try color(page, 200, 370) == [1, 0, 0] && color(page, 200, 530) == [0, 0, 1] && color(page, 110, 450) == [1, 1, 1], "on its side")
        #expect(try color(page, 410, 450) == [1, 0, 0] && color(page, 490, 450) == [1, 0, 0], "its right half is cut off")
        let box = try place("In a box", in: pdf)
        #expect(try color(page, 440, 650) == [1, 1, 0] && abs(box.minX - 307) < 3 && box.minY > 600 && box.maxY < 625, "\(box)")
    }

    @Test("A formula is drawn as the app sets one, at its place in the line, and found by its words")
    func formulas() async throws {
        let letter = { (words: String) in "<m:r><m:t>\(words)</m:t></m:r>" }
        let fraction = "<m:oMath><m:f><m:num>\(letter("a+b"))</m:num><m:den>\(letter("2"))</m:den></m:f></m:oMath>"
        let pdf = try await print(Word(Word.paragraph("before ", fraction, " after"), Word.paragraph("<m:oMathPara>\(fraction)</m:oMathPara>")))
        let before = try place("before", in: pdf), after = try place("after", in: pdf)
        #expect(after.minX - before.maxX > 10 && after.minX - before.maxX < 40 && abs(before.midY - after.midY) < 1, "\(before) \(after)")
        #expect(words(pdf, 0).contains("a+b") || words(pdf, 0).contains("a + b"), "\(words(pdf, 0))")
        // The line of the fraction in the line: some of it is ink.
        let middle = before.midY, row = stride(from: before.maxX + 2, to: after.minX - 2, by: 0.5)
        var isInk = false
        for x in row { for y in stride(from: middle - 8, to: middle + 8, by: 0.5) where try color(pdf.page(at: 0), x, y)[0] < 0.5 { isInk = true } }
        #expect(isInk)
    }

    @Test("What is written from right to left starts at the right, and so do its tables' columns")
    func rightToLeft() async throws {
        var fixture = Word()
        let hebrew = "<w:rPr><w:rtl/></w:rPr>"
        fixture.body = [
            Word.paragraph("<w:r>\(hebrew)<w:t>\u{5EA}\u{5E4}\u{5D5}\u{5D7}</w:t></w:r>", says: "<w:bidi/>"),
            Word.paragraph(Word.run("Edge"), says: "<w:bidi/><w:jc w:val=\"right\"/>"),
            Word.table([Word.row(Word.cell(Word.paragraph(Word.run("First"))), Word.cell(Word.paragraph(Word.run("Second"))))], columns: [100, 100], says: "<w:bidiVisual/>"),
            Word.paragraph(Word.run("Plain")),
        ]
        let pdf = try await print(fixture)
        let potato = try place("\u{5EA}\u{5E4}\u{5D5}\u{5D7}", in: pdf), first = try place("First", in: pdf), second = try place("Second", in: pdf)
        #expect(abs(potato.maxX - 540) < 3, "\(potato)")
        // Its right is the way it goes on to.
        #expect(try abs(place("Edge", in: pdf).minX - 72) < 3 && abs(place("Plain", in: pdf).minX - 72) < 3)
        #expect(first.minX > second.minX + 90 && first.minX > 430 && first.maxX < 541, "\(first) \(second)")
    }

    @Test("A link opens its address, and one in the document goes to the page its place is on now")
    func links() async throws {
        var fixture = Word(
            Word.paragraph(#"<w:hyperlink r:id="l1">\#(Word.run("the web"))</w:hyperlink>"#), Word.paragraph(#"<w:hyperlink w:anchor="Chapter">\#(Word.run("the chapter"))</w:hyperlink>"#),
            Word.paragraph(#"<w:hyperlink w:anchor="Nowhere">\#(Word.run("nowhere"))</w:hyperlink>"#, says: ""), Word.paragraph("page two", says: "<w:pageBreakBefore/>"),
            Word.paragraph(#"<w:bookmarkStart w:id="1" w:name="Chapter"/>"#, "Chapter", #"<w:bookmarkEnd w:id="1"/>"#, says: "<w:pageBreakBefore/>")
        )
        fixture.relations = [("l1", "hyperlink", "https://example.com/potato", true)]
        let pdf = try await data(fixture.data), asset = AssetRef(id: AssetID(), format: .pdf), links = await PDFGuide().links(of: asset, on: [0, 1, 2]) { pdf }
        let targets = links[PDFPlace(asset: asset, page: 0)]?.map(\.target) ?? []
        let address = try #require(WebAddress("https://example.com/potato"))
        #expect(targets.count == 2 && Set(targets) == [.address(address), .pdf(PDFPlace(asset: asset, page: 2))], "\(targets)")
    }

    @Test("Words fill the lines they do in Word, in the document's own font or one as wide and as high")
    func fonts() async throws {
        for (name, family, width, line) in [("Arial", "Arial", 1.0, 1.15), ("Calibri", "Arial", 0.92, 1.22), ("Cambria", "Times New Roman", 1.06, 1.17), ("Georgia", "Georgia", 1.0, 1.136)] {
            // Ten lines apart, since each is put on a whole point.
            var fixture = Word()
            fixture.body = [Word.paragraph("Potatoes grow")] + Array(repeating: Word.paragraph("x"), count: 9) + [Word.paragraph("under the ground")]
            fixture.fonts = name
            let pdf = try await print(fixture), font = try #require(pdf.page(at: 0)?.attributedString?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            #expect(font.familyName == family, "\(name) came out in \(font.fontName)")
            let plain = NSAttributedString(string: "Potatoes grow", attributes: [.font: try #require(UIFont(name: font.fontName, size: 11))]).size().width
            let first = try place("Potatoes grow", in: pdf), next = try place("under the ground", in: pdf)
            #expect(abs(first.width / plain - width) < 0.04, "\(name): \(first.width / plain)")
            // Before iPadOS 27 the system has every line a whole point high.
            let slack = if #available(iOS 27.0, *) { 0.03 } else { 1 / 11.0 }
            #expect(abs((next.maxY - first.maxY) / 110 - line) < slack, "\(name): \((next.maxY - first.maxY) / 110)")
        }
    }

    @Test("Rich text and a document of the old kind come in on their own paper, with their words")
    func otherKinds() async throws {
        let text = NSMutableAttributedString(string: "Potatoes grow under the ground.\nThey are lifted in the autumn.", attributes: [.font: UIFont(name: "Helvetica", size: 12)!])
        let range = NSRange(location: 0, length: text.length), paper: [NSAttributedString.DocumentAttributeKey: Any] = [.paperSize: CGSize(width: 595, height: 842)]
        let rich = try text.data(from: range, documentAttributes: paper.merging([.documentType: NSAttributedString.DocumentType.rtf]) { $1 })
        let pdf = try #require(PDFDocument(data: try await data(rich)))
        #expect(pdf.pageCount == 1 && words(pdf, 0) == "Potatoes grow under the ground. They are lifted in the autumn.")
        #expect(pdf.page(at: 0)?.bounds(for: .mediaBox).width == 595)
        let size = (pdf.page(at: 0)?.attributedString?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize ?? 0
        #expect(abs(size - 12) < 0.3, "\(size)")

        let broken = Data(#"{\rtf1\ansi\paperw12240\paperh15840 {\fonttbl\f0 Helvetica;}\f0\fs24 one\page two\par\pard\pagebb three \u8217 ' four\par}"#.utf8), two = try #require(PDFDocument(data: try await data(broken)))
        #expect((0..<two.pageCount).map { words(two, $0) } == ["one", "two", "three \u{2019} four"])
    }

    // MARK: What doesn't come in

    @Test("One the system can't read stops the import, and so does a stop, and paper no page can be is refused before anything is opened")
    func faults() async throws {
        var fixture = Word(Word.paragraph("one"))
        for size in [(20, 792), (612, 200_000)] {
            fixture.section = Word.section(width: size.0, height: size.1, margin: 0)
            await #expect(throws: OfficePrinter.Fault.size(.word)) { _ = try await print(fixture) }
        }
        #expect(views == 0)
        // An old document's names, with nothing in it.
        let old = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 504) + "WordDocument".data(using: .utf16LittleEndian)! + Data(count: 5000)
        await #expect(throws: OfficePrinter.Fault.unreadable(.word)) { _ = try await data(old) }

        fixture = Word()
        fixture.body = Self.filler(60)
        let file = OfficeFile.document(try WordDocument(fixture.data)), made = try ExportFile(named: "Pages.pdf")
        var drawn: [Int] = [], stopped: Task<Void, any Error>?
        stopped = Task { @MainActor in
            try await OfficePrinter.print(file, to: made.sink) { done, count in
                drawn.append(done)
                #expect(count > 5 && views == 1)
                if done == 1 { stopped?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await stopped?.value }
        #expect(drawn == [0, 1] && views == 0)
    }

    /// Everything that can be in one, put together any way at all: every page
    /// is one a page can be, and no word is on two or on none.
    @Test("A document put together at random comes out whole, or is refused")
    func anything() async throws {
        var random = SplitDice(seed: 9)
        for round in 0..<12 {
            var count = 0
            let columns = Int.random(in: 1..<4, using: &random), isHalved = Bool.random(using: &random)
            // No wider than a column is, since what is off the paper is not drawn.
            let room = columns > 1 || isHalved ? 120 : 400
            func word() -> String {
                count += 1
                return "w\(count)x"
            }
            func paragraph(_ depth: Int) -> String {
                var inside: [String] = []
                for _ in 0..<Int.random(in: 0..<5, using: &random) {
                    switch Int.random(in: 0..<14, using: &random) {
                    case 0: inside.append(Word.pageBreak)
                    case 1: inside.append(Word.savedBreak)
                    case 2: inside.append(Word.tab)
                    case 3: inside.append(#"<w:r><w:br w:type="column"/></w:r>"#)
                    case 4: inside.append(Word.inline(Word.picture("p1", 80, 40, turned: #" rot="2700000""#), 80, 40))
                    case 5 where depth == 0:
                        inside.append(Word.anchored(Word.shape(90, 40, Word.paragraph(word()), fill: "FFFF00"), 90, 40, x: Double(Int.random(in: -30..<40, using: &random)), y: 5, wrap: ["None", "Square", "TopAndBottom"].randomElement(using: &random)!, isShape: true))
                    default: inside.append(Word.run((0..<Int.random(in: 1..<60, using: &random)).map { _ in word() }.joined(separator: " ") + " "))
                    }
                }
                let says = ["", "", "<w:keepNext/>", "<w:keepLines/>", "<w:pageBreakBefore/>", #"<w:jc w:val="both"/>"#, #"<w:ind w:left="720" w:hanging="360"/>"#, #"<w:spacing w:before="200" w:after="200" w:line="400" w:lineRule="exact"/>"#]
                return "<w:p><w:pPr>\(says.randomElement(using: &random)!)</w:pPr>\(inside.joined())</w:p>"
            }
            func table(_ depth: Int) -> String {
                let wide = depth > 0 ? 90 : room, columns = wide < 200 ? 1 : Int.random(in: 1..<4, using: &random), rows = (0..<Int.random(in: 1..<25, using: &random)).map { row in
                    "<w:tr>" + (0..<columns).map { column in
                        let merge = column == 0 ? ["", #"<w:vMerge w:val="restart"/>"#, "<w:vMerge/>"].randomElement(using: &random)! : ""
                        let inner = depth < 1 && Int.random(in: 0..<20, using: &random) == 0 ? table(depth + 1) : ""
                        // What is in a cell that goes on from the one above it is not shown.
                        return "<w:tc><w:tcPr>\(merge)</w:tcPr>\(merge == "<w:vMerge/>" ? "<w:p/>" : inner + paragraph(1))</w:tc>"
                    }.joined() + "</w:tr>"
                }
                return Word.table(rows, columns: Array(repeating: wide / columns, count: columns))
            }
            var fixture = Word()
            fixture.body = (0..<14).map { _ in Int.random(in: 0..<4, using: &random) == 0 ? table(0) : paragraph(0) } + [Word.paragraph(word())]
            if isHalved { fixture.body.insert(Word.paragraph("", says: Word.section(columns: 2)), at: 7) }
            fixture.section = Word.section(margin: [36, 72].randomElement(using: &random)!, columns: columns)
            fixture.pageCount = [nil, 1, 5, 40].randomElement(using: &random)!
            fixture.relations = [("p1", "image", "media/a.png", false)]
            fixture.parts["word/media/a.png"] = Self.picture()
            let pdf = try await print(fixture)
            // By their letters, since a page can end inside a word that is wider
            // than its cell.
            let drawn = (0..<pdf.pageCount).flatMap { words(pdf, $0).filter { $0 != " " } }, all = String(drawn)
            // Some of the words made are in no cell.
            let written = fixture.body.joined().matches(of: /w\d+x/).map { String($0.output) }, lost = written.filter { !all.contains($0) }
            let isWhole = drawn.sorted() == written.joined().sorted()
            #expect(isWhole, "round \(round): \(drawn.count) letters of \(written.joined().count), on \(pdf.pageCount) pages, without \(lost.prefix(8))")
            #expect((0..<pdf.pageCount).allSatisfy { pdf.page(at: $0)?.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792) })
        }
    }

    private struct SplitDice: RandomNumberGenerator {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed &+= 0x9E37_79B9_7F4A_7C15
            var value = seed
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }
}

@Suite("Word: bringing a document in", .serialized)
@MainActor
struct WordImportTests {
    private func write(_ data: Data, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "word-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    private func document(_ pages: Int) -> Data {
        var fixture = WordFixture()
        fixture.body = (0..<pages).map { WordFixture.paragraph("page \($0)", says: $0 == 0 ? "" : "<w:pageBreakBefore/>") }
        return fixture.data
    }

    private func finished(_ workspace: Workspace) async throws {
        for _ in 0..<600 where workspace.importing != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(workspace.importing == nil)
    }

    private func names(_ workspace: Workspace) async throws -> [String] { try await workspace.library.store.list(folder: "").map(\.name) }

    /// The library is the test host's own, so what is made is thrown away.
    private func clear(_ workspace: Workspace, _ name: String) async throws {
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        for item in try await workspace.library.store.list(folder: "") where item.name.hasPrefix(name) {
            try await workspace.library.store.deletePermanently(try await workspace.library.trash(at: item.relativePath))
        }
    }

    @Test("A document opens as a notebook of its pages, named for the file, and goes into an open one where it is asked for")
    func importsAndOpens() async throws {
        let workspace = Workspace(), name = "Soil \(UUID().uuidString.prefix(6))"
        workspace.open(file: try write(document(3), named: "\(name).DOCX"))
        #expect(workspace.importing?.name == name)
        try await finished(workspace)
        let editor = try #require(workspace.activeTab?.editor)
        #expect(workspace.banner == nil && workspace.activeTab?.name == name && editor.notebook.index.pages.map { [$0.width, $0.height] } == Array(repeating: [612, 792], count: 3))

        let last = try #require(editor.notebook.index.pages.last?.id)
        workspace.importOffice(try write(document(2), named: "More.docm"), into: editor, at: .before(last))
        try await finished(workspace)
        #expect(editor.notebook.index.pages.count == 5 && editor.notebook.index.pages.last?.id == last)

        // Read only takes none, not even what was asked for before it was.
        let index = editor.notebook.index, refused = "More wasn't added. The notebook is read only."
        workspace.importOffice(try write(document(30), named: "More.docx"), into: editor)
        for _ in 0..<600 where (workspace.importing?.fraction ?? 0) < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
        editor.setReading(true)
        try await finished(workspace)
        #expect(workspace.banner == refused && editor.notebook.index == index)
        workspace.banner = nil
        workspace.importOffice(try write(document(1), named: "More.docx"), into: editor)
        #expect(workspace.importing == nil && workspace.banner == refused)
        try await clear(workspace, name)
    }

    @Test("One that is stopped, or isn't a document, leaves no notebook, and a refusal says why in Word's words")
    func leavesNothing() async throws {
        let workspace = Workspace(), name = "Stopped \(UUID().uuidString.prefix(6))", before = try await names(workspace)
        workspace.importNotebook(try write(document(60), named: "\(name).docx"))
        for _ in 0..<600 where (workspace.importing?.fraction ?? 0) < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(workspace.importing != nil)
        workspace.stopImporting()
        try await finished(workspace)
        #expect(workspace.banner == nil && workspace.tabs.isEmpty)
        for (data, file, words) in [
            (Data([0x89, 0x50, 0x4E, 0x47]) + Data(count: 100), "Photo.docx", "Photo couldn't be imported. It isn't a Word file."),
            (document(0), "Empty.dotx", "Empty couldn't be imported. There's nothing in it."),
            (document(2).dropLast(30), "Cut.docx", "Cut couldn't be imported. The file is damaged. Save it again in Word, then import it."),
        ] {
            workspace.importNotebook(try write(data, named: file))
            try await finished(workspace)
            #expect(workspace.banner == words)
        }
        #expect(try await names(workspace) == before && workspace.tabs.isEmpty)
        #expect(Workspace.words(on: OfficeFault(.locked, .word), importing: "Soil") == "Soil couldn't be imported. It has a password. Remove the password in Word, then import it again.")
        #expect(Workspace.words(on: OfficeFault(.tooBig, .word), importing: "Soil") == "Soil couldn't be imported. It's too big. Split it in Word, then import each part.")
        #expect(Workspace.words(on: OfficePrinter.Fault.unreadable(.word), importing: "Soil") == "Soil couldn't be imported. This iPad can't draw it. Save it as a PDF in Word, then import that.")
        #expect(Workspace.words(on: OfficePrinter.Fault.size(.word), importing: "Soil") == "Soil couldn't be imported. Its pages are too small or too big. Change the paper size in Word, then import it again.")
    }

    @Test("Add page's row and Insert's say all of what can be picked, in the width of the menu and in 44 points or more", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5])
    func rows(_ text: DynamicTypeSize) {
        let inner = NewMenu.width - 2 * NewMenu.padding - 2 * LibraryTrayMetrics.inset
        // A narrow window has the popover's margins on either side of it.
        for width in [inner, 320 - 2 * NewMenu.padding - 2 * LibraryTrayMetrics.inset] {
            func size(_ title: String) -> CGSize { OrganizeFitTests.size(of: LibraryTrayButton(title: title, icon: .importFile) {}, width: width, text: text) }
            let row = size("Import PDF, Word or PowerPoint"), line = size("Import")
            #expect(row.width <= width + 0.5 && row.height >= 44, "\(row) in \(width)")
            // Text that doesn't fit goes on to more lines and is not cut.
            #expect(text != .large || width != inner || row.height == line.height, "one line at the usual size")
        }
        #expect(InsertRow.pdf.title == "PDF, Word or PowerPoint")
    }

    #if DEBUG
    @Test("A shot can open files as another app does")
    func hook() {
        #expect(LaunchScene(["-TNImport", "/a/Soil.docx"]).importing == ["/a/Soil.docx"])
        #expect(LaunchScene(["-TNImport", "/a/Soil.docx:/a/Cells.pdf"]).importing == ["/a/Soil.docx", "/a/Cells.pdf"])
        #expect(LaunchScene(["-TNSeed"]).importing.isEmpty && LaunchScene(["-TNImport"]).importing.isEmpty)
        #expect(!LaunchScene(["-TNImport", "/a/Soil.docx"]).opensEditor)
    }
    #endif
}
