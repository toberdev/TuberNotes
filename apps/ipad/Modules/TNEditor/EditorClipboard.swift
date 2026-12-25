import Foundation
import TNCore
import TNFormat
import TNModel
import TNNotebook
import TNRender
import UIKit
import UniformTypeIdentifiers

/// The edit menu's Copy and Paste, as the editor answers the runtime's
/// reports: the pasteboard written from the notebook's copy, and read only
/// inside a paste (`Docs/Contract.md`, *The edit menu*).
extension EditorViewModel {
    /// A cut only deletes after the copy is on the pasteboard. An asset
    /// read may finish later, after a new command or a change to the page.
    func copy(_ selection: CanvasSelection, on page: PageID, cut: (@MainActor () -> Void)? = nil) {
        guard let content = notebook.state(of: page)?.content else { return }
        let strokes = content.ink.strokes.filter { selection.strokeIDs.contains($0.id) }
        let layers = content.layers.filter { selection.layerIDs.contains($0.id) }
        guard strokes.count == selection.strokeIDs.count, layers.count == selection.layerIDs.count,
              !strokes.isEmpty || !layers.isEmpty else { return }
        let token = UUID()
        activeCopy = token
        let count = pasteboard.changeCount
        let revision = content.revision
        // What is on a sticky note goes with it, and in the copy of the two.
        let ink = content.ink.taken(by: selection)
        // A picture for another app is what is seen of the photo.
        func write(_ assets: [String: Data], seen: Data? = nil) {
            guard activeCopy == token, pasteboard.changeCount == count else { return }
            if cut != nil, notebook.state(of: page)?.content?.revision != revision { return }
            var item: [String: Any] = [:]
            if !strokes.isEmpty {
                item[Clipboard.strokesType] = InkEngine.encode(Ink(strokes: strokes))
                item[Clipboard.tasksType] = CopiedInk.tasks(Ink(strokes: strokes).tasks)
                if layers.isEmpty, let picture = Renderer.picture(of: ink) { item[UTType.png.identifier] = picture }
            }
            if strokes.isEmpty, layers.count == 1 {
                switch layers[0].payload {
                case .text(let text): item[UTType.utf8PlainText.identifier] = text.runs.map(\.string).joined()
                case .note(let note): item[UTType.utf8PlainText.identifier] = note.text
                case .image: item[UTType.heic.identifier] = seen
                case .sticky(let note):
                    item[UTType.utf8PlainText.identifier] = note.text?.string
                    item[UTType.png.identifier] = Renderer.picture(of: layers[0], with: ink)
                case .table(let table):
                    item.merge(CopiedTable(table).items) { $1 }
                    item[UTType.png.identifier] = Renderer.picture(of: layers[0], with: ink)
                case .pdf, .link, .tape, .leaf: break
                case .shape, .arrow: item[UTType.utf8PlainText.identifier] = layers[0].words?.text.string
                }
            }
            if !layers.isEmpty, let picture = Renderer.picture(ofShapes: layers, with: ink) { item[UTType.png.identifier] = picture }
            let copiesWordsOnly = if case .layer = selection, [.text, .note].contains(layers[0].payload.kind) { true } else { false }
            if !layers.isEmpty && !copiesWordsOnly {
                guard let copied = CopiedSelection(
                    notebook: notebook.notebookID, ink: ink.isEmpty ? nil : ink, layers: layers, assets: assets
                ) else { return }
                item[Clipboard.selectionType] = copied.data
            }
            pasteboard.setItems([item], options: [:])
            if strokes.isEmpty, layers.count == 1, layers[0].table != nil, !ink.isEmpty { addWords(of: layers[0], ink, to: item, as: token) }
            cut?()
        }
        let assets = Set(layers.compactMap(\.payload.asset))
        if assets.isEmpty {
            write([:])
        } else {
            Task {
                var bytes: [String: Data] = [:]
                do {
                    for asset in assets { bytes[asset.fileName] = try await notebook.store.readAsset(asset) }
                } catch {
                    TNLog.event(.canvas, "a copied selection's asset could not be read: \(error)")
                    return
                }
                guard strokes.isEmpty, layers.count == 1, case .image(let photo) = layers[0].payload, let whole = bytes[photo.asset.fileName] else {
                    write(bytes)
                    return
                }
                write(bytes, seen: photo.crop == nil ? whole : await Task.detached(priority: .userInitiated) { ImageImport.seen(whole, of: photo) }.value)
            }
        }
    }

    /// What is written in a table that was copied, read and put beside the rest
    /// of the copy: that is on the pasteboard already, and nothing waits for
    /// this. Nothing when another copy has been made since.
    private func addWords(of table: Layer, _ ink: Ink, to item: [String: Any], as token: UUID) {
        let count = pasteboard.changeCount
        Task {
            guard let rows = await readTable(table, ink), activeCopy == token, pasteboard.changeCount == count else { return }
            pasteboard.setItems([item.merging(CopiedTable(rows, hasHeader: table.table?.hasHeader == true).items) { $1 }], options: [:])
        }
    }

    /// Paste: the pasteboard read here, inside the person's paste, which is
    /// what keeps the read from raising a prompt; an open text box commits;
    /// and the first of three kinds found goes on the page, centred on
    /// `point`. Strokes and text land in this turn. An image lands when it
    /// has been converted and written, as an image from Insert does.
    func paste(on page: PageID, at point: PagePoint) {
        if let data = pasteboard.data(forPasteboardType: Clipboard.selectionType) {
            guard let copied = CopiedSelection(data) else {
                lastContentError = .invalidWrite("the copy can't be read")
                return
            }
            let ink: Ink, layers: [Layer]
            switch copied.read {
            case .success(let read): (ink, layers) = read
            case .failure(.newerBrush):
                lastContentError = .invalidWrite("the copied strokes need a newer TuberNotes")
                return
            case .failure:
                lastContentError = .invalidWrite("the copied strokes can't be read")
                return
            }
            commitTextEditing()
            Task {
                await contentChange { () async throws(FormatFault) in
                    try await notebook.pasteSelection(
                        ink, layers: layers, assets: copied.assets, from: copied.notebook, on: page, centredOn: point
                    ) { !notebook.isClosed && !binding.surface.isStrokeInFlight }
                }
            }
        } else if let bytes = pasteboard.data(forPasteboardType: Clipboard.strokesType) {
            let tasks = CopiedInk.tasks(pasteboard.data(forPasteboardType: Clipboard.tasksType))
            pasteNow { () throws(FormatFault) in
                switch InkEngine.decode(bytes) {
                case .success(let ink): try notebook.pasteStrokes(ink.marked(tasks), on: page, centredOn: point)
                case .failure(.newerBrush): throw .invalidWrite("the copied strokes need a newer TuberNotes")
                case .failure: throw .invalidWrite("the copied strokes can't be read")
                }
            }
        } else if pasteboard.hasImages, let image = Self.imageBytes(on: pasteboard) {
            // In this turn, as the other two commit, so a box open now is
            // committed before the paste's await gives a tap the chance to
            // open another.
            commitTextEditing()
            Task {
                await contentChange { () async throws(FormatFault) in
                    try await notebook.importImage(image, on: page, centredOn: point)
                }
            }
        } else if let words = pasteboard.string {
            let text = palette.text
            pasteNow { () throws(FormatFault) in
                try notebook.pasteText(words, style: text.style, alignment: text.alignment, on: page, centredOn: point)
            }
        } else {
            TNLog.event(.canvas, "paste found nothing on the pasteboard it can place")
        }
    }

    /// `contentChange`'s shape in one turn: the last refusal clears, an open
    /// text box commits, the notebook acts, and the drain pushes what it did.
    private func pasteNow(_ act: () throws(FormatFault) -> Void) {
        guard !isReading else { return }
        lastContentError = nil
        commitTextEditing()
        do { try act() } catch { lastContentError = error }
        binding.drain()
    }

    /// The first image the pasteboard holds, as the bytes it was copied in,
    /// so the import converts the original and not a picture of it; failing
    /// that, the picture UIKit makes of it.
    private static func imageBytes(on pasteboard: UIPasteboard) -> Data? {
        for type in pasteboard.types where UTType(type)?.conforms(to: .image) == true {
            if let data = pasteboard.data(forPasteboardType: type) { return data }
        }
        return pasteboard.image?.pngData()
    }
}

/// A selection on the pasteboard, as `Clipboard.selectionType` holds it.
/// Its strokes belong to no page and its layers to none, and a paste mints
/// each a new identity (`Docs/Contract.md`, *Copied strokes belong to no
/// page*). It is input, so what does not read is refused, never repaired.
struct CopiedSelection {
    let notebook: NotebookID
    /// Its strokes and its layers, or why the strokes do not read.
    let read: Result<(ink: Ink, layers: [Layer]), InkDecodeFault>
    let assets: [String: Data]
    let data: Data

    private struct Record: Codable {
        var notebook: String
        var strokes: Data?
        /// What is written on its sticky notes (`CopiedInk`).
        var held: [String: Data]?
        var tasks: Data?
        var layers: [Data]
        var assets: [String: Data]
    }

    init?(notebook: NotebookID, ink: Ink?, layers: [Layer], assets: [String: Data]) {
        var files: [Data] = []
        for layer in layers {
            guard let file = try? LayerFile.encode(layer) else { return nil }
            files.append(file)
        }
        let copied = ink.map { CopiedInk($0, among: layers) }
        let record = Record(notebook: notebook.raw.uuidString, strokes: copied?.own, held: copied?.held, tasks: copied?.tasks, layers: files, assets: assets)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(record) else { return nil }
        self.notebook = notebook
        self.read = .success((ink ?? Ink(), layers))
        self.assets = assets
        self.data = data
    }

    init?(_ data: Data) {
        guard let record = try? PropertyListDecoder().decode(Record.self, from: data),
              let notebookID = UUID(uuidString: record.notebook) else { return nil }
        var layers: [Layer] = []
        for file in record.layers {
            guard let object = try? JSONSerialization.jsonObject(with: file) as? [String: Any],
                  let named = object["layerID"] as? String, let uuid = UUID(uuidString: named),
                  case .success(let layer) = LayerFile.decode(file, expecting: LayerID(raw: uuid))
            else { return nil }
            layers.append(layer)
        }
        self.notebook = NotebookID(raw: notebookID)
        self.read = CopiedInk(own: record.strokes ?? InkEngine.encode(Ink()), held: record.held, tasks: record.tasks).read(among: layers)
        self.assets = record.assets
        self.data = data
    }
}
