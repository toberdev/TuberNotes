import Foundation

/// How the editor's chrome is laid out, what the top row does with more open
/// notebooks than it has room for, and whether a turn says which page it came
/// to: one preference, under
/// `tn.editorChrome`, held by `Workspace` (`Docs/Contract.md`, *A preference
/// is one value under one key*). They are the person's to choose, and none is
/// notebook or library state.
struct EditorChromeOptions: Codable, Equatable, Sendable {
    var layout: EditorLayout
    var tabOverflow: TabOverflow
    private var pageNumber: Bool?

    /// Whether the page's number shows as the pages turn (`PageCount`).
    var showsPageNumber: Bool {
        get { pageNumber ?? true }
        set { pageNumber = newValue ? nil : false }
    }

    init(layout: EditorLayout, tabOverflow: TabOverflow, showsPageNumber: Bool = true) {
        self.layout = layout
        self.tabOverflow = tabOverflow
        self.pageNumber = showsPageNumber ? nil : false
    }

    /// The top row, and the switcher when its tabs do not fit. Which of the
    /// two answers to many notebooks opens first is not decided; the
    /// switcher is the default until it is.
    static let builtIn = EditorChromeOptions(layout: .topRow, tabOverflow: .switcher)
}

/// The editor's two layouts: three capsules of glass floating along the top,
/// or two flush bars across it with a small capsule of the pens under them.
enum EditorLayout: String, Codable, CaseIterable, Sendable {
    case topRow
    case classic
}

/// What the top row does once the open notebooks no longer fit in its tabs
/// capsule: show the one open and a count that opens a menu of them all, or
/// lay every tab in a second row under it. Until they outgrow it, neither
/// shows; the Classic layout's tab row runs the width of the screen and
/// scrolls, so it has no use for either.
enum TabOverflow: String, Codable, CaseIterable, Sendable {
    case switcher
    case strip
}
