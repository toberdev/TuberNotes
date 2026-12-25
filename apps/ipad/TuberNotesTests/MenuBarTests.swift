import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What the menu bar holds, what can be done when, and that no two rows are
/// one or share a key.
@Suite("The menu bar")
@MainActor
struct MenuBarTests {
    private typealias Moment = MenuAction.Moment
    private let letters: Set<MenuAction> = [.pen, .highlighter, .eraser, .lasso, .ruler, .zoomWindow, .text, .lastTool]
    private let window: Set<MenuAction> = [.newTab, .closeTab, .nextTab, .previousTab, .home]

    private func live(_ moment: Moment) -> Set<MenuAction> { Set(MenuBar.actions.filter { $0.isOffered(in: moment) }) }

    private static let rows = InsertRow.groups(isWhiteboard: false, hasCamera: true, canScan: true, isRecording: false, hasAddPage: true)
    private static let boardRows = InsertRow.groups(isWhiteboard: true, hasCamera: true, canScan: true, isRecording: false, hasAddPage: true)

    /// The second of four pages, with something on it, a copied page to
    /// paste, an outline and a recording.
    private var notebook: Moment {
        Moment(
            isWhiteboard: false, tabs: 2, pages: 4, page: 1, isLocked: true, insert: Set(Self.rows.joined()),
            panes: Set(SidebarPane.allCases), hasItems: true, liftsTapes: true, canPastePage: true, hasLastTool: true, isOnPlanner: true, hasSelection: true
        )
    }

    private let home: Set<MenuAction> = Set(MenuBar.actions.filter {
        switch $0 {
        case .newNotebook, .newWhiteboard, .newFolder, .importFile, .layout, .sort: true
        default: false
        }
    })

    /// What there is where the iPad gives the app more than one window, and what
    /// is in no menu where it doesn't.
    private let more: Set<MenuAction> = [.newWindow, .openInNewWindow]

    @Test("Where the app may have more than one window there is a new one from anywhere, and one for the notebook in front; elsewhere neither is there at all")
    func moreWindows() {
        for action in MenuBar.actions { #expect(action.isThere(in: Moment()) == !more.contains(action) && action.isThere(in: Moment(hasWindows: true)), "\(action)") }
        var open = notebook
        open.hasWindows = true
        #expect(live(open).intersection(more) == more)
        #expect(live(Moment(hasWindows: true)).intersection(more) == [.newWindow])
        open.isArranging = true
        #expect(live(open).intersection(more) == more)
        open.isShut = true
        #expect(live(open).intersection(more) == [.newWindow], "behind a lock nothing is done to the notebook")
        open.isCovered = true
        #expect(live(open).isEmpty)
    }

    /// What there is while a notebook is presented, which one with a lock never
    /// is.
    private let talk: Set<MenuAction> = Set([.present, .myNotes, .laser] + PresentMode.allCases.map(MenuAction.presentMode))

    @Test("In a notebook everything can be done but what is Home's and what a lock keeps from being shown")
    func inANotebook() {
        #expect(live(notebook) == Set(MenuBar.actions).subtracting(home).subtracting(talk).subtracting(more))
    }

    @Test("A notebook with no lock can be presented; presenting, there is all of it, and from anywhere else the way to end it")
    func presenting() {
        var open = notebook
        open.isLocked = false
        #expect(live(open).intersection(talk) == [.present])
        open.isPresenting = true
        open.isPresented = true
        #expect(live(open).intersection(talk) == talk.subtracting([.myNotes]), "a window with no room for My notes")
        open.hasRoomForNotes = true
        #expect(live(open).intersection(talk) == talk)
        open.isReading = true
        #expect(live(open).intersection(talk) == talk, "one opened to read is presented as it is")
        var home = Moment(tabs: 1)
        #expect(live(home).isDisjoint(with: talk))
        home.isPresenting = true
        #expect(live(home).intersection(talk) == talk.subtracting([.myNotes, .laser]))
        var shut = notebook
        shut.isShut = true
        shut.isPresenting = true
        #expect(live(shut).intersection(talk) == [.present], "another is presented, and can be ended from here")
    }

    @Test("Open to read only, what is left is what reads, and the way out")
    func reading() {
        var reading = notebook
        reading.isReading = true
        reading.insert = []
        let taken = live(notebook).subtracting(live(reading))
        #expect(taken.isDisjoint(with: [
            .readOnly, .calendars, .makeCard, .share, .export(.allPages), .printPage, .fit, .ask, .pageNumber, .goToPage, .nextPage, .previousPage, .copyPage, .saveTemplate,
            .appearance(.dark), .sidebar(.outline), .closeTab, .home, .customizeToolbar,
        ]))
        #expect(taken.isSuperset(of: letters.union([
            .bucket, .addPage, .bookmark, .tags, .sideTabs, .pastePage, .duplicatePage, .rotate(.clockwise), .changeTemplate, .clearPage, .trashPage,
            .insert(.photo), .insert(.date), .insert(.record), .penKind(.ball), .eraserMode(.stroke),
        ])))
        reading.hasSideTabs = true
        #expect(live(reading).contains(.sideTabs), "those there are can be gone to")
    }

    @Test("Locked and covered, what is left is what leaves it and what is not about it; not locked, there is nothing to lock now")
    func locked() {
        var shut = notebook
        shut.isShut = true
        #expect(live(shut) == [.settings, .newTab, .home, .closeTab, .nextTab, .previousTab])
        var plain = notebook
        plain.isLocked = false
        #expect(live(notebook).subtracting(live(plain)) == [.lockNow] && live(plain).contains(.lock))
        #expect(MenuAction.lock.title(in: plain) == "Lock" && MenuAction.lock.title(in: notebook) == "Remove lock")
    }

    @Test("At Home there is a notebook to make, a listing to put in order and tabs to go to, and no page")
    func atHome() {
        #expect(live(Moment(tabs: 2, canMakeNotebook: true, listsNotebooks: true)) == home.union([.settings, .nextTab, .previousTab]))
        #expect(live(Moment()) == [.settings], "the trash, with nothing open")
    }

    @Test("A whiteboard has no typed words, no paper to change and no trash, and one page nowhere else to go")
    func whatIsNotThere() {
        let board = Moment(isWhiteboard: true, tabs: 2, pages: 3, page: 1, isLocked: true, insert: Set(Self.boardRows.joined()), panes: [.pages], hasItems: true, hasLastTool: true)
        let missing = Set(MenuBar.actions).subtracting(home).subtracting(more).subtracting(live(board))
        #expect(missing == Set([
            .export(.somePages), .sidebar(.bookmarks), .sidebar(.outline), .sidebar(.recordings), .ask, .pageNumber,
            .insert(.scan), .insert(.pdf), .insert(.date), .goToPage, .bookmark, .sideTabs, .copyPage, .pastePage,
            .changeTemplate, .saveTemplate, .trashPage, .text, .answers, .calendars, .duplicate, .makeCard, .layers,
        ] + talk + DateStamp.allCases.map(MenuAction.writeDate) + PageRotation.allCases.map(MenuAction.rotate)))

        var only = notebook
        only.tabs = 1
        only.pages = 1
        only.page = 0
        #expect(live(notebook).subtracting(live(only)) == [.export(.somePages), .goToPage, .nextPage, .previousPage, .trashPage, .nextTab, .previousTab])
        var ends = notebook
        ends.page = 3
        #expect(live(notebook).subtracting(live(ends)) == [.nextPage])
        ends.page = 0
        #expect(live(notebook).subtracting(live(ends)) == [.previousPage])
    }

    @Test("What is typed in keeps the page keys, and a field of the app's own ⌘↩ as well")
    func whileTyping() {
        var moment = notebook
        moment.focus = .page
        #expect(live(notebook).subtracting(live(moment)) == [.nextPage, .previousPage])
        moment.focus = .field
        #expect(live(notebook).subtracting(live(moment)) == [.addPage, .nextPage, .previousPage])
    }

    @Test("Nothing can be done under a sheet, a menu or an alert, and only the window's while the bars are being arranged")
    func whileSomethingIsUp() {
        var moment = notebook
        moment.isCovered = true
        #expect(live(moment).isEmpty)
        moment = notebook
        moment.isArranging = true
        #expect(live(moment) == window.union([.settings, .customizeToolbar]))
    }

    @Test("Every row is there once, has words, and is told apart from the others in its menu")
    func rows() {
        #expect(Set(MenuBar.actions).count == MenuBar.actions.count)
        for isWhiteboard in [false, true] {
            let moment = Moment(isWhiteboard: isWhiteboard)
            for menu in MenuBar.menus {
                let titles = menu.groups.flatMap { $0 }.map { entry in
                    switch entry {
                    case .row(let action): action.title(in: moment)
                    case .menu(let title, _): title
                    }
                }
                #expect(!titles.contains(""))
                #expect(Set(titles).count == titles.count, "\(menu.title): \(titles)")
            }
        }
        #expect(Set(MenuBar.insert.groups.flatMap { $0.flatMap(\.actions) }).isSuperset(of: Self.rows.joined().map(MenuAction.insert)))
    }

    @Test("A whiteboard's rows say board, and a recording under way is stopped by the row that starts one")
    func words() {
        let board = Moment(isWhiteboard: true)
        #expect([MenuAction.addPage, .nextPage, .clearPage, .duplicatePage, .printPage, .export(.allPages), .sidebar(.pages)].map { $0.title(in: board) }
            == ["Add board", "Next board", "Clear board", "Duplicate board", "Print this board", "All boards", "Boards"])
        #expect(MenuBar.page.groups.joined().flatMap(\.actions).allSatisfy { !$0.title(in: board).contains("page") })
        #expect(MenuAction.insert(.record).title(in: Moment(isWhiteboard: false, insert: [.record])) == "Record audio")
        let recording = Moment(isWhiteboard: false, insert: [.stopRecording])
        #expect(MenuAction.insert(.record).title(in: recording) == "Stop recording")
        #expect(MenuAction.insert(.record).isOffered(in: recording))
        #expect(MenuBar.tools.groups[0].flatMap(\.actions).map { $0.title(in: board) } == ["Pen", "Paint bucket", "Highlighter", "Tape", "Eraser", "Lasso", "Ruler", "Zoom window", "Text", "Laser"])
        #expect(MenuAction.answers.title(in: Moment(isWhiteboard: false, liftsTapes: true)) == "Show all answers")
        #expect(MenuAction.answers.title(in: Moment(isWhiteboard: false, liftsTapes: false)) == "Cover all answers")
    }

    @Test("Every shortcut is its own, and none is one the system, the edit menu or Find has")
    func shortcuts() {
        let keys = MenuBar.actions.compactMap(\.shortcut)
        #expect(Set(keys).count == keys.count)
        for taken in ["z", "x", "c", "v", "a", "f", "g", "h", "m", "q", "o", " "] {
            #expect(!keys.contains(KeyboardShortcut(KeyEquivalent(Character(taken)))), "⌘\(taken) is not the app's to take")
        }
        for taken in ["z", "g"] {
            #expect(!keys.contains(KeyboardShortcut(KeyEquivalent(Character(taken)), modifiers: [.command, .shift])))
        }
        #expect(Set(MenuBar.actions.filter { $0.shortcut?.modifiers.isEmpty == true }) == letters.union([.nextPage, .previousPage, .laser]))
    }

    @Test("Only the tab and page keys come before the system's own use of them")
    func priority() {
        var first: Set<String> = []
        func walk(_ element: UIMenuElement) {
            if let menu = element as? UIMenu { menu.children.forEach(walk) }
            if let key = element as? UIKeyCommand, key.wantsPriorityOverSystemBehavior { first.insert(key.title) }
        }
        MenuBar.menus.flatMap(MenuBar.groups).forEach(walk)
        #expect(first == ["Next tab", "Previous tab", "Next page", "Previous page"])
    }
}
