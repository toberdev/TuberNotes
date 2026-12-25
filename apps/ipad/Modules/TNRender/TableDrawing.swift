import CoreGraphics
import Foundation
import TNModel

/// A table's paper, its colors, its lines and what is typed in it. What is
/// written in it is the page's ink and is drawn with that.
enum TableDrawing {
    static func draw(_ layer: Layer, appearance: PageAppearance, in context: CGContext) {
        guard let places = TablePlaces(layer) else { return }
        let table = places.table, size = table.size
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(places.toPage)
        let radius = min(TableLook.radius, size.width / 2, size.height / 2)
        let outline = CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: radius, cornerHeight: radius, transform: nil)

        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.setFillColor(Renderer.cgColor(appearance.paper))
        context.fill(CGRect(origin: .zero, size: size))
        for row in table.rows.indices {
            for column in table.columns.indices {
                guard let color = TableLook.fill(of: table, row, column, on: appearance) else { continue }
                context.setFillColor(Renderer.cgColor(color))
                context.fill(places.rect(row, column))
            }
        }
        context.restoreGState()

        context.setStrokeColor(Renderer.cgColor(TableLook.line(on: appearance)))
        context.setLineWidth(1)
        for x in places.across.dropFirst().dropLast() { context.addLines(between: [CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height)]) }
        for y in places.down.dropFirst().dropLast() { context.addLines(between: [CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)]) }
        context.addPath(outline)
        context.strokePath()

        for row in table.rows.indices where !table.rows[row].words.isEmpty {
            for column in table.columns.indices {
                guard let text = table.text(row, column) else { continue }
                context.saveGState()
                context.translateBy(x: places.across[column], y: places.down[row])
                TextTypesetting.draw(text, appearance: appearance, in: context)
                context.restoreGState()
            }
        }
    }
}
