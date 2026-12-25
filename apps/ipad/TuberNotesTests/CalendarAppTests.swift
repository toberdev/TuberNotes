import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// The iPad's calendars in the app: when it asks, what it keeps, what a page
/// shows of them, and how their panel stands.
@Suite("Calendars in the app", .serialized)
@MainActor
struct CalendarAppTests {
    private static let key = "tn.test.calendars"

    private func desk(_ source: ScriptedCalendars, kept: Bool = false) -> CalendarDesk {
        if !kept { UserDefaults.standard.removeObject(forKey: Self.key) }
        return CalendarDesk(source: source, kept: PreferenceDefaults(key: Self.key, .standard))
    }

    private let week = Planner(.week, of: PlannerDay(.now))

    // MARK: What there is

    @Test("Nothing is asked until the person turns calendars on; then their own show and a published one waits, and what they choose is kept")
    func asking() async throws {
        let source = ScriptedCalendars(.unasked), desk = desk(source)
        var marks = await desk.marks(on: [week])
        #expect(desk.access == .unasked && marks.events.isEmpty && marks.today == PlannerDay(.now))
        #expect(await source.reads.isEmpty)
        await desk.turnOn()
        #expect(desk.access == .allowed && desk.calendars.map(\.name) == ["Classes", "Labs", "Personal", "Study group", "Holidays"])
        #expect(desk.shown == ["classes", "labs", "personal", "group"])
        marks = await desk.marks(on: [week])
        #expect(marks.events.contains { $0.title == "Dentist" } && !marks.events.contains { $0.title == "Founders' day" })
        let before = desk.revision
        desk.show("holidays", true)
        desk.show("personal", false)
        desk.show("personal", false)
        #expect(desk.revision == before + 2)
        marks = await desk.marks(on: [week])
        #expect(!marks.events.contains { $0.title == "Dentist" } && marks.events.contains { $0.title == "Founders' day" })
        // Another start of the app has them as they were left.
        let next = self.desk(source, kept: true)
        await next.refresh()
        #expect(next.shown == ["classes", "labs", "group", "holidays"])
        for id in next.shown { next.show(id, false) }
        let read = await source.reads.count
        #expect(next.shown.isEmpty)
        #expect(await next.marks(on: [week]).events.isEmpty)
        #expect(await source.reads.count == read, "with none on, nothing is read")
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    @Test("Refused, it reads nothing and says so, and allowed later in Settings it shows them without being asked again")
    func refused() async throws {
        let source = ScriptedCalendars(.unasked, answering: .refused), desk = desk(source)
        await desk.turnOn()
        #expect(desk.access == .refused && desk.calendars.isEmpty)
        #expect(await desk.marks(on: [week]).events.isEmpty)
        #expect(await source.reads.isEmpty)
        await source.set(.allowed)
        await desk.turn()
        #expect(desk.access == .allowed)
        #expect(await !desk.marks(on: [week]).events.isEmpty)
    }

    @Test("Switched, allowed, refused and moved about at random, a page never has an event of a calendar that is off or may not be read")
    func anything() async throws {
        var dice = HandwrittenSamples.Dice(17)
        let ids = ScriptedCalendars.calendars.map(\.id)
        let source = ScriptedCalendars(.allowed, events: Dictionary(uniqueKeysWithValues: ids.map { ($0, []) })), desk = desk(source)
        await desk.refresh()
        var held: [String: Int] = [:], isAllowed = true
        for step in 0..<400 {
            let id = ids[Int.random(in: 0..<ids.count, using: &dice)]
            switch Int.random(in: 0..<6, using: &dice) {
            case 0, 1: desk.show(id, Bool.random(using: &dice))
            case 2:
                isAllowed = Int.random(in: 0..<4, using: &dice) > 0
                await source.set(isAllowed ? .allowed : .refused)
                await desk.turn()
            case 3:
                held[id] = step
                await source.change(id, to: [PlannerEvent(title: "\(id) \(step)", color: .black, day: week.first.adding(step % 7), from: 60, to: 120)])
            default: break
            }
            let reads = await source.reads.count
            let marks = await desk.marks(on: [week, week.moved(by: step % 3)])
            let expected = isAllowed ? Set(held.filter { desk.shown.contains($0.key) }.map { "\($0.key) \($0.value)" }) : []
            #expect(Set(marks.events.map(\.title)) == expected, "step \(step)")
            let read = await source.reads.count > reads
            #expect(read == (isAllowed && !desk.shown.isEmpty))
        }
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    @Test("Weeks that follow each other are read at once, and pages far apart apart")
    func spans() {
        let days = CalendarDesk.spans(of: [week, week.moved(by: 1), week.moved(by: 9), Planner(.day, of: week.first.adding(3))])
        #expect(days == [week.first..<week.first.adding(14), week.first.adding(63)..<week.first.adding(70)])
        #expect(CalendarDesk.spans(of: []).isEmpty)
    }

    // MARK: On the page

    private func runtime(in controller: UIViewController?) -> PagedCanvasController? {
        (controller as? PagedCanvasController) ?? controller?.children.lazy.compactMap(runtime(in:)).first
    }

    @Test("The panel stands beside a planner's page or under it, gives way to what else floats, stays to read, and only a page with a date has it; an event that moves while the page is open moves on it")
    func stands() async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "Planner \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", geometry: .letter, paper: TemplateStyle.calendarWeek.template)
        let opened = await workspace.open(path: made.id, name: title)
        let editor = try #require(opened)
        let slot = workspace.toolbarSlot
        workspace.toolbarSlot = .top
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let shown = UIWindow(windowScene: scene), wide = CGSize(width: 1194, height: 834)
        shown.rootViewController = UIHostingController(rootView: RootView().environment(workspace))
        shown.isHidden = false
        shown.frame = CGRect(origin: .zero, size: wide)
        shown.layoutIfNeeded()
        try await waitUntil { self.runtime(in: shown.rootViewController)?.canvases[editor.currentPageID] != nil }
        let runtime = try #require(self.runtime(in: shown.rootViewController)), canvas = try #require(runtime.canvases[editor.currentPageID])
        let without = canvas.chromeInsets
        func reach(_ what: String, _ isSo: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(15)
            while !isSo(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            try #require(isSo(), "\(what): insets \(canvas.chromeInsets), \(runtime.view.bounds.size)")
        }
        func isBeside() -> Bool { canvas.chromeInsets.right > without.right + CalendarsPanel.width - 1 }
        func isUnder() -> Bool { canvas.chromeInsets.bottom > without.bottom + 160 }

        // The page has today, though nobody turned a calendar on.
        try await reach("today") { editor.notebook.plannerMarks.today == PlannerDay(.now) }
        #expect(MenuAction.calendars.isOffered(in: workspace.moment(for: .calendars)))
        workspace.perform(.calendars)
        try await reach("beside the page") { isBeside() && !isUnder() }
        let beside = canvas.chromeInsets.right
        shown.frame.size = CGSize(width: 390, height: 844)
        shown.layoutIfNeeded()
        try await reach("under it") { isUnder() && !isBeside() }
        shown.frame.size = wide
        shown.layoutIfNeeded()
        try await reach("beside it again") { isBeside() }
        workspace.perform(.readOnly)
        try await Task.sleep(for: .milliseconds(300))
        #expect(editor.isReading && isBeside(), "it changes nothing, so it stays to read")
        workspace.perform(.readOnly)
        workspace.perform(.insert(.elements))
        try await reach("elements in its place") { canvas.chromeInsets.right > beside + 1 }
        workspace.perform(.calendars)
        try await reach("and back") { canvas.chromeInsets.right == beside }
        editor.setZoomWindow(out: true)
        try await reach("away for the zoom window") { !isBeside() }
        editor.setZoomWindow(out: false)
        workspace.perform(.calendars)
        try await Task.sleep(for: .milliseconds(200))
        workspace.startFinding()
        try await reach("away for Find") { !isBeside() }
        workspace.find.close()

        await editor.setTemplate(.lined)
        #expect(!editor.isOnPlanner && !MenuAction.calendars.isOffered(in: workspace.moment(for: .calendars)))
        shown.isHidden = true
        shown.rootViewController = nil
        workspace.toolbarSlot = slot
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
    }

    @Test("Events follow what is in the calendars while the page is open, and a day that begins")
    func follows() async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "Planner \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", geometry: .letter, paper: TemplateStyle.calendarWeek.template)
        let opened = await workspace.open(path: made.id, name: title)
        let editor = try #require(opened)
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let source = ScriptedCalendars(.allowed), desk = desk(source)
        let screen = try LaidOutScreen(Color.clear.modifier(PlannerCalendars(editor: editor, desk: desk)), in: workspace, size: CGSize(width: 200, height: 200))
        func titles() -> Set<String> { Set(editor.notebook.plannerMarks.events.map(\.title)) }
        try await waitUntil { titles().contains("Dentist") }
        #expect(!titles().contains("Founders' day"))
        await source.change("personal", to: [PlannerEvent(title: "Dentist moved", color: .black, day: week.first, from: 600, to: 660)])
        try await waitUntil { titles().contains("Dentist moved") && !titles().contains("Dentist") }
        desk.show("holidays", true)
        try await waitUntil { titles().contains("Founders' day") }
        await desk.turn(at: .now.addingTimeInterval(86_400))
        try await waitUntil { editor.notebook.plannerMarks.today == PlannerDay(.now).adding(1) }
        // Off a planner nothing is asked, however much there changes.
        await editor.setTemplate(.lined)
        try await waitUntil { editor.plannersNear.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        let reads = await source.reads.count
        desk.show("holidays", false)
        await source.change("personal", to: [])
        try await Task.sleep(for: .milliseconds(700))
        #expect(await source.reads.count == reads)
        screen.close()
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    // MARK: How it stands

    @Test("The panel is whole beside the page and under it, asking, refused, listing and empty, up to the largest text, by day and by night", arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility5])
    func panel(_ typeSize: DynamicTypeSize) async throws {
        let dark = Theme.presets.first { $0.theme.invertsMix }?.theme
        let night = try #require(dark)
        let workspace = Workspace(), store = workspace.library.store, title = "Planner \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", geometry: .letter, paper: TemplateStyle.calendarWeek.template)
        let opened = await workspace.open(path: made.id, name: title)
        let editor = try #require(opened)
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let many = ScriptedCalendars.calendars + (0..<20).map { CalendarInfo(id: "\($0)", name: "Classes", account: "Another account with a long name", color: .black) }
        let sources: [(String, ScriptedCalendars)] = [
            ("asking", ScriptedCalendars(.unasked)), ("refused", ScriptedCalendars(.refused)), ("listing", ScriptedCalendars(.allowed)),
            ("none", ScriptedCalendars(.allowed, calendars: [])), ("many", ScriptedCalendars(.allowed, calendars: many)),
        ]
        for (name, source) in sources {
            for (size, place) in [(CGSize(width: CalendarsPanel.width, height: 720), ElementsPanel.Place.side), (CGSize(width: 366, height: 320), .foot), (CGSize(width: 720, height: 320), .foot)] {
                let desk = desk(source)
                await desk.refresh()
                let screen = try LaidOutScreen(
                    CalendarsPanel(editor: editor, desk: desk, place: place) {}.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top),
                    in: workspace, size: size, typeSize: typeSize, theme: place == .side ? .slate : night
                )
                let faults = try await screen.faults(), elements = try await screen.elements(), labels = elements.map(\.label)
                #expect(faults.isEmpty, "\(name) at \(size), \(typeSize): \(faults)")
                let title = elements.firstIndex { $0.label == "Calendars" }, line = title.flatMap { at in elements.dropFirst(at + 1).first { !$0.isButton } }
                #expect(title.map { elements[$0].frame.minX } == line?.frame.minX && line != nil, "\(name) at \(size): the title and the line under it")
                #expect(labels.contains("Close") && labels.contains("Go to today"), "\(name) at \(size), \(typeSize): \(labels)")
                screen.close()
            }
        }
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    @Test("Settings has the same switches once calendars were asked for, and nothing before", arguments: [DynamicTypeSize.large, .accessibility5])
    func settings(_ typeSize: DynamicTypeSize) async throws {
        let workspace = Workspace()
        for (source, first) in [(ScriptedCalendars(.allowed), "Classes"), (ScriptedCalendars(.refused), "Open Settings")] {
            let desk = desk(source), size = CGSize(width: 390, height: 1_600)
            await desk.refresh()
            let screen = try LaidOutScreen(SettingsPageBody(title: "Editor") { CalendarSettings(desk: desk) }, in: workspace, size: size, typeSize: typeSize)
            // The switch in a row of Settings is the system's, and its row is taller.
            let faults = try await screen.faults { label in desk.calendars.contains { label.hasPrefix($0.name) } }, labels = try await screen.elements().map(\.label)
            #expect(faults.isEmpty && labels.contains { $0.hasPrefix(first) }, "\(typeSize): \(faults) \(labels)")
            screen.close()
        }
        let unasked = desk(ScriptedCalendars(.unasked))
        await unasked.refresh()
        let screen = try LaidOutScreen(SettingsPageBody(title: "Editor") { CalendarSettings(desk: unasked) }, in: workspace, size: CGSize(width: 390, height: 800))
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await !screen.elements().contains { $0.label.contains("alendar") })
        screen.close()
        UserDefaults.standard.removeObject(forKey: Self.key)
    }

    @Test("The template picker has the dated planners with the dates their pages would have, one to change, and stands whole")
    func picker() async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "Planner \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", geometry: .letter, paper: TemplateStyle.calendarWeek.template)
        let opened = await workspace.open(path: made.id, name: title)
        let editor = try #require(opened)
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        for size in [CGSize(width: 640, height: 1_000), CGSize(width: 390, height: 1_900)] {
            let screen = try LaidOutScreen(TemplateSheet(editor: editor, purpose: .add(.after)), in: workspace, size: size)
            let labels = try await screen.elements().map(\.label)
            #expect(labels.contains { $0.hasPrefix("Calendar week, ") } && labels.contains { $0.hasPrefix("Calendar day, ") } && labels.contains { $0.hasPrefix("Calendar month, ") }, "\(labels)")
            #expect(labels.contains("Week of") && !labels.contains("Customize"), "\(labels)")
            screen.close()
        }
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
    }

    @Test("Last used, a week is a week whatever its date, and one saved is known by its paper")
    func recents() {
        let now = TemplateStyle.calendarWeek.template, later = now.with(planner: week.moved(by: 4))
        var recent = RecentTemplates()
        recent.use(now)
        recent.use(later)
        #expect(recent.templates == [later])
        #expect(recent.offered(after: now, count: 3).filter { $0.planner != nil }.count == 1)
        recent.replace(now, with: nil)
        #expect(recent.templates.isEmpty)
        #expect(TemplateStyle(later) == .calendarWeek && TemplateStyle(.blank) == .blank && TemplateStyle(later.with(pattern: .lined)) != .calendarWeek)
        #expect(PageNames.spoken(now, called: "Calendar week").hasPrefix("Calendar week, "))
    }
}
