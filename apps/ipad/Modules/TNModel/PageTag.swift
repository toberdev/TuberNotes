import Foundation

/// A tag's identity, which comes from the word it was first made as and is
/// never minted: two iPads that type one new word make one tag
/// (`Docs/Contract.md`, *A tag is a word the library has, and a mark on a
/// page*).
package struct TagID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }

    /// The tag made as `word`, the `turn`th time the library makes one of it:
    /// after the first was renamed or deleted, the same word is another tag.
    /// There is no other way to make one.
    package init(of word: String, turn: Int = 0) {
        raw = .named("tubernotes tag/\(TagName.key(word))/\(turn)")
    }
}

package enum TagName {
    /// The longest one takes.
    package static let longest = 30

    /// `typed` as a tag's name: on one line, with no # before it, which a
    /// tag is drawn without; nil when there is nothing in it.
    package static func clean(_ typed: String) -> String? {
        let words = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let name = String(words.drop { $0 == "#" || $0 == " " }.prefix(longest)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// What two names are the same tag by: not their capitals.
    package static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }
}

/// What a tag was called as it was put on a page. The page keeps it so that a
/// notebook in a library that never had the tag still says what it is; one
/// the library has is called what the library calls it.
package struct TagMark: Codable, Sendable, Hashable {
    package let name: String
    package let color: LabelColor

    package init(name: String, color: LabelColor) {
        self.name = name
        self.color = color
    }
}

/// The tags on a notebook's pages, or on a whiteboard's boards, wherever the
/// page is: in the list, in the trash, or not brought by a merge yet.
package struct PageTags: Sendable, Equatable {
    package private(set) var pages: [PageID: [TagID: TagMark]] = [:]

    package init(_ pages: [PageID: [TagID: TagMark]] = [:]) { self.pages = pages.filter { !$0.value.isEmpty } }

    package subscript(page: PageID) -> [TagID: TagMark] { pages[page] ?? [:] }

    package func putting(_ marks: [TagID: TagMark], on page: PageID) -> PageTags {
        var made = self
        made.pages[page] = self[page].merging(marks) { held, _ in held }
        if made.pages[page]?.isEmpty == true { made.pages[page] = nil }
        return made
    }

    package func taking(_ tags: Set<TagID>, off page: PageID) -> PageTags {
        var made = self
        let left = self[page].filter { !tags.contains($0.key) }
        made.pages[page] = left.isEmpty ? nil : left
        return made
    }

    package func without(_ page: PageID) -> PageTags {
        var made = self
        made.pages[page] = nil
        return made
    }
}

/// A tag as a person sees it.
package struct NoteTag: Sendable, Hashable, Identifiable {
    package let id: TagID
    package let name: String
    package let color: LabelColor
    /// Every identity it goes by: two tags that came to one name are one.
    package let ids: Set<TagID>

    package init(id: TagID, name: String, color: LabelColor, ids: Set<TagID>? = nil) {
        self.id = id
        self.name = name
        self.color = color
        self.ids = ids ?? [id]
    }

    package var key: String { TagName.key(name) }
    package var mark: TagMark { TagMark(name: name, color: color) }
}

/// Every tag the library has or had: what each is called now, and which were
/// deleted.
package struct LibraryTags: Sendable, Equatable {
    /// By identity; nil for one that was deleted.
    package let held: [TagID: TagMark?]
    /// The tags there are, by name.
    package let all: [NoteTag]

    package init(_ held: [TagID: TagMark?] = [:]) {
        self.held = held
        all = Self.gathered(held.compactMapValues { $0 })
    }

    /// One tag for each name, in the names' order.
    private static func gathered(_ marks: [TagID: TagMark]) -> [NoteTag] {
        Dictionary(grouping: marks, by: { TagName.key($0.value.name) }).values.map { same in
            // The same one on every iPad.
            let first = same.min { $0.key.raw.uuidString < $1.key.raw.uuidString }!
            return NoteTag(id: first.key, name: first.value.name, color: first.value.color, ids: Set(same.map(\.key)))
        }.sorted { a, b in
            switch a.name.localizedStandardCompare(b.name) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: a.id.raw.uuidString < b.id.raw.uuidString
            }
        }
    }

    /// The tags `marks` are: as the library calls them, none for one it
    /// deleted, and as the page does for one it never had.
    package func tags(for marks: [TagID: TagMark]) -> [NoteTag] {
        var found: [TagID: TagMark] = [:]
        for (id, mark) in marks {
            switch held[id] {
            case .some(.some(let now)): found[id] = now
            case .some(.none): break
            case .none: found[id] = mark
            }
        }
        return Self.gathered(found).map { tag in all.first { !$0.ids.isDisjoint(with: tag.ids) || $0.key == tag.key } ?? tag }
    }

    /// The tag called `name`, whatever its capitals.
    package func tag(named name: String) -> NoteTag? { all.first { $0.key == TagName.key(name) } }

    /// The tag a new `name` makes: an identity this library never had.
    package func new(named name: String) -> NoteTag {
        var turn = 0
        while held.keys.contains(TagID(of: name, turn: turn)) { turn += 1 }
        return NoteTag(id: TagID(of: name, turn: turn), name: name, color: .next(after: all.map(\.color)))
    }
}
