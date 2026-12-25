import CoreText
import Foundation
import Synchronization
import Testing
@testable import TNAssistant
@testable import TNRender

/// A directory of its own for each store, gone after.
private struct Shelf {
    let directory = FileManager.default.temporaryDirectory.appending(path: "Fonts-\(UUID().uuidString)", directoryHint: .isDirectory)
    var store: FontStore { FontStore(directory: directory) }
    func clear() { try? FileManager.default.removeItem(at: directory) }
    var folders: [URL] { (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] }
}

/// What was added is unregistered again, so no test sees another's fonts.
private func empty(_ store: FontStore) async throws {
    for font in await store.held() { try await store.remove(font.name) }
}

private func isDrawn(_ family: String) -> Bool {
    let matched = CTFontDescriptorCreateMatchingFontDescriptor(
        CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary), [kCTFontFamilyNameAttribute] as NSSet
    )
    return matched != nil
}

@Suite("Fonts: reading a file")
struct FontFileTests {
    @Test("A font is read with its names, its traits and its terms")
    func aFontIsRead() throws {
        let file = try FontFile(MadeFont(style: "Bold Italic", isBold: true, isItalic: true).data)
        let face = try #require(file.faces.first)
        #expect(file.faces.count == 1)
        #expect([face.postScriptName, face.family, face.style] == ["Tuber-Test-Bold-Italic", "Tuber Test", "Bold Italic"])
        #expect(face.isBold && face.isItalic && face.weight > 0)
        #expect(file.copyright == "Copyright 2026 A Test")
        #expect(file.terms == "Free for tests")
        #expect(file.termsAddress == "https://example.com/license")
    }

    private static let picture: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    private static let zeros = [UInt8](repeating: 0, count: 4096), ones = [UInt8](repeating: 0xFF, count: 4096)
    private static let noFonts: [[UInt8]] = [
        picture + zeros, Array("<!doctype html><html></html>".utf8), Array("wOF2".utf8) + zeros, [], [0, 1, 0, 0],
        [0, 1, 0, 0] + ones, Array("OTTO".utf8) + zeros, Array("ttcf".utf8) + ones,
    ]

    @Test("A picture, a page, a web font, nothing and noise are not fonts", arguments: noFonts)
    func whatIsNoFontIsRefused(_ bytes: [UInt8]) {
        #expect(throws: FontFault.notAFont) { try FontFile(Data(bytes)) }
    }

    @Test("A font cut off anywhere is refused or read, and never crashes")
    func aFontCutShort() {
        let whole = MadeFont().data
        #expect(throws: FontFault.notAFont) { try FontFile(whole.prefix(whole.count / 2)) }
        #expect(throws: FontFault.notAFont) { try FontFile(whole.prefix(11)) }
        for length in stride(from: 0, to: whole.count, by: 97) { _ = try? FontFile(whole.prefix(length)) }
        // Bytes changed at random, the same ones every time.
        var seed: UInt64 = 7
        for _ in 0..<200 {
            var broken = whole
            for _ in 0..<8 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                broken[Int(seed >> 33) % broken.count] = UInt8(truncatingIfNeeded: seed >> 20)
            }
            _ = try? FontFile(broken)
        }
    }

    @Test("A font past the bound is refused before it is read")
    func aFontTooBig() {
        #expect(throws: FontFault.tooBig) { try FontFile(MadeFont().data + Data(count: FontFile.limit)) }
    }

    @Test("A font the system would hide is refused, since nobody could choose it")
    func aHiddenFont() {
        #expect(throws: FontFault.notAFont) { try FontFile(MadeFont(family: ".Hidden", postScriptName: ".Hidden").data) }
    }

    @Test("A variable font is every weight it names")
    func aVariableFont() throws {
        let file = try FontFile(MadeFont(instances: [("Light", 300), ("Regular", 400), ("Bold", 700)]).data)
        #expect(file.faces.count == 3)
        #expect(Set(file.faces.map(\.family)) == ["Tuber Test"])
    }

    @Test("A collection is each of its fonts, and comes apart into files of one")
    func aCollection() throws {
        let file = try FontFile(MadeFont.collection([MadeFont(), MadeFont(style: "Bold", isBold: true)]))
        #expect(file.faces.map(\.postScriptName) == ["Tuber-Test-Regular", "Tuber-Test-Bold"])
        let singles = file.singles
        #expect(singles.count == 2)
        #expect(try singles.map { try FontFile($0).faces.map(\.postScriptName) } == [["Tuber-Test-Regular"], ["Tuber-Test-Bold"]])
        #expect(singles[0] == MadeFont().data, "taken apart, a font is the file it was")
        let alone = MadeFont().data
        #expect(try FontFile(alone).singles == [alone])
    }

    @Test("A preview knows which letters it lacks")
    func whatAPreviewCovers() async throws {
        let preview = try await PreviewFont.read(MadeFont().data)
        #expect(preview.covers("Any words,\nof ASCII"))
        #expect(!preview.covers("Grüße"))
        #expect(!preview.covers("你好"))
    }
}

/// One at a time: each registers fonts with this process.
@Suite("Fonts: keeping them", .serialized)
struct FontStoreTests {
    @Test("A font is shown in the style nearest its regular, wherever that is in its file")
    func theStyleItIsShownIn() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let store = shelf.store, name = "Weights \(UUID().uuidString.prefix(8))"
        let instances: [(name: String, weight: Int)] = [("Thin", 100), ("Light", 300), ("Regular", 400), ("Bold", 700)]
        #expect(try await store.add(MadeFont(family: name, instances: instances).data).plain.style == "Regular")
        let slanted = "Slanted \(UUID().uuidString.prefix(8))"
        _ = try await store.add(MadeFont(family: slanted, style: "Italic", isItalic: true).data)
        #expect(try await store.add(MadeFont(family: slanted, style: "Bold", isBold: true).data).plain.style == "Bold")
        try await empty(store)
    }

    @Test("A font added is registered, kept, and there again after a launch; removed, it is gone")
    func aFontIsKept() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let name = "Kept \(UUID().uuidString.prefix(8))"
        let store = shelf.store
        let added = try await store.add(MadeFont(family: name).data)
        #expect(added.name == name && added.origin == .file && added.license == nil)
        #expect(isDrawn(name))

        let next = shelf.store
        #expect(await next.held() == [added])
        #expect(isDrawn(name))

        try await next.remove(name)
        #expect(!isDrawn(name))
        #expect(await next.held().isEmpty)
        #expect(shelf.folders.isEmpty)
        #expect(await shelf.store.held().isEmpty)
    }

    @Test("Two files of one family are one font, and the same file twice is refused in its name")
    func twoFilesOfOneFamily() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let name = "Pair \(UUID().uuidString.prefix(8))"
        let store = shelf.store
        try await store.add(MadeFont(family: name).data)
        let both = try await store.add(MadeFont(family: name, style: "Bold", isBold: true).data)
        #expect(both.files.count == 2 && both.faces.count == 2)
        await #expect(throws: FontFault.alreadyHere("\(name) Bold")) { try await store.add(MadeFont(family: name, style: "Bold", isBold: true).data) }
        #expect(await store.held().count == 1)
        #expect(await shelf.store.held() == [both])
        try await empty(store)
    }

    @Test("A font the iPad has already is refused")
    func aFontOfTheSystems() async {
        let shelf = Shelf()
        defer { shelf.clear() }
        await #expect(throws: FontFault.alreadyHere("Helvetica Regular")) {
            try await shelf.store.add(MadeFont(family: "Helvetica", postScriptName: "Helvetica").data)
        }
    }

    @Test("One family from Google keeps its license, and a file that isn't a font keeps nothing")
    func aFamilyFromGoogle() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let name = "Four \(UUID().uuidString.prefix(8))", store = shelf.store
        let good = MadeFont(family: name).data
        await #expect(throws: FontFault.notAFont) { try await store.add([good, Data("no".utf8)], of: family(name, "400 700")) }
        #expect(shelf.folders.isEmpty && !isDrawn(name))
        let held = try await store.add([good, MadeFont(family: name, style: "Bold", isBold: true).data], of: family(name, "400 700"))
        #expect(held.origin == .google && held.license == .ofl && held.faces.count == 2 && held.family == name)
        #expect(held.copyright == "Copyright 2026 A Test")
        try await empty(store)
    }

    @Test("A family with only a bold is named by it")
    func onlyBold() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let name = "Heavy \(UUID().uuidString.prefix(8))", store = shelf.store
        let held = try await store.add([MadeFont(family: name, style: "Bold", isBold: true).data], of: family(name, "700"))
        #expect(held.family == name && isDrawn(name))
        try await empty(store)
    }

    @Test("A font cut off as it was written is cleared away; a record that doesn't read is left, and the others open")
    func quitHalfway() async throws {
        let shelf = Shelf()
        defer { shelf.clear() }
        let name = "Whole \(UUID().uuidString.prefix(8))"
        let whole = try await shelf.store.add(MadeFont(family: name).data)
        let half = shelf.directory.appending(path: "Half", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: half, withIntermediateDirectories: true)
        try MadeFont(family: "Half").data.write(to: half.appending(path: "a.ttf"))
        let spoiled = shelf.directory.appending(path: "Spoiled", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: spoiled, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: spoiled.appending(path: "font.json"))

        let store = shelf.store
        #expect(await store.held() == [whole])
        #expect(!FileManager.default.fileExists(atPath: half.path))
        #expect(FileManager.default.fileExists(atPath: spoiled.path))
        try await empty(store)
    }

    @Test("The app carries Google's list and each license whole")
    func whatTheAppCarries() async throws {
        let store = Shelf().store
        let list = await store.googleFonts()
        #expect(list.families.count > 1_800)
        #expect(list.families.allSatisfy { !$0.styles.isEmpty && !$0.typed.isEmpty && !$0.kinds.isEmpty })
        #expect(Set(list.families.map(\.name)).count == list.families.count)
        #expect(list.families.flatMap(\.scripts).allSatisfy { list.scripts[$0] != nil })
        #expect(list.scripts.values.allSatisfy { !$0.name.isEmpty && !$0.sample.isEmpty && !$0.letters.isEmpty })
        #expect(store.text(of: .ofl).contains("SIL OPEN FONT LICENSE"))
        #expect(store.text(of: .apache).contains("Apache License"))
        #expect(store.text(of: .ufl).contains("UBUNTU FONT LICENCE"))
    }
}

@Suite("Fonts: Google's side")
struct GoogleFontsTests {
    @Test("The styles typed text has are what is got", arguments: [
        ("400", "400"), ("400 400i 700 700i", "400 400i 700 700i"), ("100 200 300 400 500 600 700 800 900", "400 700"),
        ("300", "300"), ("700", "700"), ("400i", "400i"), ("300 500 700", "300 700"), ("400 600 800", "400 600"), ("500 900", "500 900"),
    ])
    func typedStyles(_ styles: String, _ typed: String) {
        #expect(family("A", styles).typed == typed.split(separator: " ").map { FontStyleKey($0)! })
    }

    @Test("An address is of a family, its styles in the API's order, and the letters each once")
    func addresses() {
        let styles = [FontStyleKey(weight: 700, isItalic: true), FontStyleKey(weight: 700), FontStyleKey(weight: 400)]
        #expect(GoogleFonts.sheet(of: "Noto Sans", styles, letters: nil).absoluteString
            == "https://fonts.googleapis.com/css2?family=Noto%20Sans:ital,wght@0,400;0,700;1,700")
        #expect(GoogleFonts.sheet(of: "Buda", [FontStyleKey(weight: 300)], letters: "Buda ab&ü").absoluteString
            == "https://fonts.googleapis.com/css2?family=Buda:wght@300&text=%26Babdu%C3%BC")
    }

    @Test("Only files on Google's font host are taken from a sheet, over https")
    func onlyGooglesFiles() {
        func sheet(_ address: String, _ format: String = "truetype") -> String {
            "/* latin */\n@font-face {\n font-family: 'A';\n font-style: normal;\n font-weight: 400;\n src: url(\(address)) format('\(format)');\n}"
        }
        #expect(GoogleFonts.addresses(in: sheet("https://fonts.gstatic.com/a.ttf")).count == 1)
        for bad in ["http://fonts.gstatic.com/a.ttf", "https://example.com/a.ttf", "https://fonts.gstatic.com.example.com/a.ttf", "https://u@fonts.gstatic.com/a", "file:///etc/passwd", "https://fonts.gstatic.com:81/a"] {
            #expect(GoogleFonts.addresses(in: sheet(bad)).isEmpty, "\(bad)")
        }
        #expect(GoogleFonts.addresses(in: sheet("https://fonts.gstatic.com/a.woff2", "woff2")).isEmpty)
        #expect(GoogleFonts.addresses(in: "").isEmpty)
    }

    @Test("Getting a family asks for its sheet and its files, says how far it is, and has every style")
    func gettingAFamily() async throws {
        let google = StandInGoogle(), steps = Mutex<[Double]>([])
        let styles = family("Two Words", "400 400i 700").typed
        let files = try await GoogleFonts(google).files(of: "Two Words", styles) { step in steps.withLock { $0.append(step) } }
        #expect(Set(files.keys) == Set(styles))
        #expect(try FontFile(files[styles[0]]!).faces[0].family == "Two Words")
        #expect(await google.asked.count == 4)
        let reached = steps.withLock { $0 }
        #expect(!reached.isEmpty && reached.allSatisfy { (0...1).contains($0) })
    }

    @Test("No network and a refusal are told apart, and a style Google doesn't send is a refusal")
    func whenItFails() async {
        let google = StandInGoogle(), fonts = GoogleFonts(google), regular = [FontStyleKey(weight: 400)]
        await google.set(fault: .offline)
        await #expect(throws: FontFault.offline) { try await fonts.files(of: "A", regular) }
        await google.set(fault: .refused)
        await #expect(throws: FontFault.refused) { try await fonts.files(of: "A", regular) }
        await #expect(throws: FontFault.refused) { try await fonts.preview(of: "A", regular[0], letters: "A") }
        await google.set(fault: .picture)
        await #expect(throws: FontFault.notAFont) { try await fonts.preview(of: "A", regular[0], letters: "A") }
    }

    @Test("The door opens to Google's two hosts and to nothing else")
    func theDoor() async {
        let door = FontConnection()
        for address in ["http://fonts.gstatic.com/a.ttf", "https://example.com/a.ttf", "http://127.0.0.1:9/a"] {
            await #expect(throws: FontFault.refused, "\(address)") { try await door.fetch(URL(string: address)!, limit: 10) { _ in } }
        }
    }
}

@Suite("Fonts: Install on iPad")
struct FontProfileTests {
    @Test("A profile holds every font alone, says what it is, and is the same one each time")
    func aProfile() throws {
        let files = [
            try FontFile(MadeFont.collection([MadeFont(), MadeFont(style: "Bold", isBold: true)])),
            try FontFile(MadeFont(style: "Italic", isItalic: true).data),
        ]
        let data = try FontProfile.data(for: "Tuber Test", files)
        let profile = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(profile["PayloadType"] as? String == "Configuration")
        #expect(profile["PayloadDisplayName"] as? String == "Tuber Test font")
        #expect(profile["PayloadRemovalDisallowed"] == nil)
        let payloads = try #require(profile["PayloadContent"] as? [[String: Any]])
        #expect(payloads.count == 3 && payloads.allSatisfy { $0["PayloadType"] as? String == "com.apple.font" })
        let names = try payloads.map { try FontFile(try #require($0["Font"] as? Data)).faces.map(\.postScriptName) }
        #expect(names == [["Tuber-Test-Regular"], ["Tuber-Test-Bold"], ["Tuber-Test-Italic"]])
        #expect(Set(payloads.compactMap { $0["PayloadUUID"] as? String }).count == 3)
        #expect(UUID(uuidString: try #require(profile["PayloadUUID"] as? String)) != nil)
        #expect(try FontProfile.data(for: "Tuber Test", files) == data)
    }

    @Test("The door on 127.0.0.1 serves what it is given, whole, and shuts")
    func theDoorServesAFile() async throws {
        let body = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0) })
        let server = try await LoopbackServer.open { $0 == "/font" ? LoopbackReply(type: FontProfile.type, body: body) : nil }
        let session = URLSession(configuration: .ephemeral)
        func ask(_ path: String) async throws -> (Data, HTTPURLResponse) {
            let (data, response) = try await session.data(from: URL(string: "http://127.0.0.1:\(server.port)\(path)")!)
            return (data, try #require(response as? HTTPURLResponse))
        }
        let (served, reply) = try await ask("/font")
        #expect(served == body && reply.statusCode == 200)
        #expect(reply.value(forHTTPHeaderField: "Content-Type") == FontProfile.type)
        #expect(try await ask("/other").1.statusCode == 404)
        server.close()
        await #expect(throws: URLError.self) { try await ask("/font") }
    }
}
