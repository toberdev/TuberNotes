import Foundation
import TNCore
import TNFormat
import TNModel

/// A page's plies, which a person knows as its layers (`Docs/Contract.md`, *A
/// page can be in plies*). Every tool works on the one written on and finds it
/// where a page's ink and layers always were; what is here is what is done to
/// them as a whole.
extension Notebook {
    /// What there is to show of a page's plies.
    package struct Plies: Sendable, Equatable {
        /// From the lowest. A page nobody gave a second has one, its own.
        package let all: [Ply]
        /// Nil when none can be, and the next thing put on the page makes one.
        package let writtenOn: PlyID?
    }

    /// Nil on a whiteboard, which has none, and for a page that is not ready.
    package func plies(on page: PageID) -> Plies? {
        guard !isWhiteboard, let content = states[page]?.content else { return nil }
        let revision = content.revision, every = revision.everyPly
        guard !every.isEmpty else {
            let own = Ply(id: PlyID(ownOf: page), name: Ply.firstName)
            return Plies(all: [own], writtenOn: own.id)
        }
        return Plies(all: every.map(\.ply), writtenOn: revision.writtenOn)
    }

    /// One change of them, as one step. One that changes nothing is no edit.
    /// Refused when the page is not ready or a text box is open on it.
    package func editPlies(_ edit: PlyEdit, on page: PageID) throws(FormatFault) {
        let content = try plyTarget(page)
        guard let next = content.revision.editing(edit, on: page) else { return }
        change(next, on: page)
    }

    /// Writes on `ply` from now on, one that is hidden shown first. It is an
    /// edit only for that. False for one that is locked.
    @discardableResult
    package func write(on ply: PlyID, of page: PageID) throws(FormatFault) -> Bool {
        var content = try plyTarget(page)
        let revision = content.revision
        guard let held = revision.everyPly.first(where: { $0.ply.id == ply })?.ply, !held.isLocked else { return revision.plies == nil }
        if held.isHidden {
            guard let shown = revision.editing(.hide(ply, false), on: page) else { return false }
            change(shown.writing(on: ply) ?? shown, on: page)
            return true
        }
        guard let next = revision.writing(on: ply) else { return true }
        let delta = content.adopt(next)
        restore(content.ink, on: page, in: &content, isCrossing: true)
        remember(content, of: page)
        states[page] = .ready(content)
        if delta.layers { rerenderComposite(of: page) }
        return true
    }

    /// What `selection` takes, off the ply written on and onto `ply`, as one
    /// step. False when there is nothing to take or it can't go there.
    @discardableResult
    package func move(_ selection: CanvasSelection, to ply: PlyID, on page: PageID) throws(FormatFault) -> Bool {
        let content = try plyTarget(page)
        guard let next = content.revision.moving(selection, to: ply) else { return false }
        change(next, on: page)
        return true
    }

    /// `ply` seen through by `part` for as long as a hand is on its slider: on
    /// the screen, and nowhere else until `editPlies` has it.
    package func thin(_ ply: PlyID, to part: Int, on page: PageID) {
        guard !isReading, (0...Ply.mostSeenThrough).contains(part), case .ready(var content) = states[page], content.textEditing == nil else { return }
        let next = PlyThinning(ply: ply, part: part)
        guard content.thinning != next else { return }
        content.thinning = next
        states[page] = .ready(content)
        // A picture on its way sees to the next when it lands: asked for again
        // at each step of a hand, none would until the hand was still.
        if !content.compositeInFlight { rerenderComposite(of: page) }
    }

    /// Every ply as it is again, for a slider let go of where it was taken up
    /// or gone with its panel.
    package func endThinning() {
        for (page, state) in states {
            guard case .ready(var content) = state, content.thinning != nil else { continue }
            content.thinning = nil
            states[page] = .ready(content)
            rerenderComposite(of: page)
        }
    }

    private func plyTarget(_ page: PageID) throws(FormatFault) -> PageContent {
        try requireWriting()
        guard !isWhiteboard, case .ready(let content) = states[page] else { throw .invalidWrite("page \(page) is not ready, or is a board") }
        guard content.textEditing == nil else { throw .invalidWrite("page \(page) has a text box open") }
        return content
    }

    func change(_ next: PageRevision, on page: PageID) {
        guard case .ready(var content) = states[page] else { return }
        let before = content.revision
        content.thinning = nil
        let delta = content.adopt(next)
        if delta.ink || content.crosses(from: before) { restore(content.ink, on: page, in: &content, isCrossing: true) }
        remember(content, of: page)
        recordEdit(on: page, from: before, to: content.revision)
        states[page] = .ready(content)
        bumpContentVersion(of: page)
        markDirty()
        rerenderComposite(of: page)
    }

    /// The page opens again on the ply `content` is written on.
    func remember(_ content: PageContent, of page: PageID) {
        pickedPlies[page] = content.revision.writtenOn
    }
}

extension PageContent {
    /// The page with `change` made to every ply in sight that is not locked,
    /// which none but the assistant's own notes have made to them.
    mutating func changeSeen(_ change: (PlyContent) -> PlyContent) {
        _ = adopt(revision.changingSeen(change))
    }
}
