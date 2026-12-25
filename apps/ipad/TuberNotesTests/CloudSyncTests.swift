import Foundation
import Synchronization
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TNSync
@testable import TuberNotes

@Suite("Backup and sync in the app") @MainActor
struct CloudSyncTests {
    @Test("Every preference is carried by a backup, but for the backup's own and what is this iPad's alone")
    func everyPreferenceIsCarried() {
        let carried = CarriedSettings.keys(of: Workspace().app)
        #expect(carried == Set(ContractChecker.preferenceKeys).subtracting(["tn.cloud", "tn.reminder", "tn.calendars", "tn.lock", "tn.present", "tn.spotlight", "tn.windows"]))
    }

    @Test("A setting that has not changed goes out in the bytes it came in, and one from later is refused")
    func settingsAreStable() async throws {
        let workspace = Workspace()
        let settings = CarriedSettings(app: workspace.app)
        let first = await settings.shared(as: [:])
        // The same values, written another way.
        let spaced = first.mapValues { data in
            (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)).flatMap {
                try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed, .prettyPrinted])
            } ?? data
        }
        #expect(await settings.shared(as: spaced) == spaced)
        #expect(await settings.take(first) == Set(first.keys))
        #expect(await settings.take(["tn.theme": Data(#"{"preset":{"_0":"a theme from later"}}"#.utf8), "tn.pages": Data("[]".utf8)]).isEmpty)
    }

    @Test("A notebook opens after a change going into it, and one that is open is left shut out of")
    func theGateHolds() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("cloud-gate-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        let library = Library(store: try LibraryStore(base: base))
        let made = try await library.store.createNotebook(named: "Notes", in: "")
        let id = made.notebookID!
        let order = Mutex<[String]>([])
        async let merged: Void? = library.whileClosed(id) {
            try await Task.sleep(for: .milliseconds(80))
            order.withLock { $0.append("merged") }
        }
        try await Task.sleep(for: .milliseconds(20))
        guard case .opened(let notebook) = await library.checkout(made.relativePath) else {
            Issue.record("the notebook did not open")
            return
        }
        order.withLock { $0.append("opened") }
        #expect(try await merged != nil)
        #expect(order.withLock { $0 } == ["merged", "opened"])
        #expect(try await library.whileClosed(id) { true } == nil)

        // Renamed by another iPad while it is open, it is still this one.
        _ = try await library.store.rename(at: made.relativePath, to: "New name")
        try await library.refreshIdentities()
        #expect(library.followMoves() == ["Notes.tubernotes": "New name.tubernotes"])
        guard case .alreadyOpen(id) = await library.checkout("New name.tubernotes") else {
            Issue.record("the renamed notebook opened twice")
            return
        }
        _ = await notebook.close()
        library.release("New name.tubernotes")
        #expect(try await library.whileClosed(id) { true } == true)
        let pdf = try #require(await library.pdf(of: id))
        #expect(pdf.starts(with: Data("%PDF".utf8)))
        let board = try await library.store.createWhiteboard(named: "Ideas", in: "")
        let boards = try #require(await library.pdf(of: board.notebookID!))
        #expect(boards.starts(with: Data("%PDF".utf8)))
    }
}
