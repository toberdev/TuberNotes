import Foundation
import Observation
import TNFormat
import TNModel

package struct TemplateID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

/// A template a person saved: a value to copy into a page. No page says
/// which one it came from, so nothing done to one changes a page
/// (`Docs/Contract.md`, *A saved template is a value to copy*).
package struct SavedTemplate: Sendable, Equatable, Identifiable {
    package let id: TemplateID
    package let name: String
    package let paper: PageTemplate
    /// The size of the page its artwork was drawn for; nil without artwork,
    /// which goes on a page of any size.
    package let size: PageGeometry?
}

/// What a saved template prints, on its way in: the bytes, and the name the
/// paper gives them.
package struct TemplateAsset: Sendable, Equatable {
    package let ref: AssetRef
    package let data: Data

    package init(ref: AssetRef, data: Data) {
        self.ref = ref
        self.data = data
    }
}

/// The `template` field of a saved template's object.
package struct TemplateRecord: Codable, Sendable, Equatable {
    package let templateID: TemplateID
    /// Always a drawn one.
    package let paper: PageTemplate
    package let width: Double?
    package let height: Double?

    init(_ id: TemplateID, _ paper: PageTemplate, _ size: PageGeometry?) {
        templateID = id
        self.paper = paper
        width = size?.width
        height = size?.height
    }

    /// The page its artwork was drawn for, which one with artwork has and one
    /// without does not.
    func size() throws(FormatFault) -> PageGeometry? {
        guard paper.artwork != nil else {
            guard width == nil, height == nil else { throw .corruptJSON("a template with no artwork has a size") }
            return nil
        }
        guard let width, let height else { throw .missingKey(width == nil ? "width" : "height") }
        let size = PageGeometry(width: width, height: height)
        guard size.isWithinBounds else { throw .corruptJSON("a template's page is outside the bounds: \(width) by \(height)") }
        return size
    }
}

extension LibraryStore {
    /// The saved templates, the newest first.
    package func templates() async throws(LibraryError) -> [SavedTemplate] {
        try await space.libraryTemplates()
    }

    /// Saves `paper` under `name`. Artwork the library does not hold yet
    /// comes with its bytes, in `asset`.
    @discardableResult
    package func saveTemplate(_ paper: PageTemplate, named name: String, size: PageGeometry?, asset: TemplateAsset?) async throws(LibraryError) -> SavedTemplate {
        try await space.librarySaveTemplate(paper, named: name, size: size, asset: asset)
    }

    package func renameTemplate(_ id: TemplateID, to name: String) async throws(LibraryError) {
        try await space.libraryChangeTemplate(id, name: name, paper: nil)
    }

    package func changeTemplate(_ id: TemplateID, to paper: PageTemplate) async throws(LibraryError) {
        try await space.libraryChangeTemplate(id, name: nil, paper: paper)
    }

    package func deleteTemplate(_ id: TemplateID) async throws(LibraryError) {
        try await space.libraryDeleteTemplate(id)
    }

    /// Reads a saved template's artwork, for a picture of it and for the page
    /// it is put on.
    package var templateAssets: any AssetReading { TemplateAssets(space: space) }
}

private struct TemplateAssets: AssetReading {
    let space: SpaceStore
    func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { try await space.readTemplateAsset(ref) }
}

/// Field names (`Docs/Format.md`, *What the app's objects are*).
private enum TemplateField {
    static let template = "template"
    static let name = "name"
}

extension SpaceStore {
    package func readTemplateAsset(_ ref: AssetRef) throws(FormatFault) -> Data {
        do { return try fileSystem.readMapped(templateAssets.appendingPathComponent(ref.fileName)) } catch { throw Self.ioFault(error) }
    }

    /// One whose record does not read is passed over: it is refused alone,
    /// and stays where it is for a build that reads it.
    package func libraryTemplates() throws(LibraryError) -> [SavedTemplate] {
        let nodes: [SpaceNode]
        do { nodes = try space.tree(space.root, depth: 1) } catch { throw .format(.space(error)) }
        return nodes.dropFirst().filter { $0.kind == TemplateField.template }.reversed().compactMap { try? Self.template($0) }
    }

    private static func template(_ node: SpaceNode) throws(FormatFault) -> SavedTemplate {
        guard let bytes = node.fields[TemplateField.template] else { throw .missingKey(TemplateField.template) }
        let record = try Codecs.decodeStrict(TemplateRecord.self, from: bytes)
        guard record.templateID.raw == node.id else { throw .corruptJSON("template \(node.id) holds the record of \(record.templateID)") }
        return SavedTemplate(
            id: record.templateID, name: String(decoding: node.fields[TemplateField.name] ?? Data(), as: UTF8.self),
            paper: record.paper, size: try record.size()
        )
    }

    private func template(_ id: TemplateID) throws(LibraryError) -> SavedTemplate {
        guard let held = try libraryTemplates().first(where: { $0.id == id }) else { throw .itemNotFound("The template") }
        return held
    }

    package func librarySaveTemplate(_ paper: PageTemplate, named name: String, size: PageGeometry?, asset: TemplateAsset?) throws(LibraryError) -> SavedTemplate {
        do throws(FormatFault) {
            let id = TemplateID()
            let record = TemplateRecord(id, paper, size)
            _ = try record.size()
            if let artwork = paper.artwork {
                // Written before the record names it, as every asset is.
                if let asset {
                    guard asset.ref == artwork.asset else { throw .invalidWrite("a template's artwork came as \(asset.ref.fileName)") }
                    try writeTemplateAsset(asset)
                }
                _ = try readTemplateAsset(artwork.asset)
            }
            let body = try Codecs.encode(record), root = space.root
            do {
                try space.commit(scope: root) { sets in
                    sets.kind(id.raw, TemplateField.template)
                    sets.place(id.raw, under: root)
                    sets.set(id.raw, TemplateField.name, Data(name.utf8))
                    sets.set(id.raw, TemplateField.template, body)
                }
            } catch {
                throw .space(error)
            }
            return SavedTemplate(id: id, name: name, paper: paper, size: size)
        } catch {
            throw .format(error)
        }
    }

    /// Beside what the templates print, for an element's photos too.
    func writeTemplateAsset(_ asset: TemplateAsset) throws(FormatFault) {
        guard asset.data.count <= AssetBounds.maxBytes else {
            throw .invalidWrite("the artwork is larger than \(AssetBounds.maxBytes / (1024 * 1024)) MB")
        }
        let final = templateAssets.appendingPathComponent(asset.ref.fileName)
        do {
            try fileSystem.createDirectory(templateAssets)
            if try fileSystem.exists(final) { return }
            try fileSystem.writeAtomically(asset.data, to: final, syncing: templateAssets)
        } catch {
            throw Self.ioFault(error)
        }
    }

    /// Another name or another paper, whichever is given. A field given what
    /// it holds is not set.
    package func libraryChangeTemplate(_ id: TemplateID, name: String?, paper: PageTemplate?) throws(LibraryError) {
        let held = try template(id)
        do throws(FormatFault) {
            var body: Data?
            if let paper, paper != held.paper {
                let record = TemplateRecord(id, paper, paper.artwork == nil ? nil : held.size)
                _ = try record.size()
                body = try Codecs.encode(record)
            }
            do {
                try space.commit(scope: space.root) { sets in
                    if let name, name != held.name { sets.set(id.raw, TemplateField.name, Data(name.utf8)) }
                    if let body { sets.set(id.raw, TemplateField.template, body) }
                }
            } catch {
                throw .space(error)
            }
            if paper != nil { try dropArtwork(of: held) }
        } catch {
            throw .format(error)
        }
    }

    package func libraryDeleteTemplate(_ id: TemplateID) throws(LibraryError) {
        let held = try template(id)
        do { try space.commit(scope: space.root) { sets in sets.alive(id.raw, false) } } catch { throw .format(.space(error)) }
        do { try dropArtwork(of: held) } catch { throw .format(error) }
    }

    /// The artwork `held` had, gone from this device, unless a template
    /// still prints it or an element has it.
    private func dropArtwork(of held: SavedTemplate) throws(FormatFault) {
        guard let asset = held.paper.artwork?.asset else { return }
        try dropArtwork(among: [asset.fileName])
    }

    /// The artwork no saved template or element has any more, gone from this
    /// device: one deleted or changed on another came in.
    func dropUnprintedArtwork() throws(FormatFault) {
        let names: [String]
        do { names = try fileSystem.exists(templateAssets) ? fileSystem.list(templateAssets) : [] } catch { throw Self.ioFault(error) }
        try dropArtwork(among: names)
    }

    private func dropArtwork(among names: [String]) throws(FormatFault) {
        guard !names.isEmpty else { return }
        // Read raw: a template or an element this build cannot read may have one
        // too, and its record says so in the bytes.
        let nodes: [SpaceNode]
        do { nodes = try space.tree(space.root, depth: 1) } catch { throw .space(error) }
        let records = nodes.filter { $0.kind == TemplateField.template || $0.kind == ElementField.element }.flatMap(\.fields.values)
        for name in names where !records.contains(where: { $0.range(of: Data(name.utf8)) != nil }) {
            do { try fileSystem.remove(templateAssets.appendingPathComponent(name)) } catch { throw Self.ioFault(error) }
        }
    }
}

/// The saved templates as last read, and what a person does with them. Views
/// draw it; every change is the store's and then a read, so what is shown is
/// what is kept.
@MainActor @Observable
package final class TemplateShelf {
    @ObservationIgnored private let store: LibraryStore
    package private(set) var templates: [SavedTemplate] = []
    /// The last refusal, until it is seen.
    package var refusal: String?

    package init(store: LibraryStore) { self.store = store }

    package func reload() async {
        do { templates = try await store.templates() } catch { refusal = error.description }
    }

    /// The saved template a paper is, if it is one's to the last detail but
    /// for its date.
    package func holding(_ paper: PageTemplate) -> SavedTemplate? { templates.first { $0.paper.undated == paper.undated } }

    /// Whether what `paper` prints is here to be copied.
    package func holds(artworkOf paper: PageTemplate) -> Bool {
        paper.artwork.map { artwork in templates.contains { $0.paper.artwork?.asset == artwork.asset } } ?? true
    }

    /// What `paper` prints, to put beside a page that is given it.
    package func asset(of paper: PageTemplate) async -> TemplateAsset? {
        guard let ref = paper.artwork?.asset, let data = try? await store.templateAssets.readAsset(ref) else { return nil }
        return TemplateAsset(ref: ref, data: data)
    }

    @discardableResult
    package func save(_ paper: PageTemplate, named name: String, size: PageGeometry?, asset: TemplateAsset? = nil) async -> SavedTemplate? {
        await perform { () async throws(LibraryError) in
            try await store.saveTemplate(paper, named: Self.name(name), size: paper.artwork == nil ? nil : size, asset: asset)
        }
    }

    package func duplicate(_ template: SavedTemplate) async {
        await save(template.paper, named: "\(template.name) copy", size: template.size)
    }

    package func rename(_ template: SavedTemplate, to name: String) async {
        await perform { () async throws(LibraryError) in try await store.renameTemplate(template.id, to: Self.name(name)) }
    }

    package func change(_ template: SavedTemplate, to paper: PageTemplate) async {
        await perform { () async throws(LibraryError) in try await store.changeTemplate(template.id, to: paper) }
    }

    package func delete(_ template: SavedTemplate) async {
        await perform { () async throws(LibraryError) in try await store.deleteTemplate(template.id) }
    }

    @discardableResult
    private func perform<Made>(_ act: () async throws(LibraryError) -> Made) async -> Made? {
        refusal = nil
        var made: Made?
        do { made = try await act() } catch { refusal = error.description }
        await reload()
        return made
    }

    /// What a template is called: the name typed, its ends trimmed, or what a
    /// new one is called when that leaves nothing.
    package static let unnamed = "My template"
    private static func name(_ typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? unnamed : trimmed
    }
}
