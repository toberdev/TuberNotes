import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TuberNotes
import UIKit

/// A task's circle on the page: what ticks it and what never does, and what
/// the lasso's menu says of one (`Docs/Contract.md`, *A task is writing with a
/// circle beside it*).
@Suite("Tasks on the canvas")
@MainActor
final class TaskCanvasTests: HostingSuite {
    private let reporter = RecordingReporter()
    private var runtimes: [PagedCanvasController] = []

    isolated deinit {
        for runtime in runtimes { _ = runtime.retireAll() }
    }

    private struct Sheet {
        let canvas: PageCanvasController
        let task: TaskID
        let words: Set<StrokeID>
        let other: Set<StrokeID>
        @MainActor var circle: CGPoint { canvas.ink.strokes.first { $0.id == task.circle }.map { CGPoint(x: $0.bounds.midX, y: $0.bounds.midY) }! }
    }

    /// A page with one line of writing a task, and another that is not.
    private func sheet(_ tool: CanvasTool, isDone: Bool = false, isReading: Bool = false, _ layers: [Layer] = []) throws -> Sheet {
        var dice = HandwrittenSamples.Dice(4)
        let words = HandwrittenSamples.write("call the lab", at: CGPoint(x: 200, y: 300), dice: &dice)
        let other = HandwrittenSamples.write("by noon", at: CGPoint(x: 200, y: 500), dice: &dice)
        let made = try #require(Ink(strokes: words + other).makingTasks([words.map(\.id)], on: .letter, []))
        let runtime = hosted(reporter), page = descriptors(1)[0]
        runtimes.append(runtime)
        runtime.setPages([page], seq: StructureSeq(1), answering: nil)
        runtime.installContent(.editable(id: page.id, ink: made.ink.ticking(made.made[0], isDone), layers: layers, composite: nil, inkSeq: InkSeq(1)))
        runtime.apply(CanvasEnvironment(tool: tool, theme: .slate, appearance: .light, isReading: isReading))
        return Sheet(canvas: try #require(runtime.canvases[page.id]), task: made.made[0], words: Set(words.map(\.id)), other: Set(other.map(\.id)))
    }

    private nonisolated static let tools: [CanvasTool] = [
        .pen(testPen), .eraser(CanvasEraser(.stroke, diameter: 30)), .lasso(.freehand), .text(.body, .leading), .tape(TapeLayer.colors[0]),
    ]

    @Test("A finger on its circle ticks it with every tool that is not paint bucket, within a fingertip of it, and nowhere else", arguments: tools)
    func aFinger(_ tool: CanvasTool) throws {
        let sheet = try sheet(tool), at = sheet.circle
        sheet.canvas.tapped(at: at, withFinger: true)
        #expect(reporter.taskTicks.map(\.task) == [sheet.task])
        // As far off as half of 44 points on the screen, zoomed or not.
        let reach = 21 / sheet.canvas.scrollView.zoomScale
        sheet.canvas.tapped(at: CGPoint(x: at.x - reach, y: at.y), withFinger: true)
        #expect(reporter.taskTicks.count == 2)
        if case .text = tool { return }
        sheet.canvas.tapped(at: CGPoint(x: at.x, y: at.y - 100), withFinger: true)
        #expect(reporter.taskTicks.count == 2 && reporter.inkChanges.isEmpty)
    }

    @Test("A Pencil that writes writes there, one that types ticks, and a notebook open to read only is only read")
    func thePencil() throws {
        for tool in Self.tools where tool.marks {
            let sheet = try sheet(tool)
            sheet.canvas.tapped(at: sheet.circle)
        }
        #expect(reporter.taskTicks.isEmpty)
        let typing = try sheet(.text(.body, .leading))
        typing.canvas.tapped(at: typing.circle)
        #expect(reporter.taskTicks.count == 1 && reporter.textBoxRequests.isEmpty)
        for tool in Self.tools + [.bucket(.black)] {
            let read = try sheet(tool, isReading: true)
            read.canvas.tapped(at: read.circle, withFinger: true)
            read.canvas.doubleTapped(at: read.circle)
        }
        #expect(reporter.taskTicks.count == 1 && reporter.textBoxRequests.isEmpty)
    }

    @Test("One that is written on a photo is ticked and the photo stays put, and one under a strip of tape is not seen to be ticked")
    func overAndUnder() throws {
        let photo = imageLayer(x: 100, y: 200, width: 400, height: 200)
        let over = try sheet(.pen(testPen), [photo])
        over.canvas.tapped(at: over.circle, withFinger: true)
        #expect(reporter.taskTicks.count == 1)
        guard case .idle = over.canvas.phase else { Issue.record("the photo is picked up"); return }
        over.canvas.tapped(at: CGPoint(x: 450, y: 380), withFinger: true)
        guard case .selected = over.canvas.phase else { Issue.record("the photo is not"); return }
        let strip = Layer(
            id: LayerID(), transform: .unitSquare(to: PageRect(x: 100, y: 250, width: 400, height: 80)), payload: .tape(TapeLayer(color: TapeLayer.colors[0])), raised: .max - 1
        )
        let under = try sheet(.pen(testPen), [strip])
        under.canvas.tapped(at: under.circle, withFinger: true)
        #expect(reporter.taskTicks.count == 1 && reporter.tapesFlipped.map(\.isLifted) == [true])
    }

    @Test("A loop round the words has the circle with them, and its menu says what can be done: one to make, or one made")
    func theMenu() throws {
        let sheet = try sheet(.lasso(.freehand), isDone: true), canvas = sheet.canvas
        func offer(_ strokes: Set<StrokeID>) -> SelectionBar.Offer.Tasks? {
            canvas.selectStrokes(strokes)
            return canvas.selectionBar?.offer.tasks
        }
        let made = try #require(offer(sheet.words))
        guard case .strokes(let frame) = canvas.phase else { Issue.record("not selected"); return }
        #expect(frame.strokes == sheet.words.union([sheet.task.circle, sheet.task.check]))
        #expect(!made.makes && made.made == 1 && made.areDone && made.due == nil && made.lines() == 0)
        let names = canvas.selectionBar!.buttons.compactMap(\.accessibilityLabel)
        let plain = try #require(offer(sheet.other))
        #expect(plain.makes && plain.made == 0 && plain.lines() == 1)
        #expect(canvas.selectionBar!.buttons.compactMap(\.accessibilityLabel) == names, "the toolbar has no button more")
        #expect(offer(sheet.words.union(sheet.other))?.makes == true)
        // One word of it is not the task, which is still offered for.
        #expect(offer([sheet.words.first!])?.made == 1)
    }

    @Test("Each choice is asked of the notebook for what is selected, the menu says what came of it, and the calendar's day is the selection's")
    func theChoices() throws {
        let sheet = try sheet(.lasso(.freehand)), canvas = sheet.canvas
        var asked: [SelectionEdit] = []
        reporter.onSelectionEdited = { _, selection, edit in
            asked.append(edit)
            return .accepted(selection)
        }
        canvas.selectStrokes(sheet.words)
        for action in [SelectionAction.tick(true), .due(TaskDay("2026-12-24")), .removeTask, .makeTask(eachLine: false), .makeTask(eachLine: true)] {
            canvas.performSelectionAction(action)
            #expect(canvas.selectionBar?.isLeaving == false, "\(action) leaves it selected")
        }
        #expect(asked.count == 5)
        guard case .tick(true) = asked[0], case .due(TaskDay("2026-12-24")) = asked[1], case .unmakeTask = asked[2], case .makeTask(false) = asked[3] else {
            Issue.record("\(asked)")
            return
        }
        canvas.performSelectionAction(.chooseDay)
        let request = try #require(reporter.dayRequests.first)
        request.choose(TaskDay("2027-01-04"))
        request.choose(nil)
        #expect(asked.count == 7)
        guard case .due(TaskDay("2027-01-04")) = asked[5], case .due(nil) = asked[6] else { Issue.record("\(asked)"); return }
    }
}
