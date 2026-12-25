import CoreGraphics
import Foundation
import Testing
@testable import TNModel

@Suite("Web addresses: what a link may open, and what it says of itself")
struct WebAddressTests {
    @Test("A web page with a site and an email with someone to write to, and nothing else", arguments: [
        ("https://example.com", "example.com"), ("HTTP://Example.com/a b", nil), ("http://example.com:8080/x", "example.com:8080"),
        ("mailto:ada@example.com?subject=Hi", "ada@example.com"), (" https://example.com \n", "example.com"),
        ("https://", ""), ("http:///path", ""), ("mailto:", ""), ("mailto:?subject=x", ""), ("example.com", ""), ("", ""),
        ("file:///etc/hosts", ""), ("javascript:alert(1)", ""), ("tel:+15550100", ""), ("sms:+15550100", ""), ("ftp://example.com", ""), ("data:text/html,x", ""),
        ("shortcuts://run", ""), ("https:example.com", ""), ("https://example.com/\u{0000}", ""),
    ] as [(String, String?)])
    func schemes(written: String, place: String?) {
        let read = WebAddress(written)
        if place == "" { #expect(read == nil) } else { #expect(read != nil && (place == nil || read?.place == place)) }
    }

    @Test("One as long as a PDF's query may be is read, and a longer one is not")
    func length() {
        let base = "https://example.com/?q="
        #expect(WebAddress(base + String(repeating: "a", count: WebAddress.longest - base.count)) != nil)
        #expect(WebAddress(base + String(repeating: "a", count: WebAddress.longest)) == nil)
    }

    @Test("Typed without how it begins, it is a web page or an email, and words are neither", arguments: [
        ("example.com", "https://example.com"), ("example.com/a?b=c#d", "https://example.com/a?b=c#d"), ("example.com:8080/x", "https://example.com:8080/x"),
        (" ada@example.com ", "mailto:ada@example.com"), ("http://example.com", "http://example.com"), ("HTTPS://example.com", "HTTPS://example.com"),
        ("http://localhost", "http://localhost"), ("mailto:ada@example.com", "mailto:ada@example.com"),
        ("limit laws", nil), ("limit", nil), ("", nil), ("ada@example", nil), ("@example.com", nil), ("javascript:alert(1)", nil), ("file:///x", nil),
        ("tel:5550100", nil), ("2.3", nil), ("1.2.4", nil), ("192.168.1.4", "https://192.168.1.4"), ("example..com", nil), (".com", nil), ("https://", nil),
    ] as [(String, String?)])
    func typed(words: String, address: String?) {
        #expect(WebAddress(typed: words)?.url.absoluteString == address)
    }

    @Test("Typed, it is one a run of text can keep")
    func typedFits() {
        #expect(WebAddress(typed: "example.com/" + String(repeating: "a", count: TextRun.maximumLink)) == nil)
    }

    @Test("It says the site it goes to, whatever is written before it")
    func place() throws {
        let lure = try #require(WebAddress("https://www.paypal.com@evil.example/login"))
        #expect(lure.place == "evil.example" && lure.isDisguised(behind: nil))
        let other = try #require(WebAddress("https://\u{0430}pple.com/"))
        #expect(other.place.hasPrefix("xn--") && other.isDisguised(behind: nil), "letters of another alphabet are shown for what they are: \(other.place)")
        let plain = try #require(WebAddress("https://example.com/@ada"))
        #expect(plain.place == "example.com" && !plain.isDisguised(behind: nil))
        let turned = try #require(WebAddress("mailto:a%E2%80%AEb@example.com"))
        #expect(!turned.place.unicodeScalars.contains("\u{202E}"))
    }

    @Test("Words that are an address of somewhere else give it away, and any other words do not", arguments: [
        ("www.paypal.com", true), ("https://paypal.com/login", true), ("paypal.com.", true), ("ada@example.com", true),
        ("example.com", false), ("www.Example.com/other", false), ("(example.com)", false), ("Read this", false), ("limits", false), ("", false),
    ])
    func words(words: String, disguised: Bool) throws {
        #expect(try #require(WebAddress("https://example.com/a")).isDisguised(behind: words) == disguised)
    }

    // MARK: On a page

    @Test("A paper's unit square lies where the page is turned to")
    func paperPlacement() {
        func at(_ rotation: PageRotation?, _ x: Double, _ y: Double) -> [Double] {
            let page = rotation.map { PageGeometry(width: 400, height: 600).rotated(by: $0) } ?? PageGeometry(width: 400, height: 600)
            let place = page.paperPlacement.apply(x: x, y: y)
            return [place.x, place.y].map { ($0 * 1000).rounded() / 1000 }
        }
        // A point a quarter along the paper and an eighth down it.
        #expect(at(nil, 0.25, 0.125) == [100, 75])
        #expect(at(.clockwise, 0.25, 0.125) == [525, 100])
        #expect(at(.half, 0.25, 0.125) == [300, 525])
        #expect(at(.counterclockwise, 0.25, 0.125) == [75, 300])
    }

    @Test("The link under the finger, before one near it, and the nearest of those")
    func hit() throws {
        let site = PageLinkTarget.address(try #require(WebAddress("https://example.com"))), mail = PageLinkTarget.address(try #require(WebAddress("mailto:a@example.com")))
        let links = [
            PDFLink(areas: [CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.02), CGRect(x: 0.1, y: 0.2, width: 0.1, height: 0.02)], target: site),
            PDFLink(areas: [CGRect(x: 0.1, y: 0.13, width: 0.2, height: 0.02)], target: mail),
        ]
        let reach = CGSize(width: 0.02, height: 0.02)
        #expect(links.link(at: CGPoint(x: 0.15, y: 0.11), within: reach)?.link.target == site)
        #expect(links.link(at: CGPoint(x: 0.15, y: 0.21), within: reach)?.area.minY == 0.2)
        #expect(links.link(at: CGPoint(x: 0.15, y: 0.123), within: reach)?.link.target == site)
        #expect(links.link(at: CGPoint(x: 0.15, y: 0.128), within: reach)?.link.target == mail)
        #expect(links.link(at: CGPoint(x: 0.15, y: 0.128)) == nil && links.link(at: CGPoint(x: 0.6, y: 0.11), within: reach) == nil)
        #expect(links.link(at: CGPoint(x: 0.319, y: 0.119), within: reach) != nil && links.link(at: CGPoint(x: 0.319, y: 0.139 + 0.03), within: reach) == nil)
    }

    // MARK: In typed words

    private let linked = TextStyle.body.linked("https://example.com")

    @Test("One stretch of linked words is changed, whatever styles it is in, and the same address elsewhere is not")
    func relink() throws {
        let text = TextLayer(rect: PageRect(x: 0, y: 0, width: 400, height: 40), runs: [
            TextRun(string: "one ", style: linked), TextRun(string: "bold", style: linked.with(bold: true)), TextRun(string: " and ", style: .body),
            TextRun(string: "two", style: linked),
        ], alignment: .leading)
        let first = try #require(text.relinked(stretch: 0, to: "https://example.org"))
        #expect(first.runs.map(\.link) == ["https://example.org", "https://example.org", nil, "https://example.com"])
        let second = try #require(text.relinked(stretch: 1, to: nil))
        #expect(second.runs.map(\.string) == ["one ", "bold", " and two"] && second.runs.map(\.link) == ["https://example.com", "https://example.com", nil])
        #expect(text.relinked(stretch: 2, to: nil) == nil)
        let found = try #require(TextTypesetting.link(at: CGPoint(x: 5, y: 10), in: text, of: LayerID()))
        #expect(found.words.stretch == 0 && found.words.words == "one bold" && found.address.place == "example.com")
        let last = try #require(TextTypesetting.links(in: text, of: LayerID()).last)
        #expect(last.words.stretch == 1 && last.words.words == "two" && last.frame.minX > found.frame.maxX)
    }
}
