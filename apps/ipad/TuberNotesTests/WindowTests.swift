import Foundation
import Metal
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The app in more than one window: what is the app's is in all of them, a
/// notebook is in one of them, and nothing written is lost on the way from one to
/// another or as one closes.
@Suite("Windows", .serialized)
@MainActor
struct WindowTests {
    private struct Made { let path: String, id: NotebookID, name: String }
    private let owner = ScriptedOwner()

    /// Two windows of an app of their own, with a folder of its own in the
    /// library, taken away after.
    private func withWindows(_ body: (Workspace, Workspace, String) async throws -> Void) async throws {
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        UserDefaults.standard.removeObject(forKey: "tn.windows")
        let app = AppDesk(), left = Workspace(app: app), right = Workspace(app: app), store = app.library.store
        app.lockDesk.use(owner)
        let folder = try await store.createFolder(named: "Windows \(UUID().uuidString.prefix(6))", in: "")
        var failure: (any Error)?
        do { try await body(left, right, folder.relativePath) } catch { failure = error }
        app.lockDesk.finish(.no)
        for window in app.windows { for tab in window.tabs { await window.close(tabID: tab.id) } }
        try? await store.deletePermanently(try await store.trash(at: folder.relativePath))
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        UserDefaults.standard.removeObject(forKey: "tn.windows")
        if let failure { throw failure }
    }

    private func notebook(_ name: String, in app: AppDesk, _ folder: String, locked: Bool = false) async throws -> Made {
        let item = try await app.library.store.createNotebook(named: name, in: folder), id = try #require(item.notebookID)
        _ = try await app.library.tree()
        await app.refreshIdentities()
        if locked { try await app.library.setLocked(id, true) }
        return Made(path: item.relativePath, id: id, name: name)
    }

    private func open(_ made: Made, in window: Workspace) async throws -> EditorViewModel {
        let editor = try #require(await window.open(path: made.path, name: made.name))
        try await ready(editor)
        return editor
    }

    private func ready(_ editor: EditorViewModel) async throws {
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
    }

    private func write(in editor: EditorViewModel) async { await editor.placeElement(ElementDrawing(ink: strokeDrawing(strokes: 1), layers: []), assets: [:]) }
    private func strokes(in editor: EditorViewModel) -> Int { editor.notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count ?? -1 }

    private func saved(_ made: Made, in app: AppDesk) async throws -> Int {
        let store = try await app.library.store.package(at: made.path), index = try await store.load().index
        guard case .ready(let content) = await Notebook.decode(try await store.loadPage(index.pageIDs[0])) else { return -1 }
        return content.ink.strokes.count
    }

    // MARK: Asked for twice, or on the way out

    @Test("Settings goes with whatever is up over it")
    func settingsGoesWithWhatIsOverIt() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene), root = UIViewController(), anchor = SettingsAnchor()
        window.windowLevel = .alert + 1
        window.rootViewController = root
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        root.addChild(anchor)
        root.view.addSubview(anchor.view)
        anchor.didMove(toParent: root)
        let coordinator = SettingsPresenterCoordinator()
        coordinator.anchor = anchor
        for _ in 0..<2 {
            coordinator.wanted = true
            coordinator.content = AnyView(Color.clear)
            coordinator.presentIfWanted()
            let host = try #require(coordinator.host)
            try await waitUntil { root.presentedViewController === host && !host.isBeingPresented }
            let alert = UIAlertController(title: "Disconnect?", message: nil, preferredStyle: .alert)
            host.present(alert, animated: false)
            try await waitUntil { host.presentedViewController === alert && !alert.isBeingPresented }
            coordinator.wanted = false
            coordinator.dismissIfPresented()
            try await waitUntil(.seconds(5)) { root.presentedViewController == nil }
        }
    }

    @Test("Taking another iPad's changes doesn't bring back a notebook that was left meanwhile, and does one that wasn't")
    func updatingLeavesYouWhereYouWent() async throws {
        try await withWindows { window, _, folder in
            let one = try await notebook("One", in: window.app, folder), two = try await notebook("Two", in: window.app, folder)
            _ = try await open(one, in: window)
            _ = try await open(two, in: window)
            await window.update(tabID: two.id)
            #expect(window.activeTabID == two.id && window.tabs.map(\.id) == [one.id, two.id])
            let updating = Task { await window.update(tabID: two.id) }
            // Each turn of the main actor: it may all be over within a poll's.
            while window.activeTabID == two.id { await Task.yield() }
            window.activeTabID = nil
            await updating.value
            #expect(window.tabs.contains { $0.id == two.id })
            #expect(window.activeTabID == nil)
        }
    }

    @Test("The size of a table stops being asked for as its notebook leaves the front")
    func tablePickerStaysWithItsNotebook() async throws {
        try await withWindows { window, _, folder in
            let one = try await notebook("One", in: window.app, folder), two = try await notebook("Two", in: window.app, folder)
            _ = try await open(one, in: window)
            window.isPickingTable = true
            _ = try await open(two, in: window)
            #expect(!window.isPickingTable)
        }
    }

    @Test("Discard and close goes with the words it was offered beside")
    func discardGoesWithItsWords() async throws {
        try await withWindows { window, _, folder in
            let one = try await notebook("One", in: window.app, folder)
            _ = try await open(one, in: window)
            window.offerToDiscard(try #require(window.tabs.first))
            #expect(window.discardableTabID == one.id)
            window.banner = "That photo couldn't be read."
            #expect(window.discardableTabID == nil)
        }
    }

    // MARK: Off the screen

    @Test("Notebooks on no screen let their pages go, with what was written in them saved, and have them again when they are come to")
    func restOffScreen() async throws {
        try await withWindows { window, _, folder in
            let app = window.app
            var made: [Made] = []
            for name in ["One", "Two", "Three", "Four"] {
                made.append(try await notebook(name, in: app, folder))
                await write(in: try await open(made[made.count - 1], in: window))
            }
            @MainActor func editor(_ n: Int) throws -> EditorViewModel { try #require(app.editor(of: made[n].id)) }
            @MainActor func holds(_ n: Int) throws -> Bool { try editor(n).notebook.state(of: editor(n).currentPageID)?.content != nil }
            let full = PageArrivalBenchmarkTests().footprint()
            // The last two left stay ready.
            app.restOffScreen(keeping: 2)
            try await waitUntil { (try? holds(0)) == false }
            #expect(try holds(1) && holds(2) && holds(3))
            app.restOffScreen(keeping: 0)
            try await waitUntil { (try? holds(1) || holds(2)) == false }
            #expect(try holds(3) && !editor(3).isResting, "the one in front")
            print("RESTING memory: \(full >> 20) MB with four notebooks held, \(PageArrivalBenchmarkTests().footprint() >> 20) with one")
            #expect(try await saved(made[0], in: app) == 1)
            // At Home, none is in front.
            window.activeTabID = nil
            window.staged = nil
            app.restOffScreen(keeping: 0)
            try await waitUntil { (try? holds(3)) == false }
            for n in made.indices {
                window.activeTabID = made[n].id
                let editor = try editor(n)
                #expect(!editor.isResting)
                try await ready(editor)
                #expect(strokes(in: editor) == 1)
                await write(in: editor)
                #expect(strokes(in: editor) == 2)
            }
        }
    }

    // MARK: One owner

    @Test("A tab goes where it would be under the finger, and so not back again where one is wider")
    func tabPlaces() {
        let frames = TabFrames(), (wide, narrow) = (NotebookID(), NotebookID())
        func lay(_ first: NotebookID, _ width: CGFloat, _ second: NotebookID, _ other: CGFloat) {
            frames.cells[.init(tab: first, isOnChrome: true)] = CGRect(x: 0, y: 0, width: width, height: 40)
            frames.cells[.init(tab: second, isOnChrome: true)] = CGRect(x: width, y: 0, width: other, height: 40)
        }
        lay(wide, 200, narrow, 50)
        frames.finger = CGPoint(x: 190, y: 20)
        #expect(frames.place(of: narrow, among: [wide, narrow], isOnChrome: true) == nil, "it would be left behind the finger")
        frames.finger = CGPoint(x: 40, y: 20)
        #expect(frames.place(of: narrow, among: [wide, narrow], isOnChrome: true) == 0)
        lay(narrow, 50, wide, 200)
        #expect(frames.place(of: narrow, among: [narrow, wide], isOnChrome: true) == nil, "and stays there")
        frames.finger = CGPoint(x: 210, y: 20)
        #expect(frames.place(of: narrow, among: [narrow, wide], isOnChrome: true) == 1)
        #expect(frames.place(of: narrow, among: [narrow, wide], isOnChrome: false) == nil, "Home's row is another")
    }

    @Test("Open notebooks are put in order, renamed while they are open, and all but one closed")
    func tabs() async throws {
        try await withWindows { window, _, folder in
            var made: [Made] = []
            for name in ["One", "Two", "Three"] { made.append(try await notebook(name, in: window.app, folder)) }
            for one in made { _ = try await open(one, in: window) }
            @MainActor func names() -> [String] { window.tabs.map(\.name) }
            #expect(names() == ["One", "Two", "Three"])
            window.moveTab(made[0].id, to: 2)
            #expect(names() == ["Two", "Three", "One"] && window.activeTabID == made[2].id, "the one in front stays")
            window.moveTab(made[0].id, to: 0)
            window.moveTab(made[0].id, to: 3)
            #expect(names() == ["One", "Two", "Three"], "past the end is nowhere")

            window.rename(made[1].id, to: "Tides")
            try await waitUntil { names() == ["One", "Tides", "Three"] }
            #expect(window.app.library.path(of: made[1].id)?.hasSuffix("Tides") == true || window.app.library.path(of: made[1].id)?.contains("Tides") == true)
            window.rename(made[1].id, to: "Three")
            try await waitUntil { window.banner != nil }
            #expect(names() == ["One", "Tides", "Three"] && window.browser.refusal == nil, "a name that is taken is refused where the person is")

            await window.closeOthers(than: made[1].id)
            #expect(names() == ["Tides"])
        }
    }

    @Test("A setting changed in one window is changed in the other, and what is a window's is not")
    func settings() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, theme = left.choice, layout = left.editorChrome.layout, home = left.browser.options, stamp = left.dateStamp
            defer {
                app.choose(theme)
                app.homeOptions.value = home
                app.chooseDateStamp(stamp)
            }
            let next = try #require(Theme.presets.map { ThemeChoice.preset($0.id) }.first { $0 != theme })
            app.choose(next)
            #expect(left.choice == next && right.choice == next && left.theme == right.theme)
            left.browser.options.layout = home.layout == .grid ? .list : .grid
            #expect(right.browser.options == left.browser.options && right.browser.options != home)
            #expect(left.palette === right.palette && left.pencil === right.pencil && left.library === right.library && left.recordings === right.recordings)
            #expect(left.editorChrome.layout == layout && right.editorChrome.layout == layout)

            let one = try await notebook("One", in: app, folder)
            _ = try await open(one, in: left)
            left.isSettingsShown = true
            left.browser.searchText = "tides"
            left.banner = "Only here"
            #expect(right.activeTabID == nil && !right.isSettingsShown && right.browser.searchText.isEmpty && right.banner == nil)
            (left.isSettingsShown, left.browser.searchText, left.banner) = (false, "", nil)
        }
    }

    @Test("A notebook asked for in another window comes to the front where it is, on the page asked for, and is never open twice")
    func onceOnly() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, one = try await notebook("One", in: app, folder), two = try await notebook("Two", in: app, folder)
            let editor = try await open(one, in: left)
            _ = try await open(two, in: left)
            _ = try await editor.notebook.addPage(at: .last, geometry: .letter, paper: .drawn(PageTemplate(.lined)))
            editor.binding.drain()
            left.isSettingsShown = true
            #expect(left.activeTabID == two.id)
            #expect(await right.open(path: one.path, name: one.name) === editor)
            #expect(left.activeTabID == one.id && !left.isSettingsShown && right.tabs.isEmpty && right.activeTabID == nil && right.banner == nil)
            left.showLibrary()
            let last = try #require(editor.notebook.pageIDs.last), screen = try LaidOutScreen(RootView(), in: left, size: CGSize(width: 834, height: 1194))
            right.show(last, of: one.id)
            try await waitUntil { left.activeTabID == one.id && editor.currentPageID == last }
            screen.close()
            #expect(right.tabs.isEmpty && app.tabs.count == 2)

            // Both at the same moment, over and over: one tab, one owner.
            for round in 0..<8 {
                let made = try await notebook("Race \(round)", in: app, folder)
                async let here = left.open(path: made.path, name: made.name)
                async let there = right.open(path: made.path, name: made.name)
                let (a, b) = await (here, there)
                #expect(a != nil && a === b, "round \(round)")
                #expect(app.tabs.filter { $0.id == made.id }.count == 1 && left.banner == nil && right.banner == nil, "round \(round)")
            }
        }
    }

    // MARK: From window to window

    @Test("The only notebook goes back into its cover before it is closed, stays when it is asked for again on the way, and opens again while it is saved")
    func closesFromTheScreen() async throws {
        try await withWindows { window, _, folder in
            let app = window.app, one = try await notebook("One", in: app, folder), two = try await notebook("Two", in: app, folder)
            let editor = try await open(one, in: window)
            await write(in: editor)
            // What the stage says of what is on screen, said by hand.
            window.staged = one.id
            var closing = Task { await window.close(tabID: one.id) }
            try await waitUntil { window.activeTabID == nil }
            try? await Task.sleep(for: .milliseconds(200))
            #expect(window.tabs.map(\.id) == [one.id] && window.tabsAtHome.isEmpty && !window.isClosing(one.id), "it has its canvas until it is there")
            #expect(await window.open(path: one.path, name: one.name) === editor)
            await closing.value
            #expect(window.activeTabID == one.id && window.tabsAtHome.map(\.id) == [one.id] && strokes(in: editor) == 1)

            closing = Task { await window.close(tabID: one.id) }
            try await waitUntil { window.activeTabID == nil }
            window.staged = nil
            try await waitUntil { window.tabs.isEmpty || window.isClosing(one.id) }
            let again = try #require(await window.open(path: one.path, name: one.name))
            await closing.value
            try await ready(again)
            #expect(again !== editor && window.activeTabID == one.id && window.tabs.map(\.id) == [one.id] && strokes(in: again) == 1)

            // With another open, that one takes its place, and Home is not seen.
            _ = try await open(two, in: window)
            window.staged = two.id
            closing = Task { await window.close(tabID: two.id) }
            try await waitUntil { window.activeTabID != two.id }
            #expect(window.activeTabID == one.id && window.tabs.count == 2)
            window.staged = one.id
            await closing.value
            #expect(window.tabs.map(\.id) == [one.id] && window.activeTabID == one.id)
            window.staged = nil
        }
    }

    @Test("A tab goes over with what isn't saved, its undo and its place, back and forth, and is what is saved in the end")
    func moves() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, one = try await notebook("One", in: app, folder), two = try await notebook("Two", in: app, folder)
            _ = try await open(two, in: left)
            let editor = try await open(one, in: left)
            for _ in 0..<3 { await write(in: editor) }
            #expect(strokes(in: editor) == 3 && editor.notebook.isDirty)
            left.move(one.id, to: right)
            #expect(right.activeTabID == one.id && right.tabs.map(\.id) == [one.id] && left.tabs.map(\.id) == [two.id] && left.activeTabID == two.id)
            #expect(right.activeTab?.editor === editor && strokes(in: editor) == 3)
            editor.undo()
            #expect(strokes(in: editor) == 2)
            editor.redo()
            #expect(strokes(in: editor) == 3)
            await left.take(one.id)
            #expect(left.activeTabID == one.id && right.tabs.isEmpty && right.activeTabID == nil)
            await write(in: editor)
            // What the tab asks of a window it asks of the one it is in.
            right.banner = nil
            await right.take(one.id)
            await write(in: editor)
            await right.close(tabID: one.id)
            #expect(try await saved(one, in: app) == 5)
            // Dragged from the other window, wherever it is let go of, and not
            // when it is this one's own.
            let page = UUID(), window = UUID()
            app.draggedTab = two.id
            left.tab(isOver: true, page)
            #expect(left.tabOver.isEmpty && !left.takeDraggedTab() && left.tabs.map(\.id) == [two.id])
            right.tab(isOver: true, window)
            right.tab(isOver: true, page)
            right.tab(isOver: false, window)
            #expect(right.tabOver == [page])
            #expect(right.takeDraggedTab() && right.tabOver.isEmpty && app.draggedTab == nil)
            for _ in 0..<200 where right.tabs.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(right.activeTabID == two.id && left.tabs.isEmpty)
            right.move(two.id, to: left)
            // To itself, or one it doesn't have, is nothing.
            left.move(two.id, to: left)
            right.move(two.id, to: left)
            #expect(left.tabs.map(\.id) == [two.id])
        }
    }

    @Test("Moved while both windows are on the glass, the page is in the one it went to, whole and at once, and Home is in the other")
    func movesOnTheGlass() async throws {
        try await withWindows { left, right, folder in
            let one = try await notebook("One", in: left.app, folder), size = CGSize(width: 834, height: 1194)
            let editor = try await open(one, in: left)
            for _ in 0..<3 { await write(in: editor) }
            let a = try LaidOutScreen(RootView(), in: left, size: size), b = try LaidOutScreen(RootView(), in: right, size: size)
            defer {
                a.close()
                b.close()
            }
            @MainActor func isDrawn(in screen: LaidOutScreen) -> Bool { editor.canvasHost.viewIfLoaded?.window === screen.window && editor.partShown != nil }
            try await waitUntil { isDrawn(in: a) }
            for round in 0..<6 {
                let (from, to, here) = round.isMultiple(of: 2) ? (left, right, b) : (right, left, a)
                await to.take(one.id)
                #expect(to.activeTabID == one.id && from.tabs.isEmpty, "round \(round)")
                try await waitUntil { isDrawn(in: here) }
                await write(in: editor)
                #expect(strokes(in: editor) == 4 + round, "round \(round)")
                editor.undo()
                editor.redo()
                // In the middle of the way in, too.
                if round == 3 { left.move(one.id, to: right); right.move(one.id, to: left) }
            }
            try await waitUntil { isDrawn(in: a) }
            #expect(strokes(in: editor) == 9)
            let labels = try await b.elements().map(\.label)
            #expect(!labels.contains("Undo"), "Home, with no bar over it: \(labels)")
        }
    }

    @Test("Pages let go of in the notebook in another window are copied there, first, last or between, as one step, and only where they can go")
    func pages() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, one = try await notebook("One", in: app, folder), two = try await notebook("Two", in: app, folder)
            let source = try await open(one, in: left), target = try await open(two, in: right)
            await write(in: source)
            let page = source.currentPageID, first = target.currentPageID, blank = source.notebook.appendPage(after: page)
            @MainActor func listed() -> [PageID] { target.notebook.pageIDs }
            @MainActor func strokes(on page: PageID) async -> Int? { await target.notebook.revision(of: page)?.content.ink.strokes.count }
            func hand(_ notebook: NotebookID, _ pages: PageID...) -> DraggedPages { DraggedPages(notebook: notebook, held: pages[0], all: pages) }

            await right.drop(hand(one.id, page), in: target, before: nil)?.value
            #expect(listed().count == 2 && listed()[0] == first && source.notebook.pageIDs == [page, blank])
            // Two together, in the order they stand in whichever is in the hand.
            await right.drop(hand(one.id, blank, page), in: target, before: first)?.value
            let all = listed()
            #expect(all.count == 4 && all[2] == first)
            var written: [Int?] = []
            for page in all { written.append(await strokes(on: page)) }
            #expect(written == [1, 0, 0, 1])
            target.undo()
            #expect(listed() == Array(all[2...]), "one undo for both")
            target.redo()
            #expect(listed() == all && source.notebook.pageIDs == [page, blank])

            // Its own move, and those of a notebook that is not open do nothing.
            #expect(right.drop(hand(two.id, first), in: target, before: nil) == nil && listed().last == first && listed().count == 4)
            #expect(right.drop(hand(NotebookID(), page), in: target, before: nil) == nil)
            app.draggedPages = hand(one.id, page)
            #expect(right.pagesInHand(for: target) == app.draggedPages && left.pagesInHand(for: source) == app.draggedPages)
            // A whiteboard and a notebook take nothing from each other.
            let board = try await app.library.store.createWhiteboard(named: "Board", in: folder, ground: .blank)
            _ = try await app.library.tree()
            let drawn = try #require(await left.open(path: board.relativePath, name: "Board"))
            #expect(right.pagesInHand(for: drawn) == nil)
            await drawn.takePages([first], from: target, before: nil)
            app.draggedPages = hand(board.notebookID ?? NotebookID(), drawn.currentPageID)
            #expect(right.pagesInHand(for: target) == nil)
            await target.takePages([drawn.currentPageID], from: drawn, before: nil)
            #expect(listed().count == 4 && drawn.pageCount == 1 && target.lastContentError == nil)
            // Locked and shut, nothing comes out of it.
            app.draggedPages = hand(one.id, page)
            try await app.library.setLocked(one.id, true)
            app.library.locks.lock(one.id)
            left.showLibrary()
            #expect(!app.library.locks.isOpen(one.id) && right.pagesInHand(for: target) == nil)
            #expect(right.drop(hand(one.id, page), in: target, before: nil) == nil)
        }
    }

    // MARK: Closing and coming back

    @Test("A window that closes saves and closes what it had, and the same notebook asked for meanwhile elsewhere opens with all of it")
    func closing() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, one = try await notebook("One", in: app, folder), two = try await notebook("Two", in: app, folder)
            _ = try await open(two, in: left)
            let editor = try await open(one, in: right)
            for _ in 0..<4 { await write(in: editor) }
            right.isSettingsShown = true
            app.closed(right)
            let again = try #require(await left.open(path: one.path, name: one.name))
            try await ready(again)
            #expect(again !== editor && strokes(in: again) == 4 && left.activeTabID == one.id)
            // It was the other's to be kept: this one is without a scene too.
            #expect(right.tabs.isEmpty && right.leaving == nil && !right.isSettingsShown)
            await left.close(tabID: one.id)
            #expect(try await saved(one, in: app) == 4)
        }
    }

    @Test("What a window had open is kept by what it is, and opened again but for what is gone, open elsewhere or unreadable")
    func restoring() async throws {
        let record = WindowRecord(notebooks: [NotebookID(), NotebookID()], front: NotebookID())
        #expect(WindowRecord(record.info) == record)
        #expect(PropertyListSerialization.propertyList(record.info, isValidFor: .binary), "the system keeps no other")
        #expect(WindowRecord(nil) == nil && WindowRecord([:]) == nil && WindowRecord(["notebooks": 3]) == nil && WindowRecord(["notebooks": ["x"]]) == nil)

        try await withWindows { left, right, folder in
            let app = left.app
            var all: [Made] = []
            for name in ["One", "Two", "Three", "Four", "Gone"] { all.append(try await notebook(name, in: app, folder, locked: name == "Four")) }
            _ = try await open(all[2], in: left)
            _ = try await app.library.store.trash(at: all[4].path)
            await app.refreshIdentities()
            owner.answers = [.canceled]
            // Renamed since: it is known by what it is.
            let renamed = try await app.library.rename(at: all[1].path, to: "Second")
            await app.refreshIdentities()
            await right.restore(WindowRecord(notebooks: all.map(\.id) + [NotebookID()], front: all[1].id))
            #expect(right.tabs.map(\.id) == [all[0].id, all[1].id, all[3].id] && right.activeTabID == all[1].id)
            #expect(right.tabs[1].path == renamed.relativePath && right.tabs[1].name == "Second" && right.banner == nil)
            #expect(!app.library.locks.isOpen(all[3].id) && owner.asked.isEmpty, "locked and not in front: nobody is asked, and it is shut")
            #expect(left.tabs.map(\.id) == [all[2].id])
            // Again is nothing more.
            await right.restore(WindowRecord(notebooks: all.map(\.id), front: all[0].id))
            #expect(right.tabs.count == 3 && right.activeTabID == all[1].id)
        }
    }

    @Test("An app that ended while it opened its windows' notebooks opens on Home the next time, and only that once")
    func endedWhileRestoring() async throws {
        try await withWindows { left, _, folder in
            let store = PreferenceDefaults<WindowsRecord>(key: "tn.windows", .standard), one = try await notebook("One", in: left.app, folder)
            await left.app.restore(WindowRecord(notebooks: [one.id], front: one.id), in: left)
            #expect(left.activeTabID == one.id && store.load()?.isRestoring == false)
            await left.close(tabID: one.id)
            store.save(WindowsRecord(isRestoring: true))
            let next = AppDesk(), window = Workspace(app: next)
            await next.restore(WindowRecord(notebooks: [one.id], front: one.id), in: window)
            #expect(window.tabs.isEmpty && store.load()?.isRestoring == false)
            let after = AppDesk(), last = Workspace(app: after)
            await after.restore(WindowRecord(notebooks: [one.id], front: one.id), in: last)
            #expect(last.activeTabID == one.id)
            await last.close(tabID: one.id)
        }
    }

    // MARK: Locks

    @Test("A locked notebook open in one window is in no other: not its cards, its cover, a search, or the app switcher")
    func locked() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, locks = app.library.locks, journal = try await notebook("Journal", in: app, folder, locked: true)
            let plain = try await notebook("Plain", in: app, folder)
            owner.answers = [.owner]
            _ = try await open(plain, in: right)
            _ = try await open(journal, in: left)
            #expect(locks.isOpen(journal.id) && left.hidesInSwitcher && !right.hidesInSwitcher)
            #expect(!locks.mayShow(journal.id) && right.lockedInFront == nil)
            // Asked for in the other window, the one that has it comes: nobody is
            // asked twice.
            let asked = owner.asked.count
            #expect(await right.open(path: journal.path, name: journal.name) != nil)
            #expect(owner.asked.count == asked && right.activeTabID == plain.id && !right.tabs.contains { $0.id == journal.id })
            // Taken over, it is not out of front for a moment.
            locks.choose(.atOnce)
            left.move(journal.id, to: right)
            #expect(locks.isOpen(journal.id) && right.hidesInSwitcher && !left.hidesInSwitcher && owner.asked.count == asked)
            // That window goes from the screen, and the other is still there.
            right.scenePhaseChanged(.background)
            #expect(!locks.isOpen(journal.id) && right.lockedInFront?.id == journal.id)
            owner.answers = [.canceled]
            right.scenePhaseChanged(.active)
            try await waitUntil { owner.asked.count > asked }
            app.lockDesk.finish(.no)
            #expect(!locks.isOpen(journal.id))
        }
    }

    @Test("In Review, a locked deck is a name with a lock in every window but the one its notebook is open in")
    func lockedCards() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, locks = app.library.locks, line = ElementDrawing(ink: strokeDrawing(strokes: 1), layers: [])
            let journal = try await notebook("Journal", in: app, folder, locked: true), plain = try await notebook("Plain", in: app, folder)
            for made in [journal, plain] { try await app.library.store.keep(Flashcard(question: line, answer: line, page: nil, made: 1), in: made.id) }
            _ = try await open(journal, in: left)
            await app.cards.reload()
            #expect(left.decks.contains { $0.id == journal.id } && !left.lockedDecks.contains { $0.id == journal.id })
            #expect(!right.decks.contains { $0.id == journal.id } && right.lockedDecks.contains { $0.id == journal.id })
            right.browser.section = .review
            right.sit()
            #expect(right.sitting != nil && right.sitting?.deck != journal.id)
            // Gone through where its notebook is, it is not in the other.
            left.sit(with: journal.id)
            #expect(left.sitting?.deck == journal.id && right.sitting == nil && !right.hidesInSwitcher)
            right.openReview(journal.id)
            try await waitUntil { left.isInReview && left.sitting?.deck == journal.id }
            #expect(left.hidesInSwitcher && right.sitting == nil && locks.isOpen(journal.id))
            left.browser.section = .documents
            left.rise()
            locks.lock(journal.id)
            #expect(right.sitting?.deck != journal.id && !right.decks.contains { $0.id == journal.id })
            right.browser.section = .documents
            right.rise()
            #expect(app.cards.sitting == nil)
        }
    }

    @Test("A question is over the window it was asked in alone, and one asked elsewhere takes its place")
    func asking() async throws {
        try await withWindows { left, right, folder in
            let desk = left.app.lockDesk, one = try await notebook("One", in: left.app, folder, locked: true), two = try await notebook("Two", in: left.app, folder, locked: true)
            owner.answers = [.canceled]
            let first = Task { await left.open(path: one.path, name: one.name) }
            try await waitUntil { desk.window(in: left) != nil }
            #expect(desk.window(in: right) == nil)
            let second = Task { await right.open(path: two.path, name: two.name) }
            try await waitUntil { desk.window(in: right) != nil }
            #expect(desk.window(in: left) == nil)
            #expect(await first.value == nil && left.tabs.isEmpty)
            // Its window closes, and the question goes with it.
            left.app.closed(right)
            #expect(await second.value == nil)
            try await waitUntil { right.leaving == nil }
            #expect(desk.window == nil && !desk.isAsking)
        }
    }

    // MARK: The window in front

    @Test("What a Pencil does is for the window it was last on, and a menu's row for another window is there only where there can be one")
    func inFront() async throws {
        try await withWindows { left, right, folder in
            let app = left.app
            left.scenePhaseChanged(.active)
            right.scenePhaseChanged(.active)
            #expect(app.front === right && app.pencilsWindow === right)
            left.scenePhaseChanged(.active)
            #expect(app.front === left)
            _ = try await open(try await notebook("One", in: app, folder), in: left)
            _ = try await open(try await notebook("Two", in: app, folder), in: right)
            #expect(app.pencilsWindow === app.front, "on neither yet")
            right.scenePhaseChanged(.background)
            left.scenePhaseChanged(.inactive)
            #expect(app.phase == .inactive)
            left.scenePhaseChanged(.background)
            #expect(app.phase == .background)
            left.scenePhaseChanged(.active)
            #expect(app.phase == .active && right.phase == .background)
        }
        var moment = MenuAction.Moment(isWhiteboard: false, tabs: 1)
        for row in [MenuAction.newWindow, .openInNewWindow] { #expect(!row.isThere(in: moment) && !row.isOffered(in: moment)) }
        moment.hasWindows = true
        for row in [MenuAction.newWindow, .openInNewWindow] { #expect(row.isThere(in: moment) && row.isOffered(in: moment)) }
        moment.isShut = true
        #expect(MenuAction.newWindow.isOffered(in: moment) && !MenuAction.openInNewWindow.isOffered(in: moment))
        #expect(MenuAction.newWindow.isOffered(in: MenuAction.Moment(hasWindows: true)) && !MenuAction.openInNewWindow.isOffered(in: MenuAction.Moment(hasWindows: true)))
    }

    @Test("The app may have more than one window, each scene has its own, and the activity that asks for one says which notebook")
    func scenes() throws {
        let manifest = try #require(Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any])
        #expect(manifest["UIApplicationSupportsMultipleScenes"] as? Bool == true)
        #expect((Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String])?.contains(WindowScene.activity) == true)
        let scene = try #require(UIApplication.shared.ownScenes.first), app = try #require(AppDesk.ofTheApp)
        #expect(scene.delegate is WindowScene || app.windows.contains { $0.scene === scene }, "\(String(describing: scene.delegate))")
        #expect(app.windows.contains { $0.scene === scene }, "the scene and its window know each other")
        let id = NotebookID()
        #expect(WindowScene.notebook(in: WindowScene.activity(with: id)) == id && WindowScene.notebook(in: WindowScene.activity(with: nil)) == nil)
        #expect(WindowScene.notebook(in: NSUserActivity(activityType: "com.apple.corespotlightitem")) == nil)
        // The probe finds the scene of whatever has the keyboard.
        let window = UIWindow(windowScene: scene), field = UITextField(frame: CGRect(x: 0, y: 0, width: 100, height: 40)), root = UIViewController()
        window.rootViewController = root
        root.view.addSubview(field)
        window.makeKeyAndVisible()
        #expect(field.becomeFirstResponder() && UIApplication.shared.sceneWithKeyboard === scene && UIApplication.shared.sceneInFront === scene)
        field.resignFirstResponder()
        window.isHidden = true
    }

    // MARK: Whatever is done

    @Test("Opened, moved, written in, closed and brought back at random in three windows, every stroke is saved and no notebook is ever in two", arguments: 0..<3)
    func abuse(seed: UInt64) async throws {
        try await withWindows { left, right, folder in
            struct Dice: RandomNumberGenerator {
                var state: UInt64
                mutating func next() -> UInt64 { state ^= state << 13; state ^= state >> 7; state ^= state << 17; return state }
            }
            var dice = Dice(state: (seed + 11) &* 0x9E37_79B9_7F4A_7C15), written: [NotebookID: Int] = [:], tasks: [Task<Void, Never>] = []
            let app = left.app, locks = app.library.locks, desk = app.lockDesk
            var windows = [left, right, Workspace(app: app)], all: [Made] = []
            for name in ["One", "Two", "Three", "Four"] { all.append(try await notebook(name, in: app, folder, locked: name == "Four")) }
            for step in 0..<150 {
                let one = all.randomElement(using: &dice)!, window = windows.randomElement(using: &dice)!, other = windows.randomElement(using: &dice)!
                owner.answers = [[.owner, .owner, .canceled].randomElement(using: &dice)!]
                switch Int.random(in: 0..<16, using: &dice) {
                case 0...3: tasks.append(Task { await window.open(path: one.path, name: one.name) })
                case 4, 5: tasks.append(Task { await window.take(one.id) })
                case 6...9:
                    guard let tab = window.activeTab, locks.isOpen(tab.id), !window.isClosing(tab.id) else { break }
                    for _ in 0..<200 where tab.editor.notebook.state(of: tab.editor.currentPageID)?.content == nil { try await Task.sleep(for: .milliseconds(5)) }
                    let before = strokes(in: tab.editor)
                    guard before >= 0, app.editor(of: tab.id) === tab.editor, app.window(holding: tab.id)?.isClosing(tab.id) == false else { break }
                    await write(in: tab.editor)
                    if app.window(holding: tab.id)?.isClosing(tab.id) == false {
                        if strokes(in: tab.editor) == before + 1 { written[tab.id, default: 0] += 1 }
                    } else if let made = all.first(where: { $0.id == tab.id }) {
                        // It began to close in the middle of that, so which of the
                        // two came first is for the library to say.
                        for _ in 0..<400 where app.editor(of: tab.id) === tab.editor { try await Task.sleep(for: .milliseconds(5)) }
                        written[tab.id] = try await saved(made, in: app)
                    }
                case 10: if let tab = window.tabs.randomElement(using: &dice), !window.isGone, !other.isGone { window.move(tab.id, to: other) }
                case 11: if let tab = window.tabs.randomElement(using: &dice) { tasks.append(Task { await window.close(tabID: tab.id) }) }
                case 12: window.showLibrary()
                case 13: window.scenePhaseChanged([.active, .inactive, .background].randomElement(using: &dice)!)
                case 14:
                    // It closes, and another opens in its place with what it had.
                    guard !window.isGone, let at = windows.firstIndex(where: { $0 === window }) else { break }
                    let record = WindowRecord(notebooks: window.tabs.map(\.id), front: window.activeTabID)
                    app.closed(window)
                    let next = Workspace(app: app)
                    windows[at] = next
                    tasks.append(Task { await next.restore(record) })
                default: if let id = window.activeTabID { window.undoOnce(id, &written) }
                }
                if desk.window != nil { desk.finish(.no) }
                if Bool.random(using: &dice) { try await Task.sleep(for: .milliseconds(3)) }
                let open = app.tabs.map(\.id)
                #expect(Set(open).count == open.count, "step \(step): one of them is open twice")
                for window in app.windows where !window.isGone {
                    #expect(window.activeTabID == nil || window.activeTab != nil, "step \(step): in front and not there")
                    for tab in window.tabs { #expect(tab.seat.window === window, "step \(step)") }
                }
            }
            let settling = Task { @MainActor in
                for task in tasks { await task.value }
            }
            var isSettled = false
            Task {
                await settling.value
                isSettled = true
            }
            try await waitUntil {
                if desk.window != nil { desk.finish(.no) }
                return isSettled && app.windows.allSatisfy { $0.leaving == nil }
            }
            for window in app.windows { for tab in window.tabs { await window.close(tabID: tab.id) } }
            #expect(app.tabs.isEmpty)
            for made in all {
                let kept = try await saved(made, in: app)
                #expect(kept == written[made.id] ?? 0, "\(made.name)")
            }
            for window in windows { app.remove(window) }
        }
    }

    // MARK: What it costs

    @Test("Two notebooks on the glass at once: what a second canvas costs, beside a second tab that is not seen")
    func memory() async throws {
        try await withWindows { left, right, folder in
            let app = left.app, bench = PageArrivalBenchmarkTests()
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            var screens: [UIWindow] = []
            @MainActor func show(_ editor: EditorViewModel, at x: CGFloat) async throws {
                let window = UIWindow(windowScene: scene)
                window.rootViewController = editor.canvasHost
                window.isHidden = false
                window.frame = CGRect(x: x, y: 0, width: 410, height: 1100)
                window.layoutIfNeeded()
                screens.append(window)
                #expect(await editor.readyToPose())
            }
            let one = try await open(try await notebook("One", in: app, folder), in: left), two = try await open(try await notebook("Two", in: app, folder), in: right)
            for editor in [one, two] { for _ in 0..<20 { await write(in: editor) } }
            /// A simulator charges the process for no texture, so what the page is
            /// drawn in is counted: every frame of every layer the GPU draws.
            @MainActor func glass(in layer: CALayer) -> Int {
                let own = (layer as? CAMetalLayer).map { Int($0.drawableSize.width * $0.drawableSize.height) * 4 * $0.maximumDrawableCount } ?? 0
                return own + (layer.sublayers ?? []).reduce(0) { $0 + glass(in: $1) }
            }
            @MainActor func used() -> (own: Int, glass: Int) { (Int(bench.footprint() >> 20), screens.reduce(0) { $0 + glass(in: $1.layer) } >> 20) }
            let none = used()
            try await show(one, at: 0)
            let single = used()
            try await show(two, at: 424)
            let both = used()
            print("WINDOWS memory: \(none.own) MB with neither shown, \(single.own) with one, \(both.own) with both; the glass is \(single.glass) MB with one, \(both.glass) with both")
            #expect(single.glass > 0 && both.glass > single.glass && both.glass <= single.glass * 2 + 1, "one page's worth for each window and no more")
            for window in screens {
                window.isHidden = true
                window.rootViewController = nil
            }
        }
    }
}

private extension Workspace {
    /// Undoes one stroke, and counts it.
    func undoOnce(_ id: NotebookID, _ written: inout [NotebookID: Int]) {
        guard !isClosing(id), let editor = activeTab?.editor, library.locks.isOpen(id) else { return }
        func count() -> Int { editor.notebook.state(of: editor.currentPageID)?.content?.ink.strokes.count ?? 0 }
        let before = count()
        editor.undo()
        written[id, default: 0] += count() - before
    }
}
