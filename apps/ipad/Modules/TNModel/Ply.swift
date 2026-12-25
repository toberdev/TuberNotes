import Foundation

/// What a person calls one of a page's layers (`Docs/Contract.md`, *A page can
/// be in plies*). What is on it is a `PlyContent`, beside it.
package struct Ply: Sendable, Equatable, Identifiable {
    package let id: PlyID
    package let name: String
    package let isHidden: Bool
    package let isLocked: Bool
    /// How far it is seen through, in a hundred.
    package let seenThrough: Int

    /// Past this it would be as good as hidden, and nothing would say why.
    package static let mostSeenThrough = 90
    /// What a longer one typed is cut to.
    package static let longestName = 80

    package init(id: PlyID, name: String, isHidden: Bool = false, isLocked: Bool = false, seenThrough: Int = 0) {
        self.id = id
        self.name = name
        self.isHidden = isHidden
        self.isLocked = isLocked
        self.seenThrough = seenThrough
    }

    package var takesWriting: Bool { !isHidden && !isLocked }
    package var opacity: Double { Double(100 - seenThrough) / 100 }

    /// Why it is none the app makes, or nil.
    package var fault: String? {
        if name.isEmpty { return "a ply with no name" }
        if !(0...Self.mostSeenThrough).contains(seenThrough) { return "a ply seen through \(seenThrough) in a hundred" }
        return nil
    }

    fileprivate func with(name: String? = nil, isHidden: Bool? = nil, isLocked: Bool? = nil, seenThrough: Int? = nil) -> Ply {
        Ply(id: id, name: name ?? self.name, isHidden: isHidden ?? self.isHidden, isLocked: isLocked ?? self.isLocked, seenThrough: seenThrough ?? self.seenThrough)
    }

    /// What the page's own is called until a person names it.
    package static let firstName = name(1)

    private static func name(_ number: Int) -> String { "Layer \(number)" }

    /// The next one's name: past every number there is, so a name is not used
    /// again while another has it.
    fileprivate static func nextName(after plies: [Ply]) -> String {
        let numbers = plies.compactMap { ply in ply.name.hasPrefix("Layer ") ? Int(ply.name.dropFirst(6)) : nil }
        return name(max(numbers.max() ?? 0, plies.count) + 1)
    }
}

/// What is on one ply, or on a page that has none: ink and layers in the one
/// order they share (`PageStack`).
package struct PlyContent: Sendable, Equatable {
    package let ink: Ink
    package let layers: [Layer]

    package init(ink: Ink = Ink(), layers: [Layer] = []) {
        self.ink = ink
        self.layers = layers
    }

    package var isEmpty: Bool { ink.strokes.isEmpty && layers.isEmpty }
}

/// A page's plies, and what is on each but the one written on, whose ink and
/// layers are the page's own in hand: every tool changes those and knows
/// nothing of the rest.
package struct PlyStack: Sendable, Equatable {
    /// From the lowest.
    fileprivate let plies: [Ply]
    /// The one written on.
    package let active: PlyID
    fileprivate let others: [PlyID: PlyContent]
    /// The one written on is there because no other could be. Until something
    /// is on it nobody is told of it and nothing of it is saved.
    fileprivate let isUnasked: Bool
}

/// What a person does to a page's plies as a whole.
package enum PlyEdit: Sendable, Equatable {
    /// One more, just above the one written on, which it is then.
    case add
    case name(PlyID, String)
    case hide(PlyID, Bool)
    case lock(PlyID, Bool)
    case seeThrough(PlyID, Int)
    /// To be the one numbered so, from the lowest.
    case move(PlyID, to: Int)
    case delete(PlyID)
}

/// What a page looked like at one moment. A value; ink is an array of
/// shared, immutable strokes and the layer list is small, so an entry
/// costs what changed.
package struct PageRevision: Sendable, Equatable {
    /// Of the ply written on, on a page in plies.
    package let ink: Ink
    package let layers: [Layer]
    /// None on a page nobody gave a second.
    package let plies: PlyStack?

    package init(ink: Ink, layers: [Layer], plies: PlyStack? = nil) {
        self.ink = ink
        self.layers = layers
        self.plies = plies
    }

    /// A page of `plies`, from the lowest, as it opens: written on where it
    /// can be nearest the top, or where `chosen` was if it can be.
    package init(_ plies: [(ply: Ply, content: PlyContent)], chosen: PlyID? = nil) {
        self = PageRevision.made(of: plies, active: chosen, near: plies.count)
    }

    package var content: PlyContent { PlyContent(ink: ink, layers: layers) }

    /// Every ply with what is on it, from the lowest. Empty for a page that has
    /// none.
    package var everyPly: [(ply: Ply, content: PlyContent)] {
        guard let plies else { return [] }
        return plies.plies.compactMap { ply in
            guard ply.id == plies.active else { return (ply, plies.others[ply.id] ?? PlyContent()) }
            return plies.isUnasked && content.isEmpty ? nil : (ply, content)
        }
    }

    /// The ply written on, unless it is there for want of any and has nothing
    /// on it.
    package var writtenOn: PlyID? { plies.flatMap { plies in everyPly.contains { $0.ply.id == plies.active } ? plies.active : nil } }

    /// All that is on the page, a ply's content after another's.
    package var everyContent: [PlyContent] { plies == nil ? [content] : everyPly.map(\.content) }

    /// Whether there is nothing on it, hidden or not.
    package var isEmpty: Bool { everyContent.allSatisfy(\.isEmpty) }

    /// The same page with `change` made to what is on every ply.
    package func mapping<Fault: Error>(_ change: (PlyContent) throws(Fault) -> PlyContent) throws(Fault) -> PageRevision {
        let own = try change(content)
        guard let plies else { return PageRevision(ink: own.ink, layers: own.layers) }
        var others: [PlyID: PlyContent] = [:]
        for (id, content) in plies.others { others[id] = try change(content) }
        return PageRevision(ink: own.ink, layers: own.layers, plies: PlyStack(plies: plies.plies, active: plies.active, others: others, isUnasked: plies.isUnasked))
    }

    /// The same with `change` made to what is on `ply`.
    package func changing(_ ply: PlyID, _ change: (PlyContent) -> PlyContent) -> PageRevision {
        guard let plies, let there = plies.others[ply] else {
            guard plies?.active == ply else { return self }
            let own = change(content)
            return PageRevision(ink: own.ink, layers: own.layers, plies: plies)
        }
        var others = plies.others
        others[ply] = change(there)
        return PageRevision(ink: ink, layers: layers, plies: PlyStack(plies: plies.plies, active: plies.active, others: others, isUnasked: plies.isUnasked))
    }

    /// The same with `change` made to what is on each that is in sight and not
    /// locked.
    package func changingSeen(_ change: (PlyContent) -> PlyContent) -> PageRevision {
        guard let plies else { return mapping(change) }
        // The one written on is neither.
        let own = change(content), closed = Set(plies.plies.lazy.filter { !$0.takesWriting }.map(\.id))
        let others = Dictionary(uniqueKeysWithValues: plies.others.map { ($0.key, closed.contains($0.key) ? $0.value : change($0.value)) })
        return PageRevision(ink: own.ink, layers: own.layers, plies: PlyStack(plies: plies.plies, active: plies.active, others: others, isUnasked: plies.isUnasked))
    }

    // MARK: Changing them

    /// The page with `edit` made. Nil when that changes nothing, and for one it
    /// can't take: a ply it does not have, a name of nothing, the last deleted.
    package func editing(_ edit: PlyEdit, on page: PageID) -> PageRevision? {
        // A page with none is the one it would have.
        var every = plies == nil ? [(ply: Ply(id: PlyID(ownOf: page), name: Ply.firstName), content: content)] : everyPly
        var active = plies == nil ? every[0].ply.id : writtenOn
        func position(_ ply: PlyID) -> Int? { every.firstIndex { $0.ply.id == ply } }
        func change(_ id: PlyID, _ change: (Ply) -> Ply) -> Bool {
            guard let at = position(id), change(every[at].ply) != every[at].ply else { return false }
            every[at].ply = change(every[at].ply)
            return every[at].ply.fault == nil
        }
        var near = active.flatMap(position) ?? every.count
        switch edit {
        case .add:
            let ply = Ply(id: PlyID(), name: Ply.nextName(after: every.map(\.ply)))
            every.insert((ply, PlyContent()), at: min(near + 1, every.count))
            active = ply.id
        case .name(let id, let name):
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard change(id, { $0.with(name: String(name.prefix(Ply.longestName))) }) else { return nil }
        case .hide(let id, let isHidden): guard change(id, { $0.with(isHidden: isHidden) }) else { return nil }
        case .lock(let id, let isLocked): guard change(id, { $0.with(isLocked: isLocked) }) else { return nil }
        case .seeThrough(let id, let part): guard change(id, { $0.with(seenThrough: part) }) else { return nil }
        case .move(let id, let to):
            guard let from = position(id), every.indices.contains(to), to != from else { return nil }
            every.insert(every.remove(at: from), at: to)
        case .delete(let id):
            guard every.count > 1, let at = position(id) else { return nil }
            every.remove(at: at)
            if at < near { near -= 1 }
        }
        return Self.made(of: every, active: active, near: near)
    }

    /// The page with `ply` the one written on. Nil when it is, when there is no
    /// such one, and when it can't be.
    package func writing(on ply: PlyID) -> PageRevision? {
        guard let plies, plies.active != ply, everyPly.contains(where: { $0.ply.id == ply && $0.ply.takesWriting }) else { return nil }
        return Self.made(of: everyPly, active: ply, near: 0)
    }

    /// The page with what `selection` takes off the ply written on and put on
    /// another as a paste is put on a page, where it was. Nil when there is
    /// nothing to take or nowhere to put it.
    package func moving(_ selection: CanvasSelection, to ply: PlyID) -> PageRevision? {
        var every = everyPly
        guard let from = every.firstIndex(where: { $0.ply.id == plies?.active }), let to = every.firstIndex(where: { $0.ply.id == ply }), from != to,
              every[to].ply.takesWriting else { return nil }
        let taken = selection.layerIDs, moved = layers.filter { taken.contains($0.id) && !$0.locked }, ids = Set(moved.map(\.id))
        let ink = self.ink.taken(by: .region(selection.strokeIDs, moved.map(\.id)))
        guard !ink.strokes.isEmpty || !moved.isEmpty else { return nil }
        let strokes = Set(ink.strokes.map(\.id)), there = every[to].content
        // A stroke on a note that stays is the page's where it goes.
        let loose = Ink(strokes: ink.strokes.map { stroke in stroke.hold.map { ids.contains($0.layer) } ?? true ? stroke : stroke.released })
        let added = PageStack.adding(loose, moved, to: there.ink, there.layers), layers = added.layers.joined
        let rest = Ink(strokes: self.ink.strokes.filter { !strokes.contains($0.id) }).tasksSettled
        every[from].content = PlyContent(ink: rest, layers: self.layers.filter { !ids.contains($0.id) }.joined)
        every[to].content = PlyContent(ink: added.ink.settled(on: layers), layers: layers)
        return Self.made(of: every, active: plies?.active, near: from)
    }

    /// The same on `page`, a new one: what is on each as `copy` makes it, and
    /// every ply with an identity of its own, the lowest the page's.
    package func copied<Fault: Error>(onto page: PageID, _ copy: (PlyContent) throws(Fault) -> PlyContent) throws(Fault) -> PageRevision {
        guard let plies else {
            let own = try copy(content)
            return PageRevision(ink: own.ink, layers: own.layers)
        }
        var chosen: PlyID?, every: [(ply: Ply, content: PlyContent)] = []
        for (ply, content) in everyPly {
            let id = every.isEmpty ? PlyID(ownOf: page) : PlyID()
            if ply.id == plies.active { chosen = id }
            every.append((Ply(id: id, name: ply.name, isHidden: ply.isHidden, isLocked: ply.isLocked, seenThrough: ply.seenThrough), try copy(content)))
        }
        return PageRevision(every, chosen: chosen)
    }

    /// The page these make, written on `active` where that can be, and else on
    /// the nearest above the place `near` that can, or beneath it. With none
    /// that can, on a new one over them all.
    private static func made(of every: [(ply: Ply, content: PlyContent)], active: PlyID?, near: Int) -> PageRevision {
        let isOpen = { every[$0].ply.takesWriting }
        let at = every.indices.first { every[$0].ply.id == active && isOpen($0) }
            ?? (near..<max(near, every.count)).first(where: isOpen) ?? (0..<min(near, every.count)).last(where: isOpen)
        var others = Dictionary(uniqueKeysWithValues: every.map { ($0.ply.id, $0.content) }), plies = every.map(\.ply)
        guard let at else {
            let fresh = Ply(id: PlyID(), name: Ply.nextName(after: plies))
            plies.append(fresh)
            return PageRevision(ink: Ink(), layers: [], plies: PlyStack(plies: plies, active: fresh.id, others: others, isUnasked: true))
        }
        let own = every[at]
        others[own.ply.id] = nil
        return PageRevision(ink: own.content.ink, layers: own.content.layers, plies: PlyStack(plies: plies, active: own.ply.id, others: others, isUnasked: false))
    }

    // MARK: What shows

    /// What shows of the page beside the ply written on.
    package var beside: Beside {
        guard let plies, let at = plies.plies.firstIndex(where: { $0.id == plies.active }) else { return .none }
        func shown(_ part: ArraySlice<Ply>) -> [Beside.Shown] {
            part.compactMap { ply in
                guard !ply.isHidden, let content = plies.others[ply.id], !content.isEmpty else { return nil }
                return Beside.Shown(content: content, opacity: ply.opacity)
            }
        }
        return Beside(below: shown(plies.plies[..<at]), above: shown(plies.plies[(at + 1)...]), opacity: plies.plies[at].opacity)
    }

    /// Everything that shows as one ply, each on top of those beneath it in the
    /// order it has, for what reads the page and keeps none of it. The same
    /// each time it is asked for one page, whichever ply is written on.
    package var read: PlyContent { laid { $0.content } }

    /// The same for a place that has no plies, to be copied to it: the ink of
    /// one that is seen through is paler for it, and its layers are whole.
    package var flat: PlyContent {
        laid { ply in ply.opacity < 1 ? PlyContent(ink: ply.content.ink.thinned(to: ply.opacity), layers: ply.content.layers) : ply.content }
    }

    private func laid(_ made: (Beside.Shown) -> PlyContent) -> PlyContent {
        guard plies != nil else { return content }
        let beside = beside, own = content.isEmpty ? [] : [Beside.Shown(content: content, opacity: beside.opacity)]
        return (beside.below + own + beside.above).map(made).reduce(PlyContent()) { $1.laid(over: $0) }
    }
}

private extension PlyContent {
    /// All of it on top of `under`, in the order it has: every time in it moved
    /// past every one there.
    func laid(over under: PlyContent) -> PlyContent {
        let below = [under.ink.strokes.lazy.map(\.created).max(), under.layers.lazy.compactMap(\.raised).max()].compactMap(\.self).max()
        // Over nothing but layers beneath all ink there is no time to be past.
        guard let below else { return PlyContent(ink: ink, layers: (under.layers + layers).stacked) }
        let first = [ink.strokes.lazy.map(\.created).min(), layers.lazy.compactMap(\.raised).min()].compactMap(\.self).min()
        let shift = max(0, first.map { below + 2 - $0 } ?? 0)
        let lifted = layers.map { $0.withRaised($0.raised.map { $0 + shift } ?? below + 1) }
        let strokes = shift == 0 ? ink.strokes : ink.strokes.map { $0.timed(at: $0.created + shift) }
        return PlyContent(ink: Ink(strokes: under.ink.strokes + Ink(strokes: strokes).settled(on: lifted).strokes), layers: under.layers + lifted)
    }
}

/// What shows of a page beside the ply that is written on, which looks at it
/// and changes none of it.
package struct Beside: Sendable, Equatable {
    /// One that is in sight, with something on it.
    package struct Shown: Sendable, Equatable {
        package let content: PlyContent
        package let opacity: Double

        package init(content: PlyContent, opacity: Double) {
            self.content = content
            self.opacity = opacity
        }
    }

    /// From the lowest, those beneath it and those above.
    package let below: [Shown]
    package let above: [Shown]
    /// That of the one written on.
    package let opacity: Double

    package init(below: [Shown], above: [Shown], opacity: Double) {
        self.below = below
        self.above = above
        self.opacity = opacity
    }

    /// A page with no plies, or with none in sight and nothing seen through.
    package static let none = Beside(below: [], above: [], opacity: 1)

    /// All their ink.
    package var strokes: [InkStroke] { (below + above).flatMap(\.content.ink.strokes) }

    /// Their layers and `own` between them, from the lowest.
    package func layers(around own: [Layer]) -> [Layer] {
        self == .none ? own : below.flatMap(\.content.layers) + own + above.flatMap(\.content.layers)
    }

    /// The same with `change` made to the layers of each.
    package func mapping(_ change: ([Layer]) -> [Layer]) -> Beside {
        guard self != .none else { return self }
        func changed(_ shown: Shown) -> Shown { Shown(content: PlyContent(ink: shown.content.ink, layers: change(shown.content.layers)), opacity: shown.opacity) }
        return Beside(below: below.map(changed), above: above.map(changed), opacity: opacity)
    }
}

/// Another ply is written on than was, and the page's picture is of before:
/// what a canvas draws until the next one, so that no stroke is gone from it
/// for a moment and none is there twice.
package struct PlyCrossing: Sendable, Equatable {
    /// Ink that is on another ply now and in no picture yet.
    package let staying: Ink
    /// The strokes of the one written on now that are in the picture there is.
    package let pictured: Set<StrokeID>
    package let layers: [Layer]
    package let beside: Beside

    /// To `page`, where the picture there is has `drawn` beside the ink.
    package init(to page: PageRevision, over drawn: Beside) {
        let beside = page.beside, held = Set(drawn.strokes.map(\.id))
        staying = Ink(strokes: beside.strokes.filter { !held.contains($0.id) }).inOrder
        pictured = held.intersection(page.ink.strokes.map(\.id))
        layers = page.layers
        self.beside = beside
    }

    private init(staying: Ink, pictured: Set<StrokeID>, layers: [Layer], beside: Beside) {
        self.staying = staying
        self.pictured = pictured
        self.layers = layers
        self.beside = beside
    }

    /// The same with the layers as the screen shows them.
    package func showing(_ change: ([Layer]) -> [Layer]) -> PlyCrossing {
        PlyCrossing(staying: staying, pictured: pictured, layers: change(layers), beside: beside.mapping(change))
    }

    /// What is drawn for `ink`, the page's own.
    package func drawn(_ ink: Ink) -> Ink {
        Ink(strokes: staying.strokes + ink.strokes.filter { !pictured.contains($0.id) }).inOrder
    }
}

private extension Ink {
    /// The same strokes in colors seen through as `opacity` has it.
    func thinned(to opacity: Double) -> Ink {
        Ink(strokes: strokes.map { stroke in
            let color = stroke.pen.color
            return stroke.recolored(RGBA8(red: color.red, green: color.green, blue: color.blue, alpha: UInt8((Double(color.alpha) * opacity).rounded())))
        }).tasksSettled
    }
}
