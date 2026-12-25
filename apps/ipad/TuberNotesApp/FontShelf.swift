import Foundation
import Observation
import SwiftUI
import Synchronization
import TNModel
import TNRender

/// The fonts the app holds, and the way to more: Google's list, the previews
/// its rows are drawn with, and the fonts on their way in. One for the app.
///
/// Nothing here asks the network for anything until a view shows one of
/// Google's fonts or a person gets one (`Docs/Contract.md`, *Fonts*).
@MainActor
@Observable
final class FontShelf {
    enum Getting: Equatable {
        case waiting
        /// How much is here, from 0 to 1.
        case coming(Double)
        case failed(FontFault)
    }

    /// Every font held, by name.
    private(set) var held: [HeldFont] = []
    /// Goes up when a font comes or goes, so a picture with words in it is
    /// made again.
    private(set) var changes = 0
    /// Google's list, read out of the app when it is first asked for.
    private(set) var list: GoogleFontList?
    /// The fonts on their way in, by family, and those that failed until
    /// they are asked for again.
    private(set) var getting: [String: Getting] = [:]
    /// Google's fonts could not be reached when a preview was last asked for.
    private(set) var isOffline = false
    /// Goes up to ask again for the previews that failed.
    private(set) var attempt = 0

    /// Fonts came or went, and are registered or gone.
    @ObservationIgnored var onChange: () -> Void = {}
    /// Says something over the app, when no list is up to say it in.
    @ObservationIgnored var say: (String) -> Void = { _ in }
    /// How many of the pages that show a font on its way are up.
    @ObservationIgnored var watchers = 0

    @ObservationIgnored private let store: FontStore
    @ObservationIgnored private let google: GoogleFonts
    @ObservationIgnored private var queue: [GoogleFont] = []
    @ObservationIgnored private var running: [String: (id: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var byName: [String: GoogleFont] = [:]
    @ObservationIgnored private var reading: Task<GoogleFontList, Never>?

    /// Cache: previews by family, style and letters. Owner: this object.
    /// Bound: `previewBound` bytes, oldest out first. Evictor: the insert,
    /// and `purge()` on memory pressure from the app.
    @ObservationIgnored private var previews = BoundedCache<Preview, PreviewFont>(bound: FontShelf.previewBound) { $0.bytes + FontShelf.previewUpkeep }
    static let previewBound = 8 << 20
    /// What the system keeps for each font beside its file, measured over
    /// 400 of them: five times what the files come to.
    private static let previewUpkeep = 80 << 10
    /// The most fonts coming in at once; the rest wait their turn.
    static let atOnce = 3

    struct Preview: Hashable {
        let family: String
        let style: FontStyleKey
        let letters: String
    }

    init(store: FontStore = FontStore(), google: GoogleFonts = GoogleFonts()) {
        self.store = store
        self.google = google
    }

    /// The app's own, or one in a directory of a test's, with the network a
    /// screenshot asks for.
    static func ofTheApp(testDirectory: URL?) -> FontShelf {
        let store = testDirectory.map { FontStore(directory: $0) }
        #if DEBUG
        if let network = LaunchScene.current.fontNetwork {
            let real = GoogleFonts.network()
            return FontShelf(store: store ?? FontStore(), google: GoogleFonts { address, limit, progress in
                if network == "offline" { throw FontFault.offline }
                guard address.path != "/css2", !address.path.hasPrefix("/l/") else { return try await real(address, limit, progress) }
                if network == "half" {
                    progress(0.5)
                    try await Task.sleep(for: .seconds(2))
                    throw FontFault.offline
                }
                for step in 1..<100 {
                    try await Task.sleep(for: .seconds((Double(network) ?? 1) / 100))
                    progress(Double(step) / 100)
                }
                return try await real(address, limit) { _ in }
            })
        }
        #endif
        return FontShelf(store: store ?? FontStore())
    }

    // MARK: What there is

    /// Reads what is held and registers it, once, as the app opens.
    func load() async {
        await refresh()
    }

    private func refresh() async {
        let now = await store.held()
        guard now != held else { return }
        held = now
        changes += 1
        onChange()
    }

    /// The families typed text can name, for the font menus.
    var families: [TextFont] {
        var seen: Set<String> = []
        return held.map(\.family).filter { seen.insert($0).inserted }.map(TextFont.family)
    }

    func font(_ name: String) -> HeldFont? { held.first { $0.name == name } }

    /// Google's font of that name, once the list is read.
    func google(_ name: String) -> GoogleFont? { list == nil ? nil : byName[name] }

    @discardableResult
    func readList() async -> GoogleFontList {
        if let list { return list }
        let reading = self.reading ?? Task { [store] in await store.googleFonts() }
        self.reading = reading
        let read = await reading.value
        if list == nil {
            byName = Dictionary(read.families.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            list = read
        }
        return read
    }

    func text(of license: FontLicense) -> String { store.text(of: license) }

    // MARK: Getting one

    /// Gets a family, after the ones already waiting. It goes on when the
    /// list that asked is put away.
    func get(_ font: GoogleFont) {
        switch getting[font.name] {
        case .waiting, .coming: return
        case .failed, nil: break
        }
        getting[font.name] = .waiting
        queue.append(font)
        startNext()
    }

    /// Stops a font on its way, or puts a failure away. What had come of it
    /// is dropped.
    func stop(_ name: String) {
        queue.removeAll { $0.name == name }
        running.removeValue(forKey: name)?.task.cancel()
        getting[name] = nil
        startNext()
    }

    private func startNext() {
        while running.count < Self.atOnce, !queue.isEmpty {
            let font = queue.removeFirst(), id = UUID()
            getting[font.name] = .coming(0)
            running[font.name] = (id, Task { await bring(font, id) })
        }
    }

    private func bring(_ font: GoogleFont, _ id: UUID) async {
        let name = font.name
        func isCurrent() -> Bool { running[name]?.id == id }
        let said = Mutex(0)
        do {
            let files = try await google.files(of: name, font.typed) { [weak self] fraction in
                // A hundred steps at most, however many pieces it comes in.
                let step = Int(fraction * 100)
                guard said.withLock({ was in let isNew = step > was; was = max(was, step); return isNew }) else { return }
                Task { @MainActor in
                    guard let self, self.running[name]?.id == id, case .coming(let now)? = self.getting[name] else { return }
                    self.getting[name] = .coming(max(now, fraction))
                }
            }
            try Task.checkCancellation()
            guard isCurrent() else { return }
            try await store.add(font.typed.compactMap { files[$0] }, of: font)
            // Stopped as it was being written: it is not kept.
            guard isCurrent() else { return try await store.remove(name) }
            running[name] = nil
            getting[name] = nil
            isOffline = false
            await refresh()
            if watchers == 0 { say("Added \(name) to Fonts.") }
        } catch {
            guard isCurrent() else { return }
            running[name] = nil
            let fault = error as? FontFault ?? .refused
            getting[name] = .failed(fault)
            if watchers == 0 { say(Self.words(fault, name)) }
        }
        startNext()
    }

    // MARK: A file of one's own, and taking one away

    /// Adds a font file's bytes, and gives back the font it is in.
    func add(_ data: Data) async throws(FontFault) -> HeldFont {
        let added = try await store.add(data)
        await refresh()
        return added
    }

    func remove(_ name: String) async throws(FontFault) {
        try await store.remove(name)
        await refresh()
    }

    func profile(of name: String) async throws -> Data {
        try FontProfile.data(for: name, await store.files(of: name))
    }

    // MARK: Previews

    /// The preview kept from before, for a row that comes back.
    func keptPreview(_ preview: Preview) -> PreviewFont? { previews[preview] }

    /// A style drawn with a few letters, from Google. Nil when it could not
    /// be had; the list says so once, not every row.
    func preview(_ preview: Preview) async -> PreviewFont? {
        if let kept = previews[preview] { return kept }
        do {
            let font = try await google.preview(of: preview.family, preview.style, letters: preview.letters)
            previews.insert(font, for: preview)
            isOffline = false
            return font
        } catch {
            if error as? FontFault == .offline { isOffline = true }
            return nil
        }
    }

    func tryAgain() {
        isOffline = false
        attempt += 1
    }

    func purge() { previews.removeAll() }

    // MARK: Words

    nonisolated static func words(_ fault: FontFault, _ name: String) -> String {
        switch fault {
        case .notAFont: "\(name) isn't a font this iPad can use. Choose a .ttf, .otf or .ttc file."
        case .tooBig: "\(name) is too large. The largest font is \(FontFile.limit.formatted(.byteCount(style: .file)))."
        case .alreadyHere(let font): "\(font) is already on this iPad."
        case .offline: "\(name) didn't download. Connect to the internet and try again."
        case .refused: "Google Fonts didn't send \(name). Try again later."
        case .notKept: "\(name) couldn't be saved. Check that this iPad has space, then try again."
        }
    }
}
