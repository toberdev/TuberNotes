import Foundation
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook

/// A store that keeps the palettes in memory, and counts what is written.
final class MemoryColorStore: ColorStore, @unchecked Sendable {
    private let lock = NSLock()
    private var record: ColorRecord?
    private var saveCount = 0

    init(_ record: ColorRecord? = nil) { self.record = record }

    func load() -> ColorRecord? { lock.withLock { record } }
    func save(_ record: ColorRecord) { lock.withLock { (self.record, saveCount) = (record, saveCount + 1) } }
    var stored: ColorRecord? { load() }
    var saves: Int { lock.withLock { saveCount } }
}

/// The palettes, the toolbar's colors, and what the highlighter lays for one
/// (`Docs/Contract.md`, *The palettes are the person's, and every tool draws
/// from them*).
@Suite("Color palettes")
@MainActor
struct ColorBookTests {
    private func color(_ rgb: UInt32) -> ToolColor { ToolColor(rgba: RGBA8(rgba: rgb << 8 | 0xFF)) }

    /// Two palettes and three colors on the toolbar, one of them in neither.
    private func book() -> (ColorBook, MemoryColorStore, ColorPalette, ColorPalette) {
        let one = ColorPalette(name: "One", colors: [1, 2, 3].map { PaletteColor(color($0)) })
        let two = ColorPalette(name: "Two", colors: [3, 4].map { PaletteColor(color($0)) })
        let store = MemoryColorStore(ColorRecord(palettes: [one, two], toolbar: [1, 4, 9].map { PaletteColor(color($0)) }))
        return (ColorBook(store: store), store, one, two)
    }

    private func colors(_ book: ColorBook, _ palette: ColorPalette) -> [ToolColor] { book.palette(palette.id)?.colors.map(\.color) ?? [] }
    private func toolbar(_ book: ColorBook) -> [ToolColor] { book.toolbar.map(\.color) }

    // MARK: The seed

    @Test("A new app has Everyday, twenty named colors, and four of them on the toolbar, read and not written")
    func theSeed() throws {
        let store = MemoryColorStore()
        let book = ColorBook(store: store)
        #expect(book.palettes.map(\.name) == ["Everyday"])
        #expect(book.palettes[0].colors.map(\.color.name) == [
            "Black", "Blue black", "Blue", "Cobalt blue", "Pale blue", "Light blue", "Blue green", "Viridian green", "Green", "Light green",
            "Yellow", "Orange", "Red orange", "Red", "Purple", "Magenta pink", "Pink", "Light pink", "Gray", "Brown",
        ])
        #expect(book.palettes[0].colors.map(\.color.rgba.hex) == [
            "#252724FF", "#0D314BFF", "#162F57FF", "#2F5BA2FF", "#2493C0FF", "#6ACFEBFF", "#60D3DAFF", "#047D54FF", "#01905AFF", "#99C935FF",
            "#F4BC5BFF", "#ED7E5CFF", "#E96B3BFF", "#F6474EFF", "#E942CEFF", "#E93DA1FF", "#F15988FF", "#F581C8FF", "#B0AEAFFF", "#301F15FF",
        ])
        #expect(toolbar(book).map(\.name) == ["Black", "Cobalt blue", "Red", "Green"])
        #expect(store.saves == 0 && book.record == ColorRecord())

        let palette = ToolPalette(store: MemoryPaletteStore())
        #expect(palette.inks[.fountain]?.color == .black)
        #expect(palette.inks[.highlighter]?.color == .yellow)
    }

    @Test("The first change writes the seed down with it, one deleted does not come back, and the toolbar's is its own")
    func theSeedIsWrittenByAChange() {
        let store = MemoryColorStore()
        let book = ColorBook(store: store)
        // Nothing that comes to nothing is a change.
        book.add(.black, to: ColorPalette.everyday.id)
        book.rename(ColorPalette.everyday.id, to: "  ")
        book.putOnToolbar(.black)
        #expect(store.saves == 0)

        book.removePalette(ColorPalette.everyday.id)
        #expect(book.palettes.isEmpty)
        #expect(book.record.toolbar == nil, "nobody changed that")
        #expect(ColorBook(store: store).palettes.isEmpty)
        #expect(toolbar(ColorBook(store: store)) == [.black, .cobaltBlue, .red, .green])
    }

    // MARK: Changing them

    @Test("A color goes in at the end or before what is where it was let go, once, and along its own palette")
    func puttingIn() {
        let (book, store, one, two) = book()
        book.add(color(7), to: one.id)
        #expect(colors(book, one) == [1, 2, 3, 7].map(color))
        book.add(color(8), to: one.id, at: 1)
        #expect(colors(book, one) == [1, 8, 2, 3, 7].map(color))
        book.add(color(7), to: one.id, at: 0)
        #expect(colors(book, one) == [7, 1, 8, 2, 3].map(color))
        let saves = store.saves
        book.add(color(2), to: one.id)
        #expect(store.saves == saves, "it is there already")

        book.move(color(8), from: one.id, to: two.id, at: 1)
        #expect(colors(book, one) == [7, 1, 2, 3].map(color))
        #expect(colors(book, two) == [3, 8, 4].map(color))
        book.move(color(3), from: one.id, to: two.id, at: 0)
        #expect(colors(book, one).contains(color(3)), "a palette that has it keeps the one it has, and neither loses it")
        #expect(ColorBook(store: store).record == book.record)
    }

    @Test("The toolbar takes seven, and a color taken off that no palette has goes into the first of them")
    func theToolbar() {
        let (book, _, one, two) = book()
        for n in UInt32(10)..<14 { #expect(book.putOnToolbar(color(n))) }
        #expect(toolbar(book).count == 7)
        #expect(!book.putOnToolbar(color(14)))
        #expect(book.putOnToolbar(color(13), at: 0), "one that is there moves, however full")
        #expect(toolbar(book).first == color(13))

        #expect(book.takeOffToolbar(color(4)) == nil)
        #expect(colors(book, one) == [1, 2, 3].map(color), "it is in Two still")
        #expect(book.takeOffToolbar(color(9)) == "One")
        #expect(colors(book, one) == [1, 2, 3, 9].map(color))

        // A whole palette in its place, and what was there alone is kept.
        #expect(book.putOnToolbar(two.id) == "One")
        #expect(toolbar(book) == [3, 4].map(color))
        #expect(colors(book, one) == [1, 2, 3, 9, 13, 10, 11, 12].map(color))
        #expect(book.isOnToolbar(book.palette(two.id)!))

        // With no palette at all, there is one to keep it.
        for palette in book.palettes { book.removePalette(palette.id) }
        #expect(book.takeOffToolbar(color(3)) == "Toolbar")
        #expect(book.palettes.map(\.name) == ["Toolbar"])
    }

    @Test("A color changed in a palette is changed on the toolbar, and one changed on the toolbar is not in the palette")
    func replacing() {
        let (book, _, one, _) = book()
        book.setHighlight(color(0xFFEE00), of: color(1))
        book.replace(color(1), with: color(6), in: .palette(one.id))
        #expect(colors(book, one) == [6, 2, 3].map(color))
        #expect(toolbar(book) == [6, 4, 9].map(color))
        #expect(book.ownHighlight(of: color(6)) == color(0xFFEE00), "the highlight a person set stays with it")
        book.replace(color(6), with: color(5), in: .toolbar)
        #expect(toolbar(book) == [5, 4, 9].map(color))
        #expect(colors(book, one) == [6, 2, 3].map(color))
        book.replace(color(2), with: color(3), in: .palette(one.id))
        #expect(colors(book, one) == [6, 3].map(color), "one of it, not two")
    }

    @Test("Undo puts back what there was, and what another iPad wrote is taken whole or not at all")
    func adopting() {
        let (book, store, one, _) = book()
        let before = book.record
        book.removePalette(one.id)
        #expect(book.adopt(before) && book.record == before && store.stored == before)
        var twice = before
        twice.toolbar = [PaletteColor(color(1)), PaletteColor(color(1))]
        var full = before
        full.toolbar = (0..<8).map { PaletteColor(color(UInt32($0))) }
        for wrong in [twice, full] {
            #expect(!book.adopt(wrong) && book.record == before)
            #expect(ColorBook(store: MemoryColorStore(wrong)).record == ColorRecord(), "read, it is the seed")
        }
    }

    @Test("A new palette's name is free, and its colors are each in it once")
    func newPalettes() {
        let (book, _, _, _) = book()
        #expect(book.addPalette(named: "One", [1, 5, 5].map(color)).name == "One 2")
        #expect(book.palettes.last?.colors.map(\.color) == [1, 5].map(color))
        #expect(book.addPalette(named: "One").name == "One 3")
        book.rename(book.palettes[0].id, to: " Lecture ")
        #expect(book.palettes[0].name == "Lecture")
    }

    // MARK: From a build before the palettes

    /// What a build before the palettes wrote, as its own encoder did: the
    /// pen's swatches changed in the theme in hand and in another, the
    /// highlighter's changed, and three colors written with lately.
    private static let old = """
    {"eraserMode":"stroke","inks":["ball",{"color":{"alpha":255,"blue":86,"green":52,"red":18},
    "drawsStraight":true,"tuning":{"pressureSensitivity":500,"stabilization":100,"tipFlatness":0,"tipSharpness":0},
    "widthMicrometres":750},"highlighter",{"color":{"alpha":255,"blue":0,"green":194,"red":242},
    "drawsStraight":true,"tuning":{"pressureSensitivity":500,"stabilization":300,"tipFlatness":0,"tipSharpness":0},
    "widthMicrometres":5000},"fountain",{"color":{"alpha":255,"blue":20,"green":20,"red":20},
    "drawsStraight":true,"tuning":{"pressureSensitivity":500,"stabilization":0,"tipFlatness":330,"tipSharpness":500},
    "widthMicrometres":450},"brush",{"color":{"alpha":255,"blue":20,"green":20,"red":20},
    "drawsStraight":true,"tuning":{"pressureSensitivity":500,"stabilization":0,"tipFlatness":0,"tipSharpness":0},
    "widthMicrometres":450}],"lassoShape":"freehand","lastKind":{"ink":{"_0":"ball"}},"penWidths":[300,450,900],
    "precisionEraser":60,"recentColors":[{"alpha":255,"blue":86,"green":52,"red":18},{"alpha":255,"blue":119,"green":119,"red":119},
    {"alpha":255,"blue":136,"green":136,"red":136}],"standardEraser":60,"strokeEraser":60,"swatches":[{"choice":{"system":{}},
    "run":"pen"},[{"alpha":255,"blue":20,"green":20,"red":20},{"alpha":255,"blue":27,"green":106,"red":201},
    {"alpha":255,"blue":86,"green":52,"red":18}],{"choice":{"system":{}},"run":"highlighter"},
    [{"alpha":255,"blue":0,"green":194,"red":242},{"alpha":255,"blue":239,"green":205,"red":171}],{"choice":{"preset":{"_0":"lime"}},
    "run":"pen"},[{"alpha":255,"blue":3,"green":2,"red":1},{"alpha":255,"blue":12,"green":11,"red":10}]],
    "text":{"alignment":"leading","style":{"bold":false,"color":{"alpha":255,"blue":0,"green":0,"red":0},
    "font":"system","italic":false,"size":16,"underline":false}}}
    """

    @Test("What a person chose before the palettes is all there: the pen's row on the toolbar, the rest in palettes")
    func carriesAnOldRecord() throws {
        let read = try JSONDecoder().decode(ToolPaletteRecord.self, from: Data(Self.old.utf8))
        let tools = ToolPalette(store: MemoryPaletteStore(read))
        #expect(tools.currentTool == .ink(.ball, InkPreset(.ball, color: color(0x123456), width: .thick)), "the tools read as they were left")

        let store = MemoryColorStore()
        let book = ColorBook(store: store, carrying: tools.record, choice: .system)
        #expect(toolbar(book) == [0x141414, 0xC96A1B, 0x123456].map(color))
        #expect(book.palettes.map(\.name) == ["Everyday", "Highlighter", "Lime", "Recent"])
        #expect(book.palettes[1].colors.map(\.color) == [0xF2C200, 0xABCDEF].map(color))
        #expect(book.palettes[2].colors.map(\.color) == [0x010203, 0x0A0B0C].map(color))
        #expect(book.palettes[3].colors.map(\.color) == [0x777777, 0x888888].map(color), "the one on the toolbar is not kept twice")
        #expect(store.stored == book.record && store.saves == 1)

        // Once: what is kept is read from then on.
        book.removePalette(book.palettes[3].id)
        #expect(ColorBook(store: store, carrying: tools.record, choice: .system).palettes.count == 3)

        // The old record is as it was, for the build that wrote it.
        #expect(tools.record.swatches == read.swatches && tools.record.recentColors == read.recentColors)
    }

    @Test("One who changed nothing before the palettes has a new app's colors")
    func carriesNothing() {
        #expect(ColorRecord.carried(from: .builtIn, choice: .system) == nil)
        var untouched = ToolPaletteRecord.builtIn
        untouched.swatches = [SwatchKey(.system, .pen): Theme.slate.palette.prefix(4).map(ToolColor.init(rgba:))]
        untouched.recentColors = [.red, .cobaltBlue]
        #expect(ColorRecord.carried(from: untouched, choice: .system) == nil, "a seed written down is a seed, and those are in Everyday")
        let store = MemoryColorStore()
        _ = ColorBook(store: store, carrying: untouched, choice: .system)
        #expect(store.saves == 0)
    }

    // MARK: The highlighter

    @Test("Ink reads on a highlight of its own color, at three quarters of its contrast on white or more")
    func inkReadsOnItsOwnHighlight() {
        let book = ColorBook()
        for named in ColorPalette.named {
            let ink = named.color, seen = book.highlightShown(ToolColor(rgba: ink)).rgba
            let share = Theme.contrast(ink, seen) / Theme.contrast(ink, .white)
            #expect(share >= 0.75, "\(named.name) keeps \(share)")
        }
    }

    @Test("Every highlight is as light as any other, is seen on white, and is told from one of another hue")
    func highlightsAreEven() {
        let book = ColorBook()
        let shown = ColorPalette.named.map { (name: $0.name, seen: ColorTint(book.highlightShown(ToolColor(rgba: $0.color)).rgba)) }
        for (name, seen) in shown { #expect(abs(seen.lightness - 0.915) < 0.012, "\(name) at \(seen.lightness)") }
        // Black's is gray, and there.
        let gray = book.highlightShown(.black).rgba
        #expect(Theme.contrast(gray, .white) > 1.2)
        #expect(ColorTint(gray).vividness < 0.1)
        // Told apart: what is across the wheel in ink is so in highlights.
        func distance(_ a: String, _ b: String) -> Double {
            func seen(_ name: String) -> RGBA8 { book.highlightShown(ToolColor(rgba: ColorPalette.named.first { $0.name == name }!.color)).rgba }
            let (a, b) = (seen(a), seen(b))
            return [(a.red, b.red), (a.green, b.green), (a.blue, b.blue)].map { pow(Double($0) - Double($1), 2) }.reduce(0, +).squareRoot()
        }
        let apart = ["Yellow", "Green", "Cobalt blue", "Purple", "Red"]
        for (n, a) in apart.enumerated() { for b in apart[(n + 1)...] { #expect(distance(a, b) > 25, "\(a) and \(b): \(distance(a, b))") } }
    }

    @Test("A highlight is worked out once: the hand keeps the palette's color, and one read back off a page doesn't wash out")
    func laidOnce() {
        let book = ColorBook()
        let hand = EditorTool.ink(.highlighter, InkPreset(.highlighter, color: .cobaltBlue, width: .medium))
        let laid = book.laid(hand)
        #expect(laid.color == book.highlight(of: .cobaltBlue) && laid.color != .cobaltBlue)
        #expect(book.laid(.ink(.ball, InkPreset(.ball, color: .cobaltBlue, width: .medium))).color == .cobaltBlue)
        // Taken up again as a color, it lays what it is, give or take.
        let again = ColorTint(book.highlightShown(laid.color!).rgba), once = ColorTint(book.highlightShown(.cobaltBlue).rgba)
        #expect(abs(again.lightness - once.lightness) < 0.01 && abs(again.hue - once.hue) < 0.03)
    }

    @Test("A highlight a person sets is the highlighter's alone, wherever the color is, and Automatic takes it away")
    func ownHighlight() throws {
        let store = MemoryColorStore()
        let book = ColorBook(store: store)
        let lime = color(0xCCFF00)
        book.setHighlight(lime, of: .green)
        #expect(book.highlight(of: .green) == lime)
        #expect(book.laid(.green).ink == ToolColor.green.rgba)
        #expect(book.toolbar.first { $0.color == .green }?.highlight == lime)
        #expect(book.palettes[0].colors.first { $0.color == .green }?.highlight == lime)
        #expect(book.highlight(of: .red) == ColorBook().highlight(of: .red))
        // Copied, it goes with the color.
        let made = book.addPalette(named: "New", [.green])
        #expect(made.colors.first?.highlight == lime)
        let read = try JSONDecoder().decode(ColorRecord.self, from: JSONEncoder().encode(#require(store.stored)))
        #expect(read == book.record)
        book.setHighlight(nil, of: .green)
        #expect(book.highlight(of: .green) == ColorBook().highlight(of: .green))
        #expect(!String(decoding: try JSONEncoder().encode(book.record), as: UTF8.self).contains("highlight"), "automatic is written as no key")
    }

    // MARK: Hard to read

    @Test("A light color on white, and a dark one on dark paper, has the same hue where it reads")
    func legible() {
        let yellow = ToolColor.yellow.rgba
        #expect(Theme.contrast(yellow, .white) < 3)
        let better = InkEngine.legible(yellow, on: .white, least: 4.5)
        #expect((4.5...4.9).contains(Theme.contrast(better, .white)), "just far enough: \(Theme.contrast(better, .white))")
        #expect(abs(ColorTint(better).hue - ColorTint(yellow).hue) < 0.03)
        #expect(Theme.luminance(better) < Theme.luminance(yellow))
        let night = PageAppearance.dark.paper
        let lighter = InkEngine.legible(ToolColor.black.rgba, on: night, least: 4.5)
        #expect(Theme.contrast(lighter, night) >= 4.5 && Theme.luminance(lighter) > Theme.luminance(ToolColor.black.rgba))
        #expect(InkEngine.legible(.black, on: .white, least: 4.5) == .black, "one that reads is as it was")
    }

    // MARK: Making one

    @Test("A color picked is that color until a slider moves it, and the sliders say where it is")
    func mixing() {
        var mix = ColorMix(.cobaltBlue)
        #expect(mix.color == .cobaltBlue)
        let hue = mix.hue
        mix.shade = 0.2
        #expect(mix.color != .cobaltBlue && abs(mix.hue - hue) < 0.001 && abs(mix.shade - 0.2) < 0.001)
        for step in stride(from: 0.0, through: 1, by: 0.1) {
            mix.hue = step
            #expect(abs(mix.hue - min(step, 0.999)) < 0.002)
        }
        // A gray takes a hue when the hue is moved, and keeps the slider still
        // when it is picked.
        mix.hue = 0.6
        mix.pick(color(0x808080))
        #expect(mix.color == color(0x808080) && abs(mix.hue - 0.6) < 0.001)
        mix.hue = 0.3
        #expect(ColorTint(mix.color.rgba).vividness > 0.5)
    }

    @Test("The chart is nine hues from light to dark, each with a name")
    func theChart() {
        #expect(ColorChart.hues.count == 9 && ColorChart.hueNames.count == 9)
        for hue in ColorChart.hues {
            #expect(hue.count == ColorChart.shadeNames.count)
            let light = hue.map { ColorTint($0.rgba).lightness }
            #expect(light == light.sorted(by: >))
        }
        #expect(Set(ColorChart.hues.flatMap(\.self)).count == 45)
    }

    @Test("A photo's colors are its own, the one there is most of first, and no more than asked for")
    func photoColors() {
        let sky = RGBA8(red: 80, green: 150, blue: 220, alpha: 255), sand = RGBA8(red: 220, green: 190, blue: 120, alpha: 255)
        let pixels = Array(repeating: sky, count: 700) + Array(repeating: sand, count: 300)
        let found = InkEngine.photoColors(pixels, most: 6)
        #expect(found.count == 2)
        for (got, meant) in zip(found, [sky, sand]) {
            #expect(abs(Int(got.red) - Int(meant.red)) < 8 && abs(Int(got.green) - Int(meant.green)) < 8 && abs(Int(got.blue) - Int(meant.blue)) < 8)
        }
        #expect(InkEngine.photoColors([], most: 6).isEmpty)
    }
}
