import CoreGraphics
import CoreText
import Foundation

/// A formula set in type, as an outline: one shape to show on the screen and
/// to put on a page (`InkStroke.fill`), the same in both.
package struct MathSetting: @unchecked Sendable {
    /// From its top left corner, y down, in ems.
    package let outline: CGPath
    package let size: CGSize
    /// The line its letters stand on, from the top.
    package let baseline: Double

    /// Nil on a system without the type for it (`MathFont`). One `isInline` is
    /// set as low as a line of words can have it.
    package init?(_ markup: MathMarkup, isInline: Bool = false) {
        guard let font = MathFont.shared else { return nil }
        let box = Setter(font: font).set(markup.root, isInline ? .text : .display)
        let path = box.path, bounds = path.boundingBoxOfPath
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return nil }
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.minX, ty: bounds.maxY)
        outline = path.copy(using: &flip) ?? path
        size = bounds.size
        baseline = bounds.maxY
    }

    /// The height of an `x` in it, in ems.
    package static let xHeight = MathFont.shared.map { $0.box("x").ascent } ?? 0.45

    /// As a fill's outline with its top left corner at `origin`, `size`
    /// points an em: rings that never lie over one another, their curves
    /// within `tolerance` points of the type's.
    package func rings(at origin: CGPoint, size: Double, tolerance: Double = 0.02) -> [[CGPoint]] {
        var place = CGAffineTransform(a: size, b: 0, c: 0, d: size, tx: origin.x, ty: origin.y)
        guard let placed = outline.copy(using: &place) else { return [] }
        // A bar meets its root and the parts of a tall fence each other. A
        // fill is inside an odd number of rings, so they are made one first.
        let flat = placed.normalized(using: .winding).flattened(threshold: tolerance)
        var rings: [[CGPoint]] = []
        flat.applyWithBlock { element in
            switch element.pointee.type {
            case .moveToPoint: rings.append([element.pointee.points[0]])
            case .addLineToPoint: rings[rings.count - 1].append(element.pointee.points[0])
            default: break
            }
        }
        return rings.compactMap { ring in
            var ring = ring
            if ring.count > 1, ring.first == ring.last { ring.removeLast() }
            return ring.count >= 3 ? ring : nil
        }
    }
}

// MARK: - Setting

/// TeX's rules for a formula, those that show in one a person writes by hand.
private struct Setter {
    let font: MathFont

    enum Style {
        case display, text, script, scriptScript

        var smaller: Style { self == .display || self == .text ? .script : .scriptScript }
        /// What a fraction's halves are set in.
        var half: Style { self == .display ? .text : smaller }
        var isScript: Bool { self == .script || self == .scriptScript }
    }

    private func scale(_ style: Style) -> Double {
        switch style {
        case .display, .text: 1
        case .script: font.scriptScale
        case .scriptScript: font.scriptScriptScale
        }
    }

    /// `node` in the size `style` has it, in ems of the whole formula.
    func set(_ node: MathMarkup.Node, _ style: Style) -> MathBox {
        let scale = scale(style)
        switch node {
        case .sign(let sign, let role): return self.sign(sign, role, style).scaled(by: scale)
        case .word(let word, _):
            var box = MathBox()
            for character in word {
                if character.isWhitespace { box.width += 0.25 } else { box.add(font.box(character), x: box.width, y: 0) }
            }
            return box.scaled(by: scale)
        case .row(let nodes): return row(nodes, style)
        case .fraction(let above, let below): return fraction(above, below, style, scale)
        case .root(let inside, let index): return root(inside, index, style, scale)
        case .scripts(let base, let above, let below): return scripts(base, above, below, style, scale)
        case .fenced(let open, let inside, let close): return fenced(open, inside, close, style, scale)
        case .accent(let accent, let base): return self.accent(accent, base, style, scale)
        case .grid(let lines, let columns): return grid(lines, columns, style, scale)
        case .space(let ems): return MathBox(width: ems * scale)
        }
    }

    private func sign(_ sign: Character, _ role: MathMarkup.Role, _ style: Style) -> MathBox {
        if role == .large {
            return style == .display ? font.box(sign, atLeast: font.displayOperatorHeight) : font.box(sign).centred(on: font[.axisHeight])
        }
        return font.box(Self.leaning(sign) ?? sign)
    }

    /// The leaning form of a Latin or a small Greek letter.
    static func leaning(_ sign: Character) -> Character? {
        guard let scalar = sign.unicodeScalars.first, sign.unicodeScalars.count == 1 else { return nil }
        let value: UInt32? = switch scalar {
        case "h": 0x210E
        case "A"..."Z": 0x1D434 + scalar.value - 0x41
        case "a"..."z": 0x1D44E + scalar.value - 0x61
        case "α"..."ω": 0x1D6FC + scalar.value - 0x3B1
        case "∂": 0x1D715
        case "ϵ": 0x1D716
        case "ϑ": 0x1D717
        case "ϕ": 0x1D719
        case "ϱ": 0x1D71A
        case "ϖ": 0x1D71B
        case "ı": 0x1D6A4
        case "ȷ": 0x1D6A5
        default: nil
        }
        return value.flatMap(Unicode.Scalar.init).map(Character.init)
    }

    // MARK: Rows

    private enum Kind: Int { case ordinary, function, binary, relation, open, close, punctuation, inner }

    private func kind(_ node: MathMarkup.Node) -> Kind? {
        switch node {
        case .sign(_, let role):
            switch role {
            case .ordinary: .ordinary
            case .large: .function
            case .binary: .binary
            case .relation: .relation
            case .open: .open
            case .close: .close
            case .punctuation: .punctuation
            }
        case .word(_, let isFunction): isFunction ? .function : .ordinary
        case .scripts(let base, _, _): kind(base) ?? .ordinary
        case .fraction, .fenced: .inner
        case .row(let nodes): nodes.isEmpty ? nil : .ordinary
        case .root, .accent, .grid: .ordinary
        case .space: nil
        }
    }

    /// Eighteenths of an em between two kinds, thin, medium and thick; the
    /// last two only on the line, not in a script.
    private static let spaces: [[Int]] = [
        // ord fun bin rel open close punct inner
        [0, 3, 4, 5, 0, 0, 0, 3],
        [3, 3, 0, 5, 0, 0, 0, 3],
        [4, 4, 0, 0, 4, 0, 0, 4],
        [5, 5, 0, 0, 5, 0, 0, 5],
        [0, 0, 0, 0, 0, 0, 0, 0],
        [0, 3, 4, 5, 0, 0, 0, 3],
        [3, 3, 0, 3, 3, 3, 3, 3],
        [3, 3, 4, 5, 3, 0, 3, 3],
    ]
    /// Those of the thin ones a script leaves out too.
    private static func isKept(_ before: Kind, _ after: Kind) -> Bool {
        before == .function || after == .function
    }

    private func row(_ nodes: [MathMarkup.Node], _ style: Style, startsAligned: Bool = false) -> MathBox {
        var kinds = nodes.map(kind)
        // A sign for two things with only one beside it is that one's own.
        var last: Kind? = startsAligned ? .ordinary : nil
        for (n, kind) in kinds.enumerated() {
            guard let kind else { continue }
            if kind == .binary {
                let next = kinds[(n + 1)...].compactMap { $0 }.first
                let hasLeft = last.map { ![.binary, .relation, .open, .punctuation, .function].contains($0) } ?? false
                let hasRight = next.map { ![.relation, .close, .punctuation].contains($0) } ?? false
                if !hasLeft || !hasRight { kinds[n] = .ordinary }
            }
            last = kinds[n]
        }
        var box = MathBox(), x = 0.0
        last = startsAligned ? .ordinary : nil
        for (node, kind) in zip(nodes, kinds) {
            if let last, let kind {
                let space = Self.spaces[last.rawValue][kind.rawValue]
                if !style.isScript || Self.isKept(last, kind) && space == 3 { x += Double(space) / 18 * scale(style) }
            }
            let next = set(node, style)
            box.add(next, x: x, y: 0)
            x += next.width
            box.width = x
            box.italic = next.italic
            if nodes.count == 1 { box.accent = next.accent }
            if let kind { last = kind }
        }
        return box
    }

    // MARK: Fractions and roots

    private func fraction(_ above: MathMarkup.Node, _ below: MathMarkup.Node, _ style: Style, _ scale: Double) -> MathBox {
        let isDisplay = style == .display, top = set(above, style.half), bottom = set(below, style.half)
        let axis = font[.axisHeight] * scale, rule = font[.fractionRuleThickness] * scale
        let up = max(
            font[isDisplay ? .fractionNumeratorDisplayShiftUp : .fractionNumeratorShiftUp] * scale,
            axis + rule / 2 + font[isDisplay ? .fractionNumeratorDisplayGapMin : .fractionNumeratorGapMin] * scale + top.descent
        )
        let down = max(
            font[isDisplay ? .fractionDenominatorDisplayShiftDown : .fractionDenominatorShiftDown] * scale,
            bottom.ascent + font[isDisplay ? .fractionDenominatorDisplayGapMin : .fractionDenominatorGapMin] * scale - axis + rule / 2
        )
        let edge = 0.1 * scale, width = max(top.width, bottom.width) + 2 * edge
        var box = MathBox()
        box.add(top, x: (width - top.width) / 2, y: up)
        box.add(bottom, x: (width - bottom.width) / 2, y: -down)
        box.addRule(x: 0, y: axis - rule / 2, width: width, thickness: rule)
        // Two side by side are two.
        var spaced = MathBox()
        spaced.add(box, x: 0.06 * scale, y: 0)
        spaced.width = width + 0.12 * scale
        return spaced
    }

    private func root(_ inside: MathMarkup.Node, _ index: MathMarkup.Node?, _ style: Style, _ scale: Double) -> MathBox {
        let content = set(inside, style), rule = font[.radicalRuleThickness] * scale
        let gap = font[style == .display ? .radicalDisplayVerticalGap : .radicalVerticalGap] * scale
        let height = content.height + gap + rule
        let sign = font.box("√", atLeast: height / scale).scaled(by: scale)
        // What the sign has to spare goes above and below.
        let clear = gap + max(0, sign.height - height) / 2, top = content.ascent + clear + rule
        var x = 0.0, box = MathBox()
        if let index {
            let degree = set(index, .scriptScript)
            let bottom = top - sign.height
            // A hair farther out than the font has it, clear of the sign.
            let after = (font[.radicalKernAfterDegree] + 0.1) * scale
            x = max(0, font[.radicalKernBeforeDegree] * scale + degree.width + after)
            box.add(degree, x: x - after - degree.width, y: bottom + font.degreeRaise * sign.height + degree.descent)
        }
        box.add(sign, x: x, y: top - sign.ascent)
        x += sign.width
        // Started under the sign's own end, so no light shows between them.
        box.addRule(x: x - rule, y: top - rule, width: content.width + rule + 0.06 * scale, thickness: rule)
        box.add(content, x: x, y: 0)
        box.ascent += font[.radicalExtraAscender] * scale
        return box
    }

    // MARK: Scripts

    private func scripts(_ base: MathMarkup.Node, _ above: MathMarkup.Node?, _ below: MathMarkup.Node?, _ style: Style, _ scale: Double) -> MathBox {
        let body = set(base, style), up = above.map { set($0, style.smaller) }, down = below.map { set($0, style.smaller) }
        if style == .display, Self.takesLimits(base) { return limits(body, up, down, scale) }
        let isLarge = if case .sign(_, .large) = base { true } else { false }
        let isSign = if case .sign = base { !isLarge } else { false }
        var box = body
        box.italic = 0
        var raise = 0.0, lower = 0.0
        if let up {
            raise = max(font[.superscriptShiftUp] * scale, up.descent + font[.superscriptBottomMin] * scale)
            if !isSign { raise = max(raise, body.ascent - font[.superscriptBaselineDropMax] * scale) }
        }
        if let down {
            lower = max(font[.subscriptShiftDown] * scale, down.ascent - font[.subscriptTopMax] * scale)
            if !isSign { lower = max(lower, body.descent + font[.subscriptBaselineDropMin] * scale) }
        }
        if let up, let down {
            let gap = (raise - up.descent) - (down.ascent - lower), short = font[.subSuperscriptGapMin] * scale - gap
            if short > 0 {
                let rise = min(short, max(0, font[.superscriptBottomMaxWithSubscript] * scale - (raise - up.descent)))
                raise += rise
                lower += short - rise
            }
        }
        // A leaning integral's lower limit tucks in under it.
        let foot = isLarge ? body.width - body.italic : body.width
        if let up { box.add(up, x: body.width + (isLarge ? 0 : body.italic), y: raise) }
        if let down { box.add(down, x: foot, y: -lower) }
        box.width += font[.spaceAfterScript] * scale
        return box
    }

    /// Whether what is set above and below goes over it and under it.
    private static func takesLimits(_ node: MathMarkup.Node) -> Bool {
        switch node {
        case .sign(let sign, .large): !["∫", "∬", "∭", "∮"].contains(sign)
        case .word(let word, true): MathMarkup.stacked.contains(word)
        case .sign(_, .relation): true
        default: false
        }
    }

    private func limits(_ body: MathBox, _ up: MathBox?, _ down: MathBox?, _ scale: Double) -> MathBox {
        let width = max(body.width, up?.width ?? 0, down?.width ?? 0)
        var box = MathBox()
        box.add(body, x: (width - body.width) / 2, y: 0)
        if let up {
            let rise = max(font[.upperLimitBaselineRiseMin] * scale, font[.upperLimitGapMin] * scale + up.descent)
            box.add(up, x: (width - up.width) / 2 + body.italic / 2, y: body.ascent + rise)
        }
        if let down {
            let drop = max(font[.lowerLimitBaselineDropMin] * scale, font[.lowerLimitGapMin] * scale + down.ascent)
            box.add(down, x: (width - down.width) / 2 - body.italic / 2, y: -body.descent - drop)
        }
        box.width = max(box.width, width)
        return box
    }

    // MARK: Fences, accents and grids

    private func fenced(_ open: Character?, _ inside: MathMarkup.Node, _ close: Character?, _ style: Style, _ scale: Double) -> MathBox {
        let content = set(inside, style), axis = font[.axisHeight] * scale
        let whole = 2 * max(content.ascent - axis, content.descent + axis)
        // Letters may stand a little past a fence. Rows and columns stay in.
        let isGrid = if case .grid = inside { true } else { false }
        let height = (isGrid ? whole : max(0.9 * whole, whole - 0.5 * scale)) / scale, inset = isGrid ? 0.14 * scale : 0
        var box = MathBox(), x = 0.0
        func add(_ fence: Character?) {
            guard let fence else { return x += 0.12 * scale }
            let next = font.box(fence == "<" ? "⟨" : fence == ">" ? "⟩" : fence, atLeast: height).scaled(by: scale)
            box.add(next, x: x, y: 0)
            x += next.width
        }
        add(open)
        box.add(content, x: x + inset, y: 0)
        x += content.width + 2 * inset
        add(close)
        box.width = x
        return box
    }

    private func accent(_ accent: MathMarkup.Accent, _ base: MathMarkup.Node, _ style: Style, _ scale: Double) -> MathBox {
        var box = set(base, style)
        // A bar over one letter is an accent, and over more is a line.
        let isOne = if case .sign = base { true } else { false }
        if accent == .overline || accent == .bar && !isOne {
            box.addRule(x: 0, y: box.ascent + font[.overbarVerticalGap] * scale, width: box.width + box.italic, thickness: font[.overbarRuleThickness] * scale)
            return box
        }
        if accent == .underline {
            let thickness = font[.underbarRuleThickness] * scale
            box.addRule(x: 0, y: -box.descent - font[.underbarVerticalGap] * scale - thickness, width: box.width, thickness: thickness)
            return box
        }
        let mark: Character = switch accent {
        case .hat: "\u{302}"
        case .vec: "\u{20D7}"
        case .dot: "\u{307}"
        case .ddot: "\u{308}"
        case .tilde: "\u{303}"
        case .bar, .overline, .underline: "\u{304}"
        }
        let over = font.box(mark).scaled(by: scale), bounds = over.path.boundingBoxOfPath
        let middle = box.accent ?? (box.width + box.italic) / 2
        let width = box.width, italic = box.italic
        box.add(over, x: middle - (over.accent ?? bounds.midX), y: max(0, box.ascent - font[.accentBaseHeight] * scale))
        (box.width, box.italic) = (width, italic)
        return box
    }

    private func grid(_ lines: [[MathMarkup.Node]], _ columns: MathMarkup.Columns, _ style: Style, _ scale: Double) -> MathBox {
        let inner: Style = columns == .atSigns ? style : style.isScript ? style : .text
        let cells = lines.map { line in
            line.enumerated().map { column, node in
                columns == .atSigns && column % 2 == 1 ? row(Self.nodes(of: node), inner, startsAligned: true) : set(node, inner)
            }
        }
        let count = cells.map(\.count).max() ?? 0
        let widths = (0..<count).map { column in cells.map { column < $0.count ? $0[column].width + $0[column].italic : 0 }.max() ?? 0 }
        // Lines with no sign to stand at stand at their left.
        let alone = count == 1 && columns == .atSigns
        var starts: [Double] = [], x = 0.0
        for column in 0..<count {
            starts.append(x)
            let gap = switch columns {
            case .centered, .leading: 0.9
            case .atSigns: column % 2 == 0 ? 0 : 1.6
            }
            x += widths[column] + gap * scale
        }
        var box = MathBox(), y = 0.0, below = 0.0
        for (n, line) in cells.enumerated() {
            let ascent = line.map(\.ascent).max() ?? 0
            if n > 0 { y -= max(1.25 * scale, below + (columns == .atSigns ? 0.35 : 0.22) * scale + ascent) }
            for (column, cell) in line.enumerated() {
                let spare = widths[column] - cell.width - cell.italic
                let inset = switch columns {
                case .centered: spare / 2
                case .leading: 0.0
                case .atSigns: column % 2 == 0 && !alone ? spare : 0
                }
                box.add(cell, x: starts[column] + inset, y: y)
            }
            below = line.map(\.descent).max() ?? 0
        }
        box.width = zip(starts, widths).map(+).max() ?? 0
        guard cells.count > 1 else { return box }
        return box.centred(on: font[.axisHeight] * scale).with(width: box.width)
    }

    private static func nodes(of node: MathMarkup.Node) -> [MathMarkup.Node] {
        if case .row(let nodes) = node { nodes } else { [node] }
    }
}

private extension MathBox {
    func with(width: Double) -> MathBox {
        var box = self
        box.width = width
        return box
    }
}
