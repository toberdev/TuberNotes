import SwiftUI
import TNLibrary

/// What the trash holds, and what you can do with it: restore or delete one,
/// from the menu a tap on it opens, or several, chosen as anywhere else on
/// Home, or empty it. The listing is the browser's; this view draws it and
/// sends intentions. The search is the bar's, which in the trash looks at the
/// trash alone, and Select and Empty join the bar from here.
struct LibraryTrashView: View {
    let browser: LibraryBrowser
    @Environment(Workspace.self) private var workspace

    /// The chosen that are asked about; they stay, for the question's words on
    /// its way out.
    @State private var deleting: [TrashEntry] = []
    @State private var isDeleting = false
    @State private var isEmptying = false

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, Macaron.inset)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.l)

            if case .refused(let message) = browser.listing {
                empty("The trash couldn't be shown: \(message)")
            } else if browser.trash.isEmpty {
                empty("Trash is empty")
            } else if browser.displayedTrash.isEmpty {
                empty("No results for \(browser.searchText)")
            } else {
                ScrollView {
                    // The card of rows any other place's list is.
                    LazyVStack(spacing: 0) {
                        ForEach(Array(browser.displayedTrash.enumerated()), id: \.element.id) { index, entry in
                            LibraryTrashRow(entry: entry, browser: browser)
                                .overlay(alignment: .top) {
                                    if index > 0 { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
                                }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
                    .macaronSurface(radius: Macaron.chipRadius)
                    .padding(.horizontal, Macaron.inset)
                    .padding(.bottom, Spacing.l)
                }
            }
        }
        .toolbar {
            if browser.isSelecting {
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { workspace.restore(chosen) } label: { IconLabel("Restore", .undo) }
                        .disabled(chosen.isEmpty)
                    Spacer()
                    LibraryBarDelete(name: "Delete") {
                        deleting = chosen
                        isDeleting = true
                    }
                    .disabled(chosen.isEmpty)
                    .asksToDelete(deleting.count == 1 ? deleting[0].name : Self.items(deleting.count), isPresented: $isDeleting) {
                        workspace.deleteForGood(deleting)
                    }
                }
            } else if !browser.trash.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { browser.beginSelecting() } label: { IconLabel("Select", .select) }
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Empty", role: .destructive) { isEmptying = true }
                        .asksToDelete(Self.items(browser.trash.count), isPresented: $isEmptying) { workspace.emptyTrash() }
                }
            }
        }
    }

    /// A readout, so it is flat and has no wall.
    private func empty(_ text: String) -> some View {
        Text(text)
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.muted.color)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The trash's name and how much is in it, at the head of the list as
    /// every place's name is.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text("Trash")
                .font(Macaron.title(.title))
                .tracking(-0.5)
                .foregroundStyle(theme.text.color)
            Text(verbatim: Self.items(browser.trash.count))
                .font(Macaron.body(.footnote).monospacedDigit())
                .foregroundStyle(theme.muted.color)
            Spacer()
        }
    }

    private static func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count) items" }

    private var chosen: [TrashEntry] {
        guard let ids = browser.selection else { return [] }
        return browser.trash.filter { ids.contains($0.id) }
    }
}

private extension View {
    /// Asked where Delete was tapped.
    func asksToDelete(_ what: String, isPresented: Binding<Bool>, _ delete: @escaping () -> Void) -> some View {
        confirmationDialog("Delete \(what)?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This can't be undone.")
        }
    }
}

/// One thing in the trash. A tap on it or a hold opens its menu, and a tap
/// chooses it while things are being chosen.
private struct LibraryTrashRow: View {
    let entry: TrashEntry
    let browser: LibraryBrowser

    @State private var isDeleting = false
    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme

    private var isChosen: Bool { browser.selection?.contains(entry.id) == true }

    var body: some View {
        LibraryRow(isChosen: isChosen) {
            HStack(spacing: Spacing.m) {
                HStack(spacing: Spacing.m) {
                    LibraryRowPicture(item: entry.item, browser: browser)
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(entry.name)
                            .font(Macaron.title(.subheadline))
                            .foregroundStyle(theme.text.color)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(verbatim: caption)
                            .font(Macaron.body(.caption).monospacedDigit())
                            .foregroundStyle(theme.muted.color)
                    }
                }
                .accessibilityHidden(true)
                // Not over the whole row: the menu opens from the middle of
                // what is tapped.
                .overlay {
                    tapped
                        .accessibilityLabel(entry.name)
                        .accessibilityValue(caption)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
                .asksToDelete(entry.name, isPresented: $isDeleting) { workspace.deleteForGood([entry]) }
                Spacer(minLength: 0)
                if !browser.isSelecting { LibraryChevronMenu(name: entry.name) { menu } }
            }
            .padding(.leading, Macaron.inset)
            .padding(.trailing, Spacing.xs)
            .padding(.vertical, Spacing.s)
        }
        .contentShape(.rect)
        .onTapGesture { browser.toggleSelected(entry.item) }
        .contextMenu { if !browser.isSelecting { menu } }
    }

    @ViewBuilder private var tapped: some View {
        let area = Rectangle().fill(.clear).contentShape(.rect)
        if browser.isSelecting {
            Button { browser.toggleSelected(entry.item) } label: { area }.buttonStyle(.plain)
        } else {
            Menu { menu } label: { area }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Restore", icon: .undo) { workspace.restore([entry]) }
        Button("Delete", icon: .trash, role: .destructive) { isDeleting = true }
    }

    /// When it was deleted, or, in its place, why its record could not say.
    private var caption: String {
        switch entry.origin {
        case .success(let origin): "Deleted \(LibraryStyle.dates.exact(origin.deletedAt))"
        case .failure(let fault): fault.description
        }
    }
}
