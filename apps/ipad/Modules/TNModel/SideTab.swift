import Foundation
import TNCore

/// A color a side tab or a tag is made of, by the name its record keeps. A
/// name and not bytes, so it can be drawn otherwise in the dark. One this
/// build does not know is kept as it was found and drawn gray, as a folder's
/// symbol is.
package struct LabelColor: RawRepresentable, Codable, Hashable, Sendable {
    package let rawValue: String
    package init(rawValue: String) { self.rawValue = rawValue }

    package static let blue = LabelColor(rawValue: "blue")
    package static let yellow = LabelColor(rawValue: "yellow")
    package static let green = LabelColor(rawValue: "green")
    package static let red = LabelColor(rawValue: "red")
    package static let purple = LabelColor(rawValue: "purple")
    package static let gray = LabelColor(rawValue: "gray")

    /// In the order they are offered and given out.
    package static let all: [LabelColor] = [.blue, .yellow, .green, .red, .purple, .gray]

    package var name: String { Self.all.contains(self) ? rawValue.capitalized : "Gray" }

    /// The first not in `taken`, or the one in it least.
    package static func next(after taken: [LabelColor]) -> LabelColor {
        let counts = Dictionary(taken.map { ($0, 1) }, uniquingKeysWith: +)
        return all.dropLast().min { counts[$0, default: 0] < counts[$1, default: 0] } ?? .blue
    }

    /// As it is on a light screen.
    private var day: RGBA8 {
        switch self {
        case .blue: RGBA8(red: 0x8D, green: 0xBC, blue: 0xE6, alpha: 0xFF)
        case .yellow: RGBA8(red: 0xF5, green: 0xCC, blue: 0x62, alpha: 0xFF)
        case .green: RGBA8(red: 0x8B, green: 0xD0, blue: 0xA0, alpha: 0xFF)
        case .red: RGBA8(red: 0xF3, green: 0x9A, blue: 0x9A, alpha: 0xFF)
        case .purple: RGBA8(red: 0xBC, green: 0xA8, blue: 0xEA, alpha: 0xFF)
        default: RGBA8(red: 0xC3, green: 0xC8, blue: 0xD0, alpha: 0xFF)
        }
    }

    /// The words on a tab or a tag of it.
    package func ink(in theme: Theme, isPale: Bool = false) -> RGBA8 {
        let paper = paper(in: theme, isPale: isPale)
        if Theme.contrast(theme.ink, paper) >= 4.5 { return theme.ink }
        // A theme whose ink is a color of its own may not read on another.
        return [RGBA8(red: 0x14, green: 0x14, blue: 0x14, alpha: 0xFF), RGBA8(red: 0xFF, green: 0xFF, blue: 0xFF, alpha: 0xFF)]
            .max { Theme.contrast($0, paper) < Theme.contrast($1, paper) }!
    }

    /// What one is made of: whole for the one that stands out, and paler for the
    /// rest.
    package func paper(in theme: Theme, isPale: Bool = false) -> RGBA8 {
        if theme.invertsMix { return Theme.mix(day, toward: theme.chrome, isPale ? 0.78 : 0.56) }
        return isPale ? Theme.mix(day, toward: theme.chrome, 0.5) : day
    }
}

package struct SideTabID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

/// A divider on a notebook's edge: what it is called, its color, and the page
/// its section begins at (`Docs/Contract.md`, *Side tabs divide a notebook
/// into sections*).
package struct SideTab: Sendable, Equatable, Identifiable {
    package let id: SideTabID
    package let name: String
    package let color: LabelColor
    /// A page in the notebook, in its trash, or one that is not here yet.
    package let page: PageID

    package init(id: SideTabID, name: String, color: LabelColor, page: PageID) {
        self.id = id
        self.name = name
        self.color = color
        self.page = page
    }

    package func with(name: String? = nil, color: LabelColor? = nil, page: PageID? = nil) -> SideTab {
        SideTab(id: id, name: name ?? self.name, color: color ?? self.color, page: page ?? self.page)
    }
}

/// A tab with the pages it stands for.
package struct NotebookSection: Sendable, Equatable, Identifiable {
    package let tab: SideTab
    /// The page it stands at, by its place in the list: its own, or the one
    /// that follows it while that is in the trash.
    package let first: Int
    /// Its last page's place. Before `first` for a section with none, whose
    /// page another tab stands at too.
    package let last: Int

    package var id: SideTabID { tab.id }
}

extension NotebookIndex {
    /// The notebook's sections, in page order: a tab whose page is not here,
    /// or is in the trash with nothing left after it, has none.
    package var sections: [NotebookSection] {
        guard !tabs.isEmpty else { return [] }
        let places = Dictionary(uniqueKeysWithValues: pages.enumerated().map { ($1.id, $0) })
        /// `depth` counts the pages in the trash between it and the one it
        /// stands at, so those before a page come in the order they had.
        var stood: [(tab: SideTab, at: Int, depth: Int, isOwn: Bool)] = []
        for tab in tabs {
            if let place = places[tab.page] {
                stood.append((tab, place, .max, true))
            } else if trash.contains(where: { $0.id == tab.page }) {
                let (place, depth) = restoredPlace(of: tab.page)
                if place < pages.count { stood.append((tab, place, depth, false)) }
            }
        }
        // Stable, so two on one page stand in the order they were made.
        let ordered = stood.enumerated().sorted {
            ($0.element.at, $0.element.depth, $0.offset) < ($1.element.at, $1.element.depth, $1.offset)
        }.map(\.element)
        let shown = ordered.enumerated().filter { offset, one in
            one.isOwn || offset + 1 == ordered.count || ordered[offset + 1].at != one.at
        }.map(\.element)
        return shown.enumerated().map { offset, one in
            NotebookSection(tab: one.tab, first: one.at, last: (offset + 1 < shown.count ? shown[offset + 1].at : pages.count) - 1)
        }
    }
}

extension [NotebookSection] {
    /// The section the page at `place` is in.
    package func section(at place: Int) -> NotebookSection? { last { $0.first <= place } }
}

/// What a notebook with side tabs keeps clear at the right of its page, at the
/// fit: a narrow tab and the ground round it. The tabs stand inside it, or
/// take what more room there is.
package enum SideTabColumn {
    package static let reserve: Double = 34
}
