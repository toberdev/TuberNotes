import Testing
import TNCore
import TNModel
import UIKit
@testable import TNCanvas

/// A page still sliding when the Pencil comes down (`Docs/Contract.md`, *Only
/// a finger or a pointer turns a page*).
@Suite("Canvas: the Pencil on a sliding page", .serialized)
@MainActor
final class PencilLandingTests: HostingSuite {
    /// The runtime part of the way from its first page to its second.
    private func sliding(_ reporter: RecordingReporter, _ scrolling: PageScrolling) async throws -> (PagedCanvasController, [PageID]) {
        let runtime = hosted(reporter, scrolling: scrolling)
        let pages = descriptors(3)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        for page in pages { installBlank(page.id, on: runtime) }
        let from = runtime.restingOffset(at: 0), to = runtime.restingOffset(at: 1)
        runtime.scrollView.setContentOffset(to, animated: true)
        try await waitUntil { !runtime.isResting(at: from) }
        try #require(runtime.scrollView.isScrollAnimating && !runtime.isResting(at: to))
        return (runtime, pages.map(\.id))
    }

    @Test("A page in a slot is at its place before the first point, and is the current one", arguments: [0, 1])
    func slot(landing: Int) async throws {
        let reporter = RecordingReporter()
        let (runtime, pages) = try await sliding(reporter, PageScrolling(direction: .horizontal, turning: .onePage))
        let canvas = try #require(runtime.canvases[pages[landing]])
        canvas.toolLands()
        #expect(runtime.isResting(at: runtime.restingOffset(at: landing)))
        penDown(on: canvas)
        try await Task.sleep(for: .milliseconds(400))
        #expect(runtime.isResting(at: runtime.restingOffset(at: landing)))
        #expect(canvas.isStrokeInFlight)
        penUp(on: canvas)
        #expect(runtime.currentPageID == pages[landing])
        #expect(runtime.canvases[pages[2]] != nil || landing == 0)
        _ = runtime.retireAll()
    }

    @Test("A strip stops where it is")
    func strip() async throws {
        let reporter = RecordingReporter()
        let (runtime, pages) = try await sliding(reporter, PageScrolling(direction: .vertical, turning: .continuous))
        try #require(runtime.canvases[pages[0]]).toolLands()
        let stopped = runtime.scrollView.contentOffset
        try await Task.sleep(for: .milliseconds(400))
        #expect(runtime.isResting(at: stopped))
        #expect(!runtime.isResting(at: runtime.restingOffset(at: 1)))
        _ = runtime.retireAll()
    }
}
