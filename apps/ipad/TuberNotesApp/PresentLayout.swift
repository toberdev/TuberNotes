import CoreGraphics
import TNModel

/// Where presenting stands round the page (`Docs/Contract.md`, *Presenting
/// leaves the page the most of the screen*): beside it where the window is
/// wide, and in a bar at its foot everywhere else. Stop is in both.
struct PresentLayout: Equatable {
    enum Controls: Equatable {
        /// A column beside the page.
        case side
        /// One line at the foot of the page.
        case bar
    }

    let controls: Controls
    /// How tall My notes are under the page, or nil while they are not there.
    let notes: CGFloat?
    /// They can be: they have room, and the audience does not see them.
    let canShowNotes: Bool

    static let side: CGFloat = 320
    /// The least height the column is whole in.
    static let leastSide: CGFloat = 640
    /// As wide as Elements needs to stand beside a page.
    static let leastWide: CGFloat = 900
    /// Under this the page has too little left above My notes.
    static let leastTall: CGFloat = 560

    /// `room` is what the pages sidebar and a docked Ask pane leave of the
    /// canvas, `isShared` whether another panel floats over the page, which
    /// the column gives way to as every panel does, and `isWriting` whether the
    /// zoom window is out at its foot.
    init(room: CGSize, mode: PresentMode, wantsNotes: Bool?, isShared: Bool, isWriting: Bool) {
        let isWide = room.width >= Self.leastWide && room.height >= Self.leastSide && room.width > room.height
        controls = isWide && !isShared && !isWriting ? .side : .bar
        canShowNotes = mode != .everything && room.height >= Self.leastTall && !isWriting && !isShared
        // Folded away in a narrow window until they are asked for: the page
        // is small enough there.
        let isWanted = wantsNotes ?? (room.width >= 600)
        guard canShowNotes, isWanted else {
            notes = nil
            return
        }
        notes = (room.height * (controls == .side ? 0.24 : 0.17)).rounded().clamped(to: 128...260)
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}
