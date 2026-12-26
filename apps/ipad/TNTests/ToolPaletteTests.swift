import Foundation
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook

/// A store that keeps the record in memory.
///
/// The production conformer is the app's, over `UserDefaults`. Nothing here
/// touches it: a test that wrote a real preference would leave the machine
/// it ran on holding state the next run reads back.
final class MemoryPaletteStore: ToolPaletteStore, @unchecked Sendable {
    private let lock = NSLock()
    private var record: ToolPaletteRecord?
    private var saveCount = 0
    /// Set to fail every load, which is what an unreadable preference looks
    /// like from inside the palette.
    private var isUnreadable = false

    init(_ record: ToolPaletteRecord? = nil) { self.record = record }

    func load() -> ToolPaletteRecord? {
        lock.withLock { isUnreadable ? nil : record }
    }

    func save(_ record: ToolPaletteRecord) {
        lock.withLock {
            self.record = record
            saveCount += 1
        }
    }

    var stored: ToolPaletteRecord? { lock.withLock { record } }
    /// How many times the palette has written, which is how a test says
    /// that a report changing nothing touched nothing.
    var saves: Int { lock.withLock { saveCount } }

    func makeUnreadable() { lock.withLock { isUnreadable = true } }
}

extension EditorTool {
    /// The erasers at one of the bar's widths, and the stroke eraser at
    /// its middle one: the three as a test spells them.
    static func standardEraser(_ width: ToolWidth) -> EditorTool {
        .erase(.standard(diameter: EraserMode.standard.diameter(width)))
    }

    static func precisionEraser(_ width: ToolWidth) -> EditorTool {
        .erase(.precision(diameter: EraserMode.precision.diameter(width)))
    }

    static func strokeEraserSized(_ width: ToolWidth) -> EditorTool {
        .erase(.stroke(diameter: EraserMode.stroke.diameter(width)))
    }

    static let strokeEraser = EditorTool.strokeEraserSized(.medium)
}

@Suite("Tool palette")
@MainActor
struct ToolPaletteTests {
    private func swatch(_ red: UInt8) -> ToolColor {
        ToolColor(rgba: RGBA8(red: red, green: 0x44, blue: 0x55, alpha: 0xFF))
    }

    // MARK: Opening

    @Test("An empty store opens on the built-in default")
    func anEmptyStoreIsTheBuiltInDefault() {
        let palette = ToolPalette(store: MemoryPaletteStore())
        #expect(palette.lastKind == .ink(.fountain))
        #expect(palette.currentTool == .ink(.fountain, InkPreset(.fountain, color: .black, width: .medium)))
        #expect(palette.inks[.highlighter] == InkPreset(.highlighter, color: .yellow, width: .medium))
        #expect(palette.eraserMode == .stroke)
        #expect(palette.eraser(for: .stroke) == .stroke(diameter: 60))
        #expect(palette.eraser(for: .standard) == .standard(diameter: 60))
        #expect(palette.eraser(for: .precision) == .precision(diameter: 60))
        #expect(EraserMode.sizes.presets == [30, 60, 120] && EraserMode.sizes.range == 30...120)
        #expect(palette.lassoTool == .lasso(.freehand))
    }

    @Test("A record the store cannot read is the built-in default")
    func anUnreadableRecordIsTheBuiltInDefault() {
        let store = MemoryPaletteStore()
        let first = ToolPalette(store: store)
        first.remember(.ink(.ball, InkPreset(.ball, color: swatch(0xC4), width: .thick)))
        store.makeUnreadable()

        let second = ToolPalette(store: store)
        #expect(second.lastKind == .ink(.fountain))
        #expect(second.currentTool == .ink(.fountain, InkPreset(.fountain, color: .black, width: .medium)))
        #expect(second.inks[.ball] == InkPreset(.ball, color: .black, width: .medium))
    }

    @Test("A record written before a kind joined the bar keeps everything it saved")
    func aNewInkKindKeepsTheSavedPalette() {
        // One of the two places a saved record may be short of this build:
        // the missing kind gets its built-in preset, and the presets and the
        // recents the person kept are not reset for it.
        let older = ToolPaletteRecord(
            lastKind: .ink(.fountain),
            inks: [.fountain: InkPreset(.fountain, color: swatch(0xC4), width: .thick)],
            eraserMode: .standard,
            strokeEraser: 14,
            standardEraser: 6,
            precisionEraser: 2,
            lassoShape: .freehand,
            recentColors: [swatch(0xC4)],
            text: .body,
            swatches: [:]
        )
        let palette = ToolPalette(store: MemoryPaletteStore(older))
        #expect(palette.currentTool == .ink(.fountain, InkPreset(.fountain, color: swatch(0xC4), width: .thick)))
        #expect(palette.eraserTool == .standardEraser(.thin))
        #expect(palette.eraserOptions == .builtIn)
        #expect(Set(ToolPaletteRecord.builtIn.inks.keys) == Set(InkKind.allCases))
        for kind in [InkKind.ball, .highlighter] {
            #expect(palette.inks[kind] == ToolPaletteRecord.builtIn.inks[kind])
        }
    }

    @Test("A second palette over one store opens on everything the first left")
    func aSecondPaletteRestoresTheFirst() {
        let store = MemoryPaletteStore()
        let first = ToolPalette(store: store)
        first.remember(.ink(.highlighter, InkPreset(.highlighter, color: swatch(0x7A), width: .thin)))
        first.remember(.precisionEraser(.thick))
        first.remember(.standardEraser(.thick))
        first.remember(.ink(.ball, InkPreset(.ball, color: swatch(0xE0), width: .thick)))

        let second = ToolPalette(store: store)
        #expect(second.lastKind == .ink(.ball))
        #expect(second.currentTool == .ink(.ball, InkPreset(.ball, color: swatch(0xE0), width: .thick)))
        #expect(second.inks[.highlighter] == InkPreset(.highlighter, color: swatch(0x7A), width: .thin))
        #expect(second.eraserMode == .standard)
        #expect(second.eraser(for: .precision) == .precision(diameter: EraserMode.precision.diameter(.thick)))
        #expect(second.eraserTool == .standardEraser(.thick))
    }

    // MARK: remember

    @Test("Remembering a pen writes the pen slot and nothing else")
    func rememberingAPenWritesOnlyThePenSlot() {
        let palette = ToolPalette(store: MemoryPaletteStore())
        let before = palette.inks

        palette.remember(.ink(.fountain, InkPreset(.fountain, color: swatch(0x1A), width: .thick)))

        #expect(palette.inks[.fountain] == InkPreset(.fountain, color: swatch(0x1A), width: .thick))
        #expect(palette.inks[.ball] == before[.ball])
        #expect(palette.inks[.highlighter] == before[.highlighter])
        #expect(palette.lastKind == .ink(.fountain))
    }

    @Test("Remembering an eraser records its mode, and each eraser keeps its own size")
    func rememberingAnEraserKeepsEachSize() {
        let palette = ToolPalette(store: MemoryPaletteStore())
        palette.remember(.erase(.standard(diameter: 31)))
        #expect(palette.eraserMode == .standard)
        #expect(palette.lastKind == .eraser)

        palette.remember(.erase(.precision(diameter: 1.5)))
        #expect(palette.eraserMode == .precision)
        #expect(palette.eraser(for: .standard) == .standard(diameter: 31), "one size does not write the other")

        palette.remember(.strokeEraserSized(.thick))
        #expect(palette.eraserMode == .stroke)
        #expect(palette.eraser(for: .stroke) == .stroke(diameter: EraserMode.stroke.diameter(.thick)))
        palette.remember(.strokeEraser)
        // The sizes the person chose are still there for the way back.
        #expect(palette.eraser(for: .standard) == .standard(diameter: 31))
        #expect(palette.eraser(for: .precision) == .precision(diameter: 1.5))
        #expect(palette.eraserTool == .strokeEraser)
    }

    @Test("A pen's continuous width and settings round-trip through the store")
    func aPensWidthAndSettingsRoundTrip() {
        let store = MemoryPaletteStore()
        var preset = InkPreset(.fountain, color: swatch(0x21), width: .medium)
        preset.widthMicrometres = 1_250
        preset.tuning.stabilization = 640
        preset.tuning.tipSharpness = 0
        ToolPalette(store: store).remember(.ink(.fountain, preset))

        let reopened = ToolPalette(store: store)
        #expect(reopened.inks[.fountain] == preset)
        #expect(reopened.widths.width(of: reopened.currentTool) == nil, "1.25 mm sits on no width")
        let pen = InkKind.fountain.pen(preset)
        #expect(pen.widthMicrometres == 1_250 && pen.stabilization == 640 && pen.tipSharpness == 0)
    }

    @Test("A record from before the widths could be set reads, and keeps every width it holds")
    func aRecordWithoutWidthsReads() throws {
        // A record written without the three sets, as every record before
        // them was: its widths are the seeds, and nothing else changes.
        var saved = ToolPaletteRecord.builtIn
        saved.inks[.ball]?.widthMicrometres = InkKind.ball.micrometres(.thick)
        let data = try PropertyListEncoder().encode(saved)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["penWidths"] == nil && plist["highlighterWidths"] == nil && plist["eraserWidths"] == nil,
                "a set nobody changed is not written")
        let decoded = try PropertyListDecoder().decode(ToolPaletteRecord.self, from: data)
        let palette = ToolPalette(store: MemoryPaletteStore(decoded))
        #expect(palette.widths == .builtIn)
        #expect(palette.inks[.ball]?.widthMicrometres == 600, "a ball pen saved at its old thick keeps it")
        #expect(palette.widths.width(of: palette.tool(for: .ball)) == nil, "and sits between the pen's widths until one is tapped")
    }

    @Test("Eraser sizes an earlier build kept under a fingertip come up to the least, and the rest of the palette stays")
    func tinyErasersComeUp() {
        var saved = ToolPaletteRecord.builtIn
        saved.strokeEraser = 14
        saved.standardEraser = 2
        saved.precisionEraser = 45
        saved.eraserWidths = [6, 14, 40]
        saved.recentColors = [swatch(0xC4)]
        #expect(!saved.isDrawable, "as saved, this build cannot read it")
        let palette = ToolPalette(store: MemoryPaletteStore(saved))
        #expect(palette.eraser(for: .stroke) == .stroke(diameter: 30))
        #expect(palette.eraser(for: .standard) == .standard(diameter: 30))
        #expect(palette.eraser(for: .precision) == .precision(diameter: 45), "a size in the range stays")
        #expect(palette.widths.eraser == [30, 30, 40])
        #expect(palette.record.recentColors == [swatch(0xC4)], "nothing else was lost")
        saved.eraserWidths = [1, 14, 40]
        #expect(!saved.raisingErasers().isDrawable, "a width no build allowed is not mended")
    }

    @Test("A width set outside its run is a record this build cannot read")
    func aWidthOutsideItsRunIsUnreadable() {
        var record = ToolPaletteRecord.builtIn
        record.penWidths = [300, 450, 9_000]
        #expect(!record.isDrawable)
        record.penWidths = [300, 450]
        #expect(!record.isDrawable, "three widths, never two")
        record.penWidths = nil
        record.eraserWidths = [30, 60, 0]
        #expect(!record.isDrawable)
        record.eraserWidths = [30, 60, 300]
        #expect(!record.isDrawable)
        record.eraserWidths = [30, 60, 100]
        #expect(record.isDrawable)
        let palette = ToolPalette(store: MemoryPaletteStore({ var r = ToolPaletteRecord.builtIn; r.highlighterWidths = [0, 1, 2]; return r }()))
        #expect(palette.widths == .builtIn, "the whole of it is the built-in")
    }

    @Test("A record holding a pen or an eraser the tools cannot draw with opens on the built-in, whole")
    func anUndrawableRecordIsTheBuiltInDefault() {
        var tooWide = ToolPaletteRecord.builtIn
        tooWide.lastKind = .ink(.ball)
        tooWide.recentColors = [swatch(0x40)]
        tooWide.inks[.ball]?.widthMicrometres = 50_001
        var overRange = ToolPaletteRecord.builtIn
        overRange.recentColors = [swatch(0x40)]
        overRange.inks[.brush]?.tuning.pressureSensitivity = 1_001
        var noSize = ToolPaletteRecord.builtIn
        noSize.recentColors = [swatch(0x40)]
        noSize.precisionEraser = 0
        var notANumber = ToolPaletteRecord.builtIn
        notANumber.recentColors = [swatch(0x40)]
        notANumber.standardEraser = .nan
        var noStrokeSize = ToolPaletteRecord.builtIn
        noStrokeSize.recentColors = [swatch(0x40)]
        noStrokeSize.strokeEraser = -1
        for record in [tooWide, overRange, noSize, notANumber, noStrokeSize] {
            #expect(!record.isDrawable)
            let palette = ToolPalette(store: MemoryPaletteStore(record))
            #expect(palette.record == .builtIn, "nothing of it is kept")
        }
        #expect(ToolPaletteRecord.builtIn.isDrawable)
    }

    @Test("A saved record round-trips through a property list, and one in an older shape is unreadable")
    func theRecordRoundTripsAndAnOlderShapeIsRefused() throws {
        var record = ToolPaletteRecord.builtIn
        record.eraserMode = .precision
        record.precisionEraser = 3.5
        record.inks[.brush]?.widthMicrometres = 2_300
        let bytes = try PropertyListEncoder().encode(record)
        #expect(try PropertyListDecoder().decode(ToolPaletteRecord.self, from: bytes) == record)

        // Today's record as the build before this one wrote it: two eraser
        // modes and one pixel width, and presets with a named width.
        var older = try #require(
            try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any]
        )
        older["eraserMode"] = "pixel"
        older["pixelEraserWidth"] = "thin"
        older.removeValue(forKey: "strokeEraser")
        older.removeValue(forKey: "standardEraser")
        older.removeValue(forKey: "precisionEraser")
        let olderBytes = try PropertyListSerialization.data(fromPropertyList: older, format: .binary, options: 0)
        #expect(throws: DecodingError.self) { try PropertyListDecoder().decode(ToolPaletteRecord.self, from: olderBytes) }
    }

    /// `remember` and `EditorTool.kind` each map a tool to its kind, the one
    /// for what a tab opens on and the other for which cap the bar sinks.
    /// This holds them to one answer.
    @Test("Remembering a tool writes the kind the tool says it is, and opens on that tool again")
    func rememberingWritesTheToolsKind() {
        let palette = ToolPalette(store: MemoryPaletteStore())
        let tools: [EditorTool] = InkKind.allCases.map { .ink($0, InkPreset($0, color: swatch(0x3C), width: .thin)) }
            + [.strokeEraser, .standardEraser(.thick), .precisionEraser(.thin), .text(.body, .center)]
        for tool in tools {
            palette.remember(tool)
            #expect(palette.lastKind == tool.kind, "\(tool)")
            #expect(palette.currentTool == tool, "\(tool)")
        }
    }

    @Test("One tool change is one write, and opening writes nothing")
    func oneToolChangeIsOneWrite() {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        #expect(store.saves == 0)

        palette.remember(.ink(.ball, InkPreset(.ball, color: swatch(0x2B), width: .thin)))
        #expect(store.saves == 1)
        palette.remember(.standardEraser(.thick))
        #expect(store.saves == 2)
        palette.remember(.text(.body, .center))
        #expect(store.saves == 3)
        #expect(store.stored == palette.record)
    }

    @Test("Remembering a lasso leaves the palette alone and writes nothing")
    func rememberingALassoWritesNothing() {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        palette.remember(.ink(.ball, InkPreset(.ball, color: swatch(0x2B), width: .thin)))
        let written = store.stored

        palette.remember(.lasso(.freehand))

        #expect(palette.lastKind == .ink(.ball))
        #expect(store.stored == written)
    }

    @Test("A lasso's shape is kept, and never the lasso as what a tab opens on")
    func aLassoShapeIsKept() {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        #expect(palette.lassoTool == .lasso(.freehand), "a loop by hand, as it comes")

        palette.remember(.lasso(.rectangle))
        #expect(palette.lassoTool == .lasso(.rectangle))
        #expect(store.stored?.lassoShape == .rectangle)
        #expect(palette.lastKind == ToolPaletteRecord.builtIn.lastKind)
        #expect(ToolPalette(store: store).lassoTool == .lasso(.rectangle), "the next launch draws a box")
    }

    @Test("Remembering text writes the text slot and the last kind")
    func rememberingTextWritesTheTextSlot() {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        let bold = TextStyle(font: .system, size: 24, bold: true, italic: false, underline: false, color: RGBA8(red: 9, green: 8, blue: 7, alpha: 0xFF))

        palette.remember(.text(bold, .center))

        #expect(palette.text == TextPreset(style: bold, alignment: .center))
        #expect(palette.lastKind == .text)
        #expect(palette.currentTool == .text(bold, .center))
        #expect(store.stored?.text == TextPreset(style: bold, alignment: .center))

        // A second palette over the store opens on text.
        #expect(ToolPalette(store: store).currentTool == .text(bold, .center))
    }

    // MARK: The eraser's options

    @Test("The eraser's options round-trip, and set back to how they come are written as no key")
    func theEraserOptionsRoundTrip() throws {
        let palette = ToolPalette(store: MemoryPaletteStore())
        #expect(palette.eraserOptions == .builtIn)
        for options in [EraserOptions(highlighterOnly: true, switchesBack: false), EraserOptions(highlighterOnly: true, switchesBack: true)] {
            palette.setEraserOptions(options)
            #expect(palette.eraserOptions == options)
            let data = try PropertyListEncoder().encode(palette.record)
            let read = try PropertyListDecoder().decode(ToolPaletteRecord.self, from: data)
            #expect(read.eraserOptions == options)
        }
        palette.setEraserOptions(.builtIn)
        #expect(palette.record.eraserOptions == nil)
    }

    @Test("A record written before the options and before pen gestures left the palette reads as it was")
    func anOlderRecordStillReads() throws {
        var plist = try #require(try PropertyListSerialization.propertyList(
            from: try PropertyListEncoder().encode(ToolPaletteRecord.builtIn), format: nil
        ) as? [String: Any])
        // The field the gesture bindings were kept in, which this build
        // neither writes nor needs.
        plist["gestures"] = ["scribble", "erase"]
        let bytes = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        let read = try PropertyListDecoder().decode(ToolPaletteRecord.self, from: bytes)
        #expect(read == ToolPaletteRecord.builtIn)
    }

    @Test("A record missing any one key does not decode, so nothing is filled in")
    func droppingAnyKeyRefusesTheRecord() throws {
        // The store turns the throw into no record, and an unreadable
        // record opens on the built-in whole: no field is patched from it.
        let data = try PropertyListEncoder().encode(ToolPaletteRecord.builtIn)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        // Every field but the three sets of widths and the two of their lines, the eraser's options, how
        // text is typed, paint bucket's color, tape's and the last note's, and
        // the look of the last shape and the last arrow, which are optional and written only once a person sets one: nil is no key.
        #expect(plist.count == Mirror(reflecting: ToolPaletteRecord.builtIn).children.count - 12)
        for key in plist.keys {
            var short = plist
            short.removeValue(forKey: key)
            let bytes = try PropertyListSerialization.data(fromPropertyList: short, format: .binary, options: 0)
            #expect(throws: (any Error).self, "a record without \(key)") {
                try PropertyListDecoder().decode(ToolPaletteRecord.self, from: bytes)
            }
        }
    }

    @Test("The eraser's options are kept: a second palette opens on what was set")
    func theEraserOptionsAreKept() {
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        let options = EraserOptions(highlighterOnly: true, switchesBack: true)
        palette.setEraserOptions(options)
        #expect(store.stored?.eraserOptions == options)
        #expect(ToolPalette(store: store).eraserOptions == options)
        palette.setEraserOptions(.builtIn)
        #expect(store.stored?.eraserOptions == nil, "as they come is no key")
        #expect(ToolPalette(store: store).eraserOptions == .builtIn)
    }
}

