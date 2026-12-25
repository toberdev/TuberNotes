import CoreGraphics
import Foundation
import Observation
import TNFormat
import TNModel
import TNRender

package struct ElementID: BrandedID {
    package let raw: UUID
    package init(raw: UUID) { self.raw = raw }
}

/// Something a person saved to put on a page again: a value to copy. No page
/// says which one it came from, so nothing done to one changes a page
/// (`Docs/Contract.md`, *An element is a copy to put down again*).
package struct SavedElement: Sendable, Equatable, Identifiable {
    package let id: ElementID
    package let name: String
    package let drawing: ElementDrawing

    package init(id: ElementID, name: String, drawing: ElementDrawing) {
        self.id = id
        self.name = name
        self.drawing = drawing
    }
}

/// The `element` field of a saved element's object: its layers, in order, each
/// in a field of its own.
package struct ElementRecord: Codable, Sendable, Equatable {
    package let elementID: ElementID
    package let layers: [LayerID]
}

/// Field names (`Docs/Format.md`, *What the app's objects are*).
enum ElementField {
    static let element = "element"
    static let name = "name"
    static let ink = "ink"
    static let tasks = "tasks"
    static func layer(_ id: LayerID) -> String { "layer/\(id.raw.uuidString)" }
    static func ink(on holder: UUID) -> String { "ink/\(holder.uuidString)" }
}

extension LibraryStore {
    /// The saved elements, in the person's order: a new one first.
    package func elements() async throws(LibraryError) -> [SavedElement] { try await space.libraryElements() }

    /// Saves `drawing` under `name`, before the others. `assets` are the bytes
    /// of its photos and PDFs, by file name.
    @discardableResult
    package func saveElement(_ drawing: ElementDrawing, named name: String, assets: [String: Data]) async throws(LibraryError) -> SavedElement {
        try await space.librarySaveElement(drawing, named: name, assets: assets)
    }

    package func renameElement(_ id: ElementID, to name: String) async throws(LibraryError) { try await space.libraryRenameElement(id, to: name) }

    /// Puts one before another, or after them all.
    package func moveElement(_ id: ElementID, before other: ElementID?) async throws(LibraryError) { try await space.libraryMoveElement(id, before: other) }

    package func deleteElement(_ id: ElementID) async throws(LibraryError) { try await space.libraryDeleteElement(id) }

    /// The photos and PDFs `drawing` shows, to be put beside a page it goes on.
    package func assets(of drawing: ElementDrawing) async throws(LibraryError) -> [String: Data] {
        var assets: [String: Data] = [:]
        for asset in Set(drawing.layers.compactMap(\.payload.asset)) {
            do { assets[asset.fileName] = try await space.readTemplateAsset(asset) } catch { throw .format(error) }
        }
        return assets
    }
}

extension SpaceStore {
    /// As much as one may hold besides its pictures. All of them are read when
    /// the library's list is.
    package static let largestElement = 2 << 20

    private func elementNodes() throws(LibraryError) -> [SpaceNode] {
        do { return try space.tree(space.root, depth: 1).dropFirst().filter { $0.kind == ElementField.element } } catch { throw .format(.space(error)) }
    }

    /// One that does not read, for its record, a layer or its ink, is passed
    /// over: it is refused alone, and stays where it is for a build that reads
    /// it.
    package func libraryElements() throws(LibraryError) -> [SavedElement] {
        try elementNodes().compactMap { try? Self.element($0) }
    }

    private static func element(_ node: SpaceNode) throws(FormatFault) -> SavedElement {
        guard let bytes = node.fields[ElementField.element] else { throw .missingKey(ElementField.element) }
        let record = try Codecs.decodeStrict(ElementRecord.self, from: bytes)
        guard record.elementID.raw == node.id else { throw .corruptJSON("element \(node.id) holds the record of \(record.elementID)") }
        let drawing = try Self.drawing(record.layers, in: node, at: "")
        guard !drawing.isEmpty else { throw .corruptJSON("element \(node.id) has nothing in it") }
        return SavedElement(
            id: record.elementID, name: String(decoding: node.fields[ElementField.name] ?? Data(), as: UTF8.self),
            drawing: drawing
        )
    }

    // MARK: A drawing in fields

    /// A drawing kept in the fields of an object, each named after `place`: an
    /// element's, or one side of a flashcard.
    static func drawing(_ ids: [LayerID], in node: SpaceNode, at place: String) throws(FormatFault) -> ElementDrawing {
        func ink(_ field: String) throws(FormatFault) -> Ink? {
            guard let bytes = node.fields[place + field] else { return nil }
            switch InkEngine.decode(bytes) {
            case .success(let ink): return ink
            case .failure(let fault): throw .corruptJSON("\(node.kind) \(node.id) has ink that does not read: \(fault)")
            }
        }
        var layers: [Layer] = [], held: [InkHolder: Ink] = [:]
        for id in ids {
            guard let body = node.fields[place + ElementField.layer(id)] else { throw .missingKey(place + ElementField.layer(id)) }
            switch LayerFile.decode(body, expecting: id) {
            case .success(let layer): layers.append(layer)
            case .failure(let fault): throw .corruptJSON("\(node.kind) \(node.id) has a layer that does not read: \(fault)")
            }
        }
        for (id, holder) in layers.holders { held[holder] = try ink(ElementField.ink(on: id)) }
        // Without them its writing is writing.
        let tasks = node.fields[place + ElementField.tasks].flatMap { try? JSONDecoder().decode([PageTask].self, from: $0) } ?? []
        let whole = Ink.gathered(own: try ink(ElementField.ink) ?? Ink(), held: held, layers, tasks: tasks)
        return ElementDrawing(ink: whole.ink, layers: whole.layers)
    }

    /// The fields that keep `drawing`, but for its layers' order.
    static func fields(of drawing: ElementDrawing, at place: String) throws(FormatFault) -> [String: Data] {
        var fields: [String: Data] = [:]
        let filed = drawing.ink.filed(among: drawing.layers)
        if !filed.own.isEmpty { fields[place + ElementField.ink] = InkEngine.encode(filed.own) }
        for layer in drawing.layers {
            do { _ = try layer.validated() } catch { throw .invalidWrite("a saved layer is invalid: \(error)") }
            fields[place + ElementField.layer(layer.id)] = try LayerFile.encode(layer)
        }
        for (holder, ink) in filed.held where !ink.isEmpty { fields[place + ElementField.ink(on: holder.raw)] = InkEngine.encode(ink) }
        let tasks = drawing.ink.tasks(among: drawing.layers)
        if !tasks.isEmpty { fields[place + ElementField.tasks] = try Codecs.encode(tasks) }
        return fields
    }

    package func librarySaveElement(_ drawing: ElementDrawing, named name: String, assets: [String: Data]) throws(LibraryError) -> SavedElement {
        let id = ElementID()
        var fields: [String: Data]
        do { fields = try Self.fields(of: drawing, as: id) } catch { throw .format(error) }
        guard fields.values.reduce(0, { $0 + $1.count }) <= Self.largestElement else { throw .elementTooLarge }
        fields[ElementField.name] = Data(name.utf8)
        do throws(FormatFault) {
            // Written before the layers that name them, as every asset is.
            for asset in Set(drawing.layers.compactMap(\.payload.asset)) {
                if let bytes = assets[asset.fileName] { try writeTemplateAsset(TemplateAsset(ref: asset, data: bytes)) }
                _ = try readTemplateAsset(asset)
            }
        } catch {
            throw .format(error)
        }
        let root = space.root, order = [id.raw] + (try elementNodes().map(\.id)), all = fields.sorted { $0.key < $1.key }
        try commitLibrary { sets throws(SpaceFault) in
            sets.kind(id.raw, ElementField.element)
            try sets.reorder(order, under: root)
            for (field, value) in all { sets.set(id.raw, field, value) }
        }
        return SavedElement(id: id, name: name, drawing: drawing)
    }

    private static func fields(of drawing: ElementDrawing, as id: ElementID) throws(FormatFault) -> [String: Data] {
        guard !drawing.isEmpty else { throw .invalidWrite("an element with nothing in it") }
        var fields = try Self.fields(of: drawing, at: "")
        fields[ElementField.element] = try Codecs.encode(ElementRecord(elementID: id, layers: drawing.layers.map(\.id)))
        return fields
    }

    private func heldElement(_ id: ElementID) throws(LibraryError) -> SpaceNode {
        guard let node = try elementNodes().first(where: { $0.id == id.raw }) else { throw .itemNotFound("The element") }
        return node
    }

    package func libraryRenameElement(_ id: ElementID, to name: String) throws(LibraryError) {
        let bytes = Data(name.utf8)
        guard try heldElement(id).fields[ElementField.name] != bytes else { return }
        try commitLibrary { sets in sets.set(id.raw, ElementField.name, bytes) }
    }

    package func libraryMoveElement(_ id: ElementID, before other: ElementID?) throws(LibraryError) {
        _ = try heldElement(id)
        guard id != other else { return }
        let order = try elementNodes().map(\.id), root = space.root
        var next = order.filter { $0 != id.raw }
        next.insert(id.raw, at: other.flatMap { next.firstIndex(of: $0.raw) } ?? next.endIndex)
        guard next != order else { return }
        try commitLibrary { sets throws(SpaceFault) in try sets.reorder(next, under: root) }
    }

    package func libraryDeleteElement(_ id: ElementID) throws(LibraryError) {
        _ = try heldElement(id)
        try commitLibrary { sets in sets.alive(id.raw, false) }
        do { try dropUnprintedArtwork() } catch { throw .format(error) }
    }
}

/// The saved elements as last read, and what a person does with them, as
/// `TemplateShelf` is for templates.
@MainActor @Observable
package final class ElementShelf {
    @ObservationIgnored private let store: LibraryStore
    package private(set) var elements: [SavedElement] = []
    /// The last refusal, until it is seen.
    package var refusal: String?

    package init(store: LibraryStore) { self.store = store }

    // MARK: Pictures

    /// As long as a tile's is, in pixels.
    package static let pictureSide = 288
    @ObservationIgnored private lazy var renderer = Renderer(assets: store.templateAssets)
    /// What is in one never changes, so neither does its picture.
    @ObservationIgnored private let pictures: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.countLimit = 120
        return cache
    }()

    private static func key(_ element: SavedElement, _ appearance: PageAppearance) -> NSString {
        "\(element.id.raw.uuidString) \(appearance.isDark)" as NSString
    }

    package func heldPicture(of element: SavedElement, appearance: PageAppearance) -> CGImage? {
        pictures.object(forKey: Self.key(element, appearance))
    }

    package func picture(of element: SavedElement, appearance: PageAppearance) async -> CGImage? {
        if let held = heldPicture(of: element, appearance: appearance) { return held }
        guard let made = await renderer.picture(of: element.drawing, side: Self.pictureSide, appearance: appearance) else { return nil }
        pictures.setObject(made, forKey: Self.key(element, appearance))
        return made
    }

    package func reload() async {
        do { elements = try await store.elements() } catch { refusal = error.description }
    }

    package func assets(of element: SavedElement) async -> [String: Data]? {
        do { return try await store.assets(of: element.drawing) } catch {
            refusal = error.description
            return nil
        }
    }

    @discardableResult
    package func save(_ drawing: ElementDrawing, named name: String, assets: [String: Data]) async -> SavedElement? {
        await perform { () async throws(LibraryError) in try await store.saveElement(drawing, named: Self.name(name), assets: assets) }
    }

    package func rename(_ element: SavedElement, to name: String) async {
        await perform { () async throws(LibraryError) in try await store.renameElement(element.id, to: Self.name(name)) }
    }

    package func move(_ id: ElementID, before other: ElementID?) async {
        await perform { () async throws(LibraryError) in try await store.moveElement(id, before: other) }
    }

    package func delete(_ element: SavedElement) async {
        await perform { () async throws(LibraryError) in try await store.deleteElement(element.id) }
    }

    @discardableResult
    private func perform<Made>(_ act: () async throws(LibraryError) -> Made) async -> Made? {
        refusal = nil
        var made: Made?
        do { made = try await act() } catch { refusal = error.description }
        await reload()
        return made
    }

    /// What one is called: the name typed, its ends trimmed, or this when that
    /// leaves nothing.
    package static let unnamed = "My element"
    private static func name(_ typed: String) -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? unnamed : trimmed
    }
}
