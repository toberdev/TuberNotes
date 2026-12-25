import SwiftUI
import TNModel

// The part of the kit the app's widgets draw with too (`MacaronKit.swift` has
// the rest): its colors, spaces, corners and type.

extension RGBA8 {
    var color: Color {
        Color(
            .sRGB,
            red: Double(red) / 255,
            green: Double(green) / 255,
            blue: Double(blue) / 255,
            opacity: Double(alpha) / 255
        )
    }
}

private struct MacaronThemeKey: EnvironmentKey {
    static let defaultValue = Theme.slate
}

extension EnvironmentValues {
    /// The theme every piece of chrome draws itself from.
    var macaron: Theme {
        get { self[MacaronThemeKey.self] }
        set { self[MacaronThemeKey.self] = newValue }
    }
}

/// The one scale every space between things comes from: 2, 4, 8, 12, 16,
/// 24, 32, 48, 64 (`Docs/Design/Feel.md`, *Hierarchy and spacing*).
/// Neighbouring steps sit at least a quarter apart, so two spaces either
/// look the same or plainly differ, and the space round a group can be twice
/// the space inside it. A padding, a stack's spacing or a gap names one of
/// these, or derives one from them and the kit's sizes; a view never writes
/// the number.
///
/// Not `Space`: that is the library's store (`TNFormat`), and the word the
/// contract uses for it.
///
/// The one exception is an inset that keeps two corners concentric, which
/// is whatever the radii make it: `MacaronRadius.sheetInset` is 20, so a
/// control's 8 and the sheet's 28 run parallel.
enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 48
    static let xxxxl: CGFloat = 64

    /// Every step, smallest first.
    static let scale: [CGFloat] = [xxs, xs, s, m, l, xl, xxl, xxxl, xxxxl]
}

/// The type the chrome is set in. `MacaronKit.swift` has what the app measures
/// itself by.
enum Macaron {
    /// Medium for titles, labels and buttons, regular for everything read
    /// rather than pressed. The system's own face, not a rounded one, in
    /// one of Apple's text styles, so it grows with Larger Text.
    static func title(_ size: TypeScale) -> Font { .system(size.style, weight: .medium) }
    static func body(_ size: TypeScale) -> Font { .system(size.style, weight: .regular) }
}

/// Every corner the app draws, named by what it rounds, and the rule that
/// makes them agree: corners are concentric. A shape inside another, `inset`
/// in from its edge, takes the outer radius less the inset, so the two curves
/// run parallel (`Docs/Design/Feel.md`, *Shape and size*). This is the one
/// place a corner's number is written; a view names one of these, or derives
/// one from them with `inside(_:by:)` or `around(_:by:)`.
///
/// The set, outside in: the system's popover and the kit's sheet; a pane of
/// glass and Slate's tray; a group inside a popover and the card inside a
/// tray; a control; a tile. A capsule's corner is half its short side, and
/// whatever sits inside a capsule is a capsule or a circle concentric with it.
enum MacaronRadius {
    /// A popover's corner: the system's on iPadOS 26, which the app cannot
    /// set, measured on 26.2. What is laid inside one is concentric with it.
    static let popover: CGFloat = 26
    /// A sheet's corner, which every sheet the app presents sets, so a control 20 in from the sheet's edge is concentric with
    /// it: a control's 8 and the 20 between them.
    static let sheet: CGFloat = control + sheetInset
    /// From a sheet's edge to what is laid in it. Off the spacing scale on
    /// purpose: it is what makes a control's corner concentric with the
    /// sheet's, and `Spacing` names it as its one exception.
    static let sheetInset: CGFloat = 20
    /// A pane of glass over the page: a glass panel, a card of glass. The
    /// capsule's own 20, so a 32 control 4 in from its edge is concentric
    /// with it, as it is in a capsule of 40.
    static let panel: CGFloat = 20
    /// Slate's tray, the recessed gray that holds grouped content, and the
    /// white card it holds, `trayInset` in from its edge: 12 and 8.
    static let tray: CGFloat = 12
    static let trayInset = Spacing.xs
    static let card: CGFloat = tray - trayInset
    /// A group inside a popover, such as a pen menu's sliders or its stroke
    /// preview, `groupInset` in from the popover's edge.
    static let group: CGFloat = popover - groupInset
    static let groupInset = Spacing.m
    /// A button, a field or a chip on a flat surface, away from any corner it
    /// would have to follow: Slate's 8.
    static let control: CGFloat = 8
    /// A small tile: a row in a panel, a slider's thumb, a recent card's
    /// picture of a page.
    static let tile: CGFloat = 6

    /// A shape `inset` inside one whose corner is `outer`.
    static func inside(_ outer: CGFloat, by inset: CGFloat) -> CGFloat { max(0, outer - inset) }
    /// A shape that stands `inset` round one whose corner is `inner`, such
    /// as a focus ring or a track round its segments.
    static func around(_ inner: CGFloat, by inset: CGFloat) -> CGFloat { inner + inset }
    /// A capsule's corner: half its short side.
    static func capsule(_ shortSide: CGFloat) -> CGFloat { shortSide / 2 }
}

/// Every size the chrome sets a word at, smallest first: Apple's text
/// styles (`Docs/Design/Feel.md`, *What stays ours*), so Larger Text reaches
/// the chrome as it reaches the system's own parts. A size is one of these
/// in either face; a size between two of them is a size nobody chose. The
/// points are each style's at the default text size.
///
/// The roles, from Feel.md: a place's title is `title` medium; a section's
/// label `footnote` medium, muted; a row `body`; a detail or a footer
/// `footnote`, muted; a count `caption` medium in figures that do not jump.
/// `subheadline` is the controls' words: a button's, a field's, a name
/// under a cover. It took the 14 points most of the app was set in, two
/// styles above the 12 of the dates and details under those names, so the
/// two still read as two levels; at 13 they would have been one step apart.
enum TypeScale: CaseIterable {
    case caption2, caption, footnote, subheadline, body, title2, title

    var style: Font.TextStyle {
        switch self {
        case .caption2: .caption2
        case .caption: .caption
        case .footnote: .footnote
        case .subheadline: .subheadline
        case .body: .body
        case .title2: .title2
        case .title: .title
        }
    }

    /// The style's size at the default text size.
    var points: CGFloat {
        switch self {
        case .caption2: 11
        case .caption: 12
        case .footnote: 13
        case .subheadline: 15
        case .body: 17
        case .title2: 22
        case .title: 28
        }
    }
}

extension Theme {
    /// Words: titles, names, what is chosen.
    var text: RGBA8 { ink }
    /// Secondary words: labels, dates, hints, what is not chosen. The ink
    /// 30% of the way to the chrome, or less in a theme where 30% would
    /// put them under 4.5:1 on a surface words sit on
    /// (`Docs/Design/Feel.md`, *Color and depth*): Lime's and Meadow's inks
    /// are light enough that their muted words come out nearly the ink.
    var muted: RGBA8 { Theme.mix(ink, toward: chrome, mutedMix) }
    /// Tertiary words: placeholders and controls that cannot act, and
    /// nothing a person needs to read, since it falls under 4.5:1 in every
    /// theme. A mark that only says a row leads on, a chevron at a row's
    /// end, may take it, as iPadOS's rows do.
    var faint: RGBA8 { Theme.mix(ink, toward: chrome, 0.48) }
    /// The ring round a card, a button or a field: the ink, faded.
    var edge: Color { ink.color.opacity(invertsMix ? 0.15 : 0.18) }
    /// Dividers between rows, and the quiet ring round something floating.
    var hairline: Color { ink.color.opacity(invertsMix ? 0.08 : 0.10) }
    /// A pressed or chosen control, and a row that is current.
    var hover: RGBA8 { keepingTheGround(Theme.mix(chrome, toward: ink, 0.065)) }
    /// The recessed track a run of controls sits in, and a held tool.
    var segment: RGBA8 {
        keepingTheGround(invertsMix ? Theme.mix(chrome, toward: ink, 0.12) : Theme.mix(chrome, toward: ink, 0.09))
    }
    /// The panel a page's content sits on, one step off the chrome.
    var panel: RGBA8 {
        keepingTheGround(invertsMix ? Theme.mix(chrome, toward: ground, 0.5) : Theme.mix(chrome, toward: ink, 0.02))
    }

    /// The red that says something is being recorded, and stops it.
    var recording: RGBA8 {
        invertsMix ? RGBA8(red: 0xFF, green: 0x5C, blue: 0x50, alpha: 0xFF) : RGBA8(red: 0xD7, green: 0x2C, blue: 0x20, alpha: 0xFF)
    }

    /// Every surface words are set on, for the contrast `muted` keeps.
    var wordSurfaces: [RGBA8] { [chrome, panel, hover, segment, ground] }

    /// How far toward the chrome `muted` goes: 30%, or as far short of it
    /// as keeps 4.5:1 on every surface words sit on. Found by halving, to
    /// within a hundredth.
    private var mutedMix: Double {
        let surfaces = wordSurfaces
        func reads(_ amount: Double) -> Bool {
            let words = Theme.mix(ink, toward: chrome, amount)
            return surfaces.allSatisfy { Theme.contrast(words, $0) >= Theme.wordContrast }
        }
        if reads(0.30) { return 0.30 }
        var (low, high) = (0.0, 0.30)
        while high - low > 0.01 {
            let middle = (low + high) / 2
            if reads(middle) { low = middle } else { high = middle }
        }
        return low
    }

    /// The contrast words keep with what they sit on.
    static let wordContrast = 4.5

    /// A gray mixed from the chrome, given the ground's temperature where the
    /// chrome has none of its own (`Docs/Design/Feel.md`: every gray keeps
    /// the ground's temperature). Mixing a white chrome toward a near-black
    /// ink lands on a neutral gray, which on Slate's cool ground reads warm:
    /// its segment came out #EBEBEB on #F3F4F6. So the gray takes the part
    /// of the ground's tint (how far the ground sits off a gray of its own
    /// lightness) that the chrome's tint does not already carry. A chrome
    /// tinted as the ground is, as every dark theme's is, takes nothing.
    private func keepingTheGround(_ gray: RGBA8) -> RGBA8 {
        let ground = Self.tint(of: self.ground)
        let chrome = Self.tint(of: self.chrome)
        let groundSquared = ground.0 * ground.0 + ground.1 * ground.1 + ground.2 * ground.2
        guard groundSquared > 0 else { return gray }
        let carried = (chrome.0 * ground.0 + chrome.1 * ground.1 + chrome.2 * ground.2) / groundSquared
        let lacking = 1 - min(1, max(0, carried))
        func channel(_ value: UInt8, _ tint: Double) -> UInt8 {
            UInt8(min(255, max(0, (Double(value) + lacking * tint).rounded())))
        }
        return RGBA8(
            red: channel(gray.red, ground.0),
            green: channel(gray.green, ground.1),
            blue: channel(gray.blue, ground.2),
            alpha: gray.alpha
        )
    }

    /// How far a colour sits off the gray of its own lightness, channel by
    /// channel, lightness weighed as the eye weighs it (Rec. 709).
    private static func tint(of colour: RGBA8) -> (Double, Double, Double) {
        let (r, g, b) = (Double(colour.red), Double(colour.green), Double(colour.blue))
        let lightness = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return (r - lightness, g - lightness, b - lightness)
    }

    /// The word on a fill: the ink where the ink reads, and otherwise
    /// whichever of the paper and the chrome reads best.
    func label(on fill: RGBA8) -> RGBA8 {
        if Theme.contrast(fill, ink) >= Theme.wordContrast { return ink }
        return [ink, paper, chrome].max { Theme.contrast(fill, $0) < Theme.contrast(fill, $1) } ?? ink
    }
}
