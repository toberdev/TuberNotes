import CoreGraphics
import TNLibrary

/// The listings on Home, one over another: the place the reader is at, the
/// places on the way to it, which wait underneath as they were left, and any
/// that is on its way out.
///
/// A folder's listing is made once and stays the same view until it has gone
/// back into its card. So a reader who changes their mind turns the flight
/// round from wherever it has got to, and one who goes back finds the listing
/// they left, scrolled where it was, with nothing to read or lay out.
///
/// A value, held by the stage that draws it (`FolderStage`).
struct FolderStack: Equatable {
    /// A folder's card, in the listings' part of the window.
    struct Card: Equatable {
        let folder: String
        /// The listing it is in.
        let listing: LibraryPlace
        let rect: CGRect
        let radius: CGFloat
        /// Nil when the name does not travel, and gives way instead.
        var name: Name?
    }

    /// A folder's name, which is one thing in its card and over its listing.
    struct Name: Equatable {
        let text: String
        let inCard: CGRect
        let asTitle: CGRect
    }

    /// How a listing comes and goes.
    enum Way: Equatable {
        /// Out of a card and back into it.
        case card(Card)
        /// Out of the middle, growing as it fades in, over a listing that has
        /// no card of it in sight.
        case middle
        /// Over what is no way to it: another collection, or a folder beside
        /// this one.
        case fade
    }

    struct Page: Identifiable, Equatable {
        let id: Int
        var place: LibraryPlace
        /// The place the reader was at when it was made.
        let origin: LibraryPlace
        /// Nil until it is laid out, and again once it is at rest: a card is
        /// where it is only while the two are seen together.
        var way: Way?
        var isOpen: Bool
        /// Open, and still. What is under it is then out of sight.
        var isAtRest: Bool
        /// Far enough out to be touched. Before that a second tap, meant for
        /// the card, would open whatever came up under the finger.
        var isReached: Bool
        /// Counts its turns, so that a flight which was turned round has
        /// nothing to say when it would have ended.
        var turn = 0
    }

    struct Move: Equatable {
        let page: Int
        let turn: Int
        let isOpening: Bool
    }

    /// What has to be laid out before a move can begin.
    enum Room {
        case ready
        /// A listing over the others, which comes into sight as it moves.
        case over
        /// A listing under them, for its cards.
        case under
    }

    private(set) var pages: [Page]
    /// Where the reader is.
    private(set) var target: LibraryPlace
    private var made = 1

    init(at place: LibraryPlace) {
        target = place
        pages = [Page(id: 0, place: place, origin: place, isOpen: true, isAtRest: true, isReached: true)]
    }

    var front: Page? { pages.last(where: \.isOpen) }

    /// Whether `page` is under one that is open and still.
    func isCovered(_ page: Page) -> Bool {
        guard let at = pages.firstIndex(where: { $0.id == page.id }) else { return false }
        return pages[(at + 1)...].contains(where: \.isAtRest)
    }

    /// Whether `page` waits right under the listing in front, and not further
    /// down: it is the next one to be seen.
    func isNext(_ page: Page) -> Bool {
        guard let front = pages.lastIndex(where: \.isAtRest), front > 0 else { return false }
        return pages[front - 1].id == page.id
    }

    /// Whether a tap lands on `page`: the listing left takes none, and the one
    /// come back to takes them at once.
    func takesTouches(_ page: Page) -> Bool { page.isOpen && page.isReached && page.place == target }

    // MARK: Going

    /// The reader is at `place` now. Changes nothing that is seen.
    mutating func makeRoom(for place: LibraryPlace) -> Room {
        let from = front?.place ?? target
        target = place
        // Never seen, and no longer wanted.
        pages.removeAll { !$0.isOpen && $0.turn == 0 && $0.place != place }
        if let at = pages.lastIndex(where: { $0.place == place }) {
            uncover(above: at)
            return .ready
        }
        defer { made += 1 }
        if from.isInside(place), let at = pages.firstIndex(where: { $0.isOpen && $0.place.isInside(place) }) {
            pages.insert(Page(id: made, place: place, origin: place, isOpen: true, isAtRest: true, isReached: true), at: at)
            uncover(above: at)
            return .under
        }
        pages.append(Page(id: made, place: place, origin: from, isOpen: false, isAtRest: false, isReached: false))
        return .over
    }

    /// What is over the page at `at` is about to leave it. A listing between it
    /// and the one in front was out of sight and is not seen to go.
    private mutating func uncover(above at: Int) {
        guard let front = pages.lastIndex(where: \.isAtRest), front > at else { return }
        pages[front].isAtRest = false
        pages.removeSubrange((at + 1)..<front)
    }

    /// Says how each listing about to move goes: `way(listing, from)`, out of
    /// `from` or back into it. One turned round goes back the way it came.
    mutating func prepare(_ way: (_ listing: LibraryPlace, _ from: LibraryPlace) -> Way) {
        guard let at = pages.lastIndex(where: { $0.place == target }) else { return }
        if pages[at].way == nil, !pages[at].isOpen { pages[at].way = way(pages[at].place, pages[at].origin) }
        for n in pages.indices.dropFirst(at + 1) where pages[n].isOpen {
            switch pages[n].way {
            case .fade, .middle: break
            // Back past the listing its card is in.
            case .card(let card) where card.listing == target: break
            // On its way still, out of a listing that is going too.
            case .card where !pages[n].isReached: break
            case .card, nil: pages[n].way = way(pages[n].place, target)
            }
        }
    }

    /// What has to move for the reader to be where they are.
    var moves: [Move] {
        guard let at = pages.lastIndex(where: { $0.place == target }) else { return [] }
        return pages.enumerated().compactMap { n, page in
            let isOpening = n == at ? true : n > at ? false : page.isOpen
            return isOpening == page.isOpen ? nil : Move(page: page.id, turn: page.turn + 1, isOpening: isOpening)
        }
    }

    mutating func move() {
        for move in moves {
            guard let at = pages.firstIndex(where: { $0.id == move.page }) else { continue }
            pages[at].isOpen = move.isOpening
            pages[at].isReached = false
            pages[at].turn = move.turn
        }
    }

    // MARK: Arriving

    private func current(_ moves: [Move]) -> [Move] {
        moves.filter { move in pages.contains { $0.id == move.page && $0.turn == move.turn } }
    }

    /// `moves` are as good as over: what opened can be touched.
    mutating func reach(_ moves: [Move]) {
        for move in current(moves) where move.isOpening {
            guard let at = pages.firstIndex(where: { $0.id == move.page }) else { continue }
            pages[at].isReached = true
        }
    }

    /// `moves` are over: what went back is gone, and what opened is still, over
    /// the places on the way to it and nothing else.
    mutating func rest(_ moves: [Move]) {
        for move in current(moves) {
            guard let at = pages.firstIndex(where: { $0.id == move.page }) else { continue }
            guard move.isOpening else {
                pages.remove(at: at)
                continue
            }
            pages[at].isReached = true
            pages[at].isAtRest = true
            pages[at].way = nil
            let place = pages[at].place
            let kept = pages[..<at].filter { $0.isOpen && place.isInside($0.place) }
            pages.replaceSubrange(..<at, with: kept)
        }
    }

    /// The folder in front, or one it is in, has another name or is somewhere
    /// else: the same listing, at its new place.
    mutating func follow(to place: LibraryPlace) {
        guard let front else { return }
        let old = front.place
        pages.removeAll { $0.id != front.id && (!old.isInside($0.place) || old.depth != place.depth) }
        for n in pages.indices {
            let depth = pages[n].place.depth
            pages[n].place = LibraryPlace(section: place.section, folder: place.folder.split(separator: "/").prefix(depth).joined(separator: "/"))
        }
        target = place
    }
}
