import Foundation
import Testing
import UIKit
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

@Suite("Notebook: pen gestures")
@MainActor
struct NotebookGestureTests {
    /// Three lines down the page, and a scratch-out across the top two.
    private static func scribbledLines() -> (lines: Ink, scribbled: Ink) {
        let lines = (0..<3).map { i in
            TestInk.line(from: CGPoint(x: 30, y: CGFloat(i) * 50), to: CGPoint(x: 90, y: CGFloat(i) * 50))
        }
        let scribble = TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)
        return (Ink(strokes: lines), Ink(strokes: lines + [scribble]))
    }

    private func gesturePage() async throws -> (Notebook, PageID, Scratch) {
        let scratch = try Scratch("nb-gesture")
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let page = notebook.pageIDs[0]
        notebook.windowChanged(to: [page])
        try await waitUntil { notebook.state(of: page)?.content != nil }
        _ = notebook.drainChanges()
        return (notebook, page, scratch)
    }

    @Test("A scribble with scribble to erase on takes its subject and itself, in one restore and one history entry")
    func scribbleErases() async throws {
        let (notebook, page, scratch) = try await gesturePage()
        _ = scratch
        let (lines, scribbled) = Self.scribbledLines()
        notebook.inkChanged(on: page, lines)
        _ = notebook.drainChanges()
        let editSeqBefore = notebook.state(of: page)!.content!.editSeq

        notebook.inkChanged(on: page, scribbled, gestures: .builtIn)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 1, "the two crossed lines and the scribble are gone")
        let changes = notebook.drainChanges()
        let restores = changes.compactMap { change -> (PageID, Ink)? in
            if case .inkRestored(let p, let ink, _, _) = change { (p, ink) } else { nil }
        }
        #expect(restores.count == 1, "\(changes)")
        let restore = try #require(restores.first)
        #expect(restore.0 == page && restore.1.strokes.count == 1)

        // The canvas reports the push back; it is the ink already held, so it is no edit.
        notebook.inkChanged(on: page, restore.1)
        #expect(notebook.state(of: page)!.content!.editSeq == editSeqBefore + 1, "the gesture is one edit and its echo is none")

        // Two entries stand: the one that laid the lines down and the
        // gesture. The gesture's is one, from before the trigger stroke to
        // after its effect, so the first undo lands on the three lines.
        #expect(notebook.canUndo)
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3, "undo brings the lines back and not the scribble")
        #expect(notebook.undo() == page)
        #expect(notebook.state(of: page)?.content?.ink.strokes.isEmpty == true)
        #expect(!notebook.canUndo)
        #expect(notebook.redo() == page)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 3)
        #expect(notebook.redo() == page)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 1, "redo removes them again")
    }

    @Test("Every entry is estimated as its overhead and a reference per stroke it ends with, a gesture's too")
    func gestureEntryCostsPerStroke() async throws {
        let (notebook, page, scratch) = try await gesturePage()
        _ = scratch
        let (lines, scribbled) = Self.scribbledLines()
        notebook.inkChanged(on: page, lines)
        _ = notebook.drainChanges()
        let first = HistoryEntry.entryBytes + lines.strokes.count * HistoryEntry.bytesPerStroke
        #expect(notebook.historyByteEstimateForTesting == first)

        notebook.inkChanged(on: page, scribbled, gestures: .builtIn)
        // One line survives the scratch-out: the gesture's entry ends with
        // that one stroke.
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 1)
        #expect(notebook.historyByteEstimateForTesting == first + HistoryEntry.entryBytes + HistoryEntry.bytesPerStroke)
    }

    @Test("With pen gestures off the same scribble is ink: four strokes, no restore")
    func scribbleUnbound() async throws {
        let (notebook, page, scratch) = try await gesturePage()
        _ = scratch
        let (lines, scribbled) = Self.scribbledLines()
        notebook.inkChanged(on: page, lines)
        _ = notebook.drainChanges()
        notebook.inkChanged(on: page, scribbled)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 4)
        #expect(!notebook.drainChanges().contains { if case .inkRestored = $0 { true } else { false } })
    }

    @Test("A scribble over blank paper stays, gestures on or off")
    func scribbleOverBlankPaper() async throws {
        for gestures in [PenGestures.off, .builtIn] {
            let (notebook, page, scratch) = try await gesturePage()
            _ = scratch
            let scribble = Ink(strokes: [TestInk.zigzag(over: CGRect(x: 20, y: -10, width: 80, height: 70), turns: 4)])
            notebook.inkChanged(on: page, scribble, gestures: gestures)
            #expect(notebook.state(of: page)?.content?.ink.strokes.count == 1)
            #expect(!notebook.drainChanges().contains { if case .inkRestored = $0 { true } else { false } })
        }
    }

    @Test("Each switch turns the scribble off: pen gestures, and scribble to erase")
    func eachSwitchTurnsItOff() async throws {
        for gestures in [
            PenGestures(isOn: false, scribbleToErase: true, scribbleTakesShapesAndHighlights: true, circleToSelect: true),
            PenGestures(isOn: true, scribbleToErase: false, scribbleTakesShapesAndHighlights: true, circleToSelect: true),
        ] {
            let (notebook, page, scratch) = try await gesturePage()
            _ = scratch
            let (lines, scribbled) = Self.scribbledLines()
            notebook.inkChanged(on: page, lines)
            _ = notebook.drainChanges()
            notebook.inkChanged(on: page, scribbled, gestures: gestures)
            #expect(notebook.state(of: page)?.content?.ink.strokes.count == 4)
        }
    }

    @Test("A report that adds two strokes at once is never examined")
    func twoStrokesAtOnceAreNotAGesture() async throws {
        let (notebook, page, scratch) = try await gesturePage()
        _ = scratch
        let (lines, scribbled) = Self.scribbledLines()
        notebook.inkChanged(on: page, lines)
        _ = notebook.drainChanges()
        let extra = TestInk.line(from: CGPoint(x: 0, y: 200), to: CGPoint(x: 200, y: 200))
        // The scribble is still the last stroke; the count is what refuses it.
        let two = Ink(strokes: lines.strokes + [extra] + scribbled.strokes.suffix(1))
        notebook.inkChanged(on: page, two, gestures: .builtIn)
        #expect(notebook.state(of: page)?.content?.ink.strokes.count == 5)
        #expect(!notebook.drainChanges().contains { if case .inkRestored = $0 { true } else { false } })
    }
}
