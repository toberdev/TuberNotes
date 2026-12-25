import TNModel

/// A color being made: picked off the chart or a page, and moved along a hue
/// and a shade. It is exactly the color picked until a slider moves it.
package struct ColorMix: Equatable, Sendable {
    package private(set) var color: ToolColor
    private var tint: ColorTint

    /// The lightest and the darkest a slider goes, which are still not paper and
    /// not black.
    private static let shades = (light: 0.95, dark: 0.2)
    /// The hue the slider starts on, a red, so that no one color is at both of
    /// its ends for the eye.
    private static let firstHue = 0.06
    /// How vivid a gray becomes when it is given a hue, and how gray it was.
    private static let vivid = 0.85
    private static let gray = 0.12

    package init(_ color: ToolColor) {
        self.color = color
        tint = ColorTint(color.rgba)
    }

    /// Another color picked. A gray keeps the hue there was, for the slider to
    /// stay where it is.
    package mutating func pick(_ color: ToolColor) {
        let hue = tint.hue
        self.color = color
        tint = ColorTint(color.rgba)
        if tint.vividness < 0.02 { tint.hue = hue }
    }

    /// From 0 to 1 along the hue slider.
    package var hue: Double {
        get { (tint.hue - Self.firstHue + 1).truncatingRemainder(dividingBy: 1) }
        set {
            // The end is not the start again: a turn stops just short.
            tint.hue = (min(max(newValue, 0), 0.999) + Self.firstHue).truncatingRemainder(dividingBy: 1)
            if tint.vividness < Self.gray { tint.vividness = Self.vivid }
            color = ToolColor(rgba: tint.color)
        }
    }

    /// From 0, light, to 1, dark, along the shade slider.
    package var shade: Double {
        get { min(1, max(0, (Self.shades.light - tint.lightness) / (Self.shades.light - Self.shades.dark))) }
        set {
            tint.lightness = Self.shades.light - min(max(newValue, 0), 1) * (Self.shades.light - Self.shades.dark)
            color = ToolColor(rgba: tint.color)
        }
    }

    /// The colors along each slider, for its track.
    package static let hues: [ToolColor] = (0...18).map { ToolColor(rgba: ColorTint(hue: (Double($0) / 18 + firstHue).truncatingRemainder(dividingBy: 1), vividness: vivid, lightness: 0.65).color) }

    package var shadesOfIt: [ToolColor] {
        (0...8).map { step in
            var mix = self
            mix.shade = Double(step) / 8
            return mix.color
        }
    }
}

/// The colors the maker offers to start from: grays, then the hues in order,
/// each from light to dark.
package enum ColorChart {
    package static let hues: [[ToolColor]] = [
        [0xC9CD_D3FF, 0x9298_A1FF, 0x6064_6CFF, 0x3A3E_45FF, 0x1414_14FF],
        [0xF7A8_ABFF, 0xEC6A_70FF, 0xCE2C_31FF, 0xA01F_26FF, 0x6E15_1BFF],
        [0xF8C0_8FFF, 0xEE95_47FF, 0xC96A_1BFF, 0x9C4E_10FF, 0x6B34_0AFF],
        [0xF5DC_85FF, 0xE8BE_3CFF, 0xB98A_0BFF, 0x8A65_08FF, 0x5C43_05FF],
        [0x9ADD_B9FF, 0x4FBB_8AFF, 0x1F9A_73FF, 0x136F_53FF, 0x0C4A_37FF],
        [0x93DA_E3FF, 0x45B6_C6FF, 0x1287_9AFF, 0x0C62_71FF, 0x0741_4BFF],
        [0x9CC8_F0FF, 0x5A9E_DDFF, 0x1D6F_B8FF, 0x154F_86FF, 0x0E35_59FF],
        [0xC9B5_F5FF, 0xA384_E8FF, 0x7A4F_D6FF, 0x5833_A6FF, 0x3A20_6FFF],
        [0xF5AE_CFFF, 0xE673_A6FF, 0xC93A_7CFF, 0x9727_5AFF, 0x6519_3CFF],
    ].map { $0.map { ToolColor(rgba: RGBA8(rgba: $0)) } }

    /// What each is called, for VoiceOver.
    package static let hueNames = ["Gray", "Red", "Orange", "Yellow", "Green", "Teal", "Blue", "Purple", "Pink"]
    package static let shadeNames = ["lightest", "light", "medium", "dark", "darkest"]
}
