import CoreGraphics
import Foundation
import Testing
@testable import TNCanvas
@testable import TNFormat
@testable import TNModel
@testable import TNRender
import UIKit

@MainActor
private func table(
    _ x: Double = 100, _ y: Double = 200, rows: Int = 3, columns: Int = 3, width: Double = 120, height: Double = 60, turn: Double = 0, locked: Bool = false
) -> Layer {
    Layer(
        id: LayerID(), transform: PageSpaceTransform(CGAffineTransform(translationX: x, y: y).rotated(by: turn)), payload: .table(TableLayer(
            columns: (0..<columns).map { _ in TableLayer.Column(width: width) }, rows: (0..<rows).map { _ in TableLayer.Row(height: height) }
        )), locked: locked, raised: 5_000
    )
}

/// Tables on a hosted canvas: which cell a stroke lands in, what a tap, a loop
/// and a drag of its lines and grips ask for, and what its toolbar has.
@Suite("Canvas: tables")
@MainActor
final class TableCanvasTests: HostingSuite {
    private func page(_ reporter: RecordingReporter, _ strokes: [InkStroke] = [], layers: [Layer], tool: CanvasTool = testEnvironment.tool) throws
        -> (PagedCanvasController, PageID, PageCanvasController)
    {
        let (runtime, page, canvas) = try livePage(reporter, layers: layers, tool: tool)
        runtime.view.layoutIfNeeded()
        if !strokes.isEmpty { runtime.restoreInk(on: page, Ink(strokes: strokes), seq: InkSeq(2)) }
        return (runtime, page, canvas)
    }

    private func bar(_ canvas: PageCanvasController) -> [String] { canvas.selectionBar?.buttons.compactMap(\.accessibilityLabel) ?? [] }

    // MARK: Writing

    @Test("What is written lands in the cell most of it is in, and its row is asked to make room once the Pencil has been up a while, never while it writes")
    func writing() async throws {
        let reporter = RecordingReporter(), own = table(), places = try #require(TablePlaces(own))
        let (runtime, _, canvas) = try page(reporter, layers: [own])
        commitStroke(on: canvas, from: CGPoint(x: 215, y: 250), to: CGPoint(x: 330, y: 250))
        commitStroke(on: canvas, from: CGPoint(x: 110, y: 500), to: CGPoint(x: 330, y: 500))
        let strokes = try #require(reporter.inkChanges.last?.ink.strokes)
        #expect(strokes.map { $0.hold?.cell } == [places.table.cell(0, 1), nil])
        #expect(reporter.tablesWritten.isEmpty)
        penDown(on: canvas, at: CGPoint(x: 240, y: 300))
        try await Task.sleep(for: .seconds(PageCanvasController.growthWait + 0.15))
        canvas.makeRoom()
        #expect(reporter.tablesWritten.isEmpty, "nothing moves under a hand that writes")
        penUp(on: canvas, at: CGPoint(x: 320, y: 300), t: 0.05)
        #expect(reporter.tablesWritten.isEmpty)
        try await waitUntil { !reporter.tablesWritten.isEmpty }
        #expect(reporter.tablesWritten.count == 1 && reporter.tablesWritten[0].layer == own.id && reporter.tablesWritten[0].strokes.count == 2)
        _ = runtime.retireAll()
    }

    // MARK: Taps

    @Test("With a pen in hand a finger picks a table up and the Pencil writes in it; a cell of one that is picked up is typed in at a tap")
    func taps() throws {
        let reporter = RecordingReporter(), own = table(), places = try #require(TablePlaces(own))
        let (runtime, page, canvas) = try page(reporter, layers: [own])
        func start(_ row: Int, _ column: Int) throws -> TextEditStart { try #require(TextEditStart(own, cell: places.table.cell(row, column), typing: nil)) }
        #expect(canvas.selectionBar == nil)
        canvas.tapped(at: CGPoint(x: 160, y: 230), withFinger: true)
        #expect(canvas.selection == .layer(own.id) && bar(canvas) == ["Header row", "Add a column", "Duplicate", "Lock", "Delete", "More"])
        let frame = try #require(selectionFrame(on: canvas))
        #expect(frame.takesInk?() == true)
        frame.act(.cell(places.table.cell(1, 2)))
        #expect(reporter.cellsTyped.map(\.cell) == [places.table.cell(1, 2)] && canvas.selection == nil)
        runtime.beginTextEditing(on: page, try start(1, 2))
        guard case .editing(_, let view) = canvas.phase else { Issue.record("not typing"); return }
        let corner = view.convert(CGPoint.zero, to: canvas.overlayView)
        #expect(hypot(corner.x - (100 + 240 + 14), corner.y - (200 + 60 + 12)) < 0.01 && view.frame.width == 92)

        // Tab, a tap on another cell, and a tap away.
        #expect(!view.textView(view, shouldChangeTextIn: NSRange(location: 0, length: 0), replacementText: "\t"))
        #expect(reporter.cellsTyped.last?.cell == places.table.cell(2, 0) && reporter.textEditsEnded.count == 1)
        runtime.beginTextEditing(on: page, try start(2, 0))
        canvas.tapped(at: CGPoint(x: 230, y: 330), withFinger: true)
        #expect(reporter.cellsTyped.last?.cell == places.table.cell(2, 1) && reporter.textEditsEnded.count == 2)
        #expect(canvas.closing[own.id]?.count == 2)
        runtime.endTextEditing(on: page, layer: own.id)
        runtime.endTextEditing(on: page, layer: own.id)
        #expect(canvas.closing.isEmpty)
        runtime.beginTextEditing(on: page, try start(2, 1))
        guard case .editing(_, let last) = canvas.phase else { Issue.record("two that ended took the third with them"); return }
        last.insertText("words")
        #expect(last.typingStyle.bold == false)
        canvas.tapped(at: CGPoint(x: 500, y: 700), withFinger: true)
        #expect(reporter.textEditsEnded.last?.text.string == "words" && canvas.selection == nil)
        _ = runtime.retireAll()
    }

    @Test("The text tool types in the cell it taps; a locked table is written in and neither picked up nor typed in")
    func theTextTool() throws {
        let reporter = RecordingReporter(), own = table(), held = table(100, 500, locked: true)
        let (runtime, _, canvas) = try page(reporter, layers: [own, held], tool: .text(.body, .leading))
        canvas.tapped(at: CGPoint(x: 160, y: 530))
        #expect(reporter.cellsTyped.isEmpty && reporter.textBoxRequests.isEmpty)
        canvas.tapped(at: CGPoint(x: 160, y: 290))
        #expect(reporter.cellsTyped.map(\.cell) == [own.table!.cell(1, 0)])
        runtime.apply(testEnvironment)
        canvas.tapped(at: CGPoint(x: 160, y: 530), withFinger: true)
        #expect(canvas.selection == nil)
        commitStroke(on: canvas, from: CGPoint(x: 110, y: 530), to: CGPoint(x: 200, y: 530))
        #expect(reporter.inkChanges.last?.ink.strokes.last?.hold?.cell == held.table!.cell(0, 0))
        _ = runtime.retireAll()
    }

    // MARK: Its rows and columns

    @Test("A grip tapped is its column or row with a toolbar of its own, tapped again the table, and each button is the edit it says")
    func grips() throws {
        let reporter = RecordingReporter(), own = table(), rows = own.table!.rows, columns = own.table!.columns
        let (runtime, _, canvas) = try page(reporter, layers: [own], tool: .lasso(.freehand))
        canvas.tapped(at: CGPoint(x: 160, y: 230))
        let frame = try #require(selectionFrame(on: canvas))
        frame.act(.grip(.column(columns[1].id)))
        #expect(frame.picked == .column(columns[1].id))
        #expect(bar(canvas) == ["Add a column before", "Add a column after", "Alignment", "Color", "Fit the width", "Delete column", "More"])
        for name in ["Add a column before", "Add a column after", "Fit the width"] { canvas.selectionBar?.press(name) }
        #expect(reporter.tableEdits.map(\.edit) == [.addColumn(at: 1), .addColumn(at: 2), .fit(.column(columns[1].id))])
        frame.act(.grip(.row(rows[2].id)))
        #expect(bar(canvas) == ["Add a row above", "Add a row below", "Color", "Fit the height", "Delete row", "More"])
        canvas.selectionBar?.press("Add a row below")
        #expect(reporter.tableEdits.last?.edit == .addRow(at: 3))
        // The key deletes what is picked, and the table when nothing is.
        canvas.performSelectionAction(.delete)
        #expect(reporter.tableEdits.last?.edit == .delete(.row(rows[2].id)) && frame.picked == nil && canvas.selection == .layer(own.id))
        #expect(bar(canvas).first == "Header row")
        canvas.selectionBar?.press("Header row")
        #expect(reporter.tableEdits.last?.edit == .header(true))
        frame.act(.addRow)
        #expect(reporter.tableEdits.last?.edit == .addRow(at: 3))
        frame.act(.grip(.row(rows[0].id)))
        frame.act(.grip(.row(rows[0].id)))
        #expect(frame.picked == nil)
        // A row that goes some other way, as by an undo, is not picked still.
        frame.act(.grip(.row(rows[0].id)))
        canvas.setLayers([own.with(own.table!.with(rows: Array(rows[1...])))])
        #expect(frame.picked == nil && bar(canvas).first == "Header row" && canvas.selection == .layer(own.id))
        _ = runtime.retireAll()
    }

    @Test("A line dragged sizes the column before it or the row above it, a grip moves its own, and the middle of a cell moves the table", arguments: [0, 0.4])
    func drags(turn: Double) throws {
        let reporter = RecordingReporter(), own = table(200, 200, turn: turn), rows = own.table!.rows, columns = own.table!.columns
        let (runtime, _, canvas) = try page(reporter, layers: [own], tool: .lasso(.freehand))
        canvas.tapped(at: centre(of: own))
        let frame = try #require(selectionFrame(on: canvas))
        func drag(_ from: CGPoint, by move: CGVector) {
            frame.beginDrag(at: from, toward: CGPoint(x: move.dx, y: move.dy))
            frame.continueDrag(to: CGPoint(x: from.x + move.dx, y: from.y + move.dy), by: CGPoint(x: move.dx, y: move.dy))
            frame.endDrag()
        }
        func size(_ edit: TableEdit?) -> (TablePart, Double)? { if case .size(let part, let size)? = edit { (part, size.rounded()) } else { nil } }
        drag(CGPoint(x: 243, y: 90), by: CGVector(dx: 50, dy: 4))
        #expect(size(reporter.tableEdits.last?.edit)?.0 == .column(columns[1].id) && size(reporter.tableEdits.last?.edit)?.1 == 170)
        drag(CGPoint(x: 360, y: 90), by: CGVector(dx: -400, dy: 0))
        #expect(size(reporter.tableEdits.last?.edit)?.0 == .column(columns[2].id) && size(reporter.tableEdits.last?.edit)?.1 == 24, "no narrower than a column goes")
        drag(CGPoint(x: 60, y: 118), by: CGVector(dx: 3, dy: 30))
        #expect(size(reporter.tableEdits.last?.edit)?.0 == .row(rows[1].id) && size(reporter.tableEdits.last?.edit)?.1 == 90)
        #expect(canvas.selectionBar != nil && reporter.transforms.isEmpty)

        drag(CGPoint(x: 60, y: -20), by: CGVector(dx: 130, dy: 5))
        #expect(reporter.tableEdits.last?.edit == .move(.column(columns[0].id), to: 1) && frame.picked == .column(columns[0].id))
        drag(CGPoint(x: -20, y: 150), by: CGVector(dx: 0, dy: -130))
        #expect(reporter.tableEdits.last?.edit == .move(.row(rows[2].id), to: 0))
        let count = reporter.tableEdits.count
        drag(CGPoint(x: -20, y: 150), by: CGVector(dx: 0, dy: -20))
        #expect(reporter.tableEdits.count == count, "not past its neighbor's middle, it is where it was")

        drag(CGPoint(x: 180, y: 90), by: CGVector(dx: 40, dy: 10))
        #expect(reporter.transforms.count == 1 && reporter.tableEdits.count == count)
        _ = runtime.retireAll()
    }

    @Test("Every place on a table's frame is one control's, at every zoom: a grip has a fingertip, a small cell keeps a middle to move the table by", arguments: [0.5, 1, 3])
    func reach(zoom: CGFloat) throws {
        let own = table(rows: 2, columns: 4, width: 60, height: 44), places = try #require(TablePlaces(own))
        let frame = TableFrame(table: places, theme: .macaron)
        frame.frame = CGRect(x: 0, y: 0, width: 240, height: 88)
        frame.setZoom(zoom)
        frame.layoutIfNeeded()
        let finger: CGFloat = 44
        for (n, column) in places.table.columns.enumerated() {
            let x = 60 * Double(n) + 30
            for up in [8, 20, 40] as [CGFloat] { #expect(frame.control(at: CGPoint(x: x, y: -up / zoom), within: finger) == .grip(.column(column.id)), "\(up) above \(n)") }
            #expect(frame.control(at: CGPoint(x: x, y: 22), toward: CGPoint(x: 9, y: 0), within: finger) == .cell(places.table.cell(0, n)), "the middle of a cell is no line")
        }
        #expect(frame.control(at: CGPoint(x: -20 / zoom, y: 66), within: finger) == .grip(.row(places.table.rows[1].id)))
        for down in [10, 24, 44] as [CGFloat] { #expect(frame.control(at: CGPoint(x: 120, y: 88 + down / zoom), within: finger) == .addRow) }
        #expect(frame.control(at: CGPoint(x: 120, y: 88 + 80 / zoom), within: finger) == nil)
        let elements = frame.elements(in: frame) { _ in }
        #expect(elements.map(\.accessibilityLabel) == ["Column 1", "Column 2", "Column 3", "Column 4", "Row 1", "Row 2", "Add a row"])
        #expect(elements.allSatisfy { min($0.accessibilityFrameInContainerSpace.width, $0.accessibilityFrameInContainerSpace.height) * zoom >= 43.9 })
        frame.isLocked = true
        #expect(frame.control(at: CGPoint(x: 30, y: -10), within: finger) == nil && frame.elements(in: frame) { _ in }.isEmpty)
    }

    @Test("A table's toolbars are in the window at every width, with the most used first and all of it in More")
    func bars() {
        let paper = SelectionBar.Offer.Paper(colors: TableLook.colors, chosen: nil), row = TableRowID(), column = TableColumnID()
        let offers: [SelectionBar.Offer.Subject] = [
            .table(.init(rows: 3, columns: 3, hasHeader: true, isWide: true)), .row(row, at: 1, of: 3, paper), .column(column, at: 1, of: 3, paper, .center, types: true),
        ]
        for subject in offers {
            let whole = SelectionBar(offer: .init(subject: subject, copy: true, cut: true, lock: true), theme: .macaron, availableWidth: 900) { _ in }
            for width in [304, 374, 818, 1194] as [CGFloat] {
                let bar = SelectionBar(offer: .init(subject: subject, copy: true, cut: true, lock: true), theme: .macaron, availableWidth: width) { _ in }
                #expect(bar.bounds.width <= width && bar.buttons.allSatisfy { $0.bounds.width >= 44 && $0.bounds.height >= 44 })
                for (one, next) in zip(bar.buttons, bar.buttons.dropFirst()) { #expect(one.frame.maxX <= next.frame.minX) }
                let shown = bar.buttons.compactMap(\.accessibilityLabel), left = bar.buttons.last?.menu.map(titles) ?? []
                #expect(shown.last == "More" && whole.buttons.compactMap(\.accessibilityLabel).allSatisfy { shown.contains($0) || left.contains($0) }, "\(width): \(shown), \(left)")
            }
        }
        let board = SelectionBar(offer: .init(subject: .column(column, at: 0, of: 1, paper, .leading, types: false)), theme: .macaron, availableWidth: 900) { _ in }
        #expect(!board.buttons.compactMap(\.accessibilityLabel).contains("Alignment"))
    }

    private func titles(_ menu: UIMenu) -> [String] {
        menu.children.flatMap { child in
            guard let inner = child as? UIMenu else { return [child.title] }
            return (inner.title.isEmpty ? [] : [inner.title]) + titles(inner)
        }
    }

    // MARK: The lasso

    @Test("A loop on a table is about what is in it, one on bare paper of it takes the table, and one round it takes all of it")
    func loops() throws {
        let reporter = RecordingReporter(), own = table(), places = try #require(TablePlaces(own))
        let pen = InkEngine.defaults(.ball, color: RGBA8(red: 0, green: 0, blue: 0, alpha: 255)).width(mm: 2)
        func line(_ y: Double, at time: Int64) -> InkStroke { InkStroke.drawn(pen, through: (0...20).map { CGPoint(x: 120 + 4 * Double($0), y: y) }).renewed(at: time) }
        let paper = try #require(places.paper(of: places.table.cell(0, 0))), under = line(230, at: 1_000), on = try #require(line(230, at: 6_000).held(by: paper))
        let (runtime, _, canvas) = try page(reporter, [under, on], layers: [own], tool: .lasso(.rectangle))
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 105, y: 210), CGPoint(x: 250, y: 250)])
        #expect(canvas.selection?.strokeIDs == [on.id] && canvas.selection?.layerIDs.isEmpty == true)
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 105, y: 270), CGPoint(x: 250, y: 300)])
        #expect(canvas.selection == .layer(own.id) && bar(canvas).first == "Header row")
        canvas.finishLasso(.rectangle, through: [CGPoint(x: 80, y: 180), CGPoint(x: 500, y: 420)])
        #expect(canvas.selection == .layer(own.id))
        _ = runtime.retireAll()
    }

    @Test("Ink let go of on a table goes stroke by stroke to the cell each is in, and off it to the page")
    func dropping() throws {
        let reporter = RecordingReporter(), own = table(), places = try #require(TablePlaces(own))
        func line(_ x: Double) -> InkStroke { InkStroke.drawn(testPen, through: (0...20).map { CGPoint(x: x + 3 * Double($0), y: 530) }).renewed(at: 6_000) }
        let left = line(120), right = line(240)
        let (runtime, _, canvas) = try page(reporter, [left, right], layers: [own], tool: .lasso(.rectangle))
        canvas.moveSelection([left.id, right.id], by: CGVector(dx: 0, dy: -240))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.cell } == [places.table.cell(1, 0), places.table.cell(1, 1)])
        canvas.moveSelection([right.id], by: CGVector(dx: 0, dy: 240))
        #expect(reporter.inkChanges.last?.ink.strokes.map { $0.hold?.cell } == [places.table.cell(1, 0), nil] || reporter.inkChanges.last?.ink.strokes.map { $0.hold?.cell } == [nil, places.table.cell(1, 0)])
        _ = runtime.retireAll()
    }
}

private extension SelectionBar {
    /// Presses the button called `name`.
    func press(_ name: String) {
        buttons.first { $0.accessibilityLabel == name }?.sendActions(for: .primaryActionTriggered)
    }
}
