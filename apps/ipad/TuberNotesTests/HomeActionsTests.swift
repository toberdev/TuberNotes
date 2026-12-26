import Foundation
import PDFKit
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What Home does with the things on it, by the calls its menus, its bars and
/// its drags make.
@Suite("Home: moving, copying, trashing, sharing, and files coming in", .serialized)
@MainActor
struct HomeActionsTests {
    /// A workspace with a folder of its own in it, taken away after.
    private func withWorkspace(_ body: (Workspace, String) async throws -> Void) async throws {
        let workspace = Workspace(), store = workspace.library.store
        let folder = try await store.createFolder(named: "Home \(UUID().uuidString.prefix(6))", in: "").relativePath
        var failure: (any Error)?
        do { try await body(workspace, folder) } catch { failure = error }
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await store.deletePermanently(try await store.trash(at: folder))
        if let failure { throw failure }
    }

    private func names(in folder: String, _ workspace: Workspace) async throws -> [String] {
        try await workspace.library.store.list(folder: folder).map(\.name).sorted()
    }

    @Test("A move says which folder took it, and Undo puts it back")
    func movingSaysWhere() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let biology = try await store.createFolder(named: "Biology", in: home).relativePath
            let one = try await store.createNotebook(named: "One", in: home).relativePath, two = try await store.createNotebook(named: "Two", in: home).relativePath
            workspace.move([one], toFolder: biology)
            try await waitUntil { workspace.notice != nil }
            #expect(workspace.notice?.words == "Moved to Biology" && workspace.banner == nil)
            #expect(try await names(in: biology, workspace) == ["One"])
            workspace.undoNotice()
            try await waitUntil { workspace.notice == nil }
            for _ in 0..<100 where try await names(in: home, workspace).count < 3 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(try await names(in: home, workspace) == ["Biology", "One", "Two"])

            workspace.move([one, two], toFolder: biology)
            try await waitUntil { workspace.notice != nil }
            #expect(workspace.notice?.words == "Moved 2 items to Biology")
            // Where it is already is no move, and nothing is said.
            workspace.move([biology + "/One.tubernotes"], toFolder: biology)
            try await waitUntil { workspace.notice == nil }
            #expect(workspace.banner == nil)
        }
    }

    @Test("What is done to the things chosen ends the choosing at once, so a second tap has nothing to do it to")
    func actingEndsTheChoosing() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let one = try await store.createNotebook(named: "One", in: home)
            @MainActor func choose() throws -> Set<String> {
                workspace.browser.beginSelecting()
                workspace.browser.toggleSelected(one)
                return try #require(workspace.browser.selection)
            }
            workspace.duplicate(try choose())
            #expect(workspace.browser.selection == nil)
            for _ in 0..<100 where try await names(in: home, workspace).count < 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(try await names(in: home, workspace).count == 2)
            workspace.trash(try choose())
            #expect(workspace.browser.selection == nil)
            // Choosing begun again while that is done is left alone.
            workspace.browser.beginSelecting()
            try await waitUntil { workspace.notice != nil }
            #expect(workspace.browser.selection == [])
            workspace.browser.endSelecting()
            // Out of the trash again, which is every test's.
            workspace.undoNotice()
            for _ in 0..<100 where try await names(in: home, workspace).count < 2 { try await Task.sleep(for: .milliseconds(20)) }
        }
    }

    @Test("The share sheet comes up over whatever was opened meanwhile")
    func sharingOverSomething() async throws {
        try await withWorkspace { workspace, home in
            let one = try await workspace.library.store.createNotebook(named: "One", in: home).relativePath
            let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene)
            let root = UIHostingController(rootView: Color.clear.modifier(SharesNotebooks()).environment(workspace))
            window.windowLevel = .alert + 1
            window.rootViewController = root
            window.makeKeyAndVisible()
            defer { window.isHidden = true }
            let over = UIViewController()
            root.present(over, animated: false)
            try await waitUntil { root.presentedViewController === over && !over.isBeingPresented }
            workspace.share([one])
            try await waitUntil { workspace.shared != nil }
            try await waitUntil(.seconds(5)) { over.presentedViewController is UIActivityViewController }
            root.dismiss(animated: false)
            workspace.closeShared()
        }
    }

    @Test("Move to Trash says so, an open notebook's among them, and Undo brings everything back")
    func trashingSaysSo() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let one = try await store.createNotebook(named: "One", in: home).relativePath, two = try await store.createNotebook(named: "Two", in: home).relativePath
            _ = try #require(await workspace.open(path: one, name: "One"))
            workspace.showLibrary()
            workspace.trash([one, two])
            try await waitUntil { workspace.notice != nil }
            #expect(workspace.notice?.words == "Moved 2 items to Trash" && workspace.tabs.isEmpty)
            workspace.undoNotice()
            for _ in 0..<100 where try await names(in: home, workspace).count < 2 { try await Task.sleep(for: .milliseconds(20)) }
            #expect(try await names(in: home, workspace) == ["One", "Two"])
        }
    }

    @Test("Over an open notebook nothing is said, and opening one takes away what was: Undo there is the page's")
    func nothingIsSaidOverANotebook() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let biology = try await store.createFolder(named: "Biology", in: home).relativePath
            let one = try await store.createNotebook(named: "One", in: home).relativePath, two = try await store.createNotebook(named: "Two", in: home).relativePath
            workspace.move([one], toFolder: biology)
            try await waitUntil { workspace.notice != nil }
            _ = try #require(await workspace.open(path: two, name: "Two"))
            #expect(workspace.notice == nil)
            workspace.move([two], toFolder: biology)
            try await waitUntil { workspace.tabs.first?.path == biology + "/Two.tubernotes" }
            try await Task.sleep(for: .milliseconds(200))
            #expect(workspace.notice == nil)
        }
    }

    @Test("A copy of an open notebook has the ink that was just drawn in it")
    func copyingAnOpenNotebook() async throws {
        try await withWorkspace { workspace, home in
            let one = try await workspace.library.store.createNotebook(named: "Master", in: home).relativePath
            let editor = try #require(await workspace.open(path: one, name: "Master")), page = editor.currentPageID
            try await waitUntil { editor.notebook.state(of: page)?.content != nil }
            editor.binding.inkChanged(on: page, strokeDrawing(strokes: 2))
            workspace.duplicate([one])
            for _ in 0..<200 where try await names(in: home, workspace).count < 2 { try await Task.sleep(for: .milliseconds(20)) }
            let copy = try await workspace.library.store.package(at: home + "/Master copy.tubernotes"), index = try await copy.load().index
            guard case .ready(let content) = await Notebook.decode(try await copy.loadPage(index.pageIDs[0])) else { Issue.record("no page"); return }
            #expect(content.ink.strokes.count == 2 && workspace.banner == nil && workspace.tabs.count == 1)
        }
    }

    // MARK: Files

    private func pdf(pages: Int) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { for _ in 0..<pages { $0.beginPage() } }
    }

    private func write(_ data: Data, named name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    @Test("Several files come in one after another where they were asked for, more join them, and what came of them is said once")
    func severalFiles() async throws {
        try await withWorkspace { workspace, home in
            let term = try await workspace.library.store.createFolder(named: "Term", in: home).relativePath
            workspace.importNotebooks([try write(pdf(pages: 2), named: "Week 1.pdf"), try write(Data("no PDF".utf8), named: "Week 2.pdf")], into: term)
            #expect(workspace.importing?.name == "Week 1" && workspace.importing?.place == "1 of 2" && workspace.importing?.isOfOne == false)
            workspace.importNotebooks([try write(pdf(pages: 1), named: "Week 3.pdf")], into: term)
            #expect(workspace.importing?.place == "1 of 3" && workspace.banner == nil)
            try await waitUntil { workspace.importing == nil }
            #expect(try await names(in: term, workspace) == ["Week 1", "Week 3"])
            #expect(workspace.banner == "Imported 2 of 3 files.\nWeek 2 couldn't be imported. It's damaged, or it has a password.")
            #expect(workspace.tabs.isEmpty && workspace.notice == nil, "none of several opens")
            let list = workspace.library.importDifferences
            #expect(workspace.differencesBanner == workspace.banner && list.refusals.map(\.name).contains("Week 2"), "it is on the list of what an import refused")

            // One by that name that comes in after all is off it.
            workspace.importNotebooks([try write(pdf(pages: 1), named: "Week 2.pdf")], into: term, opens: false)
            try await waitUntil { workspace.importing == nil }
            #expect(!list.refusals.contains { $0.name == "Week 2" && $0.folder == term })
            workspace.showImportDifferences()
            #expect(workspace.banner == nil && workspace.isSettingsShown && workspace.settingsPage == .cloud && workspace.settingsRoute == .importDifferences)
            workspace.isSettingsShown = false
            workspace.settingsRoute = nil
            workspace.importNotebooks([try write(pdf(pages: 1), named: "Week 4.pdf"), try write(pdf(pages: 1), named: "Week 5.pdf")], into: term)
            try await waitUntil { workspace.importing == nil }
            #expect(workspace.notice?.words == "Imported 2 notebooks to Term" && workspace.banner == nil)
        }
    }

    @Test("Stop ends the ones that were still to come, and what is in stays in")
    func stopping() async throws {
        try await withWorkspace { workspace, home in
            workspace.importNotebooks(try (1...30).map { try write(pdf(pages: 2), named: "Week \($0).pdf") }, into: home)
            try await waitUntil { (workspace.importing?.files?.current ?? 0) >= 3 }
            // Several may have come in between two looks. The one on its way
            // may be in already.
            let reached = try #require(workspace.importing?.files?.current)
            try #require(reached < 30, "it was over before it was stopped")
            workspace.stopImporting()
            try await waitUntil { workspace.importing == nil }
            let made = try await names(in: home, workspace).count
            #expect((reached - 1...reached).contains(made), "\(made) came in, stopped at \(reached)")
            #expect(workspace.banner == nil && workspace.notice?.words == "Imported \(made) notebooks to \(home)", "\(workspace.banner ?? "")")
        }
    }

    @Test("What is said of many files that failed stays short")
    func manyRefusals() {
        var report = Workspace.ImportReport()
        report.refused = 7
        report.lines = (1...7).map { "Week \($0) couldn't be read." }
        #expect(report.words == """
        Imported 0 of 7 files.
        Week 1 couldn't be read.
        Week 2 couldn't be read.
        Week 3 couldn't be read.
        4 more had a problem too.
        """)
        report.refused = 1
        report.lines = ["Week 1 couldn't be read."]
        #expect(report.words == "Week 1 couldn't be read.")
    }

    @Test("A file let go of on a folder goes into it and stays shut, and no copy of it is left behind")
    func droppingAFile() async throws {
        try await withWorkspace { workspace, home in
            let dropped = URL.temporaryDirectory.appending(path: "Dropped", directoryHint: .isDirectory)
            let file = try write(pdf(pages: 2), named: "Syllabus.pdf")
            let item = try #require(NSItemProvider(contentsOf: file))
            // As Files says it.
            item.suggestedName = "Syllabus"
            workspace.importDropped([item], into: home)
            try await waitUntil { workspace.notice != nil || workspace.banner != nil }
            #expect(workspace.notice?.words == "Imported to \(home)" && workspace.banner == nil && workspace.tabs.isEmpty)
            let made = try await names(in: home, workspace)
            #expect(made == ["Syllabus"])
            #expect(FileManager.default.fileExists(atPath: file.path), "the other app's own is left alone")
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: dropped.path)) ?? []).isEmpty)

            workspace.importDropped([NSItemProvider(object: "just words" as NSString)], into: home)
            try await waitUntil { workspace.banner != nil }
            #expect(workspace.banner == "That file couldn't be read.")
        }
    }

    @Test("A place takes only what would change its place there")
    func whatADropTakes() {
        let term = LibraryDropTarget(place: .folder("Term"))
        #expect(term.takes(["Notes.tubernotes", "Term/Plan.tubernotes", "Term", "Year/Term.tubernotes"]) == ["Notes.tubernotes", "Year/Term.tubernotes"])
        #expect(LibraryDropTarget(place: .folder("Term/Week")).takes(["Term", "Term/Plan.tubernotes"]) == ["Term/Plan.tubernotes"])
        #expect(LibraryDropTarget(place: .folder("")).takes(["Notes.tubernotes", "Term/Plan.tubernotes"]) == ["Term/Plan.tubernotes"])
        #expect(LibraryDropTarget(place: .trash).takes(["Term", "Notes.tubernotes"]).count == 2)
    }

    @Test("A drag held by the top or the foot of the listing scrolls it, whatever it is over, and one that has left does not")
    func dragScrolls() {
        let scroll = DragScroll(), listing = UIView(frame: CGRect(x: 0, y: 100, width: 400, height: 800)), folder = UIView(frame: CGRect(x: 0, y: 740, width: 100, height: 60))
        listing.addSubview(folder)
        scroll.listing = listing
        scroll.follow(CGPoint(x: 10, y: 400), in: listing)
        #expect(!scroll.isScrolling)
        scroll.follow(CGPoint(x: 10, y: 30), in: folder)
        #expect(scroll.isScrolling && scroll.speed > 0)
        let slower = scroll.speed
        scroll.follow(CGPoint(x: 10, y: 58), in: folder)
        #expect(scroll.speed > slower)
        // Told late that it has left the one before.
        scroll.follow(nil, in: listing)
        #expect(scroll.isScrolling)
        scroll.follow(nil, in: folder)
        #expect(!scroll.isScrolling && scroll.speed == 0)
        scroll.follow(CGPoint(x: 10, y: 5), in: listing)
        #expect(scroll.isScrolling && scroll.speed < 0)
    }

    // MARK: Sharing and the trash

    @Test("Share makes a PDF of each, with what was just written in an open one, and they are deleted once the sheet has gone")
    func sharing() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let one = try await store.createNotebook(named: "One: a start", in: home).relativePath, two = try await store.createNotebook(named: "Two", in: home).relativePath
            let editor = try #require(await workspace.open(path: one, name: "One: a start")), page = editor.currentPageID
            try await waitUntil { editor.notebook.state(of: page)?.content != nil }
            editor.binding.inkChanged(on: page, strokeDrawing(strokes: 2))
            workspace.showLibrary()
            workspace.share([one, two])
            try await waitUntil { workspace.shared != nil || workspace.banner != nil }
            let files = try #require(workspace.shared).files.map(\.url)
            #expect(files.map(\.lastPathComponent) == ["One- a start.pdf", "Two.pdf"] && workspace.shared?.title == "2 PDFs" && workspace.importing == nil)
            let sizes = try files.map { try Data(contentsOf: $0).count }
            #expect(files.allSatisfy { PDFDocument(url: $0)?.pageCount == 1 } && sizes[0] > sizes[1])
            #expect(!editor.notebook.isDirty)
            workspace.closeShared()
            #expect(workspace.shared == nil && files.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test("Several come back from the trash, each where it was, and it is said where")
    func restoring() async throws {
        try await withWorkspace { workspace, home in
            let store = workspace.library.store
            let term = try await store.createFolder(named: "Term", in: home).relativePath
            var paths: Set<String> = []
            for (name, place) in [("One", home), ("Two", term), ("Three", term)] { paths.insert(try await store.createNotebook(named: name, in: place).relativePath) }
            workspace.trash(paths)
            try await waitUntil { workspace.notice != nil }
            workspace.browser.section = .trash
            await workspace.browser.reload()
            let ours = workspace.browser.trash.filter { ["One", "Two", "Three"].contains($0.name) }
            #expect(ours.count == 3)
            workspace.browser.beginSelecting()
            for entry in ours.filter({ $0.name != "One" }) { workspace.browser.toggleSelected(entry.item) }
            workspace.restore(workspace.browser.trash.filter { workspace.browser.selection?.contains($0.id) == true })
            try await waitUntil { workspace.notice?.words == "Restored 2 items to Term" }
            #expect(try await names(in: term, workspace) == ["Three", "Two"] && !workspace.browser.isSelecting)
            workspace.restore(ours.filter { $0.name == "One" })
            try await waitUntil { workspace.notice?.words == "Restored to \(home)" }
        }
    }
}
