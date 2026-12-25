#if DEBUG
import CoreGraphics
import TNCanvas
import TNModel

extension EditorViewModel {
    /// Waits for the page to be on the screen, which on a busy Mac can take
    /// many seconds, and for it to settle. False when it never comes, as for a
    /// notebook that was opened behind another.
    package func readyToPose() async -> Bool {
        for _ in 0..<300 {
            if (canvasHost as? PagedCanvasController)?.canPose(on: currentPageID) == true {
                try? await Task.sleep(for: .seconds(1.5))
                return true
            }
            try? await Task.sleep(for: .seconds(0.2))
        }
        return false
    }

    /// A launch hook's stroke on the page on screen with the tool in hand,
    /// for a screenshot of an ink tool: the canvas's own path, from its
    /// Pencil entry points up. See `PagedCanvasController.poseStroke`.
    package func poseStroke(through points: [CGPoint], hold: Double = 0, lifting: Bool = true) {
        (canvasHost as? PagedCanvasController)?.poseStroke(on: currentPageID, through: points, hold: hold, lifting: lifting)
    }

    /// The laser going round and round something on the page, as a Pencil on
    /// the glass would have it.
    package func poseLaser(round centre: CGPoint, width: Double, height: Double) {
        (canvasHost as? PagedCanvasController)?.poseLaser(on: currentPageID, round: centre, width: width, height: height)
    }

    /// Typed words and sticky notes on the page on screen, as if they had been
    /// put there, bottom to top.
    package func pose(words: [(string: String, x: Double, y: Double, width: Double, size: Double)]) {
        for word in words {
            let text = TextLayer(
                rect: PageRect(x: word.x, y: word.y, width: word.width, height: 400), runs: [TextRun(string: word.string, style: .body.with(size: word.size))], alignment: .leading
            )
            try? notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(text)), on: currentPageID)
        }
        binding.drain()
    }

    @discardableResult
    package func poseSticky(_ color: RGBA8, x: Double, y: Double, turned: Double = 0, width: Double = 168, height: Double = 156, words: String? = nil) -> LayerID? {
        guard let content = notebook.state(of: currentPageID)?.content else { return nil }
        let column = StickyNote.column(on: width), id = LayerID()
        let text = words.map {
            TextLayer(rect: PageRect(x: column.x, y: column.y, width: column.width, height: 100), runs: [TextRun(string: $0, style: .body.with(size: 15))], alignment: .leading)
        }
        let placement = PageSpaceTransform.unitSquare(to: PageRect(x: 0, y: 0, width: width, height: height))
            .concatenating(PageSpaceTransform(CGAffineTransform(translationX: x, y: y).rotated(by: turned)))
        try? notebook.insertLayer(Layer(
            id: id, transform: placement, payload: .sticky(StickyNote(width: width, height: height, color: color, text: text)),
            raised: PageStack.time(above: content.ink, content.layers)
        ), on: currentPageID)
        binding.drain()
        return id
    }

    /// A table of three rows under a header, two of its cells typed in and a
    /// row colored, and one more that is turned. Its other cells are for
    /// writing in.
    package func poseTable() {
        let columns = [TableLayer.Column(width: 140), TableLayer.Column(width: 190), TableLayer.Column(width: 150)]
        func words(_ string: String) -> CellWords { CellWords(runs: [TextRun(string: string, style: .body.with(size: 15))])! }
        let titles = ["Test", "Use it when", "Result"]
        var rows = [TableLayer.Row(height: 44, words: Dictionary(uniqueKeysWithValues: zip(columns.map(\.id), titles.map(words))))]
        for name in ["Ratio", "Root", "Integral"] { rows.append(TableLayer.Row(height: 64, words: [columns[0].id: words(name)])) }
        rows[2] = rows[2].with(color: TableLook.colors[1].color)
        try? notebook.insertLayer(Layer(
            id: LayerID(), transform: .translation(x: 66, y: 130), payload: .table(TableLayer(columns: columns, rows: rows, hasHeader: true)), raised: 5_000
        ), on: currentPageID)
        let small = TableLayer.new(rows: 3, columns: 3, room: 300)
        try? notebook.insertLayer(Layer(
            id: LayerID(), transform: PageSpaceTransform(CGAffineTransform(translationX: 120, y: 500).rotated(by: -0.12)), payload: .table(small), raised: 4_000
        ), on: currentPageID)
        binding.drain()
    }

    package func poseTable(column: Int? = nil, row: Int? = nil) { (canvasHost as? PagedCanvasController)?.poseTable(on: currentPageID, column: column, row: row) }

    /// A chart of glycolysis: boxes, a decision and ovals with words in them,
    /// joined by arrows, two of them with words and one of them curved.
    package func poseShapes() {
        func shape(_ form: ShapeForm, _ words: String, _ fill: Int?, _ x: Double, _ y: Double, _ width: Double, _ height: Double, line: LineLook = .solid) -> Layer {
            let empty = Layer(
                id: LayerID(), transform: .unitSquare(to: PageRect(x: x, y: y, width: width, height: height)),
                payload: .shape(ShapeLayer(
                    width: width, height: height, form: form, fill: fill.map { ShapeLayer.fills[$0].color }, border: ShapeLayer.lines[0].color, line: line
                )), raised: 5_000
            )
            return empty.holding(text(words)) ?? empty
        }
        func text(_ words: String) -> TextLayer {
            TextLayer(rect: PageRect(x: 0, y: 0, width: 100, height: 20), runs: [TextRun(string: words, style: ShapeLayer.words(from: .body))], alignment: .center)
        }
        func arrow(_ from: Layer, _ side: ShapeSide, _ to: Layer, _ other: ShapeSide, _ look: ArrowLook = ArrowLook(), _ words: String? = nil) -> Layer {
            let drawn = Layer(
                id: LayerID(), transform: .identity,
                payload: .arrow(ArrowLayer(from: ArrowEnd(on: side, of: from)!, to: ArrowEnd(on: other, of: to)!, look)), raised: 5_001
            )
            return words.flatMap { drawn.holding(text($0)) } ?? drawn
        }
        let glucose = shape(.rounded, "Glucose", 0, 210, 90, 180, 60), pyruvate = shape(.rounded, "2 pyruvate", 1, 210, 240, 180, 60)
        let oxygen = shape(.diamond, "Oxygen?", 2, 215, 390, 170, 110)
        let cycle = shape(.oval, "Citric acid cycle", 3, 50, 590, 190, 80), lactate = shape(.rounded, "Lactate", nil, 400, 600, 150, 60, line: .dashed)
        try? notebook.insertLayers([
            glucose, pyruvate, oxygen, cycle, lactate, arrow(glucose, .bottom, pyruvate, .top, ArrowLook(), "glycolysis"), arrow(pyruvate, .bottom, oxygen, .top),
            arrow(oxygen, .left, cycle, .top, ArrowLook(route: .curved), "yes"), arrow(oxygen, .right, lactate, .top, ArrowLook(route: .stepped), "no"),
        ], on: currentPageID)
        binding.drain()
    }

    /// Everything on the page, as an element holds it.
    package func poseElement() -> ElementDrawing? {
        notebook.state(of: currentPageID)?.content.flatMap { ElementDrawing($0.ink, $0.layers, from: notebook.notebookID, scale: 1) }
    }

    package func poseFold(_ note: LayerID?) {
        guard let note else { return }
        notebook.foldSticky(note, on: currentPageID, true)
        binding.drain()
    }

    package func poseCrop() { (canvasHost as? PagedCanvasController)?.poseCrop(on: currentPageID) }

    package func tapForScreenshot(at point: CGPoint) { (canvasHost as? PagedCanvasController)?.poseTap(on: currentPageID, at: point) }
}
#endif
