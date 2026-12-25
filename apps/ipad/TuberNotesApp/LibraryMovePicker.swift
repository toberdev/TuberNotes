import SwiftUI
import TNLibrary

/// What is being moved, and every folder it could go in, read before the
/// sheet goes up, so the sheet opens at its size with its folders in it.
struct MoveRequest: Identifiable {
    let id = UUID()
    let paths: Set<String>
    let tree: LibraryOverview

    /// The folder all of it is in, or nil for things picked from several.
    var place: String? {
        let places = Set(paths.map(LibraryPath.parent(of:)))
        return places.count == 1 ? places.first : nil
    }

    var title: String {
        guard paths.count == 1, let path = paths.first else { return "Move \(paths.count) items" }
        return "Move “\(LibraryStore.displayName(ofPath: path))”"
    }
}

extension Workspace {
    /// Asks where `paths` should go, or says why the folders can't be read.
    func moveRequest(for paths: Set<String>) async -> MoveRequest? {
        do {
            return MoveRequest(paths: paths, tree: try await browser.destinations(excluding: paths))
        } catch {
            banner = error.description
            return nil
        }
    }
}

extension View {
    /// The move sheet, while there is something to move.
    func movePicker(_ request: Binding<MoveRequest?>) -> some View {
        sheet(item: request) { LibraryMovePicker(request: $0) }
    }
}

/// Where a move lands: the library's folders as the tree they are, under
/// Documents, each with its own symbol and color. A tap picks one, and Move
/// moves there. The folder it is in already says so and takes no move.
struct LibraryMovePicker: View {
    let request: MoveRequest

    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var tree: LibraryOverview
    @State private var expanded: Set<String>
    @State private var chosen: String?
    @State private var isScrolled = false
    /// Whether there are folders under the ones in view.
    @State private var hasMore = false
    @State private var isNaming = false
    @State private var name = ""
    /// The last new folder, which the list scrolls to.
    @State private var made: String?
    /// Why the last new folder was not made.
    @State private var refusal: String?

    private static let width: CGFloat = 480
    private static let tallest: CGFloat = 600
    private static let title: CGFloat = 60
    /// What the wider of the header's two buttons takes.
    private static let beside: CGFloat = 104
    private static let margin = MacaronRadius.sheetInset

    init(request: MoveRequest) {
        self.request = request
        _tree = State(initialValue: request.tree)
        // The way to the folder it is in is open, and that folder with it.
        _expanded = State(initialValue: Set(request.place.map { LibraryOverview.ancestors(of: $0) + [$0] } ?? []))
    }

    /// As tall as every folder needs, so opening one moves the rows under it
    /// and not the sheet.
    private var height: CGFloat {
        let rows = CGFloat(tree.folders.count + 1) * (SettingsMetrics.row + Macaron.line)
        let newFolder = SettingsMetrics.row + 2 * MacaronRadius.trayInset
        return min(Self.title + rows + 2 * MacaronRadius.trayInset + Spacing.m + newFolder + Self.margin, Self.tallest)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { reader in
                list.onChange(of: made) { _, made in
                    withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) { reader.scrollTo(made) }
                }
            }
            // In reach however many folders there are.
            newFolder
                .padding(.horizontal, Self.margin)
                .padding(.top, Spacing.m)
                .padding(.bottom, Self.margin)
        }
        .frame(minWidth: 0, idealWidth: Self.width, maxWidth: .infinity, idealHeight: height)
        .background(theme.chrome.color)
        .presentationBackground(theme.chrome.color)
        .presentationCornerRadius(MacaronRadius.sheet)
        .presentationSizing(.fitted)
        .alert("New folder", isPresented: $isNaming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: makeFolder)
        } message: {
            Text("In \(Self.name(of: home))")
        }
    }

    private var list: some View {
        ScrollView {
            folders.padding(.horizontal, Self.margin)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { isScrolled = $1 }
        .overlay(alignment: .top) {
            Rectangle().fill(theme.hairline).frame(height: Macaron.line).opacity(isScrolled ? 1 : 0)
                .animation(MacaronCurve.fadeIn, value: isScrolled)
        }
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 1 } action: { hasMore = $1 }
        .overlay(alignment: .bottom) {
            Rectangle().fill(theme.hairline).frame(height: Macaron.line).opacity(hasMore ? 1 : 0)
                .animation(MacaronCurve.fadeIn, value: hasMore)
        }
    }

    private var header: some View {
        ZStack {
            Text(verbatim: request.title)
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .truncationMode(.middle)
                // Clear of the buttons either side, and still in the middle.
                .padding(.horizontal, Self.beside)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button { dismiss() } label: {
                    IconView(.close)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.muted.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                Spacer()
                LibraryActionButton(title: "Move", isEnabled: chosen != nil && chosen != request.place, action: move)
            }
            // The close's touch reaches past its glyph, so the glyph and not
            // the touch lines up with what is under it.
            .padding(.leading, Self.margin - Spacing.m)
            .padding(.trailing, Self.margin)
        }
        .frame(height: Self.title)
        .macaronDenseText()
    }

    private var folders: some View {
        SettingsTrayGroup {
            row(path: "", name: Self.name(of: ""), decoration: .plain, depth: 0, opens: false)
            ForEach(tree.visibleFolders(expanded: expanded)) { folder in
                row(
                    path: folder.item.relativePath, name: folder.item.name, decoration: folder.item.decoration ?? .plain,
                    depth: folder.depth + 1, opens: folder.hasSubfolders
                )
                .transition(.opacity)
                .id(folder.item.relativePath)
            }
        }
    }

    private func row(path: String, name: String, decoration: FolderDecoration, depth: Int, opens: Bool) -> some View {
        let isChosen = chosen == path, isOpen = expanded.contains(path)
        return HStack(spacing: 0) {
            Button {
                withAnimation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)) { chosen = path }
            } label: {
                HStack(spacing: Spacing.m) {
                    IconView(decoration.symbol.icon)
                        .environment(\.iconMarker, path.isEmpty ? .accent : .folder(decoration.color))
                        .font(Macaron.body(.body))
                        .frame(width: SettingsMetrics.glyph)
                        .accessibilityHidden(true)
                    Text(verbatim: name)
                        .font(Macaron.body(.body))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: Spacing.s)
                    if path == request.place {
                        Text("Here now")
                            .font(Macaron.body(.footnote))
                            .foregroundStyle(theme.muted.color)
                            .fixedSize()
                    }
                    if isChosen { IconCheck().transition(.opacity) }
                }
                .foregroundStyle(theme.text.color)
                .padding(.leading, SettingsMetrics.rowInset + CGFloat(depth) * Spacing.l)
                .padding(.trailing, opens ? Spacing.xs : SettingsMetrics.rowInset)
                .frame(maxWidth: .infinity, minHeight: SettingsMetrics.row)
                .contentShape(.rect)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            if opens {
                Button { toggle(path) } label: {
                    IconView(.chevronRight)
                        .font(Macaron.title(.caption2))
                        .foregroundStyle(theme.muted.color)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .frame(width: 44, height: SettingsMetrics.row)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isOpen ? "Collapse \(name)" : "Expand \(name)")
            }
        }
        .background { if isChosen { Rectangle().fill(theme.heldWash).transition(.opacity) } }
    }

    private var newFolder: some View {
        SettingsTrayGroup(footer: refusal) {
            Button {
                name = ""
                refusal = nil
                isNaming = true
            } label: {
                HStack(spacing: Spacing.m) {
                    IconView(.newFolder)
                        .font(Macaron.body(.body))
                        .frame(width: SettingsMetrics.glyph)
                        .accessibilityHidden(true)
                    Text("New folder").font(Macaron.body(.body))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.text.color)
                .padding(.horizontal, SettingsMetrics.rowInset)
                .frame(maxWidth: .infinity, minHeight: SettingsMetrics.row)
                .contentShape(.rect)
            }
            .buttonStyle(SettingsRowStyle())
        }
    }

    // MARK: Intentions

    /// Where a new folder goes: the folder picked, or else the one the moved
    /// things are in.
    private var home: String { chosen ?? request.place ?? "" }

    /// What a folder is called, the library's root included.
    nonisolated static func name(of folder: String) -> String {
        folder.isEmpty ? LibrarySection.documents.title : LibraryStore.displayName(ofPath: folder)
    }

    private func toggle(_ path: String) {
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
            if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
        }
    }

    private func move() {
        guard let chosen else { return }
        dismiss()
        workspace.move(request.paths, toFolder: chosen)
    }

    /// The new folder is picked as it lands, since it was made to move into.
    private func makeFolder() {
        let browser = workspace.browser, home = home
        workspace.changeLibrary {
            do throws(LibraryError) {
                let folder = try await browser.createFolder(named: name, in: home).relativePath
                let grown = try await browser.destinations(excluding: request.paths)
                withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion)) {
                    tree = grown
                    expanded.formUnion(LibraryOverview.ancestors(of: folder))
                    chosen = folder
                }
                made = folder
            } catch {
                refusal = error.description
            }
        }
    }
}
