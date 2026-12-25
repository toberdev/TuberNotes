import Foundation
import Testing
@testable import TNModel
@testable import TNRender
@testable import TuberNotes

/// The app's fonts, with a stand-in for Google: what is asked of it and when,
/// and what becomes of a font on its way.
@Suite("The font shelf", .serialized)
@MainActor
final class FontShelfTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: "Shelf-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let google = StandInGoogle()
    private let mark = UUID().uuidString.prefix(6)
    private lazy var shelf = FontShelf(store: FontStore(directory: directory), google: GoogleFonts(google))

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func empty() async throws { for font in shelf.held { try await shelf.remove(font.name) } }

    @Test("Opening the app and looking through the list ask Google for nothing")
    func nothingIsAskedUnasked() async throws {
        await shelf.load()
        let list = await shelf.readList()
        _ = list.found(for: "lob", kind: .display, script: "latin")
        #expect(shelf.google("Lobster") != nil && shelf.families.isEmpty)
        #expect(await google.asked.isEmpty)
    }

    @Test("What a preview asks for is the family, the style and the app's own letters, whatever is typed")
    func whatAPreviewAsksFor() async throws {
        let list = await shelf.readList(), lobster = try #require(shelf.google("Lobster"))
        let letters = list.letters(for: lobster)
        #expect(letters == list.scripts["latin"]?.letters)
        _ = await shelf.preview(.init(family: "Lobster", style: lobster.typed[0], letters: letters))
        let asked = await google.asked
        #expect(asked.count == 2 && asked.allSatisfy(GoogleFonts.isGoogles))
        let query = try #require(URLComponents(url: asked[0], resolvingAgainstBaseURL: false)?.queryItems)
        #expect(query.map(\.name) == ["family", "text"])
        #expect(query[0].value == "Lobster:wght@400")
        #expect(Set(try #require(query[1].value)) == Set(letters))
        // The same one again is the one kept.
        _ = await shelf.preview(.init(family: "Lobster", style: lobster.typed[0], letters: letters))
        #expect(await google.asked.count == 2)
        shelf.purge()
        #expect(shelf.keptPreview(.init(family: "Lobster", style: lobster.typed[0], letters: letters)) == nil)
    }

    @Test("A font got is held, can be typed in at once and is told once; with no list up it is said")
    func gettingOne() async throws {
        let font = family("Got \(mark)", "400 700"), name = font.name
        var told = 0, said: [String] = []
        shelf.onChange = { told += 1 }
        shelf.say = { said.append($0) }
        shelf.get(font)
        shelf.get(font)
        try await waitUntil { self.shelf.font(name) != nil }
        #expect(TextFont.family(name).isHere)
        #expect(shelf.families == [.family(name)] && shelf.getting.isEmpty)
        #expect(told == 1 && said == ["Added \(name) to Fonts."])
        #expect(await google.delivered == 2, "asked for twice, it is got once")
        try await empty()
        #expect(!TextFont.family(name).isHere && told == 2)
    }

    @Test("Ten at once come in three at a time, and all of them come")
    func tenAtOnce() async throws {
        await google.hold()
        shelf.watchers = 1
        let fonts = (0..<10).map { family("Ten \($0) \(mark)") }
        for font in fonts { shelf.get(font) }
        #expect(shelf.getting.values.filter { $0 == .waiting }.count == 7)
        #expect(shelf.getting.count == 10)
        await google.letGo()
        try await waitUntil { self.shelf.held.count == 10 }
        #expect(shelf.getting.isEmpty)
        #expect(await google.mostRunning <= FontShelf.atOnce)
        try await empty()
    }

    @Test("One stopped partway leaves nothing, lets the next in, and can be got again")
    func stopping() async throws {
        await google.hold()
        shelf.watchers = 1
        let fonts = (0..<4).map { family("Stop \($0) \(mark)", "400 700") }
        for font in fonts { shelf.get(font) }
        #expect(shelf.getting[fonts[3].name] == .waiting)
        shelf.stop(fonts[0].name)
        #expect(shelf.getting[fonts[0].name] == nil && shelf.getting[fonts[3].name] == .coming(0))
        await google.letGo()
        try await waitUntil { self.shelf.held.count == 3 }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(shelf.font(fonts[0].name) == nil && !TextFont.family(fonts[0].name).isHere)
        shelf.get(fonts[0])
        try await waitUntil { self.shelf.held.count == 4 }
        try await empty()
    }

    @Test("With no network it says so and keeps nothing, and goes again when asked", arguments: [true, false])
    func failing(offline: Bool) async throws {
        let font = family("Fail \(mark) \(offline)"), name = font.name
        await google.set(fault: offline ? .offline : .picture)
        shelf.watchers = 1
        shelf.get(font)
        try await waitUntil { self.shelf.getting[name] == .failed(offline ? .offline : .notAFont) }
        #expect(shelf.held.isEmpty && !TextFont.family(name).isHere)
        await google.set(fault: nil)
        shelf.get(font)
        try await waitUntil { self.shelf.font(name) != nil }
        #expect(shelf.getting.isEmpty)
        try await empty()
    }

    @Test("A list with no network says so once, and trying again asks again")
    func offlineList() async throws {
        await google.set(fault: .offline)
        let preview = FontShelf.Preview(family: "Lobster", style: FontStyleKey(weight: 400), letters: "Lobster")
        #expect(await shelf.preview(preview) == nil)
        #expect(shelf.isOffline)
        await google.set(fault: nil)
        shelf.tryAgain()
        #expect(!shelf.isOffline && shelf.attempt == 1)
        #expect(await shelf.preview(preview) != nil)
    }

    @Test("A file of one's own is added beside its family, and a picture named .ttf is refused in words")
    func ownFiles() async throws {
        let name = "Own \(mark)"
        #expect(try await shelf.add(MadeFont(family: name).data).name == name)
        #expect(try await shelf.add(MadeFont(family: name, style: "Bold", isBold: true).data).faces.count == 2)
        #expect(shelf.families == [.family(name)])
        await #expect(throws: FontFault.notAFont) { try await self.shelf.add(Data([0x89, 0x50, 0x4E, 0x47]) + Data(count: 99)) }
        #expect(FontShelf.words(.notAFont, "cat.ttf") == "cat.ttf isn't a font this iPad can use. Choose a .ttf, .otf or .ttc file.")
        try await empty()
    }

    // MARK: Finding one

    @Test("Search puts the names that begin with it first, forgives accents and case, and keeps to the kind and the script")
    func finding() async throws {
        let list = GoogleFontList(day: "", scripts: [:], families: [
            family("Noto Sans Arabic", scripts: ["arabic", "latin"]), family("Noto Sans", kinds: [.sans], scripts: ["latin", "cyrillic"]),
            family("Open Sans"), family("Sansita", kinds: [.display]), family("Pēteris", kinds: [.serif]),
        ])
        func names(_ query: String, _ kind: GoogleFont.Kind? = nil, _ script: String? = nil) -> [String] {
            list.found(for: query, kind: kind, script: script).map(\.name)
        }
        #expect(names("") == list.families.map(\.name))
        #expect(names("  sans ") == ["Sansita", "Noto Sans Arabic", "Noto Sans", "Open Sans"])
        #expect(names("NOTO  sans") == ["Noto Sans", "Noto Sans Arabic"])
        #expect(names("noto sans arabic").first == "Noto Sans Arabic")
        #expect(names("peteris") == ["Pēteris"])
        #expect(names("sans", .display) == ["Sansita"])
        #expect(names("", nil, "arabic") == ["Noto Sans Arabic"])
        #expect(names("zzz").isEmpty)
    }

    @Test("A font for another script is shown with its words, and its preview has its letters")
    func scripts() async throws {
        let list = await shelf.readList(), arabic = try #require(shelf.google("Amiri")), latin = try #require(shelf.google("Lobster"))
        #expect(arabic.scripts.first == "arabic" && list.sample(for: arabic) == list.scripts["arabic"]?.sample)
        #expect(list.sample(for: latin) == nil)
        let letters = Set(list.letters(for: arabic).unicodeScalars)
        #expect(try #require(list.sample(for: arabic)).unicodeScalars.allSatisfy { letters.contains($0) || $0.properties.isWhitespace })
        #expect("The quick brown fox 0123456789".unicodeScalars.allSatisfy { letters.contains($0) || $0 == " " })
    }

    // MARK: Install on iPad

    @Test("The page that hands a font to Settings leads to its profile, and a name can't write in it")
    func handOffPage() {
        let page = FontHandOff.page(for: "A <script>&")
        #expect(page.contains("content=\"0;url=\(FontHandOff.path)\""))
        #expect(page.contains("A &lt;script&gt;&amp;") && !page.contains("<script>"))
    }
}

@Suite("What is said of font files that aren't taken")
@MainActor struct FontRefusalTests {
    @Test("Several files that aren't fonts are named in one sentence, and each other fault in its own")
    func words() {
        let picture = Workspace.FontRefusal(name: "a.ttf", fault: .notAFont), empty = Workspace.FontRefusal(name: "b.otf", fault: .notAFont)
        let unread = Workspace.FontRefusal(name: "c.ttf", fault: nil), had = Workspace.FontRefusal(name: "d.ttf", fault: .alreadyHere("Inter"))
        #expect(Workspace.words(for: []) == nil)
        #expect(Workspace.words(for: [picture]) == "a.ttf isn't a font this iPad can use. Choose a .ttf, .otf or .ttc file.")
        #expect(Workspace.words(for: [picture, unread, empty, had]) == """
        c.ttf couldn't be read. Try again.

        Inter is already on this iPad.

        a.ttf and b.otf aren't fonts this iPad can use. Choose .ttf, .otf or .ttc files.
        """)
    }
}
