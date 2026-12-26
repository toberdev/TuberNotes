import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook
@testable import TNRender
@testable import TuberNotes
import UIKit

/// Writing, from the lasso's toolbar to the page and back: the whole of the
/// app but the card itself, over a notebook of its own.
@Suite("Writing on the canvas")
@MainActor
final class WritingCanvasTests: HostingSuite {
    private typealias H = HandwrittenSamples

    struct Tab {
        let editor: EditorViewModel
        let notebook: Notebook
        let runtime: PagedCanvasController
        let canvas: PageCanvasController
        let window: UIWindow
        @MainActor var page: PageID { notebook.pageIDs[0] }
        @MainActor var held: [InkStroke] { notebook.state(of: page)?.content?.ink.strokes ?? [] }

        @MainActor func leave() async -> CloseOutcome {
            let outcome = await editor.close()
            window.rootViewController = nil
            return outcome
        }

        @MainActor func press(_ name: String) throws {
            let bar = try #require(canvas.selectionBar)
            let button = try #require(bar.buttons.first { $0.accessibilityLabel == name }, "no button for \(name) among \(bar.buttons.map { $0.accessibilityLabel ?? "" }), \(bar.bounds.width) wide in \(canvas.view.bounds.width)")
            button.sendActions(for: .primaryActionTriggered)
        }
    }

    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    /// Every notebook a test opened. One that stops halfway leaves its page
    /// live, and a canvas let go of without retiring traps.
    private var opened: [(editor: EditorViewModel, runtime: PagedCanvasController)] = []

    isolated deinit {
        for (_, runtime) in opened where !runtime.canvases.isEmpty { _ = runtime.retireAll() }
        try? FileManager.default.removeItem(at: directory)
    }

    private static let words = ["The heart pumps blood", "to the lungs and it", "comes back again"]

    private func open(_ strokes: [InkStroke]? = nil, on note: Layer? = nil, isBoard: Bool = false) async throws -> Tab {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let root = directory.appending(path: UUID().uuidString)
        let made: Notebook
        if isBoard {
            let space = try SpaceStore(base: root)
            let index = WhiteboardIndex(id: NotebookID(), createdAt: Date(), boards: [BoardRecord(id: BoardID(), ground: .dotted)])
            try await space.createWhiteboard(index)
            made = try await Notebook.open(store: WhiteboardPackage(space: space, whiteboardID: index.id), schedule: fast)
        } else {
            made = try await Notebook.create(at: root, schedule: fast)
        }
        let page = made.pageIDs[0]
        made.windowChanged(to: [page])
        try await waitUntil { made.state(of: page)?.content != nil }
        var ink = Ink(strokes: strokes ?? H.messy(Self.words, seed: 3).map(\.stroke))
        if let note {
            try made.insertLayer(note, on: page)
            ink = ink.settling(Set(ink.strokes.map(\.id)), on: [note])
            #expect(ink.strokes.allSatisfy { $0.hold?.layer == note.id })
        }
        made.inkChanged(on: page, ink)
        #expect(await made.close() == .clean)
        let notebook = try await Notebook.open(store: made.store, schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .macaron, pages: .matchApp) { _ in }
        let runtime = try #require(editor.canvasHost as? PagedCanvasController)
        let window = host(runtime)
        opened.append((editor, runtime))
        try await waitUntil { runtime.canvases[page]?.ink.strokes.isEmpty == false }
        let canvas = try #require(runtime.canvases[page])
        canvas.view.layoutIfNeeded()
        editor.selectLasso()
        return Tab(editor: editor, notebook: notebook, runtime: runtime, canvas: canvas, window: window)
    }

    /// The writing lassoed and its card up, with the words straight.
    private func straightened(_ tab: Tab) async throws {
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        try tab.press("Writing")
        #expect(tab.editor.handwriting != nil)
        tab.editor.useHandwriting(for: .straighten)
        await tab.editor.straightenHandwriting()
    }

    @Test("Writing asked for on another page lets the first page go")
    func anotherPagesWriting() async throws {
        let tab = try await open()
        let next = tab.notebook.appendPage()
        tab.editor.binding.drain()
        try await waitUntil { tab.runtime.canvases[next] != nil && tab.notebook.state(of: next)?.content != nil }
        let other = try #require(tab.runtime.canvases[next])
        tab.editor.select(.ink(.ball))
        commitStroke(on: other)
        tab.editor.selectLasso()
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        try tab.press("Writing")
        other.selectStrokes(Set(other.ink.strokes.map(\.id)))
        other.performSelectionAction(.writing)
        #expect(tab.editor.handwriting?.page == next)
        tab.editor.select(.ink(.ball))
        let before = tab.canvas.ink.strokes.count
        commitStroke(on: tab.canvas, from: CGPoint(x: 100, y: 700), to: CGPoint(x: 300, y: 700))
        #expect(tab.canvas.ink.strokes.count == before + 1)
        #expect(await tab.leave() == .clean)
    }

    @Test("Straightened words are kept as something on another page is selected, and that stays selected")
    func straightenedThenAnotherPage() async throws {
        let tab = try await open(), was = tab.held
        let next = tab.notebook.appendPage()
        tab.editor.binding.drain()
        try await waitUntil { tab.runtime.canvases[next] != nil && tab.notebook.state(of: next)?.content != nil }
        let other = try #require(tab.runtime.canvases[next])
        tab.editor.select(.ink(.ball))
        commitStroke(on: other)
        try await straightened(tab)
        tab.editor.straighten(StraightenSettings(even: 1, spacing: 1.2))
        other.selectStrokes(Set(other.ink.strokes.map(\.id)))
        #expect(tab.editor.handwriting == nil && tab.held != was, "kept")
        try await Task.sleep(for: .milliseconds(400))
        #expect(tab.canvas.selection == nil && other.selection != nil && tab.canvas.ink.strokes == tab.held)
        #expect(await tab.leave() == .clean)
    }

    @Test("Writing is on the toolbar only where there is handwriting in the lasso, and nothing of it is on the page before")
    func offered() async throws {
        let tab = try await open()
        func shows() -> Bool { tab.canvas.selectionBar?.buttons.contains { $0.accessibilityLabel == "Writing" } == true }
        #expect(tab.canvas.selectionBar == nil && tab.editor.handwriting == nil)
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        #expect(shows())
        #expect(await tab.leave() == .clean)

        let ring = H.drawing((0...24).map { let a = Double($0) / 24 * 2 * .pi; return CGPoint(x: 300 + 90 * cos(a), y: 300 + 90 * sin(a)) }).stroke
        let fill = InkStroke.drawn(InkEngine.defaults(.highlighter, color: .black), through: [CGPoint(x: 100, y: 100), CGPoint(x: 300, y: 102)])
        let drawing = try await open([ring, fill])
        drawing.canvas.selectStrokes([ring.id, fill.id])
        #expect(!shows() && drawing.canvas.selectionBar != nil)
        #expect(drawing.canvas.selectionBar?.buttons.contains { $0.accessibilityLabel == "Writing" } == false)
        #expect(await drawing.leave() == .clean)
    }

    @Test("Straightened on the page before anything is changed; Done keeps it as one undo, and the words are left selected")
    func done() async throws {
        let tab = try await open()
        let was = tab.held
        try await straightened(tab)
        #expect(tab.held == was, "the notebook knows nothing of it yet")
        #expect(tab.canvas.selectionBar == nil, "its toolbar would be round where the words were")
        tab.editor.straighten(StraightenSettings(even: 1, spacing: 1.1))
        #expect(tab.held == was)
        tab.editor.finishHandwriting(keeping: true)
        #expect(tab.editor.handwriting == nil)
        let now = tab.held
        #expect(now.count == was.count && now != was)
        #expect(zip(was, now).allSatisfy { $0.samples == $1.samples && $0.created == $1.created && $0.pen.color == $1.pen.color })
        guard case .strokes(let frame) = tab.canvas.phase else { Issue.record("not selected"); return }
        #expect(frame.strokes == Set(now.map(\.id)))
        #expect(tab.canvas.selectionBar != nil && frame.alpha == 1)
        tab.editor.undo()
        #expect(tab.held == was, "one undo, all of it")
        tab.editor.redo()
        #expect(tab.held.map(\.transform) == now.map(\.transform))
        #expect(await tab.leave() == .clean)
    }

    @Test("The card hears nothing of where the words are while a slider is down, and where they stand once it is let go or was only stepped")
    func makingWay() async throws {
        let tab = try await open()
        try await straightened(tab)
        let writing = try #require(tab.editor.handwriting), beside = writing.around, opened = writing.timesLeft
        let first = try #require(writing.left).around
        tab.editor.slideHandwriting(true)
        for step in 1...5 { tab.editor.straighten(StraightenSettings(spacing: 1 + Double(step) / 10)) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(writing.timesLeft == opened && writing.around == beside)
        tab.editor.slideHandwriting(false)
        let left = try #require(writing.left).around
        #expect(writing.timesLeft == opened + 1 && writing.around == beside && left.maxY > first.maxY + 10, "\(first), then \(left)")
        tab.editor.uncoverHandwriting()
        #expect(writing.around == left)
        // As VoiceOver does it, with no finger down.
        tab.editor.straighten(StraightenSettings(spacing: 1.2))
        try await waitUntil { writing.timesLeft == opened + 2 }
        let told = try #require(writing.left).around
        tab.editor.finishHandwriting(keeping: true)
        let now = tab.runtime.view.convert(Ink(strokes: tab.held).bounds, from: tab.canvas.pageView)
        #expect(abs(told.minY - now.minY) < 8 && abs(told.maxY - now.maxY) < 8 && abs(told.minX - now.minX) < 8, "\(told) for \(now)")
        #expect(await tab.leave() == .clean)
    }

    @Test("Close puts every word back and changes nothing: no undo, no save, and the lasso still has them")
    func close() async throws {
        let tab = try await open()
        let was = tab.held, could = tab.editor.canUndo
        try await straightened(tab)
        tab.editor.finishHandwriting(keeping: false)
        #expect(tab.held == was && tab.editor.canUndo == could && tab.editor.handwriting == nil)
        #expect(tab.canvas.selectionBar?.isWritingUp == false)
        // The words travel back, and the page has them whole after.
        try await waitUntil { tab.canvas.surface.renderer.floatingCount == 0 }
        guard case .strokes(let frame) = tab.canvas.phase else { Issue.record("not selected"); return }
        #expect(frame.strokes.count == was.count && frame.alpha == 1 && frame.isUserInteractionEnabled)
        // And again, at once, before the last ones landed.
        for _ in 0..<4 {
            try tab.press("Writing")
            await tab.editor.straightenHandwriting()
            #expect(tab.canvas.selectionBar == nil)
            tab.editor.finishHandwriting(keeping: false)
        }
        try await waitUntil { tab.canvas.surface.renderer.floatingCount == 0 }
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("The Pencil on the page keeps the words where they are seen and draws nothing with that touch; the next one draws")
    func touchKeeps() async throws {
        let tab = try await open()
        let was = tab.held
        try await straightened(tab)
        penDown(on: tab.canvas, at: CGPoint(x: 400, y: 600))
        penMoves(on: tab.canvas, through: [CGPoint(x: 420, y: 620), CGPoint(x: 460, y: 600)])
        penUp(on: tab.canvas, at: CGPoint(x: 480, y: 590))
        #expect(tab.editor.handwriting == nil && tab.held != was && tab.held.count == was.count)
        #expect(await tab.leave() == .clean)
    }

    @Test("Another tool and the notebook closing keep what is seen, and undo takes it back")
    func otherWaysOut() async throws {
        for way in ["tool", "close", "undo"] {
            let tab = try await open()
            let was = tab.held
            try await straightened(tab)
            switch way {
            case "tool": tab.editor.select(.ink(.ball))
            case "undo": tab.editor.undo()
            default: break
            }
            if way == "close" {
                let store = tab.notebook.store, page = tab.page
                #expect(await tab.leave() == .clean)
                let again = try await Notebook.open(store: store, schedule: fast)
                again.windowChanged(to: [page])
                try await waitUntil { again.state(of: page)?.content != nil }
                #expect(again.state(of: page)?.content?.ink.strokes.map(\.transform) != was.map(\.transform))
                #expect(await again.close() == .clean)
                continue
            }
            #expect(tab.editor.handwriting == nil)
            #expect((tab.held == was) == (way == "undo"), "\(way)")
            #expect(await tab.leave() == .clean)
        }
    }

    @Test("Ink that changes under the card puts the words back and the card away")
    func inkChangesUnderIt() async throws {
        let tab = try await open()
        try await straightened(tab)
        let fewer = Ink(strokes: Array(tab.held.dropLast(3)))
        tab.notebook.inkChanged(on: tab.page, fewer)
        tab.canvas.restoreInk(fewer, seq: try #require(tab.canvas.inkSeq))
        #expect(tab.editor.handwriting == nil && tab.held == fewer.strokes)
        #expect(tab.canvas.surface.renderer.floatingCount == 0)
        #expect(await tab.leave() == .clean)
    }

    @Test("Nothing to straighten is said, and Done has nothing to keep")
    func noLines() async throws {
        let up = CGAffineTransform(translationX: 200, y: 500).rotated(by: -.pi / 2).translatedBy(x: -100, y: -100)
        let tab = try await open(H.messy(["up the side of it"], mess: .none, seed: 6).map { $0.stroke.transformed(by: up)! })
        let was = tab.held
        try await straightened(tab)
        guard case .noLines? = tab.editor.handwriting?.lines else { Issue.record("found lines"); return }
        #expect(tab.canvas.selectionBar?.isWritingUp == true, "the toolbar is still there, with its button lit")
        tab.editor.finishHandwriting(keeping: true)
        #expect(tab.held == was && tab.canvas.selectionBar?.isWritingUp == false)
        #expect(await tab.leave() == .clean)
    }

    @Test("Writing again on a lit button puts the card away, and a notebook open to read only never has one")
    func toggles() async throws {
        let tab = try await open()
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        try tab.press("Writing")
        #expect(tab.canvas.selectionBar?.isWritingUp == true)
        try tab.press("Writing")
        #expect(tab.editor.handwriting == nil && tab.canvas.selectionBar?.isWritingUp == false)
        try tab.press("Writing")
        tab.editor.setReading(true)
        #expect(tab.editor.handwriting == nil)
        #expect(await tab.leave() == .clean)
    }

    // MARK: Text

    /// The writing lassoed and read, as `lines` say, a line each.
    private func read(_ tab: Tab, _ lines: [String?] = words) async throws {
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        try tab.press("Writing")
        await tab.editor.readHandwriting { ink, _ in Self.written(lines, in: ink) }
    }

    /// `lines` for the lines of `ink`, and none for those there are more of.
    private static func written(_ lines: [String?], in ink: Ink) -> [WrittenLine] {
        let found = HandwrittenLines(ink.strokes.map(WritingMark.init))?.inReadingOrder ?? []
        return zip(found, lines).map { line, text in
            WrittenLine(text.map { PageLine(text: $0, region: PageRect(line.line.box)) }, strokes: line.line.words.flatMap(\.marks).map { ink.strokes[$0].id }, blanks: line.blanks)
        }
    }

    private func typed(_ tab: Tab) -> [TextLayer] {
        (tab.notebook.state(of: tab.page)?.content?.layers ?? []).compactMap { if case .text(let text) = $0.payload { text } else { nil } }
    }

    @Test("Replace writing puts the words as they are in the card in the writing's place, selected, as one undo")
    func typing() async throws {
        let tab = try await open()
        let was = tab.held
        try await read(tab)
        #expect(tab.editor.handwriting?.words == Self.words.joined(separator: "\n") && tab.held == was)
        tab.editor.handwriting?.words = "The heart pumps blood\nto both lungs"
        tab.editor.typeHandwriting()
        #expect(tab.held.isEmpty && typed(tab).map(\.string) == ["The heart pumps blood\nto both lungs"] && tab.editor.handwriting == nil)
        try await waitUntil { if case .selected = tab.canvas.phase { true } else { false } }
        tab.editor.undo()
        #expect(tab.held == was && typed(tab).isEmpty, "one undo brings the writing back and takes the words")
        tab.editor.redo()
        #expect(tab.held.isEmpty && typed(tab).count == 1)
        #expect(await tab.leave() == .clean)
    }

    @Test("A line that can't be read stays on the page as it was written, in a gap among the words, until it is typed in")
    func aLineUnread() async throws {
        let tab = try await open()
        let was = tab.held, lines = try #require(HandwrittenLines(was.map(WritingMark.init))).inReadingOrder
        #expect(lines.count == 3)
        let unread = Set(lines[1].line.words.flatMap(\.marks).map { was[$0].id })
        try await read(tab, [Self.words[0], nil, Self.words[2]])
        #expect(tab.editor.handwriting?.words == "\(Self.words[0])\n\n\(Self.words[2])")
        tab.editor.typeHandwriting()
        #expect(tab.held == was.filter { unread.contains($0.id) })
        #expect(typed(tab).map(\.string) == ["\(Self.words[0])\n\n\(Self.words[2])"])
        tab.editor.undo()
        #expect(tab.held == was)

        tab.editor.selectLasso()
        tab.canvas.selectStrokes(Set(was.map(\.id)))
        try tab.press("Writing")
        tab.editor.handwriting?.words = Self.words.joined(separator: "\n")
        tab.editor.typeHandwriting()
        #expect(tab.held.isEmpty && typed(tab).map(\.string) == [Self.words.joined(separator: "\n")])
        #expect(await tab.leave() == .clean)
    }

    // MARK: Tasks

    /// Each line of the writing made a task, the second ticked.
    private func tasked(_ tab: Tab) throws -> [PageTask] {
        let all = Set(tab.held.map(\.id))
        guard case .accepted = tab.notebook.editSelection(on: tab.page, .strokes(all), edit: .makeTask(eachLine: true)) else { throw CancellationError() }
        let ink = tab.notebook.state(of: tab.page)!.content!.ink
        let tasks = ink.tasks.sorted { a, b in ink.strokes.first { $0.id == a.id.circle }!.bounds.minY < ink.strokes.first { $0.id == b.id.circle }!.bounds.minY }
        #expect(tasks.count == Self.words.count)
        tab.notebook.toggleTick(on: tab.page, task: tasks[1].id)
        return tasks
    }

    @Test("Straightened, a task's circle goes with its first word, and is in nobody's way when the lines are looked for")
    func tasksStraightened() async throws {
        let tab = try await open()
        let plain = try #require(Straightening(tab.held.map(WritingMark.init), rules: nil, bounds: PageGeometry.letter.rect))
        let tasks = try tasked(tab), was = tab.held
        try await waitUntil { tab.canvas.ink.strokes.count == was.count }
        try await straightened(tab)
        guard case .found(let found)? = tab.editor.handwriting?.lines else { Issue.record("no lines"); return }
        #expect(found.lineCount == plain.lineCount && found.groups.count == plain.groups.count)
        tab.editor.straighten(StraightenSettings(even: 1, spacing: 1.2))
        tab.editor.finishHandwriting(keeping: true)
        let now = tab.held, ink = Ink(strokes: now)
        #expect(now.count == was.count && ink.tasks.map(\.id) == Ink(strokes: was).tasks.map(\.id) && ink.isDone(tasks[1].id) && ink == ink.tasksSettled)
        func side(_ ink: [InkStroke], _ task: PageTask) -> (gap: Double, height: Double) {
            let circle = ink.first { $0.id == task.id.circle }!.bounds, words = ink.filter { $0.task == TaskMark(id: task.id, part: .word) }
            let first = words.min { $0.bounds.minX < $1.bounds.minX }!.bounds
            return (first.minX - circle.maxX, circle.midY - first.midY)
        }
        for task in tasks {
            let (before, after) = (side(was, task), side(now, task))
            #expect(abs(before.gap - after.gap) < 6 && abs(before.height - after.height) < 6, "\(before) to \(after)")
        }
        #expect(now.filter { $0.isTaskMark } != was.filter { $0.isTaskMark })
        #expect(await tab.leave() == .clean)
    }

    @Test("Turned to typed words, tasks are a checklist, ticked where they were, and no circle is left behind")
    func tasksTyped() async throws {
        let tab = try await open()
        _ = try tasked(tab)
        let was = tab.held
        try await waitUntil { tab.canvas.ink.strokes.count == was.count }
        try await read(tab)
        #expect(tab.editor.handwriting?.words == Self.words.joined(separator: "\n"))
        tab.editor.typeHandwriting()
        #expect(tab.held.isEmpty && typed(tab).first?.checklist.map(\.words) == Self.words && typed(tab).first?.checklist.map(\.isDone) == [false, true, false])
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("Nothing read is said and can't be used, no words can't either, and words changed are there when the same writing is chosen again")
    func wordsOnTheCard() async throws {
        let tab = try await open()
        let was = tab.held
        try await read(tab, [])
        #expect(tab.editor.handwriting?.reading == .nothing)
        tab.editor.typeHandwriting()
        #expect(tab.held == was && tab.editor.handwriting != nil)
        tab.editor.finishHandwriting(keeping: false)
        try await read(tab, ["another go"])
        #expect(tab.editor.handwriting?.reading == .nothing, "read once: the same ink says the same")

        let fewer = Set(was.dropLast(4).map(\.id))
        tab.canvas.selectStrokes(fewer)
        #expect(tab.editor.handwriting == nil, "another selection is about something else")
        try tab.press("Writing")
        await tab.editor.readHandwriting { ink, _ in [WrittenLine(PageLine(text: "two words", region: PageRect(ink.bounds)), strokes: ink.strokes.map(\.id))] }
        tab.editor.handwriting?.words = " \n"
        tab.editor.typeHandwriting()
        #expect(tab.held == was, "no words")
        tab.editor.handwriting?.words = "three words here"
        penDown(on: tab.canvas, at: CGPoint(x: 400, y: 600))
        penUp(on: tab.canvas, at: CGPoint(x: 402, y: 600), t: 0.05)
        #expect(tab.editor.handwriting == nil && tab.held == was)
        tab.canvas.selectStrokes(fewer)
        try tab.press("Writing")
        #expect(tab.editor.handwriting?.words == "three words here")
        #expect(await tab.leave() == .clean)
    }

    @Test("Going from Straighten to Text puts the words back, and back to Straighten has them as the sliders were left")
    func betweenTabs() async throws {
        let tab = try await open()
        let was = tab.held
        try await straightened(tab)
        tab.editor.straighten(StraightenSettings(straight: 0.5))
        tab.editor.useHandwriting(for: .text)
        #expect(tab.canvas.selectionBar?.isWritingUp == true && tab.editor.handwriting?.settings.straight == 0.5)
        try await waitUntil { tab.canvas.surface.renderer.floatingCount == 0 }
        tab.editor.finishHandwriting(keeping: true)
        #expect(tab.held == was, "nothing was straightened when it went")
        try await straightened(tab)
        tab.editor.finishHandwriting(keeping: true)
        #expect(tab.held != was)
        #expect(await tab.leave() == .clean)
    }

    @Test("A whiteboard straightens writing and gives its words to copy, and takes no typed ones")
    func onABoard() async throws {
        let tab = try await open(isBoard: true)
        let was = tab.held
        try await read(tab)
        #expect(!tab.editor.canTypeHandwriting && tab.editor.handwriting?.words.isEmpty == false)
        tab.editor.typeHandwriting()
        #expect(tab.held == was && tab.editor.handwriting != nil, "nothing is there to press, and nothing happens")
        tab.editor.finishHandwriting(keeping: false)
        try await straightened(tab)
        tab.editor.finishHandwriting(keeping: true)
        #expect(tab.held != was && tab.held.count == was.count)
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    // MARK: Math

    private static let quadratic = "x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}"

    private func readAsMath(_ tab: Tab, _ latex: String?) async throws {
        tab.canvas.selectStrokes(Set(tab.canvas.ink.strokes.map(\.id)))
        try tab.press("Writing")
        tab.editor.useHandwriting(for: .math)
        await tab.editor.readFormula { _ in latex }
    }

    @Test("Replace writing sets the formula where it was written, about as large, as one stroke and one undo, on a page and a board", arguments: [false, true])
    func formula(onBoard: Bool) async throws {
        let red = RGBA8(red: 200, green: 30, blue: 30, alpha: 255)
        let written = H.formula(Self.quadratic, by: H.Hand(name: "board", size: 15), at: CGPoint(x: 90, y: 200)).strokes.map { $0.recolored(red) }
        let tab = try await open(written, isBoard: onBoard)
        let was = tab.held, place = Ink(strokes: was).bounds
        try await readAsMath(tab, Self.quadratic)
        #expect(tab.held == was, "nothing changes until it is pressed")
        await tab.editor.writeFormula()
        let made = try #require(tab.held.first)
        #expect(tab.held.count == 1 && made.isFill && made.pen.color == red && tab.editor.handwriting == nil)
        #expect(place.insetBy(dx: -0.26 * place.width, dy: -0.1 * place.height).contains(made.bounds), "\(made.bounds) for \(place)")
        #expect(made.bounds.height > 0.5 * place.height && made.bounds.width > 0.8 * place.width, "\(made.bounds) for \(place)")
        try await waitUntil { if case .strokes(let frame) = tab.canvas.phase { frame.strokes == [made.id] } else { false } }
        #expect(tab.canvas.selectionBar?.buttons.contains { $0.accessibilityLabel == "Writing" } == false, "it is no handwriting now")
        tab.editor.undo()
        #expect(tab.held == was)
        tab.editor.redo()
        #expect(tab.held.map(\.id) == [made.id])
        #expect(await tab.leave() == .clean)
    }

    @Test("What can't be read, or has been typed over with what can't be set, changes nothing on the page")
    func noFormula() async throws {
        let tab = try await open(H.formula("y=mx+b").strokes)
        let was = tab.held
        try await readAsMath(tab, nil)
        #expect(tab.editor.handwriting?.formula == .nothing)
        await tab.editor.writeFormula()
        #expect(tab.held == was && tab.editor.handwriting != nil)
        tab.editor.finishHandwriting(keeping: false)

        tab.canvas.selectStrokes(Set(was.dropLast().map(\.id)))
        try tab.press("Writing")
        await tab.editor.readFormula { _ in "y=mx+b" }
        #expect(tab.editor.handwritingUse == .math, "it opens on the tab it was left on")
        tab.editor.handwriting?.latex = "\\frac{1}{"
        await tab.editor.writeFormula()
        #expect(tab.held == was && tab.editor.handwriting != nil)
        tab.editor.finishHandwriting(keeping: false)
        #expect(await tab.leave() == .clean)
    }

    @Test("The card with something on it, or with nothing read, fits a narrow window and the largest text")
    func cardFits() async throws {
        let tab = try await open()
        func check(_ what: String) throws {
            let writing = try #require(tab.editor.handwriting)
            for (width, size) in [(WritingCard.width, DynamicTypeSize.large), (304, .large), (304, .accessibility3), (WritingCard.width, .accessibility5)] {
                let card = WritingCard(editor: tab.editor, writing: writing, read: { _, _ in nil }, formula: { _ in nil })
                    .frame(maxWidth: width).fixedSize(horizontal: false, vertical: true).dynamicTypeSize(size)
                let fitted = UIHostingController(rootView: card).sizeThatFits(in: CGSize(width: width, height: 4000))
                #expect(fitted.width <= width + 0.5 && fitted.height < 600, "\(what), \(size) at \(width): \(fitted)")
                print("TN_MEASURE card: \(what), \(size) at \(width): \(fitted)")
            }
        }
        tab.editor.useHandwriting(for: .text)
        try await read(tab)
        try check("words")
        tab.editor.useHandwriting(for: .math)
        await tab.editor.readFormula { _ in Self.quadratic }
        try check("formula")
        tab.editor.handwriting?.latex = "\\frac{1}{"
        try check("formula with a fault")
        tab.editor.finishHandwriting(keeping: false)
        tab.canvas.selectStrokes(Set(tab.held.dropLast().map(\.id)))
        try tab.press("Writing")
        await tab.editor.readFormula { _ in nil }
        try check("no formula")
        tab.editor.finishHandwriting(keeping: false)
        #expect(await tab.leave() == .clean)
    }

    // MARK: On a sticky note

    /// The usual words on a note under them, turned with them by `angle`.
    private func openNote(turned angle: Double = 0, locked: Bool = false, words: String? = nil) async throws -> (tab: Tab, note: LayerID) {
        let pieces = H.messy(Self.words, seed: 3).map(\.stroke)
        let paper = Ink(strokes: pieces).bounds.insetBy(dx: -24, dy: -60), turn = CGAffineTransform(translationX: paper.midX, y: paper.midY).rotated(by: angle).translatedBy(x: -paper.midX, y: -paper.midY)
        let text = words.map { TextLayer(rect: StickyNote.column(on: paper.width), runs: [TextRun(string: $0, style: .body.with(size: 15))], alignment: .leading) }
        let note = Layer(
            id: LayerID(), transform: PageSpaceTransform.unitSquare(to: PageRect(paper)).concatenating(PageSpaceTransform(turn)),
            payload: .sticky(StickyNote(width: paper.width, height: paper.height, color: StickyNote.colors[0], text: text)), locked: locked, raised: 1_000
        )
        return (try await open(pieces.compactMap { $0.transformed(by: turn) }, on: note), note.id)
    }

    @Test("Writing on a sticky note stays on it when it is straightened, level with the note, and goes where the note goes", arguments: [0, 0.5])
    func straightenedOnANote(angle: Double) async throws {
        let (tab, note) = try await openNote(turned: angle)
        let was = tab.held
        #expect(was.allSatisfy { $0.hold?.layer == note })
        try await straightened(tab)
        tab.editor.straighten(StraightenSettings(even: 1))
        let floating = try #require(tab.editor.handwriting?.straightening)
        #expect(floating.lineCount == 3)
        tab.editor.finishHandwriting(keeping: true)
        let now = tab.held
        #expect(now.count == was.count && now.map(\.transform) != was.map(\.transform))
        #expect(now.allSatisfy { $0.hold?.layer == note }, "still the note's, those drawn with another pen too")
        // Level with the note: turned back, its three lines are level.
        let level = now.compactMap { $0.transformed(by: CGAffineTransform(rotationAngle: -angle)) }
        let lines = try #require(HandwrittenLines(level.map(WritingMark.init)))
        #expect(lines.lines.count == 3 && lines.lines.allSatisfy { abs($0.slope) < 0.03 }, "\(lines.lines.map(\.slope))")
        // The note is moved, and what is on it with it.
        let move = PageSpaceTransform(CGAffineTransform(translationX: 12, y: 30))
        #expect(tab.notebook.editSelection(on: tab.page, .layer(note), edit: .transform(move)) == .accepted(.layer(note)))
        #expect(zip(now, tab.held).allSatisfy { abs($1.bounds.minX - $0.bounds.minX - 12) < 0.01 && abs($1.bounds.minY - $0.bounds.minY - 30) < 0.01 })
        tab.editor.undo()
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("A formula on a turned note is set along the note, and is the note's")
    func formulaOnANote() async throws {
        let (tab, note) = try await openNote(turned: 0.5)
        let was = tab.held
        try await readAsMath(tab, "x+y=z")
        await tab.editor.writeFormula()
        let made = try #require(tab.held.first)
        #expect(tab.held.count == 1 && made.isFill && made.hold?.layer == note)
        #expect(abs(atan2(made.transform.affine.b, made.transform.affine.a) - 0.5) < 0.001)
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("Replace writing types the words on the note the writing is on, under what is typed there, and not on a locked one", arguments: [nil, "Friday"])
    func typedOnANote(already: String?) async throws {
        let (tab, note) = try await openNote(turned: 0.3, words: already)
        let was = tab.held
        try await read(tab)
        #expect(tab.editor.canTypeHandwriting)
        tab.editor.typeHandwriting()
        #expect(tab.held.isEmpty && typed(tab).isEmpty, "no text box of its own")
        func paper() -> StickyNote? { tab.notebook.state(of: tab.page)?.content?.layers.first { $0.id == note }?.sticky }
        #expect(paper()?.text?.string == (already.map { $0 + "\n" } ?? "") + Self.words.joined(separator: "\n"))
        try await waitUntil { if case .selected(note, _) = tab.canvas.phase { true } else { false } }
        tab.editor.undo()
        #expect(tab.held == was && paper()?.text?.string == already)
        #expect(await tab.leave() == .clean)

        guard already == nil else { return }
        let (locked, _) = try await openNote(locked: true)
        let held = locked.held
        try await read(locked)
        #expect(!locked.editor.canTypeHandwriting && locked.editor.handwriting?.words.isEmpty == false)
        locked.editor.typeHandwriting()
        #expect(locked.held == held && locked.editor.handwriting != nil)
        locked.editor.finishHandwriting(keeping: false)
        #expect(await locked.leave() == .clean)
    }

    // MARK: In a table

    /// A line of writing in each of three rows of a table, in its one wide
    /// column, all of it turned by `angle`.
    private func openTable(turned angle: Double) async throws -> (tab: Tab, table: Layer) {
        let turn = CGAffineTransform(translationX: 90, y: 80).rotated(by: angle)
        let table = Layer(id: LayerID(), transform: PageSpaceTransform(turn), payload: .table(TableLayer(
            columns: [TableLayer.Column(width: 60), TableLayer.Column(width: 380)], rows: (0..<3).map { _ in TableLayer.Row(height: 90) }
        )), raised: 1_000)
        let strokes = Self.words.enumerated().flatMap { row, words in
            H.messy([words], seed: UInt64(3 + row), at: CGPoint(x: 80, y: 90 * Double(row) + 30)).compactMap { $0.stroke.transformed(by: turn) }
        }
        return (try await open(strokes, on: table), table)
    }

    @Test("Straightened in a table, each cell's writing is level with its own row, and none of it leaves its cell", arguments: [0, 0.4])
    func straightenedInATable(angle: Double) async throws {
        let (tab, table) = try await openTable(turned: angle), places = try #require(TablePlaces(table))
        let was = tab.held
        #expect(Set(was.map { $0.hold?.cell }) == Set((0..<3).map { places.table.cell($0, 1) }))
        try await straightened(tab)
        tab.editor.straighten(StraightenSettings(even: 1))
        #expect(tab.editor.handwriting?.straightening?.lineCount == 3)
        tab.editor.finishHandwriting(keeping: true)
        let now = tab.held
        #expect(now.map(\.transform) != was.map(\.transform) && now.map { $0.hold?.cell } == was.map { $0.hold?.cell })
        for row in 0..<3 {
            let level = now.filter { $0.hold?.cell == places.table.cell(row, 1) }.compactMap { $0.transformed(by: places.toPage(row, 1).inverted()) }
            let lines = try #require(HandwrittenLines(level.map(WritingMark.init)))
            #expect(lines.lines.count == 1 && abs(lines.lines[0].slope) < 0.03, "\(lines.lines.map(\.slope))")
        }
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("Writing in one cell is typed in that cell, and writing in several is not typed at all")
    func typedInACell() async throws {
        let (tab, table) = try await openTable(turned: 0), cell = table.table!.cell(1, 1), was = tab.held
        try await read(tab)
        #expect(!tab.editor.canTypeHandwriting && tab.editor.handwriting?.words.isEmpty == false)
        tab.editor.finishHandwriting(keeping: false)
        tab.canvas.selectStrokes(Set(was.filter { $0.hold?.cell == cell }.map(\.id)))
        try tab.press("Writing")
        await tab.editor.readHandwriting { ink, _ in Self.written(["to the lungs"], in: ink) }
        #expect(tab.editor.canTypeHandwriting)
        let words = try #require(tab.editor.handwriting?.words)
        tab.editor.typeHandwriting()
        let made = tab.notebook.state(of: tab.page)?.content?.layers.first?.table
        #expect(!words.isEmpty && made?.rows[1].words[cell.column]?.string == words && made?.typed == words)
        #expect(tab.held == was.filter { $0.hold?.cell != cell })
        tab.editor.undo()
        #expect(tab.held == was)
        #expect(await tab.leave() == .clean)
    }

    @Test("Writing is read as the app reads it, in the hands that are made up here")
    func readForReal() async throws {
        let languages = [Locale.Language(identifier: "en")]
        let reader = PageReader(recognizer: TextRecognizer(languages: languages), pdf: PDFWords(), strokes: StrokeReader(languages: languages), languages: languages)
        let ink = Ink(strokes: H.messy(["mitosis makes 2 cells", "each has the same dna"], mess: .usual, seed: 11).map(\.stroke))
        let lines = try await reader.lines(writtenIn: ink, onBoard: false)
        #expect(lines.map { $0.line?.text.lowercased() } == ["mitosis makes 2 cells", "each has the same dna"])
        #expect(Set(lines.flatMap(\.strokes)) == Set(ink.strokes.map(\.id)))
    }

    @Test("A slider's move over a thousand strokes is drawn inside a frame, reading the picture back included")
    func aThousandStrokes() async throws {
        var strokes: [InkStroke] = []
        var seed: UInt64 = 1
        while strokes.count < 1000 {
            strokes += H.messy(Self.words + ["and round once more"], by: H.Hand(name: "small", size: 4), seed: seed, at: CGPoint(x: 40 + 190 * Double(seed % 3), y: 50 + 62 * Double(seed / 3))).map(\.stroke)
            seed += 1
        }
        let tab = try await open(strokes)
        let clock = ContinuousClock()
        _ = tab.canvas.surface.renderer.pixels()
        let opening = try await clock.measure { try await straightened(tab) }, first = clock.measure { _ = tab.canvas.surface.renderer.pixels() }
        guard case .found? = tab.editor.handwriting?.lines else { Issue.record("no lines"); return }
        var times: [Duration] = []
        // Metal hands back a command buffer that holds its frame until a pool
        // drains, and none does in a loop that never waits: 120 of them kept
        // 1.8 GB here and as much in the simulator's own process.
        for n in 0..<120 {
            times.append(clock.measure {
                autoreleasepool {
                    tab.editor.straighten(StraightenSettings(straight: Double(n % 60) / 60, even: Double(n) / 120))
                    _ = tab.canvas.surface.renderer.pixels()
                }
            })
        }
        times.sort()
        print("TN_MEASURE slider: \(strokes.count) strokes, opened in \(opening), first frame \(first), then middle \(times[60]), slowest \(times[119])")
        #expect(times[60] < budget(.milliseconds(16)))
        tab.editor.finishHandwriting(keeping: true)
        #expect(await tab.leave() == .clean)
    }
}
