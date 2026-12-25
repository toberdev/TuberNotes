#if DEBUG
import CoreGraphics
import Foundation
import TNEditor
import TNFormat
import TNLibrary
import TNModel
import TNNotebook
import TNRender
import UIKit

/// The notebooks the search's pictures are taken of: two in handwriting, one
/// typed, a PDF, a whiteboard, and one in the trash that must not be found.
/// What they say is `HandwrittenSamples`', so it is written as a hand writes
/// it and read as one is.
@MainActor
enum FindShots {
    private static let calculus: [[String]] = [
        ["Infinite series", "a series is a sum of a sequence", "partial sums tell you where it goes", "limit of s n if it exists"],
        ["Geometric series", "a plus a r plus a r squared", "converges when r is less than 1", "sum is a over 1 minus r"],
        ["Divergence test", "if the terms do not go to zero", "the series can not converge", "zero alone proves nothing"],
        ["Integral test", "f must be positive and decreasing", "compare the area with the sum"],
        ["p series", "p more than 1 converges", "p equal to 1 is the harmonic series", "it grows without bound"],
        ["Comparison test", "find a bigger series that converges", "limit comparison is often easier"],
        ["Alternating series", "signs switch every term", "terms shrink to zero so it converges", "error is less than the next term"],
        ["Ratio test", "less than 1 so it converges", "more than 1 and it does not", "equal to 1 says nothing at all"],
    ]
    private static let group: [String] = ["Study group on Thursday", "ask about how fast series converge", "bring the lab report", "Priya has the room until five"]

    typealias Work = @MainActor (Notebook, PageID) async throws -> Void

    static func seed(into library: Library, page: @MainActor (_ path: String, _ work: Work) async throws -> Void) async throws {
        let store = library.store
        let names = Set(try await store.list(folder: "").map(\.name))
        guard !names.contains("Calculus II") else { return }

        let exam = try await store.createNotebook(named: "Exam 2 review", in: "")
        try await page(exam.relativePath) { notebook, first in
            try insert("Know when a convergent series can be rearranged, and when it can't.", y: 120, into: notebook, on: first)
            try insert("Office hours moved to Thursday.", y: 200, into: notebook, on: first)
        }
        let book = try await store.createNotebook(named: "Stewart, chapter 11", in: "")
        try await page(book.relativePath) { notebook, _ in try await notebook.importPDF(chapter) }

        let study = try await store.createNotebook(named: "Study group", in: "")
        try await page(study.relativePath) { notebook, first in notebook.inkChanged(on: first, ink(group, by: .joined, seed: 40)) }

        let notes = try await store.createNotebook(named: "Calculus II", in: "")
        try await page(notes.relativePath) { notebook, first in
            var last = first
            for (n, lines) in calculus.enumerated() {
                if n > 0 { last = try await notebook.addPage(at: .after(last), geometry: .letter, paper: .drawn(.lined)) }
                notebook.windowChanged(to: [last])
                while notebook.state(of: last)?.content == nil { try await Task.sleep(for: .milliseconds(10)) }
                notebook.inkChanged(on: last, ink(lines, by: n.isMultiple(of: 3) ? .neat : .everyday, seed: UInt64(n + 1)))
            }
        }
        let board = try await store.createWhiteboard(named: "Problem map", in: "", ground: .dotted)
        try await page(board.relativePath) { notebook, first in
            let near = HandwrittenSamples.page(["what we know so far", "limits and derivatives"], by: .neat, seed: 70, at: CGPoint(x: -160, y: -60))
            let far = HandwrittenSamples.page(["does this one converge", "ask in office hours"], by: .everyday, seed: 71, at: CGPoint(x: 2600, y: -1400))
            notebook.inkChanged(on: first, Ink(strokes: near.strokes + far.strokes))
        }
        let old = try await store.createNotebook(named: "Old calculus", in: "")
        try await page(old.relativePath) { notebook, first in
            try insert("This converges too, and is in the trash.", y: 120, into: notebook, on: first)
        }
        _ = try await library.trash(at: old.relativePath)
    }

    /// `-TNSearch` and `-TNFind`, once the library is seeded: Home looking
    /// for the words, a page it found opened, or Find up in a notebook.
    static func stage(in workspace: Workspace) async {
        let scene = LaunchScene.current
        if let words = scene.search {
            try? await Task.sleep(for: .seconds(1))
            workspace.showLibrary()
            workspace.browser.searchText = words
            guard let wanted = scene.openFound else { return }
            for _ in 0..<600 {
                try? await Task.sleep(for: .milliseconds(200))
                let found = workspace.search.rows.compactMap { row in if case .result(let result) = row { result } else { nil } }
                guard workspace.search.isDone, found.count >= wanted else { continue }
                return await workspace.open(found[wanted - 1])
            }
        }
        if let words = scene.find {
            guard let made = try? await workspace.library.store.list(folder: "").first(where: { $0.name == "Calculus II" }) else { return }
            await workspace.open(path: made.relativePath, name: made.name)
            try? await Task.sleep(for: .seconds(1.5))
            workspace.startFinding()
            workspace.find.text = words
        }
    }

    private static func ink(_ lines: [String], by hand: HandwrittenSamples.Hand, seed: UInt64) -> Ink {
        HandwrittenSamples.page(lines, by: hand, seed: seed, at: CGPoint(x: 64, y: 96))
    }

    private static func insert(_ words: String, y: Double, into notebook: Notebook, on page: PageID) throws {
        let text = TextLayer(rect: PageRect(x: 64, y: y, width: 420, height: 60), runs: [TextRun(string: words, style: .body)], alignment: .leading)
        try notebook.insertLayer(Layer(id: LayerID(), transform: .identity, payload: .text(text)), on: page)
    }

    /// Thirty pages, the word on nine of them.
    private static var chapter: Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for number in 1...30 {
                context.beginPage()
                let body = NSMutableParagraphStyle()
                body.lineSpacing = 5
                let words = number.isMultiple(of: 3)
                    ? "A series that converges absolutely also converges. The order of its terms can then be changed and the sum stays what it was. Find where the power series on the next page converges."
                    : "The terms of a sequence are listed in order, and each has one before it but the first. A sum of the first terms is a partial sum, and the partial sums are a sequence of their own."
                ("11.\(number)  Sequences and series" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 20)])
                (words as NSString).draw(
                    in: CGRect(x: 72, y: number.isMultiple(of: 2) ? 120 : 560, width: 468, height: 200),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 13), .paragraphStyle: body]
                )
            }
        }
    }
}
#endif
