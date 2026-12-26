import Foundation
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
import UIKit

/// What a person can do in the editor, in no order anybody would think of:
/// the same thing twice, one thing over another, and each before the last has
/// landed. A test of one thing opens it once, and what went wrong with the
/// wheel took two. After every step the canvas and the editor say the same.
///
/// A run is its seed's, but for what lands from the renderer in between, so
/// the steps are printed: a trap leaves nothing else.
@Suite("The editor under everything at once", .serialized)
@MainActor
final class EditorStressTests: HostingSuite {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    /// The editor with it: the runtime reports to what the editor owns.
    private var opened: [(editor: EditorViewModel, runtime: PagedCanvasController)] = []

    isolated deinit {
        for (_, runtime) in opened where !runtime.canvases.isEmpty { _ = runtime.retireAll() }
        try? FileManager.default.removeItem(at: directory)
    }

    private static let steps: [String] = [
        "pen", "pen", "highlighter", "eraser", "lasso", "lasso", "text", "text", "bucket", "tape",
        "stroke", "stroke", "stroke", "stroke", "tap", "tap", "tap", "tap", "double tap", "double tap", "type",
        "select", "select", "select", "Writing", "Duplicate", "Delete", "Deselect", "Front",
        "squeeze", "squeeze", "squeeze", "hold squeeze", "let go", "cancel squeeze", "wheel", "wheel",
        "undo", "undo", "redo", "turn", "turn", "zoom window", "ruler", "read", "present", "my notes", "shape", "sticky", "leave the app", "wait", "wait",
    ]

    @Test("Hundreds of things done at random leave the canvas and the editor agreeing, the Pencil writing, and a notebook that closes and opens as it was", arguments: 1...12)
    func everythingAtOnce(seed: Int) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let made = try await Notebook.create(at: directory.appending(path: "Space \(seed)"), schedule: fast), store = made.store
        _ = made.appendPage()
        #expect(await made.close() == .clean)
        let notebook = try await Notebook.open(store: store, schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pages: .matchApp) { _ in }
        let runtime = try #require(editor.canvasHost as? PagedCanvasController), window = host(runtime)
        opened.append((editor, runtime))
        let pages = notebook.pageIDs
        func areUp() -> Bool { pages.allSatisfy { runtime.canvases[$0] != nil && notebook.state(of: $0)?.content != nil } }
        try await waitUntil { areUp() }

        var dice = Dice(state: UInt64(seed)), done: [String] = []
        let setup = WheelSetup(options: .builtIn, hand: .right)
        for _ in 0..<160 {
            let step = Self.steps.randomElement(using: &dice)!, page = pages.randomElement(using: &dice)!
            let at = CGPoint(x: .random(in: 60...550, using: &dice), y: .random(in: 60...700, using: &dice))
            done.append("\(step) \(pages.firstIndex(of: page)!)")
            print("STRESS \(seed): \(done.last!)")
            guard let canvas = runtime.canvases[page] else { continue }
            switch step {
            case "pen": editor.select(.ink(.ball))
            case "highlighter": editor.select(.ink(.highlighter))
            case "eraser": editor.selectEraser()
            case "lasso": editor.selectLasso()
            case "text": editor.selectText()
            case "bucket": editor.selectBucket()
            case "tape": editor.selectTape()
            case "stroke":
                // The Pencil draws nothing with these, so the canvas isn't told of it.
                if case .text = editor.tool { break }
                if !editor.isReading { commitStroke(on: canvas, from: at, to: CGPoint(x: at.y * 0.7, y: at.x)) }
            case "tap": canvas.tapped(at: at, withFinger: true)
            case "double tap":
                canvas.tapped(at: at, withFinger: true)
                canvas.doubleTapped(at: at)
            case "type": if case .editing(_, let box) = canvas.phase { box.insertText("milk ") }
            case "select": if case .lasso = editor.tool { canvas.selectStrokes(Set(canvas.ink.strokes.map(\.id))) }
            case "Writing": if canvas.selection != nil { canvas.performSelectionAction(.writing) }
            case "Duplicate": if canvas.selection != nil { canvas.performSelectionAction(.duplicate) }
            case "Delete": if canvas.selection != nil { canvas.performSelectionAction(.delete) }
            case "Deselect": if canvas.selection != nil { canvas.performSelectionAction(.deselect) }
            case "Front": if canvas.selection != nil { canvas.performSelectionAction(.front) }
            case "squeeze":
                editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: at, setup: setup)
                editor.pencilSqueezeEnded(writing: .lasso, effect: .wheel, system: .ignore, at: at, setup: setup)
            case "hold squeeze": editor.pencilSqueezeBegan(writing: .lasso, effect: .wheel, system: .ignore, at: at, setup: setup)
            case "let go": editor.pencilSqueezeEnded(writing: .lasso, effect: .wheel, system: .ignore, at: at, setup: setup)
            case "cancel squeeze": editor.pencilSqueezeCancelled()
            case "wheel": editor.perform(.wheel, system: .ignore, at: at, setup: setup)
            case "undo": editor.undo()
            case "redo": editor.redo()
            case "turn": settle(runtime, at: pages.firstIndex(of: page)!)
            case "zoom window": editor.setZoomWindow(out: Bool.random(using: &dice))
            case "ruler": editor.setRuler(out: Bool.random(using: &dice))
            case "read": editor.setReading(Bool.random(using: &dice))
            case "present": editor.present(Bool.random(using: &dice) ? AudienceSetup(showsWholePage: false, isBlank: false) : nil)
            case "my notes": editor.showAside(Bool.random(using: &dice))
            case "shape": editor.insertShape(.rectangle)
            case "sticky": editor.insertSticky()
            case "leave the app": editor.endToolUses()
            default: try await Task.sleep(for: .milliseconds(Int.random(in: 1...60, using: &dice)))
            }
            if Bool.random(using: &dice) { await hop() }

            let trail = Comment(rawValue: "seed \(seed), after \(done.suffix(12).joined(separator: ", "))")
            #expect((editor.wheel == nil) == (runtime.wheel == nil), trail)
            #expect(runtime.canvases.values.filter { $0.selection != nil }.count <= 1, trail)
            #expect(runtime.canvases.values.filter { if case .editing = $0.phase { true } else { false } }.count <= 1, trail)
            if let card = editor.handwriting { #expect(runtime.canvases[card.page]?.selection != nil, trail) }
            for page in pages {
                guard let canvas = runtime.canvases[page], !canvas.isStrokeInFlight, let held = notebook.state(of: page)?.content else { continue }
                #expect(canvas.ink.strokes.map(\.id) == held.ink.strokes.map(\.id), trail)
            }
            if editor.hasSelection != (runtime.canvases[editor.currentPageID]?.selection != nil) { Issue.record("the editor \(editor.hasSelection ? "thinks" : "doesn't know") something is selected: \(trail)") }
        }

        // Whatever is left up, the pen writes, and on both pages.
        editor.present(nil)
        editor.setReading(false)
        editor.pencilSqueezeCancelled()
        editor.setZoomWindow(out: false)
        editor.commitTextEditing()
        editor.select(.ink(.ball))
        let trail = Comment(rawValue: "seed \(seed), after \(done.suffix(20).joined(separator: ", "))")
        try await waitUntil { areUp() }
        try await waitUntil { runtime.canvases.values.allSatisfy { !$0.isStrokeInFlight } && !notebook.hasTextSession }
        for page in pages {
            let canvas = try #require(runtime.canvases[page])
            // The first touch may put a menu or a card away.
            for _ in 0..<2 where canvas.ink.strokes.count == notebook.state(of: page)?.content?.ink.strokes.count {
                let before = canvas.ink.strokes.count
                commitStroke(on: canvas, from: CGPoint(x: 80, y: 740), to: CGPoint(x: 500, y: 744))
                if canvas.ink.strokes.count > before { break }
            }
            #expect(canvas.ink.strokes.last.map { !$0.pen.kind.isHighlighter } == true && canvas.isStrokeInFlight == false, trail)
        }
        let kept = pages.map { page in notebook.state(of: page)?.content.map { ($0.ink.strokes.map(\.id), $0.layers.map(\.id)) } }
        #expect(await editor.close() == .clean, trail)
        #expect(editor.wheel == nil && runtime.wheel == nil, trail)
        window.rootViewController = nil

        let again = try await Notebook.open(store: store, schedule: fast)
        again.windowChanged(to: pages)
        try await waitUntil { pages.allSatisfy { again.state(of: $0)?.content != nil } }
        for (page, was) in zip(pages, kept) {
            let now = again.state(of: page)?.content
            #expect(now?.ink.strokes.map(\.id) == was?.0 && now?.layers.map(\.id) == was?.1, trail)
        }
        _ = await again.close()
    }
}
