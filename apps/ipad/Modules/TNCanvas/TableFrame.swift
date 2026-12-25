import TNModel
import UIKit

/// What a table's frame has and no other's does (`Docs/Contract.md`, *A table
/// holds what is in its cells*): a grip over each column and beside each row,
/// the row or column that is picked, the bar under it that adds a row, and what
/// a drag of any of these is about to do. All of it is drawn here, on the frame
/// and under its touches, and is as large on the screen at every zoom.
final class TableFrame: UIView {
    /// What a touch on the frame is for.
    enum Control: Equatable {
        /// The grip of a row or a column.
        case grip(TablePart)
        /// The line after a row or a column, which sizes it.
        case line(TablePart)
        case addRow
        case cell(TableCell)
    }

    var table: TablePlaces { didSet { setNeedsLayout() } }
    /// The row or the column whose bar is up.
    var picked: TablePart? { didSet { if picked != oldValue { setNeedsLayout() } } }
    /// Neither grips nor the bar: a table that is locked.
    var isLocked = false { didSet { if isLocked != oldValue { setNeedsLayout() } } }
    private var theme: Theme
    private var zoom: CGFloat = 1

    /// In screen points: how thick a grip is and how far from the edge, how
    /// tall the bar under the table is and how far beneath it, and what a
    /// touch has of the first two.
    private static let gripSize: CGFloat = 4
    private static let gripGap: CGFloat = 8
    private static let addHeight: CGFloat = 32
    private static let addGap: CGFloat = 8
    static let touch: CGFloat = 44
    /// What the bar and the room round it take under the table.
    static let foot: CGFloat = addHeight + 2 * addGap

    private let grips = CAShapeLayer()
    private let pickedGrip = CAShapeLayer()
    private let wash = CAShapeLayer()
    private let ghost = CAShapeLayer()
    private let mark = CAShapeLayer()
    private let add = CAShapeLayer()
    private let plus = UIImageView(image: UIImage(icon: .plus))

    init(table: TablePlaces, theme: Theme) {
        self.table = table
        self.theme = theme
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for shape in [wash, grips, pickedGrip, add, ghost, mark] {
            shape.actions = ["path": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull(), "fillColor": NSNull()]
            layer.addSublayer(shape)
        }
        plus.contentMode = .scaleAspectFit
        addSubview(plus)
        apply(theme)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TableFrame is created in code only") }

    func apply(_ theme: Theme) {
        self.theme = theme
        let accent = theme.accent.uiColor, ink = theme.ink.uiColor
        grips.fillColor = ink.withAlphaComponent(theme.invertsMix ? 0.34 : 0.24).cgColor
        pickedGrip.fillColor = accent.cgColor
        wash.fillColor = accent.withAlphaComponent(0.07).cgColor
        wash.strokeColor = accent.cgColor
        ghost.fillColor = accent.withAlphaComponent(0.16).cgColor
        ghost.strokeColor = accent.withAlphaComponent(0.6).cgColor
        mark.fillColor = accent.cgColor
        add.fillColor = theme.chrome.uiColor.withAlphaComponent(0.92).cgColor
        add.strokeColor = ink.withAlphaComponent(theme.invertsMix ? 0.12 : 0.16).cgColor
        plus.tintColor = accent
        setNeedsLayout()
    }

    func setZoom(_ zoom: CGFloat) {
        self.zoom = zoom
        setNeedsLayout()
    }

    // MARK: Where everything is

    /// How much larger a point of the table's is here.
    private var scale: CGSize {
        CGSize(width: bounds.width / table.across.last!, height: bounds.height / table.down.last!)
    }

    private func span(_ part: TablePart) -> (from: CGFloat, to: CGFloat)? {
        let edges = part.isRow ? table.down : table.across, scale = part.isRow ? scale.height : scale.width
        return index(of: part).map { (edges[$0] * scale, edges[$0 + 1] * scale) }
    }

    func index(of part: TablePart) -> Int? {
        switch part {
        case .row(let row): table.table.index(of: row)
        case .column(let column): table.table.index(of: column)
        }
    }

    private var parts: [TablePart] { table.table.columns.map { .column($0.id) } + table.table.rows.map { .row($0.id) } }

    /// All of a row or a column.
    private func rect(_ part: TablePart) -> CGRect? {
        span(part).map { part.isRow ? CGRect(x: 0, y: $0.from, width: bounds.width, height: $0.to - $0.from) : CGRect(x: $0.from, y: 0, width: $0.to - $0.from, height: bounds.height) }
    }

    private func grip(_ part: TablePart) -> CGRect? {
        let size = Self.gripSize / zoom, out = (Self.gripGap + Self.gripSize) / zoom, inset = 4 / zoom
        return span(part).map { span in
            let long = max(span.to - span.from - 2 * inset, size), middle = (span.from + span.to) / 2
            return part.isRow ? CGRect(x: -out, y: middle - long / 2, width: size, height: long) : CGRect(x: middle - long / 2, y: -out, width: long, height: size)
        }
    }

    private var addBar: CGRect { CGRect(x: 0, y: bounds.height + Self.addGap / zoom, width: bounds.width, height: Self.addHeight / zoom) }

    /// The room it takes past the table's own edges: what the toolbar has to
    /// stand clear of.
    var occupied: CGRect {
        guard !isLocked else { return bounds }
        let out = (Self.gripGap + 2 * Self.gripSize) / zoom
        return CGRect(x: -out, y: -out, width: bounds.width + out, height: bounds.height + out + Self.foot / zoom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for shape in [wash, grips, pickedGrip, add, ghost, mark] { shape.contentsScale = layer.contentsScale }
        let all = CGMutablePath()
        for part in parts where !isLocked && part != picked {
            guard let grip = grip(part) else { continue }
            all.addPath(CGPath(roundedRect: grip, cornerWidth: min(grip.width, grip.height) / 2, cornerHeight: min(grip.width, grip.height) / 2, transform: nil))
        }
        grips.path = all
        let held = isLocked ? nil : picked.flatMap(grip)
        pickedGrip.path = held.map { CGPath(roundedRect: $0, cornerWidth: min($0.width, $0.height) / 2, cornerHeight: min($0.width, $0.height) / 2, transform: nil) }
        wash.lineWidth = 2 / zoom
        wash.path = isLocked ? nil : picked.flatMap(rect).map { CGPath(rect: $0, transform: nil) }
        ghost.lineWidth = 1 / zoom
        let bar = addBar, radius = min(10 / zoom, bar.height / 2, bar.width / 2)
        add.lineWidth = 1 / zoom
        add.path = isLocked ? nil : CGPath(roundedRect: bar, cornerWidth: radius, cornerHeight: radius, transform: nil)
        plus.isHidden = isLocked
        let icon = 18 / zoom
        plus.frame = CGRect(x: bar.midX - icon / 2, y: bar.midY - icon / 2, width: icon, height: icon)
    }

    // MARK: What a touch is for

    /// What is at `point`, for a touch that means what is within `reach` screen
    /// points of it, going `direction`. Nil for the table itself, to be moved,
    /// and for past the table's own room.
    func control(at point: CGPoint, toward direction: CGPoint = .zero, within reach: CGFloat) -> Control? {
        guard !isLocked else { return nil }
        let out = reach / zoom, gap = Self.gripGap / 2 / zoom
        // The outside of a corner is the corner's, and most of a small row's or
        // column's still its own.
        func isClear(_ place: CGFloat, _ edges: [Double], _ scale: CGFloat) -> Bool {
            let corner = 14 / zoom, last = edges.count - 1
            return place >= min(corner, edges[1] * scale / 3) && place <= edges[last] * scale - min(corner, (edges[last] - edges[last - 1]) * scale / 3)
        }
        if point.y < -gap, point.y >= -out, isClear(point.x, table.across, scale.width), let at = slot(point.x, false) {
            return .grip(.column(table.table.columns[at].id))
        }
        if point.x < -gap, point.x >= -out, isClear(point.y, table.down, scale.height), let at = slot(point.y, true) {
            return .grip(.row(table.table.rows[at].id))
        }
        if let line = line(at: point, toward: direction, within: reach) { return .line(line) }
        let bar = addBar
        if point.y > bounds.height, point.y <= bar.maxY + Self.addGap / zoom, isClear(point.x, table.across, scale.width) { return .addRow }
        guard bounds.contains(point), let at = table.index(at: CGPoint(x: point.x / scale.width, y: point.y / scale.height)) else { return nil }
        return .cell(table.table.cell(at.row, at.column))
    }

    private func slot(_ place: CGFloat, _ isRow: Bool) -> Int? {
        let edges = isRow ? table.down : table.across, scale = isRow ? scale.height : scale.width
        return edges.dropFirst().firstIndex { place <= $0 * scale }.map { $0 - 1 }
    }

    /// The row or the column whose far line a drag that goes across it began
    /// near. A line has no more of a small cell than a quarter from each side,
    /// so there is always a middle to move the table by.
    private func line(at point: CGPoint, toward direction: CGPoint, within reach: CGFloat) -> TablePart? {
        guard direction != .zero else { return nil }
        let across = abs(direction.x) > abs(direction.y)
        let place = across ? point.x : point.y, other = across ? point.y : point.x
        guard other >= 0, other <= (across ? bounds.height : bounds.width) else { return nil }
        let edges = across ? table.across : table.down, scale = across ? scale.width : scale.height, most = min(reach / 2, 22) / zoom
        var best: (part: TablePart, far: CGFloat)?
        for (n, edge) in edges.enumerated().dropFirst() {
            let far = place - edge * scale
            // Past the last line there is no cell to leave a middle of.
            let beside = far < 0 ? (edges[n] - edges[n - 1]) * scale : n + 1 < edges.count ? (edges[n + 1] - edges[n]) * scale : .infinity
            guard abs(far) <= min(most, beside / 4), abs(far) < best?.far ?? .infinity else { continue }
            let part: TablePart = across ? .column(table.table.columns[n - 1].id) : .row(table.table.rows[n - 1].id)
            best = (part, CGFloat(abs(far)))
        }
        return best?.part
    }

    // MARK: Drags

    private var drag: (control: Control, start: CGPoint, now: CGPoint)?
    var isDragging: Bool { drag != nil }

    /// Whether a drag of `control` is one of these.
    func begin(_ control: Control, at point: CGPoint) {
        drag = (control, point, point)
        if case .grip(let part) = control { picked = part }
        show()
    }

    func move(to point: CGPoint) {
        drag?.now = point
        show()
    }

    /// What the drag comes to, if anything.
    func end() -> TableEdit? {
        guard let drag else { return nil }
        self.drag = nil
        ghost.path = nil
        mark.path = nil
        return edit(drag.control, by: CGVector(dx: drag.now.x - drag.start.x, dy: drag.now.y - drag.start.y))
    }

    private func edit(_ control: Control, by move: CGVector) -> TableEdit? {
        switch control {
        case .grip(let part): return landing(part, by: move).map { .move(part, to: $0) }
        case .line(let part): return size(part, by: move).map { .size(part, $0) }
        case .addRow, .cell: return nil
        }
    }

    /// The width or the height a line dragged by `move` gives its column or its
    /// row, in the table's points.
    private func size(_ part: TablePart, by move: CGVector) -> Double? {
        guard let at = index(of: part) else { return nil }
        return switch part {
        case .row: max(table.table.rows[at].height + move.dy / scale.height, table.table.least(ofRow: at))
        case .column: max(table.table.columns[at].width + move.dx / scale.width, TableLayer.widths.lowerBound)
        }
    }

    /// Where among its fellows a row or a column carried by `move` comes down:
    /// past each whose middle its own middle has crossed. Nil for where it is.
    private func landing(_ part: TablePart, by move: CGVector) -> Int? {
        guard let span = span(part), let from = index(of: part) else { return nil }
        let edges = part.isRow ? table.down : table.across, scale = part.isRow ? scale.height : scale.width, by = part.isRow ? move.dy : move.dx
        let near = by < 0 ? span.from + by : span.to + by
        var to = from
        for n in edges.indices.dropLast() where n != from {
            let middle = (edges[n] + edges[n + 1]) / 2 * scale
            if n < from, near < middle { to = min(to, n) }
            if n > from, near > middle { to = max(to, n) }
        }
        return to == from ? nil : to
    }

    private func show() {
        guard let drag else { return }
        let move = CGVector(dx: drag.now.x - drag.start.x, dy: drag.now.y - drag.start.y), thick = 3 / zoom
        switch drag.control {
        case .line(let part):
            guard let span = span(part), let size = size(part, by: move) else { return }
            let at = span.from + size * (part.isRow ? scale.height : scale.width)
            mark.path = CGPath(rect: part.isRow ? CGRect(x: 0, y: at - thick / 2, width: bounds.width, height: thick) : CGRect(x: at - thick / 2, y: 0, width: thick, height: bounds.height), transform: nil)
        case .grip(let part):
            guard let rect = rect(part) else { return }
            ghost.path = CGPath(rect: rect.offsetBy(dx: part.isRow ? 0 : move.dx, dy: part.isRow ? move.dy : 0), transform: nil)
            guard let from = index(of: part), let to = landing(part, by: move) else {
                mark.path = nil
                return
            }
            let edges = part.isRow ? table.down : table.across, at = edges[to > from ? to + 1 : to] * (part.isRow ? scale.height : scale.width)
            mark.path = CGPath(rect: part.isRow ? CGRect(x: 0, y: at - thick / 2, width: bounds.width, height: thick) : CGRect(x: at - thick / 2, y: 0, width: thick, height: bounds.height), transform: nil)
        case .addRow, .cell: break
        }
    }

    // MARK: VoiceOver

    /// Its grips and its bar as buttons, in the frame's own order.
    func elements(in frame: UIView, act: @escaping @MainActor (Control) -> Void) -> [UIAccessibilityElement] {
        guard !isLocked else { return [] }
        func element(_ name: String, _ rect: CGRect, isPicked: Bool = false, _ control: Control) -> UIAccessibilityElement {
            let element = PressedElement(accessibilityContainer: frame)
            element.accessibilityLabel = name
            element.accessibilityTraits = isPicked ? [.button, .selected] : .button
            element.accessibilityFrameInContainerSpace = rect.insetBy(dx: min(0, rect.width - Self.touch / zoom) / 2, dy: min(0, rect.height - Self.touch / zoom) / 2)
            element.onPress = { act(control) }
            return element
        }
        let grips = parts.enumerated().compactMap { n, part -> UIAccessibilityElement? in
            guard let rect = grip(part) else { return nil }
            let name = part.isRow ? "Row \(n - table.table.columns.count + 1)" : "Column \(n + 1)"
            return element(name, rect, isPicked: part == picked, .grip(part))
        }
        return grips + [element("Add a row", addBar, .addRow)]
    }
}

private final class PressedElement: UIAccessibilityElement {
    var onPress: (@MainActor () -> Void)?

    override func accessibilityActivate() -> Bool {
        onPress?()
        return onPress != nil
    }
}
