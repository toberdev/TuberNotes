import CryptoKit
import Foundation
import TNCore
import TNFormat
import TNLibrary
import TNModel

/// Lets a change into a document only while nothing has it open. An open
/// notebook saves what it holds, so a stroke that came in under it would be
/// taken for one it had erased.
package protocol DocumentGate: Sendable {
    /// `work` with the document held shut, or `nil` when it is open.
    func whileClosed<T: Sendable>(_ document: NotebookID, _ work: @Sendable () async throws -> T) async throws -> T?
}

/// The settings a backup carries, as the app keeps them: a key and its JSON.
package protocol CloudSettings: Sendable {
    /// Those every iPad in a sync shares. One that is still what `last`
    /// says comes back in those very bytes, since one value can be written
    /// more than one way.
    func shared(as last: [String: Data]) async -> [String: Data]
    /// Those that stay this iPad's own.
    func own(as last: [String: Data]) async -> [String: Data]
    /// Takes what came in. Answers the keys it could read: one from a later
    /// TuberNotes is left for when this one is.
    func take(_ values: [String: Data]) async -> Set<String>
}

/// What a run did, for the person and for the library's lists.
package struct CloudReport: Sendable, Equatable {
    /// Something came in that the library shows.
    package var libraryChanged = false
    /// Documents with changes to take once they are closed.
    package var waiting: Set<NotebookID> = []
    /// Documents that could not be fetched whole, tried again next time.
    package var incomplete: Set<NotebookID> = []
    /// The library's own list could not be, so what it names may be missing.
    package var isShort = false
    package init() {}
}

/// An iPad's backup in the folder, for the person to choose from.
package struct CloudBackup: Sendable, Equatable, Identifiable {
    package struct Deleted: Sendable, Equatable, Identifiable {
        package let id: NotebookID
        package let name: String
        package let until: Date
    }

    package let id: UUID
    package let name: String
    package let updated: Date
    package let syncs: Bool
    package let isThisDevice: Bool
    /// Left readable in an encrypted folder, by an iPad that has not been
    /// given the passphrase. It can be deleted and not restored: a file in
    /// the clear there could be anyone's.
    package let isInClear: Bool
    package let documents: Int
    package let deleted: [Deleted]
}

/// One library and one cloud folder: what goes up, what comes down, and how
/// they are kept from undoing each other (`Docs/Cloud.md`).
///
/// It asks nothing of the folder but whole files. Each iPad writes files of
/// its own, a file is there before anything names it, and a change that came
/// twice, late or out of order is a change already held.
package actor CloudEngine {
    let library: LibraryStore
    let storage: any CloudStorage
    /// `storage`, when it is the person's other iPads and not a folder.
    private let link: LinkStorage?
    private let secrets: any CloudSecrets
    private let gate: any DocumentGate
    private let settings: any CloudSettings
    /// What this folder's notes and keys are kept under.
    let service: String
    private let deviceName: String
    private let now: @Sendable () -> Date
    private let progress: @Sendable (Int, Int) -> Void

    /// Heads as last read, by the service's tag for them.
    private var read: [UUID: (tag: String, sealed: Bool, head: DeviceHead)] = [:]

    private var store: SpaceStore { library.space }

    /// About how much goes in one pack, and how many small packs become one.
    static let packBytes = 4 * 1024 * 1024
    static let repackAt = 32
    /// How long a document deleted for good can be brought back.
    package static let keptFor: TimeInterval = 30 * 24 * 60 * 60
    /// How much goes up before the head says so, so that a first backup cut
    /// short goes on from there.
    private static let checkpointBytes = 32 * 1024 * 1024

    package init(
        library: LibraryStore, storage: any CloudStorage, secrets: any CloudSecrets, gate: any DocumentGate,
        settings: any CloudSettings, service: String, deviceName: String,
        now: @escaping @Sendable () -> Date = { Date() }, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }
    ) {
        self.library = library
        self.storage = storage
        link = storage as? LinkStorage
        self.secrets = secrets
        self.gate = gate
        self.settings = settings
        self.service = service
        self.deviceName = deviceName
        self.now = now
        self.progress = progress
    }

    // MARK: Encryption

    private var keyName: String { "\(service).key" }
    private var key: CloudKey? { secrets.secret(named: keyName).flatMap(CloudKey.init(stored:)) }
    /// The folder's locked key as this iPad knows it, to put back if the
    /// folder is emptied.
    private var lockedNote: String { "\(service).locked" }

    /// Set while this iPad's own files here are still in the clear, by its
    /// own doing. Without it a file in the clear is anyone's.
    private var convertingNote: String { "\(service).converting" }

    /// Whether this iPad encrypts what it puts here.
    package var isEncrypted: Bool { key != nil }

    /// Whether the folder asks for a passphrase this iPad has not given.
    package func isLocked() async throws -> Bool {
        do { _ = try await openFolder() } catch CloudFault.locked { return true }
        return false
    }

    /// Encrypts the folder from here on. Answers the recovery key, which is
    /// kept nowhere. What is there already is replaced by the next run.
    package func encrypt(passphrase: String, rounds: Int = LockedKey.rounds) async throws -> RecoveryKey {
        if try await about()?.key != nil { throw CloudFault.locked }
        let key = CloudKey()
        let (locked, recovery) = try LockedKey.lock(key, passphrase: passphrase, rounds: rounds)
        try keep(key, locked)
        try await store.setCloudNote(convertingNote, Data([1]))
        do { try await write(about: FolderAbout(key: locked)) } catch {
            secrets.remove(named: keyName)
            throw error
        }
        read = [:]
        return recovery
    }

    package func unlock(passphrase: String) async throws {
        guard let locked = try await about()?.key else { return }
        try keep(try locked.open(passphrase: passphrase), locked)
        read = [:]
    }

    package func unlock(recovery: RecoveryKey) async throws {
        guard let locked = try await about()?.key else { return }
        try keep(try locked.open(recovery: recovery), locked)
        read = [:]
    }

    package func changePassphrase(to passphrase: String) async throws {
        guard let key else { throw CloudFault.locked }
        guard let locked = try await about()?.key, locked.id == key.id else { throw CloudFault.locked }
        let changed = try locked.changing(key, passphrase: passphrase)
        try await write(about: FolderAbout(key: changed))
        try keep(key, changed)
    }

    /// Puts everything back in the clear, by the next run.
    ///
    /// Only for the key this iPad has: the folder's own file is the one place
    /// a passphrase opens it from, and it may be under another iPad's by now.
    package func stopEncrypting() async throws {
        guard let key, let locked = try await about()?.key, locked.id == key.id else { throw CloudFault.locked }
        try await write(about: FolderAbout())
        try forgetKey()
    }

    /// Encryption was turned off on another iPad, and this one's person says
    /// that is right.
    package func acceptNoEncryption() throws { try forgetKey() }

    /// It was not right: the folder is encrypted again, under the same key.
    package func restoreEncryption() async throws {
        guard key != nil, let locked = lockedKey else { throw CloudFault.locked }
        try await write(about: FolderAbout(key: locked))
    }

    private func forgetKey() throws {
        secrets.remove(named: keyName)
        secrets.remove(named: lockedNote)
        read = [:]
    }

    private var lockedKey: LockedKey? {
        secrets.secret(named: lockedNote).flatMap { try? JSONDecoder().decode(LockedKey.self, from: $0) }
    }

    private func keep(_ key: CloudKey, _ locked: LockedKey) throws {
        do {
            try secrets.save(key.stored, named: keyName)
            try secrets.save(try CloudCoding.encode(locked), named: lockedNote)
        } catch { throw CloudFault.keychain }
    }

    private func about() async throws -> FolderAbout? {
        let data: Data
        do { data = try await storage.read(CloudPath.about) } catch CloudFault.missing { return nil }
        return try CloudCoding.decode(FolderAbout.self, data, from: CloudPath.about)
    }

    private func write(about: FolderAbout) async throws {
        try await storage.write(try CloudCoding.encode(about), to: CloudPath.about)
    }

    /// The key to use, once the folder and this iPad agree on it. A folder
    /// that says nothing is encrypted is never taken at its word: anyone who
    /// can write there could say it.
    private func openFolder() async throws -> CloudKey? {
        guard let about = try await about() else {
            // New, or emptied: as this iPad has it.
            try await write(about: FolderAbout(key: key == nil ? nil : lockedKey))
            return key
        }
        switch (about.key, key) {
        case (nil, nil): return nil
        case (nil, .some): throw CloudFault.encryptionTurnedOff
        case (.some, nil): throw CloudFault.locked
        case (.some(let locked), .some(let key)):
            guard locked.id == key.id else { throw CloudFault.locked }
            return key
        }
    }

    // MARK: Files

    private struct Folder: Sendable {
        let storage: any CloudStorage
        let key: CloudKey?

        func write(_ data: Data, to path: String) async throws {
            try await storage.write(try key?.seal(data, for: path) ?? data, to: path)
        }

        /// In an encrypted folder nothing else is read: a file in the clear
        /// was not put there by an iPad that has the key.
        func read(_ path: String) async throws -> Data {
            let data = try await storage.read(path)
            if let key { return try key.open(data, for: path) }
            if CloudKey.isSealed(data) { throw CloudFault.damaged(path) }
            return data
        }
    }

    /// Every iPad's head that this one can read, and the names of those in
    /// the clear in an encrypted folder.
    ///
    /// One a later app wrote stops a sync and a restore, which would miss
    /// what it has. A backup takes nothing in, so it goes on past it.
    private func heads(_ folder: Folder, passingLater: Bool = false) async throws -> (heads: [DeviceHead], clear: [DeviceHead]) {
        var heads: [DeviceHead] = [], clear: [DeviceHead] = []
        var listed = Set<UUID>()
        for file in try await storage.list(CloudPath.devices) {
            guard let device = UUID.canonical(file.name) else { continue }
            listed.insert(device)
            let path = CloudPath.head(device)
            var found: (tag: String, sealed: Bool, head: DeviceHead)
            if let held = read[device], let tag = file.tag, held.tag == tag { found = held } else {
                do {
                    let data = try await storage.read(path)
                    let sealed = CloudKey.isSealed(data)
                    if sealed, folder.key == nil { continue }
                    let plain = try sealed ? folder.key!.open(data, for: path) : data
                    found = (file.tag ?? "", sealed, try CloudCoding.decode(DeviceHead.self, plain, from: path))
                } catch CloudFault.missing { continue } catch CloudFault.newerApp where passingLater && device != writer {
                    continue
                } catch CloudFault.damaged(let path) {
                    TNLog.event(.cloud, "a backup's list does not read: \(path)")
                    continue
                }
                guard found.head.device == device else { continue }
                read[device] = found
            }
            if folder.key != nil, !found.sealed { clear.append(found.head) } else { heads.append(found.head) }
        }
        read = read.filter { listed.contains($0.key) }
        return (heads, clear)
    }

    // MARK: A run

    /// Brings the folder up to date with this iPad and, when `syncs`, this
    /// iPad up to date with the folder.
    package func run(syncs: Bool) async throws -> CloudReport {
        try await DeviceMark.claim(store, secrets)
        await refreshWriter()
        let folder = Folder(storage: storage, key: try await openFolder())
        var (heads, clear) = try await heads(folder, passingLater: !syncs)
        var isBehind = false
        if let mine = heads.first(where: { $0.device == writer }) { isBehind = try await self.isBehind(mine) }
        if let link, !isBehind { isBehind = try await self.isBehind(whatOthersHave: heads + link.ownLetters) }
        if isBehind {
            // This iPad's library went back in time, as one restored from a
            // backup of itself does. What it wrote after stays in the folder
            // under the old name, and it goes on under a new one.
            try await store.renewWriter()
            await refreshWriter()
            // What it wrote under the old one is another iPad's from here on.
            if link != nil { (heads, clear) = try await self.heads(folder) }
        }
        var report = CloudReport()
        if syncs {
            try await adopt(heads)
            let root = await store.root
            let others = heads.filter { $0.device != writer && $0.syncs && $0.root == root }
            try await pull(from: others, catalog: heads, folder, into: &report)
        }
        try await mergeSettings()
        try await push(syncs: syncs, heads: heads, clear: clear, folder)
        if folder.key != nil {
            try await sweep(clear, syncs: syncs)
            try await removeCopies()
        }
        return report
    }

    /// This iPad's writer, and so its name in the folder.
    private var writer = UUID()
    private func refreshWriter() async { writer = await store.writer }

    /// Whether the folder knows more of what this iPad wrote than it does.
    /// What it has sealed is what counts: everything in the folder was, and
    /// a library put back may have written as many patches again since.
    private func isBehind(_ mine: DeviceHead) async throws -> Bool {
        let root = await store.root
        if mine.root != root, await !formerRoots().contains(mine.root) { return true }
        let documents = try await store.libraryDocuments().reduce(into: [:]) { $0[$1.id.raw.uuidString] = $1.state }
        for (scope, head) in mine.scopes {
            guard let id = UUID.canonical(scope), let said = head.writers[writer], said > 0 else { continue }
            let held = try await store.version(of: id)
            if held.isEmpty {
                if id != mine.root, documents[scope] == nil { return true }
            } else {
                let me = writer
                let sealed = try await store.packs(of: id).filter { $0.writer == me }.map(\.last).max() ?? 0
                if sealed < said { return true }
            }
        }
        return false
    }

    /// The same, asked of what the other iPads have of this one's. Its own list
    /// is no witness when it is kept in the library that went back.
    private func isBehind(whatOthersHave heads: [DeviceHead]) async throws -> Bool {
        let documents = Set(try await store.libraryDocuments().map(\.id.raw))
        let roots = await formerRoots()
        let me = writer
        for head in heads {
            for (scope, listed) in head.scopes {
                guard let id = UUID.canonical(scope), let said = listed.writers[me], said > 0 else { continue }
                if try await store.version(of: id).isEmpty {
                    if !documents.contains(id), !roots.contains(id) { return true }
                } else if try await store.packs(of: id).filter({ $0.writer == me }).map(\.last).max() ?? 0 < said { return true }
            }
        }
        return false
    }

    // MARK: One library

    private func formerRoots() async -> [UUID] {
        await store.cloudNote("roots").flatMap { try? JSONDecoder().decode([UUID].self, from: $0) } ?? []
    }

    /// Of the libraries syncing here, everyone goes with the one of the
    /// least identity, so any two that started alone end up together.
    private func adopt(_ heads: [DeviceHead]) async throws {
        var roots = heads.filter { $0.syncs && $0.device != writer }.map(\.root)
        let own = await store.root
        if heads.contains(where: { $0.device == writer && $0.syncs }) { roots.append(own) }
        guard let root = roots.min(by: { $0.uuidString < $1.uuidString }) else { return }
        try await join(root)
    }

    private func join(_ root: UUID) async throws {
        let own = await store.root
        guard root != own else { return }
        let former = await formerRoots() + [own]
        try await store.setCloudNote("roots", try JSONEncoder().encode(former))
        try await store.setCloudNote(Self.settingsNote, nil)
        try await store.join(root, at: now())
    }

    // MARK: Down

    /// What to fetch of one scope to reach what some iPad had.
    private struct Fetch {
        var packs: [(pack: PackID, device: UUID)] = []
        var assets: [(name: String, hash: String, device: UUID)] = []
        /// Some iPad had more than the folder has files for.
        var isShort = false
        var isEmpty: Bool { packs.isEmpty && assets.isEmpty }
    }

    /// Each source is followed whole or not at all: what one iPad held of a
    /// scope never refers to what it had not seen.
    private func fetch(_ scope: UUID, for sources: [ScopeHead], catalog: [DeviceHead]) async throws -> Fetch {
        let held = try await store.version(of: scope)
        let lists = catalog.flatMap { head in
            [head.scope(scope), head.kept[scope.uuidString]?.scope].compactMap { $0 }.map { (head.device, $0) }
        }
        let packs = lists.flatMap { device, scope in scope.packIDs.map { (pack: $0, device: device) } }
        var fetch = Fetch()
        var chosen = Set<PackID>()
        for source in sources {
            var needed: [(pack: PackID, device: UUID)] = []
            var isWhole = true
            for (writer, last) in source.writers {
                var next = (held[writer] ?? 0) + 1
                while next <= last {
                    let holding = packs.filter { $0.pack.writer == writer && $0.pack.first <= next && $0.pack.last >= next }
                    guard let best = holding.max(by: { $0.pack.last < $1.pack.last }) else {
                        isWhole = false
                        break
                    }
                    needed.append(best)
                    next = best.pack.last + 1
                }
            }
            guard isWhole else {
                fetch.isShort = true
                continue
            }
            for one in needed where chosen.insert(one.pack).inserted { fetch.packs.append(one) }
        }
        fetch.packs.sort { $0.pack < $1.pack }
        // The library's own assets go when no template prints them. Another
        // iPad may still list one that has gone here, and it is wanted only
        // with a change that names it.
        if fetch.packs.isEmpty, await scope == store.root { return fetch }
        var names = Set(try await store.assets(of: scope).map(\.fileName))
        // Nor is the audio of a recording deleted here wanted.
        names.formUnion(try await deletedAudio(of: scope, among: lists.flatMap(\.1.assets.keys)))
        for (device, list) in lists {
            for (name, hash) in list.assets where names.insert(name).inserted { fetch.assets.append((name, hash, device)) }
        }
        return fetch
    }

    /// The files among `names` that held a recording since deleted. The
    /// store is asked only when there is audio among them.
    private func deletedAudio(of scope: UUID, among names: [String]) async throws -> [String] {
        guard names.contains(where: { AssetRef(fileName: $0)?.format == .m4a }) else { return [] }
        return try await store.deletedAudio(of: scope).map(\.fileName)
    }

    /// Takes everything `sources` had of `scope`. Answers whether anything
    /// was new; `nil` when the document is open.
    private func take(_ scope: UUID, _ fetch: Fetch, _ folder: Folder, isDocument: Bool) async throws -> Bool? {
        // Pictures and PDFs first: a page never names one that is not here.
        for asset in fetch.assets {
            let path = CloudPath.asset(asset.name, of: scope, on: asset.device)
            guard let ref = AssetRef(fileName: asset.name) else { throw CloudFault.damaged(path) }
            let data = try await folder.read(path)
            guard Self.hash(data) == asset.hash else { throw CloudFault.damaged(path) }
            try await store.keep(data, as: ref, of: scope)
        }
        guard !fetch.packs.isEmpty else { return false }
        let paths = fetch.packs.map { CloudPath.pack($0.pack, of: scope, on: $0.device) }
        let packs = try await Self.gather(paths) { try await folder.read($0) }
        let store = store
        guard isDocument else { return try await store.ingest(packs) > 0 }
        return try await gate.whileClosed(NotebookID(raw: scope)) {
            let isNew = try await store.ingest(packs) > 0
            try await store.clearDeletedAudio(of: scope)
            return isNew
        }
    }

    /// `work` on each, four at a time, in order.
    private static func gather<T: Sendable>(_ paths: [String], _ work: @escaping @Sendable (String) async throws -> T) async throws -> [T] {
        try await withThrowingTaskGroup(of: (Int, T).self) { group in
            var results: [Int: T] = [:]
            var next = 0
            while next < min(4, paths.count) {
                let index = next
                group.addTask { (index, try await work(paths[index])) }
                next += 1
            }
            while let (index, value) = try await group.next() {
                results[index] = value
                if next < paths.count {
                    let index = next
                    group.addTask { (index, try await work(paths[index])) }
                    next += 1
                }
            }
            return paths.indices.compactMap { results[$0] }
        }
    }

    private static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    private func pull(from sources: [DeviceHead], catalog: [DeviceHead], _ folder: Folder, into report: inout CloudReport) async throws {
        guard !sources.isEmpty else { return }
        // Documents before the library that names them, and once more after
        // it, for one the library says is not gone after all.
        try await pullDocuments(from: sources, catalog: catalog, folder, into: &report)
        let root = await store.root
        let fetch = try await fetch(root, for: sources.compactMap { $0.scope(root) }, catalog: catalog)
        if fetch.isShort { report.isShort = true }
        var isNew: Bool? = false
        do { isNew = try await take(root, fetch, folder, isDocument: false) } catch let fault where link != nil && Self.isDocumentsOwn(fault) {
            // An iPad put away halfway. What this one has still goes out.
            report.isShort = true
        }
        if isNew == true {
            try await store.librarySettle()
            report.libraryChanged = true
            try await pullDocuments(from: sources, catalog: catalog, folder, into: &report)
        }
        try await dropGone(catalog, into: &report)
    }

    private func pullDocuments(
        from sources: [DeviceHead], catalog: [DeviceHead], _ folder: Folder, evenGone: Bool = false, into report: inout CloudReport
    ) async throws {
        let gone = evenGone ? [] : Set(try await store.libraryDocuments().filter { $0.state == .gone }.map(\.id.raw.uuidString))
        let roots = Set(sources.map(\.root.uuidString))
        let scopes = Set(sources.flatMap(\.scopes.keys)).subtracting(gone).subtracting(roots).sorted()
        for (index, scope) in scopes.enumerated() {
            progress(index, scopes.count)
            guard let id = UUID.canonical(scope) else { continue }
            let document = NotebookID(raw: id)
            let fetch = try await fetch(id, for: sources.compactMap { $0.scopes[scope] }, catalog: catalog)
            if fetch.isShort { report.incomplete.insert(document) }
            guard !fetch.isEmpty else { continue }
            if try await gate.whileClosed(document, {}) == nil {
                report.waiting.insert(document)
                continue
            }
            do {
                switch try await take(id, fetch, folder, isDocument: true) {
                case nil: report.waiting.insert(document)
                case true?: report.libraryChanged = true
                case false?: break
                }
                if !fetch.isShort { report.incomplete.remove(document) }
            } catch let fault where Self.isDocumentsOwn(fault) {
                // One document's trouble is its own; the rest come in.
                TNLog.event(.cloud, "a document could not be fetched: \(fault)")
                report.incomplete.insert(document)
            }
        }
    }

    private static func isDocumentsOwn(_ fault: any Error) -> Bool {
        switch fault {
        case CloudFault.missing, CloudFault.damaged, is FormatFault: true
        default: false
        }
    }

    /// Documents another iPad deleted for good leave this one too, unless
    /// this one changed them since and no other iPad has seen that.
    private func dropGone(_ heads: [DeviceHead], into report: inout CloudReport) async throws {
        for document in try await store.libraryDocuments() where document.state == .gone {
            let scope = document.id.raw
            let held = try await store.version(of: scope)
            guard !held.isEmpty else { continue }
            let seen = heads.flatMap { [$0.scope(scope), $0.kept[scope.uuidString]?.scope] }.compactMap { $0?.writers[writer] }.max() ?? 0
            if held[writer] ?? 0 > seen {
                try await store.libraryKeep(document.id)
            } else {
                let store = store
                let dropped: Void? = try await gate.whileClosed(document.id) { try await store.libraryDrop(document.id) }
                if dropped == nil { report.waiting.insert(document.id) }
            }
            report.libraryChanged = true
        }
    }

    // MARK: Settings

    private static let settingsNote = "settings"

    /// Each shared setting three ways: what the app has, what the library
    /// has, and what they agreed on last. A change made here goes in; one
    /// that came in goes to the app; an iPad that joins takes what is there.
    private func mergeSettings() async throws {
        var agreed = await store.cloudNote(Self.settingsNote).flatMap { try? JSONDecoder().decode([String: Data].self, from: $0) } ?? [:]
        let before = agreed
        let current = await settings.shared(as: agreed)
        var out: [String: Data] = [:], come: [String: Data] = [:]
        for (key, value) in current {
            let kept = try await store.setting(key)
            if let last = agreed[key], last != value {
                if kept != value { out[key] = value }
                agreed[key] = value
            } else if let kept {
                if kept != value { come[key] = kept } else { agreed[key] = kept }
            } else {
                out[key] = value
                agreed[key] = value
            }
        }
        try await store.setSettings(out)
        for key in come.isEmpty ? [] : await settings.take(come) { agreed[key] = come[key] }
        if agreed != before { try await store.setCloudNote(Self.settingsNote, try CloudCoding.encode(agreed)) }
    }

    // MARK: Up

    private func push(syncs: Bool, heads: [DeviceHead], clear: [DeviceHead], _ folder: Folder) async throws {
        let sweepNote = "\(service).sweep"
        let me = writer
        let root = await store.root
        let old = heads.first { $0.device == me }
        // A head this iPad cannot read, from before the folder was encrypted
        // or stopped being, leaves files no list names.
        if old == nil { try await store.setCloudNote(sweepNote, Data([1])) }
        var head = old ?? DeviceHead(device: me, name: deviceName, updated: now(), root: root, syncs: syncs)
        let isConverting = await store.cloudNote(convertingNote) != nil
        if old == nil, isConverting, let mine = clear.first(where: { $0.device == me }) {
            // What was deleted for good is only there, so it is read back to
            // be encrypted. Everything else goes up again from here.
            head.kept = mine.kept
            for path in Self.paths(ofKeptIn: mine) {
                let data = try await storage.read(path)
                if !CloudKey.isSealed(data) { try await folder.write(data, to: path) }
            }
        }
        if head.root != root { head.scopes[head.root.uuidString] = nil }
        head.format = DeviceHead.currentFormat
        head.name = deviceName
        head.root = root
        head.syncs = syncs
        head.ownSettings = await settings.own(as: old?.ownSettings ?? [:])

        let documents = try await store.libraryDocuments()
        for document in documents {
            let id = document.id.raw.uuidString
            switch document.state {
            case .gone:
                guard let scope = head.scopes.removeValue(forKey: id) else { continue }
                head.kept[id] = DeviceHead.Kept(name: document.name, until: now().addingTimeInterval(Self.keptFor), scope: scope)
            case .kept:
                if let kept = head.kept.removeValue(forKey: id) { head.scopes[id] = kept.scope }
            }
        }
        let date = now()
        head.kept = head.kept.filter { $0.value.until > date }

        // What other iPads in the sync already put there need not go again.
        // Between iPads each lists all it has: the one with the rest may be away.
        let others = syncs && link == nil ? heads.filter { $0.device != me && $0.syncs && $0.root == root } : []
        var written = 0
        let scopes = documents.filter { $0.state == .kept }.map(\.id.raw) + [root]
        for (index, scope) in scopes.enumerated() {
            progress(index, scopes.count)
            let (listed, bytes) = try await put(scope, over: head.scope(scope), others: others.compactMap { $0.scope(scope) }, on: me, folder)
            head.scopes[scope.uuidString] = listed
            written += bytes
            if written > Self.checkpointBytes, index < scopes.count - 1 {
                head.updated = now()
                try await folder.write(try CloudCoding.encode(head), to: CloudPath.head(me))
                written = 0
            }
        }
        progress(scopes.count, scopes.count)

        var unchanged = old
        unchanged?.updated = head.updated
        let isDue = old.map { now().timeIntervalSince($0.updated) > 24 * 60 * 60 } ?? true
        let left = (old?.paths ?? []).subtracting(head.paths)
        if !left.isEmpty { try await store.setCloudNote(sweepNote, Data([1])) }
        if unchanged != head || isDue || written > 0 {
            head.updated = now()
            try await folder.write(try CloudCoding.encode(head), to: CloudPath.head(me))
        }
        if isConverting { try await store.setCloudNote(convertingNote, nil) }
        guard await store.cloudNote(sweepNote) != nil else { return }
        try await removeUnlisted(on: me, but: head.paths)
        try await store.setCloudNote(sweepNote, nil)
    }

    private static func paths(ofKeptIn head: DeviceHead) -> [String] {
        var only = head
        only.scopes = [:]
        return only.paths.sorted()
    }

    /// One scope's packs and assets, what is not there yet uploaded. Answers
    /// how the head lists it and how much went up.
    private func put(
        _ scope: UUID, over old: ScopeHead?, others: [ScopeHead], on device: UUID, _ folder: Folder
    ) async throws -> (ScopeHead?, Int) {
        let version = try await store.version(of: scope)
        // Named by the library and not on this iPad: as it was listed.
        guard !version.isEmpty else { return (old, 0) }
        var listed = old ?? ScopeHead()
        var written = 0

        if listed.writers != version { try await store.seal(scope, limit: Self.packBytes, repackAt: Self.repackAt) }
        // The version is read before the packs, so a save in between is in
        // a pack at most and never promised without one.
        let already = Set(listed.packIDs)
        let theirs = others.flatMap(\.packIDs)
        let packs = try await store.packs(of: scope).filter { pack in
            pack.writer == device || already.contains(pack)
                || !theirs.contains { $0.writer == pack.writer && $0.first <= pack.first && $0.last >= pack.last }
        }
        for pack in packs where !already.contains(pack) {
            let bytes = try await store.pack(pack, of: scope)
            try await folder.write(bytes, to: CloudPath.pack(pack, of: scope, on: device))
            written += bytes.count
        }

        let theirAssets = Set(others.flatMap(\.assets.keys))
        let assets = try await store.assets(of: scope)
        if await scope == store.root {
            let held = Set(assets.map(\.fileName))
            listed.assets = listed.assets.filter { held.contains($0.key) }
        }
        for name in try await deletedAudio(of: scope, among: Array(listed.assets.keys)) { listed.assets[name] = nil }
        for asset in assets where listed.assets[asset.fileName] == nil && !theirAssets.contains(asset.fileName) {
            let bytes = try await store.asset(asset, of: scope)
            try await folder.write(bytes, to: CloudPath.asset(asset.fileName, of: scope, on: device))
            listed.assets[asset.fileName] = Self.hash(bytes)
            written += bytes.count
        }

        listed.version = version.reduce(into: [:]) { $0[$1.key.uuidString] = $1.value }
        listed.packs = packs.map(\.text).sorted()
        return (listed, written)
    }

    private func removeUnlisted(on device: UUID, but listed: Set<String>) async throws {
        for folder in [CloudPath.notes(device), CloudPath.files(device)] {
            for file in try await storage.list(folder) where !listed.contains("\(folder)/\(file.name)") {
                try await storage.delete("\(folder)/\(file.name)")
            }
        }
    }

    /// What other iPads left in the clear, once this one has put the same
    /// there encrypted. One still in use replaces its own when it next runs.
    private func sweep(_ clear: [DeviceHead], syncs: Bool) async throws {
        let root = await store.root
        let gone = Set(try await store.libraryDocuments().filter { $0.state == .gone }.map(\.id.raw))
        for head in clear where head.device != writer && syncs && head.syncs && head.root == root {
            var isHeld = true
            for (scope, listed) in head.scopes {
                guard let id = UUID.canonical(scope), !gone.contains(id) else { continue }
                let held = try await store.version(of: id)
                if listed.writers.contains(where: { held[$0.key] ?? 0 < $0.value }) { isHeld = false }
            }
            guard isHeld else { continue }
            try await remove(device: head.device)
        }
    }

    // MARK: Backups

    private func remove(device: UUID) async throws {
        // The list goes first, so nothing names a file that is gone.
        try await storage.delete(CloudPath.head(device))
        try await removeUnlisted(on: device, but: [])
        read[device] = nil
    }

    /// One iPad's files, gone from the folder.
    package func removeBackup(_ device: UUID) async throws {
        _ = try await openFolder()
        try await remove(device: device)
    }

    package func backups() async throws -> [CloudBackup] {
        await refreshWriter()
        let folder = Folder(storage: storage, key: try await openFolder())
        // One cut short before the library's own list went up has nothing to
        // name its documents by.
        let (heads, clear) = try await heads(folder)
        let inClear = Set(clear.map(\.device))
        return (heads + clear).filter { $0.scope($0.root) != nil }.sorted { $0.updated > $1.updated }.map { head in
            CloudBackup(
                id: head.device, name: head.name, updated: head.updated, syncs: head.syncs, isThisDevice: head.device == writer,
                isInClear: inClear.contains(head.device), documents: head.scopes.keys.filter { $0 != head.root.uuidString }.count,
                deleted: inClear.contains(head.device) ? [] : head.kept.compactMap { id, kept in
                    UUID.canonical(id).map { CloudBackup.Deleted(id: NotebookID(raw: $0), name: kept.name, until: kept.until) }
                }.sorted { $0.name < $1.name }
            )
        }
    }

    /// Brings back everything in one iPad's backup: its documents, folders,
    /// stars and trash join what is here, and one deleted here since comes
    /// back. Answers that iPad's own settings, for the app to take.
    package func restore(_ device: UUID) async throws -> (report: CloudReport, ownSettings: [String: Data]) {
        // What was deleted here and comes back is not to be taken for what is
        // still to go.
        while try await store.libraryDropDeleted() {}
        try await DeviceMark.claim(store, secrets)
        await refreshWriter()
        let folder = Folder(storage: storage, key: try await openFolder())
        let heads = try await heads(folder).heads
        guard let source = heads.first(where: { $0.device == device }), let list = source.scope(source.root) else { throw CloudFault.missing(CloudPath.head(device)) }
        var report = CloudReport()
        try await join(source.root)
        try await pullDocuments(from: [source], catalog: heads, folder, evenGone: true, into: &report)
        let fetch = try await fetch(source.root, for: [list], catalog: heads)
        guard !fetch.isShort else { throw CloudFault.missing(CloudPath.head(device)) }
        _ = try await take(source.root, fetch, folder, isDocument: false)
        try await store.librarySettle()
        for document in try await store.libraryDocuments() where document.state == .gone && source.scopes[document.id.raw.uuidString] != nil {
            guard try await store.document(document.id) != nil else { continue }
            _ = try await store.libraryEnter(document.id, named: document.name, in: "")
        }
        // What came with the library is what the person asked for.
        try await store.setCloudNote(Self.settingsNote, nil)
        try await mergeSettings()
        report.libraryChanged = true
        return (report, source.ownSettings)
    }

    /// Brings back one document deleted for good, while the folder has it.
    package func restore(deleted document: NotebookID) async throws -> CloudReport {
        // What was deleted here and comes back is not to be taken for what is
        // still to go.
        while try await store.libraryDropDeleted() {}
        try await DeviceMark.claim(store, secrets)
        await refreshWriter()
        let folder = Folder(storage: storage, key: try await openFolder())
        let heads = try await heads(folder).heads
        let kept = heads.compactMap { $0.kept[document.raw.uuidString] }
        guard let name = kept.first?.name else { throw CloudFault.missing(document.description) }
        let fetch = try await fetch(document.raw, for: kept.map(\.scope), catalog: heads)
        guard !fetch.isEmpty || !fetch.isShort else { throw CloudFault.missing(document.description) }
        _ = try await take(document.raw, fetch, folder, isDocument: true)
        guard try await store.document(document) != nil else { throw CloudFault.missing(document.description) }
        _ = try await store.libraryEnter(document, named: name, in: "")
        var report = CloudReport()
        report.libraryChanged = true
        return report
    }
}
