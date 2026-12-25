import SwiftUI
import TNCore
import TNLibrary
import TNModel
import UIKit

/// Where the folders' cards are, and the names in them, found through the view
/// behind each at the moment it is wanted, so no card measures itself while the
/// listing scrolls.
///
/// View state, the library's, and nothing durable. Not observed: everything
/// here is read as a flight begins, and changing it must not redraw anything.
@MainActor
final class FolderFlight {
    private struct Key: Hashable {
        let listing: LibraryPlace
        let folder: String
    }

    private struct WeakView { weak var view: UIView? }

    private struct CardView {
        weak var view: UIView?
        var radius: CGFloat
        var look: Look
    }

    /// The card again, for the listing to carry.
    struct Look {
        var fill: Color
        /// Whether it has a line round it, as a card has and a row has not.
        var hasEdge: Bool
        var picture: AnyView
    }

    /// How far down a listing is and how far it goes. A class, so that a
    /// scroll draws nothing again.
    final class Reach { var offset: CGFloat = 0, most: CGFloat = 0 }

    /// The listings' part of the window.
    private weak var stage: UIView?
    private var cards: [Key: CardView] = [:]
    private var names: [Key: WeakView] = [:]
    private var titles: [LibraryPlace: CGSize] = [:]
    private var reaches: [LibraryPlace: Reach] = [:]
    /// What was being looked for in the listing just left, which it goes on
    /// showing until it is out of sight: the folder tapped was found by it.
    var searched: (place: LibraryPlace, text: String)?

    func setStage(_ view: UIView) { stage = view }
    func setCard(_ view: UIView, of folder: String, in listing: LibraryPlace, radius: CGFloat, look: Look) {
        cards[Key(listing: listing, folder: folder)] = CardView(view: view, radius: radius, look: look)
    }
    func setName(_ view: UIView, of folder: String, in listing: LibraryPlace) { names[Key(listing: listing, folder: folder)] = WeakView(view: view) }
    func setTitle(_ size: CGSize, of listing: LibraryPlace) { titles[listing] = size }
    func setReach(_ reach: Reach, of listing: LibraryPlace) { reaches[listing] = reach }

    func look(of card: FolderStack.Card) -> Look? { cards[Key(listing: card.listing, folder: card.folder)]?.look }

    /// Lets go of what is known of the listings that are up no more.
    func keep(_ listings: Set<LibraryPlace>) {
        cards = cards.filter { listings.contains($0.key.listing) && $0.value.view != nil }
        names = names.filter { listings.contains($0.key.listing) && $0.value.view != nil }
        reaches = reaches.filter { listings.contains($0.key) }
        titles = titles.filter { listings.contains($0.key) }
    }

    /// How the listing of `place` goes over the one of `from`: out of the card
    /// that leads there and back into it, when that is in sight.
    func way(of place: LibraryPlace, from: LibraryPlace) -> FolderStack.Way {
        guard place.isInside(from) else { return .fade }
        guard let card = card(for: place, in: from) else { return .middle }
        return .card(card)
    }

    private func card(for place: LibraryPlace, in listing: LibraryPlace) -> FolderStack.Card? {
        let folder = place.folder.split(separator: "/").prefix(listing.depth + 1).joined(separator: "/")
        let key = Key(listing: listing, folder: folder)
        guard let stage, let held = cards[key], let view = held.view, view.window != nil, view.window === stage.window else { return nil }
        let rect = view.convert(view.bounds, to: stage)
        guard rect.width > 1, rect.height > 1, rect.intersects(stage.bounds) else { return nil }
        return FolderStack.Card(
            folder: folder, listing: listing, rect: rect, radius: held.radius,
            name: folder == place.folder ? name(of: place, key, in: stage) : nil
        )
    }

    /// The name, when it can travel: in sight at both ends, whole at both, and
    /// so the same letters a size apart.
    private func name(of place: LibraryPlace, _ key: Key, in stage: UIView) -> FolderStack.Name? {
        guard let view = names[key]?.view, view.window === stage.window, let title = titles[place], title.height > 1, title.width > 1,
              stage.effectiveUserInterfaceLayoutDirection == .leftToRight else { return nil }
        let inCard = view.convert(view.bounds, to: stage)
        let asTitle = CGRect(origin: CGPoint(x: ListingMetrics.title.x, y: ListingMetrics.title.y - (reaches[place]?.offset ?? 0)), size: title)
        guard inCard.height > 1, inCard.width > 1, asTitle.maxY > 0 else { return nil }
        let growth = title.height / inCard.height
        guard abs(inCard.width * growth / title.width - 1) < 0.15 else { return nil }
        return FolderStack.Name(text: place.folder.split(separator: "/").last.map(String.init) ?? "", inCard: inCard, asTitle: asTitle)
    }
}

/// Where a listing's title is in it, at the top.
enum ListingMetrics {
    static let title = CGPoint(x: Macaron.inset, y: Spacing.xs)
}

extension EnvironmentValues {
    @Entry var folderFlight: FolderFlight?
    /// The place whose listing this is in.
    @Entry var listingPlace: LibraryPlace?
    /// Whether the listing this is in waits out of sight, further down than the
    /// one Back goes to, and so holds on to nothing it can have again.
    @Entry var isListingAway = false
    /// Whether the folder's name is flying, and so not drawn where it is.
    @Entry var folderNameFlies = false
    /// Whether the title over a listing has gone, to make way for the name in
    /// its card, or has yet to come.
    @Entry var isFolderTitleOut = false
}

/// Home's listings, each over the one it was opened in.
///
/// A folder's listing grows out of its card to fill the listings' part of the
/// window, and goes back into it, as a notebook does its cover (`EditorStage`).
/// Everything about it is one value, from the card to the window, that a spring
/// carries: where it is, how large, its corners, and the dimming of what is
/// under it. So the first frame of a flight is the card and its last is the
/// listing at rest, either way, and one turned round goes on from where it is.
/// Every value is a built-in modifier SwiftUI interpolates, so no code of the
/// app runs per frame.
struct FolderStage<Listing: View>: View {
    let place: LibraryPlace
    let flight: FolderFlight
    /// Whether there is such a place, as far as the library was read.
    let exists: (LibraryPlace) -> Bool
    @ViewBuilder let listing: (LibraryPlace) -> Listing
    /// This telling of what the listings show. A flight changes where they are
    /// and nothing in them, and none of them is made again for it.
    private let telling = Telling()

    @State private var stack: FolderStack
    @State private var turning: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        place: LibraryPlace, flight: FolderFlight, exists: @escaping (LibraryPlace) -> Bool,
        @ViewBuilder listing: @escaping (LibraryPlace) -> Listing
    ) {
        self.place = place
        self.flight = flight
        self.exists = exists
        self.listing = listing
        _stack = State(initialValue: FolderStack(at: place))
    }

    var body: some View {
        GeometryReader { proxy in
            // How far a listing shows past its size, under the bars above and
            // below it. Not under the sidebar beside it, where it never draws:
            // a flight as wide as that carried an empty margin along.
            let bleed = EdgeInsets(top: proxy.safeAreaInsets.top, leading: 0, bottom: proxy.safeAreaInsets.bottom, trailing: 0)
            ZStack(alignment: .topLeading) {
                ForEach(Array(stack.pages.enumerated()), id: \.element.id) { n, page in
                    let isCovered = stack.isCovered(page)
                    ListingPage(place: page.place, isSearched: flight.searched?.place == page.place, telling: telling, listing: listing)
                        .equatable()
                        .environment(\.listingPlace, page.place)
                        .environment(\.isListingAway, isCovered && !stack.isNext(page))
                        .modifier(FolderPage(page: page, flight: flight, size: proxy.size, bleed: bleed))
                        .opacity(isCovered ? 0 : 1)
                        .allowsHitTesting(stack.takesTouches(page))
                        .accessibilityHidden(!page.isOpen || page.place != stack.target)
                        // Stated, not left to the order: one put in under
                        // another is otherwise drawn over it.
                        .zIndex(Double(n))
                        .onAppear { laidOut(page) }
                        // A fade of the view as it goes would be a second one.
                        .transition(.identity)
                }
            }
        }
        .background { Whereabouts(tell: flight.setStage).accessibilityHidden(true) }
        .environment(\.folderFlight, flight)
        .onChange(of: place) { _, place in go(to: place) }
    }

    // MARK: Going

    private func still(_ change: () -> Void) { withTransaction(Transaction(animation: nil), change) }

    private func go(to place: LibraryPlace) {
        turning?.cancel()
        guard place != stack.target else { return }
        if let front = stack.front?.place, front.section == .documents, place.section == .documents, !front.isInside(place), !exists(front), exists(place) {
            return still { stack.follow(to: place) }
        }
        var next = stack
        let room = next.makeRoom(for: place)
        still { stack = next }
        switch room {
        case .ready: turn(to: place)
        // Its size is not known yet, and until then it is not drawn.
        case .over: break
        case .under: turnSoon(to: place)
        }
    }

    private func laidOut(_ page: FolderStack.Page) {
        if !page.isOpen, page.way == nil { turn(to: page.place) }
    }

    /// Once what was just put in is on the screen, a frame from now.
    private func turnSoon(to place: LibraryPlace) {
        turning = Task {
            try? await Task.sleep(for: .milliseconds(20))
            if !Task.isCancelled { turn(to: place) }
        }
    }

    private func turn(to place: LibraryPlace) {
        guard place == stack.target else { return }
        var next = stack
        next.prepare { reduceMotion ? .fade : flight.way(of: $0, from: $1) }
        still { stack = next }
        let moves = next.moves
        guard !moves.isEmpty else { return }
        let isFade = next.pages.allSatisfy { page in !moves.contains { $0.page == page.id } || page.way == .fade }
        var transaction = Transaction(animation: MacaronCurve.motion(isFade ? MacaronCurve.fadeIn : MacaronCurve.flight, reduced: reduceMotion))
        transaction.addAnimationCompletion(criteria: .logicallyComplete) { stack.reach(moves) }
        transaction.addAnimationCompletion(criteria: .removed) {
            still { stack.rest(moves.filter { !$0.isOpening }) }
            settle(moves)
        }
        withTransaction(transaction) { stack.move() }
    }

    /// What went back is gone as it lands. What opened is put at rest a flight
    /// later, and until then keeps what it opened over: with the app busy
    /// SwiftUI says a fade is over before it has drawn any of it, and a listing
    /// at rest has nothing under it, so an empty page showed (2026-12-24).
    private func settle(_ moves: [FolderStack.Move]) {
        Task {
            try? await Task.sleep(for: .seconds(Motion.flight.duration))
            still { stack.rest(moves) }
            flight.keep(Set(stack.pages.map(\.place)))
            flight.searched = nil
        }
    }
}

private final class Telling: Sendable {}

/// One place's listing, made again when the library has something else to say
/// and not because it moved.
private struct ListingPage<Listing: View>: View, Equatable {
    let place: LibraryPlace
    /// Whether it still shows what was found in it (`FolderFlight.searched`).
    let isSearched: Bool
    let telling: Telling
    let listing: (LibraryPlace) -> Listing

    var body: some View { listing(place) }

    nonisolated static func == (a: ListingPage, b: ListingPage) -> Bool { a.place == b.place && a.isSearched == b.isSearched && a.telling === b.telling }
}

/// One place's listing, wherever it is between its card and the window.
///
/// Where it is and how large is one number, the scale, about a point chosen so
/// that at the card's size it is over the card (`Placement.anchor`). Each
/// modifier SwiftUI interpolates keeps a clock of its own, and a flight that
/// began on a busy frame had the clip in the card with the listing still in
/// the window, or the offset ahead of the scale (2026-12-24). What else moves
/// is in the listing's own size and goes with it, so that one of them running
/// ahead shows a little less of the listing and nothing out of place.
private struct FolderPage: ViewModifier {
    let page: FolderStack.Page
    let flight: FolderFlight
    let size: CGSize
    let bleed: EdgeInsets

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Placement: Sendable {
        var scale: CGFloat = 1
        var anchor = UnitPoint.topLeading
        /// What shows of the listing, in its own size.
        var window: CGRect
        var radius: CGFloat = 0
        var opacity: Double = 1
    }

    private var card: FolderStack.Card? { if case .card(let card) = page.way { card } else { nil } }

    /// As wide as the card all the way, from its top.
    private func scale(in card: FolderStack.Card) -> CGFloat { min(card.rect.width / max(size.width, 1), 0.999) }

    private var placement: Placement {
        var place = Placement(window: CGRect(x: -bleed.leading, y: -bleed.top, width: size.width + bleed.leading + bleed.trailing, height: size.height + bleed.top + bleed.bottom))
        switch page.way {
        case .card(let card):
            let scale = scale(in: card)
            place.anchor = UnitPoint(from: .zero, to: card.rect.origin, in: size, scale: CGSize(width: scale, height: scale))
            guard !page.isOpen else { break }
            place.scale = scale
            place.window = CGRect(x: 0, y: 0, width: size.width, height: card.rect.height / scale)
            place.radius = card.radius / scale
        case .middle:
            place.anchor = .center
            guard !page.isOpen else { break }
            place.scale = CGFloat(Motion.fadeScale)
            place.radius = MacaronRadius.panel / place.scale
            place.opacity = 0
        case .fade, nil: place.opacity = page.isOpen ? 1 : 0
        }
        return place
    }

    func body(content: Content) -> some View {
        let place = placement, card = card
        content
            .environment(\.folderNameFlies, card?.name != nil)
            // Out from the start, or it would have to go first.
            .environment(\.isFolderTitleOut, !page.isOpen && (card != nil || page.way == nil && !reduceMotion && page.place.isInside(page.origin)))
            // Its own ground, all the way out to where the listing shows, so
            // it covers the listing it is over.
            .background { theme.ground.color.padding(outward) }
            .overlay(alignment: .topLeading) {
                if let card, let look = flight.look(of: card) { ground(of: card, look, place) }
            }
            .clipShape(
                RoundedRectangle(cornerRadius: place.radius, style: .continuous)
                    .size(width: place.window.width, height: place.window.height)
                    .offset(x: place.window.minX, y: place.window.minY)
            )
            .background(alignment: .topLeading) { shadow(place) }
            // A visual effect, not a geometry effect: it changes only what is
            // drawn, and the listing is laid out once (`HeroZoom`).
            .visualEffect { content, _ in content.scaleEffect(place.scale, anchor: place.anchor) }
            .overlay(alignment: .topLeading) {
                if let card, let look = flight.look(of: card) {
                    FolderFace(card: card, look: look, isOpen: page.isOpen, size: size)
                }
            }
            // Faded as one picture, or what is under a cover shows through it.
            .compositingGroup()
            .opacity(place.opacity)
            // What it is over dims as it comes, and is as it was when it has
            // gone.
            .background {
                theme.heroScrim
                    .padding(outward)
                    .opacity(page.isOpen && page.way != .fade ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
    }

    /// The card's own ground and edge over what shows of the listing.
    private func ground(of card: FolderStack.Card, _ look: FolderFlight.Look, _ place: Placement) -> some View {
        ZStack(alignment: .topLeading) {
            look.fill.padding(outward)
            if look.hasEdge {
                RoundedRectangle(cornerRadius: place.radius, style: .continuous)
                    .strokeBorder(theme.edge, lineWidth: Macaron.line / scale(in: card))
                    .frame(width: place.window.width, height: place.window.height)
                    .offset(x: place.window.minX, y: place.window.minY)
            }
        }
        .fadesAsCard(isOpen: page.isOpen)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The deeper the further out it is, and fainter: none in the card, which
    /// has its own, and none in the window, whose edges it would be off.
    private func shadow(_ place: Placement) -> some View {
        RoundedRectangle(cornerRadius: place.radius, style: .continuous)
            .fill(theme.ground.color)
            .shadow(color: theme.heroShadow.opacity(page.isOpen ? 0 : 1), radius: page.isOpen ? 40 : 0, x: 0, y: page.isOpen ? 16 : 0)
            .frame(width: place.window.width, height: place.window.height)
            .offset(x: place.window.minX, y: place.window.minY)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var outward: EdgeInsets {
        EdgeInsets(top: -bleed.top, leading: -bleed.leading, bottom: -bleed.bottom, trailing: -bleed.trailing)
    }
}

extension UnitPoint {
    /// The point of a view of `size` to scale it about by `scale` for what is at
    /// `start` in it to go to `end`: the way there is then the scale's alone.
    fileprivate init(from start: CGPoint, to end: CGPoint, in size: CGSize, scale: CGSize) {
        func along(_ start: CGFloat, _ end: CGFloat, _ length: CGFloat, _ scale: CGFloat) -> CGFloat {
            length == 0 || scale == 1 ? 0 : (start + (end - start) / (1 - scale)) / length
        }
        self.init(x: along(start.x, end.x, size.width, scale.width), y: along(start.y, end.y, size.height, scale.height))
    }
}

extension View {
    /// Whole in the card, and gone before it has grown much.
    fileprivate func fadesAsCard(isOpen: Bool) -> some View {
        animation(isOpen ? MacaronCurve.fadeOut : MacaronCurve.morph) { $0.opacity(isOpen ? 0 : 1) }
    }
}

/// What is on the card a listing flies out of or into, over that listing; and
/// the folder's name, which goes between its place in the card and the title
/// with the rest round it, and so never across it. One scale carries both, as
/// one carries the listing.
private struct FolderFace: View {
    let card: FolderStack.Card
    let look: FolderFlight.Look
    let isOpen: Bool
    let size: CGSize

    @Environment(\.macaron) private var theme

    var body: some View {
        Group {
            if let name = card.name {
                // Stretched the hair that letters are spaced apart at one size
                // and not at the other.
                let small = CGSize(width: Self.smaller(name.inCard.width / name.asTitle.width), height: Self.smaller(name.inCard.height / name.asTitle.height))
                ZStack(alignment: .topLeading) {
                    picture
                        .scaleEffect(x: 1 / small.width, y: 1 / small.height, anchor: .topLeading)
                        .offset(
                            x: name.asTitle.minX + (card.rect.minX - name.inCard.minX) / small.width,
                            y: name.asTitle.minY + (card.rect.minY - name.inCard.minY) / small.height
                        )
                    Text(name.text)
                        .folderTitleStyle(theme)
                        .fixedSize()
                        .offset(x: name.asTitle.minX, y: name.asTitle.minY)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                .scaleEffect(
                    isOpen ? CGSize(width: 1, height: 1) : small,
                    anchor: UnitPoint(from: name.asTitle.origin, to: name.inCard.origin, in: size, scale: small)
                )
            } else {
                picture
                    .offset(x: card.rect.minX, y: card.rect.minY)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var picture: some View {
        look.picture
            .environment(\.folderFlight, nil)
            .environment(\.folderNameFlies, card.name != nil)
            .frame(width: card.rect.width, height: card.rect.height)
            .fadesAsCard(isOpen: isOpen)
    }

    /// Not quite the size it had, or there would be no scale to go by.
    private static func smaller(_ scale: CGFloat) -> CGFloat { abs(1 - scale) < 0.001 ? 0.999 : scale }
}

extension Text {
    /// The place's name, over its listing.
    func folderTitleStyle(_ theme: Theme) -> some View {
        font(Macaron.title(.title))
            .tracking(-0.5)
            .foregroundStyle(theme.text.color)
            .lineLimit(1)
    }
}

/// A folder's name in its card: found as a card is, and not drawn while it
/// flies.
private struct FolderCardName: ViewModifier {
    let folder: String

    @Environment(\.folderFlight) private var flight
    @Environment(\.listingPlace) private var listing
    @Environment(\.folderNameFlies) private var isFlying

    func body(content: Content) -> some View {
        // The name of the folder this listing is in is what flies, not the
        // names of the folders in it.
        content
            .background {
                if let flight, let listing {
                    Whereabouts { flight.setName($0, of: folder, in: listing) }.accessibilityHidden(true)
                }
            }
            .opacity(isFlying && flight == nil ? 0 : 1)
    }
}

/// The title over a listing: not drawn while the name flies, and where the
/// name does not, out of sight whenever the one in the card is in sight.
private struct FolderTitle: ViewModifier {
    @Environment(\.folderFlight) private var flight
    @Environment(\.listingPlace) private var listing
    @Environment(\.folderNameFlies) private var isFlying
    @Environment(\.isFolderTitleOut) private var isOut

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                if let flight, let listing { flight.setTitle(size, of: listing) }
            }
            .animation(isOut ? MacaronCurve.fadeOut : MacaronCurve.fadeInto) { $0.opacity(isOut ? 0 : 1) }
            .opacity(isFlying ? 0 : 1)
    }
}

/// A place's listing in its scroll view.
struct ListingScroll<Content: View>: View {
    let place: LibraryPlace
    /// Whether it is the one the reader is at.
    let isFront: Bool
    let flight: FolderFlight
    @ViewBuilder let content: Content

    @State private var position = ScrollPosition()
    @State private var reach = FolderFlight.Reach()
    @Environment(\.dragScroll) private var drag

    var body: some View {
        ScrollView {
            // A tap on the clock takes the listing in front to its top, and it
            // takes none anywhere while two of them would go.
            content.background { Whereabouts { Self.scroll(around: $0)?.scrollsToTop = isFront }.accessibilityHidden(true) }
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: CGPoint.self) { scroll in
            let insets = scroll.contentInsets.top + scroll.contentInsets.bottom
            return CGPoint(x: scroll.contentOffset.y + scroll.contentInsets.top, y: max(0, scroll.contentSize.height + insets - scroll.containerSize.height))
        } action: { _, now in (reach.offset, reach.most) = (now.x, now.y) }
        .onChange(of: place, initial: true) { flight.setReach(reach, of: place) }
        .task(id: isFront && drag?.isScrolling == true) {
            var last = ContinuousClock.now
            while let drag, drag.isScrolling, isFront {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                let now = ContinuousClock.now, to = max(0, min(reach.most, reach.offset + drag.speed * ((now - last) / .seconds(1))))
                last = now
                if to != reach.offset { position.scrollTo(y: to) }
            }
        }
    }

    private static func scroll(around view: UIView) -> UIScrollView? {
        var ancestor = view.superview
        while let next = ancestor, !(next is UIScrollView) { ancestor = next.superview }
        return ancestor as? UIScrollView
    }
}

/// A view behind another, there to be asked where it is.
struct Whereabouts: UIViewRepresentable {
    let tell: (UIView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { tell(view) }
}

extension View {
    /// Marks this view as the card of `item`, when it is a folder: the place
    /// its listing opens out of. `picture` is the card again, for the listing
    /// to carry, and `fill` the color it is on.
    func folderCard(_ item: LibraryItem, radius: CGFloat, fill: Color, hasEdge: Bool, @ViewBuilder picture: () -> some View) -> some View {
        modifier(FolderCard(
            folder: item.kind == .folder ? item.relativePath : nil, radius: radius,
            look: item.kind == .folder ? FolderFlight.Look(fill: fill, hasEdge: hasEdge, picture: AnyView(picture())) : nil
        ))
    }

    /// Marks this view as the name in the card of `item`.
    @ViewBuilder func folderName(_ item: LibraryItem) -> some View {
        if item.kind == .folder { modifier(FolderCardName(folder: item.relativePath)) } else { self }
    }

    /// Marks this view as the title over a listing.
    func folderTitle() -> some View { modifier(FolderTitle()) }
}

private struct FolderCard: ViewModifier {
    let folder: String?
    let radius: CGFloat
    let look: FolderFlight.Look?

    @Environment(\.folderFlight) private var flight
    @Environment(\.listingPlace) private var listing

    func body(content: Content) -> some View {
        content.background {
            if let folder, let flight, let listing, let look {
                Whereabouts { flight.setCard($0, of: folder, in: listing, radius: radius, look: look) }.accessibilityHidden(true)
            }
        }
    }
}
