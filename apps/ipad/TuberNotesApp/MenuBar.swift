import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UIKit

/// The menu bar, and with it every shortcut, which iPadOS also lists while ⌘
/// is held.
///
/// The menus are built once and never again. What can be done, what is
/// ticked and what a board calls a page are asked as a menu opens or its key
/// comes down (`validate`), so nothing here watches the notebook, and a
/// stroke, a scroll or a page turned costs the menu bar nothing. SwiftUI's
/// `Commands` would read all of it as it changed, and build every menu again.
///
/// It is the application's delegate because the application is where a
/// command nothing on screen takes comes to rest.
final class MenuBar: UIResponder, UIApplicationDelegate {
    /// What a menu or a key acts on: the window in front, asked for each time.
    private var workspace: Workspace? { AppDesk.ofTheApp?.front }

    /// Whose scene it is: another screen's, where the system has one for the app
    /// (`PresentScene`), or a window's (`WindowScene`).
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        switch session.role {
        case .windowExternalDisplayNonInteractive: configuration.delegateClass = PresentScene.self
        case .windowApplication: configuration.delegateClass = WindowScene.self
        default: break
        }
        return configuration
    }

    /// How often the system has had the menus built, which it says in the log.
    private var builds = 0

    /// One row, or a menu inside a menu.
    enum Entry {
        case row(MenuAction)
        case menu(String, [[MenuAction]])

        var actions: [MenuAction] {
            switch self {
            case .row(let action): [action]
            case .menu(_, let groups): groups.flatMap { $0 }
            }
        }
    }

    struct Menu {
        let title: String
        let groups: [[Entry]]
    }

    static let application = Menu(title: "TuberNotes", groups: [[.row(.settings)]])
    static let file = Menu(title: "File", groups: [
        rows(.newNotebook, .newWhiteboard, .newFolder, .newTab, .newWindow),
        rows(.importFile),
        [.row(.share), .menu("Export", [[.export(.thisPage), .export(.allPages), .export(.somePages)]]), .row(.printPage)],
        rows(.rename, .lock, .lockNow),
        rows(.closeTab),
    ])
    /// Under the system's own rows, for what is selected on the page.
    static let edit = Menu(title: "Edit", groups: [rows(.duplicate, .makeCard)])
    static let view = Menu(title: "View", groups: [
        rows(.fit),
        [.row(.present), .menu("On the other screen", [PresentMode.allCases.map(MenuAction.presentMode)]), .row(.myNotes)],
        SidebarPane.allCases.map { .row(.sidebar($0)) } + rows(.ask),
        [.menu("Page appearance", [[.appearance(nil), .appearance(.light), .appearance(.dark)]]), .row(.pageNumber), .row(.readOnly), .row(.layers), .row(.calendars)],
        rows(.layout(.grid), .layout(.list)) + [.menu("Sort by", [LibrarySortKey.shown.map(MenuAction.sort)])],
        rows(.customizeToolbar),
    ])
    static let insert = Menu(title: "Insert", groups: InsertRow.everything.map { group in
        group.flatMap { row -> [Entry] in
            row == .date
                ? [.row(.insert(.date)), .menu(InsertRow.otherDates, [DateStamp.allCases.map(MenuAction.writeDate)])]
                : [.row(.insert(row))]
        }
    })
    static let page = Menu(title: "Page", groups: [
        rows(.addPage, .goToPage, .nextPage, .previousPage),
        rows(.bookmark, .tags, .sideTabs),
        rows(.copyPage, .pastePage, .duplicatePage) + [.menu("Rotate", [PageRotation.shown.map(MenuAction.rotate)])],
        rows(.changeTemplate, .saveTemplate),
        rows(.clearPage, .trashPage),
    ])
    static let tools = Menu(title: "Tools", groups: [
        rows(.pen, .bucket, .highlighter, .tape, .eraser, .lasso, .ruler, .zoomWindow, .text, .laser),
        rows(.lastTool, .answers),
        [.menu("Pens", [InkKind.pens.map(MenuAction.penKind)]), .menu("Erasers", [EraserMode.allCases.map(MenuAction.eraserMode)])],
    ])
    static let window = Menu(title: "Window", groups: [rows(.nextTab, .previousTab, .home), rows(.openInNewWindow)])

    static let menus = [application, file, edit, view, insert, page, tools, window]
    /// Every row there is, which a command names by its place here.
    static let actions = menus.flatMap { $0.groups.flatMap { $0.flatMap(\.actions) } }

    private static func rows(_ actions: MenuAction...) -> [Entry] { actions.map(Entry.row) }

    // MARK: Building

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        builds += 1
        TNLog.event(.lifecycle, "menus built, \(builds)")
        builder.replaceChildren(ofMenu: .preferences) { _ in Self.groups(of: Self.application) }
        // The app has no Open: a file comes in by Import. A new window is the
        // app's own row, since the system's has the key New notebook has.
        builder.remove(menu: .open)
        builder.remove(menu: .newItem)
        builder.replaceChildren(ofMenu: .file) { Self.groups(of: Self.file) + $0 }
        builder.replaceChildren(ofMenu: .edit) { $0 + Self.groups(of: Self.edit) }
        FindCommands.add(to: builder)
        builder.replaceChildren(ofMenu: .view) { Self.groups(of: Self.view) + $0 }
        builder.replaceChildren(ofMenu: .window) { [Self.groups(of: Self.window), [openTabs], $0].flatMap { $0 } }
        var before = UIMenu.Identifier.view
        for menu in [Self.insert, Self.page, Self.tools] {
            let made = UIMenu(title: menu.title, identifier: UIMenu.Identifier("tn.menu.\(menu.title)"), children: Self.groups(of: menu))
            builder.insertSibling(made, afterMenu: before)
            before = made.identifier
        }
    }

    static func groups(of menu: Menu) -> [UIMenuElement] {
        menu.groups.map { UIMenu(options: .displayInline, children: $0.map(element)) }
    }

    private static func element(_ entry: Entry) -> UIMenuElement {
        switch entry {
        case .row(let action): command(action)
        case .menu(let title, let groups):
            UIMenu(title: title, children: groups.count == 1 ? groups[0].map(command) : groups.map { UIMenu(options: .displayInline, children: $0.map(command)) })
        }
    }

    private static func command(_ action: MenuAction) -> UICommand {
        guard let place = actions.firstIndex(of: action) else { TNPrecondition.fail("\(action) is in no menu") }
        let title = action.title(in: MenuAction.Moment())
        guard let shortcut = action.shortcut else {
            return UICommand(title: title, action: #selector(choose(_:)), propertyList: place, attributes: action == .trashPage ? .destructive : [])
        }
        let key = UIKeyCommand(
            title: title, action: #selector(choose(_:)), input: shortcut.input, modifierFlags: shortcut.flags, propertyList: place
        )
        // The system has a use of its own for these: ⌃⇥ moves its focus, and
        // the page keys scroll what is under them.
        key.wantsPriorityOverSystemBehavior = ["\t", UIKeyCommand.inputPageUp, UIKeyCommand.inputPageDown].contains(shortcut.input)
        return key
    }

    /// The open notebooks by name, made as the menu opens.
    private var openTabs: UIDeferredMenuElement {
        .uncached { [weak self] done in
            guard let workspace = self?.workspace else { return done([]) }
            done([UIMenu(title: "Open notebooks", options: .displayInline, children: workspace.tabs.map { tab in
                UIAction(title: tab.name, state: tab.id == workspace.activeTabID ? .on : .off) { [weak workspace] _ in
                    guard let workspace, workspace.tabs.contains(where: { $0.id == tab.id }) else { return }
                    workspace.activeTabID = tab.id
                }
            })])
        }
    }

    // MARK: Asked as a menu opens or a key comes down

    override func validate(_ command: UICommand) {
        super.validate(command)
        guard let action = Self.action(of: command) else { return }
        guard let workspace else {
            command.attributes.insert(.disabled)
            return
        }
        // Not known until the notebook's recordings are asked for once.
        if action == .sidebar(.recordings), let id = workspace.activeTabID, workspace.recordings.presence(in: id) == .unknown {
            Task {
                await workspace.recordings.book.load(id)
                UIMenuSystem.main.setNeedsRevalidate()
            }
        }
        let moment = workspace.moment(for: action)
        command.title = action.title(in: moment)
        command.state = workspace.holds(action) == true ? .on : .off
        if action.isOffered(in: moment) { command.attributes.remove(.disabled) } else { command.attributes.insert(.disabled) }
        if action.isThere(in: moment) { command.attributes.remove(.hidden) } else { command.attributes.insert(.hidden) }
    }

    @objc func choose(_ sender: UICommand) {
        guard let action = Self.action(of: sender) else { return }
        workspace?.perform(action)
    }

    private static func action(of command: UICommand) -> MenuAction? {
        guard command.action == #selector(choose(_:)), let place = command.propertyList as? Int, actions.indices.contains(place) else { return nil }
        return actions[place]
    }
}

extension KeyboardShortcut {
    /// The key as UIKit spells it.
    var input: String {
        switch key {
        case .pageUp: UIKeyCommand.inputPageUp
        case .pageDown: UIKeyCommand.inputPageDown
        default: String(key.character)
        }
    }

    var flags: UIKeyModifierFlags {
        var flags: UIKeyModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.alternate) }
        return flags
    }
}
