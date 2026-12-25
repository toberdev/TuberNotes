import SwiftUI
import UniformTypeIdentifiers

/// Things of a list carried over the others, one or several: which, and their
/// place among the rest if they were let go now. The list stands in that order
/// meanwhile, so what is seen is what a lift makes of it. It is nil while they
/// are held anywhere else, so a drag that ends there, or is called off, leaves
/// nothing behind.
///
/// Those of another list are not among these. `guests` hold their places, and
/// come in as copies.
struct Carry<Item: Identifiable & Equatable>: Equatable {
    let ids: [Item.ID]
    let guests: [Item]
    /// How many of those that are not carried come before them.
    var place: Int

    /// `held` in the hand, of `carried`, over where they stand in `all`.
    init(_ carried: [Item.ID], by held: Item.ID, among all: [Item]) {
        ids = carried
        guests = []
        place = all.prefix { $0.id != held }.count { !carried.contains($0.id) }
    }

    init(guests: [Item], at place: Int) {
        ids = guests.map(\.id)
        self.guests = guests
        self.place = place
    }

    /// `all` as they would be.
    func arranged(_ all: [Item]) -> [Item] {
        var rest = all.filter { !ids.contains($0.id) }
        rest.insert(contentsOf: all.filter { ids.contains($0.id) } + guests, at: min(place, rest.count))
        return rest
    }

    /// What they would come before, or nil at the end.
    func next(in all: [Item]) -> Item.ID? {
        all.filter { !ids.contains($0.id) }.dropFirst(place).first?.id
    }

    /// Their place once the finger is over the one at `target` of the arranged
    /// ones: they take that one's.
    func over(_ target: Int?) -> Carry {
        guard let target, target < place || target >= place + ids.count else { return self }
        var next = self
        next.place = target < place ? target : target - ids.count + 1
        return next
    }
}

/// How far a list is scrolled, how far it goes, and how much of it is seen, the
/// way it goes on.
struct CarrySeen: Equatable {
    var axis = Axis.vertical
    var offset: CGFloat = 0, most: CGFloat = 0, length: CGFloat = 0

    init() {}
    init(_ scroll: ScrollGeometry, along axis: Axis = .vertical) {
        self.axis = axis
        offset = axis == .vertical ? scroll.contentOffset.y : scroll.contentOffset.x
        length = axis == .vertical ? scroll.containerSize.height : scroll.containerSize.width
        most = max(0, (axis == .vertical ? scroll.contentSize.height : scroll.contentSize.width) - length)
    }
}

/// What the frames of a list's cells are measured in.
private let carrySpace = "carried"

/// Where the things in a list lie, for a drag over them to be told from: each
/// one's frame among the others, and where they begin in what is seen. A class,
/// so that a scroll or one moving to its new place draws nothing again.
@MainActor
final class CarryFrames<ID: Hashable> {
    typealias Seen = CarrySeen
    nonisolated static var space: String { carrySpace }

    var cells: [ID: CGRect] = [:]
    /// Where the list begins, in the scroll view.
    var origin = CGPoint.zero
    var seen = Seen()
    /// The one a `CarryList` has in the hand. Set at the lift and never
    /// cleared: a drag says so only when it comes over the list.
    var held: ID?
    /// Where the finger was last, in the scroll view.
    var finger: CGPoint?
    /// Until when the cells are on their way to where they go. One of them
    /// passing under the finger is not the finger going over it.
    var settled = ContinuousClock.now

    /// The one under the finger, or nil between two of them. Past the last one
    /// it is the end.
    func target<Item: Identifiable>(among all: [Item]) -> Int? where Item.ID == ID {
        guard let finger else { return nil }
        let point = CGPoint(x: finger.x - origin.x, y: finger.y - origin.y)
        if let over = all.firstIndex(where: { cells[$0.id]?.contains(point) == true }) { return over }
        guard let last = all.last, let frame = cells[last.id] else { return nil }
        return point.y > frame.maxY || (point.y > frame.minY && point.x > frame.maxX) ? all.count - 1 : nil
    }

    /// How fast the list goes by, in points a second, while the finger is by
    /// either end of what is seen: faster the nearer it is, and on is more than
    /// nothing.
    var speed: CGFloat {
        guard let finger, seen.length > 0 else { return 0 }
        return Self.speed(at: seen.axis == .vertical ? finger.y : finger.x, of: seen.length)
    }

    static func speed(at place: CGFloat, of length: CGFloat) -> CGFloat {
        let edge = min(72, length / 4)
        let into = place < edge ? (place - edge) / edge : max(0, (place - (length - edge)) / edge)
        return max(-1, min(1, into)) * 900
    }
}

/// The place of what is in the hand: dashed and washed in the accent, as the
/// slot a toolbar will land in is. As large as its cell where it is not said.
struct CarrySlot: View {
    var width: CGFloat?
    var height: CGFloat?
    let radius: CGFloat

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(theme.slotTarget)
            .overlay { shape.strokeBorder(theme.slotLine, style: StrokeStyle(lineWidth: Macaron.dashLine, dash: Macaron.dash)) }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

extension View {
    /// One of the list, which shows its slot while it is in the hand over the
    /// rest.
    func slot(_ slot: CarrySlot, isShown: Bool) -> some View {
        opacity(isShown ? 0 : 1).overlay(alignment: .top) { if isShown { slot.transition(.opacity) } }
    }

    /// Where one of the list lies, for a drag over it.
    func lies<ID>(as id: ID, in frames: CarryFrames<ID>) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .named(carrySpace)) } action: { frames.cells[id] = $0 }
    }

    /// What scrolls in a `CarryList`, inside its padding.
    func carries<ID>(_ frames: CarryFrames<ID>) -> some View {
        coordinateSpace(.named(carrySpace))
            .onGeometryChange(for: CGPoint.self) { $0.frame(in: .scrollView).origin } action: { frames.origin = $0 }
    }
}

/// A scroll view whose things can be carried to another place in it: the others
/// make room where the finger is, and the list goes by while it is held at
/// either end.
struct CarryList<Item: Identifiable & Equatable>: ViewModifier {
    let type: UTType
    var axis = Axis.vertical
    var isEnabled = true
    /// The list as it is, whatever is carried over it.
    let items: () -> [Item]
    let frames: CarryFrames<Item.ID>
    @Binding var carry: Carry<Item>?
    /// Puts them where they were let go.
    let move: @MainActor (Carry<Item>) async -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    @State private var isOver = false

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: CarrySeen.self) { [axis] in CarrySeen($0, along: axis) } action: { frames.seen = $1 }
            .onDrop(of: isEnabled ? [type] : [], delegate: CarryDrop(over: over, letGo: letGo))
            // A finger that rests is told of no more, and the list goes by
            // under it.
            .task(id: isOver) {
                var last = ContinuousClock.now
                while isOver, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(8))
                    guard !Task.isCancelled else { return }
                    let now = ContinuousClock.now, seconds = (now - last) / .seconds(1)
                    last = now
                    scroll(by: frames.speed * seconds)
                    follow()
                }
            }
    }

    /// The finger is at `point` with something, or has taken it off the list,
    /// which then stands as it did.
    private func over(_ point: CGPoint?) {
        frames.finger = point
        isOver = point != nil && frames.held != nil
        if isOver { follow() } else if carry != nil { settle { carry = nil } }
    }

    /// Makes room where the finger is.
    private func follow() {
        guard let held = frames.held, frames.finger != nil, frames.settled <= .now else { return }
        let all = items()
        guard all.contains(where: { $0.id == held }) else { return }
        let now = carry ?? Carry([held], by: held, among: all)
        let next = now.over(frames.target(among: now.arranged(all)))
        guard next != carry else { return }
        if next != now { frames.settled = .now + .milliseconds(250) }
        settle { carry = next }
    }

    private func scroll(by distance: CGFloat) {
        let to = max(0, min(frames.seen.most, frames.seen.offset + distance))
        guard distance != 0, to != frames.seen.offset else { return }
        if axis == .vertical { position.scrollTo(y: to) } else { position.scrollTo(x: to) }
    }

    private func letGo() -> Bool {
        // At once, and not with the next update: the finger is followed until
        // then, and would take it up again.
        frames.finger = nil
        isOver = false
        guard let landed = carry else { return false }
        Task {
            await move(landed)
            // The list is in its new order by now, so nothing goes back first.
            if carry == landed { settle { carry = nil } }
        }
        return true
    }

    private func settle(_ change: () -> Void) {
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion), change)
    }
}

/// Follows a drag over all of a list, so that there is a place for what is
/// carried wherever the finger is, and lets one go only here.
struct CarryDrop: DropDelegate {
    /// Where the finger is, or nil once it has gone.
    let over: (CGPoint?) -> Void
    /// Whether it would be copied here, from somewhere else.
    var isCopy: () -> Bool = { false }
    let letGo: () -> Bool

    func dropEntered(info: DropInfo) { over(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        over(info.location)
        return DropProposal(operation: isCopy() ? .copy : .move)
    }
    func dropExited(info: DropInfo) { over(nil) }
    func performDrop(info: DropInfo) -> Bool { letGo() }
}
