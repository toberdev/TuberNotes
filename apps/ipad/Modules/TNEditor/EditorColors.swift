import Foundation
import TNModel
import TNNotebook

/// The colors of what is on the page, and how one reads on its paper.
extension EditorViewModel {
    /// The most colors a palette made from a page has.
    private static let mostPageColors = 8

    /// The colors of the ink, the shapes and the arrows on the page being read,
    /// the one there is most of first. A highlight laid for one of the person's
    /// colors, or for another on the page, is that color again.
    package var pageColors: [ToolColor] {
        guard let content = notebook.state(of: currentPageID)?.content else { return [] }
        var counts: [RGBA8: Int] = [:], order: [RGBA8] = [], highlights: [RGBA8: Int] = [:], laid: [RGBA8] = []
        func count(_ color: RGBA8) {
            if counts[color] == nil { order.append(color) }
            counts[color, default: 0] += 1
        }
        for stroke in content.ink.strokes {
            guard stroke.pen.kind.isHighlighter else { count(stroke.pen.color); continue }
            if highlights[stroke.pen.color] == nil { laid.append(stroke.pen.color) }
            highlights[stroke.pen.color, default: 0] += 1
        }
        for layer in content.layers {
            if let shape = layer.shape {
                count(shape.border)
                // White is no color, as paper is none.
                if let fill = shape.fill, fill != .white { count(fill) }
            }
            if let arrow = layer.arrow { count(arrow.color) }
        }
        let known = order.map(ToolColor.init(rgba:)) + (colors.toolbar + colors.palettes.flatMap(\.colors)).map(\.color)
        for color in laid {
            let from = known.first { colors.highlight(of: $0).rgba == color }?.rgba ?? color
            if counts[from] == nil { order.append(from) }
            counts[from, default: 0] += highlights[color]!
        }
        // Steady, so two used alike stay as they were met.
        return order.enumerated().sorted { (counts[$0.element]!, $1.offset) > (counts[$1.element]!, $0.offset) }
            .prefix(Self.mostPageColors).map { ToolColor(rgba: $0.element) }
    }

    /// A color that is hard to read on a page, and the same hue where it is not.
    package struct HardToRead: Equatable, Sendable {
        package let better: ToolColor
        /// Whether that is darker, as light paper asks, or lighter.
        package let isDarker: Bool
    }

    private static let leastContrast = 3.0
    private static let readableContrast = 4.5

    /// What to say of a color to write or type with, on the paper of the page
    /// being read: nil when it reads. Both are compared as the page draws them.
    package func hardToRead(_ color: ToolColor) -> HardToRead? {
        let page = pageAppearance, paper = pageFill
        let shown = page.draws(color.rgba)
        guard Theme.contrast(shown, paper) < Self.leastContrast else { return nil }
        let better = InkEngine.legible(shown, on: paper, least: Self.readableContrast)
        return HardToRead(better: ToolColor(rgba: page.keeps(better)), isDarker: Theme.luminance(better) < Theme.luminance(shown))
    }

    /// The paper of the page being read, as it is drawn; white under a photo or
    /// a PDF.
    package var pageFill: RGBA8 {
        guard navigatorPages.indices.contains(currentPageIndex) else { return appearance.paper }
        return appearance.fill(navigatorPages[currentPageIndex].paper.ground)
    }
}
