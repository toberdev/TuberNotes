#if DEBUG
import CoreGraphics
import Foundation
import TNLibrary
import TNModel
import TNNotebook
import UIKit

/// `-TNMany <n>`: about that many more notebooks in folders, as a library
/// brought over from another app has, each with something on its first page:
/// handwriting, a slide with a photo on it, or a whiteboard. What Home does
/// with a few hundred shows only with a few hundred.
@MainActor
enum ManyShots {
    /// The folders, with how many of a hundred notebooks each has.
    private static let folders: [(path: String, share: Int)] = [
        ("Biology", 2), ("Biology/Lectures", 14), ("Biology/Quizzes", 4), ("Biology/Review", 1), ("Chemistry", 24), ("Physics", 18),
        ("Psychology", 12), ("Statistics", 9), ("Mandarin", 7), ("Sociology", 5), ("Planning", 4),
    ]

    private static let words = [
        ["mitosis makes 2 cells", "each has the same dna", "prophase then metaphase", "then anaphase and telophase", "", "meiosis makes 4", "with half the dna"],
        ["1. Buy slides and dye", "2. Ask about the lab", "  - which bench", "  - what to bring", "3. Read page 41"],
        ["the membrane is thin and lets water through", "salt moves out until both sides are even", "a pump in the wall puts it back again"],
    ]

    static func seed(_ count: Int, into library: Library, page: @MainActor (_ path: String, _ work: WritingShots.Work) async throws -> Void) async throws {
        let store = library.store
        let had = Set(try await store.listTree(under: "").map(\.relativePath))
        for (path, _) in folders where !had.contains(path) {
            _ = try await store.createFolder(named: LibraryStore.displayName(ofPath: path), in: LibraryPath.parent(of: path))
        }
        let hands = words.enumerated().map { n, words in
            Ink(strokes: HandwrittenSamples.messy(words + words.reversed() + words, by: .everyday, mess: .usual, seed: UInt64(5 + n), at: CGPoint(x: 70, y: 120), gap: 3).map(\.stroke))
        }
        let slides = (0..<3).map(slide)
        var n = 0
        for (path, share) in folders {
            let name = LibraryStore.displayName(ofPath: path)
            for number in 1...max(1, count * share / 100) where !had.contains(LibraryPath.join(path, "\(name) \(number).tubernotes")) {
                n += 1
                let made = n % 3 == 2
                    ? try await store.createWhiteboard(named: "\(name) \(number)", in: path)
                    : try await store.createNotebook(named: "\(name) \(number)", in: path, paper: n % 2 == 0 ? .lined : .blank)
                let turn = n
                try await page(made.relativePath) { notebook, first in
                    if turn % 3 == 1 { try await notebook.importPDF(slides[turn / 3 % slides.count]) }
                    guard turn % 3 != 1 else { return }
                    // Its own strokes: a stroke is one thing in a library, in
                    // the last notebook it was written to.
                    notebook.inkChanged(on: first, Ink(strokes: hands[turn / 3 % hands.count].strokes.map { $0.renewed(at: $0.created) }))
                }
            }
        }
    }

    /// A slide as a lecturer exports one: a photo over most of it.
    private static func slide(_ n: Int) -> Data {
        let size = CGSize(width: 1600, height: 1000)
        let photo = UIGraphicsImageRenderer(size: size).image { context in
            for row in 0..<100 {
                for column in 0..<160 {
                    // macaron: one-off a photo in a PDF, which has colors of its own
                    UIColor(hue: Double((row * 7 + column * 3 + n * 40) % 100) / 100, saturation: 0.5, brightness: 0.6 + Double((row * column) % 40) / 100, alpha: 1).setFill()
                    context.fill(CGRect(x: column * 10, y: row * 10, width: 10, height: 10))
                }
            }
        }
        return UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            ("Lecture \(n + 1)" as NSString).draw(at: CGPoint(x: 48, y: 48), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 40)])
            photo.draw(in: CGRect(x: 48, y: 130, width: 516, height: 320))
            ("What a lecture has on its first page" as NSString).draw(at: CGPoint(x: 48, y: 480), withAttributes: [.font: UIFont.systemFont(ofSize: 22)])
        }
    }
}

extension LibraryView {
    /// `-TNHomeTour <steps>`: Home put through moves by script, with the time
    /// between them to the millisecond, so a recording of one that is
    /// interrupted needs no hands. The steps are parted by commas: a number
    /// waits that long, `open:<name>` taps that folder's card, `go:<path>`
    /// its row in the sidebar, `note:<name>` a notebook's cover, `back`
    /// leaves the folder, `home` the notebook, and `documents` and
    /// `favorites` go there. A space in a name is written `_`. The banner says
    /// when it is over.
    func tour(_ steps: String) async {
        while LaunchScene.current.seed, !workspace.isSeeded { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .seconds(3))
        for step in steps.split(separator: ",").map(String.init) {
            guard !Task.isCancelled else { return }
            if let wait = Int(step) {
                try? await Task.sleep(for: .milliseconds(wait))
                continue
            }
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init), name = (parts.last ?? "").replacingOccurrences(of: "_", with: " ")
            switch parts[0] {
            case "open": if let folder = browser.displayed.first(where: { $0.kind == .folder && $0.name == name }) { tap(folder) }
            case "go": if let folder = try? await workspace.library.store.listTree(under: "").first(where: { $0.relativePath == name }) { openFolder(folder) }
            case "note": if let note = browser.displayed.first(where: { $0.kind == .notebook && $0.name == name }) { openNotebook(note) }
            case "back": browser.back()
            case "home": workspace.showLibrary()
            case "documents": browser.showDocuments()
            case "favorites": browser.section = .favorites
            default: break
            }
        }
        workspace.banner = "The tour is over"
    }
}
#endif
