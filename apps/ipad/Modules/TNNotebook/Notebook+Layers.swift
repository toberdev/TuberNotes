import Foundation
import TNCore
import TNFormat
import TNModel
import TNRender

extension Notebook {
    // MARK: Layers

    /// Validates and inserts a layer beneath the ink, synchronously: the tap
    /// that makes a text box gets its layer in the same pass. `recording`
    /// is false for a text box, whose session records the insert as part
    /// of one step at its end. A recorded insert under an open session is
    /// refused: the session's entry restores the revision it opened on, so
    /// one undo would take the insert with the box.
    package func insertLayer(_ layer: Layer, on page: PageID, recording: Bool = true) throws(FormatFault) {
        try requireWriting()
        try requirePlace(for: [layer], on: page)
        guard case .ready(var content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        if recording, content.textEditing != nil { throw .invalidWrite("page \(page) has a text box open") }
        do { _ = try layer.validated() } catch { throw .invalidWrite("layer invalid: \(error)") }
        content.addLayer(layer)
        commitLayerEdit(content, on: page, recording: recording)
    }

    /// Adds a layer beneath the ink. The asset, if any, is published first,
    /// and an open text box is refused before it is, so that refusal leaves
    /// no asset behind; `insertLayer` asks again after the write, because a
    /// box can open while it runs.
    package func addLayer(_ layer: Layer, assetData: Data?, on page: PageID) async throws(FormatFault) {
        try requireWriting()
        try requirePlace(for: [layer], on: page)
        guard case .ready(let content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        do { _ = try layer.validated() } catch { throw .invalidWrite("layer invalid: \(error)") }
        if let asset = layer.payload.asset {
            guard let assetData else { throw .invalidWrite("layer names an asset with no bytes") }
            try await writeAsset(assetData, asset)
        }
        try insertLayer(layer, on: page)
    }

    /// The points a pixel of an image takes on a page it is put on: what makes
    /// it 60% of the page's width, or of its height where that is reached
    /// first.
    package static func importFit(of size: PixelSize, in geometry: PageGeometry) -> Double {
        importFit(of: size, in: CGSize(width: geometry.width * alone, height: geometry.height * alone))
    }

    private static let alone = 0.6

    private static func importFit(of size: PixelSize, in room: CGSize) -> Double {
        min(room.width / Double(size.width), room.height / Double(size.height))
    }

    package func importImage(_ data: Data, on page: PageID, centredOn point: PagePoint? = nil) async throws(FormatFault) {
        try await importImages([data], on: page, centredOn: point)
    }

    /// Images, normalized to HEIC, beneath the ink as one step, laid out by
    /// `places(for:in:)`: centred on the page, or for a paste or a drop on
    /// `point`, moved inside the page (`pasteOrigin`).
    package func importImages(_ images: [Data], on page: PageID, centredOn point: PagePoint? = nil) async throws(FormatFault) {
        try requireWriting()
        var pictures: [ImageImport.Normalized] = []
        for data in images {
            guard let picture = await Task.detached(priority: .userInitiated, operation: { ImageImport.normalize(data) }).value else {
                throw .invalidWrite("image could not be decoded")
            }
            pictures.append(picture)
        }
        guard !pictures.isEmpty else { return }
        guard let record = index.record(of: page) else { throw .invalidWrite("no such page") }
        // A board has no size to be a part of: a part of what a cover shows
        // of it at the zoom it is at, in the middle of the screen.
        let camera = camera(of: page), isBoard = record.geometry.isBoard
        let room = isBoard ? Renderer.cover(at: camera).size : CGSize(width: record.geometry.width, height: record.geometry.height)
        let places = Self.places(for: pictures.map(\.size), in: room)
        let whole = places.reduce(CGRect.null) { $0.union($1) }
        let middle = point ?? (isBoard ? PagePoint(x: camera.centre.x, y: camera.centre.y) : PagePoint(x: record.geometry.width / 2, y: record.geometry.height / 2))
        let origin = Self.pasteOrigin(width: whole.width, height: whole.height, centredOn: middle, in: record.geometry)
        let layers = zip(pictures, places).map { picture, place in
            let (width, height) = (Double(picture.size.width), Double(picture.size.height))
            let transform = PageSpaceTransform.placing(
                sourceWidth: width, sourceHeight: height, at: (origin.x + place.minX, origin.y + place.minY), scale: place.width / width)
            return Layer(id: LayerID(), transform: transform, payload: .image(ImageLayer(asset: AssetRef(id: AssetID(), format: .heic), naturalSize: picture.size)))
        }
        try requirePlace(for: layers, on: page)
        guard case .ready(let content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        for (picture, layer) in zip(pictures, layers) {
            if let asset = layer.payload.asset { try await writeAsset(picture.heic, asset) }
        }
        try insertLayers(layers, on: page)
    }

    /// Where images go in a block of their own, its corner at zero: one at up
    /// to 60% of each edge of `room`, and several in rows, as many across as
    /// down, over up to 90%.
    private static func places(for sizes: [PixelSize], in room: CGSize) -> [CGRect] {
        let across = Int(Double(sizes.count).squareRoot().rounded(.up)), down = (sizes.count + across - 1) / across
        let share = sizes.count == 1 ? alone : 0.9, gap = room.width * 0.02
        let cell = CGSize(
            width: (room.width * share - gap * Double(across - 1)) / Double(across),
            height: (room.height * share - gap * Double(down - 1)) / Double(down)
        )
        var rows: [[CGRect]] = [], top = 0.0
        for start in stride(from: 0, to: sizes.count, by: across) {
            var row: [CGRect] = [], left = 0.0
            for size in sizes[start..<min(start + across, sizes.count)] {
                let fit = importFit(of: size, in: cell)
                row.append(CGRect(x: left, y: top, width: Double(size.width) * fit, height: Double(size.height) * fit))
                left += Double(size.width) * fit + gap
            }
            let tallest = row.map(\.height).max() ?? 0
            rows.append(row.map { $0.offsetBy(dx: 0, dy: (tallest - $0.height) / 2) })
            top += tallest + gap
        }
        // Each row in the middle of the widest.
        let widest = rows.compactMap(\.last?.maxX).max() ?? 0
        return rows.flatMap { row in row.map { $0.offsetBy(dx: (widest - (row.last?.maxX ?? 0)) / 2, dy: 0) } }
    }

    package func addLinkLayer(on page: PageID, rect: PageRect, target: LinkTarget) throws(FormatFault) {
        let layer = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(rect: rect, target: target)))
        try insertLayer(layer, on: page)
    }

    /// A new link to `target`, in the clear place nearest the middle of
    /// `shown`, the part of the page on the screen, and beneath the ink, so
    /// what is written there stays readable.
    package func addLink(to target: LinkTarget, on page: PageID, shown: PageRect?) throws(FormatFault) -> LayerID {
        guard case .ready(let content) = states[page], let record = index.record(of: page) else { throw .invalidWrite("page \(page) is not ready") }
        let scale = record.geometry.isBoard ? 1 / camera(of: page).zoom : 1
        let least = PageRect(x: 0, y: 0, width: LinkLook.room.width * scale, height: LinkLook.room.height * scale)
        let label = LinkLabel(target.words(in: index, names: notebookNames), on: record.geometry), narrow = LinkLayer(rect: least, target: target, label: label)
        // As wide as what it says now, for whatever draws it by its rect.
        let link = narrow.with(rect: PageRect(x: 0, y: 0, width: max(least.width, narrow.shown.width), height: least.height))
        let place = placeForNew(width: link.shown.width, height: link.shown.height, on: record, holding: content, shown: shown)
        let layer = Layer(id: LayerID(), transform: .identity, payload: .link(link.moved(showing: place).with(target: target)))
        try insertLayer(layer, on: page)
        return layer.id
    }

    /// The corner of the place on a page for something new, `width` by
    /// `height`: the clear one nearest the middle of `shown`, the part of the
    /// page on the screen, or the middle itself when nothing there is clear.
    func placeForNew(width: Double, height: Double, on record: PageRecord, holding content: PageContent, at point: PagePoint? = nil, shown: PageRect?) -> PagePoint {
        if let point { return Self.pasteOrigin(width: width, height: height, centredOn: point, in: record.geometry) }
        let camera = camera(of: record.id), isBoard = record.geometry.isBoard, scale = isBoard ? 1 / camera.zoom : 1, whole = record.geometry.rect
        let part = shown.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) } ?? (isBoard ? Renderer.cover(at: camera) : whole)
        let room = part.intersection(whole).insetBy(dx: 16 * scale, dy: 16 * scale)
        let there = content.revision.read
        let taken = there.ink.strokes.map { PageRect(of: $0.bounds) } + there.layers.map { PageRect(enclosing: $0.placement) }
        let middle = PagePoint(x: part.midX, y: part.midY)
        return Self.nearestClear(width: width, height: height, to: middle, in: room, avoiding: taken, gap: 8 * scale)
            ?? Self.pasteOrigin(width: width, height: height, centredOn: middle, in: record.geometry)
    }

    /// A link to a page sent to another one, where it is on the page.
    @discardableResult
    package func retargetLink(_ layerID: LayerID, on page: PageID, to target: LinkTarget) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }), case .link(let link) = content.layers[position].payload
        else { return .refused(reason: "no such link") }
        let layer = content.layers[position]
        guard !layer.locked else { return .refused(reason: "layer \(layerID) is locked") }
        content.replaceLayer(at: position, with: Layer(
            id: layerID, transform: layer.transform, payload: .link(link.with(target: target)), raised: layer.raised
        ))
        commitLayerEdit(content, on: page)
        return .accepted
    }

    package func imageForBackgroundRemoval(on page: PageID, layer: LayerID) async throws(FormatFault) -> (ImageLayer, Data) {
        let (_, _, image) = try photoTarget(on: page, layer: layer)
        return (image, try await store.readAsset(image.asset))
    }

    package func applyImageBackgroundRemoval(_ heic: Data, to layer: LayerID, on page: PageID, original: ImageLayer) async throws(FormatFault) {
        let asset = AssetRef(id: AssetID(), format: .heic)
        _ = try photoTarget(on: page, layer: layer, matching: original)
        try await writeAsset(heic, asset)
        // Saving an asset suspends. Use the current layer list and placement,
        // and require the same source before recording one history entry.
        let (current, position, image) = try photoTarget(on: page, layer: layer, matching: original)
        var content = current
        let replaced = Layer(id: layer, transform: content.layers[position].transform,
                             payload: .image(image.with(asset: asset)),
                             raised: content.layers[position].raised)
        content.replaceLayer(at: position, with: replaced)
        // The preview flies back onto the new pixels, which must be in
        // the canvas before the editor starts the return.
        await commitLayerEdit(content, on: page)?.value
    }

    /// A photo that may be edited, as the page holds it.
    package func photo(on page: PageID, layer: LayerID) throws(FormatFault) -> ImageLayer {
        try photoTarget(on: page, layer: layer).2
    }

    /// `crop` of the photo seen, or all of it for nil, as one edit; nothing
    /// for the crop it has. Answers with where what is seen is on the page
    /// (`Docs/Contract.md`, *A crop keeps the whole photo*).
    @discardableResult
    package func cropPhoto(_ layer: LayerID, on page: PageID, to crop: ImageCrop?, original: ImageLayer) async throws(FormatFault) -> PageSpaceTransform {
        var (content, position, image) = try photoTarget(on: page, layer: layer, matching: original)
        let placed = content.layers[position]
        guard image.with(crop: crop) != image else { return placed.transform }
        guard let geometry = index.record(of: page)?.geometry, let cropped = placed.cropped(to: crop, on: geometry) else {
            throw .invalidWrite("the photo has no such part")
        }
        try requirePlace(for: [cropped], on: page)
        content.replaceLayer(at: position, with: cropped)
        // The photo flies back onto the page as it is now.
        await commitLayerEdit(content, on: page)?.value
        return cropped.transform
    }

    private func photoTarget(on page: PageID, layer: LayerID, matching original: ImageLayer? = nil)
        throws(FormatFault) -> (PageContent, Int, ImageLayer) {
        try requireWriting()
        guard !Task.isCancelled, !isClosed, case .ready(let content) = states[page],
              let position = content.layers.firstIndex(where: { $0.id == layer }),
              !content.layers[position].locked, case .image(let image) = content.layers[position].payload,
              original == nil || (image == original && content.textEditing == nil) else {
            throw .invalidWrite("the selected image is no longer editable")
        }
        return (content, position, image)
    }

    // MARK: Text editing

    /// A session on a box the page already holds; the revision it records
    /// against is the one it opens on.
    ///
    /// `typing`: how words begin on a sticky note that has none. `cell`: which
    /// of a table's.
    package func beginTextEditing(on page: PageID, layer: LayerID, cell: TableCell? = nil, typing: TextTyping? = nil) {
        guard case .ready(let content) = states[page] else {
            TNPrecondition.fail("text editing began on page \(page) which is not ready: \(String(describing: states[page]))")
        }
        openTextSession(on: page, layer: layer, cell: cell, before: content.revision, typing: typing)
    }

    /// The composite leaves the layer out, or a sticky note's words, from the
    /// next render on, and the runtime is told to raise its view once that
    /// picture has landed.
    ///
    /// `atOnce` for a text the page has never drawn, which there is no
    /// picture without it to wait for.
    func openTextSession(on page: PageID, layer: LayerID, cell: TableCell? = nil, before: PageRevision, caret: Int? = nil, typing: TextTyping? = nil, atOnce: Bool = false) {
        requireWriting("a text box")
        guard case .ready(var content) = states[page] else {
            TNPrecondition.fail("text editing began on page \(page) which is not ready: \(String(describing: states[page]))")
        }
        TNPrecondition.require(content.textEditing == nil, "text editing began on page \(page) while layer \(String(describing: content.textEditing?.layer)) was open")
        guard let found = content.layers.first(where: { $0.id == layer }), let start = TextEditStart(found, cell: cell, typing: typing, caret: caret),
              !isWhiteboard else {
            // Hit rects are one render stale between a restore and the
            // composite it queued, so a tap there can ask for a box the
            // restore removed. The runtime is waiting in `.opening`; the end
            // is what releases it, as it is for a begin the runtime cannot
            // honour.
            TNLog.event(.notebook, "text editing was requested on page \(page) for layer \(layer), which is not a text layer it holds")
            changes.append(.textEditingEnded(page, layer))
            return
        }
        guard !found.locked else {
            // The canvas does not open a locked box, but its lock flags are
            // one render stale too: an undo that relocks a box reaches the
            // canvas only with the composite it queued, so a tap before that
            // lands can ask for the box. Released the same way.
            TNLog.event(.notebook, "text editing was requested on page \(page) for layer \(layer), which is locked")
            changes.append(.textEditingEnded(page, layer))
            return
        }
        content.textEditing = TextSession(layer: layer, cell: cell, before: before)
        let began = NotebookChange.textEditingBegan(page, start)
        if atOnce { changes.append(began) } else { content.afterRender.append(began) }
        states[page] = .ready(content)
        rerenderComposite(of: page)
    }

    /// The session is the edit: one entry from the revision the session
    /// opened on to the one its commit leaves, and none when they are equal.
    /// An abandoned empty box is equal by construction, since its insert
    /// was not recorded and its removal returns the page to `before`.
    package func endTextEditing(on page: PageID, layer: LayerID, _ text: TextLayer) {
        guard case .ready(var content) = states[page] else {
            TNPrecondition.fail("text editing ended on page \(page) which is not ready: \(String(describing: states[page]))")
        }
        guard let session = content.textEditing, session.layer == layer else {
            TNPrecondition.fail("text editing ended on page \(page) for layer \(layer), which is not the open one (\(String(describing: content.textEditing?.layer)))")
        }
        guard let position = content.layers.firstIndex(where: { $0.id == layer }) else {
            TNPrecondition.fail("text editing ended on page \(page) for layer \(layer), which it no longer holds")
        }
        content.textEditing = nil
        let merged = text.with(runs: TextRun.merging(text.runs)), isEmpty = merged.runs.allSatisfy(\.string.isEmpty)
        if let note = content.layers[position].sticky {
            // Words that came to nothing leave the note without any.
            let words = isEmpty ? content.layers[position].with(note.with(text: .some(nil))) : Self.fitting(content.layers[position], merged)
            if let words { content.replaceLayer(at: position, with: words) }
            recordEdit(on: page, from: session.before, to: content.revision)
            content.afterRender.append(.textEditingEnded(page, layer))
            commitLayerEdit(content, on: page, recording: false)
            return
        }
        if let table = content.layers[position].table {
            if let cell = session.cell, let typed = table.holding(CellWords(merged), in: cell), let words = try? content.layers[position].with(typed).validated() {
                content.replaceLayer(at: position, with: words)
            }
            // The rows below went down as it was typed, and what is in them.
            let settled = content.ink.settled(on: content.layers)
            if settled != content.ink {
                restore(settled, on: page, in: &content)
                content.setInk(settled)
            }
            recordEdit(on: page, from: session.before, to: content.revision)
            content.afterRender.append(.textEditingEnded(page, layer))
            commitLayerEdit(content, on: page, recording: false)
            return
        }
        if content.layers[position].shape != nil || content.layers[position].arrow != nil {
            let held = content.layers[position], text = isEmpty ? nil : merged
            let words = held.arrow.map { held.with($0.holding(text)) } ?? held.holding(text)
            if let words, (try? words.validated()) != nil { content.replaceLayer(at: position, with: words) }
            content.join()
            recordEdit(on: page, from: session.before, to: content.revision)
            content.afterRender.append(.textEditingEnded(page, layer))
            commitLayerEdit(content, on: page, recording: false)
            return
        }
        let committed = Layer(id: layer, transform: .identity, payload: .text(merged),
                              locked: content.layers[position].locked, raised: content.layers[position].raised)
        // The overlay's gesture math cannot produce an invalid rect, and a
        // clamp is forbidden.
        do { _ = try committed.validated() } catch { TNPrecondition.fail("a committed text layer is invalid: \(error)") }
        if isEmpty {
            content.removeLayer(at: position)
        } else {
            content.replaceLayer(at: position, with: committed)
        }
        // Two questions, not one. Whether the session moved the revision is
        // what the stack needs, and an abandoned empty box did not, so it is
        // recorded from where the session opened. Whether this commit moved
        // the page is what the save and the thumbnail need, and that box moved
        // it twice, once to insert and once to remove; the tail asks that one.
        recordEdit(on: page, from: session.before, to: content.revision)
        content.afterRender.append(.textEditingEnded(page, layer))
        commitLayerEdit(content, on: page, recording: false)
    }

    /// Where every layer edit ends, and so the one place a layer edit bumps
    /// the content version. `content` is the page after the edit, and the
    /// page held until this stores it is the page before, which the entry
    /// runs from; `recording` is false for a text box, whose session records
    /// for itself. Only an edit that moved the page's sequence is saved and
    /// re-thumbnailed, so a layer set to the value it had writes nothing. The
    /// render runs either way: a commit's end rides behind it.
    ///
    /// Ink goes where the note or the cell it is on went, an arrow's ends where the shapes
    /// they are on did, and ink the edit changed is pushed, here and nowhere
    /// else.
    @discardableResult
    func commitLayerEdit(_ next: PageContent, on page: PageID, recording: Bool = true) -> Task<Void, Never>? {
        requireWriting("a layer edit")
        guard let before = states[page]?.content else {
            TNPrecondition.fail("a layer edit landed on page \(page), which is not ready: \(String(describing: states[page]))")
        }
        var content = next
        content.join()
        let settled = content.ink.settled(on: content.layers)
        if settled != content.ink { content.setInk(settled) }
        if content.ink != before.ink { restore(content.ink, on: page, in: &content) }
        if recording { recordEdit(on: page, from: before.revision, to: content.revision) }
        states[page] = .ready(content)
        if content.editSeq != before.editSeq {
            bumpContentVersion(of: page)
            markDirty()
        }
        return rerenderComposite(of: page)
    }

    /// A locked layer refuses a transform, a move and a delete, and says so.
    /// Not a trap: the runtime is told the lock through the composite's layer
    /// list, but an undo can relock a layer while a drag on it is in
    /// flight, and the drag's end reports anyway. The refusal is answered
    /// like any other, by restating the placement the notebook holds.
    package func transformLayer(on page: PageID, layer layerID: LayerID, to transform: PageSpaceTransform) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        guard !content.layers[position].locked else { return .refused(reason: "layer \(layerID) is locked") }
        let layer = content.layers[position]
        let resized = layer.sticky != nil ? pulled(layer, to: transform) : layer.shape != nil ? layer.reshaped(to: transform)
            : layer.table != nil ? layer.tabled(at: transform) : layer.withTransform(transform)
        guard let moved = resized else {
            return .refused(reason: "layer \(layerID) cannot be that size")
        }
        do { _ = try moved.validated() } catch { return .refused(reason: "\(error)") }
        guard canHold([], [moved], on: page) else { return .refused(reason: "layer \(layerID) would leave the board") }
        if let sticky = layer.sticky, sticky.width != moved.sticky?.width || sticky.height != moved.sticky?.height {
            let ink = content.ink.staying(on: moved, from: layer)
            if ink != content.ink { content.setInk(ink) }
        }
        content.replaceLayer(at: position, with: moved)
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// Moves a link, a text box or a note's label to `origin`, at the size it
    /// had; a note's anchor stays on the ink it names. Its
    /// placement is its rect and its transform is the identity —
    /// `validated()` refuses any other — so a move is a rect edit and
    /// `transformLayer` refuses every one of them. This is that method's body
    /// with a new origin in place of a new transform, recorded through the
    /// revision like any other layer edit, and rerendered so the hit rects
    /// follow the picture. There is no size to pass: the frame only moves
    /// one, and a text box's size changes only in its text session.
    ///
    /// It answers a `TransformOutcome` so the frame's report can be answered
    /// the way `layerTransformed` is.
    package func moveRectLayer(on page: PageID, layer layerID: LayerID, to origin: PagePoint) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        let layer = content.layers[position]
        let payload: LayerPayload
        switch layer.payload {
        case .link(let link): payload = .link(link.moved(showing: origin))
        case .text(let text): payload = .text(text.with(rect: text.rect.moved(to: origin)))
        case .note(let note): payload = .note(NoteLayer(rect: note.rect.moved(to: origin), anchor: note.anchor, text: note.text))
        case .sticky:
            // A folded one, which its frame only moves. It is placed by its
            // transform, and its strip by where that has the open note.
            let place = layer.placement
            guard let moved = layer.moved(by: .translation(x: origin.x - place.tx, y: origin.y - place.ty)) else {
                return .refused(reason: "note \(layerID) cannot go there")
            }
            guard !layer.locked, canHold([], [moved], on: page) else { return .refused(reason: "note \(layerID) is locked, or would leave the board") }
            content.replaceLayer(at: position, with: moved)
            commitLayerEdit(content, on: page)
            return .accepted
        case .arrow(let arrow):
            // By its line, and only when neither end is on a shape.
            guard arrow.held.isEmpty else { return .refused(reason: "arrow \(layerID) is on a shape") }
            payload = .arrow(arrow.moved(by: .translation(x: origin.x - layer.placement.tx, y: origin.y - layer.placement.ty)))
        case .image, .pdf, .tape, .shape, .leaf, .table: return .refused(reason: "layer \(layerID) is placed by its transform")
        }
        guard !layer.locked else { return .refused(reason: "layer \(layerID) is locked") }
        let moved = Layer(id: layerID, transform: layer.transform, payload: payload, locked: layer.locked, raised: layer.raised)
        do { _ = try moved.validated() } catch { return .refused(reason: "\(error)") }
        guard canHold([], [moved], on: page) else { return .refused(reason: "layer \(layerID) would leave the board") }
        content.replaceLayer(at: position, with: moved)
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// Locks or unlocks a layer. One entry on the stack, like a transform,
    /// and answered the same way: the composite that follows carries the
    /// layer list with the flag, which is how the runtime learns it.
    package func setLayerLock(_ layerID: LayerID, on page: PageID, locked: Bool) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        content.replaceLayer(at: position, with: content.layers[position].withLock(locked))
        commitLayerEdit(content, on: page)
        return .accepted
    }

    /// A delete is answered by the composite that omits the layer, so it
    /// had nothing to say back until a lock could refuse it. It says so the
    /// way a transform does; the binding has nothing to do with the answer
    /// but a test does.
    @discardableResult
    package func deleteLayer(_ layerID: LayerID, on page: PageID) -> TransformOutcome {
        guard !isReading else { return .refused(reason: Self.openToRead) }
        guard case .ready(var content) = states[page] else { return .refused(reason: "page is not ready") }
        guard let position = content.layers.firstIndex(where: { $0.id == layerID }) else { return .refused(reason: "no such layer") }
        guard !content.layers[position].locked else { return .refused(reason: "layer \(layerID) is locked") }
        content.removeLayer(at: position)
        commitLayerEdit(content, on: page)
        return .accepted
    }
}
