import Foundation
@testable import TNRender

/// A TrueType font made here, so no test needs a font file of anyone's: every
/// letter of ASCII is a box, and its names are what a test wants them to be.
struct MadeFont {
    var family = "Tuber Test"
    var style = "Regular"
    var postScriptName: String?
    var isBold = false
    var isItalic = false
    var copyright = "Copyright 2026 A Test"
    var license = "Free for tests"
    /// Weights a variable font has names for.
    var instances: [(name: String, weight: Int)] = []

    var data: Data { Self.file(tables) }

    /// Several fonts in one file.
    static func collection(_ fonts: [MadeFont]) -> Data {
        var data = join([Data("ttcf".utf8), u32(0x0001_0000), u32(fonts.count)])
        let start = data.count + 4 * fonts.count
        var bodies = Data()
        for font in fonts {
            data += u32(start + bodies.count)
            bodies += file(font.tables, at: start + bodies.count)
        }
        return data + bodies
    }

    private static let count = 96

    private static func u16(_ value: Int) -> Data { Data([UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)]) }
    private static func u32(_ value: Int) -> Data { u16(value >> 16) + u16(value) }
    private static func join(_ parts: [Data]) -> Data { parts.reduce(into: Data()) { $0 += $1 } }

    private static func file(_ tables: [(String, Data)], at offset: Int = 0) -> Data {
        let tables = tables.sorted { $0.0 < $1.0 }
        let power = Int(log2(Double(tables.count)))
        var head = join([u32(0x0001_0000), u16(tables.count), u16(16 << power), u16(power), u16(16 * tables.count - (16 << power))])
        var body = Data()
        let start = offset + 12 + 16 * tables.count
        for (tag, data) in tables {
            let padded = data + Data(count: (4 - data.count % 4) % 4)
            let sum = stride(from: 0, to: padded.count, by: 4).reduce(UInt32(0)) { sum, at in
                sum &+ padded[at..<(at + 4)].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            }
            head += join([Data(tag.utf8), u32(Int(sum)), u32(start + body.count), u32(data.count)])
            body += padded
        }
        return head + body
    }

    private var tables: [(String, Data)] {
        let n = Self.count
        func u16(_ value: Int) -> Data { Self.u16(value) }
        func u32(_ value: Int) -> Data { Self.u32(value) }
        func join(_ parts: Data...) -> Data { Self.join(parts) }
        func zeros(_ count: Int) -> Data { Data(count: count) }
        // A box 500 wide and 700 tall, to the right of 50.
        let points = [(50, 0), (0, 700), (500, 0), (0, -700)]
        var box = join(u16(1), u16(50), u16(0), u16(550), u16(700), u16(3), u16(0), Data([1, 1, 1, 1]))
        for point in points { box += u16(point.0) }
        for point in points { box += u16(point.1) }
        box += zeros((4 - box.count % 4) % 4)
        var glyf = Data(), loca = Data()
        for glyph in 0..<n {
            loca += u32(glyf.count)
            // The space, glyph 1, is empty.
            if glyph != 1 { glyf += box }
        }
        loca += u32(glyf.count)

        let mac = (isBold ? 1 : 0) | (isItalic ? 2 : 0)
        let head = join(
            u32(0x0001_0000), u32(0x0001_0000), u32(0), u32(0x5F0F_3CF5), u16(3), u16(1000), zeros(16),
            u16(50), u16(0), u16(550), u16(700), u16(mac), u16(8), u16(2), u16(1), u16(0)
        )
        let hhea = join(
            u32(0x0001_0000), u16(800), u16(-200), u16(0), u16(600), u16(50), u16(50), u16(550), u16(1), zeros(14), u16(n)
        )
        let maxp = join(u32(0x0001_0000), u16(n), u16(4), u16(1), u16(0), u16(0), u16(2), zeros(16))
        let selection = (isItalic ? 1 : 0) | (isBold ? 32 : 0) | (!isBold && !isItalic ? 64 : 0)
        let os2 = join(
            u16(4), u16(600), u16(isBold ? 700 : 400), u16(5), u16(0), zeros(20), u16(0), zeros(10), u32(1), zeros(12),
            Data("TEST".utf8), u16(selection), u16(0x20), u16(0x7E), u16(800), u16(-200), u16(0), u16(800), u16(200),
            u32(1), u32(0), u16(500), u16(700), u16(0), u16(0x20), u16(1)
        )
        // The space is glyph 1, and so on up from there.
        let cmap = join(
            u16(0), u16(1), u16(3), u16(1), u32(12),
            u16(4), u16(32), u16(0), u16(4), u16(4), u16(1), u16(0),
            u16(0x7E), u16(0xFFFF), u16(0), u16(0x20), u16(0xFFFF), u16(1 - 0x20), u16(1), u16(0), u16(0)
        )
        let full = "\(family) \(style)"
        var names: [(Int, String)] = [
            (0, copyright), (1, family), (2, style), (3, full), (4, full),
            (6, postScriptName ?? full.replacingOccurrences(of: " ", with: "-")), (13, license), (14, "https://example.com/license"),
        ]
        for (index, instance) in instances.enumerated() { names.append((256 + index, instance.name)) }
        var records = Data(), strings = Data()
        for (id, text) in names {
            var bytes = Data()
            for unit in text.utf16 { bytes += u16(Int(unit)) }
            records += join(u16(3), u16(1), u16(0x409), u16(id), u16(bytes.count), u16(strings.count))
            strings += bytes
        }
        let name = join(u16(0), u16(names.count), u16(6 + records.count), records, strings)
        var hmtx = Data()
        for _ in 0..<n { hmtx += join(u16(600), u16(50)) }
        var tables: [(String, Data)] = [
            ("OS/2", os2), ("cmap", cmap), ("glyf", glyf), ("head", head), ("hhea", hhea), ("hmtx", hmtx), ("loca", loca), ("maxp", maxp),
            ("name", name), ("post", join(u32(0x0003_0000), zeros(28))),
        ]
        if !instances.isEmpty {
            var fvar = join(
                u32(0x0001_0000), u16(16), u16(2), u16(1), u16(20), u16(instances.count), u16(8),
                Data("wght".utf8), u32(100 << 16), u32(400 << 16), u32(900 << 16), u16(0), u16(2)
            )
            for (index, instance) in instances.enumerated() { fvar += join(u16(256 + index), u16(0), u32(instance.weight << 16)) }
            tables.append(("fvar", fvar))
        }
        return tables
    }
}

/// Google's side of a font, on paper: the sheet its CSS API would send and a
/// made font for each file it names. It keeps what was asked, and fails,
/// waits or lies as a test wants.
actor StandInGoogle {
    enum Fault { case offline, refused, notAFont, picture }

    private(set) var asked: [URL] = []
    private(set) var running = 0
    private(set) var mostRunning = 0
    var fault: Fault?
    /// Each file waits here until it is let go, once this is set.
    var holds = false
    private var held: [CheckedContinuation<Void, Never>] = []
    var delivered = 0

    func set(fault: Fault?) { self.fault = fault }
    func hold() { holds = true }
    func letGo() {
        holds = false
        for waiting in held { waiting.resume() }
        held = []
    }

    func fetch(_ address: URL, _ progress: @Sendable (Double) -> Void) async throws -> Data {
        asked.append(address)
        if fault == .offline { throw URLError(.notConnectedToInternet) }
        if address.host() == "fonts.googleapis.com" { return Data(sheet(for: address).utf8) }
        running += 1
        mostRunning = max(mostRunning, running)
        defer { running -= 1 }
        progress(0.5)
        if holds { await withCheckedContinuation { held.append($0) } }
        try Task.checkCancellation()
        switch fault {
        case .notAFont: return Data("<html>Sorry</html>".utf8)
        case .picture: return Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(count: 400)
        default: break
        }
        delivered += 1
        let parts = address.lastPathComponent.split(separator: "_"), weight = Int(parts[1])!, isItalic = parts[2] == "italic.ttf"
        let family = parts[0].replacingOccurrences(of: "+", with: " ")
        let style = [weight >= 600 ? "Bold" : weight == 400 ? nil : "W\(weight)", isItalic ? "Italic" : nil].compactMap(\.self).joined(separator: " ")
        return MadeFont(family: family, style: style.isEmpty ? "Regular" : style, isBold: weight >= 600, isItalic: isItalic).data
    }

    private func sheet(for address: URL) -> String {
        if fault == .refused { return "" }
        let family = URLComponents(url: address, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "family" }!.value!
        let name = family.prefix { $0 != ":" }.replacingOccurrences(of: " ", with: "+")
        let styles = family[family.index(after: family.firstIndex(of: "@")!)...].split(separator: ";").map { value -> (Int, Bool) in
            let parts = value.split(separator: ",").map { Int($0)! }
            return parts.count == 2 ? (parts[1], parts[0] == 1) : (parts[0], false)
        }
        return styles.map { weight, isItalic in
            """
            @font-face {
              font-family: '\(name)';
              font-style: \(isItalic ? "italic" : "normal");
              font-weight: \(weight);
              src: url(https://fonts.gstatic.com/s/\(name)_\(weight)_\(isItalic ? "italic" : "normal").ttf) format('truetype');
            }
            """
        }.joined(separator: "\n")
    }
}

extension GoogleFonts {
    init(_ google: StandInGoogle) {
        self.init { address, _, progress in
            do { return try await google.fetch(address, progress) } catch is URLError { throw FontFault.offline }
        }
    }
}

func family(_ name: String, _ styles: String = "400", kinds: [GoogleFont.Kind] = [.sans], scripts: [String] = ["latin"]) -> GoogleFont {
    GoogleFont(name: name, kinds: kinds, scripts: scripts, styles: styles.split(separator: " ").map { FontStyleKey($0)! }, license: .ofl, designer: "A Test")
}
