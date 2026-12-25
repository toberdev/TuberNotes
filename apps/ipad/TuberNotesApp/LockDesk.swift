import Foundation
import Observation
import TNEditor
import TNLibrary
import TNModel

/// How long a locked notebook stays open, as `tn.lock` keeps it for this iPad.
struct LockRecord: Codable, Equatable {
    var again = LockAgain.fiveMinutes
}

/// What the owner is asked to agree to.
struct LockRequest: Identifiable, Equatable {
    enum What: Equatable {
        /// To put a lock on, which asks nobody who they are.
        case lock
        case open, takeOff
        /// To delete it for good, or this many of them.
        case delete(Int)
        /// To put this many of them in a file that opens without a lock.
        case export(Int)
        case stayOpen
    }

    let id = UUID()
    let what: What
    /// What the notebook is called, where it is about one.
    var name = ""
}

/// The app's side of the locks (`Docs/Contract.md`, *Locked notebooks*): who
/// is asked and when, the window that asks again, and when what was opened
/// locks again. What may be shown is `NotebookLocks`' to say.
///
/// One question is asked at a time. The system's own comes first, and the
/// app's window only when that was put away or failed, so nobody is asked
/// twice.
@MainActor @Observable
final class LockDesk {
    enum Answer { case yes, without, no }

    struct Window: Identifiable, Equatable {
        let request: LockRequest
        /// Why the system's question did not do, and nil before it is asked.
        var fault: OwnerAnswer?
        var id: UUID { request.id }
    }

    let locks: NotebookLocks

    /// The app's own window, while it is up, and whose it is over.
    private(set) var window: Window?
    @ObservationIgnored private weak var asker: Workspace?
    /// The system's question is up. The page under it is no secret from who is
    /// being asked, so nothing is drawn over it.
    private(set) var isAsking = false
    /// Why the notebook in front could not be opened, for its cover to say.
    private(set) var refused: (notebook: NotebookID, fault: OwnerAnswer)?
    /// How the owner is known, as it was when they were last asked for.
    private(set) var kind: OwnerKind = .passcode
    /// What *Lock again after* is set to in a window. It counts once the
    /// window has its answer.
    var draft = LockAgain.fiveMinutes

    @ObservationIgnored weak var app: AppDesk?
    @ObservationIgnored private var owner: any OwnerCheck
    @ObservationIgnored private let store = PreferenceDefaults<LockRecord>(key: "tn.lock", .standard)
    @ObservationIgnored private var isBusy = false
    @ObservationIgnored private var waiting: CheckedContinuation<Answer, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var seen: [NotebookID: Work] = [:]

    /// How often a notebook in front is looked at for something done in it.
    private static let beat: Duration = .seconds(15)

    init(locks: NotebookLocks, owner: any OwnerCheck) {
        self.locks = locks
        self.owner = owner
        locks.choose((store.load() ?? LockRecord()).again)
        draft = locks.again
    }

    // MARK: Asking

    /// The app's own window as `asker` shows it: over the one it was asked in.
    ///
    /// `window` is read before whose it is: that is not observed, and a view that
    /// had read nothing would not be drawn again when one comes.
    func window(in asker: Workspace) -> Window? {
        guard let window, asker === self.asker else { return nil }
        return window
    }

    /// Whether the owner agrees, asked by the system and, when that did not
    /// do, by the window, over `asker`, or else the window in front.
    func ask(_ what: LockRequest.What, named name: String = "", in asker: Workspace? = nil) async -> Answer {
        guard await begin(in: asker) else { return .no }
        defer { isBusy = false }
        let request = LockRequest(what: what, name: name)
        var fault = OwnerAnswer.noPasscode
        if kind != .none {
            fault = await put(request, by: .any)
            if fault == .owner { return .yes }
        }
        return await show(request, fault)
    }

    /// One question at a time. One left up over another window is put away for
    /// this, which is where the person is now.
    private func begin(in asker: Workspace?) async -> Bool {
        let asker = asker ?? app?.front
        if isBusy, window != nil, !isAsking, self.asker !== asker {
            finish(.no)
            for _ in 0..<100 where isBusy { await Task.yield() }
        }
        guard !isBusy else { return false }
        isBusy = true
        self.asker = asker
        kind = owner.kind
        draft = locks.again
        return true
    }

    private func show(_ request: LockRequest, _ fault: OwnerAnswer?) async -> Answer {
        // It was asked for from a menu or a dialog, as often as not.
        for _ in 0..<40 where asker?.isClearing == true { try? await Task.sleep(for: .milliseconds(25)) }
        let answer = await withCheckedContinuation { answer in
            waiting = answer
            window = Window(request: request, fault: fault)
        }
        if answer == .yes { keep(draft) }
        return answer
    }

    private func put(_ request: LockRequest, by way: OwnerWay) async -> OwnerAnswer {
        isAsking = true
        defer { isAsking = false }
        return await owner.ask(LockWords.reason(for: request), by: way)
    }

    /// The window's button: asks again, or puts the lock on.
    func answer(by way: OwnerWay) {
        guard let window, !isAsking else { return }
        // A lock is anyone's to put on. How long the ones there are stay open
        // is not.
        if window.request.what == .lock, !(draft.isLonger(than: locks.again) && locks.hasLocked) { return finish(.yes) }
        Task {
            let answer = await put(window.request, by: way)
            guard self.window?.id == window.id else { return }
            if answer == .owner { finish(.yes) } else { self.window?.fault = answer }
        }
    }

    func finish(_ answer: Answer) {
        guard let waiting else { return }
        self.waiting = nil
        window = nil
        waiting.resume(returning: answer)
    }

    // MARK: A notebook

    /// Whether `notebook` can be shown in its tab, its owner asked if it takes
    /// one. Whoever is let in is in front of it next.
    func letIn(to notebook: NotebookID, named name: String, in window: Workspace? = nil) async -> Bool {
        if locks.isOpen(notebook) { return true }
        guard !isOnScreen(in: window) else { return false }
        guard await ask(.open, named: name, in: window) == .yes else { return false }
        refused = nil
        locks.open(notebook)
        return true
    }

    /// The cover over the notebook in front in `window`: asked as it is come to,
    /// and from its buttons. What went wrong is said on the cover, which is the
    /// window there.
    func openFront(in window: Workspace? = nil, by way: OwnerWay = .any) async {
        guard let window = window ?? app?.front, let front = window.lockedInFront, !isOnScreen(in: window), await begin(in: window) else { return }
        defer { isBusy = false }
        var fault = OwnerAnswer.noPasscode
        if kind != .none { fault = await put(LockRequest(what: .open, name: front.name), by: way) }
        guard fault == .owner else {
            refused = (front.id, fault)
            return
        }
        refused = nil
        guard window.lockedInFront?.id == front.id else { return }
        locks.open(front.id)
        // It is there already, and not on its way.
        locks.gaveUp(front.id)
    }

    /// While the other screen has everything this one has, nobody is asked and
    /// nothing with a lock is shown.
    private func isOnScreen(in window: Workspace?) -> Bool {
        guard let app, app.present.keepsLockedShut else { return false }
        (window ?? app.front)?.banner = LockWords.onScreen
        return true
    }

    func turnOn(_ notebook: NotebookID, named name: String, in asker: Workspace? = nil) async {
        guard await begin(in: asker) else { return }
        let answer = await show(LockRequest(what: .lock, name: name), kind == .none ? .noPasscode : nil)
        isBusy = false
        guard answer == .yes else { return }
        await set(notebook, true, in: asker)
    }

    func takeOff(_ notebook: NotebookID, named name: String, in asker: Workspace? = nil) async {
        guard await ask(.takeOff, named: name, in: asker) == .yes else { return }
        await set(notebook, false, in: asker)
    }

    private func set(_ notebook: NotebookID, _ isLocked: Bool, in window: Workspace?) async {
        guard let app else { return }
        do { try await app.library.setLocked(notebook, isLocked) } catch {
            (window ?? app.front)?.banner = error.description
        }
        for window in app.windows { await window.browser.reload() }
        app.cloud.notebookClosed()
    }

    /// Locks it here and now, what is on its pages saved first.
    func lockNow(_ notebook: NotebookID) async {
        await putAway(notebook)
        locks.lock(notebook)
    }

    // MARK: How long

    /// The choice in Settings. A longer time is the owner's to choose, once
    /// there is something it would keep open.
    func choose(_ again: LockAgain) async {
        guard again != locks.again else { return }
        if again.isLonger(than: locks.again), locks.hasLocked, await ask(.stayOpen) != .yes { return }
        keep(again)
    }

    private func keep(_ again: LockAgain) {
        guard again != locks.again else { return }
        locks.choose(again)
        store.save(LockRecord(again: again))
    }

    /// What moves when something is done in the notebook in front.
    private struct Work: Equatable {
        let notebook: NotebookID
        let page: EditorViewModel.Activity?
        let part: PageRect?
        let sitting: CardDesk.Sitting?
    }

    /// Looks at the notebooks in front as long as one is open, and at nothing
    /// otherwise.
    func watch() {
        guard watching == nil, locks.hasOpened else { return }
        watching = Task { [weak self] in
            while let self, locks.hasOpened, !Task.isCancelled {
                try? await Task.sleep(for: Self.beat)
                await look()
            }
            self?.watching = nil
        }
    }

    /// One look: what was left for too long locks, and so does one in front,
    /// in whichever window, once nothing has been done in it for as long. A
    /// stroke, a page turning, a recording, an answer or an export on its way
    /// holds it open.
    func look() async {
        locks.settle()
        let fronts = locks.inFront
        seen = seen.filter { fronts.contains($0.key) }
        for front in fronts { await look(at: front) }
    }

    private func look(at front: NotebookID) async {
        guard let app else { return }
        let editor = app.editor(of: front), sitting = app.cards.sitting
        let work = Work(notebook: front, page: editor?.activity, part: editor?.partShown, sitting: sitting?.deck == front ? sitting : nil)
        if work != seen[front] || editor?.isUnderHand == true || app.isAtWork(in: front) {
            seen[front] = work
            return locks.used(front)
        }
        guard locks.isDue(front) else { return }
        await putAway(front)
        // Something may have begun while it was being saved.
        guard locks.isDue(front), editor?.isUnderHand != true else { return }
        locks.lock(front)
    }

    /// Everything done in an open notebook is saved, words still being typed
    /// among it. One that can't be is still held by its notebook, which goes
    /// on trying behind the cover.
    private func putAway(_ notebook: NotebookID) async {
        guard let editor = app?.editor(of: notebook) else { return }
        editor.commitTextEditing()
        await editor.flush()
    }

    // MARK: Coming and going

    /// A notebook's tab came to the front in `window`, or none did.
    func came(to notebook: NotebookID?, in window: Workspace) {
        locks.come(to: notebook, in: window.id)
        if let refused, !locks.inFront.contains(refused.notebook) { self.refused = nil }
        guard notebook != nil, window.phase != .background, window.lockedInFront?.id == notebook else { return }
        Task { await openFront(in: window) }
    }

    /// `window` is on the screen again, or in the background. Coming back to a
    /// notebook that locked meanwhile asks at once, as opening it does.
    func windowCame(toFront isInFront: Bool, _ window: Workspace) {
        locks.windowCame(toFront: isInFront, window.id)
        guard isInFront else { return }
        kind = owner.kind
        guard window.lockedInFront != nil else { return }
        Task { await openFront(in: window) }
    }

    /// `window` has gone, and a question over it with it.
    func closed(_ window: Workspace) {
        if asker === window { finish(.no) }
        locks.leave(window.id)
    }

    #if DEBUG
    func use(_ owner: any OwnerCheck) {
        self.owner = owner
        kind = owner.kind
    }
    #endif
}
