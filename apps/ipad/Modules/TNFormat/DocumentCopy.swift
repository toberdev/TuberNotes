import Foundation
import TNCore
import TNModel

/// A document read out of one store to be written into another, or into the
/// same one again, under identities of its own: the document, and every
/// page, board, layer, stroke and recording in it, so that the two share no
/// object.
///
/// It is the document as it is now. What was deleted, what is in its page
/// trash and everything its log remembers are not in it.
package struct DocumentCopy: Sendable {
    package let id: NotebookID
    private(set) var index: Index
    /// One for each page or board, in order.
    let sheets: [Sheet]
    /// The assets it names, a recording's audio among them. Empty in a copy
    /// for the store it was read from, which has them as files.
    fileprivate(set) var files: [AssetRef: Data] = [:]
    fileprivate(set) var recordings: [Recording] = []

    enum Index: Sendable {
        case notebook(NotebookIndex)
        case whiteboard(WhiteboardIndex)

        var createdAt: Date {
            switch self {
            case .notebook(let index): index.createdAt
            case .whiteboard(let index): index.createdAt
            }
        }
    }

    /// The tags on its pages.
    package var tags: PageTags {
        switch index {
        case .notebook(let index): index.tags
        case .whiteboard(let index): index.tags
        }
    }

    package func with(tags: PageTags) -> DocumentCopy {
        var made = self
        switch index {
        case .notebook(let index): made.index = .notebook(index.withTags(tags))
        case .whiteboard(let index):
            made.index = .whiteboard(WhiteboardIndex(id: index.id, createdAt: index.createdAt, boards: index.boards, tags: tags, appearance: index.appearance))
        }
        return made
    }

    /// What is on one page or board.
    struct Sheet: Sendable {
        let id: PageID
        /// Bottom to top, each as its record. Nil for one that has none.
        let layers: [(id: LayerID, body: Data?)]
        /// A page's plies, from the lowest, each as its record: what is on its
        /// own ply is above.
        var plies: [SheetPly] = []
        /// The rows and columns of those that are tables.
        let tables: [LayerID: TableLayer]
        /// What is written on each of its sticky notes and in its tables'
        /// cells, by the copy's.
        let held: [InkHolder: Data]
        /// A page's ink as the engine encodes it: nil for a board's, and for
        /// a page no ink was ever saved on.
        var ink: Data?
        /// A board's.
        var tiles: [TileWrite] = []
        var tasks: [PageTask] = []
        /// What is written beside it, when anything is.
        var aside: Data?
    }

    struct SheetPly: Sendable {
        let id: PlyID
        let fields: [String: Data]
        let layers: [(id: LayerID, body: Data?)]
        let ink: Data
    }

    /// One write of the several that make it. An asset is in before anything
    /// that names it, and the index before what is on its pages.
    package enum Step: Sendable {
        case file(AssetRef)
        case index
        case sheet(Int)
        case recording(Int)
    }

    package var steps: [Step] {
        files.keys.sorted { $0.fileName < $1.fileName }.map(Step.file) + [.index]
            + sheets.indices.map(Step.sheet) + recordings.indices.map(Step.recording)
    }
}

/// Why a document could not be read out whole.
package enum DocumentCopyFault: Error, Sendable, Equatable {
    /// A page or a board, by its number from 1.
    case page(Int)
    case recording
    /// More than one file holds.
    case tooBig
    case format(FormatFault)
}

extension SpaceStore {
    // MARK: Reading one out

    /// A copy of `source` for this same store, which has its assets and its
    /// recordings to copy as they are held. A page's layer that does not read
    /// is copied as it is held, so the copy refuses that page as the original
    /// does.
    package func copy(of source: NotebookID) throws(FormatFault) -> DocumentCopy {
        do { return try read(source, isWhole: false) } catch {
            switch error {
            case .format(let fault): throw fault
            case .page(let number): throw .invalidWrite("page \(number) of \(source) does not read")
            case .recording, .tooBig: throw .invalidWrite("\(source) does not read: \(error)")
            }
        }
    }

    /// A copy of `source` for another store, with every asset it names and
    /// its recordings in it. One thing in it that does not read refuses it
    /// all: a document leaves whole or not at all.
    package func wholeCopy(of source: NotebookID) throws(DocumentCopyFault) -> DocumentCopy {
        var copy = try read(source, isWhole: true)
        let held: HeldRecordings
        do { held = try recordings(of: source) } catch { throw .format(error) }
        guard held.faults.isEmpty else { throw .recording }
        for recording in held.recordings {
            do { copy.files[recording.audio] = try readAsset(recording.audio, of: source) } catch { throw .recording }
            copy.recordings.append(Recording(
                id: RecordingID(), audio: recording.audio, stretches: recording.stretches, name: recording.name, transcript: recording.transcript
            ))
        }
        return copy
    }

    private func read(_ source: NotebookID, isWhole: Bool) throws(DocumentCopyFault) -> DocumentCopy {
        let id = NotebookID()
        var files: [AssetRef: Data] = [:]
        /// `sheet` read, a fault in it told as its page's when the copy is to
        /// be whole.
        func page<T>(_ number: Int, _ sheet: () throws(FormatFault) -> T) throws(DocumentCopyFault) -> T {
            do { return try sheet() } catch { throw isWhole ? .page(number) : .format(error) }
        }
        let kind: DocumentKind?
        do { kind = try document(source) } catch { throw .format(error) }
        var sheets: [DocumentCopy.Sheet] = []
        let index: DocumentCopy.Index
        let library: LibraryTags
        do { library = try libraryTags() } catch { throw .format(error) }
        /// A page's tags on its copy, called what they are called now: a file
        /// is read where this library is not.
        func tags(_ held: PageTags, _ ids: [PageID: PageID]) -> PageTags {
            PageTags(Dictionary(uniqueKeysWithValues: ids.map { page, copy in
                (copy, Dictionary(uniqueKeysWithValues: library.tags(for: held[page]).map { ($0.id, $0.mark) }))
            }))
        }
        switch kind {
        case .notebook:
            let held: NotebookIndex
            do { held = try load(source).index } catch { throw .format(error) }
            let ids = Dictionary(uniqueKeysWithValues: held.pageIDs.map { ($0, PageID()) })
            index = .notebook(NotebookIndex(
                notebookID: id, createdAt: held.createdAt,
                pages: held.pages.map { PageRecord(id: ids[$0.id]!, geometry: $0.geometry, paper: $0.paper) },
                bookmarks: held.bookmarks.map { PageBookmark(page: ids[$0.page]!, title: $0.title) },
                // Where each stands now: a copy has none of the pages in the trash.
                tabs: held.sections.map { SideTab(id: SideTabID(), name: $0.tab.name, color: $0.tab.color, page: ids[held.pages[$0.first].id]!) },
                tags: tags(held.tags, ids),
                appearance: held.appearance
            ))
            for (offset, record) in held.pages.enumerated() {
                let (sheet, assets) = try page(offset + 1) { () throws(FormatFault) in
                    let nodes = try children(of: record.id)
                    let plies = Self.shown(try heldPlies(in: nodes, of: record.id))
                    // One ply at a time after the page's own, each named among
                    // all: an arrow holds on to nothing on another.
                    let marks = nodes.first.map(Self.tasks(on:)) ?? []
                    var layers = try copiedLayers(nodes, of: source, linking: ids, marks, isWhole: isWhole)
                    var copied: [DocumentCopy.SheetPly] = []
                    for ply in plies {
                        if isWhole, case .failure(let fault) = Self.ply(ply) { throw .invalidWrite("a ply does not read: \(fault)") }
                        let fields = ply.object?.fields ?? Self.fields(of: Ply(id: ply.id, name: Ply.firstName))
                        guard !ply.isOwn else {
                            copied.append(DocumentCopy.SheetPly(id: PlyID(ownOf: ids[record.id]!), fields: fields, layers: [], ink: Data()))
                            continue
                        }
                        let on = try copiedLayers(ply.nodes, of: source, linking: ids, marks, isWhole: isWhole)
                        layers.tables.merge(on.tables) { $1 }
                        layers.held.merge(on.held) { $1 }
                        layers.tasks += on.tasks
                        layers.assets += on.assets
                        guard case .success(let ink) = InkEngine.decode(try inkBytes(under: ply.id.raw)) else { throw .invalidWrite("the ink of ply \(ply.id) does not read") }
                        let own = ink.marked(marks).copied()
                        layers.tasks += own.tasks
                        copied.append(DocumentCopy.SheetPly(id: PlyID(), fields: fields, layers: on.copied, ink: InkEngine.encode(own)))
                    }
                    var sheet = DocumentCopy.Sheet(id: ids[record.id]!, layers: layers.copied, plies: copied, tables: layers.tables, held: layers.held, tasks: layers.tasks)
                    if nodes.first?.fields[Field.inked] != nil {
                        let bytes = try inkBytes(of: record.id)
                        guard case .success(let ink) = InkEngine.decode(bytes) else { throw .invalidWrite("the ink of page \(record.id) does not read") }
                        let copied = ink.marked(marks).copied()
                        sheet.ink = InkEngine.encode(copied)
                        sheet.tasks += copied.tasks
                    }
                    sheet.aside = try copiedAside(of: record.id)
                    return (sheet, layers.assets + [record.paperAsset].compactMap(\.self))
                }
                sheets.append(sheet)
                for ref in assets where isWhole && files[ref] == nil {
                    files[ref] = try page(offset + 1) { () throws(FormatFault) in try readAsset(ref, of: source) }
                }
            }
        case .whiteboard:
            let held: WhiteboardIndex
            do { held = try loadWhiteboard(source) } catch { throw .format(error) }
            // The boards' identities above all are new, since a tile's comes
            // from its board's, and two whiteboards with one board between
            // them would share its tiles.
            let ids = Dictionary(uniqueKeysWithValues: held.boards.map { ($0.id.page, PageID()) })
            index = .whiteboard(WhiteboardIndex(
                id: id, createdAt: held.createdAt,
                boards: held.boards.map { BoardRecord(id: BoardID(page: ids[$0.id.page]!), ground: $0.ground, name: $0.name) },
                tags: tags(held.tags, ids),
                appearance: held.appearance
            ))
            for (offset, board) in held.boards.enumerated() {
                let (sheet, assets) = try page(offset + 1) { () throws(FormatFault) in
                    let nodes = try children(of: board.id.page)
                    let marks = nodes.first.map(Self.tasks(on:)) ?? []
                    let layers = try copiedLayers(nodes, of: source, linking: ids, marks, isWhole: true)
                    let own = ids[board.id.page]!
                    let read = try loadBoard(board.id)
                    if let refused = read.refused { throw .invalidWrite("board \(board.id) does not read: \(refused)") }
                    var sheet = DocumentCopy.Sheet(id: own, layers: layers.copied, tables: layers.tables, held: layers.held, tasks: layers.tasks)
                    // As one, since a task can lie over two tiles.
                    let copied = Ink(strokes: read.tiles.values.flatMap(\.self)).inOrder.marked(marks).copied()
                    sheet.tasks += copied.tasks
                    for (cell, strokes) in Dictionary(grouping: copied.strokes, by: BoardGrid.home(of:)) {
                        // A save finds each stroke's home, and there is none
                        // off the board.
                        guard !isWhole || strokes.allSatisfy({ BoardExtent.contains($0.samples[0].point.applying($0.transform.affine)) }) else {
                            throw .invalidWrite("board \(board.id) has ink off its edge")
                        }
                        sheet.tiles.append(TileWrite(board: BoardID(page: own), cell: cell, ink: InkEngine.encode(Ink(strokes: strokes))))
                    }
                    sheet.aside = try copiedAside(of: board.id.page)
                    return (sheet, layers.assets)
                }
                sheets.append(sheet)
                for ref in assets where isWhole && files[ref] == nil {
                    files[ref] = try page(offset + 1) { () throws(FormatFault) in try readAsset(ref, of: source) }
                }
            }
        case nil: throw .format(.noPackage)
        }
        return DocumentCopy(id: id, index: index, sheets: sheets, files: files)
    }

    private func inkBytes(of page: PageID) throws(FormatFault) -> Data { try inkBytes(under: page.raw) }

    private func inkBytes(under object: UUID) throws(FormatFault) -> Data {
        do { return try space.inkBytes(under: object) } catch { throw .space(error) }
    }

    /// What is written beside `page`, its strokes the copy's own.
    private func copiedAside(of page: PageID) throws(FormatFault) -> Data? {
        guard let bytes = try loadAside(of: page) else { return nil }
        guard case .success(let ink) = InkEngine.decode(bytes) else { throw .invalidWrite("the ink beside page \(page) does not read") }
        return InkEngine.encode(ink.copied())
    }

    /// A ply that is dead may have something living on it, so dead ones are
    /// among them.
    private func children(of page: PageID) throws(FormatFault) -> [SpaceNode] {
        do { return try space.tree(page.raw, includingDead: true, depth: 1) } catch { throw .space(error) }
    }

    /// The layers among `nodes` under new identities, with what is written on
    /// those that are sticky notes or tables, which of that `marks` says is of a
    /// task, and the assets they name. A link to one of the document's own pages
    /// names the copy's.
    private func copiedLayers(
        _ nodes: [SpaceNode], of source: NotebookID, linking pages: [PageID: PageID], _ marks: [PageTask], isWhole: Bool
    ) throws(FormatFault) -> (copied: [(id: LayerID, body: Data?)], tables: [LayerID: TableLayer], held: [InkHolder: Data], tasks: [PageTask], assets: [AssetRef]) {
        var faults: [PageFault] = []
        let there = layers(in: nodes, of: source, &faults), named = Set(there.named.map(\.raw))
        let read = Dictionary(uniqueKeysWithValues: there.read.map { ($0.id.raw, $0) })
        if isWhole, let fault = faults.first { throw .invalidWrite("a layer does not read: \(fault)") }
        var copied: [(id: LayerID, body: Data?)] = []
        var tables: [LayerID: TableLayer] = [:]
        var held: [InkHolder: Data] = [:], tasks: [PageTask] = []
        var assets: [AssetRef] = []
        // Named first: an arrow is on the copies of the shapes it was on.
        let copies = Dictionary(uniqueKeysWithValues: nodes.dropFirst().lazy.filter { $0.kind == Kind.layer && $0.alive }.map { (LayerID(raw: $0.id), LayerID()) })
        for node in nodes.dropFirst() where node.kind == Kind.layer && named.contains(node.id) {
            let id = copies[LayerID(raw: node.id)]!
            // One whose asset is gone reads, and is copied as one that does.
            let found = read[node.id] ?? node.fields[Field.layer].flatMap { try? LayerFile.decode($0, expecting: LayerID(raw: node.id)).get() }
            guard let layer = found else {
                // A table is not its record alone, and copied as that would be
                // gone: with none at all it is refused like the original.
                let isTable = node.fields[Field.layer].flatMap { try? Codecs.topLevelObject(of: $0)["kind"] as? String } == LayerKind.table.rawValue
                copied.append((id, isTable ? nil : node.fields[Field.layer]))
                continue
            }
            var payload = layer.payload
            if case .link(let link) = payload, case .internalPage(let target) = link.target {
                payload = .link(LinkLayer(rect: link.rect, target: .internalPage(pages[target] ?? target)))
            }
            if case .arrow(let arrow) = payload { payload = .arrow(arrow.copied(onto: copies)) }
            if let asset = payload.asset { assets.append(asset) }
            if let table = layer.table {
                let copy = table.copied()
                tables[id] = copy
                payload = .table(copy)
            }
            let made = Layer(id: id, transform: layer.transform, payload: payload, locked: layer.locked, raised: layer.raised)
            var onto = [InkHolder(layer: layer.id): InkHolder(layer: id)]
            if let from = TablePlaces(layer), let to = TablePlaces(made) {
                onto = Dictionary(uniqueKeysWithValues: zip(from.cells, to.cells).map { (InkHolder(layer: layer.id, cell: $0), InkHolder(layer: id, cell: $1)) })
            }
            var unread: [PageFault] = []
            for (holder, bytes) in heldInk(on: [layer], &unread) {
                guard case .success(let ink) = InkEngine.decode(bytes) else { throw .invalidWrite("the ink on \(holder) does not read") }
                let copy = ink.marked(marks).copied()
                if !copy.isEmpty { held[onto[holder]!] = InkEngine.encode(copy) }
                tasks += copy.tasks
            }
            if let fault = unread.first { throw .invalidWrite("the ink on \(layer.id) does not read: \(fault)") }
            copied.append((id, try LayerFile.encode(made, apart: true)))
        }
        return (copied, tables, held, tasks, assets)
    }

    // MARK: Writing one in

    /// Every step of it, in one turn.
    package func write(_ copy: DocumentCopy) throws(FormatFault) {
        for step in copy.steps { try write(step, of: copy) }
    }

    package func write(_ step: DocumentCopy.Step, of copy: DocumentCopy) throws(FormatFault) {
        switch step {
        case .file(let ref): try writeAsset(copy.files[ref]!, ref, of: copy.id)
        case .index:
            switch copy.index {
            case .notebook(let index): try createNotebook(index)
            case .whiteboard(let index): try createWhiteboard(index)
            }
        case .sheet(let number): try write(copy.sheets[number], of: copy)
        case .recording(let number):
            let recording = copy.recordings[number]
            guard try keep(recording, audio: copy.files[recording.audio]!, in: copy.id) else { throw .noPackage }
        }
    }

    private func write(_ sheet: DocumentCopy.Sheet, of copy: DocumentCopy) throws(FormatFault) {
        do {
            try space.commit(scope: copy.id.raw) { sets throws(SpaceFault) in
                for ply in sheet.plies {
                    sets.kind(ply.id.raw, Kind.ply)
                    for (name, value) in ply.fields.sorted(by: { $0.key < $1.key }) { sets.set(ply.id.raw, name, value) }
                }
                try sets.reorder(sheet.plies.map(\.id.raw), under: sheet.id.raw)
                for layer in sheet.layers + sheet.plies.flatMap(\.layers) {
                    sets.kind(layer.id.raw, Kind.layer)
                    if let body = layer.body { sets.set(layer.id.raw, Field.layer, body) }
                    guard let table = sheet.tables[layer.id] else { continue }
                    try Self.tableSets(table, of: layer.id, held: .none, into: &sets)
                    try Self.inkCells(sheet.held.keys.compactMap { $0.layer == layer.id ? $0.cell : nil }.sorted { $0.raw.uuidString < $1.raw.uuidString }, of: table, held: .none, into: &sets)
                }
                try sets.reorder(sheet.layers.map(\.id.raw), under: sheet.id.raw)
                for ply in sheet.plies { try sets.reorder(ply.layers.map(\.id.raw), under: ply.id.raw) }
                let plies = sheet.plies.compactMap { $0.ink.isEmpty ? nil : (under: $0.id.raw, ink: $0.ink) }
                let held = sheet.held.sorted { $0.key.raw.uuidString < $1.key.raw.uuidString }.map { (under: $0.key.raw, ink: $0.value) }
                let refused = try sets.putInk((sheet.ink.map { [(under: sheet.id.raw, ink: $0)] } ?? []) + plies + held)
                if let fault = refused.values.first { throw fault }
                if sheet.ink != nil { sets.set(sheet.id.raw, Field.inked, Data([1])) }
                Self.taskSets(sheet.tasks, on: sheet.id.raw, held: nil, into: &sets)
                if let aside = sheet.aside { try Self.asideSets([AsidePlan(page: sheet.id, ink: aside, isNew: true)], into: &sets) }
            }
        } catch {
            throw .space(error)
        }
        guard case .whiteboard(let index) = copy.index, !sheet.tiles.isEmpty else { return }
        let report = try saveWhiteboard(index, tiles: sheet.tiles)
        guard report.refusals.isEmpty else { throw .invalidWrite("the copy lost tiles: \(report.refusals)") }
    }
}
