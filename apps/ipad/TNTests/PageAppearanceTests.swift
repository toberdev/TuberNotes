import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// The colour twin is the ink engine's, and `core::appearance`'s own tests
/// prove it over a quarter of a million colours. These hold the Swift face
/// to the same promises, through the one bridge every module draws with,
/// and pin the numbers the palettes reach (`Docs/Contract.md`, *A stroke is
/// kept once and drawn two ways*).
@Suite("Page appearance: the twin, through the bridge")
struct PageAppearanceTwinTests {
    /// The contrast every palette colour holds against the paper it is
    /// drawn on, by day as kept and by night as its twin. The weakest
    /// shipped colours are the yellows and oranges, at about 2.2 by day and
    /// 2.1 by night; a palette retuned below this is a palette call to make
    /// in the open, not a test to loosen.
    static let paletteFloor = 2.0

    @Test("Black and white trade places, and the twin keeps the alpha")
    func blackAndWhite() {
        let black = RGBA8(red: 0, green: 0, blue: 0, alpha: 0xFF)
        let white = RGBA8(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)
        #expect(PageAppearance.dark.draws(black) == white)
        #expect(PageAppearance.dark.draws(white) == black)
        let faint = RGBA8(red: 0x1D, green: 0x6F, blue: 0xB8, alpha: 0x40)
        #expect(PageAppearance.dark.draws(faint).alpha == 0x40)
        #expect(PageAppearance.light.draws(faint) == faint, "a light page draws every colour as kept")
    }

    @Test("The papers: white by day and the night paper after dark, in every theme")
    func papers() {
        #expect(PageAppearance.light.paper.hex == "#FFFFFFFF")
        #expect(PageAppearance.dark.paper.hex == "#1C1E22FF")
        #expect(PageAppearance.light.lineColor(of: .lined) == DrawnPaper.markColor)
        #expect(PageAppearance.dark.lineColor(of: .lined) == InkEngine.nightTwin(DrawnPaper.markColor))
        #expect(
            Theme.luminance(PageAppearance.dark.lineColor(of: .lined)) > Theme.luminance(PageAppearance.dark.paper),
            "the rules on dark paper are lighter than it"
        )
    }

    @Test("Every palette colour reads on both papers, as kept by day and as its twin by night")
    func everyPaletteReadsOnBothPapers() {
        for preset in Theme.presets {
            for colour in preset.theme.palette {
                let day = Theme.contrast(colour, PageAppearance.light.paper)
                let twin = PageAppearance.dark.draws(colour)
                let night = Theme.contrast(twin, PageAppearance.dark.paper)
                #expect(day >= Self.paletteFloor, "\(preset.name)'s \(colour.hex) is \(day) on white")
                #expect(night >= Self.paletteFloor, "\(preset.name)'s \(colour.hex) draws \(twin.hex), \(night) on the night paper")
                // The twin holds the colour's contrast: within the bounds the
                // engine's own test states for every colour.
                #expect((0.7...1.3).contains(night / day), "\(preset.name)'s \(colour.hex): \(day) by day, \(night) by night")
            }
        }
    }

    @Test("Every palette colour comes back from its twin, and its twin's twin is its twin")
    func paletteRoundTrips() {
        for preset in Theme.presets {
            for colour in preset.theme.palette {
                let twin = InkEngine.nightTwin(colour)
                let back = InkEngine.nightTwin(twin)
                #expect(Self.closeEnough(colour, back), "\(preset.name)'s \(colour.hex) came back \(back.hex)")
                // Dark, light, dark again: the same colours, exactly, because
                // the stroke keeps the colour and the page asks the one
                // function of it every time.
                #expect(PageAppearance.dark.draws(colour) == twin)
            }
        }
    }

    @Test("A spread of colours: each comes back within a few bytes, and a colour picked at night is kept as one that draws it back")
    func spreadRoundTrips() {
        var generator = SplitMix(seed: 0xDA7C)
        var farthest = 0
        for _ in 0..<4000 {
            let picked = RGBA8(red: generator.byte(), green: generator.byte(), blue: generator.byte(), alpha: 0xFF)
            let back = InkEngine.nightTwin(InkEngine.nightTwin(picked))
            farthest = max(farthest, Self.distance(picked, back))
            // A colour mixed on a dark page is kept as its twin; what the
            // page then draws is the twin's twin, which is what lands and
            // what reopens.
            let kept = PageAppearance.dark.keeps(picked)
            #expect(PageAppearance.dark.draws(kept) == InkEngine.nightTwin(kept))
        }
        // The engine's test bounds the round trip in OKLab; in bytes the
        // worst of a random spread sits where the gamut pinches.
        #expect(farthest <= 64, "a colour came back \(farthest) bytes from where it went")
    }

    @Test("The highlighter's colour is drawn as it is kept on either paper")
    func highlighterIsKept() {
        let pen = InkEngine.defaults(.highlighter, color: RGBA8(red: 0xF2, green: 0xC2, blue: 0, alpha: 0xFF))
        #expect(PageAppearance.dark.draws(pen) == pen.color)
        let ball = InkEngine.defaults(.ball, color: pen.color)
        #expect(PageAppearance.dark.draws(ball) == InkEngine.nightTwin(pen.color))
    }

    @Test("Which appearance a page has: the notebook's own, else the setting, and matching the app follows the theme")
    func resolution() {
        for setting in PagesSetting.allCases {
            for dark in [false, true] {
                #expect(PageAppearance.resolve(notebook: .light, setting: setting, themeIsDark: dark) == .light)
                #expect(PageAppearance.resolve(notebook: .dark, setting: setting, themeIsDark: dark) == .dark)
            }
        }
        #expect(PageAppearance.resolve(notebook: nil, setting: .matchApp, themeIsDark: true) == .dark)
        #expect(PageAppearance.resolve(notebook: nil, setting: .matchApp, themeIsDark: false) == .light)
        #expect(PageAppearance.resolve(notebook: nil, setting: .light, themeIsDark: true) == .light)
        #expect(PageAppearance.resolve(notebook: nil, setting: .dark, themeIsDark: false) == .dark)
    }

    @Test("A page whose paper is a photo or a PDF page is drawn light, whatever the notebook's")
    func assetPaperIsLight() {
        let pdf = Paper.pdf(AssetRef(id: AssetID(), format: .pdf), sourcePageIndex: 0)
        let photo = Paper.image(AssetRef(id: AssetID(), format: .heic))
        #expect(PageAppearance.dark.page(pdf) == .light)
        #expect(PageAppearance.dark.page(photo) == .light)
        #expect(PageAppearance.dark.page(.drawn(.lined)) == .dark)
    }

    @Test("Dark paper is a dark page in either appearance, and every other color goes with the notebook")
    func darkPaperIsDark() {
        for color in PaperColor.presets {
            let paper = Paper.drawn(PageTemplate(.grid, color: color))
            #expect(PageAppearance.light.page(paper) == (color == .dark ? .dark : .light))
            #expect(PageAppearance.dark.page(paper) == .dark)
        }
        #expect(PageAppearance.light.fill(.color(.dark)) == PageAppearance.dark.paper)
        for appearance in PageAppearance.allCases { #expect(appearance.fill(.color(.white)) == appearance.paper) }
    }

    @Test("Every palette color reads on every paper color nearly as well as on white or the night paper, and the marks show on all of them")
    func everyPaletteReadsOnEveryPaper() {
        for color in PaperColor.presets {
            for notebook in PageAppearance.allCases {
                let ground = notebook.fill(.color(color)), page = notebook.page(.color(color))
                for preset in Theme.presets {
                    for kept in preset.theme.palette {
                        let reads = Theme.contrast(page.draws(kept), ground), plain = Theme.contrast(page.draws(kept), page.paper)
                        #expect(reads >= Self.paletteFloor * 0.88, "\(preset.name)'s \(kept.hex) is \(reads) on \(color.name)")
                        #expect(reads >= plain * 0.88, "\(preset.name)'s \(kept.hex): \(reads) on \(color.name), \(plain) on the plain paper")
                    }
                }
                #expect(Theme.contrast(page.lineColor(of: PageTemplate(.lined, color: color)), ground) > 1.8, "rules on \(color.name)")
                #expect(Theme.contrast(page.marginColor(of: PageTemplate(.lined, layout: .legal, color: color)), ground) > 1.8, "margins on \(color.name)")
            }
        }
    }

    /// Within six bytes a channel: a palette colour is a colour people
    /// write in, away from the gamut's pinches.
    static func closeEnough(_ a: RGBA8, _ b: RGBA8) -> Bool {
        distance(a, b) <= 6 && a.alpha == b.alpha
    }

    static func distance(_ a: RGBA8, _ b: RGBA8) -> Int {
        max(abs(Int(a.red) - Int(b.red)), abs(Int(a.green) - Int(b.green)), abs(Int(a.blue) - Int(b.blue)))
    }
}

/// A small deterministic generator, so a spread is the same every run.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func byte() -> UInt8 { UInt8(truncatingIfNeeded: next()) }
}

/// A renderer over no assets: drawn paper and ink need none.
private struct NoAssets: AssetReading {
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
}

@Suite("Page appearance: what the renderer draws")
struct PageAppearanceRenderTests {
    let letter = PageGeometry.letter

    @Test("A dark composite is the night paper with its rules in their twin; a light one is white")
    func compositeFollowsTheAppearance() async throws {
        let renderer = Renderer(assets: NoAssets())
        let dark = try #require(await renderer.composite(geometry: letter, paper: .drawn(.blank), layers: [], scale: 1, appearance: .dark))
        let light = try #require(await renderer.composite(geometry: letter, paper: .drawn(.blank), layers: [], scale: 1, appearance: .light))
        let night = PageAppearance.dark.paper
        let d = pixel(dark.image, x: 300, y: 400)
        #expect((d.r, d.g, d.b) == (night.red, night.green, night.blue))
        let l = pixel(light.image, x: 300, y: 400)
        #expect((l.r, l.g, l.b) == (255, 255, 255))
    }

    @Test("A thumbnail draws the ink's twin on a dark page and the ink as kept on a light one")
    func thumbnailDrawsTheTwin() async throws {
        let renderer = Renderer(assets: NoAssets())
        let stroke = TestInk.line(from: CGPoint(x: 100, y: 396), to: CGPoint(x: 500, y: 396), width: 30)
        let black = stroke.pen.color
        let ink = Ink(strokes: [stroke])
        let page = PageID()
        let night = try #require(await renderer.thumbnail(ThumbnailKey(page: page, version: 1, appearance: .dark), geometry: letter, paper: .drawn(.blank), layers: [], ink: ink))
        let day = try #require(await renderer.thumbnail(ThumbnailKey(page: page, version: 1, appearance: .light), geometry: letter, paper: .drawn(.blank), layers: [], ink: ink))
        // The middle of the line, at 480 pixels on the long edge.
        let (x, y) = (Int(300 * 480 / letter.height), Int(396 * 480 / letter.height))
        let twin = PageAppearance.dark.draws(black)
        let n = pixel(night, x: x, y: y)
        #expect(abs(Int(n.r) - Int(twin.red)) <= 2 && abs(Int(n.g) - Int(twin.green)) <= 2, "night drew \(n), not the twin \(twin.hex)")
        let d = pixel(day, x: x, y: y)
        #expect(abs(Int(d.r) - Int(black.red)) <= 2, "day drew \(d), not the black as kept")
        #expect(await renderer.cachedThumbnail(ThumbnailKey(page: page, version: 1, appearance: .dark)) != nil, "each appearance is its own key")
    }

    @Test("A flatten is by day, whatever the page shows")
    func flattenIsByDay() async throws {
        let renderer = Renderer(assets: NoAssets())
        let data = try #require(await renderer.flattened(geometry: letter, paper: .drawn(.blank), layers: [], ink: Ink(), as: "public.png" as CFString))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let p = pixel(image, x: 10, y: 10)
        #expect((p.r, p.g, p.b) == (255, 255, 255))
    }

    @Test("A page is filled with its paper's color on the screen, in its thumbnail and in an export, dark paper with the ink's twin on it")
    func paperColorsAreDrawnEverywhere() async throws {
        let renderer = Renderer(assets: NoAssets())
        let stroke = TestInk.line(from: CGPoint(x: 100, y: 396), to: CGPoint(x: 500, y: 396), width: 30)
        let ink = Ink(strokes: [stroke])
        func isColor(_ image: CGImage, _ x: Int, _ y: Int, _ color: RGBA8) -> Bool {
            let p = pixel(image, x: x, y: y)
            return abs(Int(p.r) - Int(color.red)) <= 2 && abs(Int(p.g) - Int(color.green)) <= 2 && abs(Int(p.b) - Int(color.blue)) <= 2
        }
        for color in PaperColor.presets {
            let paper = Paper.drawn(PageTemplate(.blank, color: color))
            for appearance in PageAppearance.allCases {
                let composite = try #require(await renderer.composite(geometry: letter, paper: paper, layers: [], scale: 1, appearance: appearance))
                #expect(isColor(composite.image, 300, 300, appearance.fill(.color(color))), "\(color.name), \(appearance.rawValue)")
                let key = ThumbnailKey(page: PageID(), version: 1, appearance: appearance)
                let thumbnail = try #require(await renderer.thumbnail(key, geometry: letter, paper: paper, layers: [], ink: ink))
                #expect(isColor(thumbnail, 20, 20, appearance.fill(.color(color))))
                let (x, y) = (Int(300 * 480 / letter.height), Int(396 * 480 / letter.height))
                #expect(isColor(thumbnail, x, y, appearance.page(.color(color)).draws(stroke.pen.color)))
            }
            let data = try #require(await renderer.flattened(geometry: letter, paper: paper, layers: [], ink: ink, as: "public.png" as CFString))
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(isColor(image, 10, 10, PageAppearance.light.fill(.color(color))), "exported on \(color.name)")
            #expect(isColor(image, image.width / 2, image.height / 2, PageAppearance.light.page(.color(color)).draws(stroke.pen.color)))
        }
    }

    @Test("A question's picture of a page on dark paper is by day, so the colors in it are the ones kept")
    func snapshotIsByDay() async throws {
        let renderer = Renderer(assets: NoAssets())
        let paper = Paper.drawn(PageTemplate(.lined, color: .dark))
        #expect(paper.byDay == .drawn(.lined))
        #expect(Paper.drawn(PageTemplate(.lined, color: .yellow)).byDay == .drawn(PageTemplate(.lined, color: .yellow)))
        let data = try #require(await renderer.snapshot(geometry: letter, paper: paper, layers: [], ink: Ink(), width: 612, height: 792))
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let p = pixel(try #require(CGImageSourceCreateImageAtIndex(source, 0, nil)), x: 10, y: 10)
        #expect((p.r, p.g, p.b) == (255, 255, 255))
    }

    @Test("The marks are where the template says: lines from the top margin its spacing apart, and each layout's own rules")
    func marksFollowTheTemplate() throws {
        /// The page at two pixels a point, by day.
        func drawn(_ template: PageTemplate) throws -> CGImage {
            let context = try #require(CGContext(
                data: nil, width: 1224, height: 1584, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ))
            context.translateBy(x: 0, y: 1584)
            context.scaleBy(x: 2, y: -2)
            PaperRenderer.drawPage(template, geometry: letter, appearance: .light, in: context)
            return try #require(context.makeImage())
        }
        func isMarked(_ image: CGImage, _ x: Double, _ y: Double) -> Bool {
            // A half-point rule centered on `y` is within a pixel of it.
            [-1, 0].contains { offset in pixel(image, x: Int(x * 2), y: Int(y * 2) + offset).r < 250 }
        }
        let wide = try drawn(PageTemplate(.lined, spacing: 30))
        for y in stride(from: 72.0, to: 792, by: 30) { #expect(isMarked(wide, 300, y), "no line at \(y)") }
        #expect(!isMarked(wide, 300, 60) && !isMarked(wide, 300, 87) && !isMarked(wide, 300, 96))

        let cornell = try drawn(PageTemplate(.lined, layout: .cornell))
        #expect(isMarked(cornell, 400, 120) && !isMarked(cornell, 100, 120), "the cues are left clear")
        #expect(isMarked(cornell, 100, 768) && isMarked(cornell, 400, 768), "the summary is ruled across")

        let columns = try drawn(PageTemplate(.lined, layout: .twoColumns))
        #expect(isMarked(columns, 100, 96) && isMarked(columns, 500, 96))
        #expect(!isMarked(columns, 306, 96) && !isMarked(columns, 20, 96), "nothing between the columns or beside them")
        let three = try drawn(PageTemplate(.lined, layout: .threeColumns))
        for x in [100.0, 306, 500] { #expect(isMarked(three, x, 96)) }
    }
}

@Suite("Page appearance: the notebook's own, saved")
@MainActor
struct NotebookAppearanceTests {
    @Test("A notebook's own appearance is saved in its notebook object, read back, and nil follows the setting")
    func ownAppearanceRoundTrips() async throws {
        let scratch = try Scratch("own-appearance")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        #expect(notebook.ownAppearance == nil)
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index.appearance == nil)
        notebook.setOwnAppearance(.light)
        #expect(notebook.isDirty, "the index moved")
        await notebook.flush()
        #expect(!notebook.isDirty)
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index.appearance == .light)
        notebook.setOwnAppearance(.dark)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index.appearance == .dark)
        notebook.setOwnAppearance(nil)
        await notebook.flush()
        #expect(try await NotebookStore.at(scratch.notebookURL).load().index.appearance == nil, "following again takes the field away")
        #expect(!notebook.canUndo, "not an edit: nothing on the stack")
    }

    @Test("The appearance it already has writes nothing")
    func sameAppearanceWritesNothing() async throws {
        let scratch = try Scratch("own-appearance-same")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        notebook.setOwnAppearance(nil)
        #expect(!notebook.isDirty)
        notebook.setOwnAppearance(.dark)
        await notebook.flush()
        notebook.setOwnAppearance(.dark)
        #expect(!notebook.isDirty)
    }

    @Test("A field holding neither word refuses the notebook by name")
    func unknownAppearanceRefuses() throws {
        #expect(try SpaceStore.decodeAppearance(nil) == nil)
        #expect(try SpaceStore.decodeAppearance(Data("dark".utf8)) == .dark)
        #expect(try SpaceStore.decodeAppearance(Data("light".utf8)) == .light)
        #expect(throws: FormatFault.unknownAppearance("sepia")) { try SpaceStore.decodeAppearance(Data("sepia".utf8)) }
        #expect(throws: FormatFault.unknownAppearance("Dark")) { try SpaceStore.decodeAppearance(Data("Dark".utf8)) }
        #expect(SpaceStore.encode(PageAppearance?.none) == nil)
        #expect(SpaceStore.encode(PageAppearance.dark) == Data("dark".utf8))
    }

    @Test("Turning the pages dark renders every ready page's composite again and writes nothing")
    func drawingDarkWritesNothing() async throws {
        let (_, notebook, page) = try await readyPage("draw-in-dark")
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 2))
        await notebook.flush()
        let before = notebook.state(of: page)?.content?.ink
        _ = notebook.drainChanges()
        notebook.draw(in: .dark)
        #expect(!notebook.isDirty, "a change of appearance is not an edit")
        try await waitUntil { notebook.drainChanges().contains { if case .compositeUpdated(let p, _, _, _) = $0 { p == page } else { false } } }
        let composite = try #require(notebook.state(of: page)?.content?.composite)
        let night = PageAppearance.dark.paper
        let p = pixel(composite.image, x: 20, y: 20)
        #expect((p.r, p.g, p.b) == (night.red, night.green, night.blue))
        #expect(notebook.state(of: page)?.content?.ink == before, "the ink is the same ink")
        #expect(!notebook.isDirty)
        notebook.draw(in: .dark)
        #expect(notebook.drainChanges().isEmpty, "the appearance it has renders nothing")
    }

    @Test("A duplicate keeps the notebook's own appearance")
    func duplicateKeepsIt() async throws {
        let scratch = try Scratch("own-appearance-duplicate")
        let store = try LibraryStore(base: scratch.root)
        let made = try await store.createNotebook(named: "Kept", in: "")
        let library = Library(store: store)
        guard case .opened(let notebook) = await library.checkout(made.relativePath) else {
            Issue.record("the notebook did not open")
            return
        }
        notebook.setOwnAppearance(.light)
        #expect(await notebook.close() == .clean)
        library.release(made.relativePath)
        let copy = try await library.duplicateNotebook(at: made.relativePath)
        let source = try await store.coverSource(of: try #require(copy.notebookID))
        #expect(source.appearance == .light)
    }
}

@Suite("Page appearance: the editor resolves and tells")
@MainActor
struct EditorAppearanceTests {
    private func editor(_ name: String, theme: Theme, pages: PagesSetting) async throws -> (Scratch, Notebook, RecordingSurface, EditorViewModel) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: theme, pages: pages)
        return (scratch, notebook, surface, editor)
    }

    @Test("Matching the app: a dark theme turns the pages dark, and the runtime and the notebook are both told")
    func darkThemeTurnsThePages() async throws {
        let (_, notebook, surface, editor) = try await editor("vm-pages-dark", theme: .slate, pages: .matchApp)
        #expect(editor.appearance == .light)
        #expect(surface.environments.last?.appearance == .light)
        editor.apply(theme: .slateDark)
        #expect(editor.appearance == .dark)
        #expect(notebook.drawnAppearance == .dark)
        #expect(surface.environments.last?.appearance == .dark)
        #expect(surface.environments.last?.tool == editor.tool.canvasTool, "the tool rides with it, unchanged")
        #expect(!notebook.isDirty)
    }

    @Test("A change of fonts tells the runtime, draws every page again and is no edit")
    func fontsChange() async throws {
        let (_, notebook, surface, editor) = try await editor("vm-fonts", theme: .slate, pages: .matchApp)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content?.composite != nil }
        let content = notebook.contentVersion(of: page), drawn = notebook.drawnVersion(of: page)
        func pushed() -> Int { surface.calls.count { if case .updateComposite = $0 { true } else { false } } }
        let before = pushed()
        editor.apply(fonts: [.family("Somebody's")])
        #expect(surface.environments.last?.fonts == [.family("Somebody's")] && editor.fonts == [.family("Somebody's")])
        try await waitUntil { pushed() > before }
        #expect(notebook.drawnVersion(of: page) != drawn, "a thumbnail kept from before is not used after")
        #expect(notebook.contentVersion(of: page) == content && !notebook.isDirty, "nothing was edited, so nothing is read again or saved")
    }

    @Test("More fonts, from the text tool's bubble, puts the text tool in the font chosen until it is put away")
    func moreFontsForTheTool() async throws {
        let (_, _, _, editor) = try await editor("vm-more-fonts", theme: .slate, pages: .matchApp)
        editor.selectLasso()
        editor.askForFonts()
        #expect(editor.fontsAsk == nil, "nothing to choose a font for")
        editor.selectText()
        editor.askForFonts()
        #expect(editor.fontsAsk?.held == .system)
        editor.chooseFont(.family("Georgia"))
        #expect(editor.tool == .text(TextStyle.body.with(font: .family("Georgia")), .leading))
        editor.selectLasso()
        editor.chooseFont(.family("Verdana"))
        #expect(editor.tool == .lasso(.freehand))
        editor.putFontsAway()
        #expect(editor.fontsAsk == nil)
    }

    @Test("Always light keeps the pages light after dark, and the notebook's own wins over the setting")
    func optOuts() async throws {
        let (_, notebook, surface, editor) = try await editor("vm-pages-optout", theme: .slateDark, pages: .light)
        #expect(editor.appearance == .light)
        editor.apply(pages: .matchApp)
        #expect(editor.appearance == .dark)
        editor.setOwnAppearance(.light)
        #expect(editor.ownAppearance == .light)
        #expect(editor.appearance == .light)
        #expect(surface.environments.last?.appearance == .light)
        #expect(notebook.ownAppearance == .light)
        editor.apply(pages: .dark)
        #expect(editor.appearance == .light, "the notebook's own wins")
        editor.setOwnAppearance(nil)
        #expect(editor.appearance == .dark)
    }

    @Test("A swatch shows the colour as the page draws it, and a colour picked on a dark page is kept as its twin")
    func swatchesShowThePage() async throws {
        let (_, _, _, editor) = try await editor("vm-pages-swatch", theme: .slateDark, pages: .matchApp)
        editor.select(.ink(.ball))
        let black = ToolColor.black
        #expect(editor.shows(black).rgba == InkEngine.nightTwin(black.rgba))
        let picked = ToolColor(rgba: RGBA8(red: 0x5F, green: 0xA8, blue: 0xE8, alpha: 0xFF))
        let kept = editor.keeps(picked)
        #expect(kept.rgba == InkEngine.nightTwin(picked.rgba))
        #expect(Theme.contrast(kept.rgba, PageAppearance.light.paper) > 2, "a light blue mixed at night is kept as a blue that reads on white")
        editor.select(.ink(.highlighter))
        #expect(editor.shows(.yellow) == editor.colors.highlightShown(.yellow), "a highlight's is shown as it lies on white")
    }

    @Test("On dark paper in a light notebook the swatches show what the page draws, and go back with the paper")
    func swatchesFollowThePaper() async throws {
        let (_, _, _, editor) = try await editor("vm-pages-dark-paper", theme: .slate, pages: .matchApp)
        editor.select(.ink(.ball))
        #expect(editor.shows(.black) == .black)
        await editor.setTemplate(PageTemplate(.dotted, color: .dark))
        #expect(editor.appearance == .light && editor.pageAppearance == .dark)
        #expect(editor.shows(.black).rgba == InkEngine.nightTwin(ToolColor.black.rgba))
        await editor.setTemplate(.dotted)
        #expect(editor.shows(.black) == .black)
    }
}
