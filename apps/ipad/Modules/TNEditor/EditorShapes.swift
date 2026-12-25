import Foundation
import TNFormat
import TNModel
import TNNotebook
import UIKit

/// Shapes and arrows, from Insert, and their card.
extension EditorViewModel {
    /// A new shape that looks as the last one did, on the page being read,
    /// where it is clear, and selected so it can be moved, typed in or joined
    /// to another. One undo takes it off.
    package func insertShape(_ form: ShapeForm, at place: PageSpot? = nil) {
        insert(at: place) { page, shown throws(FormatFault) in try notebook.addShape(form, palette.shapeLook, on: page, at: place?.point, shown: shown) }
    }

    package func insertArrow(at place: PageSpot? = nil) {
        insert(at: place) { page, shown throws(FormatFault) in try notebook.addArrow(palette.arrowLook, on: page, at: place?.point, shown: shown) }
    }

    /// Puts something new on the page being read, or the one a drag let it go
    /// on, and selects it.
    func insert(at place: PageSpot? = nil, _ add: (PageID, PageRect?) throws(FormatFault) -> LayerID) {
        guard !isReading, !binding.surface.isStrokeInFlight else { return }
        lastContentError = nil
        commitTextEditing()
        let page = place?.page ?? currentPageID
        do {
            let layer = try add(page, binding.surface.shownPart(of: page))
            binding.drain()
            lastInserted = layer
            binding.surface.selectInserted(.layer(layer), on: page)
        } catch {
            lastContentError = error
            binding.drain()
        }
    }

    /// What the card covers of the canvas, as the chrome lays it out.
    package func setCardCover(_ cover: UIEdgeInsets) { binding.surface.setCardCover(cover) }

    /// A shape's fill as the page being read draws it, for its swatch.
    package func shows(fill color: RGBA8) -> RGBA8 { pageAppearance.draws(fill: color) }

    /// Something chosen on the card, for the shape or arrow it is up for, and
    /// for the next one. How an arrow goes, chosen for a shape, is for the
    /// arrows drawn from it next.
    package func restyle(_ change: ShapeChange) {
        guard !isReading, let held = styled, let page = styledPage else { return }
        if held.layer.shape != nil, palette.usedForArrows(change) { return restateEnvironment() }
        guard case .accepted = notebook.restyle(held.layer.id, on: page, change) else { return }
        if let next = held.layer.changed(change) {
            // Its button is chosen at once, not when the page is drawn.
            styled = StyledSelection(layer: next, isLow: held.isLow)
            palette.usedLook(of: next)
            restateEnvironment()
        }
        binding.drain()
    }
}
