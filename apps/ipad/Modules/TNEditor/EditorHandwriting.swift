import CoreGraphics
import Foundation
import TNFormat
import TNModel
import TNNotebook
import TNRender
import UIKit

/// Writing, from a lasso's toolbar: what can be done with the handwriting in
/// a selection. The app shows it on a card beside the selection; what is held
/// here is which writing it is about and how far it has been straightened.
extension EditorViewModel {
    @MainActor @Observable package final class Handwriting: Identifiable {
        package nonisolated let id: UInt64
        package let page: PageID
        /// The toolbar's place on the canvas, and the selection's: what the
        /// card stands beside.
        package fileprivate(set) var bar: CGRect
        package fileprivate(set) var around: CGRect
        /// Where the writing was left the last time it was moved from here,
        /// by a slider let go or a tab: the card may be over it there.
        package fileprivate(set) var left: (bar: CGRect, around: CGRect)?
        /// How many times it was.
        package fileprivate(set) var timesLeft = 0
        /// A slider is under a finger, and the card stays where it is.
        fileprivate var isSliding = false
        fileprivate var settling: Task<Void, Never>?
        let selection: CanvasSelection

        /// What was found to straighten.
        package enum Lines {
            case looking
            /// Nothing in the selection stands on a line.
            case noLines
            case found(Straightening)
        }

        /// What the writing says.
        package enum Reading: Equatable {
            case looking
            /// Nothing in it could be read.
            case nothing
            case found(TypedWriting)
        }

        package fileprivate(set) var reading = Reading.looking
        /// What it says as the person has it: as it was read, until they
        /// change it.
        package var words = ""

        /// What formula it is.
        package enum Formula {
            case looking, nothing, found
        }

        package fileprivate(set) var formula = Formula.looking
        /// Its LaTeX as the person has it.
        package var latex = ""

        package fileprivate(set) var lines = Lines.looking
        package fileprivate(set) var settings = StraightenSettings()
        /// The page shows the words where `settings` have them.
        fileprivate(set) var isStraightening = false
        /// The strokes of each of the found groups.
        fileprivate var groups: [[StrokeID]] = []
        /// The open sticky note or the table all of it is on, if it is all on
        /// one.
        fileprivate(set) var note: Layer?
        /// The cell of that table all of it is in, if it is all in one.
        fileprivate(set) var cell: TableCell?
        /// Turns it back as far as its note is turned: writing on a note
        /// stands on the note's lines and not on the page's.
        fileprivate var level: CGAffineTransform { CGAffineTransform(rotationAngle: -(note?.paperTurn ?? 0)) }
        /// The note's paper, turned back, or the cell's, or the table's.
        fileprivate var paper: CGRect? {
            guard let note else { return nil }
            guard let table = note.table else { return note.paperSize.map { CGRect(origin: .zero, size: $0).applying(note.paperToPage.concatenating(level)) } }
            return cell.flatMap(paper) ?? CGRect(origin: .zero, size: table.size).applying(note.paperToPage.concatenating(level))
        }

        /// A cell's, turned back as the table is.
        fileprivate func paper(of cell: TableCell) -> CGRect? {
            guard let places = note.flatMap(TablePlaces.init), let at = places.at(cell) else { return nil }
            return places.rect(at.row, at.column).applying(places.toPage.concatenating(level))
        }

        init(id: UInt64, page: PageID, bar: CGRect, around: CGRect, selection: CanvasSelection) {
            self.id = id
            self.page = page
            self.bar = bar
            self.around = around
            self.selection = selection
        }

        fileprivate func carried() -> [CarriedStrokes] {
            guard case .found(let straightening) = lines else { return [] }
            let level = level, back = level.inverted()
            return zip(groups, straightening.moves(settings)).map { strokes, move in
                CarriedStrokes(strokes: strokes, move: note == nil ? move.transform : level.concatenating(move.transform).concatenating(back))
            }
        }
    }

    /// What the card can do.
    package enum HandwritingUse: CaseIterable, Sendable {
        case text, math, straighten
    }

    func writingRequested(on page: PageID, _ selection: CanvasSelection, bar: CGRect, around: CGRect) {
        guard !isReading, !selection.strokeIDs.isEmpty else { return }
        // A page is told that its writing is no longer up before another's is.
        finishHandwriting(keeping: true)
        handwritings += 1
        let next = Handwriting(id: handwritings, page: page, bar: bar, around: around, selection: selection)
        // The same writing again says what it said, and what the person made
        // of it.
        if let last = lastHandwriting, last.page == page, last.selection.strokeIDs == selection.strokeIDs {
            (next.reading, next.words) = (last.reading, last.words)
            (next.formula, next.latex) = (last.formula, last.latex)
        }
        lastHandwriting = next
        handwriting = next
        binding.surface.showWriting(true, on: page)
        // One floating panel at a time, and the page comes back down with it.
        setZoomWindow(out: false)
    }

    /// The page moved under the card, which goes along with its writing.
    func writingMoved(on page: PageID, bar: CGRect, around: CGRect) {
        guard let handwriting, handwriting.page == page, (handwriting.bar, handwriting.around) != (bar, around) else { return }
        handwriting.bar = bar
        handwriting.around = around
    }

    /// The words have come to a stand where the card may be over them.
    private func leave(_ handwriting: Handwriting) {
        handwriting.settling?.cancel()
        guard handwriting === self.handwriting, let place = binding.surface.writingPlace(on: handwriting.page) else { return }
        handwriting.left = place
        handwriting.timesLeft += 1
    }

    /// The card goes beside the writing where it was left.
    package func uncoverHandwriting() {
        guard let handwriting, let left = handwriting.left else { return }
        (handwriting.bar, handwriting.around) = left
    }

    /// Another of the card's tabs. Straightened words go back as theirs is
    /// left, and the sliders stay where they were put.
    package func useHandwriting(for use: HandwritingUse) {
        guard use != handwritingUse else { return }
        if handwritingUse == .straighten { unstraightenHandwriting() }
        handwritingUse = use
    }

    // MARK: Typed words

    /// Has the writing read, by `read`, the first time its words are wanted.
    package func readHandwriting(by read: @MainActor (Ink, _ onBoard: Bool) async -> [WrittenLine]?) async {
        guard let handwriting, handwriting.reading == .looking else { return }
        let strokes = await strokes(of: handwriting)
        let bounds = Dictionary(uniqueKeysWithValues: strokes.map { ($0.id, $0.bounds) })
        let lines = (await read(Ink(strokes: strokes), isWhiteboard) ?? []).map { line in
            TypedWriting.Read(
                line.line?.text, in: line.line?.region.rect ?? line.strokes.reduce(CGRect.null) { $0.union(bounds[$1] ?? .null) }, strokes: line.strokes, blanks: line.blanks
            )
        }
        guard !Task.isCancelled else { return }
        if let found = TypedWriting(lines, of: strokes) {
            handwriting.words = found.words
            handwriting.reading = .found(found)
        } else {
            handwriting.reading = .nothing
        }
    }

    /// The writing, upright.
    private func strokes(of handwriting: Handwriting) async -> [InkStroke] {
        let ids = handwriting.selection.strokeIDs
        guard let content = await content(of: handwriting.page) else { return [] }
        let strokes = content.ink.strokes.filter { ids.contains($0.id) }
        guard let held = strokes.first?.hold?.layer, strokes.allSatisfy({ $0.hold?.layer == held }),
              let note = content.layers.first(where: { $0.id == held && ($0.paperSize != nil || $0.table != nil) }) else { return strokes }
        handwriting.note = note
        let cell = strokes[0].hold?.cell
        handwriting.cell = strokes.allSatisfy { $0.hold?.cell == cell } ? cell : nil
        return note.paperTurn == 0 ? strokes : strokes.compactMap { $0.transformed(by: handwriting.level) }
    }

    package func copyHandwriting() { pasteboard.string = handwriting?.words }

    /// A board takes no typed words yet, and a note that is locked none. Words
    /// from several cells of a table have no one place to go.
    package var canTypeHandwriting: Bool {
        !isWhiteboard && handwriting?.note?.locked != true && (handwriting?.note?.table == nil || handwriting?.cell != nil)
    }

    /// The words, as they are in the card, in the writing's place, or on the
    /// sticky note it is on, and selected there.
    package func typeHandwriting() {
        guard let handwriting, case .found(let found) = handwriting.reading, canTypeHandwriting,
              let record = notebook.index.record(of: handwriting.page) else { return }
        let words = handwriting.words
        guard !words.allSatisfy(\.isWhitespace) else { return }
        let font = palette.typing.style.font
        let width = handwriting.note.flatMap { note in
            note.table.flatMap { table in handwriting.cell.flatMap { table.index(of: $0.column) }.map { table.columns[$0].width } } ?? note.paperSize.map { Double($0.width) }
        }
        let typed = if let note = handwriting.note, let width {
            found.words(saying: words, font: font, onPaper: width, scale: note.paperScale)
        } else {
            found.box(saying: words, font: font, rules: record.rotation == nil ? record.paper.drawn?.rules : nil, on: record.geometry)
        }
        replaceHandwriting(with: .type(typed, on: handwriting.note?.id, over: found.strokes(saying: words)))
    }

    // MARK: A formula

    /// Has the writing read as a formula, by `read`, the first time it is
    /// wanted.
    package func readFormula(by read: (Ink) async -> String?) async {
        guard let handwriting, case .looking = handwriting.formula else { return }
        let latex = await read(Ink(strokes: Self.formula(in: await strokes(of: handwriting))))
        guard !Task.isCancelled else { return }
        handwriting.latex = latex ?? ""
        handwriting.formula = latex == nil ? .nothing : .found
    }

    /// Every pen's line in the selection: a long bar and a root are drawings
    /// to anything that looks for words.
    private static func formula(in strokes: [InkStroke]) -> [InkStroke] { strokes.filter(\.writes) }

    package func copyFormula() { pasteboard.string = handwriting?.latex }

    /// The formula, as it is in the card, set in type where the writing is,
    /// and selected there.
    package func writeFormula() async {
        guard let handwriting, case .found = handwriting.formula, let markup = try? MathMarkup(handwriting.latex), let setting = MathSetting(markup),
              let record = notebook.index.record(of: handwriting.page) else { return }
        let writing = Self.formula(in: await strokes(of: handwriting))
        guard handwriting === self.handwriting, let last = writing.last else { return }
        let bounds = writing.reduce(CGRect.null) { $0.union($1.bounds) }
        let color = TypedWriting.color(of: writing, in: bounds)
        guard let made = setting.written(over: bounds, on: handwriting.paper ?? record.geometry.rect, color: color, created: last.created),
              let placed = handwriting.note == nil ? made : made.transformed(by: handwriting.level.inverted()) else {
            lastContentError = .invalidWrite("there’s no room for it there")
            return
        }
        replaceHandwriting(with: .write(placed, over: writing.map(\.id)))
    }

    private func replaceHandwriting(with edit: SelectionEdit) {
        guard let handwriting else { return }
        self.handwriting = nil
        binding.surface.showWriting(false, on: handwriting.page)
        if !binding.surface.finishWriting(edit, over: 0, on: handwriting.page) {
            lastContentError = .invalidWrite("there’s no room for it there")
        }
    }

    // MARK: Straightening

    /// How long the words take to straighten when the card opens on it, and
    /// to go back.
    private static let straightenTime = 0.35, returnTime = 0.25

    /// The words go straight on the page, once their lines have been found.
    /// Nothing in the notebook changes until `finishHandwriting(keeping:)`.
    package func straightenHandwriting() async {
        guard let handwriting, !handwriting.isStraightening else { return }
        handwriting.isStraightening = true
        if case .looking = handwriting.lines {
            guard let record = notebook.index.record(of: handwriting.page) else {
                handwriting.lines = .noLines
                return
            }
            let strokes = await strokes(of: handwriting)
            // A page that has been turned has rules that run another way, and
            // a note has none.
            let rules = record.rotation == nil && handwriting.note == nil ? record.paper.drawn?.rows : nil
            // A task's circle is no part of a line. It goes where the word
            // beside it does.
            let words = strokes.filter { !$0.isTaskMark }
            // Every cell's writing by itself, so that no word leaves its own.
            let cells = Dictionary(grouping: words.indices) { words[$0].hold?.cell }
            let places = cells.map { cell, marks in Place(marks: marks, bounds: cell.flatMap(handwriting.paper) ?? handwriting.paper ?? record.geometry.rect) }
            let found = await Self.find(in: words, places: places, rules: rules)
            guard handwriting === self.handwriting else { return }
            if let found {
                let groups = found.groups.map { $0.map { words[$0] } }
                handwriting.groups = groups.map { $0.map(\.id) }
                for circle in strokes where circle.task?.part == .circle {
                    let beside = groups.indices.filter { groups[$0].contains { $0.task?.id == circle.task!.id } }
                    guard let nearest = beside.min(by: { circle.distance(to: groups[$0]) < circle.distance(to: groups[$1]) }) else { continue }
                    handwriting.groups[nearest] += strokes.filter { $0.isTaskMark && $0.task?.id == circle.task!.id }.map(\.id)
                }
                handwriting.lines = .found(found)
            } else {
                handwriting.lines = .noLines
            }
        }
        guard handwriting.isStraightening else { return }
        show(handwriting, over: Self.straightenTime)
        leave(handwriting)
    }

    private struct Place: Sendable {
        let marks: [Int]
        let bounds: CGRect
    }

    @concurrent private nonisolated static func find(in strokes: [InkStroke], places: [Place], rules: (first: Double, spacing: Double)?) async -> Straightening? {
        Straightening(places.sorted { $0.marks[0] < $1.marks[0] }.compactMap { place in
            Straightening(place.marks.map { WritingMark(strokes[$0]) }, rules: rules, bounds: place.bounds).map { ($0, place.marks) }
        })
    }

    private func show(_ handwriting: Handwriting, over seconds: Double) {
        let carried = handwriting.carried()
        guard !carried.isEmpty else { return }
        binding.surface.straighten(carried, over: seconds, on: handwriting.page)
    }

    /// A finger is on a slider, or has let go of it.
    package func slideHandwriting(_ isDown: Bool) {
        guard let handwriting, handwriting.isSliding != isDown else { return }
        handwriting.isSliding = isDown
        if !isDown { leave(handwriting) }
    }

    /// A slider moved: the page follows in the same frame.
    package func straighten(_ settings: StraightenSettings) {
        guard let handwriting, handwriting.settings != settings else { return }
        handwriting.settings = settings
        guard handwriting.isStraightening else { return }
        show(handwriting, over: 0)
        // VoiceOver and a keyboard step a slider and never let go of it.
        handwriting.settling?.cancel()
        handwriting.settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.returnTime))
            if !Task.isCancelled, !handwriting.isSliding { self?.leave(handwriting) }
        }
    }

    /// The words go back where they were written, with the card still up.
    package func unstraightenHandwriting() {
        guard let handwriting, handwriting.isStraightening else { return }
        handwriting.isStraightening = false
        binding.surface.finishWriting(nil, over: Self.returnTime, on: handwriting.page)
        leave(handwriting)
    }

    /// The card goes. `keeping`: the words stay where the page shows them, as
    /// one step of the history; otherwise they go back.
    package func finishHandwriting(keeping: Bool) {
        guard let handwriting else { return }
        self.handwriting = nil
        if handwriting.isStraightening {
            let edit = keeping ? handwriting.carried().filter { !$0.move.isNearlyIdentity } : []
            if !binding.surface.finishWriting(edit.isEmpty ? nil : .carry(edit), over: Self.returnTime, on: handwriting.page) {
                lastContentError = .invalidWrite("the writing doesn’t fit there")
            }
        }
        binding.surface.showWriting(false, on: handwriting.page)
    }

    /// Undo while words are straightened and not kept: what it takes back is
    /// that, and nothing in the history.
    func undoHandwriting() -> Bool {
        guard handwriting?.isStraightening == true else { return false }
        finishHandwriting(keeping: false)
        return true
    }
}

private extension InkStroke {
    /// From the middle of one to the nearest of what is round the others.
    func distance(to others: [InkStroke]) -> Double {
        let box = others.reduce(CGRect.null) { $0.union($1.bounds) }, x = bounds.midX, y = bounds.midY
        return hypot(max(box.minX - x, x - box.maxX, 0), max(box.minY - y, y - box.maxY, 0))
    }
}

private extension CGAffineTransform {
    /// Less than anyone could see, on a page zoomed all the way in.
    var isNearlyIdentity: Bool {
        abs(a - 1) < 1e-4 && abs(b) < 1e-4 && abs(c) < 1e-4 && abs(d - 1) < 1e-4 && abs(tx) < 0.02 && abs(ty) < 0.02
    }
}
