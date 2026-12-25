import Foundation
import Synchronization
import Testing
@testable import TNFormat
@testable import TNLibrary
@testable import TNModel
@testable import TNSync

/// iPads on one account, each with a library and a real connection, and the
/// server faked.
@Suite("Sync between iPads", .timeLimit(.minutes(2)))
struct LinkStorageTests {
    private let site = FakeSite()

    /// Signed in, and let in by `old` as two people tapping would.
    private func add(_ new: LinkediPad, by old: LinkediPad) async throws {
        try await new.signIn()
        await #expect(throws: CloudFault.unapproved) { try await new.sync() }
        try await old.sync()
        let join = try await new.link.join(old.key)
        let newcomer = try #require(await old.newcomers.first { _ in true })
        #expect(newcomer.code == join.code && newcomer.key == new.key)
        try await old.link.letIn(newcomer)
        try await new.link.confirm(join)
    }

    private func pair() async throws -> (LinkediPad, LinkediPad) {
        let a = try await LinkediPad("A", site), b = try await LinkediPad("B", site)
        try await a.signIn()
        try await a.sync()
        try await add(b, by: a)
        return (a, b)
    }

    private func close(_ pads: LinkediPad...) async { for pad in pads { await pad.link.close() } }

    @Test("A new iPad is let in and has the notebooks, ink and pictures, and changes go both ways")
    func syncsBothWays() async throws {
        let a = try await LinkediPad("A", site), b = try await LinkediPad("B", site)
        let notes = try await a.library.createNotebook(named: "Notes", in: "")
        let first = try await a.pad.draw(in: "Notes.tubernotes")
        let picture = Data((0..<3_000_000).map { UInt8($0 % 251) }), asset = AssetRef(id: AssetID(), format: .heic)
        try await a.library.space.writeAsset(picture, asset, of: notes.notebookID!)
        try await a.signIn()
        try await a.sync()
        #expect(a.status.isLetIn && a.status.others.isEmpty && a.status.email == FakeSite.email)

        try await add(b, by: a)
        let report = try await b.sync()
        #expect(report.incomplete.isEmpty && !report.isShort)
        #expect(try await b.pad.strokes(in: "Notes.tubernotes") == [first])
        #expect(try await b.library.space.readAsset(asset, of: notes.notebookID!) == picture)

        let second = try await b.pad.draw(in: "Notes.tubernotes")
        try await b.sync()
        try await a.sync()
        #expect(try await a.pad.strokes(in: "Notes.tubernotes") == [first, second])
        await close(a, b)
    }

    @Test("Another iPad learns of a new one when that one tries")
    func hearsOfTheNewOne() async throws {
        let a = try await LinkediPad("A", site), b = try await LinkediPad("B", site)
        try await a.signIn()
        try await a.sync()
        try await b.signIn()
        await #expect(throws: CloudFault.unapproved) { try await b.sync() }
        async let join = b.link.join(a.key)
        _ = await a.knocks.first { _ in true }
        try await a.sync()
        let newcomer = try #require(await a.newcomers.first { _ in true })
        #expect(newcomer.code == (try await join).code)
        newcomer.turnAway()
        await close(a, b)
    }

    @Test("Saying the digits don't match keeps the new iPad out")
    func turnsAway() async throws {
        let a = try await LinkediPad("A", site), b = try await LinkediPad("B", site)
        try await a.signIn()
        try await a.sync()
        try await b.signIn()
        await #expect(throws: CloudFault.unapproved) { try await b.sync() }
        try await a.sync()
        let join = try await b.link.join(a.key)
        try #require(await a.newcomers.first { _ in true }).turnAway()
        await #expect(throws: LinkFault.declined) { try await b.link.confirm(join) }
        await #expect(throws: CloudFault.unapproved) { try await b.sync() }
        await close(a, b)
    }

    @Test("Changes wait in the mailbox for an iPad that is away, sealed, and are taken away once it has them")
    func waitsInTheMailbox() async throws {
        let (a, b) = try await pair()
        _ = try await a.library.createNotebook(named: "Chemistry", in: "")
        try await a.sync()
        try await b.sync()
        try await a.sync()
        #expect(!site.letters.keys.contains { $0.hasPrefix("Notes/") }, "nothing waits: both have it all")

        await b.link.close()
        let stroke = try await a.pad.draw(in: "Chemistry.tubernotes")
        _ = try await a.library.createNotebook(named: "Biology", in: "")
        try await a.sync()
        await a.link.close()
        let letters = site.letters
        #expect(letters.keys.contains { $0.hasPrefix("Notes/") })
        for letter in letters.values {
            #expect(CloudKey.isSealed(letter))
            for name in ["Chemistry", "Biology"] { #expect(letter.range(of: Data(name.utf8)) == nil) }
        }

        let report = try await b.sync()
        #expect(report.incomplete.isEmpty && !report.isShort)
        #expect(try await b.pad.strokes(in: "Chemistry.tubernotes") == [stroke])
        #expect(try await b.pad.names == ["Biology.tubernotes", "Chemistry.tubernotes"])
        try await a.sync()
        #expect(!site.letters.keys.contains { $0.hasPrefix("Notes/") }, "it has them now")
        await close(a, b)
    }

    @Test("Syncing again with nothing new sends nothing to the mailbox")
    func staysQuiet() async throws {
        let (a, b) = try await pair()
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.sync()
        try await b.sync()
        await b.link.close()
        try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        // It reads back what it left, once.
        try await a.sync()
        site.forgetTraffic()
        try await a.sync()
        #expect(site.requests == ["GET account", "PUT device", "GET mailbox"], "\(site.requests)")
        await close(a)
    }

    @Test("A notebook with a new picture waits until both iPads are open, and the rest does not")
    func pictureWaits() async throws {
        let (a, b) = try await pair()
        let notes = try await a.library.createNotebook(named: "Notes", in: "")
        _ = try await a.library.createNotebook(named: "Other", in: "")
        try await a.sync()
        try await b.sync()
        await b.link.close()

        let picture = Data(repeating: 7, count: 5000), asset = AssetRef(id: AssetID(), format: .heic)
        try await a.library.space.writeAsset(picture, asset, of: notes.notebookID!)
        let here = try await a.pad.draw(in: "Notes.tubernotes"), there = try await a.pad.draw(in: "Other.tubernotes")
        try await a.sync()
        await a.link.close()
        let report = try await b.sync()
        #expect(report.incomplete == [notes.notebookID!])
        #expect(try await b.pad.strokes(in: "Notes.tubernotes").isEmpty)
        #expect(try await b.pad.strokes(in: "Other.tubernotes") == [there])

        try await a.sync()
        #expect(try await b.sync().incomplete.isEmpty)
        #expect(try await b.pad.strokes(in: "Notes.tubernotes") == [here])
        #expect(try await b.library.space.readAsset(asset, of: notes.notebookID!) == picture)
        await close(a, b)
    }

    @Test("What one iPad wrote reaches a third through the second")
    func passesOn() async throws {
        let (a, b) = try await pair()
        let c = try await LinkediPad("C", site)
        try await add(c, by: a)
        try await c.sync()
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        let stroke = try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        try await b.sync()
        await a.link.close()
        site.state.withLock { $0.mailbox = [:] }
        #expect(try await c.sync().incomplete.isEmpty)
        #expect(try await c.pad.strokes(in: "Notes.tubernotes") == [stroke])
        await close(b, c)
    }

    @Test("A removed iPad is signed out, and the others no longer answer it")
    func removes() async throws {
        let (a, b) = try await pair()
        try await a.sync()
        try await b.sync()
        try await a.link.remove(b.key)
        #expect(a.status.others.isEmpty)
        await #expect(throws: CloudFault.signedOut) { try await b.sync() }
        await #expect(throws: (any Error).self) { try await b.link.list(CloudPath.devices) }
        // The password alone doesn't bring it back.
        try await b.signIn()
        await #expect(throws: CloudFault.unapproved) { try await b.sync() }
        await close(a, b)
    }

    @Test("A library put back to an earlier state takes in what came after, and nothing is lost")
    func survivesGoingBack() async throws {
        let (a, b) = try await pair()
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        let first = try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        try await b.sync()
        let scratch = try Scratch("earlier")
        let earlier = scratch.root.appendingPathComponent("Library")
        try FileManager.default.copyItem(at: a.library.base, to: earlier)
        let second = try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        try await b.sync()
        await a.link.close()

        let back = try await LinkediPad("A", site, restored: earlier, onto: a)
        let old = await back.library.space.writer
        let third = try await back.pad.draw(in: "Notes.tubernotes")
        try await back.sync()
        #expect(await back.library.space.writer != old)
        #expect(try await back.pad.strokes(in: "Notes.tubernotes") == [first, second, third])
        try await b.sync()
        #expect(try await b.pad.strokes(in: "Notes.tubernotes") == [first, second, third])
        await close(back, b)
    }

    @Test("A full mailbox stops nothing, and is filled once there is room")
    func survivesAFullMailbox() async throws {
        let (a, b) = try await pair()
        _ = try await a.library.createNotebook(named: "Notes", in: "")
        try await a.sync()
        try await b.sync()
        await b.link.close()
        let early = try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        let kept = site.letters.keys.filter { $0.hasPrefix("Notes/") }
        site.state.withLock { $0.isFull = true }
        let stroke = try await a.pad.draw(in: "Notes.tubernotes")
        try await a.sync()
        #expect(!kept.isEmpty && Set(kept).isSubset(of: site.letters.keys), "what was there stays")
        site.state.withLock { $0.isFull = false }
        try await a.sync()
        await a.link.close()
        try await b.sync()
        #expect(try await b.pad.strokes(in: "Notes.tubernotes") == [early, stroke])
        await close(b)
    }

    @Test("With the server out of reach nothing listens, and the next run goes on")
    func survivesTheServerGoing() async throws {
        let (a, b) = try await pair()
        site.state.withLock { $0.isDown = true }
        // The first answer is the one that counts: the waits between tries are
        // the transport's.
        let run = Task { try await a.sync() }
        try await Task.sleep(for: .milliseconds(200))
        site.state.withLock { $0.isDown = false }
        _ = try await run.value
        try await b.sync()
        await close(a, b)
    }

    @Test("Signing out forgets the keys and takes the iPad off the account")
    func signsOut() async throws {
        let (a, b) = try await pair()
        await b.link.signOut()
        for name in LinkStorage.Secret.all { #expect(b.pad.secrets.secret(named: name) == nil) }
        try await a.sync()
        #expect(a.status.others.isEmpty)
        await close(a)
    }

    @Test("Deleting the account asks for its password")
    func deletes() async throws {
        let (a, b) = try await pair()
        await #expect(throws: SiteFault.wrongPassword) { try await a.link.deleteAccount(password: "no") }
        try await a.link.deleteAccount(password: FakeSite.password)
        await #expect(throws: CloudFault.signedOut) { try await b.sync() }
        #expect(site.letters.isEmpty)
        await close(b)
    }

    @Test("Going on without the others makes a new key and takes them off")
    func startsOver() async throws {
        let a = try await LinkediPad("A", site), b = try await LinkediPad("B", site)
        try await a.signIn()
        try await a.sync()
        await a.link.close()
        try await b.signIn()
        await #expect(throws: CloudFault.unapproved) { try await b.sync() }
        try await b.link.startOver()
        try await b.sync()
        #expect(b.status.isLetIn && b.status.others.isEmpty)
        await #expect(throws: CloudFault.signedOut) { try await a.sync() }
        await close(b)
    }

    @Test("A wrong password is told apart, and an address is a host alone")
    func readsTheServer() async throws {
        let a = try await LinkediPad("A", site)
        await #expect(throws: SiteFault.wrongPassword) {
            try await LinkStorage.signIn(site.site, email: FakeSite.email, password: "no", name: "iPad", a.pad.secrets)
        }
        #expect(!LinkStorage.isSignedIn(a.pad.secrets))
        for bad in ["", "https://example.com", "example.com/api", "someone@example.com", "example.com?a"] {
            #expect(Site(host: bad, transport: site) == nil, "\(bad)")
        }
        #expect(Site(host: "example.com:8443", transport: site)?.signUpPage.absoluteString == "https://example.com:8443/sign-up")
    }
}
