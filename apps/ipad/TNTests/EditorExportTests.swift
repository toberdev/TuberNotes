import Foundation
import PDFKit
import Testing
import UniformTypeIdentifiers
import zlib
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// Export: what the sheet's request does to the properties it draws from,
/// and that the files read back hold the pages asked for, with their ink and
/// their paper, or without what was left out. How a page is drawn is the renderer's own
/// suite.
@Suite("Editor view model: export")
@MainActor
struct EditorViewModelExportTests {
    /// Over a `RecordingSurface`, not the runtime: these tests put pages in
    /// the window so custody has something to export, and a real
    /// `PagedCanvasController` builds a live canvas per page for a window
    /// it is told about. Such a canvas traps when it is released without
    /// its final ink report, which is the contract doing its job — a test
    /// bundle with no host app and no Pencil cannot deliver one. The
    /// export path itself names neither the binding nor the canvas host.
    private func editor(_ name: String) async throws -> (Scratch, Notebook, EditorViewModel) {
        let scratch = try Scratch(name)
        let book = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let binding = EditorBinding(notebook: book, surface: RecordingSurface())
        return (scratch, book, EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron))
    }

    /// Every page in the window and loaded, so an export reads custody.
    private func ready(_ book: Notebook) async throws {
        book.windowChanged(to: book.pageIDs)
        try await waitUntil { book.pageIDs.allSatisfy { book.state(of: $0)?.content != nil } }
    }

    private typealias Request = EditorViewModel.ExportRequest

    /// What an export made, or why it made nothing.
    private func exported(_ request: Request, from editor: EditorViewModel) async throws -> [EditorViewModel.ExportedFile] {
        editor.export(request)
        #expect(editor.exportProgress != nil, "the walk started")
        try await waitUntil { editor.exportProgress == nil }
        #expect(editor.exportedFiles.isEmpty == (editor.exportRefusal != nil), "files, or why there are none")
        return editor.exportedFiles
    }

    /// A blank page with a stroke, then two worksheets with a stroke each,
    /// saved. The stroke runs from x 10 to 70 at y 10, which on a worksheet
    /// is in its white 20-point margin; the worksheet fills the rest.
    private func threePages(_ book: Notebook, _ editor: EditorViewModel) async throws {
        try await ready(book)
        // Ink first, so the PDF follows the page rather than taking its place.
        book.inkChanged(on: book.pageIDs[0], TestInk.drawing(strokes: 1))
        await editor.importPDF(try Fixture.pdfData(pages: 2))
        try #require(book.pageCount == 3)
        try await ready(book)
        for page in book.pageIDs.dropFirst() { book.inkChanged(on: page, TestInk.drawing(strokes: 1)) }
        await book.flush()
    }

    private func pixel(_ image: CGImage, x: Double, y: Double, of geometry: PageGeometry) -> (light: Int, alpha: Int) {
        let scale = Double(image.width) / geometry.width
        let (x, y) = (Int(x * scale), Int(y * scale))
        let data = image.dataProvider!.data! as Data
        return (luminance(of: image, x: x, y: y), Int(data[y * image.bytesPerRow + x * 4 + 3]))
    }

    @Test("One page exports to a PDF under the name it was given, and the walk leaves nothing behind")
    func onePageExports() async throws {
        let (scratch, book, editor) = try await editor("vm-export-one")
        try await ready(book)
        editor.draftExport(of: .thisPage, named: "Lecture 4")
        #expect(editor.exportDraft?.scope == .thisPage && editor.exportDraft?.name == "Lecture 4")
        let files = try await exported(Request(format: .pdf, pages: editor.pages(of: .thisPage), name: "Lecture 4"), from: editor)
        #expect(files.map(\.name) == ["Lecture 4.pdf"])
        #expect(files.map(\.type) == [.pdf])
        #expect(files.first?.data.starts(with: Array("%PDF".utf8)) == true)
        #expect(editor.lastContentError == nil)
        editor.closeExport()
        #expect(editor.exportDraft == nil && editor.exportedFiles.isEmpty && editor.exportProgress == nil)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Pages 2-3 export the worksheet and the ink on each, an unloaded page read from its files, and the export changes nothing")
    func exportCarriesInkAndWorksheet() async throws {
        let (scratch, book, editor) = try await editor("vm-export-content")
        try await ready(book)
        // Ink on the first page, so the PDF follows it rather than taking its
        // place, and the range has a page before it to leave out.
        book.inkChanged(on: book.pageIDs[0], TestInk.drawing(strokes: 1))
        await editor.importPDF(try Fixture.pdfData(pages: 2))
        try #require(book.pageCount == 3)
        let (worksheet, unloaded) = (book.pageIDs[1], book.pageIDs[2])
        for page in [worksheet, unloaded] { book.inkChanged(on: page, TestInk.drawing(strokes: 1)) }
        await book.flush()
        book.windowChanged(to: [worksheet])
        book.retired(unloaded, finalInk: nil)
        book.prune()
        guard case .unloaded = book.state(of: unloaded) else { Issue.record("the last page should be unloaded"); return }
        let couldUndo = book.canUndo

        let data = try #require(try await exported(Request(format: .pdf, pages: [2, 3], name: "Work"), from: editor).first?.data)
        let document = try #require(PDFDocument(data: data))
        #expect(document.pageCount == 2)
        for index in 0..<document.pageCount {
            let page = try #require(document.page(at: index)?.pageRef)
            #expect(page.getBoxRect(.mediaBox).size == CGSize(width: 400, height: 600), "page \(index + 2) is the worksheet's size, not the first page's")
            let scale = 2.0
            let image = try rasterized(page, scale: scale)
            // The stroke runs from x 10 to 70 at y 10, inside the worksheet's
            // white 20-point margin; the worksheet fills the rest.
            #expect(luminance(of: image, x: Int(40 * scale), y: Int(10 * scale)) < 128, "the ink on page \(index + 2)")
            #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) < 200, "the worksheet on page \(index + 2)")
        }
        #expect(!book.isDirty, "exporting marks nothing dirty")
        #expect(book.canUndo == couldUndo, "and records nothing")
        if case .unloaded = book.state(of: unloaded) {} else { Issue.record("the export loaded the page it read") }
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("The current page exports as a PNG that carries its ink")
    func exportImageCarriesInk() async throws {
        let (scratch, book, editor) = try await editor("vm-export-image")
        try await ready(book)
        let page = book.currentPageID
        book.inkChanged(on: page, TestInk.drawing(strokes: 1))
        let files = try await exported(Request(format: .image, pages: editor.pages(of: .thisPage), name: "Sketch"), from: editor)
        #expect(files.map(\.name) == ["Sketch.png"], "one image needs no page number")
        #expect(files.map(\.type) == [.png])
        let data = try #require(files.first?.data)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]), "the PNG signature")
        let image = try redrawn(png: data)
        let geometry = try #require(book.index.record(of: page)).geometry
        let scale = Double(image.width) / geometry.width
        // The fixture stroke runs from x 10 to 70 at y 10, in page points.
        #expect(luminance(of: image, x: Int(40 * scale), y: Int(10 * scale)) < 128)
        #expect(luminance(of: image, x: image.width / 2, y: image.height / 2) == 255)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("Every page, or some with a gap between them, as images: a PNG each, in order, named by its page")
    func severalImages() async throws {
        let (scratch, book, editor) = try await editor("vm-export-images")
        try await threePages(book, editor)
        let all = try await exported(Request(format: .image, pages: editor.pages(of: .allPages), name: "Set 2"), from: editor)
        #expect(all.map(\.name) == ["Set 2 page 1.png", "Set 2 page 2.png", "Set 2 page 3.png"])
        #expect(all.allSatisfy { $0.type == .png })

        let some = try await exported(Request(format: .image, pages: [1, 3], name: "Set 2"), from: editor)
        #expect(some.map(\.name) == ["Set 2 page 1.png", "Set 2 page 3.png"])
        #expect(some.map(\.data) == [all[0].data, all[2].data], "the same pages, drawn the same")
        for (file, number) in zip(some, [1, 3]) {
            let geometry = book.index.pages[number - 1].geometry
            let image = try redrawn(png: file.data)
            #expect(abs(Double(image.width) / Double(image.height) - geometry.width / geometry.height) < 0.001)
            #expect(pixel(image, x: 40, y: 10, of: geometry).light < 128, "the ink on page \(number)")
            let middle = pixel(image, x: geometry.width / 2, y: geometry.height / 2, of: geometry).light
            #expect(number == 1 ? middle == 255 : middle < 200, "page \(number)'s own paper")
        }
        let pdf = try #require(try await exported(Request(format: .pdf, pages: [1, 3], name: "Set 2"), from: editor).first)
        let document = try #require(PDFDocument(data: pdf.data))
        #expect(document.pageCount == 2)
        #expect(document.page(at: 1)?.bounds(for: .mediaBox).size == CGSize(width: 400, height: 600), "the third page, not the second in its place")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("The images as one zip open again under their names, byte for byte")
    func imagesAsAZip() async throws {
        let (scratch, book, editor) = try await editor("vm-export-zip")
        try await threePages(book, editor)
        let apart = try await exported(Request(format: .image, pages: [1, 2, 3], name: "Übung"), from: editor)
        let files = try await exported(Request(format: .zip, pages: [1, 2, 3], name: "Übung"), from: editor)
        #expect(files.map(\.name) == ["Übung.zip"])
        #expect(files.map(\.type) == [.zip])
        let entries = try unzipped(try #require(files.first).data)
        #expect(entries.map(\.name) == ["Übung page 1.png", "Übung page 2.png", "Übung page 3.png"])
        #expect(entries.map(\.data) == apart.map(\.data))
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A .spud holds what is on screen, saved or not, under the name it was given, and is made with nothing chosen to be in it")
    func aFileOfItsOwn() async throws {
        let (scratch, book, editor) = try await editor("vm-export-spud")
        try await threePages(book, editor)
        let unsaved = TestInk.drawing(strokes: 4)
        book.inkChanged(on: book.pageIDs[1], unsaved)
        #expect(book.isDirty)
        let request = Request(format: .spud, pages: [1, 2, 3], name: "Unit 2: cells.spud", includesPaper: false, includesAnnotations: false)
        #expect(request.isComplete)
        let made = try #require(try await exported(request, from: editor).first)
        #expect(made.name == "Unit 2- cells.spud" && made.type == EditorViewModel.spud)
        #expect(!book.isDirty)
        let opened = try await SpudFile.open(made.data)
        #expect(opened.name == "Unit 2: cells")
        #expect(opened.copy.sheets.count == 3)
        #expect(try InkEngine.decode(#require(opened.copy.sheets[1].ink)).get().shape == unsaved.shape)
        #expect(opened.copy.files.count == 1, "the worksheet")

        try await #require(book.store as? NotebookStore).space.breakPage(book.pageIDs[1], of: book.notebookID)
        #expect(try await exported(request, from: editor).isEmpty)
        #expect(editor.exportRefusal == .unreadable(page: 2))
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A notebook that will not save is not exported as it was before")
    func anUnsavedFile() async throws {
        let scratch = try Scratch("vm-export-spud-unsaved")
        let index = NotebookIndex.new(notebookID: NotebookID(), firstPage: PageID(), createdAt: Date())
        let store = FailingSaveStore(try await NotebookStore.create(at: scratch.notebookURL, index: index))
        let book = try await Notebook.open(store: store, schedule: fast)
        let editor = EditorViewModel(binding: EditorBinding(notebook: book, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        try await ready(book)
        await store.refuse()
        book.inkChanged(on: book.pageIDs[0], TestInk.drawing(strokes: 1))
        #expect(try await exported(Request(format: .spud, pages: [1], name: "Notes"), from: editor).isEmpty)
        #expect(editor.exportRefusal == .unsaved)
        await store.accept()
        #expect(try await exported(Request(format: .spud, pages: [1], name: "Notes"), from: editor).count == 1)
        _ = await editor.close()
    }

    @Test("With the page background left out, the ink stands on nothing: clear in a PNG, and no worksheet in a PDF")
    func withoutThePaper() async throws {
        let (scratch, book, editor) = try await editor("vm-export-no-paper")
        try await threePages(book, editor)
        let worksheet = book.index.pages[1].geometry
        let png = try #require(try await exported(Request(format: .image, pages: [2], name: "Ink", includesPaper: false), from: editor).first)
        let image = try redrawn(png: png.data)
        let ink = pixel(image, x: 40, y: 10, of: worksheet)
        #expect(ink.light < 128 && ink.alpha > 200)
        #expect(pixel(image, x: worksheet.width / 2, y: worksheet.height / 2, of: worksheet).alpha == 0, "no worksheet, and no white where it was")

        let pdf = try #require(try await exported(Request(format: .pdf, pages: [2], name: "Ink", includesPaper: false), from: editor).first)
        let page = try rasterized(try #require(PDFDocument(data: pdf.data)?.page(at: 0)?.pageRef), scale: 2)
        #expect(pixel(page, x: 40, y: 10, of: worksheet).light < 128)
        #expect(pixel(page, x: worksheet.width / 2, y: worksheet.height / 2, of: worksheet).light == 255)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A rotated page goes out as it is shown, its paper's rules and its ink the same way round, and its ink alone lies where it did")
    func aRotatedPage() async throws {
        let (scratch, book, editor) = try await editor("vm-export-rotated")
        try await ready(book)
        let page = book.pageIDs[0]
        try await book.setPaper(.drawn(PageTemplate(.lined, layout: .legal)), on: page)
        book.inkChanged(on: page, TestInk.drawing(strokes: 1))
        try book.rotatePage(page, by: .clockwise)
        let rotated = book.index.pages[0].geometry
        #expect(rotated.width == 792)
        /// The darkest of a short line down the page, between two of the
        /// paper's lines, which run down it too now.
        func darkest(_ image: CGImage, from: Double, to: Double) -> Int {
            stride(from: from, to: to, by: 0.25).map { pixel(image, x: 468, y: $0, of: rotated).light }.min()!
        }
        for format in [EditorViewModel.ExportFormat.image, .pdf] {
            func drawn(paper: Bool) async throws -> CGImage {
                let file = try #require(try await exported(Request(format: format, pages: [1], name: "Page", includesPaper: paper), from: editor).first)
                guard format == .pdf else { return try redrawn(png: file.data) }
                let document = try #require(PDFDocument(data: file.data))
                return try rasterized(try #require(document.page(at: 0)?.pageRef), scale: 2)
            }
            let whole = try await drawn(paper: true), bare = try await drawn(paper: false)
            for image in [whole, bare] {
                #expect(image.width > image.height)
                #expect(pixel(image, x: rotated.width - 10, y: 40, of: rotated).light < 128, "the ink, from the top of the page to its right")
            }
            #expect(darkest(whole, from: 88, to: 100) < 245, "the margin, from the page's left to its top")
            #expect(darkest(whole, from: 110, to: 150) > 250, "no line across the page")
            #expect(darkest(bare, from: 88, to: 100) == (format == .pdf ? 255 : 0), "no paper: white in a PDF, clear in a PNG")
        }
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("With annotations left out, a worksheet goes out as it came in: no ink, no typed text, no image")
    func withoutAnnotations() async throws {
        let (scratch, book, editor) = try await editor("vm-export-no-annotations")
        try await threePages(book, editor)
        let page = book.pageIDs[1], worksheet = book.index.pages[1].geometry
        try book.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 30, y: 100, width: 200, height: 40), runs: [TextRun(string: "answer", style: .body)], alignment: .leading
        ))), on: page)
        try await book.importImage(try Fixture.imageData(width: 40, height: 40), on: page)

        let whole = try #require(try await exported(Request(format: .pdf, pages: [2], name: "Work"), from: editor).first)
        #expect(PDFDocument(data: whole.data)?.string?.contains("answer") == true, "typed text is text")
        let bare = try #require(try await exported(Request(format: .pdf, pages: [2], name: "Work", includesAnnotations: false), from: editor).first)
        let document = try #require(PDFDocument(data: bare.data))
        #expect(document.string?.contains("answer") != true)
        let drawn = try rasterized(try #require(document.page(at: 0)?.pageRef), scale: 2)
        #expect(pixel(drawn, x: 40, y: 10, of: worksheet).light == 255, "the margin the ink was in")
        #expect(pixel(drawn, x: worksheet.width / 2, y: worksheet.height / 2, of: worksheet).light < 200, "the worksheet")

        let picture = try #require(try await exported(Request(format: .image, pages: [2], name: "Work", includesAnnotations: false), from: editor).first)
        let image = try redrawn(png: picture.data)
        #expect(pixel(image, x: 40, y: 10, of: worksheet).light == 255)
        #expect(pixel(image, x: worksheet.width / 2, y: worksheet.height / 2, of: worksheet).light < 200)
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A name goes out as a file can be called, its extension said once, and a request with nothing in it is not whole")
    func namesAndWholeness() {
        let named = { Request(format: .pdf, pages: [1], name: $0).fileName }
        #expect(named("Bio 220/Week 3: ER") == "Bio 220-Week 3- ER")
        #expect(named(" Notes.PDF") == "Notes")
        #expect(named("Notes.png") == "Notes.png", "only the extension it is given")
        #expect(Request(format: .zip, pages: [1, 2], name: "Notes.zip").fileName == "Notes")
        #expect(Request(format: .pdf, pages: [1], name: "A").isComplete)
        #expect(!Request(format: .pdf, pages: [], name: "A").isComplete)
        #expect(!Request(format: .pdf, pages: [1], name: "  ").isComplete)
        #expect(!Request(format: .pdf, pages: [1], name: "A", includesPaper: false, includesAnnotations: false).isComplete)
        #expect(Request(format: .pdf, pages: [1], name: "A", includesPaper: false).isComplete)
    }

    @Test("Page numbers are read as they are written, and written as short as they go")
    func pageNumbers() {
        #expect(PageNumbers.pages(in: "1-3, 5", of: 6) == [1, 2, 3, 5])
        #expect(PageNumbers.pages(in: "6 – 4 2", of: 6) == [2, 4, 5, 6])
        #expect(PageNumbers.pages(in: "2-", of: 6) == [2], "half typed")
        #expect(PageNumbers.pages(in: "", of: 6) == [])
        for text in ["7", "0", "2-9", "one", "1-2-3", "-"] { #expect(PageNumbers.pages(in: text, of: 6) == nil, "\(text)") }
        #expect(PageNumbers.text(for: [5, 1, 2, 3, 9, 10]) == "1-3, 5, 9-10")
        #expect(PageNumbers.text(for: []) == "")
    }

    @Test("A page the notebook does not have is refused by its number")
    func aPageOutsideTheNotebookIsRefused() async throws {
        let (scratch, book, editor) = try await editor("vm-export-range")
        try await ready(book)
        for pages in [[0], [1, 3]] {
            #expect(try await exported(Request(format: .pdf, pages: pages, name: "A"), from: editor).isEmpty)
            #expect(editor.exportRefusal == .unreadable(page: pages.last!), "\(pages) is outside 1...\(editor.pageCount)")
        }
        #expect(editor.lastContentError == nil, "said in the sheet, not in the banner")
        editor.closeExport()
        #expect(editor.exportRefusal == nil, "the sheet that showed the refusal clears it as it closes")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A cancel while a page's files are read leaves no progress, no file, and no refusal")
    func cancellingAnExportRefusesNothing() async throws {
        let scratch = try Scratch("vm-export-cancel")
        let store = GatedLoadStore(try await NotebookStore.create(at: scratch.notebookURL, index: Fixture.index(pages: 1)))
        let book = try await Notebook.open(store: store, schedule: fast)
        let editor = EditorViewModel(binding: EditorBinding(notebook: book, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        guard case .unloaded = book.state(of: book.pageIDs[0]) else { Issue.record("the page should be unloaded, so the walk reads its files"); return }
        editor.export(Request(format: .pdf, pages: [1], name: "A"))
        #expect(editor.exportProgress != nil, "the walk started")
        try await book.waitForArrivals(store.gate, 1)
        editor.cancelExport()
        await store.gate.release(0)
        // The read the cancel cut short comes back empty; the walk it belonged
        // to cannot come back with a file, a walk, or a refusal.
        try await Task.sleep(for: .milliseconds(100))
        #expect(editor.exportProgress == nil)
        #expect(editor.exportedFiles.isEmpty)
        #expect(editor.exportRefusal == nil, "the page is readable; the person asked the walk to stop")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("A page refused for its missing worksheet refuses the export, rather than going out as ink on blank paper")
    func anUnreadablePageIsNotExported() async throws {
        let scratch = try Scratch("vm-export-unreadable")
        let made = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        try await made.importPDF(try Fixture.pdfData(pages: 1))
        let worksheet = made.pageIDs[1]
        guard case .pdf(let asset, _) = try #require(made.paper(of: worksheet)) else { Issue.record("not PDF paper"); return }
        made.inkChanged(on: worksheet, TestInk.drawing(strokes: 1))
        await made.flush()
        _ = await made.close()
        let store = NotebookStore.at(scratch.notebookURL)
        try FileManager.default.removeItem(at: store.assetURL(asset))

        let book = try await Notebook.open(store: store, schedule: fast)
        guard case .unreadable = book.state(of: worksheet) else { Issue.record("the page with no worksheet should be refused"); return }
        #expect(await book.revision(of: worksheet) == nil, "its page files decode, and the page is still refused")
        let editor = EditorViewModel(binding: EditorBinding(notebook: book, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        for format in [EditorViewModel.ExportFormat.pdf, .image] {
            #expect(try await exported(Request(format: format, pages: [1, 2], name: "A"), from: editor).isEmpty, "not even the first page")
            #expect(editor.exportRefusal == .unreadable(page: 2))
        }
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("An image that does not open refuses the export by its page, and an export without annotations does not need it")
    func anImageThatDoesNotOpenRefuses() async throws {
        let scratch = try Scratch("vm-export-undrawn")
        let made = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        try await ready(made)
        made.inkChanged(on: made.pageIDs[0], TestInk.drawing(strokes: 1))
        try await made.importPDF(try Fixture.pdfData(pages: 1))
        let page = made.pageIDs[1]
        try await ready(made)
        try await made.importImage(try Fixture.imageData(width: 40, height: 40), on: page)
        await made.flush()
        let asset = try #require(await made.revision(of: page)?.layers.first?.payload.asset)
        _ = await made.close()
        let store = NotebookStore.at(scratch.notebookURL)
        try Data("no picture".utf8).write(to: store.assetURL(asset))

        let book = try await Notebook.open(store: store, schedule: fast)
        let editor = EditorViewModel(binding: EditorBinding(notebook: book, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        for format in [EditorViewModel.ExportFormat.pdf, .image] {
            #expect(try await exported(Request(format: format, pages: [1, 2], name: "A"), from: editor).isEmpty)
            #expect(editor.exportRefusal == .undrawn(page: 2))
            #expect(try await exported(Request(format: format, pages: [1, 2], name: "A", includesAnnotations: false), from: editor).count == (format == .pdf ? 1 : 2))
        }
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    @Test("An export with a text box open commits the box first, and the PDF has what was typed")
    func exportCommitsAnOpenTextBoxFirst() async throws {
        let scratch = try Scratch("vm-export-text")
        let book = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: book, surface: surface)
        surface.reporter = binding
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        try await ready(book)
        let page = book.currentPageID
        let box = try await openBox(on: page, typing: "answer", in: book, surface)

        editor.export(Request(format: .pdf, pages: [1], name: "A"))
        #expect(!book.hasTextSession, "the box was committed before anything was read")
        #expect(typedText(in: box, on: page, of: book) == "answer")
        try await waitUntil { editor.exportProgress == nil }
        #expect(editor.exportRefusal == nil)
        let pdf = try #require(editor.exportedFiles.first?.data)
        let text = try #require(PDFDocument(data: pdf)?.page(at: 0)).string ?? ""
        #expect(text.contains("answer"), "the typed words, extracted from the PDF: \(text)")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }
}

/// A zip's files, read by its directory as any reader does, with each one's
/// size and checksum held to what the directory and its own header say.
private func unzipped(_ archive: Data) throws -> [(name: String, data: Data)] {
    let bytes = [UInt8](archive)
    func number(_ at: Int, _ count: Int) -> Int { (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) } }
    let end = bytes.count - 22
    try #require(number(end, 4) == 0x0605_4B50, "the record at the end")
    let count = number(end + 10, 2)
    var entry = number(end + 16, 4)
    try #require(entry + number(end + 12, 4) == end, "the directory runs up to the record")
    var files: [(name: String, data: Data)] = []
    for _ in 0..<count {
        try #require(number(entry, 4) == 0x0201_4B50, "a directory entry")
        #expect(number(entry + 8, 2) & (1 << 11) != 0, "the name is UTF-8 and says so")
        let (size, length, header) = (number(entry + 24, 4), number(entry + 28, 2), number(entry + 42, 4))
        let name = String(decoding: bytes[(entry + 46)..<(entry + 46 + length)], as: UTF8.self)
        try #require(number(header, 4) == 0x0403_4B50, "a file's header")
        #expect(bytes[(header + 6)..<(header + 30)] == bytes[(entry + 8)..<(entry + 32)], "the header and the directory agree")
        let start = header + 30 + length
        let data = Data(bytes[start..<(start + size)])
        let sum = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(size)) }
        #expect(number(entry + 16, 4) == Int(sum), "\(name)'s checksum")
        files.append((name, data))
        entry += 46 + length + number(entry + 30, 2) + number(entry + 32, 2)
    }
    #expect(entry == end)
    return files
}
