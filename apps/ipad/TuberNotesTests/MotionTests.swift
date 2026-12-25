import Testing
import TNCore

/// What `Docs/Design/Feel.md` says of its timings, held on `Motion`, the one
/// place the app's kit and the canvas both read them from: size sets the
/// time, leaving is quicker than coming, and only the tabs' glass bubble
/// bounces.
@Suite("Motion: Feel.md's timings, kept once")
struct MotionTests {
    static let springs: [Motion.Spring] = [
        Motion.control, Motion.settle, Motion.arrive, Motion.leave, Motion.pane, Motion.flight, Motion.land, Motion.thumb, Motion.thumbLead,
    ]

    /// The flight was the longest move until it was "still a little slow"
    /// at 0.4 (the maintainer, 2026-12-20); it is quicker than the pane now,
    /// and nothing takes longer than 0.4.
    @Test("Nothing takes longer than 0.4 s, a notebook's flight is quicker than that, and the pane's stays between 0.35 and 0.45 s")
    func nothingTakesLong() {
        for spring in Self.springs { #expect(spring.duration <= 0.4) }
        #expect(Motion.flight.duration < 0.4)
        #expect(Motion.arrive.duration < Motion.flight.duration)
        #expect((0.8..<1).contains(Motion.fadeScale))
        #expect(Motion.press < Motion.control.duration)
        #expect(Motion.control.duration < Motion.arrive.duration)
        #expect(Motion.arrive.duration < Motion.pane.duration)
        #expect((0.35...0.45).contains(Motion.pane.duration))
    }

    @Test("Things leave quicker than they came, and a press comes back slower than it went down")
    func leavingIsQuicker() {
        #expect(Motion.leave.duration < Motion.arrive.duration)
        #expect(Motion.fadeOut < Motion.fadeIn)
        #expect(Motion.press < Motion.settle.duration)
    }

    @Test("Every spring comes straight to rest, a throw's landing too, but the tabs' bubble, and none could bounce past 0.15")
    func nothingBounces() {
        for spring in Self.springs where spring != Motion.thumb { #expect(spring.bounce == 0) }
        #expect(Motion.land.duration < Motion.pane.duration)
        #expect(Motion.mostBounce == 0.15)
    }

    @Test("The tabs' bubble is slower than a control's own state, quicker than a pane, and swings a little")
    func theBubbleSwings() {
        #expect(Motion.thumb.duration > Motion.control.duration)
        #expect(Motion.thumb.duration < Motion.pane.duration)
        #expect(Motion.thumb.bounce > 0 && Motion.thumb.bounce <= Motion.mostBounce)
    }

    @Test("Reduce Motion's cross-fade is 0.2 s")
    func reduceMotionCrossFades() {
        #expect(Motion.reduced == 0.2)
    }
}
