import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Presenting in the app: what the other screen may have and when, where the
/// controls stand at every size, and what a lock does to it
/// (`Docs/Contract.md`, *Presenting*).
@Suite("Presenting in the app", .serialized)
@MainActor
struct PresentTests {
    private static let sizes = [
        CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210), CGSize(width: 390, height: 1210), CGSize(width: 605, height: 834), CGSize(width: 1366, height: 1024),
    ]

    /// A workspace with two notebooks of its own open in it, taken away after.
    private func withTalk(_ body: @MainActor (Workspace, EditorViewModel, _ other: NotebookID) async throws -> Void) async throws {
        UserDefaults.standard.removeObject(forKey: "tn.present")
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        let workspace = Workspace(), store = workspace.library.store
        workspace.lockDesk.use(ScriptedOwner())
        let folder = try await store.createFolder(named: "Talks \(UUID().uuidString.prefix(6))", in: "")
        let other = try await store.createNotebook(named: "Other", in: folder.relativePath), talk = try await store.createNotebook(named: "Talk", in: folder.relativePath)
        _ = try await workspace.library.tree()
        var failure: (any Error)?
        do {
            _ = try #require(await workspace.open(path: other.relativePath, name: "Other"))
            let editor = try #require(await workspace.open(path: talk.relativePath, name: "Talk"))
            try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
            try await body(workspace, editor, try #require(other.notebookID))
        } catch { failure = error }
        workspace.present.stop()
        workspace.lockDesk.finish(.no)
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await store.deletePermanently(try await store.trash(at: folder.relativePath))
        UserDefaults.standard.removeObject(forKey: "tn.present")
        if let failure { throw failure }
    }

    // MARK: What the other screen may have

    @Test("A page is shown only while its notebook is in front, the app is here and it has no lock; everything is the system's to mirror")
    func decision() {
        for mode in PresentMode.allCases {
            for bits in 0..<8 {
                let (front, here, may) = (bits & 1 != 0, bits & 2 != 0, bits & 4 != 0)
                let shows = OtherScreen.shows(mode, isInFront: front, isAppHere: here, mayShow: may)
                #expect(shows == (mode == .everything ? .mirror : front && here && may ? .page : .blank), "\(mode) \(bits)")
            }
        }
    }

    @Test("Home, another notebook and the app leaving turn it black at once, coming back brings the page, and closing the notebook ends it")
    func leaving() async throws {
        try await withTalk { workspace, editor, other in
            let desk = workspace.present, talk = editor.notebookID
            #expect(!desk.isOn && editor.audience == nil && desk.shows == .mirror)
            workspace.perform(.present)
            #expect(desk.isPresenting(talk) && desk.shows == .page && editor.audience == AudienceSetup(showsWholePage: false, isBlank: false))
            #expect(UIApplication.shared.isIdleTimerDisabled)
            // Each in the same pass, before a frame of what comes.
            workspace.activeTabID = other
            #expect(desk.shows == .blank && editor.audience?.isBlank == true && desk.isOn)
            workspace.activeTabID = talk
            #expect(desk.shows == .page && editor.audience?.isBlank == false)
            workspace.showLibrary()
            #expect(desk.shows == .blank)
            workspace.activeTabID = talk
            workspace.scenePhaseChanged(.background)
            #expect(desk.shows == .blank)
            workspace.scenePhaseChanged(.active)
            #expect(desk.shows == .page)
            workspace.perform(.presentMode(.wholePage))
            #expect(editor.audience?.showsWholePage == true && workspace.holds(.presentMode(.wholePage)) == true)
            await workspace.close(tabID: talk)
            #expect(!desk.isOn && !UIApplication.shared.isIdleTimerDisabled)
        }
    }

    @Test("One with a lock is never presented; a lock put on what is presented ends it at once; while everything is shown no locked one opens and the open ones lock")
    func locks() async throws {
        try await withTalk { workspace, editor, other in
            let desk = workspace.present, locks = workspace.library.locks, talk = editor.notebookID
            desk.begin(talk)
            try await workspace.library.setLocked(talk, true)
            #expect(!desk.isOn && editor.audience == nil)
            desk.begin(talk)
            #expect(!desk.isOn && !MenuAction.present.isOffered(in: workspace.moment(for: .present)))
            try await workspace.library.setLocked(talk, false)

            // Another that is locked and open: it locks as everything is shown.
            try await workspace.library.setLocked(other, true)
            locks.open(other)
            workspace.activeTabID = talk
            desk.begin(talk)
            desk.choose(.everything)
            #expect(desk.keepsLockedShut && desk.shows == .mirror && editor.audience?.isBlank == true)
            try await waitUntil { !locks.isOpen(other) }
            #expect(await !workspace.lockDesk.letIn(to: other, named: "Other"))
            #expect(workspace.banner == LockWords.onScreen && workspace.lockDesk.window == nil)
            workspace.activeTabID = other
            await workspace.lockDesk.openFront()
            #expect(!locks.isOpen(other))
            desk.stop()
            workspace.banner = nil
            try await workspace.library.setLocked(other, false)
        }
    }

    @Test("The time starts with presenting, starts again when asked, and goes on over the notebook closing and opening to take in another iPad's changes")
    func time() async throws {
        try await withTalk { workspace, editor, _ in
            let desk = workspace.present, talk = editor.notebookID
            desk.begin(talk)
            let began = try #require(desk.session?.began)
            #expect(abs(began.timeIntervalSinceNow) < 5)
            try await Task.sleep(for: .milliseconds(20))
            let paused = desk.pause(talk)
            #expect(paused != nil && !desk.isOn && editor.audience == nil)
            desk.resume(paused)
            #expect(desk.session?.began == began && editor.audience?.isBlank == false)
            desk.restartTime()
            #expect(desk.session!.began > began)
            #expect(desk.pause(NotebookID()) == nil && desk.isOn)
        }
    }

    @Test("How it was presented last is how it is next, and an undo in My notes that are folded away brings them up")
    func remembers() async throws {
        try await withTalk { workspace, editor, _ in
            let desk = workspace.present
            desk.begin(editor.notebookID)
            desk.choose(.wholePage)
            desk.showNotes(false)
            editor.onAsideRestored?()
            #expect(desk.options == PresentOptions(mode: .wholePage, showsNotes: true))
            #expect(PresentDesk().options == desk.options)
        }
    }

    @Test("Any order of doing things leaves the other screen with only what it may have")
    func anything() async throws {
        try await withTalk { workspace, editor, other in
            let desk = workspace.present, talk = editor.notebookID, front = try #require(workspace.tabs.first { $0.id == other }?.editor)
            var state: UInt64 = 0x51F1_5EED_0BAD_CAFE
            func roll(_ below: Int) -> Int {
                state ^= state << 13; state ^= state >> 7; state ^= state << 17
                return Int(state % UInt64(below))
            }
            var isLocked = false, isHere = true
            for step in 0..<400 {
                switch roll(12) {
                case 0: desk.begin([talk, other][roll(2)])
                case 1: desk.stop()
                case 2: desk.choose(PresentMode.allCases[roll(3)])
                case 3: workspace.activeTabID = [talk, other, nil][roll(3)]
                case 4:
                    isHere.toggle()
                    workspace.scenePhaseChanged(isHere ? .active : .background)
                case 5: desk.showNotes(roll(2) == 0)
                case 6: workspace.perform(.present)
                case 7: [editor, front][roll(2)].setLaser(on: roll(2) == 0)
                case 8: workspace.perform(.laser)
                case 9: [editor, front][roll(2)].showAside(roll(2) == 0)
                case 10:
                    guard roll(4) == 0 else { break }
                    isLocked.toggle()
                    workspace.library.locks.set(talk, isLocked)
                default: desk.restartTime()
                }
                for (id, one) in [(talk, editor), (other, front)] {
                    let isIt = desk.session?.notebook == id
                    #expect((one.audience != nil) == isIt, "step \(step)")
                    #expect(isIt || !one.isLaserOn && !one.showsAside, "step \(step)")
                    guard isIt else { continue }
                    let may = desk.options.mode != .everything && workspace.activeTabID == id && isHere
                    #expect(one.audience?.isBlank == !may, "step \(step)")
                }
                #expect(!isLocked || desk.session?.notebook != talk, "step \(step)")
            }
            workspace.library.locks.set(talk, false)
        }
    }

    // MARK: Where the controls stand

    @Test("The column is there only beside a page with room for it, My notes leave the page the most of the height, and nothing is asked for in less room than it has")
    func layouts() {
        for width in stride(from: 300.0, through: 1400, by: 25) {
            for height in stride(from: 300.0, through: 1400, by: 25) {
                for mode in PresentMode.allCases {
                    for wants in [nil, true, false] as [Bool?] {
                        for bits in 0..<4 {
                            let shared = bits & 1 != 0, writing = bits & 2 != 0
                            let layout = PresentLayout(room: CGSize(width: width, height: height), mode: mode, wantsNotes: wants, isShared: shared, isWriting: writing)
                            if layout.controls == .side { #expect(width - PresentLayout.side >= 560 && width > height && !shared && !writing) }
                            if let notes = layout.notes {
                                #expect(layout.canShowNotes && wants != false && mode != .everything && notes >= 128 && notes < height * 0.3)
                            }
                            #expect(layout.canShowNotes || layout.notes == nil)
                        }
                    }
                }
            }
        }
    }

    @Test("At every size, in either theme's text sizes, everything stands clear of everything else and is large enough to hit, and Stop is always there", arguments: [DynamicTypeSize.large, .accessibility3])
    func stands(typeSize: DynamicTypeSize) async throws {
        try await withTalk { workspace, editor, other in
            let desk = workspace.present
            for _ in 0..<2 { editor.addPage(after: editor.currentPageID) }
            desk.begin(editor.notebookID)
            // One window, as the app has, made every size in turn. A window for
            // each is thirty of the whole app in half a minute, and QuartzCore has
            // been seen to run over its own list of display links on that.
            let screen = try LaidOutScreen(RootView(), in: workspace, size: Self.sizes[0], typeSize: typeSize)
            defer { screen.close() }
            for size in Self.sizes {
                screen.window.frame.size = size
                for mode in [PresentMode.page, .everything] {
                    for notes in [true, false] {
                        desk.choose(mode)
                        desk.showNotes(notes)
                        editor.setLaser(on: notes)
                        let what = "\(size) \(typeSize) \(mode) \(notes)"
                        let layout = PresentLayout(room: size, mode: mode, wantsNotes: notes, isShared: false, isWriting: false)
                        try await waitUntil { desk.layout == layout }
                        let elements = try await screen.elements()
                        let stop = elements.filter { $0.label == "Stop presenting" }
                        #expect(stop.count == 1 && stop[0].isWhole, "\(what)")
                        #expect(elements.contains { $0.label == PresentNotes.title } == (layout.notes != nil), "\(what)")
                        // The chrome that was there before is other tests' own.
                        let mine = ["Stop presenting", "Time presenting", "Previous page", "Next page", "On the screen", "My notes", "Fold My notes away", "Laser", "Red laser", "Green laser", "Blue laser"] + PresentMode.allCases.map(\.title)
                        let faults = try await screen.faults().filter { fault in mine.contains { fault.contains($0) } }
                        #expect(faults.isEmpty, "\(what): \(faults)")
                        #expect(elements.contains { $0.label == "Laser" && $0.isWhole }, "\(what)")
                    }
                }
            }
            // Away from it, the capsule has the way back and Stop.
            for front in [nil, other] as [NotebookID?] {
                workspace.activeTabID = front
                for size in Self.sizes {
                    screen.window.frame.size = size
                    // Home scrolls under it, as it does under a recording's.
                    let faults = try await screen.faults().filter { ($0.contains("Stop presenting") || $0.contains("Presenting")) && (front != nil || !$0.contains("lies over")) }
                    #expect(faults.isEmpty, "\(size) \(faults)")
                    #expect(try await screen.elements().contains { $0.label == "Stop presenting" && $0.isWhole }, "\(size) \(front == nil)")
                }
            }
        }
    }

    @Test("The choices, in their bubble and in the column, are whole at every text size", arguments: [DynamicTypeSize.xSmall, .large, .accessibility5])
    func choices(typeSize: DynamicTypeSize) async throws {
        try await withTalk { workspace, editor, _ in
            workspace.present.begin(editor.notebookID)
            let size = CGSize(width: PresentLayout.side, height: 900)
            let screen = try LaidOutScreen(
                PresentChoices(editor: editor, desk: workspace.present).padding(Spacing.l).macaronDenseText(), in: workspace, size: size, typeSize: typeSize
            )
            defer { screen.close() }
            #expect(try await screen.faults() == [])
            let labels = try await screen.elements().map(\.label)
            for mode in PresentMode.allCases { #expect(labels.contains { $0.contains(mode.title) && $0.contains(mode.note) }, "\(mode)") }
            #expect(labels.contains(PresentChoices.screen))
        }
    }

    // MARK: The bars, the wheel and the menus

    @Test("The laser is on the bars beside the eraser while the notebook is presented and nowhere otherwise, and is in no arrangement that is kept")
    func laserOnTheBars() {
        #expect(!ChromeItem.allCases.contains(.laser))
        for layout in EditorLayout.allCases {
            let own = EditorArrangement.builtIn[layout]
            for (board, reading) in [(false, false), (true, false), (false, true)] {
                let without = own.over(board, isReading: reading), shown = own.over(board, isReading: reading, laser: .down)
                #expect(!ChromePlace.allCases.contains { without.items(in: $0).contains(.laser) })
                let lasers = ChromePlace.allCases.map { place in shown.items(in: place).count { $0 == .laser } }
                #expect(lasers.reduce(0, +) == 1)
                guard !reading, let place = shown.place(of: .eraser) else { continue }
                let items = shown.items(in: place)
                #expect(items.firstIndex(of: .laser) == items.firstIndex(of: .eraser)! + 1)
            }
            #expect(ChromePlace.allCases.flatMap(own.over(false, isReading: true, laser: .inHand).items).contains(.colours))
            #expect(!ChromePlace.allCases.flatMap(own.over(false, isReading: true, laser: .down).items).contains(.colours))
            // Without an eraser on the bars it is still there.
            var bare = own
            bare.move(.eraser, to: .tray, at: 0)
            #expect(ChromePlace.allCases.flatMap(bare.over(false, laser: .down).items).contains(.laser))
        }
    }

    @Test("Its key, its menus and the laser's own tick, before, during and behind a sheet")
    func menus() async throws {
        try await withTalk { workspace, editor, _ in
            @MainActor func offered(_ action: MenuAction) -> Bool { action.isOffered(in: workspace.moment(for: action)) }
            #expect(offered(.present) && !offered(.laser) && !offered(.myNotes) && !offered(.presentMode(.page)))
            @MainActor func name() -> String { MenuAction.present.title(in: workspace.moment(for: .present)) }
            #expect(name() == "Present")
            workspace.perform(.laser)
            #expect(!editor.isLaserOn)
            workspace.perform(.present)
            #expect(name() == "Stop presenting")
            editor.select(.ink(.ball))
            workspace.perform(.laser)
            #expect(editor.isLaserOn && workspace.holds(.laser) == true && workspace.holds(.pen) == false)
            editor.takeLastTool()
            #expect(!editor.isLaserOn && workspace.holds(.pen) == true)
            editor.takeLastTool()
            #expect(editor.isLaserOn, "and back, as with any other tool")
            // From Home it can still be ended.
            workspace.showLibrary()
            #expect(offered(.present) && !offered(.laser))
            workspace.perform(.present)
            #expect(!workspace.present.isOn && !editor.isLaserOn)
            #expect(!offered(.present), "there is nothing at Home to present")
        }
        let keys = MenuBar.actions.compactMap(\.shortcut).map { "\($0.flags.rawValue) \($0.input)" }
        #expect(Set(keys).count == keys.count)
    }

    @Test("An export says where My notes are only when there are some, and says that a file for TuberNotes has them")
    func exportNote() {
        #expect(ExportOptionsSheet.note(on: .pdf) == "My notes are not in this file.")
        #expect(ExportOptionsSheet.note(on: .image) == ExportOptionsSheet.note(on: .zip))
        #expect(ExportOptionsSheet.note(on: .spud).contains("can read them"))
    }
}
