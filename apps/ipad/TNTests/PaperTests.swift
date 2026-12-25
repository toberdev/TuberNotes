import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNRender

/// The drawing code every page saved before templates could be changed was
/// drawn by, kept as it was so today's is held to it. Nothing here follows a
/// change to the renderer.
private enum PaperBefore {
    enum Layout: String, CaseIterable { case plain, cornell, legal, twoColumns, threeColumns }
    enum Color: String, CaseIterable { case white, yellow, green, blue, dark }

    /// What a record could say then.
    struct Paper {
        var pattern: DrawnPaper
        var spacing: Double?
        var layout = Layout.plain
        var color = Color.white

        private var standard: Double? { pattern == .blank ? nil : pattern == .lined ? 24 : 18 }
        /// What a record that does not say was drawn at.
        var standing: Double? { spacing ?? standard }

        /// The record as that build wrote it.
        var record: [String: Any] {
            var record: [String: Any] = ["kind": pattern.rawValue]
            if let spacing, spacing != standard { record["spacing"] = spacing }
            if layout != .plain { record["layout"] = layout.rawValue }
            if color != .white { record["color"] = color.rawValue }
            return record
        }
    }

    static func fill(_ color: Color, dark: Bool) -> RGBA8 {
        let night = InkEngine.paper(dark: true), day = InkEngine.paper(dark: false)
        return switch (color, dark) {
        case (.white, _): dark ? night : day
        case (.dark, _): night
        case (.yellow, false): RGBA8(red: 0xFF, green: 0xF8, blue: 0xDC, alpha: 0xFF)
        case (.yellow, true): RGBA8(red: 0x27, green: 0x23, blue: 0x15, alpha: 0xFF)
        case (.green, false): RGBA8(red: 0xEC, green: 0xF7, blue: 0xEC, alpha: 0xFF)
        case (.green, true): RGBA8(red: 0x16, green: 0x24, blue: 0x1C, alpha: 0xFF)
        case (.blue, false): RGBA8(red: 0xEA, green: 0xF3, blue: 0xFE, alpha: 0xFF)
        case (.blue, true): RGBA8(red: 0x15, green: 0x21, blue: 0x33, alpha: 0xFF)
        }
    }

    static func drawPage(_ paper: Paper, geometry: PageGeometry, appearance: PageAppearance, dots: RGBA8, reduced: PaperRenderer.Reduction, in context: CGContext) {
        context.setFillColor(Renderer.cgColor(fill(paper.color, dark: appearance.isDark)))
        context.fill(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height))
        draw(paper, geometry: geometry, appearance: paper.color == .dark ? .dark : appearance, dots: dots, reduced: reduced, in: context)
    }

    enum Metrics {
        static let dotRadius: Double = 0.5
        static let ruleWidth: Double = 0.5
        /// Where a lined page's first rule is, clear of a title.
        static let topMargin: Double = 72
        /// A Cornell page's cue column, of the page's width, and its
        /// summary, of the page's height.
        static let cues: Double = 0.28
        static let summary: Double = 0.18
        /// Where a legal pad's margin is, of the page's width, and the gap
        /// between its two rules.
        static let legalMargin: Double = 0.15
        static let legalGap: Double = 4
        /// Beside a page's outer columns, and between two.
        static let columnMargin: Double = 36
        static let columnGap: Double = 24
    }

    /// The context is in page space: origin top-left, y down, one unit per
    /// page point. Only the marks, in the appearance's colour: the page
    /// under them is already filled with its ground.
    static func draw(_ template: Paper, geometry: PageGeometry, appearance: PageAppearance, dots: RGBA8, reduced: PaperRenderer.Reduction = .none, in context: CGContext) {
        guard let spacing = template.standing.map({ $0 * Double(reduced.markEvery) }) else { return }
        let width = geometry.width, height = geometry.height
        // Dots alone have changed since, in size and in color (2026-12-23).
        let markColor = Renderer.cgColor(template.pattern == .dotted ? dots : appearance.draws(RGBA8(red: 0x94, green: 0xA6, blue: 0xBF, alpha: 0xFF)))
        context.setStrokeColor(markColor)
        context.setFillColor(markColor)
        context.setLineWidth(max(Metrics.ruleWidth, reduced.hairline))
        switch template.pattern {
        case .blank:
            break
        case .lined:
            rule(template.layout, every: spacing, width: width, height: height, in: context)
            context.strokePath()
            context.setStrokeColor(Renderer.cgColor(appearance.draws(RGBA8(red: 0xE0, green: 0x8A, blue: 0x8A, alpha: 0xFF))))
            setOut(template.layout, every: spacing, width: width, height: height, in: context)
            context.strokePath()
        case .grid:
            for x in marks(every: spacing, from: spacing, to: width) { line(x, 0, x, height, in: context) }
            for y in marks(every: spacing, from: spacing, to: height) { line(0, y, width, y, in: context) }
            context.strokePath()
        case .dotted:
            let radius = max(Metrics.dotRadius, reduced.hairline * 0.8)
            for y in marks(every: spacing, from: spacing, to: height) {
                for x in marks(every: spacing, from: spacing, to: width) {
                    context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
            }
        }
    }

    /// The lines written on, each from one side of the area it is in to the
    /// other.
    static func rule(_ layout: Layout, every spacing: Double, width: Double, height: Double, in context: CGContext) {
        let summary = summaryTop(every: spacing, height: height)
        for y in marks(every: spacing, from: Metrics.topMargin, to: height) {
            switch layout {
            case .plain, .legal:
                line(0, y, width, y, in: context)
            case .cornell:
                // The cues beside the notes are left clear.
                line(y < summary ? width * Metrics.cues : 0, y, width, y, in: context)
            case .twoColumns, .threeColumns:
                let count = layout == .twoColumns ? 2.0 : 3.0
                let column = (width - Metrics.columnMargin * 2 - Metrics.columnGap * (count - 1)) / count
                for x in marks(every: column + Metrics.columnGap, from: Metrics.columnMargin, to: width - Metrics.columnMargin) {
                    line(x, y, x + column, y, in: context)
                }
            }
        }
    }

    /// The rules between a layout's areas, over the lines.
    static func setOut(_ layout: Layout, every spacing: Double, width: Double, height: Double, in context: CGContext) {
        switch layout {
        case .plain, .twoColumns, .threeColumns:
            break
        case .cornell:
            let cues = width * Metrics.cues, summary = summaryTop(every: spacing, height: height)
            line(0, Metrics.topMargin, width, Metrics.topMargin, in: context)
            line(cues, Metrics.topMargin, cues, summary, in: context)
            line(0, summary, width, summary, in: context)
        case .legal:
            for x in [width * Metrics.legalMargin, width * Metrics.legalMargin + Metrics.legalGap] {
                line(x, 0, x, height, in: context)
            }
        }
    }

    /// Where a Cornell page's summary begins: on the line nearest above its
    /// share of the page, so the notes end on a line.
    static func summaryTop(every spacing: Double, height: Double) -> Double {
        let share = height * (1 - Metrics.summary)
        return Metrics.topMargin + max(0, ((share - Metrics.topMargin) / spacing).rounded(.down)) * spacing
    }

    static func marks(every spacing: Double, from first: Double, to end: Double) -> StrideTo<Double> {
        stride(from: first, to: end, by: spacing)
    }

    static func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, in context: CGContext) {
        context.move(to: CGPoint(x: x0, y: y0))
        context.addLine(to: CGPoint(x: x1, y: y1))
    }
}

@Suite("Paper: one model for every drawn one")
struct PaperTests {
    /// The bytes of a page `width` pixels wide, as `draw` left them.
    private func pixels(_ geometry: PageGeometry, width: Int, _ draw: (CGContext) -> Void) throws -> Data {
        let scale = Double(width) / geometry.width
        let context = try #require(Renderer.bitmap(width: width, height: Int((geometry.height * scale).rounded(.up))))
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        draw(context)
        return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
    }

    @Test("Every page saved before templates could be changed keeps its record's bytes and draws the same pixels", arguments: DrawnPaper.allCases)
    func pagesFromBeforeDrawTheSame(_ pattern: DrawnPaper) throws {
        let sizes = [
            PageGeometry.letter, PageGeometry(width: 595.28, height: 841.89), PageGeometry(width: 419.53, height: 595.28),
            PageGeometry(width: 1024, height: 1366), PageGeometry(width: 792, height: 612), PageGeometry(width: 612, height: 612),
            PageGeometry(width: 150, height: 211.5),
        ]
        let spacings: [Double?] = pattern == .blank ? [nil] : [nil, 10, 13, 17, 20, 31, 48]
        let layouts = pattern == .lined ? PaperBefore.Layout.allCases : [.plain]
        var compared = 0
        for layout in layouts {
            for (n, color) in PaperBefore.Color.allCases.enumerated() {
                for spacing in spacings {
                    let before = PaperBefore.Paper(pattern: pattern, spacing: spacing, layout: layout, color: color)
                    let bytes = try jsonData(before.record)
                    let now = try Codecs.decodeStrict(PageTemplate.self, from: bytes)
                    #expect(try Codecs.encode(now) == bytes, "\(before.record)")
                    // Every size and appearance in white, and one of each in
                    // the other colors, which change the ground alone.
                    for (m, size) in sizes.enumerated() where color == .white || m == n {
                        for appearance in PageAppearance.allCases {
                            for (width, reduced) in [(Int((size.width * 2).rounded()), PaperRenderer.Reduction.none), (200, .init(hairline: size.width / 200, markEvery: 2))] {
                                let was = try pixels(size, width: width) { context in
                                    PaperBefore.drawPage(before, geometry: size, appearance: appearance, dots: appearance.lineColor(of: now), reduced: reduced, in: context)
                                }
                                let is_ = try pixels(size, width: width) { context in
                                    PaperRenderer.drawPage(now, geometry: size, appearance: appearance, reduced: reduced, in: context)
                                }
                                #expect(was == is_, "\(before.record) at \(size.width) by \(size.height), \(appearance.rawValue), \(width) wide")
                                compared += 1
                            }
                        }
                    }
                }
            }
        }
        #expect(compared >= 44)
    }

    @Test("A page on paper of any color is dark when white reads better on it than black, whatever the notebook is, and is filled with that color")
    func anyColorPicksDayOrNight() {
        for red in stride(from: 0, through: 255, by: 51) {
            for green in stride(from: 0, through: 255, by: 51) {
                for blue in stride(from: 0, through: 255, by: 51) {
                    let color = RGBA8(red: UInt8(red), green: UInt8(green), blue: UInt8(blue), alpha: 0xFF)
                    let ground = PageGround.color(.custom(color)), template = PageTemplate(.lined, layout: .legal, color: .custom(color))
                    for notebook in PageAppearance.allCases {
                        let page = notebook.page(ground)
                        #expect(notebook.fill(ground) == color)
                        #expect(Theme.contrast(page.draws(RGBA8.black), color) >= 4.5, "black ink on \(color.hex)")
                        #expect(Theme.contrast(notebook.lineColor(of: template), color) >= 1.8, "lines on \(color.hex)")
                        #expect(Theme.contrast(notebook.marginColor(of: template), color) >= 1.8, "margins on \(color.hex)")
                    }
                    #expect(PageAppearance.light.page(ground) == PageAppearance.dark.page(ground))
                }
            }
        }
        let blue = RGBA8(red: 0x20, green: 0x40, blue: 0xC0, alpha: 0xFF)
        let chosen = PageTemplate(.lined, lineColor: blue)
        #expect(PageAppearance.light.lineColor(of: chosen) == blue)
        #expect(PageAppearance.dark.lineColor(of: chosen) == InkEngine.nightTwin(blue))
    }

    @Test("Each part of a layout is where it says: margins, areas and their frames, a side rule, a foot, checkboxes and staves")
    func layoutsDrawWhatTheySay() throws {
        let page = PageGeometry(width: 600, height: 800)
        func isMarked(_ template: PageTemplate) throws -> (Double, Double) -> Bool {
            let data = try pixels(page, width: 1200) { PaperRenderer.drawPage(template, geometry: page, appearance: .light, in: $0) }
            let row = data.count / 1600
            return { x, y in
                let down = Int(y * 2), across = Int(x * 2)
                for line in [down - 1, down] {
                    for dot in [across - 1, across] where data[line * row + dot * 4 + 1] < 235 { return true }
                }
                return false
            }
        }
        // Lines from margin to margin, the first on the top one.
        let inset = try isMarked(PageTemplate(.lined, spacing: 20, layout: PaperLayout(margins: .init(top: 100, bottom: 60, leading: 50, trailing: 70))))
        #expect(inset(60, 100) && inset(520, 120) && inset(300, 740))
        #expect(!inset(40, 100) && !inset(540, 100) && !inset(300, 80) && !inset(300, 760))
        // Squares that stop short of the edges close on a line.
        let squares = try isMarked(PageTemplate(.grid, spacing: 20, layout: PaperLayout(margins: .init(top: 50, bottom: 55, leading: 50, trailing: 55))))
        #expect(squares(50, 65) && squares(65, 50) && squares(530, 65) && squares(65, 730))
        #expect(!squares(540, 90) && !squares(90, 740))
        // Two by two, framed, with a gap.
        let areas = try isMarked(PageTemplate(.blank, layout: PaperLayout(margins: .init(top: 100, bottom: 100, leading: 100, trailing: 100), columns: 2, rows: 2, gap: 20, frames: true)))
        #expect(areas(100, 150) && areas(290, 150) && areas(310, 150) && areas(500, 150) && areas(150, 390) && areas(150, 410) && areas(150, 700))
        #expect(!areas(300, 150) && !areas(150, 400) && !areas(150, 150))
        // A side rule the lines begin at, over a foot.
        let sides = try isMarked(PageTemplate(.lined, spacing: 20, layout: PaperLayout(margins: .init(top: 60), header: true, side: .init(at: 0.25, clear: true), footer: 0.25)))
        #expect(sides(150, 70) && sides(300, 80) && !sides(75, 80) && sides(75, 60) && sides(75, 600) && sides(75, 620))
        #expect(!sides(150, 610) && !sides(150, 50))
        // A box over each line but the first, which the line begins after.
        let boxes = try isMarked(PageTemplate(.lined, spacing: 40, layout: PaperLayout(margins: .init(top: 80, leading: 40, trailing: 40), checkboxes: true)))
        #expect(boxes(45, 80) && boxes(40, 100) && boxes(60, 100) && boxes(50, 92) && boxes(50, 112) && boxes(200, 120))
        #expect(!boxes(50, 120) && !boxes(50, 100) && !boxes(40, 60))
        // Five lines, a gap, five more, and none cut off at the foot.
        let staves = try isMarked(PageTemplate(.lined, spacing: 10, layout: PaperLayout(margins: .init(top: 100, bottom: 100), staff: .init(lines: 5, gap: 60))))
        #expect(staves(300, 100) && staves(300, 140) && !staves(300, 150) && !staves(300, 170) && staves(300, 200) && staves(300, 600))
        #expect(staves(300, 640) && !staves(300, 700))
    }

    @Test("Margins wider than the page leave its ground, and nothing traps")
    func marginsWiderThanThePage() throws {
        let page = PageGeometry(width: 150, height: 150)
        for pattern in DrawnPaper.allCases {
            let template = PageTemplate(pattern, layout: PaperLayout(margins: .init(top: 288, bottom: 288, leading: 288, trailing: 288), columns: 12, rows: 12, gap: 72))
            let drawn = try pixels(page, width: 150) { PaperRenderer.drawPage(template, geometry: page, appearance: .light, in: $0) }
            let bare = try pixels(page, width: 150) { PaperRenderer.drawPage(.blank, geometry: page, appearance: .light, in: $0) }
            #expect(drawn == bare)
        }
    }

    @Test("Changing the pattern takes what only the old one had, and keeps what was chosen")
    func patternsChange() {
        #expect(PageTemplate.lined.with(pattern: .grid) == .grid)
        #expect(PageTemplate.grid.with(pattern: .lined) == .lined)
        let music = PageTemplate(.lined, spacing: 7, layout: PaperLayout(margins: .init(top: 80), staff: .init(lines: 5, gap: 40)), color: .yellow, lineColor: .black)
        let dots = music.with(pattern: .dotted)
        #expect(dots.spacing == 7 && dots.layout == PaperLayout(margins: .init(top: 80)) && dots.lineColor == .black && dots.color == .yellow)
        let blank = music.with(pattern: .blank)
        #expect(blank.spacing == nil && blank.lineColor == nil && blank.color == .yellow)
    }

    @Test("A record that says what no template has is refused: a default spelled out, a color with two spellings, a number out of bounds")
    func strictRecords() throws {
        let asset = AssetRef(id: AssetID(), format: .heic).fileName, pdf = AssetRef(id: AssetID(), format: .pdf).fileName
        let refused: [[String: Any]] = [
            ["kind": "lined", "weight": 0.5], ["kind": "lined", "weight": 9], ["kind": "lined", "spacing": 4], ["kind": "lined", "color": "white"],
            ["kind": "lined", "color": "#f4c2c2ff"], ["kind": "lined", "color": "#F4C2C280"], ["kind": "lined", "color": "mauve"],
            ["kind": "lined", "lineColor": "gray"], ["kind": "blank", "lineColor": "#000000FF"],
            ["kind": "lined", "layout": "monthly"], ["kind": "lined", "layout": ["columns": 1]], ["kind": "lined", "layout": ["columns": 40]],
            ["kind": "lined", "layout": ["gap": 12]], ["kind": "lined", "layout": ["margins": ["top": 0]]], ["kind": "lined", "layout": ["margins": ["top": -4]]],
            ["kind": "lined", "layout": ["side": ["at": 2]]], ["kind": "grid", "layout": ["checkboxes": true]],
            ["kind": "lined", "layout": ["staff": ["lines": 5, "gap": 40], "checkboxes": true]], ["kind": "lined", "layout": ["frames": false]],
            ["kind": "lined", "artwork": ["asset": pdf]], ["kind": "lined", "artwork": ["asset": asset, "sourcePageIndex": 0]],
            ["kind": "lined", "artwork": ["asset": asset, "colors": "automatic"]], ["kind": "lined", "artwork": ["asset": pdf, "sourcePageIndex": -1]],
        ]
        for record in refused {
            #expect(throws: FormatFault.self, "\(record)") { try Codecs.decodeStrict(PageTemplate.self, from: jsonData(record)) }
        }
        for template in Golden.papersNow { #expect(try Codecs.decodeStrict(PageTemplate.self, from: Codecs.encode(template)) == template) }
    }
}

/// Assets by name, as a store holds them.
private struct Held: AssetReading {
    let assets: [AssetRef: Data]
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data {
        guard let data = assets[ref] else { throw .invalidWrite("no asset \(ref.fileName)") }
        return data
    }
}

@Suite("Paper: artwork")
struct PaperArtworkTests {
    private let page = PageGeometry(width: 600, height: 800)
    private typealias Pixel = (r: Int, g: Int, b: Int)

    private func pixel(_ image: CGImage, _ x: Double, _ y: Double) -> Pixel {
        let data = image.dataProvider!.data! as Data, scale = Double(image.width) / page.width
        let offset = Int(y * scale) * image.bytesPerRow + Int(x * scale) * 4
        return (Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2]))
    }

    /// 300 by 400: the left half white but for a black block and a red one,
    /// and the right half with nothing drawn on it.
    private func sheet() throws -> Data {
        let output = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try #require(CGDataConsumer(data: output).flatMap { CGContext(consumer: $0, mediaBox: &box, nil) })
        context.beginPage(mediaBox: &box)
        for (rgb, rect) in [((1.0, 1.0, 1.0), CGRect(x: 0, y: 0, width: 150, height: 400)), ((0, 0, 0), CGRect(x: 50, y: 300, width: 50, height: 50)), ((0.8, 0.1, 0.1), CGRect(x: 50, y: 100, width: 50, height: 50))] {
            context.setFillColor(CGColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1))
            context.fill(rect)
        }
        context.endPage()
        context.closePDF()
        return output as Data
    }

    @Test("The paper's color shows through artwork's white, its black reads on any paper, and its reds stay red; kept colors are drawn as they are")
    func artworkTakesThePaper() async throws {
        let ref = AssetRef(id: AssetID(), format: .pdf)
        let renderer = Renderer(assets: Held(assets: [ref: try sheet()]))
        for color in [PaperColor.white, .yellow, .dark, .custom(RGBA8(red: 0xF4, green: 0xC2, blue: 0xC2, alpha: 0xFF)), .custom(RGBA8(red: 0x5A, green: 0x10, blue: 0x30, alpha: 0xFF))] {
            for notebook in PageAppearance.allCases {
                for keeps in [false, true] {
                    let template = PageTemplate(.blank, color: color, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0, keepsColors: keeps))
                    let drawn = try #require(await renderer.composite(geometry: page, paper: .drawn(template), layers: [], scale: 1, appearance: notebook)).image
                    let ground = notebook.fill(.color(color)), isDark = notebook.page(.color(color)).isDark
                    let fill = (Int(ground.red), Int(ground.green), Int(ground.blue))
                    let said = "\(color.name), \(notebook.rawValue), \(keeps ? "kept" : "on the paper")"
                    func near(_ p: Pixel, _ q: (Int, Int, Int), _ what: String) {
                        #expect(abs(p.r - q.0) <= 2 && abs(p.g - q.1) <= 2 && abs(p.b - q.2) <= 2, "\(what) is \(p), not \(q): \(said)")
                    }
                    near(pixel(drawn, 500, 400), fill, "the empty half")
                    near(pixel(drawn, 20, 400), keeps ? (255, 255, 255) : fill, "the white")
                    let black = pixel(drawn, 150, 150), red = pixel(drawn, 150, 550)
                    near(black, keeps || !isDark ? (0, 0, 0) : (255, 255, 255), "the black")
                    #expect(red.r > red.g + 25 && red.r > red.b + 25, "the red is \(red): \(said)")
                    if !keeps {
                        let mark = RGBA8(red: UInt8(red.r), green: UInt8(red.g), blue: UInt8(red.b), alpha: 0xFF)
                        #expect(Theme.contrast(mark, ground) > 2.5, "the red is \(mark.hex): \(said)")
                    }
                }
            }
        }
    }

    @Test("One page of a PDF on its own is upright, its own size and looks as it did", arguments: [0, 90, 180, 270])
    func aSinglePage(rotation: Int) throws {
        // The rotation is said in the page's dictionary, as a scanner says it.
        let page = try #require(PDFDocument(data: try sheet())?.page(at: 0))
        page.rotation = rotation
        let document = PDFDocument()
        document.insert(page, at: 0)
        let rotated = try #require(document.dataRepresentation())
        let source = try #require(PDFSource(data: rotated))
        let single = try #require(source.single(page: 0)), isTurned = rotation % 180 != 0
        #expect(single.geometry == PageGeometry(width: isTurned ? 400 : 300, height: isTurned ? 300 : 400))
        let made = try #require(PDFSource(data: single.data))
        #expect(made.pageCount == 1 && made.page(at: 0)?.rotationAngle == 0)
        // Each as the renderer draws a PDF page, on white.
        func shown(_ source: PDFSource) throws -> Data {
            let page = try #require(source.page(at: 0)), extent = try #require(PDFSource.displayExtent(of: page))
            let context = try #require(Renderer.bitmap(width: Int(extent.width), height: Int(extent.height)))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: extent.width, height: extent.height))
            context.translateBy(x: 0, y: extent.height)
            context.scaleBy(x: extent.width, y: -extent.height)
            PDFSource.draw(page, extent: extent, in: context)
            return Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
        }
        let was = try shown(source), now = try shown(made)
        #expect(was.count == now.count && zip(was, now).allSatisfy { abs(Int($0) - Int($1)) <= 2 })
        #expect(was.contains(0), "there is something on it")
        #expect(source.single(page: 1) == nil)
    }

    @Test("Artwork fills a page of its own shape and is never stretched on another")
    func artworkKeepsItsShape() async throws {
        let extent = SourceExtent(x: 0, y: 0, width: 300, height: 400, rotation: 0)
        let art = PaperArt.pdf(try #require(PDFSource(data: try sheet())), index: 0, extent: extent)
        #expect(art.rect(on: page) == CGRect(x: 0, y: 0, width: 600, height: 800))
        #expect(art.rect(on: PageGeometry(width: 900, height: 800)) == CGRect(x: 150, y: 0, width: 600, height: 800))
        #expect(art.rect(on: PageGeometry(width: 300, height: 800)) == CGRect(x: 0, y: 200, width: 300, height: 400))
    }

    @Test("An export and a flatten refuse a page whose artwork is gone, and an export of one with it carries it")
    func exportsCarryArtwork() async throws {
        let ref = AssetRef(id: AssetID(), format: .pdf)
        let paper = Paper.drawn(PageTemplate(.lined, color: .yellow, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0)))
        let page = page
        let whole = Renderer(assets: Held(assets: [ref: try sheet()])), without = Renderer(assets: Held(assets: [:]))
        #expect(await without.pdf(pageCount: 1) { _ in (page, paper, [], Ink(), .none) } == nil)
        #expect(await without.flattened(geometry: page, paper: paper, layers: [], ink: Ink(), as: "public.png" as CFString) == nil)
        let pdf = try #require(await whole.pdf(pageCount: 1) { _ in (page, paper, [], Ink(), .none) })
        let exported = try rasterized(try #require(PDFSource(data: pdf)?.page(at: 0)), scale: 1)
        let black = pixel(exported, 150, 150), white = pixel(exported, 20, 400)
        #expect(black.r < 12 && black.g < 12 && black.b < 12)
        #expect(abs(white.r - 0xFF) <= 2 && abs(white.g - 0xF8) <= 2 && abs(white.b - 0xDC) <= 2)
    }

    @Test("A page saved as artwork is its layers and ink on nothing, the way its paper lies upright, with what the paper printed and none of its marks")
    func aPageBecomesArtwork() async throws {
        let ref = AssetRef(id: AssetID(), format: .pdf), picture = AssetRef(id: AssetID(), format: .heic)
        let heic = try #require(ImageImport.normalize(try Fixture.imageData(width: 100, height: 100))).heic
        let renderer = Renderer(assets: Held(assets: [ref: try sheet(), picture: heic]))
        // On a page a quarter turn round, a picture across the top right of
        // what is shown, which is the top left of the paper.
        let turned = page.rotated(by: .clockwise)
        let layer = Layer(
            id: LayerID(), transform: PageSpaceTransform(a: 100, b: 0, c: 0, d: 100, tx: 700, ty: 0),
            payload: .image(ImageLayer(asset: picture, naturalSize: PixelSize(width: 100, height: 100)))
        )
        let paper = Paper.drawn(PageTemplate(.grid, color: .dark, artwork: TemplateArtwork(asset: ref, sourcePageIndex: 0)))
        let data = try #require(await renderer.artwork(geometry: turned, paper: paper, layers: [layer], ink: Ink()))
        let source = try #require(PDFSource(data: data)?.page(at: 0))
        #expect(PDFSource.displayExtent(of: source).map { [$0.width, $0.height] } == [600, 800])
        let drawn = try rasterized(source, scale: 1)
        let corner = pixel(drawn, 50, 50), black = pixel(drawn, 150, 150), empty = pixel(drawn, 500, 400), far = pixel(drawn, 550, 50)
        #expect(corner.r + corner.g + corner.b < 750, "the picture is at the paper's top left: \(corner)")
        #expect(black.r < 12, "what the paper printed came too: \(black)")
        #expect(empty == (255, 255, 255) && far == (255, 255, 255), "no marks, no ground and nothing else: \(empty) \(far)")
    }
}

/// Two pixels are the same when their channels are.
private func == (a: (r: Int, g: Int, b: Int), b: (Int, Int, Int)) -> Bool { a.r == b.0 && a.g == b.1 && a.b == b.2 }
