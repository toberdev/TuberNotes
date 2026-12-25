import SwiftUI
import Testing
import TNLibrary
@testable import TuberNotes

/// Which listings are up as the reader changes places, which of them move, and
/// what is left when they have. How it looks is a recording's to show.
@Suite("Home: a folder opens out of its card")
@MainActor
struct FolderStackTests {
    private static let home = LibraryPlace(section: .documents, folder: "")
    private static let favorites = LibraryPlace(section: .favorites, folder: "")
    private static func folder(_ path: String) -> LibraryPlace { LibraryPlace(section: .documents, folder: path) }

    private static func card(_ folder: String, in listing: LibraryPlace, x: CGFloat = 40) -> FolderStack.Card {
        FolderStack.Card(folder: folder, listing: listing, rect: CGRect(x: x, y: 200, width: 200, height: 52), radius: 12)
    }

    /// Goes there as the stage does, up to where the flight begins, and says
    /// what moves. A card is in sight in every listing.
    @discardableResult
    private static func go(_ stack: inout FolderStack, to place: LibraryPlace, inSight: Bool = true) -> [FolderStack.Move] {
        _ = stack.makeRoom(for: place)
        stack.prepare { listing, from in
            guard listing.isInside(from) else { return .fade }
            return inSight ? .card(card(listing.folder, in: from)) : .middle
        }
        let moves = stack.moves
        stack.move()
        return moves
    }

    private static func arrive(_ stack: inout FolderStack, _ moves: [FolderStack.Move]) {
        stack.reach(moves)
        stack.rest(moves)
    }

    private static func places(_ stack: FolderStack) -> [String] { stack.pages.map { $0.place.section == .documents ? $0.place.folder : "\($0.place.section)" } }

    @Test("Inside is under another folder, not beside one whose name starts the same")
    func inside() {
        #expect(Self.folder("Math").isInside(Self.home))
        #expect(Self.folder("Math/Week 1").isInside(Self.folder("Math")))
        #expect(!Self.folder("Maths").isInside(Self.folder("Math")))
        #expect(!Self.folder("Math").isInside(Self.folder("Math")))
        #expect(!Self.folder("Math").isInside(Self.favorites))
        #expect(Self.home.depth == 0)
        #expect(Self.folder("Math/Week 1").depth == 2)
    }

    @Test("A folder opens out of its card over the listing it is in, which waits, and goes back into it")
    func outAndBack() {
        var stack = FolderStack(at: Self.home)
        let home = stack.pages[0].id
        #expect(stack.makeRoom(for: Self.folder("Math")) == .over)
        #expect(stack.moves == [FolderStack.Move(page: 1, turn: 1, isOpening: true)])
        let out = Self.go(&stack, to: Self.folder("Math"))
        #expect(stack.pages.last?.way == .card(Self.card("Math", in: Self.home)))
        #expect(!stack.isCovered(stack.pages[0]), "what it opens over is in sight all the way")
        Self.arrive(&stack, out)
        #expect(Self.places(stack) == ["", "Math"])
        #expect(stack.isCovered(stack.pages[0]) && stack.isNext(stack.pages[0]))
        #expect(stack.pages[1].way == nil, "a card is where it is only while it is seen")

        let back = Self.go(&stack, to: Self.home)
        #expect(!stack.isCovered(stack.pages[0]), "and is there from the first frame of Back")
        #expect(stack.pages[1].way == .card(Self.card("Math", in: Self.home)))
        Self.arrive(&stack, back)
        #expect(stack.pages.map(\.id) == [home], "the same listing, never made again")
    }

    @Test("A second tap changes nothing, and lands on nothing until the folder is open")
    func secondTap() {
        var stack = FolderStack(at: Self.home)
        let moves = Self.go(&stack, to: Self.folder("Math"))
        #expect(stack.pages.allSatisfy { !stack.takesTouches($0) })
        let before = stack
        #expect(Self.go(&stack, to: Self.folder("Math")).isEmpty)
        #expect(stack == before)
        stack.reach(moves)
        #expect(stack.takesTouches(stack.pages[1]) && !stack.takesTouches(stack.pages[0]))
    }

    @Test("Back while it opens turns it round, and the way there has nothing more to say")
    func backWhileOpening() {
        var stack = FolderStack(at: Self.home)
        let out = Self.go(&stack, to: Self.folder("Math"))
        let folder = stack.pages[1]
        let back = Self.go(&stack, to: Self.home)
        #expect(stack.pages[1].id == folder.id && stack.pages[1].way == folder.way && !stack.pages[1].isOpen)
        #expect(stack.takesTouches(stack.pages[0]), "the listing come back to is touched at once")
        Self.arrive(&stack, out)
        #expect(Self.places(stack) == ["", "Math"] && !stack.pages[1].isAtRest)
        Self.arrive(&stack, back)
        #expect(Self.places(stack) == [""])
    }

    @Test("A tap on the card it is going back into opens the same listing again")
    func openWhileClosing() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        let id = stack.pages[1].id
        let back = Self.go(&stack, to: Self.home)
        let again = Self.go(&stack, to: Self.folder("Math"))
        #expect(stack.pages.map(\.id) == [0, id] && stack.pages[1].isOpen)
        Self.arrive(&stack, back)
        #expect(stack.pages.count == 2, "it did not go when it would have")
        Self.arrive(&stack, again)
        #expect(stack.pages[1].isAtRest)
    }

    @Test("Another folder opens over one that is still going back")
    func anotherWhileClosing() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        let back = Self.go(&stack, to: Self.home)
        let other = Self.go(&stack, to: Self.folder("Art"))
        #expect(Self.places(stack) == ["", "Math", "Art"])
        #expect(stack.pages[2].way == .card(Self.card("Art", in: Self.home)))
        Self.arrive(&stack, back)
        Self.arrive(&stack, other)
        #expect(Self.places(stack) == ["", "Art"])
    }

    @Test("What went back is gone as it lands, and what opened over it is at rest later")
    func goneFirst() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        let back = Self.go(&stack, to: Self.home), other = Self.go(&stack, to: Self.folder("Art"))
        stack.reach(back + other)
        stack.rest((back + other).filter { !$0.isOpening })
        #expect(Self.places(stack) == ["", "Art"] && !stack.isCovered(stack.pages[0]), "what is under it stays in sight")
        #expect(stack.takesTouches(stack.pages[1]))
        stack.rest(back + other)
        #expect(stack.isCovered(stack.pages[0]) && stack.pages[1].isAtRest)
    }

    @Test("A folder in a folder keeps both under it, and Documents takes it back past them")
    func nested() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math/Week 1")))
        #expect(Self.places(stack) == ["", "Math", "Math/Week 1"])
        #expect(stack.pages.map(stack.isNext) == [false, true, false])
        let back = Self.go(&stack, to: Self.home)
        #expect(Self.places(stack) == ["", "Math/Week 1"], "the one between was out of sight, and is not seen to go")
        #expect(stack.pages[1].way == .card(Self.card("Math/Week 1", in: Self.home)))
        Self.arrive(&stack, back)
        #expect(Self.places(stack) == [""])
    }

    @Test("Back twice, quicker than either takes, goes all the way")
    func backTwice() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math/Week 1")))
        let first = Self.go(&stack, to: Self.folder("Math")), second = Self.go(&stack, to: Self.home)
        #expect(stack.pages.map(\.isOpen) == [true, false, false])
        Self.arrive(&stack, first)
        Self.arrive(&stack, second)
        #expect(Self.places(stack) == [""])
    }

    @Test("Documents while a folder in a folder opens sends each back into its own card")
    func outOfBothWhileOpening() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        let out = Self.go(&stack, to: Self.folder("Math/Week 1"))
        let back = Self.go(&stack, to: Self.home)
        #expect(stack.pages.map(\.isOpen) == [true, false, false])
        #expect(stack.pages[1].way == .card(Self.card("Math", in: Self.home)))
        #expect(stack.pages[2].way == .card(Self.card("Math/Week 1", in: Self.folder("Math"))), "it turns round where it is, and does not leap to another card")
        Self.arrive(&stack, out)
        Self.arrive(&stack, back)
        #expect(Self.places(stack) == [""])
    }

    @Test("Back to a listing that is not up puts it under the one leaving")
    func backToOneNotUp() {
        var stack = FolderStack(at: Self.folder("Math/Week 1"))
        #expect(stack.makeRoom(for: Self.folder("Math")) == .under)
        #expect(Self.places(stack) == ["Math", "Math/Week 1"] && !stack.isCovered(stack.pages[0]))
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        #expect(Self.places(stack) == ["Math"])
        #expect(stack.takesTouches(stack.pages[0]))
    }

    @Test("A place that is no way to this one fades over it, and then nothing of this one is kept")
    func elsewhere() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        let beside = Self.go(&stack, to: Self.folder("Art"))
        #expect(stack.pages[2].way == .fade && stack.pages[1].isOpen, "what it fades over stays whole")
        Self.arrive(&stack, beside)
        #expect(Self.places(stack) == ["", "Art"], "Documents is on the way to it")
        Self.arrive(&stack, Self.go(&stack, to: Self.favorites))
        #expect(Self.places(stack) == ["favorites"])
    }

    @Test("Without its card in sight a folder goes out of the middle and back")
    func noCard() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math"), inSight: false))
        Self.go(&stack, to: Self.home, inSight: false)
        #expect(stack.pages[1].way == .middle)
    }

    @Test("A place left before it was laid out was never there")
    func neverSeen() {
        var stack = FolderStack(at: Self.home)
        #expect(stack.makeRoom(for: Self.folder("Math")) == .over)
        #expect(Self.go(&stack, to: Self.home).isEmpty)
        #expect(Self.places(stack) == [""])
    }

    @Test("The folder in front, renamed, is the same listing by its new name")
    func renamed() {
        var stack = FolderStack(at: Self.home)
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math")))
        Self.arrive(&stack, Self.go(&stack, to: Self.folder("Math/Week 1")))
        let ids = stack.pages.map(\.id)
        stack.follow(to: Self.folder("Maths/Week 1"))
        #expect(Self.places(stack) == ["", "Maths", "Maths/Week 1"] && stack.pages.map(\.id) == ids)
        #expect(Self.go(&stack, to: Self.folder("Maths/Week 1")).isEmpty)
        stack.follow(to: Self.folder("Week 1"))
        #expect(Self.places(stack) == ["Week 1"])
    }

    /// The listing under one in front is not drawn, and its cards are asked
    /// where they are the moment Back is tapped.
    @Test("A view behind one that is not drawn is still in its window")
    func outOfSight() async throws {
        final class Box { weak var view: UIView? }
        struct Hidden: View {
            let box: Box
            let isOut: Bool
            var body: some View {
                Color.red.frame(width: 80, height: 40)
                    .background { Whereabouts { box.view = $0 } }
                    .offset(x: 30, y: 50)
                    .opacity(isOut ? 0 : 1)
            }
        }
        let box = Box()
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        let host = UIHostingController(rootView: Hidden(box: box, isOut: false))
        window.rootViewController = host
        window.isHidden = false
        window.layoutIfNeeded()
        let shown = try #require(box.view)
        let rect = shown.convert(shown.bounds, to: window)
        host.rootView = Hidden(box: box, isOut: true)
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        let hidden = try #require(box.view)
        #expect(hidden.window === window)
        #expect(hidden.convert(hidden.bounds, to: window) == rect)
        window.isHidden = true
    }
}
