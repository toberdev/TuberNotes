import CoreGraphics
import Foundation
import Testing
@testable import TNEditor
@testable import TNFormat
@testable import TNModel
@testable import TNNotebook

/// The eyedropper: what a picture of the pages says is under a point, and
/// where the color it takes goes (`Docs/Contract.md`, *The eyedropper takes
/// the color that is seen*).
@Suite("The eyedropper")
@MainActor
struct EyedropperTests {
    private static let orange = RGBA8(red: 0xC9, green: 0x6A, blue: 0x1B, alpha: 0xFF)

    /// Two by two points at two pixels each: orange but for a blue pixel at
    /// the bottom right.
    private static let picture: CanvasPicture = {
        var bytes = [UInt8](repeating: 0, count: 4 * 4 * 4)
        for pixel in 0..<16 { bytes.replaceSubrange(pixel * 4..<pixel * 4 + 4, with: [0xC9, 0x6A, 0x1B, 0xFF]) }
        bytes.replaceSubrange(60..<64, with: [1, 2, 200, 0xFF])
        let half = CGAffineTransform(scaleX: 1, y: 1)
        return CanvasPicture(width: 4, height: 4, scale: 2, bytes: bytes, things: [
            .init(.page, toUnit: CGAffineTransform(scaleX: 4, y: 4)),
            .init(.photo, toUnit: half),
            .init(.pdf, toUnit: CGAffineTransform(translationX: -1, y: 0)),
        ])
    }()

    private func editor(_ name: String, pages: PagesSetting = .matchApp, theme: Theme = .slate) async throws -> (Scratch, EditorViewModel, RecordingSurface) {
        let scratch = try Scratch(name)
        let notebook = try await Notebook.create(at: scratch.notebookURL, schedule: fast)
        let surface = RecordingSurface()
        surface.picture = Self.picture
        let editor = EditorViewModel(
            binding: EditorBinding(notebook: notebook, surface: surface), palette: ToolPalette(store: MemoryPaletteStore()), theme: theme, pages: pages
        )
        return (scratch, editor, surface)
    }

    @Test("A picture gives the pixel a point falls in, the nearest past its edge, and what lies there, topmost first")
    func reads() {
        let picture = Self.picture
        #expect(picture.size == CGSize(width: 2, height: 2))
        #expect(picture.color(at: CGPoint(x: 0.2, y: 0.2)) == Self.orange)
        #expect(picture.color(at: CGPoint(x: 1.6, y: 1.9)).blue == 200)
        #expect(picture.color(at: CGPoint(x: 1.4, y: 1.9)) == Self.orange)
        #expect(picture.color(at: CGPoint(x: 90, y: 90)).blue == 200)
        #expect(picture.color(at: CGPoint(x: -90, y: -9)) == Self.orange)
        #expect(picture.color(x: 4, y: 0) == nil && picture.color(x: 0, y: -1) == nil)
        #expect(picture.source(at: CGPoint(x: 0.1, y: 0.1)) == .page, "words over the photo are the page's")
        #expect(picture.source(at: CGPoint(x: 0.6, y: 0.6)) == .photo)
        #expect(picture.source(at: CGPoint(x: 1.5, y: 0.5)) == .pdf)
        #expect(picture.source(at: CGPoint(x: 1.5, y: 1.5)) == .page)
    }

    @Test("Into the hand and nowhere else, or put away with nothing changed")
    func goesIntoTheHand() async throws {
        let (scratch, editor, _) = try await editor("eyedropper-goes")
        editor.select(.ink(.ball))
        let held = editor.tool, before = editor.colors.record

        #expect(editor.beginColorPick())
        #expect(editor.colorPick != nil)
        editor.endColorPick(with: nil)
        #expect(editor.colorPick == nil && editor.tool == held)

        editor.beginColorPick()
        editor.endColorPick(with: Self.orange)
        #expect(editor.tool.color?.rgba == Self.orange)
        #expect(editor.looseColor?.rgba == Self.orange, "it is in no palette, and has the place after the toolbar's")
        #expect(editor.colors.record == before)
        editor.setColor(.red)
        #expect(editor.looseColor == nil)
        editor.endColorPick(with: Self.orange)
        #expect(editor.tool.color == .red, "put away already")

        // For a color being made it goes there alone, and says when it is put
        // away with none.
        var made: [ToolColor?] = []
        editor.beginColorPick { made.append($0) }
        editor.endColorPick(with: Self.orange)
        editor.beginColorPick { made.append($0) }
        editor.endColorPick(with: nil)
        #expect(made == [ToolColor(rgba: Self.orange), nil] && editor.tool.color == .red)
        withExtendedLifetime(scratch) {}
    }

    @Test("On a dark page it is kept as the twin of the color seen, so ink in it is drawn as the color seen")
    func darkPage() async throws {
        let (scratch, editor, _) = try await editor("eyedropper-dark", pages: .dark)
        #expect(editor.pageAppearance == .dark)
        editor.select(.ink(.ball))
        editor.beginColorPick()
        editor.endColorPick(with: Self.orange)
        let kept = try #require(editor.tool.color)
        #expect(kept.rgba != Self.orange)
        let shown = editor.shows(kept).rgba
        for (one, other) in [(shown.red, Self.orange.red), (shown.green, Self.orange.green), (shown.blue, Self.orange.blue)] {
            #expect(abs(Int(one) - Int(other)) <= 2, "\(shown.hex) for \(Self.orange.hex)")
        }
        withExtendedLifetime(scratch) {}
    }

    @Test("For a selection it goes to the selection, though the colors it was asked from have closed")
    func forASelection() async throws {
        let (scratch, editor, _) = try await editor("eyedropper-selection")
        editor.selectLasso()
        var given: [SelectionColor] = []
        editor.selectionColorsRequested(SelectionColors(kept: [.black], shown: [.black], areHighlights: false), at: .zero) { given.append($0) }
        #expect(editor.beginSelectionColorPick())
        editor.dismissSelectionColoring()
        editor.endColorPick(with: Self.orange)
        #expect(given == [editor.colors.laid(ToolColor(rgba: Self.orange))])
        withExtendedLifetime(scratch) {}
    }

    @Test("It doesn't come out while the pages can't be read, and a color for a tool that has none goes nowhere")
    func cant() async throws {
        let (scratch, editor, surface) = try await editor("eyedropper-cant")
        editor.select(.ink(.ball))
        editor.beginColorPick()
        editor.selectEraser()
        let held = editor.tool
        editor.endColorPick(with: Self.orange)
        #expect(editor.tool == held)
        surface.picture = nil
        editor.select(.ink(.ball))
        #expect(!editor.beginColorPick())
        #expect(editor.colorPick == nil)
        withExtendedLifetime(scratch) {}
    }
}
