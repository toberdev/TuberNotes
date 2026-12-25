import Foundation
import Synchronization
internal import TuberLink

/// What the others know an iPad by: 32 bytes, written in lowercase hex as the
/// server and iroh write it.
package struct LinkKey: Hashable, Sendable {
    let bytes: Data

    init?(bytes: Data) {
        guard bytes.count == 32 else { return nil }
        self.bytes = Data(bytes)
    }

    init?(text: String) {
        guard text.utf8.count == 64 else { return nil }
        var bytes = Data(), rest = Substring(text)
        while !rest.isEmpty {
            guard let byte = UInt8(rest.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            rest = rest.dropFirst(2)
        }
        self.bytes = bytes
    }

    package var text: String { bytes.map { String(format: "%02x", $0) }.joined() }

    /// A fresh secret for this iPad.
    static func makeSecret() -> Data { filled(32) { tl_make_secret($0) } }

    /// The key `secret` is known by.
    init(of secret: Data) {
        precondition(secret.count == 32, "a secret of \(secret.count) bytes")
        bytes = secret.withUnsafeBytes { secret in
            Self.filled(32) { tl_key(secret.bindMemory(to: UInt8.self).baseAddress!, $0) }
        }
    }

    fileprivate static func filled(_ count: Int, _ fill: (UnsafeMutablePointer<UInt8>) -> Void) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        bytes.withUnsafeMutableBufferPointer { fill($0.baseAddress!) }
        return Data(bytes)
    }

    fileprivate func with<T>(_ body: (UnsafePointer<UInt8>) -> T) -> T {
        bytes.withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress!) }
    }
}

/// Why another iPad gave nothing.
package enum LinkFault: Error, Sendable, Equatable {
    /// Never reached, or lost on the way.
    case offline
    /// One of the two doesn't take the other for one of the person's.
    case stranger
    case missing
    case refused
    /// The digits didn't match, or somebody said no.
    case declined
    /// It is letting another iPad in just now.
    case busy

    fileprivate init?(_ fault: TLFault) {
        switch fault {
        case TLFaultNone: return nil
        case TLFaultStranger: self = .stranger
        case TLFaultMissing: self = .missing
        case TLFaultRefused: self = .refused
        case TLFaultDeclined: self = .declined
        case TLFaultBusy: self = .busy
        default: self = .offline
        }
    }
}

/// A value that comes once, from a thread of the link's, to one that waits.
private final class Once<T: Sendable>: Sendable {
    private enum State {
        case empty, came(Result<T, LinkFault>), awaited(CheckedContinuation<Result<T, LinkFault>, Never>), done
    }
    private let state = Mutex(State.empty)

    /// Only the first counts.
    func come(_ result: Result<T, LinkFault>) {
        let waiting = state.withLock { state -> CheckedContinuation<Result<T, LinkFault>, Never>? in
            switch state {
            case .empty:
                state = .came(result)
                return nil
            case .awaited(let waiting):
                state = .done
                return waiting
            case .came, .done: return nil
            }
        }
        waiting?.resume(returning: result)
    }

    var value: T {
        get async throws(LinkFault) {
            try await withCheckedContinuation { continuation in
                let result = state.withLock { state -> Result<T, LinkFault>? in
                    guard case .came(let result) = state else {
                        state = .awaited(continuation)
                        return nil
                    }
                    state = .done
                    return result
                }
                if let result { continuation.resume(returning: result) }
            }.get()
        }
    }
}

/// Handed to C and back as a context. Kept by the callback that is sure to
/// come.
private func hand(_ object: AnyObject) -> UnsafeMutableRawPointer { Unmanaged.passRetained(object).toOpaque() }
private func borrow<T: AnyObject>(_ context: UnsafeMutableRawPointer?, _: T.Type) -> T {
    Unmanaged<T>.fromOpaque(context!).takeUnretainedValue()
}
private func take<T: AnyObject>(_ context: UnsafeMutableRawPointer?, _: T.Type) -> T {
    Unmanaged<T>.fromOpaque(context!).takeRetainedValue()
}

/// The bytes, given back to the link once nothing uses them.
private func data(_ bytes: TLBytes) -> Data {
    guard let start = bytes.bytes else { return Data() }
    guard bytes.count > 0 else {
        tl_bytes_free(bytes)
        return Data()
    }
    return Data(bytesNoCopy: start, count: bytes.count, deallocator: .custom { start, count in
        tl_bytes_free(TLBytes(bytes: start.assumingMemoryBound(to: UInt8.self), count: count))
    })
}

/// A pointer of the link's. The link takes its calls from any thread; what
/// spends one is held under a lock, so it happens once.
private struct Handle: @unchecked Sendable { let pointer: OpaquePointer }

/// What another iPad wants of this one. It is answered once; let go of
/// without, it is told there is no answer.
final class LinkQuestion: @unchecked Sendable {
    enum Answer {
        case files([CloudFile])
        case bytes(Data)
        case missing
    }

    let path: String
    let isList: Bool
    private let handle: Mutex<Handle?>

    fileprivate init(_ question: OpaquePointer) {
        path = String(cString: tl_question_path(question))
        isList = tl_question_is_list(question)
        handle = Mutex(Handle(pointer: question))
    }

    private func spend() -> OpaquePointer? { handle.withLock { $0.take() }?.pointer }

    func answer(_ answer: Answer) {
        guard let question = spend() else { return }
        switch answer {
        case .files(let files):
            let names = files.map { (strdup($0.name)!, $0.tag.map { strdup($0)! }) }
            defer {
                for (name, tag) in names {
                    free(name)
                    free(tag)
                }
            }
            let listed = names.map { TLFile(name: UnsafePointer($0.0), tag: $0.1.map { UnsafePointer($0) }) }
            listed.withUnsafeBufferPointer { tl_answer_files(question, $0.baseAddress, $0.count) }
        case .bytes(let bytes):
            bytes.withUnsafeBytes { tl_answer_bytes(question, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        case .missing: tl_answer_missing(question)
        }
    }

    deinit { if let question = spend() { tl_answer_refused(question) } }
}

/// A new iPad that wants to be let in, and the digits both show. Let go of
/// without an answer, it is turned away.
package final class LinkNewcomer: @unchecked Sendable {
    package let key: LinkKey
    package let code: Int
    private let handle: Mutex<Handle?>

    fileprivate init(_ newcomer: OpaquePointer) {
        key = LinkKey(bytes: LinkKey.filled(32) { tl_newcomer_key(newcomer, $0) })!
        code = Int(tl_newcomer_code(newcomer))
        handle = Mutex(Handle(pointer: newcomer))
    }

    private func spend() -> OpaquePointer? { handle.withLock { $0.take() }?.pointer }

    /// The person says the digits match.
    func letIn(_ shared: CloudKey) {
        guard let newcomer = spend() else { return }
        shared.stored.withUnsafeBytes { tl_newcomer_let_in(newcomer, $0.bindMemory(to: UInt8.self).baseAddress!) }
    }

    package func turnAway() { if let newcomer = spend() { tl_newcomer_turn_away(newcomer) } }

    deinit { turnAway() }
}

/// This iPad on its way in, with the digits to show. Let go of, it is called
/// off.
package final class LinkJoin: @unchecked Sendable {
    package let code: Int
    private let handle: OpaquePointer
    private let shared: Once<Data>

    fileprivate init(code: Int, _ handle: OpaquePointer, _ shared: Once<Data>) {
        self.code = code
        self.handle = handle
        self.shared = shared
    }

    /// The person says the digits match. Waits for the same on the other iPad.
    func confirm() async throws(LinkFault) -> CloudKey {
        tl_join_confirm(handle)
        guard let key = CloudKey(stored: Data(try await shared.value)) else { throw .refused }
        return key
    }

    deinit { tl_join_free(handle) }
}

/// This iPad's end of the connection to the person's others: the one file that
/// names `crates/link`'s C interface (`Docs/Contract.md`, *Structure*).
final class LinkNode: @unchecked Sendable {
    /// Called on the link's own threads.
    struct Host: Sendable {
        let asked: @Sendable (LinkQuestion) -> Void
        let joining: @Sendable (LinkNewcomer) -> Void
        let joined: @Sendable (LinkKey, LinkFault?) -> Void
        let knocked: @Sendable () -> Void
    }

    private final class Box: Sendable {
        let host: Host
        init(_ host: Host) { self.host = host }
    }

    /// `nil` once closed. Nothing is asked of the link but under this lock, and
    /// nothing asked of it waits.
    private let handle: Mutex<Handle?>
    private let box: UnsafeMutableRawPointer

    /// `nil` when the relay's address is no use or the system gives no socket.
    init?(secret: Data, relay: String, shared: CloudKey?, host: Host) {
        let box = hand(Box(host))
        let table = TLHost(
            context: box,
            asked: { context, question in borrow(context, Box.self).host.asked(LinkQuestion(question!)) },
            joining: { context, newcomer in borrow(context, Box.self).host.joining(LinkNewcomer(newcomer!)) },
            joined: { context, key, fault in
                borrow(context, Box.self).host.joined(LinkKey(bytes: Data(bytes: key!, count: 32))!, LinkFault(fault))
            },
            knocked: { context in borrow(context, Box.self).host.knocked() }
        )
        var fault = TLFaultNone
        let opened = secret.withUnsafeBytes { secret in
            Self.with(shared) { tl_link_open(secret.bindMemory(to: UInt8.self).baseAddress!, relay, $0, table, &fault) }
        }
        guard let opened else {
            _ = take(box, Box.self)
            return nil
        }
        handle = Mutex(Handle(pointer: opened))
        self.box = box
    }

    private static func with<T>(_ shared: CloudKey?, _ body: (UnsafePointer<UInt8>?) -> T) -> T {
        guard let stored = shared?.stored else { return body(nil) }
        return stored.withUnsafeBytes { body($0.bindMemory(to: UInt8.self).baseAddress!) }
    }

    /// Ends whatever is under way. No callback comes after it returns.
    func close() async {
        guard let link = handle.withLock({ $0.take() })?.pointer else { return }
        let closed = Once<Void>()
        tl_link_close(link, hand(closed)) { take($0, Once<Void>.self).come(.success(())) }
        try? await closed.value
        _ = take(box, Box.self)
    }

    deinit { handle.withLock { precondition($0 == nil, "a link was let go of while open") } }

    /// Where this iPad is now, for the server to pass on.
    var address: String? {
        handle.withLock { link in link.map { String(decoding: data(tl_link_address($0.pointer)), as: UTF8.self) } }
    }

    /// The app is back in front, where the system may have taken its
    /// connections away.
    func woke() { handle.withLock { link in if let link { tl_link_woke(link.pointer) } } }

    func setOthers(_ others: [(key: LinkKey, address: String?)]) {
        let addresses = others.map { $0.address.flatMap { strdup($0) } }
        defer { addresses.forEach { free($0) } }
        let listed = zip(others, addresses).map { other, address in
            var one = TLOther()
            withUnsafeMutableBytes(of: &one.key) { $0.copyBytes(from: other.key.bytes) }
            one.address = address.map { UnsafePointer($0) }
            return one
        }
        handle.withLock { link in
            guard let link = link?.pointer else { return }
            listed.withUnsafeBufferPointer { tl_link_set_others(link, $0.baseAddress, $0.count) }
        }
    }

    func setShared(_ shared: CloudKey?) {
        handle.withLock { link in
            guard let link = link?.pointer else { return }
            Self.with(shared) { tl_link_set_shared(link, $0) }
        }
    }

    func list(_ folder: String, of key: LinkKey) async throws(LinkFault) -> [CloudFile] {
        let answer = Once<[CloudFile]>()
        handle.withLock { link in
            guard let link = link?.pointer else { return answer.come(.failure(.offline)) }
            key.with { key in
                tl_list(link, key, folder, hand(answer)) { context, fault, files, count in
                    let answer = take(context, Once<[CloudFile]>.self)
                    if let fault = LinkFault(fault) { return answer.come(.failure(fault)) }
                    answer.come(.success(UnsafeBufferPointer(start: files, count: count).map { file in
                        CloudFile(name: String(cString: file.name), tag: file.tag.map { String(cString: $0) })
                    }))
                }
            }
        }
        return try await answer.value
    }

    func read(_ path: String, of key: LinkKey) async throws(LinkFault) -> Data {
        let answer = Once<Data>()
        handle.withLock { link in
            guard let link = link?.pointer else { return answer.come(.failure(.offline)) }
            key.with { key in tl_read(link, key, path, hand(answer)) { came($0, $1, $2) } }
        }
        return try await answer.value
    }

    /// Asks another iPad to let this one in, and brings back the digits.
    func join(_ key: LinkKey) async throws(LinkFault) -> LinkJoin {
        final class Context: Sendable {
            let shown = Once<Int>(), shared = Once<Data>()
        }
        let context = Context()
        let begun = handle.withLock { link -> Handle? in
            guard let link = link?.pointer else { return nil }
            return key.with { key in
                tl_join(link, key, hand(context), { borrow($0, Context.self).shown.come(.success(Int($1))) }) { context, fault, bytes in
                    let context = take(context, Context.self), held = data(bytes)
                    let result: Result<Data, LinkFault> = LinkFault(fault).map { .failure($0) } ?? .success(held)
                    // It ended before there were digits: whoever waits for
                    // those hears why.
                    context.shown.come(.failure(LinkFault(fault) ?? .refused))
                    context.shared.come(result)
                }.map(Handle.init)
            }
        }
        guard let begun = begun?.pointer else { throw .offline }
        do { return LinkJoin(code: try await context.shown.value, begun, context.shared) } catch {
            tl_join_free(begun)
            throw error
        }
    }
}

private func came(_ context: UnsafeMutableRawPointer?, _ fault: TLFault, _ bytes: TLBytes) {
    let answer = take(context, Once<Data>.self), held = data(bytes)
    answer.come(LinkFault(fault).map { .failure($0) } ?? .success(held))
}
