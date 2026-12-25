import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel

/// Where typed text goes on a page, and what it moves.
extension Notebook {
    /// The least room text keeps from a page's edge.
    private static let edge: Double = 24
    /// How near another text's side a tap lines up with it.
    private static let sideReach: Double = 14

    /// Empty text at `point`, and a session opened on it: on the ruled line
    /// that was tapped, lined up with a text beside it, or for page text the
    /// page's one column, wherever the tap was. The session's `before` is
    /// captured ahead of the insert, so the text and what is typed in it
    /// undo as one step.
    package func createTextBox(on page: PageID, at point: PagePoint, typing: TextTyping) {
        requirePages("a text box")
        guard case .ready(let content) = states[page], let record = index.record(of: page) else {
            TNPrecondition.fail("text was requested on page \(page) which is not ready: \(String(describing: states[page]))")
        }
        if typing.mode == .page, let column = Self.pageText(of: content) {
            openTextSession(on: page, layer: column.id, before: content.revision)
            return
        }
        let layer = Layer(
            id: LayerID(), transform: .identity,
            payload: .text(typing.mode == .page
                ? Self.column(on: record, typing: typing)
                : Self.text(at: point, typing: typing, on: record, beside: content.layers))
        )
        do {
            try insertLayer(layer, on: page, recording: false)
        } catch {
            TNPrecondition.fail("text was requested on page \(page), which refused it: \(error)")
        }
        openTextSession(on: page, layer: layer.id, before: content.revision)
    }

    static func pageText(of content: PageContent) -> Layer? {
        content.layers.first { if case .text(let text) = $0.payload { text.mode == .page && !$0.locked } else { false } }
    }

    /// The rules text sits on, when a line of it fits between them. A page
    /// that has been rotated has none: its rules run another way.
    private static func rules(of record: PageRecord, for style: TextStyle) -> (first: Double, spacing: Double)? {
        guard record.rotation == nil, case .drawn(let template) = record.paper, let rules = template.rules, TextTypesetting.lineHeight(of: style) <= rules.spacing else { return nil }
        return rules
    }

    /// The top of a line whose words sit on the rule at or below `y`.
    private static func top(ofLineOver y: Double, rules: (first: Double, spacing: Double), style: TextStyle) -> Double {
        let rule = rules.first + ((y - rules.first) / rules.spacing).rounded(.up) * rules.spacing
        return max(0, rule - rules.spacing + TextTypesetting.descent(of: style).rounded(.down))
    }

    private static func text(at point: PagePoint, typing: TextTyping, on record: PageRecord, beside layers: [Layer]) -> TextLayer {
        let rules = rules(of: record, for: typing.style)
        let height = rules?.spacing ?? TextTypesetting.lineHeight(of: typing.style)
        let y = rules.map { top(ofLineOver: point.y, rules: $0, style: typing.style) } ?? max(0, point.y - height / 2)
        // The nearest left side of another text, or the tap's own place with
        // room beside it for a few words.
        let sides = layers.compactMap { layer -> Double? in
            guard case .text(let text) = layer.payload, abs(text.rect.x - point.x) <= sideReach else { return nil }
            return text.rect.x
        }
        let x = sides.min { abs($0 - point.x) < abs($1 - point.x) } ?? max(edge, min(point.x, record.geometry.width - 160))
        return TextLayer(
            rect: PageRect(x: x, y: y, width: height, height: height), runs: [], alignment: typing.alignment, mode: typing.mode,
            spacing: rules?.spacing, hugs: true
        )
    }

    /// How far in from the page's sides, and from the edge of the screen, words
    /// put on a page keep.
    private static let wordsMargin = (page: 48.0, screen: 16.0)

    /// `words` as typed text in a box that hugs them, as one undo step: in the
    /// first clear place from the top of `shown`, the part of the page on
    /// screen, or in its middle when none is. On ruled paper they sit on a
    /// rule, as words typed there do. With no `shown`, the whole page is.
    /// Refused as any insert is.
    package func insertWords(_ words: String, typing: TextTyping, on page: PageID, shown: PageRect?) throws(FormatFault) -> LayerID {
        try requireWriting()
        requirePages("typed words")
        guard case .ready(let content) = states[page], let record = index.record(of: page) else {
            throw .invalidWrite("page \(page) is not ready")
        }
        guard !words.isEmpty else { throw .invalidWrite("there are no words to put on the page") }
        let geometry = record.geometry, rules = Self.rules(of: record, for: typing.style)
        func text(_ rect: PageRect) -> TextLayer {
            TextLayer(
                rect: rect, runs: [TextRun(string: words, style: typing.style)], alignment: typing.alignment,
                spacing: rules?.spacing, hugs: true
            )
        }
        // The two points are what a box that hugs leaves for its caret.
        let widest = geometry.width - 2 * Self.edge
        let size = TextTypesetting.size(of: text(TextLayer.newBox), width: CGFloat(widest))
        let width = min(Double(size.width) + 2, widest), height = Double(size.height)
        let margin = Self.wordsMargin, part = shown ?? PageRect(x: 0, y: 0, width: geometry.width, height: geometry.height)
        let room = CGRect(x: margin.page, y: margin.page, width: geometry.width - 2 * margin.page, height: geometry.height - 2 * margin.page)
            .intersection(CGRect(x: part.x, y: part.y, width: part.width, height: part.height).insetBy(dx: margin.screen, dy: margin.screen))
        let taken = content.ink.strokes.map { PageRect(of: $0.bounds) } + content.layers.map { PageRect(enclosing: $0.placement) }
        let place = Self.firstClear(width: width, height: height, in: room, avoiding: taken) { y in
            rules.map { Self.top(ofLineOver: y + $0.spacing, rules: $0, style: typing.style) } ?? y
        } ?? Self.pasteOrigin(
            width: width, height: height, centredOn: PagePoint(x: part.x + part.width / 2, y: part.y + part.height / 2), in: geometry
        )
        let layer = Layer(
            id: LayerID(), transform: .identity,
            payload: .text(text(PageRect(x: place.x, y: place.y, width: width, height: height)))
        )
        try insertLayer(layer, on: page)
        return layer.id
    }

    /// The corner of the first place in `room`, from the top and then from the
    /// left, for something `width` by `height` that is `gap` from everything
    /// in `taken`. `line` moves a height down onto the paper's own line. Nil
    /// when there is none.
    static func firstClear(
        width: Double, height: Double, in room: CGRect, avoiding taken: [PageRect], gap: Double = 8, line: (Double) -> Double = { $0 }
    ) -> PagePoint? {
        guard !room.isNull, room.width >= width, room.height >= height else { return nil }
        for step in stride(from: Double(room.minY), through: Double(room.maxY) - height, by: 12) {
            let y = line(step)
            guard y + height <= Double(room.maxY) else { return nil }
            // What is beside this height, from the left: the first gap wide
            // enough is the place.
            let beside = taken.filter { $0.y < y + height + gap && $0.y + $0.height + gap > y }.sorted { $0.x < $1.x }
            var x = Double(room.minX)
            for rect in beside where rect.x < x + width + gap && rect.x + rect.width + gap > x { x = rect.x + rect.width + gap }
            if x + width <= Double(room.maxX) { return PagePoint(x: x, y: y) }
        }
        return nil
    }

    /// The page's column, empty: between its margins, from its first line.
    private static func column(on record: PageRecord, typing: TextTyping) -> TextLayer {
        let rules = rules(of: record, for: typing.style)
        let height = rules?.spacing ?? TextTypesetting.lineHeight(of: typing.style)
        let margin = record.geometry.textMargin
        let y = rules.map { top(ofLineOver: max($0.first, margin), rules: $0, style: typing.style) } ?? margin
        return TextLayer(
            rect: PageRect(x: margin, y: y, width: record.geometry.width - 2 * margin, height: height), runs: [], alignment: typing.alignment,
            mode: .page, spacing: rules?.spacing
        )
    }

    /// A checklist item ticked on the page, or not again, as one step: in a
    /// text box, or among the words on a sticky note, a shape, an arrow or in
    /// `cell` of a table.
    package func toggleTick(on page: PageID, layer layerID: LayerID, cell: TableCell? = nil, paragraph: Int) {
        guard !isReading, case .ready(var content) = states[page], content.textEditing == nil,
              let position = content.layers.firstIndex(where: { $0.id == layerID }), !content.layers[position].locked,
              let ticked = content.layers[position].rewording(in: cell, { $0.ticking(paragraph) }) else { return }
        content.replaceLayer(at: position, with: ticked)
        commitLayerEdit(content, on: page)
    }

    /// The address one stretch of linked words on the page opens changed, or
    /// taken off them, as one step.
    package func relink(on page: PageID, layer layerID: LayerID, cell: TableCell? = nil, stretch: Int, to link: String?) {
        guard case .ready(var content) = states[page], content.textEditing == nil,
              let position = content.layers.firstIndex(where: { $0.id == layerID }), !content.layers[position].locked,
              let changed = content.layers[position].rewording(in: cell, { $0.relinked(stretch: stretch, to: link) }) else { return }
        guard (try? changed.validated()) != nil else { return }
        content.replaceLayer(at: position, with: changed)
        commitLayerEdit(content, on: page)
    }

    /// `words`, opening `link`, in a text box of their own near the page's
    /// top left, on its rules, and below what is there already.
    package func addLinkedText(_ words: String, opening link: String, typing style: TextStyle, on page: PageID) throws(FormatFault) {
        try requireWriting()
        try requireTyping(on: page)
        guard case .ready(let content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        let geometry = record.geometry, inset = min(48, geometry.width / 4, geometry.height / 4)
        var y = inset
        while true {
            let (text, line) = Self.linked(words, opening: link, typing: style, at: PagePoint(x: inset, y: y), on: record), rect = text.rect
            let box = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            let isTaken = content.layers.contains { CGRect(x: 0, y: 0, width: 1, height: 1).applying($0.placement.affine).intersects(box) }
                || content.ink.strokes.contains { $0.bounds.intersects(box) }
            y += line
            // A page full of them takes another on top, as Insert always has.
            if isTaken, y + rect.height < geometry.height - inset { continue }
            return try insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(text)), on: page)
        }
    }

    /// The same words in the place of a link to a page, as one step: the
    /// format has an address on words, and a page on a link of its own.
    package func replaceLink(_ layerID: LayerID, on page: PageID, with words: String, opening link: String, typing style: TextStyle) throws(FormatFault) {
        try requireWriting()
        requirePages("typed words")
        guard case .ready(var content) = states[page], content.textEditing == nil, let record = index.record(of: page) else {
            throw .invalidWrite("page \(page) is not ready")
        }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }), !content.layers[position].locked,
              case .link(let held) = content.layers[position].payload else { throw .invalidWrite("no such link") }
        let place = PagePoint(x: held.rect.x, y: held.rect.y + held.rect.height / 2)
        let layer = Layer(id: LayerID(), transform: .identity, payload: .text(Self.linked(words, opening: link, typing: style, at: place, on: record).text))
        do { _ = try layer.validated() } catch { throw .invalidWrite("layer invalid: \(error)") }
        content.removeLayer(at: position)
        content.addLayer(layer)
        commitLayerEdit(content, on: page)
    }

    /// `words` opening `link` at `point`, wrapped at the page's edge, and
    /// the height of a line of them.
    private static func linked(_ words: String, opening link: String, typing style: TextStyle, at point: PagePoint, on record: PageRecord) -> (text: TextLayer, line: Double) {
        let line = text(at: point, typing: TextTyping(style: style, alignment: .leading, mode: .free), on: record, beside: [])
        let runs = [TextRun(string: words, style: style.linked(link))]
        let room = record.geometry.width - line.rect.x - min(48, record.geometry.width / 4)
        let size = TextTypesetting.size(of: line.with(runs: runs), width: room)
        let rect = PageRect(x: line.rect.x, y: line.rect.y, width: min(size.width + 1, room), height: size.height)
        return (TextLayer(rect: rect, runs: runs, alignment: .leading, mode: .free, spacing: line.spacing, hugs: true), line.rect.height)
    }

    // MARK: - Page text

    /// What is on the page below `y` moves `distance` down, or up for a
    /// negative one, because the page's own text above it grew or shrank.
    /// Ink moves in whole drawings: strokes whose heights overlap go
    /// together, by where their middle is, so a sketch is never pulled
    /// apart. Nothing leaves the page: what would stops at its edge.
    ///
    /// Part of the open session, so typing and what it moved undo as one.
    /// Returns how low the text may go: the column's foot, or the top of
    /// what is stopped at the page's edge, so nothing is typed over it.
    @discardableResult
    package func makeRoom(on page: PageID, below y: Double, by distance: Double) -> Double {
        guard case .ready(var content) = states[page], let session = content.textEditing, let record = index.record(of: page) else { return 0 }
        var lowest = record.geometry.textFoot
        guard distance != 0 else { return lowest }
        // The words on a sticky note or in a shape move nothing but its own
        // bottom edge.
        if let position = content.layers.firstIndex(where: { $0.id == session.layer && $0.payload.kind != .text }) {
            grow(position, in: content, on: page, by: distance)
            return .infinity
        }
        struct Item { let stroke: StrokeID?, layer: Int?, top: Double, bottom: Double }
        // What is on a note goes with the note.
        var items = content.ink.strokes.filter { $0.hold == nil }.map { stroke in
            let bounds = stroke.bounds
            return Item(stroke: stroke.id, layer: nil, top: Double(bounds.minY), bottom: Double(bounds.maxY))
        }
        for (index, layer) in content.layers.enumerated() where layer.id != session.layer && !layer.locked {
            let ys = [(0.0, 0.0), (1.0, 0.0), (1.0, 1.0), (0.0, 1.0)].map { layer.placement.apply(x: $0.0, y: $0.1).y }
            items.append(Item(stroke: nil, layer: index, top: ys.min() ?? 0, bottom: ys.max() ?? 0))
        }
        items.sort { $0.top < $1.top }
        var bands: [[Item]] = [], foot = -Double.infinity
        for item in items {
            if item.top <= foot, !bands.isEmpty { bands[bands.count - 1].append(item) } else { bands.append([item]) }
            foot = max(foot, item.bottom)
            if bands[bands.count - 1].count == 1 { foot = item.bottom }
        }
        var strokes: [StrokeID: Double] = [:], layers: [Int: Double] = [:]
        for band in bands {
            let top = band.map(\.top).min() ?? 0, bottom = band.map(\.bottom).max() ?? 0
            guard (top + bottom) / 2 > y else { continue }
            let move = distance > 0 ? min(distance, max(0, record.geometry.height - bottom)) : max(distance, -max(0, top))
            if distance > 0, move < distance { lowest = min(lowest, top + move) }
            guard move != 0 else { continue }
            for item in band {
                if let stroke = item.stroke { strokes[stroke] = move }
                if let layer = item.layer { layers[layer] = move }
            }
        }
        guard !strokes.isEmpty || !layers.isEmpty else { return lowest }
        if !strokes.isEmpty {
            var ink = content.ink
            ink.strokes = ink.strokes.map { stroke in
                guard let move = strokes[stroke.id] else { return stroke }
                return stroke.transformed(by: CGAffineTransform(translationX: 0, y: move)) ?? stroke
            }
            if layers.isEmpty { restore(ink, on: page, in: &content) }
            content.setInk(ink)
        }
        for (index, move) in layers {
            if let moved = content.layers[index].moved(by: PageSpaceTransform(CGAffineTransform(translationX: 0, y: move))) {
                content.replaceLayer(at: index, with: moved)
            }
        }
        if layers.isEmpty {
            states[page] = .ready(content)
            bumpContentVersion(of: page)
            markDirty()
        } else {
            // The session records what its page came to, this included.
            commitLayerEdit(content, on: page, recording: false)
        }
        return lowest
    }

    /// `rest`, which no longer fits `page`'s column, at the head of the next
    /// page's: a new page after it when it is the last. What it pushes past
    /// that page's foot goes on to the one after. Returns the page `rest`
    /// begins on, or nil, with nothing changed, when a page it needs is not
    /// ready. With `caret`, a session opens there.
    package func flowText(_ rest: TextPassage, from page: PageID, caret: Int?) -> PageID? {
        guard let position = index.pages.firstIndex(where: { $0.id == page }), let source = states[page]?.content?.layers.first(where: {
            if case .text(let text) = $0.payload { text.mode == .page } else { false }
        }), case .text(let above) = source.payload else { return nil }
        let isLast = position == index.pages.count - 1
        if !isLast {
            guard case .ready(let content) = states[index.pages[position + 1].id], content.textEditing == nil else { return nil }
        }
        let next = isLast ? appendPage(after: page) : index.pages[position + 1].id
        guard case .ready(var content) = states[next], let record = index.record(of: next) else { return nil }
        let before = content.revision
        let typing = TextTyping(style: rest.runs.first?.style ?? above.runs.last?.style ?? .body, alignment: above.alignment, mode: .page)
        let held = Self.pageText(of: content)
        let empty = Self.column(on: record, typing: typing)
        var column = empty, id = LayerID()
        if let held, case .text(let text) = held.payload {
            (column, id) = (text, held.id)
        }
        var passage = column.runs.isEmpty ? rest : rest.followed(by: column.passage)
        let room = record.geometry.textFoot - column.rect.y
        let whole = column.with(passage, rect: column.rect)
        var over: TextPassage?
        if let cut = TextTypesetting.firstLine(past: CGFloat(room), of: whole), cut > 0 {
            let parts = passage.split(at: cut)
            // Only what fits stays, if the page after can take the rest.
            passage = parts.before
            over = parts.after
        }
        let fitted = Self.fitted(column.with(passage, rect: column.rect))
        let layer = Layer(id: id, transform: .identity, payload: .text(fitted), raised: held?.raised)
        if let at = content.layers.firstIndex(where: { $0.id == id }) {
            content.replaceLayer(at: at, with: layer)
            commitLayerEdit(content, on: next)
        } else {
            do { try insertLayer(layer, on: next) } catch { return nil }
        }
        if let over, flowText(over, from: next, caret: nil) == nil, case .ready(var content) = states[next],
           let at = content.layers.firstIndex(where: { $0.id == id }) {
            // The page after is not here to take it, so it runs over the foot.
            content.replaceLayer(at: at, with: Layer(id: id, transform: .identity, payload: .text(Self.fitted(whole)), raised: held?.raised))
            commitLayerEdit(content, on: next)
        }
        if let caret { openTextSession(on: next, layer: id, before: states[next]?.content?.revision ?? before, caret: caret, atOnce: held == nil) }
        return next
    }

    /// As tall as its words.
    static func fitted(_ text: TextLayer) -> TextLayer {
        let height = max(Double(TextTypesetting.size(of: text, width: CGFloat(text.rect.width)).height), text.rect.height > 0 ? 1 : 0)
        return text.with(rect: PageRect(x: text.rect.x, y: text.rect.y, width: text.rect.width, height: height))
    }
}
