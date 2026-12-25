import CoreGraphics
import TNCore
import TNModel

/// Paint bucket's taps on a page, in the order they were made. The place a
/// tap fills is found off the main thread, from the ink as it is when the one
/// before it has landed, and it lands once the tap is made and nothing else
/// is under way on the page.
///
/// A place is looked for from the moment the Pencil comes down, so on most
/// pages the color is there as it lifts.
@MainActor
final class BucketTaps {
    struct Tap: Sendable, Equatable {
        let point: CGPoint
        let color: RGBA8
    }

    /// The page as a tap is answered for it.
    struct Page: Sendable {
        let ink: Ink
        /// What of its other plies is in sight.
        var beside = Ink()
        /// When its raised layers were, lowest first.
        let times: [Int64]
        /// Screen points a page point.
        let zoom: Double
    }

    struct Found: Sendable {
        let answer: FillAnswer
        /// The times the answer's stretch of the order counts among.
        let times: [Int64]
    }

    private struct Pending {
        let tap: Tap
        /// False while the Pencil is down and may yet draw this out into no
        /// tap.
        var isMade = false
        var found: Found?
    }

    /// What a tap at a point is answered from.
    private let page: (CGPoint) -> Page
    /// Whether the page can take a change now.
    private let mayLand: () -> Bool
    private let land: (Tap, Found) -> Void
    /// The last of them is over, landed or not.
    private let ended: () -> Void
    private var pending: [Pending] = []
    private var isLooking = false
    /// Changed when the only tap is dropped, so an answer still on its way
    /// finds none of its own.
    private var round = 0

    init(page: @escaping (CGPoint) -> Page, mayLand: @escaping () -> Bool, land: @escaping (Tap, Found) -> Void, ended: @escaping () -> Void) {
        self.page = page
        self.mayLand = mayLand
        self.land = land
        self.ended = ended
    }

    var isEmpty: Bool { pending.isEmpty }

    /// Something came down at `tap`'s point.
    func press(_ tap: Tap) {
        pending.append(Pending(tap: tap))
        look()
    }

    /// The last press was a tap.
    func lift() {
        guard !pending.isEmpty else { return }
        pending[pending.count - 1].isMade = true
    }

    /// The last press was none.
    func drop() {
        guard let last = pending.last, !last.isMade else { return }
        pending.removeLast()
        if pending.isEmpty { round += 1; isLooking = false }
    }

    /// Lands what can be landed. Called whenever the page may take a change
    /// again.
    func proceed() {
        while let first = pending.first, first.isMade, let found = first.found, mayLand() {
            pending.removeFirst()
            land(first.tap, found)
            if pending.isEmpty { ended() }
        }
        look()
    }

    /// Finds the place of the first tap: the ones after it are for the ink as
    /// that one leaves it.
    private func look() {
        guard !isLooking, let first = pending.first, first.found == nil else { return }
        isLooking = true
        let tap = first.tap, page = page(tap.point), round = round
        Task { [weak self] in
            let answer = await Self.answer(tap, on: page)
            guard let self, self.round == round, !pending.isEmpty else { return }
            isLooking = false
            pending[0].found = Found(answer: answer, times: page.times)
            proceed()
        }
    }

    @concurrent
    private nonisolated static func answer(_ tap: Tap, on page: Page) async -> FillAnswer {
        let started = ContinuousClock.now
        let answer = page.ink.fillArea(at: tap.point, zoom: page.zoom, among: page.times, beside: page.beside)
        TNLog.event(.canvas, "a place to fill was looked for among \(page.ink.strokes.count) strokes in \(ContinuousClock.now - started)")
        return answer
    }
}
