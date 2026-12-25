import Foundation
import Synchronization
import Testing
@testable import TNAssistant

/// A web that answers by host, and keeps what it was asked.
private final class ScriptedWeb: HTTPTransport {
    typealias Reply = (status: Int, type: String, body: String)
    private let replies: [String: Reply]
    private let asked = Mutex<[HTTPRequest]>([])

    init(_ replies: [String: Reply]) { self.replies = replies }

    var requests: [HTTPRequest] { asked.withLock { $0 } }
    var hosts: [String] { requests.compactMap { $0.url.host() } }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        asked.withLock { $0.append(request) }
        guard let reply = replies[request.url.host() ?? ""] else { throw AskFailure.offline }
        return HTTPResponse(status: reply.status, headers: ["content-type": reply.type], lines: AsyncThrowingStream { lines in
            for line in reply.body.components(separatedBy: "\n") { lines.yield(line) }
            lines.finish()
        })
    }
}

private let exaReply: ScriptedWeb.Reply = (200, "text/event-stream", """
    event: message
    data: {"result":{"content":[{"type":"text","text":"Title: Harmonic Series\\nURL: https://mathworld.wolfram.com/HarmonicSeries.html\\nPublished: 2026\\nAuthor: W\\nHighlights:\\nIt diverges.\\n\\n...\\n\\nVery slowly.\\n\\n---\\n\\nTitle: Proof\\nURL: https://example.org/a\\nHighlights:\\nGroup the terms."}]},"jsonrpc":"2.0","id":1}

    """)
private let wikipediaReply: ScriptedWeb.Reply = (200, "application/json", #"{"pages":[{"key":"Harmonic_series_(mathematics)","title":"Harmonic series","excerpt":"The <span class=\"searchmatch\">harmonic</span> series &amp; more","description":"Divergent sum"}]}"#)

@Suite("Ask: the app's own web search")
@MainActor
struct WebLookupTests {
    private func lookup(_ web: ScriptedWeb, openAI: ScriptedProvider? = nil) -> (WebLookup, AssistantAccess) {
        let access = AssistantAccess(keys: MemoryKeyStore(openAI == nil ? [:] : [.openAI: "k"]))
        return (WebLookup(transport: web, providers: openAI.map { [.openAI: $0] } ?? [:], access: access), access)
    }

    @Test("The person's other account searches first, and says what it found and where")
    func anotherAccount() async throws {
        let url = try #require(URL(string: "https://www.nasa.gov/moon"))
        let other = ScriptedProvider { _ in
            [.event(.text("It is far."), after: .zero), .event(.cite(title: "Moon", url: url), after: .zero), .event(.ended(.finished, nil, nil), after: .zero)]
        }
        let web = ScriptedWeb(["mcp.exa.ai": exaReply])
        let found = await lookup(web, openAI: other).0.search("moon", papers: false, for: .claude, usingExa: true)
        #expect(found == WebFindings(through: "ChatGPT", results: [WebResult(title: "Moon", url: url, passage: "")], notes: "It is far."))
        #expect(web.requests.isEmpty)
        #expect(other.requests.first?.hosted == [.web] && other.requests.first?.turns == [.question(text: "moon", images: [], context: nil)], "only the search's words go")
    }

    @Test("An account that can't search isn't asked twice; Exa is next, then Wikipedia, and Exa turned off is never asked")
    func theOrder() async throws {
        let other = ScriptedProvider { _ in [.fail(.refused("Web search is not enabled for this organization"), after: .zero)] }
        let web = ScriptedWeb(["mcp.exa.ai": exaReply, "en.wikipedia.org": wikipediaReply])
        let (lookup, access) = lookup(web, openAI: other)
        let exa = try #require(await lookup.search("harmonic", papers: false, for: .claude, usingExa: true))
        #expect(exa.through == "Exa" && exa.results.map(\.title) == ["Harmonic Series", "Proof"])
        #expect(exa.results[0].passage == "It diverges. Very slowly.")
        #expect(!access.offers(.web, by: .openAI) && access.offers(.code, by: .openAI))
        let wikipedia = try #require(await lookup.search("harmonic", papers: false, for: .claude, usingExa: false))
        #expect(wikipedia.through == "Wikipedia" && wikipedia.results[0].passage == "Divergent sum. The harmonic series & more")
        #expect(wikipedia.results[0].url.absoluteString == "https://en.wikipedia.org/wiki/Harmonic_series_(mathematics)")
        #expect(other.requests.count == 1 && web.hosts == ["mcp.exa.ai", "en.wikipedia.org"])
        let limited = ScriptedWeb(["mcp.exa.ai": (429, "text/plain", ""), "en.wikipedia.org": wikipediaReply])
        #expect(await self.lookup(limited).0.search("harmonic", papers: false, for: .claude, usingExa: true)?.through == "Wikipedia")
        #expect(await self.lookup(ScriptedWeb([:])).0.search("harmonic", papers: false, for: .claude, usingExa: true) == nil)
    }

    @Test("Papers come from Crossref")
    func papers() async throws {
        let web = ScriptedWeb(["api.crossref.org": (200, "application/json",
            #"{"message":{"items":[{"title":["On <i>sums</i>"],"DOI":"10.1/x","author":[{"family":"Oresme"}],"issued":{"date-parts":[[1350]]},"container-title":["Q"],"abstract":"<jats:p>It diverges.</jats:p>"}]}}"#)])
        let found = try #require(await lookup(web).0.search("a&b", papers: true, for: .claude, usingExa: true))
        #expect(found.through == "Crossref" && found.results[0].title == "On sums" && found.results[0].passage == "Oresme, 1350, Q. It diverges.")
        #expect(web.requests[0].url.absoluteString.contains("query=a%26b"))
    }

    @Test("A page is read as its words; a PDF is read by Exa; an address on the person's own network never is")
    func reading() async throws {
        let long = String(repeating: "Each bracket adds a half. ", count: 20)
        let html = "<html><head><title>A &amp; B</title><style>p{}</style></head><body><nav>Menu</nav><p>\(long)</p><script>alert(1)</script></body></html>"
        let web = ScriptedWeb(["a.org": (200, "text/html; charset=utf-8", html), "b.org": (200, "application/pdf", "%PDF"), "mcp.exa.ai": exaReply])
        let lookup = lookup(web).0
        let address = try #require(URL(string: "https://a.org/x"))
        let page = try #require(await lookup.read(address, usingExa: true))
        #expect(page.title == "A & B" && page.text == long.trimmingCharacters(in: .whitespaces))
        let pdf = try #require(URL(string: "https://b.org/x.pdf"))
        #expect(await lookup.read(pdf, usingExa: true)?.text.contains("It diverges.") == true)
        #expect(await lookup.read(pdf, usingExa: false) == nil)
        for address in ["http://a.org", "https://192.168.1.1/", "https://printer.local/", "https://localhost/", "https://[::1]/", "https://me:pw@a.org/"] {
            let url = try #require(URL(string: address))
            #expect(!WebLookup.isPublic(url), "\(address)")
        }
    }

    @Test("Addresses are found in words without the punctuation after them")
    func addresses() {
        #expect(WebText.addresses(in: "See https://a.org/x_(y), and (https://b.org/z). Not a.org.").map(\.absoluteString) == ["https://a.org/x_(y)", "https://b.org/z"])
        #expect(WebText.plain("1 &lt; 2 &#8804; 3 &#x221E; &unknown; R&D") == "1 < 2 ≤ 3 ∞ &unknown; R&D")
    }
}
