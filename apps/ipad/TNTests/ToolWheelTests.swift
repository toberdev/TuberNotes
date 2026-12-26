import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// The editor's half of the wheel: what each place holds, and that a pick is
/// the call the bar makes.
@Suite("The wheel: the editor")
@MainActor
struct ToolWheelTests {
    private func editor(_ name: String) async throws -> (Scratch, EditorViewModel, RecordingSurface) {
        let scratch = try Scratch(name)
        let (editor, surface) = self.editor(try await Notebook.create(at: scratch.notebookURL, schedule: fast))
        return (scratch, editor, surface)
    }

    private func editor(_ notebook: Notebook) -> (EditorViewModel, RecordingSurface) {
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate
        )
        editor.canvasHost.view.frame = CGRect(x: 0, y: 0, width: 834, height: 1210)
        return (editor, surface)
    }

    private let tip = CGPoint(x: 420, y: 600)

    /// A squeeze, a lean into `spot`, and the release, as the canvas says it.
    private func squeeze(_ editor: EditorViewModel, _ surface: RecordingSurface, picking spot: WheelSpot?, seen: Bool = true, setup: WheelSetup = .test) {
        editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: setup)
        surface.onLetGo = { [weak editor] in
            if let spot { editor?.binding.wheelPicked(spot, seen: seen) }
        }
        editor.pencilSqueezeEnded(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: setup)
    }

    @Test("Every place holds what the person put there, with the tool in hand's options showing first")
    func opens() async throws {
        let (scratch, editor, surface) = try await editor("wheel-opens")
        editor.select(.ink(.ball))
        editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: .test)
        let wheel = try #require(editor.wheel)
        #expect(surface.rings == [wheel.ring])
        #expect(wheel.places.map(\.item) == WheelOptions.builtIn.places)
        #expect(wheel.ring.held == 4 && wheel.places[4].tool == editor.tool, "the pen's place is the pen in hand")
        let swatches = editor.colors.toolbar.map(\.color)
        #expect(wheel.places[4].options == swatches.map(WheelOption.color) + ToolWidth.allCases.map(WheelOption.width))
        #expect(wheel.places[3].options == [.eraser(.precision), .eraser(.standard), .eraser(.stroke)])
        #expect(wheel.places[1].options.isEmpty)
        editor.pencilSqueezeCancelled()
        #expect(editor.wheel == nil)
        withExtendedLifetime(scratch) {}
    }

    @Test("A pick is the call the bar makes: a tool, a color, a width, a mode, a shape")
    func picks() async throws {
        let (scratch, editor, surface) = try await editor("wheel-picks")
        editor.select(.ink(.fountain))
        squeeze(editor, surface, picking: .place(3))
        #expect(editor.tool == editor.palette.eraserTool && editor.wheel == nil)
        squeeze(editor, surface, picking: .option(of: 3, 1))
        #expect(editor.tool == .erase(editor.palette.eraser(for: .standard)))
        squeeze(editor, surface, picking: .option(of: 5, 1))
        #expect(editor.tool == .lasso(.rectangle))
        let run = editor.colors.toolbar.map(\.color)
        squeeze(editor, surface, picking: .option(of: 4, 2))
        #expect(editor.tool.isPen && editor.tool.color == run[2], "the pen last held, in that color")
        squeeze(editor, surface, picking: .option(of: 4, run.count + 2))
        #expect(editor.heldWidth == .thick)
        squeeze(editor, surface, picking: .option(of: 0, 1))
        guard case .text(let style, _) = editor.tool else { Issue.record("no text tool"); return }
        #expect(style.color == run[1].rgba)
        #expect(surface.environments.last?.tool == editor.tool.canvasTool, "the runtime heard a tool, as from the bar")
        withExtendedLifetime(scratch) {}
    }

    @Test("Paint bucket goes on the wheel like any other tool, and is not on it as it comes")
    func bucket() async throws {
        let (scratch, editor, surface) = try await editor("wheel-bucket")
        #expect(!WheelOptions.builtIn.places.contains(.tool(.bucket)))
        var options = WheelOptions.builtIn
        options.put(.tool(.bucket), in: 0)
        let setup = WheelSetup(options: options, hand: .right)
        let run = editor.colors.toolbar.map(\.color)
        editor.select(.ink(.ball))
        squeeze(editor, surface, picking: .place(0), setup: setup)
        #expect(editor.tool == editor.palette.bucketTool)
        squeeze(editor, surface, picking: .option(of: 0, 2), setup: setup)
        #expect(editor.tool == .bucket(run[2]))
        editor.openWheel(at: tip, setup)
        #expect(editor.wheel?.ring.held == 0 && editor.wheel?.places[0].options == run.map(WheelOption.color) && editor.wheel?.places[0].held == [2])
        editor.closeWheel()
        withExtendedLifetime(scratch) {}
    }

    @Test("Only a pick nobody saw is said, with the tool it took up")
    func says() async throws {
        let (scratch, editor, surface) = try await editor("wheel-says")
        editor.select(.ink(.fountain))
        squeeze(editor, surface, picking: .place(5), seen: true)
        #expect(editor.wheelNote == nil)
        squeeze(editor, surface, picking: .place(2), seen: false)
        #expect(editor.wheelNote?.tool == editor.tool && editor.wheelNote?.tip == tip)
        withExtendedLifetime(scratch) {}
    }

    @Test("Undo is the notebook's one undo and says what it took back, as two fingers' does")
    func undoes() async throws {
        let (scratch, editor, surface) = try await editor("wheel-undo")
        let page = editor.notebook.pageIDs[0]
        editor.binding.windowChanged(to: [page])
        try await waitUntil { editor.notebook.state(of: page)?.content != nil }
        editor.binding.inkChanged(on: page, TestInk.drawing(strokes: 1))
        squeeze(editor, surface, picking: .place(1), seen: false)
        #expect(editor.notebook.state(of: page)?.content?.ink.strokes.isEmpty == true)
        #expect(editor.tapNote?.says == .undid(.strokes(1)))
        #expect(editor.wheelNote == nil)
        withExtendedLifetime(scratch) {}
    }

    @Test("Last tool and Ask, and what cannot be done here is not done")
    func others() async throws {
        let (scratch, editor, surface) = try await editor("wheel-others")
        let setup = WheelSetup(options: WheelOptions(places: [.lastTool, .ask, .undo, .redo, .pen, .tool(.lasso)]), hand: .left)
        editor.select(.ink(.fountain))
        let held = editor.tool
        squeeze(editor, surface, picking: .place(0), setup: setup)
        #expect(editor.tool == held, "no tool before this one")
        editor.selectLasso()
        squeeze(editor, surface, picking: .place(0), setup: setup)
        #expect(editor.tool == held)
        var asked = 0
        editor.onAskPicked = { asked += 1 }
        squeeze(editor, surface, picking: .place(1), setup: setup)
        #expect(asked == 1)
        withExtendedLifetime(scratch) {}

        let open = try await OpenBoard.new("wheel-board")
        let (board, canvas) = self.editor(open.notebook)
        board.select(.ink(.fountain))
        squeeze(board, canvas, picking: .place(0))
        #expect(board.tool.isPen, "a whiteboard has no typing")
        board.onAskPicked = { asked += 1 }
        squeeze(board, canvas, picking: .place(1), setup: setup)
        #expect(asked == 2, "but it has Ask")
        withExtendedLifetime(open) {}
    }

    @Test("It does not open under a stroke, goes when the tool changes another way, and squeezing again opens another")
    func goes() async throws {
        let (scratch, editor, surface) = try await editor("wheel-goes")
        editor.select(.ink(.fountain))
        surface.isStrokeInFlight = true
        editor.pencilSqueezeBegan(writing: .nothing, effect: .wheel, system: .ignore, at: tip, setup: .test)
        #expect(editor.wheel == nil && surface.rings.isEmpty)
        editor.pencilSqueezeEnded(writing: .nothing, effect: .wheel, system: .ignore, at: tip, setup: .test)
        surface.isStrokeInFlight = false

        squeeze(editor, surface, picking: nil)
        #expect(editor.wheel != nil, "let go without a lean, it stays up")
        editor.selectLasso()
        #expect(editor.wheel == nil && surface.wheelsClosed == 1)

        squeeze(editor, surface, picking: nil)
        let first = try #require(editor.wheel?.serial)
        squeeze(editor, surface, picking: nil)
        let second = try #require(editor.wheel?.serial, "the same squeeze again")
        #expect(second > first)

        // A double tap has nothing to hold it by.
        editor.perform(.wheel, system: .ignore, at: tip, setup: .test)
        #expect((editor.wheel?.serial ?? 0) > second && surface.letGoes == 4)
        withExtendedLifetime(scratch) {}
    }

    @Test("A tip that touched beside it has the squeeze's tool, and the release picks nothing")
    func writesDuringASqueeze() async throws {
        let (scratch, editor, surface) = try await editor("wheel-writes")
        editor.select(.ink(.fountain))
        for (tool, armed) in [
            (SqueezeTool.lasso, CanvasTool.lasso(.freehand)), (.boxLasso, .lasso(.rectangle)),
            (.highlighter, editor.colors.laid(editor.palette.tool(for: InkKind.highlighter)).canvasTool), (.eraser, editor.palette.eraserTool.canvasTool),
        ] {
            editor.pencilSqueezeBegan(writing: tool, effect: .wheel, system: .ignore, at: tip, setup: .test)
            #expect(surface.temporaryTool == armed)
            surface.usedTemporaryTool = true
            editor.binding.wheelClosed()
            let before = surface.letGoes
            editor.pencilSqueezeEnded(writing: tool, effect: .wheel, system: .ignore, at: tip, setup: .test)
            #expect(surface.letGoes == before && editor.wheel == nil && surface.temporaryTool == nil)
            #expect(editor.tool.isPen, "the tool in the bar stays the pen")
        }
        editor.pencilSqueezeBegan(writing: .nothing, effect: .wheel, system: .ignore, at: tip, setup: .test)
        #expect(surface.temporaryTool == nil)
        editor.pencilSqueezeCancelled()
        withExtendedLifetime(scratch) {}
    }

    @Test("Held still, the tip opens it, or does whatever else it is bound to")
    func tipHeld() async throws {
        let (scratch, editor, surface) = try await editor("wheel-tip")
        editor.select(.ink(.fountain))
        var held: [CGPoint] = []
        editor.onTipHeld = { held.append($0) }
        editor.binding.tipHeld(at: tip)
        #expect(held == [tip], "what it is bound to is the app's to say")
        editor.pencilHeldStill(at: tip, effect: .wheel, setup: .test)
        #expect(editor.wheel?.ring.tip == tip && surface.letGoes == 0, "the tip holds it until it lifts")
        editor.closeWheel()
        editor.pencilHeldStill(at: tip, effect: .eraserAndBack, setup: .test)
        #expect(editor.tool == editor.palette.eraserTool && editor.wheel == nil)
        withExtendedLifetime(scratch) {}
    }

    // MARK: Setting it out

    @Test("While someone presents the laser is on the wheel, in place of what a talk needs least; a pick takes it up, and it is never one of the places a person sets")
    func laser() async throws {
        #expect(!WheelItem.offered.contains(.laser) && !WheelOptions.builtIn.places.contains(.laser))
        let shown = WheelOptions.builtIn.presenting
        #expect(shown.count == WheelRing.placeCount && Set(shown).count == shown.count && shown.contains(.laser))
        #expect(zip(shown, WheelOptions.builtIn.places).count { $0 != $1 } == 1, "every other place is where the hand knows it")
        let (scratch, editor, surface) = try await editor("wheel-laser")
        editor.select(.ink(.ball))
        editor.present(AudienceSetup(showsWholePage: false, isBlank: false))
        let place = try #require(shown.firstIndex(of: .laser))
        squeeze(editor, surface, picking: .place(place))
        #expect(editor.isLaserOn)
        guard case .laser? = surface.environments.last?.tool else { Issue.record("the canvas was not told"); return }
        #expect(editor.tool.isPen, "the pen is there for after")
        editor.present(nil)
        #expect(!editor.isLaserOn)
        editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: tip, setup: .test)
        #expect(editor.wheel?.places.map(\.item) == WheelOptions.builtIn.places)
        editor.pencilSqueezeCancelled()
        withExtendedLifetime(scratch) {}
    }

    @Test("The places are filled from the one list of tools, and nothing is on the wheel twice")
    func settingOut() {
        #expect(WheelItem.offered == [
            .pen, .tool(.bucket), .tool(.ink(.highlighter)), .tool(.eraser), .tool(.lasso), .tool(.text), .tool(.tape), .undo, .redo, .lastTool, .ask,
        ])
        #expect(Set(WheelOptions.builtIn.places).isSubset(of: WheelItem.offered))
        var options = WheelOptions.builtIn
        options.put(.ask, in: 0)
        #expect(options.places[0] == .ask)
        options.put(.pen, in: 0)
        #expect(options.places[0] == .pen && options.places[4] == .ask, "one that is already somewhere changes places")
        options.put(.pen, in: 0)
        #expect(options.places[0] == .pen && options.places[4] == .ask)
    }
}

extension WheelSetup {
    static let test = WheelSetup(options: .builtIn, hand: .right)
}
