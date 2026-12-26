import Foundation
import TNCore
import TNModel

/// How one picture a question sent maps to its page: the page it was drawn
/// from, the page-space point its top left corner is, and its pixels per
/// point. We drew the picture, so the map is exact.
package struct NoteFrame: Sendable, Equatable {
    package let page: PageID
    package let pageNumber: Int
    /// Nil for a board, which has no edges to keep a label in from.
    package let pageSize: (width: Double, height: Double)?
    package let origin: PagePoint
    package let scale: Double
    package let pixels: (width: Int, height: Int)

    package init(page: PageID, pageNumber: Int, pageSize: (width: Double, height: Double)?, origin: PagePoint, scale: Double, pixels: (width: Int, height: Int)) {
        TNPrecondition.require(scale.isFinite && scale > 0, "a picture has pixels per point: \(scale)")
        self.page = page
        self.pageNumber = pageNumber
        self.pageSize = pageSize
        self.origin = origin
        self.scale = scale
        self.pixels = pixels
    }

    package static func == (a: NoteFrame, b: NoteFrame) -> Bool {
        a.page == b.page && a.pageNumber == b.pageNumber && a.pageSize?.width == b.pageSize?.width && a.pageSize?.height == b.pageSize?.height
            && a.origin == b.origin && a.scale == b.scale && a.pixels == b.pixels
    }

    package var isBoard: Bool { pageSize == nil }
    /// "page 3", "board 2".
    package var place: String { "\(isBoard ? "board" : "page") \(pageNumber)" }

    /// The part of the page a box `[x0, y0, x1, y1]` in the picture's pixels is
    /// around, or why it is around none. `number` is the picture's.
    package func part(in box: [Double], ofPicture number: Int) -> Result<PageRect, NotePlacement.Refusal> {
        guard box.count == 4, box.allSatisfy(\.isFinite) else {
            return .failure(NotePlacement.Refusal(reason: "the box is not four numbers [x0, y0, x1, y1]"))
        }
        let (x0, y0, x1, y1) = (box[0], box[1], box[2], box[3])
        guard x1 > x0, y1 > y0 else { return .failure(NotePlacement.Refusal(reason: "the box is empty: x1 must be past x0 and y1 past y0")) }
        guard x0 >= 0, y0 >= 0, x1 <= Double(pixels.width), y1 <= Double(pixels.height) else {
            return .failure(NotePlacement.Refusal(reason: "the box lies outside picture \(number), which is \(pixels.width) by \(pixels.height) pixels"))
        }
        return .success(page(of: (x0, y0, x1, y1)))
    }

    /// A rect in the picture's pixels, on the page.
    package func page(of pixel: (x0: Double, y0: Double, x1: Double, y1: Double)) -> PageRect {
        PageRect(
            x: origin.x + pixel.x0 / scale, y: origin.y + pixel.y0 / scale,
            width: (pixel.x1 - pixel.x0) / scale, height: (pixel.y1 - pixel.y0) / scale
        )
    }
}

/// What a page holds that a note can be about, and the labels already on
/// it, in page space.
package struct NoteGround: Sendable, Equatable {
    package let content: [PageRect]
    package let labels: [PageRect]

    package init(content: [PageRect], labels: [PageRect]) {
        self.content = content
        self.labels = labels
    }
}

/// Where a model's notes go, or why one does not. The model says what a note is
/// about; where its words go is ours. A model's reply is input, so a box that
/// does not hold is refused in words, never clamped and never trapped on.
package enum NotePlacement {
    /// Space between a label and its anchor, and between two labels.
    static let gap: Double = 8
    /// How close to the page's edge a label may come.
    static let margin: Double = 12
    /// The narrowest a label beside its anchor is set; narrower, it goes below.
    static let narrowest: Double = 120

    /// A note placed: the page it goes on and the layer it is.
    package struct Placed: Sendable, Equatable {
        package let page: PageID
        package let pageNumber: Int
        package let note: NoteLayer
    }

    /// Each request's placement or refusal, in the order asked. Labels placed
    /// earlier in the same answer count as already on the page.
    package static func place(
        _ requests: [NoteRequest], frames: [NoteFrame], ground: [PageID: NoteGround]
    ) -> [Result<Placed, Refusal>] {
        var labels = ground.mapValues(\.labels)
        return requests.map { request in
            let result = place(request, frames: frames, ground: ground, labels: labels)
            if case .success(let placed) = result { labels[placed.page, default: []].append(placed.note.rect) }
            return result
        }
    }

    /// Why a note was not placed, as the model and the pane are told.
    package struct Refusal: Error, Sendable, Equatable {
        package let reason: String
    }

    private static func place(
        _ request: NoteRequest, frames: [NoteFrame], ground: [PageID: NoteGround], labels: [PageID: [PageRect]]
    ) -> Result<Placed, Refusal> {
        let text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(Refusal(reason: "the note has no text")) }
        guard frames.indices.contains(request.image - 1) else {
            return .failure(Refusal(reason: "there is no picture \(request.image); this chat has \(frames.count)"))
        }
        let frame = frames[request.image - 1]
        let anchor: PageRect
        switch frame.part(in: request.box, ofPicture: request.image) {
        case .success(let part): anchor = part
        case .failure(let refusal): return .failure(refusal)
        }
        guard let held = ground[frame.page], held.content.contains(where: { $0.intersects(anchor) }) else {
            return .failure(Refusal(reason: "the box covers no writing on \(frame.place)"))
        }
        let taken = labels[frame.page] ?? []
        let rect = if let size = frame.pageSize {
            label(for: text, beside: anchor, on: size, avoiding: taken)
        } else {
            label(for: text, beside: anchor, amid: held.content, avoiding: taken)
        }
        guard let rect else {
            return .failure(Refusal(reason: "there is no room for the note on \(frame.place)"))
        }
        return .success(Placed(page: frame.page, pageNumber: frame.pageNumber, note: NoteLayer(rect: rect, anchor: anchor, text: text)))
    }

    /// The label's rect: to the right of the anchor, centred on it, if a
    /// label at least `narrowest` wide fits before the page's edge; else
    /// below it, from its left edge; and moved down past any label it would
    /// cover. Nil when it would run off the page's foot.
    static func label(for text: String, beside anchor: PageRect, on page: (width: Double, height: Double), avoiding taken: [PageRect]) -> PageRect? {
        let right = anchor.x + anchor.width + gap
        let room = page.width - margin - right
        var rect: PageRect
        if room >= narrowest {
            let size = measure(text, width: min(room, NoteLayer.maximumWidth))
            rect = PageRect(x: right, y: max(margin, anchor.y + (anchor.height - size.height) / 2), width: size.width, height: size.height)
        } else {
            let size = measure(text, width: min(page.width - 2 * margin, NoteLayer.maximumWidth))
            let x = min(anchor.x, page.width - margin - size.width)
            rect = PageRect(x: max(margin, x), y: anchor.y + anchor.height + gap / 2, width: size.width, height: size.height)
        }
        while let covered = taken.first(where: { $0.intersects(rect) }) {
            rect = PageRect(x: rect.x, y: covered.y + covered.height + gap / 2, width: rect.width, height: rect.height)
        }
        guard rect.y + rect.height <= page.height - margin else { return nil }
        return rect
    }

    /// The label's rect on a board, which has no edge to keep in from and may
    /// have something on every side of the anchor: to its right, below it, to
    /// its left or above it, the first of them that is clear; and with none
    /// clear, to its right and down past any label.
    static func label(for text: String, beside anchor: PageRect, amid content: [PageRect], avoiding taken: [PageRect]) -> PageRect? {
        let size = measure(text, width: NoteLayer.maximumWidth), middle = anchor.y + (anchor.height - size.height) / 2
        let sides = [
            (anchor.x + anchor.width + gap, middle), (anchor.x, anchor.y + anchor.height + gap / 2),
            (anchor.x - gap - size.width, middle), (anchor.x, anchor.y - gap / 2 - size.height),
        ].map { PageRect(x: $0.0, y: $0.1, width: size.width, height: size.height) }
        if let clear = sides.first(where: { side in !(content + taken).contains { $0.intersects(side) } }) { return clear }
        var rect = sides[0]
        while let covered = taken.first(where: { $0.intersects(rect) }) {
            rect = PageRect(x: rect.x, y: covered.y + covered.height + gap / 2, width: rect.width, height: rect.height)
        }
        return rect
    }

    /// A label's size as the renderer will set it: the mark and the text in
    /// the note's style, no wider than `width`.
    static func measure(_ text: String, width: Double) -> (width: Double, height: Double) {
        let size = TextTypesetting.size(of: NoteLayer(rect: .unit, anchor: .unit, text: text).runs, width: CGFloat(width))
        // A point more than the widest line, so the box the renderer clips
        // to never takes a glyph's edge.
        return (Double(size.width) + 1, Double(size.height))
    }
}

extension PageRect {
    static let unit = PageRect(x: 0, y: 0, width: 1, height: 1)

    /// Whether the two overlap with area, or touch.
    package func intersects(_ other: PageRect) -> Bool {
        x <= other.x + other.width && other.x <= x + width && y <= other.y + other.height && other.y <= y + height
    }
}
