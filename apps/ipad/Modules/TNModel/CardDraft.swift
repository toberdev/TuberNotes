import CoreGraphics
import Foundation

/// A flashcard on its way to being one: what was selected, in the pieces a
/// person tells apart, each on one side or the other (`Docs/Contract.md`, *A
/// flashcard is a copy that remembers its page*).
package struct CardDraft: Sendable, Equatable, Identifiable {
    package enum Side: Sendable, Hashable, CaseIterable { case question, answer }

    /// A line of writing, a drawing, or a photo, a shape or typed words.
    package struct Piece: Sendable, Equatable, Identifiable {
        /// Down the page, and along it.
        package let id: Int
        package let strokes: Set<StrokeID>
        package let layers: Set<LayerID>
        package let box: CGRect
        /// Nil for one left out.
        package var side: Side?
        /// A strip of tape, which is the question's.
        package let isTape: Bool
    }

    package let id = UUID()
    package let notebook: NotebookID
    package let page: PageID?
    package private(set) var pieces: [Piece]
    /// Typed here, under what was written.
    package var questionWords = ""
    package var answerWords = ""
    /// The card being changed, and nil for a new one.
    package let card: Flashcard?
    /// Files the notebook does not have yet, by what the layers call them.
    package let files: [AssetRef: Data]
    package let ink: Ink
    package let layers: [Layer]

    package static func == (a: CardDraft, b: CardDraft) -> Bool {
        a.id == b.id && a.pieces == b.pieces && a.questionWords == b.questionWords && a.answerWords == b.answerWords
    }

    package var isTaped: Bool { pieces.contains { $0.isTape && $0.side != nil } }

    // MARK: From a selection

    /// Everything in `drawing`, split as a reader would: what is under tape is
    /// the answer; else the first line asks and the rest answers; and of one
    /// line, what is before its widest gap asks.
    package init?(_ drawing: ElementDrawing, from notebook: NotebookID, page: PageID?, files: [AssetRef: Data] = [:]) {
        // A task's circle says what is to be done on its page, and no card is
        // asked that.
        let drawing = ElementDrawing(ink: drawing.ink.withoutTasks, layers: drawing.layers.map(\.withoutTasks))
        guard !drawing.isEmpty else { return nil }
        self.init(ink: drawing.ink, layers: drawing.layers, pieces: Self.pieces(of: drawing), notebook: notebook, page: page, card: nil, files: files)
        let strips = pieces.filter(\.isTape).map(\.box)
        if !strips.isEmpty {
            for n in pieces.indices { pieces[n].side = !pieces[n].isTape && Self.isUnder(strips, pieces[n].box) ? .answer : .question }
            // A line half under a strip is split where the strip begins.
            splitLines(under: strips)
        } else if let ask = Self.asked(pieces) {
            for n in pieces.indices { pieces[n].side = n < ask ? .question : .answer }
        }
    }

    /// `card`, to be changed: its answer lies under its question, but on one
    /// made from tape, where it lies under the tape.
    package init(changing card: Flashcard, in notebook: NotebookID) {
        let drop = card.isTaped ? 0 : card.question.box.maxY - card.answer.box.minY + 24
        let answer = card.answer.moved(by: CGAffineTransform(translationX: 0, y: drop)) ?? card.answer
        var pieces: [Piece] = []
        for (side, drawing) in [(Side.question, card.question), (.answer, answer)] {
            pieces += Self.pieces(of: drawing).map {
                Piece(id: pieces.count + $0.id, strokes: $0.strokes, layers: $0.layers, box: $0.box, side: side, isTape: $0.isTape)
            }
        }
        self.init(
            ink: Ink(strokes: card.question.ink.strokes + answer.ink.strokes).inOrder, layers: (card.question.layers + answer.layers).stacked,
            pieces: pieces, notebook: notebook, page: card.page, card: card
        )
    }

    /// Words alone, as the assistant gives them.
    package init(question: String, answer: String, from notebook: NotebookID, page: PageID?) {
        self.init(ink: Ink(), layers: [], pieces: [], notebook: notebook, page: page, card: nil)
        questionWords = question
        answerWords = answer
    }

    private init(ink: Ink, layers: [Layer], pieces: [Piece], notebook: NotebookID, page: PageID?, card: Flashcard?, files: [AssetRef: Data] = [:]) {
        self.files = files
        self.ink = ink
        self.layers = layers
        self.pieces = pieces
        self.notebook = notebook
        self.page = page
        self.card = card
    }

    // MARK: Changing it

    /// Tape stays the question's: it is what hides the answer.
    package mutating func put(_ piece: Int, on side: Side?) {
        guard let at = pieces.firstIndex(where: { $0.id == piece }) else { return }
        pieces[at].side = pieces[at].isTape && side == .answer ? .question : side
    }

    package mutating func swap() {
        guard !isTaped else { return }
        for n in pieces.indices {
            switch pieces[n].side {
            case .question: pieces[n].side = .answer
            case .answer: pieces[n].side = .question
            case nil: break
            }
        }
        (questionWords, answerWords) = (answerWords, questionWords)
    }

    package func words(on side: Side) -> String { side == .question ? questionWords : answerWords }

    /// Whether there is something on `side`.
    package func has(_ side: Side) -> Bool {
        pieces.contains { $0.side == side && !$0.isTape } || !words(on: side).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    package var isReady: Bool { (has(.question) || isTaped) && has(.answer) }

    // MARK: What it makes

    /// What lies on `side`, where it lay, without the words typed here.
    package func written(on side: Side) -> ElementDrawing {
        let on = pieces.filter { $0.side == side }, strokes = on.reduce(into: Set<StrokeID>()) { $0.formUnion($1.strokes) }
        let held = on.reduce(into: Set<LayerID>()) { $0.formUnion($1.layers) }, kept = layers.filter { held.contains($0.id) }
        let ids = Dictionary(uniqueKeysWithValues: kept.map { ($0.id, $0.id) })
        return ElementDrawing(ink: Ink(strokes: ink.strokes.filter { strokes.contains($0.id) }), layers: kept.map { $0.joined(to: ids) })
    }

    /// The card, or nil while a side has nothing on it.
    package func made(at now: Date) -> Flashcard? {
        guard isReady else { return nil }
        let sides = [Side.question, .answer].map { side in
            Self.adding(words(on: side), under: written(on: side), keepsPlace: isTaped)
        }
        // Each at its own corner; on one made from tape both at one, or the
        // answer would come out from under it.
        let boxes = sides.map(\.box), whole = boxes.reduce(CGRect.null) { $0.union($1) }
        let placed = zip(sides, boxes).map { side, box in
            let corner = isTaped ? whole : box
            return side.moved(by: CGAffineTransform(translationX: -corner.minX, y: -corner.minY)) ?? side
        }
        return Flashcard(
            id: card?.id ?? CardID(), question: placed[0], answer: placed[1], isTaped: isTaped, page: page,
            made: card?.made ?? Int64((now.timeIntervalSince1970 * 1_000).rounded()), isPaused: card?.isPaused ?? false, reviews: card?.reviews ?? []
        )
    }

    /// The widest typed words get before they wrap.
    package static let column = 420.0

    /// `words` as a text layer in the middle, under what is there.
    private static func adding(_ words: String, under drawing: ElementDrawing, keepsPlace: Bool) -> ElementDrawing {
        let said = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return drawing }
        let box = drawing.box, runs = [TextRun(string: said, style: .body)]
        func text(_ rect: PageRect) -> TextLayer { TextLayer(rect: rect, runs: runs, alignment: keepsPlace ? .leading : .center) }
        let size = TextTypesetting.size(of: text(TextLayer.newBox), width: CGFloat(column))
        let width = min(Double(size.width.rounded(.up)) + 2, column), height = Double(size.height.rounded(.up))
        let middle = box.isNull ? width / 2 : Double(box.midX)
        let place = PageRect(x: middle - width / 2, y: box.isNull ? 0 : Double(box.maxY) + 16, width: width, height: height)
        return ElementDrawing(
            ink: drawing.ink, layers: drawing.layers + [Layer(id: LayerID(), transform: .identity, payload: .text(text(place)))]
        )
    }

    // MARK: Round a strip of tape

    /// What a card made from `strips` alone is of, among everything on the
    /// page: what they hide, and to be asked by what is beside it on its line,
    /// or with nothing there the line above.
    package static func round(_ strips: [Layer], _ ink: Ink, _ layers: [Layer]) -> (ink: Ink, layers: [Layer]) {
        let own = Set(strips.map(\.id)), boxes = strips.map { ElementDrawing.box(round: Ink(), [$0]) }
        let whole = boxes.reduce(CGRect.null) { $0.union($1) }, tall = max(boxes.map(\.height).min() ?? 0, 24)
        // Far enough up for the line above, and no farther: a page has
        // thousands of strokes, and this answers a tap.
        let near = CGRect(x: -1e6, y: whole.minY - 5 * tall, width: 2e6, height: whole.height + 6 * tall)
        let kept = layers.filter { layer in
            if own.contains(layer.id) { return true }
            if layer.leaf != nil || layer.payload.kind == .note { return false }
            return ElementDrawing.box(round: Ink(), [layer]).intersects(near)
        }
        let ids = Dictionary(uniqueKeysWithValues: kept.map { ($0.id, $0.id) }), held = Set(kept.filter(\.holdsInk).map(\.id))
        let strokes = ink.strokes.filter { stroke in stroke.hold.map { held.contains($0.layer) } ?? stroke.bounds.intersects(near) }
        let pieces = pieces(of: ElementDrawing(ink: Ink(strokes: strokes), layers: kept.map { $0.joined(to: ids) }))
        func isBeside(_ a: CGRect, _ b: CGRect, within reach: CGFloat) -> Bool {
            min(a.maxY, b.maxY) - max(a.minY, b.minY) > 0.35 * min(a.height, b.height) && max(a.minX, b.minX) - min(a.maxX, b.maxX) < reach
        }
        var taken = Set(pieces.filter { piece in !piece.layers.isDisjoint(with: own) || touches(boxes, piece.box) }.map(\.id))
        /// All that runs on from what is taken, along the same line.
        func run() {
            var isGrowing = true
            while isGrowing {
                let line = pieces.filter { taken.contains($0.id) }.map(\.box) + boxes
                let more = pieces.filter { piece in !taken.contains(piece.id) && line.contains { isBeside($0, piece.box, within: 3 * tall) } }
                isGrowing = !more.isEmpty
                taken.formUnion(more.map(\.id))
            }
        }
        run()
        if !pieces.contains(where: { taken.contains($0.id) && !$0.isTape && !isUnder(boxes, $0.box) }) {
            let above = pieces.filter { !taken.contains($0.id) && $0.box.maxY <= whole.minY + 0.4 * tall && $0.box.maxX > whole.minX - tall && $0.box.minX < whole.maxX + tall }
            if let nearest = above.max(by: { $0.box.maxY < $1.box.maxY }) {
                taken.formUnion(pieces.filter { $0.id == nearest.id || isBeside(nearest.box, $0.box, within: 3 * tall) }.map(\.id))
            }
        }
        let chosen = pieces.filter { taken.contains($0.id) }
        let marks = chosen.reduce(into: Set<StrokeID>()) { $0.formUnion($1.strokes) }, things = chosen.reduce(into: own) { $0.formUnion($1.layers) }
        return (Ink(strokes: strokes.filter { marks.contains($0.id) || ($0.hold.map { things.contains($0.layer) } ?? false) }), kept.filter { things.contains($0.id) })
    }

    /// Whether any of `strips` lies over enough of `box` to be hiding some of
    /// it.
    private static func touches(_ strips: [CGRect], _ box: CGRect) -> Bool {
        strips.contains { strip in
            let shared = strip.intersection(box)
            return !shared.isNull && shared.width > 0 && shared.height >= 0.35 * min(box.height, strip.height)
        }
    }

    // MARK: Telling pieces apart

    /// How many ask: the pieces of the first line, or of a card all on one
    /// line those before its widest gap. Nil when there is one piece alone,
    /// which asks.
    private static func asked(_ pieces: [Piece]) -> Int? {
        guard pieces.count > 1 else { return pieces.count }
        let first = pieces[0].box
        let row = pieces.prefix { min($0.box.maxY, first.maxY) - max($0.box.minY, first.minY) > 0.4 * min($0.box.height, first.height) }.count
        guard row == pieces.count else { return row }
        let gaps = zip(pieces, pieces.dropFirst()).map { $1.box.minX - $0.box.maxX }
        return (gaps.indices.max { gaps[$0] < gaps[$1] } ?? 0) + 1
    }

    private static func isUnder(_ strips: [CGRect], _ box: CGRect) -> Bool {
        strips.contains { strip in
            let shared = strip.intersection(box)
            guard !shared.isNull else { return false }
            return shared.width >= 0.6 * max(box.width, 1) && shared.height >= 0.4 * max(box.height, 1)
        }
    }

    /// A line of writing a strip covers part of is two pieces: what is under it
    /// answers, and what is beside it asks.
    private mutating func splitLines(under strips: [CGRect]) {
        let boxes = Dictionary(ink.strokes.map { ($0.id, $0.bounds) }) { first, _ in first }
        var split: [Piece] = []
        for piece in pieces {
            guard piece.layers.isEmpty, piece.side == .question else {
                split.append(piece)
                continue
            }
            let hidden = piece.strokes.filter { id in boxes[id].map { Self.isUnder(strips, $0) } ?? false }
            guard !hidden.isEmpty, hidden.count < piece.strokes.count else {
                split.append(Piece(id: 0, strokes: piece.strokes, layers: [], box: piece.box, side: hidden.isEmpty ? .question : .answer, isTape: false))
                continue
            }
            for (strokes, side) in [(piece.strokes.subtracting(hidden), Side.question), (hidden, .answer)] {
                split.append(Piece(
                    id: 0, strokes: strokes, layers: [], box: strokes.compactMap { boxes[$0] }.reduce(CGRect.null) { $0.union($1) }, side: side, isTape: false
                ))
            }
        }
        pieces = split.enumerated().map { n, piece in
            Piece(id: n, strokes: piece.strokes, layers: piece.layers, box: piece.box, side: piece.side, isTape: piece.isTape)
        }
    }

    /// The lines of writing, a line parted where it leaves a gap a column
    /// would; the drawings, each with what labels it; and the layers, an arrow
    /// with its shapes and a note with its ink.
    private static func pieces(of drawing: ElementDrawing) -> [Piece] {
        let loose = drawing.ink.strokes.filter { $0.hold == nil }
        var found: [(strokes: Set<StrokeID>, layers: Set<LayerID>, box: CGRect, isTape: Bool)] = []
        var left = Array(loose.indices), near = 14.0, runsLeft = false
        if let lines = HandwrittenLines(loose.map(WritingMark.init)) {
            near = max(lines.lines.map(\.height).max() ?? 0, 6)
            for line in lines.lines {
                var words = line.words.sorted { $0.box.minX < $1.box.minX }[...]
                while !words.isEmpty {
                    var run = [words.removeFirst()]
                    while let next = words.first, next.box.minX - run.map(\.box.maxX).max()! < 6 * line.height { run.append(words.removeFirst()) }
                    let marks = run.flatMap(\.marks)
                    found.append((Set(marks.map { loose[$0].id }), [], run.reduce(CGRect.null) { $0.union($1.box) }, false))
                }
            }
            left = lines.alone
            runsLeft = lines.runsLeft
        }
        found += clusters(left.map { (loose[$0].id, loose[$0].bounds) }, near: near).map { ($0.0, [], $0.1, false) }
        found += layerPieces(drawing)
        // Down the page: what shares a line is read along it.
        var rows: [[(strokes: Set<StrokeID>, layers: Set<LayerID>, box: CGRect, isTape: Bool)]] = []
        for piece in found.filter({ !$0.box.isNull }).sorted(by: { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }) {
            let row = rows.firstIndex { row in
                let first = row[0].box, shared = min(first.maxY, piece.box.maxY) - max(first.minY, piece.box.minY)
                return shared > 0.5 * min(first.height, piece.box.height)
            }
            if let row { rows[row].append(piece) } else { rows.append([piece]) }
        }
        let read = rows.flatMap { row in row.sorted { runsLeft ? $0.box.maxX > $1.box.maxX : $0.box.minX < $1.box.minX } }
        return read.enumerated().map { Piece(id: $0, strokes: $1.strokes, layers: $1.layers, box: $1.box, side: .question, isTape: $1.isTape) }
    }

    private static func layerPieces(_ drawing: ElementDrawing) -> [(strokes: Set<StrokeID>, layers: Set<LayerID>, box: CGRect, isTape: Bool)] {
        var groups = drawing.layers.map { [$0.id] as Set }
        for arrow in drawing.layers {
            guard let ends = arrow.arrow else { continue }
            let joined = Set([arrow.id] + [ends.from.hold, ends.to.hold].compactMap(\.self).map(\.layer))
            let whole = groups.filter { !$0.isDisjoint(with: joined) }.reduce(into: Set<LayerID>()) { $0.formUnion($1) }
            groups = groups.filter { $0.isDisjoint(with: joined) } + [whole]
        }
        return groups.map { ids in
            let layers = drawing.layers.filter { ids.contains($0.id) }
            let held = Set(drawing.ink.strokes.lazy.filter { $0.hold.map { ids.contains($0.layer) } ?? false }.map(\.id))
            return (held, ids, ElementDrawing.box(round: Ink(), layers), layers.contains { $0.tape != nil })
        }
    }

    /// Strokes that touch or nearly do, together.
    private static func clusters(_ strokes: [(id: StrokeID, box: CGRect)], near: Double) -> [(Set<StrokeID>, CGRect)] {
        var groups: [(Set<StrokeID>, CGRect)] = []
        for (id, box) in strokes where !box.isNull {
            var own: (Set<StrokeID>, CGRect) = ([id], box)
            var isGrowing = true
            while isGrowing {
                let reach = own.1.insetBy(dx: -near, dy: -near), met = groups.filter { $0.1.intersects(reach) }
                isGrowing = !met.isEmpty
                groups.removeAll { $0.1.intersects(reach) }
                for group in met { own = (own.0.union(group.0), own.1.union(group.1)) }
            }
            groups.append(own)
        }
        return groups
    }
}
