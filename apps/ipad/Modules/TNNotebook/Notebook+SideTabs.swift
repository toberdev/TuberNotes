import Foundation
import TNCore
import TNModel

/// The notebook's side tabs (`Docs/Contract.md`, *Side tabs divide a notebook
/// into sections*). None of these is undoable, as marking a page is not.
extension Notebook {
    /// A new tab at `page`, which has none yet.
    @discardableResult
    package func addSideTab(named name: String, color: LabelColor, at page: PageID) -> SideTabID {
        requirePages("a side tab")
        require(name)
        requireFree(page)
        let tab = SideTab(id: SideTabID(), name: name, color: color, page: page)
        setSideTabs(index.tabs + [tab])
        return tab.id
    }

    package func renameSideTab(_ tab: SideTabID, to name: String) {
        require(name)
        changeSideTab(tab) { $0.with(name: name) }
    }

    package func recolorSideTab(_ tab: SideTabID, to color: LabelColor) {
        changeSideTab(tab) { $0.with(color: color) }
    }

    /// `tab` to `page`, which no other tab stands at.
    package func moveSideTab(_ tab: SideTabID, to page: PageID) {
        guard index.tabs.first(where: { $0.id == tab })?.page != page else { return requireWriting("a side tab") }
        requireFree(page)
        changeSideTab(tab) { $0.with(page: page) }
    }

    package func removeSideTab(_ tab: SideTabID) { setSideTabs(index.tabs.filter { $0.id != tab }) }

    /// The tabs at `page`, which is going for good, to the page that takes its
    /// place.
    func handSideTabs(of page: PageID, to next: PageID) {
        setSideTabs(index.tabs.map { $0.page == page ? $0.with(page: next) : $0 })
    }

    private func changeSideTab(_ tab: SideTabID, _ change: (SideTab) -> SideTab) {
        guard index.tabs.contains(where: { $0.id == tab }) else {
            TNPrecondition.fail("side tab \(tab) was changed, which the notebook does not hold")
        }
        setSideTabs(index.tabs.map { $0.id == tab ? change($0) : $0 })
    }

    private func setSideTabs(_ tabs: [SideTab]) {
        requireWriting("a side tab")
        guard tabs != index.tabs else { return }
        index = index.withTabs(tabs)
        indexSeq += 1
        markDirty()
    }

    private func require(_ name: String) {
        TNPrecondition.require(!name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "a side tab with no name")
    }

    private func requireFree(_ page: PageID) {
        TNPrecondition.require(index.record(of: page) != nil, "a side tab at page \(page), which the notebook does not hold")
        TNPrecondition.require(!index.tabs.contains { $0.page == page }, "two side tabs at page \(page)")
    }
}
