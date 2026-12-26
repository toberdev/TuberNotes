import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
import CoreGraphics
import ImageIO

/// The view model's half of the tool: which one a tab opens on, and what
/// each intention does to it.
///
/// These assert `editor.tool`, and at most the environment a recording
/// surface was told. That the tool reaches a live canvas is proven hosted:
/// `EditorFlowTests` from the view model, `TNCanvasRuntimeTests` for every
/// canvas the runtime holds or builds.
@Suite("Editor view model: the tool")
@MainActor
struct EditorViewModelTests {
    private func notebook(_ name: String) async throws -> (Scratch, Notebook) {
        let scratch = try Scratch(name)
        return (scratch, try await Notebook.create(at: scratch.notebookURL, schedule: fast))
    }

    private func palette(lastTool: EditorTool) -> ToolPalette {
        let palette = ToolPalette(store: MemoryPaletteStore())
        palette.remember(lastTool)
        return palette
    }

    @Test("A tab opens on the tool the palette last held")
    func aTabOpensOnTheLastTool() async throws {
        let scarlet = ToolColor(rgba: RGBA8(red: 0xC4, green: 0x29, blue: 0x29, alpha: 0xFF))
        let thickRedPencil = EditorTool.ink(.ball, InkPreset(.ball, color: scarlet, width: .thick))
        let (scratch, book) = try await notebook("vm-last-tool")
        let editor = EditorViewModel(notebook: book, palette: palette(lastTool: thickRedPencil), theme: .macaron, pages: .matchApp) { _ in }

        #expect(editor.tool == thickRedPencil)
        withExtendedLifetime(scratch) {}
    }

    @Test("Of two widths set to one size, each can be picked and stays held, for erasers and pens alike")
    func equalWidthsCanEachBePicked() async throws {
        let (scratch, book) = try await notebook("vm-equal-widths")
        defer { withExtendedLifetime(scratch) {} }
        let pen = EditorTool.ink(.fountain, InkPreset(.fountain, color: .black, width: .medium))
        let editor = EditorViewModel(notebook: book, palette: palette(lastTool: pen), theme: .macaron, pages: .matchApp) { _ in }
        editor.selectEraser()
        editor.setWidth(.thin)
        editor.resize(.medium, to: editor.palette.widths.diameter(.thin))
        #expect(editor.palette.widths.diameter(.thin) == editor.palette.widths.diameter(.medium))
        #expect(editor.heldWidth == .thin)
        editor.setWidth(.medium)
        #expect(editor.heldWidth == .medium, "the second of two equal sizes holds when picked")
        editor.setWidth(.thin)
        #expect(editor.heldWidth == .thin)
        editor.setWidth(.medium)
        editor.select(.ink(.fountain))
        editor.selectEraser()
        #expect(editor.heldWidth == .medium, "and stays held when the eraser comes back")
        editor.select(.ink(.fountain))
        editor.setWidth(.thick)
        editor.resize(.medium, to: Double(editor.palette.widths.micrometres(.thick, for: .fountain)) / 1000)
        #expect(editor.heldWidth == .thick)
        editor.setWidth(.medium)
        #expect(editor.heldWidth == .medium)
        editor.setWidth(.thick)
        #expect(editor.heldWidth == .thick)
    }

    @Test("A tab opens on text if text was last, and the text intentions change only the text tool")
    func textToolIntentions() async throws {
        let bold = TextStyle(font: .system, size: 24, bold: true, italic: false, underline: false, color: TextStyle.body.color)
        let (scratch, book) = try await notebook("vm-text")
        let editor = EditorViewModel(notebook: book, palette: palette(lastTool: .text(bold, .center)), theme: .macaron, pages: .matchApp) { _ in }
        #expect(editor.tool == .text(bold, .center))

        editor.select(.ink(.fountain))
        editor.selectText()
        #expect(editor.tool == .text(bold, .center), "selectText restores the last style and alignment")

        let red = TextStyle(font: .system, size: 24, bold: true, italic: false, underline: false, color: RGBA8(red: 200, green: 0, blue: 0, alpha: 255))
        editor.setTextStyle(red)
        #expect(editor.tool == .text(red, .center))
        editor.setTextAlignment(.trailing)
        #expect(editor.tool == .text(red, .trailing))
        #expect(editor.palette.text == TextPreset(style: red, alignment: .trailing))
        withExtendedLifetime(scratch) {}
    }

    @Test("Every size the text tool offers is one a run may be committed at")
    func textSizesAreValid() {
        #expect(!TextPreset.sizes.isEmpty)
        for size in TextPreset.sizes {
            #expect(TextRun(string: "x", style: TextStyle.body.with(size: size)).isValid, "\(size)")
        }
    }

    @Test("A size and an alignment chosen for the text tool reach the runtime")
    func aStyleChoiceReachesTheCanvas() async throws {
        let (scratch, book) = try await notebook("vm-text-choice")
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: MemoryPaletteStore()),
            theme: .macaron
        )
        editor.selectText()
        let large = TextStyle.body.with(size: 24)

        editor.setTextStyle(large)
        #expect(surface.environments.last?.tool == .text(large, .leading))
        editor.setTextAlignment(.center)
        #expect(surface.environments.last?.tool == .text(large, .center))
        withExtendedLifetime(scratch) {}
    }

    @Test("The pen gestures the binding asks for follow the tool in hand and what the workspace told")
    func penGesturesFollowTheToolAndTheWorkspace() async throws {
        let (scratch, book) = try await notebook("vm-gestures")
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: book, surface: surface)
        let shared = ToolPalette(store: MemoryPaletteStore())
        let editor = EditorViewModel(binding: binding, palette: shared, theme: .macaron)

        // Nothing has been selected yet, and `didSet` does not run for the
        // initial value: a tab that opens on the pen still gestures like one.
        #expect(editor.tool == shared.currentTool)
        #expect(binding.gesturesForStroke() == .builtIn)

        editor.selectEraser()
        #expect(binding.gesturesForStroke() == .off, "an eraser pass is never a gesture")

        editor.select(.ink(.highlighter))
        #expect(binding.gesturesForStroke() == .builtIn, "the notebook decides what a highlight may do")

        editor.select(.ink(.fountain))
        let off = PenGestures(isOn: false, scribbleToErase: true, scribbleTakesShapesAndHighlights: false, circleToSelect: true)
        editor.apply(penGestures: off)
        #expect(binding.gesturesForStroke() == off, "the closure reads what the workspace last told")
        guard case .pen(_, _, let hold) = surface.environments.last?.tool else {
            Issue.record("the pen did not go down again"); return
        }
        #expect(hold?.selects == false, "circle to select went down off with the switch")
        withExtendedLifetime(scratch) {}
    }

    @Test("Switch back after erasing goes back to the tool held before once an erase takes something")
    func switchBackAfterErasing() async throws {
        let (scratch, book) = try await notebook("vm-switch-back")
        let binding = EditorBinding(notebook: book, surface: RecordingSurface())
        let shared = ToolPalette(store: MemoryPaletteStore())
        let editor = EditorViewModel(binding: binding, palette: shared, theme: .macaron)
        let page = book.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { book.state(of: page)?.content != nil }
        let lines = TestInk.drawing(strokes: 3)
        editor.select(.ink(.ball))
        binding.inkChanged(on: page, lines, drawn: nil)

        // Off, as it comes: the eraser stays in hand.
        editor.selectEraser()
        binding.inkChanged(on: page, Ink(strokes: Array(lines.strokes.dropFirst())), drawn: nil)
        #expect(editor.tool.kind == .eraser)

        editor.setEraserOptions(EraserOptions(highlighterOnly: false, switchesBack: true))
        // A pass over nothing takes nothing, and keeps the eraser.
        binding.inkChanged(on: page, Ink(strokes: Array(lines.strokes.dropFirst())), drawn: nil)
        #expect(editor.tool.kind == .eraser)
        binding.inkChanged(on: page, Ink(strokes: Array(lines.strokes.dropFirst(2))), drawn: nil)
        #expect(editor.tool.kind == .ink(.ball), "back to the ball pen")
        withExtendedLifetime(scratch) {}
    }

    @Test("Draw and hold the workspace sets reaches the runtime with the tool in hand")
    func drawAndHoldReachesTheRuntime() async throws {
        let (scratch, book) = try await notebook("vm-draw-and-hold")
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: MemoryPaletteStore()),
            theme: .macaron,
            drawAndHold: DrawAndHold(isOn: false, hold: .standard)
        )
        editor.select(.ink(.ball))
        guard case .pen(_, _, let hold) = surface.environments.last?.tool else {
            Issue.record("no pen reached the runtime"); return
        }
        #expect(hold == PenHold(seconds: 0.5, shapes: false, selects: true, selectsByPress: true), "off: a rest makes no shape, and still circles to select")
        editor.apply(drawAndHold: DrawAndHold(isOn: true, hold: .longest))
        guard case .pen(_, _, let longer) = surface.environments.last?.tool else {
            Issue.record("no pen reached the runtime"); return
        }
        #expect(longer == PenHold(seconds: 1.5, shapes: true, selects: true, selectsByPress: true))
        let told = surface.environments.count
        editor.apply(drawAndHold: DrawAndHold(isOn: true, hold: .longest))
        #expect(surface.environments.count == told, "a setting restated sends nothing")
        withExtendedLifetime(scratch) {}
    }

    @Test("A theme the workspace sets reaches the runtime with the tool in hand, and a tool change keeps it")
    func theThemeReachesTheRuntimeWithTheTool() async throws {
        let (scratch, book) = try await notebook("vm-theme")
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: MemoryPaletteStore()),
            theme: .macaron
        )
        #expect(surface.environments.last?.theme == .macaron)

        editor.apply(theme: .macaronDark)
        #expect(surface.environments.last?.theme == .macaronDark)
        #expect(surface.environments.last?.tool == editor.tool.canvasTool)

        editor.selectEraser()
        #expect(surface.environments.last?.theme == .macaronDark)

        let told = surface.environments.count
        editor.apply(theme: .macaronDark)
        #expect(surface.environments.count == told, "a theme restated sends nothing")
        withExtendedLifetime(scratch) {}
    }

    @Test("Two tabs over one palette open on the same tool")
    func twoTabsOpenOnTheSameTool() async throws {
        let eraser = EditorTool.precisionEraser(.thin)
        let shared = palette(lastTool: eraser)
        let (firstScratch, first) = try await notebook("vm-two-tabs-a")
        let (secondScratch, second) = try await notebook("vm-two-tabs-b")

        let one = EditorViewModel(notebook: first, palette: shared, theme: .macaron, pages: .matchApp) { _ in }
        let two = EditorViewModel(notebook: second, palette: shared, theme: .macaron, pages: .matchApp) { _ in }

        #expect(one.tool == eraser)
        #expect(two.tool == eraser)
        withExtendedLifetime((firstScratch, secondScratch)) {}
    }

    @Test("Selecting a kind restores the colour and width that kind was last used at")
    func selectingAKindRestoresItsSlot() async throws {
        let (scratch, book) = try await notebook("vm-select-kind")
        let shared = ToolPalette(store: MemoryPaletteStore())
        let editor = EditorViewModel(notebook: book, palette: shared, theme: .macaron, pages: .matchApp) { _ in }

        let violet = ToolColor(rgba: RGBA8(red: 0x7A, green: 0x3F, blue: 0xC4, alpha: 0xFF))
        editor.select(.ink(.highlighter))
        editor.setColor(violet)
        editor.setWidth(.thin)
        #expect(editor.tool == .ink(.highlighter, InkPreset(.highlighter, color: violet, width: .thin)))

        editor.select(.ink(.fountain))
        #expect(editor.tool == .ink(.fountain, InkPreset(.fountain, color: .black, width: .medium)))

        editor.select(.ink(.highlighter))
        #expect(editor.tool == .ink(.highlighter, InkPreset(.highlighter, color: violet, width: .thin)))
        withExtendedLifetime(scratch) {}
    }

    @Test("The eraser restores its mode, and the lasso is not remembered")
    func theEraserRestoresItsModeAndTheLassoIsNot() async throws {
        let (scratch, book) = try await notebook("vm-eraser")
        let shared = ToolPalette(store: MemoryPaletteStore())
        let editor = EditorViewModel(notebook: book, palette: shared, theme: .macaron, pages: .matchApp) { _ in }

        editor.selectEraser()
        #expect(editor.tool == .strokeEraser)
        editor.selectEraser(.standard)
        editor.setWidth(.thick)
        #expect(editor.tool == .standardEraser(.thick))

        editor.selectLasso()
        #expect(editor.tool == .lasso(.freehand))
        // The lasso left no trace, so the eraser is still what the palette
        // opens on and still the eraser the person was using.
        #expect(shared.lastKind == .eraser)
        editor.selectEraser()
        #expect(editor.tool == .standardEraser(.thick))
        withExtendedLifetime(scratch) {}
    }

    @Test("The pen held last outlives the eraser, the highlighter and the lasso, and a tab opens on the fountain pen's")
    func thePenHeldLastOutlivesOtherTools() async throws {
        let (scratch, book) = try await notebook("vm-last-ink")
        let shared = ToolPalette(store: MemoryPaletteStore())
        shared.remember(.strokeEraser)
        let editor = EditorViewModel(notebook: book, palette: shared, theme: .macaron, pages: .matchApp) { _ in }
        #expect(editor.tool.kind == .eraser)
        #expect(editor.lastPen == .fountain, "a tab that opens on the eraser has the fountain pen to go back to")

        editor.select(.ink(.brush))
        editor.selectEraser()
        editor.select(.ink(.highlighter))
        editor.selectLasso()
        editor.selectText()
        #expect(editor.lastPen == .brush, "the highlighter is not the pen")
        #expect(editor.penTool.kind == .ink(.brush))
        editor.select(.ink(editor.lastPen))
        #expect(editor.tool.kind == .ink(.brush))
        withExtendedLifetime(scratch) {}
    }

    @Test("Another kind of the pen is the same pen with another nib: its colour and width carry over, its settings are its own")
    func anotherKindOfThePenKeepsItsColourAndWidth() async throws {
        let (scratch, book) = try await notebook("vm-pen-kinds")
        let editor = EditorViewModel(notebook: book, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pages: .matchApp) { _ in }
        let teal = ToolColor(rgba: RGBA8(red: 0x1F, green: 0x9A, blue: 0x73, alpha: 0xFF))
        editor.select(.ink(.ball))
        editor.setColor(teal)
        editor.setWidth(.thick)
        guard case .ink(_, let ball) = editor.tool else { Issue.record("no pen in hand"); return }

        editor.select(.ink(.brush))
        guard case .ink(.brush, let brush) = editor.tool else { Issue.record("the brush pen is not in hand"); return }
        #expect(brush.color == teal && brush.widthMicrometres == ball.widthMicrometres)
        #expect(brush.tuning == PenTuning.defaults(.brush), "the brush keeps its own settings")
        #expect(editor.heldWidth == .thick)

        // Through the eraser and back: the pen is as it was left.
        editor.selectEraser()
        editor.select(.ink(.fountain))
        guard case .ink(.fountain, let fountain) = editor.tool else { Issue.record("the fountain pen is not in hand"); return }
        #expect(fountain.color == teal && editor.heldWidth == .thick)

        // The highlighter is a tool of its own, with its own colour and width.
        editor.select(.ink(.highlighter))
        guard case .ink(.highlighter, let highlighter) = editor.tool else { Issue.record("no highlighter"); return }
        #expect(highlighter.color == .yellow && editor.heldWidth == .medium)
        withExtendedLifetime(scratch) {}
    }

    @Test("A width set to another size is that width for every tool sharing its set, and the tool on it takes it")
    func aWidthResizedIsResizedForItsSet() async throws {
        let (scratch, book) = try await notebook("vm-resize")
        let store = MemoryPaletteStore()
        let palette = ToolPalette(store: store)
        let editor = EditorViewModel(notebook: book, palette: palette, theme: .macaron, pages: .matchApp) { _ in }
        editor.select(.ink(.ball))
        editor.setWidth(.thick)
        editor.resize(.thick, to: 1.2)
        guard case .ink(.ball, let ball) = editor.tool else { Issue.record("no pen in hand"); return }
        #expect(ball.widthMicrometres == 1_200 && editor.heldWidth == .thick)
        #expect(palette.widths.micrometres(.thick, for: .fountain) == 1_200, "one set for every kind of the pen")
        #expect(palette.widths.micrometres(.thick, for: .highlighter) == InkKind.highlighter.micrometres(.thick), "the highlighter's is its own")
        #expect(store.stored?.penWidths == [300, 450, 1_200])
        editor.select(.ink(.brush))
        #expect(editor.heldWidth == .thick)

        // A width not in hand: the hand stays where it is.
        editor.resize(.thin, to: 0.25)
        #expect(editor.heldWidth == .thick)
        #expect(palette.widths.pen == [250, 450, 1_200])

        // An eraser's: every mode that sat on the old size moves with it.
        editor.selectEraser(.standard)
        editor.setWidth(.medium)
        editor.resize(.medium, to: 80)
        #expect(editor.tool == .erase(.standard(diameter: 80)) && editor.heldWidth == .medium)
        #expect(palette.eraser(for: .stroke) == .stroke(diameter: 80), "the stroke eraser sat on the old medium")
        #expect(palette.eraser(for: .precision) == .precision(diameter: 80))

        // Set back to its seed, a set is no longer written.
        editor.resize(.medium, to: 60)
        #expect(store.stored?.eraserWidths == nil)
        withExtendedLifetime(scratch) {}
    }

    @Test("A width made dashed is taken by the tool on it, and another width is as it was")
    func aWidthDrawnDashed() async throws {
        let (scratch, book) = try await notebook("vm-dashed")
        defer { withExtendedLifetime(scratch) {} }
        let editor = EditorViewModel(notebook: book, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pages: .matchApp) { _ in }
        func line() -> LineLook? { if case .ink(_, let preset) = editor.tool { preset.line } else { nil } }
        editor.select(.ink(.ball))
        editor.setWidth(.thick)
        editor.setLine(.dashed, on: .thick)
        #expect(line() == .dashed && editor.heldWidth == .thick)
        editor.setLine(.dotted, on: .thin)
        #expect(line() == .dashed && editor.heldWidth == .thick)
        editor.setWidth(.medium)
        #expect(line() == .solid)
        editor.setWidth(.thin)
        #expect(line() == .dotted)
        editor.select(.ink(.brush))
        #expect(line() == .dotted && editor.heldWidth == .thin)
        editor.select(.ink(.highlighter))
        #expect(line() == .solid)
    }

    @Test("A width on an eraser sizes it in its own mode, in one tool write")
    func aWidthOnAnEraserSizesItInItsMode() async throws {
        let (scratch, book) = try await notebook("vm-eraser-width")
        let surface = RecordingSurface()
        let store = MemoryPaletteStore()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: store),
            theme: .macaron
        )
        editor.selectEraser()
        #expect(editor.tool == .strokeEraser)
        let told = surface.environments.count
        let saves = store.saves

        editor.setWidth(.thin)

        #expect(editor.tool == .strokeEraserSized(.thin), "the stroke eraser has sizes of its own")
        #expect(surface.environments.count == told + 1, "the runtime hears the eraser once")
        #expect(store.saves == saves + 1, "the palette writes once")
        #expect(store.stored?.eraserMode == .stroke)
        #expect(store.stored?.strokeEraser == EraserMode.stroke.diameter(.thin))

        // A width on an area eraser keeps its mode.
        editor.selectEraser(.precision)
        editor.setWidth(.thick)
        #expect(editor.tool == .precisionEraser(.thick))
        withExtendedLifetime(scratch) {}
    }

    @Test("The eraser menu's mode and size reach the runtime and the palette, one write each")
    func theEraserMenusChoicesReachTheRuntime() async throws {
        let (scratch, book) = try await notebook("vm-eraser-menu")
        let surface = RecordingSurface()
        let store = MemoryPaletteStore()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: store),
            theme: .macaron
        )
        editor.selectEraser(.precision)
        #expect(surface.environments.last?.tool == .eraser(CanvasEraser(.precision, diameter: EraserMode.precision.diameter(.medium))))
        let saves = store.saves

        editor.setEraserDiameter(3.5)
        #expect(editor.tool == .erase(.precision(diameter: 3.5)))
        #expect(surface.environments.last?.tool == .eraser(CanvasEraser(.precision, diameter: 3.5)))
        #expect(store.saves == saves + 1)

        editor.selectEraser(.stroke)
        #expect(surface.environments.last?.tool == .eraser(CanvasEraser(.stroke, diameter: EraserMode.stroke.diameter(.medium))))
        editor.selectEraser(.standard)
        #expect(editor.tool == .standardEraser(.medium), "each eraser keeps its own size")
        editor.selectEraser(.precision)
        #expect(editor.tool == .erase(.precision(diameter: 3.5)))
        #expect(store.stored?.eraserMode == .precision)
        withExtendedLifetime(scratch) {}
    }

    @Test("The pen menu's preset reaches the runtime as the engine's pen, and the colour keeps the rest")
    func thePenMenusPresetReachesTheRuntime() async throws {
        let (scratch, book) = try await notebook("vm-pen-menu")
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: book, surface: surface),
            palette: ToolPalette(store: MemoryPaletteStore()),
            theme: .macaron
        )
        editor.select(.ink(.brush))
        guard case .ink(.brush, var preset) = editor.tool else {
            Issue.record("the brush is not in hand"); return
        }
        preset.widthMicrometres = 2_700
        preset.tuning.pressureSensitivity = 900
        preset.tuning.stabilization = 250
        editor.setInkPreset(preset)
        guard case .pen(let pen, _, _) = surface.environments.last?.tool else {
            Issue.record("the runtime holds no pen"); return
        }
        #expect(pen.kind == .brush && pen.widthMicrometres == 2_700)
        #expect(pen.pressureSensitivity == 900 && pen.stabilization == 250)

        let teal = ToolColor(rgba: RGBA8(red: 0x1F, green: 0x9A, blue: 0x73, alpha: 0xFF))
        editor.setColor(teal)
        editor.setWidth(.thin)
        preset.color = teal
        preset.widthMicrometres = ToolWidths.builtIn.micrometres(.thin, for: .brush)
        #expect(editor.tool == .ink(.brush, preset), "a swatch and a width keep the settings")
        withExtendedLifetime(scratch) {}
    }

    @Test("A first tap on the eraser restores the last mode, and a second leaves it in hand")
    func aSecondEraserTapKeepsTheMode() async throws {
        let (scratch, book) = try await notebook("vm-eraser-mode")
        let shared = ToolPalette(store: MemoryPaletteStore())
        shared.remember(.precisionEraser(.thick))
        shared.remember(.ink(.fountain, InkPreset(.fountain, color: .black, width: .medium)))
        let editor = EditorViewModel(notebook: book, palette: shared, theme: .macaron, pages: .matchApp) { _ in }

        editor.selectEraser()
        #expect(editor.tool == .precisionEraser(.thick), "a first tap takes the mode the palette last held")

        // The second tap is the bar's, which opens the eraser's menu: the
        // mode is chosen there, never by tapping the cap again.
        editor.select(.eraser)
        #expect(editor.tool == .precisionEraser(.thick))

        editor.selectEraser(.stroke)
        editor.select(.ink(.ball))
        editor.select(.eraser)
        #expect(editor.tool == .strokeEraser, "coming back from a pen restores the mode")
        withExtendedLifetime(scratch) {}
    }

    @Test("A cap in hand shows that tab's tool, not the eraser mode another tab saved")
    func aHeldCapShowsItsOwnTabsTool() async throws {
        let shared = ToolPalette(store: MemoryPaletteStore())
        let (firstScratch, first) = try await notebook("vm-cap-a")
        let (secondScratch, second) = try await notebook("vm-cap-b")
        let one = EditorViewModel(notebook: first, palette: shared, theme: .macaron, pages: .matchApp) { _ in }
        let two = EditorViewModel(notebook: second, palette: shared, theme: .macaron, pages: .matchApp) { _ in }

        one.selectEraser(.standard)
        one.setWidth(.thick)
        two.selectEraser(.stroke)
        #expect(shared.eraserMode == .stroke)

        #expect(one.tool(for: .eraser) == .standardEraser(.thick))
        #expect(two.tool(for: .eraser) == .strokeEraser)

        one.selectEraser(.precision)
        #expect(one.tool(for: .eraser) == .precisionEraser(.medium), "the menu's choice shows on the cap")

        two.select(.ink(.fountain))
        #expect(two.tool(for: .eraser) == shared.eraserTool, "a cap not in hand shows what a tap restores")
        #expect(two.tool(for: .ink(.highlighter)) == shared.tool(for: .highlighter))
        withExtendedLifetime((firstScratch, secondScratch)) {}
    }
}

/// The view model's content intentions, over a surface that records instead
/// of drawing. What a test asserts here is the notebook's state and the
/// vocabulary the runtime was pushed: pixels are the renderer's suite.
@Suite("Editor view model: content")
@MainActor
struct EditorViewModelContentTests {
    /// A one-page notebook with that page loaded, and an editor over a
    /// recording surface.
    private func loaded(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorViewModel) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        surface.reporter = binding
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        return (scratch, notebook, surface, editor)
    }

    @Test("Image background preview is read-only and Apply replaces one asset in one undo step")
    func backgroundRemovalReplacesOneAsset() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("image-background-removal")
        let page = notebook.currentPageID
        await editor.importImage(try backgroundRemovalFixture())
        let layer = try #require(notebook.state(of: page)?.content?.layers.first)
        let reporter = try #require(surface.reporter)
        reporter.imageBackgroundRemovalRequested(on: page, layer: layer.id, placement: .identity)
        let request = try #require(editor.imageBackgroundRequest)

        let (image, original) = try await editor.imageForBackgroundRemoval(request)
        let worker = BackgroundRemoval.shared
        let thumbnail = try await worker.original(original, size: image.naturalSize)
        let preview = try await worker.preview(thumbnail, using: .auto)
        #expect(preview.model == .lightweight)
        #expect(notebook.state(of: page)?.content?.layers == [layer])
        let encoded = try await worker.encode(original, size: image.naturalSize, using: preview)
        let source = try #require(CGImageSourceCreateWithData(encoded as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(decoded.width == image.naturalSize.width && decoded.height == image.naturalSize.height)
        #expect(alpha(of: decoded, x: 8, y: 8) < alpha(of: decoded, x: 120, y: 120))
        #expect(alpha(of: decoded, x: 120, y: 120) > 180)
        // A transparent hole inside the subject must stay clear.
        #expect(alpha(of: decoded, x: 152, y: 120) < 10)

        try await editor.applyImageBackgroundRemoval(encoded, original: image, request: request)
        let replaced = try #require(notebook.state(of: page)?.content?.layers.first)
        let asset = try #require(replaced.payload.asset)
        #expect(asset != image.asset)
        #expect(replaced.id == layer.id && replaced.transform == layer.transform)
        #expect(surface.layersSeen[page] == [replaced], "Apply returns after the canvas receives the cutout")
        #expect(try await notebook.store.readAsset(image.asset) == original)
        #expect(try await notebook.store.readAsset(asset) == encoded)
        editor.export(EditorViewModel.ExportRequest(format: .image, pages: editor.pages(of: .thisPage), name: "Cutout"))
        try await waitUntil { !editor.exportedFiles.isEmpty }
        #expect(editor.exportedFiles.map(\.type) == [.png])
        await notebook.flush()
        let reopened = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        reopened.windowChanged(to: [page])
        try await waitUntil { reopened.state(of: page)?.content != nil }
        #expect(reopened.state(of: page)?.content?.layers == [replaced])
        #expect(await reopened.thumbnail(of: page) != nil)

        await #expect(throws: FormatFault.self) {
            try await editor.applyImageBackgroundRemoval(encoded, original: image, request: request)
        }
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers == [layer])
        editor.redo()
        #expect(notebook.state(of: page)?.content?.layers == [replaced])
    }

    @Test("Tolerance trims or expands an automatic cutout and carries through to the saved image")
    func adjustingSubjectMatte() async throws {
        let data = try backgroundRemovalFixture()
        let size = PixelSize(width: 320, height: 240)
        let worker = BackgroundRemoval.shared
        let image = try await worker.original(data, size: size)
        let matte = try await worker.matte(image, using: .auto)
        var settings = BackgroundRemoval.Settings()
        settings.feather = 0
        let baseline = try await worker.render(image, matte: matte, settings: settings)
        settings.tolerance = BackgroundRemoval.Settings.toleranceRange.lowerBound
        let expanded = try await worker.render(image, matte: matte, settings: settings)
        settings.tolerance = BackgroundRemoval.Settings.toleranceRange.upperBound
        let trimmed = try await worker.render(image, matte: matte, settings: settings)

        func opacityAcrossSubject(_ image: CGImage) -> Int {
            (0..<image.width).reduce(0) { $0 + alpha(of: image, x: CGFloat($1), y: 110) }
        }
        #expect(opacityAcrossSubject(expanded.image) > opacityAcrossSubject(baseline.image))
        #expect(opacityAcrossSubject(trimmed.image) < opacityAcrossSubject(baseline.image))
        #expect(alpha(of: trimmed.image, x: 120, y: 110) > 180)

        let dataWithTolerance = try await worker.encode(data, size: size, using: trimmed)
        let source = try #require(CGImageSourceCreateWithData(dataWithTolerance as CFData, nil))
        let decoded = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(opacityAcrossSubject(decoded) < opacityAcrossSubject(baseline.image))
    }

    @Test("Slide tolerance, enclosed content and feather adjust a reusable matte")
    func adjustingSlideMatte() async throws {
        let context = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 16, y: 16, width: 32, height: 32))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 25, y: 25, width: 14, height: 14))
        context.setFillColor(CGColor(gray: 0.8, alpha: 1))
        context.fill(CGRect(x: 5, y: 5, width: 6, height: 6))
        let source = try #require(context.makeImage())
        let worker = BackgroundRemoval.shared
        let matte = try await worker.matte(source, using: .slide)
        var settings = BackgroundRemoval.Settings()
        settings.tolerance = 1
        settings.feather = 0
        let crisp = try await worker.render(source, matte: matte, settings: settings)
        #expect(alpha(of: crisp.image, x: 32, y: 32) == 0)
        #expect(alpha(of: crisp.image, x: 8, y: 8) == 255)
        settings.tolerance = 50
        let tolerant = try await worker.render(source, matte: matte, settings: settings)
        #expect(alpha(of: tolerant.image, x: 8, y: 8) == 0)
        settings.protectInterior = true
        settings.feather = 3
        let softened = try await worker.render(source, matte: matte, settings: settings)
        #expect(alpha(of: softened.image, x: 32, y: 32) > 240)
        #expect(alpha(of: softened.image, x: 15, y: 32) > alpha(of: crisp.image, x: 15, y: 32))
    }

    private func backgroundRemovalFixture() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 320, height: 240, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.07, green: 0.18, blue: 0.34, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        let apple = CGRect(x: 75, y: 40, width: 160, height: 151)
        let gradient = try #require(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                               colors: [CGColor(red: 1, green: 0.65, blue: 0.34, alpha: 1),
                                                        CGColor(red: 0.75, green: 0.04, blue: 0.06, alpha: 1)] as CFArray,
                                               locations: [0, 1]))
        context.saveGState()
        context.addEllipse(in: apple)
        context.clip()
        context.drawRadialGradient(gradient, startCenter: CGPoint(x: 117, y: 154), startRadius: 3,
                                   endCenter: CGPoint(x: 117, y: 154), endRadius: 120, options: .drawsAfterEndLocation)
        context.restoreGState()
        context.setFillColor(CGColor(red: 0.26, green: 0.7, blue: 0.14, alpha: 1))
        context.fillEllipse(in: CGRect(x: 149, y: 185, width: 43, height: 21))
        context.clear(CGRect(x: 146, y: 114, width: 12, height: 12))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let encoder = try #require(CGImageDestinationCreateWithData(output, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, nil)
        try #require(CGImageDestinationFinalize(encoder))
        return output as Data
    }

    private func alpha(of image: CGImage, x: CGFloat, y: CGFloat) -> Int {
        var rgba = [UInt8](repeating: 0, count: 4)
        return rgba.withUnsafeMutableBytes { buffer in
            guard let pixel = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                        bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return -1 }
            pixel.draw(image, in: CGRect(x: -x, y: -y, width: CGFloat(image.width), height: CGFloat(image.height)))
            return Int(buffer[3])
        }
    }

    @Test("An insert with a text box open commits the box first, and its entry lands under the insert's")
    func insertCommitsAnOpenTextBoxFirst() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-insert-commits")
        let page = notebook.pageIDs[0]
        let box = try await openBox(on: page, typing: "answer", in: notebook, surface)
        #expect(editor.canUndo && editor.canRedo, "the buttons drive the typing while the box is open")

        await editor.importImage(try Fixture.imageData(width: 40, height: 30))
        #expect(editor.lastContentError == nil)
        #expect(!notebook.hasTextSession)
        #expect(typedText(in: box, on: page, of: notebook) == "answer")
        #expect(notebook.state(of: page)?.content?.layers.count == 2)

        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.map(\.id) == [box], "one undo takes the image and leaves the words")
        #expect(typedText(in: box, on: page, of: notebook) == "answer")
        editor.undo()
        #expect(notebook.state(of: page)?.content?.layers.isEmpty == true, "the box and its words are the next step")
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("An image or a link asked for while the canvas is still opening a box is refused, so nothing lands before the session's entry")
    func insertWhileABoxIsOpeningIsRefused() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-insert-opening")
        let page = notebook.pageIDs[0]
        notebook.createTextBox(on: page, at: PagePoint(x: 40, y: 40), typing: .builtIn)
        #expect(surface.openBox == nil, "the picture that leaves the box out has not landed")

        // The link goes first: the box can come up during the image's
        // awaits, and a commit after that ends the session and lets a link land.
        await editor.addLink(to: .internalPage(page))
        #expect(editor.lastContentError != nil)
        await editor.importImage(try Fixture.imageData(width: 40, height: 30))
        #expect(editor.lastContentError != nil)
        #expect(notebook.state(of: page)?.content?.layers.count == 1, "only the box")
        #expect(!notebook.canUndo, "nothing was recorded ahead of the session")

        try await waitUntil { surface.openBox != nil }
        editor.commitTextEditing()
        #expect(!notebook.hasTextSession)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Add page's popover puts a page either side of the one being read, on the paper chosen, and takes the reader to it")
    func addPageBesideThisOne() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-add-beside")
        let first = notebook.pageIDs[0]

        await editor.addPage(.after, template: .grid)
        #expect(editor.lastContentError == nil)
        let after = try #require(notebook.pageIDs.last)
        #expect(notebook.pageIDs == [first, after])
        #expect(notebook.paper(of: after) == .drawn(.grid))
        #expect(surface.calls.last == .scroll(after))

        // The reader is on the new page now, so before it is between the two.
        notebook.pageBecameCurrent(after)
        await editor.addPage(.before, template: try #require(editor.currentTemplate))
        #expect(editor.lastContentError == nil)
        #expect(notebook.pageIDs.count == 3)
        let before = notebook.pageIDs[1]
        #expect(notebook.pageIDs == [first, before, after])
        #expect(notebook.paper(of: before) == .drawn(.grid))
        let geometry = { (page: PageID) in notebook.descriptors.first { $0.id == page }?.geometry }
        #expect(geometry(before) == geometry(after))
        #expect(surface.calls.last == .scroll(before))
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Add page puts its pages where it says: a template, a photo, a scan and a PDF, before, after or last")
    func newPagesGoWhereAsked() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-add-places")
        let first = notebook.pageIDs[0]
        await editor.addPage(.last, template: .grid)
        let end = try #require(notebook.pageIDs.last)
        #expect(notebook.currentPageID == first)

        let cornell = PageTemplate(.lined, layout: .cornell)
        await editor.addPage(.last, size: .a5, orientation: .landscape, template: cornell)
        let sized = try #require(notebook.pageIDs.last)
        #expect(notebook.pageIDs == [first, end, sized])
        #expect(notebook.paper(of: sized) == .drawn(cornell))
        #expect(notebook.index.record(of: sized)?.geometry == PageSize.a5.geometry(.landscape))

        await editor.addPages(.before, photos: [try Fixture.imageData(width: 200, height: 100)])
        #expect(editor.lastContentError == nil)
        let photo = notebook.pageIDs[0]
        #expect(notebook.pageIDs == [photo, first, end, sized])
        #expect(notebook.index.record(of: photo)?.geometry == PageGeometry(width: 612, height: 306))
        #expect(surface.calls.last == .scroll(photo))

        await editor.importScan([try Fixture.imageData(width: 100, height: 200)], .last)
        #expect(notebook.pageIDs.dropLast() == [photo, first, end, sized])
        await editor.importPDF(try Fixture.pdfData(pages: 2), .before)
        #expect(notebook.pageIDs.count == 7)
        #expect(notebook.pageIDs[0] == photo && notebook.pageIDs[3] == first)
        #expect(notebook.paper(of: notebook.pageIDs[1])?.isAsset == true)
        #expect(editor.lastContentError == nil)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A selection's colors are shown and kept as its page is drawn: on dark paper, by night in a light notebook, and a highlight's as on white")
    func selectionColorsOnDarkPaper() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-dark-colors")
        let black = ToolColor.black
        editor.selectLasso()
        editor.selectionColorsRequested(SelectionColors(kept: [black.rgba], shown: [black.rgba], areHighlights: false), at: .zero) { _ in }
        #expect(editor.showsOnSelection(black) == black)
        await editor.setTemplate(PageTemplate(.lined, color: .dark))
        let shown = editor.showsOnSelection(black)
        #expect(shown == ToolColor(rgba: PageAppearance.dark.draws(black.rgba)) && shown != black)
        #expect(editor.keeps(shown) == black)
        var given: [SelectionColor] = []
        editor.selectionColorsRequested(SelectionColors(kept: [], shown: [], areHighlights: true), at: .zero) { given.append($0) }
        #expect(editor.showsOnSelection(.red) == editor.colors.highlightShown(.red))
        editor.colorSelection(.red)
        editor.colorSelection(.red)
        #expect(given == [SelectionColor(ink: ToolColor.red.rgba, highlight: editor.colors.highlight(of: .red).rgba)], "once, and laid as the highlighter lays it")
        #expect(editor.isSelection(in: .red) && !editor.isSelection(in: .green))
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Another template goes on the page being read and on no other")
    func aTemplateChangesOnePage() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-one-page")
        await editor.addPage(.after, template: .grid)
        let pages = notebook.pageIDs
        let legal = PageTemplate(.lined, layout: .legal, color: .yellow)
        await editor.setTemplate(legal)
        #expect(editor.lastContentError == nil)
        #expect(pages.map { notebook.paper(of: $0) } == [.drawn(legal), .drawn(.grid)])
        #expect(editor.currentTemplate == legal)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("The page the pages are turning toward is mirrored by its place, and at rest there is none, while the current page stays the notebook's")
    func theTurningPageIsMirrored() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-turning")
        let first = notebook.pageIDs[0]
        await editor.addPage(.after, template: .blank)
        let second = try #require(notebook.pageIDs.last)
        notebook.pageBecameCurrent(first)
        #expect(editor.turningPageIndex == nil)

        editor.binding.pagesTurning(toward: second)
        #expect(editor.turningPageIndex == 1)
        #expect(notebook.currentPageID == first, "a turn under way is no new current page")

        editor.binding.pagesTurning(toward: nil)
        #expect(editor.turningPageIndex == nil)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A page added or moved to the trash with a text box open commits the box first")
    func addOrTrashPageCommitsAnOpenTextBoxFirst() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-page-commits")
        let page = notebook.pageIDs[0]
        let first = try await openBox(on: page, typing: "first", in: notebook, surface)

        await editor.addPage(.after, size: .letter, orientation: .portrait, template: .blank)
        #expect(editor.lastContentError == nil)
        #expect(!notebook.hasTextSession)
        #expect(typedText(in: first, on: page, of: notebook) == "first")
        #expect(notebook.pageCount == 2)
        let committed = try #require(surface.calls.lastIndex(of: .commitTextEditing))
        let scrolled = try #require(surface.calls.lastIndex { if case .scroll = $0 { true } else { false } })
        #expect(committed < scrolled, "the box closed before the reader was taken away from it")

        _ = try await openBox(on: page, typing: "second", in: notebook, surface)
        editor.moveCurrentPageToTrash()
        #expect(!notebook.hasTextSession)
        #expect(surface.openBox == nil, "the box reported its words before its page went")
        #expect(notebook.pageCount == 1 && !notebook.pageIDs.contains(page), "the page with the box was the current one")
        let recommitted = try #require(surface.calls.lastIndex(of: .commitTextEditing))
        let dropped = try #require(surface.calls.lastIndex { if case .setPages(let ids, _, _) = $0 { !ids.contains(page) } else { false } })
        #expect(recommitted < dropped)
        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A photo becomes the current page's paper, and the page takes the photo's aspect")
    func photoBecomesThePaper() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-paper-photo")
        let page = notebook.pageIDs[0]
        let ordersBefore = surface.pagesSet.count

        await editor.setPaper(photo: try Fixture.imageData(width: 200, height: 100))

        #expect(editor.lastContentError == nil)
        guard case .image = try #require(notebook.paper(of: page)) else {
            Issue.record("the paper is not an image"); return
        }
        // The asset fills the page rectangle, so the rectangle is the asset's
        // shape at the page's width.
        #expect(notebook.index.record(of: page)?.geometry == PageGeometry(width: 612, height: 306))
        #expect(surface.pagesSet.count > ordersBefore, "the geometry changed, so the order is restated")
        try await waitUntil { surface.calls.contains(.updateComposite(page)) }

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("This page flattened becomes the new page's paper, and the source is untouched")
    func flattenedPageBecomesTheNextPagesPaper() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-flatten")
        let source = notebook.pageIDs[0]
        let layer = Fixture.imageLayer()
        try await notebook.addLayer(layer, assetData: try Fixture.imageData(width: 40, height: 30), on: source)
        notebook.inkChanged(on: source, TestInk.drawing(strokes: 2))
        let ink = try #require(notebook.state(of: source)?.content?.ink)

        await editor.addPageFlatteningCurrentPage(.after, size: .letter, orientation: .portrait)

        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 2)
        let created = try #require(notebook.pageIDs.last)
        guard case .image(let asset) = try #require(notebook.paper(of: created)) else {
            Issue.record("the new page's paper is not an image"); return
        }
        #expect(try await notebook.store.readAsset(asset).count > 0)

        // The source keeps its ink and its layer.
        #expect(notebook.state(of: source)?.content?.ink == ink)
        #expect(notebook.state(of: source)?.content?.layers.map(\.id) == [layer.id])
        #expect(notebook.paper(of: source) == .drawn(.blank))

        let order = try #require(surface.calls.lastIndex { if case .setPages(let ids, _, _) = $0 { ids.contains(created) } else { false } })
        let scroll = try #require(surface.calls.lastIndex(of: .scroll(created)))
        #expect(scroll > order)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A link is one layer, one history entry, and it reaches the runtime")
    func addingALink() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-link")
        let page = notebook.pageIDs[0]
        let target = LinkTarget.externalPage(notebook: NotebookID(), page: PageID())

        await editor.addLink(to: target)

        #expect(editor.lastContentError == nil)
        let layers = try #require(notebook.state(of: page)?.content?.layers)
        #expect(layers.count == 1)
        guard case .link(let link) = try #require(layers.first).payload else {
            Issue.record("the layer is not a link"); return
        }
        #expect(link.target == target)
        #expect(notebook.canUndo, "minting a link is an edit, and it is on the stack")
        try await waitUntil { surface.layersSeen[page]?.map(\.id) == [layers[0].id] }

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Duplicating a page pushes the new order, its content, and takes the reader to it")
    func duplicatingAPagePushesAndScrolls() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-duplicate")
        let source = notebook.pageIDs[0]
        notebook.inkChanged(on: source, TestInk.drawing(strokes: 1))

        await editor.duplicatePage(source)

        #expect(editor.lastContentError == nil)
        let copy = try #require(notebook.pageIDs.last)
        #expect(notebook.pageIDs == [source, copy])

        let order = try #require(surface.calls.lastIndex { if case .setPages(let ids, _, _) = $0 { ids == [source, copy] } else { false } })
        let installed = try #require(surface.calls.lastIndex(of: .installContent(copy, editable: true)))
        let scroll = try #require(surface.calls.lastIndex(of: .scroll(copy)))
        #expect(order < installed)
        #expect(installed < scroll)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Scrolling to a page this notebook does not hold returns false and asks the runtime nothing")
    func scrollingToAPageNotHeldReturnsFalse() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-scroll-unknown")
        let before = surface.calls.count

        #expect(!editor.scroll(to: PageID()))
        #expect(surface.calls.count == before)
        #expect(editor.scroll(to: notebook.pageIDs[0]))
        #expect(surface.calls.last == .scroll(notebook.pageIDs[0]))

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A bookmark reaches `navigatorPages` through the drain with no structure change")
    func aBookmarkReachesTheMirrors() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-bookmark")
        let page = notebook.pageIDs[0]
        let callsBefore = surface.calls.count
        #expect(editor.navigatorPages.first?.bookmark == nil)

        editor.bookmark(page, titled: "Chapter one")

        // This is the whole mechanism: `intention` drains whether or not the
        // mutation queued anything, and the drain refreshes the mirrors, so a
        // mark needs no `NotebookChange` case and no `emitStructure`.
        #expect(editor.navigatorPages.first?.bookmark == "Chapter one")
        #expect(surface.calls.count == callsBefore, "a mark sends the runtime nothing")

        editor.bookmark(page, titled: "")
        #expect(editor.navigatorPages.first?.bookmark == "", "a mark nobody named is still a mark")

        editor.removeBookmark(page)
        #expect(editor.navigatorPages.first?.bookmark == nil)
        #expect(surface.calls.count == callsBefore)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A PDF lands after a page with ink on it, and the reader is taken to its first page")
    func importingAPDFLandsOnItsFirstPage() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-pdf-lands")
        let first = notebook.pageIDs[0]
        notebook.inkChanged(on: first, TestInk.drawing(strokes: 1))

        await editor.importPDF(try Fixture.pdfData(pages: 2))

        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 3)
        #expect(notebook.pageIDs.first == first, "a page with ink on it is kept")
        let made = Array(notebook.pageIDs.dropFirst())
        #expect(surface.pagesSet.last == [first] + made)
        #expect(surface.calls.last { if case .scroll = $0 { true } else { false } } == .scroll(made[0]))

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A PDF imported into an untouched one-page notebook takes the blank page's place")
    func importingIntoAnUntouchedNotebookReplacesTheBlankPage() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-pdf-replaces")
        let blank = notebook.pageIDs[0]

        await editor.importPDF(try Fixture.pdfData(pages: 3))

        #expect(editor.lastContentError == nil)
        let made = notebook.pageIDs
        #expect(made.count == 3)
        #expect(!made.contains(blank))
        for (offset, page) in made.enumerated() {
            guard case .pdf(_, let sourcePageIndex) = try #require(notebook.paper(of: page)) else {
                Issue.record("page \(page) is not PDF paper"); continue
            }
            #expect(sourcePageIndex == offset)
        }
        #expect(notebook.currentPageID == made[0])
        #expect(surface.pagesSet.last == made)
        #expect(surface.calls.last { if case .scroll = $0 { true } else { false } } == .scroll(made[0]))

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A PDF with a page outside the bounds is refused whole: no page, no push, no asset, nothing owed")
    func aPDFWithAPageOutsideTheBoundsMakesNothing() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-pdf-bounds")
        let pages = notebook.pageIDs
        await notebook.flush()
        #expect(!notebook.isDirty)
        let ordersBefore = surface.pagesSet
        let assets = scratch.assetsURL.path
        let assetsBefore = (try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? []

        await editor.importPDF(try Fixture.shapedPDF(sizes: [CGSize(width: 400, height: 600), CGSize(width: 5000, height: 600)]))

        #expect(editor.lastContentError == .invalidWrite("PDF page 2 is outside the page bounds"))
        #expect(notebook.pageIDs == pages)
        #expect(notebook.pageCount == pages.count)
        #expect(surface.pagesSet == ordersBefore)
        #expect(!notebook.isDirty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? []) == assetsBefore)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A scan becomes one page per scanned page, in order, each taking the scan's aspect")
    func scanBecomesPages() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-scan")
        let first = notebook.pageIDs[0]

        await editor.importScan([
            try Fixture.imageData(width: 200, height: 100),
            try Fixture.imageData(width: 100, height: 200),
            try Fixture.imageData(width: 300, height: 300),
        ])

        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 4)
        #expect(notebook.pageIDs.first == first, "the scan lands after the page it was started from")
        let made = Array(notebook.pageIDs.dropFirst())

        // The page keeps the width it was scanned into and takes the scan's
        // shape, the way asset paper is measured everywhere else.
        let geometries = made.map { notebook.index.record(of: $0)?.geometry }
        #expect(geometries == [
            PageGeometry(width: 612, height: 306),
            PageGeometry(width: 612, height: 1224),
            PageGeometry(width: 612, height: 612),
        ])

        for page in made {
            guard case .image(let asset) = try #require(notebook.paper(of: page)) else {
                Issue.record("a scanned page's paper is not an image"); return
            }
            #expect(try await notebook.store.readAsset(asset).count > 0)
        }

        // The reader lands on the first page made, so a scan reads from its
        // beginning, and the order reaches the runtime before the scroll does.
        let order = try #require(surface.calls.lastIndex { if case .setPages(let ids, _, _) = $0 { ids.contains(made[0]) } else { false } })
        let scroll = try #require(surface.calls.lastIndex(of: .scroll(made[0])))
        #expect(scroll > order)
        #expect(!surface.calls.contains(.scroll(made[2])), "the first page made, not the last")

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A scan lands after the current page, not before it and not at the end")
    func scanLandsAfterTheCurrentPage() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-scan-after")
        let first = notebook.pageIDs[0]
        let last = notebook.appendPage()
        #expect(notebook.currentPageID == first, "the reader is still on page 1")

        await editor.importScan([
            try Fixture.imageData(width: 200, height: 100),
            try Fixture.imageData(width: 100, height: 200),
            try Fixture.imageData(width: 300, height: 300),
        ])

        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 5)
        #expect(notebook.pageIDs.first == first)
        #expect(notebook.pageIDs.last == last)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A scanned page that will not decode stops the run, and what was made is kept and owed to the disk")
    func scanStopsOnAPageThatWillNotDecode() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-scan-refused")
        let first = notebook.pageIDs[0]
        await notebook.flush()
        #expect(!notebook.isDirty, "the notebook starts clean, so the dirt below is the scan's")

        await editor.importScan([
            try Fixture.imageData(width: 200, height: 100),
            Data("not an image".utf8),
            try Fixture.imageData(width: 300, height: 300),
        ])

        #expect(editor.lastContentError != nil)
        // The page before the bad one is kept; nothing after it is made.
        #expect(notebook.pageCount == 2)
        let made = try #require(notebook.pageIDs.last)
        #expect(notebook.pageIDs == [first, made])
        // The canvas is told about the pages the stopped run made, and they
        // are owed to the disk.
        #expect(surface.pagesSet.last == [first, made])
        #expect(notebook.isDirty)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A cancelled scan makes no page, reports nothing, and takes the reader nowhere")
    func aCancelledScanDoesNothing() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-scan-cancel")
        let ordersBefore = surface.pagesSet.count
        let scrollsBefore = surface.calls.count { if case .scroll = $0 { true } else { false } }

        await editor.importScan([])

        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 1)
        #expect(surface.pagesSet.count == ordersBefore)
        #expect(surface.calls.count { if case .scroll = $0 { true } else { false } } == scrollsBefore)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Drawn paper on a PDF page is refused, and the index is as it was")
    func drawnPaperOnAPDFPageIsRefused() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-paper-pdf-drawn")
        await editor.importPDF(try Fixture.pdfData(pages: 1))
        let page = notebook.currentPageID
        guard case .pdf = try #require(notebook.paper(of: page)) else {
            Issue.record("the current page is not PDF paper"); return
        }
        await notebook.flush()
        let before = notebook.index

        await editor.setTemplate(.lined)

        #expect(editor.lastContentError == .invalidWrite("paper refused: pageHasAssetPaper"))
        #expect(notebook.index == before)
        #expect(!notebook.isDirty)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A photo on an empty PDF page is refused, and nothing is written")
    func photoPaperOnAPDFPageIsRefused() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-paper-pdf-photo")
        await editor.importPDF(try Fixture.pdfData(pages: 1))
        let page = notebook.currentPageID
        // Loaded and empty, so its paper is the one reason left to refuse.
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        let paper = try #require(notebook.paper(of: page))
        let assets = scratch.assetsURL.path
        let assetsBefore = Set((try? FileManager.default.contentsOfDirectory(atPath: assets)) ?? [])

        await editor.setPaper(photo: try Fixture.imageData(width: 200, height: 100))

        #expect(editor.lastContentError == .invalidWrite("paper refused: pageHasAssetPaper"))
        #expect(notebook.paper(of: page) == paper)
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: assets)) == assetsBefore)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("Moving the only page to the trash is refused with a reason and changes nothing; the next move clears it")
    func trashingTheOnlyPageSaysWhy() async throws {
        let (scratch, notebook, surface, editor) = try await loaded("vm-delete-only")
        let page = notebook.pageIDs[0]
        #expect(!editor.canTrashPages)
        let callsBefore = surface.calls.count

        editor.moveCurrentPageToTrash()

        #expect(editor.lastContentError == .invalidWrite("the only page can't be moved to the trash"))
        #expect(notebook.pageIDs == [page])
        #expect(surface.calls.count == callsBefore, "nothing was committed or pushed")

        editor.addPage(after: page)
        #expect(editor.canTrashPages)
        #expect(editor.lastContentError == .invalidWrite("the only page can't be moved to the trash"))
        editor.moveCurrentPageToTrash()
        #expect(editor.lastContentError == nil)
        #expect(notebook.pageCount == 1)

        withExtendedLifetime(scratch) {}
        _ = await notebook.close()
    }

    @Test("A page with ink refuses a photo as its paper, and nothing is written")
    func photoIsRefusedOnAPageWithInk() async throws {
        let (scratch, notebook, _, editor) = try await loaded("vm-paper-photo-refused")
        let page = notebook.pageIDs[0]
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 1))

        await editor.setPaper(photo: try Fixture.imageData(width: 200, height: 100))

        #expect(editor.lastContentError != nil)
        #expect(notebook.paper(of: page) == .drawn(.blank))
        // The refusal is decided before the photo is stored, so the asset
        // directory is as empty as it was.
        let assets = (try? FileManager.default.contentsOfDirectory(atPath: scratch.assetsURL.path)) ?? []
        #expect(assets.isEmpty)

        _ = await notebook.close()
    }
}

/// Leaving the foreground and closing, over a recording surface that can
/// defer a retire the way a stroke on screen does.
@Suite("Editor view model: lifecycle")
@MainActor
struct EditorViewModelLifecycleTests {
    /// A one-page notebook with its page in the window and loaded. The
    /// binding is the test's, so the test can report a deferred retire.
    private func opened(_ name: String) async throws -> (Scratch, Notebook, RecordingSurface, EditorBinding, EditorViewModel) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let binding = EditorBinding(notebook: notebook, surface: surface)
        let editor = EditorViewModel(binding: binding, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron)
        let page = notebook.pageIDs[0]
        binding.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        return (scratch, notebook, surface, binding, editor)
    }

    /// The page's stroke count as a fresh open reads it from disk.
    private func strokesOnDisk(_ scratch: Scratch, _ page: PageID) async throws -> Int? {
        let reopened = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        reopened.windowChanged(to: [page])
        try await waitUntil { reopened.state(of: page)?.content != nil }
        let count = reopened.state(of: page)?.content?.ink.strokes.count
        _ = await reopened.close()
        return count
    }

    @Test("Close waits for a deferred retire, however long, and saves the ink it carries")
    func closeWaitsForTheStroke() async throws {
        let (scratch, notebook, surface, binding, editor) = try await opened("vm-close-stroke")
        let page = notebook.pageIDs[0]
        surface.deferring = [page]

        let closing = Task { await editor.close() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!notebook.isClosed, "the stroke is not in custody yet")

        binding.retired(page, finalInk: TestInk.drawing(strokes: 2))
        #expect(await closing.value == .clean)
        #expect(try await strokesOnDisk(scratch, page) == 2)
    }

    @Test("A page retired earlier in the session and deferred at close is waited for again")
    func closeWaitsForAPageRetiredEarlier() async throws {
        let (scratch, notebook, surface, binding, editor) = try await opened("vm-close-earlier")
        let page = notebook.pageIDs[0]
        // A turn away retires the page and drops it; the turn back loads it
        // again, and its canvas is new.
        binding.retired(page, finalInk: nil)
        binding.windowChanged(to: [])
        binding.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        surface.deferring = [page]

        let closing = Task { await editor.close() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(!notebook.isClosed, "the earlier retire is not this close's")

        binding.retired(page, finalInk: TestInk.drawing(strokes: 2))
        #expect(await closing.value == .clean)
        #expect(try await strokesOnDisk(scratch, page) == 2)
    }

    @Test("Leaving the foreground tells the runtime to end the tool uses nothing can touch")
    func leavingTheForegroundEndsToolUses() async throws {
        let (scratch, notebook, surface, _, editor) = try await opened("vm-foreground")
        editor.endToolUses()
        #expect(surface.calls.last == .endToolUses)
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }
}

/// A box opened on `page` as a text-tool tap opens one, with `typed` in it
/// and nothing committed: the begin has landed on the surface, which holds
/// the draft the way the runtime's overlay does.
@MainActor
func openBox(on page: PageID, typing typed: String, in notebook: Notebook, _ surface: RecordingSurface) async throws -> LayerID {
    notebook.createTextBox(on: page, at: PagePoint(x: 40, y: 40), typing: .builtIn)
    try await waitUntil { surface.openBox != nil }
    surface.type(typed)
    return try #require(surface.openBox?.layer)
}

/// The words the notebook holds in `layer`, or nil when it holds no such
/// text layer.
@MainActor
func typedText(in layer: LayerID, on page: PageID, of notebook: Notebook) -> String? {
    let found = notebook.state(of: page)?.content?.layers.first { $0.id == layer }
    guard case .text(let text) = found?.payload else { return nil }
    return text.runs.map(\.string).joined()
}
