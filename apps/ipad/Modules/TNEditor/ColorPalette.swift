import Foundation
import TNModel

/// A color in a palette or on the toolbar.
package struct PaletteColor: Hashable, Sendable, Codable {
    /// Its day color, which every tool draws from.
    package var color: ToolColor
    /// What the highlighter lays for it, when a person has set that; nil,
    /// written as no key, is the one worked out for it (`InkEngine.highlight`).
    package var highlight: ToolColor?

    package init(_ color: ToolColor, highlight: ToolColor? = nil) {
        self.color = color
        self.highlight = highlight
    }
}

/// A person's colors under a name: any number of them, each once, in order.
package struct ColorPalette: Identifiable, Equatable, Sendable, Codable {
    package let id: UUID
    package var name: String
    package var colors: [PaletteColor]

    package init(id: UUID = UUID(), name: String, colors: [PaletteColor] = []) {
        self.id = id
        self.name = name
        self.colors = colors
    }

    package func holds(_ color: ToolColor) -> Bool { colors.contains { $0.color == color } }
}

/// The palettes and the toolbar's colors as one value, for the store. What is
/// absent, written as no key, nobody has changed, and is read as its seed.
package struct ColorRecord: Equatable, Sendable, Codable {
    package var palettes: [ColorPalette]?
    package var toolbar: [PaletteColor]?

    package init(palettes: [ColorPalette]? = nil, toolbar: [PaletteColor]? = nil) {
        self.palettes = palettes
        self.toolbar = toolbar
    }

    /// Whether it is one a build could have written: nothing twice, and no
    /// more on the toolbar than it has room for.
    package var isValid: Bool {
        func once(_ colors: [PaletteColor]) -> Bool { Set(colors.map(\.color)).count == colors.count }
        let palettes = palettes ?? [], toolbar = toolbar ?? []
        return Set(palettes.map(\.id)).count == palettes.count && palettes.allSatisfy { once($0.colors) }
            && once(toolbar) && toolbar.count <= ColorBook.mostOnToolbar
    }
}

// MARK: - The colors a new app has

extension ColorPalette {
    /// The one palette a new app has, in every theme. The same identity each
    /// time it is read, since it is read and not written.
    package static let everyday = ColorPalette(
        id: UUID(uuid: (0xE5, 0xE1, 0xDA, 0x7C, 0x01, 0x05, 0x4C, 0x0E, 0x9A, 0x11, 0x5E, 0xED, 0x00, 0x00, 0x00, 0x01)),
        name: "Everyday", colors: named.map { PaletteColor(ToolColor(rgba: $0.color)) }
    )

    /// Its colors and what each is called.
    package static let named: [NamedColor] = [
        ("Black", 0x2527_24FF), ("Blue black", 0x0D31_4BFF), ("Blue", 0x162F_57FF), ("Cobalt blue", 0x2F5B_A2FF), ("Pale blue", 0x2493_C0FF),
        ("Light blue", 0x6ACF_EBFF), ("Blue green", 0x60D3_DAFF), ("Viridian green", 0x047D_54FF), ("Green", 0x0190_5AFF), ("Light green", 0x99C9_35FF),
        ("Yellow", 0xF4BC_5BFF), ("Orange", 0xED7E_5CFF), ("Red orange", 0xE96B_3BFF), ("Red", 0xF647_4EFF), ("Purple", 0xE942_CEFF),
        ("Magenta pink", 0xE93D_A1FF), ("Pink", 0xF159_88FF), ("Light pink", 0xF581_C8FF), ("Gray", 0xB0AE_AFFF), ("Brown", 0x301F_15FF),
    ].map { NamedColor(name: $0.0, color: RGBA8(rgba: $0.1)) }

    /// What of it is on the toolbar.
    package static let onToolbar = [ToolColor.black, .cobaltBlue, .red, .green].map { PaletteColor($0) }
}

extension ToolColor {
    package static let black = everyday("Black")
    package static let cobaltBlue = everyday("Cobalt blue")
    package static let red = everyday("Red")
    package static let green = everyday("Green")
    package static let yellow = everyday("Yellow")

    private static func everyday(_ name: String) -> ToolColor { ToolColor(rgba: ColorPalette.named.first { $0.name == name }!.color) }

    /// What a color of Everyday is called, wherever it has been put.
    package var name: String? { ColorPalette.named.first { $0.color == rgba }?.name }
}

// MARK: - What a build before the palettes kept

extension ColorRecord {
    /// The highlighter's swatches in a build before the palettes, the same in
    /// every theme, until one was changed.
    private static let oldHighlighterRow = [0xF2C2_00FF, 0x7ACC_52FF, 0xFF7A_AEFF, 0x5AB4_F0FF].map { ToolColor(rgba: RGBA8(rgba: $0)) }

    /// The colors a person chose in a build before the palettes, or nil when
    /// they chose none: the pen's swatches of `choice`, the theme in hand, are
    /// the toolbar; every other run of swatches they changed is a palette; and
    /// the colors last written with that are in none of those are one more.
    package static func carried(from tools: ToolPaletteRecord, choice: ThemeChoice) -> ColorRecord? {
        func theme(_ choice: ThemeChoice) -> (name: String, theme: Theme)? {
            switch choice {
            case .system: ("Slate", .slate)
            case .preset(let id): Theme.preset(id).map { ($0.name, $0.theme) }
            }
        }
        func distinct(_ colors: [ToolColor]) -> [PaletteColor] {
            var seen: Set<ToolColor> = []
            return colors.filter { seen.insert($0).inserted }.map { PaletteColor($0) }
        }
        var toolbar: [PaletteColor]?
        var made: [ColorPalette] = []
        func add(_ name: String, _ colors: [PaletteColor]) {
            made.append(ColorPalette(name: ColorBook.free(name, among: made.map(\.name)), colors: colors))
        }
        let runs = tools.swatches.compactMap { key, run -> (key: SwatchKey, name: String, colors: [PaletteColor])? in
            let known = theme(key.choice)
            let seed = key.run == .highlighter ? oldHighlighterRow : known?.theme.palette.prefix(4).map(ToolColor.init(rgba:))
            guard run != seed else { return nil }
            return (key, known?.name ?? "Theme", distinct(run))
        }.sorted { ($0.key.choice == choice ? 0 : 1, $0.key.run.rawValue, $0.name) < ($1.key.choice == choice ? 0 : 1, $1.key.run.rawValue, $1.name) }
        for run in runs {
            switch (run.key.run, run.key.choice == choice) {
            case (.pen, true):
                toolbar = Array(run.colors.prefix(ColorBook.mostOnToolbar))
                if run.colors.count > ColorBook.mostOnToolbar { add("Toolbar", run.colors) }
            case (.pen, false): add(run.name, run.colors)
            case (.highlighter, true): add("Highlighter", run.colors)
            case (.highlighter, false): add("\(run.name) highlighter", run.colors)
            }
        }
        let kept = Set(((toolbar ?? []) + (made + [.everyday]).flatMap(\.colors)).map(\.color))
        let recents = distinct(tools.recentColors.filter { !kept.contains($0) })
        if !recents.isEmpty { add("Recent", recents) }
        guard toolbar != nil || !made.isEmpty else { return nil }
        return ColorRecord(palettes: made.isEmpty ? nil : [.everyday] + made, toolbar: toolbar)
    }
}
