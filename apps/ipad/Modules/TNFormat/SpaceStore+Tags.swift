import Foundation
import TNModel

/// The library's tags, in its own scope (`Docs/Format.md`, *What the app's
/// objects are*). Which page has which is the page's.
extension SpaceStore {
    /// Every tag there is or was. One that does not read is passed over, and
    /// stays where it is for a build that reads it.
    package func libraryTags() throws(FormatFault) -> LibraryTags {
        LibraryTags(try tagNodes().mapValues { node in node.alive ? Self.mark(of: node) : nil })
    }

    /// `tag`, in the library if it wasn't: nothing for one it has.
    package func keepTag(_ tag: NoteTag) throws(FormatFault) {
        try changeTag([tag.id], name: tag.name, color: tag.color, unlessHeld: true)
    }

    /// Another name or another color for the tag these identities are. One
    /// that only a page knew of is the library's from here on.
    package func changeTag(_ ids: Set<TagID>, name: String?, color: LabelColor?, as known: TagMark) throws(FormatFault) {
        try changeTag(ids, name: name ?? known.name, color: color ?? known.color, unlessHeld: false)
    }

    /// The tag these identities are, gone from the library and so from every
    /// page. No page is written.
    package func deleteTag(_ ids: Set<TagID>) throws(FormatFault) {
        let held = try tagNodes()
        try commitTags { sets in
            for id in ids.sorted(by: Self.inOrder) where held[id]?.alive != false {
                if held[id] == nil { Self.make(id, under: self.space.root, into: &sets) }
                sets.alive(id.raw, false)
            }
        }
    }

    private func changeTag(_ ids: Set<TagID>, name: String, color: LabelColor, unlessHeld: Bool) throws(FormatFault) {
        let held = try tagNodes(), root = space.root
        try commitTags { sets in
            for id in ids.sorted(by: Self.inOrder) {
                let node = held[id]
                if node != nil, unlessHeld { continue }
                if node == nil { Self.make(id, under: root, into: &sets) }
                for (field, value) in [(Field.name, Data(name.utf8)), (Field.color, Data(color.rawValue.utf8))] where node?.fields[field] != value {
                    sets.set(id.raw, field, value)
                }
            }
        }
    }

    private static func make(_ id: TagID, under root: UUID, into sets: inout SpaceSets) {
        sets.kind(id.raw, Kind.tag)
        sets.place(id.raw, under: root)
    }

    private static func inOrder(_ a: TagID, _ b: TagID) -> Bool { a.raw.uuidString < b.raw.uuidString }

    private static func mark(of node: SpaceNode) -> TagMark? {
        guard let name = node.fields[Field.name].flatMap({ String(data: $0, encoding: .utf8) }), !name.isEmpty else { return nil }
        return TagMark(name: name, color: LabelColor(rawValue: node.fields[Field.color].map { String(decoding: $0, as: UTF8.self) } ?? ""))
    }

    /// The tags' objects that read, dead ones too.
    private func tagNodes() throws(FormatFault) -> [TagID: SpaceNode] {
        let nodes: [SpaceNode]
        do { nodes = try space.tree(space.root, includingDead: true, depth: 1) } catch { throw .space(error) }
        return Dictionary(nodes.dropFirst().filter { $0.kind == Kind.tag && (!$0.alive || Self.mark(of: $0) != nil) }.map { (TagID(raw: $0.id), $0) }) { first, _ in first }
    }

    private func commitTags(_ body: (inout SpaceSets) -> Void) throws(FormatFault) {
        do { try space.commit(scope: space.root) { sets in body(&sets) } } catch { throw .space(error) }
    }

    // MARK: On a page

    /// The field that says a page has `tag`.
    static func field(of tag: TagID) -> String { Field.tag + tag.raw.uuidString.lowercased() }

    /// The tags `node`, a page's or a board's, has. A mark that does not read
    /// is passed over, and left as it is held.
    static func marks(on node: SpaceNode) -> [TagID: TagMark] {
        var marks: [TagID: TagMark] = [:]
        for (field, value) in node.fields where field.hasPrefix(Field.tag) {
            guard let id = UUID(uuidString: String(field.dropFirst(Field.tag.count))), let mark = try? Codecs.decodeStrict(TagMark.self, from: value),
                  Self.field(of: TagID(raw: id)) == field else { continue }
            marks[TagID(raw: id)] = mark
        }
        return marks
    }

    /// The sets that make the marks on `page` `marks`: one field for each tag
    /// put on or taken off, so that two devices that change one page's tags
    /// keep both changes. A mark that says the same is not written again.
    static func tagSets(_ marks: [TagID: TagMark], on page: UUID, held: SpaceNode?, into sets: inout SpaceSets) throws(SpaceFault) {
        let there = held.map(Self.marks(on:)) ?? [:]
        for id in marks.keys.sorted(by: inOrder) where there[id] != marks[id] { sets.set(page, field(of: id), try body(marks[id]!)) }
        for id in there.keys.sorted(by: inOrder) where marks[id] == nil { sets.set(page, field(of: id), nil) }
    }
}
