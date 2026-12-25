import SwiftUI
import TNLibrary
import TNModel

/// Arrangement C: the collections along the top on the system's glass, the
/// covers under them, and a tapped notebook's details on a pane of glass
/// floating over the grid's trailing side. The inspector covers the grid and
/// moves nothing; a second tap on the notebook it shows opens it.
extension LibraryView {
    var inspectorArrangement: some View {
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
                        sections(tap: inspectorTap)
                    }
                }
                .libraryBar(title: browser.title, hasSections: true, search: Bindable(browser).searchText, searchAsks: workspace.searchAsks, isCovered: workspace.activeTabID != nil) {
                    listingToolbar(sections: true, settings: true)
                }
                // Inside the stack, so it hangs below the bar without being told
                // how tall the bar is.
                .overlay(alignment: .topTrailing) {
                    if let item = browser.inspectedItem, browser.section != .trash {
                        LibraryInspector(
                            item: item,
                            browser: browser,
                            onOpen: { openNotebook(item, from: .inspector) },
                            onRename: { askToRename(item) },
                            onMove: { askToMove(item) }
                        )
                        .padding(.top, Spacing.s)
                        .padding(.trailing, Macaron.inset)
                        .padding(.bottom, Macaron.inset)
                        .transition(.arrive(from: .trailing, reduced: reduceMotion))
                    }
                }
                // A pane, so on the one spring every pane and sidebar comes and
                // goes on.
                .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: browser.inspected)
            }
        }
    }

    /// A notebook is inspected on the first tap and opened on the second;
    /// a folder is entered, as anywhere.
    private func inspectorTap(_ item: LibraryItem) {
        guard !browser.isSelecting, item.kind == .notebook else { return tap(item) }
        if browser.inspected == item.relativePath {
            openNotebook(item)
        } else {
            browser.inspect(item)
        }
    }
}

/// One notebook's details over the grid: its first page, its name and star,
/// what the library knows of it in a tray, Open in the ink, and what else
/// can be done to it on a capsule of glass.
///
/// What it does not draw, because nothing the library holds carries it
/// without opening the notebook: the page count, the paper, a strip of its
/// pages, and the page it was left on. Export is the editor's and needs the
/// notebook open, so it is one tap away, behind Open.
private struct LibraryInspector: View {
    let item: LibraryItem
    let browser: LibraryBrowser
    let onOpen: () -> Void
    let onRename: () -> Void
    let onMove: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    static let width: CGFloat = 296
    /// From the pane's edge to what is on it, so the tray's corner runs
    /// parallel to the pane's.
    private static let padding = MacaronRadius.panel - MacaronRadius.tray

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            LibraryCover(item: item, browser: browser)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .frame(maxHeight: 220)
                .macaronSurface(theme.paper, radius: Macaron.chipRadius)
                .notebookHeroSource(item.relativePath, on: .inspector, radius: Macaron.chipRadius)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.s)
                .overlay(alignment: .topTrailing) {
                    LibraryGlassButton(name: "Close", icon: .close) { browser.endInspecting() }
                        // Over the cover's corner, standing a little out of it.
                        .padding(.top, -Spacing.xs)
                        .padding(.trailing, -Spacing.xs)
                }

            HStack(spacing: Macaron.columnGap) {
                Text(item.name)
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(2)
                Spacer(minLength: 0)
                LibraryFavoriteStar(item: item, browser: browser)
            }
            .padding(.horizontal, Spacing.xs)

            LibraryTray {
                LibraryTrayCard {
                    let isLocked = workspace.library.locks.hides(item)
                    fact(isLocked ? "Lock" : "Modified", isLocked ? "On" : LibraryStyle.dates.exact(item.modifiedAt), isFirst: true)
                    fact("Created", LibraryStyle.dates.exact(item.createdAt))
                    fact("Folder", item.parentPath.isEmpty ? LibrarySection.documents.title : item.parentPath.replacingOccurrences(of: "/", with: " › "))
                }
            }

            LibraryActionButton(title: "Open", isPrimary: false, fillsWidth: true, action: onOpen)

            // What else can be done to it, on the glass: the kit's capsule,
            // its controls a finger wide.
            GlassCapsule {
                action("Duplicate", .duplicate) { workspace.duplicate([item.relativePath]) }
                action("Share", .share) { workspace.share([item.relativePath]) }
                action("Rename", .rename, onRename)
                action("Move", .move, onMove)
                GlassControl(name: "Move to Trash", length: 48, action: { workspace.trash([item.relativePath]) }) {
                    IconView(.trash).font(MacaronGlass.icon)
                        .environment(\.iconMarker, .line)
                        // macaron: one-off the system's destructive red, as its own bars have it.
                        .foregroundStyle(.red)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(Self.padding)
        .frame(width: Self.width)
        .glassPanel()
    }

    private func fact(_ label: String, _ value: String, isFirst: Bool = false) -> some View {
        LibraryTrayRow(isFirst: isFirst) {
            Text(label)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
            Spacer(minLength: Macaron.columnGap)
            Text(value)
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .truncationMode(.head)
        }
    }

    private func action(_ name: String, _ symbol: Icon, _ perform: @escaping () -> Void) -> some View {
        GlassControl(name: name, length: 48, action: perform) {
            IconView(symbol).font(MacaronGlass.icon)
        }
    }
}
