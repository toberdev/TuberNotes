import Foundation
import Observation
import TNCore
import TNModel
import TNNotebook

/// Which run of swatches, in a build before the palettes: the theme choice it
/// belonged to, and whether it was the pen's or the highlighter's. Read once,
/// for the colors a person chose there (`ColorRecord.carried`).
package struct SwatchKey: Hashable, Sendable, Codable {
    package enum Run: String, Hashable, Sendable, Codable {
        case pen, highlighter
    }

    package let choice: ThemeChoice
    package let run: Run

    package init(_ choice: ThemeChoice, _ run: Run) {
        self.choice = choice
        self.run = run
    }
}

/// The whole palette as one value, for the store.
///
/// One value, not five keys: a partial write can only ever lose the lot,
/// which the built-in default covers, rather than leave two fields
/// disagreeing about which tool is in hand. The decoder is the synthesized
/// one, so a record missing any key is unreadable whole and the palette
/// opens on `builtIn`.
package struct ToolPaletteRecord: Equatable, Sendable, Codable {
    package var lastKind: ToolPalette.Kind
    /// One of the two places a saved record may be short of this build: a
    /// map without a kind is still a map, and `ToolPalette.init` gives the
    /// missing kind its built-in preset rather than resetting the rest.
    package var inks: [InkKind: InkPreset]
    /// Which eraser the person last used, so the eraser's cap restores it
    /// rather than a fixed default.
    package var eraserMode: EraserMode
    /// Each eraser's own size, points across on the glass, kept while the other
    /// modes are in hand.
    package var strokeEraser: Double
    package var standardEraser: Double
    package var precisionEraser: Double
    /// Which way the lasso is drawn, a loop or a box, as its menu last left
    /// it.
    package var lassoShape: LassoShape
    /// The colors last written with, and the runs of swatches a person changed,
    /// from a build before the palettes. Never written now, and kept so that a
    /// record from before reads here and one from here reads there.
    package var recentColors: [ToolColor]
    package var text: TextPreset
    /// The eraser's options, from its menu; nil, written as no key, is
    /// both as they come (`EraserOptions.builtIn`), so a record from before
    /// the options reads as that.
    package var eraserOptions: EraserOptions?
    package var swatches: [SwatchKey: [ToolColor]]
    /// The bar's three widths for the pens, the highlighter and the
    /// erasers, each only once a person has set one of them from the bar:
    /// nil, written as no key, is the set as it comes (`ToolWidths.builtIn`),
    /// so a record from before the widths could be set reads as that.
    package var penWidths: [UInt32]?
    package var highlighterWidths: [UInt32]?
    package var eraserWidths: [Double]?
    /// How the line of each of those is drawn, for the pens and the
    /// highlighter; nil, written as no key, while all three are solid.
    package var penLines: [LineLook]?
    package var highlighterLines: [LineLook]?
    /// How the text tool types; nil, written as no key, is wherever it is
    /// tapped, so a record from before there was a choice reads as that.
    package var textMode: TextMode?
    /// The color paint bucket last filled with; nil, written as no key, until
    /// one is picked.
    package var bucket: ToolColor?
    /// The color of the tape last laid, or picked; nil, written as no key,
    /// for the first of its three.
    package var tape: ToolColor?
    /// The color of the sticky note last put on a page, or colored; nil,
    /// written as no key, for the first of its five.
    package var sticky: ToolColor?
    /// What the last shape and the last arrow looked like; nil, written as no
    /// key, until one is changed from its card.
    package var shape: ShapeLook?
    package var arrow: ArrowLook?

    package init(
        lastKind: ToolPalette.Kind,
        inks: [InkKind: InkPreset],
        eraserMode: EraserMode,
        strokeEraser: Double,
        standardEraser: Double,
        precisionEraser: Double,
        lassoShape: LassoShape,
        recentColors: [ToolColor],
        text: TextPreset,
        swatches: [SwatchKey: [ToolColor]],
        eraserOptions: EraserOptions? = nil,
        penWidths: [UInt32]? = nil,
        highlighterWidths: [UInt32]? = nil,
        eraserWidths: [Double]? = nil,
        penLines: [LineLook]? = nil,
        highlighterLines: [LineLook]? = nil,
        textMode: TextMode? = nil,
        bucket: ToolColor? = nil,
        tape: ToolColor? = nil,
        sticky: ToolColor? = nil,
        shape: ShapeLook? = nil,
        arrow: ArrowLook? = nil
    ) {
        self.shape = shape
        self.arrow = arrow
        self.textMode = textMode
        self.bucket = bucket
        self.tape = tape
        self.sticky = sticky
        self.lastKind = lastKind
        self.inks = inks
        self.eraserMode = eraserMode
        self.strokeEraser = strokeEraser
        self.standardEraser = standardEraser
        self.precisionEraser = precisionEraser
        self.lassoShape = lassoShape
        self.recentColors = recentColors
        self.text = text
        self.eraserOptions = eraserOptions
        self.swatches = swatches
        self.penWidths = penWidths
        self.highlighterWidths = highlighterWidths
        self.eraserWidths = eraserWidths
        self.penLines = penLines
        self.highlighterLines = highlighterLines
    }

    /// The bar's three sets of widths, each the person's or its seed.
    package var widths: ToolWidths {
        let seed = ToolWidths.builtIn
        return ToolWidths(
            pen: penWidths ?? seed.pen, highlighter: highlighterWidths ?? seed.highlighter, eraser: eraserWidths ?? seed.eraser,
            penLines: penLines ?? seed.penLines, highlighterLines: highlighterLines ?? seed.highlighterLines
        )
    }

    /// What a first launch opens on, and what an unreadable preference
    /// falls back to.
    package static let builtIn = ToolPaletteRecord(
        lastKind: .ink(.fountain),
        inks: [
            .fountain: InkPreset(.fountain, color: .black, width: .medium),
            .ball: InkPreset(.ball, color: .black, width: .medium),
            .brush: InkPreset(.brush, color: .black, width: .medium),
            .highlighter: InkPreset(.highlighter, color: .yellow, width: .medium),
        ],
        eraserMode: .stroke,
        strokeEraser: EraserMode.stroke.diameter(.medium),
        standardEraser: EraserMode.standard.diameter(.medium),
        precisionEraser: EraserMode.precision.diameter(.medium),
        lassoShape: .freehand,
        recentColors: [],
        text: .body,
        swatches: [:]
    )

    /// Whether every value the record holds is one the tools can draw with:
    /// each preset a pen the engine draws, and each eraser a size a sweep
    /// takes. A record that decodes and fails this was written by hand or by
    /// another build, and is read as unreadable, whole, as one that does not
    /// decode is: a field mended here would be a shape this build never
    /// wrote, and a value let through traps at the first stroke.
    /// The record with every eraser size an earlier build allowed and this
    /// one does not, from 2 points up to today's least, brought up to that
    /// least: the sizes became sizes on the glass and started at a
    /// fingertip, and a person's tiny eraser should come up, not cost them
    /// the rest of their palette. Nothing else is mended.
    package func raisingErasers() -> ToolPaletteRecord {
        let least = EraserMode.sizes.range.lowerBound
        func raised(_ size: Double) -> Double {
            size >= EraserMode.earlierLeast && size < least ? least : size
        }
        var next = self
        next.strokeEraser = raised(strokeEraser)
        next.standardEraser = raised(standardEraser)
        next.precisionEraser = raised(precisionEraser)
        next.eraserWidths = eraserWidths?.map(raised)
        return next
    }

    package var isDrawable: Bool {
        inks.allSatisfy { $0.key.pen($0.value).isValid }
            && [strokeEraser, standardEraser, precisionEraser].allSatisfy { $0.isFinite && $0 > 0 }
            && widths.isValid
    }
}

/// Persistence for the palette. `TNEditor` names it; the app conforms.
///
/// A protocol rather than the API itself, because `UserDefaults` inside a
/// module would widen what `TNEditor` is: the binding and the editor view
/// model. The one production conformer is the app's
/// `PreferenceDefaults<ToolPaletteRecord>`.
package protocol ToolPaletteStore: Sendable {
    func load() -> ToolPaletteRecord?
    func save(_ record: ToolPaletteRecord)
}

/// What the person keeps between notebooks: a preset per ink kind, an
/// eraser mode, and which kind of tool a new tab opens on. The colors on offer
/// are `ColorBook`'s.
///
/// One writer. Views read it and the view model calls its methods. Every
/// field holds the attributes of a tool, never a tool, so the slots cannot
/// disagree with their keys.
@MainActor @Observable package final class ToolPalette {
    /// Which kind of tool a new tab opens on, and what the bar's caps ask
    /// for. Lasso is not a member, nor are paint bucket and tape: a tab that
    /// opened on one is a tab you cannot write in. The tool itself is rebuilt from the slots by
    /// `currentTool`.
    package enum Kind: Equatable, Sendable, Codable {
        case ink(InkKind)
        case eraser
        case text
    }

    /// Everything the palette keeps, written to the store whole each time
    /// it changes, so one change is one write.
    private(set) var record: ToolPaletteRecord {
        didSet { store.save(record) }
    }

    package var lastKind: Kind { record.lastKind }

    /// What another iPad is given: everything but which tool is in hand,
    /// which is this one's own.
    package var carried: ToolPaletteRecord {
        var carried = record
        carried.lastKind = ToolPaletteRecord.builtIn.lastKind
        return carried
    }

    /// Takes what another iPad set, all of it or, when it cannot be drawn
    /// here, none.
    package func adopt(_ carried: ToolPaletteRecord) -> Bool {
        var next = carried.raisingErasers()
        guard next.isDrawable else { return false }
        next.inks = ToolPaletteRecord.builtIn.inks.merging(next.inks) { _, came in came }
        next.lastKind = record.lastKind
        if next != record { record = next }
        return true
    }

    package var inks: [InkKind: InkPreset] { record.inks }
    package var eraserMode: EraserMode { record.eraserMode }
    /// The style and alignment the text tool last typed with.
    package var text: TextPreset { record.text }
    /// How it types, and the whole of what a new text begins with.
    package var textMode: TextMode { record.textMode ?? .free }
    package var typing: TextTyping { TextTyping(style: text.style, alignment: text.alignment, mode: textMode) }
    /// The eraser's options, the same for every mode.
    package var eraserOptions: EraserOptions { record.eraserOptions ?? .builtIn }

    @ObservationIgnored private let store: any ToolPaletteStore

    package init(store: any ToolPaletteStore) {
        self.store = store
        var record = store.load().map { $0.raisingErasers() }.flatMap { $0.isDrawable ? $0 : nil } ?? .builtIn
        record.inks = ToolPaletteRecord.builtIn.inks.merging(record.inks) { _, saved in saved }
        self.record = record
    }

    // MARK: The tools it names

    /// The tool `lastKind` names, built from the slots.
    package var currentTool: EditorTool { tool(for: lastKind) }

    /// The tool a kind restores, built from its slot.
    package func tool(for kind: Kind) -> EditorTool {
        switch kind {
        case .ink(let ink): tool(for: ink)
        case .eraser: eraserTool
        case .text: textTool
        }
    }

    /// Paint bucket, in the color it last had. The first is the toolbar's first
    /// after black: an area in the ink's own black hides the lines round it.
    package var bucketTool: EditorTool { .bucket(record.bucket ?? .cobaltBlue) }

    /// Tape, in the color it last had.
    package var tapeTool: EditorTool { .tape(record.tape ?? ToolColor(rgba: TapeLayer.colors[0])) }

    /// What the next sticky note is made of, by the same rule.
    package var stickyColor: RGBA8 { record.sticky.flatMap { StickyNote.colors.contains($0.rgba) ? $0.rgba : nil } ?? StickyNote.colors[0] }

    package func usedSticky(_ color: RGBA8) {
        guard StickyNote.colors.contains(color), color != stickyColor else { return }
        record.sticky = ToolColor(rgba: color)
    }

    /// What the next shape and the next arrow look like.
    package var shapeLook: ShapeLook { record.shape ?? ShapeLook(border: ToolColor.black.rgba) }
    package var arrowLook: ArrowLook { record.arrow ?? ArrowLook(color: ToolColor.black.rgba) }

    package func usedLook(of layer: Layer) {
        if let look = layer.shapeLook, look != shapeLook { record.shape = look }
        if let look = layer.arrowLook, look != arrowLook { record.arrow = look }
    }

    /// Whether `change` is one only an arrow has, which the next one takes.
    func usedForArrows(_ change: ShapeChange) -> Bool {
        var look = arrowLook
        switch change {
        case .route(let route): look.route = route
        case .twoHeaded(let isTwoHeaded): look.isTwoHeaded = isTwoHeaded
        case .fill, .color, .line: return false
        }
        if look != arrowLook { record.arrow = look }
        return true
    }

    package var textTool: EditorTool { .text(text.style, text.alignment) }

    package func tool(for kind: InkKind) -> EditorTool {
        guard let preset = inks[kind] else {
            TNPrecondition.fail("the palette has no slot for \(kind), which builtIn and init's merge guarantee")
        }
        return .ink(kind, preset)
    }

    /// A kind of the pen taken up from `held`, the pen in hand or held last:
    /// its own settings, with the pen's colour, width and line, so another kind is
    /// the same pen with another nib. The highlighter is a tool of its own
    /// and keeps its own (decided 18 December 2026, the maintainer's second
    /// walkthrough).
    package func pen(_ kind: InkKind, like held: InkPreset) -> EditorTool {
        guard kind.isPen, case .ink(_, var preset) = tool(for: kind) else { return tool(for: kind) }
        preset.color = held.color
        preset.widthMicrometres = held.widthMicrometres
        preset.line = held.line
        return .ink(kind, preset)
    }

    /// The bar's three widths for each tool that takes one.
    package var widths: ToolWidths { record.widths }

    package var eraserTool: EditorTool { .erase(eraser(for: eraserMode)) }

    /// The lasso, drawn the way its menu last left it.
    package var lassoTool: EditorTool { .lasso(record.lassoShape) }

    /// A mode's eraser at the size the palette keeps for it.
    package func eraser(for mode: EraserMode) -> Eraser {
        switch mode {
        case .stroke: .sized(.stroke, diameter: record.strokeEraser)
        case .standard: .sized(.standard, diameter: record.standardEraser)
        case .precision: .sized(.precision, diameter: record.precisionEraser)
        }
    }

    // MARK: What it is told

    package func setTextMode(_ mode: TextMode) {
        guard mode != textMode else { return }
        record.textMode = mode == .free ? nil : mode
    }

    /// The style last picked while typing. The tool in hand stays: a text
    /// typed from a double tap is typed with a pen in it.
    package func rememberTyping(_ style: TextStyle, _ alignment: TextAlignment) {
        let next = TextPreset(style: style, alignment: alignment)
        guard next != record.text else { return }
        record.text = next
    }

    package func remember(_ tool: EditorTool) {
        // Changed on a copy and assigned once: a tool is a slot and a kind,
        // and two assignments would be two writes.
        var next = record
        switch tool {
        case .ink(let kind, let preset):
            next.inks[kind] = preset
            next.lastKind = .ink(kind)
        case .erase(let eraser):
            next.eraserMode = eraser.mode
            switch eraser {
            case .stroke(let diameter): next.strokeEraser = diameter
            case .standard(let diameter): next.standardEraser = diameter
            case .precision(let diameter): next.precisionEraser = diameter
            }
            next.lastKind = .eraser
        case .text(let style, let alignment):
            next.text = TextPreset(style: style, alignment: alignment)
            next.lastKind = .text
        case .bucket(let color):
            // Not a `Kind`, as the lasso is not.
            guard color != record.bucket else { return }
            next.bucket = color
        case .tape(let color):
            guard color != record.tape else { return }
            next.tape = color
        case .lasso(let shape):
            // The lasso is not a `Kind`, so a tab never opens on it; only its
            // shape is kept, and only a change of it is written.
            guard shape != record.lassoShape else { return }
            next.lassoShape = shape
        }
        record = next
    }

    // MARK: The widths

    /// One of the bar's widths set to another size, from the popover off
    /// it, in the run's unit: millimetres for the pen and the highlighter,
    /// points across on the glass for the erasers. The width is that size from now
    /// on for every tool that shares the set, and each tool the palette
    /// holds that sat on the old size moves with it, so the width it was on
    /// is still the one held. One write. A set set back to its seed is
    /// written as no set.
    package func resize(_ width: ToolWidth, in run: WidthRun, to size: Double) {
        TNPrecondition.require(size.isFinite && run.range.contains(size), "a \(run) width of \(size), outside \(run.range)")
        var next = record
        let seed = ToolWidths.builtIn
        switch run {
        case .pen, .highlighter:
            let micrometres = UInt32((size * 1000).rounded())
            var set = run == .pen ? next.widths.pen : next.widths.highlighter
            let old = set[width.index]
            guard old != micrometres else { return }
            set[width.index] = micrometres
            let line = (run == .pen ? next.widths.penLines : next.widths.highlighterLines)[width.index]
            for kind in InkKind.allCases where kind.widthRun == run && next.inks[kind]?.widthMicrometres == old && next.inks[kind]?.line == line {
                next.inks[kind]?.widthMicrometres = micrometres
            }
            if run == .pen {
                next.penWidths = set == seed.pen ? nil : set
            } else {
                next.highlighterWidths = set == seed.highlighter ? nil : set
            }
        case .eraser:
            var set = next.widths.eraser
            let old = set[width.index]
            guard old != size else { return }
            set[width.index] = size
            if next.strokeEraser == old { next.strokeEraser = size }
            if next.standardEraser == old { next.standardEraser = size }
            if next.precisionEraser == old { next.precisionEraser = size }
            next.eraserWidths = set == seed.eraser ? nil : set
        }
        record = next
    }

    /// One of the bar's widths drawn solid, dashed or dotted, by `resize`'s
    /// rule: for every tool that shares the set, and with it each that sat on
    /// the width.
    package func setLine(_ line: LineLook, on width: ToolWidth, in run: WidthRun) {
        TNPrecondition.require(run != .eraser, "an eraser has no line")
        var next = record
        let widths = next.widths
        var set = run == .pen ? widths.penLines : widths.highlighterLines
        let old = set[width.index], size = (run == .pen ? widths.pen : widths.highlighter)[width.index]
        guard old != line else { return }
        set[width.index] = line
        for kind in InkKind.allCases where kind.widthRun == run && next.inks[kind]?.widthMicrometres == size && next.inks[kind]?.line == old {
            next.inks[kind]?.line = line
        }
        let kept = set == ToolWidths.solid ? nil : set
        if run == .pen { next.penLines = kept } else { next.highlighterLines = kept }
        record = next
    }

    /// The eraser's options, from its menu. Set back to how they come, they
    /// are written as no key.
    package func setEraserOptions(_ options: EraserOptions) {
        guard options != eraserOptions else { return }
        record.eraserOptions = options == .builtIn ? nil : options
    }
}
