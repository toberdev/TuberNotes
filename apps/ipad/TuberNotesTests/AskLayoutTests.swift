import SwiftUI
import Testing
@testable import TuberNotes

/// Where the Ask pane stands: docked beside the page, floating in the room
/// clear of the chrome and above the keyboard, and past the trailing edge
/// while it is closed.
@Suite("Ask: where the pane stands")
@MainActor
struct AskLayoutTests {
    /// An 11-inch iPad in landscape, its chrome's foot 56 points down, the
    /// home indicator 20 up from the bottom.
    private let size = CGSize(width: 1210, height: 834)
    private let clear = EdgeInsets(top: 64, leading: 16, bottom: 36, trailing: 16)

    @Test("It docks only where the page keeps 800 points beside it: landscape, never portrait")
    func docking() {
        #expect(AskLayout.canDock(in: 1210))
        #expect(AskLayout.canDock(in: 1366))
        #expect(!AskLayout.canDock(in: 834))
        #expect(!AskLayout.canDock(in: 1024))
    }

    @Test("Docked, it is the trailing column the whole height; closed, it waits past the edge in the shape it opens to")
    func dockedAndClosed() {
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        let docked = layout.rect(for: .docked, opening: .docked, spot: .bottomTrailing, dragged: .zero)
        #expect(docked == CGRect(x: 1210 - AskLayout.dockedWidth, y: 0, width: AskLayout.dockedWidth, height: 834))
        let closedDocked = layout.rect(for: .closed, opening: .docked, spot: .bottomTrailing, dragged: .zero)
        #expect(closedDocked.minX > size.width && closedDocked.size == docked.size)
        let floating = layout.rect(for: .floating, opening: .floating, spot: .bottomTrailing, dragged: .zero)
        let closedFloating = layout.rect(for: .closed, opening: .floating, spot: .bottomTrailing, dragged: .zero)
        #expect(closedFloating.minX > size.width && closedFloating.size == floating.size && closedFloating.minY == floating.minY)
    }

    @Test("Dragged more than half its width from the trailing edge, the card opens and closes where it stands")
    func farFromTheEdgeItOpensInPlace() {
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        // Against the edge, and a little way off it: it slides.
        #expect(!layout.opensInPlace(opening: .floating, spot: .bottomTrailing))
        let near = layout.spot(for: layout.floating(at: .bottomTrailing).offsetBy(dx: -AskLayout.slideReach + 10, dy: 0))
        #expect(!layout.opensInPlace(opening: .floating, spot: near))
        // Past half its width, and across at the leading edge: in place, and
        // closed it is where it stood.
        let far = layout.spot(for: layout.floating(at: .bottomTrailing).offsetBy(dx: -AskLayout.slideReach - 10, dy: 0))
        #expect(layout.opensInPlace(opening: .floating, spot: far))
        #expect(layout.opensInPlace(opening: .floating, spot: .topLeading))
        let open = layout.rect(for: .floating, opening: .floating, spot: .topLeading, dragged: .zero)
        #expect(layout.rect(for: .closed, opening: .floating, spot: .topLeading, dragged: .zero) == open)
        // Docked, it always comes in from the edge.
        #expect(!layout.opensInPlace(opening: .docked, spot: .topLeading))
    }

    @Test("Floating, its spot's corners are the room's corners, clear of the chrome and the home indicator")
    func floatingCorners() {
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        let topLeading = layout.floating(at: .topLeading)
        #expect(topLeading.origin == CGPoint(x: 16, y: 64))
        #expect(topLeading.size == CGSize(width: AskLayout.floatingWidth, height: AskLayout.floatingHeight))
        let bottomTrailing = layout.floating(at: .bottomTrailing)
        #expect(bottomTrailing.maxX == 1210 - 16 && bottomTrailing.maxY == 834 - 36)
    }

    @Test("Above the keyboard it rises, and is as tall as the room left")
    func aboveTheKeyboard() {
        let keyboard: CGFloat = 400
        let layout = AskLayout(size: size, clear: clear, keyboard: keyboard)
        let pane = layout.floating(at: .bottomTrailing)
        #expect(pane.maxY == 834 - keyboard - MacaronGlass.margin)
        #expect(pane.minY == 64)
        #expect(pane.height < AskLayout.floatingHeight)
        // A pane at the top stays there.
        #expect(layout.floating(at: .topLeading).minY == 64)
    }

    @Test("Let go anywhere, it settles at the nearest spot inside its room")
    func settling() {
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        let middle = UnitPoint(x: 0.25, y: 0.5)
        let spot = layout.spot(for: layout.floating(at: middle))
        #expect(abs(spot.x - middle.x) < 1e-9 && abs(spot.y - middle.y) < 1e-9)
        // Thrown past the top-leading corner, it stops in it.
        let thrown = layout.floating(at: .topLeading).offsetBy(dx: -500, dy: -500)
        #expect(layout.spot(for: thrown) == .topLeading)
        // Thrown past the bottom-trailing corner, it stops in that one.
        let far = layout.floating(at: .bottomTrailing).offsetBy(dx: 500, dy: 500)
        #expect(layout.spot(for: far) == .bottomTrailing)
    }

    // MARK: - Docking by a drag

    /// A drag of the floating card as a finger makes it: where the finger is
    /// at each moment, in seconds and points from where it went down. The
    /// velocity at release is the last 50 milliseconds' average, as a drag
    /// gesture measures it.
    private struct Drag {
        let name: String
        let from: UnitPoint
        let samples: [(t: Double, x: Double, y: Double)]

        var translation: CGSize { CGSize(width: samples.last!.x, height: samples.last!.y) }
        var velocity: CGSize {
            let end = samples.last!
            let start = samples.last { end.t - $0.t >= 0.05 } ?? samples.first!
            let dt = end.t - start.t
            return CGSize(width: (end.x - start.x) / dt, height: (end.y - start.y) / dt)
        }

        /// From rest at the origin to `dx, dy` over `duration` seconds at an
        /// even speed, sampled every 1/120 s.
        static func even(_ name: String, from: UnitPoint = UnitPoint(x: 1, y: 0.5), dx: Double, dy: Double = 0, over duration: Double) -> Drag {
            let steps = max(2, Int((duration * 120).rounded()))
            let samples = (0...steps).map { i -> (t: Double, x: Double, y: Double) in
                let f = Double(i) / Double(steps)
                return (f * duration, f * dx, f * dy)
            }
            return Drag(name: name, from: from, samples: samples)
        }
    }

    private func outcome(_ drag: Drag) -> (docks: Bool, previewed: Bool) {
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        let card = layout.floating(at: drag.from).offsetBy(dx: drag.translation.width, dy: drag.translation.height)
        return (layout.docks(card, velocity: drag.velocity), layout.reachesDock(card))
    }

    @Test("A drag or a flick toward the dock only moves the card: the maintainer's nudge, a brisk flick, a fast one")
    func anOrdinaryDragKeepsItFloating() {
        let drags: [Drag] = [
            // The nudge that docked it on the iPad: 58 points in about a third of a second.
            .even("a nudge, 170 pt/s", dx: 58, over: 0.34),
            .even("a slow drag halfway off the edge, 100 points past it", dx: 116, over: 0.8),
            .even("a brisk flick, 1200 pt/s", dx: 60, over: 0.05),
            .even("a fast flick, 2000 pt/s", dx: 80, over: 0.04),
            .even("a hard fling, as much down as across", dx: 110, dy: 100, over: 0.04),
            .even("a hard fling from the far side", from: UnitPoint(x: 0, y: 0.5), dx: 120, over: 0.04),
        ]
        for drag in drags {
            let result = outcome(drag)
            #expect(!result.docks, "\(drag.name) docked, at \(drag.velocity.width) pt/s")
            #expect(!result.previewed, "\(drag.name) showed the dock")
        }
    }

    @Test("It docks when carried two fifths of its width past the edge, with the dock shown first, or flung at it hard")
    func aDeliberateDragDocks() {
        // 152 points carries 136 of it, two fifths, past the edge.
        let carried = Drag.even("carried far into the dock, slowly", dx: 156, over: 1.2)
        #expect(outcome(carried) == (true, true))
        #expect(abs(carried.velocity.width) < 200)

        let fling = Drag.even("a hard fling, 3000 pt/s", dx: 120, over: 0.04)
        #expect(fling.velocity.width >= AskLayout.dockFling)
        #expect(outcome(fling) == (true, false), "a fling docks from where it is let go, without the dock shown")
    }

    @Test("The thresholds: two fifths of the card past the edge, and 2500 points a second")
    func theThresholds() {
        #expect(AskLayout.dockReach == 0.4)
        #expect(AskLayout.dockFling == 2500)
        let layout = AskLayout(size: size, clear: clear, keyboard: 0)
        let edge = layout.floating(at: UnitPoint(x: 1, y: 0.5))
        let reach = AskLayout.floatingWidth * AskLayout.dockReach
        let justShort = edge.offsetBy(dx: size.width - edge.maxX + reach - 1, dy: 0)
        let justThere = edge.offsetBy(dx: size.width - edge.maxX + reach, dy: 0)
        #expect(!layout.reachesDock(justShort))
        #expect(layout.reachesDock(justThere))
        #expect(!layout.docks(edge, velocity: CGSize(width: AskLayout.dockFling - 1, height: 0)))
        #expect(layout.docks(edge, velocity: CGSize(width: AskLayout.dockFling, height: 0)))
    }
}
