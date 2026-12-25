import TNCore

/// What the last shape looked like, which the next one does too.
package struct ShapeLook: Codable, Sendable, Equatable {
    package var fill: RGBA8?
    package var border: RGBA8
    package var line: LineLook

    package init(fill: RGBA8? = ShapeLayer.fills[0].color, border: RGBA8 = ShapeLayer.lines[0].color, line: LineLook = .solid) {
        self.fill = fill
        self.border = border
        self.line = line
    }
}

/// The same of the last arrow.
package struct ArrowLook: Codable, Sendable, Equatable {
    package var color: RGBA8
    package var line: LineLook
    package var route: ArrowRoute
    package var isTwoHeaded: Bool

    package init(color: RGBA8 = ShapeLayer.lines[0].color, line: LineLook = .solid, route: ArrowRoute = .straight, isTwoHeaded: Bool = false) {
        self.color = color
        self.line = line
        self.route = route
        self.isTwoHeaded = isTwoHeaded
    }
}

/// One thing chosen on the card of a shape or an arrow.
package enum ShapeChange: Sendable, Equatable {
    /// Nil for none.
    case fill(RGBA8?)
    /// A shape's border, or an arrow.
    case color(RGBA8)
    case line(LineLook)
    case route(ArrowRoute)
    case twoHeaded(Bool)
}

/// An arrow a hand has just drawn, or an end of one it has just let go.
package enum ArrowDrawing: Sendable, Equatable {
    case new(ArrowLayer)
    case end(LayerID, ArrowEnd.Which, ArrowEnd)
}

/// The one shape or arrow that is selected, for its card.
package struct StyledSelection: Sendable, Equatable {
    package let layer: Layer
    /// It is where the card would be, at the foot of the screen.
    package let isLow: Bool

    package init(layer: Layer, isLow: Bool) {
        self.layer = layer
        self.isLow = isLow
    }
}

extension Layer {
    /// Nil for a change this has no part for.
    package func changed(_ change: ShapeChange) -> Layer? {
        switch change {
        case .fill(let fill): shape.map { with($0.with(fill: .some(fill))) }
        case .color(let color): shape.map { with($0.with(border: color)) } ?? arrow.map { with($0.with(color: color)) }
        case .line(let line): shape.map { with($0.with(line: line)) } ?? arrow.map { with($0.with(line: line)) }
        case .route(let route): arrow.map { with($0.with(route: route)) }
        case .twoHeaded(let isTwoHeaded): arrow.map { with($0.with(isTwoHeaded: isTwoHeaded)) }
        }
    }

    package var shapeLook: ShapeLook? { shape.map { ShapeLook(fill: $0.fill, border: $0.border, line: $0.line) } }
    package var arrowLook: ArrowLook? { arrow.map { ArrowLook(color: $0.color, line: $0.line, route: $0.route, isTwoHeaded: $0.isTwoHeaded) } }
}

extension ArrowLayer {
    package init(from: ArrowEnd, to: ArrowEnd, _ look: ArrowLook, scale: Double = 1) {
        self.init(from: from, to: to, route: look.route, isTwoHeaded: look.isTwoHeaded, color: look.color, line: look.line, scale: scale)
    }

    /// How long one put on a page is, before a hand has either end.
    package static let newLength = 160.0
}
