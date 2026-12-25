/// A color as a person mixes one: its hue, how vivid it is, and how light. Each
/// runs from 0 to 1, a hue round and round, and a step along any of them looks
/// like as large a step wherever it is taken. The arithmetic is the ink
/// engine's, `tint` in `appearance.rs`.
package struct ColorTint: Hashable, Sendable {
    package var hue: Double
    /// A share of the most a color of that hue can have at that lightness.
    package var vividness: Double
    package var lightness: Double

    package init(hue: Double, vividness: Double, lightness: Double) {
        self.hue = hue
        self.vividness = vividness
        self.lightness = lightness
    }

    package init(_ color: RGBA8) { self = InkEngine.tint(of: color) }

    /// Opaque.
    package var color: RGBA8 { InkEngine.color(of: self) }
}
