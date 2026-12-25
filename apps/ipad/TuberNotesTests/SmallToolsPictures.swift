import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNCanvas
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Pictures of the ruler, the eyedropper and the read only sign for a person to look at, drawn in
/// the test's own window. Written only when `TN_PICTURES` names a folder, as
/// `RingPressPictures` are.
@Suite("Pictures: the small tools", .enabled(if: ProcessInfo.processInfo.environment["TN_PICTURES"] != nil))
@MainActor
final class SmallToolsPictures: HostingSuite {
    private static let sizes = ["portrait": CGSize(width: 834, height: 1210), "landscape": CGSize(width: 1210, height: 834), "narrow": CGSize(width: 390, height: 844)]
    private let orange = RGBA8(red: 0xC9, green: 0x6A, blue: 0x1B, alpha: 0xFF)

    private func save(_ view: UIView, _ name: String) throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["TN_PICTURES"]))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let image = UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
        }
        try #require(image.pngData()).write(to: folder.appendingPathComponent("\(name).png"))
    }

    /// A page with a slope, a box and a leaf on it, in a window of `size`.
    private func page(_ size: CGSize, _ appearance: PageAppearance, ruler: Bool) throws -> (PagedCanvasController, UIWindow) {
        let reporter = RecordingReporter()
        let runtime = hosted(reporter)
        let window = try #require(runtime.view.window)
        window.frame = CGRect(origin: .zero, size: size)
        window.layoutIfNeeded()
        runtime.apply(CanvasEnvironment(
            tool: .pen(testPen), theme: appearance.isDark ? .slateDark : .slate, appearance: appearance, isRulerOut: ruler
        ))
        let pages = descriptors(1)
        runtime.setPages(pages, seq: StructureSeq(1), answering: nil)
        let leaf = InkEngine.defaults(.brush, color: orange).width(mm: 5)
        var ink = Ink(strokes: [
            InkStroke.drawn(testPen, through: (0..<30).map { CGPoint(x: 80 + Double($0) * 15, y: 520) }),
        ])
        for line in 0..<14 {
            ink.strokes.append(InkStroke.drawn(leaf, through: (0..<20).map { step in
                let along = Double(step) / 19
                return CGPoint(x: 230 + Double(line) * 9 + along * 90, y: 420 - along * 240 + sin(along * .pi) * Double(line - 7) * 6)
            }))
        }
        runtime.installContent(.editable(id: pages[0].id, ink: ink, layers: [imageLayer(x: 180, y: 160, width: 260, height: 280)], composite: nil, inkSeq: InkSeq(1)))
        runtime.view.layoutIfNeeded()
        return (runtime, window)
    }

    @Test("The ruler at 24 degrees with a line along it, light and dark, in three windows, and upside down")
    func ruler() throws {
        for (name, size) in Self.sizes {
            for appearance in [PageAppearance.light, .dark] {
                let (runtime, window) = try page(size, appearance, ruler: true)
                let ruler = try #require(runtime.ruler)
                ruler.turn(to: 24)
                let page = try #require(runtime.currentPageID), canvas = try #require(runtime.canvases[page])
                let place = try #require(runtime.placeOnGlass(of: page)), edge = ruler.ruler
                func onPage(_ far: CGFloat) -> CGPoint {
                    let glass = CGPoint(x: edge.measuredMiddle.x + edge.along.dx * far, y: edge.measuredMiddle.y + edge.along.dy * far)
                    return CGPoint(x: (glass.x - place.origin.x) / place.zoom, y: (glass.y - place.origin.y) / place.zoom)
                }
                commitStroke(on: canvas, from: onPage(-edge.length * 0.4), to: onPage(edge.length * 0.3))
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                try save(window, "ruler-\(name)-\(appearance.isDark ? "dark" : "light")")
                if name == "portrait", !appearance.isDark {
                    ruler.land(1, at: CGPoint(x: edge.middle.x - 200, y: edge.middle.y))
                    ruler.land(2, at: CGPoint(x: edge.middle.x + 200, y: edge.middle.y))
                    for step in 0...100 {
                        let turn = Double(step) / 100 * 1.9 * .pi / 2
                        ruler.move(1, to: CGPoint(x: edge.middle.x - 200 * cos(turn), y: edge.middle.y - 200 * sin(turn)))
                        ruler.move(2, to: CGPoint(x: edge.middle.x + 200 * cos(turn), y: edge.middle.y + 200 * sin(turn)))
                        ruler.follow()
                    }
                    try save(window, "ruler-turned-round")
                }
                _ = runtime.retireAll()
            }
        }
    }

    /// The whole window, over a notebook of the test's own in the test app's
    /// own library, which is put away after.
    @Test("A notebook open to read only and the menu it is turned on in, light and dark, in three windows, and with the largest words")
    func reading() async throws {
        let workspace = Workspace()
        let store = workspace.library.store, title = "Leaves \(UUID().uuidString.prefix(4))"
        let made = try await store.createNotebook(named: title, in: "")
        let editor = try #require(await workspace.open(path: made.id, name: title))
        try await waitUntil { editor.notebook.state(of: editor.currentPageID)?.content != nil }
        var ink = Ink()
        for row in 0..<6 {
            let line = (0..<30).map { step in CGPoint(x: 80 + Double(step) * 15, y: 140 + Double(row) * 60 + sin(Double(step)) * 8) }
            ink.strokes.append(InkStroke.drawn(testPen, through: line))
        }
        editor.binding.inkChanged(on: editor.currentPageID, ink)
        // The canvas is told of the ink it did not draw itself.
        editor.undo()
        editor.redo()
        for (name, size) in Self.sizes {
            for isDark in [false, true] {
                for words in name == "narrow" ? [DynamicTypeSize.large, .accessibility5] : [.large] {
                    let shown = "\(name)-\(isDark ? "dark" : "light")\(words == .large ? "" : "-large-words")"
                    let theme = isDark ? Theme.slateDark : .slate
                    let window = show(RootView().environment(workspace).dynamicTypeSize(words), size, isDark)
                    for isReading in [false, true] {
                        editor.setReading(isReading)
                        try await Task.sleep(for: .seconds(1.2))
                        try save(window, "\(isReading ? "reading" : "writing")-\(shown)")
                    }
                    window.isHidden = true
                    let menu = show(
                        DocumentMenu(editor: editor, name: title, folder: "Notebooks", leave: { _ in }, close: {})
                            // As its popover holds it.
                            .macaronDenseText()
                            .background(theme.chrome.color)
                            .environment(workspace).environment(\.macaron, theme).environment(\.glassMetrics, .editor).dynamicTypeSize(words),
                        CGSize(width: min(size.width, 360), height: size.height), isDark
                    )
                    try await Task.sleep(for: .seconds(0.5))
                    try save(menu, "reading-menu-\(shown)")
                    menu.isHidden = true
                }
            }
        }
        editor.setReading(false)
        await workspace.close(tabID: editor.notebookID)
        try await store.deletePermanently(try await store.trash(at: made.id))
    }

    private func show(_ view: some View, _ size: CGSize, _ isDark: Bool) -> UIWindow {
        let window = UIWindow(windowScene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first!)
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = isDark ? .dark : .light
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
        return window
    }

    @Test("The eyedropper's loupe and card, light and dark, in three windows, and the card out of the way at the foot")
    func eyedropper() throws {
        for (name, size) in Self.sizes {
            for appearance in [PageAppearance.light, .dark] {
                let (runtime, window) = try page(size, appearance, ruler: false)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                let picture = try #require(runtime.pictureShown())
                let overlay = UIHostingController(rootView: EyedropperPicture(picture: picture).environment(\.macaron, appearance.isDark ? .slateDark : .slate))
                overlay.view.backgroundColor = .clear
                overlay.view.frame = window.bounds
                window.rootViewController?.view.addSubview(overlay.view)
                overlay.view.layoutIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                try save(window, "eyedropper-\(name)-\(appearance.isDark ? "dark" : "light")")
                overlay.view.removeFromSuperview()
                _ = runtime.retireAll()
            }
        }
    }
}

/// The overlay as `EditorView` lays it out, over a picture and no editor.
private struct EyedropperPicture: View {
    let picture: CanvasPicture

    var body: some View {
        EyedropperOverlay(picture: picture, clear: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0)) { _ in }
            .ignoresSafeArea()
    }
}
