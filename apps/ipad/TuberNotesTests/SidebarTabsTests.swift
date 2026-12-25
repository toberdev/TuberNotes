import CoreGraphics
import Testing
@testable import TNEditor
@testable import TuberNotes

@Suite("The sidebar's tabs: what shows, and what is up")
struct SidebarTabsTests {
    private func tabs(_ outline: Presence = .absent, _ recordings: Presence = .absent, board: Bool = false) -> SidebarTabs {
        SidebarTabs(isWhiteboard: board, outline: outline, recordings: recordings)
    }

    @Test("A tab is there when there is something in it, in one order, and a board has no bookmarks or outline")
    func what() {
        #expect(tabs().all == [.pages, .bookmarks])
        #expect(tabs(.present, .present).all == [.pages, .bookmarks, .outline, .recordings])
        #expect(tabs(.unknown, .unknown).all == [.pages, .bookmarks], "nothing is put up before it is known to be there")
        #expect(tabs(.present, board: true).all == [.pages])
        #expect(tabs(.absent, .present, board: true).all == [.pages, .recordings])
    }

    @Test("The one asked for is up while it is there or may be, and the pages stand in when it is not")
    func up() {
        for pane in SidebarPane.allCases { #expect(tabs(.present, .present).up(pane) == pane && tabs(.unknown, .unknown).up(pane) == pane) }
        #expect(tabs().up(.outline) == .pages && tabs().up(.recordings) == .pages && tabs().up(.bookmarks) == .bookmarks)
        #expect(tabs(.present, board: true).up(.outline) == .pages && tabs(board: true).up(.bookmarks) == .pages)
    }

    @Test("A tab that goes while it is up leaves the pages chosen, and does not put itself up when it comes back")
    func settles() {
        #expect(tabs().settled(.recordings, from: tabs(.absent, .present)) == .pages)
        #expect(tabs(.absent, .present).settled(.recordings, from: tabs()) == .pages)
        #expect(tabs().settled(.outline, from: tabs(.unknown)) == .pages)
        #expect(tabs(.present).settled(.outline, from: tabs(.unknown)) == .outline, "read, and what was asked for is there")
        #expect(tabs(.present).settled(.recordings, from: tabs(.present, .present)) == .pages)
        #expect(tabs(.absent, .present).settled(.recordings, from: tabs(.present, .present)) == .recordings, "another tab going is nothing to it")
        #expect(tabs(.present, .present).settled(.pages, from: tabs()) == .pages)
    }

    @Test("Every tab is a fingertip wide, or there is no track")
    func fits() {
        #expect((1...4).allSatisfy { SidebarTrack.fits($0, in: 248) })
        #expect(SidebarTrack.fits(2, in: 110) && !SidebarTrack.fits(4, in: 150))
    }

    @Test("Each has a name of its own, and a board's pages are boards")
    func names() {
        #expect(Set(SidebarPane.allCases.map { $0.title(onWhiteboard: false) }).count == 4)
        #expect(SidebarPane.pages.title(onWhiteboard: true) == "Boards")
    }
}
