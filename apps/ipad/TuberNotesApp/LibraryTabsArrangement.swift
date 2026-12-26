import SwiftUI
import TNLibrary
import TNModel

/// Arrangement A: no sidebar. Settings, the collections and the bar's
/// actions sit along the top on the system's glass; the title row scrolls
/// with the covers under it; the open notebooks float in a dock at the
/// bottom while any are open.
extension LibraryView {
    var tabsArrangement: some View {
        NavigationStack {
            if browser.section == .review {
                review(hasSections: true)
            } else {
                Group {
                    if browser.section == .trash {
                        LibraryTrashView(browser: browser)
                    } else if showsTasks {
                        LibraryTasksView(tasks: workspace.tasks)
                    } else {
                        sections(newTile: true, tap: tap)
                    }
                }
                .libraryBar(title: browser.title, hasSections: true, search: Bindable(browser).searchText, searchAsks: workspace.searchAsks, isCovered: workspace.activeTabID != nil) {
                    listingToolbar(sections: true, settings: true)
                }
                // The dock floats over the listing, which scrolls under it and
                // stops short of it: the inset is the listing's to keep clear.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if LibraryOpenDock.isUp(in: workspace) {
                        LibraryOpenDock()
                            .padding(.bottom, Macaron.inset)
                            .transition(.arrive(from: .bottom, reduced: reduceMotion))
                    }
                }
                .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.tabsAtHome.isEmpty)
            }
        }
    }
}

extension View {
    /// The library's ground, under a place that is no listing.
    func libraryGround() -> some View { modifier(LibraryGround()) }

    /// The bar every arrangement's listing carries: the system's, with the
    /// place's name kept for VoiceOver and the window's title but drawn at
    /// the head of the listing instead, where it scrolls away under the
    /// glass; the search behind its own button until it is wanted. Where
    /// the collections sit in the middle of the bar they take the title's
    /// place there, and otherwise the title is taken off the bar.
    func libraryBar<Items: ToolbarContent>(
        title: String,
        hasSections: Bool,
        search: Binding<String>,
        searchAsks: Int,
        isCovered: Bool,
        @ToolbarContentBuilder items: () -> Items
    ) -> some View {
        modifier(LibraryGround())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: hasSections ? nil : .title)
            .toolbar(content: items)
            .searchable(text: search, prompt: Text("Search"))
            .searchToolbarBehavior(.minimize)
            .background { SearchFieldReach(asks: searchAsks, isCovered: isCovered).accessibilityHidden(true) }
    }
}

/// Brings out the bar's search field, with the keyboard in it, each time
/// `asks` goes up. By way of UIKit's search controller: `searchable`'s
/// `isPresented` does not open a field that waits behind its button (iOS 27).
/// And gives the keyboard back when a notebook covers the library, which the
/// bar does not notice: the field would keep it up over the page.
private struct SearchFieldReach: UIViewRepresentable {
    let asks: Int
    let isCovered: Bool

    final class Reach: UIView {
        var asks = 0
        var isCovered = false

        func bringOut() {
            search?.isActive = true
            search?.searchBar.becomeFirstResponder()
        }

        func giveBack() { search?.searchBar.resignFirstResponder() }

        private var search: UISearchController? {
            var responder = next
            while let current = responder {
                if let search = (current as? UIViewController)?.navigationItem.searchController { return search }
                responder = current.next
            }
            return nil
        }
    }

    func makeUIView(context: Context) -> Reach {
        let view = Reach()
        view.isUserInteractionEnabled = false
        view.asks = asks
        view.isCovered = isCovered
        return view
    }

    func updateUIView(_ view: Reach, context: Context) {
        if isCovered, !view.isCovered { view.giveBack() }
        view.isCovered = isCovered
        guard view.asks != asks else { return }
        view.asks = asks
        view.bringOut()
    }
}

/// Slate's cool grey under the listing, in place of the stack's own white,
/// so a white cover stands on it.
private struct LibraryGround: ViewModifier {
    @Environment(\.macaron) private var theme

    func body(content: Content) -> some View {
        content.containerBackground(theme.ground.color, for: .navigation)
    }
}

/// The notebooks that are open, on glass at the bottom of the screen. A tap
/// on one goes to it; its cross closes it. The tabs are the workspace's;
/// the dock only draws them. It is as wide as they are, up to the screen's
/// width, and scrolls from there.
struct LibraryOpenDock: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chipsWidth: CGFloat = 0

    static func isUp(in workspace: Workspace) -> Bool {
        let browser = workspace.browser
        return LibraryView.presentation(of: browser) == .tabs && ![.review, .trash].contains(browser.section)
            && !browser.isSelecting && !workspace.tabsAtHome.isEmpty
    }

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            Text("Open")
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
                .padding(.horizontal, Spacing.s)
            ScrollView(.horizontal) {
                HStack(spacing: Spacing.xxs) {
                    ForEach(workspace.tabsAtHome) { tab in
                        chip(tab)
                            .transition(.appear(reduced: reduceMotion))
                    }
                }
                .padding(.trailing, Spacing.xs)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { chipsWidth = $0 }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .frame(maxWidth: chipsWidth)
        }
        // The chips go under the capsule's round end, not past it.
        .clipShape(Capsule())
        .libraryGlassCapsule()
        .tabRow()
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: workspace.tabsAtHome.map(\.id))
        .padding(.horizontal, Macaron.inset)
        .frame(maxWidth: .infinity)
    }

    private func chip(_ tab: Workspace.Tab) -> some View {
        HStack(spacing: 0) {
            Button {
                workspace.activeTabID = tab.id
            } label: {
                Text(tab.name)
                    .font(Macaron.title(.footnote))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                    .padding(.leading, Spacing.m)
                    .frame(height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Button {
                Task { await workspace.close(tabID: tab.id) }
            } label: {
                IconView(.close)
                    .font(Macaron.title(.caption2))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 32, height: 44)
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(tab.name)")
        }
        .frame(maxWidth: 200)
        .fixedSize()
        .tabHold(tab, isOnChrome: false)
    }
}
