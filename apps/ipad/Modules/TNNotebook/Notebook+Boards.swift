import CoreGraphics
import Foundation
import TNCore
import TNFormat
import TNModel

/// A whiteboard open: its boards are the notebook's pages, with no edges and
/// none of what only a page has (`Docs/Contract.md`, *A board is held as a
/// page with no edges*).
extension Notebook {
    package var isWhiteboard: Bool { index.kind == .whiteboard }

    /// Called first by everything a board has no such thing for.
    func requirePages(_ what: String) {
        TNPrecondition.require(!isWhiteboard, "\(what) was asked of whiteboard \(notebookID), whose boards have none")
    }

    /// Where `board` was last looked at.
    package func camera(of board: PageID) -> BoardCamera { cameras[board] ?? .home }

    /// A board's canvas came to rest at `camera`. Not an edit: this device's
    /// view of the whiteboard, written after the same pause a page turn is.
    package func cameraSettled(on board: PageID, _ camera: BoardCamera) {
        TNPrecondition.require(isWhiteboard, "a camera settled on page \(board) of a notebook")
        guard index.record(of: board) != nil, cameras[board] != camera else { return }
        cameras[board] = camera
        scheduleViewWrite()
    }

    /// Another ground behind `board`. Not undoable, as another paper is not.
    /// Its marks stay where they are: a board's from GoodNotes lie under the
    /// writing.
    package func setGround(_ kind: BoardGround.Kind, on board: PageID) {
        requireWriting("a ground")
        TNPrecondition.require(isWhiteboard, "a ground was set on page \(board) of a notebook")
        guard let ground = index.record(of: board)?.boardGround else { return }
        lay([board: ground.with(kind)])
    }

    /// Other grounds behind boards, marks and all: an import's, that lie under
    /// the writing. A board that is gone is passed over.
    package func setGrounds(_ grounds: [BoardID: BoardGround]) {
        requireWriting("a ground")
        TNPrecondition.require(isWhiteboard, "a ground was set on a notebook")
        lay(Dictionary(uniqueKeysWithValues: grounds.map { ($0.key.page, $0.value) }))
    }

    private func lay(_ grounds: [PageID: BoardGround]) {
        let boards = index.pages.map { page in grounds[page.id].map { PageRecord(id: page.id, ground: $0) } ?? page }
        let changed = zip(index.pages, boards).filter { $0 != $1 }.map(\.0.id)
        guard !changed.isEmpty else { return }
        index = index.withPages(boards)
        for board in changed { bumpContentVersion(of: board) }
        indexSeq += 1
        emitStructure(answering: nil)
        markDirty()
    }

    /// A new board straight after `board`, on the ground that one has.
    package func addBoard(after board: PageID) -> PageID {
        TNPrecondition.require(isWhiteboard, "a board was added to a notebook")
        guard let ground = index.record(of: board)?.boardGround else {
            TNPrecondition.fail("a board was added after \(board), which the whiteboard does not hold")
        }
        return putIn([NewPage(PageRecord(id: PageID(), ground: ground))], .added, at: .after(board))[0]
    }

    /// `board` out of the list, as one step that alone holds what was on it
    /// (`Docs/Contract.md`, *Boards are kept in the sidebar the pages are*).
    package func deleteBoard(_ board: PageID) async throws(FormatFault) {
        try requireWriting()
        let read = states[board]?.content == nil ? await unloadedContent(of: board) : nil
        _ = await takeUpAside(of: board)
        try requireWriting()
        guard let record = index.record(of: board), let at = index.pageIDs.firstIndex(of: board), index.pages.count > 1 else { return }
        guard let revision = (states[board]?.content ?? read)?.revision else { return deletePage(board) }
        let place = at == 0 ? PagePlace.before(index.pageIDs[1]) : .after(index.pageIDs[at - 1])
        let gone = takeOut(PagesPutIn(how: .added, pages: [NewPage(record, holding: revision)], place: place))
        history.record(HistoryEntry(page: board, step: .takenOut(gone)))
    }

    /// Calls `board` by `name`, or by its number again for an empty one. Not
    /// undoable, as naming a bookmark is not.
    package func nameBoard(_ board: PageID, _ name: String) {
        TNPrecondition.require(isWhiteboard, "board \(board) of a notebook was named")
        if name.isEmpty { removeBookmark(board) } else { mark(board, titled: name) }
    }

    /// The ink an undo or a redo takes away or puts back on a board, which
    /// can be a long way from what is on the screen.
    func noteChangedPlace(on page: PageID, from old: Ink, to new: Ink) {
        guard isWhiteboard else { return }
        let before = Set(old.strokes.map(ObjectIdentifier.init)), after = Set(new.strokes.map(ObjectIdentifier.init))
        let changed = old.strokes.filter { !after.contains(ObjectIdentifier($0)) } + new.strokes.filter { !before.contains(ObjectIdentifier($0)) }
        let rect = changed.reduce(CGRect.null) { $0.union($1.bounds) }
        changedPlace = rect.isNull ? nil : (page, rect)
    }

    /// What `noteChangedPlace` found on `page`, once.
    package func takeChangedPlace(on page: PageID) -> CGRect? {
        defer { changedPlace = nil }
        return changedPlace.flatMap { $0.board == page ? $0.rect : nil }
    }

    /// Words are typed on a page and then put on a board: typing there waits
    /// for the text editor's own rebuilding.
    func requireTyping(on page: PageID) throws(FormatFault) {
        guard index.record(of: page)?.geometry.isBoard != true else { throw .invalidWrite("nothing is typed on board \(page) yet") }
    }

    /// Whether all of this can be put where it is. A stroke whose first
    /// point is off its board has no tile to be under, and a layer whose
    /// middle is off it could not be found again. A page has no such edge.
    func canHold(_ strokes: [InkStroke] = [], _ layers: [Layer] = [], on page: PageID) -> Bool {
        guard index.record(of: page)?.geometry.isBoard == true else { return true }
        return strokes.allSatisfy { BoardExtent.contains($0.samples[0].point.applying($0.transform.affine)) }
            && layers.allSatisfy { layer in
                let middle = layer.placement.apply(x: 0.5, y: 0.5)
                return BoardExtent.contains(CGPoint(x: middle.x, y: middle.y))
            }
    }

    /// A board takes everything a page has but the assistant's notes, which
    /// are about a page the assistant was shown.
    func requirePlace(for layers: [Layer], on page: PageID) throws(FormatFault) {
        guard index.record(of: page)?.geometry.isBoard == true else { return }
        guard !layers.contains(where: \.isNote) else { throw .invalidWrite("board \(page) takes no notes") }
        guard canHold([], layers, on: page) else { throw .invalidWrite("that is past the edge of the board") }
    }
}
