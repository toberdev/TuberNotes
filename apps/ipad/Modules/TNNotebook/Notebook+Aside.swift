import Foundation
import TNCore
import TNFormat
import TNModel

/// What is written beside one page, *My notes* in the app, in custody.
struct Aside: Sendable {
    var ink: Ink
    var seq: UInt64 = 0
    var savedSeq: UInt64 = 0

    var isDirty: Bool { seq > savedSeq }

    /// `ink` in place of what there was, owed to the next save.
    mutating func write(_ ink: Ink) {
        self.ink = ink
        seq += 1
    }
}

/// My notes (`Docs/Contract.md`, *My notes are beside the page and never on
/// it*). They are held apart from the page's content and are no part of its
/// revision, so nothing that draws, exports, searches or shows a page is ever
/// handed them.
extension Notebook {
    /// What is written beside `page`, read if it is not held. Nil when it
    /// can't be read, or the page has gone.
    package func takeUpAside(of page: PageID) async -> Ink? {
        if let held = asides[page] { return index.heldRecord(of: page) == nil ? nil : held.ink }
        guard !isClosed, index.heldRecord(of: page) != nil else { return nil }
        let bytes: Data?
        do { bytes = try await store.loadAside(of: page) } catch {
            TNLog.event(.notebook, "what is beside page \(page) could not be read: \(error)")
            return nil
        }
        var ink = Ink()
        if let bytes {
            guard case .success(let read) = await Self.decodeAside(bytes) else {
                TNLog.event(.notebook, "the ink beside page \(page) does not read")
                return nil
            }
            ink = read
        }
        // An undo, or another read, can have come first.
        if let held = asides[page] { return held.ink }
        guard !isClosed, index.heldRecord(of: page) != nil else { return nil }
        asides[page] = Aside(ink: ink)
        return ink
    }

    @concurrent private static func decodeAside(_ bytes: Data) async -> Result<Ink, InkDecodeFault> { InkEngine.decode(bytes) }

    /// What is held of what is beside `page`; nil before it is taken up.
    package func aside(of page: PageID) -> Ink? { asides[page]?.ink }

    /// Whether anything is written beside `page`, held or not.
    package func hasAside(_ page: PageID) async -> Bool {
        if let held = asides[page] { return !held.ink.isEmpty }
        return (try? await store.loadAside(of: page)) != nil
    }

    /// Whether anything is written beside any page, for an export to say it is
    /// left out.
    package func hasAsides() async -> Bool {
        for page in index.pageIDs where await hasAside(page) { return true }
        return false
    }

    /// A report from the canvas beside the page: all that is written there now.
    package func asideChanged(beside page: PageID, _ ink: Ink) {
        requireWriting("ink beside a page")
        guard var aside = asides[page] else { TNPrecondition.fail("ink reported beside page \(page), which was not taken up") }
        guard ink != aside.ink else { return }
        history.record(HistoryEntry(page: page, step: .aside(from: aside.ink, to: ink)))
        aside.write(ink)
        asides[page] = aside
        markDirty()
    }

    /// An undo or a redo of what was written there. The entry holds all of it,
    /// so one let go meanwhile needs no reading.
    func applyAside(_ ink: Ink, beside page: PageID) {
        guard index.heldRecord(of: page) != nil else { return }
        var aside = asides[page] ?? Aside(ink: Ink())
        aside.write(ink)
        asides[page] = aside
        changes.append(.asideRestored(page, ink))
        markDirty()
    }

    /// My notes are not on this iPad's screen any more: an undo takes back
    /// nothing in them from now on, since nobody would see what it did, and
    /// those that are saved are let go.
    package func putAsidesAway() {
        history.forgetAsides()
        // One beside a page a paste's undo took out waits for its redo.
        asides = asides.filter { $0.value.isDirty || index.heldRecord(of: $0.key) == nil }
    }

    /// The pages whose asides the next save owes, in the notebook's order.
    var dirtyAsides: [PageID] { asides.isEmpty ? [] : index.heldPageIDs.filter { asides[$0]?.isDirty == true } }

    /// The copy of what is beside `source` goes beside `copy`, its strokes its
    /// own.
    func copyAside(_ ink: Ink, beside copy: PageID) {
        guard !ink.isEmpty else { return }
        var aside = Aside(ink: Ink())
        aside.write(ink.copied())
        asides[copy] = aside
        markDirty()
    }
}
