import SwiftUI
import TNEditor
import TNModel
import TNNotebook
import UniformTypeIdentifiers

/// The page's layers, which the code calls plies (`Docs/Contract.md`, *A page
/// can be in plies*), beside it: the topmost first, as they lie, and the paper
/// beneath. It stays up while the page is turned and written on.
struct LayersPanel: View {
    let editor: EditorViewModel
    let close: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How tall what is in it is.
    @State private var tall: CGFloat = 0
    /// The one whose card is out.
    @State private var opened: PlyID?
    /// The one being named, once its card has gone.
    @State private var toName: Ply?
    @State private var naming: Ply?
    @State private var name = ""
    @State private var carry: Carry<Ply>?
    @State private var frames = CarryFrames<PlyID>()

    static let width: CGFloat = 352
    private static let radius: CGFloat = 28
    private static let inset = Spacing.m

    private var plies: Notebook.Plies? { editor.plies }
    /// The topmost first.
    private var listed: [Ply] { (plies?.all ?? []).reversed() }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 0) {
                    if let plies {
                        ForEach(carry?.arranged(listed) ?? listed) { row($0, in: plies) }
                        if plies.writtenOn == nil { nowhere }
                    }
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line).padding(Spacing.s)
                    paper
                }
                .carries(frames)
                .padding([.horizontal, .bottom], Self.inset)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .modifier(CarryList(type: DraggedPly.type, items: { listed }, frames: frames, carry: $carry, move: put))
            // No taller than what is in it, and it scrolls where there is less
            // room than that.
            .frame(maxHeight: tall)
        }
        .animation(MacaronCurve.motion(MacaronCurve.control, reduced: reduceMotion), value: plies)
        .glassPanel(radius: Self.radius)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layers")
        .alert("Rename layer", isPresented: Binding { naming != nil } set: { if !$0 { naming = nil } }, presenting: naming) { ply in
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") { editor.editPlies(.name(ply.id, name)) }
        }
        .onChange(of: editor.currentPageIndex) { opened = nil }
        .onDisappear { editor.endThinning() }
        #if DEBUG
        .task {
            guard LaunchScene.current.inkTools == .layersCard else { return }
            try? await Task.sleep(for: .seconds(1))
            opened = plies?.writtenOn
        }
        #endif
    }

    private var header: some View {
        HStack(spacing: Spacing.xs) {
            Text("Layers")
                .font(Macaron.title(.body))
                .foregroundStyle(theme.text.color)
                .padding(.leading, Spacing.s)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: Spacing.xs)
            GlassButton(name: "Add a layer", icon: .plus, isEnabled: plies != nil) { editor.editPlies(.add) }
            GlassButton(name: "Close", icon: .close, action: close)
                .keyboardShortcut(.cancelAction)
        }
        .environment(\.glassMetrics, .editor)
        .padding(.leading, Spacing.m)
        .padding([.trailing, .top], Spacing.s)
    }

    private func row(_ ply: Ply, in plies: Notebook.Plies) -> some View {
        LayerRow(
            ply: ply, isWrittenOn: ply.id == plies.writtenOn,
            show: { editor.editPlies(.hide(ply.id, !ply.isHidden)) },
            // A locked one is not written on, and its card has its lock.
            write: { if ply.isLocked { opened = ply.id } else { editor.write(on: ply.id) } },
            isOpen: Binding { opened == ply.id } set: { opened = $0 ? ply.id : opened == ply.id ? nil : opened }
        ) {
            LayerCard(editor: editor, plies: plies, ply: ply) {
                toName = ply
                opened = nil
            } close: {
                opened = nil
            }
            // Two presentations at once put up one.
            .onDisappear {
                guard let ply = toName else { return }
                toName = nil
                name = ply.name
                naming = ply
            }
        }
        .slot(CarrySlot(radius: LayerRow<EmptyView>.radius), isShown: carry?.ids == [ply.id])
        .onDrag {
            frames.held = ply.id
            let item = NSItemProvider()
            item.register(DraggedPly(id: ply.id))
            return item
        }
        .lies(as: ply.id, in: frames)
        .transition(.appear(reduced: reduceMotion))
    }

    /// The notebook counts them from the paper up.
    private func put(_ landed: Carry<Ply>) {
        let next = landed.arranged(listed)
        guard let ply = landed.ids.first, let place = next.firstIndex(where: { $0.id == ply }) else { return }
        editor.editPlies(.move(ply, to: next.count - 1 - place))
    }

    /// Nothing here can be written on, and what is written next makes one.
    private var nowhere: some View {
        Text("Every layer is hidden or locked. Write on the page to start a new one.")
            .font(Macaron.body(.footnote))
            .foregroundStyle(theme.muted.color)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xs)
            .transition(.opacity)
    }

    /// Under them all, and none of them.
    private var paper: some View {
        HStack(spacing: 0) {
            IconView(.lock)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.muted.color)
                .frame(width: LayerRow<EmptyView>.end, height: 44)
            LayerWords(name: "Paper", status: Self.name(of: editor.navigatorPages[editor.currentPageIndex].paper))
            Spacer(minLength: 0)
        }
        .frame(minHeight: LayerRow<EmptyView>.height)
        .accessibilityElement(children: .combine)
    }

    static func name(of paper: Paper) -> String {
        switch paper {
        case .drawn(let template): PageNames.template(template)
        case .image: "Photo"
        case .pdf: "PDF"
        }
    }

    /// What is said under a layer's name: what is so of it, and nothing of one
    /// that is only there.
    static func status(of ply: Ply, isWrittenOn: Bool) -> String? {
        var says: [String] = []
        if isWrittenOn { says.append("You're writing here") }
        if ply.isHidden { says.append("Hidden") }
        if ply.isLocked { says.append(says.isEmpty ? "Locked" : "locked") }
        if ply.seenThrough > 0 { says.append("\(ply.seenThrough)% see-through") }
        return says.isEmpty ? nil : says.joined(separator: ", ")
    }
}

/// Named within the app and nowhere else.
private struct DraggedPly: Transferable, Codable {
    let id: PlyID

    static let type = UTType(exportedAs: "com.tubernotes.layer")

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: type)
    }
}

private struct LayerWords: View {
    let name: String
    let status: String?

    @Environment(\.macaron) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text(name)
                .font(Macaron.body(.body))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
            if let status {
                Text(status)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.muted.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
        }
        .multilineTextAlignment(.leading)
    }
}

/// One of them: its eye, its name, which writes on it, and what else is done
/// to it.
private struct LayerRow<Card: View>: View {
    let ply: Ply
    let isWrittenOn: Bool
    let show: () -> Void
    let write: () -> Void
    @Binding var isOpen: Bool
    @ViewBuilder let card: () -> Card

    @Environment(\.macaron) private var theme

    static var height: CGFloat { 60 }
    static var radius: CGFloat { 16 }
    /// The eye's room, and the dots'.
    static var end: CGFloat { 48 }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: show) {
                IconView(ply.isHidden ? .eyeOff : .eye)
                    .font(Macaron.body(.body))
                    .foregroundStyle((ply.isHidden ? theme.muted : theme.text).color)
                    .contentTransition(.opacity)
                    .frame(width: Self.end)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(PressGive())
            .accessibilityLabel(ply.isHidden ? "Show \(ply.name)" : "Hide \(ply.name)")
            Button(action: write) {
                LayerWords(name: ply.name, status: LayersPanel.status(of: ply, isWrittenOn: isWrittenOn))
                    .opacity(ply.isHidden ? 0.6 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.vertical, Spacing.s)
                    .contentShape(.rect)
            }
            .buttonStyle(PressGive())
            .accessibilityLabel(ply.name)
            .accessibilityValue(LayersPanel.status(of: ply, isWrittenOn: isWrittenOn) ?? "")
            .accessibilityHint(isWrittenOn ? "" : ply.isLocked ? "Opens what can be done to it" : "Writes on it from now on")
            .accessibilityAddTraits(isWrittenOn ? .isSelected : [])
            Button { isOpen = true } label: {
                IconView(.more)
                    .font(Macaron.body(.body))
                    .foregroundStyle(theme.text.color)
                    .frame(width: Self.end)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(PressGive())
            .accessibilityLabel("More for \(ply.name)")
            .frostedPopover(isPresented: $isOpen, content: card)
        }
        .frame(minHeight: Self.height)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if isWrittenOn { RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(theme.heldWash) }
        }
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
    }
}

/// What is done to one of them, off the dots at its end.
struct LayerCard: View {
    let editor: EditorViewModel
    let plies: Notebook.Plies
    let ply: Ply
    let rename: () -> Void
    let close: () -> Void

    /// How far the slider has it, for as long as it is held.
    @State private var part: Double?
    @State private var isDragging = false

    static let width: CGFloat = 288

    var body: some View {
        // As tall as it is, and scrolling only where there is less room.
        ViewThatFits(in: .vertical) {
            choices
            ScrollView { choices }
        }
        .frame(width: Self.width)
    }

    private var choices: some View {
        let at = plies.all.firstIndex { $0.id == ply.id } ?? 0
        return VStack(spacing: ToolSettingsMetrics.gap) {
            MenuGroup {
                MenuRow("Rename", symbol: .rename, action: rename)
                MenuToggle("Locked", symbol: .lock, isOn: Binding { ply.isLocked } set: { editor.editPlies(.lock(ply.id, $0)) })
                MenuRow("Move up", symbol: .arrowUp) { editor.editPlies(.move(ply.id, to: at + 1)) }
                    .disabled(at + 1 >= plies.all.count)
                MenuRow("Move down", symbol: .arrowDown) { editor.editPlies(.move(ply.id, to: at - 1)) }
                    .disabled(at == 0)
            }
            SettingsGroup {
                SettingSlider(
                    name: "See-through", reading: "\(Int(part ?? Double(ply.seenThrough)))%",
                    value: Binding { part ?? Double(ply.seenThrough) } set: { slide(to: $0) },
                    range: 0...Double(Ply.mostSeenThrough), step: 5, marksSteps: false, isDragging: $isDragging, onRelease: letGo
                )
            }
            MenuGroup {
                MenuRow("Delete layer", symbol: .trash, role: .destructive) {
                    close()
                    editor.editPlies(.delete(ply.id))
                }
                .disabled(plies.all.count < 2)
            }
        }
        .padding(ToolSettingsMetrics.padding)
    }

    private func slide(to part: Double) {
        self.part = part
        // A step by VoiceOver is not a drag, and is all there is of it.
        if isDragging { editor.thin(ply.id, to: Int(part)) } else { letGo() }
    }

    private func letGo() {
        guard let part else { return }
        editor.editPlies(.seeThrough(ply.id, Int(part)))
        self.part = nil
    }
}
