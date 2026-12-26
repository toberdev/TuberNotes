import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UIKit

/// Everything the menu bar and the keyboard can ask for: what each is
/// called, its key if it has one, when it can be done, and what it does. A
/// row does what the control on screen of the same name does, by the same
/// call, so a menu is a second way to a thing and never a second version of
/// it (`Docs/Contract.md`, *A key acts on what is on the screen*).
enum MenuAction: Hashable {
    case settings
    case newNotebook, newWhiteboard, newFolder, newTab, newWindow, importFile
    case share, export(EditorViewModel.ExportScope), printPage, rename, lock, lockNow, closeTab
    case present, presentMode(PresentMode), myNotes, laser
    case fit, sidebar(SidebarPane), ask, appearance(PageAppearance?), pageNumber, readOnly, calendars, layers
    case layout(LibraryLayout), sort(LibrarySortKey), customizeToolbar
    case insert(InsertRow), writeDate(DateStamp)
    case addPage, goToPage, nextPage, previousPage
    case bookmark, sideTabs, tags, copyPage, pastePage, duplicatePage, rotate(PageRotation), changeTemplate, saveTemplate
    case clearPage, trashPage
    case duplicate, makeCard
    case pen, bucket, highlighter, tape, eraser, lasso, ruler, zoomWindow, text, answers, lastTool, penKind(InkKind), eraserMode(EraserMode)
    case nextTab, previousTab, home, openInNewWindow

    /// Where the app is, as a menu opens or a key comes down.
    struct Moment: Equatable {
        /// A notebook is open in front, and whether it is a whiteboard; nil
        /// at Home.
        var isWhiteboard: Bool?
        var tabs = 0
        var pages = 1
        /// The page being read, or gone to, from 0.
        var page = 0
        var focus = KeyboardFocus.nothing
        /// A sheet, a menu, a popover or an alert is up, or the background of
        /// a photo is being removed.
        var isCovered = false
        /// The bars are being arranged.
        var isArranging = false
        /// The notebook in front is open to read only.
        var isReading = false
        /// The notebook in front has a lock, and is behind it.
        var isLocked = false
        var isShut = false

        /// Home shows the documents, where New is.
        var canMakeNotebook = false
        /// Home shows notebooks to put in order.
        var listsNotebooks = false

        /// What Insert has here, and what the sidebar has or may have.
        var insert: Set<InsertRow> = []
        var panes: Set<SidebarPane> = []
        /// The page has something on it that Clear page would take.
        var hasItems = false
        /// What showing or hiding every answer on the page would do next; nil
        /// on a page with no tape.
        var liftsTapes: Bool?
        var canPastePage = false
        var hasSideTabs = false
        /// Another tool was in hand before this one.
        var hasLastTool = false
        /// The window is large enough to show the page over a zoom window.
        var hasRoomForZoomWindow = true
        /// The page being read is in layers, and one of them is written on.
        var hasLayers = false
        /// The page being read has a date.
        var isOnPlanner = false
        /// Something is presented, and whether it is the notebook in front.
        var isPresenting = false
        var isPresented = false
        /// The page has room for My notes under it.
        var hasRoomForNotes = false
        /// Something on the page being read is selected.
        var hasSelection = false
        /// The iPad lets the app have more than one window.
        var hasWindows = false

        var isInNotebook: Bool { isWhiteboard != nil }
        var hasPages: Bool { isWhiteboard == false }
        var isOnPage: Bool { isInNotebook && !isArranging }
        /// And it may be changed.
        var isEditing: Bool { isOnPage && !isReading }
    }

    /// Whether the row is in its menu at all: what this iPad has no way to do is
    /// not.
    func isThere(in moment: Moment) -> Bool { moment.hasWindows || ![.newWindow, .openInNewWindow].contains(self) }

    /// Whether it can be done now; a row that can't is dimmed, never gone.
    func isOffered(in moment: Moment) -> Bool {
        guard !moment.isCovered else { return false }
        // Behind a lock there is the way out, and nothing of the notebook.
        if moment.isShut, self == .present { return moment.isPresenting }
        if moment.isShut { return [.settings, .newTab, .home, .closeTab].contains(self) || (self == .newWindow && moment.hasWindows) || ([.nextTab, .previousTab].contains(self) && moment.tabs > 1) }
        return switch self {
        case .settings: true
        case .newNotebook, .newWhiteboard, .newFolder, .importFile: !moment.isInNotebook && moment.canMakeNotebook
        case .layout, .sort: !moment.isInNotebook && moment.listsNotebooks
        case .newTab, .closeTab, .home, .customizeToolbar: moment.isInNotebook
        case .newWindow: moment.hasWindows
        case .openInNewWindow: moment.hasWindows && moment.isInNotebook
        case .nextTab, .previousTab: moment.tabs > (moment.isInNotebook ? 1 : 0)
        case .lockNow: moment.isInNotebook && !moment.isArranging && moment.isLocked
        case .share, .export(.thisPage), .export(.allPages), .printPage, .rename, .lock, .appearance, .readOnly: moment.isInNotebook && !moment.isArranging
        case .export(.somePages): moment.hasPages && moment.pages > 1 && !moment.isArranging
        case .export(.selection): false
        case .ask: moment.isInNotebook && !moment.isArranging
        case .pageNumber: moment.hasPages && !moment.isArranging
        case .sidebar(let pane): moment.isInNotebook && !moment.isArranging && moment.panes.contains(pane)
        case .insert(.record): moment.isOnPage && !moment.insert.isDisjoint(with: [.record, .stopRecording])
        case .insert(let row): moment.isOnPage && moment.insert.contains(row)
        case .writeDate: moment.isOnPage && moment.insert.contains(.date)
        case .fit: moment.isOnPage
        // One with a lock is shown to nobody; what is shown can always end.
        case .present: moment.isPresenting || moment.isOnPage && !moment.isLocked
        case .presentMode: moment.isPresenting
        case .myNotes: moment.isPresented && moment.hasRoomForNotes
        case .laser: moment.isPresented && moment.isOnPage
        case .duplicatePage: moment.isEditing
        // Return, with ⌘ or not, is a field's.
        case .addPage: moment.isEditing && moment.focus != .field
        case .goToPage: moment.isOnPage && moment.hasPages && moment.pages > 1
        case .sideTabs: moment.isOnPage && moment.hasPages && (moment.hasSideTabs || !moment.isReading)
        // Their keys come before typing's own use of them, so they are dimmed
        // while anything is typed in.
        case .nextPage: moment.isOnPage && moment.focus == .nothing && moment.page + 1 < moment.pages
        case .previousPage: moment.isOnPage && moment.focus == .nothing && moment.page > 0
        case .copyPage, .saveTemplate: moment.isOnPage && moment.hasPages
        case .calendars: moment.isOnPage && moment.isOnPlanner
        case .tags: moment.isEditing
        case .duplicate: moment.isEditing && moment.hasSelection
        case .makeCard: moment.isOnPage && moment.hasSelection
        case .layers: moment.isEditing && moment.hasPages
        case .bookmark, .rotate, .changeTemplate: moment.isEditing && moment.hasPages
        case .pastePage: moment.isEditing && moment.hasPages && moment.canPastePage
        case .clearPage: moment.isEditing && moment.hasItems
        case .trashPage: moment.isEditing && moment.hasPages && moment.pages > 1
        case .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .ruler, .penKind, .eraserMode: moment.isEditing
        case .answers: moment.isOnPage && moment.liftsTapes != nil
        case .zoomWindow: moment.isEditing && moment.hasRoomForZoomWindow
        case .lastTool: moment.isEditing && moment.hasLastTool
        case .text: moment.isEditing && moment.hasPages
        }
    }

    func title(in moment: Moment) -> String {
        let page = moment.isWhiteboard == true ? "board" : "page"
        return switch self {
        case .settings: "Settings"
        case .newNotebook: "New notebook"
        case .newWhiteboard: "New whiteboard"
        case .newFolder: "New folder"
        case .newTab: "New tab"
        case .newWindow: "New window"
        case .importFile: "Import"
        case .share: "Share"
        case .export(.thisPage): "This \(page)"
        case .export(.allPages): "All \(page)s"
        case .export: "Some \(page)s"
        case .printPage: "Print this \(page)"
        case .lock: moment.isLocked ? "Remove lock" : "Lock"
        case .rename: "Rename"
        case .lockNow: "Lock now"
        case .closeTab: "Close tab"
        case .fit: "Zoom to fit"
        case .present: PresentDesk.title(isOn: moment.isPresenting)
        case .presentMode(let mode): mode.title
        case .myNotes: "My notes"
        case .laser: ChromeItem.laser.title
        case .sidebar(let pane): pane.title(onWhiteboard: moment.isWhiteboard == true)
        case .ask: "Ask"
        case .appearance(let own): PageAppearance.title(of: own)
        case .pageNumber: "Show page number"
        case .readOnly: "Read only"
        case .calendars: "Calendars"
        case .duplicate: "Duplicate"
        case .makeCard: "Make a card"
        case .layers: "Layers"
        case .layout(let layout): layout.title
        case .sort(let key): key.title
        case .customizeToolbar: CustomizeChromeButton.title
        case .insert(.record) where moment.insert.contains(.stopRecording): InsertRow.stopRecording.title
        case .insert(let row): row.title
        case .writeDate(let stamp): stamp.words(for: .now)
        case .addPage: "Add \(page)"
        case .goToPage: "Go to \(page)"
        case .nextPage: "Next \(page)"
        case .previousPage: "Previous \(page)"
        case .bookmark: "Bookmark \(page)"
        case .sideTabs: "Side tabs"
        case .tags: "Tags"
        case .copyPage: "Copy \(page)"
        case .pastePage: "Paste \(page)"
        case .duplicatePage: "Duplicate \(page)"
        case .rotate(let turn): turn.title
        case .changeTemplate: "Change template"
        case .saveTemplate: "Save as template"
        case .clearPage: moment.hasLayers ? "Clear layer" : "Clear \(page)"
        case .trashPage: "Move to Trash"
        case .pen: "Pen"
        case .bucket: "Paint bucket"
        case .highlighter: "Highlighter"
        case .tape: "Tape"
        case .answers: Answers.title(lifts: moment.liftsTapes ?? true)
        case .eraser: "Eraser"
        case .lasso: "Lasso"
        case .ruler: "Ruler"
        case .zoomWindow: "Zoom window"
        case .text: "Text"
        case .lastTool: "Last tool"
        case .penKind(let kind): kind.name
        case .eraserMode(let mode): mode.name
        case .nextTab: "Next tab"
        case .previousTab: "Previous tab"
        case .home: "Home"
        case .openInNewWindow: "Open in new window"
        }
    }

    /// Its key, where people expect one: the ones Apple's apps share, and a
    /// tool's letter.
    var shortcut: KeyboardShortcut? {
        switch self {
        case .settings: KeyboardShortcut(",")
        case .newNotebook: KeyboardShortcut("n")
        case .newFolder: KeyboardShortcut("n", modifiers: [.command, .shift])
        case .newTab: KeyboardShortcut("t")
        // ⌘N, the system's own for it, makes a notebook here.
        case .newWindow: KeyboardShortcut("n", modifiers: [.command, .option])
        case .closeTab: KeyboardShortcut("w")
        case .printPage: KeyboardShortcut("p")
        case .duplicate: KeyboardShortcut("d")
        case .fit: KeyboardShortcut("0")
        case .addPage: KeyboardShortcut(.return)
        // ⌘G is Find next, there as in every app.
        case .goToPage: KeyboardShortcut("g", modifiers: [.command, .option])
        case .nextPage: KeyboardShortcut(.pageDown, modifiers: [])
        case .previousPage: KeyboardShortcut(.pageUp, modifiers: [])
        case .pen: KeyboardShortcut("p", modifiers: [])
        case .highlighter: KeyboardShortcut("h", modifiers: [])
        case .eraser: KeyboardShortcut("e", modifiers: [])
        case .lasso: KeyboardShortcut("l", modifiers: [])
        case .ruler: KeyboardShortcut("r", modifiers: [])
        case .zoomWindow: KeyboardShortcut("z", modifiers: [])
        case .text: KeyboardShortcut("t", modifiers: [])
        // A dot of light: l is the lasso's.
        case .laser: KeyboardShortcut("d", modifiers: [])
        case .present: KeyboardShortcut("p", modifiers: [.command, .option])
        case .lastTool: KeyboardShortcut("q", modifiers: [])
        case .nextTab: KeyboardShortcut(.tab, modifiers: .control)
        case .previousTab: KeyboardShortcut(.tab, modifiers: [.control, .shift])
        case .home: KeyboardShortcut("l", modifiers: [.command, .shift])
        default: nil
        }
    }
}

extension Workspace {
    /// Where the app is, for `action`: what takes asking of the pasteboard or
    /// the page is asked only for the row that needs it.
    func moment(for action: MenuAction) -> MenuAction.Moment {
        let editor = activeTab?.editor, locks = library.locks
        var now = MenuAction.Moment(
            isWhiteboard: editor?.isWhiteboard, tabs: tabs.count, pages: editor?.pageCount ?? 0,
            page: editor?.shownPageIndex ?? 0, focus: .now,
            isCovered: scene?.keyWindow?.rootViewController?.presentedViewController != nil || editor?.isPhotoLifted == true || editor?.colorPick != nil,
            isArranging: isArrangingChrome, isReading: editor?.isReading ?? false,
            isLocked: activeTabID.map(locks.isLocked) ?? false, isShut: activeTabID.map { !locks.isOpen($0) } ?? false,
            canMakeNotebook: browser.section == .documents && !browser.isSelecting,
            listsNotebooks: ![.trash, .tasks, .review].contains(browser.section)
        )
        now.isPresenting = present.isOn
        now.isPresented = present.isOn && present.session?.notebook == activeTabID
        now.hasRoomForNotes = present.layout?.canShowNotes ?? false
        now.hasWindows = app.canOpenWindows
        guard let editor, !now.isShut else { return now }
        switch action {
        case .insert, .writeDate: now.insert = Set(insertRows(in: editor).joined())
        case .sidebar: now.panes = Set(sidebarTabs(of: editor).mayHold)
        case .clearPage:
            now.hasItems = !editor.currentItemCounts.isEmpty
            now.hasLayers = editor.layerWrittenOn != nil
        case .pastePage: now.canPastePage = editor.canPastePage
        case .sideTabs: now.hasSideTabs = !editor.sections.isEmpty
        case .lastTool: now.hasLastTool = editor.hasLastTool
        case .answers: now.liftsTapes = editor.liftsTapes
        case .zoomWindow: now.hasRoomForZoomWindow = editor.canShowZoomWindow
        case .calendars: now.isOnPlanner = editor.isOnPlanner
        case .duplicate, .makeCard: now.hasSelection = editor.hasSelection
        default: break
        }
        return now
    }

    /// Whether a row that is a state is the one that holds; nil for a row
    /// that is not one.
    func holds(_ action: MenuAction) -> Bool? {
        // What is ticked for a notebook behind its lock is its own business.
        let editor = activeTab.flatMap { library.locks.isOpen($0.id) ? $0.editor : nil }
        return switch action {
        case .sidebar(let pane): editor.map { shows(pane, of: $0) } ?? false
        case .ask: editor != nil && isAskOpen
        case .appearance(let own): editor.map { $0.ownAppearance == own } ?? false
        case .pageNumber: savedEditorChrome.showsPageNumber
        case .readOnly: editor?.isReading ?? false
        case .presentMode(let mode): present.isOn && present.options.mode == mode
        case .myNotes: present.layout?.notes != nil
        case .laser: editor?.isLaserOn ?? false
        case .layout(let layout): browser.options.layout == layout
        case .sort(let key): browser.options.sortKey == key
        case .customizeToolbar: isArrangingChrome
        case .writeDate(let stamp): dateStamp == stamp
        // A board keeps its name where a page keeps its bookmark.
        case .bookmark: editor.map { !$0.isWhiteboard && $0.isCurrentPageBookmarked } ?? false
        // The laser lies over the tool that is kept for after it.
        case .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .text, .penKind, .eraserMode:
            editor.map { !$0.isLaserOn && isHeld(action, by: $0.tool) } ?? false
        case .ruler: editor?.isRulerOut ?? false
        case .zoomWindow: editor?.showsZoomWindow ?? false
        default: nil
        }
    }

    private func isHeld(_ action: MenuAction, by tool: EditorTool) -> Bool {
        switch action {
        case .pen: tool.isPen
        case .bucket: tool.isBucket
        case .highlighter: tool.kind == .ink(.highlighter)
        case .tape: tool.isTape
        case .eraser: tool.kind == .eraser
        case .lasso: if case .lasso = tool { true } else { false }
        case .text: tool.kind == .text
        case .penKind(let kind): tool.kind == .ink(kind)
        case .eraserMode(let mode): if case .erase(let eraser) = tool { eraser.mode == mode } else { false }
        default: false
        }
    }

    /// Does what `action` says, if it can be done as things are now.
    func perform(_ action: MenuAction) {
        guard action.isOffered(in: moment(for: action)) else { return }
        switch action {
        case .settings: isSettingsShown = true
        case .newNotebook: ask(.newNotebook)
        case .newWhiteboard: ask(.newWhiteboard)
        case .newFolder: ask(.newFolder)
        case .importFile: ask(.importFile)
        case .layout(let layout): browser.options.layout = layout
        case .sort(let key): browser.options = browser.options.tapping(key)
        case .newTab, .home: showLibrary()
        case .newWindow: app.openWindow(from: self)
        case .openInNewWindow: if let id = activeTabID { openInNewWindow(id) }
        case .present where present.isOn: present.stop()
        case .presentMode(let mode): present.choose(mode)
        case .closeTab:
            guard let id = activeTabID else { return }
            Task { await close(tabID: id) }
        case .nextTab: stepTab(by: 1)
        case .previousTab: stepTab(by: -1)
        default:
            if let tab = activeTab { perform(action, in: tab) }
        }
    }

    private func perform(_ action: MenuAction, in tab: Tab) {
        let editor = tab.editor
        switch action {
        case .share: ask(.share)
        case .printPage: ask(.print)
        case .export(let scope): editor.draftExport(anew: scope, named: tab.name)
        case .fit: editor.zoomToFit()
        case .present: present.toggle(tab.id)
        case .myNotes: present.showNotes(present.layout?.notes == nil)
        case .laser: editor.setLaser(on: !editor.isLaserOn)
        case .sidebar(let pane): toggle(pane, of: editor)
        case .ask: isAskOpen.toggle()
        case .appearance(let own): editor.setOwnAppearance(own)
        case .pageNumber:
            var chrome = savedEditorChrome
            chrome.showsPageNumber.toggle()
            app.arrangeEditor(chrome)
        case .readOnly: editor.setReading(!editor.isReading)
        case .lock: toggleLock(of: tab.id, named: tab.name)
        case .rename: renaming = tab.id
        case .lockNow: lockNow(tab.id)
        case .calendars: ask(.calendars)
        case .duplicate: editor.duplicateSelection()
        case .makeCard: editor.makeCardOfSelection()
        case .layers: ask(.layers)
        case .customizeToolbar: arrangeChrome(!isArrangingChrome, reduced: UIAccessibility.isReduceMotionEnabled)
        case .insert(.date): writeDate(dateStamp, in: editor)
        case .insert(.record): ask(.insert(recordings.recorder.session == nil ? .record : .stopRecording))
        case .insert(let row): ask(.insert(row))
        case .writeDate(let stamp): writeDate(stamp, in: editor)
        case .addPage: if editor.isWhiteboard { editor.addBoard(after: editor.currentPageID) } else { editor.addPage(after: editor.currentPageID) }
        case .goToPage: ask(.goToPage)
        case .nextPage: editor.turn(by: 1)
        case .previousPage: editor.turn(by: -1)
        case .bookmark: editor.toggleBookmark()
        case .sideTabs: ask(.sideTabs)
        case .tags: ask(.tags)
        case .copyPage: Task { await editor.copyCurrentPage() }
        case .pastePage: Task { await editor.pastePage() }
        case .duplicatePage:
            Task {
                if editor.isWhiteboard { await editor.duplicateBoard(editor.currentPageID) } else { await editor.duplicatePage(editor.currentPageID) }
            }
        case .rotate(let turn): editor.rotateCurrentPage(by: turn)
        case .changeTemplate: ask(.page(.paper))
        case .saveTemplate: ask(.page(.saveTemplate))
        case .clearPage: editor.clearCurrentPage()
        case .trashPage: editor.moveCurrentPageToTrash()
        case .pen: editor.select(.ink(editor.lastPen))
        case .bucket: editor.selectBucket()
        case .highlighter: editor.select(.ink(.highlighter))
        case .tape: editor.selectTape()
        case .answers: editor.liftTapes(editor.liftsTapes ?? true)
        case .penKind(let kind): editor.select(.ink(kind))
        case .eraser: editor.selectEraser()
        case .eraserMode(let mode): editor.selectEraser(mode)
        case .lasso: editor.selectLasso()
        case .ruler: editor.setRuler(out: !editor.isRulerOut)
        case .zoomWindow: editor.setZoomWindow(out: !editor.isZoomWindowOut)
        case .text: editor.selectText()
        case .lastTool: editor.takeLastTool()
        case .settings, .newNotebook, .newWhiteboard, .newFolder, .importFile, .layout, .sort, .newTab, .home, .closeTab, .nextTab, .previousTab, .presentMode,
            .newWindow, .openInNewWindow:
            TNPrecondition.fail("\(action) is not a notebook's")
        }
    }

    /// The next tab round, or from Home the first or the last.
    private func stepTab(by step: Int) {
        guard !tabs.isEmpty else { return }
        let at = tabs.firstIndex { $0.id == activeTabID } ?? (step > 0 ? -1 : tabs.count)
        activeTabID = tabs[(at + step + tabs.count) % tabs.count].id
    }
}
