import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What floats over a page, opened and closed faster than the screen is drawn:
/// the page has room for what is up, and for nothing that is gone.
@Suite("What floats over the page", .serialized)
@MainActor
struct FloatingPanelTests {
    private enum Up: Hashable { case nothing, calendars, elements }

    /// What the page and the foot were told to make room for.
    private struct Room: Equatable {
        let left, right, bottom, foot: CGFloat
        let zoomWindow: CGRect?
    }

    private struct Standing: Hashable {
        let up: Up
        let hasPages: Bool
        let isReading: Bool
    }

    private func runtime(in controller: UIViewController?) -> PagedCanvasController? {
        (controller as? PagedCanvasController) ?? controller?.children.lazy.compactMap(runtime(in:)).first
    }

    @Observable final class Model {
        var value = 0
        var height: CGFloat = 40
    }

    private struct Told: View {
        let model: Model
        let tell: (Int) -> Void, measure: (CGFloat) -> Void
        @State private var second = 0
        @State private var third = 0
        @State private var fourth = 0

        /// One change that brings on another and another before the frame is
        /// made, as a panel that goes takes the toolbar's line along. `onChange`
        /// of the sum is told the first two and never the last.
        var body: some View {
            Color.clear.frame(width: 40, height: model.height).onHeight(measure)
                .onChange(of: model.value) { second = $1 }
                .onChange(of: second) { third = $1 }
                .onChange(of: third) { fourth = $1 }
                .onDrawn(with: model.value + second + third + fourth, tell)
        }
    }

    @Test("What is kept from what is drawn is what was drawn last, however often it changes in a frame")
    func lastDrawn() async throws {
        let model = Model()
        var values: [Int] = [], heights: [CGFloat] = []
        let screen = try LaidOutScreen(Told(model: model) { values.append($0) } measure: { heights.append($0) }, in: Workspace(), size: CGSize(width: 300, height: 300))
        try await waitUntil { values == [0] && heights == [40] }
        for value in 1...40 {
            withAnimation(value % 3 == 0 ? .default : nil) {
                model.value = value
                model.height = CGFloat(40 + value)
            }
            // Drawn at once, or when the screen next is.
            if value % 2 == 0 { screen.window.layoutIfNeeded() } else { try await Task.sleep(for: .milliseconds(value % 20)) }
            if value % 5 == 0 {
                try await Task.sleep(for: .milliseconds(600))
                #expect(values.last == 4 * value && heights.last == CGFloat(40 + value), "\(value): \(values)")
            }
        }
        #expect(values == values.sorted() && Set(values).count == values.count, "each once: \(values)")
        screen.close()
    }

    @Test("In any order and as fast as can be, one of them is up at the end, and the page has room for that one", arguments: [CGSize(width: 1_194, height: 834), CGSize(width: 834, height: 1_194)])
    func anyOrder(_ size: CGSize) async throws {
        let workspace = Workspace(), store = workspace.library.store, title = "Planner \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "", geometry: .letter, paper: TemplateStyle.calendarWeek.template)
        let opened = await workspace.open(path: made.id, name: title), slot = workspace.toolbarSlot
        let editor = try #require(opened)
        workspace.toolbarSlot = .top
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        let screen = try LaidOutScreen(RootView(), in: workspace, size: size)
        try await waitUntil { runtime(in: screen.window.rootViewController)?.canvases[editor.currentPageID] != nil }
        let canvases = try #require(runtime(in: screen.window.rootViewController)), canvas = try #require(canvases.canvases[editor.currentPageID])

        /// Once nothing has moved for a while.
        func settled() async throws -> (Standing, Room, Set<String>) {
            var last: Room?, same = 0
            for _ in 0..<300 where same < 12 {
                try await Task.sleep(for: .milliseconds(20))
                let now = Room(
                    left: canvas.chromeInsets.left, right: canvas.chromeInsets.right, bottom: canvas.chromeInsets.bottom,
                    foot: editor.footCover, zoomWindow: canvases.zoomWindowPlace
                )
                same = now == last ? same + 1 : 0
                last = now
            }
            let labels = Set(try await screen.elements().map(\.label))
            let up: Up = labels.contains("Go to today") ? .calendars : labels.isDisjoint(with: ["Search elements", "Stop searching"]) ? .nothing : .elements
            return (Standing(up: up, hasPages: workspace.isPagesOpen, isReading: editor.isReading), try #require(last), labels)
        }

        // Each by itself first, with time to get there.
        var room: [Standing: Room] = [:]
        for (hasPages, isReading) in [(false, false), (true, false), (true, true), (false, true)] {
            workspace.isPagesOpen = hasPages
            if editor.isReading != isReading { workspace.perform(.readOnly) }
            // The elements are away while it is open to read only.
            for up in isReading ? [Up.nothing, .calendars] : [.nothing, .elements, .calendars] {
                if up != .nothing { workspace.perform(up == .calendars ? .calendars : .insert(.elements)) }
                let (standing, now, labels) = try await settled()
                try #require(standing == Standing(up: up, hasPages: hasPages, isReading: isReading), "\(standing), \(labels.sorted())")
                room[standing] = now
            }
            workspace.perform(.calendars)
            _ = try await settled()
        }
        workspace.perform(.readOnly)
        #expect(Set(room.values.map(\.right)).count + Set(room.values.map(\.bottom)).count > 3, "they take room: \(room)")

        var dice = HandwrittenSamples.Dice(UInt64(size.width))
        for round in 0..<30 {
            var done: [String] = []
            for _ in 0..<Int.random(in: 2...9, using: &dice) {
                switch Int.random(in: 0..<10, using: &dice) {
                case 0, 1: workspace.perform(.calendars); done.append("calendars")
                case 2, 3: workspace.perform(.insert(.elements)); done.append("elements")
                case 4: workspace.startFinding(); done.append("find")
                case 5: workspace.find.close(); done.append("find away")
                case 6: editor.setZoomWindow(out: true); done.append("zoom")
                case 7: editor.setZoomWindow(out: false); done.append("zoom away")
                case 8: workspace.perform(.readOnly); done.append("read only")
                default: workspace.isPagesOpen.toggle(); done.append("pages")
                }
                // Drawn at once, and so twice and more in one frame, or some
                // way into the next few.
                switch Int.random(in: 0..<4, using: &dice) {
                case 0, 1: screen.window.layoutIfNeeded(); done.append("|")
                case 2: try await Task.sleep(for: .milliseconds(Int.random(in: 1...30, using: &dice)))
                default: break
                }
            }
            let (standing, now, labels) = try await settled()
            let floating = [standing.up != .nothing, editor.showsZoomWindow, workspace.find.notebook != nil].filter { $0 }.count
            #expect(floating <= 1, "round \(round), \(size): \(done): \(standing), zoom \(editor.showsZoomWindow), find \(workspace.find.notebook != nil)")
            #expect(now == room[standing], "round \(round), \(size): \(done): \(standing) \(labels.count)")
        }
        screen.close()
        workspace.toolbarSlot = slot
        workspace.isPagesOpen = false
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try await store.deletePermanently(try await store.trash(at: made.relativePath))
    }
}
