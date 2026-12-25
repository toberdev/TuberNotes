import Foundation
import PDFKit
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

/// The system's drawing of a deck, which is iPadOS's own and can change with
/// it: these say what the app counts on.
@Suite("PowerPoint: the system's drawing of a deck", .serialized)
@MainActor
struct SlidePrinterTests {
    private typealias Deck = DeckFixture

    /// `width` by `height`, its left half red and its right half blue.
    private static func picture(_ width: Int = 200, _ height: Int = 100) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: { $0.scale = 1; return $0 }(UIGraphicsImageRendererFormat())).pngData { context in
            for (color, x) in [(UIColor.red, 0), (.blue, width / 2)] {
                color.setFill()
                context.fill(CGRect(x: x, y: 0, width: width / 2, height: height))
            }
        }
    }

    private static func words(_ text: String, isHidden: Bool = false) -> Deck.Slide {
        Deck.Slide(Deck.box(Deck.run(text), at: Deck.place(40, 40, 400, 60)), isHidden: isHidden)
    }

    private func print(_ fixture: Deck) async throws -> Data {
        let file = try ExportFile(named: "Pages.pdf")
        try await OfficePrinter.print(.deck(try SlideDeck(fixture.data)), to: file.sink) { _, _ in }
        return try Data(contentsOf: file.url)
    }

    /// The color of `page` at a point of it, from its top left.
    private func color(_ page: PDFPage, _ x: Double, _ y: Double) -> [Double] {
        let box = page.bounds(for: .mediaBox), pixel = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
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

    // MARK: What comes out

    @Test("A page a slide, at the slide's size and in its order, with its words, its picture, its background and its links")
    func pages() async throws {
        var first = Self.words("Cells and tissues"), last = Deck.Slide(
            Deck.box(Deck.run("the web", inside: #"<a:hlinkClick r:id="rId5"/>"#), at: Deck.place(40, 40, 300, 60)),
            Deck.box(Deck.run("the start", inside: #"<a:hlinkClick r:id="rId6" action="ppaction://hlinksldjump"/>"#), at: Deck.place(40, 140, 300, 60))
        )
        first.relations = [("rId5", "image", "../media/a.png", false)]
        first.shapes.append(Deck.picture("rId5", at: Deck.place(400, 200, 200, 100)))
        first.background = #"<p:bg><p:bgPr><a:solidFill><a:srgbClr val="00FF00"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>"#
        last.relations = [("rId5", "hyperlink", "https://example.com/cells", true), ("rId6", "slide", "slide3.xml", false)]
        var fixture = Deck(first, Self.words("nobody sees this", isHidden: true), last)
        fixture.size = (720, 540)
        fixture.parts["ppt/media/a.png"] = Self.picture()
        let data = try await print(fixture), pdf = try #require(PDFDocument(data: data))
        #expect(pdf.pageCount == 2)
        let pages = (0..<pdf.pageCount).compactMap(pdf.page)
        #expect(pages.map { $0.bounds(for: .mediaBox).size } == [CGSize(width: 720, height: 540), CGSize(width: 720, height: 540)])
        #expect(pages[0].string?.trimmingCharacters(in: .whitespacesAndNewlines) == "Cells and tissues")
        #expect(pages[1].string?.contains("the web") == true && pages[1].string?.contains("the start") == true)
        #expect(color(pages[0], 10, 530) == [0, 1, 0], "the background")
        #expect(color(pages[0], 420, 250) == [1, 0, 0] && color(pages[0], 580, 250) == [0, 0, 1], "the picture")
        #expect(color(pages[1], 10, 530) == [1, 1, 1])
        let asset = AssetRef(id: AssetID(), format: .pdf), links = await PDFGuide().links(of: asset, on: [0, 1]) { data }
        let targets = links[PDFPlace(asset: asset, page: 1)]?.map(\.target) ?? []
        #expect(Set(targets) == [.address(try #require(WebAddress("https://example.com/cells"))), .pdf(PDFPlace(asset: asset, page: 0))])
        #expect(views == 0, "the page the deck was open in is still there")
    }

    @Test("Portrait and odd sizes keep their shape, and slides no page can be are refused")
    func sizes() async throws {
        for (size, expected) in [((540.0, 960.0), CGSize(width: 540, height: 960)), ((733.4, 411.9), CGSize(width: 733, height: 411))] {
            var fixture = Deck(Self.words("one"))
            fixture.size = size
            let page = try #require(try await PDFDocument(data: print(fixture))?.page(at: 0))
            #expect(page.bounds(for: .mediaBox).size == expected)
        }
        var fixture = Deck(Self.words("one"))
        fixture.size = (72, 72)
        await #expect(throws: OfficePrinter.Fault.size(.powerPoint)) { try await print(fixture) }
    }

    @Test("Pictures and words stand as they do in PowerPoint: turned, flipped, raised and shrunk to fit")
    func standing() async throws {
        var slide = Deck.Slide(
            // Two hundred by a hundred about its middle, on its side: red is at the top.
            Deck.picture("rId5", at: Deck.place(100, 200, 200, 100, #" rot="5400000""#)),
            Deck.picture("rId5", at: Deck.place(400, 200, 200, 100, #" flipH="1""#)),
            Deck.box(Deck.run("H"), Deck.run("2", #" baseline="-25000""#), at: Deck.place(40, 20, 100, 50)),
            Deck.box(Deck.run("plain"), at: Deck.place(200, 20, 100, 50)),
            Deck.box(Deck.run("small"), at: Deck.place(400, 20, 100, 50), body: #"<a:bodyPr><a:normAutofit fontScale="50000"/></a:bodyPr>"#),
            Deck.box(Deck.run("upward"), at: Deck.place(700, 100, 60, 300), body: #"<a:bodyPr vert="vert270"/>"#)
        )
        slide.relations = [("rId5", "image", "../media/a.png", false)]
        var fixture = Deck(slide)
        fixture.parts["ppt/media/a.png"] = Self.picture()
        let pdf = try #require(try await PDFDocument(data: print(fixture))), page = try #require(pdf.page(at: 0))
        #expect(color(page, 200, 170) == [1, 0, 0] && color(page, 200, 330) == [0, 0, 1], "turned")
        #expect(color(page, 120, 250) == [1, 1, 1] && color(page, 280, 250) == [1, 1, 1], "still lying down")
        #expect(color(page, 420, 250) == [0, 0, 1] && color(page, 580, 250) == [1, 0, 0], "flipped")
        /// The ink of one letter of a word.
        func ink(_ letter: Int, of word: String) throws -> CGRect {
            let text = try #require(page.string), start = try #require(text.range(of: word)).lowerBound
            return page.characterBounds(at: text.utf16.distance(from: text.startIndex, to: start) + letter)
        }
        // Two l's, an H with its 2, and a word that goes up the page.
        let plain = try ink(1, of: "plain"), small = try ink(3, of: "small")
        #expect(abs(small.height / plain.height - 0.5) < 0.05, "\(small) \(plain)")
        let whole = try ink(0, of: "H"), lowered = try ink(0, of: "2")
        #expect(lowered.height < whole.height * 0.8 && lowered.minY < whole.minY - 2, "\(lowered) \(whole)")
        let upward = try #require(pdf.findString("upward").first).bounds(for: page)
        #expect(upward.height > upward.width * 2, "\(upward)")
        #expect(page.string?.contains(SlideMarkup.open) == false)
    }

    @Test("Words with mathematical letters come out, where the system alone gives no slide")
    func mathLetters() async throws {
        let pdf = try #require(try await PDFDocument(data: print(Deck(Self.words("one"), Self.words("TNF-\u{1D6FC} and \u{1D404}"), Self.words("three")))))
        #expect(pdf.pageCount == 3 && pdf.page(at: 1)?.string?.contains("TNF-α and E") == true)
    }

    @Test("Every picture is on its page, however many slides there are")
    func everyPicture() async throws {
        var fixture = Deck()
        for index in 0..<40 {
            var slide = Self.words("\(index)")
            slide.relations = [("rId5", "image", "../media/\(index).png", false)]
            slide.shapes.append(Deck.picture("rId5", at: Deck.place(400, 200, 200, 100)))
            fixture.slides.append(slide)
            fixture.parts["ppt/media/\(index).png"] = Self.picture(1200 + 2 * index, 900)
        }
        let pdf = try #require(try await PDFDocument(data: print(fixture)))
        #expect(pdf.pageCount == 40)
        for index in 0..<pdf.pageCount { #expect(color(try #require(pdf.page(at: index)), 420, 250) == [1, 0, 0], "slide \(index + 1)") }
    }

    /// A font a person added is registered with this app, and the page is
    /// drawn by another process.
    @Test("Words are in the deck's font when the iPad has it, and never in Times when it hasn't, one added to the app alone included")
    func missingFonts() async throws {
        let added = "Added \(UUID().uuidString.prefix(6))", file = FileManager.default.temporaryDirectory.appending(path: "\(added).ttf")
        try MadeFont(family: added).data.write(to: file)
        #expect(CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil))
        defer { CTFontManagerUnregisterFontsForURL(file as CFURL, .process, nil) }
        let asked = [("Georgia", "Georgia"), ("Helvetica Neue", "Helvetica Neue"), ("Courier New", "Courier New"), ("Times New Roman", "Times New Roman"),
                     ("Calibri", "Arial"), ("Helvetica Neue Medium", "Helvetica Neue"), ("Consolas", "Menlo"), ("Cambria", "Times New Roman"), (added, "Arial")]
        let slides = asked.map { name, _ in Deck.Slide(Deck.box(Deck.run("Cells", inside: "<a:latin typeface=\"\(name)\"/>"), at: Deck.place(40, 40, 400, 60))) }
        var fixture = Deck()
        fixture.slides = slides
        let pdf = try #require(try await PDFDocument(data: print(fixture)))
        for (index, (name, expected)) in asked.enumerated() {
            let font = pdf.page(at: index)?.attributedString?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
            #expect(font?.familyName == expected, "\(name) came out in \(font?.fontName ?? "none")")
        }
    }

    // MARK: What doesn't

    @Test("A slide the system can't read stops the import and is named, and so does a stop")
    func faults() async throws {
        var fixture = Deck(Self.words("one"), Self.words("two"))
        fixture.parts[fixture.part(1)] = Data(#"<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"><p:cSld>"#.utf8)
        await #expect(throws: OfficePrinter.Fault.slide(2)) { try await print(fixture) }
        #expect(views == 0)

        let deck = OfficeFile.deck(try SlideDeck(Deck(Self.words("one"), Self.words("two"), Self.words("three")).data)), file = try ExportFile(named: "Pages.pdf")
        var drawn: [Int] = [], stopped: Task<Void, any Error>?
        stopped = Task { @MainActor in
            try await OfficePrinter.print(deck, to: file.sink) { done, count in
                drawn.append(done)
                #expect(count == 3 && views == 1)
                if done == 1 { stopped?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await stopped?.value }
        #expect(drawn == [0, 1] && views == 0)
    }

    /// The rules are what a page is given; the system asks for nothing itself.
    @Test("A page with the deck's rules asks for nothing but the deck and what the system makes of it")
    func nothingIsFetched() async throws {
        final class Host: NSObject, WKURLSchemeHandler {
            var asked: [String] = []
            func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
                asked.append(task.request.url!.scheme!)
                task.didFailWithError(URLError(.fileDoesNotExist))
            }
            func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
        }
        for hasRules in [false, true] {
            let host = Host(), configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            for scheme in ["tn-file", "tn-other"] { configuration.setURLSchemeHandler(host, forURLScheme: scheme) }
            if hasRules {
                let rules = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "slides-test", encodedContentRuleList: OfficePrinter.rules)
                configuration.userContentController.add(try #require(rules))
            }
            let view = WKWebView(frame: .zero, configuration: configuration)
            _ = try await view.callAsyncJavaScript("""
                await Promise.all(["tn-file://file/1", "tn-other://file/1"].map((address) => new Promise((done) => {
                    const picture = new Image()
                    picture.onload = picture.onerror = done
                    picture.src = address
                })))
                """, contentWorld: .defaultClient)
            #expect(Set(host.asked) == (hasRules ? ["tn-file"] : ["tn-file", "tn-other"]))
        }
    }

    @Test("A stand-in is as wide as the font it stands in for where that is known, and has its bold and slanted faces")
    func standIns() {
        let calibri = StandInFonts.rules(for: ["Calibri"])
        #expect(calibri.contains(#"font-family: "Calibri"; src: local("Calibri"), local("ArialMT")"#) && calibri.contains("size-adjust: 92%"))
        #expect(calibri.contains(#"local("Arial-BoldItalicMT"); font-weight: bold; font-style: italic; size-adjust: 88%"#), "its bold is narrower still")
        #expect(StandInFonts.rules(for: ["Cambria"]).contains(#"local("TimesNewRomanPSMT"); font-weight: normal; font-style: normal; size-adjust: 106%"#))
        // One nobody measured is as wide as what stands in for it, and one that
        // is Times by another name is left to the system.
        #expect(!StandInFonts.rules(for: ["Potato Sans"]).contains("size-adjust"))
        #expect(StandInFonts.rules(for: ["Times", "MS Mincho"]).isEmpty && StandInFonts.rules(for: []).isEmpty)
        #expect(StandInFonts.lines(for: ["Calibri", "Potato Sans"]) == ["calibri": 1.2207])
    }
}

@Suite("PowerPoint: bringing a deck in", .serialized)
@MainActor
struct SlideImportTests {
    private func write(_ data: Data, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "slides-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    private func deck(_ count: Int, hidden: Int = 0) -> Data {
        var fixture = DeckFixture()
        for index in 0..<count + hidden {
            fixture.slides.append(DeckFixture.Slide(
                DeckFixture.box(DeckFixture.run("slide \(index)"), at: DeckFixture.place(40, 40, 400, 60)), isHidden: index >= count
            ))
        }
        return fixture.data
    }

    private func finished(_ workspace: Workspace) async throws {
        for _ in 0..<600 where workspace.importing != nil { try await Task.sleep(for: .milliseconds(100)) }
        #expect(workspace.importing == nil)
    }

    private func names(_ workspace: Workspace) async throws -> [String] {
        try await workspace.library.store.list(folder: "").map(\.name)
    }

    /// The library is the test host's own, so what is made is thrown away.
    private func clear(_ workspace: Workspace, _ name: String) async throws {
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        for item in try await workspace.library.store.list(folder: "") where item.name.hasPrefix(name) {
            try await workspace.library.store.deletePermanently(try await workspace.library.trash(at: item.relativePath))
        }
    }

    @Test("A deck opens as a notebook of its slides, named for the file, and says what it left out")
    func importsAndOpens() async throws {
        let workspace = Workspace(), name = "Cells \(UUID().uuidString.prefix(6))"
        workspace.importNotebook(try write(deck(3, hidden: 2), named: "\(name).PPTX"))
        #expect(workspace.importing?.name == name)
        try await finished(workspace)
        #expect(workspace.banner == "2 hidden slides in \(name) were left out.")
        let editor = try #require(workspace.activeTab?.editor)
        #expect(workspace.activeTab?.name == name && editor.notebook.index.pages.count == 3)
        #expect(editor.notebook.index.pages.map { [$0.width, $0.height] } == Array(repeating: [960, 540], count: 3))

        // Into the notebook that's open, before its last page.
        let last = try #require(editor.notebook.index.pages.last?.id)
        workspace.importOffice(try write(deck(2), named: "More.pptx"), into: editor, at: .before(last))
        try await finished(workspace)
        #expect(editor.notebook.index.pages.count == 5 && editor.notebook.index.pages.last?.id == last)
        #expect(try await names(workspace).filter { $0.hasPrefix("More") }.isEmpty)
        try await clear(workspace, name)
    }

    @Test("A PDF opened from another app opens as a notebook of its pages, and one that can't be read leaves none")
    func opensPDF() async throws {
        let workspace = Workspace(), name = "Reading \(UUID().uuidString.prefix(6))", before = try await names(workspace)
        let format = UIGraphicsPDFRendererFormat()
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let pdf = UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { for _ in 0..<3 { $0.beginPage() } }
        workspace.open(file: try write(pdf, named: "\(name).PDF"))
        try await finished(workspace)
        #expect(workspace.banner == nil && workspace.activeTab?.name == name)
        #expect(workspace.activeTab?.editor.notebook.index.pages.count == 3)
        try await clear(workspace, name)

        format.documentInfo = [kCGPDFContextUserPassword as String: "waffles", kCGPDFContextOwnerPassword as String: "syrup"]
        let locked = UIGraphicsPDFRenderer(bounds: page, format: format).pdfData { $0.beginPage() }
        for data in [locked, Data("not a PDF".utf8)] {
            workspace.open(file: try write(data, named: "\(name).pdf"))
            try await finished(workspace)
            #expect(workspace.banner == "\(name) couldn't be imported. It's damaged, or it has a password.")
            #expect(try await names(workspace) == before && workspace.tabs.isEmpty)
        }
    }

    @Test("A notebook open to read only takes no slides, not even ones asked for before it was, and nor does one that was closed")
    func readOnly() async throws {
        let workspace = Workspace(), name = "Read \(UUID().uuidString.prefix(6))"
        workspace.importNotebook(try write(deck(1), named: "\(name).pptx"))
        try await finished(workspace)
        let editor = try #require(workspace.activeTab?.editor), index = editor.notebook.index
        let refused = "More wasn't added. The notebook is read only."

        editor.setReading(true)
        workspace.importOffice(try write(deck(2), named: "More.pptx"), into: editor)
        #expect(workspace.importing == nil && workspace.banner == refused)

        // Turned on while the slides are being drawn.
        editor.setReading(false)
        workspace.banner = nil
        workspace.importOffice(try write(deck(20, hidden: 1), named: "More.pptx"), into: editor)
        for _ in 0..<600 where (workspace.importing?.fraction ?? 0) < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(workspace.importing != nil && workspace.banner == nil)
        editor.setReading(true)
        try await finished(workspace)
        #expect(workspace.banner == refused && editor.notebook.index == index)

        // One of its own is another matter.
        workspace.importNotebook(try write(deck(2), named: "\(name) too.pptx"))
        try await finished(workspace)
        #expect(workspace.activeTab?.name == "\(name) too" && workspace.activeTab?.editor !== editor)

        editor.setReading(false)
        workspace.importOffice(try write(deck(20), named: "More.pptx"), into: editor)
        await workspace.close(tabID: editor.notebookID)
        try await finished(workspace)
        #expect(workspace.banner == "More wasn't added. The notebook was closed.")
        try await clear(workspace, name)
    }

    @Test("One that is stopped, or isn't a deck, leaves no notebook, and a refusal says why")
    func leavesNothing() async throws {
        let workspace = Workspace(), name = "Stopped \(UUID().uuidString.prefix(6))", before = try await names(workspace)
        workspace.importNotebook(try write(deck(60), named: "\(name).pptx"))
        for _ in 0..<600 where (workspace.importing?.fraction ?? 0) < 0.1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(workspace.importing != nil)
        workspace.stopImporting()
        try await finished(workspace)
        #expect(workspace.banner == nil && workspace.tabs.isEmpty)

        for (data, file, words) in [
            (Data([0x89, 0x50, 0x4E, 0x47]) + Data(count: 100), "Photo.pptx", "Photo couldn't be imported. It isn't a PowerPoint file."),
            (deck(0), "Empty.ppsx", "Empty couldn't be imported. It has no slides to show."),
            (deck(2).dropLast(30), "Cut.pptx", "Cut couldn't be imported. The file is damaged. Save it again in PowerPoint, then import it."),
        ] {
            workspace.importNotebook(try write(data, named: file))
            try await finished(workspace)
            #expect(workspace.banner == words)
        }
        #expect(try await names(workspace) == before && workspace.tabs.isEmpty)
    }

    @Test("What went wrong is said in words, a full iPad included")
    func words() {
        #expect(Workspace.words(on: OfficePrinter.Fault.slide(12), importing: "Cells")
            == "Cells couldn't be imported. This iPad can't draw slide 12. Save it as a PDF in PowerPoint, then import that.")
        #expect(Workspace.words(on: OfficeFault(.locked, .powerPoint), importing: "Cells")
            == "Cells couldn't be imported. It has a password. Remove the password in PowerPoint, then import it again.")
        let full = "There isn't enough space on this iPad for Cells."
        #expect(Workspace.words(on: CocoaError(.fileWriteOutOfSpace), importing: "Cells") == full)
        #expect(Workspace.words(on: LibraryError.format(.io(FileSystemError(.write, "a", code: ENOSPC))), importing: "Cells") == full)
        #expect(Workspace.note(hidden: 1, in: "Cells") == "1 hidden slide in Cells was left out.")
    }

    @Test("PowerPoint's files and Word's are known by their extensions, and the app says it opens every one")
    func types() throws {
        for name in ["pptx", "ppsx", "potx", "pptm", "ppsm", "potm", "ppt", "pps", "pot"] {
            #expect(ImportReader.program(of: URL(fileURLWithPath: "/Cells.\(name.uppercased())")) == .powerPoint)
        }
        for name in ["docx", "docm", "dotx", "dotm", "doc", "dot", "rtf"] {
            #expect(ImportReader.program(of: URL(fileURLWithPath: "/Cells.\(name.uppercased())")) == .word)
        }
        #expect(ImportReader.program(of: URL(fileURLWithPath: "/Cells.pdf")) == nil && ImportReader.program(of: URL(fileURLWithPath: "/Cells.key")) == nil)
        let declared = try #require(Bundle.main.infoDictionary?["CFBundleDocumentTypes"] as? [[String: Any]])
        let opened = Set(declared.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
        // Office for the Mac has names of its own for some.
        let types = Set(ImportReader.office.map(\.identifier)).filter { !$0.contains("openxmlformats") || $0.hasPrefix("org.openxmlformats") }
        #expect(types.isSubset(of: opened.union(["com.microsoft.ppt.export.rtf"])), "\(types.subtracting(opened))")
        #expect(types.count >= 16)
    }
}
