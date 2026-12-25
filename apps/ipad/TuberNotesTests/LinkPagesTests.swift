import CoreGraphics
import Testing
@testable import TNEditor
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

@Suite("Link to: the pages the field finds")
struct LinkPagesTests {
    /// Forty pages, the third and the twelfth bookmarked, from one PDF whose
    /// sections begin on the first, the twelfth and the thirtieth.
    private static let asset = AssetRef(id: AssetID(), format: .pdf)
    private static let ids = (0..<40).map { _ in PageID() }

    private func pages(_ names: [Int: String] = [2: "Exam topics", 11: ""], board: Bool = false) -> [NavigatorPage] {
        Self.ids.enumerated().map { index, id in
            NavigatorPage(
                id: id, geometry: board ? .board : .letter, paper: .pdf(Self.asset, sourcePageIndex: index), version: 1, isCurrent: index == 0, isDeletable: true,
                isLoading: false, bookmark: names[index]
            )
        }
    }

    private var outline: [OutlineRow] {
        NotebookOutline(
            pages: Self.ids.enumerated().map { OutlinePage(id: $1, place: PDFPlace(asset: Self.asset, page: $0)) },
            outlines: [Self.asset: [
                PDFOutlineEntry(title: "Limits", depth: 0, page: 0), PDFOutlineEntry(title: "Limits on the exam", depth: 1, page: 11),
                PDFOutlineEntry(title: "Séries", depth: 0, page: 29),
            ]]
        ).rows
    }

    private func numbers(_ query: String) -> [Int] { LinkPage.found(for: query, in: pages(), outline: outline, onWhiteboard: false).map(\.number) }

    @Test("Nothing typed is every page, and a number is the pages that begin with it, the page itself first")
    func byNumber() {
        #expect(numbers("") == Array(1...40) && numbers("  ") == Array(1...40))
        #expect(numbers("4") == [4, 40] && numbers("12") == [12] && numbers("page 3") == [3] + Array(30...39) && numbers("Page 40") == [40])
        #expect(numbers("99").isEmpty)
    }

    @Test("Words find a bookmark's name and a section's title, whatever the capitals and accents, and say which was found")
    func byWords() {
        #expect(numbers("exam") == [3, 12] && numbers("LIMITS") == [1, 12] && numbers("series") == [30] && numbers("nothing").isEmpty)
        let found = LinkPage.found(for: "exam", in: pages(), outline: outline, onWhiteboard: false)
        #expect(found.map(\.title) == ["Exam topics", "Limits on the exam"])
        let all = LinkPage.found(for: "", in: pages(), outline: outline, onWhiteboard: false)
        #expect(all[2].title == "Exam topics" && all[11].title == nil && all[0].title == nil, "a bookmark nobody named has nothing to say")
    }

    @Test("A board answers to its name and its number")
    func boards() {
        let boards = pages([1: "Plan"], board: true)
        func found(_ query: String) -> [Int] { LinkPage.found(for: query, in: boards, outline: [], onWhiteboard: true).map(\.number) }
        #expect(found("plan") == [2] && found("board 4") == [4, 40] && found("7") == [7])
        #expect(LinkPage.found(for: "", in: boards, outline: [], onWhiteboard: true).allSatisfy { $0.title == nil }, "its name is the line under it already")
    }

    @Test("Return goes to the page whose number was typed or the only one found, and to none when it could be several")
    func answers() {
        func answer(_ query: String) -> Int? {
            LinkPage.answer(to: query, among: LinkPage.found(for: query, in: pages(), outline: outline, onWhiteboard: false), onWhiteboard: false)?.number
        }
        #expect(answer("4") == 4 && answer("page 12") == 12 && answer("séries") == 30)
        #expect(answer("exam") == nil && answer("") == nil && answer("99") == nil)
    }

    @Test("A thousand pages of a long book are looked through between two keys")
    func isQuick() {
        let ids = (0..<1000).map { _ in PageID() }
        let long = ids.map { NavigatorPage(id: $0, geometry: .letter, paper: .pdf(Self.asset, sourcePageIndex: 0), version: 1, isCurrent: false, isDeletable: true, isLoading: false, bookmark: nil) }
        let rows = NotebookOutline(
            pages: ids.enumerated().map { OutlinePage(id: $1, place: PDFPlace(asset: Self.asset, page: $0)) },
            outlines: [Self.asset: (0..<3000).map { PDFOutlineEntry(title: "Section \($0) of the book", depth: 0, page: $0 / 3) }]
        ).rows
        let took = ContinuousClock().measure { #expect(LinkPage.found(for: "section 2999", in: long, outline: rows, onWhiteboard: false).map(\.number) == [1000]) }
        #expect(took < budget(.milliseconds(200)), "\(took)")
    }
}
