import Foundation
import Testing
@testable import TNAssistant
@testable import TNEditor
@testable import TNModel
@testable import TuberNotes

@Suite("Ask: what a question's chips draw")
@MainActor
struct AskPictureTests {
    private let page = EditorViewModel.AskablePage(id: PageID(), number: 3, geometry: .letter)

    @Test("A page is drawn whole from its corner; a selection from its own corner, at four pixels a point")
    func pictures() {
        let whole = AskTab.Picture(page: page, region: nil)
        #expect(whole.chip == "Page 3" && whole.title == "page 3")
        let pageFrame = whole.frame(in: .claudeHighResolution)
        #expect(pageFrame.origin == PagePoint(x: 0, y: 0))
        #expect(abs(pageFrame.scale - Double(pageFrame.size.width) / 612) < 1e-9)

        let selected = AskTab.Picture(page: page, region: PageRect(x: 40, y: 100, width: 200, height: 60))
        #expect(selected.chip == "Selection, page 3")
        #expect(selected.title == "the part of page 3 the person selected")
        let frame = selected.frame(in: .claudeHighResolution)
        #expect(frame.origin == PagePoint(x: 40, y: 100))
        #expect(frame.size.width == 800 && frame.size.height == 240)
        #expect(frame.scale == 4)
        // A box over the selection's middle maps back inside the region.
        let note = NoteFrame(
            page: page.id, pageNumber: 3, pageSize: (612, 792), origin: frame.origin, scale: frame.scale,
            pixels: (frame.size.width, frame.size.height)
        )
        let mapped = note.page(of: (x0: 400, y0: 120, x1: 480, y1: 160))
        #expect(mapped == PageRect(x: 140, y: 130, width: 20, height: 10))
    }
}
