import CoreText
import Foundation
import TNCore

/// A font this app holds: one family, from Google or from the person's own
/// files, with whose it is and on what terms.
package struct HeldFont: Codable, Hashable, Identifiable, Sendable {
    package enum Origin: String, Codable, Sendable { case google, file }

    package struct File: Codable, Hashable, Sendable {
        package let name: String
        package let bytes: Int
        package let faces: [FontFace]
    }

    package let name: String
    package let origin: Origin
    /// Which of the licenses the app carries it is under; nil for a file,
    /// whose terms are its own.
    package let license: FontLicense?
    package let copyright: String?
    package let terms: String?
    package let termsAddress: String?
    package let added: Date
    package fileprivate(set) var files: [File]

    package var id: String { name }
    package var faces: [FontFace] { files.flatMap(\.faces) }
    package var bytes: Int { files.reduce(0) { $0 + $1.bytes } }

    /// The style nearest a regular, which a name or a sample is shown in.
    package var plain: FontFace {
        faces.min { ($0.isItalic ? 1 : 0, abs($0.weight)) < ($1.isItalic ? 1 : 0, abs($1.weight)) }!
    }

    /// The family typed text names it by: the plainest style's, which for a
    /// few fonts isn't the font's own name ("Buda Light" for Buda).
    package var family: String { plain.family }

    package func has(family: String) -> Bool { faces.contains { $0.family == family } }
}

/// The one owner of the font files the app holds (`Docs/Contract.md`,
/// *Structure*): it checks them, keeps them, and registers them with CoreText
/// for this app alone. They are this iPad's, in no library and no backup of
/// one.
///
/// A font is a folder of its own holding its files and a record of them. The
/// record is written last, whole, so a font cut off partway is a folder with
/// no record, which the next launch clears away.
package actor FontStore {
    private let directory: URL
    private var folders: [String: URL] = [:]
    private var fonts: [String: HeldFont] = [:]
    private var isLoaded = false

    private static let record = "font.json"

    package init(directory: URL = URL.applicationSupportDirectory.appending(path: "Fonts", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    /// Every font held, by name, each registered so text can be set in it.
    package func held() -> [HeldFont] {
        load()
        return fonts.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        let found = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for folder in found {
            let record = folder.appending(path: Self.record)
            guard FileManager.default.fileExists(atPath: record.path) else {
                try? FileManager.default.removeItem(at: folder)
                continue
            }
            guard let font = try? JSONDecoder().decode(HeldFont.self, from: Data(contentsOf: record)), !font.faces.isEmpty,
                  fonts[font.name] == nil else {
                TNLog.event(.lifecycle, "a font's record could not be read, and its files are left as they are")
                continue
            }
            fonts[font.name] = font
            folders[font.name] = folder
            for file in font.files { register(folder.appending(path: file.name)) }
        }
    }

    /// Keeps a family from Google. One held already keeps what it has.
    @discardableResult
    package func add(_ files: [Data], of google: GoogleFont) throws(FontFault) -> HeldFont {
        var read: [FontFile] = []
        for data in files { read.append(try FontFile(data)) }
        return try add(read, name: google.name, origin: .google, license: google.license)
    }

    /// Keeps a font file of the person's own, beside the others of its
    /// family.
    @discardableResult
    package func add(_ data: Data) throws(FontFault) -> HeldFont {
        let file = try FontFile(data)
        let family = file.faces[0].family
        load()
        // Beside the font whose family it is, whatever that one is called.
        return try add([file], name: fonts.values.first { $0.has(family: family) }?.name ?? family, origin: .file, license: nil)
    }

    private func add(_ files: [FontFile], name: String, origin: HeldFont.Origin, license: FontLicense?) throws(FontFault) -> HeldFont {
        load()
        // CoreText tells fonts apart by their PostScript names, so a second
        // of one name could never be drawn.
        let known = Set(fonts.values.flatMap(\.faces).map(\.postScriptName))
            .union(CTFontManagerCopyAvailablePostScriptNames() as? [String] ?? [])
        let new = files.filter { !$0.faces.allSatisfy { known.contains($0.postScriptName) } }
        guard let first = new.first else { throw .alreadyHere(files[0].faces.count == 1 ? title(files[0].faces[0]) : name) }

        let folder = folders[name] ?? directory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        var font = fonts[name] ?? HeldFont(
            name: name, origin: origin, license: license,
            copyright: first.copyright, terms: first.terms, termsAddress: first.termsAddress, added: Date(), files: []
        )
        var written: [URL] = []
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in new {
                // A name of our own: the font's is not one to make a path of.
                let made = folder.appending(path: "\(UUID().uuidString).\(file.data.starts(with: Data("ttcf".utf8)) ? "ttc" : "ttf")")
                try file.data.write(to: made, options: .atomic)
                written.append(made)
                font.files.append(HeldFont.File(name: made.lastPathComponent, bytes: file.data.count, faces: file.faces))
            }
            try JSONEncoder().encode(font).write(to: folder.appending(path: Self.record), options: .atomic)
        } catch {
            for made in written { try? FileManager.default.removeItem(at: made) }
            if fonts[name] == nil { try? FileManager.default.removeItem(at: folder) }
            TNLog.event(.lifecycle, "a font could not be written: \(error.localizedDescription)")
            throw .notKept
        }
        fonts[name] = font
        folders[name] = folder
        for made in written { register(made) }
        return font
    }

    private func title(_ face: FontFace) -> String { "\(face.family) \(face.style)" }

    /// Takes a font away. Text in it keeps its name.
    package func remove(_ name: String) throws(FontFault) {
        load()
        guard let font = fonts[name], let folder = folders[name] else { return }
        for file in font.files {
            CTFontManagerUnregisterFontsForURL(folder.appending(path: file.name) as CFURL, .process, nil)
        }
        do { try FileManager.default.removeItem(at: folder) } catch {
            for file in font.files { register(folder.appending(path: file.name)) }
            throw .notKept
        }
        fonts[name] = nil
        folders[name] = nil
    }

    /// The files of a font, for a profile to carry.
    package func files(of name: String) throws(FontFault) -> [FontFile] {
        load()
        guard let font = fonts[name], let folder = folders[name] else { throw .notKept }
        var files: [FontFile] = []
        for file in font.files {
            guard let data = try? Data(contentsOf: folder.appending(path: file.name)) else { throw .notKept }
            files.append(try FontFile(data))
        }
        return files
    }

    /// For this process and no other. One the iPad has by the same name, as
    /// after Install on iPad, is refused, and is there to be drawn with
    /// anyway.
    private func register(_ file: URL) {
        var fault: Unmanaged<CFError>?
        guard !CTFontManagerRegisterFontsForURL(file as CFURL, .process, &fault) else { return }
        TNLog.event(.lifecycle, "CoreText registered no font from a held file: \(fault.map { CFErrorGetCode($0.takeRetainedValue()) } ?? 0)")
    }

    // MARK: What the app carries

    /// The list of Google Fonts, read when it is asked for.
    @concurrent
    package nonisolated func googleFonts() async -> GoogleFontList {
        do { return try JSONDecoder().decode(GoogleFontList.self, from: Self.carried("google-fonts", "json")) } catch {
            TNPrecondition.fail("the app's list of Google Fonts does not read: \(error)")
        }
    }

    package nonisolated func text(of license: FontLicense) -> String {
        do { return String(decoding: try Self.carried(license.rawValue, "txt"), as: UTF8.self) } catch {
            TNPrecondition.fail("the app has no text of a font license: \(error)")
        }
    }

    private static func carried(_ name: String, _ type: String) throws -> Data {
        guard let file = Bundle(for: FontStore.self).url(forResource: name, withExtension: type) else { throw FontFault.notKept }
        return try Data(contentsOf: file)
    }
}
