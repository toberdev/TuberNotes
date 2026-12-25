import SwiftUI
import TNEditor
import TNModel

/// The palette kept on the page: which, and where its name stands in the room
/// there is (`FloatingRoom`). In memory, as the Ask pane's place is, and the
/// same for every tab of the window.
///
/// The name and not the box, since palettes are not one size: a tap on it brings
/// the next palette, and the next tap is where the last one was.
struct ColorBoxPlace: Equatable {
    var palette: ColorPalette.ID
    var spot = UnitPoint(x: 1, y: 0.3)

    static let columns = 4
    static let inset = Spacing.s
    /// How many rows are seen before they scroll.
    private static let mostRows = 5
    private static let name = CGSize(width: CGFloat(columns) * ColorCell.side + 2 * inset, height: ColorCell.side)

    /// The box round `count` colors, under its name, and up from there where the
    /// room ends sooner.
    func frame(of count: Int, in room: FloatingRoom) -> CGRect {
        let top = room.place(Self.name, at: spot)
        let rows = min(max(1, ColorGrid.rows(count, in: Self.columns)), Self.mostRows)
        let height = min(CGFloat(rows + 1) * ColorCell.side + Self.inset, room.area.height)
        return CGRect(x: top.minX, y: min(top.minY, room.area.maxY - height), width: top.width, height: height)
    }

    /// Stands where `frame` is.
    mutating func stand(at frame: CGRect, in room: FloatingRoom) {
        spot = room.spot(for: CGRect(origin: frame.origin, size: CGSize(width: frame.width, height: Self.name.height)))
    }

    /// Goes on to `next`, whose name is where this one's was.
    mutating func show(_ next: ColorPalette, after current: ColorPalette, in room: FloatingRoom) {
        stand(at: frame(of: current.colors.count, in: room), in: room)
        stand(at: frame(of: next.colors.count, in: room), in: room)
        palette = next.id
    }
}

extension Workspace {
    /// One palette on the page, the one with the color in hand where one has it.
    func keepColors(holding color: ToolColor?, reduced: Bool) {
        let palettes = colors.palettes
        guard let palette = palettes.first(where: { palette in color.map(palette.holds) == true }) ?? palettes.first else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduced)) { colorBox = ColorBoxPlace(palette: palette.id) }
    }

    func putColorsAway(reduced: Bool) {
        withAnimation(MacaronCurve.motion(MacaronCurve.leave, reduced: reduced)) { colorBox = nil }
    }
}

/// What the colors put over the page: the box, and what was done to them last
/// while no menu is up to say it in. It takes a touch only on those.
struct ColorStage: View {
    let editor: EditorViewModel
    /// What the chrome covers of the canvas.
    let clear: UIEdgeInsets
    let size: CGSize
    /// The page is given over to something else.
    let isAway: Bool

    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var menu: ColorMenu { workspace.colorMenu }

    private var room: FloatingRoom {
        let margin = MacaronGlass.margin
        return FloatingRoom(area: CGRect(
            x: clear.left + margin, y: clear.top + Spacing.xs,
            width: max(0, size.width - clear.left - clear.right - 2 * margin),
            height: max(0, size.height - clear.top - clear.bottom - margin - Spacing.xs)
        ))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if !isAway, let place = workspace.colorBox, let palette = menu.book.palette(place.palette) ?? menu.book.palettes.first {
                ColorBox(editor: editor, menu: menu, palette: palette, frame: place.frame(of: palette.colors.count, in: room), area: room.area) { frame in
                    workspace.colorBox?.stand(at: frame, in: room)
                } next: {
                    showNext(after: palette)
                } close: {
                    workspace.putColorsAway(reduced: reduceMotion)
                }
                .transition(.appear(reduced: reduceMotion))
            }
            if !isAway, menu.menusUp == 0, let notice = menu.notice {
                ColorNotice(menu: menu, notice: notice)
                    .padding(.bottom, clear.bottom + MacaronGlass.margin)
                    .padding(.leading, clear.left)
                    .padding(.trailing, clear.right)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.arrive(from: .bottom, reduced: reduceMotion))
            }
        }
        .animation(MacaronCurve.motion(MacaronCurve.arrive, reduced: reduceMotion), value: menu.menusUp == 0 ? menu.notice : nil)
    }

    private func showNext(after palette: ColorPalette) {
        let palettes = menu.book.palettes
        guard let at = palettes.firstIndex(where: { $0.id == palette.id }), palettes.count > 1 else { return }
        withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
            workspace.colorBox?.show(palettes[(at + 1) % palettes.count], after: palette, in: room)
        }
    }
}

/// One palette in a small box over the page. It is moved by its name, and a tap
/// there goes on to the next palette.
private struct ColorBox: View {
    let editor: EditorViewModel
    let menu: ColorMenu
    let palette: ColorPalette
    let frame: CGRect
    /// The room it is in, which it glides with.
    let area: CGRect
    let move: (CGRect) -> Void
    let next: () -> Void
    let close: () -> Void

    @Environment(\.macaron) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag = CGSize.zero

    var body: some View {
        VStack(spacing: 0) {
            title
            colors
        }
        .frame(width: frame.width, height: frame.height, alignment: .top)
        .background { ColorCover(floor: menu.floor) }
        .contentShape(.rect)
        .glassPanel(radius: MacaronRadius.popover)
        .macaronDenseText()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colors on the page")
        .offset(x: frame.minX + drag.width, y: frame.minY + drag.height)
        .animation(MacaronCurve.motion(MacaronCurve.pane, reduced: reduceMotion), value: area)
    }

    private var title: some View {
        HStack(spacing: 0) {
            Text(palette.name)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
                .contentTransition(.opacity)
                .padding(.leading, Spacing.m)
                .frame(maxWidth: .infinity, minHeight: ColorCell.side, maxHeight: ColorCell.side, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(perform: next)
                .gesture(carry)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Shows the next palette")
            PanelButton(name: "Put away", icon: .close, action: close)
        }
    }

    /// Against the window, since what is dragged goes with the finger.
    private var carry: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { drag = $0.translation }
            .onEnded { value in
                let thrown = value.predictedEndTranslation
                withAnimation(MacaronCurve.motion(MacaronCurve.settle, reduced: reduceMotion)) {
                    move(frame.offsetBy(dx: thrown.width, dy: thrown.height))
                    drag = .zero
                }
            }
    }

    private var colors: some View {
        ScrollView {
            ColorGrid(columns: ColorBoxPlace.columns) {
                ColorDots(editor: editor, use: .hand, menu: menu, site: .box(palette.id), colors: palette.colors.map(\.color), take: take, edit: edit)
            }
            .frame(maxWidth: .infinity, minHeight: ColorCell.side, alignment: .top)
            .background { ColorGround(site: .box(palette.id), floor: menu.floor, shape: .grid(ColorBoxPlace.columns)) }
            .overlay {
                if palette.colors.isEmpty {
                    Text("Drag colors here").font(Macaron.body(.footnote)).foregroundStyle(theme.muted.color).allowsHitTesting(false)
                }
            }
            .gesture(ColorLift(
                menu: menu, use: .hand, editor: editor, theme: theme, reducesMotion: reduceMotion,
                isMine: { if case .box = $0 { true } else { false } }, take: take, edit: edit
            ))
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .padding(.horizontal, ColorBoxPlace.inset)
        .padding(.bottom, ColorBoxPlace.inset)
    }

    /// Into the hand, which takes the pen up when what is in it has no color.
    private func take(_ color: ToolColor) { editor.hold(color) }

    /// In the menu, off the toolbar.
    private func edit(_ color: ToolColor, at site: ColorMenu.Site) {
        guard let place = site.place else { return }
        let isHighlight = editor.tool.isHighlighter
        editor.hold(color)
        menu.make(isHighlight ? .highlight(color) : .edit(color, place), from: color)
        menu.wanted = editor.session
    }
}
