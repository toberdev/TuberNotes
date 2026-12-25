import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook

/// The tool types, and the `CanvasTool` each one becomes.
///
/// What a simulator can prove here is the translation: which pen, which
/// colour bytes, which width. What it cannot prove is how any of them feels
/// under a Pencil, which is a device's verdict.
@Suite("Editor tools")
struct EditorToolTests {

    // MARK: Colour

    @Test("A tool colour is opaque however it was made")
    func toolColorForcesOpacity() {
        let translucent = UIColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.25)
        #expect(ToolColor(translucent).rgba.alpha == 0xFF)
        #expect(ToolColor(rgba: RGBA8(red: 1, green: 2, blue: 3, alpha: 0x10)).rgba.alpha == 0xFF)

        // The colour itself survives; only the alpha is the tool's to decide.
        let opaque = ToolColor(translucent)
        #expect(opaque.rgba.red == 51)
        #expect(opaque.rgba.green == 102)
        #expect(opaque.rgba.blue == 153)
    }

    @Test("A tool colour round-trips through the UIColor it vends")
    func toolColorRoundTripsThroughUIColor() {
        let offered = Theme.presets.flatMap(\.theme.palette).map { ToolColor(rgba: $0) }
        for color in offered + [.black, .yellow] {
            #expect(ToolColor(color.uiColor) == color)
        }
    }

    @Test("The two inks a fresh palette writes in, byte for byte")
    func theNamedInksAreTheBuiltInPresets() {
        // The app's own, whichever theme is on. Both are in Everyday
        // (`ColorBookTests`).
        #expect([ToolColor.black, .yellow].map(\.rgba.hex) == ["#252724FF", "#F4BC5BFF"])
    }

    // MARK: canvasTool

    @Test("Each ink kind becomes its engine pen, at the bar's width for it as it comes")
    func inkBecomesAPen() throws {
        let expected: [(InkKind, PenKind)] = [(.fountain, .fountain), (.ball, .ball), (.brush, .brush), (.highlighter, .highlighter)]
        let scarlet = ToolColor(rgba: RGBA8(red: 0xC4, green: 0x29, blue: 0x29, alpha: 0xFF))
        for (kind, penKind) in expected {
            for width in ToolWidth.allCases {
                let preset = InkPreset(kind, color: scarlet, width: width)
                guard case .pen(let pen, _, _) = EditorTool.ink(kind, preset).canvasTool else {
                    Issue.record("\(kind) became something other than a pen"); continue
                }
                #expect(pen.kind == penKind)
                #expect(pen.color == scarlet.rgba)
                // Every kind of the pen comes at the fountain pen's widths;
                // the highlighter at its own.
                let seed = (kind.isPen ? InkKind.fountain : kind).millimetres(width)
                #expect(abs(pen.widthMM - seed) < 0.0005)
                #expect(pen.isValid, "the engine draws every pen the bar offers")
                #expect(pen == InkEngine.defaults(penKind, color: scarlet.rgba).width(mm: seed),
                        "a preset as it comes is the engine's pen as it comes, at the bar's width")
            }
        }
    }

    @Test("Draw and hold goes down with every pen but the highlighter, whose own switch holds it straight")
    func drawAndHoldGoesWithThePen() {
        let on = DrawAndHold(isOn: true, hold: .long)
        let off = DrawAndHold(isOn: false, hold: .long)
        let noCircle = PenGestures(isOn: true, scribbleToErase: true, scribbleTakesShapesAndHighlights: false, circleToSelect: false)
        for kind in InkKind.allCases {
            let preset = InkPreset(kind, color: .black, width: .medium)
            let pen = kind.pen(preset)
            let tool = EditorTool.ink(kind, preset)
            if kind == .highlighter {
                let straight = CanvasTool.pen(pen, straightens: true, hold: PenHold(seconds: 1, shapes: false))
                #expect(tool.canvasTool(drawAndHold: on) == straight)
                #expect(tool.canvasTool(drawAndHold: off) == straight,
                        "the highlighter's own switch says whether a hold straightens it; draw and hold says how long")
                var plain = preset
                plain.drawsStraight = false
                #expect(EditorTool.ink(kind, plain).canvasTool(drawAndHold: on) == .pen(kind.pen(plain)), "a highlight never circles to select")
            } else {
                #expect(tool.canvasTool(drawAndHold: on) == .pen(pen, hold: PenHold(seconds: 1, shapes: true, selects: true, selectsByPress: true)))
                #expect(tool.canvasTool(drawAndHold: off) == .pen(pen, hold: PenHold(seconds: 1, shapes: false, selects: true, selectsByPress: true)),
                        "circle to select waits as long, with draw and hold off")
                #expect(tool.canvasTool(drawAndHold: on, penGestures: noCircle) == .pen(pen, hold: PenHold(seconds: 1, shapes: true, selects: false)))
                #expect(tool.canvasTool(drawAndHold: off, penGestures: noCircle) == .pen(pen), "with neither, a rest does nothing")
                #expect(tool.canvasTool(drawAndHold: off, penGestures: .off) == .pen(pen), "pen gestures off is circle to select off")
                for (hold, whileDrawing, afterDrawing) in [(CircleHold.whileDrawing, true, false), (.afterDrawing, false, true), (.either, true, true)] {
                    var gestures = PenGestures.builtIn
                    gestures.circleHold = hold
                    #expect(tool.canvasTool(drawAndHold: off, penGestures: gestures)
                            == .pen(pen, hold: PenHold(seconds: 1, shapes: false, selects: whileDrawing, selectsByPress: afterDrawing)),
                            "\(hold): the canvas is told which hold selects")
                }
            }
        }
        let ball = EditorTool.ink(.ball, InkPreset(.ball, color: .black, width: .medium))
        let fewer = DrawAndHold(isOn: true, hold: .long, shapes: ShapeFamilies(arcs: false, ellipses: false))
        #expect(ball.canvasTool(drawAndHold: fewer) == .pen(InkKind.ball.pen(InkPreset(.ball, color: .black, width: .medium)), hold: PenHold(
            seconds: 1, shapes: true, selects: true, selectsByPress: true, families: ShapeFamilies(arcs: false, ellipses: false)
        )), "the shapes Settings allows go down with the pen")
        #expect(EditorTool.ink(.ball, InkPreset(.ball, color: .black, width: .medium)).canvasTool
                == .pen(InkKind.ball.pen(InkPreset(.ball, color: .black, width: .medium)), hold: PenHold(seconds: 0.5, shapes: true, selects: true, selectsByPress: true)),
                "as it comes: draw and hold and circle to select by either hold, at half a second")
        #expect(HoldTime.allCases.map(\.seconds) == [0.3, 0.5, 0.75, 1, 1.5])
    }

    @Test("A preset's width and every setting reach the pen, and the engine draws the slider's ends")
    func aPresetsSettingsReachThePen() {
        for kind in InkKind.allCases {
            var preset = InkPreset(kind, color: .black, width: .medium)
            preset.widthMicrometres = UInt32((kind.widthRun.range.upperBound * 1000).rounded())
            for setting in PenSetting.allCases {
                preset.tuning[setting] = 1000
            }
            let pen = kind.pen(preset)
            #expect(pen.widthMicrometres == preset.widthMicrometres)
            for setting in PenSetting.allCases {
                #expect(pen[setting] == 1000, "\(kind) \(setting)")
            }
            #expect(pen.isValid, "\(kind) at the top of every slider")
            preset.widthMicrometres = UInt32((kind.widthRun.range.lowerBound * 1000).rounded())
            for setting in PenSetting.allCases {
                preset.tuning[setting] = 0
            }
            #expect(kind.pen(preset).isValid, "\(kind) at the bottom of every slider")
        }
    }

    @Test("Each pen offers the settings the engine says it reads, and no other")
    func eachPenOffersTheEnginesSettings() {
        // The engine's own test holds this to what each pen draws with.
        #expect(InkKind.fountain.settings == [.tipSharpness, .pressureSensitivity, .tipFlatness, .stabilization])
        #expect(InkKind.ball.settings == [.stabilization])
        #expect(InkKind.brush.settings == [.pressureSensitivity, .stabilization])
        #expect(InkKind.highlighter.settings == [.stabilization])
    }

    @Test("Each setting has its stops, and every pen as it comes sits on its stops")
    func settingsHaveTheirStops() {
        #expect(PenSetting.tipSharpness.stops == [0, 250, 500, 750, 1000])
        #expect(PenSetting.pressureSensitivity.stops == [0, 250, 500, 750, 1000])
        #expect(PenSetting.tipFlatness.stops == [0, 330, 670, 1000])
        #expect(PenSetting.stabilization.stops.count == 101)
        #expect(PenSetting.allCases.filter(\.marksStops) == [.tipSharpness, .pressureSensitivity, .tipFlatness])
        // The readings for the pen as it comes: 50, 50, 33 and 0.
        let fountain = PenTuning.defaults(.fountain)
        #expect([fountain.tipSharpness, fountain.pressureSensitivity, fountain.tipFlatness, fountain.stabilization] == [500, 500, 330, 0])
        #expect(PenTuning.defaults(.brush).pressureSensitivity == 500 && PenTuning.defaults(.brush).stabilization == 0)
        for kind in InkKind.allCases {
            let tuning = PenTuning.defaults(kind)
            for setting in kind.settings {
                #expect(setting.stops.contains(tuning[setting]), "\(kind) \(setting) as it comes")
            }
            // Every stop is a pen the engine draws.
            for setting in kind.settings {
                for stop in setting.stops {
                    var preset = InkPreset(kind, color: .black, width: .medium)
                    preset.tuning[setting] = stop
                    #expect(kind.pen(preset).isValid, "\(kind) \(setting) at \(stop)")
                }
            }
        }
        // A drag lands on the nearest stop, the ends included.
        #expect(PenSetting.tipFlatness.stop(nearest: 0.30) == 330)
        #expect(PenSetting.tipFlatness.stop(nearest: 0.52) == 670)
        #expect(PenSetting.tipSharpness.stop(nearest: 0.6) == 500)
        #expect(PenSetting.tipSharpness.stop(nearest: 1.4) == 1000)
        #expect(PenSetting.stabilization.stop(nearest: 0.123) == 120)
        #expect(PenSetting.stabilization.stop(nearest: -0.2) == 0)
    }

    @Test("Every preset width lies on its slider, so the slider can land on it")
    func everyPresetIsOnItsSlider() {
        func onStep(_ value: Double, _ range: ClosedRange<Double>, _ step: Double) -> Bool {
            let steps = (value - range.lowerBound) / step
            return range.contains(value) && abs(steps - steps.rounded()) < 1e-6
        }
        let seed = ToolWidths.builtIn
        for run in WidthRun.allCases {
            for width in ToolWidth.allCases {
                #expect(onStep(seed.size(width, in: run), run.range, run.step), "\(run) \(width)")
            }
        }
        for kind in InkKind.allCases {
            for width in ToolWidth.allCases {
                let tool = EditorTool.ink(kind, InkPreset(kind, color: .black, width: width))
                #expect(seed.width(of: tool) == width, "\(kind) \(width)")
            }
        }
        #expect(seed.isValid)
        for mode in EraserMode.allCases {
            let sizes = mode.sizes
            #expect(sizes.presets == sizes.presets.sorted() && Set(sizes.presets).count == 3, "\(mode)")
            for preset in sizes.presets {
                #expect(onStep(preset, sizes.range, sizes.step), "\(mode) \(preset)")
            }
        }
    }

    @Test("The three widths of a kind are three different widths, the engine's presets")
    func eachKindCarriesThreeWidths() {
        for kind in InkKind.allCases {
            let widths = ToolWidth.allCases.map { kind.millimetres($0) }
            #expect(widths == widths.sorted())
            #expect(Set(widths).count == 3)
            #expect(widths == InkEngine.widthPresetsMM(kind.penKind))
        }
    }

    @Test("The three kinds of the pen share one set of widths, the fountain pen's, and the highlighter has its own")
    func thePensShareOneSetOfWidths() {
        let seed = ToolWidths.builtIn
        for width in ToolWidth.allCases {
            let fountain = seed.micrometres(width, for: .fountain)
            #expect(fountain == InkKind.fountain.micrometres(width))
            #expect(seed.micrometres(width, for: .ball) == fountain)
            #expect(seed.micrometres(width, for: .brush) == fountain)
            #expect(seed.micrometres(width, for: .highlighter) == InkKind.highlighter.micrometres(width))
            #expect(seed.diameter(width) == EraserMode.sizes.presets[width.index])
        }
        #expect(InkKind.pens == [.fountain, .ball, .brush])
        #expect(InkKind.allCases.filter(\.isPen) == InkKind.pens)
    }

    @Test("Erase highlighter only goes down with every eraser")
    func highlighterOnlyGoesDown() {
        let only = EraserOptions(highlighterOnly: true, switchesBack: false)
        for eraser in [Eraser.stroke(diameter: 14), .standard(diameter: 14), .precision(diameter: 14)] {
            guard case .eraser(let told) = EditorTool.erase(eraser).canvasTool(drawAndHold: .builtIn, eraserOptions: only) else {
                Issue.record("\(eraser) became no eraser"); continue
            }
            #expect(told.highlighterOnly)
            #expect(told.reaches(TestInk.line(from: .zero, to: CGPoint(x: 10, y: 0), kind: .highlighter)))
            #expect(!told.reaches(TestInk.line(from: .zero, to: CGPoint(x: 10, y: 0))))
        }
    }

    @Test("Each eraser is the canvas's eraser of its kind, at the size it is given")
    func eachEraserIsTheCanvassEraserAtItsSize() {
        for diameter in [2.0, 6, 14, 30, 44, 60] {
            #expect(EditorTool.erase(.stroke(diameter: diameter)).canvasTool == .eraser(CanvasEraser(.stroke, diameter: diameter)))
            #expect(EditorTool.erase(.standard(diameter: diameter)).canvasTool == .eraser(CanvasEraser(.standard, diameter: diameter)))
            #expect(EditorTool.erase(.precision(diameter: diameter)).canvasTool == .eraser(CanvasEraser(.precision, diameter: diameter)))
        }
        for mode in EraserMode.allCases {
            #expect(Eraser.sized(mode, diameter: 3).mode == mode)
            #expect(Eraser.sized(mode, diameter: 3).diameter == 3)
            // Every mode offers the same three sizes, inside its slider's run and on its step.
            let sizes = mode.sizes
            #expect(sizes.presets == sizes.presets.sorted() && Set(sizes.presets).count == 3)
            for preset in sizes.presets {
                #expect(sizes.range.contains(preset))
                let steps = (preset - sizes.range.lowerBound) / sizes.step
                #expect(steps == steps.rounded())
            }
            #expect(ToolWidth.allCases.map(mode.diameter) == sizes.presets)
        }
    }

    @Test("Each eraser mode names itself, and each is a mode of the one eraser kind")
    func eachEraserModeIsTheEraser() {
        let erasers: [Eraser] = [.stroke(diameter: 14), .standard(diameter: 20), .precision(diameter: 2)]
        #expect(erasers.map(\.mode) == EraserMode.allCases)
        for eraser in erasers {
            #expect(EditorTool.erase(eraser).kind == .eraser)
        }
    }

    @Test("Lasso is a lasso")
    func lassoIsALasso() {
        for shape in LassoShape.allCases {
            #expect(EditorTool.lasso(shape).canvasTool == .lasso(shape))
            #expect(EditorTool.lasso(shape).canvasTool.isLasso)
        }
    }

    @Test("The text tool is a style to type with, not a pen")
    func textIsAStyle() {
        let bold = TextStyle(font: .system, size: 24, bold: true, italic: false, underline: false, color: TextStyle.body.color)
        guard case .text(let style, let alignment) = EditorTool.text(bold, .center).canvasTool else {
            Issue.record("the text tool became an ink tool"); return
        }
        #expect(style == bold && alignment == .center)
    }

    @Test("A tool restated is the same tool to the runtime, and any other tool is not")
    func aRestatedToolIsTheSameTool() {
        let bold = TextStyle(font: .system, size: 24, bold: true, italic: false, underline: false, color: TextStyle.body.color)
        let tools: [EditorTool] = [
            .ink(.fountain, InkPreset(.fountain, color: .black, width: .medium)),
            .ink(.fountain, InkPreset(.fountain, color: .black, width: .thick)),
            .ink(.fountain, InkPreset(.fountain, color: .yellow, width: .medium)),
            .ink(.ball, InkPreset(.ball, color: .black, width: .medium)),
            .ink(.highlighter, InkPreset(.highlighter, color: .yellow, width: .medium)),
            .strokeEraser, .standardEraser(.thin), .standardEraser(.thick), .lasso(.freehand), .lasso(.rectangle),
            .text(.body, .leading), .text(bold, .leading), .text(.body, .center),
        ]
        for (i, a) in tools.enumerated() {
            for (j, b) in tools.enumerated() {
                #expect((a.canvasTool == b.canvasTool) == (i == j), "\(a) against \(b)")
            }
        }
    }

    // MARK: Capabilities

    @Test("Every tool says which width and colour it carries, whether it takes a width, and its kind")
    func capabilitiesForEveryTool() {
        let violet = ToolColor(rgba: RGBA8(red: 0x7A, green: 0x3F, blue: 0xC4, alpha: 0xFF))
        let rows: [(EditorTool, ToolWidth?, ToolColor?, Bool, ToolPalette.Kind?)] = InkKind.allCases.map {
            (.ink($0, InkPreset($0, color: violet, width: .thick)), .thick, violet, true, .ink($0))
        } + ToolWidth.allCases.flatMap {
            [
                (.strokeEraserSized($0), $0, nil, true, .eraser),
                (.standardEraser($0), $0, nil, true, .eraser),
                (.precisionEraser($0), $0, nil, true, .eraser),
            ]
        } + [
            // Between the presets, a pen and an eraser sit on no width.
            (.ink(.ball, InkPreset(color: violet, widthMicrometres: 1_000, tuning: .defaults(.ball))), nil, violet, true, .ink(.ball)),
            (.erase(.standard(diameter: 21)), nil, nil, true, .eraser),
            (.lasso(.freehand), nil, nil, false, nil),
            // The text style's colour is not the swatches' to set.
            (.text(.body, .center), nil, nil, false, .text),
        ]
        for (tool, width, color, takesWidth, kind) in rows {
            #expect(ToolWidths.builtIn.width(of: tool) == width, "\(tool)")
            #expect(tool.color == color, "\(tool)")
            #expect(tool.takesWidth == takesWidth, "\(tool)")
            #expect(tool.kind == kind, "\(tool)")
        }
    }

    // MARK: The record

    @Test("A palette record round-trips through a property list")
    func recordRoundTrips() throws {
        let record = ToolPaletteRecord(
            lastKind: .ink(.brush),
            inks: [
                .fountain: InkPreset(.fountain, color: ToolColor(rgba: RGBA8(red: 1, green: 0x70, blue: 0xC7, alpha: 0xFF)), width: .thin),
                .brush: InkPreset(.brush, color: ToolColor(rgba: RGBA8(red: 9, green: 8, blue: 7, alpha: 0xFF)), width: .thick),
                .highlighter: InkPreset(.highlighter, color: .yellow, width: .medium),
            ],
            eraserMode: .precision,
            strokeEraser: 22,
            standardEraser: 37,
            precisionEraser: 2.5,
            lassoShape: .rectangle,
            recentColors: [ToolColor(rgba: RGBA8(red: 1, green: 2, blue: 3, alpha: 0xFF))],
            text: TextPreset(style: TextStyle(font: .system, size: 32, bold: false, italic: true, underline: true, color: RGBA8(red: 9, green: 8, blue: 7, alpha: 0xFF)), alignment: .trailing),
            swatches: [
                SwatchKey(.system, .pen): [.black, ToolColor(rgba: RGBA8(red: 1, green: 2, blue: 3, alpha: 0xFF))],
                SwatchKey(.preset(ThemeID(rawValue: "lime")), .highlighter): [.yellow, .red],
            ],
            eraserOptions: EraserOptions(highlighterOnly: true, switchesBack: false)
        )
        let data = try PropertyListEncoder().encode(record)
        #expect(try PropertyListDecoder().decode(ToolPaletteRecord.self, from: data) == record)
    }

    @Test("A stored colour that is not opaque is an undecodable record")
    func aTranslucentStoredColourIsRefused() throws {
        // Encoded by hand, because the type will not make one: the point is
        // a preference somebody edited, and the answer is the whole record
        // falling back to the default rather than this field being fixed.
        let data = try PropertyListEncoder().encode(
            RGBA8(red: 0x11, green: 0x22, blue: 0x33, alpha: 0x80)
        )
        #expect(throws: (any Error).self) {
            try PropertyListDecoder().decode(ToolColor.self, from: data)
        }
    }
}
