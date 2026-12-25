import Foundation
import TNModel

/// A page's plies as objects under it (`Docs/Format.md`): each its own, with
/// its layers and its strokes under it, and each thing said of it a field, so
/// that two iPads' changes to one page's meet without either losing one. The
/// page's own ply has an object too, and what is on it stays under the page.
extension SpaceStore {
    /// A ply as the space has it.
    struct HeldPly {
        let id: PlyID
        /// Its object; nil for a page's own that was never given one.
        let object: SpaceNode?
        /// It, or for the page's own the page, and what is right under that,
        /// dead or alive.
        let nodes: [SpaceNode]
        let isOwn: Bool

        /// Whether something on it lives. It then does too, whatever another
        /// iPad did to it meanwhile.
        var holdsAnything: Bool { nodes.dropFirst().contains { $0.alive && $0.kind != Kind.ply } }
        var isShown: Bool { object?.alive == true || holdsAnything }
    }

    /// Every ply under `page`, dead ones too, from the lowest. Empty for a page
    /// nobody gave any.
    func heldPlies(in nodes: [SpaceNode], of page: PageID) throws(FormatFault) -> [HeldPly] {
        let objects = nodes.dropFirst().filter { $0.kind == Kind.ply }, own = PlyID(ownOf: page)
        guard !objects.isEmpty else { return [] }
        var plies: [HeldPly] = objects.contains { $0.id == own.raw } ? [] : [HeldPly(id: own, object: nil, nodes: nodes, isOwn: true)]
        for object in objects {
            guard object.id != own.raw else {
                plies.append(HeldPly(id: own, object: object, nodes: nodes, isOwn: true))
                continue
            }
            do { plies.append(HeldPly(id: PlyID(raw: object.id), object: object, nodes: try space.tree(object.id, includingDead: true, depth: 1), isOwn: false)) } catch { throw .space(error) }
        }
        return plies
    }

    /// Those of `held` the page has. With none but its own, and that one only
    /// what the page always had, it has none.
    static func shown(_ held: [HeldPly]) -> [HeldPly] {
        let shown = held.filter(\.isShown)
        return shown.allSatisfy { $0.isOwn && $0.object?.alive != true } ? [] : shown
    }

    /// What is said of one, or why that does not read.
    static func ply(_ held: HeldPly) -> Result<Ply, PageFault> {
        guard let fields = held.object?.fields else { return .success(Ply(id: held.id, name: Ply.firstName)) }
        func refused(_ what: String) -> Result<Ply, PageFault> { .failure(.pageFileUnreadable("ply \(held.id): \(what)")) }
        guard let name = fields[Field.name].flatMap({ String(bytes: $0, encoding: .utf8) }) else { return refused("name") }
        for field in [Field.hidden, Field.locked] where fields[field] != nil && fields[field] != Data([1]) { return refused(field) }
        let seenThrough = fields[Field.seenThrough]
        guard seenThrough.map({ $0.count == 1 && $0.first != 0 }) ?? true else { return refused(Field.seenThrough) }
        let ply = Ply(
            id: held.id, name: name, isHidden: fields[Field.hidden] != nil, isLocked: fields[Field.locked] != nil,
            seenThrough: seenThrough.flatMap(\.first).map(Int.init) ?? 0
        )
        return ply.fault.map(refused) ?? .success(ply)
    }

    static func fields(of ply: Ply) -> [String: Data] {
        var fields = [Field.name: Data(ply.name.utf8)]
        if ply.isHidden { fields[Field.hidden] = Data([1]) }
        if ply.isLocked { fields[Field.locked] = Data([1]) }
        if ply.seenThrough > 0 { fields[Field.seenThrough] = Data([UInt8(ply.seenThrough)]) }
        return fields
    }

    /// The ink that is on `plies` besides the page's own, by ply. `inks` is
    /// what is under the page: not what is under a dead ply, which is read by
    /// itself and added to it.
    func inks(on plies: [HeldPly], adding inks: inout [UUID: Data]) throws(SpaceFault) {
        for ply in plies where !ply.isOwn && ply.object?.alive == false { inks.merge(try space.inks(under: ply.id.raw)) { $1 } }
    }

    /// The sets that make the plies of `page` those of a save.
    static func plySets(_ plies: [Ply], of page: PageID, held: [HeldPly], into sets: inout SpaceSets) throws(SpaceFault) {
        guard !plies.isEmpty || held.contains(where: { $0.object?.alive == true }) else { return }
        let objects = Dictionary(uniqueKeysWithValues: held.compactMap { ply in ply.object.map { (ply.id, $0) } })
        for ply in plies {
            let node = objects[ply.id], fields = fields(of: ply)
            if node == nil { sets.kind(ply.id.raw, Kind.ply) }
            if node?.alive == false { sets.alive(ply.id.raw, true) }
            for name in [Field.name, Field.hidden, Field.locked, Field.seenThrough] where node?.fields[name] != fields[name] {
                sets.set(ply.id.raw, name, fields[name])
            }
        }
        let wanted = Set(plies.map(\.id))
        for ply in held where ply.object?.alive == true && !wanted.contains(ply.id) { sets.alive(ply.id.raw, false) }
        try sets.reorder(plies.map(\.id.raw), under: page.raw)
    }
}
