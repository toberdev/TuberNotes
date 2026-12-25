import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNNotebook
@testable import TuberNotes
import UIKit

/// Where the Writing card comes up, and that what is on it fits.
@Suite("Writing card")
@MainActor
struct WritingCardTests {
    private static let card = CGSize(width: WritingCard.width, height: 210)
    /// The canvas of an 11-inch iPad with the toolbar along the bottom.
    private static let clear = CGRect(x: 0, y: 70, width: 834, height: 1020)

    private func place(_ around: CGRect, card: CGSize = card, clear: CGRect = clear) -> CGRect {
        let bar = CGRect(x: around.minX, y: around.maxY + 8, width: 380, height: 50)
        return CGRect(origin: WritingCard.place(card, bar: bar, around: around, clear: clear), size: card)
    }

    @Test("It comes up under the toolbar and in line with it, over the writing where there is no room under, and beside it where there is neither")
    func places() {
        let high = CGRect(x: 100, y: 200, width: 400, height: 160)
        #expect(place(high).origin == CGPoint(x: 100, y: 200 + 160 + 8 + 50 + 8))
        let low = CGRect(x: 100, y: 780, width: 400, height: 200)
        #expect(abs(place(low).maxY - 772) < 0.01)
        let tall = CGRect(x: 20, y: 90, width: 300, height: 900)
        #expect(place(tall).minX == 328 && place(tall).maxX <= 834)
        let right = CGRect(x: 480, y: 90, width: 320, height: 900)
        #expect(abs(place(right).maxX - 472) < 0.01)
    }

    @Test("Wherever the writing is it is whole and clear of the chrome, and covers none of the writing where there is room not to")
    func clearOfEverything() {
        for clear in [Self.clear, CGRect(x: 0, y: 70, width: 1194, height: 700), CGRect(x: 300, y: 70, width: 534, height: 1020), CGRect(x: 0, y: 60, width: 340, height: 560), CGRect(x: 0, y: 70, width: 834, height: 460)] {
            let card = CGSize(width: min(Self.card.width, clear.width - 16), height: Self.card.height)
            for x in stride(from: clear.minX - 60, to: clear.maxX, by: 90) {
                for y in stride(from: clear.minY - 200, to: clear.maxY, by: 90) {
                    for size in [CGSize(width: 60, height: 24), CGSize(width: 300, height: 200), CGSize(width: 500, height: 700)] {
                        let around = CGRect(origin: CGPoint(x: x, y: y), size: size), at = place(around, card: card, clear: clear)
                        #expect(clear.insetBy(dx: 7.9, dy: 7.9).contains(at), "\(at) in \(clear)")
                        let under = clear.maxY - 8 - (around.maxY + 58), over = around.minY - clear.minY - 8
                        if max(under, over) >= card.height + 8, around.intersects(clear) { #expect(!at.intersects(around), "\(at) over \(around)") }
                    }
                }
            }
        }
    }

    @Test("It makes way only for writing it has come to cover, and only for a place where it covers none of it")
    func makesWay() {
        let high = CGRect(x: 100, y: 200, width: 400, height: 160), card = place(high)
        #expect(!WritingCard.makesWay(card, bar: high, around: high, clear: Self.clear), "clear of it, it stays where the hand is")
        let grown = CGRect(x: 100, y: 200, width: 400, height: 460)
        #expect(WritingCard.makesWay(card, bar: grown, around: grown, clear: Self.clear))
        #expect(!CGRect(origin: WritingCard.place(card.size, bar: grown, around: grown, clear: Self.clear), size: card.size).intersects(grown))
        let all = Self.clear.insetBy(dx: 30, dy: 40)
        #expect(!WritingCard.makesWay(card, bar: all, around: all, clear: Self.clear), "there is nowhere better")
    }

    @Test("Everything on it fits a narrow window and the largest text, and is at least 44 points tall")
    func fits() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let notebook = try await Notebook.create(at: directory.appending(path: "Space"), schedule: fast)
        let editor = EditorViewModel(notebook: notebook, palette: ToolPalette(store: MemoryPaletteStore()), theme: .slate, pages: .matchApp) { _ in }
        for (width, size) in [(WritingCard.width, DynamicTypeSize.large), (304, .large), (304, .accessibility3), (WritingCard.width, .accessibility5)] {
            let writing = EditorViewModel.Handwriting(id: 1, page: notebook.pageIDs[0], bar: .zero, around: .zero, selection: .region([StrokeID()], []))
            for use in EditorViewModel.HandwritingUse.allCases {
                editor.useHandwriting(for: use)
                let card = WritingCard(editor: editor, writing: writing, read: { _, _ in nil }, formula: { _ in nil })
                    .frame(maxWidth: width).fixedSize(horizontal: false, vertical: true).dynamicTypeSize(size)
                let fitted = UIHostingController(rootView: card).sizeThatFits(in: CGSize(width: width, height: 4000))
                #expect(fitted.width <= width + 0.5 && fitted.height >= 3 * 44 && fitted.height < 700, "\(use) \(size) at \(width): \(fitted)")
                print("TN_MEASURE card: \(use) \(size) at \(width): \(fitted)")
            }
        }
        #expect(await editor.close() == .clean)
    }
}
