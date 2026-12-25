import CoreGraphics
import Foundation
import Testing
import UIKit
@testable import TNLibrary
@testable import TNModel
@testable import TuberNotes

@Suite("Templates: drafts and imports")
@MainActor
struct TemplateDraftTests {
    private func pdf(_ sizes: [CGSize]) -> Data {
        UIGraphicsPDFRenderer(bounds: .zero).pdfData { context in
            for size in sizes { context.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:]) }
        }
    }

    @Test("A picture becomes blank paper with it printed, on a page as wide as Letter in its own shape, or on Letter when no page has that shape")
    func pictures() async throws {
        func picture(_ size: CGSize, _ color: UIColor = .black) -> Data {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).pngData {
                color.setFill()
                $0.fill(CGRect(origin: .zero, size: size))
            }
        }
        let draft = try #require(await TemplateImport.image(picture(CGSize(width: 300, height: 450)), named: "Sheet"))
        #expect(draft.size == PageGeometry(width: 612, height: 918) && draft.name == "Sheet")
        #expect(draft.paper.pattern == .blank && draft.paper.artwork?.asset == draft.asset?.ref && draft.asset?.ref.format == .heic)
        #expect(draft.source == nil && draft.original == nil)
        // A photo keeps its colors, and a page's white is the paper's.
        #expect(draft.paper.artwork?.keepsColors == true)
        #expect(await TemplateImport.image(picture(CGSize(width: 300, height: 450), .white), named: "")?.paper.artwork?.keepsColors == false)
        #expect(await TemplateImport.image(picture(CGSize(width: 2000, height: 10)), named: "")?.size == .letter)
        #expect(await TemplateImport.image(Data("no picture".utf8), named: "") == nil)
    }

    @Test("A PDF's page is kept alone, and another can be chosen only when there is one")
    func pdfPages() async throws {
        let data = pdf([CGSize(width: 400, height: 500), CGSize(width: 700, height: 300)])
        let first = try #require(await TemplateImport.pdf(data, named: "Worksheet"))
        #expect(first.size == PageGeometry(width: 400, height: 500) && first.source?.pageCount == 2 && first.source?.page == 0)
        let second = try #require(await TemplateImport.pdf(data, page: 1, named: "Worksheet"))
        #expect(second.size == PageGeometry(width: 700, height: 300) && second.paper.artwork?.sourcePageIndex == 0)
        #expect(second.differs(from: first))
        #expect(await TemplateImport.pdf(data, page: 2, named: "") == nil)
        #expect(await TemplateImport.pdf(pdf([CGSize(width: 400, height: 500)]), named: "")?.source == nil)
    }

    @Test("Another page of a PDF needs its own asset, so a draft never prints the page before")
    func eachPageIsItsOwnAsset() async throws {
        let data = pdf([CGSize(width: 400, height: 500), CGSize(width: 400, height: 500)])
        let one = try #require(await TemplateImport.pdf(data, named: "")), other = try #require(await TemplateImport.pdf(data, page: 1, named: ""))
        #expect(one.asset?.ref != other.asset?.ref)
    }
}
