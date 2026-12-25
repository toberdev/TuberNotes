import CoreGraphics
import Testing
@testable import TNCanvas
@testable import TNModel
@testable import TuberNotes
import UIKit

/// The wheel on a hosted canvas: what the canvas says as it is pointed into,
/// and what the page gives up to a tip held still (`Docs/Contract.md`, *The
/// wheel is the editor's, drawn by the app, and aimed by the canvas* and *A
/// tip held still is a gesture only where it landed*).
@Suite("The wheel: the canvas")
@MainActor
final class WheelInputTests: HostingSuite {
    private let tip = CGPoint(x: 400, y: 600)

    private func ring(waits: Bool = true) -> WheelRing {
        let screen = CGRect(x: 0, y: 0, width: 820, height: 1180)
        return WheelRing(
            tip: tip, hand: .right, fans: [.none, .none, .none, .none, WheelFan([4, 3]), .none], held: 4, waits: waits, clear: screen, screen: screen
        )
    }

    // MARK: Pointing

    @Test("What is pointed at is said when it changes, not as the tip moves")
    func saysChanges() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        runtime.openWheel(ring(waits: false))
        let wheel = try #require(runtime.wheel)
        for step in 0...200 {
            let way = CGFloat(step) / 200
            let to = wheel.lean.ring.point(of: .place(3))!
            wheel.move(to: CGPoint(x: tip.x + (to.x - tip.x) * way, y: tip.y + (to.y - tip.y) * way))
        }
        #expect(reporter.sights == [WheelSight(isShown: true, pointed: .place(3), lead: 3)])
        runtime.letGoOfWheel()
        #expect(reporter.picks.map(\.spot) == [.place(3)] && reporter.picks[0].seen)
        #expect(runtime.wheel == nil)
    }

    @Test("Let go at once it was not seen; let go without a lean it stays, and each end takes everything off the window")
    func ends() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        let window = try #require(runtime.view.window)
        let views = window.subviews.count, gestures = window.gestureRecognizers?.count ?? 0

        runtime.openWheel(ring())
        runtime.wheel?.move(to: WheelRing.point(249, 70, from: tip))
        runtime.letGoOfWheel()
        #expect(reporter.picks.map(\.spot) == [.place(3)] && !reporter.picks[0].seen && reporter.sights.map(\.isShown) == [false])
        #expect(window.subviews.count == views && window.gestureRecognizers?.count ?? 0 == gestures)

        runtime.openWheel(ring())
        runtime.letGoOfWheel()
        #expect(runtime.wheel != nil && reporter.sights.last?.isShown == true)
        runtime.closeWheel()
        #expect(reporter.wheelsClosed == 0, "the one who closes it knows")
        #expect(window.subviews.count == views && window.gestureRecognizers?.count ?? 0 == gestures)
    }

    @Test("Only a touch on the wheel is the wheel's: the page and the bars keep every other")
    func whatItTakes() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        let window = try #require(runtime.view.window)
        runtime.openWheel(ring())
        let place = runtime.wheel!.lean.ring.point(of: .place(2))!
        #expect(window.hitTest(place, with: nil)?.isDescendant(of: runtime.view) == true, "not seen yet, so it is the page's")
        runtime.letGoOfWheel()
        #expect(window.hitTest(place, with: nil)?.isDescendant(of: runtime.view) == false)
        #expect(window.hitTest(tip, with: nil)?.isDescendant(of: runtime.view) == true, "its middle")
        #expect(window.hitTest(CGPoint(x: 500, y: 700), with: nil)?.isDescendant(of: runtime.view) == true, "where the hand is")
        runtime.closeWheel()
        #expect(window.hitTest(place, with: nil)?.isDescendant(of: runtime.view) == true)
    }

    @Test("Another size of window, the app going, and the canvas going each put it away")
    func goesWithTheScreen() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        runtime.openWheel(ring())
        runtime.view.window?.frame.size = CGSize(width: 1180, height: 820)
        runtime.view.window?.layoutIfNeeded()
        runtime.view.layoutIfNeeded()
        #expect(runtime.wheel == nil && reporter.wheelsClosed == 1)
        runtime.openWheel(ring())
        runtime.endToolUses()
        #expect(runtime.wheel == nil && reporter.wheelsClosed == 2)
    }

    @Test("A page turning under it neither moves it nor takes it away, and it still picks")
    func whileTurning() throws {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        defer { _ = runtime.retireAll() }
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        installBlank(pages[0].id, on: runtime)
        installBlank(pages[1].id, on: runtime)
        runtime.apply(CanvasEnvironment(tool: .pen(testPen), theme: .macaron, appearance: .light))
        let from = runtime.restingOffset(at: 0), to = runtime.restingOffset(at: 1)
        runtime.scrollView.setContentOffset(CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), animated: false)
        runtime.openWheel(ring(waits: false))
        let ring = try #require(runtime.wheel).lean.ring
        settle(runtime, at: 1)
        #expect(reporter.becameCurrent.last == pages[1].id)
        #expect(runtime.wheel?.lean.ring == ring && reporter.wheelsClosed == 0)
        runtime.wheel?.move(to: ring.point(of: .place(2))!)
        runtime.letGoOfWheel()
        #expect(reporter.picks.map(\.spot) == [.place(2)] && runtime.wheel == nil)
    }

    // MARK: The tip held still

    @Test("A held tip takes back its dot, what an eraser took and a lasso begun, and the rest of the touch does nothing")
    func givesUp() throws {
        for tool in [CanvasTool.pen(testPen), .pen(testPen, hold: PenHold(seconds: 0.3, shapes: true)), .eraser(CanvasEraser(.stroke, diameter: 40)), .lasso(.freehand), .bucket(.black)] {
            let reporter = RecordingReporter()
            let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: tool)
            defer { _ = runtime.retireAll() }
            let written = Ink(strokes: [InkStroke.drawn(testPen, through: stride(from: 60.0, through: 160, by: 10).map { CGPoint(x: $0, y: 300) })])
            runtime.restoreInk(on: page, written, seq: InkSeq(2))
            penDown(on: canvas)
            #expect(canvas.giveUpHeldTip(), "\(tool)")
            #expect(!canvas.isStrokeInFlight)
            penMoves(on: canvas, through: [CGPoint(x: 200, y: 200), CGPoint(x: 300, y: 260)])
            penUp(on: canvas)
            #expect(canvas.ink == written && reporter.inkChanges.isEmpty, "\(tool)")
            commitStroke(on: canvas, from: CGPoint(x: 60, y: 500))
            #expect(!canvas.isStrokeInFlight, "and the next touch is a touch like any other")
        }
    }

    @Test("A press on a loop, a stroke already turned and an open text box keep the tip")
    func keeps() throws {
        let reporter = RecordingReporter()
        let hold = CanvasTool.pen(testPen, hold: PenHold(seconds: 0.5, shapes: true, selects: true, selectsByPress: true))
        let (runtime, page, canvas) = try livePage(reporter, layers: [textLayer("hi", x: 100, y: 500)], tool: hold)
        defer { _ = runtime.retireAll() }
        var ink = Ink(strokes: [InkStroke.drawn(testPen, through: stride(from: 140.0, through: 220, by: 10).map { CGPoint(x: $0, y: 50) })])
        ink.strokes.append(InkStroke.drawn(testPen, through: (0...80).map { i -> CGPoint in
            let a = Double(i) / 80 * 1.05 * 2 * .pi
            return CGPoint(x: 180 + 75 * cos(a), y: 50 + 42 * sin(a))
        }))
        runtime.restoreInk(on: page, ink, seq: InkSeq(2))
        penDown(on: canvas, at: CGPoint(x: 255, y: 50))
        #expect(!canvas.giveUpHeldTip(), "press and hold the circle after")
        canvas.toolCancelled()

        penDown(on: canvas, at: CGPoint(x: 100, y: 300))
        penMoves(on: canvas, through: (1...20).map { CGPoint(x: 100 + Double($0) * 8, y: 300) })
        canvas.toolMoved([penSample(CGPoint(x: 260, y: 300), t: 2)])
        #expect(!canvas.giveUpHeldTip(), "draw and hold has made its line")
        penUp(on: canvas, at: CGPoint(x: 260, y: 300), t: 2.1)

        runtime.apply(CanvasEnvironment(tool: .text(.body, .leading), theme: .macaron, appearance: .light))
        #expect(canvas.giveUpHeldTip(), "with the text tool the Pencil only taps")
        canvas.tapped(at: CGPoint(x: 150, y: 520))
        #expect(!canvas.giveUpHeldTip())
    }

    @Test("Nothing looks at a tip until it means something, and then it stops no gesture and no gesture stops it")
    func theSwitch() throws {
        let reporter = RecordingReporter()
        let (runtime, _, _) = try livePage(reporter, layers: [], tool: .pen(testPen))
        defer { _ = runtime.retireAll() }
        let gesture = try #require(runtime.view.gestureRecognizers?.compactMap { $0 as? TipHoldRecognizer }.first)
        #expect(!gesture.isEnabled)
        runtime.apply(CanvasEnvironment(tool: .pen(testPen), theme: .macaron, appearance: .light, tipHolds: true))
        #expect(gesture.isEnabled && !gesture.cancelsTouchesInView && !gesture.delaysTouchesBegan && !gesture.delaysTouchesEnded)
        #expect(!gesture.canPrevent(UITapGestureRecognizer()) && !gesture.canBePrevented(by: UITapGestureRecognizer()))
    }

    @Test("During a squeeze the tip writes once with the tool it was given, and then with the pen again")
    func squeezedTools() throws {
        for tool in [CanvasTool.pen(InkEngine.defaults(.highlighter, color: RGBA8(red: 255, green: 220, blue: 0, alpha: 255))), .eraser(CanvasEraser(.stroke, diameter: 40))] {
            let reporter = RecordingReporter()
            let (runtime, page, canvas) = try livePage(reporter, layers: [], tool: .pen(testPen))
            defer { _ = runtime.retireAll() }
            runtime.restoreInk(
                on: page, Ink(strokes: [InkStroke.drawn(testPen, through: stride(from: 100.0, through: 300, by: 10).map { CGPoint(x: $0, y: 300) })]), seq: InkSeq(2)
            )
            _ = runtime.setTemporaryTool(tool)
            commitStroke(on: canvas)
            #expect(runtime.setTemporaryTool(nil))
            if case .eraser = tool {
                #expect(canvas.ink.strokes.isEmpty)
            } else {
                #expect(canvas.ink.strokes.last?.pen.kind.isHighlighter == true)
            }
            commitStroke(on: canvas, from: CGPoint(x: 100, y: 500), to: CGPoint(x: 300, y: 500))
            #expect(canvas.ink.strokes.last?.pen == testPen)
        }
    }

    // MARK: False openings

    /// How often a tip held still would open over writing that means nothing
    /// by it. The repository has no person's writing with its times, so this
    /// is the made-up hands', as each writes and slowed down until one
    /// resembles a hold. It prints what it finds; what a real hand does as it
    /// thinks, with its tip on the paper, no made-up one can say.
    @Test("Made-up handwriting never holds the tip still, even written at half its speed")
    func falseOpenings() {
        let lines = ["the ratio test converges when the limit is less than one", "i think it is in the lipid bilayer. it is thin", "ask about the lab report, then finish it."]
        var most: [Double: (openings: Int, strokes: Int)] = [:]
        var longest = 0.0
        for hand in HandwrittenSamples.Hand.all {
            for seed in 1...20 {
                let ink = HandwrittenSamples.page(lines, by: hand, seed: UInt64(seed))
                for slower in [1.0, 2, 4, 8, 16] {
                    for stroke in ink.strokes {
                        guard let first = stroke.samples.first else { continue }
                        var hold = TipHold(at: first.point, now: 0)
                        // Kept in tenths of a millisecond from the first.
                        var still = 0.0
                        // At the page's own size, where a tip has the furthest
                        // to go: any zoom in only moves it sooner.
                        for sample in stroke.samples {
                            hold.moved(to: sample.point)
                            if hold.hasMoved { break }
                            still = Double(sample.t) / 10_000
                        }
                        let rested = still * slower
                        if slower == 1 { longest = max(longest, rested) }
                        most[slower, default: (0, 0)].strokes += 1
                        if rested >= TipHold.time { most[slower, default: (0, 0)].openings += 1 }
                    }
                }
            }
        }
        for (slower, count) in most.sorted(by: { $0.key < $1.key }) {
            print("TIPHOLD written \(slower)x slower: \(count.openings) of \(count.strokes) strokes would open the wheel")
        }
        print("TIPHOLD the longest a tip stayed within \(TipHold.drift) points as written: \(longest) s of the \(TipHold.time) it takes")
        #expect(most[1]?.openings == 0 && most[2]?.openings == 0)
    }
}
