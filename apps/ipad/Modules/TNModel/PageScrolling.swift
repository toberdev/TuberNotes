/// How the pages of a notebook scroll, for the whole app: which way, and
/// whether they turn one at a time or run on as one strip. Held by
/// `Workspace` as a preference of its own, under `tn.scrolling`, and told
/// to the runtime with the rest of the environment.
///
/// Four layouts, every one with the same window, cache, jumps and pull to
/// add (`Docs/Contract.md`, *Navigation and the window*):
///
/// - Horizontal, one at a time: the built-in, and every build before this
///   one. Each page has a slot a viewport wide and the pages snap to them.
/// - Vertical, one at a time: the same slots, a viewport tall, stacked.
/// - Horizontal or vertical, continuous: the pages run on as one strip,
///   with a gap between them, fitted across it, and scroll freely; a zoom
///   zooms the whole strip, so a page zoomed in pans on into the next.
package struct PageScrolling: Codable, Hashable, Sendable {
    package enum Direction: String, Codable, CaseIterable, Sendable {
        case horizontal
        case vertical
    }

    package enum Turning: String, Codable, CaseIterable, Sendable {
        /// A page at a time, snapping to it.
        case onePage
        /// One strip, scrolled freely.
        case continuous
    }

    package var direction: Direction
    package var turning: Turning
    private var edgeStop: Bool?
    private var extraEndRoom: Bool?
    private var pullToAdd: Bool?

    package var stopsAtEdge: Bool {
        get { edgeStop ?? true }
        set { edgeStop = newValue ? nil : false }
    }

    package var hasRoomPastEnd: Bool {
        get { extraEndRoom ?? true }
        set { extraEndRoom = newValue ? nil : false }
    }

    /// Whether a pull past the last page adds one after it, and one past the
    /// first adds one before it.
    package var pullsToAddPage: Bool {
        get { pullToAdd ?? true }
        set { pullToAdd = newValue ? nil : false }
    }

    package init(direction: Direction, turning: Turning, stopsAtEdge: Bool = true, hasRoomPastEnd: Bool = true, pullsToAddPage: Bool = true) {
        self.direction = direction
        self.turning = turning
        self.edgeStop = stopsAtEdge ? nil : false
        self.extraEndRoom = hasRoomPastEnd ? nil : false
        self.pullToAdd = pullsToAddPage ? nil : false
    }

    /// Today's: horizontal, a page at a time.
    package static let builtIn = PageScrolling(direction: .horizontal, turning: .onePage)

    /// How boards lie, whatever the setting is: one on the screen, the next
    /// beside it, with no end to pull past and no room past one.
    package static let boards = PageScrolling(direction: .horizontal, turning: .onePage, hasRoomPastEnd: false, pullsToAddPage: false)

    package static let allCases: [PageScrolling] = Direction.allCases.flatMap { direction in
        Turning.allCases.map { PageScrolling(direction: direction, turning: $0) }
    }

    package var isContinuous: Bool { turning == .continuous }
    package var isVertical: Bool { direction == .vertical }
}
