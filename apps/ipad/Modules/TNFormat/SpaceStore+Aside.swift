import Foundation
import TNCore
import TNModel

/// What is written beside a page for the person who presents it, *My notes*
/// in the app (`Docs/Contract.md`, *My notes are beside the page and never on
/// it*). It is ink under an object of its own and no part of the page's, so
/// a page read to be drawn, exported, searched or shown comes without it.
extension SpaceStore {
    /// `owner`'s identity with these sixteen bytes laid over it: an object
    /// that is the same on every iPad, so that two that make it apart make one.
    package static func identity(of owner: UUID, over label: String) -> UUID {
        let over = Array(label.utf8)
        TNPrecondition.require(over.count == 16, "an identity is laid over with sixteen bytes, not the \(over.count) of \(label)")
        var bytes = owner.uuid
        withUnsafeMutableBytes(of: &bytes) { bytes in
            for n in bytes.indices { bytes[n] ^= over[n] }
        }
        return UUID(uuid: bytes)
    }

    package static func aside(of page: PageID) -> UUID { identity(of: page.raw, over: "notes beside one") }

    func loadAside(of page: PageID) throws(FormatFault) -> Data? {
        let bytes: Data
        do { bytes = try space.inkBytes(under: Self.aside(of: page)) } catch { throw .space(error) }
        return bytes == InkEngine.encode(Ink()) ? nil : bytes
    }

    struct AsidePlan {
        let page: PageID
        let ink: Data
        /// The space has no object for it yet, which its first ink makes.
        let isNew: Bool
    }

    /// Read before the patch is built, as a page's ink is.
    func plan(asides: [PageID: Data], in index: NotebookIndex) throws(FormatFault) -> [AsidePlan] {
        var plans: [AsidePlan] = []
        for (page, ink) in asides.sorted(by: { $0.key.raw.uuidString < $1.key.raw.uuidString }) {
            guard index.heldRecord(of: page) != nil else { throw .invalidWrite("what is beside page \(page) was saved without the page") }
            if case .failure(let fault) = InkEngine.decode(ink) { throw .invalidWrite("the ink beside page \(page) does not read: \(fault)") }
            let held: SpaceNode?
            do { held = try space.tree(Self.aside(of: page), includingDead: true, depth: 0).first } catch { throw .space(error) }
            plans.append(AsidePlan(page: page, ink: ink, isNew: held?.kind != Kind.aside))
        }
        return plans
    }

    static func asideSets(_ plans: [AsidePlan], into sets: inout SpaceSets) throws(SpaceFault) {
        let nothing = InkEngine.encode(Ink())
        let plans = plans.filter { !$0.isNew || $0.ink != nothing }
        guard !plans.isEmpty else { return }
        for plan in plans where plan.isNew {
            sets.kind(aside(of: plan.page), Kind.aside)
            sets.place(aside(of: plan.page), under: plan.page.raw)
        }
        if let fault = try sets.putInk(plans.map { (under: aside(of: $0.page), ink: $0.ink) }).values.first { throw fault }
    }
}
