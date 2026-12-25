import SwiftUI
import TNEditor
import TNModel

/// A tag wherever the interface names one: the slip of paper it is beside a
/// page, with two corners cut and a hole for a string.
struct TagSlip: View {
    let tag: NoteTag

    @Environment(\.macaron) private var theme

    var body: some View {
        Text(tag.name)
            .font(Macaron.body(.footnote))
            .foregroundStyle(tag.color.ink(in: theme, isPale: true).color)
            .lineLimit(1)
            // Past the hole.
            .padding(.leading, Spacing.l)
            .padding(.trailing, Spacing.s)
            .padding(.vertical, Spacing.xs)
            .background {
                TagOutline().fill(tag.color.paper(in: theme, isPale: true).color, style: FillStyle(eoFill: true))
                TagOutline().stroke(theme.ink.color.opacity(theme.invertsMix ? 0.18 : 0.16), lineWidth: Macaron.line)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tag, \(tag.name)")
    }
}

private struct TagOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let cut = min(8, rect.height / 3), round: CGFloat = 4
        var path = Path()
        path.move(to: CGPoint(x: cut, y: 0))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: 0), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: round)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: 0, y: rect.maxY), radius: round)
        path.addLine(to: CGPoint(x: cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: 0, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: 0, y: cut))
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: 8, y: rect.midY - 2.5, width: 5, height: 5))
        return path
    }
}

/// How many places have a tag, as it is said.
func tagPlaces(_ count: Int) -> String { count == 1 ? "1 place" : "\(count.formatted()) places" }

/// A place a tag is: its page's name, the notebook it is in, and the page's
/// number. A tap goes there.
struct TagPlaceRow: View {
    let place: TagPlace
    let isHere: Bool
    let action: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.dynamicTypeSize) private var textSize

    /// Beside the words while they leave room for it, and under them at the
    /// largest sizes.
    private var number: some View {
        Text(place.number)
            .font(Macaron.body(.footnote).monospacedDigit())
            .foregroundStyle(theme.muted.color)
            .lineLimit(1)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                IconView(place.symbol)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(place.title)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .lineLimit(1)
                    if place.title != place.document.name {
                        Text(place.document.name)
                            .font(Macaron.body(.caption))
                            .foregroundStyle(theme.muted.color)
                            .lineLimit(1)
                    }
                    if textSize.isAccessibilitySize { number }
                }
                Spacer(minLength: Spacing.s)
                if !textSize.isAccessibilitySize { number.fixedSize() }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
            .frame(minHeight: 48)
            .background { if isHere { theme.heldWash } }
            .contentShape(.rect)
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(place.title), \(place.document.name), \(place.number)")
        .accessibilityAddTraits(isHere ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }
}

/// What can be changed about a tag, everywhere it is: its name, its color,
/// and whether there is one.
struct TagEditor: View {
    let tag: NoteTag
    /// How many places have it, once that is known.
    let count: Int?
    /// Off the page being read, where that is what it was opened from.
    var takeOff: (() -> Void)?
    let onDelete: () -> Void

    @Environment(Workspace.self) private var workspace
    @State private var name: String
    @State private var isDeleting = false

    init(tag: NoteTag, count: Int?, takeOff: (() -> Void)? = nil, onDelete: @escaping () -> Void) {
        self.tag = tag
        self.count = count
        self.takeOff = takeOff
        self.onDelete = onDelete
        _name = State(initialValue: tag.name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            MacaronField(prompt: "Name", name: "Tag name", text: $name, height: 44, clears: true)
                .submitLabel(.done)
                .textInputAutocapitalization(.never)
                .onSubmit(rename)
            LabelSwatches(color: tag.color) { color in Task { await workspace.tags.recolor(tag, to: color) } }
            MenuGroup {
                if let takeOff { MenuRow("Remove from this page", symbol: .minus, action: takeOff) }
                MenuRow("Delete tag", symbol: .trash, role: .destructive) { isDeleting = true }
            }
        }
        // On Done, or as it goes: every page would be renamed a letter at a
        // time, and two tags pass through one name on the way to another.
        .onDisappear(perform: rename)
        .alert("Delete “\(tag.name)”?", isPresented: $isDeleting) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                name = tag.name
                Task { await workspace.tags.delete(tag) }
                onDelete()
            }
        } message: {
            Text(count.map { $0 == 0 ? "No page has it." : "It comes off \($0 == 1 ? "1 page" : "\($0.formatted()) pages")." } ?? "It comes off every page that has it.")
        }
    }

    private func rename() {
        guard !isDeleting else { return }
        Task { [tag, name] in await workspace.tags.rename(tag, to: name) }
    }
}

/// A tag in the document menu, where a board's are and those no page in sight
/// has: what can be changed about it, and every place that has it.
struct TagPage: View {
    let editor: EditorViewModel
    let tag: NoteTag
    /// The menu goes, as one of its places is gone to.
    let go: () -> Void
    let onDelete: () -> Void

    @Environment(Workspace.self) private var workspace
    @State private var places: [TagPlace]?

    var body: some View {
        Group {
            if editor.isReading { TagSlip(tag: tag).frame(minHeight: 36) } else { TagEditor(tag: tag, count: places?.count, onDelete: onDelete) }
            if let places, !places.isEmpty {
                MenuLabel(tagPlaces(places.count))
                MenuGroup {
                    ForEach(places) { place in
                        TagPlaceRow(place: place, isHere: place.page == editor.currentPageID) {
                            go()
                            guard place.page != editor.currentPageID else { return }
                            Task { await workspace.open(place) }
                        }
                    }
                }
            }
        }
        .task(id: tag) { places = await workspace.reader.places(of: tag, in: workspace.tags.tags, for: editor.notebookID) }
    }
}

/// The card off a tag beside its page: every place that has it, and the way
/// to change it. Off the label past the ones there is room for, the page's
/// tags to choose from.
struct TagCardView: View {
    let editor: EditorViewModel
    let card: EditorViewModel.TagCard

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var chosen: TagID?
    @State private var isEditing = false
    @State private var places: [TagPlace]?
    @State private var height: CGFloat = 0

    static let width: CGFloat = 340
    /// The tallest its list gets before it scrolls.
    private static let tallest: CGFloat = 336

    init(editor: EditorViewModel, card: EditorViewModel.TagCard) {
        self.editor = editor
        self.card = card
        _chosen = State(initialValue: card.tag)
    }

    /// As it is called now.
    private var tag: NoteTag? { chosen.flatMap { id in editor.pageTags.first { $0.ids.contains(id) } ?? workspace.tags.tags.all.first { $0.ids.contains(id) } } }

    var body: some View {
        VStack(alignment: .leading, spacing: ToolSettingsMetrics.gap) {
            if chosen == nil {
                Text("Tags").font(Macaron.title(.subheadline)).foregroundStyle(theme.text.color).frame(minHeight: 36).accessibilityAddTraits(.isHeader)
                MenuGroup {
                    ForEach(editor.pageTags) { tag in TagLeadRow(tag: tag) { withAnimation(motion) { chosen = tag.id } } }
                }
            } else if let tag {
                header(tag)
                ZStack(alignment: .top) {
                    if isEditing {
                        TagEditor(tag: tag, count: places?.count, takeOff: { editor.take(tag); editor.dismissTagCard() }) { editor.dismissTagCard() }
                            .transition(.arrive(from: .trailing, reduced: reduceMotion))
                    } else if let places {
                        list(places).transition(.arrive(from: .leading, reduced: reduceMotion))
                    }
                }
            }
        }
        .ridesBubble(width: Self.width)
        .task(id: tag) {
            guard let tag else { return }
            let found = await workspace.reader.places(of: tag, in: workspace.tags.tags, for: editor.notebookID)
            guard !Task.isCancelled else { return }
            withAnimation(places == nil ? nil : motion) { places = found }
        }
    }

    private var motion: Animation? { MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion) }

    private func header(_ tag: NoteTag) -> some View {
        HStack(spacing: Spacing.m) {
            TagSlip(tag: tag)
            if let places {
                Text(tagPlaces(places.count))
                    .font(Macaron.body(.footnote).monospacedDigit())
                    .foregroundStyle(theme.muted.color)
                    .fixedSize()
            }
            Spacer(minLength: 0)
            if !editor.isReading {
                Button { withAnimation(motion) { isEditing.toggle() } } label: {
                    IconView(isEditing ? .list : .more)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(PressGive())
                .accessibilityLabel(isEditing ? "Show places" : "Edit tag")
            }
        }
        .padding(.leading, Spacing.xs)
        .frame(minHeight: 44)
    }

    private func list(_ places: [TagPlace]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(places) { place in
                    TagPlaceRow(place: place, isHere: place.page == editor.currentPageID) {
                        editor.dismissTagCard()
                        guard place.page != editor.currentPageID else { return }
                        Task { await workspace.open(place) }
                    }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(max(height, 48), Self.tallest))
        .background(theme.track, in: RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: ToolSettingsMetrics.groupRadius, style: .continuous))
    }
}

/// The document menu's Tags: what is typed finds the tags there are and
/// makes the one there isn't, and a tap puts one on the page or takes it off.
struct TagPicker: View {
    let editor: EditorViewModel
    let edit: (NoteTag) -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @State private var typed = ""
    @FocusState private var isFocused: Bool

    /// The page's own first, then the rest of the library's that have what
    /// is typed.
    static func offered(_ typed: String, on page: [NoteTag], of library: [NoteTag]) -> [NoteTag] {
        let own = Set(page.map(\.key)), key = TagName.clean(typed).map(TagName.key)
        let all = page + library.filter { !own.contains($0.key) }
        return key.map { key in all.filter { $0.key.contains(key) } } ?? all
    }

    private var isNew: Bool {
        guard let name = TagName.clean(typed) else { return false }
        return !(editor.pageTags + workspace.tagsOffered(in: editor.notebookID)).contains { $0.key == TagName.key(name) }
    }

    var body: some View {
        if editor.isReading {
            MenuGroup { ForEach(editor.pageTags) { tag in TagLeadRow(tag: tag) { edit(tag) } } }
        } else {
            choosing
        }
    }

    @ViewBuilder private var choosing: some View {
        let offered = Self.offered(typed, on: editor.pageTags, of: workspace.tagsOffered(in: editor.notebookID))
        MacaronField(prompt: "Add a tag", name: "Tag", text: $typed, height: 44, clears: true)
            .focused($isFocused)
            .textInputAutocapitalization(.never)
            .submitLabel(.done)
            .onSubmit(submit)
            .task {
                // The first is typed, so the keyboard is up for it, once the
                // page has slid in.
                guard workspace.tags.tags.all.isEmpty, editor.pageTags.isEmpty else { return }
                try? await Task.sleep(for: .milliseconds(350))
                isFocused = true
            }
        if isNew || !offered.isEmpty {
            MenuGroup {
                if isNew, let name = TagName.clean(typed) {
                    MenuRow("Add “\(name)”", symbol: .plus) { put(name) }
                }
                ForEach(offered) { tag in
                    TagChoiceRow(tag: tag, isOn: editor.pageTags.contains { $0.key == tag.key }) {
                        if editor.pageTags.contains(where: { $0.key == tag.key }) { editor.take(tag) } else { editor.put(tag) }
                    } edit: {
                        edit(tag)
                    }
                }
            }
        }
    }

    private func submit() {
        guard let name = TagName.clean(typed) else { return }
        put(name)
    }

    private func put(_ name: String) {
        typed = ""
        Task {
            if let tag = await workspace.tags.tag(named: name) { editor.put(tag) }
        }
    }
}

/// A tag that leads on to every place that has it.
struct TagLeadRow: View {
    let tag: NoteTag
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                TagSlip(tag: tag)
                Spacer(minLength: 0)
                MenuValue(text: nil, symbol: .chevronRight)
            }
            .padding(.horizontal, Spacing.m)
            .frame(minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(SettingsRowStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tag.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, action)
    }
}

/// A tag in the list of them: on the page or not, and the way to change it.
private struct TagChoiceRow: View {
    let tag: NoteTag
    let isOn: Bool
    let toggle: () -> Void
    let edit: () -> Void

    @Environment(\.macaron) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: Spacing.m) {
                    TagSlip(tag: tag)
                    Spacer(minLength: 0)
                    IconView(.check)
                        .font(Macaron.body(.subheadline))
                        .foregroundStyle(theme.accent.color)
                        .opacity(isOn ? 1 : 0)
                }
                .padding(.leading, Spacing.m)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(SettingsRowStyle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tag.name)
            .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, toggle)
            Button(action: edit) {
                IconView(.more)
                    .font(Macaron.body(.subheadline))
                    .foregroundStyle(theme.muted.color)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(PressGive())
            .accessibilityLabel("Edit \(tag.name)")
        }
    }
}
