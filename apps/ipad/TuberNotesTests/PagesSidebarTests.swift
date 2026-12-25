import CoreGraphics
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TuberNotes

/// The pages sidebar's columns: two across as a sidebar, and as many as fit
/// once it is widened into every page.
@Suite("Pages: the sidebar's columns")
@MainActor
struct PagesSidebarTests {
    @Test("A sidebar is two across, whatever its width")
    func aSidebarIsTwoAcross() {
        #expect(PagesSidebar.columns(across: PagesSidebar.width, isWide: false) == 2)
        #expect(PagesSidebar.columns(across: 200, isWide: false) == 2)
    }

    @Test("Widened, as many cards as fit at 132 points or more, never fewer than two")
    func wideFitsAsManyAsFit() {
        // An 11-inch iPad in portrait and in landscape, past the margins.
        #expect(PagesSidebar.columns(across: 802, isWide: true) == 5)
        #expect(PagesSidebar.columns(across: 1178, isWide: true) == 8)
        #expect(PagesSidebar.columns(across: PagesSidebar.width, isWide: true) == 2)
        for width in [264.0, 500, 802, 1178, 1334] {
            let column = PagesSidebar.column(across: width, isWide: true)
            #expect(column >= 132 || PagesSidebar.columns(across: width, isWide: true) == 2)
        }
    }

    @Test("The cards fill the panel between its padding, wide or not")
    func theCardsFillTheWidth() {
        for (width, isWide) in [(264.0, false), (802.0, true), (1178.0, true)] {
            let count = CGFloat(PagesSidebar.columns(across: width, isWide: isWide))
            let column = PagesSidebar.column(across: width, isWide: isWide)
            #expect(abs(count * column + (count - 1) * 12 + 2 * 12 - width) < 0.001)
        }
    }

    @Test("A page in the hand takes the place of the one under the finger, before it or after it, and the last one past the end")
    func carried() {
        let ids = (0..<5).map { _ in PageID() }
        let pages = ids.map { NavigatorPage(id: $0, geometry: .letter, paper: .drawn(.blank), version: 1, isCurrent: false, isDeletable: true, isLoading: false, bookmark: nil) }
        /// `carried` by the first of them, over the pages at `targets` in turn.
        func order(_ carried: [Int], over targets: Int...) -> [Int] {
            let held = carried.map { ids[$0] }
            return targets.reduce(PageCarry(held, by: held[0], among: pages)) { $0.over($1) }.arranged(pages).map { ids.firstIndex(of: $0.id)! }
        }
        #expect(order([0], over: 0) == [0, 1, 2, 3, 4], "over itself")
        #expect(order([0], over: 1) == [1, 0, 2, 3, 4], "one onto the next changes something")
        #expect(order([0], over: 4) == [1, 2, 3, 4, 0])
        #expect(order([3], over: 1) == [0, 3, 1, 2, 4])
        #expect(order([3], over: 1, 3) == [0, 1, 2, 3, 4], "and back")
        #expect(order([1, 4], over: 1) == [0, 1, 4, 2, 3], "several come together where the held one is")
        #expect(order([1, 4], over: 4) == [0, 2, 3, 1, 4] && order([1, 4], over: 0) == [1, 4, 0, 2, 3])

        // Those of another notebook, a copy of this one maybe, stand among these
        // by names of their own, last to begin with.
        let guests = PageCarry(guests: [pages[2], pages[4]], after: pages)
        #expect(Set(guests.pages).isDisjoint(with: ids) && guests.arranged(pages).map(\.id) == ids + guests.pages)
        #expect(guests.over(5) == guests && guests.over(1).arranged(pages).map(\.id) == [ids[0]] + guests.pages + ids[1...])
        #expect(guests.over(0).over(3).arranged(pages).map(\.id) == ids[..<2] + guests.pages + ids[2...])

        // Two across, 100 by 120, 12 apart, scrolled by 50.
        let frames = PageFrames()
        for place in 0..<5 { frames.cells[ids[place]] = CGRect(x: CGFloat(place % 2) * 112, y: CGFloat(place / 2) * 132, width: 100, height: 120) }
        frames.origin = CGPoint(x: 10, y: -50)
        func target(_ x: CGFloat, _ y: CGFloat) -> Int? {
            frames.finger = CGPoint(x: 10 + x, y: y - 50)
            return frames.target(among: pages)
        }
        #expect(target(50, 60) == 0 && target(160, 60) == 1 && target(50, 200) == 2)
        #expect(target(106, 60) == nil, "between two")
        #expect(target(160, 300) == 4 && target(20, 900) == 4, "beside and under the last")
    }

    @Test("The pages go by faster the nearer the finger is to their top or bottom, and stand still between")
    func scrollsAtTheEdges() {
        func speed(_ y: CGFloat) -> CGFloat { PageFrames.speed(at: y, of: 800) }
        #expect(speed(400) == 0 && speed(72) == 0 && speed(728) == 0)
        #expect(speed(60) < 0 && speed(10) < speed(60) && speed(-40) == -900)
        #expect(speed(740) > 0 && speed(790) > speed(740) && speed(840) == 900)
    }
}
