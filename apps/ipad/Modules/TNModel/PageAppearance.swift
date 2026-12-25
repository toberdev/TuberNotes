import Foundation
import TNCore

/// How a page is drawn: on white paper with every colour as it is kept, or
/// on the night paper with every colour as its night twin.
///
/// Nothing a notebook keeps depends on it. A stroke, a typed run and a rule
/// keep their day colours; the appearance is how the page draws them, so a
/// change of appearance re-encodes nothing and writes nothing (the
/// Contract's *A stroke is kept once and drawn two ways*). The mapping
/// itself is the ink engine's, reached through `InkEngine`; this type only
/// says which way a page is drawn and asks it.
package enum PageAppearance: String, Codable, Sendable, Hashable, CaseIterable {
    case light
    case dark

    package var isDark: Bool { self == .dark }

    /// The paper: white, or the night paper, in every theme.
    package var paper: RGBA8 { InkEngine.paper(dark: isDark) }

    /// A pen's stroke on this page: its colour as kept, its twin on a dark
    /// page, and a highlighter's colour as kept on either.
    package func draws(_ pen: Pen) -> RGBA8 {
        InkEngine.drawnColor(of: pen, dark: isDark)
    }

    /// Any other colour drawn on the page: typed text, a rule, a link.
    package func draws(_ color: RGBA8) -> RGBA8 {
        isDark ? InkEngine.nightTwin(color) : color
    }

    /// What a shape is filled with on this page.
    package func draws(fill color: RGBA8) -> RGBA8 {
        guard isDark, let at = ShapeLayer.fills.firstIndex(where: { $0.color == color }) else { return draws(color) }
        return ShapeLayer.nightFills[at]
    }

    /// A color picked as this page shows it, as it is kept. The twin is its own
    /// inverse, so this is `draws` again.
    package func keeps(_ shown: RGBA8) -> RGBA8 { draws(shown) }

    /// The appearance one page is drawn in: this one, unless its ground says
    /// which. A photo or a PDF page is never recoloured, and what is written
    /// on it is read against it, so the page, its ink and its text are drawn
    /// light whatever the notebook's appearance; dark paper is dark whatever
    /// it is, so ink kept black reads on it. A color a person mixed is the
    /// same in either, and is a dark page when white reads better on it than
    /// black does.
    package func page(_ ground: PageGround) -> PageAppearance {
        switch ground {
        case .picture: .light
        case .color(.dark): .dark
        case .color(.custom(let color)): Theme.contrast(color, .white) > Theme.contrast(color, .black) ? .dark : .light
        case .color: self
        }
    }

    package func page(_ paper: Paper) -> PageAppearance { page(paper.ground) }

    /// What the page is filled with before anything is drawn on it: its
    /// paper's color, by day or by night. A picture covers it.
    package func fill(_ ground: PageGround) -> RGBA8 {
        let page = page(ground)
        guard case .color(let color) = ground else { return page.paper }
        return switch (color, page) {
        case (.white, _), (.dark, _): page.paper
        case (.custom(let color), _): color
        case (.yellow, .light): RGBA8(red: 0xFF, green: 0xF8, blue: 0xDC, alpha: 0xFF)
        case (.yellow, .dark): RGBA8(red: 0x27, green: 0x23, blue: 0x15, alpha: 0xFF)
        case (.green, .light): RGBA8(red: 0xEC, green: 0xF7, blue: 0xEC, alpha: 0xFF)
        case (.green, .dark): RGBA8(red: 0x16, green: 0x24, blue: 0x1C, alpha: 0xFF)
        case (.blue, .light): RGBA8(red: 0xEA, green: 0xF3, blue: 0xFE, alpha: 0xFF)
        case (.blue, .dark): RGBA8(red: 0x15, green: 0x21, blue: 0x33, alpha: 0xFF)
        }
    }

    /// The rules, grid lines and dots of a drawn paper: the color chosen for
    /// them, as this page draws it, or the automatic one.
    package func lineColor(of template: PageTemplate) -> RGBA8 {
        rule(
            template.lineColor, or: template.pattern.automaticColor, on: .color(template.color),
            least: template.pattern == .dotted ? Self.legibleDot : Self.legible
        )
    }

    /// The marks of a board's ground, whose color nobody chooses.
    package func markColor(of pattern: DrawnPaper) -> RGBA8 { draws(pattern.automaticColor) }

    /// The rules that set a drawn paper out: a legal pad's margin, a Cornell
    /// page's areas, a planner's frames. Nobody having chosen, they are red
    /// where one runs down the page, as on a legal pad, and gray where none
    /// does.
    package func marginColor(of template: PageTemplate) -> RGBA8 {
        rule(template.marginColor, or: template.layout.side == nil ? DrawnPaper.markColor : DrawnPaper.marginColor, on: .color(template.color))
    }

    /// The least an automatic rule stands out from its ground. The presets'
    /// all do as they are, so on them it is the same color it always was.
    private static let legible = 1.8
    /// A dot's, which is there to line writing up and not to be read.
    private static let legibleDot = 1.4

    private func rule(_ chosen: RGBA8?, or automatic: RGBA8, on ground: PageGround, least: Double = legible) -> RGBA8 {
        let page = page(ground), fill = fill(ground)
        if let chosen { return page.draws(chosen) }
        let color = page.draws(automatic)
        // Toward whichever end reads on the page, a little at a time.
        for step in 0...20 {
            let moved = Theme.mix(color, toward: page.isDark ? .white : .black, Double(step) / 20)
            if Theme.contrast(moved, fill) >= least { return moved }
        }
        return page.isDark ? .white : .black
    }

    /// Which appearance a page has: the notebook's own, when it has one;
    /// otherwise the pages' setting, and a setting that matches the app is
    /// dark when the theme in hand is a dark one. The one resolution, for
    /// the editor and the library's covers alike.
    package static func resolve(notebook: PageAppearance?, setting: PagesSetting, themeIsDark: Bool) -> PageAppearance {
        if let notebook { return notebook }
        switch setting {
        case .matchApp: return themeIsDark ? .dark : .light
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// The pages' setting, one for the whole app: pages that match the app's
/// appearance, or pages that are always light or always dark. A notebook's
/// own appearance wins over it. Held by `Workspace` as a preference of its
/// own, under `tn.pages`.
package enum PagesSetting: String, Codable, Sendable, Hashable, CaseIterable {
    case matchApp
    case light
    case dark
}
