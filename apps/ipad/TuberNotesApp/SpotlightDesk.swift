import Foundation
import Observation
import TNCore
import TNLibrary
import TNModel

/// Whether the library is in this iPad's Spotlight, as `tn.spotlight` keeps it.
struct SpotlightRecord: Codable, Equatable {
    var isOn = true
}

/// Keeps this iPad's Spotlight as the library is (`Docs/Contract.md`, *Outside
/// the app*). It is given the words reading ahead has already read, in the time
/// that has: the app in front, and nobody writing. What may no longer be found
/// is taken out at once, whatever anybody is doing.
@MainActor @Observable
final class SpotlightDesk {
    private(set) var isOn: Bool

    @ObservationIgnored private let store = PreferenceDefaults<SpotlightRecord>(key: "tn.spotlight", .standard)
    /// Nil until the app has reached outside, in a test's library, and where
    /// there is no Spotlight.
    @ObservationIgnored private var index: (any SpotlightIndex)?
    @ObservationIgnored private var ledger = SpotlightLedger.ofTheApp
    @ObservationIgnored weak var app: AppDesk?
    /// Whether the index and the ledger were found to go together.
    @ObservationIgnored private var isOpen = false
    /// What each notebook was as it was last gone through, since launch.
    /// Bound: a line a notebook in the library. Evictor: `putAway`.
    @ObservationIgnored private var seen: [NotebookID: Seen] = [:]
    private struct Seen: Equatable { let stamp: SpotlightLedger.Entry.Stamp, reads: Int? }
    /// What takes something out, one after another, and before anything goes in.
    @ObservationIgnored private var takingOut: Task<Void, Never>?
    /// How often something was, so what goes in can tell that it was meanwhile.
    @ObservationIgnored private var timesOut = 0

    /// How long to wait before each try at taking something out, in seconds.
    @ObservationIgnored var tries = [0.0, 0.5, 2, 8]

    /// How many items go in at a time: what a person who starts to write waits
    /// for, and only the index does that.
    private static let batch = 40

    init() { isOn = (store.load() ?? SpotlightRecord()).isOn }

    /// The one desk that is the app's own calls this.
    func start() {
        guard index == nil else { return }
        index = SystemSpotlight { [weak self] lost in Task { @MainActor in self?.lose(lost) } }
        // Should it not have let go when it was turned off.
        if !isOn { empty() }
    }

    #if DEBUG
    func use(_ index: any SpotlightIndex, _ ledger: SpotlightLedger) { (self.index, self.ledger, isOpen, seen) = (index, ledger, false, [:]) }
    #endif

    /// Whether there is a Spotlight to be in.
    var isThere: Bool { index != nil }

    // MARK: The switch

    func turn(_ isOn: Bool) {
        guard isOn != self.isOn else { return }
        self.isOn = isOn
        store.save(SpotlightRecord(isOn: isOn))
        // Emptied now. On, it fills as the library is next gone through.
        if !isOn { empty() }
        (isOpen, seen) = (false, [:])
    }

    private func empty() {
        takeOut { index, ledger in
            try await index.start(over: nil)
            try ledger.start(over: nil)
        }
    }

    // MARK: What goes in

    /// Puts in what of `places` changed since it was last put in. `rest` waits
    /// until the iPad is wanted for nothing else, and throws when it is told to
    /// stop.
    func follow(_ places: [LibraryReader.Place], readPages: [NotebookID: Int], reads: [NotebookID: Int], resting rest: ReadAhead.Rest) async throws {
        guard isOn, index != nil, let app else { return }
        if !app.cards.hasRead { await app.cards.reload() }
        for place in places {
            await takingOut?.value
            guard isOn, let index else { return }
            guard mayBeFound(place.id) else { continue }
            let times = timesOut
            let deck = app.cards.deck(place.id)
            let now = Seen(stamp: SpotlightLedger.Entry.Stamp(
                name: place.name, folder: LibraryStore.displayName(ofPath: LibraryPath.parent(of: place.path)), modified: place.modified,
                readPages: readPages[place.id] ?? 0, cards: deck.map(SpotlightItem.mark(of:)) ?? 0
            ), reads: reads[place.id])
            guard seen[place.id] != now else { continue }
            guard await isReady(index) else { return }
            let ledger = ledger, before = await Self.away { ledger.entry(of: place.id) }, stamp = now.stamp
            // As it was the last time the app was open.
            if before?.stamp == stamp, now.reads == nil {
                if times == timesOut { seen[place.id] = now }
                continue
            }
            try await rest()
            guard let pages = await app.reader.wordsRead(in: place) else { continue }
            let items = await Task.detached(priority: .utility) {
                SpotlightItem.all(of: place.id, named: place.name, in: stamp.folder, isBoard: place.isBoard, modified: place.modified, pages: pages, cards: deck.map { ($0.cards.count, SpotlightItem.words(typedOn: $0)) })
                    .map { ($0, $0.mark) }
            }.value
            var held = before?.items ?? [:]
            let new = items.filter { held[$0.0.place.identifier] != $0.1 }, there = Set(items.map(\.0.place.identifier)), gone = held.keys.filter { !there.contains($0) }
            do {
                for start in stride(from: 0, to: new.count, by: Self.batch) {
                    try await rest()
                    guard times == timesOut, mayBeFound(place.id) else { break }
                    let some = new[start..<min(start + Self.batch, new.count)]
                    try await index.put(some.map(\.0))
                    for (item, mark) in some { held[item.place.identifier] = mark }
                }
                if !gone.isEmpty { try await index.takeOut(gone) }
                gone.forEach { held[$0] = nil }
            } catch {
                // What went in is written down, so it does not go in twice and
                // can be taken out.
                if times == timesOut, mayBeFound(place.id) { await write(held, stamp: nil, before, of: place.id, ledger) }
                if times != timesOut || !mayBeFound(place.id) { putAway([place.id]) }
                if error is CancellationError { throw error }
                return TNLog.event(.library, "Spotlight didn't take \(place.id): \(error)")
            }
            if times == timesOut, mayBeFound(place.id) { await write(held, stamp: stamp, before, of: place.id, ledger) }
            // Locked or trashed while this was going in, or something was taken
            // out meanwhile: it all comes out, and goes in again if it may.
            guard times == timesOut, mayBeFound(place.id) else {
                putAway([place.id])
                continue
            }
            seen[place.id] = now
        }
    }

    /// Whether `notebook` is in the library, and not locked.
    private func mayBeFound(_ notebook: NotebookID) -> Bool {
        guard let library = app?.library, case .live = library.identities.resolve(notebook) else { return false }
        return library.locks.mayShow(notebook)
    }

    private func write(_ items: [String: UInt64], stamp: SpotlightLedger.Entry.Stamp?, _ before: SpotlightLedger.Entry?, of notebook: NotebookID, _ ledger: SpotlightLedger) async {
        // One cut short is of no save there was, so the next time finds it changed.
        let stamp = stamp ?? before?.stamp ?? SpotlightLedger.Entry.Stamp(name: "", folder: "", modified: .distantPast, readPages: -1, cards: 0)
        await Self.away {
            do { try ledger.set(SpotlightLedger.Entry(stamp: stamp, items: items), of: notebook) } catch { TNLog.event(.library, "what Spotlight has wasn't written down: \(error)") }
        }
    }

    /// Whether the index is the one the ledger is of. One that is not, because
    /// the system lost it or the ledger went, is made again from nothing.
    private func isReady(_ index: any SpotlightIndex) async -> Bool {
        if isOpen { return true }
        let ledger = ledger
        do {
            let known = await Self.away { ledger.mark }
            if let known, try await index.mark() == known {
                isOpen = true
                return true
            }
            let mark = UUID().uuidString
            try await index.start(over: mark)
            try await Self.away { try ledger.start(over: mark) }
            seen = [:]
            isOpen = true
            return true
        } catch {
            TNLog.event(.library, "Spotlight didn't open: \(error)")
            return false
        }
    }

    /// The system wants items again: those named, or all of them.
    private func lose(_ items: [String]?) {
        guard let items else {
            (isOpen, seen) = (false, [:])
            return takeOut { _, ledger in try ledger.start(over: nil) }
        }
        let notebooks = Set(items.compactMap { SpotlightItem.Place(identifier: $0)?.notebook })
        notebooks.forEach { seen[$0] = nil }
        takeOut { _, ledger in for notebook in notebooks { try ledger.set(nil, of: notebook) } }
    }

    // MARK: What comes out

    /// `notebooks` may no longer be found.
    func putAway(_ notebooks: Set<NotebookID>) {
        guard !notebooks.isEmpty, isOn else { return }
        for notebook in notebooks { seen[notebook] = nil }
        takeOut { index, ledger in
            try await index.takeOut(notebooks)
            for notebook in notebooks { try ledger.set(nil, of: notebook) }
        }
    }

    /// Takes out every notebook that was trashed, deleted or locked since it was
    /// put in.
    func sweep() {
        guard isOn, index != nil else { return }
        let ledger = ledger
        Task { putAway(await Self.away { ledger.notebooks }.filter { !mayBeFound($0) }) }
    }

    private func takeOut(_ work: @escaping @Sendable (any SpotlightIndex, SpotlightLedger) async throws -> Void) {
        guard let index else { return }
        timesOut += 1
        let last = takingOut, ledger = ledger, tries = tries
        takingOut = Task(priority: .userInitiated) { [weak self] in
            await last?.value
            let isOut = await Task.detached(priority: .userInitiated) {
                // Tried again, since what is still there is what nobody may find.
                for wait in tries {
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    do {
                        try await work(index, ledger)
                        return true
                    } catch { TNLog.event(.library, "Spotlight didn't let go: \(error)") }
                }
                try? ledger.start(over: nil)
                return false
            }.value
            // Without its list it is made again from nothing once it can be.
            if !isOut, let self { (isOpen, seen) = (false, [:]) }
        }
    }

    /// Waits for what is on its way out.
    func settle() async { await takingOut?.value }

    private static func away<Value: Sendable>(_ work: @escaping @Sendable () throws -> Value) async rethrows -> Value {
        try await SpotlightKeeper.shared.run(work)
    }
}

/// The ledger's files, one piece of work at a time.
private actor SpotlightKeeper {
    static let shared = SpotlightKeeper()
    func run<Value: Sendable>(_ work: @Sendable () throws -> Value) rethrows -> Value { try work() }
}
