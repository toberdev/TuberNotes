import SQLite3
import SwiftUI
import TNLibrary
import Testing
@testable import TuberNotes

@Suite("A library a newer build wrote", .serialized)
@MainActor
struct NewerLibraryTests {
    @Test("It isn't opened, it isn't touched, and the app has words for it at every size")
    func refused() throws {
        let base = URL.temporaryDirectory.appending(path: "newer-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(AppDesk.opened(at: base) != nil, "one of this build's opens")
        let file = try #require(try FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: nil).first { $0.pathExtension == "tnspace" })
        var handle: OpaquePointer?
        #expect(sqlite3_open(file.path, &handle) == SQLITE_OK)
        #expect(sqlite3_exec(handle, "UPDATE meta SET value = 99 WHERE key = 'schema'", nil, nil, nil) == SQLITE_OK)
        #expect(sqlite3_close(handle) == SQLITE_OK)
        let before = try Data(contentsOf: file)
        #expect(AppDesk.opened(at: base) == nil)
        #expect(try Data(contentsOf: file) == before)

        for (width, size) in [(1194.0, DynamicTypeSize.large), (390, .large), (320, .accessibility5)] {
            let host = UIHostingController(rootView: NewerLibraryView().environment(\.dynamicTypeSize, size))
            #expect(host.sizeThatFits(in: CGSize(width: width, height: 834)).height <= 834)
        }
    }
}
