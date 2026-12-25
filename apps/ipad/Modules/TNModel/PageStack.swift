import Foundation

/// The one order a page's layers and ink are drawn in, bottom to top
/// (`Docs/Contract.md`, *Layers and ink share one order*).
///
/// A layer starts beneath the ink. One brought to the front carries when it
/// was, and is drawn above every stroke older than that and beneath every
/// stroke since, so what is written on a raised image stays on it. A stroke
/// of the layer's very time is above it.
///
/// A sticky note and the ink on it are one thing in the order, whenever each
/// stroke was made (`InkStroke.order`). So a note always has a time, and a
/// layer lying over one is raised later than it, never with it: the note's
/// ink is between the two.
package struct PageStack: Sendable {
    /// Layers raised at one time. No ink can lie between them, so they are
    /// drawn as one.
    package struct Group: Sendable, Equatable {
        package let raised: Int64
        package let layers: [Layer]
    }

    /// The layers beneath all the ink, bottom to top.
    package let beneath: [Layer]
    /// The raised layers, lowest first.
    package let raised: [Group]

    /// `layers` in the order they are drawn in (`stacked`). `isApart`, those
    /// beneath all the ink are a raised group too, under every other: a page's
    /// picture then has none of its layers in it (`Composite.opacity`).
    package init(_ layers: [Layer], isApart: Bool = false) {
        let lowest = layers.filter { $0.raised == nil }
        beneath = isApart ? [] : lowest
        var groups = isApart && !lowest.isEmpty ? [Group(raised: RaisedPicture.beneath, layers: lowest)] : []
        guard lowest.count < layers.count else {
            raised = groups
            return
        }
        for layer in layers {
            guard let time = layer.raised else { continue }
            if let last = groups.last, last.raised == time {
                groups[groups.count - 1] = Group(raised: time, layers: last.layers + [layer])
            } else {
                groups.append(Group(raised: time, layers: [layer]))
            }
        }
        raised = groups
    }

    /// Which stretch of a page's ink a stroke at `order` is in, where layers
    /// raised at `times`, lowest first, lie between the stretches.
    package static func part(of order: Int64, among times: [Int64]) -> Int {
        times.count { $0 <= order }
    }

    /// The times a layer's `raised` may be, a stroke's own range
    /// (`MAX_TIME_MS` in `record.rs`): there is always a later one.
    package static let times: ClosedRange<Int64> = -(1 << 52)...(1 << 52)

    /// The time something put on top of a page now carries: now, and always
    /// later than everything on the page, whatever the clock says.
    package static func time(above ink: Ink, _ layers: [Layer], now: Date = Date()) -> Int64 {
        let now = Int64((now.timeIntervalSince1970 * 1000).rounded())
        let last = (ink.strokes.lazy.map(\.created).max(), layers.lazy.compactMap(\.raised).max())
        return max(now, last.0.map { $0 + 1 } ?? now, last.1.map { $0 + 1 } ?? now)
    }

    // MARK: Changing the order

    /// What a reorder or a copy leaves: the page's ink and layers, and what
    /// the strokes it was asked about are now. Ink on a note among the layers
    /// asked about goes with that, and is not named.
    package struct Result: Sendable {
        package let ink: Ink
        package let layers: [Layer]
        package let strokes: Set<StrokeID>
    }

    private enum Item {
        /// With the ink that is on it, for a note.
        case layer(Layer, [InkStroke])
        case stroke(InkStroke)

        var time: Int64? {
            switch self {
            case .layer(let layer, _): layer.raised
            case .stroke(let stroke): stroke.created
            }
        }

        var id: UUID {
            switch self {
            case .layer(let layer, _): layer.id.raw
            case .stroke(let stroke): stroke.id.raw
            }
        }
    }

    /// Everything on a page, bottom to top.
    private static func items(_ ink: Ink, _ layers: [Layer]) -> [Item] {
        let stack = PageStack(layers)
        let notes = Set(layers.lazy.filter(\.holdsInk).map(\.id))
        var held: [LayerID: [InkStroke]] = [:]
        let own = notes.isEmpty ? ink : Ink(strokes: ink.strokes.filter { stroke in
            guard let note = stroke.hold?.layer, notes.contains(note) else { return true }
            held[note, default: []].append(stroke)
            return false
        })
        let parts = own.parted(at: stack.raised.map(\.raised))
        var items = stack.beneath.map { Item.layer($0, []) }
        for (n, part) in parts.enumerated() {
            items += part.strokes.map(Item.stroke)
            if n < stack.raised.count { items += stack.raised[n].layers.map { Item.layer($0, held[$0.id] ?? []) } }
        }
        return items
    }

    /// `items`, bottom to top, as a page's ink and layers.
    private static func page(_ items: [Item]) -> (ink: Ink, layers: [Layer]) {
        var strokes: [InkStroke] = [], layers: [Layer] = []
        for item in items {
            switch item {
            case .stroke(let stroke): strokes.append(stroke)
            case .layer(let layer, let ink):
                strokes += ink
                layers.append(layer)
            }
        }
        let ink = Ink(strokes: strokes)
        // What is on a note is as old as it is, wherever the note is put.
        return (layers.contains(where: \.holdsInk) ? ink.following(layers).inOrder : ink, layers)
    }

    /// `items` timed to lie on top of `rest`, in the order they have. Layers
    /// right on top of raised ones join them, and are drawn as one with
    /// them. A stroke is a new one: its record, its time in it, is written
    /// once. No two have one time, since a time is all that a board's tiles
    /// keep of the order between them.
    private static func lift(_ items: [Item], above rest: [Item], now: Date) -> [Item] {
        let page = page(rest)
        let fresh = time(above: page.ink, page.layers, now: now)
        var time = fresh
        if case .layer(let top, _)? = rest.last, !top.holdsInk, let raised = top.raised { time = raised }
        var isOnInk = false
        return items.map { item in
            switch item {
            case .layer(let layer, let ink):
                if isOnInk { time += 1 }
                isOnInk = layer.holdsInk
                return .layer(layer.withRaised(time), ink)
            case .stroke(let stroke):
                if isOnInk { time += 1 }
                time = max(time, fresh)
                isOnInk = true
                return .stroke(stroke.renewed(at: time))
            }
        }
    }

    /// The strokes and layers named moved above everything else on the page,
    /// in the order they have. Nil when they are there already.
    package static func bringToFront(_ strokes: Set<StrokeID>, _ layerIDs: Set<LayerID>, ink: Ink, layers: [Layer], now: Date = Date()) -> Result? {
        onNotes(strokes, besides: layerIDs, ink: ink, layers: layers) { held, among in
            let time = time(above: ink, layers, now: now)
            return among.suffix(held.count).map(\.id) == held.map(\.id) ? nil : { _ in time }
        } then: { ink, own in
            raise(own, layerIDs, ink: ink, layers: layers, now: now)
        }
    }

    /// Ink on notes that are not themselves asked about is reordered among
    /// what is on its note, and `own`, the rest of what was asked, on the
    /// page. `retime` answers what time each of the strokes held by one note
    /// takes, in their order, or nil when they are where they are wanted.
    private static func onNotes(
        _ strokes: Set<StrokeID>, besides layerIDs: Set<LayerID>, ink: Ink, layers: [Layer],
        _ retime: (_ held: [InkStroke], _ among: [InkStroke]) -> ((Int) -> Int64)?, then own: (Ink, Set<StrokeID>) -> Result?
    ) -> Result? {
        let held = Dictionary(grouping: ink.strokes.filter { stroke in
            strokes.contains(stroke.id) && stroke.hold.map { !layerIDs.contains($0.layer) } ?? false
        }, by: { $0.hold!.layer })
        guard !held.isEmpty else { return own(ink, strokes) }
        var renewed: [StrokeID: InkStroke] = [:]
        for (note, held) in held {
            guard let time = retime(held, ink.strokes.filter { $0.hold?.layer == note }) else { continue }
            for (n, stroke) in held.enumerated() { renewed[stroke.id] = stroke.renewed(at: time(n)) }
        }
        let onNotes = Set(held.values.joined().map(\.id))
        let next = Ink(strokes: ink.strokes.filter { renewed[$0.id] == nil } + ink.strokes.compactMap { renewed[$0.id] }).inOrder
        let rest = own(next, strokes.subtracting(onNotes))
        guard rest != nil || !renewed.isEmpty else { return nil }
        let done = rest ?? Result(ink: next, layers: layers, strokes: strokes.subtracting(onNotes))
        return Result(ink: done.ink, layers: done.layers, strokes: done.strokes.union(onNotes.map { renewed[$0]?.id ?? $0 }))
    }

    private static func raise(_ strokes: Set<StrokeID>, _ layerIDs: Set<LayerID>, ink: Ink, layers: [Layer], now: Date) -> Result? {
        let (all, moving, rest) = parted(strokes, layerIDs, ink: ink, layers: layers)
        guard all.map(\.id) != (rest + moving).map(\.id) else { return nil }
        // Over nothing but layers beneath the ink there is no ink to be above.
        let lifted = rest.contains { $0.time != nil } ? lift(moving, above: rest, now: now) : moving
        return result(rest + lifted, moved: lifted)
    }

    /// The strokes and layers named moved beneath everything else on the
    /// page, in the order they have. Nil when they are there already.
    ///
    /// Layers go beneath the ink. Ink goes beneath what was the oldest, a
    /// sticky note as its ink does, and the layers that were beneath all ink
    /// are raised over it.
    package static func sendToBack(_ strokes: Set<StrokeID>, _ layerIDs: Set<LayerID>, ink: Ink, layers: [Layer], now: Date = Date()) -> Result? {
        onNotes(strokes, besides: layerIDs, ink: ink, layers: layers) { held, among in
            let oldest = among.first!.created
            return among.prefix(held.count).map(\.id) == held.map(\.id) ? nil : { _ in oldest - 1 }
        } then: { ink, own in
            lower(own, layerIDs, ink: ink, layers: layers)
        }
    }

    private static func lower(_ strokes: Set<StrokeID>, _ layerIDs: Set<LayerID>, ink: Ink, layers: [Layer]) -> Result? {
        let (all, moving, rest) = parted(strokes, layerIDs, ink: ink, layers: layers)
        guard all.map(\.id) != (moving + rest).map(\.id) else { return nil }
        let lowestInk = moving.firstIndex { item in
            switch item {
            case .stroke: true
            case .layer(let layer, _): layer.holdsInk
            }
        }
        guard let lowestInk else {
            let sunk = moving.map { item in
                if case .layer(let layer, let ink) = item { Item.layer(layer.withRaised(nil), ink) } else { item }
            }
            return result(sunk + rest, moved: sunk)
        }
        let latest = moving.compactMap(\.time).max()!
        let oldest = rest.compactMap(\.time).min() ?? latest + 1
        var sunk = moving
        if latest >= oldest {
            // Timed from the top down, each just before what it is under.
            var time = oldest - 1
            var isUnderLayer = false
            for n in moving.indices.reversed() {
                switch moving[n] {
                case .stroke(let stroke):
                    if n < moving.count - 1 { time -= 1 }
                    isUnderLayer = false
                    sunk[n] = .stroke(stroke.renewed(at: time))
                case .layer(let layer, let ink):
                    if isUnderLayer, layer.holdsInk { time -= 1 }
                    isUnderLayer = true
                    sunk[n] = .layer(layer.withRaised(n < lowestInk ? nil : time), ink)
                }
            }
        }
        let over = rest.map { item in
            if case .layer(let layer, let ink) = item, layer.raised == nil { Item.layer(layer.withRaised(oldest), ink) } else { item }
        }
        return result(sunk + over, moved: sunk)
    }

    /// Copies put on a page, in the order they have: ink and raised layers
    /// on top of everything, a layer from beneath the ink on top of the
    /// page's own beneath it. With the paper of a page among them all go on
    /// top, or what is written there already would lie across it.
    package static func adding(_ copies: Ink, _ copiedLayers: [Layer], to ink: Ink, _ layers: [Layer], now: Date = Date()) -> Result {
        let copied = items(copies.tasksParted, copiedLayers.stacked)
        let page = items(ink, layers)
        let isPaper = copiedLayers.contains { $0.leaf != nil } && page.contains { $0.time != nil }
        let beneath = isPaper ? [] : copied.filter { $0.time == nil }
        let lifted = lift(isPaper ? copied : copied.filter { $0.time != nil }, above: page, now: now)
        let ground = page.filter { $0.time == nil }
        let added = result(ground + beneath + page.dropFirst(ground.count) + lifted, moved: lifted)
        let whole = added.ink.settlingTasks()
        // A circle copied without its words is no copy of anything.
        let strokes = Set(added.strokes.map { whole.renamed[$0] ?? $0 }).intersection(whole.ink.strokes.lazy.map(\.id))
        return Result(ink: whole.ink, layers: added.layers, strokes: strokes)
    }

    private static func parted(_ strokes: Set<StrokeID>, _ layerIDs: Set<LayerID>, ink: Ink, layers: [Layer]) -> (all: [Item], moving: [Item], rest: [Item]) {
        let all = items(ink, layers)
        let isMoving = { (item: Item) in
            switch item {
            case .layer(let layer, _): layerIDs.contains(layer.id)
            case .stroke(let stroke): strokes.contains(stroke.id)
            }
        }
        return (all, all.filter(isMoving), all.filter { !isMoving($0) })
    }

    private static func result(_ items: [Item], moved: [Item]) -> Result {
        let page = page(items)
        return Result(ink: page.ink, layers: page.layers, strokes: Set(moved.compactMap { if case .stroke(let stroke) = $0 { stroke.id } else { nil } }))
    }
}

extension [Layer] {
    /// In the order they are drawn in: the layers beneath the ink as they
    /// stand, then the raised ones, earliest first.
    package var stacked: [Layer] {
        guard contains(where: { $0.raised != nil }) else { return self }
        return enumerated()
            .sorted { ($0.element.raised ?? .min, $0.offset) < ($1.element.raised ?? .min, $1.offset) }
            .map(\.element)
    }
}

extension Ink {
    /// The ink in the stretches that layers raised at `times`, lowest first,
    /// lie between: one more than there are times, each in page order.
    package func parted(at times: [Int64]) -> [Ink] {
        guard !times.isEmpty else { return [self] }
        var parts = [Ink](repeating: Ink(), count: times.count + 1)
        for stroke in strokes { parts[PageStack.part(of: stroke.order, among: times)].strokes.append(stroke) }
        return parts
    }
}
