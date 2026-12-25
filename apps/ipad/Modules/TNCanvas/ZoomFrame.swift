import CoreGraphics
import Foundation
import TNModel

/// The part of a page the zoom window shows, in page points, and where the
/// line it is on began.
struct ZoomFrame: Equatable {
    var rect: CGRect
    /// Its leading edge as the line began: the left one, or the right one of
    /// a line that runs to the left. Where the next line goes back to.
    var lineStart: CGFloat
}

/// Where the zoom window goes on a page: along the line, on to the next, and
/// back, on the page's own lines where it has them (`Docs/Contract.md`, *The
/// zoom window shows a part of the page enlarged*). Arithmetic alone, so it is
/// tested without a canvas.
struct ZoomPaper: Equatable {
    /// The page, in its own points.
    let page: CGRect
    let isBoard: Bool
    let lines: WritingLines?
    let isRightToLeft: Bool
    /// How large the frame is shown, in screen points.
    let content: CGSize
    /// The deepest a page is zoomed (`ZoomCap`).
    let deepest: CGFloat

    /// The share of the window at the end of the line that is shaded.
    static let shade: CGFloat = 0.25
    /// How far down the frame the line written on is: room under it for
    /// what hangs below, and over it for a capital.
    static let lineAt: CGFloat = 0.73
    /// How tall the frame is to begin with, in lines.
    static let tall: CGFloat = 1.55
    /// How much larger the window is than the page around it, where the
    /// size of the lines says nothing.
    static let magnification: CGFloat = 4.65
    /// From one line to the next on a page with none, in frames.
    static let stride: CGFloat = 0.7
    /// A move shorter than this share of the frame is no move.
    static let least: CGFloat = 0.1

    // MARK: Its size

    /// How wide the frame may be, in page points.
    var widths: ClosedRange<CGFloat> {
        let least = content.width / deepest
        let most = isBoard ? content.width : min(page.width, page.height * content.width / max(content.height, 1)) * 0.8
        return min(least, most)...most
    }

    /// The width it has before anyone has sized it, on a page shown at
    /// `zoom`.
    func width(at zoom: CGFloat) -> CGFloat {
        let wanted = isBoard ? content.width / (Self.magnification * max(zoom, 0.01))
            : Self.tall * (lines?.spacing ?? DrawnPaper.lined.standardSpacing ?? 24) * content.width / max(content.height, 1)
        return min(max(wanted, widths.lowerBound), widths.upperBound)
    }

    func size(width: CGFloat) -> CGSize { CGSize(width: width, height: width * content.height / max(content.width, 1)) }

    /// The frame `width` wide, held by the corner a line starts from.
    func resized(_ frame: ZoomFrame, to width: CGFloat) -> ZoomFrame {
        let size = size(width: min(max(width, widths.lowerBound), widths.upperBound))
        let x = isRightToLeft ? frame.rect.maxX - size.width : frame.rect.minX
        return kept(CGRect(origin: CGPoint(x: x, y: frame.rect.minY), size: size))
    }

    /// The frame as large as `factor` takes it, about `anchor`.
    func scaled(_ frame: ZoomFrame, by factor: CGFloat, about anchor: CGPoint) -> ZoomFrame {
        let size = size(width: min(max(frame.rect.width * factor, widths.lowerBound), widths.upperBound))
        let grown = size.width / frame.rect.width
        return kept(CGRect(
            x: anchor.x - (anchor.x - frame.rect.minX) * grown, y: anchor.y - (anchor.y - frame.rect.minY) * grown,
            width: size.width, height: size.height
        ))
    }

    // MARK: Its place

    /// `rect` moved onto the page, with a line that begins where it is.
    func kept(_ rect: CGRect) -> ZoomFrame {
        let rect = inside(rect)
        return ZoomFrame(rect: rect, lineStart: leading(rect))
    }

    private func inside(_ rect: CGRect) -> CGRect {
        var rect = rect
        rect.origin.x = min(max(rect.minX, page.minX), max(page.minX, page.maxX - rect.width))
        rect.origin.y = min(max(rect.minY, page.minY), max(page.minY, page.maxY - rect.height))
        return rect
    }

    func leading(_ rect: CGRect) -> CGFloat { isRightToLeft ? rect.maxX : rect.minX }

    /// Let go where a finger took it: a little way off a line, it goes onto
    /// it, and further off it was put between two and stays.
    func settled(_ frame: ZoomFrame) -> ZoomFrame {
        guard let line = line(nearest: frame.rect), let lines else { return frame }
        let y = top(of: line, height: frame.rect.height)
        guard abs(y - frame.rect.minY) < lines.spacing * 0.3 else { return frame }
        var next = frame
        next.rect = inside(CGRect(x: frame.rect.minX, y: y, width: frame.rect.width, height: frame.rect.height))
        return next
    }

    /// The number of the page's line nearest the one `rect` is written along.
    private func line(nearest rect: CGRect) -> Int? { line(at: rect.minY + rect.height * Self.lineAt) }

    private func line(at y: CGFloat) -> Int? {
        guard let lines else { return nil }
        return min(max(Int(((y - lines.first) / lines.spacing).rounded()), 0), last(of: lines))
    }

    private func last(of lines: WritingLines) -> Int { max(0, Int(((page.maxY - 1 - lines.first) / lines.spacing).rounded(.down))) }

    private func top(of line: Int, height: CGFloat) -> CGFloat {
        guard let lines else { return page.minY }
        return lines.first + CGFloat(line) * lines.spacing - height * Self.lineAt
    }

    /// Where a line begins and ends.
    private var ends: ClosedRange<CGFloat> {
        guard let lines else {
            let margin = isBoard ? 0 : page.width * 0.06
            return (page.minX + margin)...(page.maxX - (isBoard ? 0 : margin / 2))
        }
        return (page.minX + lines.left)...(page.minX + lines.right)
    }

    /// Where the window opens on a page of which `visible` is seen: just past
    /// the last thing written there, with the end of it still in sight, on its
    /// line and with that line's beginning, or at the start of the first line
    /// seen. `ink` is where each stroke is, in the order they were written.
    func opening(on visible: CGRect, ink: [CGRect], width: CGFloat) -> ZoomFrame {
        let size = size(width: width)
        guard let newest = ink.last(where: { visible.contains(CGPoint(x: $0.midX, y: $0.midY)) }) else {
            return firstLine(from: isRightToLeft ? ends.upperBound : ends.lowerBound, below: visible.minY, size: size, in: visible)
        }
        // A stroke's foot is on its line, or a little under it.
        let line = lines.flatMap { self.line(at: newest.maxY - $0.spacing * 0.15) }
        let y = line.map { top(of: $0, height: size.height) } ?? newest.midY - size.height / 2
        let band = CGRect(x: visible.minX, y: y + size.height * 0.2, width: visible.width, height: size.height * 0.5)
        let along = ink.filter { $0.intersects(band) }.reduce(newest) { $0.union($1) }
        let x = isRightToLeft ? newest.minX + size.width * 0.2 - size.width : newest.maxX - size.width * 0.2
        var frame = kept(CGRect(origin: CGPoint(x: x, y: y), size: size))
        let pad = size.width * 0.03
        frame.lineStart = isRightToLeft ? max(frame.rect.maxX, min(along.maxX + pad, page.maxX)) : min(frame.rect.minX, max(along.minX - pad, page.minX))
        return frame
    }

    /// The first line of the page, or of what is seen of it, from `start`.
    func firstLine(from start: CGFloat, below top: CGFloat, size: CGSize, in visible: CGRect? = nil) -> ZoomFrame {
        var y = top + (lines == nil ? size.height * 0.5 : 0)
        if let lines {
            let whole = ((top + size.height * Self.lineAt - lines.first) / lines.spacing).rounded(.up)
            y = self.top(of: min(max(Int(whole), 0), last(of: lines)), height: size.height)
        }
        if let visible { y = min(y, max(visible.minY, visible.maxY - size.height)) }
        return kept(CGRect(x: isRightToLeft ? start - size.width : start, y: y, width: size.width, height: size.height))
    }

    // MARK: Along the line

    /// On along the line, keeping what was written in the shade in sight, or
    /// on to the next at its end; nil where the page has no more.
    func onward(from frame: ZoomFrame) -> ZoomFrame? {
        let step = frame.rect.width * (1 - Self.shade)
        let room = isRightToLeft
            ? frame.rect.minX - min(frame.rect.minX, max(page.minX, ends.lowerBound))
            : max(frame.rect.maxX, min(page.maxX, ends.upperBound)) - frame.rect.maxX
        let along = min(step, room)
        guard along >= frame.rect.width * Self.least else { return nextLine(from: frame) }
        var next = frame
        next.rect.origin.x += isRightToLeft ? -along : along
        return next
    }

    /// Back along the line to where it began, and past that to the page's
    /// edge; nil there.
    func back(from frame: ZoomFrame) -> ZoomFrame? {
        let step = frame.rect.width * (1 - Self.shade)
        func within(_ edge: CGFloat) -> CGFloat { min(step, abs(leading(frame.rect) - edge)) }
        let begun = isRightToLeft ? frame.lineStart > frame.rect.maxX : frame.lineStart < frame.rect.minX
        var along = begun ? within(frame.lineStart) : 0
        if along < frame.rect.width * Self.least { along = within(isRightToLeft ? page.maxX : page.minX) }
        guard along >= 1 else { return nil }
        var next = frame
        next.rect.origin.x += isRightToLeft ? along : -along
        if isRightToLeft ? next.rect.maxX > next.lineStart : next.rect.minX < next.lineStart { next.lineStart = leading(next.rect) }
        return next
    }

    /// The next line, from where this one began; nil on the page's last. One
    /// line however many the frame shows, so that wherever in it a person
    /// writes, the next line is there.
    func nextLine(from frame: ZoomFrame) -> ZoomFrame? {
        var rect = frame.rect
        if let lines, let line = line(nearest: rect) {
            guard line < last(of: lines) else { return nil }
            rect.origin.y = top(of: line + 1, height: rect.height)
        } else {
            rect.origin.y += rect.height * Self.stride
        }
        rect.origin.x = isRightToLeft ? frame.lineStart - rect.width : frame.lineStart
        rect = inside(rect)
        guard rect.minY - frame.rect.minY >= min(rect.height, lines?.spacing ?? rect.height) * Self.least else { return nil }
        return ZoomFrame(rect: rect, lineStart: frame.lineStart)
    }

    /// Whether ink over `bounds` reaches the shaded part.
    func isShaded(_ bounds: CGRect, in frame: ZoomFrame) -> Bool {
        guard bounds.intersects(frame.rect) else { return false }
        let width = frame.rect.width, slip = width * 0.02
        return isRightToLeft
            ? bounds.minX < frame.rect.minX + width * Self.shade - slip : bounds.maxX > frame.rect.maxX - width * Self.shade + slip
    }

    /// The page the window asks to be drawn sharp: what it shows, and as much
    /// of what it would show after the next move as makes no more than `most`
    /// across, so that it is sharp as it arrives.
    func ahead(of frame: ZoomFrame, within most: CGFloat) -> CGRect {
        let reach = min(frame.rect.width * (1 - Self.shade), max(0, most - frame.rect.width)), lift = frame.rect.height * 0.1
        return CGRect(
            x: frame.rect.minX - (isRightToLeft ? reach : 0), y: frame.rect.minY - lift,
            width: frame.rect.width + reach, height: frame.rect.height + 2 * lift
        ).intersection(page)
    }
}
