import Foundation
import Observation
import TNAssistant
import TNCore
import TNLibrary
import TNSync
import UIKit

/// The person's TuberNotes account on this iPad: signing in and out, the
/// other iPads on it, and letting one in. `CloudSync` runs the sync itself.
@MainActor @Observable
final class AccountDesk {
    /// How far letting this iPad in has come.
    enum Joining: Equatable {
        case reaching(LinkStorage.Other)
        /// The person has said yes here, and not yet there.
        case waiting(LinkStorage.Other)

        var other: LinkStorage.Other {
            switch self { case .reaching(let other), .waiting(let other): other }
        }
    }

    private(set) var status = LinkStorage.Status()
    private(set) var joining: Joining?
    private(set) var isWorking = false
    /// What went wrong with what the person last did here.
    var problem: String?

    @ObservationIgnored weak var cloud: CloudSync?
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let secrets = Keychain.Cloud()
    @ObservationIgnored private let host: String
    /// Where an account is made; `nil` in a build that knows of no server.
    let signUpPage: URL?
    @ObservationIgnored private var link: LinkStorage?
    /// A link on its way out. This iPad has one name to the others, so the next
    /// waits for it.
    @ObservationIgnored private var closing: Task<Void, Never>?
    @ObservationIgnored private var check: NumberCheck?
    @ObservationIgnored private var knocked = Date.distantPast

    init(library: Library, isTest: Bool) {
        self.library = library
        host = isTest ? "" : Bundle.main.object(forInfoDictionaryKey: "TNSite") as? String ?? ""
        signUpPage = Site(host: host, transport: URLSessionCloudTransport())?.signUpPage
    }

    private var site: Site? { Site(host: host, transport: cloud?.transport ?? URLSessionCloudTransport()) }

    // MARK: The link

    func storage() async throws -> LinkStorage {
        await closing?.value
        if let link { return link }
        guard let site, LinkStorage.isSignedIn(secrets) else { throw CloudFault.signedOut }
        let made = LinkStorage(
            library: library.store, secrets: secrets, site: site, name: cloud?.record.deviceName ?? "iPad",
            events: LinkStorage.Events(
                status: { [weak self] status in Task { @MainActor in self?.status = status } },
                joining: { [weak self] newcomer in Task { @MainActor in await self?.ask(about: newcomer) } },
                joined: { [weak self] _, isLetIn in Task { @MainActor in self?.joined(isLetIn) } },
                knocked: { [weak self] in Task { @MainActor in self?.lookAgain() } }
            )
        )
        link = made
        return made
    }

    /// Leaves for the others what they lack. One that was only just let in, or
    /// let this one in, is asked again in a moment.
    func post() async throws {
        guard let link else { return }
        try await link.post()
        guard await link.isEarly else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.link === link { self?.cloud?.runNow(.tuberNotes) }
        }
    }

    /// The next run makes another, as the person now has it set up.
    func letGo() {
        guard let old = link else { return }
        link = nil
        let before = closing
        closing = Task {
            await before?.value
            await old.close()
        }
    }

    func cameForward() { if let link { Task { await link.woke() } } }

    /// The app was put away.
    func wentBack() async { await link?.close() }

    /// Somebody tried who may have joined the account since the last run.
    private func lookAgain() {
        guard knocked.timeIntervalSinceNow < -3 else { return }
        knocked = Date()
        cloud?.runNow(.tuberNotes)
    }

    // MARK: Signing in and out

    /// One thing the person asked for, with what went wrong if it did.
    private func attempt(_ work: () async throws -> Void) async -> Bool {
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            try await work()
            return true
        } catch {
            TNLog.event(.cloud, "the account: \(error)")
            problem = Self.words(for: error)
            return false
        }
    }

    func signIn(email: String, password: String) async {
        guard let site, let cloud else { return }
        _ = await attempt {
            try await LinkStorage.signIn(site, email: email, password: password, name: cloud.record.deviceName, secrets)
            await cloud.connected(CloudRecord.Connection(kind: .tuberNotes, syncs: true))
        }
    }

    func signOut() async {
        let link = try? await storage()
        self.link = nil
        await link?.signOut()
        status = LinkStorage.Status()
        problem = nil
    }

    /// Answers whether it is gone.
    func delete(password: String) async -> Bool {
        let isGone = await attempt { try await storage().deleteAccount(password: password) }
        if problem == Self.words(for: SiteFault.wrongPassword) { problem = "That isn't the account's password." }
        if isGone { await cloud?.disconnect(.tuberNotes) }
        return isGone
    }

    func remove(_ other: LinkStorage.Other) async { _ = await attempt { try await storage().remove(other.key) } }

    func startOver() async {
        if await attempt({ try await storage().startOver() }) { cloud?.runNow(.tuberNotes) }
    }

    // MARK: Letting an iPad in

    /// Asks `other` to let this one in.
    func join(_ other: LinkStorage.Other) async {
        guard joining == nil else { return }
        joining = .reaching(other)
        defer { joining = nil }
        let isIn = await attempt {
            let link = try await storage()
            let join = try await link.join(other.key)
            let check = NumberCheck()
            guard await check.ask(join.code, "Does the other iPad show the same number?", yes: "Yes", no: "No") else { return }
            joining = .waiting(other)
            try await link.confirm(join)
        }
        if isIn, status.isLetIn { cloud?.runNow(.tuberNotes) }
    }

    private func ask(about newcomer: LinkNewcomer) async {
        guard let link, let name = status.others.first(where: { $0.key == newcomer.key })?.name else { return }
        let check = NumberCheck()
        self.check = check
        let isLetIn = await check.ask(
            newcomer.code, "“\(name)” wants to sync with this iPad. Tap Sync if it shows the same number.", yes: "Sync", no: "Cancel"
        )
        if self.check === check { self.check = nil }
        guard isLetIn else { return newcomer.turnAway() }
        do { try await link.letIn(newcomer) } catch { cloud?.app?.say(Self.words(for: error)) }
    }

    /// The new iPad has the key, or gave up while this one was still asking.
    private func joined(_ isLetIn: Bool) {
        check?.callOff()
        if isLetIn { cloud?.runNow(.tuberNotes) }
    }

    static func words(for error: any Error) -> String {
        switch error {
        case SiteFault.wrongPassword: "That email address and password don't match an account."
        case SiteFault.tooManyTries: "There were too many tries. Try again in 15 minutes."
        case SiteFault.tooManyiPads(let most): "The account already has \(most) iPads. Remove one on another iPad."
        case let fault as CloudFault: CloudWords.fault(fault, .tuberNotes)
        case LinkFault.offline, LinkFault.stranger: "The other iPad can't be reached. Open TuberNotes on it and try again."
        case LinkFault.declined: "The other iPad didn't add this one."
        case LinkFault.busy: "The other iPad is adding another one. Try again when it's done."
        default: "Something went wrong. Try again."
        }
    }
}

/// The six digits two iPads show, and the person's word that they match: the
/// system's own alert, over whatever is in front.
@MainActor
private final class NumberCheck {
    private var answer: CheckedContinuation<Bool, Never>?
    private weak var alert: UIAlertController?

    private static func digits(_ code: Int) -> String {
        let all = String(format: "%06d", code)
        return "\(all.prefix(3)) \(all.suffix(3))"
    }

    /// False when there is nothing to show it over.
    func ask(_ code: Int, _ message: String, yes: String, no: String) async -> Bool {
        guard var top = UIApplication.shared.sceneInFront?.keyWindow?.rootViewController else { return false }
        while let over = top.presentedViewController, !over.isBeingDismissed { top = over }
        let alert = UIAlertController(title: Self.digits(code), message: message, preferredStyle: .alert)
        let allow = UIAlertAction(title: yes, style: .default) { [weak self] _ in self?.end(true) }
        alert.addAction(UIAlertAction(title: no, style: .cancel) { [weak self] _ in self?.end(false) })
        alert.addAction(allow)
        alert.preferredAction = allow
        self.alert = alert
        return await withCheckedContinuation { continuation in
            answer = continuation
            top.present(alert, animated: true)
        }
    }

    private func end(_ isYes: Bool) {
        answer?.resume(returning: isYes)
        answer = nil
    }

    func callOff() {
        guard answer != nil else { return }
        alert?.dismiss(animated: true)
        end(false)
    }
}
