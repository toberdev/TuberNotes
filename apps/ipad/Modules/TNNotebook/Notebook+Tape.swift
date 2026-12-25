import Foundation
import TNCore
import TNFormat
import TNModel

/// Tape over answers (`Docs/Contract.md`, *Tape hides what is under it until
/// it is tapped*). Laying a strip is an edit like any other; lifting one is
/// how the page is looked at, and changes nothing the notebook keeps.
extension Notebook {
    /// The layers as the screen is to draw them, with the lifted strips so
    /// and each link saying where it goes.
    func shown(_ layers: [Layer], on page: PageID) -> [Layer] { named(layers, on: page).lifting(liftedTapes) }
    func shown(_ beside: Beside, on page: PageID) -> Beside { beside.mapping { shown($0, on: page) } }

    /// A strip in `color` over `rect` of `page`, above everything on it.
    @discardableResult
    package func layTape(_ color: RGBA8, over rect: PageRect, on page: PageID) throws(FormatFault) -> LayerID {
        try requireWriting()
        guard case .ready(var content) = states[page] else { throw .invalidWrite("page \(page) is not ready") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        let strip = Layer(id: LayerID(), transform: .unitSquare(to: rect), payload: .tape(TapeLayer(color: color)), raised: 0)
        do { _ = try strip.validated() } catch { throw .invalidWrite("tape is invalid: \(error)") }
        try requirePlace(for: [strip], on: page)
        content.addOnTop(strip)
        commitLayerEdit(content, on: page)
        return strip.id
    }

    /// Lifts the strips `layers` of `page` off what they hide, or puts them
    /// back, in a notebook open to read only too.
    package func liftTapes(_ layers: Set<LayerID>, _ isLifted: Bool, on page: PageID) {
        guard let content = states[page]?.content else { return }
        let strips = Set(content.everyLayer.lazy.filter { $0.tape != nil }.map(\.id)).intersection(layers)
        let next = isLifted ? liftedTapes.union(strips) : liftedTapes.subtracting(strips)
        guard next != liftedTapes else { return }
        liftedTapes = next
        rerenderComposite(of: page)
    }

    /// What the button over a page of tape does next, or nil for a page with
    /// none: true to lift every strip, false, once none is down, to put them
    /// back.
    package func liftsTapes(on page: PageID) -> Bool? {
        guard let content = states[page]?.content else { return nil }
        let strips = content.revision.beside.layers(around: content.layers).filter { $0.tape != nil }
        guard !strips.isEmpty else { return nil }
        return strips.contains { !liftedTapes.contains($0.id) }
    }
}

extension PageContent {
    /// Puts a new layer above everything on the page.
    mutating func addOnTop(_ layer: Layer) {
        restack(PageStack.adding(Ink(), [layer.withRaised(0)], to: ink, layers).layers)
    }
}
