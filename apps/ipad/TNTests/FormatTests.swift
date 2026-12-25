import CoreGraphics
import Foundation
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel

/// Every JSON object the space holds and the keys it carries, written out
/// by hand at the paths `keySets(of:at:)` spells, each starting from the
/// field that holds it. What this build writes must match them
/// (`KeySetPins`), and so must the golden corpus, in both directions
/// (`GoldenCorpusTests`).
let spaceKeyPins: [String: Set<String>] = {
    let layer: Set<String> = ["layerID", "kind", "transform", "locked"]
    let rect: Set<String> = ["x", "y", "width", "height"]
    var pins: [String: Set<String>] = [
        "page": ["id", "width", "height", "paper"],
        "template": ["templateID", "paper"],
        "element": ["elementID", "layers"],
        "card": ["cardID", "made", "question", "answer"],
        "review": ["at", "day", "answer"],
        "page.paper(image)": ["kind", "asset"],
        "page.paper(pdf)": ["kind", "asset", "sourcePageIndex"],
        "pageTrash": ["trashed"],
        "view": ["currentPageID"],
        "board": ["id", "paper"],
        "board.paper(blank)": ["kind"],
        "board.paper(dotted)": ["kind"],
        "board.paper(grid)": ["kind"],
        "board.paper(blank).origin": ["x", "y"],
        "board.paper(dotted).origin": ["x", "y"],
        "board.paper(grid).origin": ["x", "y"],
        "tile": ["column", "row"],
        "recording": ["audio", "stretches"],
        "recording.stretches[]": ["start", "length"],
        "transcript": ["language", "lines"],
        "transcript.lines[]": ["start", "end", "text"],
        "whiteboardView": ["board", "cameras"],
        "whiteboardView.cameras{}": ["centre", "zoom"],
        "whiteboardView.cameras{}.centre": ["x", "y"],
        "layer(image)": layer.union(["image"]),
        "layer(image).image": ["asset", "naturalSize"],
        "layer(image).image.naturalSize": ["width", "height"],
        "layer(image).image.crop": rect.union(["turns"]),
        "layer(pdf)": layer.union(["pdf"]),
        "layer(pdf).pdf": ["asset", "sourcePageIndex", "sourceExtent"],
        "layer(pdf).pdf.sourceExtent": rect.union(["rotation"]),
        "layer(link)": layer.union(["link"]),
        "layer(link).link": ["rect", "target"],
        "layer(link).link.rect": rect,
        "layer(link).link.target(internal)": ["scope", "pageID"],
        "layer(link).link.target(external)": ["scope", "notebookID", "pageID"],
        "layer(text)": layer.union(["text"]),
        "layer(text).text": ["rect", "runs", "alignment"],
        "layer(text).text.rect": rect,
        "layer(text).text.runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "layer(note)": layer.union(["note"]),
        "layer(note).note": ["rect", "anchor", "text"],
        "layer(note).note.rect": rect,
        "layer(note).note.anchor": rect,
        "layer(tape)": layer.union(["tape"]),
        "layer(tape).tape": ["color"],
        "layer(sticky)": layer.union(["sticky", "raised"]),
        "layer(sticky).sticky": ["size", "color"],
        "layer(sticky).sticky.text": ["rect", "runs", "alignment"],
        "layer(sticky).sticky.text.rect": rect,
        "layer(sticky).sticky.text.runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "layer(shape)": layer.union(["shape"]),
        "layer(shape).shape": ["size", "form", "border"],
        "layer(shape).shape.text": ["rect", "runs", "alignment"],
        "layer(shape).shape.text.rect": rect,
        "layer(shape).shape.text.runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "layer(arrow)": layer.union(["arrow"]),
        "layer(arrow).arrow": ["from", "to", "color"],
        "layer(arrow).arrow.from": ["at"],
        "layer(arrow).arrow.to": ["at"],
        "layer(arrow).arrow.text": ["rect", "runs", "alignment"],
        "layer(arrow).arrow.text.rect": rect,
        "layer(arrow).arrow.text.runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "layer(leaf)": layer.union(["leaf"]),
        "layer(leaf).leaf": ["size", "paper"],
        "layer(table)": layer.union(["table", "raised"]),
        // Whole in a copy and a saved element, and apart in the space.
        "layer(table).table": [],
        "layer(table).table.columns[]": ["id", "width"],
        "layer(table).table.rows[]": ["id", "height"],
        "layer(table).table.rows[].cells[]": ["column", "runs"],
        "layer(table).table.rows[].cells[].runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "tableColumn": ["width"],
        "tableRow": ["height"],
        "cell": ["column"],
        "words": ["runs"],
        "words.runs[]": ["string", "font", "size", "bold", "italic", "underline", "color"],
        "folder": ["formatVersion", "folderID", "color", "symbol"],
        "trashed": ["formatVersion", "originPathHint", "originName", "deletedAt"],
    ]
    // A drawn paper is written one way, in a page's record, in a template's
    // and in that of a page lying on a board.
    for paper in ["page.paper", "template.paper", "layer(leaf).leaf.paper"] {
        for kind in ["blank", "lined", "grid", "dotted"] {
            pins["\(paper)(\(kind))"] = ["kind"]
            pins["\(paper)(\(kind)).layout"] = []
            pins["\(paper)(\(kind)).layout.margins"] = []
        }
        for kind in ["blank", "lined"] { pins["\(paper)(\(kind)).artwork"] = ["asset"] }
        pins["\(paper)(blank).planner"] = ["span", "first"]
        pins["\(paper)(lined).layout.side"] = ["at"]
        pins["\(paper)(lined).layout.staff"] = ["lines", "gap"]
    }
    return pins
}()

/// The keys an object carries only where they say something, by the path of
/// its pin. Each is in the golden corpus on one object or another.
let spaceOptionalKeys: [String: Set<String>] = {
    var keys: [String: Set<String>] = [
        "page": ["rotation"],
        "board.paper(blank)": ["spacing", "origin"],
        "board.paper(dotted)": ["spacing", "origin"],
        "board.paper(grid)": ["spacing", "origin"],
        "template": ["width", "height"],
        "card": ["page", "taped"],
        "pageTrash": ["after"],
        "layer(image).image": ["crop"],
        "layer(text).text": ["mode", "paragraphs", "spacing", "hugs"],
        "layer(text).text.runs[]": ["highlight", "link"],
        "layer(sticky).sticky": ["text", "folded"],
        "layer(shape).shape": ["fill", "line", "text"],
        "layer(arrow).arrow": ["route", "heads", "line", "scale", "text"],
        "layer(arrow).arrow.from": ["layer", "side", "way"],
        "layer(arrow).arrow.to": ["layer", "side", "way"],
        "layer(table).table": ["header", "columns", "rows"],
        "layer(table).table.columns[]": ["alignment", "color"],
        "layer(table).table.rows[]": ["color", "cells"],
        "layer(table).table.rows[].cells[]": ["paragraphs"],
        "tableColumn": ["alignment", "color"],
        "tableRow": ["color"],
        "words": ["paragraphs"],
    ]
    for paper in ["page.paper", "template.paper", "layer(leaf).leaf.paper"] {
        let all: Set<String> = ["layout", "color", "weight", "marginColor"]
        keys["\(paper)(blank)"] = all.union(["artwork", "planner"])
        keys["\(paper)(lined)"] = all.union(["spacing", "lineColor", "artwork"])
        for kind in ["grid", "dotted"] { keys["\(paper)(\(kind))"] = all.union(["spacing", "lineColor"]) }
        for kind in ["blank", "lined", "grid", "dotted"] {
            keys["\(paper)(\(kind)).layout"] = ["margins", "columns", "rows", "gap", "frames", "header", "side", "footer"]
            keys["\(paper)(\(kind)).layout.margins"] = ["top", "bottom", "leading", "trailing"]
            keys["\(paper)(\(kind)).artwork"] = ["sourcePageIndex", "colors"]
        }
        keys["\(paper)(lined).layout"]?.formUnion(["checkboxes", "staff"])
        keys["\(paper)(lined).layout.side"] = ["double", "clear"]
    }
    for kind in ["image", "pdf", "link", "text", "note", "tape", "shape", "arrow", "leaf"] { keys["layer(\(kind))"] = ["raised"] }
    return keys
}()

/// Whether an object carries its pin's keys, all of them, and no other but
/// the ones it may.
func isPinned(_ object: (path: String, keys: Set<String>)) -> Bool {
    guard let pin = spaceKeyPins[object.path] else { return false }
    return object.keys.isSuperset(of: pin) && object.keys.subtracting(pin).isSubset(of: spaceOptionalKeys[object.path] ?? [])
}

/// The optional keys `objects` carry between them.
func optionalKeys(in objects: [(path: String, keys: Set<String>)]) -> Set<String> {
    objects.reduce(into: []) { $0.formUnion($1.keys.subtracting(spaceKeyPins[$1.path] ?? [])) }
}

@Suite("Format: key sets are pinned")
struct KeySetPins {
    @Test("Every object in every field this build writes carries exactly its pin's keys, and every pin is written")
    func everyObjectCarriesItsPin() throws {
        let papers: [Paper] = DrawnPaper.allCases.map { Paper.drawn(PageTemplate($0)) } + [
            .image(AssetRef(id: AssetID(), format: .heic)), .pdf(AssetRef(id: AssetID(), format: .pdf), sourcePageIndex: 3),
            .drawn(PageTemplate(.lined, spacing: 20, layout: .cornell, color: .yellow)),
        ] + Golden.papersNow.map(Paper.drawn)
        let external = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(
            rect: PageRect(x: 1, y: 1, width: 10, height: 10),
            target: .externalPage(notebook: NotebookID(), page: PageID()))))
        var written = keySets(of: try jsonObject(Codecs.encode(ViewState(currentPageID: PageID()))), at: "view")
            + keySets(of: try jsonObject(Codecs.encode(FolderFile(folderID: FolderID(), decoration: .plain))), at: "folder")
            + keySets(of: try jsonObject(Codecs.encode(TrashOrigin(
                formatVersion: TrashOrigin.currentFormatVersion, originPathHint: "", originName: "a", deletedAt: Date()))), at: "trashed")
        for ground in Golden.grounds(at: Golden.schema) {
            written += keySets(of: try jsonObject(Codecs.encode(BoardRecord(id: BoardID(), ground: ground))), at: "board")
        }
        written += keySets(of: try jsonObject(Codecs.encode(TileCell(column: -1, row: 2))), at: "tile")
            + keySets(of: try jsonObject(Codecs.encode(WhiteboardViewState(board: BoardID(), cameras: [BoardID(): .home]))), at: "whiteboardView")
        written += keySets(of: try jsonObject(Codecs.encode(
            SpaceStore.RecordingRecord(audio: Golden.recording.audio, stretches: Golden.recording.stretches))), at: "recording")
            + keySets(of: try jsonObject(Codecs.encode(Golden.recording.transcript)), at: "transcript")
        for paper in papers {
            for geometry in [PageGeometry.letter, .letter.rotated(by: .clockwise)] {
                written += keySets(of: try jsonObject(Codecs.encode(PageRecord(id: PageID(), geometry: geometry, paper: paper))), at: "page")
            }
        }
        for template in Golden.papersNow {
            let record = TemplateRecord(TemplateID(), template, template.artwork == nil ? nil : .letter)
            written += keySets(of: try jsonObject(Codecs.encode(record)), at: "template")
        }
        written += keySets(of: try jsonObject(Codecs.encode(ElementRecord(elementID: ElementID(), layers: [LayerID()]))), at: "element")
        written += keySets(of: try jsonObject(Codecs.encode(CardRecord(
            cardID: CardID(), made: 1, page: PageID(), taped: true, question: [LayerID()], answer: []))), at: "card")
            + keySets(of: try jsonObject(Codecs.encode(ReviewRecord(at: 1, day: StudyDay(number: 1), answer: .good))), at: "review")
        for after in [PageID(), nil] {
            written += keySets(of: try jsonObject(Codecs.encode(SpaceStore.TrashMark(trashed: Date(), after: after))), at: "pageTrash")
        }
        for layer in [Fixture.imageLayer(), Fixture.croppedLayer(), Fixture.pdfLayer(), Fixture.linkLayer(to: PageID()), external, Fixture.textLayer(), Fixture.noteLayer(), Fixture.tapeLayer(), Fixture.stickyLayer(), Fixture.shapeLayer(), Fixture.arrowLayer(), Fixture.tableLayer()] + Golden.papersNow.map(Fixture.leafLayer) + DrawnPaper.allCases.map({ Fixture.leafLayer(PageTemplate($0)) }) {
            written += keySets(of: try jsonObject(LayerFile.encode(layer)), at: "layer")
                + keySets(of: try jsonObject(LayerFile.encode(layer.withRaised(1_800_000_000_123))), at: "layer")
        }
        // A table's rows, columns and cells as the space has them.
        let table = Fixture.tableLayer().table!
        written += keySets(of: try jsonObject(LayerFile.encode(Fixture.tableLayer(), apart: true)), at: "layer")
        for column in table.columns { written += keySets(of: try jsonObject(Codecs.encode(TableFiles.Column(column))), at: "tableColumn") }
        for row in table.rows {
            written += keySets(of: try jsonObject(Codecs.encode(TableFiles.Row(row))), at: "tableRow")
            for (column, words) in row.words {
                written += keySets(of: try jsonObject(Codecs.encode(TableFiles.Cell(column: column))), at: "cell") + keySets(of: try jsonObject(Codecs.encode(words)), at: "words")
            }
        }
        // A text in each way of typing, its new keys among them.
        let runs = [TextRun(string: "one", style: .body)], rect = PageRect(x: 1, y: 1, width: 100, height: 24)
        for text in [
            TextLayer(rect: rect, runs: runs, alignment: .leading, paragraphs: [.todo], spacing: 24, hugs: true),
            TextLayer(rect: rect, runs: [TextRun(string: "x", style: TextStyle(
                font: .system, size: 16, bold: false, italic: false, underline: false, color: TextStyle.body.color, highlight: TextStyle.marker, link: "https://example.com"
            ))], alignment: .leading),
            TextLayer(rect: rect, runs: runs, alignment: .leading, mode: .page), TextLayer(rect: rect, runs: runs, alignment: .leading, mode: .markdown),
        ] {
            written += keySets(of: try jsonObject(LayerFile.encode(Layer(id: LayerID(), transform: .identity, payload: .text(text)))), at: "layer")
        }
        for object in written {
            #expect(isPinned(object), "\(object.path) carries \(object.keys.sorted())")
        }
        #expect(Set(written.map(\.path)) == Set(spaceKeyPins.keys))
        #expect(optionalKeys(in: written) == Set(spaceOptionalKeys.values.joined()))
    }
}

@Suite("Format: strict decode refuses by name")
struct StrictDecode {
    @Test("An extra key in any object of any file, at any depth, is refused naming its path")
    func anExtraKeyAtEveryLevelIsRefused() throws {
        var walked = Set<String>()
        for shape in try everyShape() {
            let variants = everyObject(in: shape.object) { path, object in
                walked.insert(path)
                var wide = object
                wide["extra"] = true
                return [(FormatFault.unknownKey(path.isEmpty ? "extra" : "\(path).extra").description, wide)]
            }
            for variant in variants {
                #expect(shape.refusal(try jsonData(try #require(variant.tree as? [String: Any]))) == variant.said, "\(shape.file)")
            }
        }
        #expect(walked.isSuperset(of: [
            "paper", "image", "image.naturalSize", "image.crop", "pdf.sourceExtent", "link.rect", "link.target", "text.rect", "text.runs[1]",
            "note", "note.rect", "note.anchor", "tape", "sticky", "sticky.text", "sticky.text.rect", "sticky.text.runs[0]",
            "shape", "shape.text.rect", "shape.text.runs[0]", "arrow", "arrow.from", "arrow.to", "arrow.text.rect", "arrow.text.runs[0]", "leaf", "leaf.paper",
            "table", "table.columns[1]", "table.rows[1]", "table.rows[0].cells[0]", "table.rows[0].cells[0].runs[0]",
        ]))
    }

    @Test("A key missing from any object of any file, at any depth, is refused naming it")
    func aMissingKeyAtEveryLevelIsRefused() throws {
        for shape in try everyShape() {
            let variants = everyObject(in: shape.object) { path, object in
                // What each of these says when there is nothing to say.
                let mayBeLeftOut = path.hasPrefix("table") ? ["header", "alignment", "color", "cells", "paragraphs"].filter { !(path.contains("runs[") && $0 == "color") } : [
                    "sticky": ["text", "folded"], "image": ["crop"], "shape": ["fill", "line", "text"], "arrow": ["route", "heads", "line", "scale", "text"],
                ][path] ?? []
                return object.keys.filter { !mayBeLeftOut.contains($0) }.map { key in
                    var short = object
                    short.removeValue(forKey: key)
                    // Its place in the ink is a rule of its own, not a key's.
                    if path.isEmpty, key == "raised", let id = (object["layerID"] as? String).flatMap(UUID.init(uuidString:)) {
                        let isTable = object["kind"] as? String == "table"
                        return ("\(isTable ? LayerFault.invalidTable(LayerID(raw: id)) : .invalidSticky(LayerID(raw: id)))", short)
                    }
                    // A layer file's ID is read before any key, to name the file.
                    let said = path.isEmpty && key == "layerID" ? "layerID is not a canonical UUID" : FormatFault.missingKey(key).description
                    return (said, short)
                }
            }
            for variant in variants {
                #expect(shape.refusal(try jsonData(try #require(variant.tree as? [String: Any]))) == variant.said, "\(shape.file)")
            }
        }
    }

    @Test("A paper kind this build does not write refuses the page's record, by its name before its keys")
    func paperOfAnUnwrittenKindRefusesTheRecord() throws {
        var object = try jsonObject(try Codecs.encode(Fixture.index(pages: 1).pages[0]))
        let asset = AssetRef(id: AssetID(), format: .heic).fileName
        for paper: [String: Any] in [["kind": "parchment"], ["kind": "parchment", "asset": asset]] {
            object["paper"] = paper
            let data = try jsonData(object)
            let fault = #expect(throws: FormatFault.self) { try Codecs.decodeStrict(PageRecord.self, from: data) }
            guard case .corruptJSON(let detail) = fault else { Issue.record("\(String(describing: fault))"); continue }
            #expect(detail.hasSuffix("paper kind parchment is not one this build writes"))
        }
    }

    @Test("A bookmark naming a page the index does not hold refuses the notebook")
    func bookmarkWithoutItsPage() throws {
        let index = Fixture.index(pages: 2)
        let stray = PageID()
        let broken = index.withBookmarks([PageBookmark(page: stray, title: "gone")])
        #expect(throws: NotebookIndexFault.bookmarkedPageMissing(stray)) { try broken.validated() }
    }

    @Test("Two bookmarks for one page refuse the notebook")
    func twoBookmarksForOnePage() throws {
        let index = Fixture.index(pages: 2)
        let page = index.pageIDs[0]
        let broken = index.withBookmarks([
            PageBookmark(page: page, title: "one"),
            PageBookmark(page: page, title: "two"),
        ])
        #expect(throws: NotebookIndexFault.duplicateBookmark(page)) { try broken.validated() }
    }

    @Test("`withPages` that drops a page drops its bookmark, and the result validates")
    func withPagesDropsOrphanedBookmarks() throws {
        // A save leaves a refused new page out of the index it writes.
        // Without the filter, the written index names a bookmark with no
        // page and this build's own `validated()` refuses to open the
        // notebook ever again.
        let index = Fixture.index(pages: 3)
        let kept = index.pages[0].id
        let dropped = index.pages[1].id
        let marked = index.withBookmarks([
            PageBookmark(page: kept, title: "stays"),
            PageBookmark(page: dropped, title: "goes"),
        ])

        let present = marked.withPages(marked.pages.filter { $0.id != dropped })
        #expect(present.bookmarks.map(\.page) == [kept])
        #expect(throws: Never.self) { try present.validated() }
    }

    @Test("Every paper kind round-trips through a page's record")
    func paperKinds() throws {
        let heic = AssetRef(id: AssetID(), format: .heic)
        let pdf = AssetRef(id: AssetID(), format: .pdf)
        let papers: [Paper] = DrawnPaper.allCases.map { Paper.drawn(PageTemplate($0)) } + [.image(heic), .pdf(pdf, sourcePageIndex: 3)]
        for paper in papers {
            let record = PageRecord(id: PageID(), geometry: .letter, paper: paper)
            #expect(try Codecs.decodeStrict(PageRecord.self, from: Codecs.encode(record)) == record)
        }
    }

    @Test("A drawn paper writes only what is not its kind's default, so a page from before templates is the same bytes")
    func templatesWriteWhatTheyChange() throws {
        func written(_ template: PageTemplate) throws -> [String: Any] {
            let record = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(template))
            #expect(try Codecs.decodeStrict(PageRecord.self, from: Codecs.encode(record)) == record)
            return try #require(try jsonObject(Codecs.encode(record))["paper"] as? [String: Any])
        }
        for kind in DrawnPaper.allCases {
            #expect(try written(PageTemplate(kind)) as NSDictionary == ["kind": kind.rawValue])
            for color in PaperColor.presets where color != .white {
                #expect(try written(PageTemplate(kind, color: color)) as NSDictionary == ["kind": kind.rawValue, "color": color.name])
            }
        }
        #expect(PageTemplate(.lined, spacing: 24) == .lined, "one value for one picture")
        #expect(PageTemplate(.lined, layout: .ruled) == .lined)
        for (name, layout) in PaperLayout.named {
            #expect(try written(PageTemplate(.lined, layout: layout)) as NSDictionary == ["kind": "lined", "layout": name])
        }
        #expect(
            try written(PageTemplate(.lined, spacing: 20, layout: .cornell, color: .yellow)) as NSDictionary
                == ["kind": "lined", "spacing": 20, "layout": "cornell", "color": "yellow"]
        )
    }

    @Test("A record from before templates reads as the paper it was drawn with")
    func papersFromBeforeTemplates() throws {
        for (kind, spacing) in [("blank", nil), ("lined", 24), ("grid", 18), ("dotted", 18)] as [(String, Double?)] {
            var object = try jsonObject(try Codecs.encode(PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank))))
            object["paper"] = ["kind": kind]
            let template = try #require(try Codecs.decodeStrict(PageRecord.self, from: try jsonData(object)).paper.drawn)
            #expect(template.pattern.rawValue == kind && template.spacing == spacing)
            #expect(template.layout == template.pattern.standardLayout && template.color == .white)
        }
    }

    @Test("A template this build would not write refuses the record: a name it doesn't know, a key its kind has no use for, a default spelled out, a spacing out of bounds")
    func templatesAreRefused() throws {
        let refused: [([String: Any], String)] = [
            (["kind": "lined", "layout": "music"], "paper layout music is not one this build writes"),
            (["kind": "grid", "color": "plaid"], "paper color plaid is not one this build writes"),
            (["kind": "blank", "spacing": 20], "blank paper has no spacing"),
            (["kind": "grid", "layout": ["checkboxes": true]], "grid paper has no lines to group or check"),
            (["kind": "lined", "spacing": 4], "spacing is outside its bounds: 4.0"),
            (["kind": "lined", "spacing": 73], "spacing is outside its bounds: 73.0"),
            (["kind": "lined", "spacing": 24], "paper.spacing"),
            (["kind": "lined", "layout": ["margins": ["top": 72]]], "paper.layout"),
            (["kind": "lined", "color": "white"], "paper.color"),
            (["kind": "lined", "margin": 3], "paper.margin"),
        ]
        var object = try jsonObject(try Codecs.encode(Fixture.index(pages: 1).pages[0]))
        for (paper, said) in refused {
            object["paper"] = paper
            let data = try jsonData(object)
            let fault = #expect(throws: FormatFault.self) { try Codecs.decodeStrict(PageRecord.self, from: data) }
            #expect(fault?.description.contains(said) == true, "\(paper) said \(String(describing: fault))")
        }
    }

    @Test("An asset paper naming a file of the other format refuses the record")
    func assetPaperOfTheOtherFormat() throws {
        let assets: [(Paper, AssetRef)] = [
            (.image(AssetRef(id: AssetID(), format: .heic)), AssetRef(id: AssetID(), format: .pdf)),
            (.pdf(AssetRef(id: AssetID(), format: .pdf), sourcePageIndex: 2), AssetRef(id: AssetID(), format: .heic)),
        ]
        for (paper, wrongFormat) in assets {
            var object = try jsonObject(try Codecs.encode(PageRecord(id: PageID(), geometry: .letter, paper: paper)))
            var mismatched = try #require(object["paper"] as? [String: Any])
            mismatched["asset"] = wrongFormat.fileName
            object["paper"] = mismatched
            #expect(throws: (any Error).self) { try Codecs.decodeStrict(PageRecord.self, from: try jsonData(object)) }
        }
    }

    @Test("A layer file naming a kind this build does not write is unreadable and says why")
    func layerFileRefusals() throws {
        var unknown = try jsonObject(try LayerFile.encode(Fixture.imageLayer()))
        unknown["kind"] = "hologram"
        unknown["hologram"] = ["body": "hi"]
        unknown.removeValue(forKey: "image")
        let id = LayerID(raw: UUID(uuidString: unknown["layerID"] as! String)!)
        #expect(LayerFile.decode(try jsonData(unknown), expecting: id) == .failure(.fileUnreadable(id, "layer kind hologram is not one this build writes")))
    }

    @Test("A locked layer of every kind round-trips locked, and an unlocked one unlocked")
    func lockRoundTrips() throws {
        for layer in [Fixture.imageLayer(), Fixture.croppedLayer(), Fixture.pdfLayer(), Fixture.linkLayer(to: PageID()), Fixture.textLayer()] {
            #expect(layer.locked == false)
            #expect(LayerFile.decode(try LayerFile.encode(layer), expecting: layer.id) == .success(layer))
            let locked = layer.withLock(true)
            let object = try jsonObject(try LayerFile.encode(locked))
            #expect(object["locked"] as? Bool == true)
            let decoded = LayerFile.decode(try LayerFile.encode(locked), expecting: locked.id)
            #expect(decoded == .success(locked))
            #expect(try decoded.get().locked)
            #expect(decoded != .success(layer), "the lock is part of the value")
        }
    }

    @Test("A layer above any of the ink says when it was raised, and one that says nothing is beneath it all")
    func raisedRoundTrips() throws {
        for layer in [Fixture.imageLayer(), Fixture.croppedLayer(), Fixture.pdfLayer(), Fixture.linkLayer(to: PageID()), Fixture.textLayer(), Fixture.noteLayer(), Fixture.tapeLayer()] {
            let raised = layer.withRaised(1_800_000_000_123)
            var object = try jsonObject(try LayerFile.encode(raised))
            let plain = try jsonObject(try LayerFile.encode(layer))
            #expect(Set(object.keys) == Set(plain.keys).union(["raised"]))
            #expect(LayerFile.decode(try LayerFile.encode(raised), expecting: layer.id) == .success(raised))
            let never = layer.withRaised(.max)
            #expect(LayerFile.decode(try LayerFile.encode(never), expecting: layer.id) == .failure(.invalidRaised(layer.id)))
            object.removeValue(forKey: "raised")
            #expect(LayerFile.decode(try jsonData(object), expecting: layer.id) == .success(layer))
        }
    }

    @Test("A link layer with a non-identity transform, or an external target, round-trips or refuses as specified")
    func linkShapes() throws {
        let external = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(
            rect: PageRect(x: 1, y: 1, width: 10, height: 10),
            target: .externalPage(notebook: NotebookID(), page: PageID()))))
        #expect(LayerFile.decode(try LayerFile.encode(external), expecting: external.id) == .success(external))
        let skewed = Fixture.linkLayer(to: PageID()).withTransform(.scale(2))
        #expect(LayerFile.decode(try LayerFile.encode(skewed), expecting: skewed.id) == .failure(.linkTransformNotIdentity(skewed.id)))
    }

    @Test("A text layer round-trips its runs and refuses a bad color or a non-identity transform")
    func textShapes() throws {
        let text = Fixture.textLayer()
        #expect(LayerFile.decode(try LayerFile.encode(text), expecting: text.id) == .success(text))
        let bad = Layer(id: LayerID(), transform: .identity, payload: .text(TextLayer(
            rect: PageRect(x: 0, y: 0, width: 10, height: 10),
            runs: [TextRun(string: "x", font: TextFont.system.rawValue, size: 16, bold: false, italic: false, underline: false, color: "red")],
            alignment: .center)))
        #expect(LayerFile.decode(try LayerFile.encode(bad), expecting: bad.id) == .failure(.invalidText(bad.id)))
        let moved = text.withTransform(.translation(x: 1, y: 1))
        #expect(LayerFile.decode(try LayerFile.encode(moved), expecting: moved.id) == .failure(.textTransformNotIdentity(moved.id)))
    }
}

/// A field of every JSON shape the space holds, each paper and layer kind
/// and both link scopes among them, with how its reader words a refusal:
/// nil when the field reads.
private func everyShape() throws -> [(file: String, object: [String: Any], refusal: (Data) -> String?)] {
    func reading(_ read: @escaping (Data) throws -> Void) -> (Data) -> String? {
        { data in
            do { try read(data); return nil } catch { return "\(error)" }
        }
    }
    let papers: [Paper] = [.drawn(.lined), .image(AssetRef(id: AssetID(), format: .heic)), .pdf(AssetRef(id: AssetID(), format: .pdf), sourcePageIndex: 3)]
    var shapes: [(file: String, object: [String: Any], refusal: (Data) -> String?)] = [
        ("view", try jsonObject(Codecs.encode(ViewState(currentPageID: PageID()))),
         reading { _ = try Codecs.decodeStrict(ViewState.self, from: $0) }),
        ("folder", try jsonObject(Codecs.encode(FolderFile(folderID: FolderID(), decoration: .plain))),
         reading { _ = try Codecs.decodeStrict(FolderFile.self, from: $0) }),
        ("page trash", try jsonObject(Codecs.encode(SpaceStore.TrashMark(trashed: Date(), after: nil))),
         reading { _ = try Codecs.decodeStrict(SpaceStore.TrashMark.self, from: $0) }),
        ("board", try jsonObject(Codecs.encode(BoardRecord(id: BoardID(), ground: .grid))),
         reading { _ = try Codecs.decodeStrict(BoardRecord.self, from: $0) }),
        ("tile", try jsonObject(Codecs.encode(TileCell(column: -1, row: 2))),
         reading { _ = try Codecs.decodeStrict(TileCell.self, from: $0) }),
        ("camera", try jsonObject(Codecs.encode(BoardCamera(centre: CGPoint(x: 1, y: 2), zoom: 0.5))),
         reading { _ = try Codecs.decodeStrict(BoardCamera.self, from: $0) }),
        ("recording", try jsonObject(Codecs.encode(SpaceStore.RecordingRecord(
            audio: Golden.recording.audio, stretches: Golden.recording.stretches))),
         reading { _ = try Codecs.decodeStrict(SpaceStore.RecordingRecord.self, from: $0) }),
        ("transcript", try jsonObject(Codecs.encode(Golden.recording.transcript)),
         reading { _ = try Codecs.decodeStrict(Transcript.self, from: $0) }),
    ]
    for paper in papers {
        shapes.append(("\(paper) page", try jsonObject(Codecs.encode(PageRecord(id: PageID(), geometry: .letter, paper: paper))),
                       reading { _ = try Codecs.decodeStrict(PageRecord.self, from: $0) }))
    }
    let external = Layer(id: LayerID(), transform: .identity, payload: .link(LinkLayer(
        rect: PageRect(x: 1, y: 1, width: 10, height: 10),
        target: .externalPage(notebook: NotebookID(), page: PageID()))))
    for layer in [Fixture.imageLayer(), Fixture.croppedLayer(), Fixture.pdfLayer(), Fixture.linkLayer(to: PageID()), external, Fixture.textLayer(), Fixture.noteLayer(), Fixture.tapeLayer(), Fixture.stickyLayer(), Fixture.shapeLayer(), Fixture.arrowLayer(), Fixture.leafLayer(.lined), Fixture.tableLayer()] {
        shapes.append(("\(layer.payload.kind) layer", try jsonObject(LayerFile.encode(layer)), { data in
            switch LayerFile.decode(data, expecting: layer.id) {
            case .success: nil
            case .failure(.fileUnreadable(_, let detail)): detail
            case .failure(let fault): "\(fault)"
            }
        }))
    }
    return shapes
}

/// The tree once for each object in it and each edit `edits` makes to that
/// object, with what the edit says the reader should answer. Paths are
/// spelled as `Codecs.decodeStrict` spells them.
private func everyObject(
    in node: Any, at path: String = "", _ edits: (String, [String: Any]) -> [(String, [String: Any])]
) -> [(said: String, tree: Any)] {
    switch node {
    case let object as [String: Any]:
        var trees: [(said: String, tree: Any)] = edits(path, object).map { ($0.0, $0.1) }
        for (key, child) in object {
            for edited in everyObject(in: child, at: path.isEmpty ? key : "\(path).\(key)", edits) {
                var copy = object
                copy[key] = edited.tree
                trees.append((edited.said, copy))
            }
        }
        return trees
    case let array as [Any]:
        var trees: [(said: String, tree: Any)] = []
        for (offset, element) in array.enumerated() {
            for edited in everyObject(in: element, at: "\(path)[\(offset)]", edits) {
                var copy = array
                copy[offset] = edited.tree
                trees.append((edited.said, copy))
            }
        }
        return trees
    default:
        return []
    }
}

@Suite("Format: the space store")
struct StoreTests {
    @Test("A save is reproduced exactly by a fresh store's load and loadPage")
    func roundTrip() async throws {
        let scratch = try Scratch("roundtrip")
        let (store, index, layer) = try await Fixture.populated(at: scratch.notebookURL)
        let reopened = NotebookStore(space: try SpaceStore(base: scratch.notebookURL), notebookID: store.notebookID)
        let loaded = try await reopened.load()
        #expect(loaded.index == index)
        #expect(loaded.pageFaults.isEmpty)
        let page0 = try await reopened.loadPage(index.pageIDs[0])
        #expect(try Ink(data: try #require(page0.inkArchive)).shape == TestInk.drawing(strokes: 2).shape)
        #expect(page0.faults.isEmpty)
        let page1 = try await reopened.loadPage(index.pageIDs[1])
        #expect(try Ink(data: try #require(page1.inkArchive)).shape == TestInk.drawing(strokes: 3, seed: 1).shape)
        #expect(page1.layers == [layer])
        #expect(page1.file.layers == [layer.id])
        let page2 = try await reopened.loadPage(index.pageIDs[2])
        #expect(page2.inkArchive == nil)
        #expect(page2.faults.isEmpty)
        #expect(page2.file.hasInk == false)
    }

    @Test("A page whose paper asset is missing is refused, and the notebook still opens")
    func paperAssetMissing() async throws {
        let scratch = try Scratch("paper-asset")
        let asset = AssetRef(id: AssetID(), format: .heic)
        let index = NotebookIndex(
            notebookID: NotebookID(), createdAt: Date(),
            pages: [PageRecord(id: PageID(), geometry: .letter, paper: .image(asset)),
                    PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.lined))],
            bookmarks: [])
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index)
        try await store.writeAsset(Fixture.archive(4, count: 256), asset)
        #expect(try await store.load().pageFaults.isEmpty)

        try FileManager.default.removeItem(at: store.assetURL(asset))
        let loaded = try await store.load()
        #expect(loaded.index.pageIDs == index.pageIDs)
        #expect(loaded.pageFaults[index.pageIDs[0]] == [.paperAssetMissing(asset.fileName)])
        #expect(loaded.pageFaults[index.pageIDs[1]] == nil)
    }

    @Test("A notebook the space does not hold is noPackage, never nil or a blank notebook")
    func noNotebook() async throws {
        let scratch = try Scratch("nonotebook")
        let store = NotebookStore(space: try SpaceStore(base: scratch.notebookURL), notebookID: NotebookID())
        await #expect(throws: FormatFault.noPackage) { try await store.load() }
    }

    @Test("A save that changes nothing adds no patch; one that changes a page adds one")
    func writesOnlyWhatChanged() async throws {
        let scratch = try Scratch("onlychanged")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let before = try await store.patches()
        let held = try await store.loadPage(index.pageIDs[1]).file
        let unchanged = SaveBatch(index: index, indexChanged: true, pages: [
            PageWrite(file: held, ink: .unchanged, layerFiles: []),
        ])
        let report = try await store.save(unchanged)
        #expect(report.refusals.isEmpty && report.committed == [index.pageIDs[1]])
        #expect(try await store.patches() == before)

        let changed = SaveBatch(index: index, indexChanged: false, pages: [
            PageWrite(file: PageFile(pageID: index.pageIDs[0], hasInk: true, layers: []), ink: .archive(TestInk.drawing(strokes: 1, seed: 7).dataRepresentation()), layerFiles: []),
        ])
        #expect(try await store.save(changed).refusals.isEmpty)
        #expect(try await store.patches() == before + 1)
        #expect(try Ink(data: try #require(try await store.loadPage(index.pageIDs[0]).inkArchive)).shape == TestInk.drawing(strokes: 1, seed: 7).shape)
    }

    @Test("A refused new page is absent from the committed index and the other pages commit")
    func refusedNewPageIsAbsent() async throws {
        let scratch = try Scratch("refusednew")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let newPage = PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.grid))
        let intended = index.withPages(index.pages + [newPage]).withBookmarks([PageBookmark(page: newPage.id, title: "New")])
        let dangling = Fixture.imageLayer()  // its asset was never written
        let batch = SaveBatch(index: intended, indexChanged: true, pages: [
            PageWrite(file: PageFile(pageID: newPage.id, hasInk: false, layers: [dangling.id]), ink: .unchanged, layerFiles: [dangling]),
            PageWrite(file: PageFile(pageID: index.pageIDs[2], hasInk: true, layers: []), ink: .archive(TestInk.drawing(strokes: 1).dataRepresentation()), layerFiles: []),
        ])
        let report = try await store.save(batch)
        #expect(report.refusals[newPage.id] == .danglingAsset(dangling.id, dangling.payload.asset!))
        #expect(report.indexWritten)
        #expect(report.omitted == [newPage.id], "the report names the page the written index left out")
        #expect(report.committed.contains(index.pageIDs[2]))
        let loaded = try await store.load()
        #expect(loaded.index.pageIDs == index.pageIDs)
        #expect(loaded.index.bookmarks.isEmpty, "the left-out page's mark went with it")
        #expect(loaded.pageFaults.isEmpty)
    }

    @Test("Ink the engine cannot read refuses its page alone, and the rest of the save commits")
    func unreadableInkRefusesItsPage() async throws {
        let scratch = try Scratch("badink")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let batch = SaveBatch(index: index.withBookmarks([PageBookmark(page: index.pageIDs[2], title: "Kept")]), indexChanged: true, pages: [
            PageWrite(file: PageFile(pageID: index.pageIDs[0], hasInk: true, layers: []), ink: .archive(Fixture.archive(1)), layerFiles: []),
        ])
        let report = try await store.save(batch)
        guard case .encodeFailed(let detail) = report.refusals[index.pageIDs[0]] else {
            Issue.record("expected an ink refusal, got \(String(describing: report.refusals))")
            return
        }
        #expect(detail.hasPrefix("ink: "))
        #expect(try await store.load().index.bookmarks.map(\.title) == ["Kept"])
        #expect(try Ink(data: try #require(try await store.loadPage(index.pageIDs[0]).inkArchive)).shape == TestInk.drawing(strokes: 2).shape)
    }

    @Test("A deleted page dies and an undone delete lives again, with its ink and layers")
    func deleteAndRestore() async throws {
        let scratch = try Scratch("delete-restore")
        let (store, index, layer) = try await Fixture.populated(at: scratch.notebookURL)
        let kept = index.withPages(index.pages.filter { $0.id != index.pageIDs[1] })
        _ = try await store.save(SaveBatch(index: kept, indexChanged: true, pages: []))
        #expect(try await store.load().index.pageIDs == kept.pageIDs)

        _ = try await store.save(SaveBatch(index: index, indexChanged: true, pages: []))
        #expect(try await store.load().index == index)
        let restored = try await store.loadPage(index.pageIDs[1])
        #expect(restored.layers == [layer] && restored.faults.isEmpty)
        #expect(try Ink(data: try #require(restored.inkArchive)).shape == TestInk.drawing(strokes: 3, seed: 1).shape)
    }

    @Test("A layer whose record does not read refuses its page by name, and the rest of the notebook opens")
    func anUnreadableLayerRefusesItsPage() async throws {
        let scratch = try Scratch("badlayer")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        try await store.space.breakPage(index.pageIDs[2], of: index.notebookID)
        let bytes = try await store.loadPage(index.pageIDs[2])
        #expect(bytes.faults.count == 1)
        guard case .layerRefused = bytes.faults.first else { Issue.record("\(bytes.faults)"); return }
        #expect(try await store.loadPage(index.pageIDs[0]).faults.isEmpty)
    }

    @Test("Writing ink to a page whose record says it has none is refused")
    func inkRequiresHasInk() async throws {
        let scratch = try Scratch("inkflag")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        let batch = SaveBatch(index: index, indexChanged: false, pages: [
            PageWrite(file: PageFile(pageID: index.pageIDs[2], hasInk: false, layers: []), ink: .archive(TestInk.drawing(strokes: 1).dataRepresentation()), layerFiles: []),
        ])
        let report = try await store.save(batch)
        #expect(report.refusals[index.pageIDs[2]] == .inkWithoutHasInk)
    }

    @Test("View state is this device's: written, read back, and nil when it does not read")
    func viewState() async throws {
        let scratch = try Scratch("view")
        let (store, index, _) = try await Fixture.populated(at: scratch.notebookURL)
        #expect(await store.readView() == nil)
        try await store.writeView(ViewState(currentPageID: index.pageIDs[1]))
        #expect(await store.readView() == ViewState(currentPageID: index.pageIDs[1]))
        try await store.space.setLocalForTest("view/\(index.notebookID.raw.uuidString)", Data("nonsense".utf8))
        #expect(await store.readView() == nil)
    }

    /// Heap memory is what `malloc_zone_from_ptr` recognizes; a mapping is
    /// not in any zone.
    @Test("An asset is read mapped, never into the heap")
    func readAssetIsMapped() async throws {
        let scratch = try Scratch("asset-mapped")
        let (store, _, layer) = try await Fixture.populated(at: scratch.notebookURL)
        let asset = try await store.readAsset(try #require(layer.payload.asset))
        #expect(asset == Fixture.archive(9, count: 512))
        #expect(asset.withUnsafeBytes { malloc_zone_from_ptr($0.baseAddress) } == nil, "the asset's bytes are heap")
    }

    @Test("An asset write that fails at any stage leaves no asset and no temp file, and a retry lands it")
    func anAssetWriteFailsWhole() async throws {
        for fault: FaultingFileSystem.Fault in [.failStage(nth: 1), .failPublish(nth: 1), .failSync(nth: 1)] {
            let scratch = try Scratch("asset-fault")
            let index = Fixture.index(pages: 1)
            let store = try await NotebookStore.create(at: scratch.notebookURL, index: index, fileSystem: FaultingFileSystem(faults: [fault]))
            let ref = AssetRef(id: AssetID(), format: .pdf)
            await #expect(throws: (any Error).self, "\(fault)") { try await store.writeAsset(Fixture.archive(3, count: 64), ref) }
            let directory = store.space.assetsDirectory(of: index.notebookID)
            let left = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            if case .failSync = fault {
                #expect(left == [ref.fileName], "a sync that failed after the rename leaves the asset named")
            } else {
                #expect(left.isEmpty, "\(fault) left \(left)")
            }
            try await store.writeAsset(Fixture.archive(3, count: 64), ref)
            #expect(try await store.readAsset(ref) == Fixture.archive(3, count: 64))
        }
    }

    @Test("A stat that fails other than by absence refuses the page it touches, never the notebook")
    func aStatFailureRefusesOnlyItsPage() async throws {
        let scratch = try Scratch("stat")
        let paper = AssetRef(id: AssetID(), format: .heic)
        let index = NotebookIndex(
            notebookID: NotebookID(), createdAt: Date(),
            pages: [PageRecord(id: PageID(), geometry: .letter, paper: .image(paper)), PageRecord(id: PageID(), geometry: .letter, paper: .drawn(.blank))],
            bookmarks: [])
        let store = try await NotebookStore.create(at: scratch.notebookURL, index: index, fileSystem: FaultingFileSystem(faults: [.failStat]))
        let loaded = try await store.load()
        #expect(loaded.index == index)
        #expect(Set(loaded.pageFaults.keys) == [index.pageIDs[0]])
        guard case .pageFileUnreadable(let detail) = loaded.pageFaults[index.pageIDs[0]]?.first else {
            Issue.record("\(loaded.pageFaults)")
            return
        }
        #expect(detail.hasPrefix("paper asset \(paper.fileName): "))
    }

    @Test("Dropping a notebook takes its patches, its view and its assets, and leaves another notebook in the space whole")
    func dropTakesOnlyItsNotebook() async throws {
        let scratch = try Scratch("drop")
        let (store, index, layer) = try await Fixture.populated(at: scratch.notebookURL)
        let other = try await NotebookStore.create(in: store.space, index: Fixture.index(pages: 2))
        try await store.writeView(ViewState(currentPageID: index.pageIDs[1]))
        try await store.space.dropNotebook(index.notebookID)
        await #expect(throws: FormatFault.noPackage) { try await store.load() }
        #expect(await store.readView() == nil)
        #expect(try await store.patches() == 0)
        #expect(!FileManager.default.fileExists(atPath: store.assetURL(try #require(layer.payload.asset)).path))
        #expect(try await other.load().index.pages.count == 2)
    }
}
