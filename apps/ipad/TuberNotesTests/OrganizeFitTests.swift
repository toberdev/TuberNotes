import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What side tabs, tags and tasks put on the screen fits it: every row at
/// least 44 points tall, and nothing wider than the room it has, at every
/// size of text.
@Suite("Side tabs, tags and tasks: what fits")
@MainActor
struct OrganizeFitTests {
    nonisolated static let texts: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility3, .accessibility5]

    /// How large `view` is, asked to be no wider than `width`.
    static func size(of view: some View, width: CGFloat, text: DynamicTypeSize, dark: Bool = false) -> CGSize {
        let shown = view.dynamicTypeSize(text).environment(\.macaron, dark ? .slateDark : .slate).fixedSize(horizontal: false, vertical: true)
        return UIHostingController(rootView: shown).sizeThatFits(in: CGSize(width: width, height: 20_000))
    }

    static func editor(pages: Int = 1) async throws -> (URL, EditorViewModel) {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let notebook = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        for _ in 1..<max(pages, 1) { notebook.appendPage() }
        return (directory, EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pages: .matchApp) { _ in })
    }

    private static let inner = DocumentMenu.width - 2 * ToolSettingsMetrics.padding

    @Test("A side tab's card, the form for a new one and each row of the list fit the menu's width with 44-point rows, whatever the name", arguments: texts)
    func sideTabs(_ text: DynamicTypeSize) async throws {
        let (directory, editor) = try await Self.editor(pages: 3)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["Labs", "A long name for a part of a notebook"] {
            let made = try #require(editor.addSideTab(named: name, color: .blue)), section = try #require(editor.sections.first)
            let row = Self.size(of: SideTabRow(section: section, isCurrent: true, canEdit: true, go: {}, edit: {}), width: Self.inner, text: text)
            #expect(row.width <= Self.inner + 0.5 && row.height >= 44 && row.height < 100, "\(row)")
            let change = Self.size(of: SideTabEditor(editor: editor, section: section, onDelete: {}), width: Self.inner, text: text)
            // A name, the colors and Delete.
            #expect(change.width <= Self.inner + 0.5 && change.height >= 3 * 44, "\(change)")
            editor.binding.pageBecameCurrent(editor.navigatorPages[1].id)
            let elsewhere = Self.size(of: SideTabEditor(editor: editor, section: section, onDelete: {}), width: Self.inner, text: text)
            #expect(elsewhere.height >= change.height + 44, "and Move to this page")
            let card = Self.size(of: SideTabCardView(editor: editor, card: .init(id: 1, tab: made, frame: .zero)), width: 390, text: text)
            #expect(card.width <= 390 - 2 * Spacing.s && card.height < 700, "\(card)")
            editor.binding.pageBecameCurrent(editor.navigatorPages[0].id)
            editor.removeSideTab(made)
        }
        let new = Self.size(of: NewSideTab(editor: editor, done: {}), width: Self.inner, text: text)
        #expect(new.width <= Self.inner + 0.5 && new.height >= 3 * 44, "\(new)")
        #expect(Self.inner / CGFloat(LabelColor.all.count) >= 44, "each color is 44 points across")
        _ = await editor.close()
    }

    @Test("A tag's slip, its places, the way to change it and the list to choose from fit the width they have with 44-point rows, whatever the name", arguments: texts)
    func tags(_ text: DynamicTypeSize) async throws {
        let (directory, editor) = try await Self.editor()
        defer { try? FileManager.default.removeItem(at: directory) }
        let long = String(repeating: "wide ", count: 6), names = ["a", TagName.clean(long)!]
        let store = try LibraryStore(base: directory.appending(path: "Library")), shelf = TagShelf(store: store)
        let place = LibraryReader.Place(id: NotebookID(), name: "A long name for a notebook of physics", path: "", isBoard: false, modified: Date(), mark: 0)
        for name in names {
            let tag = try #require(await shelf.tag(named: name))
            editor.put(tag)
            let slip = Self.size(of: TagSlip(tag: tag), width: Self.inner, text: text)
            #expect(slip.width <= Self.inner && slip.height >= 22, "\(slip)")
            let lead = Self.size(of: TagLeadRow(tag: tag) {}, width: Self.inner, text: text)
            #expect(lead.width <= Self.inner + 0.5 && lead.height >= 44 && lead.height < 90, "\(lead)")
            for title in ["Labs", "A first line that goes on well past the end of the row it is in"] {
                let row = Self.size(of: TagPlaceRow(place: TagPlace(document: place, page: PageID(), order: 1_204, title: title, isPDF: true), isHere: true) {}, width: 390 - 2 * Macaron.inset, text: text)
                #expect(row.width <= 390 - 2 * Macaron.inset + 0.5 && row.height >= 48 && row.height < 200, "\(row)")
            }
        }
        #expect(TagCardView.width <= 390 - 2 * Spacing.l, "it fits the narrowest window")
        _ = await editor.close()
    }

    @Test("A task's row, its heading's list and the calendar fit every window, with rows of 44 points and more, whatever it says", arguments: texts)
    func tasks(_ text: DynamicTypeSize) async throws {
        let bench = try LibraryBench(), workspace = Workspace(), today = TaskDay(Date())
        let long = "Read all of chapter eleven again, and the notes on it that were lent, before the exam", page = PageID()
        let place = LibraryReader.Place(id: NotebookID(), name: "A long name for a notebook of physics", path: "", isBoard: false, modified: Date(), mark: 0)
        let tasks = HomeTasks(reader: bench.reader, hadAny: { false }, remember: { _ in }, perform: { _, _ in .made })
        for (words, days) in [("milk", nil), (long, -400), (long, 0), ("ask", 90)] as [(String, Int?)] {
            for isWritten in [false, true] {
                let due = days.map(today.adding(days:))
                let task = HomeTask(place: place, task: ListedTask(
                    page: page, words: isWritten ? .written(PageTask(id: TaskID(), words: [UUID()], due: due)) : .typed(words, in: LayerID(), paragraph: 0), isDone: false, top: 0
                ), number: 1_204, part: "Lectures on mechanics")
                for (width, sizeClass) in [(390, .compact), (507, .compact), (834, .regular), (1210, .regular)] as [(CGFloat, UserInterfaceSizeClass)] {
                    let inner = width - 2 * Macaron.inset
                    let row = TaskRow(task: task, isDone: false, today: today, namesNotebook: true, tasks: tasks, tick: {}, open: {}).environment(\.horizontalSizeClass, sizeClass)
                    let size = Self.size(of: row, width: inner, text: text)
                    #expect(size.width <= inner + 0.5 && size.height >= 60 && size.height < 380, "\(size) for \(width)")
                }
            }
        }
        // The words keep more than half of a row, however long its place is.
        var said: [CGFloat] = []
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        for place in [40, 900] as [CGFloat] {
            let row = WordsBesidePlace(gap: Spacing.l) {
                Color.clear.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { said.append($0) }.frame(height: 20)
                Color.clear.frame(idealWidth: place, maxWidth: place).frame(height: 20)
            }
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 600, height: 60)
            window.rootViewController = UIHostingController(rootView: row)
            window.isHidden = false
            window.layoutIfNeeded()
            window.isHidden = true
        }
        #expect(said.count >= 2 && abs(said[0] - (600 - 40 - Spacing.l)) < 1 && abs(said.last! - (600 * 0.55 - Spacing.l)) < 1, "\(said)")
        #expect(TaskDayCard.width <= 390 - 2 * Spacing.l)
        let calendar = Self.size(of: TaskDayCard(day: today) { _ in }, width: 390, text: min(text, .xxxLarge))
        #expect(calendar.width == TaskDayCard.width && calendar.height > 300 && calendar.height < 700, "\(calendar)")
        // All five places, as names while there is room between the bar's
        // buttons and else as a menu.
        workspace.browser.section = .tasks
        #expect(LibrarySection.shown(in: workspace) == [.documents, .favorites, .tasks, .trash])
        let places: [LibrarySection] = [.documents, .favorites, .tasks, .review, .trash]
        #expect(LibrarySectionPicker.fits(5, in: 834) && !LibrarySectionPicker.fits(4, in: 700) && LibrarySectionPicker.fits(3, in: 390))
        for (count, width) in [(3, 390), (4, 720), (5, 820), (4, 390), (5, 744), (5, 390)] as [(Int, CGFloat)] {
            let size = Self.size(of: LibrarySectionPicker(section: .constant(.tasks), sections: Array(places.prefix(count)), width: width), width: 1000, text: text)
            print("MEASURE picker", count, width, size)
            if LibrarySectionPicker.fits(count, in: width) {
                // What else is in the bar: Settings, and three groups of buttons.
                #expect(count == 3 || size.width <= width - 300, "\(count) in \(width): \(size)")
            } else {
                #expect(size.width < 200 && size.height >= 44, "\(count) in \(width): \(size)")
            }
        }
        workspace.browser.section = .documents
    }

    @Test("Every shot there is an argument for is read as it says")
    func launchArguments() {
        #expect(OrganizeShot("tabs") == OrganizeShot("tabs,") && OrganizeShot("tabs")?.page == nil)
        #expect(OrganizeShot("tabCard,4")?.page == 4 && OrganizeShot("tabList")?.menu == .sideTabs && OrganizeShot("nothing") == nil)
        #expect(OrganizeShot("tagMenu")?.menu == .tags && OrganizeShot("tagCard,3")?.shown == .tagCard && OrganizeShot("tagSearch")?.menu == nil)
        #expect(OrganizeShot("taskLasso,2")?.page == 2 && OrganizeShot("homeTasks")?.shown.hasTasks == true && OrganizeShot("tags")?.shown.hasTasks == false)
    }
}
