import CoreGraphics
import TNModel

/// The notebook's side tabs: going to one, and changing them
/// (`Docs/Contract.md`, *Side tabs divide a notebook into sections*).
extension EditorViewModel {
    /// What can be changed about a tab, asked for on the tab itself, and where
    /// that is on the canvas.
    package struct SideTabCard: Identifiable {
        package let id: UInt64
        package let tab: SideTabID
        package let frame: CGRect
    }

    /// The longest name one takes. A tab has room for a word or two.
    package static let longestSideTab = 40

    /// The section of the page being read.
    package var currentSection: NotebookSection? { sections.section(at: currentPageIndex) }

    /// The tab at the page being read, or nil when a new one can go there.
    package var sideTabHere: SideTab? { sections.last { $0.first == currentPageIndex && $0.tab.page == currentPageID }?.tab }

    package func sideTabTouched(_ tab: SideTabID, at frame: CGRect, isHeld: Bool) {
        guard let section = sections.first(where: { $0.id == tab }) else { return }
        guard isHeld || section.first == currentPageIndex else {
            dismissSideTabCard()
            return goToSection(section)
        }
        guard !isReading else { return }
        sideTabCard = SideTabCard(id: (sideTabCard?.id ?? 0) + 1, tab: tab, frame: frame)
    }

    package func goToSection(_ section: NotebookSection) {
        guard navigatorPages.indices.contains(section.first) else { return }
        scroll(to: navigatorPages[section.first].id)
    }

    package func dismissSideTabCard() { sideTabCard = nil }

    /// A new tab at the page being read. Nothing for a name of nothing, or
    /// where one stands already.
    @discardableResult
    package func addSideTab(named name: String, color: LabelColor) -> SideTabID? {
        guard !isWhiteboard, let name = Self.sideTabName(name), !notebook.index.tabs.contains(where: { $0.page == currentPageID }) else { return nil }
        var made: SideTabID?
        binding.edit { made = notebook.addSideTab(named: name, color: color, at: currentPageID) }
        return made
    }

    package func renameSideTab(_ tab: SideTabID, to name: String) {
        guard holds(tab), let name = Self.sideTabName(name) else { return }
        binding.edit { notebook.renameSideTab(tab, to: name) }
    }

    package func recolorSideTab(_ tab: SideTabID, to color: LabelColor) {
        guard holds(tab) else { return }
        binding.edit { notebook.recolorSideTab(tab, to: color) }
    }

    /// `tab` to the page being read, when no other stands there.
    package func moveSideTabHere(_ tab: SideTabID) {
        guard holds(tab), !notebook.index.tabs.contains(where: { $0.page == currentPageID }) else { return }
        binding.edit { notebook.moveSideTab(tab, to: currentPageID) }
    }

    package func removeSideTab(_ tab: SideTabID) {
        guard holds(tab) else { return }
        if sideTabCard?.tab == tab { dismissSideTabCard() }
        binding.edit { notebook.removeSideTab(tab) }
    }

    #if DEBUG
    /// `tab` held, for the `-TNOrganize tabCard` screenshot.
    package func poseSideTab(_ tab: SideTabID) { binding.surface.poseSideTab(tab) }
    #endif

    private func holds(_ tab: SideTabID) -> Bool { notebook.index.tabs.contains { $0.id == tab } }

    /// `typed` as a tab's name: on one line, no longer than one has room for;
    /// nil when there is nothing in it.
    package static func sideTabName(_ typed: String) -> String? {
        let line = typed.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let name = String(line.prefix(longestSideTab)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}
