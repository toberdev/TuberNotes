import Foundation
import Observation
import TNModel

package enum LibrarySortKey: String, Codable, CaseIterable, Sendable {
    case dateCreated, lastModified, name, type

    /// Dates newest first; names and kinds A to Z.
    package var defaultAscending: Bool {
        switch self {
        case .dateCreated, .lastModified: false
        case .name, .type: true
        }
    }
}

package enum LibraryLayout: String, Codable, Sendable {
    case grid, list
}

/// Which of the library screen's three arrangements is drawn. Every one is a
/// view over the same `LibraryBrowser`: the listing, the place, the search,
/// the sort and the selection are the browser's, and none is kept per
/// arrangement. Not `LibraryLayout`, which is grid or list inside any of
/// them.
package enum LibraryPresentation: String, Codable, CaseIterable, Sendable {
    /// No sidebar: the collections in a segmented control along the top, and
    /// the open notebooks in a dock at the bottom.
    case tabs
    /// The collections and the folder tree in a pane beside the listing.
    /// The arrangement closest to the library before there was a choice, so
    /// it is the built-in.
    case sidebar
    /// The collections along the top, and a tapped notebook's details in an
    /// inspector floating over the listing's trailing edge.
    case inspector
}

/// What the New notebook sheet opens on: the size and paper last created
/// here.
///
/// A `PageGeometry` rather than a catalogue name, because the catalogue —
/// `PageSize` — lives in `TNEditor`, which the library does not import, and
/// `PageSize.matching(_:)` recovers the name at the sheet from the two
/// numbers.
package struct NotebookSetup: Codable, Equatable, Sendable {
    package let geometry: PageGeometry
    /// The pattern, which was all there was once, and the whole template
    /// when it is more than that: a record from before has no such field,
    /// and one that did not decode would take every view option with it.
    private let paperKind: DrawnPaper
    private let template: PageTemplate?

    private enum CodingKeys: String, CodingKey { case geometry, paperKind = "paper", template }

    package var paper: PageTemplate { template ?? PageTemplate(paperKind) }

    package init(geometry: PageGeometry, paper: PageTemplate) {
        self.geometry = geometry
        paperKind = paper.pattern
        template = paper == PageTemplate(paper.pattern) ? nil : paper
    }
}

/// What a double tap on New makes: what the tile of that name in New's menu
/// makes.
package enum NewDoubleTap: String, Codable, CaseIterable, Sendable {
    /// A notebook on the last setup, opened at once. The built-in.
    case quickNote
    /// New's menu turned over to a new notebook's setup.
    case notebook
    /// The same, to a new whiteboard's.
    case whiteboard
}

/// How every listing is shown. One global setting, not one per folder.
///
/// One record under one key (`Docs/Contract.md`, *A preference is one value
/// under one key*): a record saved before a field joined it does not decode,
/// and the whole of it reads as the built-in.
package struct LibraryViewOptions: Codable, Equatable, Sendable {
    package var presentation = LibraryPresentation.sidebar
    package var layout = LibraryLayout.grid
    package var sortKey = LibrarySortKey.lastModified
    package var ascending = false
    /// nil until a notebook has been created on this device, which is what
    /// makes the sheet's built-in default the one it opens on the first time.
    package var newNotebook: NotebookSetup?
    package var newDoubleTap = NewDoubleTap.quickNote

    package init(
        presentation: LibraryPresentation = .sidebar,
        layout: LibraryLayout = .grid,
        sortKey: LibrarySortKey = .lastModified,
        ascending: Bool = false,
        newNotebook: NotebookSetup? = nil,
        newDoubleTap: NewDoubleTap = .quickNote
    ) {
        self.presentation = presentation
        self.layout = layout
        self.sortKey = sortKey
        self.ascending = ascending
        self.newNotebook = newNotebook
        self.newDoubleTap = newDoubleTap
    }

    /// The active key flips its direction; a new key takes its own default.
    package func tapping(_ key: LibrarySortKey) -> LibraryViewOptions {
        var next = self
        if key == sortKey {
            next.ascending.toggle()
        } else {
            next.sortKey = key
            next.ascending = key.defaultAscending
        }
        return next
    }

    /// Folders and notebooks interleave under every key except `.type`,
    /// which puts folders first whichever way it runs and orders names
    /// within each kind. A name compare breaks every other tie, so the order
    /// is stable across reloads.
    package func sorted(_ items: [LibraryItem]) -> [LibraryItem] {
        items.sorted { a, b in
            let byKey: ComparisonResult
            switch sortKey {
            case .dateCreated: byKey = compare(a.createdAt, b.createdAt)
            case .lastModified: byKey = compare(a.modifiedAt, b.modifiedAt)
            case .name: byKey = a.name.localizedStandardCompare(b.name)
            case .type:
                if a.kind != b.kind { return a.kind == .folder }
                byKey = a.name.localizedStandardCompare(b.name)
            }
            if byKey != .orderedSame { return ascending ? byKey == .orderedAscending : byKey == .orderedDescending }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

/// How Home lists the library, one choice for every window, kept as it is made.
@MainActor @Observable
package final class HomeOptions {
    @ObservationIgnored private let store: any LibraryViewOptionsStore
    package var value: LibraryViewOptions {
        didSet { if value != oldValue { store.save(value) } }
    }

    package init(store: any LibraryViewOptionsStore) {
        self.store = store
        value = store.load() ?? LibraryViewOptions()
    }
}

/// Where the options are kept between launches. The app's store is
/// `UserDefaults`; a test's is memory.
package protocol LibraryViewOptionsStore: Sendable {
    func load() -> LibraryViewOptions?
    func save(_ options: LibraryViewOptions)
}
