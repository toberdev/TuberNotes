import Foundation
import Observation
import TNAssistant
import TNCore
import TNLibrary
import TNModel
import TNSync
import UIKit

extension Keychain.Cloud: CloudSecrets {}
extension Library: DocumentGate {}

/// A place a backup can go.
enum CloudKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The person's other iPads, by way of a TuberNotes account. Not a place
    /// to back up to: nothing is kept there.
    case tuberNotes
    case iCloud, googleDrive, dropbox, oneDrive, webDAV

    var id: Self { self }

    var name: String {
        switch self {
        case .tuberNotes: "TuberNotes"
        case .iCloud: "iCloud Drive"
        case .googleDrive: "Google Drive"
        case .dropbox: "Dropbox"
        case .oneDrive: "OneDrive"
        case .webDAV: "WebDAV"
        }
    }
}

/// What is connected, as `tn.cloud` keeps it. No sign-in, password or key is
/// here: those are the keychain's.
struct CloudRecord: Codable, Equatable, Sendable {
    struct Connection: Codable, Equatable, Sendable {
        let kind: CloudKind
        /// Changes come in from the folder too. One folder at most, and the
        /// person's iPads beside it.
        var syncs = false
        var copiesPDFs = false
        /// The folder picked for iCloud Drive.
        var bookmark: Data?
        var finished: Date?
    }

    var connections: [Connection] = []
    var usesCellular = false
    /// What this iPad is called in a list of backups. iPadOS tells an app
    /// only "iPad", so the person can say which.
    var deviceName = "iPad"
}

/// The app's one owner of its cloud connections and every run to them: after
/// a notebook closes, as the app is left, and, for the one that syncs, as
/// the app comes forward and once a minute while it is in front.
///
/// One thing at a time: a run, a restore and a change of passphrase each
/// wait for the one before.
@MainActor @Observable
final class CloudSync {
    enum Activity: Equatable {
        case running(done: Int, of: Int)
        case restoring
    }

    private(set) var record: CloudRecord
    private(set) var activity: [CloudKind: Activity] = [:]
    private(set) var faults: [CloudKind: CloudFault] = [:]
    /// Open notebooks another iPad has changed.
    var waiting: Set<NotebookID> { waitingBy.values.reduce(into: []) { $0.formUnion($1) } }
    private var waitingBy: [CloudKind: Set<NotebookID>] = [:]
    /// Notebooks the last run could not fetch whole.
    private(set) var incomplete: [CloudKind: Int] = [:]
    /// The TuberNotes account, and the iPads on it.
    let account: AccountDesk
    private(set) var isEncrypted: Set<CloudKind> = []

    @ObservationIgnored weak var app: AppDesk?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let store = PreferenceDefaults<CloudRecord>(key: "tn.cloud", .standard)
    @ObservationIgnored private let secrets = Keychain.Cloud()
    @ObservationIgnored private var engines: [CloudKind: CloudEngine] = [:]
    @ObservationIgnored private var asked: Set<CloudKind> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var minutes: Task<Void, Never>?
    /// Faults the banner has said, so a backup that fails all day says so
    /// once.
    @ObservationIgnored private var told: Set<CloudKind> = []
    /// `-TNCloudFolder <path>`, and a test's library: nothing is kept.
    @ObservationIgnored private let isShot: Bool
    @ObservationIgnored private let shotFolder: URL?

    init(library: Library, isTest: Bool) {
        self.library = library
        account = AccountDesk(library: library, isTest: isTest)
        shotFolder = LaunchHooks.value(after: "-TNCloudFolder").map { URL(fileURLWithPath: $0, isDirectory: true) }
        isShot = isTest || shotFolder != nil
        record = isShot ? CloudRecord() : store.load() ?? CloudRecord()
        if shotFolder != nil {
            record.connections = [CloudRecord.Connection(kind: .iCloud, syncs: true, finished: nil)]
            record.deviceName = LaunchHooks.value(after: "-TNDeviceName") ?? record.deviceName
        }
        account.cloud = self
        for connection in record.connections { isEncrypted.formUnion(hasKey(connection.kind) ? [connection.kind] : []) }
        guard !isTest else { return }
        Task { [secrets] in await DeviceMark.make(in: library.store.space, secrets) }
    }

    private func change(_ edit: (inout CloudRecord) -> Void) {
        var next = record
        edit(&next)
        guard next != record else { return }
        record = next
        if !isShot { store.save(next) }
    }

    // MARK: What is connected

    func connection(_ kind: CloudKind) -> CloudRecord.Connection? { record.connections.first { $0.kind == kind } }
    func isConnected(_ kind: CloudKind) -> Bool { connection(kind) != nil }

    /// Whether this build has what the service knows the app by.
    func isAvailable(_ kind: CloudKind) -> Bool {
        switch kind {
        case .tuberNotes: account.signUpPage != nil
        case .iCloud, .webDAV: true
        case .googleDrive, .dropbox, .oneDrive: signIn(kind) != nil
        }
    }

    private func signIn(_ kind: CloudKind) -> CloudSignIn? {
        func configured(_ key: String) -> String? {
            (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap { $0.isEmpty ? nil : $0 }
        }
        switch kind {
        case .googleDrive: return configured("TNGoogleClientID").map(CloudSignIn.googleDrive(clientID:))
        case .dropbox: return configured("TNDropboxAppKey").map(CloudSignIn.dropbox(appKey:))
        case .oneDrive:
            guard let app = Bundle.main.bundleIdentifier else { return nil }
            return configured("TNMicrosoftClientID").map { .oneDrive(clientID: $0, redirect: "msauth.\(app)://auth") }
        case .tuberNotes, .iCloud, .webDAV: return nil
        }
    }

    private func account(_ kind: CloudKind) -> CloudAccount? {
        signIn(kind).map { CloudAccount($0, secrets: secrets, service: kind.rawValue, transport: transport) }
    }

    var transport: any CloudTransport { URLSessionCloudTransport(allowsCellular: record.usesCellular) }
    private func loginName(_ kind: CloudKind) -> String { "\(kind.rawValue).login" }
    private func hasKey(_ kind: CloudKind) -> Bool { secrets.secret(named: "\(kind.rawValue).key") != nil }

    /// Opens the service's sign-in page.
    func connect(_ kind: CloudKind) async {
        guard let signIn = signIn(kind), let account = account(kind) else { return }
        faults[kind] = nil
        let attempt = signIn.attempt()
        guard let callback = await CloudSignInPage().open(attempt.page, scheme: signIn.callbackScheme) else { return }
        do {
            try await account.finish(attempt, callback)
            await connected(CloudRecord.Connection(kind: kind))
        } catch { fail(kind, error) }
    }

    func connect(folder: URL) async {
        do {
            await connected(CloudRecord.Connection(kind: .iCloud, bookmark: try FolderStorage.bookmark(folder)))
        } catch { faults[.iCloud] = .signedOut }
    }

    /// Answers false when the server did not take the login.
    func connect(_ login: WebDAVStorage.Login) async -> Bool {
        do {
            _ = try await WebDAVStorage(login, transport: transport).list("Devices")
            try secrets.save(try JSONEncoder().encode(login), named: loginName(.webDAV))
        } catch {
            fail(.webDAV, error)
            return false
        }
        await connected(CloudRecord.Connection(kind: .webDAV))
        return true
    }

    /// Signed in again, a service keeps how it was set up.
    func connected(_ new: CloudRecord.Connection) async {
        forgetEngine(new.kind)
        faults[new.kind] = nil
        told.remove(new.kind)
        change { record in
            if let at = record.connections.firstIndex(where: { $0.kind == new.kind }) {
                record.connections[at].bookmark = new.bookmark
            } else { record.connections.append(new) }
        }
        ask([new.kind])
        keepTime()
    }

    /// Stops here. What is in the folder stays there.
    func disconnect(_ kind: CloudKind) async {
        await settle()
        if let account = account(kind) { await account.signOut() }
        if kind == .tuberNotes { await account.signOut() }
        for name in [loginName(kind), "\(kind.rawValue).key", "\(kind.rawValue).locked"] { secrets.remove(named: name) }
        forgetEngine(kind)
        faults[kind] = nil
        waitingBy[kind] = nil
        incomplete[kind] = nil
        isEncrypted.remove(kind)
        change { $0.connections.removeAll { $0.kind == kind } }
        keepTime()
    }

    private func forgetEngine(_ kind: CloudKind) {
        engines[kind] = nil
        if kind == .tuberNotes { account.letGo() }
    }

    private func forgetEngines() { for kind in Array(engines.keys) { forgetEngine(kind) } }

    // MARK: Choices

    func setSyncs(_ syncs: Bool, _ kind: CloudKind) {
        change { record in
            for at in record.connections.indices {
                if record.connections[at].kind == kind { record.connections[at].syncs = syncs } else if syncs, record.connections[at].kind != .tuberNotes {
                    record.connections[at].syncs = false
                }
            }
        }
        waitingBy = waitingBy.filter { $0.key == .tuberNotes }
        ask([kind])
        keepTime()
    }

    func setCopiesPDFs(_ copies: Bool, _ kind: CloudKind) {
        change { record in
            for at in record.connections.indices where record.connections[at].kind == kind { record.connections[at].copiesPDFs = copies }
        }
        if copies { ask([kind]) }
    }

    func setUsesCellular(_ uses: Bool) {
        change { $0.usesCellular = uses }
        forgetEngines()
    }

    func setDeviceName(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        change { $0.deviceName = name }
        forgetEngines()
    }

    // MARK: Runs

    private func engine(_ kind: CloudKind) async throws -> CloudEngine {
        if let engine = engines[kind] { return engine }
        guard let connection = connection(kind) else { throw CloudFault.signedOut }
        let storage: any CloudStorage
        switch kind {
        case .tuberNotes: storage = try await account.storage()
        case .googleDrive, .dropbox, .oneDrive:
            guard let account = account(kind), account.isSignedIn else { throw CloudFault.signedOut }
            storage = switch kind {
            case .googleDrive: GoogleDriveStorage(account: account)
            case .dropbox: DropboxStorage(account: account)
            default: OneDriveStorage(account: account)
            }
        case .webDAV:
            guard let held = secrets.secret(named: loginName(kind)), let login = try? JSONDecoder().decode(WebDAVStorage.Login.self, from: held)
            else { throw CloudFault.signedOut }
            storage = WebDAVStorage(login, transport: transport)
        case .iCloud:
            if let shotFolder { storage = FolderStorage(folder: shotFolder) } else {
                guard let bookmark = connection.bookmark, let found = FolderStorage.resolve(bookmark) else { throw CloudFault.signedOut }
                if let renewed = found.renewed {
                    change { record in
                        for at in record.connections.indices where record.connections[at].kind == kind { record.connections[at].bookmark = renewed }
                    }
                }
                storage = FolderStorage(folder: found.folder)
            }
        }
        let engine = CloudEngine(
            library: library.store, storage: storage, secrets: secrets, gate: library, settings: CarriedSettings(app: app),
            service: kind.rawValue, deviceName: record.deviceName, progress: { [weak self] done, total in
                Task { @MainActor in
                    guard let self, case .running? = self.activity[kind] else { return }
                    self.activity[kind] = .running(done: done, of: total)
                }
            }
        )
        engines[kind] = engine
        return engine
    }

    /// Runs `kinds` when what is under way is done, each once however often
    /// it is asked for meanwhile.
    private func ask(_ kinds: [CloudKind]) {
        asked.formUnion(kinds)
        guard worker == nil, !asked.isEmpty else { return }
        worker = Task {
            while !Task.isCancelled, let kind = asked.sorted(by: { $0.rawValue < $1.rawValue }).first {
                asked.remove(kind)
                await run(kind)
            }
            worker = nil
        }
    }

    private func settle() async { while let worker { await worker.value } }

    private func run(_ kind: CloudKind) async {
        guard let connection = connection(kind) else { return }
        activity[kind] = .running(done: 0, of: 0)
        defer { activity[kind] = nil }
        do {
            let engine = try await engine(kind)
            let keptOut = connection.finished == nil ? app?.askPreferences.record.keptOut : nil
            let report = try await engine.run(syncs: connection.syncs)
            stayOut(keptOut)
            if report.libraryChanged { await app?.libraryMerged() }
            if connection.syncs {
                waitingBy[kind] = report.waiting
                incomplete[kind] = max(report.incomplete.count, report.isShort ? 1 : 0)
            }
            if kind == .tuberNotes { try await account.post() }
            if connection.copiesPDFs { try await engine.writeCopies { [library] in await library.pdf(of: $0) } }
            finished(kind)
        } catch { fail(kind, error) }
    }

    /// Two libraries became one, and one set of settings won: a notebook
    /// either of them kept from the assistant is still kept from it.
    private func stayOut(_ notebooks: Set<NotebookID>?) {
        for notebook in notebooks ?? [] { app?.askPreferences.keepOut(notebook, true) }
    }

    private func finished(_ kind: CloudKind) {
        faults[kind] = nil
        told.remove(kind)
        change { record in
            for at in record.connections.indices where record.connections[at].kind == kind { record.connections[at].finished = Date() }
        }
    }

    private func fail(_ kind: CloudKind, _ error: any Error) {
        // Stopped as the app was put away: the next run goes on from there.
        guard !(error is CancellationError) else { return }
        let fault = error as? CloudFault ?? .refused("\(error)")
        TNLog.event(.cloud, "\(kind.rawValue): \(fault)")
        faults[kind] = fault
        // What only the person can put right is said once where they are;
        // the rest is in Settings and is tried again.
        guard CloudWords.needsPerson(fault), isConnected(kind), told.insert(kind).inserted, app?.front?.isSettingsShown == false else { return }
        app?.say("\(kind.name) \(kind == .tuberNotes ? "sync" : "backup") has stopped. \(CloudWords.away(fault, kind))")
    }

    /// Something that is not a run, on its own.
    private func perform<T: Sendable>(_ kind: CloudKind, _ work: @escaping @Sendable (CloudEngine) async throws -> T) async throws -> T {
        await settle()
        let engine = try await engine(kind)
        let task = Task { try await work(engine) }
        worker = Task {
            _ = try? await task.value
            worker = nil
            ask([])
        }
        return try await task.value
    }

    // MARK: When

    private var all: [CloudKind] { record.connections.map(\.kind) }
    private var syncing: [CloudKind] { record.connections.filter(\.syncs).map(\.kind) }

    func notebookClosed() { ask(all) }

    func cameForward() {
        account.cameForward()
        ask(syncing)
        keepTime()
    }

    func runNow(_ kind: CloudKind) { ask([kind]) }

    func syncNow() async {
        ask(syncing)
        await settle()
    }

    private func keepTime() {
        minutes?.cancel()
        minutes = nil
        guard !syncing.isEmpty else { return }
        minutes = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self else { return }
                self.ask(self.syncing)
            }
        }
    }

    /// The app was left, its notebooks saved: a last run in the time the
    /// system gives. One cut short goes on next time.
    func wentBack() {
        minutes?.cancel()
        minutes = nil
        guard !all.isEmpty else { return }
        var lease = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard lease != .invalid else { return }
            UIApplication.shared.endBackgroundTask(lease)
            lease = .invalid
        }
        lease = UIApplication.shared.beginBackgroundTask(withName: "TuberNotes backup") { [weak self] in
            MainActor.assumeIsolated {
                self?.asked = []
                self?.worker?.cancel()
                end()
            }
        }
        ask(all)
        Task {
            await settle()
            // Back already: the others are still to find it.
            if app?.phase != .active { await account.wentBack() }
            end()
        }
    }

    // MARK: Backups

    func backups(_ kind: CloudKind) async -> [CloudBackup] {
        do { return try await perform(kind) { try await $0.backups() } } catch {
            fail(kind, error)
            return []
        }
    }

    func restore(_ backup: CloudBackup, from kind: CloudKind) async -> Bool {
        activity[kind] = .restoring
        defer { activity[kind] = nil }
        do {
            let keptOut = app?.askPreferences.record.keptOut
            let restored = try await perform(kind) { try await $0.restore(backup.id) }
            stayOut(keptOut)
            await CarriedSettings(app: app).take(restored.ownSettings)
            await app?.libraryMerged()
            incomplete[kind] = restored.report.incomplete.count
            return true
        } catch {
            fail(kind, error)
            return false
        }
    }

    func restore(_ deleted: CloudBackup.Deleted, from kind: CloudKind) async {
        activity[kind] = .restoring
        defer { activity[kind] = nil }
        do {
            _ = try await perform(kind) { try await $0.restore(deleted: deleted.id) }
            await app?.libraryMerged()
        } catch { fail(kind, error) }
    }

    func remove(_ backup: CloudBackup, from kind: CloudKind) async {
        do { try await perform(kind) { try await $0.removeBackup(backup.id) } } catch { fail(kind, error) }
    }

    // MARK: Encryption

    /// Answers the recovery key, to show once.
    func encrypt(_ kind: CloudKind, passphrase: String) async throws -> RecoveryKey {
        let recovery = try await perform(kind) { try await $0.encrypt(passphrase: passphrase) }
        isEncrypted.insert(kind)
        ask([kind])
        return recovery
    }

    /// Opens an encrypted folder with what was typed, a passphrase or a
    /// recovery key.
    func unlock(_ kind: CloudKind, typed: String) async throws {
        do { try await perform(kind) { try await $0.unlock(passphrase: typed) } } catch CloudFault.wrongPassphrase {
            guard let recovery = RecoveryKey(typed) else { throw CloudFault.wrongPassphrase }
            try await perform(kind) { try await $0.unlock(recovery: recovery) }
        }
        isEncrypted.insert(kind)
        faults[kind] = nil
        ask([kind])
    }

    func changePassphrase(_ kind: CloudKind, to passphrase: String) async throws {
        try await perform(kind) { try await $0.changePassphrase(to: passphrase) }
    }

    func stopEncrypting(_ kind: CloudKind) async {
        do {
            try await perform(kind) { try await $0.stopEncrypting() }
            isEncrypted.remove(kind)
            ask([kind])
        } catch { fail(kind, error) }
    }

    /// Another iPad turned encryption off: this one goes along, or turns it
    /// on again.
    func answerTurnedOff(_ kind: CloudKind, encrypt: Bool) async {
        do {
            if encrypt { try await perform(kind) { try await $0.restoreEncryption() } } else {
                try await perform(kind) { try await $0.acceptNoEncryption() }
                isEncrypted.remove(kind)
            }
            faults[kind] = nil
            ask([kind])
        } catch { fail(kind, error) }
    }
}

/// What a fault is to the person: what went wrong, then what to do.
enum CloudWords {
    static func needsPerson(_ fault: CloudFault?) -> Bool {
        switch fault {
        case nil: false
        case .signedOut, .full, .newerApp, .locked, .encryptionTurnedOff, .unapproved: true
        case .offline, .missing, .refused, .wrongPassphrase, .damaged, .keychain: false
        }
    }

    /// Said where the person is not on the service's page.
    static func away(_ fault: CloudFault, _ kind: CloudKind) -> String {
        switch fault {
        case .signedOut, .locked, .encryptionTurnedOff, .unapproved: "Open Backup & sync in Settings."
        default: Self.fault(fault, kind)
        }
    }

    static func fault(_ fault: CloudFault, _ kind: CloudKind) -> String {
        switch fault {
        case .offline where kind == .tuberNotes: "The sync server can't be reached. It'll be tried again."
        case .offline: "\(kind.name) can't be reached. It'll be tried again."
        case .signedOut:
            switch kind {
            case .iCloud: "The folder can't be opened. Choose it again."
            case .webDAV: "The server didn't accept the name and password. Enter them again."
            case .tuberNotes: "This iPad was signed out. Sign in again."
            default: "\(kind.name) needs you to sign in again."
            }
        case .full: "\(kind.name) is full. Free up some space there."
        case .newerApp: "Another iPad uses a newer TuberNotes. Update this one."
        case .locked: "The backup is encrypted. Enter its passphrase."
        case .wrongPassphrase: "That passphrase doesn't open this backup."
        case .encryptionTurnedOff: "Encryption was turned off on another iPad. Choose what to do."
        case .damaged where kind == .tuberNotes, .missing where kind == .tuberNotes, .refused where kind == .tuberNotes:
            "Something went wrong while syncing. It'll be tried again."
        case .damaged, .missing: "A file in the backup is missing or damaged."
        case .refused: "\(kind.name) didn't accept the backup. It'll be tried again."
        case .keychain: "Unlock the iPad and try again."
        case .unapproved: "Choose an iPad that already syncs."
        }
    }
}
