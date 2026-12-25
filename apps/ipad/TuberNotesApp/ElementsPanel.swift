import SwiftUI
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UniformTypeIdentifiers

/// Things to put on the page, beside it while it is worked on: what the person
/// saved, the shapes and the sticky notes. A tap puts one where the page is
/// clear, a drag where it is let go, and either way it lands selected and the
/// panel stays for the next.
struct ElementsPanel: View {
    let editor: EditorViewModel
    let place: Place
    @Binding var tab: Tab
    /// Nil while the panel is not searched.
    @Binding var query: String?
    let close: () -> Void

    @Environment(Workspace.self) private var workspace
    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var renaming: SavedElement?
    @State private var newName = ""
    @State private var deleting: SavedElement?
    /// One of the person's own on its way to another place among them.
    @State private var carry: Carry<SavedElement>?
    @State private var frames = CarryFrames<ElementID>()

    /// Beside the page where there is room for both, and under it where there
    /// is not.
    enum Place: Equatable {
        case side, foot

        static let width: CGFloat = 344
        /// Under the page, before it has been measured: a line of buttons over
        /// one row of tiles, whichever tab it is on.
        static let height: CGFloat = 180

        init(room: CGFloat) { self = room >= 900 ? .side : .foot }
    }

    enum Tab: CaseIterable {
        case mine, shapes, stickies

        var title: String {
            switch self {
            case .mine: "Mine"
            case .shapes: "Shapes"
            case .stickies: "Sticky notes"
            }
        }

        /// Where the panel opens until a person has been elsewhere in it.
        static func first(hasElements: Bool) -> Tab { hasElements ? .mine : .shapes }
    }

    private static let radius: CGFloat = 28
    private static let tile = GridItem(.adaptive(minimum: 88, maximum: 140), spacing: Spacing.s, alignment: .top)

    var body: some View {
        VStack(spacing: 0) {
            header
            if place == .side {
                if let query {
                    field(query)
                        .padding(.horizontal, Spacing.m)
                        .padding(.bottom, Spacing.m)
                        .transition(.opacity)
                } else {
                    tabs.padding(.horizontal, Spacing.m).padding(.bottom, Spacing.m)
                }
                content
                if query == nil, tab == .mine { save }
            } else {
                row
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: query == nil)
        .glassPanel(radius: Self.radius)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Elements")
        .task { await shelf.reload() }
        .onChange(of: tab) {
            carry = nil
            frames.held = nil
        }
        .alert("Rename", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }, presenting: renaming) { element in
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { Task { await shelf.rename(element, to: newName) } }
        }
        .alert(deleting.map { "Delete \($0.name)?" } ?? "", isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { element in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await shelf.delete(element) } }
        } message: { _ in
            Text("Pages you've put it on stay as they are. You can't undo this.")
        }
        .alert(shelf.refusal ?? "", isPresented: Binding { shelf.refusal != nil } set: { if !$0 { shelf.refusal = nil } }) {
            Button("OK") { shelf.refusal = nil }
        }
    }

    private var shelf: ElementShelf { workspace.elements }
    /// The tiles are the chrome's, whatever the page is drawn in.
    private var tileAppearance: PageAppearance { theme.invertsMix ? .dark : .light }

    // MARK: The top

    private var header: some View {
        HStack(spacing: 0) {
            // Under the page there is one line for the name, the tabs, the
            // buttons and what is searched for, and the tabs say what it is.
            if place == .foot {
                if let query { field(query).transition(.opacity) } else { tabs.transition(.opacity) }
            } else {
                Text("Elements")
                    .font(Macaron.title(.body))
                    .foregroundStyle(theme.text.color)
                    .padding(.leading, Spacing.s)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: Spacing.xs)
            GlassButton(name: query == nil ? "Search elements" : "Stop searching", icon: .search, isHeld: query != nil) { query = query == nil ? "" : nil }
            GlassButton(name: "Close", icon: .close, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .environment(\.glassMetrics, .editor)
        .padding(.leading, place == .foot ? Spacing.s : Spacing.m)
        .padding(.trailing, Spacing.s)
        .padding(.top, Spacing.s)
        .padding(.bottom, Spacing.s)
    }

    private var tabs: some View {
        GlassTrack {
            ForEach(Tab.allCases, id: \.self) { each in
                GlassPictureSegment(name: each.title, isChosen: tab == each) { tab = each } picture: {
                    Text(each.title)
                        .font(MacaronGlass.tabLabel(active: tab == each))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .frame(maxWidth: place == .foot ? 380 : nil)
        .environment(\.glassMetrics, .editor)
    }

    private func field(_ query: String) -> some View {
        MacaronField(prompt: "Search elements", text: Binding { query } set: { self.query = $0 }, symbol: .search, clears: true, focusesAtOnce: true)
    }

    // MARK: What there is

    @ViewBuilder private var content: some View {
        if let query, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let words = query.trimmingCharacters(in: .whitespaces)
            let elements = shelf.elements.filter { $0.name.localizedStandardContains(words) }
            let forms = ShapeForm.allCases.filter { $0.name.localizedStandardContains(words) }
            let hasArrow = "Arrow".localizedStandardContains(words)
            let papers = StickyNote.papers.filter { "\($0.name) sticky note".localizedStandardContains(words) }
            if elements.isEmpty, forms.isEmpty, !hasArrow, papers.isEmpty {
                empty("Nothing called “\(words)”", nil)
            } else {
                grid {
                    mine(elements)
                    shapes(forms, hasArrow: hasArrow)
                    stickies(papers, named: true)
                }
            }
        } else {
            switch tab {
            case .mine where shelf.elements.isEmpty:
                HStack(spacing: 0) {
                    if place == .foot { saveTile.padding(.leading, Spacing.l) }
                    empty("Nothing saved yet", "Lasso something you'd like to use again, then tap \(saveName).")
                }
            case .mine:
                grid(carries: true) {
                    if place == .foot { saveTile }
                    mine(carry?.arranged(shelf.elements) ?? shelf.elements)
                }
            case .shapes: grid { shapes(ShapeForm.allCases, hasArrow: true) }
            case .stickies: grid { stickies(StickyNote.papers, named: false) }
            }
        }
    }

    /// Under the page, what there is in one row that goes on sideways. It is
    /// as tall as a tile whatever is in it, so the page makes room for the
    /// panel once and not again for every tab, or for nothing found.
    private var row: some View {
        TileFace(name: " ") { Color.clear }
            .hidden()
            .frame(maxWidth: .infinity)
            .overlay { content }
            .padding(.bottom, Spacing.l)
    }

    @ViewBuilder private func grid(carries: Bool = false, @ViewBuilder _ tiles: () -> some View) -> some View {
        let motion = MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion)
        let order = (carry?.arranged(shelf.elements) ?? shelf.elements).map(\.id)
        let list = CarryList(
            type: DraggedElement.type, axis: place == .foot ? .horizontal : .vertical, isEnabled: carries, items: { shelf.elements }, frames: frames, carry: $carry
        ) { landed in
            guard let element = landed.ids.first else { return }
            await shelf.move(element, before: landed.next(in: shelf.elements))
        }
        if place == .foot {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Spacing.m) { Group(content: tiles).frame(width: TileSize.width) }
                    .carries(frames)
                    .padding(.horizontal, Spacing.l)
                    .animation(motion, value: order)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .modifier(list)
            // Each tab and each search from its start.
            .id(query.map { "?" + $0 } ?? tab.title)
        } else {
            ScrollView {
                LazyVGrid(columns: [Self.tile], spacing: Spacing.l, content: tiles)
                    .carries(frames)
                    .padding(.horizontal, Spacing.l)
                    .padding(.bottom, Spacing.l)
                    .animation(motion, value: order)
            }
            .scrollBounceBehavior(.basedOnSize)
            .modifier(list)
        }
    }

    @ViewBuilder private func shapes(_ forms: [ShapeForm], hasArrow: Bool) -> some View {
        ForEach(forms, id: \.self) { form in
            ElementTile(name: form.name, thing: .shape(form)) { editor.insertShape(form) } picture: { ShapeSample(form: form) }
        }
        if hasArrow {
            ElementTile(name: "Arrow", thing: .arrow) { editor.insertArrow() } picture: { ArrowSample(route: .straight, isTwoHeaded: false, length: 60) }
        }
    }

    private func stickies(_ papers: [NamedColor], named: Bool) -> some View {
        ForEach(papers, id: \.color) { paper in
            ElementTile(name: named ? "\(paper.name) sticky note" : paper.name, thing: .sticky(paper.color)) {
                editor.insertSticky(paper.color)
            } picture: {
                StickySample(color: StickyLook.paper(paper.color, on: tileAppearance))
            }
            .accessibilityLabel("\(paper.name) sticky note")
        }
    }

    private func mine(_ elements: [SavedElement]) -> some View {
        ForEach(elements) { element in
            ElementTile(name: element.name, thing: .saved(element.id.raw)) { Task { await workspace.place(element, in: editor) } } lifted: {
                frames.held = element.id
            } picture: {
                SavedPicture(element: element, shelf: shelf, appearance: tileAppearance)
            }
            .accessibilityHint("Puts it on the page")
            .contextMenu {
                Button("Rename", icon: .rename) {
                    newName = element.name
                    renaming = element
                }
                moves(element)
                Button("Delete", icon: .trash, role: .destructive) { deleting = element }
            }
            .slot(CarrySlot(height: TileSize.height, radius: MacaronRadius.tray), isShown: carry?.ids == [element.id])
            .lies(as: element.id, in: frames)
            .transition(.appear(reduced: reduceMotion))
        }
    }

    /// The order without a drag.
    @ViewBuilder private func moves(_ element: SavedElement) -> some View {
        let ids = shelf.elements.map(\.id)
        if query == nil, let at = ids.firstIndex(of: element.id) {
            if at > 0 { Button("Move earlier", icon: .chevronLeft) { Task { await shelf.move(element.id, before: ids[at - 1]) } } }
            if at < ids.count - 1 {
                Button("Move later", icon: .chevronRight) { Task { await shelf.move(element.id, before: at + 2 < ids.count ? ids[at + 2] : nil) } }
            }
        }
    }

    private func empty(_ says: String, _ how: String?) -> some View {
        VStack(spacing: Spacing.xs) {
            Text(says)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
            if let how {
                Text(how)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, place == .foot ? Spacing.l : Spacing.xl)
        .frame(maxWidth: 320)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: Saving

    /// Under a tile there is less room to say it.
    private var saveName: String { place == .foot ? "Save selection" : "Save what is selected" }

    /// Under the page, the first in the row.
    private var saveTile: some View {
        let isOn = editor.hasSelection
        return Button { editor.saveSelectionAsElement() } label: {
            TileFace(name: saveName, ground: isOn ? theme.ink.color : theme.track) {
                IconView(.lasso)
                    .font(Macaron.title(.title))
                    .environment(\.iconMarker, .line)
                    .foregroundStyle((isOn ? theme.chrome : theme.muted).color)
            }
        }
        .buttonStyle(PressGive())
        .frame(width: TileSize.width)
        .disabled(!isOn)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isOn)
        .accessibilityLabel(saveName)
    }

    private var save: some View {
        let isOn = editor.hasSelection
        return Button { editor.saveSelectionAsElement() } label: {
            HStack(spacing: Spacing.s) {
                IconView(.lasso)
                Text(saveName)
            }
            .font(Macaron.title(.subheadline))
            .environment(\.iconMarker, .line)
            .foregroundStyle((isOn ? theme.chrome : theme.muted).color)
            .frame(maxWidth: .infinity)
            .frame(height: GlassMetrics.editor.control)
            .background(isOn ? theme.ink.color : theme.track, in: Capsule())
            .contentShape(.capsule)
        }
        .buttonStyle(PressGive())
        .disabled(!isOn)
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: isOn)
        .padding(.horizontal, Spacing.m)
        .padding(.bottom, Spacing.m)
        .padding(.top, Spacing.xs)
    }
}

/// Asks what something selected is to be called as it is saved, and says why
/// when it can't be.
struct ElementNaming: ViewModifier {
    let editor: EditorViewModel
    let save: (ElementDraft, String) async -> String?

    @State private var name = ""
    @State private var refusal: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: editor.elementDraft) { _, draft in name = draft?.name ?? "" }
            .alert(
                "Save as element", isPresented: Binding { editor.elementDraft != nil } set: { if !$0 { editor.elementDraft = nil } }, presenting: editor.elementDraft
            ) { draft in
                TextField("Name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") { Task { [name] in refusal = await save(draft, name) } }
            } message: { _ in
                Text("It'll be in Insert, under Elements, in every notebook.")
            }
            .alert(refusal ?? "", isPresented: Binding { refusal != nil } set: { if !$0 { refusal = nil } }) {
                Button("OK") { refusal = nil }
            }
    }
}

/// Stands at `foot` over the bottom of the window, or while it is typed in
/// over the docked keyboard, as low as that lets it.
struct OverKeyboard: ViewModifier {
    let foot: CGFloat
    let isOn: Bool
    let alignment: Alignment

    @State private var keyboard: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, isOn ? max(foot, keyboard + MacaronGlass.margin) : foot)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
            .background {
                KeyboardReader { height, isAnimated in withAnimation(isAnimated ? MacaronCurve.keyboard : nil) { keyboard = height } }
            }
    }
}

/// What a tile's drag carries.
struct DraggedElement: Transferable, Codable {
    enum Thing: Codable, Equatable {
        case saved(UUID)
        case shape(ShapeForm)
        case arrow
        case sticky(RGBA8)
    }

    let thing: Thing

    static let type = UTType(exportedAs: "com.tubernotes.element")

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type)
    }
}

/// What the page takes from a drag: something of the panel's, a picture from
/// another app, or the tab of a notebook that is open in another window.
enum DroppedOnPage: Transferable {
    case element(DraggedElement)
    case picture(Data)
    case tab(DraggedTab)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (dragged: DraggedElement) in DroppedOnPage.element(dragged) })
        ProxyRepresentation(importing: { (dragged: DraggedTab) in DroppedOnPage.tab(dragged) })
        DataRepresentation(importedContentType: .image) { DroppedOnPage.picture($0) }
    }
}

extension Workspace {
    func place(_ element: SavedElement, in editor: EditorViewModel, at place: PageSpot? = nil) async {
        guard let assets = await elements.assets(of: element) else { return }
        await editor.placeElement(element.drawing, assets: assets, at: place)
    }

    /// What a drag let go on the page: one thing of the panel's, or as many
    /// pictures as it held.
    func drop(_ dropped: [DroppedOnPage], in editor: EditorViewModel, at point: CGPoint) -> Bool {
        if case .tab = dropped.first { return takeDraggedTab() }
        guard !editor.isReading, let place = editor.place(at: point) else { return false }
        if case .element(let dragged) = dropped.first { return drop(dragged, in: editor, at: place) }
        let pictures = dropped.compactMap { if case .picture(let data) = $0 { data } else { nil } }
        guard !pictures.isEmpty else { return false }
        Task { await editor.importImages(pictures, at: place) }
        return true
    }

    private func drop(_ dragged: DraggedElement, in editor: EditorViewModel, at place: PageSpot) -> Bool {
        switch dragged.thing {
        case .shape(let form): editor.insertShape(form, at: place)
        case .arrow: editor.insertArrow(at: place)
        case .sticky(let color): editor.insertSticky(color, at: place)
        case .saved(let id):
            guard let element = elements.elements.first(where: { $0.id.raw == id }) else { return false }
            Task { await self.place(element, in: editor, at: place) }
        }
        return true
    }
}

/// A tile's size: its width where a row of them goes on sideways, and how tall
/// its picture is.
private enum TileSize {
    static let width: CGFloat = 96
    static let height: CGFloat = 84
}

/// What a tile looks like: a picture on a recessed ground, over its name.
private struct TileFace<Picture: View>: View {
    let name: String
    var ground: Color?
    @ViewBuilder let picture: () -> Picture

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(spacing: Spacing.xs) {
            picture()
                .foregroundStyle(theme.text.color)
                .frame(maxWidth: .infinity)
                .frame(height: TileSize.height)
                .background { RoundedRectangle(cornerRadius: MacaronRadius.tray, style: .continuous).fill(ground ?? theme.track) }
            Text(name)
                .font(Macaron.body(.footnote))
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
        }
        .contentShape(.rect)
    }
}

/// One thing to put on a page, over its name.
struct ElementTile<Picture: View>: View {
    let name: String
    let thing: DraggedElement.Thing
    let action: () -> Void
    /// Told as it is picked up.
    var lifted: () -> Void = {}
    @ViewBuilder let picture: () -> Picture

    @Environment(\.macaron) private var theme

    var body: some View {
        Button(action: action) { TileFace(name: name, picture: picture) }
        .buttonStyle(PressGive())
        .onDrag { [lifted, thing] in
            lifted()
            let item = NSItemProvider()
            item.register(DraggedElement(thing: thing))
            return item
        } preview: {
            picture()
                .foregroundStyle(theme.text.color)
                .frame(width: TileSize.width, height: TileSize.height)
        }
        .accessibilityLabel(name)
        .accessibilityHint("Puts it on the page")
    }
}

/// An element as the page draws it, small.
private struct SavedPicture: View {
    let element: SavedElement
    let shelf: ElementShelf
    let appearance: PageAppearance

    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?

    var body: some View {
        ZStack {
            if let picture = picture ?? shelf.heldPicture(of: element, appearance: appearance) {
                Image(decorative: picture, scale: scale)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(Spacing.s)
            }
        }
        .task(id: Key(id: element.id, isDark: appearance.isDark)) { picture = await shelf.picture(of: element, appearance: appearance) }
    }

    private struct Key: Equatable {
        let id: ElementID
        let isDark: Bool
    }
}

/// A shape, by the page's own drawing of one.
private struct ShapeSample: View {
    let form: ShapeForm

    var body: some View {
        let size = form.size, scale = min(60 / size.width, 48 / size.height)
        let shown = CGSize(width: size.width * scale, height: size.height * scale)
        // The round of a corner is the page's, so it is drawn as large as one
        // there and made smaller.
        Path(form.outline(size, by: CGAffineTransform(scaleX: scale, y: scale)))
            .stroke(.foreground, style: StrokeStyle(lineWidth: ShapeLayer.weight, lineJoin: .round))
            .frame(width: shown.width, height: shown.height)
    }
}

/// A sticky note's paper.
private struct StickySample: View {
    let color: RGBA8

    var body: some View {
        Path(StickyLook.outline(width: 56, height: 52))
            .fill(color.color)
            .frame(width: 56, height: 52)
    }
}
