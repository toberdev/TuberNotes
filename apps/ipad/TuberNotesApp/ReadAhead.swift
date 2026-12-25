import Foundation
import Observation
import TNAssistant
import TNCore
import TNEditor
import TNLibrary
import TNModel
import UIKit

/// How the pages are read for the search, as `tn.reading` keeps it.
struct ReadingOptions: Codable, Equatable, Sendable {
    /// The languages the person writes, as identifiers, and none for the
    /// iPad's own.
    var languages: [String] = []
    /// Whether a notebook not changed lately waits for the charger.
    var oldOnlyWhileCharging = false

    /// What the pages are read in: the languages chosen, or the iPad's, each
    /// once whatever countries they are of.
    var readLanguages: [Locale.Language] {
        var seen: Set<String> = []
        return (languages.isEmpty ? Locale.preferredLanguages : languages).map(Locale.Language.init(identifier:)).filter { seen.insert($0.written).inserted }
    }
}

/// What the iPad is doing that reading ahead makes way for.
struct ReadingConditions: Equatable, Sendable {
    /// The app is in front.
    var isActive = true
    var isLowPower = false
    var isHot = false
    /// On the charger, or with no battery to speak of.
    var isCharging = true

    var allowsReading: Bool { isActive && !isLowPower && !isHot }
}

/// Reads the library's pages while the app is in front and nobody is writing
/// or turning pages, in whichever window, so that a search finds what is on them.
/// The notebooks in front first, then the one changed last.
///
/// It gives way: a page being read when a stroke starts is dropped within a
/// tenth of a second, and nothing is read again until the person has left
/// the pages alone for `restingTime`. The reading is the index's, off the
/// main actor and at utility priority; what is here only decides when.
@MainActor @Observable
final class ReadAhead {
    /// How long a person has neither written nor turned a page before
    /// anything is read.
    static let restingTime: Duration = .seconds(3)
    /// How long the library is left before it is looked over again.
    static let lookingTime: Duration = .seconds(20)
    /// A notebook changed within this is not an old one.
    static let recent: TimeInterval = 7 * 24 * 60 * 60

    /// How many pages the library has and how many are read, once it has
    /// been counted.
    private(set) var pages = 0
    private(set) var readPages = 0
    private(set) var isCounted = false
    /// Why pages wait while there are some to read.
    enum Wait { case charger, lowPower, heat }
    private(set) var wait: Wait?
    /// When each notebook last had a page read, counted up: what a search
    /// that is still out looks at again.
    private(set) var reads: [NotebookID: Int] = [:]

    @ObservationIgnored var options = ReadingOptions()

    /// What else goes through the library in this time, given how many pages of
    /// each notebook are read and what to wait on before each piece of work:
    /// Spotlight (`SpotlightDesk`). It is handed every place first, and then each
    /// as its pages are read.
    @ObservationIgnored var follow: (@MainActor ([LibraryReader.Place], [NotebookID: Int], _ resting: Rest) async throws -> Void)?
    typealias Rest = @MainActor () async throws -> Void

    @ObservationIgnored private let reader: LibraryReader
    @ObservationIgnored private let conditions: @MainActor () -> ReadingConditions
    /// The editor in front in each window that is not in the library.
    @ObservationIgnored private let editors: @MainActor () -> [EditorViewModel]
    @ObservationIgnored private let restingTime: Duration
    @ObservationIgnored private let lookingTime: Duration
    @ObservationIgnored private var work: Task<Void, Never>?
    private struct Count {
        let mark: UInt64
        var pages: Int
        var read: Int
        /// Read to its end since that save. What is unread then does not
        /// read, and is not tried again until the notebook changes.
        var isFinished = false
    }

    /// What was counted, as of the save it was counted at. Owner: this
    /// object. Bound: a few numbers a notebook in the library. Evictor:
    /// `pass()`, for each one it no longer finds.
    @ObservationIgnored private var counts: [NotebookID: Count] = [:]
    /// The notebook whose pages are being read, once one has begun.
    @ObservationIgnored private var turning: NotebookID?
    @ObservationIgnored private var seen: [EditorViewModel.Activity] = []
    @ObservationIgnored private var count = 0

    init(
        reader: LibraryReader, options: ReadingOptions = ReadingOptions(), restingTime: Duration = ReadAhead.restingTime, lookingTime: Duration = ReadAhead.lookingTime,
        conditions: @escaping @MainActor () -> ReadingConditions, editors: @escaping @MainActor () -> [EditorViewModel]
    ) {
        self.reader = reader
        self.options = options
        self.restingTime = restingTime
        self.lookingTime = lookingTime
        self.conditions = conditions
        self.editors = editors
    }

    func start() {
        guard work == nil else { return }
        work = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                guard let time = await self?.pass() else { return }
                try? await Task.sleep(for: time)
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
    }

    /// Everything counted again and read again: the languages changed.
    func startOver() {
        counts = [:]
        isCounted = false
        guard work != nil else { return }
        stop()
        start()
    }

    /// What a page is called where some have not been read.
    nonisolated enum Leaf { case page, board }

    /// That some pages were not looked at, in one line, or nil for none.
    nonisolated static func note(unread: Int, of leaf: Leaf = .page) -> String? {
        guard unread > 0 else { return nil }
        let name = leaf == .page ? "page" : "board"
        return unread == 1 ? "1 \(name) hasn't been read yet" : "\(unread.formatted()) \(name)s haven't been read yet"
    }

    // MARK: A pass over the library

    /// Reads what there is to read, and gives how long to wait for the next.
    private func pass() async -> Duration {
        do {
            try await quiet()
            let places = inOrder(await places())
            for place in places where counts[place.id]?.mark != place.mark || isInFront(place) {
                try await quiet()
                await recount(place)
            }
            let present = Set(places.map(\.id))
            counts = counts.filter { present.contains($0.key) }
            tally()
            isCounted = true
            try await followed(places)
            for place in places {
                guard let known = counts[place.id], known.read < known.pages, !known.isFinished else { continue }
                if isWaitingForCharger(place) { continue }
                try await read(place)
                try await followed([place])
            }
            wait = places.contains { place in counts[place.id].map { $0.read < $0.pages && !$0.isFinished } == true && isWaitingForCharger(place) } ? .charger : nil
        } catch {
            // Told to stop, or to give way: the next pass goes on from here.
            return Task.isCancelled ? .zero : .milliseconds(100)
        }
        return lookingTime
    }

    private func followed(_ places: [LibraryReader.Place]) async throws {
        try await follow?(places, counts.mapValues(\.read)) { try await self.quiet() }
    }

    private var activity: [EditorViewModel.Activity] { editors().map(\.activity) }
    private func isInFront(_ place: LibraryReader.Place) -> Bool { editors().contains { $0.notebookID == place.id } }

    /// Every place there is to read, with those of what is in front, locked or
    /// not, as somebody is in them.
    private func places() async -> [LibraryReader.Place] {
        let fronts = editors().map(\.notebookID)
        var places = await reader.places(for: fronts.first)
        for front in fronts.dropFirst() where !places.contains(where: { $0.id == front }) {
            places += await reader.places(for: front).filter { $0.id == front }
        }
        return places
    }

    private func inOrder(_ places: [LibraryReader.Place]) -> [LibraryReader.Place] {
        places.filter(isInFront) + places.filter { !isInFront($0) }
    }

    func isWaitingForCharger(_ place: LibraryReader.Place) -> Bool {
        options.oldOnlyWhileCharging && !conditions().isCharging && !isInFront(place)
            && place.modified.timeIntervalSinceNow < -Self.recent
    }

    private func recount(_ place: LibraryReader.Place) async {
        guard let found = await reader.count(of: place) else { return }
        let isFinished = counts[place.id].map { $0.isFinished && $0.mark == place.mark && $0.read == found.read } ?? false
        counts[place.id] = Count(mark: place.mark, pages: found.pages, read: found.read, isFinished: isFinished)
    }

    private func tally() {
        let all = counts.values.reduce(into: (pages: 0, read: 0)) { $0 = ($0.pages + $1.pages, $0.read + $1.read) }
        if pages != all.pages { pages = all.pages }
        if readPages != all.read { readPages = all.read }
    }

    /// Reads `place` to its end, dropping the page in hand as soon as the
    /// iPad is wanted for something else.
    private func read(_ place: LibraryReader.Place) async throws {
        turning = nil
        let reading = Task(priority: .utility) { [reader, weak self] in
            await reader.readAhead(in: place) { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.turned(to: place)
            }
        }
        defer { reading.cancel() }
        let watch = Task(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, self.isQuietStill else { return reading.cancel() }
            }
        }
        defer { watch.cancel() }
        _ = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
        await recount(place)
        tally()
        noteRead(place)
        try Task.checkCancellation()
        // Cut short: the pass starts over once it is quiet again.
        guard !reading.isCancelled else { throw CancellationError() }
        counts[place.id]?.isFinished = true
    }

    /// Before each page of `place`: the last one is in.
    private func turned(to place: LibraryReader.Place) async throws {
        try Task.checkCancellation()
        guard isQuietStill else { throw CancellationError() }
        guard var known = counts[place.id] else { return }
        if turning == place.id {
            known.read = min(known.pages, known.read + 1)
            counts[place.id] = known
            tally()
            noteRead(place)
        }
        turning = place.id
    }

    private func noteRead(_ place: LibraryReader.Place) {
        count += 1
        reads[place.id] = count
    }

    // MARK: Giving way

    /// Returns once the iPad may read and the person has left the pages
    /// alone for a while, at once when they have not touched them since the
    /// last time.
    private func quiet() async throws {
        while true {
            try Task.checkCancellation()
            let now = conditions()
            let because: Wait? = now.isLowPower ? .lowPower : now.isHot ? .heat : nil
            if wait != because, wait != .charger || because != nil { wait = because }
            if now.allowsReading {
                let activity = activity
                guard !activity.isEmpty else {
                    seen = []
                    return
                }
                if activity == seen, activity.allSatisfy(\.isSettled) { return }
                try await Task.sleep(for: restingTime)
                let later = self.activity
                seen = later == activity ? later : []
                if later.isEmpty { return }
            } else {
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var isQuietStill: Bool {
        guard conditions().allowsReading else { return false }
        let activity = activity
        return activity.isEmpty || activity == seen && activity.allSatisfy(\.isSettled)
    }
}

/// The iPad's side of reading ahead: its power, its heat and its battery.
@MainActor
final class DeviceConditions {
    /// Told by the workspace, which hears the scenes' phases.
    var isActive = true

    init() { UIDevice.current.isBatteryMonitoringEnabled = true }

    var now: ReadingConditions {
        let process = ProcessInfo.processInfo
        return ReadingConditions(
            // Siri may launch the app with no window, and it says no phase then.
            isActive: isActive && UIApplication.shared.applicationState != .background, isLowPower: process.isLowPowerModeEnabled,
            isHot: process.thermalState == .serious || process.thermalState == .critical,
            isCharging: UIDevice.current.batteryState != .unplugged
        )
    }
}
