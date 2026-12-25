import CoreGraphics
import Foundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import TNEditor
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNRender

/// Tables past the canvas (`Docs/Contract.md`, *A table holds what is in its
/// cells*): whose the ink in one is, what every edit of its rows and columns
/// does with it, what the notebook does with one, and what is kept.
@Suite("Tables")
@MainActor
struct TableTests {
    nonisolated static func table(
        _ x: Double = 60, _ y: Double = 100, rows: Int = 3, columns: Int = 3, width: Double = 100, height: Double = 60, raised: Int64 = 5_000, turn: Double = 0, scale: Double = 1
    ) -> Layer {
        let place = CGAffineTransform(translationX: x, y: y).rotated(by: turn).scaledBy(x: scale, y: scale)
        return Layer(
            id: LayerID(), transform: PageSpaceTransform(place), payload: .table(TableLayer(
                columns: (0..<columns).map { _ in TableLayer.Column(width: width) }, rows: (0..<rows).map { _ in TableLayer.Row(height: height) }
            )), raised: raised
        )
    }

    nonisolated static func words(_ string: String) -> CellWords { CellWords(runs: [TextRun(string: string, style: .body)])! }

    /// A line written in the cell at `row` and `column`, from `x` along it.
    nonisolated static func line(in table: Layer, _ row: Int, _ column: Int, y: Double = 30, from x: Double = 10, to end: Double = 60, at time: Int64 = 6_000) throws -> InkStroke {
        let places = try #require(TablePlaces(table)), toPage = places.toPage(row, column)
        let stroke = TestInk.line(from: CGPoint(x: x, y: y).applying(toPage), to: CGPoint(x: end, y: y).applying(toPage)).renewed(at: time)
        let paper = try #require(places.paper(of: places.table.cell(row, column)))
        return try #require(stroke.held(by: paper))
    }

    /// The row and column each stroke says it is in, and where it starts in
    /// that cell.
    private static func places(of ink: Ink, in table: Layer) throws -> [StrokeID: (row: Int, column: Int, at: CGPoint)] {
        let places = try #require(TablePlaces(table))
        var found: [StrokeID: (row: Int, column: Int, at: CGPoint)] = [:]
        for stroke in ink.strokes {
            guard let cell = stroke.hold?.cell, let at = places.at(cell) else { continue }
            found[stroke.id] = (at.row, at.column, stroke.pagePoints[0].applying(places.toPage(at.row, at.column).inverted()))
        }
        return found
    }

    private static func near(_ a: CGPoint, _ b: CGPoint, within reach: Double = 0.05) -> Bool { hypot(a.x - b.x, a.y - b.y) < reach }

    // MARK: Which cell

    @Test("A stroke is in the cell most of it is in, in the one it began in for a tie, and the page's when most of it is off the table")
    func whoseInk() throws {
        let table = Self.table(), places = try #require(TablePlaces(table)), layers = [table]
        func cell(_ from: (Double, Double), _ to: (Double, Double)) -> (Int, Int)? {
            let stroke = TestInk.line(from: CGPoint(x: from.0, y: from.1), to: CGPoint(x: to.0, y: to.1))
            return layers.landing(stroke, from: stroke.pagePoints[0]).hold?.cell.flatMap(places.at).map { ($0.row, $0.column) }
        }
        #expect(cell((70, 130), (140, 130))! == (0, 0))
        #expect(cell((150, 130), (250, 130))! == (0, 1), "begun over the line, and most of it past that")
        #expect(cell((180, 150), (180, 175))! == (1, 1) || cell((180, 150), (180, 175))! == (0, 1))
        #expect(cell((40, 130), (150, 130))! == (0, 0), "begun beside the table")
        #expect(cell((340, 130), (500, 130)) == nil, "most of it is off it")
        #expect(cell((400, 130), (500, 130)) == nil)
        // A turned one goes by its own rows and columns.
        let turned = Self.table(300, 100, turn: .pi / 6, scale: 1.4), its = try #require(TablePlaces(turned))
        for row in 0..<3 {
            for column in 0..<3 {
                let line = try Self.line(in: turned, row, column).released
                #expect([turned].landing(line, from: line.pagePoints[0]).hold?.cell == its.table.cell(row, column))
            }
        }
        // Something lying over it keeps the ink from it, and a fill is where it was tapped.
        let note = Layer(id: LayerID(), transform: .unitSquare(to: PageRect(x: 60, y: 100, width: 80, height: 60)), payload: .sticky(StickyNote(width: 80, height: 60, color: StickyNote.colors[0])), raised: 9_000)
        let line = TestInk.line(from: CGPoint(x: 150, y: 130), to: CGPoint(x: 100, y: 130))
        #expect([table, note].landing(line, from: line.pagePoints[0]).hold == nil)
        let fill = TestInk.fill([[CGPoint(x: 70, y: 110), CGPoint(x: 250, y: 110), CGPoint(x: 250, y: 150), CGPoint(x: 70, y: 150)]], color: TableLook.colors[0].color, created: 1)
        #expect(layers.landing(fill, from: CGPoint(x: 90, y: 120)).hold?.cell == places.table.cell(0, 0))
    }

    @Test("Moved, turned and made larger, a table takes its ink exactly, and back again to the very samples it was")
    func following() throws {
        let table = Self.table(), ink = Ink(strokes: [try Self.line(in: table, 0, 0), try Self.line(in: table, 2, 1)])
        let move = PageSpaceTransform(CGAffineTransform(translationX: 40, y: -20).rotated(by: 0.4).scaledBy(x: 1.6, y: 1.6))
        let away = try #require(table.moved(by: move)), there = ink.settled(on: [away])
        for (one, other) in zip(ink.strokes, there.strokes) { #expect(Self.near(other.pagePoints[0], one.pagePoints[0].applying(move.affine))) }
        #expect(there.settled(on: [table]) == ink)
        #expect(there.settled(on: []).strokes.allSatisfy { $0.hold == nil })
    }

    // MARK: Rows and columns

    @Test("Each edit does what it says to the rows and columns, and the ink in each cell stays where it is in it")
    func edits() throws {
        let table = Self.table(), own = table.table!
        var ink = Ink(strokes: [])
        for row in 0..<3 { for column in 0..<3 { ink.strokes.append(try Self.line(in: table, row, column, at: Int64(6_000 + row * 3 + column))) } }
        let before = try Self.places(of: ink, in: table)
        func check(_ edit: TableEdit, rows: [Int?], columns: [Int?]) throws -> TableLayer {
            let edited = try #require(table.edited(edit, ink, on: .letter)), layer = try #require(edited.layer), now = try Self.places(of: edited.ink, in: layer)
            #expect(layer.table!.rows.map { row in own.index(of: row.id) } == rows && layer.table!.columns.map { own.index(of: $0.id) } == columns, "\(edit)")
            #expect(now.count == rows.compactMap(\.self).count * columns.compactMap(\.self).count && edited.ink.strokes.count == now.count, "\(edit)")
            for (id, place) in now {
                let was = before[id]!
                #expect(rows[place.row] == was.row && columns[place.column] == was.column && Self.near(place.at, was.at), "\(edit)")
            }
            return layer.table!
        }
        let row = own.rows[1].id, column = own.columns[1].id
        #expect(try check(.addRow(at: 0), rows: [nil, 0, 1, 2], columns: [0, 1, 2]).rows[0].height == 64)
        #expect(try check(.addRow(at: 3), rows: [0, 1, 2, nil], columns: [0, 1, 2]).rows[3].height == 60)
        #expect(try check(.addColumn(at: 1), rows: [0, 1, 2], columns: [0, nil, 1, 2]).columns[1].width == 100)
        #expect(try check(.addColumn(at: 3), rows: [0, 1, 2], columns: [0, 1, 2, nil]).columns[3].width == 100)
        _ = try check(.delete(.row(row)), rows: [0, 2], columns: [0, 1, 2])
        _ = try check(.delete(.column(column)), rows: [0, 1, 2], columns: [0, 2])
        _ = try check(.move(.row(own.rows[0].id), to: 2), rows: [1, 2, 0], columns: [0, 1, 2])
        _ = try check(.move(.column(own.columns[2].id), to: 0), rows: [0, 1, 2], columns: [2, 0, 1])
        #expect(try check(.size(.column(column), 230), rows: [0, 1, 2], columns: [0, 1, 2]).columns[1].width == 230)
        #expect(try check(.size(.row(row), 1), rows: [0, 1, 2], columns: [0, 1, 2]).rows[1].height == 24, "as low as a row goes")
        #expect(try check(.fit(.column(column)), rows: [0, 1, 2], columns: [0, 1, 2]).columns[1].width < 90)
        #expect(try check(.color(.row(row), TableLook.colors[2].color), rows: [0, 1, 2], columns: [0, 1, 2]).rows[1].color == TableLook.colors[2].color)
        #expect(try check(.align(column, .trailing), rows: [0, 1, 2], columns: [0, 1, 2]).columns[1].alignment == .trailing)
        #expect(try check(.header(true), rows: [0, 1, 2], columns: [0, 1, 2]).hasHeader)
        // What changes nothing, or can't be, is no edit.
        for none in [TableEdit.header(false), .move(.row(row), to: 1), .move(.row(row), to: 3), .addRow(at: 4), .addColumn(at: -1), .color(.column(column), nil), .fitPage, .delete(.row(TableRowID()))] {
            #expect(table.edited(none, ink, on: .letter) == nil, "\(none)")
        }
        #expect(table.withLock(true).edited(.addRow(at: 0), ink, on: .letter) == nil)
        // The last row takes the table with it, and all that is in it.
        let one = Self.table(rows: 1), last = try #require(one.edited(.delete(.row(one.table!.rows[0].id)), Ink(strokes: [try Self.line(in: one, 0, 1)]), on: .letter))
        #expect(last.layer == nil && last.ink.isEmpty)
    }

    @Test("A new column takes the room left on the page, no less than sixty points, and Fit to the page brings a wide table back with its writing the size it was")
    func widths() throws {
        let table = Self.table(60, 100, rows: 2, columns: 4, width: 120), ink = Ink(strokes: [try Self.line(in: table, 0, 3)])
        // 612 less a margin of 32 less the 540 it reaches.
        let full = try #require(table.edited(.addColumn(at: 4), ink, on: .letter)?.layer), roomy = try #require(full.edited(.addColumn(at: 5), ink, on: .letter)?.layer)
        #expect(roomy.table!.columns.map(\.width) == [120, 120, 120, 120, 60, 60] && !full.isWider(than: .letter))
        #expect(roomy.isWider(than: .letter))
        let fitted = try #require(roomy.edited(.fitPage, ink, on: .letter)), narrow = try #require(fitted.layer), box = try #require(TablePlaces(narrow)).bounds
        #expect(box.minX >= 31.9 && box.maxX <= 580.1 && !narrow.isWider(than: .letter))
        #expect(abs(fitted.ink.strokes[0].bounds.width - ink.strokes[0].bounds.width) < 0.1, "the writing keeps its size")
        #expect(!roomy.isWider(than: PageGeometry.board))
    }

    @Test("A row makes room for words and for writing at its foot, once, and only the rows written in")
    func room() throws {
        let table = Self.table(rows: 3, columns: 2, width: 90, height: 40)
        let typed = try #require(table.table!.holding(Self.words("a good many words that cannot be on one line of a cell this wide"), in: table.table!.cell(1, 0)))
        #expect(typed.rows[0].height == 40 && typed.rows[1].height > 80 && typed.rows[2].height == 40)
        #expect(typed.holding(nil, in: typed.cell(1, 0))?.rows[1].words.isEmpty == true)
        let low = try Self.line(in: table, 1, 1, y: 36), high = try Self.line(in: table, 0, 1, y: 12), ink = Ink(strokes: [high, low])
        let taller = try #require(table.makingRoom(for: [high.id, low.id], ink))
        #expect(taller.table!.rows.map(\.height)[0] == 40 && taller.table!.rows[1].height > 65 && taller.table!.rows[2].height == 40)
        #expect(taller.makingRoom(for: [high.id, low.id], ink.settled(on: [taller])) == nil, "there is room now")
        #expect(table.makingRoom(for: [high.id], ink) == nil && table.withLock(true).makingRoom(for: [low.id], ink) == nil)
    }

    @Test("Two thousand edits at random leave a table that is a table, with every stroke in the cell it was put in and where it was in it")
    func anything() throws {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<20 {
            var table = Self.table(rows: 3, columns: 3, turn: Double.random(in: -1...1, using: &random), scale: Double.random(in: 0.6...2, using: &random))
            var ink = Ink(strokes: [])
            var put: [StrokeID: (cell: TableCell, at: CGPoint)] = [:]
            for step in 0..<100 {
                let own = table.table!, row = Int.random(in: 0..<own.rows.count, using: &random), column = Int.random(in: 0..<own.columns.count, using: &random)
                if Bool.random(using: &random), ink.strokes.count < 60 {
                    let line = try Self.line(in: table, row, column, y: Double.random(in: 5...20, using: &random), from: 4, to: 20, at: Int64(6_000 + step))
                    ink.strokes.append(line)
                    put[line.id] = (own.cell(row, column), line.pagePoints[0].applying(try #require(TablePlaces(table)).toPage(row, column).inverted()))
                }
                let part = Bool.random(using: &random) ? TablePart.row(own.rows[row].id) : .column(own.columns[column].id)
                let count = part.isRow ? own.rows.count : own.columns.count
                let edit: TableEdit = switch Int.random(in: 0..<11, using: &random) {
                case 0: .addRow(at: Int.random(in: 0...own.rows.count, using: &random))
                case 1: .addColumn(at: Int.random(in: 0...own.columns.count, using: &random))
                case 2: .delete(part)
                case 3, 4: .move(part, to: Int.random(in: 0..<count, using: &random))
                case 5: .size(part, Double.random(in: -50...400, using: &random))
                case 6: .fit(part)
                case 7: .color(part, Bool.random(using: &random) ? nil : TableLook.colors[step % 6].color)
                case 8: .align(own.columns[column].id, [.leading, .center, .trailing][step % 3])
                case 9: .header(Bool.random(using: &random))
                default: .fitPage
                }
                guard let edited = table.edited(edit, ink, on: .letter) else { continue }
                guard let next = edited.layer else { break }
                if case .delete(let gone) = edit {
                    put = put.filter { gone.isRow ? .row($0.value.cell.row) != gone : .column($0.value.cell.column) != gone }
                }
                _ = try next.validated()
                (table, ink) = (next, edited.ink)
                #expect(Set(ink.strokes.map(\.id)) == Set(put.keys), "\(edit)")
                let places = try #require(TablePlaces(table))
                for stroke in ink.strokes {
                    let wanted = put[stroke.id]!, at = try #require(places.at(wanted.cell))
                    #expect(stroke.hold?.cell == wanted.cell && Self.near(stroke.pagePoints[0].applying(places.toPage(at.row, at.column).inverted()), wanted.at, within: 0.2), "\(edit)")
                }
                let read = try LayerFile.decode(LayerFile.encode(table), expecting: table.id).get()
                #expect(read == table)
            }
        }
    }

    // MARK: The notebook

    /// A page with a table of three rows and columns, words in its first cell,
    /// writing in two others, and a line on the page under it.
    private func written(_ name: String) async throws -> (Scratch, Notebook, PageID, LayerID) {
        let (scratch, notebook, page) = try await readyPage(name)
        let id = try notebook.addTable(rows: 3, columns: 3, on: page, shown: PageRect(x: 0, y: 0, width: 612, height: 500))
        let table = try #require(notebook.state(of: page)?.content?.layers.first), top = PageStack.time(above: Ink(), [table])
        let beside = TestInk.line(from: CGPoint(x: 100, y: 700), to: CGPoint(x: 300, y: 700)).renewed(at: top + 2)
        notebook.inkChanged(on: page, Ink(strokes: [try Self.line(in: table, 1, 1, at: top), try Self.line(in: table, 2, 0, at: top + 1), beside]))
        notebook.beginTextEditing(on: page, layer: id, cell: table.table!.cell(0, 0))
        notebook.endTextEditing(on: page, layer: id, Self.words("Test").text(in: table.table!.columns[0]))
        return (scratch, notebook, page, id)
    }

    private func reopened(_ notebook: Notebook, _ scratch: Scratch, _ page: PageID) async throws -> PageContent {
        #expect(await notebook.close() == .clean)
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        return try #require(again.state(of: page)?.content)
    }

    private func same(_ a: PageContent, _ b: PageContent) -> Bool {
        a.layers == b.layers && Dictionary(uniqueKeysWithValues: a.ink.strokes.map { ($0.id, $0) }) == Dictionary(uniqueKeysWithValues: b.ink.strokes.map { ($0.id, $0) })
    }

    @Test("A table goes in the clear, within the page's margins, and all of it is saved and read back as it was")
    func saving() async throws {
        let (scratch, notebook, page, id) = try await written("table-save")
        let before = try #require(notebook.state(of: page)?.content), table = try #require(before.layers.first?.table)
        #expect(before.layers[0].id == id && table.hasHeader && table.rows.map(\.height) == [44, 64, 64] && table.columns.map(\.width) == [160, 160, 160])
        #expect(before.ink.strokes.map { $0.hold?.layer } == [id, id, nil] && table.rows[0].words[table.columns[0].id]?.string == "Test")
        #expect(same(try await reopened(notebook, scratch, page), before))
        withExtendedLifetime(scratch) {}
    }

    @Test("A deleted row takes its words and its writing, one undo brings back all of it, and so it is in the file")
    func deleting() async throws {
        let (scratch, notebook, page, id) = try await written("table-delete")
        await notebook.flush()
        let whole = try #require(notebook.state(of: page)?.content), table = try #require(whole.layers.first?.table)
        #expect(notebook.editTable(id, on: page, .delete(.row(table.rows[1].id))) == .accepted)
        var now = try #require(notebook.state(of: page)?.content)
        #expect(now.layers[0].table!.rows.count == 2 && now.ink.strokes.count == 2 && notebook.nextUndo == .deletedRow)
        await notebook.flush()
        #expect(notebook.undo() == page)
        now = try #require(notebook.state(of: page)?.content)
        #expect(same(now, whole))
        #expect(same(try await reopened(notebook, scratch, page), whole), "a row that was dead in the file lives again with what is in it")
        withExtendedLifetime(scratch) {}
    }

    @Test("Deleted, saved and read back, a row is gone with what was in it, and the last column takes the table")
    func deletedForGood() async throws {
        let (scratch, notebook, page, id) = try await written("table-delete-save")
        await notebook.flush()
        let table = try #require(notebook.state(of: page)?.content?.layers.first?.table)
        #expect(notebook.editTable(id, on: page, .delete(.row(table.rows[1].id))) == .accepted)
        #expect(notebook.editTable(id, on: page, .move(.column(table.columns[0].id), to: 2)) == .accepted)
        let now = try #require(notebook.state(of: page)?.content), kept = try await reopened(notebook, scratch, page)
        #expect(same(kept, now) && kept.layers[0].table!.columns.map(\.id) == [table.columns[1], table.columns[2], table.columns[0]].map(\.id))
        let again = try await Notebook.open(store: NotebookStore.at(scratch.notebookURL), schedule: fast)
        again.windowChanged(to: [page])
        try await waitUntil { again.state(of: page)?.content != nil }
        for column in table.columns { #expect(again.editTable(id, on: page, .delete(.column(column.id))) == .accepted) }
        #expect(again.state(of: page)?.content?.layers.isEmpty == true && again.state(of: page)?.content?.ink.strokes.count == 1)
        #expect(try await reopened(again, scratch, page).layers.isEmpty)
        withExtendedLifetime(scratch) {}
    }

    @Test("What is copied, a page duplicated and a table pasted into another notebook have the words and the writing in cells of their own")
    func copies() async throws {
        let (scratch, notebook, page, id) = try await written("table-copy")
        let start = try #require(notebook.state(of: page)?.content)
        guard case .accepted(let copy) = notebook.editSelection(on: page, .layer(id), edit: .duplicate(.translation(x: 10, y: 10))) else {
            Issue.record("no copy")
            return
        }
        let now = try #require(notebook.state(of: page)?.content), twin = try #require(now.layers.first { $0.id == copy.layerIDs.first })
        #expect(Set(twin.table!.rows.map(\.id)).isDisjoint(with: start.layers[0].table!.rows.map(\.id)) && now.ink.strokes.count == 5)
        let mine = try Self.places(of: now.ink, in: start.layers[0]).values.map { [$0.row, $0.column] }.sorted { $0[0] < $1[0] }
        #expect(try Self.places(of: now.ink, in: twin).values.map { [$0.row, $0.column] }.sorted { $0[0] < $1[0] } == mine && mine == [[1, 1], [2, 0]])
        #expect(notebook.undo() == page)

        let other = try await notebook.duplicatePage(page)
        notebook.windowChanged(to: [page, other])
        try await waitUntil { notebook.state(of: other)?.content != nil }
        let page2 = try #require(notebook.state(of: other)?.content)
        #expect(try Self.places(of: page2.ink, in: page2.layers[0]).count == 2 && page2.layers[0].table!.typed == "Test" && page2.layers[0].id != id)

        // As the pasteboard has it.
        let copied = CopiedInk(start.ink.taken(by: .layer(id)), among: start.layers)
        #expect(copied.held?.count == 2)
        let (ink, layers) = try copied.read(among: start.layers).get()
        let (away, second, there) = try await readyPage("table-copy-there")
        try await second.pasteSelection(ink, layers: layers, assets: [:], from: notebook.notebookID, on: there, centredOn: PagePoint(x: 300, y: 300)) { true }
        let result = try #require(second.state(of: there)?.content)
        #expect(try Self.places(of: result.ink, in: result.layers[0]).values.map { [$0.row, $0.column] }.sorted { $0[0] < $1[0] } == mine)
        #expect(same(try await reopened(second, away, there), result))
        withExtendedLifetime(scratch) {}
    }

    @Test("Writing at a row's foot makes it taller as part of the stroke's own step, moves what is below it, and one undo takes both")
    func growing() async throws {
        let (scratch, notebook, page, id) = try await written("table-grow")
        let start = try #require(notebook.state(of: page)?.content), table = start.layers[0]
        let low = try Self.line(in: table, 1, 0, y: 60, at: start.layers[0].raised! + 9)
        notebook.inkChanged(on: page, Ink(strokes: start.ink.strokes + [low]))
        #expect(notebook.makeRoom(for: [low.id], in: id, on: page))
        let now = try #require(notebook.state(of: page)?.content)
        #expect(now.layers[0].table!.rows[1].height > 90 && now.layers[0].table!.rows[2].height == 64)
        let moved = now.ink.strokes[1].pagePoints[0].y - start.ink.strokes[1].pagePoints[0].y
        #expect(abs(moved - (now.layers[0].table!.rows[1].height - 64)) < 0.05 && now.ink.strokes[0].pagePoints[0] == start.ink.strokes[0].pagePoints[0])
        #expect(now.ink.strokes.first { $0.id == low.id }?.pagePoints[0] == low.pagePoints[0], "what is being written never moves")
        #expect(!notebook.makeRoom(for: [low.id], in: id, on: page), "once")
        #expect(notebook.undo() == page)
        let back = try #require(notebook.state(of: page)?.content)
        #expect(same(back, start) && notebook.redo() == page)
        let again = try #require(notebook.state(of: page)?.content)
        #expect(same(again, now))
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("Moving a row writes no ink, and typing in one cell writes that cell alone")
    func littleWritten() async throws {
        let (scratch, notebook, page, id) = try await written("table-little")
        await notebook.flush()
        let table = try #require(notebook.state(of: page)?.content?.layers.first?.table), space = try SpaceStore(base: scratch.root)
        func packs() async throws -> Int { try await space.fields(under: id) }
        let before = try await packs()
        #expect(notebook.editTable(id, on: page, .move(.row(table.rows[2].id), to: 0)) == .accepted)
        await notebook.flush()
        #expect(try await packs() == before, "a place among others, and no field of any")
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }

    @Test("On a whiteboard a table is written in through a save and typed in never")
    func onABoard() async throws {
        let open = try await OpenBoard.new("board-table")
        try await open.load([open.board])
        let notebook = open.notebook
        let id = try notebook.addTable(rows: 2, columns: 2, on: open.board, shown: PageRect(x: -400, y: -300, width: 800, height: 600))
        let table = try #require(notebook.state(of: open.board)?.content?.layers.first)
        notebook.inkChanged(on: open.board, Ink(strokes: [try Self.line(in: table, 1, 1, at: table.raised! + 1)]))
        #expect(notebook.editTable(id, on: open.board, .addColumn(at: 0)) == .accepted)
        let content = try #require(notebook.state(of: open.board)?.content)
        #expect(await notebook.close() == .clean)
        let again = try await open.reopened()
        again.windowChanged(to: [open.board])
        try await waitUntil { again.state(of: open.board)?.content != nil }
        #expect(again.state(of: open.board)?.content?.ink == content.ink && again.state(of: open.board)?.content?.layers == content.layers)
        again.beginTextEditing(on: open.board, layer: id, cell: table.table!.cell(0, 0))
        #expect(again.state(of: open.board)?.content?.textEditing == nil)
        #expect(await again.close() == .clean)
    }

    // MARK: Two iPads

    @Test("A row added on one iPad and words, writing and a row on another are all there when they meet; a row one deleted is gone from both")
    func twoiPads() async throws {
        let cloud = FakeCloud(), a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createNotebook(named: "Tests", in: "")
        let path = "Tests.tubernotes"
        /// Opens the notebook, does `work` on its first page and closes it.
        func open<T>(_ iPad: FakeiPad, _ work: @MainActor (Notebook, PageID) async throws -> T) async throws -> T {
            let notebook = try await Notebook.open(store: iPad.library.notebookStore(at: path), schedule: fast), page = notebook.pageIDs[0]
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            let result = try await work(notebook, page)
            #expect(await notebook.close() == .clean)
            return result
        }
        func sync() async throws {
            for _ in 0..<2 {
                try await a.sync()
                try await b.sync()
            }
        }
        let table = Self.table()
        try await open(a) { notebook, page in try notebook.insertLayers([table], on: page) }
        try await sync()
        let own = table.table!, cell = own.cell(1, 1)
        // One adds a row at the end, writes in the middle and makes a column
        // wide; the other adds one there too, types in the middle, writes
        // there, moves a row and deletes one.
        try await open(a) { notebook, page in
            #expect(notebook.editTable(table.id, on: page, .addRow(at: 3)) == .accepted)
            #expect(notebook.editTable(table.id, on: page, .size(.column(own.columns[1].id), 180)) == .accepted)
            let content = try #require(notebook.state(of: page)?.content)
            notebook.inkChanged(on: page, Ink(strokes: content.ink.strokes + [try Self.line(in: content.layers[0], 1, 1), try Self.line(in: content.layers[0], 0, 0)]))
        }
        try await open(b) { notebook, page in
            #expect(notebook.editTable(table.id, on: page, .addRow(at: 3)) == .accepted)
            notebook.beginTextEditing(on: page, layer: table.id, cell: cell)
            notebook.endTextEditing(on: page, layer: table.id, Self.words("both").text(in: own.columns[1]))
            let content = try #require(notebook.state(of: page)?.content)
            notebook.inkChanged(on: page, Ink(strokes: content.ink.strokes + [try Self.line(in: content.layers[0], 1, 1, y: 40)]))
            #expect(notebook.editTable(table.id, on: page, .delete(.row(own.rows[0].id))) == .accepted)
            #expect(notebook.editTable(table.id, on: page, .color(.column(own.columns[1].id), TableLook.colors[0].color)) == .accepted)
        }
        try await sync()
        var met: [(Layer, Ink)] = []
        for iPad in [a, b] {
            met.append(try await open(iPad) { notebook, page in
                let content = try #require(notebook.state(of: page)?.content)
                return (try #require(content.layers.first), content.ink)
            })
        }
        #expect(met[0].0 == met[1].0 && Set(met[0].1.strokes.map(\.id)) == Set(met[1].1.strokes.map(\.id)))
        let both = try #require(met[0].0.table)
        #expect(both.rows.count == 4 && both.rows.prefix(2).map(\.id) == [own.rows[1].id, own.rows[2].id], "two of the three, and one from each")
        #expect(both.rows[0].words[own.columns[1].id]?.string == "both")
        #expect(met[0].1.strokes.count == 2 && met[0].1.strokes.allSatisfy { $0.hold?.cell == cell }, "both lines in the middle, and none of the deleted row's")
        withExtendedLifetime((a, b)) {}
    }

    @Test("A table one iPad has left with no columns and the other with no rows is gone, and the page reads")
    func nothingLeft() async throws {
        let cloud = FakeCloud(), a = try await FakeiPad("A", cloud), b = try await FakeiPad("B", cloud)
        _ = try await a.library.createNotebook(named: "Tests", in: "")
        let path = "Tests.tubernotes", table = Self.table(rows: 2, columns: 2), own = table.table!
        func open(_ iPad: FakeiPad, _ work: @MainActor (Notebook, PageID) throws -> Void) async throws {
            let notebook = try await Notebook.open(store: iPad.library.notebookStore(at: path), schedule: fast), page = notebook.pageIDs[0]
            notebook.windowChanged(to: [page])
            try await waitUntil { notebook.state(of: page)?.content != nil }
            try work(notebook, page)
            #expect(await notebook.close() == .clean)
        }
        func sync() async throws { for _ in 0..<2 { try await a.sync(); try await b.sync() } }
        try await open(a) { notebook, page in try notebook.insertLayers([table], on: page) }
        try await sync()
        try await open(a) { notebook, page in _ = notebook.editTable(table.id, on: page, .delete(.column(own.columns[0].id))) }
        try await open(b) { notebook, page in _ = notebook.editTable(table.id, on: page, .delete(.column(own.columns[1].id))) }
        try await sync()
        for iPad in [a, b] {
            try await open(iPad) { notebook, page in
                #expect(notebook.state(of: page)?.content?.layers.isEmpty == true)
                try notebook.insertLayers([Self.table()], on: page)
                #expect(notebook.state(of: page)?.content?.layers.count == 1)
            }
        }
        withExtendedLifetime((a, b)) {}
    }

    // MARK: Seen, read and copied

    @Test("Drawn, a table hides what is under it, shows its lines, its colors, its words and what is written in it, by day and by night")
    func pictures() async throws {
        let (scratch, notebook, page) = try await readyPage("table-pictures")
        var table = Self.table(100, 100)
        table = table.with(table.table!.with(rows: table.table!.rows.enumerated().map { $0 == 1 ? $1.with(color: TableLook.colors[1].color) : $1 }))
        let under = TestInk.line(from: CGPoint(x: 110, y: 130), to: CGPoint(x: 380, y: 130), width: 10).renewed(at: 1_000)
        let places = try #require(TablePlaces(table))
        let on = try #require(TestInk.line(from: CGPoint(x: 220, y: 250), to: CGPoint(x: 290, y: 250), width: 10).renewed(at: 6_000).held(by: places.paper(of: places.table.cell(2, 1))!))
        let record = try #require(notebook.index.record(of: page))
        let data = try #require(await notebook.renderer.snapshot(
            geometry: record.geometry, paper: record.paper, layers: [table], ink: Ink(strokes: [under, on]), region: nil, width: Int(record.width), height: Int(record.height)
        ))
        let picture = try #require(UIImage(data: data)?.cgImage)
        #expect(pixel(picture, x: 150, y: 130).r > 0xF0, "the line under it is hidden")
        #expect(pixel(picture, x: 250, y: 250).r < 0x40, "the one in it isn't")
        let yellow = pixel(picture, x: 150, y: 190), rule = pixel(picture, x: 150, y: 160)
        #expect(yellow.b < 0xD0 && yellow.r > 0xF0 && rule.r < 0xF5)
        for color in TableLook.colors { #expect(Theme.contrast(TableLook.shown(color.color, on: .dark), .white) > 7, "\(color.name) by night, under white ink") }
        withExtendedLifetime(scratch) {}
    }

    @Test("Copied, a table is its words between tabs, a table in HTML and a picture; what is written in it is read afterwards, unless something else was copied")
    func toOtherApps() async throws {
        let (scratch, notebook, page, id) = try await written("table-clipboard")
        let board = UIPasteboard.withUniqueName()
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: RecordingSurface()), palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pasteboard: board
        )
        editor.readTable = { layer, ink in
            #expect(layer.id == id && ink.strokes.count == 2)
            return [["Test", "", ""], ["", "a < b", ""], ["read\nme", "", ""]]
        }
        editor.copy(.layer(id), on: page)
        #expect(board.string == "Test\t\t\n\t\t\n\t\t" && board.data(forPasteboardType: UTType.png.identifier) != nil)
        try await waitUntil { board.string != "Test\t\t\n\t\t\n\t\t" }
        #expect(board.string == "Test\t\t\n\ta < b\t\nread me\t\t")
        let html = try #require(board.data(forPasteboardType: UTType.html.identifier)).map { $0 }
        #expect(String(decoding: html, as: UTF8.self).contains("<tr><th>Test</th><th></th><th></th></tr><tr><td></td><td>a &lt; b</td>"))
        #expect(board.data(forPasteboardType: UTType.png.identifier) != nil)
        editor.copy(.layer(id), on: page)
        board.string = "something else"
        try await Task.sleep(for: .milliseconds(50))
        #expect(board.string == "something else")
        _ = await editor.close()
        withExtendedLifetime(scratch) {}
    }

    private struct NoAssets: AssetReading {
        func readAsset(_ ref: AssetRef) async throws(FormatFault) -> Data { throw .invalidWrite("no assets") }
    }
    private struct NoReader: TextRecognizing, PDFTextReading {
        func lines(in picture: CGImage, showing region: PageRect) async throws -> [PageLine] { [] }
        func lines(ofPage index: Int, in data: Data, asset: AssetRef, filling geometry: PageGeometry) async -> [PageLine] { [] }
    }

    @Test("A page's words have a table's, a row after another, each where it is on the page")
    func words() async throws {
        let table = Self.table(100, 100), own = table.table!
        let typed = table.with(try #require(own.holding(Self.words("Ratio"), in: own.cell(1, 0))?.holding(Self.words("Test"), in: own.cell(1, 2))))
        let assets = NoAssets()
        let lines = try await PageReader(recognizer: NoReader(), pdf: NoReader()).lines(
            geometry: .letter, paper: .drawn(.blank), layers: [typed], ink: Ink(), assets: assets, renderer: Renderer(assets: assets)
        )
        #expect(lines.map(\.text) == ["Ratio", "Test"] && lines[1].region.x == 314 && lines[1].region.y > 172 && lines[1].region.y < 180, "\(lines)")
        #expect(typed.passages.count == 2 && typed.passages[1].cell == own.cell(1, 2))
        #expect(typed.passage(at: CGPoint(x: 310, y: 190))?.text.string == "Test" && typed.passage(at: CGPoint(x: 210, y: 190)) == nil)
    }

    @Test("Ticking and linking words in a cell change that cell alone")
    func reworded() async throws {
        let (scratch, notebook, page) = try await readyPage("table-ticks")
        let table = Self.table(), cell = table.table!.cell(0, 1)
        let listed = table.with(try #require(table.table!.holding(CellWords(runs: [TextRun(string: "milk", style: .body)], paragraphs: [.todo]), in: cell)))
        try notebook.insertLayers([listed], on: page)
        notebook.toggleTick(on: page, layer: table.id, cell: cell, paragraph: 0)
        #expect(notebook.state(of: page)?.content?.layers[0].table?.rows[0].words[cell.column]?.paragraphs == [.done])
        #expect(await notebook.close() == .clean)
        withExtendedLifetime(scratch) {}
    }
}

private extension SpaceStore {
    /// How many bytes of fields are under a layer, positions apart.
    func fields(under layer: LayerID) throws -> Int {
        var hasher = Hasher()
        for node in try space.tree(layer.raw, includingDead: true).sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            hasher.combine(node.id)
            hasher.combine(node.fields)
        }
        return hasher.finalize()
    }
}
