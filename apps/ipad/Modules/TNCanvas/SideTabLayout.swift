import CoreGraphics
import TNModel

/// Where a notebook's side tabs stand beside the page, as a value, so it is
/// tested without a canvas (`Docs/Contract.md`, *Side tabs lie under the
/// page's edge*).
struct SideTabLayout: Equatable {
    /// A tab with its name across it, or, where there is little room, a narrow
    /// one with its name running down it.
    enum Style { case wide, narrow }

    /// The space there is: the page's right edge, the furthest right a tab may
    /// reach, and the top and the foot of the column.
    struct Room: Equatable {
        let edge: CGFloat
        let limit: CGFloat
        let top: CGFloat
        let foot: CGFloat
        /// Pages run on past the edge, so the tabs stand over them, at the
        /// limit.
        var isOver = false
    }

    /// How much of a tab is under the page, so its square end never shows.
    static let tuck: CGFloat = 14
    static let gap: CGFloat = 6
    /// Past the name at either end of it.
    static let padding: CGFloat = 14
    /// How much further out the one the reader is in reaches.
    static let lead: CGFloat = 10
    static let narrowLead: CGFloat = 5
    static let leastWide: CGFloat = 76
    static let mostWide: CGFloat = 132
    static let leastLong: CGFloat = 52
    static let mostLong: CGFloat = 140
    /// The least a finger is given, whatever is drawn.
    static let touch: CGFloat = 44

    let style: Style
    let room: Room
    /// How much of each is under the page: none of one that stands over it.
    var tuck: CGFloat { room.isOver ? 0 : Self.tuck }
    /// Each tab where it stands before any scrolling, `tuck` of it under the
    /// page.
    let frames: [CGRect]
    /// The height of all of them.
    let length: CGFloat

    /// `names`: how wide each name is on one line, and how tall a line is.
    init(names: [CGFloat], line: CGFloat, current: Int?, room: Room) {
        self.room = room
        let across = room.limit - room.edge
        let isWide = !room.isOver && across >= Self.leastWide + Self.lead
        style = isWide ? .wide : .narrow
        let height = max(Self.touch, (line + 16).rounded(.up))
        // As wide as the longest name, so they are one column.
        let width = min(max((names.max() ?? 0).rounded(.up) + 2 * Self.padding, Self.leastWide), Self.mostWide, across - Self.lead)
        let thin = max(0, across - Self.narrowLead - 4)
        var frames: [CGRect] = [], y: CGFloat = 0
        for (index, name) in names.enumerated() {
            let out = isWide ? width + (index == current ? Self.lead : 0) : thin + (index == current ? Self.narrowLead : 0)
            let tall = isWide ? height : min(max(name.rounded(.up) + 2 * Self.padding, Self.leastLong), Self.mostLong)
            frames.append(
                room.isOver ? CGRect(x: room.limit - 4 - out, y: y, width: out, height: tall)
                    : CGRect(x: room.edge - Self.tuck, y: y, width: out + Self.tuck, height: tall)
            )
            y += tall + Self.gap
        }
        self.frames = frames
        length = max(0, y - Self.gap)
    }

    /// The most the column scrolls.
    var overflow: CGFloat { max(0, length - max(0, room.foot - room.top)) }

    /// The tab at `index` on the canvas, scrolled to `offset`.
    func frame(at index: Int, scrolledTo offset: CGFloat) -> CGRect {
        frames[index].offsetBy(dx: 0, dy: room.top - offset)
    }

    /// `offset` moved as little as shows the tab at `index` whole, with some of
    /// the next one past it.
    func offset(showing index: Int, from offset: CGFloat) -> CGFloat {
        guard frames.indices.contains(index) else { return min(max(offset, 0), overflow) }
        let tab = frames[index], visible = room.foot - room.top, margin = Self.touch / 2
        let least = tab.maxY + margin - visible, most = tab.minY - margin
        return min(max(min(max(offset, least), max(least, most)), 0), overflow)
    }

    /// The tab a finger at `point` is on: the one it touches, or the nearest
    /// its fingertip reaches, over the page's edge too.
    func tab(at point: CGPoint, scrolledTo offset: CGFloat, byFinger: Bool) -> Int? {
        let isInColumn = point.y >= room.top - Self.gap && point.y <= max(room.foot, room.top) + Self.gap
        guard isInColumn else { return nil }
        let hits = frames.indices.compactMap { index -> (Int, CGFloat)? in
            var shown = frame(at: index, scrolledTo: offset)
            // What is under the page is not there to be touched.
            shown.origin.x += tuck
            shown.size.width -= tuck
            guard byFinger else { return shown.contains(point) ? (index, 0) : nil }
            let more = max(0, Self.touch - shown.width)
            let reach = CGRect(x: shown.minX - more, y: shown.minY - Self.gap / 2, width: shown.width + more + 4, height: shown.height + Self.gap)
            return reach.contains(point) ? (index, abs(point.y - shown.midY)) : nil
        }
        return hits.min { $0.1 < $1.1 }?.0
    }
}
