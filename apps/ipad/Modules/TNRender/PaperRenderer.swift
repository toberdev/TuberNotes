import CoreGraphics
import Foundation
import TNModel

/// Draws drawn paper into a page-space context. What is drawn is the page's
/// own (`PageTemplate`): how far apart the marks are, where they begin, what
/// is set off beside and under them, and in which colors. There is no case
/// here for any layout by name.
package enum PaperRenderer {
    package enum Metrics {
        /// A dot's radius at the standard weight.
        package static let dotRadius = DrawnPaper.dotRadius
        /// Between the two rules of a double one.
        package static let doubleGap: Double = 4
        /// A checkbox, of the space between two lines: its edge, how far it
        /// stands off the line under it, and how far off it the line begins.
        package static let box: Double = 0.5
        package static let boxRise: Double = 0.2
        package static let boxGap: Double = 0.35
    }

    /// How a picture of a page much smaller than the page draws its marks.
    /// An inch-wide page drawn true loses its half-point rules, and those it
    /// keeps run together into gray.
    package struct Reduction: Sendable, Equatable {
        /// The thinnest a rule is drawn, in page points.
        package let hairline: Double
        /// One mark drawn of this many, so narrow still reads as narrower
        /// than wide.
        package let markEvery: Int

        package init(hairline: Double, markEvery: Int) {
            self.hairline = hairline
            self.markEvery = markEvery
        }

        /// A page drawn as it is.
        package static let none = Reduction(hairline: 0, markEvery: 1)
    }

    /// A page of `template` and nothing on it: its ground, then its marks,
    /// for a picture of the paper itself. `appearance` is the notebook's.
    /// Its artwork is an asset, which `Renderer.picture(of:)` reads.
    package static func drawPage(_ template: PageTemplate, geometry: PageGeometry, appearance notebook: PageAppearance, reduced: Reduction = .none, in context: CGContext) {
        let ground = PageGround.color(template.color)
        context.setFillColor(Renderer.cgColor(notebook.fill(ground)))
        context.fill(CGRect(x: 0, y: 0, width: geometry.width, height: geometry.height))
        draw(template, geometry: geometry, appearance: notebook.page(ground), reduced: reduced, in: context)
    }

    /// The context is in page space: origin top-left, y down, one unit per
    /// page point. Only the marks: the page under them is already filled with
    /// its ground. `marks` are what this iPad shows on a planner's page, which
    /// only the screen and an export ask for.
    package static func draw(
        _ template: PageTemplate, geometry: PageGeometry, appearance: PageAppearance, reduced: Reduction = .none, marks: PlannerMarks = .none, in context: CGContext
    ) {
        if let planner = template.planner {
            PlannerDrawing.draw(
                planner, on: template, size: CGSize(width: geometry.width, height: geometry.height), notebook: appearance, marks: marks, hairline: reduced.hairline, in: context
            )
            return
        }
        let page = Frame(template, geometry: geometry, reduced: reduced)
        context.setLineWidth(max(template.weight, reduced.hairline))
        let lines = Renderer.cgColor(appearance.lineColor(of: template))
        context.setStrokeColor(lines)
        context.setFillColor(lines)
        if let spacing = page.spacing {
            for area in page.areas { rule(area, template, every: spacing, on: page, reduced: reduced, in: context) }
        }
        context.strokePath()
        context.setStrokeColor(Renderer.cgColor(appearance.marginColor(of: template)))
        setOut(page, in: context)
        context.strokePath()
    }

    /// Part of a page with marks of its own.
    private struct Area {
        let left, right, top, bottom: Double
        /// Whether a rule round it draws its edges.
        let isFramed: Bool
        /// Whether its lines start with boxes, where the layout has them.
        let isNotes: Bool
    }

    /// Where everything on the page goes.
    private struct Frame {
        let layout: PaperLayout
        let width, height: Double
        let spacing: Double?
        /// The page inside its margins.
        let left, right, top, bottom: Double
        /// Where the foot begins, if the page has one.
        let foot: Double?
        let areas: [Area]

        init(_ template: PageTemplate, geometry: PageGeometry, reduced: Reduction) {
            let layout = template.layout
            self.layout = layout
            width = geometry.width
            height = geometry.height
            spacing = template.spacing.map { $0 * Double(reduced.markEvery) }
            left = layout.margins.leading
            right = width - layout.margins.trailing
            top = layout.margins.top
            bottom = height - layout.margins.bottom
            let evenLines = layout.staff == nil && layout.rows == 1 && template.pattern == .lined
            if let footer = layout.footer {
                let share = height * (1 - footer)
                // On the line nearest above its share of the page, so what is
                // over it ends on a line.
                if evenLines, let spacing {
                    foot = top + max(0, ((share - top) / spacing).rounded(.down)) * spacing
                } else {
                    foot = share
                }
            } else {
                foot = nil
            }
            // The areas beside and above what is set off.
            let start = if let side = layout.side, side.clear { width * side.at } else { left }
            let end = foot ?? bottom
            let columns = Double(layout.columns), rows = Double(layout.rows)
            let across = layout.side?.clear == true ? right - start : width - (layout.margins.leading + layout.margins.trailing)
            let column = (across - layout.gap * (columns - 1)) / columns
            let row = (end - top - layout.gap * (rows - 1)) / rows
            var areas: [Area] = []
            for y in 0..<layout.rows {
                for x in 0..<layout.columns {
                    let from = start + Double(x) * (column + layout.gap), over = top + Double(y) * (row + layout.gap)
                    areas.append(Area(
                        left: from, right: layout.columns == 1 ? right : from + column,
                        top: over, bottom: layout.rows == 1 ? end : over + row, isFramed: layout.frames, isNotes: true
                    ))
                }
            }
            if let foot { areas.append(Area(left: left, right: right, top: foot, bottom: bottom, isFramed: false, isNotes: false)) }
            // Margins wider than a small page leave nothing to rule.
            self.areas = areas.filter { $0.right > $0.left && $0.bottom > $0.top }
        }

        /// Where a mark down an area is another's to draw: the foot's own
        /// rule, or past the page.
        func end(of area: Area) -> Double { area.isNotes ? foot ?? height : height }
    }

    /// Less than any distance that is drawn, for a mark that falls on the
    /// end of its area but for the rounding.
    private static let whisker = 1e-6

    /// Where the marks fall between two edges. One on the near edge is drawn
    /// unless that is the page's own, or a frame draws it; so is one on the
    /// far edge, unless `stop`, the page's end or where its foot begins and
    /// draws it. None comes nearer the end of a frame than half way to the
    /// next, where it would double the frame's own rule.
    private static func marks(every spacing: Double, from start: Double, to end: Double, stop: Double, isFramed: Bool) -> [Double] {
        let first = start > 0 && !isFramed ? start : start + spacing
        let last = isFramed ? end - spacing / 2 : end >= stop ? end - whisker : end + whisker
        return Array(stride(from: first, to: last, by: spacing))
    }

    /// An area's marks: its lines added to the context's path, its dots
    /// filled.
    private static func rule(_ area: Area, _ template: PageTemplate, every spacing: Double, on page: Frame, reduced: Reduction, in context: CGContext) {
        switch template.pattern {
        case .blank:
            break
        case .lined:
            if let staff = template.layout.staff {
                staves(area, staff, every: spacing, gap: staff.gap * Double(reduced.markEvery), in: context)
                return
            }
            let checks = template.layout.checkboxes && area.isNotes
            for y in marks(every: spacing, from: area.top, to: area.bottom, stop: page.end(of: area), isFramed: area.isFramed) {
                // The line at the top is a heading's, with nothing over it.
                guard checks, y > area.top + whisker else {
                    line(area.left, y, area.right, y, in: context)
                    continue
                }
                let edge = spacing * Metrics.box, inset = area.left > 0 && !area.isFramed ? 0 : spacing * Metrics.boxGap
                let box = CGRect(x: area.left + inset, y: y - spacing * Metrics.boxRise - edge, width: edge, height: edge)
                guard box.maxX + spacing < area.right else { continue }
                context.addRect(box)
                line(box.maxX + spacing * Metrics.boxGap, y, area.right, y, in: context)
            }
        case .grid:
            let across = marks(every: spacing, from: area.left, to: area.right, stop: page.width, isFramed: area.isFramed)
            let down = marks(every: spacing, from: area.top, to: area.bottom, stop: page.end(of: area), isFramed: area.isFramed)
            // Squares that stop short of an edge stop on a line.
            let right = area.isFramed || area.right >= page.width ? area.right : across.last ?? area.right
            let bottom = area.isFramed || area.bottom >= page.end(of: area) ? area.bottom : down.last ?? area.bottom
            for x in across { line(x, area.top, x, bottom, in: context) }
            for y in down { line(area.left, y, right, y, in: context) }
        case .dotted:
            let radius = max(Metrics.dotRadius * template.weight / PageTemplate.standardWeight, reduced.hairline * 0.8)
            for y in marks(every: spacing, from: area.top, to: area.bottom, stop: page.end(of: area), isFramed: area.isFramed) {
                for x in marks(every: spacing, from: area.left, to: area.right, stop: page.width, isFramed: area.isFramed) {
                    context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
            }
        }
    }

    /// Lines in groups, as many whole ones as there is room for.
    private static func staves(_ area: Area, _ staff: PaperLayout.Staff, every spacing: Double, gap: Double, in context: CGContext) {
        let tall = Double(staff.lines - 1) * spacing
        var top = area.top > 0 && !area.isFramed ? area.top : area.top + gap
        while top + tall <= area.bottom + whisker {
            for n in 0..<staff.lines { line(area.left, top + Double(n) * spacing, area.right, top + Double(n) * spacing, in: context) }
            top += tall + gap
        }
    }

    /// The rules that set the page out, over its marks.
    private static func setOut(_ page: Frame, in context: CGContext) {
        let layout = page.layout
        if layout.header { line(page.left, page.top, page.right, page.top, in: context) }
        if let side = layout.side {
            let x = page.width * side.at
            for x in side.double ? [x, x + Metrics.doubleGap] : [x] {
                line(x, layout.header ? page.top : 0, x, page.foot ?? (layout.header ? page.bottom : page.height), in: context)
            }
        }
        if let foot = page.foot { line(page.left, foot, page.right, foot, in: context) }
        if layout.frames {
            for area in page.areas where area.isNotes {
                context.addRect(CGRect(x: area.left, y: area.top, width: area.right - area.left, height: area.bottom - area.top))
            }
        }
    }

    private static func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, in context: CGContext) {
        context.move(to: CGPoint(x: x0, y: y0))
        context.addLine(to: CGPoint(x: x1, y: y1))
    }
}

/// What is printed on a drawn paper, decoded: a template's artwork.
package enum PaperArt: Sendable {
    case image(CGImage)
    case pdf(PDFSource, index: Int, extent: SourceExtent)

    /// Its own shape, in whatever units it has.
    package var size: CGSize {
        switch self {
        case .image(let image): CGSize(width: image.width, height: image.height)
        case .pdf(_, _, let extent): CGSize(width: extent.width, height: extent.height)
        }
    }

    /// Where it goes on a page: as large as there is room for in its own
    /// shape, in the middle.
    package func rect(on geometry: PageGeometry) -> CGRect {
        let scale = min(geometry.width / size.width, geometry.height / size.height)
        let width = size.width * scale, height = size.height * scale
        return CGRect(x: (geometry.width - width) / 2, y: (geometry.height - height) / 2, width: width, height: height)
    }

    /// Over the paper and its marks. In its own colors it is drawn as it is.
    /// Otherwise the paper shows through its white: by day it is multiplied
    /// onto the paper. By night it is turned over first, white for black,
    /// with its hues put back, and screened, so its black is what shows.
    /// Blending and not pixels, so a PDF page stays sharp at every size and
    /// in an export.
    package func draw(on geometry: PageGeometry, keepsColors: Bool, appearance: PageAppearance, in context: CGContext) {
        let rect = rect(on: geometry)
        guard !keepsColors else { return draw(in: rect, context) }
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        context.saveGState()
        context.setBlendMode(appearance.isDark ? .screen : .multiply)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        context.setFillColor(white)
        context.fill(rect)
        draw(in: rect, context)
        if appearance.isDark {
            context.setBlendMode(.difference)
            context.setFillColor(white)
            context.fill(rect)
            context.setBlendMode(.hue)
            // One picture of it, whatever blending it has of its own.
            context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
            draw(in: rect, context)
            context.endTransparencyLayer()
        }
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private func draw(in rect: CGRect, _ context: CGContext) {
        switch self {
        case .image(let image):
            Renderer.drawUpright(image, in: rect, context: context)
        case .pdf(let source, let index, let extent):
            guard let page = source.page(at: index) else { return }
            context.saveGState()
            context.concatenate(CGAffineTransform(a: rect.width, b: 0, c: 0, d: rect.height, tx: rect.minX, ty: rect.minY))
            PDFSource.draw(page, extent: extent, in: context)
            context.restoreGState()
        }
    }
}
