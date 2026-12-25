import SwiftUI
import Testing
@testable import TNEditor
@testable import TNLibrary
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// What a lock puts on the screen: that all of it fits at every size, and that
/// a cover coming and going never lets the page through.
@Suite("Locked notebooks: the screens", .serialized)
@MainActor
struct LockScreensTests {
    private static let sizes = [CGSize(width: 834, height: 1194), CGSize(width: 1194, height: 834), CGSize(width: 390, height: 844), CGSize(width: 834, height: 560), CGSize(width: 320, height: 834)]
    private static let texts: [DynamicTypeSize] = [.large, .xxxLarge, .accessibility5]
    private static let long = "Cell respiration and photosynthesis, lecture 4 of the spring term"

    private static let owners: [OwnerKind] = [.face(isOff: false), .face(isOff: true), .touch(isOff: false), .touch(isOff: true), .passcode, .none]
    private static let faults: [OwnerAnswer?] = [nil, .canceled, .failed, .interrupted, .noPasscode]
    private static let requests: [LockRequest] = [Self.long, "Notes"].flatMap { name in
        [.open, .lock, .takeOff, .delete(1), .delete(12), .export(1), .export(12), .stayOpen].map { LockRequest(what: $0, name: name) }
    }

    private func desk(_ kind: OwnerKind = .face(isOff: false)) -> LockDesk { LockDesk(locks: NotebookLocks(), owner: ScriptedOwner(kind: kind)) }

    // MARK: Words

    @Test("Every window says what is locked, what to do and how to get out, in few words, with the likeliest first")
    func words() {
        for request in Self.requests {
            for owner in Self.owners {
                for fault in Self.faults {
                    let face = LockFace(request, after: fault, owner: owner), at = "\(request.what) \(owner) \(String(describing: fault))"
                    #expect(!face.title.isEmpty && face.words.count < 130 && face.words.hasSuffix("."), "\(at): \(face.words)")
                    #expect((1...4).contains(face.choices.count) && face.choices.last?.act == .cancel, "\(at)")
                    #expect(Set(face.choices.map(\.title)).count == face.choices.count, "\(at)")
                    // Nothing claims more than a lock does.
                    for claim in ["encrypt", "secure", "protect", "safe", "private", "password"] { #expect(!(face.title + face.words).replacingOccurrences(of: request.name, with: "").lowercased().contains(claim), "\(at)") }
                    let cover = LockFace(over: request.name, after: fault, owner: owner)
                    #expect(!cover.choices.contains { $0.act == .cancel } && !cover.choices.isEmpty && !cover.hasAgain, "\(at)")
                }
            }
        }
        #expect(LockFace(LockRequest(what: .export(2)), after: .canceled, owner: .face(isOff: false)).choices.map(\.title) == ["Use Face ID", "Use passcode", "Leave them out", "Cancel"])
        #expect(LockFace(LockRequest(what: .open, name: "Notes"), after: .canceled, owner: .face(isOff: true)).choices.map(\.title) == ["Use passcode", "Cancel"])
        #expect(LockAgain.allCases.map(\.title) == ["At once", "After 5 minutes", "After 15 minutes", "When the app closes"])
    }

    // MARK: Fit

    @Test("The window is no taller than what it says and fits every width and size of text, with nothing under 44 points")
    func windowFits() async throws {
        for request in Self.requests {
            for (owner, fault) in [(OwnerKind.face(isOff: false), OwnerAnswer?.some(.failed)), (.none, .noPasscode)] {
                let desk = desk(owner), window = LockDesk.Window(request: request, fault: request.what == .lock && owner != .none ? nil : fault)
                for (width, text) in [(400, DynamicTypeSize.large), (390, .large), (320, .xxxLarge), (390, .accessibility5), (320, .accessibility5)] {
                    let size = OrganizeFitTests.size(of: LockSheet(window: window, desk: desk).content, width: CGFloat(width), text: text)
                    #expect(size.width <= CGFloat(width) + 0.5 && size.height > 200, "\(request.what) \(text) at \(width): \(size)")
                    if text == .large { #expect(size.height < 420, "\(request.what) at \(width): \(size)") }
                }
            }
        }
        let workspace = Workspace()
        for request in [Self.requests[0], Self.requests[1], Self.requests[6]] {
            for (width, text) in [(400, DynamicTypeSize.large), (320, .accessibility5)] {
                let desk = desk(), sheet = LockSheet(window: LockDesk.Window(request: request, fault: request.what == .lock ? nil : .failed), desk: desk).content
                let height = OrganizeFitTests.size(of: sheet, width: CGFloat(width), text: text).height
                let screen = try LaidOutScreen(sheet.frame(width: CGFloat(width)), in: workspace, size: CGSize(width: CGFloat(width), height: height), typeSize: text)
                let faults = try await screen.faults()
                #expect(faults.isEmpty, "\(request.what) \(text) at \(width): \(faults)")
                screen.close()
            }
        }
    }

    @Test("The cover over a notebook fits every window and size of text, in light and dark, with its words clear of Home and its buttons 44 points tall")
    func coverFits() async throws {
        let workspace = Workspace()
        workspace.lockDesk.use(ScriptedOwner(answers: [.failed]))
        for size in Self.sizes {
            for text in Self.texts {
                for theme in [Theme.slate, .slateDark] where theme == .slate || text == .large {
                    let cover = LockScreen(notebook: NotebookID(), name: Self.long, safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0), safeTop: 24, isOut: true) {}
                    let screen = try LaidOutScreen(cover, in: workspace, size: size, typeSize: text, theme: theme)
                    let faults = try await screen.faults()
                    #expect(faults.isEmpty, "\(text) at \(size): \(faults)")
                    let labels = try await screen.elements().filter(\.isButton).map(\.label)
                    if !text.isAccessibilitySize { #expect(labels.contains("Home") && labels.contains("Use Face ID") && labels.contains("Use passcode"), "\(labels)") }
                    screen.close()
                }
            }
        }
    }

    // MARK: On the screens there are

    /// A library with a locked notebook in it, one of a long name, and an open
    /// one.
    private func withLibrary(_ body: (Workspace, NotebookID, String) async throws -> Void) async throws {
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        let workspace = Workspace(), store = workspace.library.store
        workspace.lockDesk.use(ScriptedOwner())
        let name = "Locked \(UUID().uuidString.prefix(4)) \(Self.long)"
        let item = try await store.createNotebook(named: name, in: ""), id = try #require(item.notebookID)
        _ = try await workspace.library.tree()
        try await workspace.library.setLocked(id, true)
        await workspace.browser.reload()
        var failure: (any Error)?
        do { try await body(workspace, id, item.relativePath) } catch { failure = error }
        for tab in workspace.tabs { await workspace.close(tabID: tab.id) }
        try? await store.deletePermanently(try await store.trash(at: item.relativePath))
        UserDefaults.standard.removeObject(forKey: "tn.lock")
        if let failure { throw failure }
    }

    @Test("Home says a notebook is locked where it says when another was changed, in every arrangement and as a grid or a list")
    func home() async throws {
        try await withLibrary { workspace, _, _ in
            let before = workspace.browser.options
            defer { workspace.browser.options = before }
            for layout in LibraryPresentation.allCases {
                workspace.browser.options.presentation = layout
                for size in Self.sizes.prefix(3) {
                    let screen = try LaidOutScreen(RootView(), in: workspace, size: size)
                    let labels = try await screen.elements().map(\.label)
                    #expect(labels.contains { $0.contains("Locked ") && $0.localizedCaseInsensitiveContains("locked") }, "\(layout) at \(size): \(labels)")
                    screen.close()
                }
            }
        }
    }

    @Test("A locked tab has its cover and nothing else of the editor, at every size; opened, the editor is there and the cover is not")
    func tab() async throws {
        try await withLibrary { workspace, id, path in
            let editor = try #require(await workspace.open(path: path, name: "Notes"))
            try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
            await workspace.lockDesk.lockNow(id)
            for size in Self.sizes.prefix(3) {
                let screen = try LaidOutScreen(RootView(), in: workspace, size: size)
                try await Task.sleep(for: .seconds(1))
                let shut = try await screen.elements(), labels = shut.map(\.label)
                #expect(labels.contains { $0.hasSuffix("is locked") } && labels.contains("Use Face ID"), "\(size): \(labels)")
                #expect(!labels.contains { $0.contains("Page 1") || $0 == "Undo" || $0 == "Pen" }, "\(size): \(labels)")
                await workspace.lockDesk.openFront()
                try await Task.sleep(for: .seconds(1))
                let opened = try await screen.elements().map(\.label)
                #expect(!opened.contains { $0.hasSuffix("is locked") } && opened.count > labels.count, "\(size): \(opened)")
                await workspace.lockDesk.lockNow(id)
                screen.close()
            }
        }
    }

    @Test("Review with nothing but a locked deck says so and offers it, and Settings has how long one stays open, at every size and the largest text")
    func reviewAndSettings() async throws {
        try await withLibrary { workspace, id, _ in
            let store = workspace.library.store, line = ElementDrawing(ink: strokeDrawing(strokes: 1), layers: [])
            try await store.keep(Flashcard(question: line, answer: line, page: nil, made: 1), in: id)
            await workspace.cards.reload()
            let desk = workspace.cards, isAlone = desk.decks.isEmpty
            #expect(desk.locked.map(\.id).contains(id))
            for text in [DynamicTypeSize.large, .accessibility5] {
                for size in Self.sizes.prefix(3) {
                    var screen = try LaidOutScreen(ReviewView(desk: desk), in: workspace, size: size, typeSize: text)
                    var faults = try await screen.faults()
                    #expect(faults.isEmpty, "Review at \(size), \(text): \(faults)")
                    let labels = try await screen.elements().map(\.label)
                    if isAlone, text == .large { #expect(labels.contains("Your cards are locked") && labels.contains { $0.hasPrefix("Review Locked ") }, "\(labels)") }
                    screen.close()
                    screen = try LaidOutScreen(HomeSettingsPage(), in: workspace, size: size, typeSize: text)
                    faults = try await screen.faults()
                    #expect(faults.isEmpty, "Settings at \(size), \(text): \(faults)")
                    // Below the fold of a low window.
                    let isThere = try await screen.elements().contains { $0.label.contains("Lock again") }
                    #expect(isThere || text != .large || size.height < 1_000)
                    screen.close()
                }
                let side = try LaidOutScreen(
                    ReviewSide(desk: desk, sit: { _ in }, list: { _ in }, make: { _ in }, unlock: { _ in }), in: workspace, size: CGSize(width: ReviewView.side, height: 620), typeSize: text
                )
                let faults = try await side.faults()
                #expect(faults.isEmpty, "the side at \(text): \(faults)")
                side.close()
            }
        }
    }

    @Test("Locked with a sheet up over it, all of it is behind the cover and the sheet is there afterwards; left from there, the sheet goes too")
    func veil() async throws {
        try await withLibrary { workspace, id, path in
            _ = try #require(await workspace.open(path: path, name: "Notes"))
            let window = try #require((UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first { $0.windowLevel == .normal })
            let root = try #require(window.rootViewController), sheet = UIViewController()
            workspace.scene = window.windowScene
            root.present(sheet, animated: false)
            try await waitUntil { root.presentedViewController === sheet }
            for _ in 0..<2 {
                await workspace.lockDesk.lockNow(id)
                #expect(workspace.isVeiled && workspace.veil?.notebook == id && root.presentedViewController === sheet)
                #expect(window.windowScene?.windows.contains { $0.windowLevel == .alert + 1 && !$0.isHidden } == true)
                await workspace.lockDesk.openFront()
                #expect(!workspace.isVeiled && root.presentedViewController === sheet, "what is half made in it is kept")
            }
            await workspace.lockDesk.lockNow(id)
            workspace.leaveVeiled()
            #expect(!workspace.isVeiled && workspace.activeTabID == nil)
            try await waitUntil { root.presentedViewController == nil }
            try await Task.sleep(for: .milliseconds(400))
        }
    }

    // MARK: Frame by frame

    /// How green `window` is, as it is on the screen in this frame: the page
    /// has a green sheet on it, and the cover and Home have nothing green.
    private static func green(in window: UIWindow) -> Double {
        let size = CGSize(width: 60, height: 80), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
        }
        guard let picture = image.cgImage else { return -1 }
        var bytes = [UInt8](repeating: 0, count: 60 * 80 * 4)
        let context = CGContext(data: &bytes, width: 60, height: 80, bitsPerComponent: 8, bytesPerRow: 240, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(picture, in: CGRect(origin: .zero, size: size))
        var sum = 0.0
        for pixel in stride(from: 0, to: bytes.count, by: 4) { sum += max(0, Double(bytes[pixel + 1]) - Double(max(bytes[pixel], bytes[pixel + 2]))) / 255 }
        return sum / Double(60 * 80)
    }

    /// What is on the screen in every frame of `time`.
    @MainActor private final class Frames {
        private var link: CADisplayLink?
        private(set) var seen: [Double] = []
        private let look: () -> Double

        init(_ look: @escaping () -> Double) {
            self.look = look
            link = CADisplayLink(target: self, selector: #selector(tick))
            link?.add(to: .main, forMode: .common)
        }

        @objc private func tick() { seen.append(look()) }
        /// After `time`, and once six have been seen, which a busy Mac can
        /// take longer over.
        func stop(after time: Duration) async throws -> [Double] {
            try await Task.sleep(for: time)
            for _ in 0..<500 where seen.count < 6 { try await Task.sleep(for: .milliseconds(10)) }
            return stop()
        }

        func stop() -> [Double] {
            link?.invalidate()
            link = nil
            return seen
        }
    }

    @Test("Locking and opening, frame by frame: the page goes and comes once, with no frame of it while it is locked")
    func neverFlashes() async throws {
        try await withLibrary { workspace, id, path in
            let green = RGBA8(red: 0x10, green: 0xE0, blue: 0x30, alpha: 0xFF)
            let editor = try #require(await workspace.open(path: path, name: "Notes"))
            try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
            try editor.notebook.insertLayer(Layer(
                id: LayerID(), transform: .unitSquare(to: PageRect(x: 30, y: 60, width: 550, height: 640)), payload: .sticky(StickyNote(width: 550, height: 640, color: green)), raised: 1
            ), on: editor.currentPageID)
            let screen = try LaidOutScreen(RootView(), in: workspace, size: CGSize(width: 834, height: 1194))
            defer { screen.close() }
            let look = { Self.green(in: screen.window) }
            /// Once nothing on it moves any more.
            @MainActor func still() async throws -> Double {
                var last = -1.0, same = 0
                for _ in 0..<300 where same < 5 {
                    let now = look()
                    same = now == last && now > 0.05 ? same + 1 : 0
                    last = now
                    try await Task.sleep(for: .milliseconds(20))
                }
                return last
            }
            let page = try await still()
            try #require(page > 0.05, "the page is on the screen: \(page)")
            for round in 0..<3 {
                var frames = Frames(look)
                await workspace.lockDesk.lockNow(id)
                var seen = try await frames.stop(after: .milliseconds(700))
                #expect(seen.count > 5 && seen.last! < 0.002, "round \(round), locking: \(seen)")
                #expect(zip(seen, seen.dropFirst()).allSatisfy { $1 <= $0 + 0.004 }, "round \(round), it comes back while locking: \(seen)")
                // Locked, nothing of it, whatever goes on around the cover.
                frames = Frames(look)
                screen.window.setNeedsLayout()
                workspace.scenePhaseChanged(.inactive)
                try await Task.sleep(for: .milliseconds(200))
                seen = frames.stop()
                #expect(seen.allSatisfy { $0 < 0.002 }, "round \(round), locked: \(seen)")
                frames = Frames(look)
                await workspace.lockDesk.openFront()
                try await Task.sleep(for: .milliseconds(900))
                seen = frames.stop()
                // A pixel on an edge can come back a shade off.
                #expect(abs(try await still() - page) < 0.00001, "round \(round), opened: \(seen)")
                #expect(zip(seen, seen.dropFirst()).allSatisfy { $1 >= $0 - 0.004 }, "round \(round), it goes and comes while opening: \(seen)")
            }
            // Out to Home and back to it, locked: never the page.
            await workspace.lockDesk.lockNow(id)
            workspace.lockDesk.use(ScriptedOwner(answers: [.canceled]))
            try await Task.sleep(for: .milliseconds(500))
            var frames = Frames(look)
            workspace.showLibrary()
            try await Task.sleep(for: .milliseconds(900))
            workspace.activeTabID = id
            try await Task.sleep(for: .milliseconds(900))
            var seen = frames.stop()
            #expect(seen.allSatisfy { $0 < 0.004 }, "to Home and back: \(seen)")
            // Another tab in front of it, and back.
            frames = Frames(look)
            workspace.activeTabID = nil
            workspace.activeTabID = id
            workspace.showLibrary()
            try await Task.sleep(for: .milliseconds(900))
            seen = frames.stop()
            #expect(seen.allSatisfy { $0 < 0.004 }, "turned round: \(seen)")
        }
    }

    @Test("Over every sheet, the app switcher has a lock and no page from the moment the app is left, and not while the system's own question is up")
    func switcher() async throws {
        try await withLibrary { workspace, id, path in
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            var isAsking = false
            let shield = SwitcherShield { _ in workspace.hidesInSwitcher } isAsking: { isAsking } theme: { .slate }
            shield.raise(over: scene)
            #expect(!shield.isUp(over: scene), "at Home there is nothing to hide")
            _ = try #require(await workspace.open(path: path, name: "Notes"))
            isAsking = true
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            #expect(!shield.isUp(over: scene))
            isAsking = false
            NotificationCenter.default.post(name: UIScene.willDeactivateNotification, object: scene)
            #expect(shield.isUp(over: scene) && workspace.library.locks.isOpen(id))
            let levels = scene.windows.filter { !$0.isHidden }.map(\.windowLevel)
            #expect(levels.max() == .alert + 2, "over everything")
            NotificationCenter.default.post(name: UIScene.didActivateNotification, object: scene)
            #expect(!shield.isUp(over: scene))
            try await Task.sleep(for: .milliseconds(400))
        }
    }
}
