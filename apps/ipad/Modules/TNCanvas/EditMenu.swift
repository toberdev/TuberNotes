import CoreGraphics
import TNCore
import TNModel
import UIKit

// What a page's canvas tells the runtime when the edit menu asks: what its
// lasso has up, whether that can be cut, and where on the page a paste
// lands. The runtime answers the menu (`PagedCanvasController`, *The edit
// menu*); a canvas never reports Copy, Cut or Paste itself.

extension PageCanvasController {
    /// What Copy takes from this page: the strokes the lasso caught, or a
    /// selected text box or note, whose words are the copy. Nil for nothing
    /// selected, and for an image, a PDF clipping or a link, which copy
    /// nothing: an image's bytes are the notebook's asset, read from the
    /// store after the menu has closed.
    var copyableSelection: CanvasSelection? {
        switch phase {
        case .strokes(let frame):
            guard !frame.isEmpty else { return nil }
            return frame.layers.isEmpty ? .strokes(frame.strokes) : frame.selection
        case .resizing(let items, _):
            return items.layers.isEmpty ? .strokes(items.strokes) : items.selection
        case .selected(let layer, _):
            switch layers.first(where: { $0.id == layer })?.payload {
            case .text, .note, .image, .pdf, .link, .tape, .sticky, .shape, .arrow, .leaf, .table: return .layer(layer)
            case nil: return nil
            }
        case .idle, .opening, .editing:
            return nil
        }
    }

    /// Whether Cut may follow Copy: the selection's Delete would take it.
    /// A locked layer refuses a delete, so it is copied and never cut.
    var canCutSelection: Bool {
        guard copyableSelection != nil else { return false }
        if case .selected(_, let frame) = phase { return !frame.isLocked }
        return true
    }

    /// A cut's second half: the selection's own Delete, so a cut reports
    /// what the menu's Delete reports, `inkChanged` for strokes and
    /// `layerDeleteRequested` for a layer.
    func deleteSelection() {
        switch phase {
        case .strokes(let frame): frame.deleteRequested()
        case .selected(_, let frame), .resizing(_, let frame): frame.deleteRequested()
        case .idle, .opening, .editing:
            TNPrecondition.fail("a cut on page \(pageID) found nothing selected to delete")
        }
    }

    /// A text tap has been reported and its box is not up yet: a paste now
    /// would land under the session the notebook is opening.
    var isOpeningTextBox: Bool {
        if case .opening = phase { return true }
        return false
    }

    /// The middle of the part of the page `viewport` shows clear of the
    /// chrome, in page points: the page scrolls under the chrome, and a
    /// paste under the glass would land where it can't be seen. The point
    /// is clamped inside the page, a placement the contract names (*Paste
    /// places what the pasteboard holds*): a page the viewport has sprung
    /// past still takes the paste at its nearest edge.
    func middleOfPage(shownIn viewport: UIView, clearOf chrome: UIEdgeInsets) -> PagePoint {
        let page = pageView.bounds
        let (shown, visible) = part(shownIn: viewport, clearOf: chrome)
        let middle = visible.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: shown.midX, y: shown.midY)
        return PagePoint(
            x: Double(min(max(middle.x, page.minX), page.maxX)),
            y: Double(min(max(middle.y, page.minY), page.maxY))
        )
    }

    /// The middle of a loop drawn round bare paper, which says where a paste
    /// goes, while that is where it can be seen. One round anything says what
    /// was taken: a paste there would lie on it.
    func middleOfBareLoop(shownIn viewport: UIView, clearOf chrome: UIEdgeInsets) -> PagePoint? {
        guard case .strokes(let frame) = phase, frame.isEmpty else { return nil }
        let loop = frame.regionOnPage.intersection(pageView.bounds), middle = CGPoint(x: loop.midX, y: loop.midY)
        guard !loop.isNull, part(shownIn: viewport, clearOf: chrome).visible?.contains(middle) == true else { return nil }
        return PagePoint(x: Double(middle.x), y: Double(middle.y))
    }

    /// What `viewport` shows clear of the chrome, in page points, and the
    /// part of it that is this page: nil when none is.
    private func part(shownIn viewport: UIView, clearOf chrome: UIEdgeInsets) -> (shown: CGRect, visible: CGRect?) {
        let clear = PageFit.clear(viewport.bounds.size, insets: chrome)
            .offsetBy(dx: viewport.bounds.minX, dy: viewport.bounds.minY)
        let shown = viewport.convert(clear, to: pageView)
        let visible = shown.intersection(pageView.bounds)
        return (shown, visible.isNull || visible.isEmpty ? nil : visible)
    }

    /// The part of the page `viewport` shows clear of the chrome.
    func shownPart(in viewport: UIView, clearOf chrome: UIEdgeInsets) -> PageRect? {
        part(shownIn: viewport, clearOf: chrome).visible.map {
            PageRect(x: Double($0.minX), y: Double($0.minY), width: Double($0.width), height: Double($0.height))
        }
    }
}

/// Which kinds the pasteboard holds, asked without reading them, so the
/// asking raises no paste prompt: strokes copied in TuberNotes, an image,
/// or text. The editor reads them, in that order, only inside a paste. A
/// copied page is none of them, though it carries a picture for other apps:
/// it pastes as a page, from the document menu.
enum PasteboardKinds {
    @MainActor static func holdsSomethingToPaste(_ pasteboard: UIPasteboard) -> Bool {
        guard !pasteboard.contains(pasteboardTypes: [Clipboard.pageType]) else { return false }
        return pasteboard.contains(pasteboardTypes: [Clipboard.strokesType, Clipboard.selectionType]) || pasteboard.hasImages || pasteboard.hasStrings
    }
}

extension UIResponder {
    /// The window's first responder, found by the one public route to it:
    /// an action sent to no target goes to the first responder, and up the
    /// chain from there. Nil when nothing is first responder.
    @MainActor package static var firstResponder: UIResponder? {
        FirstResponderProbe.found = nil
        UIApplication.shared.sendAction(#selector(tnProbeFirstResponder(_:)), to: nil, from: nil, for: nil)
        defer { FirstResponderProbe.found = nil }
        return FirstResponderProbe.found
    }

    @objc private func tnProbeFirstResponder(_ sender: Any?) {
        FirstResponderProbe.found = self
    }
}

/// Where the probe's answer lands, for the length of one `sendAction`.
@MainActor private enum FirstResponderProbe {
    static weak var found: UIResponder?
}
