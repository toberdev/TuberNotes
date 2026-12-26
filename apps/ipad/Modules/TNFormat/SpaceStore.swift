import Foundation
import TNCore
import TNModel

/// The library's one store: its space, `Library.tnspace`, and the assets
/// beside it, `Assets/<NotebookID>/`. The only writer of either. Every
/// notebook's `NotebookStore` and the library's `LibraryStore` reach their
/// bytes through this one actor, so one connection holds the database and
/// each request is one turn of it (`Docs/Format.md`).
///
/// A save is one patch, committed in one transaction: there are no phases
/// to order and nothing half written to find after a crash. Nothing is
/// deleted by a save; a notebook's patches go only when the library drops
/// it for good.
package actor SpaceStore {
    package nonisolated let base: URL
    package nonisolated let fileSystem: any PackageFileSystem
    /// The database. Not `Sendable`: it is used only from inside this actor,
    /// by this file and by the library's extension of it.
    package let space: Space

    package nonisolated var spaceURL: URL { base.appendingPathComponent("Library.tnspace") }
    package nonisolated var assetsRoot: URL { base.appendingPathComponent("Assets", isDirectory: true) }

    package init(base: URL, fileSystem: any PackageFileSystem = PosixFileSystem()) throws(FormatFault) {
        self.base = base
        self.fileSystem = fileSystem
        do {
            try fileSystem.createDirectory(base)
            try fileSystem.createDirectory(base.appendingPathComponent("Assets", isDirectory: true))
        } catch {
            throw Self.ioFault(error)
        }
        do {
            space = try Space(at: base.appendingPathComponent("Library.tnspace"))
        } catch {
            throw .space(error)
        }
    }

    /// A store of nothing yet, in memory alone, its assets with it: where a
    /// document is written to be sent, and where one that came in is read
    /// before the library sees any of it. It is gone when it is let go.
    init() throws(FormatFault) {
        base = URL(fileURLWithPath: "/", isDirectory: true)
        fileSystem = MemoryFiles()
        do { space = try Space(at: nil) } catch { throw .space(error) }
    }

    package static func ioFault(_ error: any Error) -> FormatFault {
        if let fault = error as? FormatFault { return fault }
        if let error = error as? FileSystemError { return .io(error) }
        return .invalidWrite("\(error)")
    }

    // MARK: Field names (Docs/Format.md, *What the app's objects are*)

    package enum Kind {
        package static let notebook = DocumentKind.notebook.rawValue
        package static let page = "page"
        package static let layer = "layer"
        package static let whiteboard = DocumentKind.whiteboard.rawValue
        package static let board = "board"
        package static let tile = "tile"
        package static let recording = "recording"
        package static let tab = "tab"
        package static let tag = "tag"
        package static let row = "row"
        package static let column = "column"
        package static let cell = "cell"
        package static let ply = "ply"
        package static let aside = "aside"
    }

    package enum Field {
        package static let created = "created"
        package static let appearance = "appearance"
        package static let page = "page"
        package static let bookmark = "bookmark"
        package static let inked = "inked"
        package static let trashed = "trashed"
        package static let name = "name"
        package static let layer = "layer"
        package static let board = "board"
        package static let tile = "tile"
        package static let recording = "recording"
        package static let transcript = "transcript"
        package static let color = "color"
        package static let at = "at"
        /// And the tag's identity after it: a page has a field for each.
        package static let tag = "tag/"
        /// And a task's identity after either: which strokes it is made of,
        /// and the day it is due.
        package static let task = "task/"
        package static let due = "due/"
        package static let row = "row"
        package static let column = "column"
        package static let cell = "cell"
        package static let words = "words"
        package static let hidden = "hidden"
        package static let locked = "locked"
        package static let seenThrough = "seen-through"
    }

    /// What a page in the notebook's trash carries over a page that is only
    /// dead: when it was moved, and the page it followed.
    struct TrashMark: Codable, Equatable {
        let trashed: Date
        let after: PageID?
    }

    /// A date as its eight bytes, so it reads back exactly.
    package static func encode(_ date: Date) -> Data {
        withUnsafeBytes(of: date.timeIntervalSinceReferenceDate.bitPattern.littleEndian) { Data($0) }
    }

    package static func decodeDate(_ data: Data?) -> Date? {
        guard let data, data.count == 8 else { return nil }
        let bits = data.reduce(UInt64(0)) { $0 >> 8 | UInt64($1) << 56 }
        return Date(timeIntervalSinceReferenceDate: Double(bitPattern: bits))
    }

    // MARK: Assets

    package nonisolated func assetsDirectory(of notebook: NotebookID) -> URL {
        assetsRoot.appendingPathComponent(notebook.raw.uuidString, isDirectory: true)
    }

    package nonisolated func assetURL(_ ref: AssetRef, of notebook: NotebookID) -> URL {
        assetsDirectory(of: notebook).appendingPathComponent(ref.fileName)
    }

    /// What the saved templates print: the library's own, apart from every
    /// notebook's, so nothing that is done to a notebook reaches it.
    package nonisolated var templateAssets: URL { assetsRoot.appendingPathComponent("Templates", isDirectory: true) }

    private func assetExists(_ ref: AssetRef, of notebook: NotebookID) throws(FormatFault) -> Bool {
        do { return try fileSystem.exists(assetURL(ref, of: notebook)) } catch { throw Self.ioFault(error) }
    }

    /// Assets are immutable and written at import, before any layer names
    /// them. Writing an asset that exists is a no-op.
    package func writeAsset(_ data: Data, _ ref: AssetRef, of notebook: NotebookID) throws(FormatFault) {
        try writeAsset(data, ref, in: assetsDirectory(of: notebook))
    }

    func writeAsset(_ data: Data, _ ref: AssetRef, in directory: URL) throws(FormatFault) {
        guard data.count <= AssetBounds.maxBytes else {
            throw .invalidWrite("asset \(ref.fileName) is larger than \(AssetBounds.maxBytes / (1024 * 1024)) MB")
        }
        let final = directory.appendingPathComponent(ref.fileName)
        do {
            try fileSystem.createDirectory(directory)
            if try fileSystem.exists(final) { return }
            try fileSystem.writeAtomically(data, to: final, syncing: directory)
        } catch {
            throw Self.ioFault(error)
        }
    }

    /// Mapped, never copied: an asset is written once and never rewritten
    /// in place, so the mapping never sees its bytes change.
    package func readAsset(_ ref: AssetRef, of notebook: NotebookID) throws(FormatFault) -> Data {
        do { return try fileSystem.readMapped(assetURL(ref, of: notebook)) } catch { throw Self.ioFault(error) }
    }

    // MARK: Notebooks

    /// A new notebook, its pages blank: one patch in its own scope.
    package func createNotebook(_ index: NotebookIndex) throws(FormatFault) {
        let intended: NotebookIndex
        do { intended = try index.validated() } catch { throw .indexInvalid(error) }
        guard try root(of: intended.notebookID) == nil else { throw .invalidWrite("document \(intended.notebookID) exists") }
        guard intended.trash.isEmpty else { throw .invalidWrite("a new notebook with pages in its trash") }
        let scope = intended.notebookID.raw
        do {
            try space.commit(scope: scope) { sets throws(SpaceFault) in
                sets.kind(scope, Kind.notebook)
                sets.set(scope, Field.created, Self.encode(intended.createdAt))
                if let appearance = Self.encode(intended.appearance) { sets.set(scope, Field.appearance, appearance) }
                for record in intended.pages {
                    sets.kind(record.id.raw, Kind.page)
                    sets.set(record.id.raw, Field.page, try Self.body(record))
                    if let mark = intended.bookmarks.first(where: { $0.page == record.id }) {
                        sets.set(record.id.raw, Field.bookmark, Data(mark.title.utf8))
                    }
                    try Self.tagSets(intended.tags[record.id], on: record.id.raw, held: nil, into: &sets)
                }
                try sets.reorder(intended.pageIDs.map(\.raw), under: scope)
                Self.tabSets(intended.tabs, held: [:], under: scope, into: &sets)
            }
        } catch {
            throw .space(error)
        }
    }

    static func body(_ record: some Encodable) throws(SpaceFault) -> Data {
        do { return try Codecs.encode(record) } catch { throw .field }
    }

    /// A document's own object, or `nil` if the space holds none.
    func root(of document: NotebookID) throws(FormatFault) -> SpaceNode? {
        do { return try space.tree(document.raw, depth: 0).first } catch { throw .space(error) }
    }

    /// A notebook's own appearance as its field holds it: the word, or no
    /// field at all for a notebook that follows the pages' setting.
    package static func encode(_ appearance: PageAppearance?) -> Data? {
        appearance.map { Data($0.rawValue.utf8) }
    }

    /// The field read back. Anything but the two words is an index this
    /// build cannot read, and refuses the notebook.
    package static func decodeAppearance(_ data: Data?) throws(FormatFault) -> PageAppearance? {
        guard let data else { return nil }
        guard let word = String(data: data, encoding: .utf8), let appearance = PageAppearance(rawValue: word) else {
            throw .unknownAppearance(String(decoding: data, as: UTF8.self))
        }
        return appearance
    }

    /// When the notebook was last saved, or `nil` if it never was.
    package func modified(_ notebook: NotebookID) throws(FormatFault) -> Date? {
        try lastSave(of: notebook)?.time
    }

    /// The same, with the mark that says whether the notebook is as it was.
    package func lastSave(of notebook: NotebookID) throws(FormatFault) -> LastSave? {
        do { return try space.lastSave(in: notebook.raw) } catch { throw .space(error) }
    }

    private static func body(_ mark: TrashMark) throws(SpaceFault) -> Data {
        do { return try Codecs.encode(mark) } catch { throw .field }
    }

    /// The index: the notebook's pages in order, with their geometry, paper
    /// and marks, and the pages in its trash. A dead page without the
    /// trash's mark is one nothing brings back but an undo, and is passed
    /// over. Stats each page's paper asset; reads no page.
    package func load(_ notebook: NotebookID) throws(FormatFault) -> LoadedNotebook {
        let nodes: [SpaceNode]
        do { nodes = try space.tree(notebook.raw, includingDead: true, depth: 1) } catch { throw .space(error) }
        guard let top = nodes.first, top.kind == Kind.notebook, top.alive else { throw .noPackage }
        guard let createdAt = Self.decodeDate(top.fields[Field.created]) else { throw .missingKey(Field.created) }
        let appearance = try Self.decodeAppearance(top.fields[Field.appearance])
        var pages: [PageRecord] = []
        var bookmarks: [PageBookmark] = []
        let tabs = nodes.dropFirst().filter(\.alive).compactMap(Self.sideTab)
        var trash: [TrashedPage] = [], tags: [PageID: [TagID: TagMark]] = [:]
        for node in nodes.dropFirst() where node.kind == Kind.page && (node.alive || node.fields[Field.trashed] != nil) {
            guard let body = node.fields[Field.page] else { throw .missingKey(Field.page) }
            let record = try Codecs.decodeStrict(PageRecord.self, from: body)
            guard record.id.raw == node.id else { throw .corruptJSON("page \(node.id) holds the record of \(record.id)") }
            let title = node.fields[Field.bookmark].map { String(decoding: $0, as: UTF8.self) }
            tags[record.id] = Self.marks(on: node)
            if !node.alive, let mark = node.fields[Field.trashed] {
                let mark = try Codecs.decodeStrict(TrashMark.self, from: mark)
                trash.append(TrashedPage(record: record, bookmark: title, after: mark.after, trashed: mark.trashed))
                continue
            }
            pages.append(record)
            if let title { bookmarks.append(PageBookmark(page: record.id, title: title)) }
        }
        trash.sort { $0.trashed < $1.trashed }
        let index: NotebookIndex
        do {
            index = try NotebookIndex(
                notebookID: notebook, createdAt: createdAt, pages: pages, bookmarks: bookmarks, tabs: tabs, tags: PageTags(tags), trash: trash, appearance: appearance
            ).validated()
        } catch {
            throw .indexInvalid(error)
        }
        var faults: [PageID: [PageFault]] = [:]
        for record in index.pages + index.trash.map(\.record) {
            guard let asset = record.paperAsset else { continue }
            do {
                if try !fileSystem.exists(assetURL(asset, of: notebook)) {
                    faults[record.id, default: []].append(.paperAssetMissing(asset.fileName))
                }
            } catch {
                faults[record.id, default: []].append(.pageFileUnreadable("paper asset \(asset.fileName): \(error)"))
            }
        }
        return LoadedNotebook(index: index, pageFaults: faults)
    }

    /// One page: its layers bottom to top, and its ink as the engine's
    /// bytes. A layer that does not read, or names an asset that is not
    /// there, refuses the page by name; the rest of the notebook opens. A
    /// page in the trash reads as it did when it was moved there.
    package func loadPage(_ page: PageID, of notebook: NotebookID) throws(FormatFault) -> PageBytes {
        func refused(_ fault: PageFault) -> PageBytes {
            PageBytes(file: .empty(pageID: page), inkArchive: nil, layers: [], faults: [fault])
        }
        let nodes: [SpaceNode]
        do { nodes = try space.tree(page.raw, includingDead: true, depth: 1) } catch { throw .space(error) }
        guard let top = nodes.first, top.kind == Kind.page, top.alive || top.fields[Field.trashed] != nil else { return refused(.missingPageFile) }
        var faults: [PageFault] = []
        let (named, layers) = self.layers(in: nodes, of: notebook, &faults)
        let hasInk = top.fields[Field.inked] != nil
        let held = Self.shown(try heldPlies(in: nodes, of: page))
        var plies: [(ply: Ply, layers: [Layer])] = []
        for ply in held {
            switch Self.ply(ply) {
            case .success(let read): plies.append((read, ply.isOwn ? [] : self.layers(in: ply.nodes, of: notebook, &faults).read))
            case .failure(let fault): faults.append(fault)
            }
        }
        let all = layers + plies.flatMap(\.layers)
        var inks: [UUID: Data] = [:]
        if hasInk || !plies.isEmpty || all.contains(where: \.holdsInk) {
            do {
                inks = try space.inks(under: page.raw)
                try self.inks(on: held, adding: &inks)
            } catch {
                faults.append(.inkArchiveUndecodable("space: \(error.rawValue)"))
            }
        }
        let own = PlyID(ownOf: page)
        return PageBytes(
            file: PageFile(pageID: page, hasInk: hasInk, layers: named),
            inkArchive: hasInk ? inks[page.raw] : nil, layers: layers, faults: faults, held: Self.held(on: all, in: inks),
            plies: plies.map { PlyBytes(ply: $0.ply, layers: $0.layers, ink: $0.ply.id == own ? nil : inks[$0.ply.id.raw]) }, tasks: Self.tasks(on: top)
        )
    }

    /// What is written on each sticky note and in each cell among `layers`,
    /// and a fault for ink that does not read.
    func heldInk(on layers: [Layer], _ faults: inout [PageFault]) -> [InkHolder: Data] {
        var held: [InkHolder: Data] = [:]
        for layer in layers where layer.holdsInk {
            do {
                held.merge(Self.held(on: [layer], in: try space.inks(under: layer.id.raw))) { $1 }
            } catch {
                faults.append(.inkArchiveUndecodable("space: \(error.rawValue) on \(layer.id)"))
            }
        }
        return held
    }

    /// Of `inks`, what is under each of `layers` and their cells. One with
    /// nothing on it is not named.
    static func held(on layers: [Layer], in inks: [UUID: Data]) -> [InkHolder: Data] {
        let nothing = InkEngine.encode(Ink())
        var held: [InkHolder: Data] = [:]
        for layer in layers where layer.holdsInk {
            let holders = layer.table.map { $0.cells.map { InkHolder(layer: layer.id, cell: $0) } } ?? [InkHolder(layer: layer.id)]
            for holder in holders {
                if let ink = inks[holder.raw], ink != nothing { held[holder] = ink }
            }
        }
        return held
    }

    /// The living layers among `nodes`, a page's or a board's children, in
    /// their order, and a fault for each that does not read. A table left with
    /// no row or no column is not there.
    func layers(in nodes: [SpaceNode], of notebook: NotebookID, _ faults: inout [PageFault]) -> (named: [LayerID], read: [Layer]) {
        var layers: [Layer] = []
        var named: [LayerID] = []
        for node in nodes.dropFirst() where node.kind == Kind.layer && node.alive {
            let id = LayerID(raw: node.id)
            guard let body = node.fields[Field.layer] else {
                named.append(id)
                faults.append(.layerRefused(.fileMissing(id)))
                continue
            }
            let read: Result<Layer, LayerFault>
            do throws(FormatFault) {
                guard let found = try layer(id, body) else { continue }
                read = found
            } catch {
                read = .failure(.fileUnreadable(id, error.description))
            }
            named.append(id)
            switch read {
            case .success(let layer):
                if let asset = layer.payload.asset {
                    do {
                        guard try fileSystem.exists(assetURL(asset, of: notebook)) else {
                            faults.append(.layerRefused(.danglingAsset(id, asset)))
                            continue
                        }
                    } catch {
                        faults.append(.layerRefused(.fileUnreadable(id, "asset \(asset.fileName): \(error)")))
                        continue
                    }
                }
                layers.append(layer)
            case .failure(let fault):
                faults.append(.layerRefused(fault))
            }
        }
        return (named, layers)
    }

    /// One layer from its record, a table with its rows and columns. Nil for a
    /// table with none left of either.
    func layer(_ id: LayerID, _ body: Data) throws(FormatFault) -> Result<Layer, LayerFault>? {
        guard try Codecs.topLevelObject(of: body)["kind"] as? String == LayerKind.table.rawValue else { return LayerFile.decode(body, expecting: id) }
        guard let parts = try Self.table(heldTable(id.raw), of: id) else { return nil }
        return LayerFile.decode(body, expecting: id, parts: parts)
    }

    /// The pages of one save, and the index if it changed, as one patch. A
    /// page whose write is refused is left as it was and reported; the rest
    /// commit together. The index written names only pages the space holds
    /// once the patch lands: a new page whose write was refused is left out
    /// and reported omitted, and an index left with no page is withheld.
    package func save(_ batch: SaveBatch, of notebook: NotebookID) throws(FormatFault) -> SaveReport {
        var seen = Set<PageID>()
        for write in batch.pages {
            guard seen.insert(write.pageID).inserted else { throw .invalidWrite("page \(write.pageID) written twice in one batch") }
            guard batch.index.heldRecord(of: write.pageID) != nil else { throw .invalidWrite("page \(write.pageID) is not in the intended index") }
        }
        let asides = try plan(asides: batch.asides, in: batch.index)
        let intended: NotebookIndex
        do { intended = try batch.index.validated() } catch { throw .indexInvalid(error) }
        guard intended.notebookID == notebook else { throw .invalidWrite("an index of \(intended.notebookID) saved to \(notebook)") }
        guard let top = try root(of: notebook), top.kind == Kind.notebook else { throw .noPackage }

        var refusals: [PageID: PageRefusal] = [:]
        var planned: [PagePlan] = []
        for write in batch.pages {
            switch try plan(write, of: notebook) {
            case .failure(let refusal): refusals[write.pageID] = refusal
            case .success(let plan): planned.append(plan)
            }
        }
        var written: NotebookIndex?
        var omitted: Set<PageID> = []
        var withheld = false
        if batch.indexChanged {
            let held: [SpaceNode]
            do { held = try space.tree(notebook.raw, includingDead: true, depth: 1) } catch { throw .space(error) }
            let present = Set(held.dropFirst().filter { $0.kind == Kind.page }.map { PageID(raw: $0.id) })
                .union(planned.map(\.write.pageID))
            omitted = Set(intended.heldPageIDs).subtracting(present)
            let named = intended.withPages(intended.pages.filter { !omitted.contains($0.id) })
                .withTrash(intended.trash.filter { !omitted.contains($0.id) })
            if named.pages.isEmpty { withheld = true } else { written = named }
            if let written {
                do {
                    try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
                        try Self.indexSets(written, top: top, held: held, into: &sets)
                        for plan in planned { try Self.pageSets(plan, into: &sets) }
                        try Self.asideSets(asides, into: &sets)
                    }
                } catch {
                    throw .space(error)
                }
                return SaveReport(committed: Set(planned.map(\.write.pageID)), refusals: refusals, indexWritten: true, omitted: omitted, indexWithheld: false)
            }
        }
        do {
            try space.commit(scope: notebook.raw) { sets throws(SpaceFault) in
                for plan in planned { try Self.pageSets(plan, into: &sets) }
                try Self.asideSets(asides, into: &sets)
            }
        } catch {
            throw .space(error)
        }
        return SaveReport(committed: Set(planned.map(\.write.pageID)), refusals: refusals, indexWritten: false, omitted: [], indexWithheld: withheld)
    }

    /// A page's ink and layers. Its ink, its plies' and what is on its notes
    /// are one diff: one part refused refuses the save, since a stroke may have
    /// gone from one to another.
    private static func pageSets(_ plan: PagePlan, into sets: inout SpaceSets) throws(SpaceFault) {
        func put(_ ink: [(under: UUID, ink: Data)]) throws(SpaceFault) {
            let refusals = try sets.putInk(ink, within: plan.write.pageID.raw)
            if let fault = refusals.values.first(where: { $0 != .moved }) ?? refusals.values.first { throw fault }
        }
        if case .archive(let bytes) = plan.write.ink {
            try put([(plan.write.pageID.raw, bytes)] + plan.pliesInk + plan.heldInk)
            if plan.page?.fields[Field.inked] == nil {
                sets.set(plan.write.pageID.raw, Field.inked, Data([1]))
            }
        } else if !plan.deleted.isEmpty {
            try put(plan.pliesInk)
        }
        try plySets(plan.write.plies.map(\.ply), of: plan.write.pageID, held: plan.plies, into: &sets)
        try layerSets(plan, into: &sets)
    }

    package struct PagePlan {
        let write: PageWrite
        /// The page or the board as held, and its layers dead or alive, by
        /// identity, whichever ply each is on.
        let page: SpaceNode?
        let layers: [UUID: SpaceNode]
        let encoded: [LayerID: Data]
        /// Its tables as held, those this save writes or writes in.
        let tables: [LayerID: HeldTable]
        /// Cells with ink in the space and none in the write: rubbed out, or
        /// moved from.
        let emptied: [TableCell]
        /// Its plies as held, dead ones too.
        let plies: [HeldPly]

        /// Those the space has with something on them and the write does not.
        var deleted: [PlyID] {
            let wanted = Set(write.plies.map(\.ply.id))
            return plies.filter { !$0.isOwn && $0.isShown && !wanted.contains($0.id) }.map(\.id)
        }

        /// The ink on its plies but its own, for `SpaceSets.putInk`.
        var pliesInk: [(under: UUID, ink: Data)] {
            let nothing = InkEngine.encode(Ink())
            return write.plies.compactMap { ply in ply.ink.map { (ply.ply.id.raw, $0) } } + deleted.map { ($0.raw, nothing) }
        }

        /// The ink on its notes and in its cells, for `SpaceSets.putInk`.
        var heldInk: [(under: UUID, ink: Data)] {
            let nothing = InkEngine.encode(Ink())
            return (write.held.map { ($0.key.raw, $0.value) } + emptied.map { ($0.raw, nothing) }).sorted { $0.0.uuidString < $1.0.uuidString }
        }
    }

    func plan(_ write: PageWrite, of notebook: NotebookID) throws(FormatFault) -> Result<PagePlan, PageRefusal> {
        let file: PageFile
        do { file = try write.file.validated(expecting: write.pageID) } catch { return .failure(.invalidPageFile(error)) }
        let nodes: [SpaceNode]
        do { nodes = try space.tree(write.pageID.raw, includingDead: true, depth: 1) } catch { throw .space(error) }
        let page = nodes.first.flatMap { $0.kind == Kind.page || $0.kind == Kind.board ? $0 : nil }
        var layers: [UUID: SpaceNode] = [:]
        for node in nodes.dropFirst() where node.kind == Kind.layer { layers[node.id] = node }
        let plies = try heldPlies(in: nodes, of: write.pageID)
        for node in plies.lazy.filter({ !$0.isOwn }).flatMap({ $0.nodes.dropFirst() }) where node.kind == Kind.layer { layers[node.id] = node }
        if let fault = Self.fault(in: write) { return .failure(.invalidPageFile(fault)) }

        let written = Set(write.layerFiles.map(\.id)), all = Set(write.allLayers)
        for layer in write.allLayers where !written.contains(layer) {
            guard layers[layer.raw]?.fields[Field.layer] != nil else { return .failure(.layerFileMissing(layer)) }
        }
        var encoded: [LayerID: Data] = [:]
        for layer in write.layerFiles {
            guard all.contains(layer.id) else { return .failure(.layerNotInPage(layer.id)) }
            do { _ = try layer.validated() } catch { return .failure(.invalidLayer(error)) }
            if let asset = layer.payload.asset, try !assetExists(asset, of: notebook) {
                return .failure(.danglingAsset(layer.id, asset))
            }
            do { encoded[layer.id] = try LayerFile.encode(layer, apart: true) } catch { return .failure(.encodeFailed(error.description)) }
        }
        for (holder, bytes) in write.held {
            guard all.contains(holder.layer) else { return .failure(.layerNotInPage(holder.layer)) }
            if case .failure(let fault) = InkEngine.decode(bytes) { return .failure(.encodeFailed("ink on \(holder): \(fault)")) }
        }
        var tables: [LayerID: HeldTable] = [:], emptied: [TableCell] = []
        for id in Set(write.layerFiles.lazy.filter { $0.table != nil }.map(\.id)).union(write.held.keys.lazy.filter { $0.cell != nil }.map(\.layer)).union(write.tables) {
            let held = layers[id.raw] == nil ? HeldTable.none : try heldTable(id.raw)
            tables[id] = held
            // As this save leaves it, or as it is.
            guard write.tables.contains(id) else { continue }
            let written = write.layerFiles.first { $0.id == id }?.table
            guard let table = written == nil ? try Self.table(held, of: id) : written else { continue }
            emptied += Self.cells(of: table, in: held).filter { write.held[InkHolder(layer: id, cell: $0)] == nil }
        }
        switch write.ink {
        case .archive(let bytes):
            guard file.hasInk else { return .failure(.inkWithoutHasInk) }
            // Read before the patch is built, so bytes the engine refuses
            // refuse this page alone and never the whole save.
            if case .failure(let fault) = InkEngine.decode(bytes) { return .failure(.encodeFailed("ink: \(fault)")) }
            for ply in write.plies where ply.ply.id != PlyID(ownOf: write.pageID) {
                guard let ink = ply.ink else { return .failure(.encodeFailed("no ink was given for \(ply.ply.id)")) }
                if case .failure(let fault) = InkEngine.decode(ink) { return .failure(.encodeFailed("ink on \(ply.ply.id): \(fault)")) }
            }
        case .strokes:
            return .failure(.encodeFailed("a board's ink was given for a page"))
        case .unchanged:
            if file.hasInk, page?.fields[Field.inked] == nil { return .failure(.hasInkWithoutContainer) }
        }
        return .success(PagePlan(write: write, page: page, layers: layers, encoded: encoded, tables: tables, emptied: emptied, plies: plies))
    }

    /// Why a page's plies are none a page can have.
    private static func fault(in write: PageWrite) -> PageFault? {
        var plies = Set<PlyID>(), layers = Set<LayerID>()
        for ply in write.plies {
            if let fault = ply.ply.fault { return .pageFileUnreadable(fault) }
            guard plies.insert(ply.ply.id).inserted else { return .pageFileUnreadable("ply \(ply.ply.id) is there twice") }
        }
        return write.allLayers.first { !layers.insert($0).inserted }.map(PageFault.duplicateLayerID)
    }

    /// The sets that make the space's pages the index's: a new page is
    /// made, a deleted one dies and an undone delete lives again, one in the
    /// trash is dead and says so, a record or a mark that changed is set,
    /// and the order is mended with as few moves as it allows.
    private static func indexSets(_ intended: NotebookIndex, top: SpaceNode, held: [SpaceNode], into sets: inout SpaceSets) throws(SpaceFault) {
        let scope = intended.notebookID.raw
        if top.fields[Field.created] != encode(intended.createdAt) {
            sets.set(scope, Field.created, encode(intended.createdAt))
        }
        let appearance = encode(intended.appearance)
        if top.fields[Field.appearance] != appearance { sets.set(scope, Field.appearance, appearance) }
        let nodes = held
        var pages: [UUID: SpaceNode] = [:]
        for node in held.dropFirst() where node.kind == Kind.page { pages[node.id] = node }
        func write(_ record: PageRecord, bookmark: String?, trashed: Data?) throws(SpaceFault) {
            let id = record.id.raw
            let node = pages[id]
            if node == nil { sets.kind(id, Kind.page) }
            let body = try Self.body(record)
            if node?.fields[Field.page] != body { sets.set(id, Field.page, body) }
            let title = bookmark.map { Data($0.utf8) }
            if node?.fields[Field.bookmark] != title { sets.set(id, Field.bookmark, title) }
            if node?.fields[Field.trashed] != trashed { sets.set(id, Field.trashed, trashed) }
            try tagSets(intended.tags[record.id], on: id, held: node, into: &sets)
        }
        for record in intended.pages {
            try write(record, bookmark: intended.bookmarks.first { $0.page == record.id }?.title, trashed: nil)
            if pages[record.id.raw]?.alive == false { sets.alive(record.id.raw, true) }
        }
        for item in intended.trash {
            try write(item.record, bookmark: item.bookmark, trashed: try Self.body(TrashMark(trashed: item.trashed, after: item.after)))
            // One moved to the trash before it was ever saved has no place
            // yet, and a page is found by the notebook it is under.
            if pages[item.id.raw] == nil { sets.place(item.id.raw, under: scope) }
            if pages[item.id.raw]?.alive != false { sets.alive(item.id.raw, false) }
        }
        let held = Set(intended.heldPageIDs.map(\.raw))
        for (id, node) in pages.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where !held.contains(id) {
            if node.alive { sets.alive(id, false) }
            if node.fields[Field.trashed] != nil { sets.set(id, Field.trashed, nil) }
        }
        try sets.reorder(intended.pageIDs.map(\.raw), under: scope)
        tabSets(intended.tabs, held: Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) }), under: scope, into: &sets)
    }

    /// The side tab `node` is, or nil for one that is none or does not read,
    /// which is passed over and left as it is held.
    private static func sideTab(_ node: SpaceNode) -> SideTab? {
        guard node.kind == Kind.tab, let name = node.fields[Field.name].flatMap({ String(data: $0, encoding: .utf8) }), !name.isEmpty,
              let page = node.fields[Field.at].flatMap(UUID.init(sixteen:)) else { return nil }
        return SideTab(
            id: SideTabID(raw: node.id), name: name,
            color: LabelColor(rawValue: node.fields[Field.color].map { String(decoding: $0, as: UTF8.self) } ?? ""), page: PageID(raw: page)
        )
    }

    /// The sets that make the held side tabs `tabs`, a field each for what one
    /// says, so that two devices that change one tab each keep their change.
    private static func tabSets(_ tabs: [SideTab], held: [UUID: SpaceNode], under notebook: UUID, into sets: inout SpaceSets) {
        for tab in tabs {
            let id = tab.id.raw, node = held[id]
            if node == nil {
                sets.kind(id, Kind.tab)
                sets.place(id, under: notebook)
            }
            if node?.alive == false { sets.alive(id, true) }
            for (field, value) in [(Field.name, Data(tab.name.utf8)), (Field.color, Data(tab.color.rawValue.utf8)), (Field.at, tab.page.raw.sixteen)]
            where node?.fields[field] != value { sets.set(id, field, value) }
        }
        let wanted = Set(tabs.map(\.id.raw))
        for node in held.values.sorted(by: { $0.id.uuidString < $1.id.uuidString })
        where node.alive && !wanted.contains(node.id) && sideTab(node) != nil { sets.alive(node.id, false) }
    }

    /// The sets that make a page's layers the page file's and its plies', and
    /// its tasks those written.
    static func layerSets(_ plan: PagePlan, into sets: inout SpaceSets) throws(SpaceFault) {
        let page = plan.write.pageID.raw
        let layers = plan.write.allLayers, wanted = Set(layers.map(\.raw))
        for id in layers {
            let node = plan.layers[id.raw]
            if node == nil { sets.kind(id.raw, Kind.layer) }
            if node?.alive == false { sets.alive(id.raw, true) }
            if let body = plan.encoded[id], node?.fields[Field.layer] != body { sets.set(id.raw, Field.layer, body) }
        }
        for (id, held) in plan.tables.sorted(by: { $0.key.raw.uuidString < $1.key.raw.uuidString }) {
            let table = plan.write.layerFiles.first { $0.id == id }?.table
            if let table { try tableSets(table, of: id, held: held, into: &sets) }
            let cells = plan.write.held.keys.compactMap { $0.layer == id ? $0.cell : nil }.sorted { $0.raw.uuidString < $1.raw.uuidString }
            try inkCells(cells, of: table, held: held, into: &sets)
        }
        for (id, node) in plan.layers.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where node.alive && !wanted.contains(id) {
            sets.alive(id, false)
        }
        try sets.reorder(plan.write.file.layers.map(\.raw), under: page)
        for ply in plan.write.plies where !ply.layers.isEmpty { try sets.reorder(ply.layers.map(\.raw), under: ply.ply.id.raw) }
        if let tasks = plan.write.tasks { taskSets(tasks, on: page, held: plan.page, into: &sets) }
    }

    // MARK: View state (this device's alone)

    private static func viewKey(_ notebook: NotebookID) -> String { "view/\(notebook.raw.uuidString)" }

    package func readView(of notebook: NotebookID) -> ViewState? { localView(of: notebook) }

    package func writeView(_ view: ViewState, of notebook: NotebookID) throws(FormatFault) {
        try setLocalView(view, of: notebook)
    }

    private static func readingKey(_ document: NotebookID) -> String { "reading/\(document.raw.uuidString)" }

    /// Whether a document is open to read only here. Beside the view state
    /// and not in it, so a build before this one still reads that whole.
    func isReading(_ document: NotebookID) -> Bool {
        ((try? space.local(Self.readingKey(document))) ?? nil).map { !$0.isEmpty } ?? false
    }

    func setReading(_ isReading: Bool, _ document: NotebookID) throws(FormatFault) {
        do { try space.setLocal(Self.readingKey(document), isReading ? Data("true".utf8) : Data()) } catch { throw .space(error) }
    }

    /// A document's view state, whichever kind of document it is.
    func localView<View: Codable>(of document: NotebookID) -> View? {
        guard let data = try? space.local(Self.viewKey(document)) else { return nil }
        return try? Codecs.decodeStrict(View.self, from: data)
    }

    func setLocalView(_ view: some Codable, of document: NotebookID) throws(FormatFault) {
        do { try space.setLocal(Self.viewKey(document), try Codecs.encode(view)) } catch let fault as SpaceFault { throw .space(fault) } catch {
            throw Self.ioFault(error)
        }
    }

    // MARK: What the assistant keeps (this device's alone)

    /// The keys of its values (`Docs/Format.md`, *What the app's objects are*).
    package enum AskKey {
        package static let chats = "ask/chats"
        package static let memories = "ask/memories"
        package static func chat(_ id: UUID) -> String { "ask/chat/\(id.uuidString)" }
        package static func pages(_ notebook: NotebookID) -> String { "ask/pages/\(notebook.raw.uuidString)" }
    }

    /// One of this device's values, or `nil` for one never written or
    /// emptied since: the table takes no row out, so an empty value is none.
    package func localValue(_ key: String) -> Data? {
        guard let data = try? space.local(key), !data.isEmpty else { return nil }
        return data
    }

    /// `value` under `key`, or nothing under it, for `nil`.
    package func setLocalValue(_ value: Data?, for key: String) throws(FormatFault) {
        do { try space.setLocal(key, value ?? Data()) } catch { throw .space(error) }
    }

    /// The value under `key` as `change` makes it, in one turn of this
    /// actor, so two changes at once are one after the other. One that does
    /// not read is changed from `nil`.
    package func changeLocalValue<Value: Codable>(of key: String, _ change: @Sendable (Value?) -> Value) throws(FormatFault) {
        let held = localValue(key).flatMap { try? Codecs.decodeStrict(Value.self, from: $0) }
        try setLocalValue(try Codecs.encode(change(held)), for: key)
    }

    /// The words read off a notebook's pages, unless it was deleted for good
    /// while they were being read.
    package func setPageWords(_ words: Data, of notebook: NotebookID) throws(FormatFault) {
        guard try root(of: notebook) != nil else { return }
        try setLocalValue(words, for: AskKey.pages(notebook))
    }

    // MARK: Deleting for good

    /// The notebook's patches, all they won, its assets, its view and the
    /// words read off its pages, gone from this device.
    package func dropNotebook(_ notebook: NotebookID) throws(FormatFault) {
        try dropPatches(of: [notebook])
        try dropBeside(notebook)
    }

    /// The patches of several, which is what takes long: as long for one.
    package func dropPatches(of notebooks: [NotebookID]) throws(FormatFault) {
        do { try space.drop(scopes: notebooks.map(\.raw)) } catch { throw .space(error) }
    }

    /// What is kept of it beside its patches.
    package func dropBeside(_ notebook: NotebookID) throws(FormatFault) {
        try? space.setLocal(Self.viewKey(notebook), Data())
        if isReading(notebook) { try? setReading(false, notebook) }
        try? setLocalValue(nil, for: AskKey.pages(notebook))
        let directory = assetsDirectory(of: notebook)
        do {
            for name in (try? fileSystem.list(directory)) ?? [] {
                try fileSystem.remove(directory.appendingPathComponent(name))
            }
        } catch {
            throw Self.ioFault(error)
        }
    }
}

/// One notebook in the library's space: what the notebook and its renderer
/// are handed (`PackageStoring`).
package struct NotebookStore: PackageStoring {
    package let space: SpaceStore
    package let notebookID: NotebookID

    package init(space: SpaceStore, notebookID: NotebookID) {
        self.space = space
        self.notebookID = notebookID
    }

    /// A new notebook in `space`, and its store.
    package static func create(in space: SpaceStore, index: NotebookIndex) async throws(FormatFault) -> NotebookStore {
        try await space.createNotebook(index)
        return NotebookStore(space: space, notebookID: index.notebookID)
    }

    package func load() async throws(FormatFault) -> LoadedNotebook { try await space.load(notebookID) }
    package func loadPage(_ page: PageID) async throws(FormatFault) -> PageBytes { try await space.loadPage(page, of: notebookID) }
    package func loadAside(of page: PageID) async throws(FormatFault) -> Data? { try await space.loadAside(of: page) }
    package func save(_ batch: SaveBatch) async throws(FormatFault) -> SaveReport { try await space.save(batch, of: notebookID) }
    package func writeAsset(_ data: Data, _ ref: AssetRef) async throws(FormatFault) { try await space.writeAsset(data, ref, of: notebookID) }
    package func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { try await space.readAsset(ref, of: notebookID) }
    package func readView() async -> ViewState? { await space.readView(of: notebookID) }
    package func writeView(_ view: ViewState) async throws(FormatFault) { try await space.writeView(view, of: notebookID) }
    package func readReading() async -> Bool { await space.isReading(notebookID) }
    package func writeReading(_ isReading: Bool) async throws(FormatFault) { try await space.setReading(isReading, notebookID) }
    package func spud(named name: String) async throws(DocumentCopyFault) -> Data? { try await SpudFile.data(of: notebookID, named: name, from: space) }
}
