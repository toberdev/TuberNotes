/// Where a `-TNWriting` shot opens: which page of the notebook, from 1, and
/// how far along. `card` is the lasso round the page's ink and Writing
/// pressed.
struct WritingShot: Equatable {
    let page: Int
    let showsCard: Bool

    init?(_ words: String) {
        let parts = words.split(separator: ",")
        guard let first = parts.first, let page = Int(first), page > 0 else { return nil }
        self.page = page
        showsCard = parts.dropFirst().contains("card")
    }
}

#if DEBUG
import CoreGraphics
import Foundation
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNNotebook

/// The notebook the pictures of Writing are taken of: made-up handwriting,
/// left as a hurried person leaves it, on the papers and round the things
/// there is to go wrong with.
@MainActor
enum WritingShots {
    static let name = "Cell biology"

    typealias Work = @MainActor (Notebook, PageID) async throws -> Void

    private static let notes = ["mitosis makes 2 cells", "each has the same dna", "prophase then metaphase", "then anaphase and telophase", "", "meiosis makes 4", "with half the dna"]

    private static var pages: [(paper: DrawnPaper, ink: Ink)] {
        typealias H = HandwrittenSamples
        func ink(_ pieces: [H.Piece]) -> Ink { Ink(strokes: pieces.map(\.stroke)) }
        func oval(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double) -> H.Piece {
            H.drawing((0...24).map { CGPoint(x: x + rx * cos(Double($0) / 24 * 2.05 * .pi), y: y + ry * sin(Double($0) / 24 * 2.05 * .pi)) })
        }
        let list = ["1. Buy slides and dye", "2. Ask about the lab", "  - which bench", "  - what to bring", "3. Read page 41"]
        let dense = (0..<12).map { n in ["the membrane is thin and lets water through", "salt moves out until both sides are even", "a pump in the wall puts it back again"][n % 3] }
        var figure = H.messy(["The cell has a wall"], seed: 4, at: CGPoint(x: 90, y: 110))
        figure += [oval(230, 260, 110, 80), oval(215, 270, 30, 24), H.drawing([CGPoint(x: 390, y: 235), CGPoint(x: 330, y: 245), CGPoint(x: 270, y: 262)])]
        figure += H.messy(["wall"], by: H.Hand(name: "label", size: 8), mess: .none, seed: 4, at: CGPoint(x: 396, y: 238))
        figure += H.messy(["and a nucleus inside it"], seed: 6, at: CGPoint(x: 90, y: 420))
        return [
            (.blank, ink(H.messy(notes, by: .everyday, mess: .bad, seed: 5, at: CGPoint(x: 80, y: 130)))),
            (.lined, ink(H.messy(notes, by: .everyday, mess: .usual, seed: 11, at: CGPoint(x: 80, y: 168), gap: 24 / 9))),
            (.dotted, ink(H.messy(list, by: .joined, mess: .bad, seed: 7, at: CGPoint(x: 80, y: 150)))),
            (.blank, ink(figure)),
            (.lined, ink(H.messy(dense, by: .everyday, mess: .usual, seed: 21, at: CGPoint(x: 60, y: 120), gap: 4.4))),
            (.blank, Ink(strokes: [oval(300, 300, 120, 90).stroke, oval(300, 300, 40, 90).stroke, H.drawing([CGPoint(x: 150, y: 480), CGPoint(x: 300, y: 420), CGPoint(x: 460, y: 480)]).stroke])),
            (.blank, H.formula("x=\\frac{-b\\pm\\sqrt{b^2-4ac}}{2a}", by: H.Hand(name: "board", size: 15), at: CGPoint(x: 90, y: 200))),
        ]
    }

    static func seed(into library: Library, page: @MainActor (_ path: String, _ work: Work) async throws -> Void) async throws {
        let store = library.store
        guard try await !store.list(folder: "").contains(where: { $0.name == name }) else { return }
        let made = try await store.createNotebook(named: name, in: "")
        try await page(made.relativePath) { notebook, first in
            var last = first
            for (paper, ink) in pages {
                last = try await notebook.addPage(at: .after(last), geometry: .letter, paper: .drawn(PageTemplate(paper)))
                notebook.windowChanged(to: [last])
                while notebook.state(of: last)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
                notebook.inkChanged(on: last, ink)
            }
            notebook.deletePage(first)
        }
    }

    static func stage(in workspace: Workspace) async {
        guard let shot = LaunchScene.current.writing,
              let made = try? await workspace.library.store.list(folder: "").first(where: { $0.name == name }) else { return }
        await workspace.open(path: made.relativePath, name: made.name)
        guard let editor = workspace.activeTab?.editor else { return }
        guard await editor.readyToPose() else { return }
        editor.selectLasso()
        if editor.navigatorPages.indices.contains(shot.page - 1) { _ = editor.scroll(to: editor.navigatorPages[shot.page - 1].id) }
        guard shot.showsCard else { return }
        try? await Task.sleep(for: .seconds(1.5))
        editor.poseSelectionWriting()
    }
}
#endif
