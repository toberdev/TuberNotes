import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

private let black = ToolColor.black
private let red = ToolColor(rgba: RGBA8(red: 0xC4, green: 0x29, blue: 0x29, alpha: 0xFF))
private let blue = ToolColor(rgba: RGBA8(red: 0x1F, green: 0x5F, blue: 0xD6, alpha: 0xFF))
private let pen = EditorTool.ink(.fountain, InkPreset(.fountain, color: black, width: .medium))

private func context(
    _ inHand: EditorTool,
    previous: PencilTool? = nil,
    swatches: [ToolColor] = [black, red, blue],
    system: SystemPencilAction = .ignore
) -> PencilContext {
    PencilContext(inHand: inHand, width: ToolWidths.builtIn.width(of: inHand), previous: previous, swatches: swatches, system: system)
}

/// A binding resolved against what is in hand. Pure, so every effect is
/// proven here with no Pencil; the gesture reaching the app is device
/// evidence.
@Suite("Pencil bindings: resolving an effect")
struct PencilResolveTests {
    @Test("A fixed pair goes to its second from its first, and to its first from anything else")
    func aFixedPair() {
        let pair = PencilEffect.toggle(.ink(.fountain), .eraser)
        #expect(pair.resolve(in: context(pen)) == .select(.eraser))
        #expect(pair.resolve(in: context(.strokeEraser)) == .select(.ink(.fountain)))
        #expect(pair.resolve(in: context(.standardEraser(.thick))) == .select(.ink(.fountain)), "the eraser, unnamed, is any mode")
        #expect(pair.resolve(in: context(.ink(.fountain, InkPreset(.fountain, color: red, width: .thick)))) == .select(.eraser), "a pen is its kind, whatever its colour")
    }

    @Test("After a lasso, the pair goes to one of its own, never back to the lasso")
    func aPairAfterTheLasso() {
        let pair = PencilEffect.toggle(.ink(.fountain), .eraser)
        // The lasso was taken up from the eraser, so the tool before it is
        // the eraser and "last tool" would go there; the pair goes to its
        // first.
        let afterLasso = context(.lasso(.freehand), previous: .erase(.stroke))
        #expect(pair.resolve(in: afterLasso) == .select(.ink(.fountain)))
        #expect(PencilEffect.previousTool.resolve(in: afterLasso) == .select(.erase(.stroke)))
        #expect(pair.resolve(in: context(.text(.body, .leading), previous: .lasso)) == .select(.ink(.fountain)))
    }

    @Test("A pair can name an eraser mode, the lasso or text")
    func anyPairOfTools() {
        let pair = PencilEffect.toggle(.erase(.standard), .lasso)
        #expect(pair.resolve(in: context(.standardEraser(.thin))) == .select(.lasso))
        #expect(pair.resolve(in: context(.strokeEraser)) == .select(.erase(.standard)), "another mode is not the pair's")
        #expect(pair.resolve(in: context(.precisionEraser(.thin))) == .select(.erase(.standard)))
        #expect(pair.resolve(in: context(.lasso(.freehand))) == .select(.erase(.standard)))
    }

    @Test("Following the system does what its preferred action names")
    func followingTheSystem() {
        let follow = PencilEffect.followSystem
        #expect(follow.resolve(in: context(pen, system: .switchEraser)) == .select(.eraser))
        #expect(follow.resolve(in: context(.strokeEraser, previous: .ink(.ball), system: .switchEraser)) == .select(.ink(.ball)))
        #expect(follow.resolve(in: context(.lasso(.freehand), previous: .ink(.brush), system: .switchPrevious)) == .select(.ink(.brush)))
        #expect(follow.resolve(in: context(pen, system: .showColorPalette)) == .panel(.colors))
        #expect(follow.resolve(in: context(pen, system: .showInkAttributes)) == .panel(.toolSettings))
        #expect(follow.resolve(in: context(pen, system: .showContextualPalette)) == .wheel, "a palette of tools at the tip")
        #expect(follow.resolve(in: context(pen, system: .ignore)) == .nothing, "gestures turned off do nothing")
        #expect(follow.resolve(in: context(pen, system: .runSystemShortcut)) == .nothing, "the system runs its shortcut itself")
    }

    @Test("Following the system never resolves to following it again")
    func theSystemNamesAnEffect() {
        let actions: [SystemPencilAction] = [
            .ignore, .switchEraser, .switchPrevious, .showColorPalette, .showInkAttributes, .showContextualPalette, .runSystemShortcut,
        ]
        for action in actions {
            #expect(action.effect != .followSystem, "\(action)")
        }
    }

    @Test("Eraser and back takes up the eraser, and leaves it for the tool before it")
    func eraserAndBack() {
        #expect(PencilEffect.eraserAndBack.resolve(in: context(.lasso(.freehand), previous: .ink(.ball))) == .select(.eraser))
        #expect(PencilEffect.eraserAndBack.resolve(in: context(.standardEraser(.thin), previous: .lasso)) == .select(.lasso))
        #expect(PencilEffect.eraserAndBack.resolve(in: context(.strokeEraser)) == .nothing, "a tab that opened on the eraser held nothing before it")
    }

    @Test("Last tool goes to the tool before, and with none does nothing")
    func lastTool() {
        #expect(PencilEffect.previousTool.resolve(in: context(pen, previous: .text)) == .select(.text))
        #expect(PencilEffect.previousTool.resolve(in: context(pen)) == .nothing)
    }

    @Test("Switching to the tool in hand does nothing; to any other, takes it up")
    func switchTo() {
        #expect(PencilEffect.select(.ink(.highlighter)).resolve(in: context(pen)) == .select(.ink(.highlighter)))
        #expect(PencilEffect.select(.ink(.fountain)).resolve(in: context(pen)) == .nothing)
        #expect(PencilEffect.select(.eraser).resolve(in: context(.standardEraser(.thin))) == .nothing)
    }

    @Test("The next colour goes round the bar's swatches, and from a colour off the run to its first")
    func nextColour() {
        #expect(PencilEffect.nextColor.resolve(in: context(pen)) == .color(red))
        let blueInk = EditorTool.ink(.ball, InkPreset(.ball, color: blue, width: .thin))
        #expect(PencilEffect.nextColor.resolve(in: context(blueInk)) == .color(black), "round to the first")
        let offTheRun = ToolColor(rgba: RGBA8(red: 1, green: 2, blue: 3, alpha: 0xFF))
        let elsewhere = EditorTool.ink(.ball, InkPreset(.ball, color: offTheRun, width: .thin))
        #expect(PencilEffect.nextColor.resolve(in: context(elsewhere)) == .color(black))
        #expect(PencilEffect.nextColor.resolve(in: context(.strokeEraser)) == .nothing, "an eraser has no colour")
        #expect(PencilEffect.nextColor.resolve(in: context(pen, swatches: [black])) == .nothing, "a run of one has no next")
    }

    @Test("The next width goes round the three, and a tool with none does nothing")
    func nextWidth() {
        #expect(PencilEffect.nextWidth.resolve(in: context(pen)) == .width(.thick))
        #expect(PencilEffect.nextWidth.resolve(in: context(.ink(.ball, InkPreset(.ball, color: black, width: .thick)))) == .width(.thin))
        #expect(PencilEffect.nextWidth.resolve(in: context(.standardEraser(.thin))) == .width(.medium))
        #expect(PencilEffect.nextWidth.resolve(in: context(.strokeEraser)) == .width(.thick), "the stroke eraser has sizes too")
        #expect(PencilEffect.nextWidth.resolve(in: context(.lasso(.freehand))) == .nothing)
    }

    @Test("Undo, redo and the panels are asked for as they are")
    func theRest() {
        #expect(PencilEffect.undo.resolve(in: context(pen)) == .undo)
        #expect(PencilEffect.redo.resolve(in: context(.lasso(.freehand))) == .redo)
        #expect(PencilEffect.toolSettings.resolve(in: context(.text(.body, .leading))) == .panel(.toolSettings))
        #expect(PencilEffect.toolSettings.resolve(in: context(.lasso(.freehand))) == .panel(.toolSettings), "the lasso has its shape to set")
        #expect(PencilEffect.colorPalette.resolve(in: context(pen)) == .panel(.colors))
        #expect(PencilEffect.colorPalette.resolve(in: context(.strokeEraser)) == .nothing)
        #expect(PencilEffect.nothing.resolve(in: context(pen, system: .switchEraser)) == .nothing)
    }

    @Test("Every tool a binding names is listed once, and is the tool it names when held")
    @MainActor
    func everyTool() {
        let palette = ToolPalette(store: MemoryPaletteStore())
        #expect(Set(PencilTool.all).count == PencilTool.all.count)
        for tool in PencilTool.all {
            #expect(tool.isHeld(by: palette.tool(for: tool)), "\(tool)")
        }
    }
}

/// A store that keeps the bindings in memory, as `MemoryPaletteStore` keeps
/// the palette.
final class MemoryPencilStore: PencilBindingsStore, @unchecked Sendable {
    private let lock = NSLock()
    private var record: PencilBindingsRecord?
    private var saveCount = 0

    init(_ record: PencilBindingsRecord? = nil) { self.record = record }

    func load() -> PencilBindingsRecord? { lock.withLock { record } }

    func save(_ record: PencilBindingsRecord) {
        lock.withLock {
            self.record = record
            saveCount += 1
        }
    }

    var stored: PencilBindingsRecord? { lock.withLock { record } }
    var saves: Int { lock.withLock { saveCount } }
}

@Suite("Pencil bindings: the preference")
@MainActor
struct PencilBindingsPreferenceTests {
    @Test("A first launch squeezes for the wheel and double taps for the eraser and back, and the tip held still waits to be asked for")
    func builtIn() {
        let bindings = PencilBindings(store: MemoryPencilStore())
        #expect(bindings.effect(for: .squeeze) == .wheel)
        #expect(bindings.effect(for: .doubleTap) == .eraserAndBack)
        #expect(bindings.effect(for: .holdStill) == .nothing)
        #expect(bindings.triggers == [.squeeze, .doubleTap, .holdStill])
    }

    @Test("A Pencil that cannot squeeze has the wheel on its tip once the person says it is theirs, and their own choice stays")
    func eachPencil() {
        let bindings = PencilBindings(store: MemoryPencilStore())
        for model in [PencilModel.second, .usbC, .first] {
            bindings.choose(model)
            #expect(bindings.effect(for: .holdStill) == .wheel, "\(model)")
        }
        #expect(bindings.triggers == [.holdStill])
        bindings.choose(.pro)
        #expect(bindings.effect(for: .holdStill) == .nothing)
        bindings.bind(.holdStill, to: .undo)
        bindings.choose(.usbC)
        #expect(bindings.effect(for: .holdStill) == .undo)
    }

    @Test("A squeeze is a Pro, a double tap at least a second one, and what the person says settles it")
    func noticing() {
        let store = MemoryPencilStore(), bindings = PencilBindings(store: store)
        #expect(bindings.model == nil)
        bindings.noticed(.holdStill)
        #expect(bindings.model == nil && store.saves == 0)
        bindings.noticed(.doubleTap)
        #expect(bindings.model == .second)
        #expect(bindings.effect(for: .holdStill) == .nothing, "never turned on behind their back")
        bindings.noticed(.squeeze)
        bindings.noticed(.doubleTap)
        #expect(bindings.model == .pro && store.saves == 2, "written when it is news and not at every squeeze")
        bindings.choose(.usbC)
        bindings.noticed(.squeeze)
        #expect(bindings.model == .usbC)
    }

    @Test("A record from before the wheel reads as what it said: what it names, the system for the rest, and nothing for the tip")
    func aRecordFromBefore() throws {
        // The bytes a build before 2026-12-22 kept: one field and no more.
        for (effects, doubleTap, squeeze) in [
            ([Any](), PencilEffect.followSystem, PencilEffect.followSystem),
            (["doubleTap", ["undo": [String: Any]()]], .undo, .followSystem),
            (["squeeze", ["nothing": [String: Any]()]], .followSystem, .nothing),
        ] as [([Any], PencilEffect, PencilEffect)] {
            let bytes = try PropertyListSerialization.data(fromPropertyList: ["effects": effects], format: .binary, options: 0)
            let read = try PropertyListDecoder().decode(PencilBindingsRecord.self, from: bytes)
            let bindings = PencilBindings(store: MemoryPencilStore(read))
            #expect(bindings.effect(for: .doubleTap) == doubleTap)
            #expect(bindings.effect(for: .squeeze) == squeeze)
            #expect(bindings.effect(for: .holdStill) == .nothing)
            #expect(bindings.hand == .right && bindings.model == nil && bindings.wheel == .builtIn)
        }
    }

    @Test("The hand, the wheel and the gestures go to the person's other iPads, and which Pencil this one has does not")
    func carried() throws {
        let bindings = PencilBindings(store: MemoryPencilStore())
        bindings.choose(.usbC)
        bindings.hand = .left
        bindings.wheel.showsAtOnce = true
        let other = PencilBindings(store: MemoryPencilStore())
        other.choose(.pro)
        other.adopt(bindings.carried)
        #expect(other.hand == .left && other.wheel.showsAtOnce && other.model == .pro)
        other.reset()
        #expect(other.hand == .left && other.model == .pro && other.wheel == .builtIn)
    }

    @Test("The wheel set out another way comes back so, and one that is not a wheel is no record")
    func wheelKept() throws {
        var record = PencilBindingsRecord.builtIn
        record.wheel.put(.ask, in: 2)
        record.wheel.showsOptions = false
        let bytes = try PropertyListEncoder().encode(record)
        #expect(try PropertyListDecoder().decode(PencilBindingsRecord.self, from: bytes) == record)
        var plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        var wheel = try #require(plist["wheel"] as? [String: Any])
        wheel["places"] = Array(try #require(wheel["places"] as? [Any]).dropLast())
        plist["wheel"] = wheel
        let short = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        #expect(throws: (any Error).self) { try PropertyListDecoder().decode(PencilBindingsRecord.self, from: short) }
    }

    @Test("Each gesture keeps its own effect, written once, and following the system is no entry")
    func eachGestureIsItsOwn() {
        let store = MemoryPencilStore()
        let bindings = PencilBindings(store: store)
        bindings.bind(.doubleTap, to: .toggle(.ink(.fountain), .eraser))
        bindings.bind(.squeeze, to: .undo)
        #expect(store.saves == 2)
        bindings.bind(.squeeze, to: .undo)
        #expect(store.saves == 2, "an effect the gesture already has writes nothing")

        let reopened = PencilBindings(store: MemoryPencilStore(store.stored))
        #expect(reopened.effect(for: .doubleTap) == .toggle(.ink(.fountain), .eraser))
        #expect(reopened.effect(for: .squeeze) == .undo)

        bindings.bind(.squeeze, to: .followSystem)
        #expect(store.stored?.effects[.squeeze] == nil)
        #expect(bindings.effect(for: .squeeze) == .followSystem)
    }

    @Test("A record without a gesture is still read, and the gesture follows the system")
    func aMissingGesture() throws {
        let saved = PencilBindingsRecord(effects: [.doubleTap: .previousTool])
        let bytes = try PropertyListEncoder().encode(saved)
        let read = try PropertyListDecoder().decode(PencilBindingsRecord.self, from: bytes)
        #expect(read == saved)
        let bindings = PencilBindings(store: MemoryPencilStore(read))
        #expect(bindings.effect(for: .squeeze) == .followSystem)
    }

    @Test("Every effect survives the property list it is kept in")
    func everyEffectRoundTrips() throws {
        let effects: [PencilEffect] = [
            .followSystem, .nothing, .eraserAndBack, .previousTool, .undo, .redo, .nextColor, .nextWidth, .toolSettings, .colorPalette, .wheel,
        ] + PencilTool.all.map(PencilEffect.select) + [.toggle(.erase(.standard), .text), .toggle(.ink(.highlighter), .lasso)]
        for effect in effects {
            let record = PencilBindingsRecord(effects: [.doubleTap: effect, .squeeze: effect])
            let read = try PropertyListDecoder().decode(PencilBindingsRecord.self, from: PropertyListEncoder().encode(record))
            #expect(read == record, "\(effect)")
        }
    }

    @Test("A gesture kept on the magic lasso takes up the lasso, and the other gesture keeps its own")
    func aRetiredTool() throws {
        let saved = PencilBindingsRecord(effects: [.doubleTap: .select(.lasso), .squeeze: .toggle(.erase(.precision), .ink(.brush))])
        let xml = PropertyListEncoder()
        xml.outputFormat = .xml
        let text = try #require(String(data: xml.encode(saved), encoding: .utf8))
        let kept = text.replacingOccurrences(of: "<key>lasso</key>", with: "<key>askLasso</key>")
        #expect(kept != text)
        #expect(try PropertyListDecoder().decode(PencilBindingsRecord.self, from: Data(kept.utf8)) == saved)
    }

    @Test("A gesture this build does not have is a record it cannot read")
    func anUnknownGesture() throws {
        let bytes = try PropertyListEncoder().encode(PencilBindingsRecord(effects: [.doubleTap: .undo]))
        var plist = try #require(try PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
        plist["effects"] = ["tripleTap", ["undo": [String: Any]()]]
        let edited = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        #expect(throws: (any Error).self) { try PropertyListDecoder().decode(PencilBindingsRecord.self, from: edited) }
    }
}

/// The editor's half: a gesture's outcome reaches the tool through the
/// intentions the bar uses, and the tool before is the instrument before.
@Suite("Pencil bindings: the editor")
@MainActor
struct PencilEditorTests {
    private func editor(_ name: String) async throws -> (Scratch, EditorViewModel, RecordingSurface) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: surface),
            palette: ToolPalette(store: MemoryPaletteStore()),
            theme: .slate
        )
        return (scratch, editor, surface)
    }

    @Test("Pen and eraser stay pen and eraser across a lasso")
    func thePairAcrossALasso() async throws {
        let (scratch, editor, surface) = try await editor("pencil-pair")
        let pair = PencilEffect.toggle(.ink(.fountain), .eraser)
        editor.select(.ink(.fountain))

        editor.perform(pair, system: .switchPrevious, setup: .test)
        #expect(editor.tool == .strokeEraser)
        editor.selectLasso()
        editor.perform(pair, system: .switchPrevious, setup: .test)
        #expect(editor.tool.kind == .ink(.fountain), "after the lasso, the pair's first")
        #expect(surface.environments.last?.tool == editor.tool.canvasTool, "the runtime heard the tool, as from the bar")
        editor.perform(pair, system: .switchPrevious, setup: .test)
        #expect(editor.tool == .strokeEraser)
        withExtendedLifetime(scratch) {}
    }

    @Test("The tool before is the instrument before: a colour or another eraser mode is not a change of tool")
    func theToolBefore() async throws {
        let (scratch, editor, _) = try await editor("pencil-previous")
        editor.select(.ink(.ball))
        editor.setColor(red)
        editor.select(.ink(.fountain))
        #expect(editor.previousTool == .ink(.ball))
        editor.setColor(blue)
        editor.setWidth(.thick)
        #expect(editor.previousTool == .ink(.ball), "a colour and a width are the same pen")

        editor.selectEraser()
        editor.selectEraser(.standard)
        #expect(editor.tool == .standardEraser(.medium))
        #expect(editor.previousTool == .ink(.fountain), "another of the eraser's modes is the same eraser")

        editor.perform(.previousTool, system: .ignore, setup: .test)
        #expect(editor.tool == .ink(.fountain, InkPreset(.fountain, color: blue, width: .thick)), "the pen comes back as the palette last held it")
        #expect(editor.previousTool == .erase(.standard))
        editor.perform(.followSystem, system: .switchEraser, setup: .test)
        #expect(editor.tool == .standardEraser(.medium), "the eraser in the mode it was last in")
        editor.perform(.followSystem, system: .switchEraser, setup: .test)
        #expect(editor.tool.kind == .ink(.fountain))
        withExtendedLifetime(scratch) {}
    }

    @Test("The next colour is the next on the toolbar")
    func theNextColour() async throws {
        let (scratch, editor, _) = try await editor("pencil-colour")
        editor.select(.ink(.fountain))
        let run = editor.colors.toolbar.map(\.color)
        editor.setColor(run[0])
        editor.perform(.nextColor, system: .ignore, setup: .test)
        #expect(editor.tool.color == run[1])
        editor.perform(.nextWidth, system: .ignore, setup: .test)
        #expect(editor.heldWidth == .thick)
        withExtendedLifetime(scratch) {}
    }

    @Test("A panel asked for twice is two asks, and a tool with no color asks for no colors")
    func panels() async throws {
        let (scratch, editor, _) = try await editor("pencil-panel")
        editor.select(.ink(.fountain))
        editor.perform(.colorPalette, system: .ignore, setup: .test)
        let first = try #require(editor.panelRequest)
        #expect(first.panel == .colors)
        editor.perform(.colorPalette, system: .ignore, setup: .test)
        #expect(editor.panelRequest?.panel == .colors)
        #expect(editor.panelRequest != first, "the second ask is a change the view sees")

        editor.selectLasso()
        let before = editor.panelRequest
        editor.perform(.colorPalette, system: .ignore, setup: .test)
        #expect(editor.panelRequest == before)
        withExtendedLifetime(scratch) {}
    }

    @Test("Undo bound to a gesture undoes as the bar's button does")
    func undo() async throws {
        let (scratch, editor, surface) = try await editor("pencil-undo")
        let notebook = editor.notebook
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        notebook.inkChanged(on: page, TestInk.drawing(strokes: 2))
        #expect(notebook.canUndo)

        editor.perform(.undo, system: .ignore, setup: .test)
        #expect(notebook.state(of: page)?.content?.ink.strokes.isEmpty == true)
        editor.perform(.redo, system: .ignore, setup: .test)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 2)
        _ = surface
        _ = await notebook.close()
        withExtendedLifetime(scratch) {}
    }
}
