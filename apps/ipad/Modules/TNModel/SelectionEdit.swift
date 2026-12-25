import CoreGraphics

package enum SelectionEdit: Sendable {
    case transform(PageSpaceTransform)
    /// Moved a little, by a key. One after another they are one step.
    case nudge(PageSpaceTransform)
    /// Everything in it that has a color. Highlights take `highlights`, when
    /// that is another.
    case recolor(RGBA8, highlights: RGBA8? = nil)
    case duplicate(PageSpaceTransform)
    case delete
    case bringToFront
    case sendToBack
    /// One stroke drawn as a box, an oval or the like becomes a shape.
    case toShape
    /// Some of its strokes each their own way, as straightening moves
    /// writing a word at a time. The rest of the selection stays.
    case carry([CarriedStrokes])
    /// Handwriting for typed words that say the same: a text box of their own,
    /// or under what is typed already on the sticky note `on`, which holds the
    /// writing. The rest of the selection stays.
    case type(TextLayer, on: LayerID?, over: [StrokeID])
    /// Handwriting for ink that says the same, in its place in the page's
    /// order and on the sticky note that held it. The rest stays.
    case write(InkStroke, over: [StrokeID])
    /// A task of its writing, or one of each line of it, and typed words a
    /// checklist.
    case makeTask(eachLine: Bool)
    /// Its tasks ticked, or not again.
    case tick(Bool)
    /// The day its tasks are due.
    case due(TaskDay?)
    /// Its tasks writing like any other.
    case unmakeTask
}

/// Strokes that go together, and where: a turn, a move and one scale both
/// ways.
package struct CarriedStrokes: Sendable, Equatable {
    package let strokes: [StrokeID]
    package let move: CGAffineTransform

    package init(strokes: [StrokeID], move: CGAffineTransform) {
        self.strokes = strokes
        self.move = move
    }
}

package enum SelectionEditOutcome: Sendable, Equatable {
    case accepted(CanvasSelection)
    case refused(reason: String)
}

extension PageSpaceTransform {
    /// The same transform as a `CGAffineTransform`, whose coefficients these
    /// are named after.
    package var affine: CGAffineTransform { CGAffineTransform(a: a, b: b, c: c, d: d, tx: tx, ty: ty) }

    package init(_ affine: CGAffineTransform) {
        self.init(a: affine.a, b: affine.b, c: affine.c, d: affine.d, tx: affine.tx, ty: affine.ty)
    }

    var uniformScale: Double { sqrt(abs(determinant)) }
}

extension Layer {
    /// The layer carried by `move`, a change of the page applied after the
    /// placement it has. An image, a PDF clipping, a strip of tape, a sticky
    /// note, a shape, a page or a table takes the whole of it, a stretch and a turn included, and an
    /// arrow's ends go where it takes them. A text box, a link and a note are
    /// placed by an upright rect, which never turns: its middle goes where
    /// `move` takes it, its size scales by how much `move` scales a length,
    /// and a text box's type scales with it, so its words wrap where they
    /// did. Nil for a change the layer cannot be: one past what the format
    /// holds, which the notebook would refuse.
    package func moved(by move: PageSpaceTransform) -> Layer? {
        let payload: LayerPayload
        let transform: PageSpaceTransform
        switch self.payload {
        case .image, .pdf, .tape, .sticky, .shape, .leaf, .table:
            transform = self.transform.concatenating(move)
            payload = self.payload
        case .arrow(let arrow):
            transform = self.transform
            payload = .arrow(arrow.moved(by: move))
        case .text(let text):
            let scale = move.uniformScale
            let runs = text.runs.map { TextRun(string: $0.string, style: $0.style.with(size: $0.size * scale)) }
            transform = self.transform
            // The page's own column, once a hand has moved it, is text like
            // any other: what is typed in it moves nothing beside it.
            payload = .text(TextLayer(
                rect: Self.carry(text.rect, by: move), runs: runs, alignment: text.alignment, mode: text.mode == .page ? .free : text.mode,
                paragraphs: text.paragraphs, spacing: text.spacing.map { $0 * scale }.flatMap { PageTemplate.spacings.contains($0) ? $0 : nil },
                hugs: text.hugs
            ))
        case .link(let link):
            transform = self.transform
            payload = .link(link.with(rect: Self.carry(link.settled.rect, by: move)))
        case .note(let note):
            transform = self.transform
            let rect = Self.carry(note.rect, by: move)
            payload = .note(NoteLayer(rect: rect, anchor: note.anchor, text: note.text))
        }
        let layer = Layer(id: id, transform: transform, payload: payload, locked: locked, raised: raised)
        return (try? layer.validated()) == nil ? nil : layer
    }

    /// An upright rect's middle where `move` takes it, at its size scaled
    /// by `move`'s scale of a length.
    private static func carry(_ rect: PageRect, by move: PageSpaceTransform) -> PageRect {
        let scale = move.uniformScale
        let middle = move.apply(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
        let width = rect.width * scale, height = rect.height * scale
        return PageRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    }

    /// The same layer under a new identity, for a duplicate or a paste. An
    /// image keeps naming its asset: an asset is written once and never
    /// changed, so two layers can name one. What is tucked away on a folded
    /// note is new ink on the copy, and a table's rows and columns are its own.
    package func copied(as id: LayerID = LayerID(), locked: Bool = false) -> Layer {
        var payload = payload
        if let note = sticky { payload = .sticky(note.with(tucked: note.tucked.copied(from: [], onto: []))) }
        if let table { payload = .table(table.copied()) }
        return Layer(id: id, transform: transform, payload: payload, locked: locked, raised: raised)
    }

    /// A text box's words, a shape's border or an arrow in `color`; nil for a layer that has no colour of
    /// its own to change.
    package func recolored(_ color: RGBA8) -> Layer? {
        if let shape { return with(shape.with(border: color)) }
        if let arrow { return with(arrow.with(color: color)) }
        guard case .text(let text) = payload else { return nil }
        let runs = text.runs.map { TextRun(string: $0.string, style: $0.style.with(color: color)) }
        return Layer(id: id, transform: transform, payload: .text(text.with(runs: runs)), locked: locked, raised: raised)
    }
}

extension Layer {
    /// A strip of tape cut from another roll, or a sticky note of another
    /// color; nil for a layer made of no paper. Asked of one picked by itself: a color given to a lasso's worth
    /// of things is for the writing among them.
    package func onPaper(_ color: RGBA8) -> Layer? {
        if let note = sticky { return with(note.with(color: color)) }
        guard let tape else { return nil }
        return Layer(
            id: id, transform: transform, payload: .tape(TapeLayer(color: color, isLifted: tape.isLifted)), locked: locked, raised: raised
        )
    }
}

extension InkStroke {
    /// How much `move` scales a length.
    package static func scale(of move: CGAffineTransform) -> Double { abs(move.a * move.d - move.b * move.c).squareRoot() }

    /// Moved on the page with its line as wide as it was, so words brought to
    /// one size still look written with one pen. Pressure is in the samples,
    /// which stay, so the line swells and thins where it did.
    ///
    /// A move that scales makes a new stroke, since the pen changes and a
    /// record is written once: the pen is as much wider as the stroke is
    /// smaller. One past what a pen may be, and a fill, which has no line,
    /// are only moved. What is on one of `layers`, a sticky note or a cell of a
    /// table, stays there.
    /// Nil when the place does not fit the format.
    package func carried(by move: CGAffineTransform, on layers: [Layer]) -> InkStroke? {
        guard var moved = transformed(by: move) else { return nil }
        if let hold, let layer = layers.first(where: { $0.id == hold.layer }), let paper = layer.paper(of: hold.cell) {
            guard let held = moved.held(by: paper) else { return nil }
            moved = held
        }
        let scale = Self.scale(of: move)
        guard !isFill, abs(scale - 1) > 0.005 else { return moved }
        let next = pen.width(mm: pen.widthMM / scale)
        guard InkEngine.check(next, version: brushVersion) else { return moved }
        return InkStroke(id: StrokeID(), pen: next, brushVersion: brushVersion, created: created, transform: moved.transform, samples: samples, mask: mask, hold: moved.hold, task: task)
    }

    /// The same stroke drawn in `color`, under a new identity: a stroke's
    /// record, its pen included, is written once and never changed
    /// (`Docs/Format.md`), so a recolour is a new stroke in its place.
    package func recolored(_ color: RGBA8, as id: StrokeID = StrokeID()) -> InkStroke {
        var pen = pen
        pen.color = color
        return InkStroke(id: id, pen: pen, brushVersion: brushVersion, created: created, transform: transform, samples: samples, mask: mask, hold: hold, task: task)
    }
}
