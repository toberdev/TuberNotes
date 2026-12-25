import CryptoKit
import Foundation
import TNCore
import TNFormat
import TNLibrary
import TNModel

/// The person's other iPads, as the folder the engine takes them for.
///
/// Each iPad serves the files it would have put in a folder: its head, its
/// packs, its pictures. So a list is asked of every iPad that is open, a file
/// is read from the one whose it is, and a write keeps the head here and
/// nothing else, since the library has the rest. For one that is away,
/// `post` leaves the changes it lacks in the server's mailbox, sealed
/// (`Docs/Cloud.md`, *Between iPads*).
package actor LinkStorage: CloudStorage {
    /// Another iPad on the account.
    package struct Other: Sendable, Equatable, Identifiable {
        package let key: LinkKey
        package let name: String
        /// Whether TuberNotes is open on it.
        package let isOpen: Bool
        package let seen: Date
        package var id: LinkKey { key }
    }

    package struct Status: Sendable, Equatable {
        package var email = ""
        package var others: [Other] = []
        /// Whether this iPad has the key the others share.
        package var isLetIn = false

        package init() {}
    }

    /// What the app hears of, on whatever thread it happens.
    package struct Events: Sendable {
        let status: @Sendable (Status) -> Void
        let joining: @Sendable (LinkNewcomer) -> Void
        let joined: @Sendable (LinkKey, Bool) -> Void
        let knocked: @Sendable () -> Void

        package init(
            status: @escaping @Sendable (Status) -> Void, joining: @escaping @Sendable (LinkNewcomer) -> Void,
            joined: @escaping @Sendable (LinkKey, Bool) -> Void, knocked: @escaping @Sendable () -> Void
        ) {
            self.status = status
            self.joining = joining
            self.joined = joined
            self.knocked = knocked
        }
    }

    /// The names of what the keychain keeps for an account.
    enum Secret {
        static let token = "tuberNotes.token", own = "tuberNotes.secret", shared = "tuberNotes.shared"
        static let all = [token, own, shared]
    }

    /// A head in the mailbox, with whose it is.
    struct Letter: Codable, Equatable {
        let key: String
        var head: Data
    }

    /// What another iPad had when it was last heard from, so what it lacks can
    /// wait for it while it is away.
    struct Seen: Codable, Equatable {
        let root: UUID
        let versions: [UUID: [UUID: UInt64]]

        init(_ head: DeviceHead) {
            root = head.root
            versions = head.scopes.reduce(into: [:]) { held, entry in
                if let id = UUID.canonical(entry.key) { held[id] = entry.value.writers }
            }
        }
    }

    /// An iPad says it is open once a minute. One that hasn't for longer than
    /// this was closed without a word.
    static let staysOpen = 150

    private let space: SpaceStore
    private let secrets: any CloudSecrets
    private let site: Site
    private let name: String
    private let events: Events

    private var node: LinkNode?
    private var relay = ""
    private var others: [Other] = []
    /// The iPads that answered this run, by the name of their files.
    private var open: [UUID: LinkKey] = [:]
    /// Whether one that is open has yet to finish its first run, so there was
    /// nothing to take from it.
    package private(set) var isEarly = false
    /// The heads of this run, whole or from the mailbox.
    private var heads: [UUID: Data] = [:]
    /// Letters as last opened, by the server's tag.
    private var letters: [UUID: (tag: String?, letter: Letter)] = [:]
    /// What the last post was made of, so nothing is asked when nothing changed.
    private var posted: Data?

    package init(library: LibraryStore, secrets: any CloudSecrets, site: Site, name: String, events: Events) {
        space = library.space
        self.secrets = secrets
        self.site = site
        self.name = name
        self.events = events
    }

    deinit { if let node { Task { await node.close() } } }

    // MARK: The account

    package static func isSignedIn(_ secrets: any CloudSecrets) -> Bool { secrets.secret(named: Secret.token) != nil }

    /// Signs this iPad in. The others let it in again even if it was on the
    /// account before: a password alone is not enough, and they may share
    /// another key by now.
    package static func signIn(_ site: Site, email: String, password: String, name: String, _ secrets: any CloudSecrets) async throws {
        let own = secrets.secret(named: Secret.own) ?? LinkKey.makeSecret()
        do { try secrets.save(own, named: Secret.own) } catch { throw CloudFault.keychain }
        let token = try await site.signIn(email: email, password: password, key: LinkKey(of: own), name: name)
        secrets.remove(named: Secret.shared)
        do { try secrets.save(Data(token.utf8), named: Secret.token) } catch { throw CloudFault.keychain }
    }

    /// Takes this iPad off the account, and forgets the key the others share.
    package func signOut() async {
        await close()
        if let token, let own { try? await site.remove(LinkKey(of: own), token) }
        await forget()
    }

    package func deleteAccount(password: String) async throws {
        guard let token else { throw CloudFault.signedOut }
        try await site.deleteAccount(token, password: password)
        await close()
        await forget()
    }

    private func forget() async {
        for name in Secret.all { secrets.remove(named: name) }
        for note in [Self.headNote, Self.seenNote] { try? await space.setCloudNote(note, nil) }
        letters = [:]
        posted = nil
    }

    package func remove(_ other: LinkKey) async throws {
        guard let token else { throw CloudFault.signedOut }
        try await site.remove(other, token)
        others.removeAll { $0.key == other }
        node?.setOthers(others.map { ($0.key, nil) })
        try await forgetSeen()
        tell()
    }

    /// Every other iPad is gone, so none can let this one in: it goes on
    /// alone, under a key of its own.
    package func startOver() async throws {
        for other in others { try await self.remove(other.key) }
        try keep(CloudKey())
    }

    private var token: String? { secrets.secret(named: Secret.token).map { String(decoding: $0, as: UTF8.self) } }
    private var own: Data? { secrets.secret(named: Secret.own).flatMap { $0.count == 32 ? $0 : nil } }
    private var shared: CloudKey? { secrets.secret(named: Secret.shared).flatMap(CloudKey.init(stored:)) }

    private func keep(_ shared: CloudKey) throws {
        do { try secrets.save(shared.stored, named: Secret.shared) } catch { throw CloudFault.keychain }
        node?.setShared(shared)
        tell()
    }

    private func tell(email: String? = nil) {
        if let email { status.email = email }
        status.others = others
        status.isLetIn = shared != nil
        events.status(status)
    }
    private var status = Status()

    // MARK: Letting one in

    /// Asks `other` to let this iPad in. It may not have heard of this one yet,
    /// and looks when somebody it doesn't know tries.
    package func join(_ other: LinkKey) async throws -> LinkJoin {
        guard let node else { throw CloudFault.offline }
        for _ in 0..<10 {
            do { return try await node.join(other) } catch LinkFault.stranger { try await Task.sleep(for: .seconds(2)) }
        }
        throw LinkFault.stranger
    }

    /// The digits match. Done once the other iPad's person has said so too.
    package func confirm(_ join: LinkJoin) async throws { try keep(try await join.confirm()) }

    /// The same, on the iPad that lets `newcomer` in. The first one on an
    /// account made the key; two that have none make it here.
    package func letIn(_ newcomer: LinkNewcomer) throws {
        if shared == nil { try keep(CloudKey()) }
        if let shared { newcomer.letIn(shared) }
    }

    // MARK: Open and closed

    /// The app is in front again.
    package func woke() { node?.woke() }

    /// The app is put away: the others are told, and nothing listens.
    package func close() async {
        guard let closing = node else { return }
        node = nil
        open = [:]
        async let told: Void? = if let token { try? await site.greet(token, name: name, address: "") } else { nil }
        await closing.close()
        _ = await told
    }

    /// Asks the server who is on the account, and has the others find this
    /// iPad. The server is asked first: with Use cellular data off it is out of
    /// reach on cellular, and then nothing else connects either.
    private func meet() async throws {
        guard let token, let own else { throw CloudFault.signedOut }
        let account: Site.Account
        do { account = try await site.account(token) } catch {
            await close()
            throw error
        }
        let mine = LinkKey(of: own)
        let listed = account.devices.compactMap { device in LinkKey(text: device.key).map { (key: $0, device: device) } }.filter { $0.key != mine }
        others = listed.map { key, device in
            Other(
                key: key, name: device.name, isOpen: device.since < Self.staysOpen && device.address?.isEmpty == false,
                seen: Date(timeIntervalSinceNow: -Double(device.since))
            )
        }
        if shared == nil, others.isEmpty { try keep(CloudKey()) }
        if node != nil, relay != account.relay { await close() }
        if node == nil {
            relay = account.relay
            node = LinkNode(secret: own, relay: relay, shared: shared, host: host)
        }
        guard let node else { throw CloudFault.refused("no link by way of \(relay)") }
        node.setOthers(listed.map { ($0.key, $0.device.address) })
        tell(email: account.email)
        try await site.greet(token, name: name, address: node.address ?? "")
        if shared == nil { throw CloudFault.unapproved }
    }

    private nonisolated var host: LinkNode.Host {
        LinkNode.Host(
            asked: { [weak self] question in Task { await self?.answer(question) } },
            joining: { [events] in events.joining($0) },
            joined: { [events] in events.joined($0, $1 == nil) },
            knocked: { [events] in events.knocked() }
        )
    }

    // MARK: What the others ask

    private static let headNote = "tuberNotes.head"

    /// This iPad's head, unless it is from before the library got the name it
    /// has now.
    private func ownHead() async -> (device: UUID, bytes: Data)? {
        let writer = await space.writer
        guard let bytes = await space.cloudNote(Self.headNote),
              let head = try? CloudCoding.decode(DeviceHead.self, bytes, from: CloudPath.head(writer)), head.device == writer else { return nil }
        return (writer, bytes)
    }

    private static func tag(_ data: Data) -> String { SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() }

    private func answer(_ question: LinkQuestion) async {
        guard let mine = await ownHead() else { return question.answer(question.isList ? .files([]) : .missing) }
        if question.isList {
            let head = CloudFile(name: mine.device.uuidString, tag: Self.tag(mine.bytes))
            return question.answer(.files(question.path == CloudPath.devices ? [head] : []))
        }
        if question.path == CloudPath.head(mine.device) { return question.answer(.bytes(mine.bytes)) }
        let bytes = await file(question.path, of: mine.device)
        question.answer(bytes.map { .bytes($0) } ?? .missing)
    }

    /// One of this iPad's packs or pictures, by the path a folder would have it
    /// at.
    private func file(_ path: String, of device: UUID) async -> Data? {
        guard let (folder, scope, rest) = Self.parts(path) else { return nil }
        if folder == CloudPath.notes(device), let pack = PackID(text: rest) { return try? await space.pack(pack, of: scope) }
        if folder == CloudPath.files(device), let asset = AssetRef(fileName: rest) { return try? await space.asset(asset, of: scope) }
        return nil
    }

    /// `<folder>/<scope>.<rest>`, taken apart.
    private static func parts(_ path: String) -> (folder: String, scope: UUID, rest: String)? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        let file = path[path.index(after: slash)...]
        guard let dot = file.firstIndex(of: "."), let scope = UUID.canonical(String(file[..<dot])) else { return nil }
        return (String(path[..<slash]), scope, String(file[file.index(after: dot)...]))
    }

    // MARK: What the engine asks

    package func list(_ folder: String) async throws -> [CloudFile] {
        // A folder of this iPad's own holds what the library does, and nothing
        // in it is left over.
        guard folder == CloudPath.devices else { return [] }
        try await meet()
        heads = [:]
        try await openLetters()
        let known = Dictionary(uniqueKeysWithValues: others.map { ($0.key.text, $0.key) })
        for (device, held) in letters where known[held.letter.key] != nil { heads[device] = held.letter.head }
        await askOthers()
        for (device, head) in heads {
            if let key = open[device] ?? letters[device].flatMap({ known[$0.letter.key] }) { await see(head, of: key) }
        }
        try await forgetSeen()
        // What this iPad left under a name it no longer has is a source like
        // any other: the library went back, and that is what came after.
        let mine = own.map { LinkKey(of: $0).text }, writer = await space.writer
        for (device, held) in letters where held.letter.key == mine && device != writer { heads[device] = held.letter.head }
        if let head = await ownHead() { heads[head.device] = head.bytes }
        return heads.map { CloudFile(name: $0.key.uuidString, tag: Self.tag($0.value)) }
    }

    /// The heads of the iPads that are open, all asked at once: one that turns
    /// out not to be takes ten seconds to say nothing.
    private func askOthers() async {
        open = [:]
        isEarly = false
        guard let node else { return }
        await withTaskGroup(of: (LinkKey, UUID, Data)?.self) { group in
            for other in others where other.isOpen {
                group.addTask {
                    do {
                        guard let file = try await node.list(CloudPath.devices, of: other.key).first else {
                            await self.noteEarly()
                            return nil
                        }
                        guard let device = UUID.canonical(file.name) else { return nil }
                        return (other.key, device, try await node.read(CloudPath.head(device), of: other.key))
                    } catch {
                        TNLog.event(.cloud, "another iPad gave no answer: \(error)")
                        return nil
                    }
                }
            }
            for await case let (key, device, head)? in group {
                open[device] = key
                heads[device] = head
            }
        }
    }

    private func noteEarly() { isEarly = true }

    package func read(_ path: String) async throws -> Data {
        if path.hasPrefix("\(CloudPath.devices)/") {
            guard let device = UUID.canonical(String(path.dropFirst(CloudPath.devices.count + 1))), let head = heads[device] else {
                throw CloudFault.missing(path)
            }
            return head
        }
        guard let (folder, scope, rest) = Self.parts(path), let slash = folder.lastIndex(of: "/"),
              let device = UUID.canonical(String(folder[folder.index(after: slash)...])) else { throw CloudFault.missing(path) }
        // A pack or a picture is the same on every iPad that has it, so any
        // that is open will do, the one it is named for first.
        for (other, key) in open.sorted(by: { one, _ in one.key == device }) {
            guard let node else { break }
            do { return try await node.read("\(folder[..<slash])/\(other.uuidString)/\(scope.uuidString).\(rest)", of: key) } catch {
                if error != .missing, error != .refused { open[other] = nil }
            }
        }
        try Task.checkCancellation()
        guard folder == CloudPath.notes(device), let token, let shared else { throw CloudFault.missing(path) }
        return try shared.open(try await site.letter(path, token), for: path)
    }

    package func write(_ data: Data, to path: String) async throws {
        // The rest is in the library, and is read from there.
        guard path == CloudPath.head(await space.writer) else { return }
        try await space.setCloudNote(Self.headNote, data)
    }

    package func delete(_ path: String) async throws {}

    // MARK: The mailbox

    /// What this iPad left in the mailbox, under any name it has had: the
    /// server's word on what it wrote, should the library go back in time.
    var ownLetters: [DeviceHead] {
        guard let own else { return [] }
        let mine = LinkKey(of: own).text
        return letters.values.filter { $0.letter.key == mine }.compactMap {
            try? CloudCoding.decode(DeviceHead.self, $0.letter.head, from: CloudPath.devices)
        }
    }

    private func openLetters() async throws {
        guard let token, let shared else { throw CloudFault.unapproved }
        var listed = Set<UUID>()
        for file in try await site.letters(in: CloudPath.devices, token) {
            guard let device = UUID.canonical(file.name) else { continue }
            listed.insert(device)
            if let held = letters[device], held.tag == file.tag { continue }
            let path = CloudPath.head(device)
            do {
                let letter = try JSONDecoder().decode(Letter.self, from: try shared.open(try await site.letter(path, token), for: path))
                letters[device] = (file.tag, letter)
            } catch let error where error is DecodingError || error as? CloudFault == .damaged(path) || error as? CloudFault == .missing(path) {
                // Sealed with a key this account no longer uses, or just gone.
                letters[device] = nil
                listed.remove(device)
            }
        }
        letters = letters.filter { listed.contains($0.key) }
    }

    private static let seenNote = "tuberNotes.seen"

    private func seen() async -> [String: Seen] {
        await space.cloudNote(Self.seenNote).flatMap { try? JSONDecoder().decode([String: Seen].self, from: $0) } ?? [:]
    }

    private func see(_ bytes: Data, of key: LinkKey) async {
        guard let head = try? CloudCoding.decode(DeviceHead.self, bytes, from: CloudPath.devices) else { return }
        var held = await seen()
        guard held[key.text] != Seen(head) else { return }
        held[key.text] = Seen(head)
        try? await space.setCloudNote(Self.seenNote, try? JSONEncoder().encode(held))
    }

    /// One no longer on the account is waited for no more.
    private func forgetSeen() async throws {
        let held = await seen(), keys = Set(others.map(\.key.text))
        guard held.keys.contains(where: { !keys.contains($0) }) else { return }
        try await space.setCloudNote(Self.seenNote, try JSONEncoder().encode(held.filter { keys.contains($0.key) }))
    }

    /// After a run: leaves what some other iPad lacks in the mailbox, and takes
    /// away what every one of them has. Pictures are too large for it, so a
    /// notebook with a new one waits until both iPads are open.
    package func post() async throws {
        guard let token, let own, let shared, let mine = await ownHead() else { return }
        var head = try CloudCoding.decode(DeviceHead.self, mine.bytes, from: CloudPath.head(mine.device))
        let seen = await seen()
        // One that never synced takes the whole library from an iPad, not from
        // here.
        let waiting = others.compactMap { seen[$0.key.text] }.filter { $0.root == head.root }
        let theirs = heads.filter { $0.key != mine.device && open[$0.key] == nil }.compactMap {
            try? CloudCoding.decode(DeviceHead.self, $0.value, from: CloudPath.devices)
        }
        var wanted: [(scope: UUID, pack: PackID, isNew: Bool)] = []
        for (text, listed) in head.scopes {
            guard let scope = UUID.canonical(text) else { continue }
            let covered = theirs.flatMap { $0.scope(scope)?.packIDs ?? [] }
            for pack in listed.packIDs where waiting.contains(where: { $0.versions[scope]?[pack.writer] ?? 0 < pack.last }) {
                // Another iPad's own changes are its to leave there, and are left
                // here only if it hasn't.
                if pack.writer != mine.device, covered.contains(where: { $0.writer == pack.writer && $0.first <= pack.first && $0.last >= pack.last }) { continue }
                wanted.append((scope, pack, !waiting.allSatisfy { $0.versions[scope] != nil }))
            }
        }
        // Should it fill up: the library's own list, then notebooks the others
        // have, then new ones.
        wanted.sort { one, other in
            func rank(_ one: (scope: UUID, pack: PackID, isNew: Bool)) -> Int { one.scope == head.root ? 0 : one.isNew ? 2 : 1 }
            if rank(one) != rank(other) { return rank(one) < rank(other) }
            return one.scope != other.scope ? one.scope.uuidString < other.scope.uuidString : one.pack < other.pack
        }
        head.updated = .distantPast
        let made = Self.tag(try CloudCoding.encode(head) + Data(wanted.map { "\($0.scope).\($0.pack.text)" }.joined().utf8)).data(using: .utf8)
        guard made != posted else { return }

        let folder = CloudPath.notes(mine.device)
        let present = Set(try await site.letters(in: folder, token).map(\.name))
        var there: [UUID: [String]] = [:]
        var names = Set<String>(), isWhole = true
        for (scope, pack, _) in wanted {
            let path = CloudPath.pack(pack, of: scope, on: mine.device)
            let name = String(path.dropFirst(folder.count + 1))
            if !present.contains(name) {
                // Full: what is there stays, and the rest waits. Otherwise one that
                // is gone was gathered into a larger one, which the next run has.
                guard isWhole, let bytes = try? await space.pack(pack, of: scope) else { continue }
                switch try await site.post(try shared.seal(bytes, for: path), to: path, token) {
                case .kept: break
                case .tooLarge: continue
                case .full:
                    isWhole = false
                    continue
                }
            }
            there[scope, default: []].append(pack.text)
            names.insert(name)
        }
        // The head is what says the packs are there, so it goes last, and says
        // of the rest only that it exists.
        var letter = try CloudCoding.decode(DeviceHead.self, mine.bytes, from: CloudPath.head(mine.device))
        for text in letter.scopes.keys { letter.scopes[text]?.packs = UUID.canonical(text).flatMap { there[$0] } ?? [] }
        letter.kept = letter.kept.mapValues { kept in
            var scope = kept.scope
            scope.packs = []
            return DeviceHead.Kept(name: kept.name, until: kept.until, scope: scope)
        }
        let path = CloudPath.head(mine.device)
        let sealed = try shared.seal(try JSONEncoder().encode(Letter(key: LinkKey(of: own).text, head: try CloudCoding.encode(letter))), for: path)
        if try await site.post(sealed, to: path, token) != .kept { isWhole = false }
        for name in present.subtracting(names) { try await site.takeAway("\(folder)/\(name)", token) }
        try await takeAwayOldNames(but: mine.device, token)
        // A full one is tried again: there may be room by then.
        posted = isWhole ? made : nil
    }

    /// Letters from before this library was given another name. What was in them
    /// came in with the run before this.
    private func takeAwayOldNames(but device: UUID, _ token: String) async throws {
        guard let own else { return }
        let mine = LinkKey(of: own).text
        for old in letters.filter({ $0.value.letter.key == mine && $0.key != device }).keys {
            try await site.takeAway(CloudPath.head(old), token)
            for file in try await site.letters(in: CloudPath.notes(old), token) { try await site.takeAway("\(CloudPath.notes(old))/\(file.name)", token) }
            letters[old] = nil
        }
    }
}
