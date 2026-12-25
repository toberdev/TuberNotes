import AppIntents
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What Siri and a shortcut ask for (`Docs/Contract.md`, *Outside the app*).
@Suite("Siri and Shortcuts", .serialized)
@MainActor
struct SiriTests {
    private let owner = ScriptedOwner()

    private struct Bench { let workspace: Workspace, folder: String, screen: LaidOutScreen }
    private struct Made { let path: String, id: NotebookID }

    /// A workspace on the screen, as an intent that opens the app finds it, and
    /// the one intents work on.
    private func withBench(_ body: (Bench) async throws -> Void) async throws {
        let workspace = Workspace(), before = AppDesk.ofTheApp
        AppDesk.ofTheApp = workspace.app
        defer { AppDesk.ofTheApp = before }
        workspace.lockDesk.use(owner)
        #expect(await workspace.whenReady())
        let folder = "Siri \(UUID().uuidString.prefix(6))"
        _ = try await workspace.library.store.createFolder(named: folder, in: "")
        let screen = try LaidOutScreen(RootView(), in: workspace, size: CGSize(width: 834, height: 1194))
        defer { screen.close() }
        var failure: (any Error)?
        do { try await body(Bench(workspace: workspace, folder: folder, screen: screen)) } catch { failure = error }
        workspace.lockDesk.finish(.no)
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await workspace.library.store.deletePermanently(try await workspace.library.store.trash(at: folder))
        if let failure { throw failure }
    }

    private func notebook(_ name: String, _ words: String = "", in bench: Bench) async throws -> Made {
        let id = try await folderID(of: bench), made = try await bench.workspace.makeNotebook(named: name, in: id, saying: words)
        guard case .live(let path) = bench.workspace.library.identities.resolve(made.id) else { throw LibraryError.itemNotFound(name) }
        return Made(path: path, id: made.id)
    }

    private func folderID(of bench: Bench) async throws -> FolderID {
        try #require(await bench.workspace.foldersOutside().first { $0.name == bench.folder }).id
    }

    private func why(_ act: () async throws -> Void) async -> String? {
        do {
            try await act()
            return nil
        } catch { return (error as? NotDone)?.words ?? "\(error)" }
    }

    private func typed(on editor: EditorViewModel) -> [String] {
        (editor.notebook.state(of: editor.currentPageID)?.content?.layers ?? []).compactMap { if case .text(let text) = $0.payload { text.string } else { nil } }
    }

    // MARK: Names

    @Test("Notebooks and folders are offered by name, the closest first; a locked one is not, and one picked before it was locked has no name")
    func names() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, tag = String(UUID().uuidString.prefix(5))
            let lab = try await notebook("Lab \(tag)", in: bench), long = try await notebook("Lab \(tag) report", in: bench), old = try await notebook("Old lab \(tag)", in: bench)
            #expect(await workspace.notebooksOutside(matching: "lab \(tag)").map(\.id) == [lab.id, long.id, old.id])
            #expect(try await NotebookQuery().entities(matching: " LAB \(tag) ").first?.name == "Lab \(tag)")
            #expect(try await NotebookQuery().entities(matching: "").count == workspace.notebooksOutside().count)
            #expect(try await NotebookQuery().entities(for: [lab.id.raw]).first?.folder == bench.folder)
            try await workspace.library.setLocked(lab.id, true)
            #expect(await workspace.notebooksOutside(matching: "lab \(tag)").map(\.id) == [long.id, old.id])
            #expect(try await !NotebookQuery().suggestedEntities().contains { $0.id == lab.id.raw })
            #expect(try await NotebookQuery().entities(for: [lab.id.raw]).map(\.name) == ["Locked notebook"])
            #expect(try await NotebookQuery().entities(for: [UUID()]).map(\.name) == ["Missing notebook"])
            #expect(try await FolderQuery().entities(matching: bench.folder.lowercased()).map(\.name) == [bench.folder])
            #expect(try await FolderQuery().entities(for: [UUID()]).isEmpty)
        }
    }

    // MARK: Chained

    @Test("Start class: open a notebook, add a lined page at its end, stamp the date, each where the last left off; and one undo takes the date off")
    func startClass() async throws {
        try await withBench { bench in
            let made = try await notebook("Physics", in: bench), workspace = bench.workspace
            let opened = OpenNotebook(NotebookEntity(workspace.notebookOutside(made.id)))
            #expect(try await opened.perform().value?.name == "Physics")
            let editor = try #require(workspace.activeTab?.editor)
            #expect(editor.partShown != nil && workspace.activeTabID == made.id)

            var page = AddPage()
            (page.paper, page.place) = (.lined, .last)
            #expect(try await page.perform().value?.id == made.id.raw)
            #expect(editor.notebook.pageIDs.count == 2 && editor.currentPageID == editor.notebook.pageIDs[1] && editor.currentTemplate?.pattern == .lined)

            let stamp = StampDate()
            stamp.stamp = .numeric
            _ = try await stamp.perform()
            #expect(typed(on: editor) == [DateStamp.numeric.words(for: .now)] && editor.currentPageID == editor.notebook.pageIDs[1])
            #expect(workspace.dateStamp == Workspace().dateStamp, "how Insert writes it is the person's own to choose")
            editor.undo()
            #expect(typed(on: editor).isEmpty && editor.notebook.pageIDs.count == 2)
            // The paper of the page that is open, before it.
            page = AddPage()
            page.place = .before
            _ = try await page.perform()
            #expect(editor.notebook.pageIDs.count == 3 && editor.currentPageID == editor.notebook.pageIDs[1] && editor.currentTemplate?.pattern == .lined)
            #expect(workspace.banner == nil)
        }
    }

    // MARK: New

    @Test("A new notebook goes where it is said, at the top of the library when nothing is said, and isn't opened unless that is asked")
    func makes() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, folder = try await folderID(of: bench)
            workspace.browser.enter(try #require(try await workspace.library.tree().first { $0.relativePath == bench.folder }))
            let lab = try await workspace.makeNotebook(named: "Lab 6", in: folder)
            #expect(lab.name == "Lab 6" && lab.folder == bench.folder && workspace.tabs.isEmpty)
            let top = try await workspace.makeNotebook(named: "", in: nil)
            #expect(top.folder.isEmpty && !top.name.isEmpty && workspace.tabs.isEmpty)
            let quick = try await workspace.startQuickNote()
            #expect(quick.folder.isEmpty && workspace.activeTabID == quick.id)
            await workspace.close(tabID: quick.id)
            for made in [top, quick] {
                guard case .live(let path) = workspace.library.identities.resolve(made.id) else { continue }
                try await workspace.library.store.deletePermanently(try await workspace.library.trash(at: path))
            }
            #expect(await why { _ = try await workspace.makeNotebook(named: "Lab 7", in: FolderID()) } == "That folder is no longer in your library.")

            let list = try await workspace.makeNotebook(named: "List", in: folder, saying: " milk\neggs ", isFavorite: true)
            _ = try await workspace.bring(list.id)
            #expect(typed(on: try #require(workspace.activeTab?.editor)) == ["milk\neggs"])
            #expect(try await workspace.library.store.favorites().contains(.notebook(list.id)))
            let count = await workspace.notebooksOutside().count
            #expect(await why { _ = try await workspace.makeNotebook(named: "Long", in: folder, saying: String(repeating: "word ", count: 400)) }?.hasPrefix("That's too much to type on one page.") == true)
            #expect(await workspace.notebooksOutside().count == count, "nothing was made")
        }
    }

    // MARK: Refused

    @Test("Refused, each says why in a sentence, changes nothing, and leaves nothing on the screen")
    func refused() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, made = try await notebook("Physics", in: bench)
            for act in [{ _ = try await workspace.addPage(.last, on: nil, to: nil) }, { _ = try await workspace.stampDate(nil, in: nil) }, { _ = try await workspace.startRecording(in: nil) }] as [@MainActor () async throws -> Void] {
                #expect(await why(act) == "No notebook is open. Open one first, or choose one in the shortcut.")
            }
            #expect(await why { _ = try await workspace.bring(NotebookID()) } == "That notebook is no longer in your library.")

            _ = try await workspace.bring(made.id)
            let editor = try #require(workspace.activeTab?.editor), pages = editor.notebook.pageIDs
            #expect(await why { _ = try await workspace.bring(made.id, at: PageID()) } == "That page is no longer in Physics.")
            editor.setReading(true)
            #expect(await why { _ = try await workspace.addPage(.last, on: .grid, to: nil) } == "Physics is open to read only. Turn that off to change it.")
            #expect(await why { _ = try await workspace.stampDate(nil, in: made.id) } == "Physics is open to read only. Turn that off to change it.")
            #expect(editor.notebook.pageIDs == pages && typed(on: editor).isEmpty)
            editor.setReading(false)

            let board = try await workspace.library.store.createWhiteboard(named: "Plan", in: bench.folder)
            await workspace.refreshIdentities()
            #expect(await why { _ = try await workspace.addPage(.last, on: nil, to: board.notebookID) } == "Plan is a whiteboard, and those have no pages to add.")
            #expect(await why { _ = try await workspace.stampDate(nil, in: board.notebookID) } == "Plan is a whiteboard, and the date goes on a page.")

            for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
            let entry = try await workspace.library.trash(at: made.path)
            await workspace.refreshIdentities()
            #expect(await why { _ = try await workspace.addPage(.last, on: nil, to: made.id) } == "That notebook is in the trash. Restore it to open it.")
            _ = try await workspace.library.store.recover(entry)
            #expect(workspace.banner == nil && workspace.tabs.isEmpty)
        }
    }

    @Test("A locked notebook is opened for its owner, and nothing is done in it for anyone else")
    func locked() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, journal = try await notebook("Journal", in: bench)
            try await workspace.library.setLocked(journal.id, true)
            for act in [{ _ = try await workspace.bring(journal.id) }, { _ = try await workspace.addPage(.last, on: nil, to: journal.id) }, { _ = try await workspace.stampDate(nil, in: journal.id) }] as [@MainActor () async throws -> Void] {
                owner.answers = [.canceled]
                let asking = Task { await why(act) }
                try await waitUntil { workspace.lockDesk.window != nil }
                #expect(workspace.tabs.isEmpty)
                workspace.lockDesk.finish(.no)
                #expect(await asking.value == "That notebook is locked, so it didn't open.")
                #expect(workspace.tabs.isEmpty)
            }
            owner.answers = [.owner]
            _ = try await workspace.addPage(.last, on: .dotted, to: journal.id)
            #expect(workspace.activeTabID == journal.id && workspace.activeTab?.editor.notebook.pageIDs.count == 2)
            // Open to its owner, it is still nameless to whoever reads what a
            // shortcut or Siri was given.
            let editor = try #require(workspace.activeTab?.editor)
            #expect(try await OpenNotebook(NotebookEntity(workspace.notebookOutside(journal.id))).perform().value?.name == "Locked notebook")
            #expect(try await StampDate().perform().value?.folder == "")
            editor.setReading(true)
            #expect(await why { _ = try await workspace.addPage(.last, on: nil, to: nil) } == "That notebook is open to read only. Turn that off to change it.")
            editor.setReading(false)
            #expect(await why { _ = try await workspace.bring(journal.id, at: PageID()) } == "That page is no longer in that notebook.")
        }
    }

    // MARK: What did I write about

    @Test("It answers from the pages, the notebook changed last first, says which, and never from a locked one")
    func wrote() async throws {
        try await withBench { bench in
            let workspace = bench.workspace, word = "zebra\(UUID().uuidString.prefix(5))".lowercased()
            let none = try await workspace.written(about: word)
            #expect(none.pages.isEmpty && none.answer.hasPrefix("Nothing on your pages mentions \(word)."))
            let older = try await notebook("Biology", "\(word) have stripes", in: bench)
            try await Task.sleep(for: .milliseconds(20))
            let newer = try await notebook("Field trip", "we saw a \(word)", in: bench)
            for place in await workspace.reader.places() where [older.id, newer.id].contains(place.id) { _ = await workspace.reader.readAhead(in: place) {} }
            let found = try await workspace.written(about: " \(word) ")
            #expect(found.pages.map(\.title) == ["Field trip, page 1", "Biology, page 1"] && found.pages.map(\.notebook) == [newer.id, older.id])
            #expect(found.answer.hasPrefix("2 pages mention \(word). The latest, Field trip, page 1, says: “we saw a \(word)”"))
            let ask = WhatDidIWrite()
            ask.topic = word
            #expect(try await ask.perform().value == found.answer)
            // One of them, tapped.
            _ = try await OpenFoundPage(found.pages[1]).perform()
            #expect(workspace.activeTabID == older.id)
            try await workspace.library.setLocked(newer.id, true)
            #expect(try await workspace.written(about: word).pages.map(\.notebook) == [older.id])
            // Open, it is still in no answer.
            workspace.library.locks.open(newer.id)
            #expect(try await workspace.written(about: word).pages.map(\.notebook) == [older.id])
            #expect(await why { _ = try await workspace.written(about: "p") } == "That's too short to look for. Try a longer word.")
        }
    }

    @Test("The answer in words, for none, one and many")
    func answers() {
        func page(_ n: Int) -> WrittenAbout.Page { WrittenAbout.Page(notebook: NotebookID(), page: PageID(), title: "Cell biology, page \(n)", words: "pH falls") }
        #expect(WrittenAbout(topic: "pH", pages: [], unread: 0).answer == "Nothing on your pages mentions pH.")
        #expect(WrittenAbout(topic: "pH", pages: [], unread: 3).answer == "Nothing on your pages mentions pH. 3 pages haven't been read yet.")
        #expect(WrittenAbout(topic: "pH", pages: [page(4)], unread: 0).answer == "1 page mentions pH. Cell biology, page 4, says: “pH falls”")
        #expect(WrittenAbout(topic: "pH", pages: [page(4), page(2)], unread: 1).answer == "2 pages mention pH. The latest, Cell biology, page 4, says: “pH falls” 1 page hasn't been read yet.")
    }

    // MARK: Abuse

    @Test("Asked for anything in any order, while notebooks are locked, trashed and closed, each is done or says why, and no stroke is lost", arguments: 0..<3)
    func abuse(seed: UInt64) async throws {
        try await withBench { bench in
            var dice = HandwrittenSamples.Dice(seed &+ 97)
            let workspace = bench.workspace, books = [try await notebook("One", in: bench), try await notebook("Two", in: bench)]
            for book in books {
                _ = try await workspace.bring(book.id)
                let editor = try #require(workspace.activeTab?.editor)
                await editor.placeElement(ElementDrawing(ink: strokeDrawing(strokes: 3), layers: []), assets: [:])
                await editor.flush()
            }
            var pages: [NotebookID: Int] = [books[0].id: 1, books[1].id: 1]
            for _ in 0..<30 {
                let book = books.randomElement(using: &dice)!, target = Bool.random(using: &dice) ? book.id : nil
                owner.answers = [.owner, .owner, .owner]
                let stamp = DateStamp.allCases.randomElement(using: &dice)
                @MainActor func acted(_ act: @MainActor () async throws -> OutsideNotebook) async -> NotebookID? {
                    do { return try await act().id } catch {
                        #expect((error as? NotDone)?.words.hasSuffix(".") == true, "\(error)")
                        return nil
                    }
                }
                switch Int.random(in: 0..<8, using: &dice) {
                case 0: _ = await acted { try await workspace.bring(target) }
                case 1, 2:
                    let place = EditorViewModel.NewPagePlace.allCases.randomElement(using: &dice)!, paper = DrawnPaper.allCases.randomElement(using: &dice)
                    if let id = await acted({ try await workspace.addPage(place, on: paper, to: target) }) { pages[id, default: 0] += 1 }
                case 3: _ = await acted { try await workspace.stampDate(stamp, in: target) }
                case 4: _ = await why { _ = try await workspace.written(about: "stripes") }
                case 5: try await workspace.library.setLocked(book.id, Bool.random(using: &dice))
                case 6: if let tab = workspace.tabs.randomElement(using: &dice) { await workspace.close(tabID: tab.id) }
                default: workspace.showLibrary()
                }
            }
            for book in books {
                try await workspace.library.setLocked(book.id, false)
                if workspace.tabs.contains(where: { $0.id == book.id }) { await workspace.close(tabID: book.id) }
                let store = try await workspace.library.store.package(at: book.path), index = try await store.load().index
                #expect(index.pageIDs.count == pages[book.id])
                var strokes = 0
                for page in index.pageIDs { if case .ready(let content) = await Notebook.decode(try await store.loadPage(page)) { strokes += content.ink.strokes.count } }
                #expect(strokes == 3)
            }
        }
    }

    // MARK: Siri's cards

    @Test("Siri's cards fit where it shows them, with text of any size, and each thing to tap is a finger's width")
    func cards() async throws {
        let workspace = Workspace()
        let long = NotebookEntity(OutsideNotebook(id: NotebookID(), name: "Organic chemistry II, Wednesday lab", folder: "Autumn semester"))
        let page = { (n: Int) in WrittenAbout.Page(notebook: NotebookID(), page: PageID(), title: "Organic chemistry II, Wednesday lab, page \(n)", words: "the buffer holds the pH near 7.4 while the acid is added a drop at a time") }
        let found = WrittenAbout(topic: "pH", pages: (1...7).map(page), unread: 2)
        for width in [360.0, 480.0] {
            for type in [DynamicTypeSize.xSmall, .large, .accessibility5] {
                for (name, view) in [("made", AnyView(MadeNotebookCard(notebook: long))), ("wrote", AnyView(WrittenAboutCard(found: found)))] {
                    let laid = try LaidOutScreen(view.frame(width: width).frame(maxWidth: .infinity, maxHeight: .infinity), in: workspace, size: CGSize(width: width, height: 1000), typeSize: type)
                    defer { laid.close() }
                    let faults = try await laid.faults()
                    #expect(faults.isEmpty, "\(name), \(width), \(type): \(faults.joined(separator: "; "))")
                }
            }
        }
    }

    @Test("There are no more shortcuts than the system takes")
    func count() { #expect(TuberNotesShortcuts.appShortcuts.count <= 10) }
}
