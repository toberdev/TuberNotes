import SwiftUI
import TNEditor
import TNLibrary
import TNModel

// Settings' pictures of the app, made of the app's own parts: the glass
// capsules, buttons, tabs, swatches and covers the screen is built from,
// laid out at their real sizes on a stage the size of the part of the screen
// the choice changes, then shrunk to fill the card. So a picture of the top
// row is the top row, and a change to a capsule shows in its picture.
//
// Only what cannot be drawn without a notebook is drawn by hand: the writing
// on a page, the system's bars over Home, and Home's panes.

/// A stage of the screen at its real size, in `theme`, shrunk to the width
/// it is given. It is a picture: nothing on it takes a touch, and VoiceOver
/// reads the choice it belongs to rather than what is on it.
struct PictureStage<Content: View>: View {
    /// The part of the screen shown, in points.
    let size: CGSize
    let theme: Theme
    var metrics: GlassMetrics = .editor
    @ViewBuilder var content: () -> Content

    var body: some View {
        Color.clear
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                GeometryReader { space in
                    content()
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .background(theme.ground.color)
                        .environment(\.macaron, theme)
                        .environment(\.glassMetrics, metrics)
                        // The glass takes its light or dark from the theme
                        // drawn, not from Settings around it.
                        .environment(\.colorScheme, theme.invertsMix ? .dark : .light)
                        // A picture of the screen as it is drawn by default:
                        // Larger Text grows the words round the picture, not
                        // the screen inside it.
                        .dynamicTypeSize(.large)
                        .scaleEffect(space.size.width / size.width, anchor: .topLeading)
                }
            }
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// A picture to choose, the way iPadOS's Appearance offers Light and Dark:
/// the picture, its name, and the round check under it.
struct PictureChoice<Picture: View>: View {
    let name: String
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder var picture: () -> Picture

    @Environment(\.macaron) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
        Button(action: action) {
            VStack(spacing: Spacing.s) {
                picture()
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(theme.edge, lineWidth: Macaron.line) }
                Text(name)
                    .font(Macaron.body(.footnote))
                    .foregroundStyle(theme.text.color)
                    .lineLimit(1)
                IconCheck(isOn: isChosen)
                    .font(Macaron.body(.body))
                    .foregroundStyle(theme.muted.color)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}

/// Pictures to choose from, `columns` across the card, each as wide as its
/// share of it, so the pictures fill the row whatever the card's width.
struct PictureRow<Content: View>: View {
    var columns = 1
    @ViewBuilder var content: () -> Content

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: Macaron.inset, alignment: .top), count: columns),
            spacing: Spacing.xl
        ) {
            content()
        }
        .padding(Macaron.inset)
    }
}

/// The screen the pictures are of: a 13-inch iPad in landscape.
enum PictureScreen {
    static let width: CGFloat = 1376
    static let height: CGFloat = 1032
    /// The status bar's strip, which the chrome sits below.
    static let statusBar = MacaronGlass.systemBar
    /// Between a page's foot and the screen's.
    static let pageFoot: CGFloat = 16

    /// How the pages are drawn in `theme` under the pages' setting.
    static func pages(_ setting: PagesSetting, in theme: Theme) -> PageAppearance {
        PageAppearance.resolve(notebook: nil, setting: setting, themeIsDark: theme.invertsMix)
    }

    /// The open notebooks the pictures show, the second in front.
    static let notebooks = ["Lecture", "Homework", "Bio 220", "Organic chem", "Journal", "Lab reports"]
}

// MARK: - The toolbar

/// A row of the toolbar, drawn from the same `BarEntry` row the editor draws
/// its toolbar from and with the same glass, holding a fountain pen at its
/// middle width in the first colour.
struct PictureBar: View {
    let row: [BarEntry]
    let pages: PageAppearance
    var surface: WritingBar.Surface = .capsule
    /// How many of the theme's colours the run shows.
    var colours = 4

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    /// The tool in hand.
    private static let pen = EditorTool.ink(.fountain, InkPreset(.fountain, color: .black, width: .medium))

    var body: some View {
        switch surface {
        case .capsule: GlassCapsule { run }
        case .bare: HStack(spacing: MacaronGlass.gap) { run }
        }
    }

    private var run: some View {
        ForEach(Array(row.enumerated()), id: \.offset) { _, entry in
            self.entry(entry)
        }
    }

    @ViewBuilder private func entry(_ entry: BarEntry) -> some View {
        switch entry {
        case .divider: GlassDivider()
        case .item(let item): control(item)
        }
    }

    /// One control, as `WritingBar` draws it, doing nothing.
    @ViewBuilder private func control(_ item: ChromeItem) -> some View {
        switch item {
        case .pen, .bucket, .highlighter, .tape, .eraser, .lasso, .text:
            if let tool = item.tool {
                let shown = Self.shown(tool)
                GlassButton(name: shown.label, icon: shown.symbol, isHeld: tool.isHeld(by: Self.pen)) {}
            }
        case .insert, .more, .laser, .ruler, .zoomWindow:
            // Insert's and More's labels, as their menus draw them, and a ruler and a zoom window that aren't out.
            IconView(item.symbol)
                .font(metrics.icon)
                .foregroundStyle(theme.text.color)
                .frame(width: metrics.control, height: metrics.control)
        case .widths:
            ForEach(ToolWidth.allCases, id: \.self) { width in
                GlassControl(name: width.name, isHeld: width == .medium, held: .choice) {} label: {
                    WidthMark(tool: Self.pen, width: width, widths: .builtIn)
                }
            }
        case .colours:
            ForEach(ColorPalette.onToolbar.prefix(colours), id: \.color) { each in
                GlassControl(name: each.color.spoken, length: metrics.swatchCap) {} label: {
                    GlassSwatch(colour: pages.draws(each.color.rgba), isHeld: each.color == .black)
                }
            }
            GlassControl(name: "Colors") {} label: { IconView(.palette).font(metrics.icon) }
        case .home, .pages, .undo, .addPage, .ask:
            GlassButton(name: item.title, icon: item.symbol) {}
        case .redo:
            // Nothing undone yet.
            GlassButton(name: item.title, icon: item.symbol, isEnabled: false) {}
        }
    }

    /// What a cap shows, as `ToolCap` asks the palette: a pen's own kind,
    /// the eraser, the lasso's freehand loop, and the pen for the pen.
    private static func shown(_ tool: BarTool) -> EditorTool {
        switch tool {
        case .kind(.ink(let kind)): .ink(kind, InkPreset(kind, color: .black, width: .medium))
        case .kind(.eraser): .erase(Eraser.sized(.standard, diameter: EraserMode.standard.diameter(.medium)))
        case .kind(.text): .text(TextPreset.body.style, TextPreset.body.alignment)
        case .lasso: .lasso(.freehand)
        case .bucket: .bucket(.black)
        case .tape: .tape(.black)
        case .pen: pen
        }
    }
}

// MARK: - The page

/// A page with writing on it, in the pages' colours: the paper, its edge,
/// and lines of joined-up writing, the fourth in the theme's second colour.
struct PicturePage: View {
    let pages: PageAppearance
    var seed = 1
    var lines = 16

    @Environment(\.macaron) private var theme

    var body: some View {
        let pen = pages.draws(theme.palette[0]).color
        let second = pages.draws(theme.palette[min(1, theme.palette.count - 1)]).color
        Rectangle()
            .fill(pages.paper.color)
            .overlay(alignment: .topLeading) {
                // Writing at a hand's size: a heading, then lines on a
                // ruled page's pitch.
                VStack(alignment: .leading, spacing: Spacing.l) {
                    ForEach(0 ..< lines, id: \.self) { line in
                        Handwriting(seed: seed * 31 + line, reach: line == 0 ? 0.5 : 0.7 + Double((seed + line * 7) % 4) * 0.07)
                            .stroke(line == 3 ? second : pen, style: StrokeStyle(lineWidth: line == 0 ? 2.4 : 1.8, lineCap: .round, lineJoin: .round))
                            .frame(height: line == 0 ? 24 : 16)
                    }
                }
                // macaron: one-off where a hand starts writing on a page, which is the page's and not the chrome's
                .padding(.horizontal, 56)
                // macaron: one-off where a hand starts writing on a page, which is the page's and not the chrome's
                .padding(.top, 40)
            }
            .clipped()
            .overlay { Rectangle().strokeBorder(theme.edge, lineWidth: Macaron.line) }
    }
}

/// A line of joined-up writing: words of loops, as handwriting reads from
/// across a room. Drawn, not lettered, so it says nothing.
struct Handwriting: Shape {
    let seed: Int
    /// How far across its rect the line runs before it stops.
    var reach: Double = 0.8

    func path(in rect: CGRect) -> Path {
        var random = SeededRandom(seed: UInt64(truncatingIfNeeded: seed &* 2_654_435_761 &+ 97))
        var path = Path()
        let height = rect.height
        let advance = height * 0.5
        let end = rect.minX + rect.width * reach
        var x = rect.minX
        while x < end - advance * 2 {
            let letters = 2 + Int(random.next() * 5)
            var started = false
            for _ in 0 ..< letters {
                // A tall letter is a loop, a short one an arch, and the
                // whole line leans, as joined-up writing does.
                let tall = random.next() < 0.24
                let loop = height * (tall ? 0.8 : 0.26 + random.next() * 0.12)
                let swing = advance * (tall ? 0.42 : 0.12)
                let steps = 10
                for step in 0 ... steps {
                    let t = Double(step) / Double(steps) * 2 * .pi
                    let rise = loop * (1 - cos(t)) / 2
                    let point = CGPoint(
                        x: x + advance * t / (2 * .pi) - swing * sin(t) + rise * 0.28,
                        y: rect.maxY - rise
                    )
                    if !started {
                        path.move(to: point)
                        started = true
                    } else {
                        path.addLine(to: point)
                    }
                }
                x += advance
            }
            x += advance * (1.1 + random.next() * 0.6)
        }
        return path
    }
}

/// The same numbers from the same seed, every time the picture is drawn.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    /// A number in [0, 1).
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(1 << 53)
    }
}

// MARK: - The editor

/// The top of the editor as `layout` lays it out on a 13-inch iPad in
/// landscape, with the tabs as `overflow` shows more than fit, or both
/// tabs in the track when it is nil, and the controls where `placement`
/// puts them, as the person arranged them. Laid out by the top row's own
/// `TopRowLayout`, so the gaps either side of the toolbar are the real ones.
struct EditorPicture: View {
    let layout: EditorLayout
    var overflow: TabOverflow?
    let placement: ChromePlacement
    let pages: PageAppearance

    @Environment(\.macaron) private var theme
    @Environment(\.glassMetrics) private var metrics

    /// The top of the screen, as far as the page's first lines.
    static let layoutStage = CGSize(width: PictureScreen.width, height: 250)
    /// The leading end of the top row, the switcher's menu or the strip
    /// under it, and the toolbar's first tools.
    static let overflowStage = CGSize(width: 620, height: 420)

    private var notebooks: [String] {
        overflow == nil ? Array(PictureScreen.notebooks.prefix(2)) : PictureScreen.notebooks
    }

    var body: some View {
        ZStack(alignment: .top) {
            page
            switch layout {
            case .topRow: topRow
            case .classic: classic
            }
        }
        .frame(width: PictureScreen.width, height: PictureScreen.height, alignment: .top)
    }

    /// The page, as tall as the screen has room for under the chrome, at a
    /// letter page's proportions.
    private var page: some View {
        // Ten under the chrome's foot, as the editor's page sits fitted.
        let top: CGFloat = switch layout {
        case .topRow: overflow == .strip ? 146 : 94
        case .classic: ClassicChrome.bottom(below: PictureScreen.statusBar, capsuleUnderBars: !placement.items(in: .under).isEmpty) + 10
        }
        let height = PictureScreen.height - top - PictureScreen.pageFoot
        return PicturePage(pages: pages, seed: 3)
            .frame(width: height * 8.5 / 11, height: height)
            .padding(.top, top)
    }

    // MARK: Top row

    private var topRow: some View {
        VStack(alignment: .leading, spacing: MacaronGlass.rowGap) {
            TopRowLayout {
                tabs
                if !placement.items(in: .toolbar).isEmpty {
                    PictureBar(row: run(.toolbar), pages: pages)
                }
                if !placement.items(in: .trailing).isEmpty {
                    PictureBar(row: run(.trailing), pages: pages)
                }
            }
            switch overflow {
            case .strip: strip
            case .switcher: switcherMenu.padding(.leading, Spacing.m)
            case nil: EmptyView()
            }
        }
        .padding(.horizontal, MacaronGlass.margin)
        .padding(.top, PictureScreen.statusBar + MacaronGlass.rowTop)
        .frame(width: PictureScreen.width, alignment: .topLeading)
    }

    private func run(_ place: ChromePlace) -> [BarEntry] { BarEntry.run(placement.items(in: place)) }

    /// What leads the row, Home and the pages as the design has them, and
    /// the tabs: both in the track, the one in front and the count of them,
    /// or nothing while the strip holds them.
    private var tabs: some View {
        GlassCapsule {
            if !placement.items(in: .leading).isEmpty {
                PictureBar(row: run(.leading), pages: pages, surface: .bare)
            }
            switch overflow {
            case nil:
                GlassTrack {
                    ForEach(Array(notebooks.enumerated()), id: \.offset) { index, name in
                        GlassSegment(title: name, isChosen: index == 1) {}
                    }
                }
                .fixedSize()
            case .switcher:
                GlassTrack {
                    GlassSegment(title: notebooks[1], isChosen: true) {}
                    GlassCount(count: notebooks.count) {}
                }
                .fixedSize()
            case .strip:
                Color.clear.frame(width: 0, height: metrics.tab)
            }
        }
    }

    /// Every open notebook under the row, as `TabStrip` lays them out.
    private var strip: some View {
        GlassCapsule {
            HStack(spacing: MacaronGlass.gap) {
                ForEach(Array(notebooks.enumerated()), id: \.offset) { index, name in
                    GlassSegment(title: name, isChosen: index == 1, onClose: {}) {}
                }
            }
            .padding((metrics.control - metrics.tab) / 2)
            .frame(height: metrics.control)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(Capsule())
            GlassButton(name: "Open from Home", icon: .plus) {}
        }
    }

    /// The switcher's menu, out, as `OpenNotebooksMenu` lists them.
    private var switcherMenu: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Open notebooks · \(notebooks.count)")
                .font(Macaron.body(.caption))
                .foregroundStyle(theme.muted.color)
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.s)
            ForEach(Array(notebooks.enumerated()), id: \.offset) { index, name in
                HStack(spacing: Spacing.m) {
                    Text(name).font(Macaron.body(.subheadline)).foregroundStyle(theme.text.color)
                    Spacer(minLength: 0)
                    Text(verbatim: "1 / 1").font(Macaron.body(.subheadline).monospacedDigit()).foregroundStyle(theme.muted.color)
                    IconView(.close).font(MacaronGlass.smallGlyph).foregroundStyle(theme.text.color)
                }
                .padding(.horizontal, Spacing.m)
                .frame(height: 40)
                .background {
                    if index == 1 {
                        RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                            .fill(theme.thumb.color)
                            .overlay {
                                RoundedRectangle(cornerRadius: MacaronRadius.control, style: .continuous)
                                    .strokeBorder(theme.hairline, lineWidth: Macaron.line)
                            }
                    }
                }
                .padding(.horizontal, Spacing.s)
            }
        }
        .padding(.bottom, Spacing.s)
        .frame(width: 300, alignment: .leading)
        .frostedGlass(in: RoundedRectangle(cornerRadius: MacaronRadius.popover, style: .continuous))
    }

    // MARK: Classic

    /// Two bars flush across the top, the tabs and then the tools, with the
    /// whole toolbar and its widths and colours in the tool row, as a
    /// 13-inch iPad in landscape has room for, and whatever the person put
    /// under the bars in a capsule there.
    private var classic: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: MacaronGlass.gap) {
                    GlassButton(name: "Home", icon: .home) {}
                    HStack(spacing: Spacing.xs) {
                        ForEach(Array(notebooks.enumerated()), id: \.offset) { index, name in
                            GlassFileTab(title: name, isChosen: index == 1, onClose: {}) {}
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, Spacing.s)
                .frame(height: metrics.control)
                Rectangle()
                    .fill(theme.glassEdge)
                    .frame(height: Macaron.line)
                HStack(spacing: MacaronGlass.gap) {
                    PictureBar(row: run(.leading), pages: pages, surface: .bare)
                    Spacer(minLength: 0)
                    PictureBar(row: run(.trailing), pages: pages, surface: .bare)
                }
                .overlay {
                    PictureBar(
                        row: BarEntry.run(placement.items(in: .toolbar) + placement.items(in: .style)),
                        pages: pages,
                        surface: .bare
                    )
                    .fixedSize()
                }
                .padding(.horizontal, Spacing.s)
                .frame(height: metrics.control)
            }
            .padding(.top, PictureScreen.statusBar)
            .frame(maxWidth: .infinity)
            .glassBand()
            if !placement.items(in: .under).isEmpty {
                PictureBar(row: run(.under), pages: pages)
                    .padding(.horizontal, MacaronGlass.margin)
                    .padding(.top, ClassicChrome.gap)
            }
        }
        .frame(width: PictureScreen.width, alignment: .topLeading)
    }
}

// MARK: - A theme

/// A theme, drawn small: its ground, a page with writing on it as the
/// pages' setting draws pages in it, and a capsule of its glass holding
/// the bar's first tools, the pen, the highlighter and the eraser, and its
/// first colours, the pen and the first colour in hand.
struct ThemePicture: View {
    let pages: PageAppearance

    static let stage = CGSize(width: 400, height: 250)
    private static let row = BarEntry.run([.pen, .highlighter, .eraser, .colours])

    var body: some View {
        ZStack(alignment: .top) {
            PicturePage(pages: pages, seed: 5, lines: 8)
                .frame(width: 300, height: 400)
                // macaron: one-off where the page sits in the picture's frame, under the bar
                .padding(.top, 70)
            PictureBar(row: Self.row, pages: pages, colours: 3)
                .padding(.top, Spacing.m)
        }
        .frame(width: Self.stage.width, height: Self.stage.height, alignment: .top)
    }
}

// MARK: - Home

/// The top of Home, arranged as `presentation` arranges it: the bars,
/// Documents' title or the sidebar, and the first row of covers, with the
/// inspector out over the grid's trailing side in its arrangement.
///
/// The covers are the library's own cells' faces; the system's bars and the
/// sidebar's pane are drawn on the system's glass, as near as a picture can.
struct HomePicture: View {
    let presentation: LibraryPresentation
    let pages: PageAppearance

    @Environment(\.macaron) private var theme

    static let stage = CGSize(width: PictureScreen.width, height: 440)
    private static let names = ["Spanish", "History", "Physics", "Lab reports", "Organic chem", "Homework", "Lecture"]
    /// One fixed date at 9:41 in the morning, so every picture says the same.
    private static let date = Calendar.current
        .startOfDay(for: Date(timeIntervalSinceReferenceDate: 811_590_060))
        .addingTimeInterval((9 * 60 + 41) * 60)

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch presentation {
            case .tabs: tabs
            case .sidebar: sidebar
            case .inspector: inspector
            }
        }
        .frame(width: Self.stage.width, height: Self.stage.height, alignment: .topLeading)
    }

    // MARK: The arrangements

    private var tabs: some View {
        VStack(alignment: .leading, spacing: 0) {
            bar(leading: true, sections: true)
                .padding(.top, PictureScreen.statusBar)
            title.padding(.top, Spacing.m)
            covers(columns: 7, leadsWithNew: true, width: PictureScreen.width - 2 * Spacing.l)
                .padding(.top, Spacing.l)
        }
        .padding(.horizontal, Spacing.l)
    }

    private var sidebar: some View {
        let pane: CGFloat = 322
        return ZStack(alignment: .topLeading) {
            sidebarPane
                .frame(width: pane, height: Self.stage.height + 40, alignment: .top)
                .padding(.leading, Spacing.s)
                .padding(.top, PictureScreen.statusBar)
            VStack(alignment: .leading, spacing: 0) {
                bar(leading: false, sections: false)
                    .padding(.top, PictureScreen.statusBar)
                title.padding(.top, Spacing.s)
                heading("Jump back in").padding(.top, Spacing.l)
                HStack(spacing: Spacing.l) {
                    ForEach(0 ..< 4, id: \.self) { index in recentCard(index) }
                }
                .padding(.top, Spacing.m)
                heading("Notebooks").padding(.top, Spacing.xl)
                covers(columns: 5, leadsWithNew: false, width: PictureScreen.width - pane - 52)
                    .padding(.top, Spacing.m)
            }
            .padding(.leading, pane + Spacing.s + Spacing.l)
            .padding(.trailing, Spacing.l)
        }
    }

    private var inspector: some View {
        let panel: CGFloat = 296
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                openTabs
                VStack(alignment: .leading, spacing: 0) {
                    bar(leading: true, sections: true).padding(.top, Spacing.s)
                    title.padding(.top, Spacing.m)
                    covers(columns: 7, leadsWithNew: false, width: PictureScreen.width - 2 * Spacing.l, inspected: 5)
                        .padding(.top, Spacing.l)
                }
                .padding(.horizontal, Spacing.l)
            }
            inspectorPanel
                .frame(width: panel)
                .padding(.leading, PictureScreen.width - panel - Spacing.l)
                // macaron: one-off where the inspector stands in the picture, below the open tabs and the bar
                .padding(.top, 156)
        }
    }

    // MARK: The bars

    /// The system's bar: Settings at the leading end where the arrangement
    /// keeps it, the collections in the middle where they are on it, and
    /// View, Select, New and Search at the trailing end.
    private func bar(leading: Bool, sections: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            if leading { barButton(.settings) }
            Spacer(minLength: 0)
            if sections { sectionPicker }
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                glyph(.view)
                glyph(.select)
            }
            .padding(.horizontal, Spacing.s)
            .frame(height: 44)
            .glassEffect(.regular, in: Capsule())
            HStack(spacing: Spacing.xs) {
                IconView(.plus).font(Macaron.title(.footnote))
                Text("New").font(Macaron.title(.subheadline))
            }
            .foregroundStyle(theme.label(on: theme.ink).color)
            .padding(.horizontal, Spacing.l)
            .frame(height: 44)
            .glassEffect(.regular.tint(theme.ink.color), in: Capsule())
            barButton(.search)
        }
        .frame(height: 44)
    }

    private func barButton(_ symbol: Icon) -> some View {
        glyph(symbol).glassEffect(.regular, in: Circle())
    }

    private func glyph(_ symbol: Icon) -> some View {
        IconView(symbol)
            // macaron: one-off the system's bar glyph, as iPadOS sizes its own
            .font(.system(size: 19, weight: .regular))
            .foregroundStyle(theme.text.color)
            .frame(width: 44, height: 44)
    }

    /// Documents, Favorites and Trash, on the system's segmented control.
    private var sectionPicker: some View {
        HStack(spacing: 0) {
            ForEach(Array(["Documents", "Favorites", "Trash"].enumerated()), id: \.offset) { index, name in
                Text(name)
                    .font(index == 0 ? Macaron.title(.subheadline) : Macaron.body(.subheadline))
                    .foregroundStyle(theme.text.color)
                    .padding(.horizontal, Spacing.m)
                    .frame(minWidth: 84)
                    .frame(height: 36)
                    .background {
                        if index == 0 { Capsule().fill(theme.segment.color) }
                    }
            }
        }
        .padding(Spacing.xs)
        .glassEffect(.regular, in: Capsule())
    }

    /// The notebooks open, along the top of the window, Home's chip held.
    private var openTabs: some View {
        HStack(spacing: Spacing.s) {
            FlatChip(isHeld: true, width: nil) {
                HStack(spacing: Macaron.rowGap) {
                    IconView(.home).font(Macaron.title(.subheadline))
                    Text("Home").font(Macaron.title(.subheadline))
                }
                .padding(.horizontal, Spacing.s)
            }
            HStack(spacing: Spacing.xxs) {
                ForEach(PictureScreen.notebooks.prefix(2), id: \.self) { name in
                    HStack(spacing: Spacing.xxs) {
                        Text(name).font(Macaron.title(.footnote))
                        IconView(.close)
                            .font(Macaron.title(.caption))
                            .foregroundStyle(theme.muted.color)
                            .frame(width: 24)
                    }
                    .foregroundStyle(theme.muted.color)
                    .padding(.leading, Spacing.m)
                    .padding(.trailing, Spacing.xs)
                    .frame(height: Macaron.chip - 4)
                }
            }
            .padding(Spacing.xxs)
            .background(theme.segment.color, in: RoundedRectangle(cornerRadius: Macaron.chipRadius, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.s)
        .frame(height: 52)
        .padding(.top, PictureScreen.statusBar)
        .background {
            theme.chrome.color
                .overlay(alignment: .bottom) { Rectangle().fill(theme.hairline).frame(height: Macaron.line) }
        }
    }

    // MARK: The listing

    private var title: some View {
        // As `LibraryView.titleRow` draws the place's name.
        Text("Documents")
            .font(Macaron.title(.title))
            .tracking(-0.5)
            .foregroundStyle(theme.text.color)
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(Macaron.title(.caption))
            .foregroundStyle(theme.muted.color)
    }

    /// A row of covers, as the grid draws them: the cap with the first page
    /// on it, the star, the name and the date.
    private func covers(columns: Int, leadsWithNew: Bool, width: CGFloat, inspected: Int? = nil) -> some View {
        let gap: CGFloat = 16
        let cell = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return HStack(alignment: .top, spacing: gap) {
            ForEach(0 ..< columns, id: \.self) { column in
                Group {
                    if leadsWithNew && column == 0 {
                        NewNotebookTile(setup: nil, isEnabled: true)
                    } else {
                        cover(Self.names[(column - (leadsWithNew ? 1 : 0)) % Self.names.count], seed: column, isInspected: column == inspected)
                    }
                }
                .frame(width: cell)
            }
        }
        // At the covers' own height, running off the stage's foot rather
        // than shrinking to what is left of it.
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cover(_ name: String, seed: Int, isInspected: Bool) -> some View {
        // From the cover's leading edge, as Home's covers read.
        VStack(alignment: .leading, spacing: Spacing.xs) {
            LibraryCap(fill: theme.paper, isSunk: isInspected, isCovered: true) {
                Color.clear
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay(alignment: .topLeading) {
                        // The first page, shrunk to the cover, as a cover is.
                        PicturePage(pages: pages, seed: seed + 7, lines: 4 + seed % 3)
                            .frame(width: 612, height: 792)
                            .scaleEffect(0.3, anchor: .topLeading)
                    }
                    .clipped()
            }
            .overlay(alignment: .topTrailing) { star.padding(Spacing.s) }
            .padding(.bottom, Spacing.xs)
            Text(name)
                .font(Macaron.title(.subheadline))
                .foregroundStyle(theme.text.color)
                .lineLimit(1)
            Text(LibraryStyle.dates.listed(Self.date))
                .font(Macaron.body(.caption).monospacedDigit())
                .foregroundStyle(theme.muted.color)
                .lineLimit(1)
        }
    }

    private var star: some View {
        IconView(.favorite)
            .font(Macaron.title(.caption))
            .foregroundStyle(theme.text.color)
            .frame(width: 28, height: 28)
            .background(theme.chrome.color, in: Circle())
            .overlay { Circle().strokeBorder(theme.hairline, lineWidth: Macaron.line) }
    }

    /// A notebook changed lately, as `LibraryRecentCard` draws one.
    private func recentCard(_ index: Int) -> some View {
        LibraryCap(fill: theme.chrome) {
            VStack(alignment: .leading, spacing: Spacing.s) {
                PicturePage(pages: pages, seed: index + 11, lines: 3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous))
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(Self.names[index])
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                    Text(LibraryStyle.dates.listed(Self.date))
                        .font(Macaron.body(.caption).monospacedDigit())
                        .foregroundStyle(theme.muted.color)
                        .lineLimit(1)
                }
                .padding(.horizontal, Spacing.xxs)
            }
            .padding(Spacing.s)
        }
        .frame(width: 196)
    }

    // MARK: The panes

    /// The system's sidebar, on its glass: Settings at the leading end of
    /// its bar and the sidebar's button at the trailing one, with no title
    /// between, the collections with their counts, and the folders, each in
    /// its symbol and colour.
    private var sidebarPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.xl) {
                // macaron: one-off the system sidebar's bar glyph
                IconView(.settings).font(.system(size: 19))
                Spacer(minLength: 0)
                // macaron: one-off the system sidebar's bar glyph
                IconView(.pages).font(.system(size: 19))
            }
            .foregroundStyle(theme.text.color)
            .frame(height: 44)
            .padding(.horizontal, Spacing.s)
            .padding(.bottom, Spacing.s)
            paneRow(.folder, "Documents", count: 7, isChosen: true)
            paneRow(.favorite, "Favorites", count: 1)
            paneRow(.trash, "Trash", count: 0)
            Text("Folders")
                // macaron: one-off the system sidebar's section heading
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(theme.muted.color)
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.s)
            ForEach(Self.folders, id: \.name) { folder in
                paneRow(folder.decoration.symbol.icon, folder.name, count: folder.count, tint: folder.decoration.color)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.s)
        .padding(.top, Spacing.s)
        .glassEffect(.regular.tint(theme.glassTint), in: RoundedRectangle(cornerRadius: MacaronRadius.popover, style: .continuous))
    }

    /// The folders the sidebar picture lists.
    private static let folders: [(name: String, decoration: FolderDecoration, count: Int)] = [
        ("Classes", FolderDecoration(color: .green, symbol: .school), 4),
        ("Reading", FolderDecoration(color: .orange, symbol: .book), 2),
        ("Personal", FolderDecoration(color: .red, symbol: .heart), 1),
    ]

    private func paneRow(
        _ symbol: Icon,
        _ name: String,
        count: Int? = nil,
        tint: FolderColor? = nil,
        isChosen: Bool = false
    ) -> some View {
        HStack(spacing: Spacing.l) {
            IconView(symbol)
                // macaron: one-off the system sidebar's row glyph
                .font(.system(size: 19))
                .foregroundStyle(theme.text.color)
                .environment(\.iconMarker, tint.map(IconMarker.folder) ?? .accent)
                .frame(width: 28)
            Text(name).font(Macaron.body(.body))
            Spacer(minLength: 0)
            if let count {
                Text(verbatim: "\(count)").font(Macaron.body(.body).monospacedDigit()).foregroundStyle(theme.muted.color)
            }
        }
        .foregroundStyle(theme.text.color)
        .padding(.horizontal, Spacing.l)
        .frame(height: 50)
        .background {
            if isChosen { Capsule().fill(theme.segment.color) }
        }
    }

    /// A notebook's details over the grid, as the inspector shows them: its
    /// first page, its name and star, and what the library knows of it in a
    /// tray.
    private var inspectorPanel: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Color.clear
                .frame(width: 172, height: 224)
                .overlay(alignment: .topLeading) {
                    PicturePage(pages: pages, seed: 12, lines: 6)
                        .frame(width: 612, height: 792)
                        .scaleEffect(172 / 612, anchor: .topLeading)
                }
                .clipShape(RoundedRectangle(cornerRadius: MacaronRadius.tile, style: .continuous))
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) {
                    IconView(.close)
                        .font(Macaron.title(.subheadline))
                        .foregroundStyle(theme.text.color)
                        .frame(width: 40, height: 40)
                        .glassEffect(.regular, in: Circle())
                }
            HStack {
                Text(PictureScreen.notebooks[1]).font(Macaron.title(.title2)).foregroundStyle(theme.text.color)
                Spacer(minLength: 0)
                star
            }
            SettingsTray {
                VStack(spacing: 0) {
                    detailRow("Modified", LibraryStyle.dates.exact(Self.date))
                    Rectangle().fill(theme.hairline).frame(height: Macaron.line)
                    detailRow("Folder", "Documents")
                }
            }
        }
        .padding(MacaronRadius.panel - MacaronRadius.tray)
        .frame(height: 440, alignment: .top)
        .frostedGlass(in: RoundedRectangle(cornerRadius: MacaronRadius.panel, style: .continuous))
    }

    private func detailRow(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name).foregroundStyle(theme.muted.color)
            Spacer(minLength: Spacing.s)
            Text(value).foregroundStyle(theme.text.color).monospacedDigit()
        }
        .font(Macaron.body(.subheadline))
        .lineLimit(1)
        .padding(.horizontal, Spacing.l)
        .frame(height: 44)
    }
}
