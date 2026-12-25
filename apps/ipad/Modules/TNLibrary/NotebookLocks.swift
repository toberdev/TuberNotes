import Foundation
import Observation
import TNModel

/// How long a locked notebook stays open once it is left.
package enum LockAgain: String, Codable, Sendable, CaseIterable {
    case atOnce, fiveMinutes, fifteenMinutes, untilClosed

    /// Nil for as long as the app runs.
    package var wait: Duration? {
        switch self {
        case .atOnce: .zero
        case .fiveMinutes: .seconds(5 * 60)
        case .fifteenMinutes: .seconds(15 * 60)
        case .untilClosed: nil
        }
    }

    /// Whether a notebook stays open longer by it, which is the owner's to
    /// choose.
    package func isLonger(than other: LockAgain) -> Bool {
        guard let wait else { return other.wait != nil }
        return other.wait.map { wait > $0 } ?? false
    }
}

/// The one place that answers whether anything of a notebook may be shown
/// (`Docs/Contract.md`, *Locked notebooks*). What it does not know it does not
/// let show.
///
/// - `mayShow` is for everywhere but the notebook itself: a cover, a search, a
///   list of tasks, a widget, Spotlight, Siri. A locked notebook is never
///   shown there, open or not.
/// - `isOpen` is for the notebook in its own tab: not locked, or opened by the
///   owner and not locked again since.
/// - `mayRead` is for what works from inside a notebook and looks in the others
///   at once, as Find and the assistant do.
///
/// It hides and does not encrypt. Whether it is the owner is found out in the
/// app, which then says `open`; nothing else opens one.
@MainActor @Observable
package final class NotebookLocks {
    package typealias Instant = ContinuousClock.Instant

    /// What the library was last found to say of each notebook. One that is
    /// gone from it keeps its last word: it may still be open.
    private var read: [NotebookID: Bool] = [:]
    private var gone: Set<NotebookID> = []
    /// The locked ones the owner has opened, until they lock again.
    private var opened: Set<NotebookID> = []
    /// What each window has on the screen: the tab in front, or the deck being
    /// gone through.
    private struct Window {
        var notebook: NotebookID?
        /// Whether the window is on the screen, and not left.
        var isHere = true
    }
    private var windows: [UUID: Window] = [:]
    /// The window of whoever has only one.
    package nonisolated static let only = UUID()
    /// The notebooks in front, each in its window, on the screen or not.
    package var inFront: Set<NotebookID> { Set(windows.values.compactMap(\.notebook)) }
    package private(set) var again: LockAgain

    /// One the owner has just opened, on its way to the front.
    @ObservationIgnored private var awaited: NotebookID?
    @ObservationIgnored private var lastUse: [NotebookID: Instant] = [:]
    /// When each was last locked or had its lock taken off here, counted up: a
    /// reading of the library that began before says nothing of it.
    @ObservationIgnored private var changes: [NotebookID: Int] = [:]
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var changeWatchers: [@MainActor (Set<NotebookID>) -> Void] = []
    @ObservationIgnored private var openingWatchers: [@MainActor (Set<NotebookID>) -> Void] = []
    /// One that goes on while the iPad sleeps, and that no one can set back.
    @ObservationIgnored private let now: @MainActor () -> Instant

    package init(again: LockAgain = .fiveMinutes, now: @escaping @MainActor () -> Instant = { ContinuousClock.now }) {
        self.again = again
        self.now = now
    }

    // MARK: The answers

    /// Whether anything of `notebook` but its name may be shown outside it.
    package func mayShow(_ notebook: NotebookID) -> Bool { read[notebook] == false }

    /// The same of an item just listed, which says itself whether it is
    /// locked.
    package func mayShow(_ item: LibraryItem) -> Bool {
        guard item.kind == .notebook else { return true }
        guard !item.isLocked, let notebook = item.notebookID else { return false }
        return read[notebook] != true
    }

    /// Whether `item` is a notebook to be drawn with a lock and no more than
    /// its name. One whose identity can't be read has nothing to draw at all.
    package func hides(_ item: LibraryItem) -> Bool { item.kind == .notebook && item.notebookID != nil && !mayShow(item) }

    /// Whether `notebook` may be seen in its own tab.
    package func isOpen(_ notebook: NotebookID) -> Bool {
        if read[notebook] == false { return true }
        return opened.contains(notebook) && (isHeld(notebook) || !hasRunOut(notebook))
    }

    /// Whether `notebook` may be read for someone who is inside `asker`: any
    /// that may be shown, and that one while it is open.
    package func mayRead(_ notebook: NotebookID, from asker: NotebookID?) -> Bool {
        mayShow(notebook) || (notebook == asker && isOpen(notebook))
    }

    /// The same for what is in front in a window now, or is on its way to it.
    package func mayRead(_ notebook: NotebookID) -> Bool { mayRead(notebook, from: awaited == notebook || inFront.contains(notebook) ? notebook : nil) }

    /// Whether it has a lock, open or not.
    package func isLocked(_ notebook: NotebookID) -> Bool { read[notebook] != false }

    /// Whether any notebook has one.
    package var hasLocked: Bool { read.contains { $0.value && !gone.contains($0.key) } }

    /// Whether the owner has opened one that has not locked again.
    package var hasOpened: Bool { !opened.isEmpty }

    /// Told, after it, which notebooks were locked or had their lock taken off,
    /// here or on another iPad: whoever keeps something of one outside it lets
    /// go of what `mayShow` no longer allows.
    package func onChange(_ work: @escaping @MainActor (Set<NotebookID>) -> Void) { changeWatchers.append(work) }

    /// Told which locked notebooks were opened, or locked again.
    package func onOpening(_ work: @escaping @MainActor (Set<NotebookID>) -> Void) { openingWatchers.append(work) }

    // MARK: What the library says

    /// Taken before the library is read, and given to `learn` with what was
    /// found.
    package var mark: Int { count }

    /// What a reading that began at `mark` found, of every notebook there is
    /// or of some.
    package func learn(_ found: [NotebookID: Bool], isAll: Bool = false, since mark: Int) {
        var next = read.merging(found) { $1 }
        for (notebook, change) in changes where change > mark { next[notebook] = read[notebook] }
        let left = isAll ? Set(read.keys).subtracting(found.keys) : gone.subtracting(found.keys)
        if left != gone { gone = left }
        take(next)
    }

    package func learn(_ items: [LibraryItem], since mark: Int) {
        let found = items.compactMap { item in item.notebookID.map { ($0, item.isLocked) } }
        learn(Dictionary(found) { $0 || $1 }, since: mark)
    }

    /// The person locked it here, or took its lock off. Said again once that
    /// is saved, so a reading begun in between changes nothing.
    package func set(_ notebook: NotebookID, _ isLocked: Bool) {
        count += 1
        changes[notebook] = count
        var next = read
        next[notebook] = isLocked
        take(next)
    }

    private func take(_ next: [NotebookID: Bool]) {
        guard next != read else { return }
        let changed = Set(next.keys).union(read.keys).filter { (next[$0] == true) != (read[$0] == true) }
        // Locked while it is in front, from its own menu or on another iPad:
        // it stays until it is left, or the time runs out.
        for notebook in inFront where changed.contains(notebook) && next[notebook] == true && read[notebook] == false {
            opened.insert(notebook)
            lastUse[notebook] = now()
        }
        read = next
        let kept = opened.filter { next[$0] == true }
        if kept != opened { opened = kept }
        guard !changed.isEmpty else { return }
        for watcher in changeWatchers { watcher(changed) }
    }

    // MARK: Opening and locking again

    /// The owner opened it. It is in front next, and open until then whatever
    /// the time.
    package func open(_ notebook: NotebookID) {
        guard read[notebook] == true else { return }
        awaited = notebook
        lastUse[notebook] = now()
        guard opened.insert(notebook).inserted else { return }
        tell([notebook])
    }

    /// One that was opened never came to the front.
    package func gaveUp(_ notebook: NotebookID) {
        guard awaited == notebook else { return }
        awaited = nil
        settle()
    }

    package func lock(_ notebook: NotebookID) {
        if awaited == notebook { awaited = nil }
        guard opened.remove(notebook) != nil else { return }
        tell([notebook])
    }

    /// `notebook` is on the screen in `window` now, or none is. The one before
    /// is left.
    package func come(to notebook: NotebookID?, in window: UUID = only) {
        let before = windows[window, default: Window()].notebook
        if windows[window] == nil { windows[window] = Window() }
        guard notebook != before else {
            if awaited == notebook { awaited = nil }
            return
        }
        // Before it is in front: one left for too long is locked by now.
        settle()
        if let before { used(before) }
        windows[window, default: Window()].notebook = notebook
        awaited = nil
        if let notebook { used(notebook) }
        settle()
    }

    /// `window` is on the screen, or has left it: it went to the background, with
    /// the app or without it.
    package func windowCame(toFront isHere: Bool, _ window: UUID = only) {
        let held = windows[window, default: Window()]
        guard isHere != held.isHere else { return }
        // What ran out while the window was away is locked before it is in front
        // again; what is left starts from now.
        if isHere { settle() } else if let notebook = held.notebook { used(notebook) }
        windows[window, default: held].isHere = isHere
        if isHere {
            if let notebook = held.notebook { used(notebook) }
            return
        }
        if !isAnyHere { awaited = nil }
        settle()
    }

    /// `window` has closed.
    package func leave(_ window: UUID) {
        come(to: nil, in: window)
        windows[window] = nil
    }

    /// Something was done in `notebook`, in front in its window. Nothing is once
    /// that is left, whatever goes on in it: a recording runs on behind the lock.
    package func used(_ notebook: NotebookID) { if isOnScreen(notebook) { lastUse[notebook] = now() } }

    /// Whether `notebook` is in front with nothing done in it for as long as one
    /// stays open. It is locked by `lock`, when nothing in it is under way.
    package func isDue(_ notebook: NotebookID) -> Bool {
        opened.contains(notebook) && isOnScreen(notebook) && again.wait != .zero && hasRunOut(notebook)
    }

    private func isOnScreen(_ notebook: NotebookID) -> Bool { windows.values.contains { $0.isHere && $0.notebook == notebook } }

    /// Locks what was left for too long.
    package func settle() {
        let out = opened.filter { !isHeld($0) && hasRunOut($0) }
        guard !out.isEmpty else { return }
        opened.subtract(out)
        tell(out)
    }

    package func choose(_ again: LockAgain) {
        guard again != self.again else { return }
        // What had run out does not open again by a longer time.
        settle()
        self.again = again
        settle()
    }

    /// In front of a person, or about to be.
    private func isHeld(_ notebook: NotebookID) -> Bool { (awaited == notebook && isAnyHere) || isOnScreen(notebook) }

    /// Whether the app is on the screen, in any window.
    private var isAnyHere: Bool { windows.isEmpty || windows.values.contains(where: \.isHere) }

    private func hasRunOut(_ notebook: NotebookID) -> Bool {
        guard let wait = again.wait else { return false }
        return lastUse[notebook].map { $0.duration(to: now()) >= wait } ?? true
    }

    #if DEBUG
    /// As if `time` had gone by with nothing done.
    package func pass(_ time: Duration) { lastUse = lastUse.mapValues { $0 - time } }
    #endif

    private func tell(_ changed: Set<NotebookID>) {
        guard !changed.isEmpty else { return }
        for watcher in openingWatchers { watcher(changed) }
    }
}
