import CoreGraphics
import TNCore
import TNModel
import TNNotebook
import UIKit

/// A colour the strip can show and the runtime can draw.
///
/// Not an enum: the colour well vends colours no list can hold. Alpha is
/// always FF for ink. The highlighter's translucency is the canvas's
/// (`PenKind.highlighterOpacity`), and a translucent colour laid on top of
/// it would dim twice, so `init(_:)` forces FF and decoding refuses
/// anything else.
package struct ToolColor: Hashable, Sendable, Codable {
    package let rgba: RGBA8

    /// Forces alpha FF, whatever the bytes said.
    package init(rgba: RGBA8) {
        self.rgba = RGBA8(red: rgba.red, green: rgba.green, blue: rgba.blue, alpha: 0xFF)
    }

    /// Resolves in sRGB. A colour the strip's own well vended is always
    /// representable; a pattern or an unresolved dynamic colour is a
    /// programmer error and traps.
    package init(_ color: UIColor) {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            TNPrecondition.fail("a tool colour with no sRGB components: \(color)")
        }
        self.init(rgba: RGBA8(
            red: Self.byte(red),
            green: Self.byte(green),
            blue: Self.byte(blue),
            alpha: 0xFF
        ))
    }

    /// A wide-gamut colour from the system picker has components outside
    /// `0...1` by definition, and the durable form is eight bits of sRGB.
    /// The bound is the conversion, not a contract clamp of an invalid
    /// value: without it the multiplication traps on the way to `UInt8`.
    private static func byte(_ component: CGFloat) -> UInt8 {
        UInt8(min(255, max(0, (component * 255).rounded())))
    }

    /// Built from the four bytes. Nothing here parses.
    package var uiColor: UIColor {
        UIColor(
            red: CGFloat(rgba.red) / 255,
            green: CGFloat(rgba.green) / 255,
            blue: CGFloat(rgba.blue) / 255,
            alpha: 1
        )
    }

    // The stored colours are one value, not four fields with their own
    // names: a preference written by an older build reads back as an
    // `RGBA8` or as nothing at all.
    package init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let decoded = try container.decode(RGBA8.self)
        // Not corrected to FF. A record whose alpha is anything else was
        // hand-edited, and the whole palette falls back to the built-in
        // default rather than half of it being silently rewritten.
        guard decoded.alpha == 0xFF else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "a tool colour whose alpha is \(decoded.alpha) and not FF"
            )
        }
        self.rgba = decoded
    }

    package func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rgba)
    }

}

/// The three widths the bar offers: presets of a width that is itself
/// continuous, so a tool can sit between them.
package enum ToolWidth: String, Sendable, Codable, CaseIterable {
    case thin, medium, thick

    /// Its place in a set of three, thinnest first as the sets come.
    package var index: Int {
        switch self {
        case .thin: 0
        case .medium: 1
        case .thick: 2
        }
    }
}

/// Which of the bar's three sets of widths a tool takes: the pen's, which
/// its three kinds share; the highlighter's; or the erasers', which every
/// mode shares.
package enum WidthRun: String, Sendable, Codable, CaseIterable {
    case pen, highlighter, eraser

    /// What a width in the set may be set to, in its unit (millimetres for
    /// the pen and the highlighter, points across on the glass for an
    /// eraser), and
    /// the step its slider stops at. Every seed lies inside and on the step;
    /// `EditorToolTests` holds that. Taste, like the seeds:
    package var range: ClosedRange<Double> {
        switch self {
        case .pen: 0.1...4
        case .highlighter: 1...15
        case .eraser: EraserMode.sizes.range
        }
    }

    package var step: Double {
        switch self {
        case .pen: 0.05
        case .highlighter: 0.5
        case .eraser: EraserMode.sizes.step
        }
    }
}

/// The bar's three widths for each tool that takes one, as the palette
/// keeps them: one set for the three pens, one for the highlighter, one
/// for the erasers. A double tap on a width on the bar sets it to another
/// size, so each set is the person's; a set nobody changed is its seed. A
/// width of a pen or the highlighter has a line too, solid until the person
/// makes it dashed or dotted, so one of the three can be the dashed one.
package struct ToolWidths: Equatable, Sendable {
    /// Micrometres, the engine's unit.
    package var pen: [UInt32]
    package var highlighter: [UInt32]
    /// Points across on the glass.
    package var eraser: [Double]
    /// Each width's line, for the pens and for the highlighter.
    package var penLines: [LineLook]
    package var highlighterLines: [LineLook]

    /// The lines as they come.
    package static let solid = ToolWidth.allCases.map { _ in LineLook.solid }

    package init(pen: [UInt32], highlighter: [UInt32], eraser: [Double], penLines: [LineLook] = solid, highlighterLines: [LineLook] = solid) {
        self.pen = pen
        self.highlighter = highlighter
        self.eraser = eraser
        self.penLines = penLines
        self.highlighterLines = highlighterLines
    }

    /// The seeds: the fountain pen's three for every pen, as the fountain
    /// is the pen a fresh install writes with, the highlighter's own, and
    /// the erasers' one set.
    package static let builtIn = ToolWidths(
        pen: ToolWidth.allCases.map { InkKind.fountain.micrometres($0) },
        highlighter: ToolWidth.allCases.map { InkKind.highlighter.micrometres($0) },
        eraser: EraserMode.sizes.presets
    )

    /// A pen's width at one of the three, for its kind's set.
    package func micrometres(_ width: ToolWidth, for kind: InkKind) -> UInt32 {
        (kind == .highlighter ? highlighter : pen)[width.index]
    }

    /// How a pen's line is drawn at one of the three.
    package func line(_ width: ToolWidth, for kind: InkKind) -> LineLook {
        (kind == .highlighter ? highlighterLines : penLines)[width.index]
    }

    /// An eraser's size at one of the three.
    package func diameter(_ width: ToolWidth) -> Double { eraser[width.index] }

    /// The width a tool sits exactly on, or nil when it takes none or sits
    /// between them. Two widths alike are the first of them,
    /// unless `chosen`, the one the person picked, is one of them.
    package func width(of tool: EditorTool, chosen: ToolWidth? = nil) -> ToolWidth? {
        if let chosen, sits(tool, on: chosen) { return chosen }
        return ToolWidth.allCases.first { sits(tool, on: $0) }
    }

    /// Whether the tool's size is the width's, and its line.
    package func sits(_ tool: EditorTool, on width: ToolWidth) -> Bool {
        switch tool {
        case .ink(let kind, let preset): micrometres(width, for: kind) == preset.widthMicrometres && line(width, for: kind) == preset.line
        case .erase(let eraser): diameter(width) == eraser.diameter
        case .bucket, .lasso, .text, .tape: false
        }
    }

    /// One width in a set, in the set's unit for its slider.
    package func size(_ width: ToolWidth, in run: WidthRun) -> Double {
        switch run {
        case .pen: Double(pen[width.index]) / 1000
        case .highlighter: Double(highlighter[width.index]) / 1000
        case .eraser: eraser[width.index]
        }
    }

    /// Whether every set holds three sizes a tool can take: each inside its
    /// run's range. A set that fails this was written by hand or by another
    /// build.
    package var isValid: Bool {
        func holds(_ sizes: [Double], _ run: WidthRun) -> Bool {
            sizes.count == ToolWidth.allCases.count && sizes.allSatisfy { $0.isFinite && run.range.contains($0) }
        }
        return holds(pen.map { Double($0) / 1000 }, .pen)
            && holds(highlighter.map { Double($0) / 1000 }, .highlighter)
            && holds(eraser, .eraser)
            && [penLines, highlighterLines].allSatisfy { $0.count == ToolWidth.allCases.count }
    }
}

/// The pens a stroke can be laid in: the fountain,
/// ball and brush pens and the highlighter. Each is one of the ink engine's
/// pens. The first three are kinds of one pen, which share its colour and
/// its width; the highlighter is a tool of its own.
package enum InkKind: String, Sendable, Codable, CaseIterable {
    case fountain, ball, brush, highlighter

    /// The kinds of the one pen, in the order its menu offers them.
    package static let pens: [InkKind] = [.fountain, .ball, .brush]

    /// Whether this is a kind of the pen, not the highlighter.
    package var isPen: Bool { self != .highlighter }

    /// Which of the bar's sets of widths it takes.
    package var widthRun: WidthRun { isPen ? .pen : .highlighter }

    /// The engine's pen.
    package var penKind: PenKind {
        switch self {
        case .fountain: .fountain
        case .ball: .ball
        case .brush: .brush
        case .highlighter: .highlighter
        }
    }

    /// Millimetres, the engine's three for the pen: the seeds of the bar's sets
    /// (`ToolWidths.builtIn`), the fountain pen's for every pen. Taste, not
    /// measurement.
    package func millimetres(_ width: ToolWidth) -> Double {
        let presets = InkEngine.widthPresetsMM(penKind)
        switch width {
        case .thin: return presets[0]
        case .medium: return presets[1]
        case .thick: return presets[2]
        }
    }

    /// The same preset in the unit a preset keeps.
    package func micrometres(_ width: ToolWidth) -> UInt32 {
        UInt32((millimetres(width) * 1000).rounded())
    }


    /// The settings this pen draws with, as the engine says.
    package var settings: [PenSetting] { InkEngine.settings(penKind) }

    /// The pen a stroke in this preset is drawn with: the engine's pen, at
    /// the preset's colour, width and settings.
    package func pen(_ preset: InkPreset) -> Pen {
        var pen = InkEngine.defaults(penKind, color: preset.color.rgba)
        pen.widthMicrometres = preset.widthMicrometres
        pen.line = preset.line
        for setting in PenSetting.allCases {
            pen[setting] = preset.tuning[setting]
        }
        return pen
    }
}

/// What the palette remembers for one ink kind: the attributes, never a
/// tool, so a slot cannot hold the wrong kind.
package struct InkPreset: Equatable, Sendable, Codable {
    package var color: ToolColor
    /// Width at ordinary pressure, in micrometres: the engine's own unit, so
    /// a preset and the stroke it lays agree to the micrometre.
    package var widthMicrometres: UInt32
    package var tuning: PenTuning
    /// Whether a stroke close to straight lands straight, and holding still
    /// at its end, for draw and hold's time, straightens any stroke. Every
    /// preset holds it, as every preset holds all four tunings; only the
    /// highlighter offers it and reads it, and it comes on.
    package var drawsStraight: Bool
    /// Nil, written as no key, is a solid line, so a preset from before there
    /// were others reads as that.
    private var look: LineLook?
    package var line: LineLook {
        get { look ?? .solid }
        set { look = newValue == .solid ? nil : newValue }
    }

    package init(color: ToolColor, widthMicrometres: UInt32, tuning: PenTuning, drawsStraight: Bool = true) {
        self.color = color
        self.widthMicrometres = widthMicrometres
        self.tuning = tuning
        self.drawsStraight = drawsStraight
    }

    /// The pen as it comes, at one of the bar's three widths as they come.
    package init(_ kind: InkKind, color: ToolColor, width: ToolWidth) {
        self.init(color: color, widthMicrometres: ToolWidths.builtIn.micrometres(width, for: kind), tuning: .defaults(kind))
    }

    package var widthMM: Double { Double(widthMicrometres) / 1000 }
}

/// A pen's settings after its width, in the thousandths a stroke keeps.
/// Each preset holds all four; the pen reads only those the engine names
/// for it, and the menu offers only those.
package struct PenTuning: Equatable, Sendable, Codable {
    package var tipSharpness: UInt16
    package var pressureSensitivity: UInt16
    package var tipFlatness: UInt16
    package var stabilization: UInt16

    package init(tipSharpness: UInt16, pressureSensitivity: UInt16, tipFlatness: UInt16, stabilization: UInt16) {
        self.tipSharpness = tipSharpness
        self.pressureSensitivity = pressureSensitivity
        self.tipFlatness = tipFlatness
        self.stabilization = stabilization
    }

    /// The pen's settings as the engine ships them.
    package static func defaults(_ kind: InkKind) -> PenTuning {
        let pen = InkEngine.defaults(kind.penKind, color: ToolColor.black.rgba)
        return PenTuning(
            tipSharpness: pen.tipSharpness,
            pressureSensitivity: pen.pressureSensitivity,
            tipFlatness: pen.tipFlatness,
            stabilization: pen.stabilization
        )
    }

    package subscript(_ setting: PenSetting) -> UInt16 {
        get {
            switch setting {
            case .tipSharpness: tipSharpness
            case .pressureSensitivity: pressureSensitivity
            case .tipFlatness: tipFlatness
            case .stabilization: stabilization
            }
        }
        set {
            switch setting {
            case .tipSharpness: tipSharpness = newValue
            case .pressureSensitivity: pressureSensitivity = newValue
            case .tipFlatness: tipFlatness = newValue
            case .stabilization: stabilization = newValue
            }
        }
    }
}

extension PenSetting {
    /// The values a setting's slider stops at, in thousandths: tip sharpness
    /// and pressure sensitivity at the quarters, tip flatness at the thirds as
    /// whole percents, and stroke stabilization at every whole percent. Each
    /// pen as it comes sits on its stops: 50%, 50%, 33% and 0% for the fountain
    /// pen.
    package var stops: [UInt16] {
        switch self {
        case .tipSharpness, .pressureSensitivity: [0, 250, 500, 750, 1000]
        case .tipFlatness: [0, 330, 670, 1000]
        case .stabilization: Array(stride(from: 0, through: 1000, by: 10))
        }
    }

    /// Whether the slider marks its stops: the three shape settings' do, and
    /// stabilization's hundred don't.
    package var marksStops: Bool { self != .stabilization }

    /// The stop nearest `fraction` of the slider's run.
    package func stop(nearest fraction: Double) -> UInt16 {
        TNPrecondition.require(fraction.isFinite, "a slider's position must be a number: \(fraction)")
        let target = fraction * 1000
        return stops.min { abs(Double($0) - target) < abs(Double($1) - target) }!
    }
}

/// The three erasers, as the eraser's menu names them and a gesture binds
/// to them.
///
/// Stroke takes every stroke it touches, whole. Standard takes the part of a
/// stroke it passes over, the whole width of the line there, and leaves the
/// rest as strokes of their own with round ends. Precision cuts exactly
/// along its own outline, so it can shave the edge of a line. Each has a
/// size, which is the outline drawn under the Pencil.
package enum EraserMode: String, Sendable, Codable, CaseIterable {
    case stroke, standard, precision

    /// The sizes an eraser offers, in points of diameter on the glass,
    /// the same at every zoom (`CanvasEraser`).
    package struct Sizes: Sendable {
        /// The seeds of the bar's three widths for the erasers, smallest
        /// first.
        package let presets: [Double]
        /// What a width's slider runs over, and its step. Every preset lies
        /// inside and on the step.
        package let range: ClosedRange<Double>
        package let step: Double
    }

    /// One set for every mode: the bar offers the same three sizes
    /// whichever eraser is in hand. Taste, like the pens' widths. Nothing smaller than a fingertip:
    /// the maintainer's "idk in what scenario you would want an eraser
    /// tinier than 30pt" (2026-12-19); a finer touch is the precision
    /// eraser's, zoomed in. Nothing larger than an area eraser keeps up
    /// with on a dense page: at 150 and 200 points its moves cost two to
    /// four frames (`EraserBenchmarkTests`).
    package static let sizes = Sizes(presets: [30, 60, 120], range: 30...120, step: 5)

    /// The least size an earlier build kept, before the erasers started at
    /// a fingertip: a size saved under it is brought up to `sizes.range`'s
    /// start (`ToolPaletteRecord.raisingErasers`).
    package static let earlierLeast: Double = 2

    package var sizes: Sizes { Self.sizes }

    /// The diameter a bar width stands for as it comes: its seed. The
    /// person's sizes are the palette's (`ToolWidths`).
    package func diameter(_ width: ToolWidth) -> Double { sizes.presets[width.index] }

    /// What the canvas does with an eraser of this mode.
    package var canvasKind: CanvasEraser.Kind {
        switch self {
        case .stroke: .stroke
        case .standard: .standard
        case .precision: .precision
        }
    }
}

/// The eraser's two options, from its menu, the same for every mode: erase
/// highlights and leave writing, and go back to the tool held before once
/// an erase has taken something.
package struct EraserOptions: Codable, Equatable, Sendable {
    package var highlighterOnly: Bool
    package var switchesBack: Bool

    package init(highlighterOnly: Bool, switchesBack: Bool) {
        self.highlighterOnly = highlighterOnly
        self.switchesBack = switchesBack
    }

    /// Both off.
    package static let builtIn = EraserOptions(highlighterOnly: false, switchesBack: false)
}

/// One eraser in hand: a mode at a size.
package enum Eraser: Equatable, Sendable {
    /// Diameters in points on the glass.
    case stroke(diameter: Double)
    case standard(diameter: Double)
    case precision(diameter: Double)

    /// The mode at a diameter. A size the sweep would trap on is a
    /// programmer error.
    package static func sized(_ mode: EraserMode, diameter: Double) -> Eraser {
        TNPrecondition.require(diameter.isFinite && diameter > 0, "an eraser \(diameter) points across")
        switch mode {
        case .stroke: return .stroke(diameter: diameter)
        case .standard: return .standard(diameter: diameter)
        case .precision: return .precision(diameter: diameter)
        }
    }

    package var mode: EraserMode {
        switch self {
        case .stroke: .stroke
        case .standard: .standard
        case .precision: .precision
        }
    }

    package var diameter: Double {
        switch self {
        case .stroke(let diameter), .standard(let diameter), .precision(let diameter): diameter
        }
    }

    /// What the canvas is told, as the eraser's options come.
    package var canvasEraser: CanvasEraser { canvasEraser(.builtIn) }

    /// What the canvas is told, under the eraser's options.
    package func canvasEraser(_ options: EraserOptions) -> CanvasEraser {
        CanvasEraser(mode.canvasKind, diameter: diameter, highlighterOnly: options.highlighterOnly)
    }
}

/// What the palette remembers for the text tool: a style to type with and
/// an alignment, never a tool.
package struct TextPreset: Equatable, Sendable, Codable {
    package var style: TextStyle
    package var alignment: TextAlignment

    package init(style: TextStyle, alignment: TextAlignment) {
        self.style = style
        self.alignment = alignment
    }

    package static let body = TextPreset(style: .body, alignment: .leading)

    /// The sizes the text tool offers, in points. Taste, like the ink
    /// widths. Each must pass
    /// `TextRun.isValid`, or the box typed in it traps at commit.
    package static let sizes: [Double] = [12, 14, 16, 18, 24, 32, 48]
}

/// What the editor is doing with the Pencil. The app picks one and the
/// binding turns it into the `CanvasTool` the runtime applies: a pen, paint
/// bucket, an eraser, the lasso, a style to type with, or tape.
package enum EditorTool: Equatable, Sendable {
    case ink(InkKind, InkPreset)
    /// Paint bucket, in its own color: a choice of the pen's button, and no
    /// kind of the pen, since it has no nib to be any width.
    case bucket(ToolColor)
    case text(TextStyle, TextAlignment)
    case erase(Eraser)
    case lasso(LassoShape)
    /// Tape, in one of its own colors (`TapeLayer.colors`) or any other.
    case tape(ToolColor)

    // What the tool carries is asked of the tool. The bar enables a control
    // from these and re-reads them at the tap, and the view model's setters
    // trap on exactly the tools they answer no for.

    /// Which of the bar's sets of widths the tool takes, or nil for one
    /// that takes none. Which of the three it sits on is the palette's to
    /// say, since the sets are the person's (`ToolWidths.width(of:)`).
    package var widthRun: WidthRun? {
        switch self {
        case .ink(let kind, _): kind.widthRun
        case .erase: .eraser
        case .bucket, .lasso, .text, .tape: nil
        }
    }

    package var isBucket: Bool {
        if case .bucket = self { true } else { false }
    }

    package var isTape: Bool {
        if case .tape = self { true } else { false }
    }

    /// Whether this is a kind of the pen, not the highlighter.
    package var isPen: Bool {
        if case .ink(let kind, _) = self { kind.isPen } else { false }
    }

    /// Whether a width can be set: on every pen and every eraser. The lasso
    /// and text are the band's tools, not the bar's.
    package var takesWidth: Bool {
        switch self {
        case .ink, .erase: true
        case .bucket, .lasso, .text, .tape: false
        }
    }

    /// The color a stroke, a fill or a strip of tape is of, or nil for a tool
    /// that lays none. Text's is its style's (`held`). The highlighter's is the
    /// palettes' color, and what it lays for it is `ColorBook.laid(_:)`'s to
    /// say.
    package var color: ToolColor? {
        switch self {
        case .ink(_, let preset): preset.color
        case .bucket(let color), .tape(let color): color
        case .erase, .lasso, .text: nil
        }
    }

    /// The color in it, text's with the rest. Text nobody has colored is plain
    /// black, for what it is pasted or exported into, and is Black here: the two
    /// look alike, and side by side would be the same color twice.
    package var held: ToolColor? {
        guard case .text(let style, _) = self else { return color }
        return style.color == TextStyle.body.color ? .black : ToolColor(rgba: style.color)
    }

    package var isHighlighter: Bool {
        if case .ink(.highlighter, _) = self { true } else { false }
    }

    /// Which of the palette's kinds the tool is: what the bar holds sunk,
    /// and what a tab opens on. The lasso, paint bucket and tape are not
    /// among them.
    package var kind: ToolPalette.Kind? {
        switch self {
        case .ink(let kind, _): .ink(kind)
        case .erase: .eraser
        case .text: .text
        case .bucket, .lasso, .tape: nil
        }
    }

    /// The tool the runtime applies, under draw and hold, pen gestures and
    /// the eraser's options as they come.
    package var canvasTool: CanvasTool { canvasTool(drawAndHold: .builtIn) }

    /// The tool the runtime applies. A highlight that straightens is held
    /// straight after draw and hold's time, whether or not draw and hold is
    /// on, since its own switch says so. Another pen's rest waits as long,
    /// and selects the ink a loop circles with circle to select on, or turns
    /// the stroke into its shape with draw and hold on; with neither, a rest
    /// does nothing.
    package func canvasTool(
        drawAndHold: DrawAndHold,
        penGestures: PenGestures = .builtIn,
        eraserOptions: EraserOptions = .builtIn
    ) -> CanvasTool {
        switch self {
        case .ink(let kind, let preset):
            if kind == .highlighter {
                .pen(
                    kind.pen(preset),
                    straightens: preset.drawsStraight,
                    hold: preset.drawsStraight ? PenHold(seconds: drawAndHold.hold.seconds, shapes: false) : nil
                )
            } else if drawAndHold.isOn || penGestures.selectsByCircle {
                .pen(kind.pen(preset), hold: PenHold(
                    seconds: drawAndHold.hold.seconds, shapes: drawAndHold.isOn,
                    selects: penGestures.selectsWhileDrawing, selectsByPress: penGestures.selectsAfterDrawing,
                    families: drawAndHold.shapes
                ))
            } else {
                .pen(kind.pen(preset))
            }
        case .bucket(let color): .bucket(color.rgba)
        case .text(let style, let alignment): .text(style, alignment)
        case .erase(let eraser): .eraser(eraser.canvasEraser(eraserOptions))
        case .lasso(let shape): .lasso(shape)
        case .tape(let color): .tape(color.rgba)
        }
    }
}
