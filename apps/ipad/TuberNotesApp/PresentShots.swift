/// What a `-TNPresent` shot opens, over made-up slides that are presented.
enum PresentShot: String {
    /// Only the page, or all of it, with My notes; and everything, without.
    case page, whole, everything
    /// The laser in hand and drawing round a word.
    case laser
    /// The bar's choices open, in a window with no room for the column.
    case choosing
    /// Home in front, and the capsule that goes on over it.
    case away
    /// What the other screen has, over half of this one.
    case screen
    /// My notes covered, as while this screen is recorded.
    case captured

    var mode: PresentMode {
        switch self {
        case .everything: .everything
        case .whole, .screen: .wholePage
        case .page, .laser, .choosing, .away, .captured: .page
        }
    }
}

#if DEBUG
import CoreGraphics
import Foundation
import SwiftUI
import TNEditor
import TNLibrary
import TNModel
import TNNotebook

/// Three made-up slides with something written beside two of them.
@MainActor
enum PresentShots {
    static let name = "Tides"

    private static let slides: [(lines: [String], beside: [String])] = [
        (["Why there are tides", "", "the moon pulls the near side", "more than the far side"], ["ask who has seen a spring tide", "two minutes, no more"]),
        (["Twice a day", "", "high water every 12 h 25 min"], ["the globe is on the desk"]),
        (["What to remember", "", "moon, sun, and the shape", "of the coast"], []),
    ]

    static func seed(into library: Library, page: @MainActor (_ path: String, _ work: WritingShots.Work) async throws -> Void) async throws {
        let store = library.store
        guard try await !store.list(folder: "").contains(where: { $0.name == name }) else { return }
        let made = try await store.createNotebook(named: name, in: "")
        try await page(made.relativePath) { notebook, first in
            var last = first
            for (n, slide) in slides.enumerated() {
                if n > 0 {
                    last = try await notebook.addPage(at: .after(last), geometry: .letter, paper: .drawn(PageTemplate(.lined)))
                    notebook.windowChanged(to: [last])
                    while notebook.state(of: last)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
                }
                notebook.inkChanged(on: last, ink(slide.lines, at: CGPoint(x: 80, y: 120), seed: UInt64(50 + n)))
                guard !slide.beside.isEmpty, await notebook.takeUpAside(of: last) != nil else { continue }
                notebook.asideChanged(beside: last, ink(slide.beside, at: CGPoint(x: 40, y: 34), seed: UInt64(60 + n)))
            }
        }
    }

    private static func ink(_ lines: [String], at origin: CGPoint, seed: UInt64) -> Ink {
        Ink(strokes: HandwrittenSamples.messy(lines, by: .everyday, mess: .usual, seed: seed, at: origin, gap: 24 / 9).map(\.stroke))
    }

    static func stage(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.present,
              let made = try? await workspace.library.store.list(folder: "").first(where: { $0.name == name }),
              let editor = await workspace.open(path: made.relativePath, name: made.name), await editor.readyToPose()
        else { return }
        workspace.present.choose(shot.mode)
        workspace.present.showNotes(true)
        workspace.present.begin(editor.notebookID)
        try? await Task.sleep(for: .seconds(1.5))
        switch shot {
        case .away: workspace.showLibrary()
        case .laser:
            editor.setLaser(on: true)
            editor.poseLaser(round: CGPoint(x: 190, y: 215), width: 260, height: 60)
        case .page, .whole, .everything, .choosing, .screen, .captured: break
        }
    }
}

/// The other screen's own view over half of this window, which a simulator has
/// no second screen to put it on.
struct SecondScreenShot: View {
    @Environment(Workspace.self) private var workspace

    var body: some View {
        if let notebook = workspace.present.session?.notebook, let editor = workspace.tabs.first(where: { $0.id == notebook })?.editor {
            GeometryReader { room in
                Page(editor: editor)
                    .frame(width: room.size.width / 2)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }

    private struct Page: UIViewRepresentable {
        let editor: EditorViewModel

        func makeUIView(context: Context) -> UIView { editor.audienceView(frames: 60) }
        func updateUIView(_ view: UIView, context: Context) {}
    }
}
#endif
